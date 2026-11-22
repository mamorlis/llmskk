"""手元の文章から評価セット(JSONL)を作る。

文章を形態素解析し、SKK 辞書に同じ読みの候補が 2 つ以上ある語(送りなし)を
「左文脈・読み・正解」の 1 問にする。連続する名詞は長い方から辞書を引く。
文章はこのマシンの外に出ない。

    uv run python -m llmskk_eval.make_eval --dict SKK-JISYO.L notes/*.txt > data/eval.jsonl
"""

from __future__ import annotations

import argparse
import json
import random
import re
import sys
from pathlib import Path

import fugashi

from .skkdict import SKKDict, kata_to_hira

KANJI = re.compile(r"[㐀-鿿々]")
CONTENT_POS = {"名詞", "代名詞", "形状詞", "副詞"}
MAX_COMPOUND = 3


def items_from_line(tagger, dic: SKKDict, line: str, prev: str, context_chars: int):
    words = list(tagger(line))
    pos = 0  # line 内の文字位置
    starts = []
    for w in words:
        idx = line.find(w.surface, pos)
        starts.append(idx)
        pos = idx + len(w.surface)
    i = 0
    while i < len(words):
        found = None
        for n in range(min(MAX_COMPOUND, len(words) - i), 0, -1):
            span = words[i : i + n]
            if any(w.feature.pos1 not in CONTENT_POS for w in span):
                continue
            surface = "".join(w.surface for w in span)
            if not KANJI.search(surface):
                continue
            kana = "".join((w.feature.kana or "") for w in span)
            if not kana or "*" in kana:
                continue
            yomi = kata_to_hira(kana)
            cands = dic.lookup(yomi)
            if len(cands) >= 2 and surface in cands:
                found = (n, surface, yomi, cands)
                break
        if found:
            n, surface, yomi, cands = found
            left = (prev + line[: starts[i]])[-context_chars:]
            yield {
                "context": left,
                "yomi": yomi,
                "gold": surface,
                "n_candidates": len(cands),
                "gold_rank": cands.index(surface),
            }
            i += n
        else:
            i += 1


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="+", help="UTF-8 のテキストファイル")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(複数指定可、先が優先)")
    ap.add_argument("--context-chars", type=int, default=80, help="保存する左文脈の最大文字数")
    ap.add_argument("--limit", type=int, default=0, help="最大問題数(0 は無制限、超えたら無作為抽出)")
    ap.add_argument("--seed", type=int, default=0)
    args = ap.parse_args(argv)

    dic = SKKDict()
    for d in args.dict:
        dic.load(d)
    tagger = fugashi.Tagger()

    items = []
    for f in args.files:
        prev = ""
        for line in Path(f).read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line:
                prev = ""  # 段落が変わったら文脈を切る
                continue
            items.extend(items_from_line(tagger, dic, line, prev, args.context_chars))
            prev = (prev + line)[-args.context_chars :]
    if args.limit and len(items) > args.limit:
        random.Random(args.seed).shuffle(items)
        items = items[: args.limit]
    for it in items:
        print(json.dumps(it, ensure_ascii=False))
    print(f"{len(items)} items", file=sys.stderr)


if __name__ == "__main__":
    main()
