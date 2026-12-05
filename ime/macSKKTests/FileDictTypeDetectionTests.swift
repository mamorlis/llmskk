// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class FileDictTypeDetectionTests: XCTestCase {
    /// "かんじ /漢字/\n" の EUC-JP
    private static let eucJPLine = Data([0xa4, 0xab, 0xa4, 0xf3, 0xa4, 0xb8, 0x20, 0x2f, 0xb4, 0xc1, 0xbb, 0xfa, 0x2f, 0x0a])
    /// eucJPLine を gzip で圧縮したもの (gzip -n -9)
    private static let eucJPLineGzipped = Data([
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x03, 0x5b, 0xb2, 0x7a, 0xc9, 0xe7, 0x25,
        0x3b, 0x14, 0xf4, 0xb7, 0x1c, 0xdc, 0xfd, 0x4b, 0x9f, 0x0b, 0x00, 0x46, 0xa3, 0x47, 0x5f, 0x0e,
        0x00, 0x00, 0x00,
    ])

    /// テストごとの空のフォルダ。テストが終わったら消す
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "FileDictTypeDetectionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    private func detect(_ text: String, filename: String = "SKK-JISYO.test") -> String.Encoding {
        FileDictType.detectEncoding(of: Data(text.utf8), filename: filename)
    }

    func testEUCJPContent() {
        XCTAssertEqual(FileDictType.detectEncoding(of: Self.eucJPLine, filename: "SKK-JISYO.test"), .japaneseEUC)
        // 名前に utf8 があっても中身を優先する
        XCTAssertEqual(FileDictType.detectEncoding(of: Self.eucJPLine, filename: "SKK-JISYO.test.utf8"), .japaneseEUC)
    }

    func testUTF8Content() {
        XCTAssertEqual(detect("かんじ /漢字/\n"), .utf8)
        // nkf などで変換して coding 指定が元のまま残ったもの
        XCTAssertEqual(detect(";; -*- mode: fundamental; coding: euc-jp -*-\nかんじ /漢字/\n"), .utf8)
    }

    func testUTF8BOM() {
        XCTAssertEqual(FileDictType.detectEncoding(of: Data([0xEF, 0xBB, 0xBF]) + Data("abc /def/\n".utf8), filename: "SKK-JISYO.test"), .utf8)
    }

    func testTruncatedUTF8Character() {
        // 先頭を切り出したときに最後の文字が途中で切れていても UTF-8 とわかる
        let data = Data("かんじ /漢字/\nかな /仮名/\n".utf8)
        XCTAssertEqual(FileDictType.detectEncoding(of: data.prefix(data.count - 3), filename: "SKK-JISYO.test"), .utf8)
    }

    func testCodingCookieWhenASCIIOnly() {
        XCTAssertEqual(detect(";; -*- mode: fundamental; coding: utf-8 -*-\n! /!/\n"), .utf8)
        XCTAssertEqual(detect(";; -*- coding: utf-8-unix -*-\n! /!/\n"), .utf8)
        XCTAssertEqual(detect(";; -*- mode: fundamental; coding: euc-jp -*-\n! /!/\n", filename: "SKK-JISYO.test.utf8"), .japaneseEUC)
        XCTAssertEqual(detect(";; -*- coding: euc-jis-2004; -*-\n! /!/\n", filename: "SKK-JISYO.test.utf8"), .japaneseEUC)
        // 2 行目以降の coding: は見ない
        XCTAssertEqual(detect(";; SKK-JISYO.test\n;; coding: utf-8\n! /!/\n"), .japaneseEUC)
    }

    func testFilenameWhenNothingElse() {
        XCTAssertEqual(detect("! /!/\n", filename: "SKK-JISYO.test.utf8"), .utf8)
        XCTAssertEqual(detect("! /!/\n", filename: "SKK-JISYO.test.UTF-8"), .utf8)
        XCTAssertEqual(detect("! /!/\n"), .japaneseEUC)
        XCTAssertEqual(FileDictType.detectEncoding(of: Data(), filename: "SKK-JISYO.test"), .japaneseEUC)
    }

    func testGunzippedPrefix() {
        XCTAssertEqual(Self.eucJPLineGzipped.gunzippedPrefix(maxLength: 1024), Self.eucJPLine)
        XCTAssertEqual(Self.eucJPLineGzipped.gunzippedPrefix(maxLength: 4), Self.eucJPLine.prefix(4))
        // 途中までしかなくても、展開できたところまで返す
        let partial = Self.eucJPLineGzipped.prefix(20).gunzippedPrefix(maxLength: 1024)
        XCTAssertTrue(Self.eucJPLine.starts(with: partial))
        XCTAssertEqual(Self.eucJPLine.gunzippedPrefix(maxLength: 1024), Data())
    }

    func testDetectFile() throws {
        let directory = try makeDirectory()
        let euc = directory.appending(path: "SKK-JISYO.euc")
        try Self.eucJPLine.write(to: euc)
        XCTAssertEqual(FileDictType.detect(fileURL: euc), .traditional(.japaneseEUC))

        let eucGzipped = directory.appending(path: "SKK-JISYO.euc.utf8.gz")
        try Self.eucJPLineGzipped.write(to: eucGzipped)
        XCTAssertEqual(FileDictType.detect(fileURL: eucGzipped), .traditional(.japaneseEUC))

        let utf8 = directory.appending(path: "SKK-JISYO.emoji")
        try Data("かんじ /漢字/\n".utf8).write(to: utf8)
        XCTAssertEqual(FileDictType.detect(fileURL: utf8), .traditional(.utf8))

        // 名前に utf8 を含まない gzip の UTF-8 の辞書
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SKK-JISYO.test", withExtension: "utf8.gz"))
        let utf8Gzipped = directory.appending(path: "SKK-JISYO.test.gz")
        try FileManager.default.copyItem(at: fixture, to: utf8Gzipped)
        XCTAssertEqual(FileDictType.detect(fileURL: utf8Gzipped), .traditional(.utf8))

        XCTAssertEqual(FileDictType.detect(fileURL: directory.appending(path: "SKK-JISYO.test.json")), .json)
        XCTAssertEqual(FileDictType.detect(fileURL: directory.appending(path: "SKK-JISYO.test.JSON.gz")), .json)
        // 読めないファイルは名前だけで決める
        XCTAssertEqual(FileDictType.detect(fileURL: directory.appending(path: "missing.utf8")), .traditional(.utf8))
        XCTAssertEqual(FileDictType.detect(fileURL: directory.appending(path: "missing")), .traditional(.japaneseEUC))
    }
}
