// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

/// 表記ごとに決まったスコアを返す採点器
private struct FakeScorer: CandidateScorer {
    let table: [String: Double]
    var fails = false

    func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? {
        fails ? nil : candidates.map { table[$0] ?? -100 }
    }

    func scoreCompletions(context: String, entries: [(yomi: String, word: String)], deadline: Date) -> [Double]? {
        fails ? nil : entries.map { table[$0.word] ?? -100 }
    }
}

/// 動的補完の候補 (見出し語つき) を作る
private func completion(_ midashi: String, _ word: String) -> Candidate {
    Candidate(word).withOriginal(Candidate.Original(midashi: midashi, word: word))
}

private func key(_ midashi: String, _ word: String) -> String {
    midashi + "\t" + word
}

/// 呼ばれた引数を記録する採点器
private final class RecordingScorer: CandidateScorer, @unchecked Sendable {
    var context: String?
    var yomi: String?
    var candidates: [String]?

    func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? {
        self.context = context
        self.yomi = yomi
        self.candidates = candidates
        return candidates.map { _ in 0 }
    }
}

final class CandidateRankerTests: XCTestCase {
    func testContextBuffer() {
        var buffer = ContextBuffer(capacity: 5)
        XCTAssertEqual(buffer.text, "")
        buffer.append("今日は")
        buffer.append("いい天気")
        XCTAssertEqual(buffer.text, "はいい天気")
        XCTAssertEqual(buffer.suffix(2), "天気")
        XCTAssertEqual(buffer.suffix(10), "はいい天気")
        buffer.dropLast()
        XCTAssertEqual(buffer.text, "はいい天")
        buffer.reset()
        XCTAssertEqual(buffer.text, "")
        buffer.dropLast()
        XCTAssertEqual(buffer.text, "")
    }

    func testScoredRange() {
        let policy = RerankPolicy(beta: 0.5, maxCandidates: 3)
        XCTAssertEqual(policy.scoredRange(count: 10, protectedCount: 0), 0..<3)
        XCTAssertEqual(policy.scoredRange(count: 10, protectedCount: 2), 2..<5)
        XCTAssertEqual(policy.scoredRange(count: 4, protectedCount: 2), 2..<4)
        XCTAssertEqual(policy.scoredRange(count: 2, protectedCount: 5), 2..<2)
    }

    func testRerankByScore() {
        let policy = RerankPolicy(beta: 0, maxCandidates: 20)
        XCTAssertEqual(policy.rerank(["a", "b", "c"], protectedCount: 0, scores: [-3, -1, -2]), ["b", "c", "a"])
    }

    func testRerankKeepsDictOrderOnTie() {
        let policy = RerankPolicy(beta: 0, maxCandidates: 20)
        XCTAssertEqual(policy.rerank(["a", "b", "c"], protectedCount: 0, scores: [-1, -1, -1]), ["a", "b", "c"])
    }

    func testRerankDictPrior() {
        // 対数尤度の差が事前スコアの差より小さければ辞書順が勝つ
        let policy = RerankPolicy(beta: 1, maxCandidates: 20)
        XCTAssertEqual(policy.rerank(["a", "b"], protectedCount: 0, scores: [-1.5, -1]), ["a", "b"])
        XCTAssertEqual(policy.rerank(["a", "b"], protectedCount: 0, scores: [-2, -1]), ["b", "a"])
    }

    func testRerankProtectedAndTail() {
        let policy = RerankPolicy(beta: 0, maxCandidates: 2)
        // 先頭 1 個は固定、2〜3 個目だけを並べ替え、4 個目以降はそのまま
        XCTAssertEqual(policy.rerank(["u", "a", "b", "c", "d"], protectedCount: 1, scores: [-2, -1]),
                       ["u", "b", "a", "c", "d"])
    }

    func testRerankLengthMismatch() {
        let policy = RerankPolicy(beta: 0, maxCandidates: 20)
        XCTAssertEqual(policy.rerank(["a", "b", "c"], protectedCount: 0, scores: [-1, 0]), ["a", "b", "c"])
    }

    func testRankerWithoutScorer() {
        let ranker = CandidateRanker()
        let candidates = [Candidate("期間"), Candidate("機関")]
        XCTAssertEqual(ranker.rerank(candidates, userDictWords: [], yomi: "きかん", okuri: nil, context: ContextBuffer()),
                       candidates)
    }

