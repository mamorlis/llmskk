// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// MainActor以外 (``UserDict/Snapshot``) からも検索できるメモリ上の辞書。
///
/// 変更操作は持たない。変更可能な ``MemoryDict`` と読み込み専用の ``ReadonlyMemoryDict`` が準拠する。
protocol SearchableDict: Sendable {
    /// 読みに完全一致するエントリの変換候補を返す。見つからなければnilを返す。
    nonisolated func words(of yomi: String) -> [Word]?
    /// 辞書を引き変換候補順に返す。``DictProtocol/refer(_:option:)`` と同じ仕様。
    ///
    /// extension にデフォルト実装があり、``words(of:)`` を実装すれば通常は実装不要。
    nonisolated func refer(_ yomi: String, option: DictReferringOption?) -> [Word]
    /// 辞書を逆引きし、最初に見つかった読みを返す。
    nonisolated func reverseRefer(_ word: String) -> String?
    /// 現在入力中のprefixに続く入力候補を返す。``DictProtocol/findCompletions(prefix:)`` と同じ仕様。
    nonisolated func findCompletions(prefix: String) -> [String]
    /**
     * 送りなしの見出しのうち、先頭の minimumPrefixLength 文字以上 (見出し全体を含む) が prefixes のどれかと一致するものを、最大 limit 個返す。
     * 打ち間違いの補完 (``FuzzyCompletion``) でユーザー辞書を探すのに使う。数値変換用の見出しは返さない。
     *
     * extension に何も返さないデフォルト実装がある。ユーザー辞書になりうる辞書だけが実装する。
     */
    nonisolated func findCompletions(startingWithAnyOf prefixes: Set<String>, minimumPrefixLength: Int, limit: Int) -> [String]
    /// この辞書から返した変換候補をユーザー辞書に保存するかどうか
    var saveToUserDict: Bool { get }
    /// 辞書がもっているエントリ数
    var entryCount: Int { get }
    /// 読み込みに失敗した行数。コメント行、空行は除いた行数。
    var failedEntryCount: Int { get }
}

extension SearchableDict {
    nonisolated func findCompletions(startingWithAnyOf prefixes: Set<String>, minimumPrefixLength: Int, limit: Int) -> [String] {
        []
    }

    nonisolated func refer(_ yomi: String, option: DictReferringOption?) -> [Word] {
        if let option {
            switch option {
            case .prefix:
                return refer(yomi + ">", option: nil)
            case .suffix:
                return refer(">" + yomi, option: nil)
            case .okuri(let okuri):
                if let candidates = words(of: yomi) {
                    // 送り仮名が合致するもの → 送り仮名が設定されてないものの順に返す。
                    // 送り仮名ブロックありなしの違い以外同じ変換結果となる文字列を複数返す (呼び出し元で重複をフィルタする)
                    return candidates.filter({ $0.okuri == okuri }) + candidates.filter({ $0.okuri == nil })
                } else {
                    return []
                }
            }
        } else {
            return words(of: yomi) ?? []
        }
    }
}

/**
 * 見出しの先頭 (見出し全体を含む) が読みの集合のどれかと一致するかを調べる。
 * ``SearchableDict/findCompletions(startingWithAnyOf:minimumPrefixLength:limit:)`` でユーザー辞書の見出しを 1 つずつ調べるのに使う。
 * 読みの集合の 1 文字目と長さを先に調べておき、合わない見出しはすぐ捨てる。
 */
struct YomiPrefixMatcher {
    private let prefixes: Set<Substring>
    /// 調べる先頭の長さ (短い順)
    private let lengths: [Int]
    private let firstScalars: Set<Unicode.Scalar>

    /// - Parameters:
    ///   - prefixes: 見出しの先頭と比べる読み
    ///   - minimumPrefixLength: これより短い読みとは比べない
    init(prefixes: Set<String>, minimumPrefixLength: Int) {
        let usable = prefixes.filter { $0.count >= minimumPrefixLength }
        self.prefixes = Set(usable.map { Substring($0) })
        lengths = Set(usable.map(\.count)).sorted()
        firstScalars = Set(usable.compactMap { $0.unicodeScalars.first })
    }

    /// 比べる読みがないか
    var isEmpty: Bool { prefixes.isEmpty }

    /// 見出しの先頭のどこかが読みの集合のどれかと一致するか
    func matches(_ yomi: String) -> Bool {
        guard let first = yomi.unicodeScalars.first, firstScalars.contains(first) else { return false }
        var end = yomi.startIndex
        var offset = 0
        for length in lengths {
            guard let next = yomi.index(end, offsetBy: length - offset, limitedBy: yomi.endIndex) else { return false }
            if prefixes.contains(yomi[..<next]) {
                return true
            }
            end = next
            offset = length
        }
        return false
    }
}
