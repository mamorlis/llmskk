#!/bin/bash
# SPDX-FileCopyrightText: 2026 Mamoru Komachi
# SPDX-License-Identifier: GPL-3.0-or-later
#
# llmskk のインストーラ (pkg) を作る。GitHub Actions のリリース用ワークフロー
# (.github/workflows/release.yml) から呼ぶほか、Mac で直接実行してもよい。
#
#   release/build-pkg.sh             Developer ID で署名し、公証してから staple する
#   release/build-pkg.sh --unsigned  アドホック署名でビルドし、pkg を組み立てるだけ（配布はできない）
#
# 署名するときに必要な環境変数:
#   APPLE_TEAM_ID                 署名に使う Team ID
#   公証の認証情報（どちらか）
#     NOTARY_KEYCHAIN_PROFILE     `xcrun notarytool store-credentials` で保存したプロファイル名（Mac で実行するとき）
#     APPLE_ID と APPLE_APP_SPECIFIC_PASSWORD
#                               Apple ID と App 用パスワード（GitHub Actions はこちら）
# 開発版を作るときの環境変数:
#   LLMSKK_DEV_BUILD              開発版の通し番号。バージョンが X.Y.Z.<番号> になる（.github/workflows/dev.yml が付ける）
# 証明書 "Developer ID Application" と "Developer ID Installer" はキーチェーンに入れておく。
#
# 成果物は build/release/out/ に置く。
#   llmskk-<バージョン>.pkg          インストーラ（--unsigned のときは llmskk-<バージョン>-unsigned.pkg）
#   llmskk-<バージョン>-dSYMs.zip    クラッシュログを読むためのシンボル

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
IME="$ROOT/ime"
RELEASE="$ROOT/release"
WORK="$ROOT/build/release"
OUT="$WORK/out"

APP_NAME=llmskk
PKG_ID=io.github.mamorlis.inputmethod.llmskk.app

SIGN=1
case "${1:-}" in
  "") ;;
  --unsigned) SIGN=0 ;;
  *) echo "使い方: $0 [--unsigned]" >&2; exit 2 ;;
esac

fail() {
  echo "エラー: $*" >&2
  exit 1
}

# xcbeautify があればログを短くする
beautify() {
  if command -v xcbeautify >/dev/null 2>&1; then
    xcbeautify
  else
    cat
  fi
}

# バージョンはプロジェクトの MARKETING_VERSION（プロジェクト全体で 1 つだけのはず）
versions=$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);$/\1/p' "$IME/macSKK.xcodeproj/project.pbxproj" | sort -u)
[[ $(wc -l <<<"$versions") -eq 1 ]] || fail "MARKETING_VERSION が 1 つに決まりません: $(tr '\n' ' ' <<<"$versions")"
VERSION=$versions
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "MARKETING_VERSION が X.Y.Z の形ではありません: $VERSION"
version_settings=()
if [[ -n "${LLMSKK_DEV_BUILD:-}" ]]; then
  [[ $LLMSKK_DEV_BUILD =~ ^[1-9][0-9]*$ ]] || fail "LLMSKK_DEV_BUILD が番号ではありません: $LLMSKK_DEV_BUILD"
  VERSION="$VERSION.$LLMSKK_DEV_BUILD"
  version_settings=(MARKETING_VERSION="$VERSION")
fi
echo "llmskk $VERSION のインストーラを作ります（署名: $([[ $SIGN -eq 1 ]] && echo あり || echo なし)）"

