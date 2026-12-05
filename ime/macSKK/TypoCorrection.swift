// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * 変換で打ち間違いを直す。
 *
 * スペースで変換して候補がないとき、または候補を最後まで見たとき (どちらも単語登録に入るところ) に、
 * ▽で打った打鍵を 1 か所直した読み (``FuzzyCompletion/correctedYomis(keys:typedYomi:kanaRule:minimumLength:)``) のうち
 * 辞書の見出しになるものを探し、その候補を言語モデルで採点していちばんもっともらしいものを 1 つだけ出す。
 * もう一度スペースを押せば、これまでどおり打った読みで単語登録に入る。確定すると直した読みでユーザー辞書に入り、
 * 打ち間違えた読みは覚えない。
 *
 * 採点は読みと表記の組の対数尤度 log P(読み, 表記 | 左文脈) (``CandidateScorer/scoreCompletions(context:entries:deadline:)``)。
 * 打ち間違えた読みは文脈に合わないので、正しい読みの組のほうが高くなる。打った読みをそのままカタカナ・ひらがなにしたもの
 * (``baselineWords(typedYomi:)``) と、言語モデルで変換したもの (ライブ変換と同じ) も一緒に採点し、直した候補がそれより低ければ出さない。
 * 辞書にないカタカナ語や複合語を正しく打ったときに、似た読みの語を出さないため。
 *
 * 送りありは送り仮名の前の打鍵だけを直す。見出しは直した読みに送り仮名の子音を付けたもの ("かんがえt")。
 *
 * 直る割合と、辞書にない語を正しく打ったのに出てしまう割合は eval/ の `evaluate_typo` で測れる。
 */
enum TypoCorrection {
    /// 送りなしで、これより少ない打鍵では直さない。短い読みは 1 打違いの見出しが多すぎる
    static let minimumKeyCount = 4
    /// 送りなしで、直した読みがこれより短ければ使わない
    static let minimumYomiLength = 3
    /// 送りありで、送り仮名の前の打鍵がこれより少なければ直さない。送りありの見出しは送り仮名の子音まで一致する必要があるので、送りなしより短くてよい
    static let okuriMinimumKeyCount = 2
    /// 送りありで、直した読み (送り仮名の前) がこれより短ければ使わない
    static let okuriMinimumYomiLength = 1
    /// 直した読み 1 つから採点する候補の数
    static let candidatesPerYomi = 3
    /// 採点する候補の数の上限。打った読みのままのもの (``baselineWords(typedYomi:)`` と変換したもの) を足しても、
    /// 採点サービスが一度に採点できる数 (``RerankPolicy/maxCandidates``) に収まるようにする
    static let maxEntries = 17
    /// 直した候補は、打った読みのままのもの (``baselineWords(typedYomi:)`` と変換したもの) より対数尤度がこれだけ高いときだけ出す。
    /// 辞書にない語を正しく打ったときに出してしまうのを減らす (eval では、候補がないときに直せる割合は変わらず、出してしまう割合が 5.2% から 3.5% になった)
    static let baselineMargin = 1.0
    /// 打った読みの変換と、候補の採点のそれぞれに使える時間。単語登録に入る前に一度だけ待つ
    static let timeBudget: TimeInterval = 0.2
    /// 出す候補の注釈の見出し。注釈の本文は直した読み
    static let annotationTitle = String(localized: "Corrected Reading", comment: "変換で打ち間違いを直した候補の注釈の見出し")

    /// 直した読みの辞書の候補
    struct Entry: Equatable {
        /// 直した読み (送り仮名の前まで、ひらがな)
        let yomi: String
        /// 辞書の候補 (送り仮名を含まない)
        let candidate: Candidate
        /// 直した読みの候補の中での順位 (0 から)
        let rank: Int
    }

