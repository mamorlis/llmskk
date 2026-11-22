#!/usr/bin/env bash
# zenz モデルと SKK 辞書を取得し、llama.cpp で読めるようにメタデータを書き換える。
# モデルは CC-BY-SA 4.0 (https://huggingface.co/Miwa-Keita)。リポジトリにはコミットしない。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p models dict

for size in small xsmall; do
  src="models/zenz-v3.2-${size}.gguf"
  dst="models/zenz-v3.2-${size}.patched.gguf"
  if [ ! -f "$src" ]; then
    curl -fL -o "$src" "https://huggingface.co/Miwa-Keita/zenz-v3.2-${size}-gguf/resolve/main/ggml-model-Q5_K_M.gguf"
  fi
  # zenz の gguf は独自の pre-tokenizer 名を持ち、本家 llama.cpp では読めない。
  # 文字単位 + バイト BPE なので "default" で同じトークン列になる(scripts/check_tokenizer.py で確認)。
  if [ ! -f "$dst" ]; then
    uv run gguf-new-metadata --pre-tokenizer default --force "$src" "$dst" >/dev/null
  fi
done

if [ ! -f dict/SKK-JISYO.L ]; then
  curl -fL https://skk-dev.github.io/dict/SKK-JISYO.L.gz | gunzip > dict/SKK-JISYO.L
fi
ls -lh models dict
