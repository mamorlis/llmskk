// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class UnknownWordSuggestionTests: XCTestCase {
    private func registerState(_ text: [String],
                               okuri: [Romaji.Moji]? = nil,
                               yomi: String,
                               mode: InputMode = .hiragana) -> RegisterState {
        RegisterState(prev: RegisterState.PrevState(mode: mode,
                                                    composing: ComposingState(isShift: true, text: text, okuri: okuri, romaji: "")),
                      yomi: yomi)
    }

    func testReading() {
        XCTAssertEqual(UnknownWordSuggestion.reading(of: registerState(["き", "っ", "しょ", "う", "じ"], yomi: "きっしょうじ")),
                       UnknownWordSuggestion.Reading(stem: "きっしょうじ", okuri: nil))
        XCTAssertEqual(UnknownWordSuggestion.reading(of: registerState(["ら", "ー", "め", "ん"], yomi: "らーめん")),
                       UnknownWordSuggestion.Reading(stem: "らーめん", okuri: nil))
        // 送りありは見出しの末尾の子音を除いた読みと送り仮名
        XCTAssertEqual(UnknownWordSuggestion.reading(of: registerState(["か", "ん", "が"],
                                                                       okuri: [Romaji.Moji(firstRomaji: "e", kana: "え")],
                                                                       yomi: "かんがe")),
                       UnknownWordSuggestion.Reading(stem: "かんが", okuri: "え"))
        XCTAssertEqual(UnknownWordSuggestion.Reading(stem: "かんが", okuri: "え").kana, "かんがえ")
    }

    func testReadingNotSuggested() {
        // abbrev
        XCTAssertNil(UnknownWordSuggestion.reading(of: registerState(["a", "b", "c"], yomi: "abc", mode: .direct)))
        // 数値変換
        XCTAssertNil(UnknownWordSuggestion.reading(of: registerState(["だ", "い", "5"], yomi: "だい5")))
        // 接頭辞・接尾辞
        XCTAssertNil(UnknownWordSuggestion.reading(of: registerState(["ちょ", "う", ">"], yomi: "ちょう")))
        XCTAssertNil(UnknownWordSuggestion.reading(of: registerState([">", "て", "き"], yomi: "てき")))
    }

    func testPick() {
        let reading = UnknownWordSuggestion.Reading(stem: "きっしょうじ", okuri: nil)
        XCTAssertEqual(UnknownWordSuggestion.pick(["吉祥寺", "吉祥時"], reading: reading), "吉祥寺")
        // 読みのひらがなそのままと、見せた候補は使わない
        XCTAssertEqual(UnknownWordSuggestion.pick(["きっしょうじ", "吉祥寺"], reading: reading), "吉祥寺")
        XCTAssertEqual(UnknownWordSuggestion.pick(["吉祥寺", "吉祥時"], reading: reading, excluded: ["吉祥寺"]), "吉祥時")
        XCTAssertNil(UnknownWordSuggestion.pick([], reading: reading))
    }

    func testPickOkuri() {
        let reading = UnknownWordSuggestion.Reading(stem: "かんが", okuri: "え")
        // 送り仮名を除いた部分を案にする
        XCTAssertEqual(UnknownWordSuggestion.pick(["考え"], reading: reading), "考")
        // 送り仮名で終わらないもの、送り仮名だけのものは使わない
        XCTAssertEqual(UnknownWordSuggestion.pick(["カンガエ", "考え"], reading: reading), "考")
        XCTAssertNil(UnknownWordSuggestion.pick(["え"], reading: reading))
        XCTAssertNil(UnknownWordSuggestion.pick(["かんがえ"], reading: reading))
    }
}
