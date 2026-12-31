// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * カンマとピリオドを入力したときに入力される句読点の設定．
 * ローマ字かな変換ルールを上書きすることが可能。
 * llmskk では "?" と "!" を全角で入力するか (``fullWidthMarks``) と、記号と数字を全角で入力するか (``fullWidthSymbols``) も持つ。
 */
struct Punctuation {
    enum Comma: Int, CaseIterable, Identifiable {
        typealias ID = Int
        var id: ID { rawValue }
        /// ローマ字かな変換ルールをそのまま適用する
        case `default` = 0
        /// "、" を入力する
        case ten = 1
        /// "，" (全角カンマ) を入力する
        case comma = 2

        init?(rawValue: Int) {
            switch rawValue & 3 {
            case 0:
                self = .default
            case 1:
                self = .ten
            case 2:
                self = .comma
            default:
                return nil
            }
        }

        var description: String {
            switch self {
            case .default:
                return String(localized: "Follow Romaji-Kana Rule")
            case .ten:
                return String(format: String(localized: "EnterKey"), "、")
            case .comma:
                return String(format: String(localized: "EnterKey"), "，")
            }
        }
    }

    enum Period: Int, CaseIterable, Identifiable {
        typealias ID = Int
        var id: ID { rawValue }
        /// ローマ字かな変換ルールをそのまま適用する
        case `default` = 0
        /// "。" を入力する
        case maru = 256
        /// "．" (全角ピリオド) を入力する
        case period = 512

        init?(rawValue: Int) {
            switch rawValue & 768 {
            case 0:
                self = .default
            case 256:
                self = .maru
            case 512:
                self = .period
            default:
                return nil
            }
        }

        var description: String {
            switch self {
            case .default:
                return String(localized: "Follow Romaji-Kana Rule")
            case .maru:
                return String(format: String(localized: "EnterKey"), "。")
            case .period:
                return String(format: String(localized: "EnterKey"), "．")
            }
        }
    }

    let comma: Comma
    let period: Period
    /**
     * "?" と "!" を全角の "？" "！" で入力するか (llmskk)。false ならローマ字かな変換ルールに従う (デフォルトのルールでは半角のまま)。
     *
     * 設定はカンマ・ピリオドとは別のキー (``UserDefaultsKeys/fullWidthQuestionExclamation``) に保存するので、``rawValue`` には含めない。
     */
    let fullWidthMarks: Bool
    /**
     * ローマ字かな変換ルールにない記号と数字を全角で入力するか (llmskk)。"?" と "!" も含む。false なら打ったまま半角で入力する。
     *
     * ``fullWidthMarks`` と同じく別のキー (``UserDefaultsKeys/fullWidthSymbols``) に保存するので、``rawValue`` には含めない。
     */
    let fullWidthSymbols: Bool

    static let `default`: Self = .init(comma: .default, period: .default)

    init(comma: Punctuation.Comma, period: Punctuation.Period, fullWidthMarks: Bool = false, fullWidthSymbols: Bool = false) {
        self.comma = comma
        self.period = period
        self.fullWidthMarks = fullWidthMarks
        self.fullWidthSymbols = fullWidthSymbols
    }

    init?(rawValue: Int) {
        guard let comma = Comma(rawValue: rawValue), let period = Period(rawValue: rawValue) else {
            return nil
        }
        self.comma = comma
        self.period = period
        self.fullWidthMarks = false
        self.fullWidthSymbols = false
    }

    var rawValue: Int {
        comma.rawValue | period.rawValue
    }

    /// "?" と "!" を全角で入力するかだけを変えたもの
    func with(fullWidthMarks: Bool) -> Self {
        Self(comma: comma, period: period, fullWidthMarks: fullWidthMarks, fullWidthSymbols: fullWidthSymbols)
    }

    /// 記号と数字を全角で入力するかだけを変えたもの
    func with(fullWidthSymbols: Bool) -> Self {
        Self(comma: comma, period: period, fullWidthMarks: fullWidthMarks, fullWidthSymbols: fullWidthSymbols)
    }

    /// ``fullWidthMarks`` が true のときに全角にする記号
    static let fullWidthMarkTable: [String: String] = ["?": "？", "!": "！"]

    /// 打った記号か数字を全角にしたもの。``fullWidthSymbols`` が false のときや、ASCII の記号か数字 (と円記号) の1文字でないときは nil
    func fullWidthSymbol(_ input: String) -> String? {
        guard fullWidthSymbols, input.unicodeScalars.count == 1, let scalar = input.unicodeScalars.first else { return nil }
        switch scalar {
        case "¥":
            return "￥"
        case "a"..."z", "A"..."Z":
            return nil
        case "!"..."~":
            // ASCII の図形文字は同じ並びで U+FF01 からにある
            return Unicode.Scalar(scalar.value + 0xFEE0).map { String($0) }
        default:
            return nil
        }
    }
}
