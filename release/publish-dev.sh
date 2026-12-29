#!/bin/bash
# SPDX-FileCopyrightText: 2026 Mamoru Komachi
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 開発版の pkg を GitHub のプレリリース「dev」に置く。.github/workflows/dev.yml から呼ぶ。
#
# 必要な環境変数: GH_TOKEN GITHUB_REPOSITORY GITHUB_SHA VERSION PKG SHA256
#
# 途中で止まっても、llmskk からは前の開発版か新しい開発版のどちらかが見えるように、
# pkg を添付してからリリースの名前を書き換え、最後に古い pkg を消す。

set -euo pipefail

TAG=dev
# 更新を確認したあとに次の開発版が出ても、確認した版をダウンロードできるように残しておく数
KEEP=3

[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[1-9][0-9]*$ ]] || { echo "::error::開発版のバージョンではありません: $VERSION"; exit 1; }

notes=$(mktemp)
stable=$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name)
{
  echo "main の最新 ($GITHUB_SHA) から自動で作った開発版です。動かない機能があるかもしれません。ふだん使う安定版は [Releases](https://github.com/$GITHUB_REPOSITORY/releases/latest) にあります。"
  echo
  echo "SHA-256: \`$SHA256\`"
  echo
  echo "## $stable からの変更"
  echo
  # 新しい順に、コミットの 1 行目だけを並べる
  gh api "repos/$GITHUB_REPOSITORY/compare/$stable...$GITHUB_SHA" \
    --jq '.commits | reverse | .[] | "- " + (.commit.message | split("\n")[0])' \
    || echo "（変更点の一覧を作れませんでした）"
} > "$notes"

if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "$PKG" --clobber
  gh release edit "$TAG" --prerelease --latest=false --title "$VERSION" --notes-file "$notes"
  # タグは目印なので、動かせなくても開発版は使える
  gh api -X PATCH "repos/$GITHUB_REPOSITORY/git/refs/tags/$TAG" -f sha="$GITHUB_SHA" -F force=true >/dev/null \
    || echo "::warning::タグ $TAG を $GITHUB_SHA に動かせませんでした"
else
  gh release create "$TAG" "$PKG" --prerelease --latest=false --title "$VERSION" --target "$GITHUB_SHA" --notes-file "$notes"
fi

gh release view "$TAG" --json assets --jq ".assets | sort_by(.createdAt) | reverse | .[$KEEP:] | .[].name" |
  while IFS= read -r name; do
    gh release delete-asset "$TAG" "$name" --yes
  done

echo "開発版 $VERSION を公開しました: https://github.com/$GITHUB_REPOSITORY/releases/tag/$TAG" >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
