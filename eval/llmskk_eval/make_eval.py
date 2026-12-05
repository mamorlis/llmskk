"""手元の文章から評価セット(JSONL)を作る。

文章を形態素解析し、SKK 辞書に同じ読みの候補が 2 つ以上ある語(送りなし)を
「左文脈・読み・正解」の 1 問にする。連続する名詞は長い方から辞書を引く。
文章はこのマシンの外に出ない。

    uv run python -m llmskk_eval.make_eval --dict SKK-JISYO.L notes/*.txt > data/eval.jsonl

`--unknown` を付けると、逆に辞書にない語(その読みの候補に正解の表記がない語、送りなし)を 1 問にする。
辞書にない語の案(`evaluate_suggest`)の評価に使う。連続する名詞が辞書にあればその部分は飛ばし、
1 語ずつ見る(SKK では辞書にない複合語は分けて変換するので)。

    uv run python -m llmskk_eval.make_eval --unknown --dict SKK-JISYO.L notes/*.txt > data/unknown.jsonl

`--min-candidates 1` を付けると、読みの候補が 1 つしかない語も問題にする(打ち間違いの補完の評価 `evaluate_fuzzy` 用)。

`--okuri` を付けると、送りありの語(動詞・形容詞)を 1 問にする(単語登録の案の評価用)。SKK で打つときと同じく、
最後の漢字(かカタカナ)のあとのひらがなの 1 文字目を送り仮名とし("考え" なら見出し "かんがe"、送り仮名 "え"、正解 "考")、
促音は次のかなまで含める("勝っ(た)" なら送り仮名 "った")。`--unknown` と一緒なら辞書にない語、なければ辞書にある語
(`evaluate_suggest --leave-one-out` 用)を作る。

    uv run python -m llmskk_eval.make_eval --unknown --okuri --dict SKK-JISYO.L notes/*.txt > data/unknown_okuri.jsonl

`--sentences` を付けると、行の中の日本語だけの並びを句点までの「文」と読点か句点までの「節」に分けて 1 問にする
(あとから変換の文ごとの変換の評価 `evaluate_retro` 用。辞書は使わないが `--dict` は要る)。

    uv run python -m llmskk_eval.make_eval --sentences --dict SKK-JISYO.L notes/*.md > data/sentences.jsonl
"""

from __future__ import annotations

import argparse
import json
import random
import re
import sys
from pathlib import Path

import fugashi

from .skkdict import SKKDict, hira_to_kata, kata_to_hira, okuri_romaji

KANJI = re.compile(r"[㐀-鿿々]")
CONTENT_POS = {"名詞", "代名詞", "形状詞", "副詞"}
MAX_COMPOUND = 3


def items_from_line(tagger, dic: SKKDict, line: str, prev: str, context_chars: int, min_candidates: int = 2):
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
            if len(cands) >= min_candidates and surface in cands:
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


def unknown_items_from_line(tagger, dic: SKKDict, line: str, prev: str, context_chars: int):
    """辞書にない語の問題。正解の表記はかな・漢字だけで漢字かカタカナを含むもの"""
    words = list(tagger(line))
    pos = 0
    starts = []
    for w in words:
        idx = line.find(w.surface, pos)
        starts.append(idx)
        pos = idx + len(w.surface)
    i = 0
    while i < len(words):
        # 辞書にある語(連続する名詞を含む)は飛ばす
        known = 0
        for n in range(min(MAX_COMPOUND, len(words) - i), 0, -1):
            span = words[i : i + n]
            surface = "".join(w.surface for w in span)
            kana = "".join((w.feature.kana or "") for w in span)
            if kana and "*" not in kana and surface in dic.lookup(kata_to_hira(kana)):
                known = n
                break
        if known:
            i += known
            continue
        w = words[i]
        f = w.feature
        kana = f.kana or ""
        yomi = kata_to_hira(kana)
        if (
            f.pos1 in CONTENT_POS
            and f.pos2 != "数詞"
            and kana
            and "*" not in kana
            and re.fullmatch(r"[ぁ-ゖー]+", yomi)
            and re.fullmatch(r"[ぁ-ゖァ-ヺー々〆㐀-鿿]+", w.surface)
            and re.search(r"[㐀-鿿々ァ-ヺ]", w.surface)
            and w.surface != yomi
        ):
            left = (prev + line[: starts[i]])[-context_chars:]
            cands = dic.lookup(yomi)
            yield {
                "context": left,
                "yomi": yomi,
                "gold": w.surface,
                "pos": f"{f.pos1}-{f.pos2}",
                "dict_candidates": cands,
            }
        i += 1


OKURI_POS = {"動詞", "形容詞"}
OKURI_WORD = re.compile(r"(.*[㐀-鿿々〆ァ-ヺ])([ぁ-ゖ]+)")


def okuri_items_from_line(tagger, dic: SKKDict, line: str, prev: str, context_chars: int, unknown: bool):
    """送りありの語(動詞・形容詞)の問題。unknown なら辞書にない語、そうでなければ辞書にある語"""
    pos = 0
    for w in tagger(line):
        start = line.find(w.surface, pos)
        pos = start + len(w.surface)
        f = w.feature
        if f.pos1 not in OKURI_POS or f.pos2 == "非自立可能":
            continue
        m = OKURI_WORD.fullmatch(w.surface)
        kana = f.kana or ""
        if not m or not kana or "*" in kana or not re.fullmatch(r"[ぁ-ゖァ-ヺー々〆㐀-鿿]+", w.surface):
            continue
        gold, tail = m.groups()
        if not kana.endswith(hira_to_kata(tail)):
            continue
        yomi = kata_to_hira(kana[: len(kana) - len(tail)])
        if not yomi or not re.fullmatch(r"[ぁ-ゖー]+", yomi):
            continue
        okuri = tail[0]
        if okuri == "っ":
            # 促音は次のかなまで打って送り仮名が決まる(KaTta なら "った")
            rest = (tail[1:] + line[pos:])[:1]
            if not re.fullmatch(r"[ぁ-ゖ]", rest):
                continue
            okuri += rest
        romaji = okuri_romaji(okuri)
        if not romaji:
            continue
        known = any(gold in dic.lookup_okuri(yomi + r) for r in romaji)
        if known == unknown:
            continue
        midashi = yomi + romaji[0]
        yield {
            "context": (prev + line[:start])[-context_chars:],
            "yomi": yomi,
            "okuri": okuri,
            "midashi": midashi,
            "gold": gold,
            "pos": f"{f.pos1}-{f.pos2}",
            "dict_candidates": dic.lookup_okuri(midashi),
        }


