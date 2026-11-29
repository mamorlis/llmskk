"""辞書にない語の案を zenz に作らせる(単語登録の案)。

IME は、辞書に候補がない読みを変換したとき(または候補を最後まで見たとき)に単語登録に入り、
そのとき zenz の案を 1 つだけ薄く出す(Tab で登録欄に入れ、Enter で登録)。ここではその案の作り方を試す。

1. 生成(IME では採点サービス、ime/CandidateScorerService/ZenzScorer.swift の suggest):
   プロンプトは文脈変換と同じ「U+EE02 左文脈 U+EE00 読み(カタカナ) U+EE01」で、続きをビームサーチで生成し、
   対数尤度の高い順に案を返す(IME は 1 つ)。読みのかなと合わないもの、使えない文字を含むもの、見せた辞書の候補と同じもの、
   読みのひらがなそのままのものは数えない。送りありは、送り仮名で終わり、その前の字がひらがなでないものだけを数える。
2. 選択(IME 本体、ime/macSKK/UnknownWordSuggestion.swift の pick):
   いちばん上の案を使う(送りありは送り仮名の前まで)。

漢字の部分の読みを辞書の見出しで確かめてから選ぶやり方も試したが、熟字訓や名のりなど辞書で分けて引けない読みの正解まで
捨ててしまい、正解率が下がった(Wikipedia の辞書にある語 600 問を辞書から除いて試すと 96% → 67%)ので使っていない。
"""

from __future__ import annotations

import codecs
import math
import time
from dataclasses import dataclass, field

import llama_cpp
import numpy as np

from .scorer import ZenzScorer
from .skkdict import hira_to_kata


def _normalize(ch: str) -> str | None:
    """かなをカタカナにそろえる。かな以外は None"""
    o = ord(ch)
    if 0x3041 <= o <= 0x3096:
        return chr(o + 0x60)
    if 0x30A1 <= o <= 0x30FA or o == 0x30FC:
        return ch
    return None


def _is_subsequence(xs: list[str], ys: list[str]) -> bool:
    it = iter(ys)
    return all(any(x == y for y in it) for x in xs)


def is_consistent(text: str, kana: str) -> bool:
    """案が読みと矛盾しないか(ZenzScorer.isConsistent と同じ)。

    案のかなが読みのかなを順に拾った並びになっているか、案がかなだけのときは読みと一致するかを見る。
    """
    if not text:
        return False
    reading = [c for c in (_normalize(ch) for ch in kana) if c]
    text_kana = [_normalize(ch) for ch in text]
    if all(c is not None for c in text_kana):
        return text_kana == reading
    return _is_subsequence([c for c in text_kana if c], reading)


def is_suggestion_char(ch: str) -> bool:
    """案に使ってよい文字か(ZenzScorer.isSuggestionScalar と同じ)。かな、漢字、長音、々・〆、中黒、英数字(全角・半角)"""
    o = ord(ch)
    return (
        0x3041 <= o <= 0x3096
        or 0x30A1 <= o <= 0x30FC  # カタカナ、中黒、長音
        or o in (0x3005, 0x3006)  # 々 〆
        or 0x3400 <= o <= 0x4DBF
        or 0x4E00 <= o <= 0x9FFF
        or 0xF900 <= o <= 0xFAFF
        or 0x30 <= o <= 0x39
        or 0x41 <= o <= 0x5A
        or 0x61 <= o <= 0x7A
        or 0xFF10 <= o <= 0xFF19
        or 0xFF21 <= o <= 0xFF3A
        or 0xFF41 <= o <= 0xFF5A
    )


def prefix_ok(text: str, kana: str) -> bool:
    """生成の途中の文字列が、伸ばせば案になりうるか(枝刈り用、ZenzScorer.isSuggestionPrefix と同じ)"""
    if not all(is_suggestion_char(ch) for ch in text):
        return False
    reading = [c for c in (_normalize(ch) for ch in kana) if c]
    return _is_subsequence([c for c in (_normalize(ch) for ch in text) if c], reading)


def ends_with_okuri(text: str, okuri: str | None) -> bool:
    """送りありの案として数えてよいか(ZenzScorer.endsWithOkuri と同じ)。送り仮名で終わり、その前の字がひらがなでないこと"""
    if not okuri:
        return True
    return len(text) > len(okuri) and text.endswith(okuri) and not ("ぁ" <= text[-len(okuri) - 1] <= "ゖ")


def pick(nbest: list[str], yomi: str, okuri: str | None) -> str | None:
    """生成した案(よい順)から、登録する語を 1 つ選ぶ(UnknownWordSuggestion.pick と同じ)。

    いちばん上の案を使う。送りありは送り仮名で終わる案だけを見て、送り仮名を除いた部分を返す。
    """
    for text in nbest:
        stem = text
        if okuri:
            if not text.endswith(okuri) or len(text) == len(okuri):
                continue
            stem = text[: -len(okuri)]
        if stem == yomi:
            continue
        return stem
    return None


