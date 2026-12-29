// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

/// pkgutil・spctl・installer を決まった出力を返す関数に差し替えて、スクリプトが正しい pkg だけを通すかを確かめる
final class UpdateInstallScriptTests: XCTestCase {
    private static let team = "ABCDE12345"
    private static let version = ReleaseVersion(major: 0, minor: 3, patch: 0)

    private static let signature = """
        Package "llmskk.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
           Signed with a trusted timestamp on: 2026-12-29 07:04:44 +0000
           Certificate Chain:
            1. Developer ID Installer: Taro Yamada (ABCDE12345)
               Expires: 2031-11-30 00:00:00 +0000
            2. Developer ID Certification Authority
            3. Apple Root CA
        """
    private static let assessment = """
        llmskk.pkg: accepted
        source=Notarized Developer ID
        """
    private static let distribution = """
        <installer-gui-script minSpecVersion="2">
            <pkg-ref id="io.github.mamorlis.inputmethod.llmskk.app" version="0.3.0" installKBytes="33648" updateKBytes="0"/>
        </installer-gui-script>
        """

    private struct Result {
        let status: Int32
        let standardError: String
        /// installer に渡した引数と、そのとき渡した pkg の中身。呼ばれなければ nil
        let installerCall: String?
        /// 作業用のフォルダに残ったもの
        let leftovers: [String]

        var failure: UpdateInstallFailure? {
            status == 0 ? nil : UpdateInstallScript.failure(from: standardError).0
        }
    }

