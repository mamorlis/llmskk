# eval: 変換候補の並べ替えの評価

SKK 辞書の候補(送りなし)を、かな漢字変換に特化した小型 LLM [zenz](https://huggingface.co/Miwa-Keita) で採点して並べ替えたときに、
第 1 候補がどれだけ当たるようになるか、1 回の採点に何 ms かかるかを測る Python の CLI です。
IME 本体(`ime/`)をビルドしなくても、手元の文章で並べ替えのやり方を試して比べられます。

もとは設計書の P0(IME を作る前に、並べ替えの効果と速さを確かめる検証)のために作ったもので、
P0 の合格後に `p0/` から `eval/` に改名しました。

## 何に使うか

並べ替えのやり方を変えるとき、変える前と後で同じ評価セットの数字を比べます。試せるもの:

- 辞書順をどれだけ残すか(β。`evaluate` は 0 / 0.5 / 1 / 2 / 4 を一度に試します)
- LLM に渡す左文脈の長さ(`--context-chars`)
- 採点する候補の数(`--max-candidates`)
- プロンプトの形式(`--format`)
- モデル(zenz の small / xsmall など、`--model` に渡す gguf)

ここで良かった設定は IME 側に移します。対応する場所は次のとおりです。

| eval | IME |
| --- | --- |
| `llmskk_eval/scorer.py` の `ZenzScorer`(候補の対数尤度を出す) | `ime/CandidateScorerService/ZenzScorer.swift` |
| `combine`(β で辞書順と混ぜる)、`--context-chars` | `ime/macSKK/CandidateRanker.swift` の `beta`(0.5)、`contextLength`(40) |

IME との違い:

- eval は候補を 1 つずつ順に計算しますが、IME は全候補を 1 回のバッチで計算します。レイテンシは IME の方が短く出ます。
- ユーザー辞書の候補への加点、動的補完、ライブ変換、予測入力は eval にはありません。

## 準備(macOS / Apple Silicon 想定)

```sh
cd eval
uv sync                      # llama-cpp-python は Mac では Metal 付きでビルドされる
./scripts/fetch_models.sh    # zenz v3.2 (small / xsmall) と SKK-JISYO.L を取得
```

zenz の gguf は独自の pre-tokenizer 名を持っていて本家 llama.cpp では読めないため、
`fetch_models.sh` が `default` に書き換えたコピー(`*.patched.gguf`)を作ります。
元の GPT-2 トークナイザと同じトークン列になることは `scripts/check_tokenizer.py` で確認できます。
(IME は gguf を書き換えず、読み込むときに同じ上書きをしています。)

`models/` `dict/` `data/` はコミットしません。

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

第 1 候補の正解率と MRR を辞書順・各 β で並べ、最良の β で改善・悪化した問題の例と、採点レイテンシ(p50 / p95 / 最大)を表示します。
`--json` を付けると要約を保存するので、変更の前後で比べるときに使ってください。

Apple シリコン(M1〜M5)はチップに GPU を内蔵しているので、何も指定しなければ Metal で動きます。
GPU の効果を見たいときは、同じコマンドに `--cpu` を付けて CPU だけの結果と比べてください。

主なオプション: `--model`(small / xsmall)、`--context-chars`(LLM に渡す左文脈の文字数、0 で文脈なし)、
`--max-candidates`(採点する候補の上限)、`--format`(プロンプト形式)、`--cpu`(Metal を使わない)、`--show`(表示する例の数)。

比べるときの注意:

- 評価セットは一度作ったら同じものを使い回してください。`make_eval --limit` で問題数を絞るときは `--seed` を固定します。
- β などを同じ評価セットで選ぶと、最良値は少し楽観的になります。文章を分けて、選ぶ用と確かめる用の 2 つを作るとより確かです。

## 仕組み

- プロンプトは `U+EE02 + 左文脈 + U+EE00 + 読み(カタカナ) + U+EE01`。各候補 + 終端記号の対数尤度を合計します。
- プロンプト部分の KV キャッシュは全候補で共有し、候補ごとに巻き戻して評価します。
- 最終スコア = LLM の対数尤度 + β × log(1 / (辞書内順位 + 1))。

## これまでの結果

### Mac(M5、Metal)、自分の文章(2026-11-22)

自分の文章から作った 2,333 問。辞書は SKK-JISYO.L。

| 設定 | 第 1 候補の正解率 | 改善 / 悪化 | p50 | p95 | 最大 |
| --- | --- | --- | --- | --- | --- |
| 辞書順 | 89.2% | — | — | — | — |
| small、文脈 40 字、β=0.5 | **96.9%** | 198 / 20 | 14.2 ms | 50.4 ms | 142 ms |

P0 の合格条件は「LLM 並べ替えの第 1 候補正解率が辞書順より明確に高く、採点レイテンシの p95 が 50 ms 以内」でした。
精度は条件を満たし、p95 もほぼ 50 ms だったので合格とし、macSKK をフォークして IME を作り始めました。

### クラウドの x86 CPU 4 コア、Metal なし(2026-11-22)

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

注意点:

- 形態素解析の短い単位で問題を作るため、「ち(地)」「ひと(一)」のような 1〜2 文字の読みが多く、
  実際の SKK の打ち方とはずれがあります。自分の文章で作り直すと実態に近づきます。
