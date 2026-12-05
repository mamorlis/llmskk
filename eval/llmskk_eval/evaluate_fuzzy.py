"""打ち間違いの補完(IME の設定「打ち間違えた読みでもユーザー辞書から補完する」)が、どれだけ直せて、どれだけ余計に出るかを測る。

評価セットの問題を文章の順にたどり、変換した語の読みをユーザー辞書に入れていく(SKK の学習と同じく、最近使った読みが先)。
前半(`--warmup`、既定は半分)はユーザー辞書を作るだけにして、後半で測る。言語モデルは使わない(読みを出すところまでを測る)。

- 打ち間違い: ユーザー辞書にある読みを、打鍵を 1 か所間違えて打つ。間違え方は隣のキー・打ち漏らし・隣のキーを余計に打つ・2 打の入れ替えから無作為に選ぶ。
  読みを打ち終えたとき(と、打っている途中のどこか)で、その読みが補完に出るかを見る。
  ふつうの動的補完(読みの前方一致)で出るものと、打ち間違いの補完で出るものを分けて数える。
- 余計に出る: ユーザー辞書にまだない読み(初めて変換する語)を正しく打ったとき、打ち間違いの補完が何かを出してしまうか。
  ふつうの動的補完が何も出さないときにだけ数える(補完候補パネルが新しく開いてしまう場合)。

打鍵は読みのかなをいちばん短いローマ字に戻したもの(し は si)。ローマ字かな変換ルールは IME と同じファイルを読む。

    uv run python -m llmskk_eval.make_eval --min-candidates 1 --dict dict/SKK-JISYO.L notes/*.txt > data/words.jsonl
    uv run python -m llmskk_eval.evaluate_fuzzy --dict dict/SKK-JISYO.L data/words.jsonl

評価セットは make_eval を --limit なしで作ったもの(文章の順に並んだもの)を使う。
"""

from __future__ import annotations

import argparse
import bisect
import json
import random
import statistics
import sys
import time
from collections import Counter
from pathlib import Path

from . import fuzzy
from .fuzzy import KanaRule, PrefixIndex
from .skkdict import SKKDict

DEFAULT_KANA_RULE = Path(__file__).resolve().parents[2] / "ime" / "macSKK" / "kana-rule.conf"
KINDS = ["sub", "omit", "extra", "swap"]
KIND_LABELS = {"sub": "隣のキー", "omit": "打ち漏らし", "extra": "余計な 1 打", "swap": "2 打の入れ替え"}


class UserDictSim:
    """ユーザー辞書の送りなしの読み。最近使ったものが先"""

    def __init__(self) -> None:
        self.recent: list[str] = []
        self.sorted: list[str] = []

    def __contains__(self, yomi: str) -> bool:
        return yomi in self.recent

    def __len__(self) -> int:
        return len(self.recent)

    def add(self, yomi: str) -> None:
        if yomi in self.recent:
            self.recent.remove(yomi)
        else:
            bisect.insort(self.sorted, yomi)
        self.recent.insert(0, yomi)

    def completions(self, prefix: str) -> list[str]:
        """MemoryDict.findCompletions: 読みで始まり読みより長いもの"""
        if not prefix:
            return []
        return [y for y in self.recent if len(y) > len(prefix) and y.startswith(prefix)]

    def has_prefix(self, prefix: str) -> bool:
        i = bisect.bisect_left(self.sorted, prefix)
        return i < len(self.sorted) and self.sorted[i].startswith(prefix)


def make_typo(keys: str, rng: random.Random) -> tuple[str, str, int] | None:
    """打鍵を 1 か所間違える。(間違えた打鍵, 間違え方, 間違えた位置)"""
    for _ in range(20):
        kind = rng.choice(KINDS)
        i = rng.randrange(len(keys))
        if kind == "sub":
            near = fuzzy.NEIGHBORS.get(keys[i], [])
            if near:
                return keys[:i] + rng.choice(near) + keys[i + 1 :], kind, i
        elif kind == "omit":
            if len(keys) > 1:
                return keys[:i] + keys[i + 1 :], kind, i
        elif kind == "extra":
            near = fuzzy.NEIGHBORS.get(keys[i], [])
            if near:
                return keys[: i + 1] + rng.choice(near) + keys[i + 1 :], kind, i + 1
        elif kind == "swap":
            if i + 1 < len(keys) and keys[i] != keys[i + 1]:
                return keys[:i] + keys[i + 1] + keys[i] + keys[i + 2 :], kind, i
    return None


