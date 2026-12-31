// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/**
 * かな入力 (JIS かな)。ローマ字を使わず、キーの刻印どおりのかなを打つ。
 *
 * ローマ字かな変換ルール (``Romaji``) は使わない。打った文字ではなくキーの位置 (キーコード) でかなを決めるので、
 * 「キー配列」の設定 (Dvorak など) にも左右されない。JIS キーボードの「ー」(¥) と「ろ」(_) も文字ではなくキーコードで見分ける。
 *
 * Shift は小書きのかなや「を」「、」「。」に使うので、SKK の「Shift を押しながら打つと ▽」は使わない。
 * かなと重なる操作のキー (q、l、/、; など) 、数字、記号は Option を押しながら打つ (``commandInput(for:)``、``symbol(for:)``)。
 *
 * 濁点と半濁点はかなのあとに打つ。前のかなに付けるところは ``StateMachine`` にある。
 */
enum KanaInput {
    enum Key: Equatable {
        /// かな1文字か、「、」「。」「「」「」」「・」「ー」
        case kana(String)
        /// 濁点か半濁点
        case soundMark(SoundMark)
        /// Option を押しながら打った数字か記号 (半角)
        case symbol(String)
    }

    enum SoundMark {
        /// 濁点
        case dakuten
        /// 半濁点
        case handakuten

        /// 前のかなに付けられないときに、そのまま入れる文字
        var text: String {
            switch self {
            case .dakuten: "゛"
            case .handakuten: "゜"
            }
        }

        /// 前のかなに付けた文字。付けられないときは nil。カタカナ (全角) にも付ける
        func applied(to kana: String) -> String? {
            switch self {
            case .dakuten: KanaInput.dakutenTable[kana]
            case .handakuten: KanaInput.handakutenTable[kana]
            }
        }
    }

    /// 濁点か半濁点が付くかなか
    static func takesSoundMark(_ kana: String) -> Bool {
        dakutenTable[kana] != nil || handakutenTable[kana] != nil
    }

