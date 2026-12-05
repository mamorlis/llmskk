// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import XCTest

@testable import llmskk

final class FuzzyCompletionTests: XCTestCase {
    private let kanaRule = Romaji.defaultKanaRule

    func testNeighbors() {
        XCTAssertEqual(Set(FuzzyCompletion.neighbors["g"] ?? []), Set("fhtyvb"))
        XCTAssertEqual(Set(FuzzyCompletion.neighbors["q"] ?? []), Set("wa"))
        XCTAssertEqual(Set(FuzzyCompletion.neighbors["m"] ?? []), Set("njk"))
    }

    func testTypableKeys() {
        let keys = FuzzyCompletion.typableKeys(kanaRule: kanaRule)
        XCTAssertTrue(keys.contains("a"))
        XCTAssertTrue(keys.contains("k"))
        XCTAssertTrue(keys.contains("-"), "長音も打ち漏らしとして足す")
        XCTAssertFalse(keys.contains("q"), "▽で入力モードを切り替えるキーは打とうとした打鍵ではない")
        XCTAssertFalse(keys.contains("l"))
    }

    func testVariants() {
        let variants = FuzzyCompletion.variants(of: "kaki", typableKeys: FuzzyCompletion.typableKeys(kanaRule: kanaRule))
        XCTAssertTrue(variants.contains("kak"), "余計に打った")
        XCTAssertTrue(variants.contains("kaku"), "隣のキー (i と u)")
        XCTAssertFalse(variants.contains("kaka"), "隣でないキーには置き換えない")
        XCTAssertTrue(variants.contains("akki"), "2 打の入れ替え")
        XCTAssertTrue(variants.contains("kakii"), "打ち漏らし")
        XCTAssertFalse(variants.contains("kakiq"), "ルールの打ち始めにならないキーは足さない")
        XCTAssertFalse(variants.contains("kaki"), "元の打鍵は含めない")
    }

    func testReplayAndYomi() {
        XCTAssertEqual(FuzzyCompletion.replay("kais", kanaRule: kanaRule).text, "かい")
        XCTAssertEqual(FuzzyCompletion.replay("kais", kanaRule: kanaRule).romaji, "s")
        XCTAssertEqual(FuzzyCompletion.replay("gakkou", kanaRule: kanaRule).text, "がっこう")
        // 続けられない子音は捨てられる (▽に打ったときと同じ)
        XCTAssertEqual(FuzzyCompletion.replay("kzai", kanaRule: kanaRule).text, "ざい")
        XCTAssertEqual(FuzzyCompletion.yomi(of: "kais", kanaRule: kanaRule), "かい", "未確定のローマ字は読みに入れない")
        XCTAssertEqual(FuzzyCompletion.yomi(of: "kan", kanaRule: kanaRule), "かん", "n は「ん」として読みに入れる")
    }

    func testCorrectedYomis() {
        // y の隣の u を打った
        XCTAssertTrue(FuzzyCompletion.correctedYomis(keys: "benkuou", typedYomi: "べんくおう", kanaRule: kanaRule).contains("べんきょう"))
        // t の隣の y を打った
        XCTAssertTrue(FuzzyCompletion.correctedYomis(keys: "sigoyo", typedYomi: "しごよ", kanaRule: kanaRule).contains("しごと"))
        // 打ち漏らした
        XCTAssertTrue(FuzzyCompletion.correctedYomis(keys: "yorsiku", typedYomi: "よしく", kanaRule: kanaRule).contains("よろしく"))
        // 2 打の入れ替え
        XCTAssertTrue(FuzzyCompletion.correctedYomis(keys: "benkyuo", typedYomi: "べんきゅお", kanaRule: kanaRule).contains("べんきょう"))
        let yomis = FuzzyCompletion.correctedYomis(keys: "sigoyo", typedYomi: "しごよ", kanaRule: kanaRule)
        XCTAssertFalse(yomis.contains("しごよ"), "打った読みは含めない")
        XCTAssertTrue(yomis.allSatisfy { $0.count >= FuzzyCompletion.minimumYomiLength })
    }

