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

    func testFullWidthParentheses() {
        let punctuation = Punctuation(comma: .comma, period: .maru, fullWidthMarks: true)
        XCTAssertFalse(punctuation.fullWidthParentheses)
        let fullWidth = punctuation.with(fullWidthParentheses: true)
        XCTAssertTrue(fullWidth.fullWidthParentheses)
        // ほかの設定は変わらない
        XCTAssertTrue(fullWidth.fullWidthMarks)
        XCTAssertEqual(fullWidth.rawValue, punctuation.rawValue)
        XCTAssertTrue(fullWidth.with(fullWidthMarks: false).fullWidthParentheses)
        XCTAssertEqual(Punctuation(rawValue: fullWidth.rawValue)?.fullWidthParentheses, false)
    }

    func testFullWidth() {
        let marks = Punctuation(comma: .default, period: .default, fullWidthMarks: true)
        XCTAssertEqual(["?", "!", "(", ")", "a"].map { marks.fullWidth($0) }, ["？", "！", nil, nil, nil])
        let parentheses = Punctuation(comma: .default, period: .default, fullWidthParentheses: true)
        XCTAssertEqual(["?", "!", "(", ")", "a"].map { parentheses.fullWidth($0) }, [nil, nil, "（", "）", nil])
    }
}
