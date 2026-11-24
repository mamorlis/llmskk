"""辞書にない語の案(単語登録で薄く出す 1 つの案)がどれだけ当たるか、作るのに何 ms かかるかを測る。

    # 辞書にない語の評価セット(make_eval --unknown で作る)
    uv run python -m llmskk_eval.evaluate_suggest --dict dict/SKK-JISYO.L \\
      --model models/zenz-v3.2-small.patched.gguf data/unknown.jsonl
    # 辞書にある語を「辞書になかったら」として試す(make_eval で作った評価セット)
    uv run python -m llmskk_eval.evaluate_suggest --leave-one-out --dict dict/SKK-JISYO.L \\
      --model models/zenz-v3.2-small.patched.gguf data/eval.jsonl

送りありの語(make_eval --okuri)も同じように試せる。読みと送り仮名を続けて生成させ、送り仮名で終わる案の送り仮名の前までを案とする。

    uv run python -m llmskk_eval.evaluate_suggest --leave-one-out --dict dict/SKK-JISYO.L \\
      --model models/zenz-v3.2-small.patched.gguf data/known_okuri.jsonl

場面は 2 つ。「候補なし」は辞書にその読みがなく、すぐ単語登録に入る場合。
「候補を見た後」は辞書の候補をすべて見て(どれも違って)単語登録に入る場合で、見せた候補は案にしない。
--leave-one-out では正解をその読みの辞書の候補から除き、ほかの候補を見せたものとする。

数えるもの: 案を出した割合、出した案が正解だった割合(適合率)、全問に対する正解の割合、生成にかかった時間。
"""

from __future__ import annotations

import argparse
import json
import platform
import re
import sys

from .evaluate import pct
from .scorer import ZenzScorer
from .skkdict import SKKDict
from .suggest import ZenzSuggester, pick

KANJI = re.compile(r"[㐀-鿿々]")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("eval", help="make_eval --unknown(--leave-one-out なら make_eval)で作った JSONL")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(make_eval と同じものを同じ順で)")
    ap.add_argument("--model", required=True)
    ap.add_argument("--leave-one-out", action="store_true", help="辞書にある語の正解を辞書から除いて試す")
    ap.add_argument("--context-chars", type=int, default=40)
    ap.add_argument("--beams", default="1,4", help="試すビーム幅(カンマ区切り。IME は 4)")
    ap.add_argument("--count", type=int, default=1, help="生成して IME に返す案の数(IME と同じ 1。表示する生成結果の数にもなる)")
    ap.add_argument("--free-okuri", action="store_true",
                    help="送りありでも送り仮名で終わらない案を数える(2026-11-24 までの作り方。比べる用)")
    ap.add_argument("--limit", type=int, default=0, help="先頭から何問使うか(0 はすべて)")
    ap.add_argument("--cpu", action="store_true")
    ap.add_argument("--show", type=int, default=15, help="例を何件表示するか")
    ap.add_argument("--json", help="結果の要約を JSON で保存するパス")
    args = ap.parse_args(argv)

    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    scorer = ZenzScorer(args.model, context_chars=args.context_chars, n_gpu_layers=0 if args.cpu else -1)
    suggester = ZenzSuggester(scorer)
    items = [json.loads(l) for l in open(args.eval, encoding="utf-8") if l.strip()]
    if args.limit:
        items = items[: args.limit]
    beams = [int(b) for b in args.beams.split(",")]

    # ウォームアップ
    suggester.generate("駅前の", "きっしょうじ")

    rows = []
    for it in items:
        yomi, gold = it["yomi"], it["gold"]
        # 送りありは yomi が送り仮名を除いた読み、okuri が送り仮名。候補と正解は送り仮名を含まない
        okuri = it.get("okuri") or None
        if args.leave_one_out:
            cands = dic.lookup_okuri(it["midashi"]) if okuri else dic.lookup(yomi)
            shown = [c for c in cands if c != gold]
        else:
            shown = it.get("dict_candidates", [])
        row = {
            "item": it,
            "scene": "候補なし" if not shown else "候補を見た後",
            "kind": "漢字を含む" if KANJI.search(gold) else "カタカナ",
        }
        for b in beams:
            g = suggester.generate(
                it["context"], yomi + (okuri or ""), excluded=[c + (okuri or "") for c in shown], beam=b, count=args.count,
                okuri=None if args.free_okuri else okuri,
            )
            row[b] = {"ms": g.seconds * 1000, "nbest": g.nbest, "word": pick([t for t, _ in g.nbest], yomi, okuri)}
        rows.append(row)
        print(f"\r{len(rows)}/{len(items)}", end="", file=sys.stderr)
    print(file=sys.stderr)

    n = len(rows)
    print(f"問題数: {n}  モデル: {args.model}  文脈: {args.context_chars} 文字")
    print(f"環境: {platform.platform()} / {platform.machine()}  {'CPU' if args.cpu else 'GPU 可'}")
    groups = [("全体", rows)]
    for key in ("scene", "kind"):
        for v in sorted({r[key] for r in rows}):
            groups.append((v, [r for r in rows if r[key] == v]))
    summary = {"n": n, "model": args.model, "platform": platform.platform(), "gpu": not args.cpu, "results": {}}
    for b in beams:
        lat = [r[b]["ms"] for r in rows]
        print(f"\n## ビーム幅 {b}  生成の時間: p50 {pct(lat, 50):.0f} ms / p95 {pct(lat, 95):.0f} ms / 最大 {max(lat):.0f} ms")
        print(f"{'':<12}{'問題数':>6}{'案を出した':>10}{'適合率':>8}{'正解/全問':>10}")
        result = {"latency_ms": {"p50": pct(lat, 50), "p95": pct(lat, 95), "max": max(lat)}}
        for name, rs in groups:
            m = len(rs)
            shown_n = sum(r[b]["word"] is not None for r in rs)
            hit = sum(r[b]["word"] == r["item"]["gold"] for r in rs)
            precision = hit / shown_n if shown_n else 0
            print(f"{name:<12}{m:>6}{shown_n / m:>11.1%}{precision:>9.1%}{hit / m:>10.1%}")
            result[name] = {"n": m, "coverage": shown_n / m, "precision": precision, "accuracy": hit / m}
        summary["results"][f"beam={b}"] = result

    b = beams[-1]
    if args.show > 0:
        for title, cond in (
            ("当たった例", lambda r: r[b]["word"] == r["item"]["gold"]),
            ("外れた案の例", lambda r: r[b]["word"] not in (None, r["item"]["gold"])),
            ("案を出さなかった例", lambda r: r[b]["word"] is None),
        ):
            sel = [r for r in rows if cond(r) and r["kind"] == "漢字を含む"][: args.show]
            if not sel:
                continue
            print(f"\n--- {title}(漢字を含む語、ビーム幅 {b}) ---")
            for r in sel:
                it = r["item"]
                nb = " / ".join(f"{t}({s:.1f})" for t, s in r[b]["nbest"])
                print(f"…{it['context'][-15:]}[{it['yomi']}{'*' + it['okuri'] if it.get('okuri') else ''}] 正解={it['gold']} 案={r[b]['word']}  生成: {nb}")
    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(summary, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
