// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * 打ち間違いの補完。動的補完で、読みを打ち間違えたときにもユーザー辞書の語を出す。
 *
 * 打った読みで始まる見出しがどの辞書にもないとき (打ち間違いらしいとき) だけ、▽で打った打鍵を 1 か所直すと
 * ユーザー辞書の見出しの先頭 (または見出しそのもの) になる読みを探す (``UserDict/Snapshot/fuzzyCompletions(prefix:keys:kanaRule:limit:)``)。
 * 打った読みで始まる見出しがあれば、その読みは打ち間違いではないかもしれないので探さない。
 *
 * 直し方は次の 4 つ。打鍵を直してからローマ字かな変換ルールでかなにして比べるので、"si" と "shi" のような綴りの違いや、
 * AZIK などのルールでもそのまま使える。
 * - 隣のキーを打った: QWERTY 配列で隣り合うキーに置き換える
 * - 打ち漏らした: 1 打足す
 * - 余計に打った: 1 打消す
 * - 2 打の順番を逆に打った: 隣り合う 2 打を入れ替える
 *
 * かなから戻すのではなく打鍵そのものを直すのは、ローマ字にならない打鍵 ("kz" の k など) は変換で捨てられてかなに残らないため。
 * 打鍵は StateMachine が▽のあいだ覚えている (``StateMachine/currentComposingKeys``)。
 *
 * 直る割合と、正しく打ったのに出てしまう割合は eval/ の `evaluate_fuzzy` で測れる。
 */
enum FuzzyCompletion {
    /// これより少ない打鍵では探さない。短い読みは 1 打違いの見出しが多すぎる
    static let minimumKeyCount = 4
    /// 直した読みがこの文字数以上のときだけ、見出しの先頭と比べる
    static let minimumYomiLength = 3
    /// 出す見出しの数の上限
    static let maxResults = 5

    /// 動的補完の検索に渡す、打鍵とローマ字かな変換ルール
    struct Input: Sendable {
        /// ▽で打った打鍵 (小文字)。未確定のローマ字も含む
        let keys: String
        let kanaRule: Romaji
    }

    /// QWERTY 配列のキーの行。下の行ほど右に半キーずれている
    private static let keyboardRows: [[Character]] = [
        Array("qwertyuiop"),
        Array("asdfghjkl"),
        Array("zxcvbnm"),
    ]

    /// QWERTY 配列で隣り合うキー (同じ行の左右と、上下の行で接するキー)
    static let neighbors: [Character: [Character]] = {
        var result: [Character: [Character]] = [:]
        for (row, keys) in keyboardRows.enumerated() {
            for (column, key) in keys.enumerated() {
                // 下の行は右に半キーずれているので、上の行の column と column + 1、下の行の column - 1 と column が接する
                let positions = [(row, column - 1), (row, column + 1),
                                 (row - 1, column), (row - 1, column + 1),
                                 (row + 1, column - 1), (row + 1, column)]
                result[key] = positions.compactMap { (r, c) in
                    guard keyboardRows.indices.contains(r), keyboardRows[r].indices.contains(c) else { return nil }
                    return keyboardRows[r][c]
                }
            }
        }
        return result
    }()

    /// 打ち漏らしたキーや隣のキーとして考える文字。英小文字とハイフン (長音) のうち、ローマ字かな変換ルールの打ち始めになるもの
    /// (標準のルールでは q と l は入らない。▽では入力モードの切り替えに使うので、打とうとした打鍵ではない)
    static func typableKeys(kanaRule: Romaji) -> [Character] {
        Array("abcdefghijklmnopqrstuvwxyz-").filter { key in
            let input = String(key)
            return kanaRule.table[input] != nil || kanaRule.undecidedInputs.contains(input)
        }
    }

