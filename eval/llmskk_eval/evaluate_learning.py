"""ユーザー辞書の学習と文脈変換を組み合わせたときの、第 1 候補の正解率と採点レイテンシを比べる。

評価セットの問題を文章の順に解き、毎回正解を選んだものとしてユーザー辞書に入れる
(SKK と同じく、選んだ候補はその読みの候補の先頭に来る)。ユーザー辞書は空から始める。
並べ方ごとに、第 1 候補の正解率を「初めて変換する読み」「前回と同じ語を選ぶ読み」「前回と違う語を選ぶ読み」に分けて出す。

    uv run python -m llmskk_eval.evaluate_learning --dict dict/SKK-JISYO.L \\
      --model models/zenz-v3.2-small.patched.gguf data/eval.jsonl

評価セットは make_eval を --limit なしで作ったもの(文章の順に並んだもの)を使う。
make_eval の --limit は無作為に抜き出すので順序が崩れ、学習の効果を測れない。問題を減らすときはこちらの --limit で先頭から使う。

並べ方(IME の ime/macSKK/CandidateRanker.swift と同じ規則):

- dict: 辞書順(学習なし)
- skk: 標準の SKK。ユーザー辞書の候補を最後に選んだ順に先頭に置く(言語モデルなし)
- llm: 文脈変換のみ(学習なし)
- bonus: 学習 + 文脈変換。左文脈があればユーザー辞書の候補も加点して並べ替え、なければ先頭に並ぶユーザー辞書の候補を固定する(2026-12-03 までの IME)
- pin1: 学習 + 文脈変換。前回選んだ候補(ユーザー辞書の先頭)はいつも先頭に固定し、残りを加点して並べ替える。左文脈がなければ bonus と同じ(今の IME)
- pinall: 学習 + 文脈変換。ユーザー辞書の候補はすべて学習済みの順のまま固定し、辞書の候補だけを並べ替える(参考。第 1 候補は pin1 と必ず同じ)

採点レイテンシは bonus と pin1 の採点範囲を 1 問ごとに交互の順で測る。採点する候補が 1 個以下になるときは IME と同じく採点せず、0 ms として数える。
"""

from __future__ import annotations

import argparse
import json
import platform
import statistics
import sys
import time

from .evaluate import pct, rank_of
from .scorer import ZenzScorer, dict_prior
from .skkdict import SKKDict

POLICIES = ["dict", "skk", "llm", "bonus", "pin1", "pinall"]
LABELS = {
    "dict": "辞書順(学習なし)",
    "skk": "SKK の学習のみ",
    "llm": "文脈変換のみ(学習なし)",
    "bonus": "学習+文脈 加点のみ",
    "pin1": "学習+文脈 前回を固定",
    "pinall": "学習+文脈 学習を全部固定",
}
KINDS = ["new", "same", "diff"]
KIND_LABELS = {"new": "初めての読み", "same": "前回と同じ語", "diff": "前回と違う語"}


def leading(cands: list[str], user: set[str]) -> int:
    n = 0
    for c in cands:
        if c not in user:
            break
        n += 1
    return n


def protected_count(policy: str, cands: list[str], user: set[str], has_context: bool) -> int:
    """IME の CandidateRanker.protectedCount に当たるもの。並べ替えずに先頭に置く候補の数"""
    if policy == "pinall" or not has_context:
        return leading(cands, user)
    if policy == "pin1":
        return 1 if cands and cands[0] in user else 0
    return 0  # bonus


