// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class GeneratedTextTests: XCTestCase {
    func testBeforeTag() {
        // zenz v3.2 xsmall が「こうえん」「みめよい」「えがお」で実際に生成したもの
        XCTAssertEqual(GeneratedText.beforeTag("公園\u{EE08}"), "公園")
        XCTAssertEqual(GeneratedText.beforeTag("見目良い\u{EE00}"), "見目良い")
        XCTAssertEqual(GeneratedText.beforeTag("笑顔\u{EE08}ヲタクサン"), "笑顔")
        XCTAssertEqual(GeneratedText.beforeTag("\u{EE01}"), "")
        XCTAssertNil(GeneratedText.beforeTag("公園"))
        XCTAssertNil(GeneratedText.beforeTag(""))
        // 区切り文字の途中のバイトまでのときはまだ切らない
        XCTAssertNil(GeneratedText.beforeTag("公園\u{FFFD}"))
    }

    func testIsReadable() {
        XCTAssertTrue(GeneratedText.isReadable("今日はいい天気です。"))
        XCTAssertTrue(GeneratedText.isReadable("𠮟られる、内田百閒、森鷗外"))
        XCTAssertTrue(GeneratedText.isReadable("○×⭐表面😡"))
        XCTAssertFalse(GeneratedText.isReadable("公園\u{EE08}"))
        XCTAssertFalse(GeneratedText.isReadable("公園\u{FFFD}"))
        XCTAssertFalse(GeneratedText.isReadable("公園\u{FFFC}"))
        XCTAssertFalse(GeneratedText.isReadable("森〓外"))
        XCTAssertFalse(GeneratedText.isReadable("公園\n"))
        XCTAssertFalse(GeneratedText.isReadable("\u{F0000}"))
    }
}
