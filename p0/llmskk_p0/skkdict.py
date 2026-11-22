"""SKK 辞書の読み込みと検索(P0 では送りなしエントリのみ扱う)。"""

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


def _parse_candidates(field: str) -> list[str]:
    out = []
    for cand in field.strip("/").split("/"):
        if not cand:
            continue
        word = cand.split(";", 1)[0]  # 注釈を落とす
        if word.startswith("(concat") or word.startswith("(") or not word:
            continue  # Lisp 式の候補は P0 では扱わない
        if word not in out:
            out.append(word)
    return out


class SKKDict:
    """複数の辞書を優先順に重ねて引く。先に読み込んだ辞書の候補が前に来る。"""

    def __init__(self) -> None:
        self.okuri_nasi: dict[str, list[str]] = {}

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
            if section != "nasi":
                continue
            yomi, _, rest = line.partition(" ")
            cands = _parse_candidates(rest)
            if not cands:
                continue
            cur = self.okuri_nasi.setdefault(yomi, [])
            for c in cands:
                if c not in cur:
                    cur.append(c)
        return self

    def lookup(self, yomi: str) -> list[str]:
        return list(self.okuri_nasi.get(yomi, []))


def hira_to_kata(s: str) -> str:
    return "".join(chr(ord(c) + 0x60) if "ぁ" <= c <= "ゖ" else c for c in s)


def kata_to_hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)
