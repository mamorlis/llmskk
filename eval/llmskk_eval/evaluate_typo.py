"""変換で打ち間違いを直す(IME の設定「変換で打ち間違いを直す」)が、どれだけ直せて、どれだけ余計に出るかを測る。

IME はスペースで変換したときに候補がない(または候補を最後まで見た)とき、単語登録に入る前に、
▽で打った打鍵を 1 か所直した読み(隣のキー・打ち漏らし・余計な 1 打・2 打の入れ替え)のうち辞書の見出しになるものを探し、
その候補を zenz で採点して 1 つだけ ▼ に出す。

- 打ち間違い: 評価セットの語の読みを、打鍵を 1 か所間違えて打つ(送りありは送り仮名の前で間違える)。
  間違えた読みに候補がなければ(すぐ単語登録に入るところ)、出した 1 つが正解の語かを見る。
  間違えた読みにも候補があれば、それを全部見たあと(見た候補は出さない)に出した 1 つが正解の語かを見る。
- 余計に出る: 辞書にない語(make_eval --unknown)を正しく打ったとき、何かを出してしまうか(単語登録までスペースが 1 回増える)。

    uv run python -m llmskk_eval.make_eval --min-candidates 1 --dict dict/SKK-JISYO.L notes/*.txt > data/words.jsonl
    uv run python -m llmskk_eval.make_eval --okuri --min-candidates 1 --dict dict/SKK-JISYO.L notes/*.txt > data/okuri.jsonl
    uv run python -m llmskk_eval.make_eval --unknown --min-candidates 0 --dict dict/SKK-JISYO.L notes/*.txt > data/unknown.jsonl
    uv run python -m llmskk_eval.evaluate_typo --model models/zenz-v3.2-small.patched.gguf --dict dict/SKK-JISYO.L \\
        --words data/words.jsonl --okuri data/okuri.jsonl --unknown data/unknown.jsonl --limit 1000

打鍵は読みのかなをいちばん短いローマ字に戻したもの(し は si)。ローマ字かな変換ルールは IME と同じファイルを読む。
ユーザー辞書は使わない(辞書の候補だけ)。
"""

from __future__ import annotations

import argparse
import json
import random
import statistics
from collections import Counter
from pathlib import Path

from . import fuzzy
from .evaluate_fuzzy import DEFAULT_KANA_RULE, KIND_LABELS, KINDS, make_typo
from .fuzzy import KanaRule
from .skkdict import SKKDict


