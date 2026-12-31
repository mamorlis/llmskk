// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import XCTest

@testable import llmskk

/// かな入力 (JIS かな) のテスト。キーは JIS キーボードの刻印 (英字と記号) で書く
final class KanaInputTests: XCTestCase {
    private var originalDictionary: UserDict!

    override func setUp() async throws {
        originalDictionary = await MainActor.run { Global.dictionary }
        await MainActor.run {
            Global.dictionary.setEntries([:])
            Global.privateMode.send(false)
            Global.skkservDict = nil
            Global.kanaRule = Romaji.defaultKanaRule
            Global.selectCandidateKeys = "123456789".map { $0 }
            Global.enterNewLine = false
            Global.selectingBackspace = SelectingBackspace.default
            Global.selectingSpace = SelectingSpace.default
            Global.keyBinding = KeyBindingSet.defaultKeyBindingSet
            Global.displayCandidateCount = 9
            Global.predictNextWords = false
            Global.liveConversion = false
            Global.fixTyposInConversion = false
            Global.fixByPunctuation = false
            Global.punctuation = .default
            Global.showInlinePrediction = false
            Global.retroConversion = false
            Global.kanaInput = true
        }
    }

    override func tearDown() async throws {
        let dictionary = originalDictionary
        await MainActor.run {
            Global.dictionary = dictionary
            Global.kanaInput = false
            Global.punctuation = .default
        }
    }

    // MARK: - かなの並び

    func testLayout() {
        func kana(_ keys: String, shift: Bool = false) -> String {
            keys.map { key in
                switch KanaInput.key(for: Self.event(key, shift ? .shift : []), punctuation: .default) {
                case .kana(let text): text
                case .soundMark(let mark): mark.text
                case .symbol, nil: "?"
                }
            }.joined()
        }
        XCTAssertEqual(kana("1234567890-^¥"), "ぬふあうえおやゆよわほへー")
        XCTAssertEqual(kana("qwertyuiop@["), "たていすかんなにらせ゛゜")
        XCTAssertEqual(kana("asdfghjkl;:]"), "ちとしはきくまのりれけむ")
        XCTAssertEqual(kana("zxcvbnm,./_"), "つさそひこみもねるめろ")
        XCTAssertEqual(kana("34567890", shift: true), "ぁぅぇぉゃゅょを")
        XCTAssertEqual(kana("ez,./[]", shift: true), "ぃっ、。・「」")
        // Shift で変わらないかなは、押していてもそのまま
        XCTAssertEqual(kana("1qka", shift: true), "ぬたのち")
    }

    func testLayoutIgnoresOtherKeys() {
        for modifier: NSEvent.ModifierFlags in [.control, .option, .command] {
            XCTAssertNil(KanaInput.key(for: Self.event("a", modifier), punctuation: .default))
        }
        // テンキーの 1 とスペース
        XCTAssertNil(KanaInput.key(for: Self.event(keyCode: 0x53, "1", .numericPad), punctuation: .default))
        XCTAssertNil(KanaInput.key(for: Self.event(keyCode: 0x31, " "), punctuation: .default))
    }

    func testPunctuationSetting() {
        let punctuation = Punctuation(comma: .comma, period: .period)
        XCTAssertEqual(KanaInput.key(for: Self.event(",", .shift), punctuation: punctuation), .kana("，"))
        XCTAssertEqual(KanaInput.key(for: Self.event(".", .shift), punctuation: punctuation), .kana("．"))
        XCTAssertEqual(KanaInput.key(for: Self.event(","), punctuation: punctuation), .kana("ね"))
    }

    func testSoundMark() {
        XCTAssertEqual(KanaInput.SoundMark.dakuten.applied(to: "か"), "が")
        XCTAssertEqual(KanaInput.SoundMark.dakuten.applied(to: "は"), "ば")
        XCTAssertEqual(KanaInput.SoundMark.handakuten.applied(to: "は"), "ぱ")
        XCTAssertEqual(KanaInput.SoundMark.dakuten.applied(to: "う"), "ゔ")
        XCTAssertEqual(KanaInput.SoundMark.dakuten.applied(to: "カ"), "ガ")
        XCTAssertNil(KanaInput.SoundMark.dakuten.applied(to: "あ"))
        XCTAssertNil(KanaInput.SoundMark.handakuten.applied(to: "か"))
        XCTAssertNil(KanaInput.SoundMark.dakuten.applied(to: "が"))
    }

    // MARK: - 操作のキー

