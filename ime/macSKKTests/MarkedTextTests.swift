// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class MarkedTextTests: XCTestCase {
    func testAttributedStringShow() {
        XCTAssertEqual(String(MarkedText([.markerCompose, .plain("あ"), .cursor]).attributedString(true).characters), "▽あ")
        XCTAssertEqual(String(MarkedText([.markerSelect, .emphasized("阿"), .cursor]).attributedString(true).characters), "▼阿")
        // abbrevなど未確定文字列が空のケース
        XCTAssertEqual(String(MarkedText([.markerCompose, .cursor]).attributedString(true).characters), "▽")
    }

    func testAttributedStringHide() {
        XCTAssertEqual(String(MarkedText([.markerCompose, .plain("あ"), .cursor]).attributedString(false).characters), "あ")
        XCTAssertEqual(String(MarkedText([.markerSelect, .emphasized("阿"), .cursor]).attributedString(false).characters), "阿")
        // 非表示時は未確定文字列が空でもマーカーを表示しない
        XCTAssertEqual(String(MarkedText([.markerCompose, .cursor]).attributedString(false).characters), "")
    }

    func testCursorRange() {
        // カーソルがない場合は末尾にカーソルが追加され cursorRange も末尾 (NSNotFoundは渡さない)
        XCTAssertEqual(MarkedText([.markerCompose, .plain("あ")]).cursorRange(true), NSRange(location: 2, length: 0))
        XCTAssertEqual(MarkedText([.markerCompose, .plain("あ")]).cursorRange(false), NSRange(location: 1, length: 0))
        XCTAssertEqual(MarkedText([.markerSelect, .emphasized("阿")]).cursorRange(true), NSRange(location: 2, length: 0))
        XCTAssertEqual(MarkedText([.plain("k")]).cursorRange(true), NSRange(location: 1, length: 0))
        XCTAssertEqual(MarkedText([]).cursorRange(true), NSRange(location: 0, length: 0))
        // カーソル位置がマーカーと文字数の合算になっている
        XCTAssertEqual(MarkedText([.markerCompose, .plain("あ"), .cursor]).cursorRange(true), NSRange(location: 2, length: 0))
        // マーカー非表示時はカーソル位置にマーカー分が含まれない
        XCTAssertEqual(MarkedText([.markerCompose, .plain("あ"), .cursor]).cursorRange(false), NSRange(location: 1, length: 0))
        // カーソルが中間位置にある場合
        XCTAssertEqual(MarkedText([.markerCompose, .plain("あ"), .cursor, .plain("い")]).cursorRange(true), NSRange(location: 2, length: 0))
        // 動的補完の薄い表示はカーソルの後ろに付くので、カーソル位置に含めない
        XCTAssertEqual(MarkedText([.markerCompose, .plain("てき"), .cursor, .prediction("的確")]).cursorRange(true), NSRange(location: 3, length: 0))
        // 位置はUTF-16で数える (𠮟はサロゲートペアで2)
        XCTAssertEqual(MarkedText([.markerCompose, .plain("𠮟る"), .cursor]).cursorRange(true), NSRange(location: 4, length: 0))
        XCTAssertEqual(MarkedText([.markerCompose, .plain("𠮟る")]).cursorRange(true), NSRange(location: 4, length: 0))
    }
}
