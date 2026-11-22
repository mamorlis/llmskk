// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * 左文脈と読みから、変換候補それぞれのもっともらしさを採点するもの。
 *
 * llmskk では変換特化の言語モデル (zenz) で各候補の対数尤度を計算する。
 * 実装は時間予算 (``CandidateRanker/timeBudget``) を守り、間に合わないときは nil を返すこと。
 * nil のときは辞書順のまま表示する。
 */
protocol CandidateScorer: Sendable {
    /**
     * - Parameters:
     *   - context: 左文脈 (直前に確定した文字列)。空文字列のこともある。
     *   - yomi: 読み (ひらがな)。送りありのときは送り仮名を含む。
     *   - candidates: 採点する変換候補の表記。送りありのときは送り仮名を含む。
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: candidates と同じ長さの対数尤度の配列。大きいほどもっともらしい。
     */
    func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]?
}

/**
 * 直前に確定した文字列を左文脈として保持する。
 *
 * メモリ上にだけ置き、ディスクには書かない。StateMachine ごと (= 入力先のクライアントごと) に持つ。
 */
struct ContextBuffer: Equatable {
    /// 保持する最大文字数
    let capacity: Int
    private(set) var text: String = ""

    init(capacity: Int = 100) {
        self.capacity = capacity
    }

    mutating func append(_ fixed: String) {
        text += fixed
        if text.count > capacity {
            text = String(text.suffix(capacity))
        }
    }

    mutating func reset() {
        text = ""
    }

    /// 末尾の 1 文字を消す (入力先でバックスペースが押されたとき)
    mutating func dropLast() {
        if !text.isEmpty {
            text.removeLast()
        }
    }

    /// 末尾から最大 count 文字
    func suffix(_ count: Int) -> String {
        String(text.suffix(count))
    }
}

/**
 * 辞書の候補を、採点器のスコアと辞書順を組み合わせて並べ替える方針。
 *
 * - 先頭の protectedCount 個はそのまま先頭に置く。
 * - それ以降の候補のうち先頭 maxCandidates 個だけを採点して並べ替え、残りは辞書順のまま後ろに付ける。
 * - スコア = 対数尤度 + beta × log(1 / (辞書内順位 + 1)) + (ユーザー辞書にあれば userDictBonus)
 */
struct RerankPolicy: Equatable {
    var beta: Double = 0.5
    var maxCandidates: Int = 20
    /// ユーザー辞書にある (= 選んだことのある) 候補に足す点。文脈の差がこれより大きければ順位が入れ替わる
    var userDictBonus: Double = 2.0

    /// 採点対象になる範囲
    func scoredRange(count: Int, protectedCount: Int) -> Range<Int> {
        let start = min(max(protectedCount, 0), count)
        return start..<min(count, start + max(maxCandidates, 0))
    }

    /// 辞書内順位から作る事前スコア
    static func dictPrior(rank: Int) -> Double {
        -log(Double(rank + 1))
    }

    /**
     * - Parameters:
     *   - items: 辞書順の候補
     *   - protectedCount: 先頭から何個をユーザー辞書の候補として固定するか
     *   - scores: ``scoredRange(count:protectedCount:)`` の範囲の候補の対数尤度。長さが合わなければ並べ替えない
     *   - inUserDict: 候補がユーザー辞書にあるか。nil ならどれもないものとして扱う
     */
    func rerank<T>(_ items: [T], protectedCount: Int, scores: [Double], inUserDict: ((T) -> Bool)? = nil) -> [T] {
        let range = scoredRange(count: items.count, protectedCount: protectedCount)
        guard range.count >= 2, scores.count == range.count else {
            return items
        }
        let scored = items[range].enumerated().map { (rank, item) in
            (item: item,
             rank: rank,
             score: scores[rank] + beta * Self.dictPrior(rank: rank) + (inUserDict?(item) == true ? userDictBonus : 0))
        }
        // 同点のときは辞書順を保つ
        let sorted = scored.sorted { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.rank < rhs.rank
        }
        return Array(items[..<range.lowerBound]) + sorted.map(\.item) + Array(items[range.upperBound...])
    }
}

/**
 * 変換開始時に候補を並べ替える。
 *
 * 採点器が設定されていないとき、採点が時間内に終わらないとき、候補が 1 つ以下のときは何もしない。
 *
 * ユーザー辞書の候補は、左文脈があるときは加点したうえで他の候補と一緒に並べ替える。
 * 左文脈がないときは言語モデルに判断材料がないので、先頭に並ぶユーザー辞書の候補を学習済みの順序のまま固定する。
 */
struct CandidateRanker {
    var scorer: (any CandidateScorer)?
    var policy = RerankPolicy()
    /// 採点に使う左文脈の文字数
    var contextLength: Int = 40
    /// 採点に使える時間。超えたら辞書順のまま表示する
    var timeBudget: TimeInterval = 0.05

    /**
     * - Parameters:
     *   - candidates: 辞書順の候補
     *   - userDictWords: ユーザー辞書にある表記
     *   - yomi: 読み (送り仮名を含まない)
     *   - okuri: 送り仮名。送りなしのときは nil
     *   - context: 左文脈
     */
    func rerank(_ candidates: [Candidate],
                userDictWords: Set<String>,
                yomi: String,
                okuri: String?,
                context: ContextBuffer) -> [Candidate] {
        guard let scorer, candidates.count >= 2 else {
            return candidates
        }
        let contextText = context.suffix(contextLength)
        let protectedCount = contextText.isEmpty ? candidates.prefix { userDictWords.contains($0.word) }.count : 0
        let range = policy.scoredRange(count: candidates.count, protectedCount: protectedCount)
        guard range.count >= 2 else {
            return candidates
        }
        let suffix = okuri ?? ""
        let surfaces = candidates[range].map { $0.word + suffix }
        let deadline = Date(timeIntervalSinceNow: timeBudget)
        guard let scores = scorer.score(context: contextText,
                                        yomi: yomi + suffix,
                                        candidates: surfaces,
                                        deadline: deadline) else {
            return candidates
        }
        return policy.rerank(candidates, protectedCount: protectedCount, scores: scores) { userDictWords.contains($0.word) }
    }
}