@dataclass
class Generation:
    nbest: list[tuple[str, float]] = field(default_factory=list)
    seconds: float = 0.0
    steps: int = 0


class ZenzSuggester:
    """ZenzScorer のモデルを使い回して案を作る"""

    def __init__(self, scorer: ZenzScorer) -> None:
        self.scorer = scorer
        self.llm = scorer.llm
        self.n_vocab = self.llm.n_vocab()
        self._prompt: list[int] = []
        vocab = llama_cpp.llama_model_get_vocab(self.llm.model)
        self._eog = {t for t in range(self.n_vocab) if llama_cpp.llama_vocab_is_eog(vocab, t)} | {scorer.eos}

    def _detok(self, tokens, final: bool) -> str:
        raw = self.llm.detokenize(list(tokens))
        # 生成の途中でバイト単位のトークンが文字の途中で切れているときは、そこまでの完全な文字だけにする。
        # 生成し終えたもの(final)で文字が欠けていれば U+FFFD になり、案にはならない
        return codecs.getincrementaldecoder("utf-8")(errors="replace").decode(raw, final=final)

    def _logprobs(self, tokens: tuple[int, ...]) -> np.ndarray:
        """プロンプト + tokens のあとの次トークンの対数確率。共通の接頭辞は計算し直さない"""
        llm = self.llm
        full = self._prompt + list(tokens)
        n = min(llm.n_tokens, len(full))
        common = 0
        ids = llm.input_ids
        while common < n and ids[common] == full[common]:
            common += 1
        if common == len(full):
            common -= 1  # 最後のトークンの出力が要るので 1 つは計算し直す
        llm.n_tokens = common
        llm.eval(full[common:])
        logits = np.asarray(llm.scores[len(full) - 1], dtype=np.float64)
        mx = logits.max()
        return logits - (mx + math.log(np.exp(logits - mx).sum()))

    def generate(
        self,
        context: str,
        kana: str,
        excluded=(),
        beam: int = 4,
        count: int = 1,
        max_extra_tokens: int = 4,
        okuri: str | None = None,
    ) -> Generation:
        """
        読み(送り仮名を含む)に続く変換結果をビームサーチで生成し、対数尤度の高い順に最大 count 個返す。

        - context: 左文脈
        - kana: 読み(ひらがな)。送りありは送り仮名を含む
        - excluded: 案にしない表記(見せた辞書の候補。送りありは送り仮名を付けたもの)
        - beam: ビーム幅。1 なら貪欲
        - okuri: 送り仮名(ひらがな)。指定すると、送り仮名で終わり、その前の字がひらがなでないものだけを案として数える
          ("考え" は数え、"考" や "駆りたて"(かりた + て)は数えない。ZenzScorer.endsWithOkuri と同じ)
        """
        t0 = time.perf_counter()
        llm = self.llm
        katakana = hira_to_kata(kana)
        excluded = set(excluded)
        llm.reset()
        self._prompt = self.scorer._tok(self.scorer.prompt(context, kana))
        llm.eval(self._prompt)
        # 案は読みよりトークンが多くなることはまずない
        max_tokens = len(katakana) + max_extra_tokens
        live: list[tuple[float, tuple[int, ...]]] = [(0.0, ())]
        finished: list[tuple[float, str]] = []
        steps = 0
        for _ in range(max_tokens + 1):
            steps += 1
            cands: list[tuple[float, tuple[int, ...], bool]] = []
            for score, toks in live:
                lp = self._logprobs(toks)
                top = np.argpartition(-lp, beam)[:beam]
                for t in top:
                    t = int(t)
                    if t in self._eog:
                        if toks:
                            cands.append((score + float(lp[t]), toks, True))
                    elif len(toks) < max_tokens:
                        cands.append((score + float(lp[t]), toks + (t,), False))
            cands.sort(key=lambda x: -x[0])
            live = []
            for score, toks, done in cands:
                # 対数尤度は伸ばすほど下がるので、上位 count 個に届かないものは伸ばしても入らない
                if len(finished) >= count and score <= finished[-1][0]:
                    break
                if done:
                    text = self._detok(toks, final=True)
                    if (
                        all(is_suggestion_char(ch) for ch in text)
                        and is_consistent(text, katakana)
                        and text != kana
                        and text not in excluded
                        and all(text != f for _, f in finished)
                        and ends_with_okuri(text, okuri)
                    ):
                        finished.append((score, text))
                        finished.sort(key=lambda x: -x[0])
                        del finished[count:]
                    continue
                if len(live) < beam and prefix_ok(self._detok(toks, final=False), katakana):
                    live.append((score, toks))
            if not live:
                break
        return Generation([(t, s) for s, t in finished], time.perf_counter() - t0, steps)
