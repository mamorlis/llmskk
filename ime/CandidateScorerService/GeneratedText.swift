// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * 言語モデルが生成した文字列を、画面に出す前に確かめる。
 *
 * モデルは文字として読めないものも生成することがある。zenz が学習で使う区切り文字は Unicode の私用領域にあり、
 * 対応する字がないので、そのまま表示すると四角や「〓」のような代わりの記号に見える。
 */
enum GeneratedText {
    /**
     * zenz の区切り文字 (U+EE00〜U+EE0F) が出てきたら、その手前までを返す。なければ nil。
     *
     * 区切り文字は変換結果の終わりに文末記号の代わりに出ることがあり、そのあとは変換結果の続きではない。
     * 区切り文字は 3 つのバイト単位のトークンに分かれるので、トークンではなく文字にしてから探す。
     */
    static func beforeTag(_ text: String) -> String? {
        let scalars = text.unicodeScalars
        guard let index = scalars.firstIndex(where: { (0xEE00...0xEE0F).contains($0.value) }) else { return nil }
        return String(scalars[..<index])
    }

    /**
     * 画面に出してよい文字だけでできているか。
     *
     * 私用領域の文字、制御文字、文字の割り当てがないもの、文字の途中のバイトを表す U+FFFD、埋め込みを表す U+FFFC、
     * 字がないことを表す「〓」(U+3013) があれば false。絵文字や記号は読めるので true。
     */
    static func isReadable(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0xFFFC, 0xFFFD, 0x3013:
                return false
            default:
                break
            }
            switch scalar.properties.generalCategory {
            case .privateUse, .control, .unassigned, .surrogate:
                return false
            default:
                return true
            }
        }
    }
}
