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

    /**
     * 動的補完 (読みの途中で出す候補) の候補を採点する。候補ごとに読みが違う。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - entries: 候補の読み (ひらがな) と表記の組
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: entries と同じ長さの、読みと表記の組の対数尤度の配列。大きいほどもっともらしい。
     */
    func scoreCompletions(context: String, entries: [(yomi: String, word: String)], deadline: Date) -> [Double]?

    /**
     * 読み全体を漢字かな交じりに変換する (ライブ変換)。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - yomi: 読み (ひらがな)
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: 変換結果。変換できなかったときは nil
     */
    func convert(context: String, yomi: String, deadline: Date) -> String?

    /**
     * 変換結果の先頭の表記を決めておいて、読み全体を変換する (ライブ変換で学習した語 (``LearnedHead``) を残すとき)。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - yomi: 読み全体 (ひらがな)。先頭の表記の読みも含む
     *   - prefix: 先頭の表記
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: 先頭の表記を含む変換結果。変換できなかったときは nil
     */
    func convert(context: String, yomi: String, prefix: String, deadline: Date) -> String?

    /**
     * 左文脈の続き (まだ打っていない語) を予測する。
     *
     * - Parameters:
     *   - context: 左文脈。空のときは予測しない
     *   - count: 予測する候補の数の上限
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: 続きの候補 (もっともらしい順)。予測できなかったときは nil
     */
    func predict(context: String, count: Int, deadline: Date) -> [String]?

    /**
     * 辞書にない語の案 (単語登録の案) を作る。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - yomi: 読み (ひらがな)。送りありのときは送り仮名を含む。
     *   - okuri: 送り仮名 (ひらがな)。送りなしは nil。送りありは送り仮名で終わる案だけを返す
     *   - excluded: 案にしない表記 (見せた辞書の候補。送りありは送り仮名を付けたもの)
     *   - count: 案の数の上限
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: 案 (もっともらしい順)。IME 本体はこの中から ``UnknownWordSuggestion`` で 1 つ選ぶ。作れなかったときは nil
     */
    func suggest(context: String, yomi: String, okuri: String?, excluded: [String], count: Int, deadline: Date) -> [String]?

    /**
     * 読み全体を漢字かな交じりに変換した候補をいくつか返す (あとから変換で、もう一度 C-j を押したときの候補)。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - yomi: 読み (ひらがな)
     *   - count: 候補の数の上限
     *   - deadline: この時刻までに終わらなければ nil を返す。
     * - Returns: 変換結果 (もっともらしい順)。作れなかったときは nil
     */
    func convertCandidates(context: String, yomi: String, count: Int, deadline: Date) -> [String]?
}

extension CandidateScorer {
    func scoreCompletions(context: String, entries: [(yomi: String, word: String)], deadline: Date) -> [Double]? {
        nil
    }

    func convert(context: String, yomi: String, deadline: Date) -> String? {
        nil
    }

    func convert(context: String, yomi: String, prefix: String, deadline: Date) -> String? {
        nil
    }

    func predict(context: String, count: Int, deadline: Date) -> [String]? {
        nil
    }

    func suggest(context: String, yomi: String, okuri: String?, excluded: [String], count: Int, deadline: Date) -> [String]? {
        nil
    }

    func convertCandidates(context: String, yomi: String, count: Int, deadline: Date) -> [String]? {
        nil
    }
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
 * - 先頭の protectedCount 個 (``CandidateRanker/protectedCount(_:hasContext:inUserDict:)``) はそのまま先頭に置く。
 * - それ以降の候補のうち先頭 maxCandidates 個だけを採点して並べ替え、残りは辞書順のまま後ろに付ける。
 * - スコア = 対数尤度 + beta × log(1 / (辞書内順位 + 1)) + (ユーザー辞書にあれば userDictBonus)
 */
struct RerankPolicy: Equatable {
    var beta: Double = 0.5
    var maxCandidates: Int = 20
    /// ユーザー辞書にある (= 選んだことのある) 候補のうち、先頭に固定しないものに足す点。文脈の差がこれより大きければ順位が入れ替わる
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
     *   - protectedCount: 先頭から何個を並べ替えずに固定するか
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
 * 前回選んだ候補 (ユーザー辞書の先頭の候補) は、標準の SKK と同じく文脈によらずいつも先頭に置く。
 * 先頭に固定する候補は ``protectedCount(_:hasContext:inUserDict:)`` で決める。
 */
struct CandidateRanker {
    var scorer: (any CandidateScorer)?
    var policy = RerankPolicy()
    /// 採点に使う左文脈の文字数
    var contextLength: Int = 40
    /// 採点に使える時間。超えたら辞書順のまま表示する
    var timeBudget: TimeInterval = 0.05
    /// 動的補完の採点に使える時間。入力を止めずに裏で計算するので変換より長め
    var completionTimeBudget: TimeInterval = 0.1

