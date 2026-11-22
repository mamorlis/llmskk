"""1 問だけ試す: 左文脈と読みを渡すと、辞書順と LLM 並べ替えの結果を並べて表示する。

    uv run python -m llmskk_eval.rerank --dict SKK-JISYO.L --model models/zenz-v3.2-small.patched.gguf "自動販売機に" こうか
"""

from __future__ import annotations

import argparse

from .scorer import ZenzScorer, combine
from .skkdict import SKKDict


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("context", help="左文脈(空文字でもよい)")
    ap.add_argument("yomi", help="読み(ひらがな、送りなし)")
    ap.add_argument("--dict", action="append", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--format", default="ctx-first", choices=["ctx-first", "input-first"])
    ap.add_argument("--beta", type=float, default=1.0, help="辞書順の重み")
    ap.add_argument("--max-candidates", type=int, default=20)
    ap.add_argument("--cpu", action="store_true")
    args = ap.parse_args(argv)

    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    cands = dic.lookup(args.yomi)[: args.max_candidates]
    if not cands:
        raise SystemExit(f"辞書に「{args.yomi}」がありません")
    scorer = ZenzScorer(args.model, fmt=args.format, n_gpu_layers=0 if args.cpu else -1)
    res = scorer.score(args.context, args.yomi, cands)
    scores = combine(res.logprobs, args.beta)
    ranked = sorted(zip(scores, res.logprobs, cands), key=lambda x: -x[0])
    print(f"辞書順: {' / '.join(cands)}")
    print(f"並べ替え後(β={args.beta}, {res.seconds * 1000:.1f} ms):")
    for s, lp, c in ranked:
        print(f"  {c}\t総合 {s:7.2f}\tLLM {lp:7.2f}")


if __name__ == "__main__":
    main()