    @MainActor func testKeyBinding() {
        func action(_ key: Character, _ modifiers: NSEvent.ModifierFlags = [], _ mode: InputMode = .hiragana,
                    _ method: InputMethodState = .normal) -> KeyBinding.Action? {
            Global.keyBindingAction(event: Self.event(key, modifiers), inputMode: mode, inputMethod: method)
        }
        let composing = InputMethodState.composing(ComposingState(isShift: true, text: ["あ"], romaji: ""))
        // かなのキーは操作に使わない
        for key in "ql/;x." {
            XCTAssertNil(action(key))
            XCTAssertNil(action(key, .shift))
        }
        // Option を押しながら打つと元の操作になる
        XCTAssertEqual(action("q", .option), .toggleKana)
        XCTAssertEqual(action("q", .option, .hiragana, composing), .toggleAndFixKana)
        XCTAssertEqual(action("l", .option), .direct)
        XCTAssertEqual(action("l", [.option, .shift]), .zenkaku)
        XCTAssertEqual(action("/", .option), .abbrev)
        XCTAssertEqual(action(";", .option), .stickyShift)
        XCTAssertNil(action("a", .option))
        // Ctrl の操作はそのまま
        XCTAssertEqual(action("j", .control), .hiragana)
        XCTAssertEqual(action("g", .control), .cancel)
        // 英数モードではローマ字入力のときと同じ
        XCTAssertEqual(action("q", [], .direct), .toggleKana)
        XCTAssertNil(action("q", .option, .direct))
    }

    @MainActor func testKeyBindingRomajiInput() {
        Global.kanaInput = false
        XCTAssertEqual(Global.keyBindingAction(event: Self.event("q"), inputMode: .hiragana, inputMethod: .normal), .toggleKana)
        XCTAssertNil(Global.keyBindingAction(event: Self.event("q", .option), inputMode: .hiragana, inputMethod: .normal))
        XCTAssertEqual(Global.keyBindingAction(event: Self.kanaKey, inputMode: .hiragana, inputMethod: .normal), .kana)
    }

    @MainActor func testKanaKey() {
        let composing = InputMethodState.composing(ComposingState(isShift: true, text: ["あ"], romaji: ""))
        XCTAssertEqual(Global.keyBindingAction(event: Self.kanaKey, inputMode: .hiragana, inputMethod: .normal), .stickyShift)
        XCTAssertEqual(Global.keyBindingAction(event: Self.kanaKey, inputMode: .katakana, inputMethod: composing), .stickyShift)
        // カタカナと英数モードでは、これまでどおりひらがなモードに切り替える
        XCTAssertEqual(Global.keyBindingAction(event: Self.kanaKey, inputMode: .katakana, inputMethod: .normal), .kana)
        XCTAssertEqual(Global.keyBindingAction(event: Self.kanaKey, inputMode: .direct, inputMethod: .normal), .kana)
        let context = Context(inputMode: .direct)
        context.type(Self.kanaKey)
        XCTAssertEqual(context.stateMachine.state.inputMode, .hiragana)
        context.type("a")
        XCTAssertEqual(context.text, "ち")
    }

    @MainActor func testKanaKeyRepeatIsIgnored() {
        let context = Context(inputMode: .direct)
        context.type(Self.kanaKey)
        let repeated = Self.event(keyCode: KeyCode.jisKana, "\u{10}", isARepeat: true)
        XCTAssertTrue(context.type(repeated))
        XCTAssertEqual(context.text, "", "押し続けても、ひらがなモードにしたあとに▽を始めない")
    }

    // MARK: - 確定入力

    @MainActor func testNormal() {
        let context = Context()
        context.type("3e")
        XCTAssertEqual(context.text, "あい")
        XCTAssertEqual(context.markedText, "")
        context.type("l", .shift)
        XCTAssertEqual(context.text, "あいり", "Shift を押していても▽は始めない")
        context.type("0", .shift)
        context.type(".", .shift)
        XCTAssertEqual(context.text, "あいりを。")
    }

    @MainActor func testNormalSoundMark() {
        let context = Context()
        // 濁点が付くかなは次のキーまで未確定
        context.type("t")
        XCTAssertEqual(context.markedText, "か")
        context.type("@")
        XCTAssertEqual(context.text, "が")
        XCTAssertEqual(context.markedText, "")
        context.type("f[")
        XCTAssertEqual(context.text, "がぱ")
        // 次のかなで確定する
        context.type("t")
        context.type("3")
        XCTAssertEqual(context.text, "がぱかあ")
        XCTAssertEqual(context.markedText, "")
        context.type("tq")
        XCTAssertEqual(context.text, "がぱかあかた")
        XCTAssertEqual(context.markedText, "た")
        // 付けられない濁点はそのまま入れる
        context.type("[")
        XCTAssertEqual(context.text, "がぱかあかた゜")
    }