if [[ $SIGN -eq 1 ]]; then
  : "${APPLE_TEAM_ID:?APPLE_TEAM_ID を設定してください}"
  # 貼ったときに入りやすい前後の空白や改行と、Team ID を囲むかっこを取り除く（import-certificates.sh と同じ）。
  # 途中に空白や改行があるとき（ほかの文字も一緒に貼ったとき）は止める。
  for name in APPLE_TEAM_ID APPLE_ID APPLE_APP_SPECIFIC_PASSWORD; do
    value=${!name:-}
    value=${value#"${value%%[![:space:]]*}"}
    value=${value%"${value##*[![:space:]]}"}
    [[ $value != *[[:space:]]* ]] || fail "$name に空白か改行が入っています。値だけを入れ直してください"
    printf -v "$name" '%s' "$value"
  done
  APPLE_TEAM_ID=${APPLE_TEAM_ID#(}
  APPLE_TEAM_ID=${APPLE_TEAM_ID%)}
  [[ $APPLE_TEAM_ID =~ ^[A-Z0-9]{10}$ ]] || fail "APPLE_TEAM_ID が Team ID（英大文字と数字の 10 文字）になっていません（${#APPLE_TEAM_ID} 文字）"
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::add-mask::$APPLE_TEAM_ID"
  fi
  if [[ -z "${NOTARY_KEYCHAIN_PROFILE:-}" && ( -z "${APPLE_ID:-}" || -z "${APPLE_APP_SPECIFIC_PASSWORD:-}" ) ]]; then
    fail "公証の認証情報がありません。NOTARY_KEYCHAIN_PROFILE か、APPLE_ID と APPLE_APP_SPECIFIC_PASSWORD を設定してください"
  fi
  # Team ID の一致する証明書の名前（"Developer ID Installer: 名前 (Team ID)" の形）を探す
  # （パイプの途中で読むのをやめるコマンドをつなぐと、pipefail で失敗扱いになることがあるので、変数を通す）
  find_identity() {
    local identities matches
    identities=$(security find-identity -v -p "$1")
    matches=$(sed -n "s/.*\"\($2: .*($APPLE_TEAM_ID)\)\"$/\1/p" <<<"$identities")
    echo "${matches%%$'\n'*}"
  }
  APP_IDENTITY=$(find_identity codesigning "Developer ID Application")
  INSTALLER_IDENTITY=$(find_identity basic "Developer ID Installer")
  [[ -n $APP_IDENTITY ]] || fail "キーチェーンに Team ID $APPLE_TEAM_ID の \"Developer ID Application\" 証明書がありません"
  [[ -n $INSTALLER_IDENTITY ]] || fail "キーチェーンに Team ID $APPLE_TEAM_ID の \"Developer ID Installer\" 証明書がありません"
  echo "アプリの署名: $APP_IDENTITY"
  echo "pkg の署名: $INSTALLER_IDENTITY"
fi

rm -rf "$WORK"
mkdir -p "$OUT"
ARCHIVE="$WORK/$APP_NAME.xcarchive"

# 1. アーカイブ（Release ビルド）
#
# iCloud 同期の entitlement (macSKK-iCloud.entitlements) はプロビジョニングプロファイルが要るので使わない。
# iCloud 同期の設定が無効になるだけで、ほかの機能は同じように動く（macSKK/Config/macSKK.xcconfig を参照）。
# 公証では get-task-allow が付いていると通らないので、CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO にする。
build_settings=(
  CODE_SIGN_STYLE=Manual
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
  MACSKK_ENTITLEMENTS=macSKK/macSKK.entitlements
  MACSKK_PROVISIONING_PROFILE=
)
if [[ $SIGN -eq 1 ]]; then
  build_settings+=(
    CODE_SIGN_IDENTITY="Developer ID Application"
    DEVELOPMENT_TEAM="$APPLE_TEAM_ID"
    OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime"
  )
else
  build_settings+=(
    CODE_SIGN_IDENTITY=-
    DEVELOPMENT_TEAM=
  )
fi
# macOS の bash 3.2 では、空の配列をそのまま展開すると set -u で止まる
build_settings+=(${version_settings[@]+"${version_settings[@]}"})
(
  cd "$IME"
  xcodebuild -project macSKK.xcodeproj -scheme macSKK -configuration Release \
    -clonedSourcePackagesDirPath .spm \
    -archivePath "$ARCHIVE" \
    "${build_settings[@]}" \
    archive | beautify
)

APP_SRC=$(find "$ARCHIVE/Products" -maxdepth 4 -type d -name "$APP_NAME.app" | head -1)
[[ -n $APP_SRC ]] || fail "アーカイブに $APP_NAME.app が見つかりません"

# 2. 署名の確認。公証に出す前に、よくある不備（タイムスタンプなし、Hardened Runtime なし）をここで見つける
PKG_ROOT="$WORK/root"
APP="$PKG_ROOT/Library/Input Methods/$APP_NAME.app"
mkdir -p "$(dirname "$APP")"
ditto "$APP_SRC" "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
app_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[[ $app_version == "$VERSION" ]] || fail "アプリのバージョンが $VERSION ではありません: $app_version"
echo "アーキテクチャ: $(lipo -archs "$APP/Contents/MacOS/$APP_NAME")"
if [[ $SIGN -eq 1 ]]; then
  # 実行ファイル（アプリと XPC サービス）は Hardened Runtime が必要。フレームワークは署名とタイムスタンプだけ確かめる
  while IFS= read -r -d '' code; do
    info=$(codesign -dvv "$code" 2>&1)
    grep -q "^Authority=Developer ID Application: .*($APPLE_TEAM_ID)" <<<"$info" || fail "Developer ID で署名されていません: $code"
    grep -q "^Timestamp=" <<<"$info" || fail "署名にタイムスタンプがありません: $code"
    case "$code" in
      *.app|*.xpc)
        grep -q "^CodeDirectory .*flags=.*runtime" <<<"$info" || fail "Hardened Runtime が有効になっていません: $code"
        ;;
    esac
    echo "署名 OK: ${code#"$PKG_ROOT/"}"
  done < <(find "$APP" \( -name "*.app" -o -name "*.xpc" -o -name "*.framework" -o -name "*.dylib" \) -print0)
