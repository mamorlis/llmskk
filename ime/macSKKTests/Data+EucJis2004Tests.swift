// SPDX-FileCopyrightText: 2024 mtgto <hogerappa@gmail.com>
// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class URLEucJis2004Tests: XCTestCase {
    /// SKK-JISYO.JIS3_4 の「かわさき /川﨑;姓/」の行 (EUC-JIS-2004)
    static let kawasakiLine: [UInt8] = [
        0xA4, 0xAB, 0xA4, 0xEF, 0xA4, 0xB5, 0xA4, 0xAD, 0x20, 0x2F, 0xC0, 0xEE, 0xCF, 0xF2, 0x3B, 0xC0, 0xAB, 0x2F, 0x0A,
    ]

    func testLoad() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "euc-jis-2004", withExtension: "txt"))
        let data = try Data(contentsOf: fileURL)
        XCTAssertEqual(try data.eucJis2004String(), "川﨑")
    }

    func testLoadFail() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SKK-JISYO.test", withExtension: "utf8"))
        let data = try Data(contentsOf: fileURL)
        XCTAssertThrowsError(try data.eucJis2004String()) {
            XCTAssertEqual($0 as! EucJis2004Error, EucJis2004Error.convert)
        }
    }

    func testLoadEmpty() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "empty", withExtension: "txt"))
        let data = try Data(contentsOf: fileURL)
        XCTAssertEqual(try data.eucJis2004String(), "")
    }

    func testJIS3_4Line() throws {
        XCTAssertEqual(try Data(Self.kawasakiLine).eucJis2004String(), "かわさき /川﨑;姓/\n")
    }

    func testASCIIAndJISX0208() throws {
        // かんじ /漢字/ (EUC-JP)
        XCTAssertEqual(try Data([0xA4, 0xAB, 0xA4, 0xF3, 0xA4, 0xB8, 0x20, 0x2F, 0xB4, 0xC1, 0xBB, 0xFA, 0x2F]).eucJis2004String(), "かんじ /漢字/")
        // 半角カナ
        XCTAssertEqual(try Data([0x8E, 0xB1, 0x8E, 0xDF]).eucJis2004String(), "ｱﾟ")
    }

    func testCombiningCharacters() throws {
        // Unicode の 2 つの値で表す字 (macOS 14 からの iconv はこれで失敗する)
        XCTAssertEqual(Array(try Data([0xA4, 0xF7]).eucJis2004String().unicodeScalars), ["\u{304B}", "\u{309A}"])
        XCTAssertEqual(Array(try Data([0xA5, 0xF7]).eucJis2004String().unicodeScalars), ["\u{30AB}", "\u{309A}"])
        XCTAssertEqual(Array(try Data([0xAB, 0xE5]).eucJis2004String().unicodeScalars), ["\u{02E9}", "\u{02E5}"])
        XCTAssertEqual(Array(try Data([0xAB, 0xE6]).eucJis2004String().unicodeScalars), ["\u{02E5}", "\u{02E9}"])
    }

    func testPlane2() throws {
        // 第 2 面の字。BMP の外の字もある
        XCTAssertEqual(try Data([0x8F, 0xA1, 0xA1]).eucJis2004String(), "\u{20089}")
        XCTAssertEqual(try Data([0x8F, 0xA1, 0xA2]).eucJis2004String(), "丂")
        XCTAssertEqual(try Data([0x8F, 0xFE, 0xF6]).eucJis2004String(), "\u{2A6B2}")
    }

    func testSameAsGNULibiconv() throws {
        // GNU libiconv (macOS 13 までの iconv) の EUC-JISX0213 と同じにしている字
        XCTAssertEqual(try Data([0xA1, 0xB1]).eucJis2004String(), "\u{FFE3}")
        XCTAssertEqual(try Data([0xA1, 0xEF]).eucJis2004String(), "\u{FFE5}")
        XCTAssertEqual(try Data([0xA1, 0xBD]).eucJis2004String(), "\u{2014}")
        XCTAssertEqual(try Data([0xA1, 0xC1]).eucJis2004String(), "\u{301C}")
        XCTAssertEqual(try Data([0xA1, 0xC0]).eucJis2004String(), "\u{FF3C}")
        XCTAssertEqual(try Data([0xA1, 0xDD]).eucJis2004String(), "\u{2212}")
        XCTAssertEqual(try Data([0xA2, 0xD6]).eucJis2004String(), "\u{FF5F}")
    }

    func testUnmappedCharacter() throws {
        // 形は正しいが JIS X 0213 に字のない区点 (第 2 面の 2 区は JIS X 0212 だけで使う) は U+FFFD にして、ほかは読む
        XCTAssertEqual(try Data([0x41, 0x8F, 0xA2, 0xAF, 0x42]).eucJis2004String(), "A\u{FFFD}B")
    }

    func testInvalidBytes() {
        for bytes: [UInt8] in [
            [0xE3, 0x81, 0x82], // UTF-8 の「あ」
            [0xA4], // 2 バイト目がない
            [0xA4, 0x41],
            [0x8F, 0xA1], // 3 バイト目がない
            [0x8E, 0xE0], // 半角カナにない
            [0x80],
            [0xFF, 0xA1],
        ] {
            XCTAssertThrowsError(try Data(bytes).eucJis2004String(), "\(bytes)") {
                XCTAssertEqual($0 as? EucJis2004Error, .convert)
            }
        }
    }

    func testMapping() {
        let mapping = EucJis2004Mapping.shared
        XCTAssertEqual(mapping.values.count, 94 * 94 * 2)
        // 字のある区点の数 (第 1 面 8,797 と第 2 面 2,436)
        XCTAssertEqual(mapping.values.prefix(94 * 94).filter { $0 != 0 }.count, 8797)
        XCTAssertEqual(mapping.values.suffix(94 * 94).filter { $0 != 0 }.count, 2436)
        XCTAssertEqual(mapping.pairs.count, 25 * 2)
    }

    @MainActor func testLoadFileDict() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "URLEucJis2004Tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        let fileURL = directory.appending(path: "SKK-JISYO.JIS3_4")
        let header = Data(";; -*- mode: fundamental; coding: euc-jis-2004 -*-\n;; okuri-nasi entries.\n".utf8)
        // 「かか /か゚/」、第 2 面の字の「しち /丂/」、合成用の記号 (0xABDA U+0301) だけの「acute /́;(diacritic)/」の行
        let lines: [UInt8] = [0xA4, 0xAB, 0xA4, 0xAB, 0x20, 0x2F, 0xA4, 0xF7, 0x2F, 0x0A,
                              0xA4, 0xB7, 0xA4, 0xC1, 0x20, 0x2F, 0x8F, 0xA1, 0xA2, 0x2F, 0x0A]
            + Array("acute /".utf8) + [0xAB, 0xDA] + Array(";(diacritic)/\n".utf8)
        try (header + Data(Self.kawasakiLine) + Data(lines)).write(to: fileURL)

        // 中身から EUC-JP (EUC-JIS-2004 も含む) と判定する
        let type = FileDictType.detect(fileURL: fileURL)
        XCTAssertEqual(type, .traditional(.japaneseEUC))
        let dict = try FileDict(contentsOf: fileURL, type: type, readonly: true, saveToUserDict: true)
        await dict.load()
        XCTAssertEqual(dict.refer("かわさき", option: nil).map(\.word), ["川﨑"])
        XCTAssertEqual(dict.refer("かか", option: nil).map(\.word), ["か\u{309A}"])
        XCTAssertEqual(dict.refer("しち", option: nil).map(\.word), ["丂"])
        XCTAssertEqual(dict.refer("acute", option: nil).map(\.word), ["\u{0301}"])
        XCTAssertEqual(dict.failedEntryCount, 0)
    }
}
