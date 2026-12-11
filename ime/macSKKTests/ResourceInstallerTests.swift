// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import XCTest

@testable import llmskk

/// 進み具合を記録する
@MainActor private final class FractionRecorder {
    var fractions: [Double] = []
}

final class ResourceInstallerTests: XCTestCase {
    /// テストごとの空のフォルダ。テストが終わったら消す
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ResourceInstallerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    private static let content = Data("abc".utf8)
    /// "abc" の SHA-256 (FIPS 180-2 の例)
    private static let contentSHA256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    private static func resource(size: Int = content.count, sha256: String = contentSHA256) -> DownloadableResource {
        DownloadableResource(filename: "SKK-JISYO.test",
                             url: URL(string: "https://example.com/SKK-JISYO.test")!,
                             size: size,
                             sha256: sha256,
                             browserURL: URL(string: "https://example.com/latest/SKK-JISYO.test")!)
    }

    /// data を書き込むだけのダウンロード
    private static func download(_ data: Data) -> ResourceInstaller.Download {
        { _, fileHandle, _ in try fileHandle.write(contentsOf: data) }
    }

    func testSHA256() throws {
        let directory = try makeDirectory()
        let url = directory.appending(path: "abc")
        try Self.content.write(to: url)
        XCTAssertEqual(try ResourceInstaller.sha256(ofFileAt: url), Self.contentSHA256)
    }

    func testSHA256OfLargeFile() throws {
        // 読み込みの区切り (1 MiB) をまたぐ大きさ
        let data = Data((0..<(3 << 20) + 5).map { UInt8($0 & 0xff) })
        let directory = try makeDirectory()
        let url = directory.appending(path: "large")
        try data.write(to: url)
        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(try ResourceInstaller.sha256(ofFileAt: url), expected)
    }

