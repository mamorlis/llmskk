// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * あとから変換。英数モードで打ったローマ字を、あとから C-j (かなモードへの切り替えキー) で漢字かな交じりに変換する。
 *
 * Emacs の Sekka や Sumibi のように、日本語モードに切り替えずにローマ字で打っておき、カーソルの直前のローマ字をまとめて変換する。
 * 入力先の文字はキャレットの直前を読み (`attributedSubstring(from:)`)、範囲を指定した `insertText` で置き換える
 * (確定アンドゥと同じく、範囲の指定を扱えないアプリでは使えない)。
 *
 * ここには入力先に依らない部分 (どこまでを変換するか、ローマ字をかなにする) を置く。
 */
enum RetroConversion {
    /// キャレットの手前を何文字 (UTF-16) まで読むか
    static let lookBehindLength = 200
    /// zenz で文を変換するのに使える時間。押してから待つのは一度だけ
    static let timeBudget: TimeInterval = 1.5
    /// もう一度 C-j を押したときに言語モデルで作る候補の数 (eval の上位 4 つ)
    static let candidateCount = 4
    /// 範囲を区切る文字。この文字の後ろだけを変換し、変換したらこの文字は消す (Sekka・Sumibi と同じ)
    static let guardCharacter: Character = "/"

    /// 変換する範囲
    struct Target: Equatable {
        /// 置き換える範囲の長さ (UTF-16)。範囲はキャレットの直前で終わる。区切りの "/" を含む
        let length: Int
        /// 変換するローマ字。語の間の空白を含み、区切りの "/" は含まない
        let romaji: String
        /// 変換する範囲の手前の文字列 (左文脈に使う)。区切りの "/" は含まない
        let context: String
        /// 語ごとのローマ字 (空白で区切ったもの)
        var words: [String] {
            romaji.split(separator: " ").map(String.init)
        }
    }

    /**
     * キャレットの手前の文字列から、変換する範囲を探す。
     *
     * キャレットの直前から、ローマ字に使う文字 (英字、長音の "-"、句読点の "," ".") と語の間の空白をさかのぼり、
     * 改行や日本語、記号、数字、区切りの "/" の手前で止める。そのうえで後ろの語から順に、ローマ字かな変換ルールで
     * かなにできる語だけを含める ("Thanks for your help! tasukarimasita" なら最後の語だけ)。
     * キャレットの直前が空白や記号のとき、変換できる語がないときは nil (C-j はこれまでどおりかなモードへの切り替えになる)。
     *
     * - Parameters:
     *   - text: キャレットの手前の文字列
     *   - kanaRule: ローマ字かな変換ルール
     *   - punctuation: 句読点の設定
     */
    static func target(before text: String, kanaRule: Romaji, punctuation: Punctuation) -> Target? {
        let characters = Array(text)
        var start = characters.count
        while start > 0, isRunCharacter(characters[start - 1]) {
            start -= 1
        }
        guard start < characters.count, let last = characters.last, last.isASCIILetter || last == "-" || last == "," || last == "." else {
            return nil
        }
        // 語に分けて、後ろから変換できる語だけを取る
        var words: [(start: Int, word: String)] = []
        var index = characters.count
        while index > start {
            var wordStart = index
            while wordStart > start, characters[wordStart - 1] != " " {
                wordStart -= 1
            }
            let word = String(characters[wordStart..<index])
            if !word.isEmpty {
                guard kana(of: word, kanaRule: kanaRule, punctuation: punctuation) != nil else { break }
                words.append((wordStart, word))
            }
            index = wordStart
            while index > start, characters[index - 1] == " " {
                index -= 1
            }
        }
        guard let first = words.last else { return nil }
        let romaji = words.reversed().map(\.word).joined(separator: " ")
        var rangeStart = first.start
        // 区切りの "/" の直後までさかのぼったときは "/" も消す ("method/wo" は "methodを")
        if rangeStart == start, rangeStart > 0, characters[rangeStart - 1] == guardCharacter {
            rangeStart -= 1
        }
        let replaced = String(characters[rangeStart...])
        return Target(length: (replaced as NSString).length,
                      romaji: romaji,
                      context: String(characters[..<rangeStart]))
    }

    /// 変換する範囲に含めてよい文字
    private static func isRunCharacter(_ character: Character) -> Bool {
        character.isASCIILetter || character == "-" || character == "," || character == "." || character == " "
    }