def rerank(cands, start, logprob, beta, user, bonus, max_candidates):
    """IME の RerankPolicy.rerank と同じ。辞書順の事前スコアは採点範囲の中での順位から作る"""
    rng = cands[start : start + max_candidates]
    if len(rng) < 2:
        return list(cands)
    scored = [
        (logprob[c] + beta * dict_prior(r) + (bonus if c in user else 0.0), r, c) for r, c in enumerate(rng)
    ]
    scored.sort(key=lambda x: (-x[0], x[1]))
    return cands[:start] + [c for _, _, c in scored] + cands[start + max_candidates :]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("eval", help="make_eval で(--limit なしで)作った JSONL")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(make_eval と同じものを同じ順で)")
    ap.add_argument("--model", required=True, help="zenz の gguf(scripts/fetch_models.sh で用意)")
    ap.add_argument("--context-chars", type=int, default=40, help="LLM に渡す左文脈の文字数(IME は 40)")
    ap.add_argument("--max-candidates", type=int, default=20, help="LLM で採点する候補の上限(IME は 20)")
    ap.add_argument("--beta", type=float, default=0.5, help="辞書順の重み(IME は 0.5)")
    ap.add_argument("--bonus", type=float, default=2.0, help="ユーザー辞書の候補への加点(IME は 2.0)")
    ap.add_argument("--limit", type=int, default=0, help="先頭から何問を使うか(0 は全部)")
    ap.add_argument("--cpu", action="store_true", help="GPU(Metal)を使わない")
    ap.add_argument("--show", type=int, default=0, help="前回と違う語で pin1 が外した例を何件表示するか")
    ap.add_argument("--json", help="結果の要約を JSON で保存するパス")
    args = ap.parse_args(argv)

    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    scorer = ZenzScorer(args.model, context_chars=args.context_chars, n_gpu_layers=0 if args.cpu else -1)
    items = [json.loads(l) for l in open(args.eval, encoding="utf-8") if l.strip()]
    if args.limit:
        items = items[: args.limit]

    scorer.score("今日は", "てんき", ["天気", "転機", "電気"])  # ウォームアップ

    userdict: dict[str, list[str]] = {}  # 読み → 候補(最後に選んだものが先頭)
    hits = {p: {k: 0 for k in KINDS} for p in POLICIES}
    rr = {p: 0.0 for p in POLICIES}
    counts = {k: 0 for k in KINDS}
    latency = {"bonus": [], "pin1": []}
    skipped = {"bonus": 0, "pin1": 0}
    misses = []
    n = 0
    for idx, it in enumerate(items):
        yomi, gold, context = it["yomi"], it["gold"], it["context"]
        sys_cands = dic.lookup(yomi)
        if gold not in sys_cands:
            continue
        learned = userdict.get(yomi, [])
        user = set(learned)
        merged = learned + [c for c in sys_cands if c not in user]
        has_context = bool(context[-args.context_chars :]) if args.context_chars > 0 else False
        kind = "new" if not learned else ("same" if learned[0] == gold else "diff")
        counts[kind] += 1
        n += 1

        logprob: dict[str, float] = {}

        def score(cands, timed_as=None):
            todo = [c for c in cands if c not in logprob] if timed_as is None else cands
            if not todo:
                return
            t0 = time.perf_counter()
            res = scorer.score(context, yomi, todo)
            if timed_as is not None:
                latency[timed_as].append((time.perf_counter() - t0) * 1000)
            logprob.update(zip(todo, res.logprobs))

        starts = {p: protected_count(p, merged, user, has_context) for p in ("bonus", "pin1", "pinall")}
        # bonus と pin1 の採点範囲を交互の順で測る(同じプロセスで交互に測らないとぶれが大きい)
        timed = ["bonus", "pin1"] if idx % 2 == 0 else ["pin1", "bonus"]
        for p in timed:
            rng = merged[starts[p] : starts[p] + args.max_candidates]
            if len(rng) >= 2:
                score(rng, timed_as=p)
            else:
                skipped[p] += 1
                latency[p].append(0.0)  # IME は採点しないので待ち時間はない
        score(sys_cands[: args.max_candidates])  # llm
        score(merged[starts["pinall"] : starts["pinall"] + args.max_candidates])

        orders = {
            "dict": sys_cands,
            "skk": merged,
            "llm": rerank(sys_cands, 0, logprob, args.beta, set(), 0.0, args.max_candidates),
        }
        for p in ("bonus", "pin1", "pinall"):
            orders[p] = rerank(merged, starts[p], logprob, args.beta, user, args.bonus, args.max_candidates)
        for p, order in orders.items():
            r = rank_of(order, gold)
            hits[p][kind] += r == 0
            rr[p] += 1 / (r + 1)
        if kind == "diff" and orders["pin1"][0] != gold:
            misses.append((it, orders["pin1"][0], orders["bonus"][0]))

        # 正解を選んだものとしてユーザー辞書に入れる(その読みの先頭へ)
        userdict[yomi] = [gold] + [c for c in learned if c != gold]

    if n == 0:
        sys.exit("評価できる問題がありません(辞書が make_eval と同じか確認してください)")

    print(f"問題数: {n}(初めての読み {counts['new']} / 前回と同じ語 {counts['same']} / 前回と違う語 {counts['diff']})")
    print(f"モデル: {args.model}  文脈: {args.context_chars} 文字  β={args.beta}  加点={args.bonus}")
    print(f"環境: {platform.platform()} / {platform.machine()}  {'CPU' if args.cpu else 'GPU 可'}")
    print()
    header = f"{'並べ方':<22}{'全体':>8}" + "".join(f"{KIND_LABELS[k]:>12}" for k in KINDS) + f"{'MRR':>8}"
    print(header)
    for p in POLICIES:
        total = sum(hits[p].values())
        row = f"{LABELS[p]:<22}{total / n:>9.1%}"
        for k in KINDS:
            row += f"{(hits[p][k] / counts[k]) if counts[k] else float('nan'):>14.1%}"
        print(row + f"{rr[p] / n:>9.3f}")
    print()
    for p in ("bonus", "pin1"):
        xs = latency[p]
        print(
            f"採点レイテンシ {LABELS[p]}: p50 {pct(xs, 50):.1f} ms / p95 {pct(xs, 95):.1f} ms / 最大 {max(xs):.1f} ms"
            f"  平均 {statistics.mean(xs):.1f} ms(採点しない {skipped[p]} 問を 0 ms として含む)"
        )

    if args.show > 0 and misses:
        print(f"\n--- 前回と違う語で、前回を固定したために外した例(全 {len(misses)} 問) ---")
        for it, pin1, bonus in misses[: args.show]:
            print(f"…{it['context'][-20:]}[{it['yomi']}] 正解={it['gold']} 前回を固定={pin1} 加点のみ={bonus}")

    if args.json:
        summary = {
            "n": n,
            "counts": counts,
            "model": args.model,
            "context_chars": args.context_chars,
            "beta": args.beta,
            "bonus": args.bonus,
            "platform": platform.platform(),
            "gpu": not args.cpu,
            "top1": {p: sum(hits[p].values()) / n for p in POLICIES},
            "top1_by_kind": {p: {k: hits[p][k] / counts[k] if counts[k] else None for k in KINDS} for p in POLICIES},
            "mrr": {p: rr[p] / n for p in POLICIES},
            "latency_ms": {
                p: {"p50": pct(latency[p], 50), "p95": pct(latency[p], 95), "max": max(latency[p]),
                    "mean": statistics.mean(latency[p]), "skipped": skipped[p]}
                for p in ("bonus", "pin1")
            },
        }
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(summary, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