    func testRankerReordersNonUserDictCandidates() {
        let scorer = FakeScorer(table: ["期間": -5, "機関": -1, "帰還": -3, "器官": -0.5])
        var ranker = CandidateRanker(scorer: scorer)
        ranker.policy.beta = 0
        let candidates = ["期間", "機関", "帰還", "器官"].map { Candidate($0) }
        // 期間はユーザー辞書にあるので先頭に固定される
        let result = ranker.rerank(candidates, userDictWords: ["期間"], yomi: "きかん", okuri: nil, context: ContextBuffer())
        XCTAssertEqual(result.map(\.word), ["期間", "器官", "機関", "帰還"])
    }

    func testRankerUserDictOnlyProtectsLeadingCandidates() {
        // 左文脈がないとき、ユーザー辞書の語でも先頭に連続していなければ固定しない (加点はする)
        let scorer = FakeScorer(table: ["a": -3, "b": -1, "c": -4])
        var ranker = CandidateRanker(scorer: scorer)
        ranker.policy.beta = 0
        ranker.policy.userDictBonus = 2
        let candidates = ["a", "b", "c"].map { Candidate($0) }
        let result = ranker.rerank(candidates, userDictWords: ["c"], yomi: "x", okuri: nil, context: ContextBuffer())
        XCTAssertEqual(result.map(\.word), ["b", "c", "a"])
    }

    func testProtectedCount() {
        let inUserDict: (String) -> Bool = { $0.hasPrefix("u") }
        // 左文脈があるときは、先頭がユーザー辞書の候補 (前回選んだ候補) ならその 1 個だけ
        XCTAssertEqual(CandidateRanker.protectedCount(["u1", "u2", "a"], hasContext: true, inUserDict: inUserDict), 1)
        XCTAssertEqual(CandidateRanker.protectedCount(["a", "u1"], hasContext: true, inUserDict: inUserDict), 0)
        // 左文脈がないときは、先頭に並ぶユーザー辞書の候補すべて
        XCTAssertEqual(CandidateRanker.protectedCount(["u1", "u2", "a", "u3"], hasContext: false, inUserDict: inUserDict), 2)
        XCTAssertEqual(CandidateRanker.protectedCount(["a", "u1"], hasContext: false, inUserDict: inUserDict), 0)
        XCTAssertEqual(CandidateRanker.protectedCount([String](), hasContext: true, inUserDict: inUserDict), 0)
    }

    func testRankerKeepsLastChosenCandidateFirstWithContext() {
        // 左文脈があっても、前回選んだ候補 (ユーザー辞書の先頭) は文脈の差によらず先頭に残る。残りは文脈で並べ替える
        let scorer = FakeScorer(table: ["振った": -6, "降った": -0.1, "古った": -12, "触った": -3])
        var ranker = CandidateRanker(scorer: scorer)
        ranker.policy.beta = 0
        ranker.policy.userDictBonus = 2
        var context = ContextBuffer()
        context.append("雨が")
        let candidates = ["振", "古", "触", "降"].map { Candidate($0) }
        let result = ranker.rerank(candidates, userDictWords: ["振"], yomi: "ふ", okuri: "った", context: context)
        XCTAssertEqual(result.map(\.word), ["振", "降", "触", "古"])
    }

    func testRankerReordersOtherUserDictCandidatesWithContext() {
        // 2 番目以降のユーザー辞書の候補は加点したうえでほかの候補と一緒に並べ替える
        let scorer = FakeScorer(table: ["期間": -9, "機関": -1, "帰還": -2.5, "器官": -3])
        var ranker = CandidateRanker(scorer: scorer)
        ranker.policy.beta = 0
        ranker.policy.userDictBonus = 2
        var context = ContextBuffer()
        context.append("この")
        let candidates = ["期間", "帰還", "機関", "器官"].map { Candidate($0) }
        let result = ranker.rerank(candidates, userDictWords: ["期間", "帰還"], yomi: "きかん", okuri: nil, context: context)
        // 期間は固定。帰還は -2.5 + 2 = -0.5 で機関 (-1) より上
        XCTAssertEqual(result.map(\.word), ["期間", "帰還", "機関", "器官"])
    }

