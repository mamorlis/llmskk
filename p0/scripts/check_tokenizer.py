"""書き換えた gguf のトークン化が、zenz 本来の GPT-2 トークナイザと一致するか確かめる。

    uv run --with tokenizers python scripts/check_tokenizer.py models/zenz-v3.2-small.patched.gguf
"""

import sys
import tempfile
import urllib.request
from pathlib import Path

from llama_cpp import Llama
from tokenizers import ByteLevelBPETokenizer

REF = "https://huggingface.co/Miwa-Keita/zenz-v3.1-small/resolve/main/"
SAMPLES = [
    "昨日は雨が降ったので、傘をサシタ差した",
    "今日は 2026年11月22日 です。Hello, world! ｶﾅ ①②",
    "キョウハイイテンキ今日はいい天気",
]


def main():
    tmp = Path(tempfile.mkdtemp())
    for f in ["vocab.json", "merges.txt"]:
        urllib.request.urlretrieve(REF + f, tmp / f)
    hf = ByteLevelBPETokenizer(str(tmp / "vocab.json"), str(tmp / "merges.txt"), add_prefix_space=False)
    m = Llama(sys.argv[1], vocab_only=True, verbose=False)
    ok = True
    for s in SAMPLES:
        a = hf.encode(s).ids
        b = m.tokenize(s.encode(), add_bos=False, special=True)
        print("一致" if a == b else "不一致", s)
        ok &= a == b
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
