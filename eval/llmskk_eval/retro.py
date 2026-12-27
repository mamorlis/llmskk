"""あとから変換(英数モードで打ったローマ字をあとから C-j で変換する)の文ごとの変換。

IME では読み(ローマ字をかなにしたもの)を採点サービスの `ZenzScorer.convert` で漢字かな交じりにする。
`convert` はライブ変換と同じもので、zenz に「U+EE02 左文脈 U+EE00 読み(カタカナ) U+EE01」の続きを貪欲に生成させ、
読みのかなと合わない結果(`is_consistent`)は捨てる。ここではそれをなぞるほか、比べるためのやり方を足す。

- `greedy`: IME の `ZenzScorer.convert` と同じ(制約なしの貪欲、生成は読みの文字数 + 8 トークンまで。区切り文字が出たらその手前まで)
- `constrained`: 貪欲だが、各手で読みのかなと合わなくなるトークン(と使えない文字)を飛ばす(生成し直しても読みと合わない結果が出にくい)
- `beam`: `constrained` と同じ制約のビームサーチで、よい順に何通りか返す(もう一度 C-j で出す候補)
"""

from __future__ import annotations

import codecs
import time
import unicodedata
from dataclasses import dataclass, field

import numpy as np

from .scorer import ZenzScorer
from .skkdict import hira_to_kata
from .suggest import _is_subsequence, _normalize, is_consistent, is_suggestion_char

PUNCTUATION = set("、。，．！？「」『』（）・")


def is_sentence_char(ch: str) -> bool:
    """文の変換結果に使ってよい文字。単語登録の案の文字に句読点とかっこを足したもの"""
    return is_suggestion_char(ch) or ch in PUNCTUATION


def before_tag(text: str) -> str | None:
    """zenz の区切り文字(U+EE00〜U+EE0F)が出てきたら、その手前まで。IME の GeneratedText.beforeTag と同じ"""
    for i, ch in enumerate(text):
        if 0xEE00 <= ord(ch) <= 0xEE0F:
            return text[:i]
    return None


def is_readable(text: str) -> bool:
    """画面に出してよい文字だけでできているか。IME の GeneratedText.isReadable と同じ"""
    return all(ch not in "\ufffc\ufffd〓" and unicodedata.category(ch) not in ("Co", "Cc", "Cn", "Cs") for ch in text)


def prefix_ok(text: str, kana: str) -> bool:
    """生成の途中の文字列が、伸ばせば読みと合う結果になりうるか"""
    if not all(is_sentence_char(ch) for ch in text):
        return False
    reading = [c for c in (_normalize(ch) for ch in kana) if c]
    return _is_subsequence([c for c in (_normalize(ch) for ch in text) if c], reading)


@dataclass
class Conversion:
    nbest: list[str] = field(default_factory=list)
    seconds: float = 0.0
    tokens: int = 0

    @property
    def text(self) -> str | None:
        return self.nbest[0] if self.nbest else None


