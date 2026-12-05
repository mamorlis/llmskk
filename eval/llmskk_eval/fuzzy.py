"""打ち間違いの補完(IME の設定「打ち間違えた読みでもユーザー辞書から補完する」)の Python 版。

IME の `ime/macSKK/FuzzyCompletion.swift` と `UserDict.Snapshot.fuzzyCompletions` を同じ手順でなぞる。
打った読みで始まる見出しがどの辞書にもないときだけ、▽で打った打鍵を 1 か所直す(隣のキー・打ち漏らし・余計な 1 打・2 打の入れ替え)と
ユーザー辞書の見出しの先頭(または見出しそのもの)になる読みを探す。
"""

from __future__ import annotations

import bisect
from dataclasses import dataclass, field
from pathlib import Path

# IME の FuzzyCompletion と同じ値
MINIMUM_KEY_COUNT = 4
MINIMUM_YOMI_LENGTH = 3
MAX_RESULTS = 5

_ROWS = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]


def _neighbors() -> dict[str, list[str]]:
    result: dict[str, list[str]] = {}
    for row, keys in enumerate(_ROWS):
        for column, key in enumerate(keys):
            # 下の行は右に半キーずれているので、上の行の column と column + 1、下の行の column - 1 と column が接する
            positions = [(row, column - 1), (row, column + 1), (row - 1, column), (row - 1, column + 1),
                         (row + 1, column - 1), (row + 1, column)]
            result[key] = [_ROWS[r][c] for r, c in positions if 0 <= r < len(_ROWS) and 0 <= c < len(_ROWS[r])]
    return result


NEIGHBORS = _neighbors()


@dataclass
class KanaRule:
    """IME の Romaji(ローマ字かな変換ルール)のうち、▽の読みを作るのに要るところだけ"""

    table: dict[str, tuple[str, str | None]] = field(default_factory=dict)  # 打鍵 → (かな, 残すローマ字)
    undecided: set[str] = field(default_factory=set)

    @classmethod
    def load(cls, path: str | Path) -> "KanaRule":
        rule = cls()
        for line in Path(path).read_text(encoding="utf-8").splitlines():
            if not line or line.startswith("#"):
                continue
            elements = [e.replace("&comma;", ",").replace("&sharp;", "#") for e in line.split(",", 5)]
            if len(elements) < 2 or any(not e for e in elements):
                raise ValueError(f"壊れた行: {line}")
            if len(elements) == 2 and elements[1].startswith("<shift>") and len(elements[1]) == 8:
                continue  # lowercaseMap
            kana = elements[1].replace("<okuri>", "")
            remain = elements[4] if len(elements) > 4 else None
            key = elements[0]
            rule.table[key] = (kana, remain)
            for n in range(len(key) - 1, 0, -1):
                prefix = key[:n]
                if prefix in rule.undecided:
                    break
                rule.undecided.add(prefix)
        return rule

    def convert(self, inp: str) -> tuple[str, str | None]:
        """Romaji.convert(句読点の設定はルールのまま)。(残ったローマ字, 確定したかな)"""
        if inp in self.undecided:
            return inp, None
        if inp in self.table:
            kana, remain = self.table[inp]
            return remain or "", kana
        if len(inp) == 2 and inp[0] in self.table:
            return inp[1:], self.table[inp[0]][0]
        if len(inp) > 1:
            return self.convert(inp[-1])
        return inp, None

    def replay(self, keys: str) -> tuple[str, str]:
        """FuzzyCompletion.replay: 打鍵を▽に打ったときのかなと、残った未確定のローマ字"""
        text, romaji = [], ""
        for key in keys:
            romaji, kana = self.convert(romaji + key)
            if kana is not None:
                text.append(kana)
        return "".join(text), romaji

    def yomi(self, keys: str) -> str:
        """FuzzyCompletion.yomi: 未確定のローマ字は 1 文字のかなになるとき("n")だけ含める"""
        text, romaji = self.replay(keys)
        if romaji in self.table:
            return text + self.table[romaji][0]
        return text

    def typable_keys(self) -> list[str]:
        return [k for k in "abcdefghijklmnopqrstuvwxyz-" if k in self.table or k in self.undecided]

    def keys_of(self, kana: str) -> str | None:
        """FuzzyCompletion.keys(of:): かなをいちばん短い打鍵に戻す"""
        shortest: dict[str, str] = {}
        for key, (k, remain) in self.table.items():
            if remain is not None or not key or not all(("a" <= c <= "z") or c == "-" for c in key):
                continue
            cur = shortest.get(k)
            if cur is not None and (len(cur) < len(key) or (len(cur) == len(key) and cur < key)):
                continue
            shortest[k] = key
        shortest["ん"] = "nn"

        def longest(i: int):
            for length in (2, 1):
                if i + length <= len(kana) and kana[i : i + length] in shortest:
                    return shortest[kana[i : i + length]], length
            return None

        out, i = "", 0
        while i < len(kana):
            if kana[i] == "っ" and i + 1 < len(kana):
                nxt = longest(i + 1)
                if nxt and nxt[0][0] not in "aiueon":
                    out += nxt[0][0]
                    i += 1
                    continue
            m = longest(i)
            if m is None:
                return None
            out += m[0]
            i += m[1]
        return out


def variants(keys: str, typable: list[str]) -> set[str]:
    """FuzzyCompletion.variants: 打鍵を 1 か所直したもの"""
    out: set[str] = set()
    typable_set = set(typable)
    for i in range(len(keys)):
        out.add(keys[:i] + keys[i + 1 :])
        for c in NEIGHBORS.get(keys[i], []):
            if c in typable_set:
                out.add(keys[:i] + c + keys[i + 1 :])
        if i + 1 < len(keys) and keys[i] != keys[i + 1]:
            out.add(keys[:i] + keys[i + 1] + keys[i] + keys[i + 2 :])
    for i in range(len(keys) + 1):
        for c in typable:
            out.add(keys[:i] + c + keys[i:])
    out.discard(keys)
    return out


