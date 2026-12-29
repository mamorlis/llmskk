# リリースの作り方

GitHub Actions のワークフロー `release` ([.github/workflows/release.yml](.github/workflows/release.yml)) が、ビルド、Developer ID での署名、pkg の作成、Apple の公証、下書きリリースの作成までを行います。リリースの公開だけは GitHub の画面で手で行います。

開発版のビルドやテストは [DEVELOPMENT.md](DEVELOPMENT.md)、インストールや使い方は [README.md](README.md) にあります。

## 最初に一度だけ用意するもの

### 1. Apple Developer Program に加入する

Developer ID の証明書と公証には [Apple Developer Program](https://developer.apple.com/programs/)（有料、年会費制）への加入が必要です。無料の Personal Team ではできません。

加入したら、[アカウントのページ](https://developer.apple.com/account) の「メンバーシップの詳細」で Team ID（10 文字の英数字）を確かめておきます。

### 2. Developer ID の証明書を 2 つ作る

- **Developer ID Application**: アプリ（llmskk.app と中の XPC サービス、llama.cpp）の署名用
- **Developer ID Installer**: pkg の署名用

Xcode の Settings → Accounts でチームを選び、「Manage Certificates…」を開いて、左下の「＋」から「Developer ID Application」と「Developer ID Installer」をそれぞれ作ります（作れるのはアカウント保有者だけです。個人で加入した場合は本人です）。作った証明書は秘密鍵と一緒にログインキーチェーンに入ります。

### 3. 2 つの証明書を 1 つの .p12 ファイルに書き出す

1. キーチェーンアクセスを開き、「ログイン」→「自分の証明書」を選ぶ
2. 「Developer ID Application: 名前 (Team ID)」と「Developer ID Installer: 名前 (Team ID)」を ⌘ を押しながらクリックして両方選ぶ
3. 右クリック →「2 項目を書き出す…」→ フォーマット「個人情報交換 (.p12)」で保存する（例: `DeveloperID.p12`）
4. 書き出すときに付けるパスワードは、あとで Secrets に入れるので控えておく

`.p12` ファイルは秘密鍵を含むので、Secrets に登録したら消すか、安全な場所に保管してください。

### 4. 公証用の App 用パスワードを作る

[Apple アカウント](https://account.apple.com) にサインインし、「サインインとセキュリティ」→「App 用パスワード」で作ります（名前は `llmskk-notary` など）。Apple アカウントのパスワードを変えると無効になるので、そのときは作り直して Secret を更新してください。

### 5. GitHub の Secrets に登録する

[リポジトリの Settings → Secrets and variables → Actions](https://github.com/mamorlis/llmskk/settings/secrets/actions) の「New repository secret」で、次の 5 つを登録します。

| 名前 | 中身 |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | 手順 3 の .p12 を base64 にした文字列（`base64 -i DeveloperID.p12 \| pbcopy` でクリップボードに入る） |
| `DEVELOPER_ID_P12_PASSWORD` | 手順 3 で付けたパスワード |
| `APPLE_TEAM_ID` | Team ID |
| `APPLE_ID` | Apple Developer Program に加入した Apple アカウントのメールアドレス |
| `APPLE_APP_SPECIFIC_PASSWORD` | 手順 4 の App 用パスワード |

[GitHub CLI](https://cli.github.com) を使うなら、ターミナルからも登録できます。

```sh
base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_P12_BASE64 -R mamorlis/llmskk
gh secret set DEVELOPER_ID_P12_PASSWORD -R mamorlis/llmskk   # 聞かれたら値を貼る。ほかの 3 つも同じ
```

## リリースの手順

1. **バージョンを決める。** `ime/macSKK.xcodeproj` の MARKETING_VERSION（`0.2.0` のような X.Y.Z の形）がそのままリリースの名前とタグになります。前のリリースと同じ番号のままだとワークフローが止まるので、2 回目以降は MARKETING_VERSION とビルド番号（CURRENT_PROJECT_VERSION、毎回 1 増やす）を上げる PR を先にマージしてください。最初のリリースは今の `0.1.0` のままで構いません。
2. **ワークフローを動かす。** GitHub の [Actions → release](https://github.com/mamorlis/llmskk/actions/workflows/release.yml) で「Run workflow」を押し、Branch は `main` のまま「下書きリリースを作る」にチェックを入れて実行します。10〜30 分ほどかかります（公証の待ち時間はその日の混み具合によります）。
   - 試しに署名と公証だけしたいときは、チェックを外して実行します。できた pkg は実行結果のページの Artifacts からダウンロードできます（14 日間）。
3. **下書きを確かめる。** [Releases](https://github.com/mamorlis/llmskk/releases) に下書き（名前は `0.1.0` など）ができます。添付の `llmskk-<バージョン>.pkg` を自分の Mac に入れて、動くことを確かめます。
4. **公開する。** 本文（インストール方法と、前のリリースからの PR の一覧が入っています）を必要に応じて直してから「Publish release」を押します。公開すると、ワークフローを動かしたときのコミットにタグが付き、IME の更新確認にも出てくるようになります。

IME が新しい版を確かめるのは毎月 1 日です。月末までに公開すれば、次の 1 日に使っている人へ通知が届きます。

使っている人は、設定画面の更新ボタンからこの pkg を入れます。ボタンは添付の名前が `llmskk-<バージョン>.pkg` のものだけを使うので、名前を変えたり、ほかの方法で作った pkg に差し替えたりしないでください。

リリースの名前は数字だけにしてください（ワークフローが自動で付けます）。IME の更新確認は名前からバージョンを読み取るので、`v0.2.0` や `llmskk 0.2.0` にすると読めません。また「Set as a pre-release」にすると更新確認には出てきません。

## 開発版

main の `ime/` か `release/` が変わるたびに、ワークフロー `dev` ([.github/workflows/dev.yml](.github/workflows/dev.yml)) が、リリースと同じ署名と公証をした pkg を作り、プレリリース [dev](https://github.com/mamorlis/llmskk/releases/tag/dev) に置きます。手で公開する手順はなく、**マージするとそのまま公開されます**。更新の候補に出るのは、設定画面で「開発版も使う」にチェックした人だけです。

- バージョンは、MARKETING_VERSION の後ろに `dev` ワークフローの実行番号を付けたもの（`0.2.0.57` など）です。安定版を公開したあとに MARKETING_VERSION を変える必要はありません。
- リリースは 1 つを書き換えて使い、pkg は新しいものから 3 つだけ残します（[release/publish-dev.sh](release/publish-dev.sh)）。
- いったん止めたいときは、Actions → dev の「…」→「Disable workflow」を選びます。

## うまくいかないとき

- **「Secrets に次が設定されていません」**: 手順 5 を確かめてください。
- **「.p12 に … 証明書（秘密鍵付き）が入っていません」**: 2 つの証明書を両方選んで書き出したか、秘密鍵が付いているか（キーチェーンアクセスで証明書の左の三角を開くと鍵が見える）を確かめてください。
- **公証に通らない**: Apple から返ってきた理由（notarytool のログ）がワークフローのログの「Build pkg」に出ます。
- **Mac で直接作りたい**: 証明書が入っている Mac なら、公証の認証情報をキーチェーンに保存してからスクリプトを実行できます。成果物は `build/release/out/` にできます。

  ```sh
  xcrun notarytool store-credentials llmskk-notary --apple-id <Apple アカウント> --team-id <Team ID>
  APPLE_TEAM_ID=<Team ID> NOTARY_KEYCHAIN_PROFILE=llmskk-notary release/build-pkg.sh
  ```

## 仕組み

- [release/build-pkg.sh](release/build-pkg.sh): Release ビルドのアーカイブ → 署名の確認 → pkg の組み立て → pkg の署名 → 公証と staple。`--unsigned` を付けるとアドホック署名で pkg を組み立てるところまで行います（配布はできません）。
- [release/import-certificates.sh](release/import-certificates.sh): GitHub Actions の中で、Secrets の証明書を一時キーチェーンに読み込みます。キーチェーンはワークフローの最後に消します。
- `release/` やワークフローを変えた PR では、署名なしでビルドと pkg の組み立てができるかだけを確かめます（Secrets は使いません）。
- インストーラは `/Library/Input Methods`（「自分専用にインストール」を選んだときは `~/Library/Input Methods`）に llmskk.app を入れ、動いている llmskk を終了させます (`ime/script/scripts/postinstall`)。上流 macSKK と違い、同じ識別子の開発版がほかの場所にあってもそちらを上書きしないようにしています（[release/component.plist](release/component.plist) の BundleIsRelocatable）。
- 署名するときは最後に、設定画面からの更新と同じ方法で pkg を確かめ、受け付けられない pkg ならワークフローを止めます（確かめる内容は [DEVELOPMENT.md](DEVELOPMENT.md#設定画面からの更新)）。
- 設定画面からの更新は、いま動いている llmskk と同じ Team の署名だけを受け付けます。証明書を更新しても Team が同じなら問題ありませんが、Team を変えると、使っている人は一度だけ手で pkg を入れ直す必要があります。
- SKK 辞書と言語モデルは同梱しません。

### リリース版で使えないもの

iCloud での設定とユーザー辞書の同期は、App ID に iCloud を設定したプロビジョニングプロファイルが要るので、リリース版では無効にしています（iCloud 同期の設定が無効になるだけで、ほかの機能は同じように動きます）。使えるようにするには、Developer ID 用のプロビジョニングプロファイルを作り、`build-pkg.sh` で `macSKK/macSKK-iCloud.entitlements` を使うように変える必要があります。
