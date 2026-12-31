// SPDX-FileCopyrightText: 2022 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Cocoa
import InputMethodKit

struct Action {
    let keyBind: KeyBinding.Action?
    /// キーイベント
    let event: NSEvent
    let textInput: (any IMKTextInput)?
    /// ``Romaji/convertKeyEvent(_:)`` によって変換されたNSEventから生成されたアクションかどうか.
    let treatAsAlphabet: Bool
    /// かな入力 (``KanaInput``) のかなのキーか。Shiftは小書きなどのかなを打つのに使うので、▽や送り仮名を始めるShiftとして扱わない
    let isKanaInput: Bool

    init(keyBind: KeyBinding.Action?, event: NSEvent, textInput: (any IMKTextInput)? = nil, treatAsAlphabet: Bool = false, isKanaInput: Bool = false) {
        self.keyBind = keyBind
        self.event = event
        self.textInput = textInput
        self.treatAsAlphabet = treatAsAlphabet
        self.isKanaInput = isKanaInput
    }

    func shiftIsPressed() -> Bool {
        return !isKanaInput && event.modifierFlags.contains(.shift)
    }

    func optionIsPressed() -> Bool {
        return event.modifierFlags.contains(.option)
    }

    /// Option-Shift-E (´) のように入力したキーコードを元に整形された文字列を返す
    func characters() -> String? {
        return event.characters
    }

    func with(keyBind: KeyBinding.Action?) -> Self {
        Action(keyBind: keyBind, event: event, textInput: textInput, treatAsAlphabet: treatAsAlphabet)
    }

    /// かな入力のかなのキーとして扱うアクション
    func asKanaInput() -> Self {
        Action(keyBind: nil, event: event, textInput: textInput, isKanaInput: true)
    }
}