fi

# 3. pkg を組み立てる
#
# ime/script/app.plist（上流 macSKK のもの）と違い、BundleIsRelocatable を false にしている。
# true だと、同じ Bundle ID の開発版（DerivedData や ~/Library/Input Methods にあるもの）が
# 見つかったときに、そちらを上書きしてしまうことがあるため。
mkdir -p "$WORK/pkgs" "$WORK/resources"
pkgbuild --root "$PKG_ROOT" \
  --component-plist "$RELEASE/component.plist" \
  --identifier "$PKG_ID" \
  --version "$VERSION" \
  --install-location / \
  --scripts "$IME/script/scripts" \
  "$WORK/pkgs/app.pkg"

cp "$RELEASE/resources/"* "$WORK/resources/"
cp "$ROOT/LICENSE" "$WORK/resources/license.txt"
sed -e "s/%VERSION%/$VERSION/g" -e "s/%PKG_ID%/$PKG_ID/g" "$RELEASE/distribution.xml.in" > "$WORK/distribution.xml"

UNSIGNED_PKG="$WORK/$APP_NAME-$VERSION-unsigned.pkg"
productbuild --distribution "$WORK/distribution.xml" \
  --resources "$WORK/resources" \
  --package-path "$WORK/pkgs" \
  "$UNSIGNED_PKG"

if [[ $SIGN -eq 1 ]]; then
  PKG="$OUT/$APP_NAME-$VERSION.pkg"
  productsign --timestamp --sign "$INSTALLER_IDENTITY" "$UNSIGNED_PKG" "$PKG"
  pkgutil --check-signature "$PKG"

  # 4. 公証して staple する
  if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
    notary_auth=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
  else
    notary_auth=(--apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID")
  fi
  echo "公証に出します（数分から十数分かかります）"
  result=$(xcrun notarytool submit "$PKG" "${notary_auth[@]}" --wait --timeout 1h --output-format json) || true
  echo "$result"
  submission_id=$(jq -r '.id // empty' <<<"$result" 2>/dev/null || true)
  status=$(jq -r '.status // empty' <<<"$result" 2>/dev/null || true)
  if [[ $status != Accepted ]]; then
    if [[ -n $submission_id ]]; then
      echo "公証のログ:"
      xcrun notarytool log "$submission_id" "${notary_auth[@]}" || true
    fi
    fail "公証に通りませんでした（status: ${status:-不明}）"
  fi
  xcrun stapler staple "$PKG"
  xcrun stapler validate "$PKG"
  spctl --assess --type install --verbose=2 "$PKG"
  # 設定画面からの更新は、この pkg を入れる前に署名・公証・識別子・バージョンを確かめる。同じ確かめ方で通ることを見ておく
  "$APP/Contents/XPCServices/UpdateInstallerService.xpc/Contents/MacOS/UpdateInstallerService" --verify "$PKG" "$VERSION" ||
    fail "この pkg は、設定画面からの更新では受け付けられません"
  echo "設定画面からの更新での確認: OK"
else
  PKG="$OUT/$APP_NAME-$VERSION-unsigned.pkg"
  mv "$UNSIGNED_PKG" "$PKG"
fi

# 5. dSYM をまとめる（XPC サービスの分も含む）
DSYMS="$OUT/$APP_NAME-$VERSION-dSYMs.zip"
if [[ -d "$ARCHIVE/dSYMs" ]]; then
  ditto -c -k --keepParent "$ARCHIVE/dSYMs" "$DSYMS"
fi

SHA256=$(shasum -a 256 "$PKG" | awk '{print $1}')
echo "できました: $PKG"
echo "SHA-256: $SHA256"

# GitHub Actions のあとのステップで使う
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "version=$VERSION"
    echo "pkg=$PKG"
    echo "dsyms=$DSYMS"
    echo "sha256=$SHA256"
  } >> "$GITHUB_OUTPUT"
fi