# あとから変換で 1 回に変換する文の文字(漢字・かな・長音・々〆・句読点)
SENTENCE_CHARS = re.compile(r"[ぁ-ゖァ-ヺー々〆㐀-鿿、。]+")
SENTENCE_KANA = re.compile(r"[ぁ-ゖー、。]+")


def sentence_items_from_line(tagger, line: str, prev: str, context_chars: int, min_kana: int, max_kana: int):
    """文ごとの変換の問題(あとから変換の評価 evaluate_retro 用)。

    行の中の日本語だけの並び(漢字・かな・長音・句読点)を、句点までの「文」と、読点か句点までの「節」に分けて 1 問にする。
    英数字や記号の手前で切るのは、あとから変換がそこまでしかさかのぼらないため。読みは形態素解析の読み(仮名形)で、
    読みの取れない語を含むものは使わない。句読点は読みにもそのまま入れる(ローマ字では , . と打つ)。
    """
    words = list(tagger(line))
    pos = 0
    spans = []  # (開始, 終了, 読み)。読みが取れない語は None
    for w in words:
        start = line.find(w.surface, pos)
        if start < 0:
            return
        pos = start + len(w.surface)
        kana = getattr(w.feature, "kana", None)
        if w.surface in ("、", "。"):
            kana = w.surface
        elif not kana or "*" in kana:
            kana = None
        spans.append((start, pos, kana))
    boundaries = {s for s, _, _ in spans} | {e for _, e, _ in spans}

    def reading(start: int, end: int) -> str | None:
        parts = [k for s, e, k in spans if s >= start and e <= end]
        if any(k is None for k in parts):
            return None
        return kata_to_hira("".join(parts))

    for m in SENTENCE_CHARS.finditer(line):
        run_start, run_end = m.span()
        for unit, pattern in (("sentence", r"[^。]+。?"), ("clause", r"[^、。]+[、。]?")):
            for u in re.finditer(pattern, m.group()):
                start, end = run_start + u.start(), run_start + u.end()
                if start not in boundaries or end not in boundaries:
                    continue
                gold = line[start:end]
                yomi = reading(start, end)
                if not yomi or not SENTENCE_KANA.fullmatch(yomi):
                    continue
                n = len(yomi.replace("、", "").replace("。", ""))
                if not (min_kana <= n <= max_kana):
                    continue
                yield {
                    "context": (prev + line[:start])[-context_chars:],
                    "yomi": yomi,
                    "gold": gold,
                    "unit": unit,
                }


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="+", help="UTF-8 のテキストファイル")
    ap.add_argument("--dict", action="append", required=True, help="SKK 辞書(複数指定可、先が優先)")
    ap.add_argument("--context-chars", type=int, default=80, help="保存する左文脈の最大文字数")
    ap.add_argument("--limit", type=int, default=0, help="最大問題数(0 は無制限、超えたら無作為抽出)")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--unknown", action="store_true", help="辞書にない語の問題を作る(辞書にない語の案の評価用)")
    ap.add_argument("--okuri", action="store_true", help="送りありの語(動詞・形容詞)の問題を作る(単語登録の案の評価用)")
    ap.add_argument("--sentences", action="store_true",
                    help="文と節を 1 問にする(あとから変換の評価 evaluate_retro 用、辞書は使わない)")
    ap.add_argument("--min-kana", type=int, default=4, help="--sentences の読みの最小の文字数(句読点を除く)")
    ap.add_argument("--max-kana", type=int, default=80, help="--sentences の読みの最大の文字数(句読点を除く)")
    ap.add_argument("--min-candidates", type=int, default=2,
                    help="辞書にある語の問題にする、読みの候補の最少数(並べ替えの評価は 2。打ち間違いの補完の評価は 1)")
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
            if args.sentences:
                items.extend(sentence_items_from_line(tagger, line, prev, args.context_chars, args.min_kana, args.max_kana))
            elif args.okuri:
                items.extend(okuri_items_from_line(tagger, dic, line, prev, args.context_chars, args.unknown))
            elif args.unknown:
                items.extend(unknown_items_from_line(tagger, dic, line, prev, args.context_chars))
            else:
                items.extend(items_from_line(tagger, dic, line, prev, args.context_chars, args.min_candidates))
            prev = (prev + line)[-args.context_chars :]
    if args.unknown:
        # 一度登録すれば次からは辞書にあるので、同じ読みと表記の組は最初の 1 問だけにする
        seen = set()
        keys = [(it.get("midashi", it["yomi"]), it["gold"]) for it in items]
        items = [it for it, k in zip(items, keys) if k not in seen and not seen.add(k)]
    if args.limit and len(items) > args.limit:
        random.Random(args.seed).shuffle(items)
        items = items[: args.limit]
    for it in items:
        print(json.dumps(it, ensure_ascii=False))
    print(f"{len(items)} items", file=sys.stderr)


if __name__ == "__main__":
    main()
