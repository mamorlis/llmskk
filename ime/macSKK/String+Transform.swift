// SPDX-FileCopyrightText: 2022 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

extension String {
    func toZenkaku() -> String {
        guard let converted = applyingTransform(.fullwidthToHalfwidth, reverse: true) else {
            fatalError("全角への変換に失敗: \"\(self)\"")
        }
        return converted
    }

    func toHankaku() -> String {
        guard let converted = applyingTransform(.fullwidthToHalfwidth, reverse: false) else {
            fatalError("半角への変換に失敗: \"\(self)\"")
        }
        return converted
    }

    /// 全角の数字だけを半角にする。かなや記号は変えない
    func toHankakuDigits() -> String {
        guard unicodeScalars.contains(where: { ("０"..."９").contains($0) }) else { return self }
        return String(String.UnicodeScalarView(unicodeScalars.map {
            ("０"..."９").contains($0) ? Unicode.Scalar($0.value - 0xFEE0)! : $0
        }))
    }

    /// 半角の数字だけを全角にする。かなや記号は変えない
    func toZenkakuDigits() -> String {
        String(String.UnicodeScalarView(unicodeScalars.map {
            ("0"..."9").contains($0) ? Unicode.Scalar($0.value + 0xFEE0)! : $0
        }))
    }

    func toKatakana() -> String {
        guard
            let converted = replacingOccurrences(of: "う゛", with: "ヴ").applyingTransform(
                .hiraganaToKatakana, reverse: false)
        else {
            fatalError("カタカナへの変換に失敗: \"\(self)\"")
        }
        return converted
    }

    /**
     * アルファベットだけで構成されているかを返す。
     *
     * どちらかに決めないといけないので空文字列はtrue
     */
    var isAlphabet: Bool { self.allSatisfy { $0.isAlphabet } }

    /**
     * ひらがなだけで構成されているかを返す。
     */
    var isHiragana: Bool { self.allSatisfy { $0.isHiragana } }

    /**
     * 自身が見出し語のとき、送り仮名ありの見出し語かどうかを返す。
     *
     * どちらかに決めないといけないので一文字もしくは空文字列はfalse
     */
    var isOkuriAri: Bool {
        if let first = first, let last = last, count > 1 {
            return last.isAlphabet && !first.isAlphabet
        }
        return false
    }
}
