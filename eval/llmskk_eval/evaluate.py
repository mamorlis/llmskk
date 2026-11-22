"""評価セットで「辞書順」と「LLM 並べ替え」を比べ、正解率とレイテンシを出す。

    uv run python -m llmskk_eval.evaluate --dict SKK-JISYO.L --model models/zenz-v3.2-small.patched.gguf data/eval.jsonl
"""

from __future__ import annotations

import argparse
import json
import platform
import statistics
import sys

from .scorer import ZenzScorer, combine
from .skkdict import SKKDict

BETAS = [0.0, 0.5, 1.0, 2.0, 4.0]


def rank_of(order: list[str], gold: str) -> int:
    return order.index(gold) if gold in order else len(order)


def pct(xs, q):
    xs = sorted(xs)
    if not xs:
        return float("nan")
    k = min(len(xs) - 1, max(0, round(q / 100 * (len(xs) - 1))))
    return xs[k]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("eval", help="make_eval で作った JSONL")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(make_eval と同じものを同じ順で)")
    ap.add_argument("--model", required=True, help="zenz の gguf(scripts/fetch_models.sh で用意)")
    ap.add_argument("--format", default="ctx-first", choices=["ctx-first", "input-first"])
    ap.add_argument("--context-chars", type=int, default=40, help="LLM に渡す左文脈の文字数(0 で文脈なし)")
    ap.add_argument("--max-candidates", type=int, default=20, help="LLM で採点する辞書候補の上限")
    ap.add_argument("--cpu", action="store_true", help="GPU(Metal)を使わない")
    ap.add_argument("--show", type=int, default=10, help="改善・悪化の例を何件ずつ表示するか")
    ap.add_argument("--json", help="結果の要約を JSON で保存するパス")
    args = ap.parse_args(argv)

    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    scorer = ZenzScorer(
        args.model, fmt=args.format, context_chars=args.context_chars, n_gpu_layers=0 if args.cpu else -1
    )
    items = [json.loads(l) for l in open(args.eval, encoding="utf-8") if l.strip()]

    # ウォームアップ(初回のメモリ確保やシェーダのコンパイルを計測から外す)
    scorer.score("今日は", "てんき", ["天気", "転機", "電気"])

    hits = {"dict": 0, **{f"beta={b}": 0 for b in BETAS}}
    rr = {k: 0.0 for k in hits}
    latencies = []
    per_item = []
    for it in items:
        cands = dic.lookup(it["yomi"])
        if it["gold"] not in cands:
            continue
        head, tail = cands[: args.max_candidates], cands[args.max_candidates :]
        res = scorer.score(it["context"], it["yomi"], head)
        latencies.append(res.seconds * 1000)
        orders = {"dict": cands}
        for b in BETAS:
            s = combine(res.logprobs, b)
            orders[f"beta={b}"] = [c for _, c in sorted(zip(s, head), key=lambda x: -x[0])] + tail
        row = {"item": it, "n": len(head), "ms": res.seconds * 1000}
        for k, order in orders.items():
            r = rank_of(order, it["gold"])
            hits[k] += r == 0
            rr[k] += 1 / (r + 1)
            row[k] = order[0]
        per_item.append(row)

    n = len(per_item)
    if n == 0:
        sys.exit("評価できる問題がありません(辞書が make_eval と同じか確認してください)")
    best = max(BETAS, key=lambda b: hits[f"beta={b}"])
    bk = f"beta={best}"
    improved = [r for r in per_item if r["dict"] != r["item"]["gold"] and r[bk] == r["item"]["gold"]]
    regressed = [r for r in per_item if r["dict"] == r["item"]["gold"] and r[bk] != r["item"]["gold"]]

    print(f"問題数: {n}  モデル: {args.model}  形式: {args.format}  文脈: {args.context_chars} 文字")
    print(f"環境: {platform.platform()} / {platform.machine()}  {'CPU' if args.cpu else 'GPU 可'}")
    print()
    print(f"{'並べ方':<12}{'第1候補の正解率':>16}{'MRR':>8}")
    for k in hits:
        label = "辞書順" if k == "dict" else ("LLM のみ" if k == "beta=0.0" else f"LLM+辞書 {k}")
        print(f"{label:<14}{hits[k] / n:>14.1%}{rr[k] / n:>10.3f}")
    print()
    print(f"最良の β={best}: 改善 {len(improved)} 問 / 悪化 {len(regressed)} 問")
    print(
        f"採点レイテンシ(1 問あたり): p50 {pct(latencies, 50):.1f} ms / p95 {pct(latencies, 95):.1f} ms"
        f" / 最大 {max(latencies):.1f} ms  (候補数 平均 {statistics.mean(r['n'] for r in per_item):.1f})"
    )
    print("目安(設計書 P0 の合格条件): LLM 並べ替えの正解率が辞書順より明確に高く、p95 が 50 ms 以内")

    def show(title, rows):
        if not rows or args.show <= 0:
            return
        print(f"\n--- {title} ---")
        for r in rows[: args.show]:
            it = r["item"]
            print(f"…{it['context'][-20:]}[{it['yomi']}] 正解={it['gold']} 辞書順={r['dict']} LLM={r[bk]}")

    show("LLM で正解になった例", improved)
    show("LLM で間違えるようになった例", regressed)

    if args.json:
        summary = {
            "n": n,
            "model": args.model,
            "format": args.format,
            "context_chars": args.context_chars,
            "platform": platform.platform(),
            "gpu": not args.cpu,
            "top1": {k: hits[k] / n for k in hits},
            "mrr": {k: rr[k] / n for k in rr},
            "best_beta": best,
            "improved": len(improved),
            "regressed": len(regressed),
            "latency_ms": {"p50": pct(latencies, 50), "p95": pct(latencies, 95), "max": max(latencies)},
        }
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(summary, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
