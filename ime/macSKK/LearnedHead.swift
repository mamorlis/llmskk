// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * ライブ変換で、読みの先頭に残す学習した語。
 *
 * 「せつ」で「節」を選んだことがあれば、「せつ」まで打ったところで「節」が見えている。違う語がほしければそこで変換するので、
 * 続きを打ったならその語は正しいとみなし、「せつは」でも言語モデルの「説は」ではなく「節は」と表示する。
 *
 * 入れ替えるのは、もっと長い見出しに一致したときだけ (「せつめい」なら「説明」)。見出しはユーザー辞書だけでなく有効な辞書すべてで探す
 * (学習していない長い語が「節めい」にならないように)。見出しがあるだけでは入れ替えず、言語モデルの変換結果が
 * その見出しの語になっているときに入れ替える (「せつに」に見出し「切に」があっても、変換結果が「説に」なら「節に」のまま)。
 */
struct LearnedHead: Equatable, Sendable {
    /// 学習した語の読み。先頭に数字があればそれも含む ("せつ"、"7せつ")。数字は半角
    let yomi: String
    /// 表示する語。先頭に数字があればそれも含む ("節"、"7節")
    let text: String
    /// 読みの先頭の数字 (半角)。なければ空
    let digits: String

    /// ユーザー辞書の先頭の語 (前回選んだ語) を引く。引数は見出し
    typealias LearnedWord = (String) -> String?
    /// 有効な辞書すべてを引く。引数は見出しと、送りありのときは送り仮名
    typealias Words = (String, String?) -> [String]