    /// SKK と同じ大文字の規則で書いた 1 語 (Sekka と同じ)
    struct SKKWord: Equatable {
        /// 読みのうち送り仮名の前 (ひらがな)
        let stem: String
        /// 送り仮名。送りなしは nil
        let okuri: [Romaji.Moji]?
        /// 辞書の見出し。送りありは送り仮名の子音を付ける ("かんj")
        var midashi: String {
            stem + (okuri?.first?.firstRomaji ?? "")
        }
        /// 送り仮名 (ひらがな)。送りなしは nil
        var okuriKana: String? {
            okuri.map { $0.map(\.kana).joined() }
        }
    }

    /**
     * 大文字を含む 1 語を、SKK と同じ大文字の規則で読む (Sekka と同じ)。
     *
     * 先頭だけが大文字なら送りなし ("Kanji" は かんじ)、2 文字目以降の大文字は送り仮名の始まり ("kanJi"、"KanJi" は かん*じ)。
     * 大文字がない語、2 文字目以降に大文字が 2 つ以上ある語、句読点を含む語は nil (文として変換する)。
     */
    static func skkWord(_ word: String, kanaRule: Romaji, punctuation: Punctuation) -> SKKWord? {
        let characters = Array(word)
        guard !characters.isEmpty, !characters.contains(where: { $0 == " " || $0 == "," || $0 == "." }),
              characters.contains(where: \.isUppercase) else {
            return nil
        }
        let inner = characters.indices.filter { $0 > 0 && characters[$0].isUppercase }
        switch inner.count {
        case 0:
            guard let stem = kana(of: word, kanaRule: kanaRule, punctuation: punctuation) else { return nil }
            return SKKWord(stem: stem, okuri: nil)
        case 1:
            let start = inner[0]
            guard let stem = kana(of: String(characters[..<start]), kanaRule: kanaRule, punctuation: punctuation),
                  let okuri = mojis(of: String(characters[start...]), kanaRule: kanaRule, punctuation: punctuation),
                  !okuri.isEmpty else {
                return nil
            }
            return SKKWord(stem: stem, okuri: okuri)
        default:
            return nil
        }
    }

    /**
     * ローマ字をかなにする (ひらがな)。ローマ字かな変換ルールで変換できない並びがあるとき、子音が余ったときは nil。
     *
     * ▽で打ったときと違い、ルールにない並びの打鍵を黙って捨てない。英単語を変換してしまわないため。
     * 大文字は小文字にしてから変換する。最後の "n" は「ん」にする。
     */
    static func kana(of romaji: String, kanaRule: Romaji, punctuation: Punctuation) -> String? {
        mojis(of: romaji, kanaRule: kanaRule, punctuation: punctuation).map { $0.map(\.kana).joined() }
    }

    /// ローマ字をかなの並びにする (``kana(of:kanaRule:punctuation:)`` の、かなごとの変換結果を返す版)
    static func mojis(of romaji: String, kanaRule: Romaji, punctuation: Punctuation) -> [Romaji.Moji]? {
        var result: [Romaji.Moji] = []
        var pending = ""
        func flush() -> Bool {
            if pending.isEmpty { return true }
            guard let moji = kanaRule.table[pending], moji.remain == nil else { return false }
            result.append(moji)
            pending = ""
            return true
        }
        for character in romaji.lowercased() {
            if character == " " {
                guard flush() else { return nil }
                continue
            }
            if character == "," || character == "." {
                // 句読点は前の "n" を確定してから、句読点の設定どおりに入れる ("n," は「ん、」)
                guard flush() else { return nil }
                let converted = kanaRule.convert(String(character), punctuation: punctuation)
                guard let moji = converted.kakutei, converted.input.isEmpty else { return nil }
                result.append(moji)
                continue
            }
            let input = pending + String(character)
            guard isRomajiStep(input, kanaRule: kanaRule) else { return nil }
            let converted = kanaRule.convert(input, punctuation: punctuation)
            if let moji = converted.kakutei {
                result.append(moji)
            }
            pending = converted.input
        }
        guard flush(), !result.isEmpty else { return nil }
        return result
    }

    /// `kanaRule.convert(input)` が打鍵を捨てずに変換できるか
    private static func isRomajiStep(_ input: String, kanaRule: Romaji) -> Bool {
        if kanaRule.undecidedInputs.contains(input) || kanaRule.table[input] != nil {
            return true
        }
        // "nk" のように、前の 1 文字がかなになって残りが次の打ち始めになる
        if input.count == 2, let first = input.first, kanaRule.table[String(first)] != nil {
            let rest = String(input.dropFirst())
            return kanaRule.undecidedInputs.contains(rest) || kanaRule.table[rest] != nil
        }
        return false
    }
}

private extension Character {
    var isASCIILetter: Bool {
        isASCII && isLetter
    }
}