    func testKeysOfKana() {
        XCTAssertEqual(FuzzyCompletion.keys(of: "がっこう", kanaRule: kanaRule), "gakkou")
        XCTAssertEqual(FuzzyCompletion.keys(of: "しんぶん", kanaRule: kanaRule), "sinnbunn")
        XCTAssertEqual(FuzzyCompletion.keys(of: "きゃく", kanaRule: kanaRule), "kyaku")
        XCTAssertEqual(FuzzyCompletion.keys(of: "こーひー", kanaRule: kanaRule), "ko-hi-")
        XCTAssertEqual(FuzzyCompletion.keys(of: "", kanaRule: kanaRule), "")
        XCTAssertNil(FuzzyCompletion.keys(of: "漢", kanaRule: kanaRule))
        // 戻した打鍵を打つと同じ読みになる
        for kana in ["がっこう", "しんぶん", "きゃく", "ちょっと", "こーひー"] {
            let keys = FuzzyCompletion.keys(of: kana, kanaRule: kanaRule)!
            XCTAssertEqual(FuzzyCompletion.replay(keys, kanaRule: kanaRule).text, kana)
        }
    }

    // MARK: - 辞書

    func testMemoryDictFindCompletionsStartingWithAnyOf() {
        let source = """
            ;; okuri-ari entries.
            しごt /仕事/
            ;; okuri-nasi entries.
            しごと /仕事/
            しごく /至極/
            べんきょう /勉強/
            だい#かい /第#回/

            """
        let dict = MemoryDict(dictId: "test", source: source)
        XCTAssertEqual(dict.findCompletions(startingWithAnyOf: ["しごと"], minimumPrefixLength: 3, limit: 5), ["しごと"], "見出し全体が一致するものも返す")
        XCTAssertEqual(dict.findCompletions(startingWithAnyOf: ["しご"], minimumPrefixLength: 2, limit: 5), ["しごと", "しごく"], "辞書の先頭 (最近使ったもの) から返す")
        XCTAssertEqual(dict.findCompletions(startingWithAnyOf: ["しご"], minimumPrefixLength: 3, limit: 5), [], "短い先頭とは比べない")
        XCTAssertEqual(dict.findCompletions(startingWithAnyOf: ["しご"], minimumPrefixLength: 2, limit: 1), ["しごと"])
        XCTAssertEqual(dict.findCompletions(startingWithAnyOf: ["だい"], minimumPrefixLength: 2, limit: 5), [], "数値変換用の見出しは返さない")
        XCTAssertEqual(dict.findCompletions(startingWithAnyOf: [], minimumPrefixLength: 2, limit: 5), [])
    }

    @MainActor func testReadonlyMemoryDictFindCompletionsStartingWithAnyOf() throws {
        let userDict = try makeUserDict(dicts: [], userEntries: ["しごと": [Word("仕事")], "しごく": [Word("至極")], "しごt": [Word("仕事")]])
        let snapshot = userDict.snapshot()
        XCTAssertEqual(snapshot.userDict?.findCompletions(startingWithAnyOf: ["しご"], minimumPrefixLength: 2, limit: 5), ["しごく", "しごと"],
                       "見出しの辞書順に返し、送りありは返さない")
    }

    // MARK: - スナップショット

    @MainActor func testFuzzyCompletions() throws {
        let userDict = try makeUserDict(dicts: [], userEntries: ["しごと": [Word("仕事")], "べんきょう": [Word("勉強")]])
        let snapshot = userDict.snapshot()
        XCTAssertEqual(snapshot.fuzzyCompletions(prefix: "しごよ", keys: "sigoyo", kanaRule: kanaRule), ["しごと"])
        XCTAssertEqual(snapshot.fuzzyCompletions(prefix: "べんくお", keys: "benkuo", kanaRule: kanaRule), ["べんきょう"], "読みの途中でも探す")
        XCTAssertEqual(snapshot.fuzzyCompletions(prefix: "しご", keys: "sig", kanaRule: kanaRule), [], "打鍵が少ないときは探さない")
    }

