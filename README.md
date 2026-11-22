# llmskk

SKK の操作モデルに LLM による変換候補の採点を組み合わせた macOS 向け IME(開発中)。

- 設計書: https://claude.ai/artifact/XgKK3K15gieqThLfh2upiD
- [`ime/`](ime/): IME 本体。[macSKK](https://github.com/mtgto/macSKK)(GPL-3.0)を履歴ごと取り込んだもの
- [`eval/`](eval/): 変換候補の並べ替えの評価。SKK 辞書の候補を変換特化 LLM で並べ替えたときの正解率とレイテンシを、自分の文章で測る CLI(アルゴリズムを改善するときに使う。もとは P0 検証用の `p0/`)

## インストール

[Releases](https://github.com/mamorlis/llmskk/releases/latest) から `llmskk-<バージョン>.pkg` をダウンロードして開きます（macOS 13.3 以降。動作を確かめているのは Apple シリコンの Mac だけです）。Apple の公証を受けたインストーラです。インストール先は「このコンピュータのすべてのユーザ用にインストール」をおすすめします。

自分でビルドした開発版を `~/Library/Input Methods` などに入れている場合は、先に消してください。同じ識別子のアプリが 2 つあると、入力ソースが増え続けることがあります（下の「注意」にある手順で macOS の登録も外してください）。

### 1. 入力ソースを追加する

システム設定 → キーボード → 入力ソースの「編集…」→「＋」→「日本語」から「ひらがな」を追加します。一覧に llmskk が見当たらないときは、検索欄をクリックすると表示されます（macOS の表示の癖です）。それでも出てこないときは、ログアウトしてログインし直してください。

### 2. SKK 辞書を入れる

辞書は同梱していません。メニューバーの入力メニューから「設定…」を開き、「辞書」の「辞書フォルダをFinderで表示」で開いたフォルダに辞書ファイルを置いて、同じ画面で有効にします。まずは [skk-dev/dict](https://github.com/skk-dev/dict) の SKK-JISYO.L がおすすめです（[SKK-JISYO.L.gz](https://skk-dev.github.io/dict/SKK-JISYO.L.gz) をダウンロードし、ダブルクリックで展開したもの）。

### 3. 言語モデルを入れる（任意）

変換候補を直前の文章に合わせて並べ替えるには、言語モデル zenz を入れます。モデルは同梱していないので、設定画面の「一般」の一番下にあるボタンから入れます。

1. 「モデルをダウンロード」を押すと、ブラウザで zenz v3.2 small（約 74 MB）のダウンロードが始まる
2. 「Models フォルダを開く」で開いたフォルダに、ダウンロードしたファイルを入れる
3. 「読み込み直す」を押す

ボタンの上に「モデル ggml-model-Q5_K_M.gguf で並べ替えます。」のように出れば使えます。モデルがなくても、辞書の順で変換できます。

### アップデートとアンインストール

新しい版が出ると通知でお知らせします（12 時間ごとに GitHub の Releases を確認します。設定の「ソフトウェアアップデート」からも確認できます）。新しい pkg を開いてそのままインストールすれば上書きされます。

アンインストールするときは、入力ソースから llmskk を外してから `/Library/Input Methods/llmskk.app`（自分専用にインストールした場合は `~/Library/Input Methods/llmskk.app`）を削除し、ログアウトしてログインし直します。設定・辞書・モデルは `~/Library/Containers/io.github.mamorlis.inputmethod.llmskk` に残るので、いらなければ削除してください。

## IME のビルドと導入(開発版)

1. 署名に使う Team ID を `ime/macSKK/Config/Team.xcconfig` に書く(git では管理しないファイル。Xcode の Signing & Capabilities で選ぶとプロジェクトファイルが書き換わってしまうので、そちらでは選ばない)。Team ID は Xcode の Settings → Accounts で確認できる

   ```sh
   cp ime/macSKK/Config/Team.xcconfig.sample ime/macSKK/Config/Team.xcconfig   # XXXXXXXXXX を自分の Team ID に書き換える
   ```

   そのあと `ime/macSKK.xcodeproj` を Xcode で開く
2. ⌘B でビルドし、Product → Show Build Folder in Finder の Products/Debug にある `llmskk.app` を `~/Library/Input Methods` にコピーする
3. ログアウトして再ログインし、システム設定 → キーボード → 入力ソース → 編集… → 日本語 から「ひらがな」を追加する
4. 辞書を置いて、IME の設定画面の「辞書」で有効にする

```sh
D=~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Dictionaries
mkdir -p "$D" && cp eval/dict/SKK-JISYO.L "$D/"   # eval/scripts/fetch_models.sh で取得済みのもの
```

### 直前の文章に合わせて変換候補を並べ替える

変換特化の言語モデル [zenz](https://huggingface.co/Miwa-Keita)(CC-BY-SA 4.0)を [llama.cpp](https://github.com/ggml-org/llama.cpp)(MIT)で動かし、直前に確定した文字列(最大 40 文字)をもとに辞書の候補を並べ替えます。llama.cpp は公式リリースの xcframework を `ime/LlamaFramework` の Swift Package から使うので、初回のビルド時に Xcode が自動でダウンロードします。

モデルは設定画面の「一般」の一番下から入れます。

1. 「モデルをダウンロード」を押すと、ブラウザで zenz v3.2 small(約 74 MB)のダウンロードが始まる
2. 「Models フォルダを開く」で開いたフォルダ(`~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Models`)に、ダウンロードしたファイルを入れる
3. 「読み込み直す」を押す

Hugging Face で配布されている gguf をそのまま使えます(pre-tokenizer 名は読み込み時に上書きします)。フォルダに gguf が複数あるときは名前順で最初のものを使います。IME 本体は入力した文字を扱うプロセスなのでネットワークに接続せず、ダウンロードはブラウザに任せています。

IME の設定画面の「一般」にある「直前の文章に合わせて変換候補を並べ替える」で切り替えます(初期値はオン)。選んだことのある候補(ユーザー辞書にあるもの)には加点したうえで並べ替えます。直前の文章がないときはユーザー辞書の順序のまま先頭に固定します。採点が 50 ms 以内に終わらないときは辞書順で表示します。モデルは IME 本体とは別のプロセス(`CandidateScorerService.xpc`)で動かすので、モデルの読み込みや計算で落ちても IME はそのまま辞書順で使えます。そのプロセスが落ちたときは自動でモデルを読み込み直します（続けて 3 回落ちたら諦めるので、設定画面の「読み込み直す」でやり直してください）。確定した文字列はメモリ上にだけ持ち、ディスクには書きません。入力先のアプリやテキスト欄が切り替わったとき、クリックや矢印キーでカーソルが動いたとき、⌘V などのショートカットを使ったときは捨てます(バックスペースでは 1 文字だけ消します)。

### ライブ変換

設定の「一般」で「ライブ変換」をオンにすると（初期値はオフ）、▽ で打っている読み全体を、zenz が直前の文章に合わせてその場で漢字かな交じりに変換して表示します。たとえば「きょうはいいてんきですね」は「今日はいい天気ですね」と表示されます。辞書にない語や、文節をまたぐ文もまとめて変換します。

- Enter で表示どおりに確定します（ユーザー辞書には登録しません）。
- スペースではこれまでどおり辞書の候補を選びます。
- 変換は裏で行い、結果が届くまでは打った続きをかなのまま表示します。
- zenz は生成なので誤ることがあります。変換結果のかなが読みと合わないとき（「すもももももももものうち」の「も」が落ちたときなど）は使わず、かなのまま表示します。
- ひらがな入力のときだけ動きます。送り仮名を入力中やカーソルを動かしたときは使いません。

### 予測入力

読みを途中まで打つと、その読みで始まる語の変換候補を補完候補として出します（設定の「補完」にある「変換候補を補完候補として表示」、初期値はオン）。言語モデルが使えるときは、これを直前の文章に合わせて並べ替えます。たとえば「今日はいい」のあとに「てん」と打つと「天気」が先頭に来ます。候補ごとに読みが違うので、読みと表記の組のもっともらしさで比べます。先頭の候補は、入力中の読みのすぐ後ろにも薄い色で表示します。Tab か上下キーで補完候補を選べます（薄い色の表示に対応していないアプリでは、普通の未確定文字列と同じ見た目になります）。

初期設定では、補完候補は選んだことのある語（ユーザー辞書）からだけ探します。設定の「補完」で「ユーザー辞書だけでなくすべての辞書から補完を探す」をオンにすると、SKK-JISYO.L などの語も候補になります。このとき、言語モデルで採点するのは選んだことのある語と読みの短い語を合わせて 20 個までで、それ以外は辞書の順のまま後ろに並びます。

### 続きの予測

設定の「一般」で「続きを予測」をオンにすると（初期値はオフ、「変換候補を文脈で並べ替える」がオンのときだけ選べます）、確定した直後に、まだ打っていない続きの語を zenz で予測してパネルに出します。たとえば「お世話になって」と確定すると「おります。」「ます。」などが出ます。Tab か上下キー（Ctrl-N・Ctrl-P）で候補を選び始め、Tab・Shift-Tab・上下で選ぶ候補を変えて、Enter か数字キーで確定します。確定するとその続きをまた予測します。ほかのキーを打つと候補は消え、そのまま普通に入力が続きます。Terminal は未確定文字列がないと Tab を IME に渡さないので、Terminal では先頭の候補をカーソル位置に薄い未確定文字列としても出します。薄い表示のまま Enter を押すと表示どおりに確定し、Esc で消せます（コマンドをそのまま実行したいときは Esc のあとに Enter を押してください）。

zenz は読み（カタカナ）も文脈から続けて生成できるので、直前の文章のあとに読みを数文字生成してから、それを変換して続きにします。読みの 1 文字目がもっともらしい順に 5 通りに分け、句読点を出したところか 8 文字で切ります（長く伸ばすほど話がそれていくため）。

識別子は `io.github.mamorlis.inputmethod.llmskk` なので、リリース版 macSKK と並べて入れても設定や辞書は共有しません。

**注意:** 同じ識別子のアプリを別の名前で 2 つ入れると、入力ソースが増え続けることがあります(以前の開発版を `macSKK.app` として入れていた場合など)。入れ替える前に古いアプリを消し、macOS の登録も外してください。

```sh
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
rm -rf ~/Library/Input\ Methods/macSKK.app
$LSR -u ~/Library/Input\ Methods/macSKK.app
$LSR -dump | grep -E "path: .*/(llmskk|macSKK)\.app" | sort -u   # llmskk.app の 1 行だけになっていること
```

## バージョンと更新の確認

llmskk のバージョンは macSKK とは別に 0.1.0 から数えます(Xcode の MARKETING_VERSION)。設定画面の「ソフトウェアアップデート」と定期的な更新の確認は、このリポジトリの GitHub Releases の最新版を見ます。リリースを作るときは、リリースの名前を `0.2.0` のように数字だけの形にしてください(名前からバージョンを読み取ります)。リリースがまだ 1 つもないあいだは、手動で確認すると取得失敗と表示されます。

リリース（署名・公証した pkg）の作り方は [RELEASING.md](RELEASING.md) にあります。

上流の更新を取り込むと MARKETING_VERSION が macSKK の番号で衝突することがあるので、そのときは llmskk の番号を残してください。

## 上流 macSKK の更新を取り込む

`ime/` は `git subtree` で取り込んでいます。上流の更新は次で反映します。

```sh
git subtree pull --prefix=ime https://github.com/mtgto/macSKK main
```

## ライセンス

GPL-3.0。`ime/` 以下は macSKK の著作権表示とライセンスに従います。IME が採点に使う llama.cpp(MIT)と、それに含まれるソフトウェアのライセンス表示は `ime/macSKK/Credits.rtf`(llmskk.app の Resources に同梱)の末尾にあります。zenz のモデル(CC BY-SA 4.0)は同梱していません。
