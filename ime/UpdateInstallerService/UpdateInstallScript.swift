// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * pkg を確かめて入れるシェルスクリプト。
 *
 * 確かめるところと入れるところを 1 つのスクリプトにして、管理者の権限で動くときも同じ確かめ方をする。
 * アプリの中のファイルではなく文字列で持つのは、実行する直前に書き換えられないようにするため。
 */
enum UpdateInstallScript {
    enum Mode: String {
        /// 確かめるだけ
        case verify
        /// 確かめて ~/Library/Input Methods に入れる
        case user
        /// 管理者の権限で、確かめて /Library/Input Methods に入れる
        case system
    }

    /// release/build-pkg.sh の PKG_ID
    static let packageIdentifier = "io.github.mamorlis.inputmethod.llmskk.app"
    /// 失敗の理由を標準エラーに出すときの目印
    static let failurePrefix = "llmskk-update-failed:"

    /// 使う macOS のコマンド。テストでは同じ名前の関数に差し替える
    static let systemTools = """
        run_pkgutil() { /usr/sbin/pkgutil "$@"; }
        run_spctl() { /usr/sbin/spctl "$@"; }
        run_installer() { /usr/sbin/installer "$@"; }
        work_parent=/private/var/tmp
        """

    /// 引数は mode、pkg のパス、Team ID、バージョン
    private static let body = #"""
        export LC_ALL=C
        umask 077
        mode=$1 package=$2 team=$3 version=$4

        fail() {
          printf '%s\n' "\#(failurePrefix)$1 $2" >&2
          exit 1
        }

        # llmskk と同じ Team の Developer ID で署名され、公証された、このバージョンの llmskk の pkg だけを通す
        verify() {
          signature=$(run_pkgutil --check-signature "$1" 2>&1) || fail verification "signature"
          printf '%s\n' "$signature" | /usr/bin/grep -q '^ *Status: signed by a developer certificate issued by Apple' ||
            fail verification "certificate"
          printf '%s\n' "$signature" | /usr/bin/grep -Eq "^ *1\. Developer ID Installer: .* \($team\)\$" ||
            fail verification "team"
          assessment=$(run_spctl --assess --type install --verbose=2 "$1" 2>&1) || fail verification "gatekeeper"
          printf '%s\n' "$assessment" | /usr/bin/grep -qx 'source=Notarized Developer ID' ||
            fail verification "notarization"
          run_pkgutil --expand "$1" "$work/expanded" >/dev/null 2>&1 || fail verification "expand"
          /usr/bin/grep -Fq "<pkg-ref id=\"\#(packageIdentifier)\" version=\"$version\"" "$work/expanded/Distribution" ||
            fail verification "version"
        }

        work=$(/usr/bin/mktemp -d "$work_parent/llmskk-update.XXXXXXXX") || fail installer "mktemp"
        trap '/bin/rm -rf "$work"' EXIT

        case $mode in
          verify)
            verify "$package"
            ;;
          user)
            verify "$package"
            output=$(run_installer -pkg "$package" -target CurrentUserHomeDirectory 2>&1) || fail installer "$output"
            ;;
          system)
            # 確かめたあとに差し替えられないように、管理者だけが触れるフォルダに写してから、写したものを確かめて入れる
            /bin/cp "$package" "$work/llmskk.pkg" || fail installer "copy"
            verify "$work/llmskk.pkg"
            output=$(run_installer -pkg "$work/llmskk.pkg" -target / 2>&1) || fail installer "$output"
            ;;
          *)
            fail installer "mode"
            ;;
        esac
        """#

    static func script(tools: String = systemTools) -> String {
        tools + "\n" + body
    }

    /// /bin/bash に渡す引数。-p は、環境変数 (BASH_ENV など) から余計なコマンドを読み込ませないため
    static func arguments(mode: Mode, package: URL, team: String, version: ReleaseVersion, tools: String = systemTools) -> [String] {
        ["--noprofile", "--norc", "-p", "-c", script(tools: tools), "llmskk-update", mode.rawValue, package.path, team, version.description]
    }

    /// シェルの 1 つの引数になるように単引用符で囲む
    static func shellQuoted(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// AppleScript の do shell script に渡す 1 行のコマンド
    static func command(mode: Mode, package: URL, team: String, version: ReleaseVersion, tools: String = systemTools) -> String {
        (["/bin/bash"] + arguments(mode: mode, package: package, team: team, version: version, tools: tools))
            .map(shellQuoted)
            .joined(separator: " ")
    }

    /// スクリプトや osascript の標準エラーから、失敗の理由と詳細を読み取る
    static func failure(from standardError: String) -> (UpdateInstallFailure, String) {
        // 管理者の認証でキャンセルすると、osascript は「… (-128)」で終わるエラーを出す
        let trimmed = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("(-128)") {
            return (.cancelled, "")
        }
        guard let range = trimmed.range(of: failurePrefix) else {
            return (.installer, trimmed)
        }
        // osascript は終わりに「 (1)」のような終了コードを付ける
        let message = trimmed[range.upperBound...].replacing(/[ ]\([0-9]+\)$/, with: "")
        let parts = message.split(separator: " ", maxSplits: 1)
        guard let name = parts.first, let failure = UpdateInstallFailure(rawValue: String(name)) else {
            return (.installer, trimmed)
        }
        return (failure, parts.count > 1 ? String(parts[1]) : "")
    }
}
