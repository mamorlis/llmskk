"""zenz(変換特化 GPT-2)で辞書候補を採点する。

プロンプトは「左文脈 + 読み(カタカナ)」で、各候補を続けたときの対数尤度を返す。
プロンプト部分の KV キャッシュは全候補で共有し、候補ごとに巻き戻して評価する。
"""

from __future__ import annotations

import math
import time
from dataclasses import dataclass

import numpy as np
from llama_cpp import Llama

from .skkdict import hira_to_kata

# zenz の区切り文字(Unicode 私用領域)
INPUT = ""
OUTPUT = ""
CONTEXT = ""

FORMATS = {
    # 左文脈を先に置く形。文脈部分を打鍵間で使い回しやすい
    "ctx-first": CONTEXT + "{ctx}" + INPUT + "{kana}" + OUTPUT,
    # 読みを先に置く形
    "input-first": INPUT + "{kana}" + CONTEXT + "{ctx}" + OUTPUT,
}
NO_CONTEXT = INPUT + "{kana}" + OUTPUT


@dataclass
class ScoreResult:
    logprobs: list[float]
    seconds: float


class ZenzScorer:
    def __init__(
        self,
        model_path: str,
        fmt: str = "ctx-first",
        context_chars: int = 40,
        n_threads: int | None = None,
        n_gpu_layers: int = -1,
    ) -> None:
        if fmt not in FORMATS:
            raise ValueError(f"unknown format {fmt!r}; choose from {list(FORMATS)}")
        self.fmt = fmt
        self.context_chars = context_chars
        self.llm = Llama(
            model_path,
            n_ctx=512,
            logits_all=True,
            n_gpu_layers=n_gpu_layers,
            n_threads=n_threads,
            verbose=False,
        )
        eos = self.llm.tokenize("</s>".encode(), add_bos=False, special=True)
        self.eos = eos[0] if len(eos) == 1 else self.llm.token_eos()

    def _tok(self, s: str) -> list[int]:
        return self.llm.tokenize(s.encode(), add_bos=False, special=True)

    def prompt(self, context: str, yomi: str) -> str:
        kana = hira_to_kata(yomi)
        ctx = context[-self.context_chars :] if self.context_chars > 0 else ""
        if not ctx:
            return NO_CONTEXT.format(kana=kana)
        return FORMATS[self.fmt].format(ctx=ctx, kana=kana)

    def score(self, context: str, yomi: str, candidates: list[str]) -> ScoreResult:
        t0 = time.perf_counter()
        llm = self.llm
        p = self._tok(self.prompt(context, yomi))
        llm.reset()
        llm.eval(p)
        out = []
        for cand in candidates:
            c = self._tok(cand) + [self.eos]
            llm.n_tokens = len(p)  # プロンプト直後まで巻き戻す(KV は eval 内で切り詰められる)
            llm.eval(c)
            lp = 0.0
            for i, t in enumerate(c):
                logits = np.asarray(llm.scores[len(p) + i - 1], dtype=np.float64)
                mx = logits.max()
                lp += float(logits[t] - (mx + math.log(np.exp(logits - mx).sum())))
            out.append(lp)
        return ScoreResult(out, time.perf_counter() - t0)


    def score_joint(self, context: str, entries: list[tuple[str, str]]) -> ScoreResult:
        """読みが候補ごとに違うときの採点 (IME の scoreCompletions)。log P(読み, 表記 | 左文脈) を返す。

        プロンプトは「左文脈 + 読みの開始記号」で、各候補は「読み(カタカナ) + 出力の開始記号 + 表記 + 文末記号」を続ける。"""
        t0 = time.perf_counter()
        llm = self.llm
        ctx = context[-self.context_chars :] if self.context_chars > 0 else ""
        p = self._tok(CONTEXT + ctx + INPUT if ctx else INPUT)
        llm.reset()
        llm.eval(p)
        out = []
        for yomi, word in entries:
            c = self._tok(hira_to_kata(yomi) + OUTPUT + word) + [self.eos]
            llm.n_tokens = len(p)
            llm.eval(c)
            lp = 0.0
            for i, t in enumerate(c):
                logits = np.asarray(llm.scores[len(p) + i - 1], dtype=np.float64)
                mx = logits.max()
                lp += float(logits[t] - (mx + math.log(np.exp(logits - mx).sum())))
            out.append(lp)
        return ScoreResult(out, time.perf_counter() - t0)


def dict_prior(rank: int) -> float:
    """辞書内の順位から作る事前スコア(log スケール)。"""
    return -math.log(rank + 1)


def combine(lm: list[float], beta: float) -> list[float]:
    return [s + beta * dict_prior(r) for r, s in enumerate(lm)]
