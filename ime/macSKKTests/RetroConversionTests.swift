// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class RetroConversionTests: XCTestCase {
    private let kanaRule = Romaji.defaultKanaRule
    private let punctuation = Punctuation.default

    private func kana(_ romaji: String) -> String? {
        RetroConversion.kana(of: romaji, kanaRule: kanaRule, punctuation: punctuation)
    }

    private func target(_ text: String) -> RetroConversion.Target? {
        RetroConversion.target(before: text, kanaRule: kanaRule, punctuation: punctuation)
    }

    func testKana() {
        XCTAssertEqual(kana("kyouhaiitenki"), "きょうはいいてんき")
        XCTAssertEqual(kana("kyou ha ii tenki"), "きょうはいいてんき", "語の間の空白は読みに入れない")
        XCTAssertEqual(kana("Kanji"), "かんじ", "大文字は小文字にして変換する")
        XCTAssertEqual(kana("shinbun"), "しんぶん", "n + 子音と最後の n は「ん」")
        XCTAssertEqual(kana("kitte"), "きって")
        XCTAssertEqual(kana("ra-men"), "らーめん")
        XCTAssertEqual(kana("sou,desu."), "そう、です。")
        XCTAssertEqual(kana("hon,"), "ほん、", "句読点の前の n は「ん」")
    }

    func testKanaRejectsEnglish() {
        XCTAssertNil(kana("help"), "子音が余る")
        XCTAssertNil(kana("Claude"), "ルールにない並び (cl) を黙って捨てない")
        XCTAssertNil(kana("Thanks"))
        XCTAssertNil(kana("act"))
        XCTAssertNil(kana(""))
    }

    func testKanaWithPunctuationSetting() {
        let comma = Punctuation(comma: .comma, period: .period)
        XCTAssertEqual(RetroConversion.kana(of: "sou,desu.", kanaRule: kanaRule, punctuation: comma), "そう，です．")
    }

    func testTarget() {
        XCTAssertEqual(target("kyou ha ii tenki"),
                       RetroConversion.Target(length: 16, romaji: "kyou ha ii tenki", context: ""))
        XCTAssertEqual(target("今日は kyou ha"),
                       RetroConversion.Target(length: 7, romaji: "kyou ha", context: "今日は "),
                       "日本語の手前で止め、間の空白は残す")
        XCTAssertEqual(target("@john Thanks for your help! tasukarimasita"),
                       RetroConversion.Target(length: 14, romaji: "tasukarimasita", context: "@john Thanks for your help! "),
                       "かなにできない語の手前で止める")
        XCTAssertEqual(target("first line\nsoudesu"),
                       RetroConversion.Target(length: 7, romaji: "soudesu", context: "first line\n"),
                       "改行の手前で止める")
    }

    func testTargetGuard() {
        XCTAssertEqual(target("method/wo"),
                       RetroConversion.Target(length: 3, romaji: "wo", context: "method"),
                       "区切りの / も置き換える範囲に含める")
        XCTAssertEqual(target("a/ kore"),
                       RetroConversion.Target(length: 4, romaji: "kore", context: "a/ "),
                       "/ のあとに空白があれば / は消さない")
    }

    func testNoTarget() {
        XCTAssertNil(target(""))
        XCTAssertNil(target("kyou "), "キャレットの直前が空白なら変換しない")
        XCTAssertNil(target("Claude"), "かなにできる語がない")
        XCTAssertNil(target("今日は"))
        XCTAssertNil(target("2026"), "数字は変換しない")
    }
}
