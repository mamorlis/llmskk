// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class LearnedHeadTests: XCTestCase {
    private func find(_ yomi: String, _ learned: [String: String]) -> [String]? {
        LearnedHead.find(yomi: LearnedHead.normalize(yomi)) { learned[$0] }.map { [$0.yomi, $0.text] }
    }

    /// learned を学習しているときに、読み全体の変換結果 converted をそのまま表示してよいか
    private func accepts(_ converted: String, _ yomi: String, learned: [String: String], dict: [String: [String]] = [:],
                         file: StaticString = #filePath, line: UInt = #line) -> Bool? {
        let yomi = LearnedHead.normalize(yomi)
        guard let head = LearnedHead.find(yomi: yomi, learnedWord: { learned[$0] }) else {
            XCTFail("学習した語がない", file: file, line: line)
            return nil
        }
        return head.accepts(converted, yomi: yomi) { midashi, _ in
            (learned[midashi].map { [$0] } ?? []) + (dict[midashi] ?? [])
        }
    }

    func testFind() {
        XCTAssertEqual(find("せつは", ["せつ": "節"]), ["せつ", "節"])
        XCTAssertEqual(find("せつ", ["せつ": "節"]), ["せつ", "節"])
        XCTAssertNil(find("このせつは", ["せつ": "節"]), "読みの途中の語は残さない")
        // いちばん長いものを使う
        XCTAssertEqual(find("せつめいは", ["せつ": "節", "せつめい": "説明"]), ["せつめい", "説明"])
        // 読みをそこで区切れないときは使わない
        XCTAssertNil(find("きょうは", ["き": "木"]))
        XCTAssertNil(find("くろーど", ["くろ": "黒"]))
        XCTAssertEqual(find("きょうは", ["き": "木", "きょう": "京"]), ["きょう", "京"])
        XCTAssertEqual(find("う゛ぇるは", ["ゔぇる": "ヴェル"]), ["ゔぇる", "ヴェル"])
    }

    func testFindWithNumber() {
        // 先頭の数字は飛ばして探し、表示では数字を付ける
        XCTAssertEqual(find("7せつは", ["せつ": "節"]), ["7せつ", "7節"])
        XCTAssertEqual(find("７せつは", ["せつ": "節"]), ["7せつ", "7節"])
        XCTAssertEqual(find("12せつは", ["せつ": "節"]), ["12せつ", "12節"])
        // 数値変換で選んだ語を先にする
        XCTAssertEqual(find("7せつは", ["せつ": "説", "#せつ": "第#0節"]), ["7せつ", "第7節"])
        XCTAssertNil(find("7", ["せつ": "節"]))
    }

    func testAcceptsKeepsLearnedWord() {
        let learned = ["せつ": "節"]
        XCTAssertEqual(accepts("説は", "せつは", learned: learned), false)
        XCTAssertEqual(accepts("節は", "せつは", learned: learned), true)
        XCTAssertEqual(accepts("7説は", "7せつは", learned: learned), false)
        XCTAssertEqual(accepts("7節は", "7せつは", learned: learned), true)
        // 長い見出しがあっても、変換結果がその語でなければ残す
        XCTAssertEqual(accepts("説に", "せつに", learned: learned, dict: ["せつに": ["切に"]]), false)
        XCTAssertEqual(accepts("切に", "せつに", learned: learned, dict: ["せつに": ["切に"]]), true)
    }

    func testAcceptsLongerEntry() {
        let learned = ["せつ": "節"]
        let dict = ["せつめい": ["説明"], "せつぞく": ["接続"]]
        XCTAssertEqual(accepts("説明は", "せつめいは", learned: learned, dict: dict), true)
        XCTAssertEqual(accepts("接続する", "せつぞくする", learned: learned, dict: dict), true)
        // かなのままの語も、見出しがあれば一致とみなす
        XCTAssertEqual(accepts("これは", "これは", learned: ["こ": "子"], dict: ["これ": ["此れ"]]), true)
        // 助詞を付けただけの見出しは、かなでは別の語とみなさない
        XCTAssertEqual(accepts("ときに", "ときに", learned: ["とき": "時"], dict: ["ときに": ["時に"]]), false)
        // 1 文字の読みでは「この」のような語を優先する
        XCTAssertEqual(accepts("この", "この", learned: ["こ": "子"], dict: ["この": ["此の"]]), true)
        XCTAssertEqual(accepts("この", "この", learned: ["こ": "子"]), false)
        XCTAssertEqual(accepts("さは", "さは", learned: ["さ": "差"], dict: ["さは": ["左派"]]), false)
        // 数字に変換されたときは、長い見出しがあれば一致とみなす
        XCTAssertEqual(accepts("5回", "ごかい", learned: ["ご": "語"], dict: ["ごかい": ["誤解", "五階"]]), true)
        XCTAssertEqual(accepts("3は", "さんは", learned: ["さん": "三"]), false)
        XCTAssertEqual(accepts("カズハ", "かずは", learned: ["かず": "数"]), false)
        // 辞書にないカタカナ語や英字の語
        XCTAssertEqual(accepts("コメントを", "こめんとを", learned: ["こ": "子"]), true)
        XCTAssertEqual(accepts("Claudeで", "くろーどで", learned: ["く": "区"]), true)
    }

    func testAcceptsOkuriEntry() {
        let dict = ["かk": ["書"], "かi": ["書", "買"], "まt": ["待"], "きょうh": ["今日"], "あg": ["上"], "かs": ["貸"]]
        XCTAssertEqual(accepts("書く", "かく", learned: ["か": "課"], dict: dict), true)
        // 「かい」で「会」を学習していても、活用が続けば動詞とみなす
        XCTAssertEqual(accepts("書いた", "かいた", learned: ["かい": "会"], dict: dict), true)
        XCTAssertEqual(accepts("買いは", "かいは", learned: ["かい": "会"], dict: dict), false)
        XCTAssertEqual(accepts("待ちます", "まちます", learned: ["まち": "町"], dict: dict), true)
        XCTAssertEqual(accepts("待ちまで", "まちまで", learned: ["まち": "町"], dict: dict), false)
        XCTAssertEqual(accepts("貸さない", "かさない", learned: ["かさ": "傘"], dict: dict), true)
        // 助詞は送り仮名とみなさない
        XCTAssertEqual(accepts("今日は", "きょうは", learned: ["きょう": "京"], dict: dict), false)
        XCTAssertEqual(accepts("上がる", "あがる", learned: ["あ": "亜"], dict: dict), true)
        XCTAssertEqual(accepts("上が", "あが", learned: ["あ": "亜"], dict: dict), false)
    }

    func testAcceptsNumberEntry() {
        // 数字も含む見出しは、学習した語の見出しより長い
        let dict = ["#じ": ["#0時", "#3時"]]
        XCTAssertEqual(accepts("7時に", "7じに", learned: ["じ": "字"], dict: dict), true)
        XCTAssertEqual(accepts("七時に", "7じに", learned: ["じ": "字"], dict: dict), true)
        XCTAssertEqual(accepts("7児に", "7じに", learned: ["じ": "字"], dict: dict), false)
    }
}
