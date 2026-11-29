// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * 辞書にない語の案 (単語登録の案)。
 *
 * 辞書に候補がない読みを変換したとき (または候補を最後まで見たとき) は、SKK のとおりすぐ単語登録に入る。
 * そのとき言語モデルが作った案 (``CandidateScorer/suggest(context:yomi:excluded:count:deadline:)``) から
 * 1 つだけを、単語登録の欄に薄く出す。Tab で登録欄に入れ、Enter で登録する (ふつうの単語登録と同じくユーザー辞書に入る)。
 * 変換候補の一覧には混ぜない。辞書にない語はすぐ単語登録して、次からは最初に出す、という SKK の流れを変えないため。
 *
 * 案の作り方は eval/ の `evaluate_suggest` で試せる。
 */
enum UnknownWordSuggestion {
    /**
     * 言語モデルに作らせる案の数。いちばん上だけを使う。
     * 使えない案 (見せた候補、読みのひらがなそのまま、送りありで送り仮名で終わらないもの) は採点サービスが数えないので 1 つでよく、
     * 1 つなら上位に届かない枝をすぐ切れるので速い
     */
    static let candidateCount = 1
    /// 案の生成に使える時間。単語登録の欄はすぐ出し、案は届いたら付け足す
    static let timeBudget: TimeInterval = 0.5

    /// 案を作る読み
    struct Reading: Equatable, Sendable {
        /// 読み (ひらがな、送り仮名を含まない)
        let stem: String
        /// 送り仮名 (ひらがな)。送りなしは nil
        let okuri: String?

        /// 言語モデルに渡す読み (送り仮名を含む)
        var kana: String { stem + (okuri ?? "") }
    }

    /**
     * 単語登録の読みから、案を作る読みを取り出す。
     *
     * ひらがなの読み (送りありは "かんがe" のように末尾に送り仮名の 1 文字目の子音が付く) のときだけ作る。
     * abbrev、数値変換 ("だい5")、接頭辞・接尾辞 (">") の読みでは作らない。
     */
    static func reading(of registerState: RegisterState) -> Reading? {
        guard registerState.prev.mode != .direct,
              !registerState.prev.composing.text.contains(where: { $0.contains(">") }) else {
            return nil
        }
        var stem = Substring(registerState.yomi)
        let okuri = registerState.okuri
        if okuri != nil {
            while let last = stem.last, last.isASCII, last.isLetter {
                stem.removeLast()
            }
        }
        guard !stem.isEmpty, stem.allSatisfy(isHiraganaReading),
              okuri.map({ !$0.isEmpty && $0.allSatisfy(isHiraganaReading) }) ?? true else {
            return nil
        }
        return Reading(stem: String(stem), okuri: okuri)
    }

    private static func isHiraganaReading(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }
    }

    /**
     * 言語モデルが作った案 (もっともらしい順) から、単語登録の欄に出す 1 つを選ぶ。
     *
     * いちばん上の案を使う。送りありは送り仮名を除いた部分を返す。
     * 送り仮名で終わらないもの、読みのひらがなそのままのもの、見せた辞書の候補は除く (採点サービスでも除いているが念のため)。
     *
     * 漢字の部分の読みを辞書の見出しで確かめてから選ぶやり方も eval/ で試したが、熟字訓や名のりなど
     * 辞書で分けて引けない読みの正解まで捨ててしまい、正解率が大きく下がったので使っていない。
     *
     * - Parameters:
     *   - suggestions: 言語モデルが作った案。送りありは送り仮名を含む
     *   - reading: 読み
     *   - excluded: 見せた辞書の候補 (送り仮名を含まない)
     */
    static func pick(_ suggestions: [String], reading: Reading, excluded: Set<String> = []) -> String? {
        for text in suggestions {
            var word = text
            if let okuri = reading.okuri {
                guard text.hasSuffix(okuri), text.count > okuri.count else { continue }
                word = String(text.dropLast(okuri.count))
            }
            guard word != reading.stem, !excluded.contains(word) else { continue }
            return word
        }
        return nil
    }
}
