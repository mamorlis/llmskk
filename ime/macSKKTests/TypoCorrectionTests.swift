// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class TypoCorrectionTests: XCTestCase {
    private let kanaRule = Romaji.defaultKanaRule

    /// 見出しから候補を引く辞書の代わり。引いた見出しを覚えておく
    private final class Lookup {
        let entries: [String: [Candidate]]
        private(set) var referred: [String] = []
        init(_ entries: [String: [String]]) {
            self.entries = entries.mapValues { $0.map { Candidate($0) } }
        }
        func refer(_ midashi: String) -> [Candidate] {
            referred.append(midashi)
            return entries[midashi] ?? []
        }
    }

    func testEntries() {
        let lookup = Lookup(["べんきょう": ["勉強", "勉"], "べんこう": ["弁口"]])
        let entries = TypoCorrection.entries(keys: "benkuou", typedYomi: "べんくおう", okuriConsonant: nil, excluded: [],
                                             kanaRule: kanaRule, refer: lookup.refer)
        // 順位の高いものから、同じ順位なら読みの順に並べる
        XCTAssertEqual(entries.map(\.yomi), ["べんきょう", "べんこう", "べんきょう"])
        XCTAssertEqual(entries.map(\.candidate.word), ["勉強", "弁口", "勉"])
        XCTAssertEqual(entries.map(\.rank), [0, 0, 1])
        XCTAssertFalse(lookup.referred.contains("べんくおう"), "打った読みそのものは引かない")
    }

    func testEntriesExcluded() {
        let lookup = Lookup(["べんきょう": ["勉強", "勉"]])
        let entries = TypoCorrection.entries(keys: "benkuou", typedYomi: "べんくおう", okuriConsonant: nil, excluded: ["勉強"],
                                             kanaRule: kanaRule, refer: lookup.refer)
        XCTAssertEqual(entries.map(\.candidate.word), ["勉"])
        XCTAssertEqual(entries.map(\.rank), [0])
    }

    func testEntriesLimits() {
        // 読み 1 つから先頭 candidatesPerYomi 個まで
        let many = (1...10).map { "候補\($0)" }
        let lookup = Lookup(["べんきょう": many])
        let entries = TypoCorrection.entries(keys: "benkuou", typedYomi: "べんくおう", okuriConsonant: nil, excluded: [],
                                             kanaRule: kanaRule, refer: lookup.refer)
        XCTAssertEqual(entries.map(\.candidate.word), Array(many.prefix(TypoCorrection.candidatesPerYomi)))
        // 全体で maxEntries 個まで。順位の高いものを残す
        let everywhere = TypoCorrection.entries(keys: "benkuou", typedYomi: "べんくおう", okuriConsonant: nil, excluded: [],
                                                kanaRule: kanaRule) { _ in many.map { Candidate($0) } }
        XCTAssertEqual(everywhere.count, TypoCorrection.maxEntries)
        XCTAssertTrue(everywhere.allSatisfy { $0.rank == 0 })
    }

    func testEntriesShortKeys() {
        let lookup = Lookup(["かき": ["柿"]])
        // 送りなしは 4 打未満では直さない
        XCTAssertEqual(TypoCorrection.entries(keys: "kak", typedYomi: "か", okuriConsonant: nil, excluded: [],
                                              kanaRule: kanaRule, refer: lookup.refer), [])
        XCTAssertTrue(lookup.referred.isEmpty)
        // 送りなしは直した読みが 3 文字以上のものだけ
        XCTAssertFalse(TypoCorrection.entries(keys: "kaku", typedYomi: "かく", okuriConsonant: nil, excluded: [],
                                              kanaRule: kanaRule, refer: lookup.refer).contains { $0.yomi == "かき" })
    }

    func testEntriesOkuri() {
        // 送りありは送り仮名の前の読みに送り仮名の子音を付けて引く。短い読みも直す
        let lookup = Lookup(["かんがe": ["考"], "つかu": ["使"]])
        let entries = TypoCorrection.entries(keys: "kanha", typedYomi: "かんは", okuriConsonant: "e", excluded: [],
                                             kanaRule: kanaRule, refer: lookup.refer)
        XCTAssertEqual(entries.map(\.yomi), ["かんが"])
        XCTAssertEqual(entries.map(\.candidate.word), ["考"])
        XCTAssertTrue(lookup.referred.allSatisfy { $0.hasSuffix("e") })
        let short = TypoCorrection.entries(keys: "tuka", typedYomi: "つか", okuriConsonant: "u", excluded: [],
                                           kanaRule: kanaRule, refer: lookup.refer)
        XCTAssertEqual(short, [], "直した読みが辞書になければ何もない")
        let swapped = TypoCorrection.entries(keys: "tuak", typedYomi: "つあ", okuriConsonant: "u", excluded: [],
                                             kanaRule: kanaRule, refer: lookup.refer)
        XCTAssertEqual(swapped.map(\.yomi), ["つか"])
    }

    func testEntriesSkipNumberCandidates() {
        let number = Candidate("第2", original: Candidate.Original(midashi: "だい#", word: "第#1"))
        let entries = TypoCorrection.entries(keys: "benkuou", typedYomi: "べんくおう", okuriConsonant: nil, excluded: [],
                                             kanaRule: kanaRule) { midashi in
            midashi == "べんきょう" ? [number, Candidate("勉強")] : []
        }
        XCTAssertEqual(entries.map(\.candidate.word), ["勉強"])
    }

    func testBaselineWords() {
        XCTAssertEqual(TypoCorrection.baselineWords(typedYomi: "ふぁいる"), ["ファイル", "ふぁいる"])
    }

    func testPick() {
        let entries = [
            TypoCorrection.Entry(yomi: "べんきょう", candidate: Candidate("勉強"), rank: 0),
            TypoCorrection.Entry(yomi: "べんこう", candidate: Candidate("弁口"), rank: 0),
            TypoCorrection.Entry(yomi: "べんきょう", candidate: Candidate("勉"), rank: 1),
        ]
        XCTAssertEqual(TypoCorrection.pick(entries, scores: [-10, -5, -20, -30, -30], baselineCount: 2, beta: 0.5), 1)
        // 順位の事前スコアを足して比べる (-4 - 0.5 log 2 < -4.2)
        XCTAssertEqual(TypoCorrection.pick(entries, scores: [-4.2, -30, -4, -30, -30], baselineCount: 2, beta: 0.5), 0)
        // 同点なら先のもの
        XCTAssertEqual(TypoCorrection.pick(entries, scores: [-5, -5, -30, -30, -30], baselineCount: 2, beta: 0.5), 0)
        // 打った読みのままのほうがもっともらしければ出さない
        XCTAssertNil(TypoCorrection.pick(entries, scores: [-10, -5, -20, -30, -4], baselineCount: 2, beta: 0.5))
        XCTAssertNil(TypoCorrection.pick(entries, scores: [-10, -5, -20, -5, -30], baselineCount: 2, beta: 0.5))
        // 打った読みのままのものより baselineMargin 以上高いときだけ出す
        XCTAssertNil(TypoCorrection.pick(entries, scores: [-10, -5, -20, -5.5, -30], baselineCount: 2, beta: 0.5))
        XCTAssertEqual(TypoCorrection.pick(entries, scores: [-10, -5, -20, -5.5, -30], baselineCount: 2, beta: 0.5, margin: 0), 1)
        // 変換したものも足して 3 つと比べる
        XCTAssertNil(TypoCorrection.pick(entries, scores: [-10, -5, -20, -30, -30, -4.5], baselineCount: 3, beta: 0.5))
        // 採点できなかったとき、数が合わないときは出さない
        XCTAssertNil(TypoCorrection.pick(entries, scores: nil, baselineCount: 2, beta: 0.5))
        XCTAssertNil(TypoCorrection.pick(entries, scores: [-10, -5, -20], baselineCount: 2, beta: 0.5))
        XCTAssertNil(TypoCorrection.pick([], scores: [-30, -30], baselineCount: 2, beta: 0.5))
    }

    func testCandidate() {
        let annotation = Annotation(dictId: "SKK-JISYO.L", text: "学問")
        let entry = TypoCorrection.Entry(yomi: "べんきょう", candidate: Candidate("勉強", annotations: [annotation]), rank: 0)
        let candidate = TypoCorrection.candidate(for: entry, okuriConsonant: nil, okuri: nil)
        XCTAssertEqual(candidate.word, "勉強")
        // 確定したら直した読みでユーザー辞書に入る
        XCTAssertEqual(candidate.toMidashiString(yomi: "べんくおう"), "べんきょう")
        XCTAssertEqual(candidate.candidateString, "勉強")
        XCTAssertEqual(candidate.annotations, [Annotation(dictId: TypoCorrection.annotationTitle, text: "べんきょう"), annotation])
        XCTAssertTrue(candidate.saveToUserDict)
        XCTAssertTrue(TypoCorrection.isCorrection(candidate))
        XCTAssertFalse(TypoCorrection.isCorrection(entry.candidate))

        let okuri = TypoCorrection.Entry(yomi: "かんが", candidate: Candidate("考"), rank: 0)
        let okuriCandidate = TypoCorrection.candidate(for: okuri, okuriConsonant: "e", okuri: "え")
        XCTAssertEqual(okuriCandidate.toMidashiString(yomi: "かんはe"), "かんがe")
        XCTAssertEqual(okuriCandidate.annotations.first?.text, "かんがえ")

        let date = TypoCorrection.Entry(yomi: "きょう", candidate: Candidate("12月5日", saveToUserDict: false), rank: 0)
        XCTAssertFalse(TypoCorrection.candidate(for: date, okuriConsonant: nil, okuri: nil).saveToUserDict)
    }
}