    @MainActor func testNormalSoundMarkOtherKeys() {
        let context = Context()
        // Enter は確定してから入力先に渡す
        context.type("t")
        XCTAssertFalse(context.type(Self.enter))
        XCTAssertEqual(context.text, "か")
        XCTAssertEqual(context.markedText, "")
        // バックスペースは未確定のかなだけを消す
        context.type("t")
        XCTAssertTrue(context.type(Self.backspace))
        XCTAssertEqual(context.text, "か")
        XCTAssertFalse(context.type(Self.backspace))
        // スペースは確定してから入れる
        context.type("t")
        context.type(Self.space)
        XCTAssertEqual(context.text, "かか ")
        // ショートカットは確定してから入力先に渡す
        context.type("t")
        XCTAssertFalse(context.type(Self.event("c", .command)))
        XCTAssertEqual(context.text, "かか か")
        // 入力先が確定を求めたとき
        context.type("t")
        context.stateMachine.commitComposition()
        XCTAssertEqual(context.text, "かか かか")
        // ファンクションキーなど
        context.type("t")
        XCTAssertFalse(context.stateMachine.handleUnhandledEvent(Self.event(keyCode: KeyCode.f5, "\u{f708}", .function)))
        XCTAssertEqual(context.text, "かか かかか")
        XCTAssertEqual(context.markedText, "")
    }

    @MainActor func testNormalKatakana() {
        let context = Context(inputMode: .katakana)
        context.type("t@4@3")
        XCTAssertEqual(context.text, "ガヴア")
        let hankaku = Context(inputMode: .hankaku)
        hankaku.type("t@f[")
        XCTAssertEqual(hankaku.text, "ｶﾞﾊﾟ")
    }

    @MainActor func testNormalChromium() {
        // Chromium 系では1文字もいったん未確定文字列にする (fixesCharacterThroughMarkedText)
        let context = Context()
        context.stateMachine.fixesCharacterThroughMarkedText = true
        context.type("3")
        XCTAssertEqual(context.markedText, "あ")
        XCTAssertTrue(context.stateMachine.hasImmediateText)
        context.stateMachine.fixImmediateText()
        XCTAssertEqual(context.markedText, "")
        context.type("t")
        XCTAssertFalse(context.stateMachine.hasImmediateText, "濁点を待つかなは時間では確定しない")
        context.type("@")
        XCTAssertEqual(context.text, "あが")
        // すぐ確定する文字が確定する前に次のキーを打ったとき
        context.type("33t")
        XCTAssertEqual(context.text, "あがああか")
        XCTAssertEqual(context.markedText, "か")
    }

    @MainActor func testNormalMarkedTextWorkaround() {
        // 「1文字目を未確定扱い」の設定
        let context = Context()
        context.stateMachine.enableMarkedTextWorkaround = true
        context.type("3")
        XCTAssertEqual(context.markedText, "あ")
        context.type("t")
        context.type("@")
        XCTAssertEqual(context.text, "あが")
        context.type("t")
        XCTAssertTrue(context.type(Self.enter), "この設定では Enter は確定だけに使う")
        XCTAssertEqual(context.text, "あがか")
    }

    @MainActor func testNumericPad() {
        let context = Context()
        context.type(Self.event(keyCode: 0x53, "1", .numericPad))
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        context.type(Self.event(keyCode: 0x54, "2", .numericPad))
        XCTAssertEqual(context.text, "1２")
    }

    // MARK: - 数字と記号 (Option を押しながら)

    @MainActor func testDigit() {
        let context = Context()
        context.type("1234567890", .option)
        XCTAssertEqual(context.text, "1234567890")
        context.type("t")
        context.type("1", .option)
        context.type("@")
        XCTAssertEqual(context.text, "1234567890か1゛", "濁点を待っているかなは確定してから数字を入れる")
        XCTAssertEqual(context.markedText, "")
        // Option を押していなければかな
        context.type("3")
        XCTAssertEqual(context.text, "1234567890か1゛あ")
        for modifiers: NSEvent.ModifierFlags in [[.option, .control], [.option, .command], []] {
            XCTAssertNil(KanaInput.symbol(for: Self.event("1", modifiers)))
        }
        XCTAssertNil(KanaInput.symbol(for: Self.event("q", .option)))
        XCTAssertNil(KanaInput.symbol(for: Self.event("q", [.option, .shift])))
    }