class SentenceConverter:
    def __init__(self, scorer: ZenzScorer) -> None:
        self.scorer = scorer
        self.llm = scorer.llm
        self.n_vocab = self.llm.n_vocab()
        import llama_cpp

        vocab = llama_cpp.llama_model_get_vocab(self.llm.model)
        self.eog = {t for t in range(self.n_vocab) if llama_cpp.llama_vocab_is_eog(vocab, t)} | {scorer.eos}
        self._prompt: list[int] = []

    def _detok(self, tokens, final: bool) -> str:
        raw = self.llm.detokenize(list(tokens))
        return codecs.getincrementaldecoder("utf-8")(errors="replace").decode(raw, final=final)

    def _start(self, context: str, kana: str) -> None:
        self.llm.reset()
        self._prompt = self.scorer._tok(self.scorer.prompt(context, kana))
        self.llm.eval(self._prompt)

    def _logits(self, tokens: tuple[int, ...]) -> np.ndarray:
        """プロンプト + tokens のあとの次トークンのロジット。共通の接頭辞は計算し直さない"""
        llm = self.llm
        full = self._prompt + list(tokens)
        n = min(llm.n_tokens, len(full))
        common = 0
        ids = llm.input_ids
        while common < n and ids[common] == full[common]:
            common += 1
        if common == len(full):
            common -= 1
        llm.n_tokens = common
        llm.eval(full[common:])
        return np.asarray(llm.scores[len(full) - 1], dtype=np.float64)

    def greedy(self, context: str, yomi: str) -> Conversion:
        """IME の ZenzScorer.convert と同じ"""
        t0 = time.perf_counter()
        kana = hira_to_kata(yomi)
        self._start(context, yomi)
        max_tokens = len(kana) + 8
        out: tuple[int, ...] = ()
        tagged: str | None = None
        while len(out) < max_tokens:
            best = int(np.argmax(self._logits(out)))
            if best in self.eog:
                break
            out += (best,)
            tagged = before_tag(self._detok(out, final=True))
            if tagged is not None:
                break
        seconds = time.perf_counter() - t0
        if tagged is None and len(out) >= max_tokens:
            return Conversion([], seconds, len(out))
        text = self._detok(out, final=True) if tagged is None else tagged
        return Conversion([text] if is_consistent(text, kana) and is_readable(text) else [], seconds, len(out))

    def constrained(self, context: str, yomi: str, top_k: int = 32) -> Conversion:
        """各手で読みと合わなくなるトークンを飛ばす貪欲"""
        t0 = time.perf_counter()
        kana = hira_to_kata(yomi)
        self._start(context, yomi)
        max_tokens = len(kana) + 8
        out: tuple[int, ...] = ()
        text = None
        while len(out) < max_tokens:
            logits = self._logits(out)
            chosen = None
            for t in np.argsort(-logits)[:top_k]:
                t = int(t)
                if t in self.eog:
                    candidate = self._detok(out, final=True)
                    if out and is_consistent(candidate, kana):
                        text = candidate
                        break
                    continue
                if prefix_ok(self._detok(out + (t,), final=False), kana):
                    chosen = t
                    break
            if text is not None or chosen is None:
                break
            out += (chosen,)
        return Conversion([text] if text else [], time.perf_counter() - t0, len(out))

    def beam(self, context: str, yomi: str, beam: int = 4, count: int = 4) -> Conversion:
        """constrained と同じ制約のビームサーチ。対数尤度の高い順に最大 count 個"""
        t0 = time.perf_counter()
        kana = hira_to_kata(yomi)
        self._start(context, yomi)
        max_tokens = len(kana) + 8
        live: list[tuple[float, tuple[int, ...]]] = [(0.0, ())]
        finished: list[tuple[float, str]] = []
        steps = 0
        for _ in range(max_tokens + 1):
            cands: list[tuple[float, tuple[int, ...], bool]] = []
            for score, toks in live:
                logits = self._logits(toks)
                steps += 1
                mx = logits.max()
                lp = logits - (mx + np.log(np.exp(logits - mx).sum()))
                top = np.argpartition(-lp, beam * 4)[: beam * 4]
                for t in top:
                    t = int(t)
                    if t in self.eog:
                        if toks:
                            cands.append((score + float(lp[t]), toks, True))
                    elif len(toks) < max_tokens:
                        cands.append((score + float(lp[t]), toks + (t,), False))
            cands.sort(key=lambda x: -x[0])
            live = []
            for score, toks, done in cands:
                if len(finished) >= count and score <= finished[-1][0]:
                    break
                if done:
                    text = self._detok(toks, final=True)
                    if is_consistent(text, kana) and all(is_sentence_char(c) for c in text) and all(text != f for _, f in finished):
                        finished.append((score, text))
                        finished.sort(key=lambda x: -x[0])
                        del finished[count:]
                    continue
                if len(live) < beam and prefix_ok(self._detok(toks, final=False), kana):
                    live.append((score, toks))
            if not live:
                break
        return Conversion([t for _, t in finished], time.perf_counter() - t0, steps)
