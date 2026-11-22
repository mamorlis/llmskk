# llmskk

SKK の操作モデルに LLM による変換候補の採点を組み合わせた macOS 向け IME(開発中)。

- 設計書: https://claude.ai/artifact/XgKK3K15gieqThLfh2upiD
- [`ime/`](ime/): IME 本体。[macSKK](https://github.com/mtgto/macSKK)(GPL-3.0)を履歴ごと取り込んだもの
- [`p0/`](p0/): P0 検証。SKK 辞書の候補を変換特化 LLM で並べ替える効果とレイテンシを測る CLI

## 上流 macSKK の更新を取り込む

`ime/` は `git subtree` で取り込んでいます。上流の更新は次で反映します。

```sh
git subtree pull --prefix=ime https://github.com/mtgto/macSKK main
```

## ライセンス

GPL-3.0。`ime/` 以下は macSKK の著作権表示とライセンスに従います。
