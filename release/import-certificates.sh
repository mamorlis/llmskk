#!/bin/bash
# SPDX-FileCopyrightText: 2026 Mamoru Komachi
# SPDX-License-Identifier: GPL-3.0-or-later
#
# GitHub Actions 用: Secrets にある Developer ID の証明書を一時キーチェーンに読み込む。
# 使い終わったキーチェーンはワークフローの最後のステップで消す。
#
# 必要な環境変数:
#   DEVELOPER_ID_P12_BASE64    "Developer ID Application" と "Developer ID Installer" の証明書（秘密鍵付き）を
#                              1 つの .p12 に書き出し、base64 にしたもの
#   DEVELOPER_ID_P12_PASSWORD  .p12 を書き出したときのパスワード
#   APPLE_TEAM_ID              Team ID

set -euo pipefail

missing=()
for name in DEVELOPER_ID_P12_BASE64 DEVELOPER_ID_P12_PASSWORD APPLE_TEAM_ID; do
  [[ -n "${!name:-}" ]] || missing+=("$name")
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "エラー: リポジトリの Secrets に次が設定されていません: ${missing[*]}（手順は RELEASING.md）" >&2
  exit 1
fi

TMP="${RUNNER_TEMP:?RUNNER_TEMP がありません（GitHub Actions の中で実行してください）}"
KEYCHAIN="$TMP/llmskk-signing.keychain-db"
KEYCHAIN_PASSWORD=$(uuidgen)
P12="$TMP/developer-id.p12"

tr -d ' \r\n' <<<"$DEVELOPER_ID_P12_BASE64" | base64 --decode > "$P12"

security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$P12" -k "$KEYCHAIN" -P "$DEVELOPER_ID_P12_PASSWORD" -f pkcs12 -A -t cert
rm -f "$P12"

# 証明書チェーンを組めるように Developer ID の中間証明書も入れておく
curl -fsSL https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer -o "$TMP/DeveloperIDG2CA.cer"
security import "$TMP/DeveloperIDG2CA.cer" -k "$KEYCHAIN" || true

# codesign や productsign がパスワードを聞かずに秘密鍵を使えるようにする
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null

# 検索対象のキーチェーンに加える
existing=()
while IFS= read -r line; do
  line=${line#"${line%%[![:space:]]*}"}
  existing+=("${line//\"/}")
done < <(security list-keychains -d user)
security list-keychains -d user -s "$KEYCHAIN" "${existing[@]}"

# 一覧はいったん変数に入れてから調べる。security をそのまま grep -q につなぐと、grep が見つけた時点で
# 読むのをやめ、残りを書こうとした security が SIGPIPE で終わり、pipefail で「見つからない」扱いになる
identities=$(security find-identity -v -p basic "$KEYCHAIN")
echo "読み込んだ証明書:"
echo "$identities"

for kind in "Developer ID Application" "Developer ID Installer"; do
  if ! grep -q "\"$kind: .*($APPLE_TEAM_ID)\"" <<<"$identities"; then
    echo "エラー: .p12 に Team ID $APPLE_TEAM_ID の \"$kind\" 証明書（秘密鍵付き）が入っていません（手順は RELEASING.md）" >&2
    exit 1
  fi
done

if [[ -n "${GITHUB_ENV:-}" ]]; then
  echo "LLMSKK_SIGNING_KEYCHAIN=$KEYCHAIN" >> "$GITHUB_ENV"
fi