    /**
     * 打ったキーのかな。かなのキーでないとき、Shift 以外の修飾キーを押しているときは nil。
     *
     * 「、」と「。」は句読点の設定 (``Punctuation``) に従う。テンキーの数字や記号はかなにしない。
     */
    static func key(for event: NSEvent, punctuation: Punctuation) -> Key? {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.control, .command, .option, .function]),
              let entry = layout[event.keyCode] else {
            return nil
        }
        let text = event.modifierFlags.contains(.shift) ? entry.shifted : entry.plain
        switch text {
        case "゛":
            return .soundMark(.dakuten)
        case "゜":
            return .soundMark(.handakuten)
        case "、" where punctuation.comma == .comma:
            return .kana("，")
        case "。" where punctuation.period == .period:
            return .kana("．")
        default:
            return .kana(text)
        }
    }

    /// Option を押しながら打ったかなのキーを、Option を押していないときの操作のキーとして読んだもの。それ以外は nil
    static func commandInput(for event: NSEvent) -> CurrentInput? {
        guard event.type == .keyDown, event.modifierFlags.contains(.option),
              event.modifierFlags.isDisjoint(with: [.control, .command, .function]), layout[event.keyCode] != nil else {
            return nil
        }
        let input = CurrentInput(event: event)
        return CurrentInput(key: input.key, modifierFlags: input.modifierFlags.subtracting(.option))
    }

    /**
     * Option を押しながら打った数字か記号。JIS キーボードの刻印どおりで、Shift も押すと上の段の記号になる (Option-Shift-8 なら "(")。
     * 数字と記号のキーでないときは nil
     *
     * 操作に割り当てているキー (Option-/ や Option-; など) は操作を優先するので、``Global/keyBindingAction(event:inputMode:inputMethod:)`` が
     * nil を返すときだけ使うこと。Option-¥ は macOS の日本語入力と同じくバックスラッシュにする。
     */
    static func symbol(for event: NSEvent) -> String? {
        guard event.type == .keyDown, event.modifierFlags.contains(.option),
              event.modifierFlags.isDisjoint(with: [.control, .command, .function]), let entry = symbols[event.keyCode] else {
            return nil
        }
        return event.modifierFlags.contains(.shift) ? entry.shifted : entry.plain
    }

    /// 数字か記号のローマ字かな変換の結果。全角にするかは句読点の設定 (``Punctuation``) に従う。半角カナのときは半角にする
    static func symbolMoji(_ symbol: String, punctuation: Punctuation) -> Romaji.Moji {
        let mark = punctuation.fullWidthMarks ? Punctuation.fullWidthMarkTable[symbol] : nil
        guard let kana = mark ?? punctuation.fullWidthSymbol(symbol) else {
            return Romaji.Moji(firstRomaji: "", kana: symbol)
        }
        return Romaji.Moji(firstRomaji: "", kana: kana, hankaku: mark == nil ? symbol : nil)
    }

    /// かな1文字のローマ字かな変換の結果。送り仮名にしたときの見出し語の子音 (firstRomaji) は ``Romaji/firstRomajis`` で決める
    static func moji(_ kana: String) -> Romaji.Moji {
        let first = kana.first.flatMap { Romaji.firstRomajis[$0] }.map { String($0) } ?? ""
        // 半角カナは全角カタカナから変換する (Romaji.Moji.string)
        return Romaji.Moji(firstRomaji: first, kana: kana)
    }

    /**
     * 送り仮名。「っ」で始まるときは、ローマ字で "tta" と打ったときと同じく、見出し語の子音を次のかなの子音にする
     * (「っぽ」なら "p")。
     */
    static func okuri(_ kanas: [String]) -> [Romaji.Moji] {
        let mojis = kanas.map { moji($0) }
        guard let first = mojis.first, first.kana == "っ", let next = mojis.first(where: { $0.kana != "っ" }) else {
            return mojis
        }
        return [Romaji.Moji(firstRomaji: next.firstRomaji, kana: first.kana)] + mojis.dropFirst()
    }

    /// キーコード (Carbon の `kVK_*`) とかなの対応。JIS キーボードの刻印どおり。shifted は Shift を押しながら打ったときのかな
    private static let layout: [UInt16: (plain: String, shifted: String)] = {
        // 小書きなど、Shift で変わるかなだけ右側に書く
        let keys: [(UInt16, String, String?)] = [
            // 1 2 3 4 5 6 7 8 9 0 - ^ ¥
            (0x12, "ぬ", nil), (0x13, "ふ", nil), (0x14, "あ", "ぁ"), (0x15, "う", "ぅ"), (0x17, "え", "ぇ"), (0x16, "お", "ぉ"),
            (0x1a, "や", "ゃ"), (0x1c, "ゆ", "ゅ"), (0x19, "よ", "ょ"), (0x1d, "わ", "を"), (0x1b, "ほ", nil), (0x18, "へ", nil),
            (0x5d, "ー", nil),
            // q w e r t y u i o p @ [
            (0x0c, "た", nil), (0x0d, "て", nil), (0x0e, "い", "ぃ"), (0x0f, "す", nil), (0x11, "か", nil), (0x10, "ん", nil),
            (0x20, "な", nil), (0x22, "に", nil), (0x1f, "ら", nil), (0x23, "せ", nil), (0x21, "゛", nil), (0x1e, "゜", "「"),
            // a s d f g h j k l ; : ]
            (0x00, "ち", nil), (0x01, "と", nil), (0x02, "し", nil), (0x03, "は", nil), (0x05, "き", nil), (0x04, "く", nil),
            (0x26, "ま", nil), (0x28, "の", nil), (0x25, "り", nil), (0x29, "れ", nil), (0x27, "け", nil), (0x2a, "む", "」"),
            // z x c v b n m , . / _
            (0x06, "つ", "っ"), (0x07, "さ", nil), (0x08, "そ", nil), (0x09, "ひ", nil), (0x0b, "こ", nil), (0x2d, "み", nil),
            (0x2e, "も", nil), (0x2b, "ね", "、"), (0x2f, "る", "。"), (0x2c, "め", "・"), (0x5e, "ろ", nil),
            // US キーボードには ¥ と _ のキーがないので、JIS キーボードにない ` のキーで「ろ」、Shift と ` で「ー」を打てるようにする
            (0x32, "ろ", "ー"),
        ]
        return Dictionary(uniqueKeysWithValues: keys.map { ($0.0, (plain: $0.1, shifted: $0.2 ?? $0.1)) })
    }()

    /// 数字と記号のキーのキーコードと、JIS キーボードの刻印の対応。shifted は Shift も押しながら打ったときの記号
    private static let symbols: [UInt16: (plain: String, shifted: String)] = [
        0x12: ("1", "!"), 0x13: ("2", "\""), 0x14: ("3", "#"), 0x15: ("4", "$"), 0x17: ("5", "%"), 0x16: ("6", "&"),
        0x1a: ("7", "'"), 0x1c: ("8", "("), 0x19: ("9", ")"), 0x1d: ("0", "0"),
        0x1b: ("-", "="), 0x18: ("^", "~"), 0x5d: ("\\", "|"), 0x21: ("@", "`"), 0x1e: ("[", "{"), 0x2a: ("]", "}"),
        0x29: (";", "+"), 0x27: (":", "*"), 0x2b: (",", "<"), 0x2f: (".", ">"), 0x2c: ("/", "?"), 0x5e: ("_", "_"),
    ]

    private static let dakutenTable = table(from: "かきくけこさしすせそたちつてとはひふへほう", to: "がぎぐげござじずぜぞだぢづでどばびぶべぼゔ")
    private static let handakutenTable = table(from: "はひふへほ", to: "ぱぴぷぺぽ")

    /// ひらがなの対応に、同じ対応のカタカナを足したもの
    private static func table(from: String, to: String) -> [String: String] {
        let pairs = zip(from, to).map { (String($0), String($1)) }
        return Dictionary(uniqueKeysWithValues: pairs + pairs.map { ($0.0.toKatakana(), $0.1.toKatakana()) })
    }
}