def corrected_yomis(keys: str, typed_yomi: str, rule: KanaRule, minimum_length: int = MINIMUM_YOMI_LENGTH) -> set[str]:
    out = set()
    for v in variants(keys, rule.typable_keys()):
        y = rule.yomi(v)
        if len(y) >= minimum_length and y != typed_yomi:
            out.add(y)
    return out


def matches(yomi: str, prefixes: set[str]) -> bool:
    """YomiPrefixMatcher.matches: 見出しの先頭(見出し全体を含む)が読みの集合のどれかと一致するか"""
    return any(yomi[:n] in prefixes for n in range(MINIMUM_YOMI_LENGTH, len(yomi) + 1))


class PrefixIndex:
    """辞書の送りなしの見出しで、読みで始まるものがあるかを二分探索で調べる(Snapshot.hasEntry の辞書の部分)"""

    def __init__(self, yomis) -> None:
        self.keys = sorted(set(yomis))

    def has_prefix(self, prefix: str) -> bool:
        i = bisect.bisect_left(self.keys, prefix)
        return i < len(self.keys) and self.keys[i].startswith(prefix)


def fuzzy_completions(typed_yomi: str, keys: str, rule: KanaRule, user_yomis: list[str], user_index,
                      dict_index, limit: int = MAX_RESULTS, gate: bool = True) -> list[str]:
    """Snapshot.fuzzyCompletions。user_yomis は最近使ったものから順。user_index と dict_index は has_prefix を持つもの。
    gate=False は、打った読みで始まる見出しが辞書にあっても探す(IME にはない。比べる用)"""
    if len(keys) < MINIMUM_KEY_COUNT:
        return []
    if gate and (user_index.has_prefix(typed_yomi) or dict_index.has_prefix(typed_yomi)):
        return []
    prefixes = corrected_yomis(keys, typed_yomi, rule)
    if not prefixes:
        return []
    out = []
    for y in user_yomis:
        if matches(y, prefixes):
            out.append(y)
            if len(out) >= limit:
                break
    return out


# 変換で打ち間違いを直す (IME の TypoCorrection と同じ値)
CORRECTION_MINIMUM_KEY_COUNT = 4
CORRECTION_MINIMUM_YOMI_LENGTH = 3
CORRECTION_OKURI_MINIMUM_KEY_COUNT = 2
CORRECTION_OKURI_MINIMUM_YOMI_LENGTH = 1
CANDIDATES_PER_YOMI = 3
MAX_ENTRIES = 17
BASELINE_MARGIN = 1.0


def correction_entries(keys: str, typed_yomi: str, rule: KanaRule, lookup, okuri_consonant: str = "",
                       excluded=(), minimum_key_count: int = CORRECTION_MINIMUM_KEY_COUNT,
                       minimum_length: int = CORRECTION_MINIMUM_YOMI_LENGTH) -> list[tuple[str, str, int]]:
    """TypoCorrection.entries: 打鍵を 1 か所直した読みのうち辞書の見出しになるものの候補 (読み, 表記, 読みの中の順位)。

    keys は送り仮名の前の打鍵、typed_yomi はその読み。送りありは okuri_consonant (見出しの末尾のローマ字) を付けて引く。
    lookup は見出しから候補の表記の一覧を返す関数。excluded (見せた候補) と同じ表記は入れない。
    読みごとに先頭 CANDIDATES_PER_YOMI 個まで、全体で MAX_ENTRIES 個まで (順位の高いものから)。"""
    if len(keys) < minimum_key_count:
        return []
    excluded = set(excluded)
    entries = []
    for y in sorted(corrected_yomis(keys, typed_yomi, rule, minimum_length)):
        words = [w for w in lookup(y + okuri_consonant) if w not in excluded][:CANDIDATES_PER_YOMI]
        entries += [(y, w, r) for r, w in enumerate(words)]
    entries.sort(key=lambda e: e[2])  # 順位が同じなら読みの順 (sort は安定)
    return entries[:MAX_ENTRIES]


def pick_correction(entries: list[tuple[str, str, int]], scores: list[float] | None, baseline_count: int = 0,
                    beta: float = 0.5, margin: float = BASELINE_MARGIN) -> int | None:
    """TypoCorrection.pick: 対数尤度 log P(読み, 表記 | 左文脈) + beta × 辞書内順位の事前スコア がいちばん大きいもの。
    scores は entries に続けて打った読みのままのもの (baseline_words と変換したもの) の対数尤度を並べたもの。
    それより margin 以上大きくなければ None。採点できなかったときも None"""
    import math

    if not scores or not entries or len(scores) != len(entries) + baseline_count:
        return None
    totals = [s - beta * math.log(r + 1) for s, (_, _, r) in zip(scores, entries)]
    best = max(range(len(entries)), key=lambda i: (totals[i], -i))
    baseline = max(scores[len(entries):], default=-math.inf)
    return best if totals[best] > baseline + margin else None


def baseline_words(typed_yomi: str) -> list[str]:
    """TypoCorrection.baselineWords: 打った読みが打ち間違いでないときの表記の代わり (カタカナとひらがな)。
    IME はこれに打った読みを変換したものを足し、直した候補がこれらよりもっともらしくなければ出さない
    (カタカナ語や複合語など、辞書にない語を正しく打ったとき)"""
    from .skkdict import hira_to_kata

    return [hira_to_kata(typed_yomi), typed_yomi]