    /**
     * 変換と動的補完で並べ替えずに先頭に置く候補の数。候補はユーザー辞書の候補が先に、最後に選んだものから順に並んでいること。
     *
     * - 左文脈があるとき: 先頭がユーザー辞書の候補ならその 1 個。ユーザー辞書は最後に選んだ候補が先頭に来るので、
     *   前回選んだ候補が文脈によらずいつも先頭に出る (標準の SKK と同じく、スペース 1 回で前回と同じ語になる)。
     *   2 番目以降のユーザー辞書の候補は ``RerankPolicy/userDictBonus`` を足してほかの候補と一緒に並べ替える。
     * - 左文脈がないとき: 先頭に並ぶユーザー辞書の候補すべて。言語モデルに判断材料がないので、学習済みの順序のまま置く。
     */
    static func protectedCount<T>(_ candidates: [T], hasContext: Bool, inUserDict: (T) -> Bool) -> Int {
        if hasContext {
            return candidates.first.map(inUserDict) == true ? 1 : 0
        }
        return candidates.prefix(while: inUserDict).count
    }

    /**
     * - Parameters:
     *   - candidates: 辞書順の候補 (ユーザー辞書の候補が先)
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
        let protectedCount = Self.protectedCount(candidates, hasContext: !contextText.isEmpty) { userDictWords.contains($0.word) }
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

    /// 動的補完の候補をユーザー辞書にあるか調べるためのキー
    static func completionKey(_ candidate: Candidate) -> String? {
        candidate.original.map { $0.midashi + "\t" + candidate.word }
    }

    /**
     * 動的補完の候補 (読みの途中で出す、読みの前方一致の候補) を並べ替える。
     *
     * 候補ごとに読みが違うので、読みと表記の組のもっともらしさ (``CandidateScorer/scoreCompletions(context:entries:deadline:)``) で並べる。
     * 辞書から来た候補は読みの五十音順に並んでいて順位に意味がないので、辞書順の事前スコアは使わない。
     *
     * - 先頭に固定する候補は変換と同じく ``protectedCount(_:hasContext:inUserDict:)`` で決める。ユーザー辞書の候補は
     *   最後に選んだものから順に並んでいるので、左文脈があるときは今の読みで始まる語のうち最後に選んだ語がいつも先頭に出る
     *   (macSKK の補完と同じ)。左文脈がないときは、先頭に並ぶユーザー辞書の候補を学習済みの順序のまま固定する。
     * - 採点するのは最大 ``RerankPolicy/maxCandidates`` 個。ユーザー辞書の候補を優先し、残りは読みの短い順に選ぶ。
     *   ユーザー辞書の候補には ``RerankPolicy/userDictBonus`` を足す。
     * - 採点しなかった候補は元の順序のまま後ろに付ける。
     *
     * - Parameters:
     *   - candidates: 補完候補。``Candidate/original`` に読み (見出し語) が入っていること
     *   - userDictKeys: ユーザー辞書にある候補の ``completionKey(_:)``
     *   - context: 左文脈
     */
    func rerankCompletions(_ candidates: [Candidate], userDictKeys: Set<String>, context: ContextBuffer) -> [Candidate] {
        guard let scorer, candidates.count >= 2 else {
            return candidates
        }
        func inUserDict(_ candidate: Candidate) -> Bool {
            Self.completionKey(candidate).map { userDictKeys.contains($0) } ?? false
        }
        let contextText = context.suffix(contextLength)
        let protectedCount = Self.protectedCount(candidates, hasContext: !contextText.isEmpty, inUserDict: inUserDict)
        // 数値変換の見出し語 ("だい#" など) は読みとして使えないので採点しない
        let rest = candidates.indices.dropFirst(protectedCount).filter {
            guard let original = candidates[$0].original else { return false }
            return !original.midashi.contains("#")
        }
        let userDictIndices = rest.filter { inUserDict(candidates[$0]) }
        // 読みの短い順。同じ長さなら元の順を保つ (sort は安定でないので順位も比べる)
        let others: [(index: Int, order: Int, length: Int)] = rest.filter { !inUserDict(candidates[$0]) }
            .enumerated()
            .map { (order, index) in (index: index, order: order, length: candidates[index].original?.midashi.count ?? 0) }
        let otherIndices = others
            .sorted { lhs, rhs in lhs.length != rhs.length ? lhs.length < rhs.length : lhs.order < rhs.order }
            .map(\.index)
        let pool = Array((userDictIndices + otherIndices).prefix(max(policy.maxCandidates, 0)))
        guard pool.count >= 2 else {
            return candidates
        }
        let entries = pool.map { (yomi: candidates[$0].original!.midashi, word: candidates[$0].word) }
        guard let scores = scorer.scoreCompletions(context: contextText,
                                                   entries: entries,
                                                   deadline: Date(timeIntervalSinceNow: completionTimeBudget)),
              scores.count == pool.count else {
            return candidates
        }
        var scored: [(index: Int, order: Int, score: Double)] = []
        for (order, index) in pool.enumerated() {
            let bonus = inUserDict(candidates[index]) ? policy.userDictBonus : 0
            scored.append((index: index, order: order, score: scores[order] + bonus))
        }
        // 同点のときは採点対象を選んだ順を保つ
        scored.sort { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.order < rhs.order }
        let sortedPool = scored.map(\.index)
        let used = Set(pool)
        let remaining = candidates.indices.dropFirst(protectedCount).filter { !used.contains($0) }
        return Array(candidates.prefix(protectedCount)) + (sortedPool + remaining).map { candidates[$0] }
    }
}
