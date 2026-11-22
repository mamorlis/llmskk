# P0: LLM による SKK 候補の並べ替え検証

設計書の P0 にあたる CLI です。SKK 辞書の候補(送りなし)を、かな漢字変換に特化した小型 LLM
[zenz](https://huggingface.co/Miwa-Keita) で採点し直すと、辞書順より第 1 候補が当たるようになるか、
そして 1 回の採点が何 ms で終わるかを測ります。IME 本体はまだありません。

合格条件: LLM 並べ替えの第 1 候補正解率が辞書順より明確に高く、採点レイテンシの p95 が 50 ms 以内。

## 準備(macOS / Apple Silicon 想定)

```sh
cd eval
uv sync                      # llama-cpp-python は Mac では Metal 付きでビルドされる
./scripts/fetch_models.sh    # zenz v3.2 (small / xsmall) と SKK-JISYO.L を取得
```

zenz の gguf は独自の pre-tokenizer 名を持っていて本家 llama.cpp では読めないため、
`fetch_models.sh` が `default` に書き換えたコピー(`*.patched.gguf`)を作ります。
元の GPT-2 トークナイザと同じトークン列になることは `scripts/check_tokenizer.py` で確認できます。

## 使い方

1 問だけ試す:

```sh
uv run python -m llmskk_eval.rerank --dict dict/SKK-JISYO.L \
  --model models/zenz-v3.2-small.patched.gguf "自動販売機に" こうか
```

自分の文章で評価セットを作る(文章はこのマシンの外に出ません):

```sh
uv run python -m llmskk_eval.make_eval --dict dict/SKK-JISYO.L ~/Documents/notes/*.txt > data/eval.jsonl
```

評価する:

```sh
uv run python -m llmskk_eval.evaluate --dict dict/SKK-JISYO.L \
  --model models/zenz-v3.2-small.patched.gguf data/eval.jsonl --json data/result.json
```

Apple シリコン(M1〜M5)はチップに GPU を内蔵しているので、何も指定しなければ Metal で動きます。
GPU の効果を見たいときは、同じコマンドに `--cpu` を付けて CPU だけの結果と比べてください。

主なオプション: `--model`(small / xsmall)、`--context-chars`(LLM に渡す左文脈の文字数、0 で文脈なし)、
`--format`(プロンプト形式)、`--cpu`(Metal を使わない)。`models/` `dict/` `data/` はコミットしません。

## 仕組み

- プロンプトは `U+EE02 + 左文脈 + U+EE00 + 読み(カタカナ) + U+EE01`。各候補 + 終端記号の対数尤度を合計します。
- プロンプト部分の KV キャッシュは全候補で共有し、候補ごとに巻き戻して評価します。
- 最終スコア = LLM の対数尤度 + β × log(1 / (辞書内順位 + 1))。β は 0〜4 を試し、最良を表示します。

## 試行結果(2026-11-22、クラウドの x86 CPU 4 コア、Metal なし)

日本語版 Wikipedia の無作為な記事 6 本(約 4.9 万字)から作った 1,779 問。辞書は SKK-JISYO.L のみ。

| 設定 | 第 1 候補の正解率 | 改善 / 悪化 | p50 | p95 |
| --- | --- | --- | --- | --- |
| 辞書順 | 79.9% | — | — | — |
| small、文脈 40 字、β=0.5 | **90.6%** | 225 / 35 | 72.8 ms | 171.8 ms |
| xsmall、文脈 40 字、β=0.5 | 86.5% | 152 / 26(β=1.0 時) | 23.8 ms | 58.6 ms |
| small、文脈なし、β=0.5 | 79.9%(辞書順と同じ) | 41 / 2 | 45.9 ms | 158.8 ms |
| small、読みを先に置く形式 | 83.5% | 141 / 48 | 83.5 ms | 193.6 ms |

読み取れること:

- 精度の伸びはすべて左文脈から来ています。文脈なしでは辞書順と変わりません。
- プロンプト形式は「文脈を先に置く」方が明らかに良く、これが zenz v3 の学習形式だと考えられます。
- レイテンシはこの環境では未達です。Mac の Metal で測り直す必要があります。

注意点:

- 形態素解析の短い単位で問題を作るため、「ち(地)」「ひと(一)」のような 1〜2 文字の読みが多く、
  実際の SKK の打ち方とはずれがあります。自分の文章で作り直すと実態に近づきます。
- β は同じ評価セットで選んでいるので、最良値は少し楽観的です。
- 候補は 1 つずつ順に評価しています。複数候補を 1 回のバッチにまとめれば、レイテンシはさらに下げられる見込みです。
