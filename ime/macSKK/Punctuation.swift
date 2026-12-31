// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * カンマとピリオドを入力したときに入力される句読点の設定．
 * ローマ字かな変換ルールを上書きすることが可能。
 * llmskk では "?" と "!" を全角で入力するか (``fullWidthMarks``) と、"(" と ")" を全角で入力するか (``fullWidthParentheses``) も持つ。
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
     * "(" と ")" を全角の "（" "）" で入力するか (llmskk)。false ならローマ字かな変換ルールに従う (デフォルトのルールでは半角のまま)。
     *
     * ``fullWidthMarks`` と同じく別のキー (``UserDefaultsKeys/fullWidthParentheses``) に保存するので、``rawValue`` には含めない。
     */
    let fullWidthParentheses: Bool

    static let `default`: Self = .init(comma: .default, period: .default)

    init(comma: Punctuation.Comma, period: Punctuation.Period, fullWidthMarks: Bool = false, fullWidthParentheses: Bool = false) {
        self.comma = comma
        self.period = period
        self.fullWidthMarks = fullWidthMarks
        self.fullWidthParentheses = fullWidthParentheses
    }

    init?(rawValue: Int) {
        guard let comma = Comma(rawValue: rawValue), let period = Period(rawValue: rawValue) else {
            return nil
        }
        self.comma = comma
        self.period = period
        self.fullWidthMarks = false
        self.fullWidthParentheses = false
    }

    var rawValue: Int {
        comma.rawValue | period.rawValue
    }

    /// "?" と "!" を全角で入力するかだけを変えたもの
    func with(fullWidthMarks: Bool) -> Self {
        Self(comma: comma, period: period, fullWidthMarks: fullWidthMarks, fullWidthParentheses: fullWidthParentheses)
    }

    /// "(" と ")" を全角で入力するかだけを変えたもの
    func with(fullWidthParentheses: Bool) -> Self {
        Self(comma: comma, period: period, fullWidthMarks: fullWidthMarks, fullWidthParentheses: fullWidthParentheses)
    }

    /// 打った記号を設定に従って全角にしたもの。全角にする記号でないときや設定がオフのときは nil
    func fullWidth(_ input: String) -> String? {
        switch input {
        case "?" where fullWidthMarks: "？"
        case "!" where fullWidthMarks: "！"
        case "(" where fullWidthParentheses: "（"
        case ")" where fullWidthParentheses: "）"
        default: nil
        }
    }
}
