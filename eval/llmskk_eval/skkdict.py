"""SKK 辞書の読み込みと検索。

並べ替えの評価(evaluate)は送りなしのエントリだけを使う。送りありのエントリは単語登録の案の評価(evaluate_suggest)で使う。
"""

from __future__ import annotations

from pathlib import Path


def _decode(raw: bytes) -> str:
    head = raw[:200]
    if b"coding: utf-8" in head:
        return raw.decode("utf-8")
    try:
        return raw.decode("euc_jis_2004")
    except UnicodeDecodeError:
        return raw.decode("euc_jp", errors="replace")


def _parse_candidates(field: str, okuri_ari: bool = False) -> list[str]:
    out = []
    for cand in field.strip("/").split("/"):
        if not cand:
            continue
        if okuri_ari and (cand.startswith("[") or cand == "]"):
            continue  # 送りありの送り仮名ごとのブロック([った/勝/]/)は、中の候補を全体の候補と同じに扱う
        word = cand.split(";", 1)[0]  # 注釈を落とす
        if word.startswith("(concat") or word.startswith("(") or not word:
            continue  # Lisp 式の候補は扱わない
        if word not in out:
            out.append(word)
    return out


class SKKDict:
    """複数の辞書を優先順に重ねて引く。先に読み込んだ辞書の候補が前に来る。"""

    def __init__(self) -> None:
        self.okuri_nasi: dict[str, list[str]] = {}
        self.okuri_ari: dict[str, list[str]] = {}

    def load(self, path: str | Path) -> "SKKDict":
        text = _decode(Path(path).read_bytes())
        section = None
        for line in text.splitlines():
            if line.startswith(";; okuri-ari entries"):
                section = "ari"
                continue
            if line.startswith(";; okuri-nasi entries"):
                section = "nasi"
                continue
            if not line or line.startswith(";"):
                continue
            if section is None:
                continue
            yomi, _, rest = line.partition(" ")
            cands = _parse_candidates(rest, okuri_ari=section == "ari")
            if not cands:
                continue
            cur = (self.okuri_nasi if section == "nasi" else self.okuri_ari).setdefault(yomi, [])
            for c in cands:
                if c not in cur:
                    cur.append(c)
        return self

    def lookup(self, yomi: str) -> list[str]:
        return list(self.okuri_nasi.get(yomi, []))

    def lookup_okuri(self, midashi: str) -> list[str]:
        """送りありの見出し("かんがe" のように読みの末尾に送り仮名の 1 文字目のローマ字)の候補(送り仮名を含まない)"""
        return list(self.okuri_ari.get(midashi, []))


# 送り仮名の 1 文字目のかなから、SKK の送りありの見出しの末尾に付くローマ字。
# 先頭のものが SKK-JISYO の主な書き方で、そのほかは同じかなを別の打ち方で入れたときのもの(辞書にあるかを見るときに使う)
_OKURI_ROMAJI = {}
for _kana, _romaji in [
    ("あ", "a"), ("い", "i"), ("う", "u"), ("え", "e"), ("お", "o"),
    ("かきくけこ", "k"), ("がぎぐげご", "g"), ("さすせそ", "s"), ("し", "s"), ("ざずぜぞ", "z"), ("じ", "zj"),
    ("たてと", "t"), ("ちっ", "tc"), ("つ", "t"), ("だぢづでど", "d"), ("なにぬねのん", "n"),
    ("はひへほ", "h"), ("ふ", "hf"), ("ばびぶべぼ", "b"), ("ぱぴぷぺぽ", "p"), ("まみむめも", "m"),
    ("やゆよ", "y"), ("らりるれろ", "r"), ("わを", "w"),
]:
    for _k in _kana:
        _OKURI_ROMAJI[_k] = _romaji


def okuri_romaji(kana: str) -> str:
    """送り仮名の 1 文字目のかなに対応する見出しのローマ字(先頭が主な書き方)。対応がなければ空文字列"""
    return _OKURI_ROMAJI.get(kana[:1], "")


def hira_to_kata(s: str) -> str:
    return "".join(chr(ord(c) + 0x60) if "ぁ" <= c <= "ゖ" else c for c in s)


def kata_to_hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)
