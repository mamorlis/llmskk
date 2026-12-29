// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

/// 更新の状態の移り変わりを記録する
@MainActor private final class StateRecorder {
    var states: [UpdateInstallState] = []
}

/// 入れるよう頼まれた pkg の中身とバージョンを記録する
private actor InstallRecorder {
    private(set) var calls: [String] = []

    func record(_ content: Data?, _ version: ReleaseVersion) {
        calls.append("\(version) \(String(decoding: content ?? Data(), as: UTF8.self))")
    }
}

final class UpdateInstallerTests: XCTestCase {
    private static let content = Data("abc".utf8)
    /// "abc" の SHA-256 (FIPS 180-2 の例)
    private static let digest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private static let packageURL = "https://github.com/mamorlis/llmskk/releases/download/0.3.0/llmskk-0.3.0.pkg"

    /// GitHub の API が返すリリースの情報
    private func release(version: String = "0.3.0", name: String = "llmskk-0.3.0.pkg", url: String = packageURL, size: Int = 3, digest: String? = digest) throws -> Release {
        let digestJSON = digest.map { "\"\($0)\"" } ?? "null"
        let json = """
            {
              "name": "\(version)",
              "published_at": "2027-01-29T00:00:00Z",
              "html_url": "https://github.com/mamorlis/llmskk/releases/tag/\(version)",
              "body": "",
              "assets": [
                {"name": "llmskk-0.3.0-dSYMs.zip", "size": 5, "digest": null,
                 "browser_download_url": "https://github.com/mamorlis/llmskk/releases/download/0.3.0/llmskk-0.3.0-dSYMs.zip"},
                {"name": "\(name)", "size": \(size), "digest": \(digestJSON), "browser_download_url": "\(url)"}
              ]
            }
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Release.self, from: Data(json.utf8))
    }

    func testPackage() throws {
        let package = try XCTUnwrap(try release().package)
        XCTAssertEqual(package.filename, "llmskk-0.3.0.pkg")
        XCTAssertEqual(package.url.absoluteString, Self.packageURL)
        XCTAssertEqual(package.size, 3)
        XCTAssertEqual(package.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testPackageRejectsUnexpectedAssets() throws {
        XCTAssertNil(try release(name: "llmskk-0.3.0-unsigned.pkg").package, "名前が違う")
        XCTAssertNil(try release(version: "0.4.0").package, "リリースと pkg のバージョンが違う")
        XCTAssertNil(try release(url: "https://example.com/llmskk-0.3.0.pkg").package, "場所が違う")
        XCTAssertNil(try release(url: Self.packageURL.replacingOccurrences(of: "mamorlis", with: "someone")).package, "ほかのリポジトリ")
        XCTAssertNil(try release(digest: nil).package, "ハッシュがない")
        XCTAssertNil(try release(digest: "sha512:00").package, "SHA-256 ではない")
        XCTAssertNil(try release(size: 0).package, "空")
        XCTAssertNil(try release(size: 1 << 30).package, "大きすぎる")
    }

    func testDevelopmentPackage() throws {
        let name = "llmskk-0.2.0.57.pkg"
        let url = "https://github.com/mamorlis/llmskk/releases/download/dev/\(name)"
        XCTAssertEqual(try release(version: "0.2.0.57", name: name, url: url).package?.url.absoluteString, url)
        XCTAssertNil(try release(version: "0.2.0.58", name: name, url: url).package, "前の開発版の pkg は使わない")
        XCTAssertNil(try release(version: "0.2.0", name: "llmskk-0.2.0.pkg", url: "https://github.com/mamorlis/llmskk/releases/download/dev/llmskk-0.2.0.pkg").package,
                     "安定版は開発版の場所から取らない")
    }

    func testNewerRelease() throws {
        let stable = try release(version: "0.2.0")
        XCTAssertEqual(UpdateChecker.newer(stable, try release(version: "0.2.0.57")).version.description, "0.2.0.57")
        XCTAssertEqual(UpdateChecker.newer(stable, try release(version: "0.1.3.20")).version.description, "0.2.0", "安定版のほうが新しい")
    }

    @MainActor
    func testCanUpdate() throws {
        func can(_ current: String, _ version: String, _ development: Bool) throws -> Bool {
            SettingsViewModel.canUpdate(from: try ReleaseVersion(string: current), to: try ReleaseVersion(string: version), usesDevelopmentReleases: development)
        }
        XCTAssertTrue(try can("0.2.0", "0.2.0.57", true))
        XCTAssertTrue(try can("0.2.0.57", "0.3.0", true))
        XCTAssertFalse(try can("0.2.0.57", "0.2.0", true), "開発版を使っているあいだは戻さない")
        XCTAssertTrue(try can("0.2.0.57", "0.2.0", false), "チェックを外したら同じ番号の安定版に戻せる")
        XCTAssertFalse(try can("0.3.0.60", "0.2.0", false), "前の番号の安定版には戻せない")
        XCTAssertFalse(try can("0.2.0", "0.2.0", false))
        XCTAssertFalse(try can("0.2.0", "0.1.3", false))
    }

    @MainActor
    func testUpdate() async throws {
        let states = StateRecorder()
        let installs = InstallRecorder()
        try await UpdateInstaller.update(to: release(),
                                         download: { _, fileHandle, _ in try fileHandle.write(contentsOf: Self.content) },
                                         install: { await installs.record(try? $0.readToEnd(), $1) },
                                         onChange: { states.states.append($0) })
        let calls = await installs.calls
        XCTAssertEqual(calls, ["0.3.0 abc"])
        XCTAssertEqual(states.states.first, .downloading(0))
        XCTAssertEqual(states.states.last, .installing)
    }

    @MainActor
    func testUpdateDoesNotInstallBrokenDownload() async throws {
        let installs = InstallRecorder()
        do {
            try await UpdateInstaller.update(to: release(),
                                             download: { _, fileHandle, _ in try fileHandle.write(contentsOf: Data("abd".utf8)) },
                                             install: { await installs.record(try? $0.readToEnd(), $1) },
                                             onChange: { _ in })
            XCTFail("ハッシュが違うファイルは入れない")
        } catch {
            guard case UpdateInstallError.download(.hashMismatch) = error else {
                return XCTFail("\(error)")
            }
        }
        let calls = await installs.calls
        XCTAssertEqual(calls, [])
    }

    @MainActor
    func testUpdateErrors() async throws {
        func error(_ release: Release, download: any Error & Sendable, install: any Error & Sendable) async -> UpdateInstallError? {
            do {
                try await UpdateInstaller.update(to: release,
                                                 download: { _, fileHandle, _ in
                                                     if let error = download as? ResourceInstallError { throw error }
                                                     try fileHandle.write(contentsOf: Self.content)
                                                 },
                                                 install: { _, _ in throw install },
                                                 onChange: { _ in })
                return nil
            } catch {
                return error as? UpdateInstallError
            }
        }
        let none = CancellationError()
        let noPackage = await error(try release(digest: nil), download: none, install: none)
        XCTAssertEqual(noPackage, .noPackage)
        let offline = await error(try release(), download: ResourceInstallError.download("offline"), install: none)
        XCTAssertEqual(offline, .download(.download("offline")))
        let cancelled = await error(try release(), download: none, install: UpdateInstallError.install(.cancelled))
        XCTAssertEqual(cancelled, .install(.cancelled))
        let other = await error(try release(), download: none, install: none)
        XCTAssertEqual(other, .install(.installer))
    }

    /// 同じセッションで動かさないと、管理者の認証の画面を出せない (-60007)
    func testServiceJoinsExistingSession() throws {
        let url = Bundle.main.bundleURL.appending(path: "Contents/XPCServices/UpdateInstallerService.xpc")
        let service = try XCTUnwrap(Bundle(url: url)?.infoDictionary?["XPCService"] as? [String: Any])
        XCTAssertEqual(service["JoinExistingSession"] as? Bool, true)
    }

    /// 実際のサービスにつながり、Input Methods にない版 (テストのビルド) は更新しない
    func testServiceRejectsAppInOtherLocation() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "UpdateInstallerTests-\(UUID().uuidString)")
        try Self.content.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer { try? fileHandle.close() }
        do {
            try await UpdateInstallerClient.install(package: fileHandle, version: ReleaseVersion(major: 99, minor: 0, patch: 0))
            XCTFail("入れてはいけない")
        } catch {
            XCTAssertEqual(error as? UpdateInstallError, .install(.unsupported))
        }
    }
}
