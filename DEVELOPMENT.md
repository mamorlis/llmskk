# llmskk の開発

llmskk を自分でビルドしたり、手を入れたりするときの説明です。インストールや機能、設定などの使い方は [README.md](README.md)、リリース（署名・公証した pkg）の作り方は [RELEASING.md](RELEASING.md) にあります。

## リポジトリの構成

- [`ime/`](ime/): IME 本体。[macSKK](https://github.com/mtgto/macSKK) (GPL-3.0-or-later) を履歴ごと取り込んだもの（[上流の更新を取り込む](#上流-macskk-の更新を取り込む)）
- [`eval/`](eval/): 変換候補の並べ替えの評価。SKK 辞書の候補を変換特化 LLM で並べ替えたときの正解率とレイテンシを、自分の文章で測る CLI（アルゴリズムを改善するときに使う。もとは P0 検証用の `p0/`）
- [`release/`](release/): 署名・公証した pkg を作るスクリプト（[RELEASING.md](RELEASING.md)）
- [`.github/workflows/`](.github/workflows/): CI の `test`（[テストと CI](#テストと-ci)）と、リリース用の `release`

## IME のビルドと導入（開発版）

1. 署名に使う Team ID を `ime/macSKK/Config/Team.xcconfig` に書く（git では管理しないファイル。Xcode の Signing & Capabilities で選ぶとプロジェクトファイルが書き換わってしまうので、そちらでは選ばない）。Team ID は Xcode の Settings → Accounts で確認できる

   ```sh
   cp ime/macSKK/Config/Team.xcconfig.sample ime/macSKK/Config/Team.xcconfig   # XXXXXXXXXX を自分の Team ID に書き換える
   ```

   Team.xcconfig がなくてもビルドは通りますが、Team なしの署名（Sign to Run Locally）になり、言語モデルを読み込めません。モデルは IME 本体のコンテナ（`~/Library/Containers/io.github.mamorlis.inputmethod.llmskk`）にあり、それを別のプロセスの採点サービス（`CandidateScorerService.xpc`）が読むためです。macOS は、別のアプリのコンテナを読ませるかどうかを署名で決めます。リリース版（pkg）を使ったことのある Mac では、開発版もリリース版と同じ Team で署名してください。Team が違っても読めないことがあります。このとき設定画面には「モデルのファイルはありますが、モデルを動かすサービスから読めませんでした」と出ます。`git worktree` などで別の作業フォルダを作ったときは、Team.xcconfig もそこへコピーします。

   コマンドラインの `xcodebuild` でビルドするときは、先に Xcode の Settings → Accounts でその Team に入っている Apple ID にサインインしておき、`-allowProvisioningUpdates` を付けます。署名用の証明書（Apple Development）がない Mac では、そのとき自動で作られます。

   そのあと `ime/macSKK.xcodeproj` を Xcode で開く
2. ⌘B でビルドし、Product → Show Build Folder in Finder の Products/Debug にある `llmskk.app` を `~/Library/Input Methods` にコピーする
3. ログアウトして再ログインし、システム設定 → キーボード → 入力ソース → 編集… → 日本語 から「ひらがな」を追加する
4. 辞書を入れる。リリース版と同じく、IME の設定画面の「辞書」の「辞書を追加」で入れられる（[README の手順 2](README.md#2-skk-辞書を入れる)）。`eval/` で取得済みの辞書を使うときは、次のように置いてから同じ画面で有効にする

```sh
D=~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Dictionaries
mkdir -p "$D" && cp eval/dict/SKK-JISYO.L "$D/"   # eval/scripts/fetch_models.sh で取得済みのもの
```

言語モデルは、リリース版と同じく設定画面のボタンから入れます（[README の手順 3](README.md#3-言語モデルを入れる任意)）。llama.cpp は公式リリースの xcframework を `ime/LlamaFramework` の Swift Package から使うので、初回のビルド時に Xcode が自動でダウンロードします。

開発版の識別子はリリース版と同じ `io.github.mamorlis.inputmethod.llmskk` です。同じ識別子のアプリが 2 つ入っていると、入力ソースが増え続けることがあります。リリース版（pkg）を入れている Mac で開発版を試すときは、先にリリース版を消して macOS の登録も外してください。開発版からリリース版に戻すときも同じです。

```sh
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
sudo rm -rf "/Library/Input Methods/llmskk.app"           # リリース版（すべてのユーザ用に入れた場合）
$LSR -u "/Library/Input Methods/llmskk.app"
$LSR -dump | grep -E "path: .*/llmskk\.app" | sort -u   # 残すほうの llmskk.app だけになっていること
```

Xcode のビルドフォルダ（DerivedData）にある llmskk.app が出ることもあります。気になるときは同じく `-u` で外してください。

## テストと CI

GitHub Actions のワークフロー `test`（[.github/workflows/test.yml](.github/workflows/test.yml)）が、`ime/` の IME 本体を変えた PR と main への push ごとに、ビルドとユニットテストを実行します。上流 macSKK の `ime/.github/workflows/test.yml` を元にしたものです（`ime/.github` は GitHub に読まれません）。CI には署名の Team がないので、`DEVELOPMENT_TEAM` を空にしてビルドしています。

手元では Xcode で ⌘U を押すか、CI と同じようにターミナルで実行します。

```sh
cd ime && xcodebuild -scheme macSKK DEVELOPMENT_TEAM= test
```

`release/` やワークフロー `release` を変えた PR では、署名なしでビルドと pkg の組み立てができるかも確かめます（[RELEASING.md の「仕組み」](RELEASING.md#仕組み)）。

## 並べ替えの評価（eval/）

並べ替えのアルゴリズムを変えるときは、[`eval/`](eval/) で変える前と後の第 1 候補の正解率とレイテンシを比べます。選んだことのある候補（ユーザー辞書）の扱いを変えるときは `evaluate_learning` で、単語登録の案の作り方を変えるときは `evaluate_suggest` で、打ち間違いの直し方を変えるときは `evaluate_fuzzy`（動的補完）と `evaluate_typo`（変換）で比べます。準備や使い方、IME 側の対応する場所は [eval/README.md](eval/README.md) にあります。

## 仕組みのメモ

用語: 「文脈変換」は、直前の文章に合わせて変換候補を言語モデルで並べ替える llmskk の機能です。「動的補完」は、読みを途中まで打ったときにその読みで始まる候補を出す macSKK の機能です。「予測入力」は、確定した文の続きを読みを打たずに出す llmskk の機能です。「単語登録の案」は、辞書にない語で単語登録に入ったときに、言語モデルが作った登録する語の案を 1 つだけ登録欄に薄く出す llmskk の機能です。コードの名前には前の呼び方が残っているものがあります（文脈変換の設定キー `rerankCandidates`、予測入力の設定キー `predictNextWords`、動的補完の薄い表示の設定キー `showInlinePrediction` など）。設定キーは変えると今の設定が消えるので、そのままにしてください。

### 文脈変換

変換特化の言語モデル [zenz](https://huggingface.co/Miwa-Keita) (CC BY-SA 4.0) を [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) で動かし、直前に確定した文字列（最大 40 文字）をもとに辞書の候補を並べ替えます。

- モデルは IME 本体とは別のプロセス（XPC サービス `CandidateScorerService.xpc`）で動かします。落ちても IME は辞書順で動き続け、モデルは自動で読み込み直します（続けて 3 回落ちたら諦めます）。
- Hugging Face で配布されている gguf をそのまま使えるように、pre-tokenizer 名は読み込み時に上書きします（gguf は書き換えません）。
- IME 本体は入力した文字を扱うプロセスなのでネットワークに接続しません。モデルのダウンロードは、次の「辞書とモデルの自動ダウンロード」か、ブラウザで行います。
- 採点が 50 ms 以内に終わらないときは辞書順で表示します。
- 前回選んだ候補（ユーザー辞書の先頭の候補）は、標準の SKK と同じく文脈によらず先頭に固定し、2 番目以降だけを並べ替えます。2 番目以降のユーザー辞書の候補には 2.0 を足します。左文脈がないときは、先頭に並ぶユーザー辞書の候補をすべて固定します（`CandidateRanker.protectedCount`）。動的補完も同じ規則（`CandidateRanker.rerankCompletions`）で、今の読みで始まる語のうち最後に選んだ語を先頭に固定します。ライブ変換も、読み全体がユーザー辞書にあるときは zenz に頼まず、その先頭の語を表示します（`StateMachine.learnedLiveConversion`）。読みの先頭だけがユーザー辞書にあるときは、続きを打ってもその語を残します（`LearnedHead`）。まず zenz で読み全体を変換し、結果の先頭が、もっと長い見出し（有効な辞書すべて。送りありとカタカナ・英字の語を含む）の語になっていればそのまま使い、なっていなければ、先頭を学習した語に決めて続きだけを生成し直します（`ZenzScorer.convert` の `prefix`）。続きの読みだけを別に変換すると「節」のあとの「の」のような助詞で失敗しやすいので、読み全体を渡したまま先頭の表記だけを決めます。見えた語をバックスペースで取り消したときは、その ▽ では残しません。ライブ変換の表示を確定したときは、表示の先頭から漢字だけが続く部分をユーザー辞書に登録します。読みは表示の残りのかなと読みを突き合わせて決め、一通りに決まらないときは登録しません（`StateMachine.leadingKanjiEntry`）。

### 辞書とモデルの自動ダウンロード

設定画面の「辞書を追加」と「モデルを追加」の「入れる」は、版を固定した URL からファイルを取得し、サイズと SHA-256 が埋め込んだ値と一致したときだけ入れます (`ime/macSKK/ResourceInstaller.swift`)。

- ダウンロードは、ネットワークに接続できる XPC サービス `FetchUpdateService.xpc`（更新の確認と同じもの）が行います。IME 本体は自分のコンテナの一時フォルダにファイルを作って `FileHandle` を渡し、サービスはそこに書き込むだけです（`maxBytes` を超えたら止めます）。
- 確かめるのは IME 本体です。一致したときだけ辞書フォルダや Models フォルダに移すので、書きかけや改ざんされたファイルを辞書フォルダの監視やモデルの読み込みが拾うことはありません。
- 改ざんの検知が目的なので、ハッシュは MD5 ではなく SHA-256 を使います（MD5 は同じ値になる 2 つのファイルを意図して作れることが知られています）。
- URL はコミットを指定しているので、配布元に新しい版が出ても中身は変わらず、ハッシュは合ったままです。新しい版には llmskk の更新で切り替えます。配布元のリポジトリが消えたり履歴が書き換えられたりすると自動では入れられなくなりますが、手動（ブラウザ）ではそのまま入れられます。
- 手動で入れたファイルは確かめません。新しい版やほかの辞書・モデルを使いたい人は手動で入れます。

辞書の一覧は `DownloadableDictionary.all` です。配布ページ（https://skk-dev.github.io/dict/ ）の辞書のうち、llmskk で使える 16 個を、配布ページの分け方（`DownloadableDictionary.Category`）で並べています。次のものは入れていません。

- 編纂用（wrong、wrong.annotated、pubdic+）
- SKK-JISYO.L に含まれる基本辞書（S、M、ML、L.unannotated）。L にない候補は M の 35 個と、ML・L.unannotated の 1 個だけです。注釈は設定で隠せます。
- 見出しに漢字を含み、▽ で打てない辞書（itaiji、itaiji.JIS3_4、mazegaki）。itaiji でかなの見出しは 1,520 個のうち 8 個だけです。
- 候補が Emacs Lisp の関数で、llmskk では実行できない辞書（lisp）

設定画面では分けたものごとに見出しを付け、辞書ごとにライセンス（`DownloadableDictionary.License`）を出します。ほとんどは GPL 2 以降で、okinawa・zipcode・office.zipcode はパブリックドメイン、edict は EDICT（EDRDG）をもとにした CC BY-SA 3.0 です。どれも EUC-JP（JIS3_4 などは EUC-JIS-2004）で、入れたあとは EUC-JP として読むように設定してから有効にします（`SettingsViewModel.enableDict(filename:type:)`）。zipcode と office.zipcode はリポジトリの zipcode/ にあり、配布ページでは zipcode.tar.gz、edict は SKK-JISYO.edict.tar.gz なので、`skkDevDict(filename:size:sha256:directory:archive:)` でリポジトリの場所と手動で入れるときのファイルを指定します。一覧に足すときは、ファイルの先頭の coding 指定で文字コードを確かめ、ライセンスを辞書の先頭の注記で確かめます。

手動で辞書フォルダに置いた辞書は、`FileDictType.detect(fileURL:)` で文字コードを推測して一覧に足します（`ime/macSKK/FileDictType+Detection.swift`）。先頭 64 KB（gzip は展開したもの）を見て、UTF-8 の BOM があれば UTF-8、ASCII 以外のバイトがあれば UTF-8 として正しく読めるかで UTF-8 か EUC-JP を決めます。nkf などで変換すると先頭の coding 指定が元のまま残ることがあるので、指定より中身を優先します。ASCII だけのときは先頭の行の coding 指定、それもなければ名前（utf8 を含むか）で決めます。

EUC-JP の辞書は、EUC-JIS-2004（JIS X 0213）として自前の表で読みます（`ime/macSKK/Data+EucJis2004.swift`）。EUC-JIS-2004 は EUC-JP の上位互換なので、EUC-JP と EUC-JIS-2004 を分けません。以前は macSKK と同じく iconv の EUC-JISX0213 で読んでいましたが、macOS 14 から iconv が GNU libiconv から別の実装に変わり、「か゚」のように Unicode の 2 つの値で表す字を含む JIS3_4 などを読めなくなったためです。表（`ime/macSKK/EucJis2004Table.swift`）は Project X0213 の対応表から `ime/script/generate-euc-jis-2004-table.py` で作り、GNU libiconv と同じ結果になるように 2 字（‾ と ¥ を全角の ￣ と ￥ に）だけ変えています。skk-dev/dict の辞書 25 個で、glibc の iconv の EUC-JISX0213 と同じ結果になることを確かめています。

辞書の行は、区切りの空白・/・;・[・] を文字（書記素クラスタ）ではなく UTF-8 のバイトで探して分けます（`ime/macSKK/Entry.swift`、上流 macSKK からの変更）。JIS3_4 の「nasalized /̃;(diacritic)/」のように / のすぐ後ろに合成用の記号があると、文字単位では「/̃」が 1 文字になって区切れないためです。skk-dev/dict の辞書 25 個で、JIS3_4 のこの 70 行のほかは前と同じに読めることを確かめています（SKK-JISYO.L の行の解析は約 2 倍速くなりました）。

モデルの一覧は `DownloadableModel.all` です。どれも Miwa-Keita さんが Hugging Face で CC BY-SA 4.0 で公開している zenz v3 系（v3.2・v3.1 の small と xsmall、v3 の small）の gguf（Q5_K_M）で、プロンプトの形式（`U+EE02 + 左文脈 + U+EE00 + 読み + U+EE01`）が同じなので、どれを選んでも同じコードで動きます。一覧に足すときは、再配布できるライセンスであることと、プロンプトの形式が同じであることを確かめます（RWKV-7 の Nagamochi のように形式や仕組みが違うモデルは、そのままでは足せません）。

- Hugging Face ではどのモデルもファイル名が `ggml-model-Q5_K_M.gguf` なので、Models フォルダに並べて置けるように、リポジトリ名から作った名前（`zenz-v3.2-small-Q5_K_M.gguf` など）で入れます（`DownloadableResource.zenzModel`）。
- 使うモデルは設定の「使うモデル」（キー `zenzModel`、Models フォルダのファイル名）で選びます。空のときやそのファイルがないときは、選べなかった版と同じく名前順で最初の gguf を使います（`ModelFiles.resolve`）。入れたモデルがどれかは Mac ごとに違うので、iCloud では同期しません。
- 採点サービスが同時に持つモデルは 1 つです。切り替えると、「読み込み直す」と同じく新しい接続で読み込ませ、サービスは前のモデルを捨ててから新しいモデルを読み込みます（`ScorerHost.load`）。
- Models フォルダのファイルが一覧のどのモデルかは `ModelFiles.installedModels` で調べます。一覧と名前とサイズが同じファイルはそのモデルとし、名前が違ってもサイズが同じものは SHA-256 で確かめます（ファイルごとに覚えておき、求め直しません）。ブラウザで入れたファイルや、前の版が `ggml-model-Q5_K_M.gguf` という名前で入れた zenz v3.2 small も「入っています」になり、「使うモデル」にはモデルの名前とファイル名を出します。

新しい版に上げるときは、`DownloadableResource` の URL のコミット（辞書は `skkDevDictCommit`）、`size`、`sha256` をまとめて書き換えます。

```sh
# 辞書: skk-dev/dict の master の最新のコミットを調べて、そのコミットの各辞書のサイズと SHA-256 を求める
C=$(git ls-remote https://github.com/skk-dev/dict refs/heads/master | cut -f1)
for f in SKK-JISYO.L \
         SKK-JISYO.jinmei SKK-JISYO.fullname SKK-JISYO.geo SKK-JISYO.propernoun SKK-JISYO.station \
         SKK-JISYO.law SKK-JISYO.okinawa SKK-JISYO.china_taiwan \
         SKK-JISYO.assoc SKK-JISYO.edict zipcode/SKK-JISYO.zipcode zipcode/SKK-JISYO.office.zipcode \
         SKK-JISYO.JIS2 SKK-JISYO.JIS3_4 SKK-JISYO.JIS2004; do
  n=$(basename "$f")
  curl -fsL "https://raw.githubusercontent.com/skk-dev/dict/$C/$f" -o "$n"
  echo "$f $(wc -c < "$n") $(shasum -a 256 "$n" | cut -d' ' -f1) $(head -1 "$n")"
done

# zenz: リポジトリごとに、コミット (sha) と gguf のサイズ・SHA-256 (lfs.size、lfs.sha256) を出す
for r in zenz-v3.2-small-gguf zenz-v3.2-xsmall-gguf zenz-v3.1-small-gguf zenz-v3.1-xsmall-gguf zenz-v3-small-gguf; do
  curl -s "https://huggingface.co/api/models/Miwa-Keita/$r?blobs=true" |
    jq -c '{repo: .id, sha, files: [.siblings[] | select(.lfs) | {rfilename, size: .lfs.size, sha256: .lfs.sha256}]}'
done
```

### 動的補完の並べ替え

動的補完で単語を出すとき（macSKK の「変換候補を補完候補として表示」がオンのとき）の候補は、候補ごとに読みが違うので、読みと表記の組のもっともらしさで比べます。

### 予測入力

確定した文の続きを、読みを打たずに出します。zenz は読み（カタカナ）も文脈から続けて生成できるので、直前の文章のあとに読みを数文字生成してから、それを変換して続きにします。読みの 1 文字目がもっともらしい順に 5 通りに分け、句読点を出したところか 8 文字で切ります（長く伸ばすほど話がそれていくため）。

### 単語登録の案

辞書にない語で単語登録に入ったとき、zenz に登録する語の案を作らせて、1 つだけ登録欄に薄く出します（選ぶのは `ime/macSKK/UnknownWordSuggestion.swift`、生成は `ZenzScorer.suggest`）。SKK の「辞書にない語はすぐ単語登録し、次からは最初に出す」流れを変えないよう、変換候補の一覧には混ぜず、単語登録に入るところも変えません。Tab で登録欄に入れ、Enter はふつうの単語登録のままです。

- プロンプトは文脈変換と同じで、読み（送りありは送り仮名を含む）に続く変換結果をビーム幅 4 のビームサーチで生成します。ビームは 1 回のバッチでまとめて計算し、ビームごとに親の seq を写してから 1 トークン足します。
- 読みのかなと合わないもの、記号などを含むもの、見せた辞書の候補と同じもの、読みのひらがなそのままのものは除き、いちばん上を案にします。使えない案は生成の中で数えないので、作る案は 1 つです（上位に届かない枝をすぐ切れるので速い）。
- 送りありは、送り仮名で終わり、その前の字がひらがなでない案だけを数え（`ZenzScorer.endsWithOkuri`。SKK では送り仮名を最後の漢字のすぐあとから打つため、「かりた*て」に「駆りた」は出さない）、送り仮名の前までを案にします。送り仮名で終わる案に絞らないと、「つ*ぐ」の「継」のように送り仮名まで漢字にした案がビームを占めて、案を出せないことがあります。
- 案の漢字の読みを辞書の見出しで確かめてから選ぶやり方も試しましたが、熟字訓や名のりなどの正解まで捨ててしまうので使っていません（[eval/README.md](eval/README.md#辞書にない語の案の評価)）。
- 案は単語登録の状態（`RegisterState.suggestion`）に持たせ、登録欄が空で未確定ローマ字もないあいだだけ表示します。文字を入れると `RegisterState` を作り直すので、案は消えます。
- 生成は裏で行い（締め切りは 0.5 秒）、届いたときにまだ同じ単語登録で登録欄が空なら表示します。設定キーは `suggestUnknownWords` です。

### 打ち間違いの直し

▽で打ったローマ字の打鍵を `StateMachine` が覚えておき（`composingKeys`）、1 か所直した読みを作ります（`ime/macSKK/FuzzyCompletion.swift`。隣のキー、打ち漏らし、余計な 1 打、2 打の入れ替え）。かなではなく打鍵を直すのは、ローマ字にならない打鍵（"kz" の k など）は変換で捨てられてかなに残らないためです。覚えた打鍵は使うときにかなに戻して今の読みと照らし、合わないとき（カーソルを動かした、補完で読みを置き換えたなど）は読みのかなを打鍵に戻したものを使います。

- 動的補完（設定キー `fuzzyCompletion`）: 打った読みで始まる見出しがどの辞書にもないときだけ、直した読みで始まるユーザー辞書の見出しを最近選んだ順に 5 個まで出します（`UserDict.Snapshot.fuzzyCompletions`）。言語モデルは使いません。打った読みで始まる見出しがあるときも探すと、初めての語を正しく打つたびに関係のない語が出てしまいます。
- 変換（設定キー `fixTyposInConversion`、`ime/macSKK/TypoCorrection.swift`）: 候補がないとき、または候補を最後まで見たとき、単語登録に入る前に、直した読みのうち辞書の見出しになるものの候補（読みごとに 3 個、全体で 17 個まで）を `scoreCompletions`（読みと表記の組の対数尤度）で採点し、いちばん上を 1 つだけ出します。打ち間違えた読みは文脈に合わないので、正しい読みの組のほうが高くなります。
- 打った読みのカタカナ・ひらがなと、打った読みを変換したもの（ライブ変換と同じ貪欲生成。ライブ変換の結果があればそれ）も一緒に採点し、直した候補がそれより低ければ出しません。辞書にないカタカナ語や複合語を正しく打ったときに、似た読みの語を出さないためです。
- 出す候補は見出し（`Candidate.original`）に直した読みを持つので、確定すると直した読みでユーザー辞書に入ります。もう一度スペースを押すと、候補を最後まで見たときと同じく、打った読みで単語登録に入ります。直した候補は注釈の見出しで見分けます（`TypoCorrection.isCorrection`）。
- 送りありは送り仮名の前だけを直します。送り仮名の入力中も送り仮名の前の打鍵を残しておき、送り仮名の前の読みになるところまでを使います。送りありの見出しは送り仮名の子音まで一致する必要があるので、送りなし（4 打以上、直した読みが 3 文字以上）より短い読みも直します。
- ライブ変換がオンで、送りありの送り仮名の前の表示がひらがなで終わるときは、確定して次の ▽ を始める動き（`startNextComposingIfLiveConversion`）を先にします。

### あとから変換

英数モードで C-j（`.hiragana` のキー）を押したとき、設定キー `retroConversion` がオンなら `StateMachine.retroConvert` がキャレットの直前のローマ字を置き換えます。変換するものがなければ false を返し、これまでどおりかなモードに切り替えます。

- 入力先の文字は `attributedSubstring(from:)` でキャレットの手前 200 文字（UTF-16）まで読み、`RetroConversion.target` で範囲を決めます。英字・`-`・`,` `.` と語の間の空白をさかのぼり、後ろの語から順に、ローマ字かな変換ルールで打鍵を捨てずにかなにできる語（`RetroConversion.kana`）だけを含めます。`/` の直後まで含めたときは `/` も置き換えます。
- 置き換えは `InputMethodEvent.replaceText`（範囲を指定した `insertText`）で、範囲はキャレットの直前で終わります。確定アンドゥと同じ `ReplacementRangeSupport` を見て、iTerm2・Hyper では何もしません（Terminal はキャレットの直前で終わる範囲なら置き換えられます）。
- 文は `ZenzScorer.convert`（ライブ変換と同じ貪欲生成）で変換し、左文脈は変換する範囲の手前の文字列です（`contextBuffer` ではなく入力先から読んだもの。英数モードで打った文やクリックで動いたあとでも文脈がとれます）。大文字を含む 1 語は `RetroConversion.skkWord` で SKK の大文字の規則で読み、辞書を引きます（送りなしは辞書の候補を先に、送りありは ▽ と同じく送りありの辞書で）。辞書に候補がなければ文として変換します。
- 置き換えた直後にもう一度押すと `reopenRetroConversion` が確定アンドゥと同じく `undoFixedText` で ▼ に戻します。このときに `ZenzScorer.convertCandidates`（単語登録の案と共通のビームサーチ `beamSearch`、句読点やかっこも使える）で上位 4 つを作り、置き換えた文字列のすぐ後ろに足します。候補選択中は `retroConversionOriginal` に元の文字列を持ち、キャンセルや前候補で ▽ に戻ったら元の文字列で確定し直します（`finishRetroConversionSelecting`）。最後まで見ても単語登録には入りません。
- 辞書にない文やひらがな・カタカナ・ローマ字の候補は `saveToUserDict: false` で、ユーザー辞書に覚えません。辞書の候補で置き換えたときは確定したときと同じく覚えます。読み全体がユーザー辞書にあれば前に選んだ語を先にします（ライブ変換と同じ）。
- 正解率とレイテンシは eval/ の `evaluate_retro` で測れます（[eval/README.md](eval/README.md#あとから変換の評価)）。

## バージョンと更新の確認

llmskk のバージョンは macSKK とは別に 0.1.0 から数えます（Xcode の MARKETING_VERSION）。設定画面の「ソフトウェアアップデート」と定期的な更新の確認は、このリポジトリの GitHub Releases の最新版を見ます。リリースを作るときは、リリースの名前を `0.2.0` のように数字だけの形にしてください（名前からバージョンを読み取ります）。リリースがまだ 1 つもないあいだは、手動で確認すると取得失敗と表示されます。

定期的な確認は毎月 1 日（その Mac のタイムゾーンの 0 時）に 1 回です（上流の macSKK は 12 時間ごと）。最後に確認した日時を UserDefaults の `lastScheduledUpdateCheck` に残し、その翌月の 1 日を過ぎていたら確認するので、1 日に電源が切れていたりスリープしていたりしても、次に起動したときかスリープから戻ったときに確認します。初めて起動したときは確認せず次の 1 日を待ち、通信に失敗したときは 3 時間後にもう一度試します。計算は `ScheduledUpdateCheck`（`ime/macSKK/UpdateChecker.swift`）、ループは `macSKKApp.setupReleaseFetcher` です。`ime/docs/` は上流の macSKK の説明のままなので 12 時間ごとと書いてあります。

### 設定画面からの更新

「ソフトウェアアップデート」の更新ボタンは、最新のリリースに添付された `llmskk-<バージョン>.pkg` をダウンロードして入れます（流れは `ime/macSKK/UpdateInstaller.swift`）。

1. IME 本体が `FetchUpdateService.xpc` にダウンロードを頼み、GitHub の API が返すサイズと SHA-256 (`digest`) に一致するか確かめます。辞書やモデルと同じ仕組みです。これは壊れたファイルを見つけるためのもので、配布元の確認にはなりません（GitHub のリリースを差し替えられる人は、ハッシュも差し替えられます）。
2. `UpdateInstallerService.xpc` が pkg の中身を `FileHandle` で受け取り、次をすべて確かめます（`UpdateInstallScript.swift`）。1 つでも違えば入れません。
   - Apple が発行した Developer ID Installer 証明書で署名され、その Team ID がいま動いている llmskk の署名と同じ (`pkgutil --check-signature`)
   - Apple の公証を受けている (`spctl --assess --type install`)
   - llmskk の pkg で、リリースと同じバージョン（`pkgutil --expand` で取り出した Distribution）
   - いまの版より新しい（開発版 `X.Y.Z.N` を使っているときは、同じ番号の安定版 `X.Y.Z` に戻すことだけ認めます）
3. `/usr/sbin/installer` で入れます。`/Library/Input Methods` の llmskk なら、AppleScript の `do shell script … with administrator privileges` で管理者の認証を求めます。確かめたあとに pkg を差し替えられないように、管理者だけが触れるフォルダに写してから、写したものをもう一度確かめて入れます。`~/Library/Input Methods` の llmskk なら、管理者の権限を使わずに入れます。
4. IME 本体が終了します（ユーザー辞書は終了するときに保存します）。次に入力するときに macOS が新しい版を起動します。pkg の postinstall は、このサービスが動いているあいだは llmskk を終了させません（終了させるとサービスも止まり、入れている途中で止まるおそれがあるため）。

「開発版も使う」にチェックすると、プレリリース `dev` も調べて、安定版と新しいほうを候補にします（`UpdateChecker.swift`）。開発版の番号は `0.2.0.57` のように安定版の後ろに通し番号を付けたもので、`0.2.0` より新しく `0.2.1` より古い版として比べます（`ReleaseVersion.swift`）。作り方は [RELEASING.md](RELEASING.md#開発版) にあります。

`UpdateInstallerService.xpc` は、インストーラを動かすために App Sandbox を使わない、llmskk でただ 1 つのプロセスです。ネットワークには接続せず、受け付けるのは「この pkg を、このバージョンとして入れる」という依頼だけです。入れる場所やコマンドは外から指定できません。 Info.plist の `JoinExistingSession` は、管理者の認証の画面を出すのに要ります（XPC サービスは、指定しないと画面を出せない別のセッションで動きます）。

Team なしで署名した開発版や、上の 2 か所のほかに置いた llmskk では、更新ボタンを押しても入れずにリリースページを案内します。

更新用のライブラリの [Sparkle](https://sparkle-project.org) は使っていません。pkg での更新では Sparkle でも毎回管理者の認証が要り、更新用の署名鍵 (EdDSA) と更新情報のファイル (appcast) の管理が増えるためです。

上流の更新を取り込むと MARKETING_VERSION が macSKK の番号で衝突することがあるので、そのときは llmskk の番号を残してください。

リリースの作り方は [RELEASING.md](RELEASING.md) にあります。

## 上流 macSKK の更新を取り込む

`ime/` は `git subtree` で取り込んでいます。上流の更新は次で反映します。

```sh
git subtree pull --prefix=ime https://github.com/mtgto/macSKK main
```

## ライセンス表示

IME に同梱するソフトウェアのライセンス表示は `ime/macSKK/Credits.rtf`（llmskk.app の Resources に同梱）の末尾にあります。同梱するものを増やしたときは、ここに足してください。zenz のモデルは同梱せず、ライセンスは設定画面に表示しています。
