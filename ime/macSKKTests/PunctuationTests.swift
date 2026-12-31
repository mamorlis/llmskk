// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class PunctuationTests: XCTestCase {
    func testInit() {
        guard var punctuation = Punctuation(rawValue: 0) else { XCTFail(); return } // default, default
        XCTAssertEqual(punctuation.comma, .default)
        XCTAssertEqual(punctuation.period, .default)
        punctuation = Punctuation(comma: .comma, period: .maru)
        XCTAssertEqual(punctuation.comma, .comma)
        XCTAssertEqual(punctuation.period, .maru)
        XCTAssertEqual(punctuation.rawValue, 256 | 2)
        let punctuation2 = Punctuation(rawValue: punctuation.rawValue)
        XCTAssertEqual(punctuation2?.comma, .comma)
        XCTAssertEqual(punctuation2?.period, .maru)
    }

    func testFullWidthMarks() {
        let punctuation = Punctuation(comma: .comma, period: .maru)
        XCTAssertFalse(punctuation.fullWidthMarks)
        let fullWidth = punctuation.with(fullWidthMarks: true)
        XCTAssertTrue(fullWidth.fullWidthMarks)
        XCTAssertEqual(fullWidth.comma, .comma)
        XCTAssertEqual(fullWidth.period, .maru)
        // 別のキーに保存するので rawValue は変わらない
        XCTAssertEqual(fullWidth.rawValue, punctuation.rawValue)
        XCTAssertEqual(Punctuation(rawValue: fullWidth.rawValue)?.fullWidthMarks, false)
    }

    func testFullWidthSymbols() {
        let punctuation = Punctuation(comma: .comma, period: .maru, fullWidthMarks: true)
        XCTAssertFalse(punctuation.fullWidthSymbols)
        XCTAssertNil(punctuation.fullWidthSymbol("("))
        let fullWidth = punctuation.with(fullWidthSymbols: true)
        XCTAssertTrue(fullWidth.fullWidthSymbols)
        // ほかの設定は変わらない
        XCTAssertTrue(fullWidth.fullWidthMarks)
        XCTAssertEqual(fullWidth.rawValue, punctuation.rawValue)
        XCTAssertTrue(fullWidth.with(fullWidthMarks: false).fullWidthSymbols)
        XCTAssertEqual(Punctuation(rawValue: fullWidth.rawValue)?.fullWidthSymbols, false)
    }

    func testFullWidthSymbol() {
        let punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        let half = "!\"#$%&'()*+,-./0123456789:;<=>?@[\\]^_`{|}~¥"
        let full = "！＂＃＄％＆＇（）＊＋，－．／０１２３４５６７８９：；＜＝＞？＠［＼］＾＿｀｛｜｝～￥"
        XCTAssertEqual(half.map { punctuation.fullWidthSymbol(String($0)) ?? "" }.joined(), full)
        for input in ["a", "Z", " ", "あ", "€", "ka", "10", ""] {
            XCTAssertNil(punctuation.fullWidthSymbol(input), input)
        }
    }

    func testDigits() {
        XCTAssertEqual("だい１０かい（ア）".toHankakuDigits(), "だい10かい（ア）")
        XCTAssertEqual("第10回(A)".toZenkakuDigits(), "第１０回(A)")
    }
}