    func testRankerSkipsScoringWhenOnlyOneCandidateIsLeft() {
        // 前回選んだ候補を固定すると残りが 1 個になるときは採点しない
        let scorer = RecordingScorer()
        let ranker = CandidateRanker(scorer: scorer)
        var context = ContextBuffer()
        context.append("この")
        let candidates = [Candidate("期間"), Candidate("機関")]
        let result = ranker.rerank(candidates, userDictWords: ["期間"], yomi: "きかん", okuri: nil, context: context)
        XCTAssertEqual(result, candidates)
        XCTAssertNil(scorer.candidates)
    }

    func testRerankUserDictBonus() {
        let policy = RerankPolicy(beta: 0, maxCandidates: 20, userDictBonus: 1)
        XCTAssertEqual(policy.rerank(["a", "b"], protectedCount: 0, scores: [-1.5, -1]) { $0 == "a" }, ["a", "b"])
        XCTAssertEqual(policy.rerank(["a", "b"], protectedCount: 0, scores: [-2.5, -1]) { $0 == "a" }, ["b", "a"])
    }

    func testRankerFallsBackWhenScorerFails() {
        let scorer = FakeScorer(table: ["期間": -5, "機関": -1], fails: true)
        let ranker = CandidateRanker(scorer: scorer)
        let candidates = [Candidate("期間"), Candidate("機関")]
        XCTAssertEqual(ranker.rerank(candidates, userDictWords: [], yomi: "きかん", okuri: nil, context: ContextBuffer()),
                       candidates)
    }

    func testRankerPassesOkuriAndContext() {
        let scorer = RecordingScorer()
        var ranker = CandidateRanker(scorer: scorer)
        ranker.contextLength = 3
        var context = ContextBuffer()
        context.append("昨日は雨が")
        _ = ranker.rerank([Candidate("降"), Candidate("振")], userDictWords: [], yomi: "ふ", okuri: "った", context: context)
        XCTAssertEqual(scorer.context, "は雨が")
        XCTAssertEqual(scorer.yomi, "ふった")
        XCTAssertEqual(scorer.candidates, ["降った", "振った"])
    }

    func testXPCScorerReturnsNilBeforeLoad() {
        // モデルを読み込むまではサービスに問い合わせずに nil を返す (辞書順のまま変換する)
        let scorer = XPCCandidateScorer(modelURL: URL(fileURLWithPath: "/nonexistent.gguf"), maxCandidates: 20) { _ in }
        XCTAssertNil(scorer.score(context: "", yomi: "きかん", candidates: ["期間", "機関"], deadline: Date(timeIntervalSinceNow: 1)))
    }

    func testXPCScorerFailsWithoutModelFile() {
        let failed = expectation(description: "failed")
        let scorer = XPCCandidateScorer(modelURL: URL(fileURLWithPath: "/nonexistent.gguf"), maxCandidates: 20) { state in
            if case .failed = state {
                failed.fulfill()
            }
        }
        scorer.load()
        wait(for: [failed], timeout: 1)
        XCTAssertNil(scorer.score(context: "", yomi: "きかん", candidates: ["期間", "機関"], deadline: Date(timeIntervalSinceNow: 1)))
    }

    func testScorerStatusForUnreadableModel() {
        // サービスがモデルのファイルを開けなかったときは、壊れたファイルとは別の案内を出す
        let unreadable = CandidateScorerLoadFailure.unreadablePrefix + "Operation not permitted"
        XCTAssertEqual(CandidateScorerStatus.failure(reason: unreadable), .modelUnreadable)
        XCTAssertEqual(CandidateScorerStatus.failure(reason: "model(file:///tmp/zenz.gguf)"), .failed)
        XCTAssertEqual(CandidateScorerStatus.failure(reason: "restart limit"), .failed)
    }

    func testRerankCompletionsByContext() {
        let scorer = FakeScorer(table: ["天才": -9, "天気": -2, "転勤": -6])
        var ranker = CandidateRanker(scorer: scorer)
        var context = ContextBuffer()
        context.append("今日はいい")
        let candidates = [completion("てんさい", "天才"), completion("てんき", "天気"), completion("てんきん", "転勤")]
        let result = ranker.rerankCompletions(candidates, userDictKeys: [], context: context)
        XCTAssertEqual(result.map(\.word), ["天気", "転勤", "天才"])
        // 採点器がないときはそのまま
        ranker.scorer = nil
        XCTAssertEqual(ranker.rerankCompletions(candidates, userDictKeys: [], context: context), candidates)
    }