    @MainActor func testSymbol() {
        let context = Context()
        context.type("1234567890-^¥@[;:],./_", [.option, .shift])
        XCTAssertEqual(context.text, "!\"#$%&'()0=~|`{+*}<>?_")
        let plain = Context()
        plain.type("-^¥@[:],._", .option)
        XCTAssertEqual(plain.text, "-^\\@[:],._", "ローマ字かな変換ルールの「ー」や「、」にはしない")
        // 操作に使うキーは操作を優先する
        plain.type("/", .option)
        XCTAssertEqual(plain.text, "-^\\@[:],._▽")
        XCTAssertEqual(plain.stateMachine.state.inputMode, .direct, "Abbrev")
    }

    @MainActor func testSymbolFullWidth() {
        let context = Context()
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthMarks: true)
        context.type("8/1", [.option, .shift])
        XCTAssertEqual(context.text, "(？！", "「？と！」だけを全角にする設定")
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        context.type("89/", [.option, .shift])
        XCTAssertEqual(context.text, "(？！（）？")
        let hankaku = Context(inputMode: .hankaku)
        hankaku.type("8", [.option, .shift])
        XCTAssertEqual(hankaku.text, "(")
    }

    @MainActor func testSymbolCompose() {
        Global.dictionary.setEntries(["あ": [Word("亜"), Word("阿"), Word("娃")], "あ>": [Word("亜接頭")]])
        let context = Context()
        context.stateMachine.inlineCandidateCount = 0
        context.type(Self.kanaKey)
        context.type("3")
        context.type("8", [.option, .shift])
        XCTAssertEqual(context.text, "▽あ(")
        context.type(Self.backspace)
        context.type(Self.space)
        XCTAssertEqual(context.markedText, "▼亜")
        context.type("3", [.option, .shift])
        XCTAssertEqual(context.text, "亜#", "候補の番号にはせず、確定してから記号を入れる")
        // ▽ では Option-Shift-. は接頭辞・接尾辞の入力のまま
        context.type(Self.kanaKey)
        context.type("3")
        context.type(".", [.option, .shift])
        XCTAssertEqual(context.text, "亜#▼亜接頭")
    }

    @MainActor func testSymbolFixesByPunctuation() {
        Global.fixByPunctuation = true
        let context = Context()
        context.type(Self.kanaKey)
        context.type("3")
        context.type("/", [.option, .shift])
        XCTAssertEqual(context.text, "あ?")
        XCTAssertEqual(context.markedText, "")
    }

    @MainActor func testSymbolWhileCompletion() {
        // 補完候補を出しているとき、Option と打った数字は候補を選ばず、Option-. は設定に従って先頭の候補で確定する
        let fixedCompletionByPeriod = Global.fixedCompletionByPeriod
        defer { Global.fixedCompletionByPeriod = fixedCompletionByPeriod }
        let candidate = Candidate("亜細亜", original: Candidate.Original(midashi: "あじあ", word: "亜細亜"))
        for (enabled, expected) in [(true, "亜細亜"), (false, "▽あ.")] {
            Global.fixedCompletionByPeriod = enabled
            let context = Context()
            context.type(Self.kanaKey)
            context.type("3")
            context.stateMachine.completion = .candidates([candidate])
            context.type(".", .option)
            XCTAssertEqual(context.text, expected)
        }
        let context = Context()
        context.type(Self.kanaKey)
        context.type("3")
        context.stateMachine.completion = .candidates([candidate])
        context.stateMachine.completionSetAt = Date(timeIntervalSinceNow: -100)
        context.type("1", .option)
        XCTAssertEqual(context.text, "▽あ1")
    }

    @MainActor func testDigitIgnoresOptionCharacter() {
        // US 配列の Option-1 の文字は "¡"
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: 0, context: nil,
                                     characters: "¡", charactersIgnoringModifiers: "1", isARepeat: false, keyCode: 0x12)!
        let context = Context()
        context.type(event)
        context.type(Self.kanaKey)
        context.type(event)
        XCTAssertEqual(context.text, "1▽1")
    }

    @MainActor func testDigitFullWidth() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        Global.dictionary.setEntries(["だい#": [Word("第#0")]])
        let context = Context()
        context.type("1", .option)
        context.type(Self.kanaKey)
        context.type("q@e")
        context.type("1", .option)
        XCTAssertEqual(context.text, "１▽だい１")
        context.type(Self.space)
        XCTAssertEqual(context.text, "１▼第1", "全角で打っても数値変換に使える")
    }

    @MainActor func testDigitCompose() {
        Global.dictionary.setEntries(["だい#": [Word("第#0"), Word("第#3")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("q@e")
        context.type("12", .option)
        XCTAssertEqual(context.text, "▽だい12")
        context.type(Self.space)
        XCTAssertEqual(context.text, "▼第12")
        context.type(Self.space)
        XCTAssertEqual(context.text, "▼第十二")
    }

    @MainActor func testDigitWhileSelecting() {
        Global.dictionary.setEntries(["あ": [Word("亜"), Word("阿"), Word("娃")]])
        let context = Context()
        context.stateMachine.inlineCandidateCount = 0
        context.type(Self.kanaKey)
        context.type("3")
        context.type(Self.space)
        context.type("3", .option)
        XCTAssertEqual(context.text, "亜3", "候補の番号にはせず、確定してから数字を入れる")
        XCTAssertEqual(context.markedText, "")
    }

    @MainActor func testDigitOkuri() {
        // 濁点を待っている送り仮名は変換してから数字を入れる
        Global.dictionary.setEntries(["およg": [Word("泳")], "およk": [Word("及")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("69")
        context.type(Self.kanaKey)
        context.type("h")
        context.type("1", .option)
        XCTAssertEqual(context.text, "及く1")
    }

    @MainActor func testDigitThroughMarkedText() {
        // 半角の数字も Option を押した元のキーとは違う文字なので、Chromium 系ではいったん未確定文字列にする
        let context = Context()
        context.stateMachine.fixesCharacterThroughMarkedText = true
        context.type("1", .option)
        XCTAssertEqual(context.markedText, "1")
        XCTAssertTrue(context.stateMachine.hasImmediateText)
        context.stateMachine.fixImmediateText()
        XCTAssertEqual(context.text, "1")
        XCTAssertEqual(context.markedText, "")
        context.type("23", .option)
        XCTAssertEqual(context.text, "123", "すぐ確定する文字が確定する前に次のキーを打ったとき")
        context.type("8", [.option, .shift])
        XCTAssertEqual(context.text, "123(")
        XCTAssertEqual(context.markedText, "(")
        // 「1文字目を未確定扱い」の設定
        let workaround = Context()
        workaround.stateMachine.enableMarkedTextWorkaround = true
        workaround.type("1", .option)
        XCTAssertEqual(workaround.markedText, "1")
        workaround.type("2", .option)
        XCTAssertEqual(workaround.text, "12")
    }

    @MainActor func testDigitKeyBindingFirst() {
        // Option-1 に操作を割り当てているときはそちらを優先する
        let setting = KeyBinding(.toggleKana, [KeyBinding.Input(key: .character("1"), modifierFlags: .option)])
        let values = KeyBinding.defaultKeyBindingSettings.filter { $0.action != .toggleKana } + [setting]
        Global.keyBinding = KeyBindingSet(id: "test", values: values)
        let context = Context()
        context.type("1", .option)
        XCTAssertEqual(context.text, "")
        XCTAssertEqual(context.stateMachine.state.inputMode, .katakana)
        context.type("2", .option)
        XCTAssertEqual(context.text, "2")
    }

    @MainActor func testDigitRomajiInput() {
        // ローマ字入力では Option と一緒に打った文字をこれまでどおり入れる
        Global.kanaInput = false
        let context = Context()
        context.type(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "¡", charactersIgnoringModifiers: "1", isARepeat: false, keyCode: 0x12)!)
        XCTAssertEqual(context.text, "¡")
    }

    // MARK: - 変換

    @MainActor func testCompose() {
        Global.dictionary.setEntries(["がっこう": [Word("学校")]])
        let context = Context()
        context.type(Self.kanaKey)
        XCTAssertEqual(context.text, "▽")
        // かなキーを続けて押しても何も入れない
        context.type(Self.kanaKey)
        XCTAssertEqual(context.text, "▽")
        context.type("t")
        XCTAssertEqual(context.text, "▽か")
        context.type("@")
        XCTAssertEqual(context.text, "▽が")
        context.type("z", .shift)
        context.type("b4")
        XCTAssertEqual(context.text, "▽がっこう")
        context.type(Self.space)
        XCTAssertEqual(context.text, "▼学校")
        // 次のかなで確定する
        context.type("t")
        XCTAssertEqual(context.text, "学校か")
        XCTAssertEqual(context.markedText, "か")
        context.type(Self.kanaKey)
        XCTAssertEqual(context.text, "学校か▽", "濁点を待っているかなは確定してから▽を始める")
    }

    @MainActor func testComposeSoundMarkAtCursor() {
        let context = Context()
        context.type(Self.kanaKey)
        context.type("t3")
        context.type(Self.left)
        context.type("@")
        XCTAssertEqual(context.stateMachine.state.inputMethod,
                       .composing(ComposingState(isShift: true, text: ["が", "あ"], romaji: "", cursor: 1)))
        context.type(Self.right)
        context.type("@")
        XCTAssertEqual(context.text, "▽があ゛", "付けられない濁点はそのまま読みに足す")
    }

    @MainActor func testComposeToggleKana() {
        let context = Context()
        context.type(Self.kanaKey)
        context.type("t@")
        context.type(Self.event("q", .option))
        XCTAssertEqual(context.text, "ガ")
        context.type(Self.kanaKey)
        context.type(Self.event(".", [.option, .shift]))
        XCTAssertEqual(context.text, "ガ▽>", "接尾辞の入力")
    }

    @MainActor func testComposePunctuation() {
        Global.fixByPunctuation = true
        let context = Context()
        context.type(Self.kanaKey)
        context.type("3")
        context.type(".", .shift)
        XCTAssertEqual(context.text, "あ。")
        XCTAssertEqual(context.markedText, "")
    }

    @MainActor func testAbbrev() {
        let context = Context()
        context.type(Self.event("/", .option))
        context.type("qt")
        XCTAssertEqual(context.text, "▽qt", "Abbrev では英字を入れる")
    }

    // MARK: - 送り仮名

    @MainActor func testOkuri() {
        Global.dictionary.setEntries(["かk": [Word("書")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("t")
        context.type(Self.kanaKey)
        XCTAssertEqual(context.text, "▽か*")
        context.type("h")
        XCTAssertEqual(context.text, "▼書く")
        context.type("3")
        XCTAssertEqual(context.text, "書くあ")
    }

    @MainActor func testOkuriSokuonAndN() {
        Global.dictionary.setEntries(["かt": [Word("買")], "よn": [Word("読")], "やp": [Word("矢")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("t")
        context.type(Self.kanaKey)
        context.type("z", .shift)
        XCTAssertEqual(context.text, "▽か*っ", "「っ」は次のかなを待つ")
        context.type("q")
        XCTAssertEqual(context.text, "▼買った")
        context.type(Self.enter)
        XCTAssertEqual(Global.dictionary.refer("かt", option: .okuri("った")).first?.okuri, "った", "ローマ字で打ったときと同じ送り仮名で覚える")
        context.type(Self.kanaKey)
        context.type("9")
        context.type(Self.kanaKey)
        context.type("yq")
        XCTAssertEqual(context.text, "買った▼読んた")
        context.type("@")
        XCTAssertEqual(context.text, "買った▼読んだ")
        context.type(Self.enter)
        // 「っぽ」の見出し語の子音は p
        context.type(Self.kanaKey)
        context.type("7")
        context.type(Self.kanaKey)
        context.type("z", .shift)
        context.type("-[")
        XCTAssertEqual(context.text, "買った読んだ▼矢っぽ")
    }

    @MainActor func testOkuriSoundMark() {
        Global.dictionary.setEntries(["かk": [Word("書")], "かg": [Word("嗅")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("t")
        context.type(Self.kanaKey)
        context.type("h")
        XCTAssertEqual(context.text, "▼書く")
        context.type("@")
        XCTAssertEqual(context.text, "▼嗅ぐ", "続けて濁点を打つと、付けた送り仮名で変換し直す")
        // 濁点が続くのは直後だけ
        context.type("@")
        XCTAssertEqual(context.text, "嗅ぐ゛")
    }

    @MainActor func testOkuriSoundMarkWithoutCandidates() {
        // 「およk」は辞書にないので、濁点が来るかもしれないあいだは単語登録に入らない
        Global.dictionary.setEntries(["およg": [Word("泳")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("69")
        context.type(Self.kanaKey)
        context.type("h")
        XCTAssertEqual(context.text, "▽およ*く")
        XCTAssertNil(context.stateMachine.state.specialState)
        context.type("@")
        XCTAssertEqual(context.text, "▼泳ぐ")
    }

    @MainActor func testOkuriWithoutCandidatesRegisters() {
        let context = Context()
        func typeOkuri() {
            context.type(Self.kanaKey)
            context.type("69")
            context.type(Self.kanaKey)
            context.type("h")
        }
        // スペースで単語登録に入る
        typeOkuri()
        context.type(Self.space)
        XCTAssertEqual(context.text, "[登録：およ*く]")
        context.type(Self.cancel)
        XCTAssertEqual(context.text, "▽およく")
        context.type(Self.cancel)
        XCTAssertEqual(context.text, "")
        // ほかのかなは、単語登録に入ってから登録欄に入れる
        typeOkuri()
        context.type("3")
        XCTAssertEqual(context.text, "[登録：およ*く]あ")
        context.type(Self.cancel)
        context.type(Self.cancel)
        // バックスペースは送り仮名を消す
        typeOkuri()
        context.type(Self.backspace)
        XCTAssertEqual(context.text, "▽およ*")
        context.type("3")
        XCTAssertEqual(context.text, "[登録：およ*あ]", "濁点が付かない送り仮名ならすぐに単語登録に入る")
    }

    @MainActor func testOkuriSymbol() {
        Global.dictionary.setEntries(["よn": [Word("読")]])
        let context = Context()
        context.type(Self.kanaKey)
        context.type("9")
        context.type(Self.kanaKey)
        context.type(".", .shift)
        XCTAssertEqual(context.text, "▽よ*", "記号は送り仮名にならない")
        context.type("y")
        context.type(".", .shift)
        XCTAssertEqual(context.text, "読ん。")
    }

    @MainActor func testSelectCandidate() {
        Global.dictionary.setEntries(["あ": [Word("亜"), Word("阿"), Word("娃")]])
        let context = Context()
        context.stateMachine.inlineCandidateCount = 0
        func select() {
            context.type(Self.kanaKey)
            context.type("3")
            context.type(Self.space)
            XCTAssertEqual(context.markedText, "▼亜")
        }
        select()
        context.type("3", .shift)
        XCTAssertEqual(context.text, "娃", "Shift を押しながら数字のキーで候補を選ぶ")
        Global.dictionary.setEntries(["あ": [Word("亜"), Word("阿"), Word("娃")]])
        select()
        context.type("3")
        XCTAssertEqual(context.text, "娃亜あ", "Shift を押さなければかな")
        Global.dictionary.setEntries(["あ": [Word("亜"), Word("阿"), Word("娃")]])
        select()
        context.type(Self.event(keyCode: 0x54, "2", .numericPad))
        XCTAssertEqual(context.text, "娃亜あ阿", "テンキーは Shift なしで選ぶ")
    }

    // MARK: - 単語登録

    @MainActor func testRegister() {
        let context = Context()
        context.type(Self.kanaKey)
        context.type("3")
        context.type(Self.space)
        XCTAssertEqual(context.text, "[登録：あ]")
        context.type("t")
        XCTAssertEqual(context.text, "[登録：あ]か")
        context.type("@")
        XCTAssertEqual(context.text, "[登録：あ]が")
        context.type("3@")
        XCTAssertEqual(context.text, "[登録：あ]があ゛")
        context.type(Self.enter)
        XCTAssertEqual(context.text, "があ゛")
        XCTAssertEqual(Global.dictionary.refer("あ", option: nil).map(\.word), ["があ゛"])
    }

    // MARK: - ライブ変換

    @MainActor func testLiveConversionKeepsTextOnSoundMark() {
        Global.dictionary.setEntries([:])
        Global.candidateRanker = CandidateRanker(scorer: SilentScorer())
        Global.liveConversion = true
        defer {
            Global.candidateRanker = CandidateRanker()
            Global.liveConversion = false
        }
        let context = Context()
        context.type(Self.kanaKey)
        context.type("g84")
        context.stateMachine.liveConversion = (yomi: "きゆう", text: "九")
        context.type("t")
        XCTAssertEqual(context.text, "▽九か")
        // 「か」までの結果が届いてから濁点を打っても、全体がかなに戻らない
        context.stateMachine.liveConversion = (yomi: "きゆうか", text: "休暇")
        context.type("@")
        XCTAssertEqual(context.text, "▽九が")
    }

    @MainActor func testLiveConversionOkuriWaitsForSoundMark() {
        // ライブ変換で候補がないと、送り仮名の前を確定して次の▽に移る。濁点を待っているあいだは確定しない
        Global.dictionary.setEntries(["およg": [Word("泳")]])
        Global.candidateRanker = CandidateRanker(scorer: SilentScorer())
        Global.liveConversion = true
        defer {
            Global.candidateRanker = CandidateRanker()
            Global.liveConversion = false
        }
        let context = Context()
        context.type(Self.kanaKey)
        context.type("69")
        context.type(Self.kanaKey)
        context.type("h")
        XCTAssertEqual(context.text, "▽およ*く")
        context.type("@")
        XCTAssertEqual(context.text, "▼泳ぐ")
        context.type(Self.enter)
        context.type(Self.kanaKey)
        context.type("69")
        context.type(Self.kanaKey)
        context.type("hl")
        XCTAssertEqual(context.text, "泳ぐおよ▽くり", "濁点が来なければ、次の▽に移ってから続きを読みに足す")
    }

    @MainActor func testTypoCorrectionIsOff() {
        let context = Context()
        context.type(Self.kanaKey)
        context.type("t3e")
        XCTAssertNil(context.stateMachine.currentComposingKeys)
    }

    // MARK: - ヘルパー

    private static var kanaKey: NSEvent { event(keyCode: KeyCode.jisKana, "\u{10}") }
    private static var space: NSEvent { event(keyCode: KeyCode.space, " ") }
    private static var enter: NSEvent { event(keyCode: KeyCode.return, "\r") }
    private static var backspace: NSEvent { event(keyCode: KeyCode.delete, "\u{7f}") }
    private static var cancel: NSEvent { event(keyCode: KeyCode.escape, "\u{1b}") }
    private static var left: NSEvent { event(keyCode: KeyCode.leftArrow, "\u{f702}", [.function, .numericPad]) }
    private static var right: NSEvent { event(keyCode: KeyCode.rightArrow, "\u{f703}", [.function, .numericPad]) }

    /// JIS キーボードのキーコード
    private static let keyCodes: [Character: UInt16] = [
        "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "5": 0x17, "6": 0x16, "7": 0x1a, "8": 0x1c, "9": 0x19, "0": 0x1d,
        "-": 0x1b, "^": 0x18, "¥": 0x5d,
        "q": 0x0c, "w": 0x0d, "e": 0x0e, "r": 0x0f, "t": 0x11, "y": 0x10, "u": 0x20, "i": 0x22, "o": 0x1f, "p": 0x23, "@": 0x21, "[": 0x1e,
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "g": 0x05, "h": 0x04, "j": 0x26, "k": 0x28, "l": 0x25, ";": 0x29, ":": 0x27, "]": 0x2a,
        "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0b, "n": 0x2d, "m": 0x2e, ",": 0x2b, ".": 0x2f, "/": 0x2c, "_": 0x5e,
    ]

    private static func event(_ key: Character, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        event(keyCode: keyCodes[key]!, key, modifiers)
    }

    private static func event(keyCode: UInt16, _ character: Character, _ modifiers: NSEvent.ModifierFlags = [], isARepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                         characters: String(character), charactersIgnoringModifiers: String(character), isARepeat: isARepeat,
                         keyCode: keyCode)!
    }

    /// 結果を返さない言語モデル。ライブ変換の結果はテストの中で入れる
    private struct SilentScorer: CandidateScorer {
        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
    }

    /// キーを打った結果、入力先に見える文字列を確かめるためのもの。InputController と同じように操作を決めて StateMachine に渡す
    @MainActor private final class Context {
        let stateMachine: StateMachine
        private let inner: StateMachineTestContext
        private let textInput = MockTextInput()
        /// 入力先の文字列。未確定文字列を含む
        var text: String { textInput.text }
        var markedText: String { textInput.markedText }

        init(inputMode: InputMode = .hiragana) {
            inner = StateMachineTestContext(inputMode: inputMode, textInput: textInput)
            stateMachine = inner.stateMachine
        }

        /// 処理したときは true
        @discardableResult
        func type(_ event: NSEvent) -> Bool {
            let keyBind = Global.keyBindingAction(event: event, inputMode: stateMachine.state.inputMode, inputMethod: stateMachine.state.inputMethod)
            return stateMachine.handle(Action(keyBind: keyBind, event: event, textInput: textInput))
        }

        func type(_ keys: String, _ modifiers: NSEvent.ModifierFlags = []) {
            for key in keys {
                type(KanaInputTests.event(key, modifiers))
            }
        }
    }
}
