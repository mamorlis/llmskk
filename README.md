# llmskk

SKK の操作モデルに LLM による変換候補の採点を組み合わせた macOS 向け IME(開発中)。

- 設計書: https://claude.ai/artifact/XgKK3K15gieqThLfh2upiD
- [`ime/`](ime/): IME 本体。[macSKK](https://github.com/mtgto/macSKK)(GPL-3.0)を履歴ごと取り込んだもの
- [`p0/`](p0/): P0 検証。SKK 辞書の候補を変換特化 LLM で並べ替える効果とレイテンシを測る CLI

## IME のビルドと導入(開発版)

1. `ime/macSKK.xcodeproj` を Xcode で開き、TARGETS の macSKK → Signing & Capabilities で自分の Team を選ぶ
2. ⌘B でビルドし、Product → Show Build Folder in Finder の Products/Debug にある `llmskk.app` を `~/Library/Input Methods` にコピーする
3. ログアウトして再ログインし、システム設定 → キーボード → 入力ソース → 編集… → 日本語 から「ひらがな」を追加する
4. 辞書を置いて、IME の設定画面の「辞書」で有効にする

```sh
D=~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Dictionaries
mkdir -p "$D" && cp p0/dict/SKK-JISYO.L "$D/"   # p0/scripts/fetch_models.sh で取得済みのもの
```

識別子は `io.github.mamorlis.inputmethod.llmskk` なので、リリース版 macSKK と並べて入れても設定や辞書は共有しません。

**注意:** 同じ識別子のアプリを別の名前で 2 つ入れると、入力ソースが増え続けることがあります(以前の開発版を `macSKK.app` として入れていた場合など)。入れ替える前に古いアプリを消し、macOS の登録も外してください。

```sh
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
rm -rf ~/Library/Input\ Methods/macSKK.app
$LSR -u ~/Library/Input\ Methods/macSKK.app
$LSR -dump | grep -E "path: .*/(llmskk|macSKK)\.app" | sort -u   # llmskk.app の 1 行だけになっていること
```

## 上流 macSKK の更新を取り込む

`ime/` は `git subtree` で取り込んでいます。上流の更新は次で反映します。

```sh
git subtree pull --prefix=ime https://github.com/mtgto/macSKK main
```

## ライセンス

GPL-3.0。`ime/` 以下は macSKK の著作権表示とライセンスに従います。