    func testRerankCompletionsUserDictBonusAndProtection() {
        let scorer = FakeScorer(table: ["天才": -3, "天気": -2, "転勤": -2.5])
        let ranker = CandidateRanker(scorer: scorer)
        let candidates = [completion("てんさい", "天才"), completion("てんき", "天気"), completion("てんきん", "転勤")]
        let userDictKeys: Set<String> = [key("てんさい", "天才")]
        // 左文脈がないときは先頭のユーザー辞書の候補を固定する
        XCTAssertEqual(ranker.rerankCompletions(candidates, userDictKeys: userDictKeys, context: ContextBuffer()).map(\.word),
                       ["天才", "天気", "転勤"])
        // 左文脈があっても、変換と同じく最後に選んだ候補 (先頭のユーザー辞書の候補) は文脈の差が加点より大きくても先頭のまま
        var context = ContextBuffer()
        context.append("彼は")
        let lowScorer = FakeScorer(table: ["天才": -9, "天気": -2, "転勤": -2.5])
        XCTAssertEqual(CandidateRanker(scorer: lowScorer).rerankCompletions(candidates, userDictKeys: userDictKeys, context: context).map(\.word),
                       ["天才", "天気", "転勤"])
    }

    func testRerankCompletionsKeepsLastChosenFirstAndReordersOtherUserDictCandidates() {
        // 初期設定ではユーザー辞書からだけ探すので、候補はすべてユーザー辞書にあり、最後に選んだものから順に並ぶ
        let scorer = FakeScorer(table: ["天才": -9, "転勤": -6, "天気": -2])
        let ranker = CandidateRanker(scorer: scorer)
        let candidates = [completion("てんさい", "天才"), completion("てんきん", "転勤"), completion("てんき", "天気")]
        let userDictKeys = Set(candidates.compactMap(CandidateRanker.completionKey))
        var context = ContextBuffer()
        context.append("今日はいい")
        // 最後に選んだ 天才 は先頭に固定し、2 番目以降を文脈で並べ替える
        XCTAssertEqual(ranker.rerankCompletions(candidates, userDictKeys: userDictKeys, context: context).map(\.word),
                       ["天才", "天気", "転勤"])
        // 先頭がユーザー辞書の候補でなければ (日付の読みなど) 固定しない
        XCTAssertEqual(ranker.rerankCompletions(candidates, userDictKeys: [key("てんき", "天気")], context: context).map(\.word),
                       ["天気", "転勤", "天才"])
    }

    func testRerankCompletionsPoolPrefersUserDictAndShortYomi() {
        // 採点するのは 2 個まで。ユーザー辞書の候補を先に、残りは読みの短い順に選び、採点しなかった候補は元の順で後ろに付ける
        let scorer = FakeScorer(table: ["天下一品": 0, "天下": -1, "天気予報": -0.5, "天気": -3])
        var ranker = CandidateRanker(scorer: scorer)
        ranker.policy.maxCandidates = 2
        var context = ContextBuffer()
        context.append("明日の")
        let candidates = [completion("てんかいっぴん", "天下一品"), completion("てんか", "天下"),
                          completion("てんきよほう", "天気予報"), completion("てんき", "天気")]
        let result = ranker.rerankCompletions(candidates, userDictKeys: [key("てんきよほう", "天気予報")], context: context)
        // 採点対象は 天気予報 (ユーザー辞書, -0.5 + 2) と 天下 (読みが最短の 3 文字のうち先に出たもの, -1)
        XCTAssertEqual(result.map(\.word), ["天気予報", "天下", "天下一品", "天気"])
    }

    func testRerankCompletionsSkipsNumericMidashi() {
        let scorer = FakeScorer(table: ["第#1": 0, "大": -1, "代": -2])
        var context = ContextBuffer()
        context.append("その")
        let candidates = [completion("だい#", "第#1"), completion("だい", "代"), completion("だい", "大")]
        let result = CandidateRanker(scorer: scorer).rerankCompletions(candidates, userDictKeys: [], context: context)
        XCTAssertEqual(result.map(\.word), ["大", "代", "第#1"])
    }
}
