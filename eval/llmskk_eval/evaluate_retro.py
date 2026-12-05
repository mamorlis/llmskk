"""あとから変換(英数モードで打ったローマ字をあとから C-j で変換する)の文ごとの変換の正解率とレイテンシを測る。

評価セットは make_eval --sentences で作る(句点までの「文」と、読点か句点までの「節」)。

    uv run python -m llmskk_eval.make_eval --sentences --dict dict/SKK-JISYO.L notes/*.md > data/sentences.jsonl
    uv run python -m llmskk_eval.evaluate_retro --model models/zenz-v3.2-small.patched.gguf data/sentences.jsonl --limit 500

やり方(`retro.py`):

- greedy: IME の ZenzScorer.convert(ライブ変換と同じ、制約なしの貪欲 + 読みとの照合)
- greedy-noctx: greedy で左文脈を渡さない
- constrained: 読みと合わなくなるトークンを飛ばす貪欲
- beam: constrained と同じ制約のビームサーチ(上位 4 つ。もう一度 C-j で出す候補)

数える値:

- 一致: 変換結果が正解の表記と同じ
- 文字正解率: 1 - 編集距離 / 正解の文字数。変換できなかった(読みと合わない、長すぎる)ときは読みのひらがなで数える
  (IME は変換できなければひらがなにする)
- 失敗: 変換できなかった割合
- 上位 4 つに正解: beam で、もう一度 C-j を押したときの候補に正解があるか
- レイテンシ: 1 問の変換にかかった時間(このマシンの CPU / GPU での値。Mac の Metal とは違う)
"""

from __future__ import annotations

import argparse
import json
import random
import statistics
from pathlib import Path

from .retro import SentenceConverter
from .scorer import ZenzScorer

METHODS = ["greedy", "greedy-noctx", "constrained", "beam"]
BUCKETS = [(1, 10), (11, 20), (21, 40), (41, 1000)]


def edit_distance(a: str, b: str) -> int:
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def kana_length(yomi: str) -> int:
    return len(yomi.replace("、", "").replace("。", ""))


def percentile(xs: list[float], q: float) -> float:
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(q * (len(xs) - 1))))]


def run(converter: SentenceConverter, method: str, item: dict) -> tuple[list[str], float]:
    context, yomi = item["context"], item["yomi"]
    if method == "greedy":
        c = converter.greedy(context, yomi)
    elif method == "greedy-noctx":
        c = converter.greedy("", yomi)
    elif method == "constrained":
        c = converter.constrained(context, yomi)
    elif method == "beam":
        c = converter.beam(context, yomi)
    else:
        raise ValueError(method)
    return c.nbest, c.seconds


def summarize(rows: list[dict]) -> dict:
    n = len(rows)
    out = {
        "n": n,
        "exact": sum(r["exact"] for r in rows) / n,
        "char_accuracy": statistics.mean(r["char_accuracy"] for r in rows),
        "failed": sum(r["failed"] for r in rows) / n,
        "p50_ms": percentile([r["seconds"] for r in rows], 0.5) * 1000,
        "p95_ms": percentile([r["seconds"] for r in rows], 0.95) * 1000,
        "max_ms": max(r["seconds"] for r in rows) * 1000,
    }
    if any("oracle" in r for r in rows):
        out["oracle"] = sum(r.get("oracle", False) for r in rows) / n
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("data", help="make_eval --sentences の評価セット")
    ap.add_argument("--model", required=True, help="zenz の gguf(scripts/fetch_models.sh で作ったもの)")
    ap.add_argument("--limit", type=int, default=500, help="文・節それぞれ無作為に使う問題数(0 は全部)")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--context-chars", type=int, default=40, help="左文脈の文字数(IME の contextLength)")
    ap.add_argument("--methods", default="greedy,greedy-noctx,constrained,beam", help=f"カンマ区切り({', '.join(METHODS)})")
    ap.add_argument("--threads", type=int, default=None)
    ap.add_argument("--json", help="1 問ごとの結果を書き出すファイル")
    args = ap.parse_args(argv)

    methods = [m for m in args.methods.split(",") if m]
    for m in methods:
        if m not in METHODS:
            ap.error(f"不明なやり方: {m}")
    items = [json.loads(line) for line in Path(args.data).read_text(encoding="utf-8").splitlines() if line.strip()]
    rng = random.Random(args.seed)
    chosen = []
    for unit in ("sentence", "clause"):
        pool = [it for it in items if it["unit"] == unit]
        if args.limit and len(pool) > args.limit:
            pool = rng.sample(pool, args.limit)
        chosen.extend(pool)

    scorer = ZenzScorer(args.model, context_chars=args.context_chars, n_threads=args.threads)
    converter = SentenceConverter(scorer)
    converter.greedy("", "てすと")  # 読み込み直後の 1 回目は遅いので数えない

    results = []
    for i, item in enumerate(chosen):
        gold, yomi = item["gold"], item["yomi"]
        row = {"unit": item["unit"], "context": item["context"], "yomi": yomi, "gold": gold, "kana": kana_length(yomi)}
        for m in methods:
            nbest, seconds = run(converter, m, item)
            text = nbest[0] if nbest else yomi
            row[m] = {
                "text": nbest[0] if nbest else None,
                "nbest": nbest,
                "exact": text == gold,
                "char_accuracy": max(0.0, 1 - edit_distance(text, gold) / len(gold)),
                "failed": not nbest,
                "seconds": seconds,
            }
            if m == "beam":
                row[m]["oracle"] = gold in nbest
        results.append(row)
        if (i + 1) % 100 == 0:
            print(f"{i + 1}/{len(chosen)}", flush=True)

    labels = {"sentence": "文(句点まで)", "clause": "節(読点か句点まで)"}
    for unit in ("sentence", "clause"):
        rows = [r for r in results if r["unit"] == unit]
        if not rows:
            continue
        print(f"\n## {labels[unit]} {len(rows)} 問(読みの中央値 {statistics.median(r['kana'] for r in rows):.0f} 字)")
        print("| やり方 | 一致 | 文字正解率 | 失敗 | 上位 4 つに正解 | p50 | p95 | 最大 |")
        print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
        for m in methods:
            s = summarize([r[m] for r in rows])
            oracle = f"{s['oracle']:.1%}" if "oracle" in s else "-"
            print(f"| {m} | {s['exact']:.1%} | {s['char_accuracy']:.1%} | {s['failed']:.1%} | {oracle} "
                  f"| {s['p50_ms']:.0f} ms | {s['p95_ms']:.0f} ms | {s['max_ms']:.0f} ms |")
        print("\n読みの長さ別の一致(" + methods[0] + ")")
        for lo, hi in BUCKETS:
            b = [r for r in rows if lo <= r["kana"] <= hi]
            if b:
                s = summarize([r[methods[0]] for r in b])
                print(f"- {lo}〜{hi if hi < 1000 else ''} 字: {len(b)} 問、一致 {s['exact']:.1%}、文字正解率 {s['char_accuracy']:.1%}、"
                      f"失敗 {s['failed']:.1%}、p95 {s['p95_ms']:.0f} ms")
    if args.json:
        Path(args.json).write_text(json.dumps(results, ensure_ascii=False, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main()