    @MainActor
    func testInstall() async throws {
        let directory = try makeDirectory()
        let recorder = FractionRecorder()
        let url = try await ResourceInstaller.install(Self.resource(), into: directory, download: Self.download(Self.content), progress: { recorder.fractions.append($0) })
        XCTAssertEqual(url, directory.appending(path: "SKK-JISYO.test"))
        XCTAssertEqual(try Data(contentsOf: url), Self.content)
        XCTAssertTrue(recorder.fractions.allSatisfy { 0...1 ~= $0 })
        // 途中のファイルは置き場所に残さない
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["SKK-JISYO.test"])
    }

    @MainActor
    func testInstallReplacesExistingFile() async throws {
        let directory = try makeDirectory()
        let destination = directory.appending(path: "SKK-JISYO.test")
        try Data("old".utf8).write(to: destination)
        _ = try await ResourceInstaller.install(Self.resource(), into: directory, download: Self.download(Self.content))
        XCTAssertEqual(try Data(contentsOf: destination), Self.content)
    }

    @MainActor
    func testInstallCreatesDirectory() async throws {
        let subdirectory = try makeDirectory().appending(path: "Dictionaries")
        let url = try await ResourceInstaller.install(Self.resource(), into: subdirectory, download: Self.download(Self.content))
        XCTAssertEqual(try Data(contentsOf: url), Self.content)
    }

    @MainActor
    func testInstallRejectsTamperedFile() async throws {
        let directory = try makeDirectory()
        // サイズは同じで中身が違う
        do {
            _ = try await ResourceInstaller.install(Self.resource(), into: directory, download: Self.download(Data("abd".utf8)))
            XCTFail("改ざんされたファイルを入れてしまった")
        } catch ResourceInstallError.hashMismatch(let expected, _) {
            XCTAssertEqual(expected, Self.contentSHA256)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    @MainActor
    func testInstallRejectsFileOfDifferentSize() async throws {
        let directory = try makeDirectory()
        do {
            _ = try await ResourceInstaller.install(Self.resource(), into: directory, download: Self.download(Data("abcd".utf8)))
            XCTFail("サイズの違うファイルを入れてしまった")
        } catch ResourceInstallError.sizeMismatch(let expected, let actual) {
            XCTAssertEqual(expected, 3)
            XCTAssertEqual(actual, 4)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    @MainActor
    func testInstallKeepsExistingFileWhenVerificationFails() async throws {
        let directory = try makeDirectory()
        let destination = directory.appending(path: "SKK-JISYO.test")
        try Data("old".utf8).write(to: destination)
        do {
            _ = try await ResourceInstaller.install(Self.resource(), into: directory, download: Self.download(Data("abd".utf8)))
            XCTFail("改ざんされたファイルを入れてしまった")
        } catch ResourceInstallError.hashMismatch {
        }
        XCTAssertEqual(try Data(contentsOf: destination), Data("old".utf8))
    }

    @MainActor
    func testInstallReportsDownloadFailure() async throws {
        let directory = try makeDirectory()
        struct DummyError: Error {}
        do {
            _ = try await ResourceInstaller.install(Self.resource(), into: directory, download: { _, _, _ in throw DummyError() })
            XCTFail("ダウンロードの失敗が伝わらなかった")
        } catch ResourceInstallError.download {
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testResourcesArePinned() {
        for resource in [DownloadableResource.zenzModel] + DownloadableDictionary.all.map(\.resource) {
            XCTAssertEqual(resource.url.scheme, "https")
            // 中身が変わらないように、URL にコミットのハッシュ (40 桁の 16 進) を入れておく
            XCTAssertNotNil(resource.url.path.range(of: "/[0-9a-f]{40}/", options: .regularExpression), resource.url.absoluteString)
            XCTAssertNotNil(resource.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression), resource.sha256)
            XCTAssertGreaterThan(resource.size, 0)
            XCTAssertEqual(resource.url.lastPathComponent, resource.filename)
        }
    }

    func testDownloadableDictionaries() throws {
        let dictionaries = DownloadableDictionary.all
        XCTAssertEqual(dictionaries.first?.resource, .skkJisyoL)
        XCTAssertEqual(Set(dictionaries.map(\.id)).count, dictionaries.count, "同じ名前の辞書が並んでいる")
        for dictionary in dictionaries {
            // 文字コードの選択肢 (設定画面) にあるものにする
            XCTAssertNotNil(AllowedEncoding(encoding: dictionary.encoding), dictionary.filename)
            XCTAssertEqual(dictionary.type, .traditional(dictionary.encoding))
            XCTAssertEqual(dictionary.resource.url.host(), "raw.githubusercontent.com")
            XCTAssertTrue(dictionary.resource.url.path.hasPrefix("/skk-dev/dict/\(DownloadableResource.skkDevDictCommit)/"), dictionary.resource.url.absoluteString)
            // 手動では配布ページの .gz (edict と郵便番号の辞書は .tar.gz)
            XCTAssertTrue(dictionary.resource.browserURL.absoluteString.hasPrefix("https://skk-dev.github.io/dict/"), dictionary.resource.browserURL.absoluteString)
            XCTAssertEqual(dictionary.resource.browserURL.pathExtension, "gz")
            for key in [dictionary.summaryKey, dictionary.license.nameKey, dictionary.category.titleKey] {
                XCTAssertNotEqual(String(localized: LocalizedStringResource(stringLiteral: key)), key, "\(key) が Localizable.strings にない")
            }
        }
        // 配布ページの辞書のうち、編纂用・L に含まれるもの・打てないもの・lisp を除いたもの (郵便番号辞書は住所と事業所の 2 つ)
        XCTAssertEqual(dictionaries.count, 16)
        for category in DownloadableDictionary.Category.allCases {
            XCTAssertFalse(dictionaries.filter { $0.category == category }.isEmpty, "\(category) の辞書がない")
        }
        let excluded: Set<String> = ["SKK-JISYO.wrong", "SKK-JISYO.wrong.annotated", "SKK-JISYO.pubdic+",
                                     "SKK-JISYO.S", "SKK-JISYO.M", "SKK-JISYO.ML", "SKK-JISYO.L.unannotated",
                                     "SKK-JISYO.itaiji", "SKK-JISYO.itaiji.JIS3_4", "SKK-JISYO.mazegaki", "SKK-JISYO.lisp"]
        XCTAssertTrue(excluded.isDisjoint(with: dictionaries.map(\.filename)))
        let zipcode = try XCTUnwrap(dictionaries.first { $0.filename == "SKK-JISYO.zipcode" })
        XCTAssertEqual(zipcode.resource.url.path, "/skk-dev/dict/\(DownloadableResource.skkDevDictCommit)/zipcode/SKK-JISYO.zipcode")
        XCTAssertEqual(zipcode.resource.browserURL.absoluteString, "https://skk-dev.github.io/dict/zipcode.tar.gz")
        XCTAssertEqual(dictionaries.first { $0.filename == "SKK-JISYO.jinmei" }?.resource.browserURL.absoluteString,
                       "https://skk-dev.github.io/dict/SKK-JISYO.jinmei.gz")
    }
}