    @MainActor func testFuzzyCompletionsSkipsWhenDictHasPrefix() throws {
        // 打った読みで始まる見出しがほかの辞書にあれば、打ち間違いとは限らないので探さない
        let dict = MemoryDict(entries: ["しごよう": [Word("試誤用")]])
        let userDict = try makeUserDict(dicts: [dict], userEntries: ["しごと": [Word("仕事")]])
        XCTAssertEqual(userDict.snapshot().fuzzyCompletions(prefix: "しごよ", keys: "sigoyo", kanaRule: kanaRule), [])
        XCTAssertTrue(userDict.snapshot().hasEntry(startingWith: "しごよ"))
        XCTAssertTrue(userDict.snapshot().hasEntry(startingWith: "しごと"), "読みと同じ見出しも含める")
        XCTAssertFalse(userDict.snapshot().hasEntry(startingWith: "しごよか"))
    }

    @MainActor func testFuzzyCompletionsInPrivateMode() throws {
        let userDict = try UserDict(dicts: [],
                                    userDictEntries: ["しごと": [Word("仕事")]],
                                    privateMode: CurrentValueSubject<Bool, Never>(true),
                                    ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(true),
                                    dateYomis: [],
                                    dateConversions: [])
        XCTAssertEqual(userDict.snapshot().fuzzyCompletions(prefix: "しごよ", keys: "sigoyo", kanaRule: kanaRule), [],
                       "ユーザー辞書を使わないプライベートモードでは探さない")
    }

    // MARK: - 動的補完の検索

    @MainActor func testSearchWithFuzzy() async throws {
        let userDict = try makeUserDict(dicts: [], userEntries: ["しごと": [Word("仕事"), Word("私事")], "しこう": [Word("思考")]])
        let fuzzy = FuzzyCompletion.Input(keys: "sigoyo", kanaRule: kanaRule)
        let (completion, midashis) = await CompletionPresenter.search(prefix: "しごよ",
                                                                      snapshot: userDict.snapshot(),
                                                                      showCandidateForCompletion: true,
                                                                      findFromAllDicts: false,
                                                                      fuzzy: fuzzy)
        guard case .candidates(let candidates) = completion else {
            return XCTFail("showCandidateForCompletionがtrueのときはcandidatesを返す")
        }
        XCTAssertEqual(candidates.map(\.word), ["仕事", "私事"])
        XCTAssertEqual(candidates.map(\.original?.midashi), ["しごと", "しごと"], "選んだら直した読みで登録する")
        XCTAssertEqual(midashis, ["しごと"])

        let (yomiCompletion, _) = await CompletionPresenter.search(prefix: "しごよ",
                                                                   snapshot: userDict.snapshot(),
                                                                   showCandidateForCompletion: false,
                                                                   findFromAllDicts: false,
                                                                   fuzzy: fuzzy)
        XCTAssertEqual(yomiCompletion, .yomi(["しごと"], 0))

        let (withoutFuzzy, _) = await CompletionPresenter.search(prefix: "しごよ",
                                                                 snapshot: userDict.snapshot(),
                                                                 showCandidateForCompletion: true,
                                                                 findFromAllDicts: false)
        XCTAssertEqual(withoutFuzzy, .candidates([]), "打鍵を渡さなければ探さない")
    }

    @MainActor func testSearchPrefersPrefixMatch() async throws {
        // 読みで始まる語があれば、打ち間違いの補完は探さない
        let userDict = try makeUserDict(dicts: [], userEntries: ["しごと": [Word("仕事")], "しこう": [Word("思考")]])
        let (completion, _) = await CompletionPresenter.search(prefix: "しこ",
                                                               snapshot: userDict.snapshot(),
                                                               showCandidateForCompletion: true,
                                                               findFromAllDicts: false,
                                                               fuzzy: FuzzyCompletion.Input(keys: "shiko", kanaRule: kanaRule))
        guard case .candidates(let candidates) = completion else {
            return XCTFail("showCandidateForCompletionがtrueのときはcandidatesを返す")
        }
        XCTAssertEqual(candidates.map(\.word), ["思考"])
    }

    @MainActor private func makeUserDict(dicts: [any DictProtocol], userEntries: [String: [Word]]) throws -> UserDict {
        try UserDict(dicts: dicts,
                     userDictEntries: userEntries,
                     privateMode: CurrentValueSubject<Bool, Never>(false),
                     ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                     dateYomis: [],
                     dateConversions: [])
    }
}