    /**
     * 打鍵を 1 か所直した読みのうち、辞書の見出しになるものの候補を集める。
     *
     * 読みごとに先頭 ``candidatesPerYomi`` 個まで、全体で ``maxEntries`` 個まで。多すぎるときは順位の高いものを残す
     * (同じ順位なら読みの順)。数値変換の候補は使わない。
     *
     * - Parameters:
     *   - keys: ▽で打った打鍵 (送り仮名の前まで)
     *   - typedYomi: 打った読み (送り仮名の前まで)
     *   - okuriConsonant: 送りありのとき、見出しの末尾の送り仮名の子音 ("かんがえt" の "t")。送りなしは nil
     *   - excluded: 出さない表記 (見せた候補)
     *   - kanaRule: ローマ字かな変換ルール
     *   - refer: 見出しから辞書の候補を返す
     */
    static func entries(keys: String,
                        typedYomi: String,
                        okuriConsonant: String?,
                        excluded: Set<String>,
                        kanaRule: Romaji,
                        refer: (String) -> [Candidate]) -> [Entry] {
        let isOkuri = okuriConsonant != nil
        guard keys.count >= (isOkuri ? okuriMinimumKeyCount : minimumKeyCount) else {
            return []
        }
        let yomis = FuzzyCompletion.correctedYomis(keys: keys,
                                                   typedYomi: typedYomi,
                                                   kanaRule: kanaRule,
                                                   minimumLength: isOkuri ? okuriMinimumYomiLength : minimumYomiLength)
        var entries: [Entry] = []
        for yomi in yomis.sorted() {
            let candidates = refer(yomi + (okuriConsonant ?? "")).filter { $0.original == nil && !excluded.contains($0.word) }
            entries += candidates.prefix(candidatesPerYomi).enumerated().map { Entry(yomi: yomi, candidate: $1, rank: $0) }
        }
        let ordered = entries.enumerated().sorted { lhs, rhs in
            lhs.element.rank != rhs.element.rank ? lhs.element.rank < rhs.element.rank : lhs.offset < rhs.offset
        }
        return ordered.prefix(maxEntries).map(\.element)
    }

    /// 打った読みが打ち間違いでないときの表記の代わり (カタカナとひらがな)。直した候補と一緒に採点する
    static func baselineWords(typedYomi: String) -> [String] {
        [typedYomi.toKatakana(), typedYomi]
    }

    /**
     * 採点した対数尤度から出す候補を選ぶ。
     *
     * 対数尤度に辞書内の順位の事前スコア (``RerankPolicy/dictPrior(rank:)`` の beta 倍) を足したものがいちばん大きい候補を選ぶ。
     * それが打った読みのままのもの (``baselineWords(typedYomi:)`` と変換したもの) の対数尤度より margin 以上大きいときだけ出す。
     *
     * - Parameters:
     *   - entries: 直した候補
     *   - scores: entries に続けて、打った読みのままのものの対数尤度を並べたもの
     *   - baselineCount: 打った読みのままのものの数
     *   - beta: 辞書内の順位の事前スコアの重み
     *   - margin: 打った読みのままのものより、どれだけ高ければ出すか
     * - Returns: 出す候補の entries での位置。打った読みのままのほうがもっともらしいとき、採点できなかったときは nil
     */
    static func pick(_ entries: [Entry], scores: [Double]?, baselineCount: Int, beta: Double, margin: Double = baselineMargin) -> Int? {
        guard let scores, !entries.isEmpty, scores.count == entries.count + baselineCount else {
            return nil
        }
        var best = 0
        var bestScore = -Double.infinity
        for (index, entry) in entries.enumerated() {
            let score = scores[index] + beta * RerankPolicy.dictPrior(rank: entry.rank)
            if score > bestScore {
                best = index
                bestScore = score
            }
        }
        let baseline = scores[entries.count...].max() ?? -.infinity
        return bestScore > baseline + margin ? best : nil
    }

    /**
     * 出す候補。確定したときに直した読みでユーザー辞書に入るよう見出しを持たせ、注釈の先頭に直した読みを付ける。
     *
     * - Parameters:
     *   - entry: 選んだ候補
     *   - okuriConsonant: 送りありのとき、見出しの末尾の送り仮名の子音。送りなしは nil
     *   - okuri: 送りありのとき、送り仮名。注釈に付ける
     */
    static func candidate(for entry: Entry, okuriConsonant: String?, okuri: String?) -> Candidate {
        let word = entry.candidate.word
        return Candidate(word,
                         annotations: [Annotation(dictId: annotationTitle, text: entry.yomi + (okuri ?? ""))] + entry.candidate.annotations,
                         original: Candidate.Original(midashi: entry.yomi + (okuriConsonant ?? ""), word: word),
                         saveToUserDict: entry.candidate.saveToUserDict)
    }

    /// 変換で打ち間違いを直した候補か
    static func isCorrection(_ candidate: Candidate) -> Bool {
        candidate.annotations.contains { $0.dictId == annotationTitle }
    }
}