    /// 語の先頭に来ない字。学習した語のすぐあとにこれが続くなら、読みをそこで区切れない (「き」のあとの「ょう」)
    private static let nonInitials: Set<Character> = ["ー", "ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "っ", "ゃ", "ゅ", "ょ", "ゎ", "ん"]
    /// 名詞のすぐあとに付く助詞の 1 文字目
    private static let particles: Set<Character> = ["は", "が", "を", "に", "の", "も", "と", "へ", "で", "や"]

    /// 辞書を引くときの読み。数字は半角にし、「う゛」は 1 文字にする
    static func normalize(_ yomi: String) -> String {
        yomi.toHankakuDigits().replacing("う゛", with: "ゔ")
    }

    /**
     * 読みの先頭に一致する学習した語のうち、いちばん長いもの。
     *
     * 読みが数字で始まるときは、数字のあとの読みで探す。同じ長さなら数値変換の見出し ("#せつ") で選んだ語を先にする。
     *
     * - Parameter yomi: ``normalize(_:)`` した読み
     */
    static func find(yomi: String, learnedWord: LearnedWord) -> LearnedHead? {
        let digits = String(yomi.prefix { ("0"..."9").contains($0) })
        let body = Array(yomi.dropFirst(digits.count))
        for length in stride(from: body.count, to: 0, by: -1) {
            if length < body.count, nonInitials.contains(body[length]) {
                continue
            }
            let reading = String(body[..<length])
            if !digits.isEmpty, let word = learnedWord("#" + reading), let text = numberText(word, yomi: digits + reading) {
                return LearnedHead(yomi: digits + reading, text: text, digits: digits)
            }
            if let word = learnedWord(reading), !word.isEmpty {
                return LearnedHead(yomi: digits + reading, text: digits + word, digits: digits)
            }
        }
        return nil
    }

    /// 数値変換の候補 ("#0節") を、読み ("7せつ") の数字で表示する文字列にする
    private static func numberText(_ word: String, yomi: String) -> String? {
        guard let numberYomi = NumberYomi(yomi) else { return nil }
        return (try? NumberCandidate(yomi: word))?.toString(yomi: numberYomi)
    }

    /**
     * 読み全体を言語モデルで変換した結果を、学習した語を残さずにそのまま表示してよいか。
     *
     * 変換結果がもう学習した語で始まっているとき、変換結果の先頭がもっと長い見出しの語になっているとき、
     * カタカナ語か英字で始まっているとき (「こめんと」の「コメント」。辞書にないことが多い) に true。
     *
     * - Parameters:
     *   - converted: 読み全体の変換結果
     *   - yomi: ``normalize(_:)`` した読み全体
     */
    func accepts(_ converted: String, yomi: String, words: Words) -> Bool {
        if converted.hasPrefix(text) {
            return true
        }
        let reading = Array(yomi.dropFirst(digits.count))
        let length = self.yomi.count - digits.count
        let hankaku = converted.toHankakuDigits()
        if !digits.isEmpty {
            // "7じ" の「7時」のように、数字も含む見出しは数字を含まない見出しより長い
            for end in stride(from: reading.count, through: length, by: -1) {
                let key = String(reading[..<end])
                if words("#" + key, nil).contains(where: { word in
                    Self.numberText(word, yomi: digits + key).map { hankaku.hasPrefix($0.toHankakuDigits()) } ?? false
                }) {
                    return true
                }
            }
            guard hankaku.hasPrefix(digits) else { return false }
        }
        let body = String(hankaku.dropFirst(digits.count))
        return Self.startsWithLongerWord(body, reading: reading, length: length, words: words)
            || Self.startsWithOkuriWord(body, reading: reading, length: length, words: words)
            || Self.startsWithLoanword(body, reading: reading, length: length)
    }

    /**
     * 送りなしの見出しで、学習した語より長いものに一致するか。
     *
     * かなのままの変換結果は、見出しの読みと同じなら一致とみなす (「これ」)。ただし「ときに」(時に) のように助詞を付けただけの見出しは、
     * かなでは別の語とみなさない。1 文字の読みに「の」「と」「も」「や」が続くときは、「この」「こと」のような語のほうが多いので一致とみなす。
     * 数字に変換されたとき (「ごかい」の「5回」) は、どの見出しの語とも表記が違うので、長い見出しがあれば一致とみなす。
     */
    private static func startsWithLongerWord(_ body: String, reading: [Character], length: Int, words: Words) -> Bool {
        for end in stride(from: reading.count, to: length, by: -1) {
            let key = String(reading[..<end])
            let found = words(key, nil)
            if found.isEmpty {
                continue
            }
            if found.contains(where: { body.hasPrefix($0) }) {
                return true
            }
            let addsParticle = end == length + 1 && particles.contains(reading[length]) && !(length == 1 && "のともや".contains(reading[length]))
            if !addsParticle, body.hasPrefix(key) || body.first.map({ ("0"..."9").contains($0) }) ?? false {
                return true
            }
        }
        return false
    }

    /**
     * 送りありの見出しで、学習した語より長いものに一致するか。
     *
     * 送り仮名の 1 文字目までの長さが学習した語と同じときは、活用の続きが来たときだけ一致とみなす
     * (「まち」で「町」を学習していても、「まちます」は「待ちます」。「まちまで」は「町まで」のまま)。
     */
    private static func startsWithOkuriWord(_ body: String, reading: [Character], length: Int, words: Words) -> Bool {
        for end in stride(from: reading.count, through: max(length, 2), by: -1) {
            let okuri = reading[end - 1]
            guard let consonant = Romaji.firstRomajis[okuri] else { continue }
            let next = end < reading.count ? reading[end] : nil
            if end == length {
                guard let next, continuesInflection(next, after: end + 1 < reading.count ? reading[end + 1] : nil) else { continue }
            } else if end == length + 1, particles.contains(okuri) {
                // 「今日は」を「きょうh」の語とみなさない。「あがる」の「が」のように活用が続くときだけ送り仮名とみなす
                guard okuri != "は", okuri != "を", okuri != "の", okuri != "へ",
                      let next, "うっりるれらせ".contains(next) else { continue }
            }
            let found = words(String(reading[..<(end - 1)]) + String(consonant), String(okuri))
            if found.contains(where: { body.hasPrefix($0 + String(okuri)) }) {
                return true
            }
            if !found.isEmpty, !(end == length && next == "な"), body.hasPrefix(String(reading[..<end])) {
                return true
            }
        }
        return false
    }

    /// 連用形などのあとに続く活用や助動詞か (た、て、ます、ません、ました、ない、なかった、なければ)
    private static func continuesInflection(_ next: Character, after following: Character?) -> Bool {
        switch next {
        case "た", "て":
            return true
        case "ま":
            return following.map { "すせし".contains($0) } ?? false
        case "な":
            return following.map { "いかけ".contains($0) } ?? false
        default:
            return false
        }
    }

    /// 学習した語より長いカタカナ語か、英字で始まるか。学習した語に助詞を付けただけのもの (「かずは」の「カズハ」) は数えない
    private static func startsWithLoanword(_ body: String, reading: [Character], length: Int) -> Bool {
        if let first = body.first, first.isASCII, first.isLetter {
            return true
        }
        let katakana = body.prefix { character in
            character.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) || $0.value == 0x30FC }
        }.count
        return katakana > length && !(katakana == length + 1 && length < reading.count && particles.contains(reading[length]))
    }
}