    private func run(_ mode: UpdateInstallScript.Mode,
                     signature: String = signature, signatureStatus: Int = 0,
                     assessment: String = assessment, assessmentStatus: Int = 0,
                     distribution: String = distribution,
                     installerStatus: Int = 0,
                     packageName: String = "llmskk.pkg",
                     throughShell: Bool = false) throws -> Result {
        let directory = FileManager.default.temporaryDirectory.appending(path: "UpdateInstallScriptTests-\(UUID().uuidString)")
        let workParent = directory.appending(path: "work")
        try FileManager.default.createDirectory(at: workParent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let package = directory.appending(path: packageName)
        try Data("pkg".utf8).write(to: package)
        let call = directory.appending(path: "call")
        let quote = UpdateInstallScript.shellQuoted
        let tools = """
            work_parent=\(quote(workParent.path))
            run_pkgutil() {
              case $1 in
                --check-signature) printf '%s\\n' \(quote(signature)); return \(signatureStatus) ;;
                --expand) /bin/mkdir "$3" && printf '%s\\n' \(quote(distribution)) > "$3/Distribution" ;;
                *) return 1 ;;
              esac
            }
            run_spctl() { printf '%s\\n' \(quote(assessment)) >&2; return \(assessmentStatus); }
            run_installer() {
              printf '%s %s %s ' "$1" "$3" "$4" > \(quote(call.path))
              if [ "$2" = \(quote(package.path)) ]; then printf 'original ' >> \(quote(call.path)); else printf 'copy ' >> \(quote(call.path)); fi
              /bin/cat "$2" >> \(quote(call.path))
              echo "installer: The install failed."
              return \(installerStatus)
            }
            """

        let process = Process()
        if throughShell {
            // osascript の do shell script と同じく、1 行のコマンドを sh に渡す
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", UpdateInstallScript.command(mode: mode, package: package, team: Self.team, version: Self.version, tools: tools)]
        } else {
            process.executableURL = URL(filePath: "/bin/bash")
            process.arguments = UpdateInstallScript.arguments(mode: mode, package: package, team: Self.team, version: Self.version, tools: tools)
        }
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        let standardError = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return Result(status: process.terminationStatus,
                      standardError: standardError,
                      installerCall: try? String(contentsOf: call, encoding: .utf8),
                      leftovers: try FileManager.default.contentsOfDirectory(atPath: workParent.path))
    }

    func testVerify() throws {
        let result = try run(.verify)
        XCTAssertEqual(result.status, 0, result.standardError)
        XCTAssertNil(result.installerCall, "確かめるだけのときは入れない")
        XCTAssertEqual(result.leftovers, [])
    }

    func testInstallForUser() throws {
        let result = try run(.user)
        XCTAssertEqual(result.status, 0, result.standardError)
        XCTAssertEqual(result.installerCall, "-pkg -target CurrentUserHomeDirectory original pkg")
        XCTAssertEqual(result.leftovers, [])
    }

    func testInstallForSystem() throws {
        let result = try run(.system)
        XCTAssertEqual(result.status, 0, result.standardError)
        XCTAssertEqual(result.installerCall, "-pkg -target / copy pkg", "管理者だけが触れるところに写したものを入れる")
        XCTAssertEqual(result.leftovers, [])
    }

    func testRejects() throws {
        let cases: [(String, () throws -> Result)] = [
            ("署名なし", { try self.run(.system, signature: "Package \"llmskk.pkg\":\n   Status: no signature", signatureStatus: 1) }),
            ("終了コードが 0 でも署名なし", { try self.run(.system, signature: "Package \"llmskk.pkg\":\n   Status: no signature") }),
            ("Apple の発行ではない証明書", { try self.run(.system, signature: Self.signature.replacingOccurrences(of: "signed by a developer certificate issued by Apple for distribution", with: "signed by untrusted certificate")) }),
            ("ほかの Team", { try self.run(.system, signature: Self.signature.replacingOccurrences(of: "(ABCDE12345)", with: "(ZZZZZ99999)")) }),
            ("名前に Team ID を入れたほかの Team", { try self.run(.system, signature: Self.signature.replacingOccurrences(of: "Taro Yamada (ABCDE12345)", with: "Taro (ABCDE12345) (ZZZZZ99999)")) }),
            ("インストーラ用ではない証明書", { try self.run(.system, signature: Self.signature.replacingOccurrences(of: "Developer ID Installer", with: "Mac Developer Installer")) }),
            ("公証なし", { try self.run(.system, assessment: "llmskk.pkg: rejected\nsource=Unnotarized Developer ID", assessmentStatus: 3) }),
            ("Gatekeeper が無効", { try self.run(.system, assessment: "llmskk.pkg: accepted\noverride=security disabled") }),
            ("ほかのバージョン", { try self.run(.system, distribution: Self.distribution.replacingOccurrences(of: "0.3.0", with: "0.2.0")) }),
            ("ほかの pkg", { try self.run(.system, distribution: Self.distribution.replacingOccurrences(of: "inputmethod.llmskk", with: "other")) }),
        ]
        for (name, body) in cases {
            let result = try body()
            XCTAssertEqual(result.failure, .verification, name)
            XCTAssertNil(result.installerCall, name)
            XCTAssertEqual(result.leftovers, [], name)
        }
    }

    func testInstallerFailure() throws {
        let result = try run(.system, installerStatus: 1)
        XCTAssertEqual(result.failure, .installer)
        XCTAssertEqual(UpdateInstallScript.failure(from: result.standardError).1, "installer: The install failed.")
        XCTAssertEqual(result.leftovers, [])
    }

    func testCommandIsQuoted() throws {
        let result = try run(.system, packageName: "it's $(touch x) \"a\" b.pkg", throughShell: true)
        XCTAssertEqual(result.status, 0, result.standardError)
        XCTAssertEqual(result.installerCall, "-pkg -target / copy pkg")
    }

    func testFailureFromStandardError() {
        func check(_ standardError: String, _ failure: UpdateInstallFailure, _ detail: String, line: UInt = #line) {
            let result = UpdateInstallScript.failure(from: standardError)
            XCTAssertEqual(result.0, failure, line: line)
            XCTAssertEqual(result.1, detail, line: line)
        }
        check("85:220: execution error: ユーザによってキャンセルされました。 (-128)\n", .cancelled, "")
        check("85:220: execution error: User canceled. (-128)\n", .cancelled, "")
        check("85:220: execution error: llmskk-update-failed:verification team (1)\n", .verification, "team")
        check("llmskk-update-failed:installer installer: The install failed.\n", .installer, "installer: The install failed.")
        check("something else", .installer, "something else")
        check("llmskk-update-failed:unknown x", .installer, "llmskk-update-failed:unknown x")
    }
}