    /**
     * 打鍵を 1 か所直したものをすべて返す (元の打鍵は含まない)。
     */
    static func variants(of keys: String, typableKeys: [Character]) -> Set<String> {
        let keys = Array(keys)
        let typable = Set(typableKeys)
        var results = Set<String>()
        for index in keys.indices {
            // 余計に打った
            var deleted = keys
            deleted.remove(at: index)
            results.insert(String(deleted))
            // 隣のキーを打った
            for neighbor in neighbors[keys[index]] ?? [] where typable.contains(neighbor) {
                var replaced = keys
                replaced[index] = neighbor
                results.insert(String(replaced))
            }
            // 2 打の順番を逆に打った
            if index + 1 < keys.count && keys[index] != keys[index + 1] {
                var swapped = keys
                swapped.swapAt(index, index + 1)
                results.insert(String(swapped))
            }
        }
        // 打ち漏らした
        for index in 0...keys.count {
            for key in typableKeys {
                var inserted = keys
                inserted.insert(key, at: index)
                results.insert(String(inserted))
            }
        }
        results.remove(String(keys))
        return results
    }

    /**
     * 打鍵をローマ字かな変換ルールで▽に打ったときと同じようにかなにする。
     *
     * - Returns: かなになった部分と、残った未確定のローマ字
     */
    static func replay(_ keys: String, kanaRule: Romaji) -> (text: String, romaji: String) {
        var text = ""
        var romaji = ""
        for key in keys {
            let converted = kanaRule.convert(romaji + String(key), punctuation: .default)
            if let moji = converted.kakutei {
                text += moji.kana
            }
            romaji = converted.input
        }
        return (text, romaji)
    }

    /// 打鍵を▽に打ったときの読み。``ComposingState/yomi(for:kanaRule:)`` と同じく、未確定のローマ字は 1 文字のかなになるとき ("n") だけ含める
    static func yomi(of keys: String, kanaRule: Romaji) -> String {
        let (text, romaji) = replay(keys, kanaRule: kanaRule)
        if let moji = kanaRule.table[romaji] {
            return text + moji.kana
        }
        return text
    }

    /**
     * 打鍵を 1 か所直したときの読みのうち、minimumLength 文字以上で、打った読みと違うものを返す。
     */
    static func correctedYomis(keys: String, typedYomi: String, kanaRule: Romaji, minimumLength: Int = minimumYomiLength) -> Set<String> {
        var results = Set<String>()
        for variant in variants(of: keys, typableKeys: typableKeys(kanaRule: kanaRule)) {
            let yomi = yomi(of: variant, kanaRule: kanaRule)
            if yomi.count >= minimumLength && yomi != typedYomi {
                results.insert(yomi)
            }
        }
        return results
    }

    /**
     * かなをローマ字かな変換ルールの打鍵に戻す。覚えた打鍵が読みと合わないとき (カーソルを動かした、補完で読みを置き換えたなど) に使う。
     *
     * かなごとにいちばん短い打鍵を選ぶ ("し" は "si")。促音は次のかなの子音を重ね、「ん」は "nn" にする。
     *
     * - Returns: 戻せないかながあれば nil
     */
    static func keys(of kana: String, kanaRule: Romaji) -> String? {
        var shortest: [String: String] = [:]
        for (input, moji) in kanaRule.table where moji.remain == nil && !input.isEmpty && input.allSatisfy({ $0.isLowercaseASCIILetter || $0 == "-" }) {
            if let current = shortest[moji.kana], current.count < input.count || (current.count == input.count && current < input) {
                continue
            }
            shortest[moji.kana] = input
        }
        shortest["ん"] = "nn"
        let characters = Array(kana)
        var result = ""
        var index = 0
        while index < characters.count {
            if characters[index] == "っ", index + 1 < characters.count,
               let next = longestMatch(characters, from: index + 1, in: shortest),
               let consonant = next.keys.first, !"aiueon".contains(consonant) {
                result.append(consonant)
                index += 1
                continue
            }
            guard let match = longestMatch(characters, from: index, in: shortest) else {
                return nil
            }
            result += match.keys
            index += match.length
        }
        return result
    }

    private static func longestMatch(_ characters: [Character], from index: Int, in table: [String: String]) -> (keys: String, length: Int)? {
        for length in [2, 1] where index + length <= characters.count {
            if let keys = table[String(characters[index..<index + length])] {
                return (keys, length)
            }
        }
        return nil
    }
}

private extension Character {
    var isLowercaseASCIILetter: Bool {
        guard let ascii = asciiValue else { return false }
        return ascii >= 0x61 && ascii <= 0x7a
    }
}