def load(path: str | None, limit: int, rng: random.Random) -> list[dict]:
    if not path:
        return []
    items = [json.loads(line) for line in Path(path).read_text(encoding="utf-8").splitlines() if line.strip()]
    if limit and len(items) > limit:
        items = rng.sample(items, limit)
    return items


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--model", help="zenz の gguf(scripts/fetch_models.sh で作ったもの)。--no-model では要らない")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(複数指定可、先が優先)")
    ap.add_argument("--words", help="送りなしの評価セット(make_eval)")
    ap.add_argument("--okuri", help="送りありの評価セット(make_eval --okuri)")
    ap.add_argument("--unknown", help="辞書にない語の評価セット(make_eval --unknown)")
    ap.add_argument("--kana-rule", default=str(DEFAULT_KANA_RULE))
    ap.add_argument("--limit", type=int, default=0, help="評価セットごとに無作為に使う問題数(0 は全部)")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--context-chars", type=int, default=40)
    ap.add_argument("--beta", type=float, default=0.5, help="辞書内順位の事前スコアの重み(IME の RerankPolicy.beta)")
    ap.add_argument("--min-keys", type=int, default=fuzzy.CORRECTION_MINIMUM_KEY_COUNT, help="これより少ない打鍵では直さない")
    ap.add_argument("--min-length", type=int, default=fuzzy.CORRECTION_MINIMUM_YOMI_LENGTH,
                    help="直した読みの最小の文字数(送りありは送り仮名の前)")
    ap.add_argument("--okuri-min-keys", type=int, default=fuzzy.CORRECTION_OKURI_MINIMUM_KEY_COUNT,
                    help="送りありで、送り仮名の前の打鍵がこれより少なければ直さない")
    ap.add_argument("--okuri-min-length", type=int, default=fuzzy.CORRECTION_OKURI_MINIMUM_YOMI_LENGTH,
                    help="送りありで、直した読み(送り仮名の前)の最小の文字数")
    ap.add_argument("--no-convert-baseline", action="store_true",
                    help="打った読みを zenz で変換したもの(ライブ変換と同じ貪欲生成)とは比べない(カタカナ・ひらがなとだけ比べる)")
    ap.add_argument("--margin", type=float, default=fuzzy.BASELINE_MARGIN,
                    help="直した候補が打った読みのままのものより、対数尤度でどれだけ高ければ出すか")
    ap.add_argument("--no-model", action="store_true", help="採点せずに先頭(順位と読みの順)を出す")
    ap.add_argument("--no-baseline", action="store_true",
                    help="打った読みをそのままカタカナ・ひらがなにしたものと比べない(いちばんよい直した候補をいつも出す)")
    ap.add_argument("--show", type=int, default=8)
    ap.add_argument("--json", help="要約を保存するファイル")
    ap.add_argument("--dump", help="問題ごとの候補と対数尤度を JSON Lines で保存するファイル(しきい値を調べる用)")
    args = ap.parse_args(argv)
    if not args.model and not args.no_model:
        ap.error("--model か --no-model が要ります")

    rule = KanaRule.load(args.kana_rule)
    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    rng = random.Random(args.seed)
    scorer = None
    if not args.no_model:
        from .scorer import ZenzScorer

        scorer = ZenzScorer(args.model, context_chars=args.context_chars)
    suggester = None
    if scorer and not args.no_convert_baseline:
        from .suggest import ZenzSuggester

        suggester = ZenzSuggester(scorer)

    def greedy_convert(context: str, kana: str) -> str:
        """IME の ZenzScorer.convert と同じ貪欲生成"""
        import numpy as np

        suggester.llm.reset()
        suggester._prompt = scorer._tok(scorer.prompt(context, kana))
        suggester.llm.eval(suggester._prompt)
        tokens: tuple[int, ...] = ()
        for _ in range(len(kana) + 8):
            t = int(np.argmax(suggester._logprobs(tokens)))
            if t in suggester._eog:
                break
            tokens += (t,)
        return suggester._detok(tokens, final=True)

    dump = open(args.dump, "w", encoding="utf-8") if args.dump else None
    last = {}

    def correct(context: str, keys: str, typed: str, okuri_consonant: str, okuri: str, excluded):
        """IME と同じく直した候補を集めて 1 つ選ぶ。(選んだ (読み, 表記) か None, 候補, 採点の秒数)"""
        lookup = dic.lookup_okuri if okuri_consonant else dic.lookup
        entries = fuzzy.correction_entries(keys, typed, rule, lookup, okuri_consonant, excluded,
                                           args.okuri_min_keys if okuri_consonant else args.min_keys,
                                           args.okuri_min_length if okuri_consonant else args.min_length)
        if not entries:
            return None, entries, 0.0
        if not scorer:
            return entries[0][:2], entries, 0.0
        baseline = [] if args.no_baseline else [w + okuri for w in fuzzy.baseline_words(typed)]
        if suggester and baseline:
            converted = greedy_convert(context, typed + okuri)
            if converted and converted not in baseline:
                baseline.append(converted)
        scored = [(y + okuri, w + okuri) for y, w, _ in entries] + [(typed + okuri, w) for w in baseline]
        result = scorer.score_joint(context, scored)
        last.update(context=context[-args.context_chars:], keys=keys, typed=typed, okuri=okuri, entries=entries,
                    scores=result.logprobs, baseline=baseline)
        i = fuzzy.pick_correction(entries, result.logprobs, len(baseline), args.beta, args.margin)
        return (entries[i][:2] if i is not None else None), entries, result.seconds

    summary = {}
    times = []
    for label, path, is_okuri in [("送りなし", args.words, False), ("送りあり", args.okuri, True)]:
        items = load(path, args.limit, rng)
        if not items:
            continue
        c = Counter()
        by_kind = {k: Counter() for k in KINDS}
        examples = {"fixed": [], "wrong": []}
        for it in items:
            yomi, gold = it["yomi"], it["gold"]
            okuri = it.get("okuri", "") if is_okuri else ""
            consonant = it["midashi"][len(yomi):] if is_okuri else ""
            lookup = dic.lookup_okuri if is_okuri else dic.lookup
            keys = rule.keys_of(yomi)
            if not keys or rule.yomi(keys) != yomi or gold not in lookup(yomi + consonant):
                continue
            made = make_typo(keys, rng)
            if not made:
                continue
            t, kind, _ = made
            c["n"] += 1
            by_kind[kind]["n"] += 1
            typed = rule.yomi(t)
            if typed == yomi:
                c["same"] += 1
                by_kind[kind]["same"] += 1
                continue
            shown = lookup(typed + consonant)
            case = "listed" if shown else "empty"
            if gold in shown:
                c["direct"] += 1  # 間違えた読みでも正解の語が出る
                continue
            c[case] += 1
            by_kind[kind][case] += 1
            last.clear()
            picked, entries, seconds = correct(it["context"], t, typed, consonant, okuri, shown)
            if dump and last:
                dump.write(json.dumps({"set": label, "case": case, "kind": kind, "gold": [yomi, gold], **last},
                                      ensure_ascii=False) + "\n")
            if seconds:
                times.append((seconds, len(entries)))
            if not entries:
                c[case + "_none"] += 1
                continue
            if any(y == yomi and w == gold for y, w, _ in entries):
                c[case + "_oracle"] += 1
            if picked is None:
                c[case + "_none"] += 1
                c[case + "_suppressed"] += 1
                continue
            if picked == (yomi, gold):
                c[case + "_hit"] += 1
                by_kind[kind][case + "_hit"] += 1
                if len(examples["fixed"]) < args.show:
                    examples["fixed"].append(f"{t} ({typed}{okuri}) → {picked[1]}{okuri} ({picked[0]}{okuri})  候補 {len(entries)}")
            else:
                c[case + "_wrong"] += 1
                if len(examples["wrong"]) < args.show:
                    examples["wrong"].append(f"{t} ({typed}{okuri}) → {picked[1]}{okuri} ({picked[0]}{okuri})  正解 {gold}{okuri} ({yomi}{okuri})")
        summary[label] = {"all": dict(c), "by_kind": {k: dict(v) for k, v in by_kind.items()}}

        def pct(a, b):
            return f"{100 * a / b:.1f}%" if b else "-"

        n = c["n"]
        changed = n - c["same"]
        print(f"\n{label}: 打ち間違い {n} 問(読みが変わらない {c['same']}、間違えた読みでも正解の語が出る {c['direct']})")
        for case, desc in [("empty", "間違えた読みに候補がない(すぐ単語登録に入るところ)"),
                           ("listed", "間違えた読みにも候補がある(最後まで見たあと)")]:
            m = c[case]
            print(f"  {desc}: {m} 問({pct(m, changed)})")
            print(f"    正解の語を出した {pct(c[case + '_hit'], m)}、ほかの語を出した {pct(c[case + '_wrong'], m)}、"
                  f"何も出さない {pct(c[case + '_none'], m)}(うち打った読みのほうがもっともらしい {pct(c[case + '_suppressed'], m)})"
                  f"、正解が直した候補にあった {pct(c[case + '_oracle'], m)}")
        print("  間違え方ごと(候補がないときに正解の語を出した割合):")
        for k in KINDS:
            b = by_kind[k]
            print(f"    {KIND_LABELS[k]}: {b['empty']} 問 {pct(b['empty_hit'], b['empty'])}")
        for key, title in [("fixed", "直せた例"), ("wrong", "ほかの語を出した例")]:
            if examples[key]:
                print(f"  {title}:")
                for e in examples[key]:
                    print(f"    {e}")

    unknown = load(args.unknown, args.limit, rng)
    if unknown:
        c = Counter()
        examples = []
        for it in unknown:
            yomi = it["yomi"]
            keys = rule.keys_of(yomi)
            if not keys or rule.yomi(keys) != yomi or dic.lookup(yomi):
                continue
            c["n"] += 1
            last.clear()
            picked, entries, seconds = correct(it["context"], keys, yomi, "", "", [])
            if dump and last:
                dump.write(json.dumps({"set": "unknown", "case": "unknown", "gold": [yomi, it["gold"]], **last},
                                      ensure_ascii=False) + "\n")
            if picked:
                c["shown"] += 1
                if len(examples) < args.show:
                    examples.append(f"{keys} ({yomi}) → {picked[1]} ({picked[0]})  打った語 {it['gold']}")
        n = c["n"]
        print(f"\n辞書にない語を正しく打つ {n} 問: 直した語を出してしまう {100 * c['shown'] / n:.1f}%" if n else "")
        for e in examples:
            print(f"    {e}")
        summary["unknown"] = dict(c)

    if times:
        ms = sorted(s * 1000 for s, _ in times)
        sizes = [k for _, k in times]
        print(f"\n採点(Python、CPU、参考): p50 {ms[len(ms) // 2]:.0f} ms / p95 {ms[int(len(ms) * 0.95)]:.0f} ms、"
              f"候補の数 平均 {statistics.mean(sizes):.1f}")
    if args.json:
        Path(args.json).write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