def shown(keys: str, rule: KanaRule, user: UserDictSim, dict_index: PrefixIndex, use_fuzzy: bool, gate: bool = True):
    """その打鍵まで打ったときに補完に出る読みと、出し方("prefix" / "fuzzy" / None)"""
    typed = rule.replay(keys)[0]  # 動的補完は未確定のローマ字を含まない読みで探す
    found = user.completions(typed)
    if found:
        return found, "prefix"
    if not use_fuzzy:
        return [], None
    found = fuzzy.fuzzy_completions(typed, keys, rule, user.recent, user, dict_index, gate=gate)
    return found, ("fuzzy" if found else None)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("eval_file")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(複数指定可)。読みで始まる見出しがあるかを調べるのに使う")
    ap.add_argument("--kana-rule", default=str(DEFAULT_KANA_RULE), help="ローマ字かな変換ルール(既定は IME の kana-rule.conf)")
    ap.add_argument("--warmup", type=float, default=0.5, help="ユーザー辞書を作るだけにする問題の割合")
    ap.add_argument("--limit", type=int, default=0, help="先頭から使う問題数(0 は全部)")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--show", type=int, default=8, help="表示する例の数")
    ap.add_argument("--json", help="要約を保存するファイル")
    ap.add_argument("--no-gate", action="store_true",
                    help="打った読みで始まる見出しが辞書にあっても探す(IME にはない。比べる用)")
    args = ap.parse_args(argv)

    rule = KanaRule.load(args.kana_rule)
    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    dict_index = PrefixIndex(dic.okuri_nasi.keys())
    items = [json.loads(line) for line in Path(args.eval_file).read_text(encoding="utf-8").splitlines() if line.strip()]
    if args.limit:
        items = items[: args.limit]
    warmup = int(len(items) * args.warmup)
    rng = random.Random(args.seed)
    gate = not args.no_gate

    user = UserDictSim()
    for it in items[:warmup]:
        user.add(it["yomi"])
    start_size = len(user)

    typo = Counter()
    typo_by_kind = {k: Counter() for k in KINDS}
    ranks = []
    examples = {"fixed": [], "missed": [], "noise": []}
    clean = Counter()
    times = []
    for it in items[warmup:]:
        yomi = it["yomi"]
        keys = rule.keys_of(yomi)
        if not keys or rule.replay(keys)[0] != yomi:
            user.add(yomi)
            continue
        if yomi in user:
            made = make_typo(keys, rng)
            if made:
                t, kind, pos = made
                typo["n"] += 1
                typo_by_kind[kind]["n"] += 1
                # 打ち終えたとき
                t0 = time.perf_counter()
                found, how = shown(t, rule, user, dict_index, True, gate)
                times.append(time.perf_counter() - t0)
                hit = yomi in found
                if rule.replay(t)[0] == yomi:
                    # 間違えた打鍵がかなにならずに捨てられ、読みは正しいまま (そのまま変換できる)
                    outcome = "same"
                elif hit and how == "prefix":
                    outcome = "prefix"
                elif hit:
                    outcome = "fuzzy"
                    ranks.append(found.index(yomi))
                else:
                    outcome = "miss"
                typo[outcome] += 1
                typo_by_kind[kind][outcome] += 1
                typed = rule.replay(t)[0]
                if outcome == "fuzzy" and len(examples["fixed"]) < args.show:
                    examples["fixed"].append(f"{t} ({typed}) → {found}  正解 {yomi}")
                if outcome == "miss":
                    if len(t) < fuzzy.MINIMUM_KEY_COUNT:
                        typo["miss_short"] += 1
                    elif user.has_prefix(typed) or dict_index.has_prefix(typed):
                        typo["miss_gate"] += 1
                    elif found:
                        typo["miss_other"] += 1
                    else:
                        typo["miss_notfound"] += 1
                    if len(examples["missed"]) < args.show:
                        examples["missed"].append(f"{t} ({typed}) → {found}  正解 {yomi}")
                # 打っている途中のどこかで出るか (間違えた位置より後)
                if outcome == "same" or any(yomi in shown(t[:n], rule, user, dict_index, True, gate)[0]
                                            for n in range(pos + 1, len(t) + 1)):
                    typo["any"] += 1
        else:
            # 初めての語を正しく打ったとき、打ち間違いの補完が何かを出してしまうか
            clean["n"] += 1
            noisy_steps = 0
            for n in range(1, len(keys) + 1):
                found, how = shown(keys[:n], rule, user, dict_index, True, gate)
                if how == "fuzzy":
                    noisy_steps += 1
                    if len(examples["noise"]) < args.show:
                        examples["noise"].append(f"{keys[:n]} ({rule.replay(keys[:n])[0]}) → {found}  打った語 {yomi}")
            clean["steps"] += len(keys)
            clean["noisy_steps"] += noisy_steps
            if noisy_steps:
                clean["noisy_words"] += 1
            found, how = shown(keys, rule, user, dict_index, True, gate)
            if how == "fuzzy":
                clean["noisy_at_end"] += 1
        user.add(yomi)

    def pct(a, b):
        return f"{100 * a / b:.1f}%" if b else "-"

    n = typo["n"]
    print(f"問題 {len(items)}(ユーザー辞書を作るだけ {warmup}、ユーザー辞書の読み {start_size} → {len(user)})")
    print(f"\n打ち間違い {n} 問(ユーザー辞書にある読みを 1 か所間違えて打つ)")
    print(f"  読みが変わらない(間違えた打鍵が捨てられる): {pct(typo['same'], n)}")
    m = n - typo["same"]
    print(f"  読みが変わった {m} 問のうち、打ち終えたときに正解の読みが補完に出る: {pct(typo['prefix'] + typo['fuzzy'], m)}"
          f"(前方一致で {pct(typo['prefix'], m)}、打ち間違いの補完で {pct(typo['fuzzy'], m)})")
    print(f"  打っている途中のどこかで出る(読みが変わらないものを含む全体): {pct(typo['any'], n)}")
    if ranks:
        print(f"  打ち間違いの補完で出たとき、正解の読みが先頭: {pct(sum(1 for r in ranks if r == 0), len(ranks))}"
              f"(出した読みの数 平均 {statistics.mean(ranks) + 1:.1f} 番目)")
    print(f"  出なかった理由: 打鍵が {fuzzy.MINIMUM_KEY_COUNT} 打未満 {typo['miss_short']}、"
          f"打った読みで始まる見出しが辞書にある {typo['miss_gate']}、直しても見つからない {typo['miss_notfound']}、"
          f"ほかの読みだけ出た {typo['miss_other']}")
    print("  間違え方ごと(読みが変わったもののうち、打ち終えたときに出る割合 / うち打ち間違いの補完):")
    for k in KINDS:
        c = typo_by_kind[k]
        km = c["n"] - c["same"]
        print(f"    {KIND_LABELS[k]}: {c['n']} 問(読みが変わった {km} 問) {pct(c['prefix'] + c['fuzzy'], km)} / {pct(c['fuzzy'], km)}")
    cn = clean["n"]
    print(f"\n初めての語を正しく打つ {cn} 問")
    print(f"  打ち間違いの補完が何かを出した語: {pct(clean['noisy_words'], cn)}(打ち終えたときに出ていた語 {pct(clean['noisy_at_end'], cn)})")
    print(f"  打鍵ごと: {pct(clean['noisy_steps'], clean['steps'])}")
    if times:
        ms = sorted(t * 1000 for t in times)
        print(f"\n1 回の検索(Python、参考): p50 {ms[len(ms) // 2]:.1f} ms / p95 {ms[int(len(ms) * 0.95)]:.1f} ms")
    for key, label in [("fixed", "直せた例"), ("missed", "直せなかった例"), ("noise", "余計に出た例")]:
        if examples[key]:
            print(f"\n{label}:")
            for e in examples[key]:
                print(f"  {e}")
    if args.json:
        summary = {
            "items": len(items), "warmup": warmup, "user_dict": [start_size, len(user)],
            "typo": dict(typo), "typo_by_kind": {k: dict(v) for k, v in typo_by_kind.items()},
            "clean": dict(clean),
        }
        Path(args.json).write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
