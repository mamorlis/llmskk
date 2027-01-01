// SPDX-FileCopyrightText: 2022 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import XCTest

@testable import llmskk

final class StateMachineTests: XCTestCase {
    /// テスト中にGlobal.dictionaryを差し替えるテストがあるので、他のテストに影響しないよう元に戻す
    private var originalDictionary: UserDict!

    override func setUp() async throws {
        originalDictionary = await MainActor.run { Global.dictionary }
        await MainActor.run {
            Global.dictionary.setEntries([:])
            Global.privateMode.send(false)
            Global.skkservDict = nil
            // テストごとにローマ字かな変換ルールをデフォルトに戻す
            // こうしないとテストの中でGlobal.kanaRuleを書き換えるテストと一緒に走らせると違うかな変換ルールのままに実行されてしまう
            Global.kanaRule = Romaji.defaultKanaRule
            Global.selectCandidateKeys = "123456789".map { $0 }
            Global.enterNewLine = false
            Global.selectingBackspace = SelectingBackspace.default
            Global.selectingSpace = SelectingSpace.default
            Global.candidateListDirection.send(.vertical)
            Global.keyBinding = KeyBindingSet.defaultKeyBindingSet
            Global.ignoreLeadingSpacesWhenRegistering = true
            Global.backToSelectingFromRegistering = false
            Global.yomiCompletionByTabInRegistering = false
            Global.displayCandidateCount = 9
            Global.predictNextWords = false
            // テストを動かすアプリの起動時に設定の初期値 (オン) が入るので、ライブ変換を使うテスト以外はオフにする
            Global.liveConversion = false
            Global.fixTyposInConversion = false
            Global.fixByPunctuation = false
            Global.punctuation = .default
            Global.showInlinePrediction = false
            Global.showRomajiInFullWidth = false
            Global.retroConversion = false
        }
    }

    override func tearDown() async throws {
        let dictionary = originalDictionary
        await MainActor.run {
            Global.dictionary = dictionary
        }
    }

    @MainActor func testHandleNormalSimple() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
    }

    @MainActor func testHandleNormalRomaji() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "g"), [.fixedText("ん"), .markedPlain("g")])
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("が")])
        ctx.step(printableKeyEventAction(character: "f"), [.markedPlain("f")])
        ctx.step(printableKeyEventAction(character: "u"), [.fixedText("ふ")])
        ctx.step(printableKeyEventAction(character: "d"), [.markedPlain("d")])
        ctx.step(printableKeyEventAction(character: "h"), [.markedPlain("dh")])
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("でぃ")])
        ctx.step(printableKeyEventAction(character: "t"), [.markedPlain("t")])
        ctx.step(printableKeyEventAction(character: "h"), [.markedPlain("th")])
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("てぃ")])
        ctx.step(printableKeyEventAction(character: "b"), [.markedPlain("b")])
        ctx.step(printableKeyEventAction(character: "y"), [.markedPlain("by")])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(enterAction, [.fixedText("ん")])
    }

    @MainActor func testHandleNormalRomajiInFullWidth() {
        // 「未確定のローマ字を全角で表示する」がオンのときは、かなになる前のローマ字を全角で出す
        Global.showRomajiInFullWidth = true
        defer { Global.showRomajiInFullWidth = false }
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("ｋ")])
        ctx.step(printableKeyEventAction(character: "y"), [.markedPlain("ｋｙ")])
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("きゃ")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("ｋ")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("かｎ")])
        // 送り仮名のローマ字も全角
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("かん*ｔ")])
    }

    @MainActor func testHandleNormalRomajiN() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "t"), [.fixedText("ん"), .markedPlain("t")])
    }

    @MainActor func testHandleNormalRomajiEnableMarkedTextWorkaround() {
        let ctx = StateMachineTestContext(enableMarkedTextWorkaround: true)
        // 未確定文字列で"あ"を表示
        ctx.step(printableKeyEventAction(character: "a"), [.markedPlain("あ")])
        // あは確定し、未確定文字列で"い"を表示
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("あ"), .markedPlain("い")])
        // Enterでも確定する。未確定文字列の確定だけして改行させないようにtrueを返す
        ctx.step(enterAction, [.fixedText("い")])
        ctx.step(printableKeyEventAction(character: "u"), [.markedPlain("う")])
        // ESCでも確定する
        ctx.step(cancelAction, [.fixedText("う")], returns: false)
        ctx.step(printableKeyEventAction(character: "e"), [.markedPlain("え")])
        // Backspaceでも確定する
        ctx.step(backspaceAction, [.fixedText("え")], returns: false)
        // 母音以外も1文字で登録されているキーは対象
        ctx.step(printableKeyEventAction(character: "."), [.markedPlain("。")])
        // 他のアルファベットキーでも確定する
        ctx.step(printableKeyEventAction(character: "k"), [.fixedText("。"), .markedPlain("k")])
    }

    @MainActor func testHandleNormalChangeModeEnableMarkedTextWorkaround() {
        let ctx = StateMachineTestContext(enableMarkedTextWorkaround: true)
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana), .markedPlain("[カナ]")])
        ctx.step(printableKeyEventAction(character: "q"),
                 [.emptyMarked, .modeChanged(.hiragana), .markedPlain("[かな]")])
        ctx.step(printableKeyEventAction(character: "l"),
                 [.emptyMarked, .modeChanged(.direct), .markedPlain("[英数]")])
        ctx.step(printableKeyEventAction(character: "q"), [.emptyMarked], returns: false)
        ctx.step(hiraganaAction, [.modeChanged(.hiragana), .markedPlain("[かな]")])
        ctx.step(cancelAction, [.emptyMarked], returns: false)
        ctx.step(kanaKeyAction, [.modeChanged(.hiragana)])
    }

    @MainActor func testHandleNormalToggleDirectEnableMarkedTextWorkaround() {
        // toggleDirectにはデフォルトのキー割り当てがないのでCtrl-\を割り当てておく。
        Global.keyBinding = KeyBindingSet.defaultKeyBindingSet.update(
            for: .toggleDirect, inputs: [KeyBinding.Input(key: .character("\\"), modifierFlags: .control)])
        let ctx = StateMachineTestContext(enableMarkedTextWorkaround: true)
        ctx.step(toggleDirectAction, [.modeChanged(.direct), .markedPlain("[英数]")])
        // 2回目は直前のワークアラウンドの未確定文字列をクリアしてhandleNormalに遷移する
        ctx.step(toggleDirectAction, [.emptyMarked, .modeChanged(.hiragana), .markedPlain("[かな]")])
    }

    /// Chromiumは未確定文字列がないときの1文字の確定を元のキーの入力としてページに渡すので、いったん未確定文字列にしてから確定する
    @MainActor func testFixesCharacterThroughMarkedText() {
        let client = MockTextInput()
        let ctx = StateMachineTestContext(fixesCharacterThroughMarkedText: true, textInput: client)
        for (key, text) in [("-", "ー"), ("[", "「"), ("]", "」"), (",", "、"), (".", "。"), ("a", "あ")] as [(Character, String)] {
            ctx.step(printableKeyEventAction(character: key), [.markedPlain(text)])
            XCTAssertTrue(ctx.stateMachine.hasImmediateText)
            XCTAssertEqual(client.markedText, text)
            // キー処理が終わったあとに、次のキーを待たずに確定する
            ctx.stateMachine.fixImmediateText()
            ctx.expect([.fixedText(text)])
            XCTAssertFalse(ctx.stateMachine.hasImmediateText)
            XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        }
        XCTAssertEqual(client.text, "ー「」、。あ")
        // 確定したあとにもう一度呼ばれてもなにもしない
        ctx.stateMachine.fixImmediateText()
        ctx.expect()
        // カタカナモード
        ctx.step(toggleKanaAction, [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "a"), [.markedPlain("ア")])
        ctx.stateMachine.fixImmediateText()
        ctx.expect([.fixedText("ア")])
    }

    /// 確定する前に次のキーが来たら、先に確定してから次のキーを処理する
    @MainActor func testFixesCharacterThroughMarkedTextNextKey() {
        let ctx = StateMachineTestContext(fixesCharacterThroughMarkedText: true)
        ctx.step(printableKeyEventAction(character: "-"), [.markedPlain("ー")])
        ctx.step(printableKeyEventAction(character: "["), [.fixedText("ー"), .markedPlain("「")])
        ctx.step(printableKeyEventAction(character: "k"), [.fixedText("「"), .markedPlain("k")])
        // ローマ字の未確定文字列があるところから確定するときは、これまでどおりすぐ確定する
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("か")])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "-"), [.fixedText("ん"), .markedPlain("ー")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.fixedText("ー"), .composing("あ")])
        ctx.step(enterAction, [.fixedText("あ")])
        // enableMarkedTextWorkaroundと違い、Enterやバックスペースは横取りしない
        ctx.step(printableKeyEventAction(character: "-"), [.markedPlain("ー")])
        ctx.step(enterAction, [.fixedText("ー")], returns: false)
        ctx.step(printableKeyEventAction(character: "-"), [.markedPlain("ー")])
        ctx.step(backspaceAction, [.fixedText("ー")], returns: false)
        ctx.step(printableKeyEventAction(character: "-"), [.markedPlain("ー")])
        ctx.step(printableKeyEventAction(character: "l"), [.fixedText("ー"), .modeChanged(.direct)])
    }

    /// 半角の記号や直接入力は元のキーと同じ文字なので、未確定文字列にしない
    @MainActor func testFixesCharacterThroughMarkedTextHalfWidth() {
        let ctx = StateMachineTestContext(fixesCharacterThroughMarkedText: true)
        ctx.step(shiftKey("!", "1"), [.fixedText("!")])
        ctx.step(shiftKey("(", "8"), [.fixedText("(")])
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("1")])
        XCTAssertFalse(ctx.stateMachine.hasImmediateText)
    }

    @MainActor func testFixesCharacterThroughMarkedTextEisu() {
        let ctx = StateMachineTestContext(inputMode: .eisu, fixesCharacterThroughMarkedText: true)
        ctx.step(printableKeyEventAction(character: "a"), [.markedPlain("ａ")])
        // 続けて打っても全角英数のまま処理する
        ctx.step(printableKeyEventAction(character: "q"), [.fixedText("ａ"), .markedPlain("ｑ")])
        ctx.step(printableKeyEventAction(character: "-"), [.fixedText("ｑ"), .markedPlain("－")])
        ctx.stateMachine.commitComposition()
        ctx.expect([.fixedText("－")])
    }

    /// 単語登録中は未確定文字列があるので、これまでどおり登録欄に入れる
    @MainActor func testFixesCharacterThroughMarkedTextRegistering() {
        let ctx = StateMachineTestContext(fixesCharacterThroughMarkedText: true)
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedText(MarkedText([.plain("[登録：あ]")]))])
        ctx.step(printableKeyEventAction(character: "-"),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .plain("ー")]))])
        XCTAssertFalse(ctx.stateMachine.hasImmediateText)
    }

    /// クリックなどで入力先が確定を求めたときに、確定前の文字が消えない
    @MainActor func testCommitCompositionFixedWorkaroundText() {
        let ctx = StateMachineTestContext(fixesCharacterThroughMarkedText: true)
        ctx.step(printableKeyEventAction(character: "-"), [.markedPlain("ー")])
        ctx.stateMachine.commitComposition()
        ctx.expect([.fixedText("ー")])
        ctx.stateMachine.fixImmediateText()
        ctx.expect()

        let workaround = StateMachineTestContext(enableMarkedTextWorkaround: true)
        workaround.step(printableKeyEventAction(character: "a"), [.markedPlain("あ")])
        // こちらは次のキーで確定するので、すぐには確定しない
        XCTAssertFalse(workaround.stateMachine.hasImmediateText)
        workaround.stateMachine.commitComposition()
        workaround.expect([.fixedText("あ")])
    }

    @MainActor func testFixesCharacterThroughMarkedTextBundleIdentifier() {
        for bundleIdentifier in ["com.google.Chrome", "com.google.Chrome.canary", "com.google.Chrome.app.abcdef",
                                 "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser"] {
            XCTAssertTrue(StateMachine.fixesCharacterThroughMarkedText(bundleIdentifier: bundleIdentifier), bundleIdentifier)
        }
        for bundleIdentifier in ["com.apple.Safari", "org.mozilla.firefox", "com.apple.TextEdit", "com.google.ChromeRemoteDesktop"] {
            XCTAssertFalse(StateMachine.fixesCharacterThroughMarkedText(bundleIdentifier: bundleIdentifier), bundleIdentifier)
        }
        XCTAssertFalse(StateMachine.fixesCharacterThroughMarkedText(bundleIdentifier: nil))
    }

    @MainActor func testHandleNormalNAndHyphen() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "-"), [.fixedText("ん"), .fixedText("ー")])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("ん"), .fixedText("1")])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(shiftKey("!", "1"), [.fixedText("ん"), .fixedText("!")])
    }

    @MainActor func testHandleNormalRomajiNAndSpace() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: " "), [.fixedText("ん ")])
    }

    @MainActor func testHandleNormalRomajiNQ() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("ん"), .modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("ン"), .modeChanged(.hiragana)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("ﾝ"), .modeChanged(.hiragana)])
    }

    @MainActor func testHandleNormalRomajiKanaRuleQ() {
        Global.kanaRule = try! Romaji(source: "tq,たん", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t"), [.markedPlain("t")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("たん")])
    }

    @MainActor func testHandleNormalRomajiKanaRuleAzik() {
        Global.kanaRule = try! Romaji(source: [";,っ", ":,<shift>;"].joined(separator: "\n"), initialRomaji: nil)
        let ctx = StateMachineTestContext(inputMode: .direct)
        // direct時はmacSKKでは処理しない
        ctx.step(shiftKey(":", ";"), returns: false)
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        // 非StickyShiftでシフトなしで ";" 入力時は "っ" が入力される
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: ";", characterIgnoringModifiers: ";")),
                 [.fixedText("っ")])
        // ひらがなモード時はローマ字かな変換テーブルが参照され "っ" がシフトを押しながら入力されたとする
        ctx.step(shiftKey(":", ";"), [.composing("っ")])
    }

    @MainActor func testHandleNormalOkuriRuleWithoutShift() {
        // 通常モードで `gq,が<okuri>い` ルールがある状態で gq を入力すると "がい" が確定入力される
        Global.kanaRule = try! Romaji(source: "gq,が<okuri>い", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "g"), [.markedPlain("g")])
        ctx.step(printableKeyEventAction(character: "q"), [.fixedText("がい")])
    }

    @MainActor func testHandleNormalOkuriRuleWithShift() {
        // 通常モードで `gq,が<okuri>い` ルールがある状態で g + Shift+Q を入力すると
        // "が" が確定入力され、"い" が読みとしてcomposingに入る
        Global.kanaRule = try! Romaji(source: "gq,が<okuri>い", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "g"), [.markedPlain("g")])
        ctx.step(printableKeyEventAction(character: "q", withShift: true),
                 [.fixedText("が"), .composing("い")])
    }

    @MainActor func testHandleNormalRomajiKanaRuleN() {
        Global.kanaRule = try! Romaji(source: ["nn,ん", "a,あ"].joined(separator: "\n"), initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
    }

    // https://github.com/mtgto/macSKK/issues/455
    @MainActor func testHandleNormalKanaRuleShiftSemicolon() {
        Global.kanaRule = try! Romaji(source: ";,っ\nz:,：\n:,<shift>;", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        // 英字配列で `:` 入力 (`:` はShift+;)
        ctx.step(shiftKey(":", ";"), [.fixedText("：")])
    }

    @MainActor func testHandleNormalSpace() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "s"), [.markedPlain("s")])
        ctx.step(printableKeyEventAction(character: " "), [.fixedText(" ")])
    }

    @MainActor func testHandleNormalSpaceCustomized() {
        Global.keyBinding = KeyBindingSet(id: "spaceCustomized", values: [
            KeyBinding(.space, [
                KeyBinding.Input(key: .character("."), modifierFlags: []),
                KeyBinding.Input(key: .character("n"), modifierFlags: [.control])
            ])
        ])
        let ctx = StateMachineTestContext()
        // 変換開始や変換中じゃないので入力キーがそのまま入力される
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("1")])
        // Ctrlを含むキー入力は無視して本来の挙動を優先する
        ctx.step(ctrlNAction, returns: false)
    }

    @MainActor func testHandleNormalTab() {
        let ctx = StateMachineTestContext()
        // Normal時はタブは処理しない (Composingでは補完に使用する)
        ctx.step(tabAction, returns: false)
    }

    @MainActor func testHandleNormalEnter() {
        let ctx = StateMachineTestContext()
        // 未入力状態ならfalse
        ctx.step(enterAction, returns: false)
    }

    @MainActor func testHandleNormalEisu() {
        let ctx = StateMachineTestContext()
        // Normal時は英数キーは無視する
        ctx.step(eisuKeyAction)
    }

    @MainActor func testHandleNormalSpecialSymbol() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "-"), [.fixedText("〜")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: ","), [.fixedText("‥")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("…")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "/"), [.fixedText("・")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "h"), [.fixedText("←")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "j"), [.fixedText("↓")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "k"), [.fixedText("↑")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "l"), [.fixedText("→")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: " "), [.fixedText("　")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(shiftKey("(", "9"), [.fixedText("（")])
    }

    @MainActor func testHandleNormalNoAlphabet() {
        let ctx = StateMachineTestContext()
        ctx.step(shiftKey(":", ";"), [.fixedText(":")])
        ctx.step(shiftKey("!", "1"), [.fixedText("!")])
        ctx.step(shiftKey("@", "2"), [.fixedText("@")])
        ctx.step(shiftKey("#", "3"), [.fixedText("#")])
        ctx.step(printableKeyEventAction(character: ","), [.fixedText("、")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("。")])
        ctx.step(printableKeyEventAction(character: "-"), [.fixedText("ー")])
        ctx.step(shiftKey("<", ","), [.fixedText("<")])
        ctx.step(printableKeyEventAction(character: "5"), [.fixedText("5")])
    }

    @MainActor func testHandleNormalNoAlphabetRomajiKanaRule() {
        Global.kanaRule = try! Romaji(source: "0a,あ", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "0"), [.markedPlain("0")])
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
    }

    @MainActor func testHandleNormalUnregisteredKeyEventWithModifiers() {
        let ctx = StateMachineTestContext()
        // キーバインドとして登録されてないC-kはhandleはfalseを返す
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: "k", characterIgnoringModifiers: "k", modifierFlags: .control)),
                 returns: false)
        // Cmd-cもhandleせずfalseを返す
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: "c", characterIgnoringModifiers: "c", modifierFlags: .command)),
                 returns: false)
    }

    @MainActor func testHandleNormalNoAlphabetEisu() {
        let ctx = StateMachineTestContext(inputMode: .eisu)
        ctx.step(printableKeyEventAction(character: "5"), [.fixedText("５")])
        ctx.step(shiftKey("%", "5"), [.fixedText("％")])
        ctx.step(printableKeyEventAction(character: "/"), [.fixedText("／")])
        ctx.step(printableKeyEventAction(character: " "), [.fixedText("　")])
    }

    @MainActor func testHandleNormalUpDownPagedown() {
        let ctx = StateMachineTestContext()
        ctx.step(upKeyAction, returns: false)
        ctx.step(downKeyAction, returns: false)
        ctx.step(pagedownKeyAction, returns: false)
    }

    @MainActor func testHandleNormalPrintableDirect() {
        let ctx = StateMachineTestContext(inputMode: .direct)
        ctx.step(printableKeyEventAction(character: "c"), returns: false)
        ctx.step(printableKeyEventAction(character: "c", withShift: true), returns: false)
        // 変換候補選択画面で登録解除へ遷移するキー。Normalではなにも起きない
        ctx.step(printableKeyEventAction(character: "x", withShift: true), returns: false)
        // 変換候補選択画面で前の候補へ遷移するキー。Normalではなにも起きない
        ctx.step(printableKeyEventAction(character: "x"), returns: false)
        ctx.step(printableKeyEventAction(character: "l"), returns: false)
        ctx.step(printableKeyEventAction(character: "l", withShift: true), returns: false)
        ctx.step(printableKeyEventAction(character: "q"), returns: false)
        ctx.step(printableKeyEventAction(character: "q", withShift: true), returns: false)
    }

    @MainActor func testHandleNormalPrintableEisu() {
        let ctx = StateMachineTestContext(inputMode: .eisu)
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("ａ")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.fixedText("Ａ")])
        ctx.step(printableKeyEventAction(character: "l"), [.fixedText("ｌ")])
        ctx.step(printableKeyEventAction(character: "l", withShift: true), [.fixedText("Ｌ")])
    }

    @MainActor func testHandleNormalRegistering() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        ctx.step(printableKeyEventAction(character: "i"),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .plain("い")]))])
        ctx.step(printableKeyEventAction(character: "u", withShift: true),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .plain("い"), .markerCompose, .plain("う")]))])
    }

    @MainActor func testHandleNormalStickyShift() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: ";"), [.fixedText("；")])

        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("い")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("い*")])
        ctx.step(printableKeyEventAction(character: "j"), [.composing("い*j")])
    }

    @MainActor func testHandleNormalStickyShiftCustomized() {
        let ctx = StateMachineTestContext(inputMode: .direct)
        // zキーをStickyShiftにカスタマイズしているという設定。directモードなのでなにもしない
        ctx.step(Action(keyBind: .stickyShift,
                        event: generateNSEvent(character: "z", characterIgnoringModifiers: "z")),
                 returns: false)
    }

    @MainActor func testHandleNormalToggleDirect() {
        let ctx = StateMachineTestContext()
        ctx.step(toggleDirectAction, [.modeChanged(.direct)])
        ctx.step(toggleDirectAction, [.modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        // カタカナからも直接入力に切り替わる
        ctx.step(toggleDirectAction, [.modeChanged(.direct)])
        // 直接入力からは常にひらがなに戻る
        ctx.step(toggleDirectAction, [.modeChanged(.hiragana)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        // 半角カナからも直接入力に切り替わる
        ctx.step(toggleDirectAction, [.modeChanged(.direct)])
        // 直前が半角カナでもひらがなに戻る
        ctx.step(toggleDirectAction, [.modeChanged(.hiragana)])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .hiragana)
    }

    @MainActor func testHandleNormalToggleDirectFromEisu() {
        let ctx = StateMachineTestContext(inputMode: .eisu)
        // 全角英数からも直接入力に切り替わる
        ctx.step(toggleDirectAction, [.modeChanged(.direct)])
        ctx.step(toggleDirectAction, [.modeChanged(.hiragana)])
    }

    @MainActor func testHandleRegisteringToggleDirect() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        // 単語登録中はmarkedTextを再送信する
        ctx.step(toggleDirectAction, [.modeChanged(.direct), .markedPlain("[登録：あ]")])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
        // 直接入力からひらがなに戻すときもmarkedTextを再送信する
        ctx.step(toggleDirectAction, [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .hiragana)
    }

    @MainActor func testHandleNormalCtrlJ() {
        let ctx = StateMachineTestContext(inputMode: .direct)
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        // 複数回CtrlJ打ったときにイベントは毎回発生する
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "l", withShift: false), [.modeChanged(.direct)])
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "l", withShift: true), [.modeChanged(.eisu)])
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "q", withShift: false), [.modeChanged(.katakana)])
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
    }
    
    @MainActor func testHandleNormalKanaKeyAsSameAsCtrlJ() {
        let ctx = StateMachineTestContext()
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(kanaKeyAction, [.modeChanged(.hiragana)])
    }

    @MainActor func testHandleNormalQ() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.hiragana)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hiragana)])
    }

    @MainActor func testHandleNormalShiftQ() {
        let ctx = StateMachineTestContext()
        // 直接入力
        ctx.step(printableKeyEventAction(character: "l"), [.modeChanged(.direct)])
        ctx.step(printableKeyEventAction(character: "q", withShift: true), returns: false)
        // 英数入力
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "l", withShift: true), [.modeChanged(.eisu)])
        ctx.step(printableKeyEventAction(character: "q", withShift: true), [.fixedText("Ｑ")])
        // ひらがな入力
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "q", withShift: true), [.composing()])
        // 二回目は何も起きない
        ctx.step(printableKeyEventAction(character: "q", withShift: true))
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "q", withShift: true), [.fixedText("あ"), .composing()])
    }

    @MainActor func testHandleNormalCtrlQ() {
        let directCtx = StateMachineTestContext(inputMode: .direct)
        directCtx.step(hankakuKanaAction, returns: false)

        let ctx = StateMachineTestContext(inputMode: .katakana)
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hiragana)])
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
    }

    @MainActor func testHandleNormalCancel() {
        let ctx = StateMachineTestContext()
        ctx.step(cancelAction, returns: false)
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：え]")])
        ctx.step(cancelAction, [.composing("え")])
        ctx.step(cancelAction, [.emptyMarked])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(cancelAction, [.fixedText("ん")])
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(cancelAction, [.emptyMarked])
    }

    @MainActor func testHandleNormalCancelRomajiOnly() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("k")])
        ctx.step(cancelAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        ctx.step(leftKeyAction, returns: false)
    }

    // キャンセルしたときにmarkedTextを二重送信しない
    @MainActor func testHandleComposingCancelSendsMarkedTextOnce() {
        let ctx = StateMachineTestContext()
        // "k" は確定する文字列がないので空のmarkedTextだけが1回流れる
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("k")])
        ctx.step(cancelAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)

        // 単語登録中はaddFixedTextがmarkedTextの更新も行うので、そちらも1回だけになること
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])

        // "n" は "ん" として登録中の単語に追加される
        ctx.step(printableKeyEventAction(character: "n"),
                 [.markedText(MarkedText([.plain(prompt), .plain("n")]))])
        ctx.step(cancelAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("ん")]))])

        // "k" は確定する文字列がないので未確定ローマ字が消えるだけ
        ctx.step(printableKeyEventAction(character: "k"),
                 [.markedText(MarkedText([.plain(prompt), .plain("ん"), .plain("k")]))])
        ctx.step(cancelAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("ん")]))])
    }

    @MainActor func testHandleNormalArrowKeys() {
        let ctx = StateMachineTestContext()
        ctx.step(leftKeyAction, returns: false)
        ctx.step(rightKeyAction, returns: false)
        ctx.step(downKeyAction, returns: false)
        ctx.step(upKeyAction, returns: false)
        // シフトキーを押しながら矢印キーを押したときも矢印アクションとして扱われ、falseが返る
        let shiftRightKeyAction = Action(keyBind: .right, event: generateNSEvent(character: "\u{63235}", characterIgnoringModifiers: "\u{63235}", modifierFlags: [.function, .numericPad, .shift]))
        ctx.step(shiftRightKeyAction, returns: false)
    }

    @MainActor func testHandleNormalCtrlAEY() {
        let ctx = StateMachineTestContext()
        ctx.step(startOfLineAction, returns: false)
        ctx.step(endOfLineAction, returns: false)
        ctx.step(registerPasteAction, returns: false)
    }

    @MainActor func testHandleNormalAbbrev() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.step(printableKeyEventAction(character: "l"), [.composing("al")])
        ctx.step(printableKeyEventAction(character: "l", withShift: true), [.composing("alL")])
        ctx.step(toggleAndFixKanaAction, [.composing("alLq")])
        ctx.step(printableKeyEventAction(character: "q", withShift: true), [.composing("alLqQ")])
        ctx.step(shiftKey("_", "-"), [.composing("alLqQ_")])
        ctx.step(shiftKey("<", ","), [.composing("alLqQ_<")])
        ctx.step(shiftKey(">", "."), [.composing("alLqQ_<>")])
        ctx.step(shiftKey("?", "/"), [.composing("alLqQ_<>?")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("alLqQ_<>?A")])
    }

    @MainActor func testHandleNormalAbbrevPrevMode() {
        let ctx = StateMachineTestContext()
        // カタカナモードにしておく
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.step(enterAction, [.fixedText("a"), .modeChanged(.katakana)])
        // 半角カナモード
        ctx.step(hankakuKanaAction, [.modeChanged(.hankaku)])
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "b"), [.composing("b")])
        ctx.step(cancelAction, [.emptyMarked, .modeChanged(.hankaku)])
    }

    @MainActor func testHandleNormalAbbrevRegisteringPrevMode() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：a]")])
        ctx.step(printableKeyEventAction(character: "q"),
                 [.modeChanged(.katakana), .markedPlain("[登録：a]")])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain("[登録：a]"), .plain("エ")]))])
        ctx.step(printableKeyEventAction(character: "/"),
                 [.modeChanged(.direct),
                  .markedText(MarkedText([.plain("[登録：a]"), .plain("エ"), .markerCompose]))])
        ctx.step(printableKeyEventAction(character: "b"),
                 [.markedText(MarkedText([.plain("[登録：a]"), .plain("エ"), .markerCompose, .plain("b")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[[登録：b]]")])
        ctx.step(printableKeyEventAction(character: "b"),
                 [.markedText(MarkedText([.plain("[[登録：b]]"), .plain("b")]))])
        ctx.step(printableKeyEventAction(character: "i"),
                 [.markedText(MarkedText([.plain("[[登録：b]]"), .plain("び")]))])
        ctx.step(enterAction,
                 [.modeChanged(.katakana),
                  .markedText(MarkedText([.plain("[登録：a]"), .plain("エび")]))])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .katakana)
        ctx.step(enterAction, [.modeChanged(.hiragana), .fixedText("エび")])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .hiragana)
    }
    
    @MainActor func testHandleAbbrevUnegisteringPrevMode() {
        Global.dictionary.setEntries(["a": [Word("エイ")]])
        let ctx = StateMachineTestContext()
        let unregisterPrompt = "a /エイ/ を削除します(yes/no)"
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("エイ")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain(unregisterPrompt)])
        ctx.step(printableKeyEventAction(character: "y"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("y")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("ye")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("yes")]))])
        ctx.step(enterAction, [.modeChanged(.hiragana), .emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .hiragana)
    }

    @MainActor func testHandleNormalAbbrevCompletion() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.stateMachine.completion = .yomi(["apple"], 0)
        ctx.step(tabAction, [.composing("apple")])
        // abbrevモードでTab補完して確定したとき前のモードに戻す
        ctx.step(enterAction, [.fixedText("apple"), .modeChanged(.hiragana)])
    }

    @MainActor func testHandleNormalOptionModifier() {
        let ctx = StateMachineTestContext()

        let event = generateNSEvent(
            character: "Ω",
            characterIgnoringModifiers: "z",
            modifierFlags: [.option])
        let action = Action(keyBind: nil, event: event)

        ctx.step(action, [.fixedText("Ω")])
    }

    @MainActor func testHandleNormalDirectAbbrev() {
        let ctx = StateMachineTestContext(inputMode: .direct)

        let event = generateNSEvent(
            character: ";",
            characterIgnoringModifiers: ";",
            modifierFlags: [.control])
        let action = Action(keyBind: .directAbbrev, event: event)

        ctx.step(action, [.modeChanged(.direct), .composing()])
    }

    @MainActor func testHandleComposingNandQ() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "o", withShift: true),
                 [.composing("お")], yomi: [.other("お")])
        // 「おn」の読みは未確定ローマ字を含まない「お」なのでremoveDuplicatesにより送信されない
        ctx.step(printableKeyEventAction(character: "n"), [.composing("おn")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("オン")], yomi: [.other("")])
        // 以降のyomiEventはいずれも空文字列でありremoveDuplicatesにより送信されない
        ctx.step(printableKeyEventAction(character: "q", withShift: false), [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("ン"), .modeChanged(.hiragana)])
    }

    @MainActor func testHandleComposingVandQ() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "v", withShift: true),
                 [.composing("v")], yomi: [.other("")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("ゔ")], yomi: [.other("ゔ")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("ヴ")], yomi: [.other("")])
        ctx.step(printableKeyEventAction(character: "q", withShift: false), [.modeChanged(.katakana)])
        // 直前のyomiEventと同じ空文字列なのでremoveDuplicatesにより送信されない
        ctx.step(printableKeyEventAction(character: "v", withShift: true), [.composing("v")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("ヴ")], yomi: [.other("ゔ")])
    }

    @MainActor func testHandleComposingYomi() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "s", withShift: true),
                 [.composing("s")], yomi: [.other("")])
        // カタカナモードでも読みにはひらがなが流れる
        ctx.step(printableKeyEventAction(character: "o"), [.composing("ソ")], yomi: [.other("そ")])
        // 「ソt」の読みは「そ」のままなのでremoveDuplicatesにより送信されない
        ctx.step(printableKeyEventAction(character: "t"), [.composing("ソt")])
        // tのように未確定のローマ字が入力中の場合はローマ字の前までが送信される
        ctx.step(printableKeyEventAction(character: "t"), [.composing("ソッt")], yomi: [.other("そっ")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("ソット")], yomi: [.other("そっと")])
        // 送り仮名の入力が始まると空文字列が送信される
        ctx.step(printableKeyEventAction(character: "k", withShift: true),
                 [.composing("ソット*k")], yomi: [.other("")])
    }

    @MainActor func testHandleComposingYomiQ() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "t", withShift: true),
                 [.composing("t")], yomi: [.other("")])
        // 読みは空文字列のままなのでremoveDuplicatesにより送信されない
        ctx.step(printableKeyEventAction(character: "y"), [.composing("ty")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("ちょ")], yomi: [.other("ちょ")])
        // カタカナで確定した
        ctx.step(toggleAndFixKanaAction, [.fixedText("チョ")], yomi: [.other("")])
        XCTAssertEqual(Global.dictionary.userDict?.refer("ちょ", option: nil), [])
    }

    @MainActor func testHandleComposingYomiQRegisterDict() {
        // qキーで確定したときにカタカナ変換後の単語をユーザー辞書に登録する
        Global.registerKatakana = true
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "o", withShift: true),
                 [.composing("お")], yomi: [.other("お")])
        // カタカナで確定した
        ctx.step(toggleAndFixKanaAction, [.fixedText("オ")], yomi: [.other("")])
        XCTAssertEqual(Global.dictionary.userDict?.refer("お", option: nil), [Word("オ")])
    }

    @MainActor func testHandleComposingContainNumber() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "1"), [.composing("あ1")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("あ1s")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("あ1す")])
        // シフトを押しながらでもアルファベットじゃなければ送り仮名入力にはならない
        ctx.step(shiftKey("!", "1"), [.composing("あ1す!")])
        // .は特殊な変換のほうが優先される
        ctx.step(printableKeyEventAction(character: "."), [.composing("あ1す!。")])
        ctx.step(printableKeyEventAction(character: "s", withShift: true), [.composing("あ1す!。*s")])
        // 送り仮名で非アルファベットは無視され、inputMethodEventにも送信されない
        ctx.step(printableKeyEventAction(character: "2"))
        ctx.step(printableKeyEventAction(character: "t"), [.composing("あ1す!。*t")])
    }

    @MainActor func testHandleComposingEnter() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("k")])
        ctx.step(enterAction, [.emptyMarked])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(enterAction, [.fixedText("ん")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("s")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("す")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("す*")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("す*s")])
        ctx.step(enterAction, [.fixedText("す")])
        ctx.step(printableKeyEventAction(character: "t"), [.markedPlain("t")])
        // ローマ字1文字目はシフトなし、2文字目シフトありだと入力開始
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("た")])
        ctx.step(enterAction, [.fixedText("た")])
    }

    @MainActor func testHandleComposingToggleDirect() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("あ")])
        // 未確定文字列は現在のモードで確定する
        ctx.step(toggleDirectAction, [.fixedText("あ"), .modeChanged(.direct)])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
    }

    @MainActor func testHandleComposingToggleDirectOkuriari() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("s")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("す")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("す*")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("す*s")])
        // 送り仮名入力中でも確定してモードを切り替える
        ctx.step(toggleDirectAction, [.fixedText("す"), .modeChanged(.direct)])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
    }

    @MainActor func testHandleComposingToggleDirectAbbrev() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        // Abbrev中は元のモードに戻してからトグルするので直接入力になる
        ctx.step(toggleDirectAction,
                 [.fixedText("a"), .modeChanged(.hiragana), .modeChanged(.direct)])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct, "Abbrev中は元のモードに戻してからトグルするので直接入力になる")
    }

    @MainActor func testHandleSelectingToggleDirectAbbrev() {
        Global.dictionary.setEntries(["a": [Word("あ")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("あ")])
        // 選択中の変換候補で確定し、Abbrevに入る前のモードに戻した上でトグルする
        ctx.step(toggleDirectAction,
                 [.fixedText("あ"), .modeChanged(.hiragana), .modeChanged(.direct)])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct, "composing経由のAbbrevトグルと同じ結果になる")
    }

    @MainActor func testHandleComposingEnterNewLine() {
        Global.enterNewLine = true
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("k")])
        ctx.step(enterAction, [.emptyMarked], returns: false)
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(enterAction, [.fixedText("ん")], returns: false)
        ctx.step(printableKeyEventAction(character: "s", withShift: true), [.composing("s")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("さ")])
        ctx.step(enterAction, [.fixedText("さ")], returns: false)
    }

    @MainActor func testHandleComposingBackspace() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: ";"), [.composing()], yomi: [.other("")])
        // 未確定ローマ字だけの間は読みが空文字列のままなのでyomiEventは送信されない
        ctx.step(printableKeyEventAction(character: "s", withShift: true), [.composing("s")])
        ctx.step(printableKeyEventAction(character: "h", withShift: true), [.composing("sh")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true),
                 [.composing("しゅ")], yomi: [.other("しゅ")])
        ctx.step(backspaceAction, [.composing("し")], yomi: [.other("し")])
        // 送り仮名の入力が始まると空文字列が送信される
        ctx.step(printableKeyEventAction(character: "t", withShift: true),
                 [.composing("し*t")], yomi: [.other("")])
        // 送り仮名が空になっても送り仮名入力中なので読みは空文字列のまま
        ctx.step(backspaceAction, [.composing("し*")])
        ctx.step(backspaceAction, [.composing("し")], yomi: [.other("し")])
        ctx.step(backspaceAction, [.composing()], yomi: [.other("")])
        ctx.step(backspaceAction, [.emptyMarked])
    }

    @MainActor func testHandleComposingSpaceOkurinashi() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：と]")])
    }

    @MainActor func testHandleComposingPrefix() {
        Global.dictionary.setEntries(["あ>": [Word("亜")], "あ": [Word("阿")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey(">", "."), [.selecting("亜")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("阿")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ>]")])
    }

    @MainActor func testHandleComposingPrefixN() {
        Global.dictionary.setEntries(["あん>": [Word("暗")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("あn")])
        ctx.step(shiftKey(">", "."), [.selecting("暗")])
    }

    @MainActor func testHandleComposingPrefixAbbrev() {
        Global.dictionary.setEntries(["A": [Word("Å")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("A")])
        // Abbrev入力時は>で接頭辞変換しない
        ctx.step(shiftKey(">", "."), [.composing("A>")])
        // Abbrev入力時も接頭辞として検索する
        ctx.step(printableKeyEventAction(character: " "), [.selecting("Å")])
    }
    
    @MainActor func testHandleComposingAbbrevSlash() {
        Global.dictionary.setEntries(["/": [Word("／")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "/"), [.composing("/")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("／")])
    }

    @MainActor func testHandleComposingAbbrevBackspace() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        // AbbrevモードでBackspaceしたときは直前のモードに戻る (cancelと同じ)
        ctx.step(backspaceAction, [.modeChanged(.hiragana), .emptyMarked])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(backspaceAction, [.modeChanged(.katakana), .emptyMarked])
    }

    @MainActor func testHandleComposingSuffix() {
        Global.dictionary.setEntries([">あ": [Word("亜")], "あ": [Word("阿")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("阿")])
        ctx.step(shiftKey(">", "."), [.fixedText("阿"), .composing(">")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing(">あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("亜")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("阿")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：>あ]")])
    }

    // ">" 単体を変換したときに空見出しで辞書登録しないこと (エンバグ防止)。
    // ">" を除くと読みが空になるため接頭辞・接尾辞変換とはみなさず、">" をそのまま
    // 見出しとして変換する。以前は dropLast で空読みになり " /＞/" が登録されていた。
    @MainActor func testHandleComposingConvertLoneGreaterThan() {
        Global.dictionary.setEntries([">": [Word("＞")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: ">", characterIgnoringModifier: ".", withShift: true),
                 [.composing(">")])
        // ">" 単体は接頭辞変換せず ">" を見出しとして変換する
        ctx.step(printableKeyEventAction(character: " "), [.selecting("＞")])
        // Abbrevで確定したので元のモードに戻る
        ctx.step(enterAction, [.fixedText("＞"), .modeChanged(.hiragana)])
        XCTAssertEqual(Global.dictionary.refer(""), [], "空見出しでは辞書登録しない (エンバグ防止)")
        XCTAssertEqual(Global.dictionary.refer(">"), [Word("＞")], "\">\" を見出しとして登録する")
    }

    @MainActor func testHandleComposingNumber() {
        let entries = ["だい#": [Word("第#1"), Word("第#0"), Word("第#2"), Word("第#3")], "だい2": [Word("第2")]]
        Global.dictionary.dicts.append(ReadonlyMemoryDict(entries: entries))

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "d", withShift: true), [.composing("d")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("だ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("だい")])
        ctx.step(printableKeyEventAction(character: "1"), [.composing("だい1")])
        ctx.step(printableKeyEventAction(character: "0"), [.composing("だい10")])
        ctx.step(printableKeyEventAction(character: "2"), [.composing("だい102")])
        ctx.step(printableKeyEventAction(character: "4"), [.composing("だい1024")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第１０２４")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第1024")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第一〇二四")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第千二十四")])
        ctx.step(printableKeyEventAction(character: "d", withShift: true),
                 [.fixedText("第千二十四"), .composing("d")])
        XCTAssertEqual(Global.dictionary.userDict?.refer("だい#", option: nil), [Word("第#3")], "ユーザー辞書には#形式で保存する")
        ctx.step(printableKeyEventAction(character: "a"), [.composing("だ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("だい")])
        ctx.step(printableKeyEventAction(character: "2"), [.composing("だい2")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第2")])
        ctx.step(enterAction, [.fixedText("第2")])
        XCTAssertEqual(Global.dictionary.userDict?.refer("だい2", option: nil), [Word("第2")], "数値変換より通常のエントリを優先する")
    }

    @MainActor func testHandleComposingStartConvertWithRanker() {
        final class Scorer: CandidateScorer, @unchecked Sendable {
            var context: String?
            var candidates: [String]?
            func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? {
                self.context = context
                self.candidates = candidates
                return candidates.map { $0 == "帰還" ? 0 : -10 }
            }
        }
        let scorer = Scorer()
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.dictionary.setEntries(["きかん": [Word("期間")]])
        Global.dictionary.dicts.append(ReadonlyMemoryDict(entries: ["きかん": [Word("期間"), Word("機関"), Word("帰還")]]))

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("き")])
        ctx.step(printableKeyEventAction(character: "k"), [.composing("きk")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("きか")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("きかn")])
        // 左文脈があっても、前に選んだ「期間」(ユーザー辞書の先頭) は先頭に固定し、採点しない。残りを文脈で並べ替える
        ctx.step(printableKeyEventAction(character: " "), [.selecting("期間")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("帰還")])
        XCTAssertEqual(scorer.context, "あ")
        XCTAssertEqual(scorer.candidates, ["機関", "帰還"])
    }

    /// 単語登録の案を返す採点器。頼まれた読みと見せた候補を覚えておく
    private final class SuggestionScorer: CandidateScorer, @unchecked Sendable {
        struct Request: Equatable {
            let context: String
            let yomi: String
            let okuri: String?
            let excluded: [String]
        }
        let suggestions: [String]
        private let lock = NSLock()
        private var _requests: [Request] = []
        var requests: [Request] { lock.withLock { _requests } }
        init(_ suggestions: [String]) { self.suggestions = suggestions }
        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
        /// 採点サービスと同じく、見せた候補を除いてから上から count 個を返す
        func suggest(context: String, yomi: String, okuri: String?, excluded: [String], count: Int, deadline: Date) -> [String]? {
            lock.withLock { _requests.append(Request(context: context, yomi: yomi, okuri: okuri, excluded: excluded)) }
            return Array(suggestions.filter { !excluded.contains($0) }.prefix(count))
        }
    }

    /// 単語登録の案が届いて未確定文字列に薄く出るまで待つ
    @MainActor private func waitForRegisterSuggestion(_ ctx: StateMachineTestContext) async {
        let expectation = expectation(description: "registerSuggestion")
        let cancellable = ctx.stateMachine.inputMethodEvent.sink { event in
            if case .markedText(let markedText) = event,
               markedText.elements.contains(where: { if case .prediction = $0 { true } else { false } }) {
                expectation.fulfill()
            }
        }
        await fulfillment(of: [expectation], timeout: 2)
        cancellable.cancel()
    }

    @MainActor func testRegisterSuggestion() async {
        let scorer = SuggestionScorer(["亜"])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.suggestUnknownWords = true

        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("い")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        // 辞書に候補がなければ、これまでどおりすぐ単語登録に入る。案は届いてから薄く付け足す
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        await waitForRegisterSuggestion(ctx)
        ctx.expect([.markedText(MarkedText([.plain(prompt), .cursor, .prediction("亜")]))])
        XCTAssertEqual(scorer.requests, [SuggestionScorer.Request(context: "い", yomi: "あ", okuri: nil, excluded: [])])
        // Tab で案を登録欄に入れ、Enter で登録して確定する
        ctx.step(tabAction, [.markedText(MarkedText([.plain(prompt), .plain("亜")]))])
        ctx.step(enterAction, [.fixedText("亜")])
        XCTAssertEqual(Global.dictionary.refer("あ"), [Word("亜")])
    }

    @MainActor func testRegisterSuggestionDismissedByTyping() async {
        let scorer = SuggestionScorer(["亜"])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.suggestUnknownWords = true

        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        await waitForRegisterSuggestion(ctx)
        ctx.expect([.markedText(MarkedText([.plain(prompt), .cursor, .prediction("亜")]))])
        // 打ち始めると案は消えて、いつもの単語登録になる。消してもまた出ない
        ctx.step(printableKeyEventAction(character: "i"), [.markedText(MarkedText([.plain(prompt), .plain("い")]))])
        ctx.step(backspaceAction, [.markedPlain(prompt)])
        // 空の登録欄で Enter を押すと、これまでどおり登録をやめる
        ctx.step(enterAction, [.composing("あ")])
        XCTAssertEqual(Global.dictionary.refer("あ"), [])
    }

    @MainActor func testRegisterSuggestionExcludesShownCandidates() async {
        // 見せた候補は採点サービスに渡して、案にしないようにする
        let scorer = SuggestionScorer(["亜", "阿"])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.suggestUnknownWords = true
        Global.dictionary.setEntries(["あ": [Word("亜")]])

        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("亜")])
        // 候補を最後まで見たら単語登録に入り、見せた候補と違う案を出す
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        await waitForRegisterSuggestion(ctx)
        ctx.expect([.markedText(MarkedText([.plain(prompt), .cursor, .prediction("阿")]))])
        XCTAssertEqual(scorer.requests.map(\.excluded), [["亜"]])
    }

    @MainActor func testRegisterSuggestionOkuri() async {
        let scorer = SuggestionScorer(["明け", "開け"])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.suggestUnknownWords = true

        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ*け]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("あ*k")])
        ctx.step(printableKeyEventAction(character: "e"), [.modeChanged(.hiragana), .markedPlain(prompt)])
        await waitForRegisterSuggestion(ctx)
        // 言語モデルには送り仮名つきの読みと送り仮名を渡し、送り仮名の前までを案にする
        ctx.expect([.markedText(MarkedText([.plain(prompt), .cursor, .prediction("明")]))])
        XCTAssertEqual(scorer.requests.map(\.yomi), ["あけ"])
        XCTAssertEqual(scorer.requests.map(\.okuri), ["け"])
        ctx.step(tabAction, [.markedText(MarkedText([.plain(prompt), .plain("明")]))])
        ctx.step(enterAction, [.fixedText("明け")])
        XCTAssertEqual(Global.dictionary.refer("あk"), [Word("明", okuri: "け")])
    }

    @MainActor func testRegisterSuggestionDisabled() {
        let scorer = SuggestionScorer(["亜"])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.suggestUnknownWords = false

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        XCTAssertTrue(scorer.requests.isEmpty)
        // 案がないときの Tab はこれまでどおり (読みの補完がオフなら何もしない)
        ctx.step(tabAction)
    }

    /// 打ち間違いを直した候補を採点する採点器。読みと表記の組 ("よみ\t表記") ごとの点を返し、ないものは -20 点
    private final class TypoScorer: CandidateScorer, @unchecked Sendable {
        let table: [String: Double]
        private(set) var requests: [[String]] = []
        init(_ table: [String: Double]) { self.table = table }
        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
        func scoreCompletions(context: String, entries: [(yomi: String, word: String)], deadline: Date) -> [Double]? {
            let keys = entries.map { $0.yomi + "\t" + $0.word }
            requests.append(keys)
            return keys.map { table[$0] ?? -20 }
        }
    }

    /// 打ち間違いを直す設定と採点器を入れて、辞書を差し替える。戻すのは呼んだ側の defer で
    @MainActor private func setUpTypoCorrection(scorer: TypoScorer, entries: [String: [Word]]) throws {
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.fixTyposInConversion = true
        Global.suggestUnknownWords = false
        let dict = ReadonlyMemoryDict(entries: entries)
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
    }

    @MainActor private func typeBenkuou(_ ctx: StateMachineTestContext) {
        ctx.step(printableKeyEventAction(character: "b", withShift: true), [.composing("b")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("べ")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("べn")])
        ctx.step(printableKeyEventAction(character: "k"), [.composing("べんk")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("べんく")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("べんくお")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("べんくおう")])
    }

    @MainActor func testTypoCorrection() throws {
        let scorer = TypoScorer(["べんきょう\t勉強": -5, "べんこう\t弁口": -12])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
            Global.fixTyposInConversion = false
        }
        try setUpTypoCorrection(scorer: scorer, entries: ["べんきょう": [Word("勉強")], "べんこう": [Word("弁口")]])

        let ctx = StateMachineTestContext()
        typeBenkuou(ctx)
        // 候補がないので、単語登録に入る前に打鍵を 1 か所直した語を 1 つだけ出す
        ctx.step(printableKeyEventAction(character: " "), [.selecting("勉強")])
        XCTAssertEqual(scorer.requests.count, 1)
        // 打った読みをそのままカタカナ・ひらがなにしたものも一緒に採点する
        XCTAssertEqual(scorer.requests.first.map { Array($0.suffix(2)) }, ["べんくおう\tベンクオウ", "べんくおう\tべんくおう"])
        guard case .selecting(let selecting) = ctx.stateMachine.state.inputMethod else {
            return XCTFail("候補選択になっていない")
        }
        XCTAssertEqual(selecting.yomi, "べんくおう")
        XCTAssertEqual(selecting.candidates.map(\.word), ["勉強"])
        XCTAssertEqual(selecting.candidates.first?.annotations.first, Annotation(dictId: TypoCorrection.annotationTitle, text: "べんきょう"))
        // 確定すると直した読みで覚え、打ち間違えた読みは覚えない
        ctx.step(enterAction, [.fixedText("勉強")])
        XCTAssertEqual(Global.dictionary.userDict?.refer("べんきょう", option: nil), [Word("勉強")])
        XCTAssertEqual(Global.dictionary.userDict?.refer("べんくおう", option: nil), [])
    }

    @MainActor func testTypoCorrectionThenRegister() throws {
        let scorer = TypoScorer(["べんきょう\t勉強": -5])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
            Global.fixTyposInConversion = false
        }
        try setUpTypoCorrection(scorer: scorer, entries: ["べんきょう": [Word("勉強")]])

        let ctx = StateMachineTestContext()
        typeBenkuou(ctx)
        ctx.step(printableKeyEventAction(character: " "), [.selecting("勉強")])
        // もう一度スペースを押すと、これまでどおり打った読みで単語登録に入る
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain("[登録：べんくおう]")])
        XCTAssertEqual(scorer.requests.count, 1, "直した候補を出したあとはもう探さない")
    }

    @MainActor func testTypoCorrectionNotShownWhenTypedReadingIsLikely() throws {
        // 打った読みのままのカタカナのほうがもっともらしければ (辞書にないカタカナ語を正しく打ったとき)、直した語は出さない
        let scorer = TypoScorer(["べんきょう\t勉強": -5, "べんくおう\tベンクオウ": -3])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
            Global.fixTyposInConversion = false
        }
        try setUpTypoCorrection(scorer: scorer, entries: ["べんきょう": [Word("勉強")]])

        let ctx = StateMachineTestContext()
        typeBenkuou(ctx)
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain("[登録：べんくおう]")])
        XCTAssertEqual(scorer.requests.count, 1)
    }

    @MainActor func testTypoCorrectionDisabled() throws {
        let scorer = TypoScorer(["べんきょう\t勉強": -5])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
            Global.fixTyposInConversion = false
        }
        try setUpTypoCorrection(scorer: scorer, entries: ["べんきょう": [Word("勉強")]])
        Global.fixTyposInConversion = false

        let ctx = StateMachineTestContext()
        typeBenkuou(ctx)
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain("[登録：べんくおう]")])
        XCTAssertTrue(scorer.requests.isEmpty)
    }

    @MainActor func testTypoCorrectionAfterAllCandidates() throws {
        // 打ち間違えた読みにも候補があるときは、最後まで見たあとに見せた候補と違う語を 1 つ出す
        let scorer = TypoScorer(["かいしゃ\t会社": -5])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
            Global.fixTyposInConversion = false
        }
        try setUpTypoCorrection(scorer: scorer, entries: ["かいさ": [Word("階差")], "かいしゃ": [Word("会社")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("かい")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("かいs")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("かいさ")])
        ctx.step(printableKeyEventAction(character: "y"), [.composing("かいさy")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("階差")])
        XCTAssertTrue(scorer.requests.isEmpty, "候補があるうちは探さない")
        ctx.step(printableKeyEventAction(character: " "), [.selecting("会社")])
        guard case .selecting(let selecting) = ctx.stateMachine.state.inputMethod else {
            return XCTFail("候補選択になっていない")
        }
        XCTAssertEqual(selecting.candidates.map(\.word), ["階差", "会社"])
        XCTAssertFalse(scorer.requests.first?.contains("かいさ\t階差") ?? true, "見せた候補は出さない")
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain("[登録：かいさ]")])
        XCTAssertEqual(scorer.requests.count, 1)
    }

    @MainActor func testTypoCorrectionOkuri() throws {
        // 送りありは送り仮名の前の打鍵を直し、送り仮名の子音を付けた見出しで引く
        let scorer = TypoScorer(["かんがえ\t考え": -5])
        let originalRanker = Global.candidateRanker
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.suggestUnknownWords = originalSuggest
            Global.fixTyposInConversion = false
        }
        try setUpTypoCorrection(scorer: scorer, entries: ["かんがe": [Word("考")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("かn")])
        ctx.step(printableKeyEventAction(character: "h"), [.composing("かんh")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("かんは")])
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.selecting("考え")])
        XCTAssertEqual(scorer.requests.first.map { Array($0.suffix(2)) }, ["かんはえ\tカンハえ", "かんはえ\tかんはえ"])
        ctx.step(enterAction, [.fixedText("考え")])
        XCTAssertEqual(Global.dictionary.refer("かんがe"), [Word("考", okuri: "え")])
        XCTAssertEqual(Global.dictionary.refer("かんはe"), [])
    }

    private final class NextWordScorer: CandidateScorer, @unchecked Sendable {
        let words: [String]
        private let lock = NSLock()
        private var _contexts: [String] = []
        var contexts: [String] { lock.withLock { _contexts } }
        init(words: [String]) { self.words = words }
        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
        func predict(context: String, count: Int, deadline: Date) -> [String]? {
            lock.withLock { _contexts.append(context) }
            return Array(words.prefix(count))
        }
    }

    /// 予測入力の候補が届くまで待つ
    @MainActor private func waitForNextWords(_ ctx: StateMachineTestContext) async {
        let expectation = expectation(description: "nextWords")
        let cancellable = ctx.stateMachine.nextWordEvent.sink { words in
            if !words.isEmpty { expectation.fulfill() }
        }
        await fulfillment(of: [expectation], timeout: 2)
        cancellable.cancel()
    }

    @MainActor func testPredictNextWords() async {
        let scorer = NextWordScorer(words: ["おります。", "ます。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        XCTAssertEqual(ctx.stateMachine.nextWords, ["おります。", "ます。"])
        XCTAssertEqual(scorer.contexts, ["あ"])
        XCTAssertNil(ctx.stateMachine.nextWordIndex)
        // Tab で選び始め、続けて押すと次の候補に移る。選んでいる候補は未確定文字列にも出す
        ctx.step(tabAction, [.selecting("おります。")])
        XCTAssertEqual(ctx.stateMachine.nextWordIndex, 0)
        ctx.step(tabAction, [.selecting("ます。")])
        XCTAssertEqual(ctx.stateMachine.nextWordIndex, 1)
        // Enter で選んでいる候補を確定する
        ctx.step(enterAction, [.fixedText("ます。")])
        XCTAssertNil(ctx.stateMachine.nextWordIndex)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "あます。")
        // 確定したらその続きをまた予測する
        await waitForNextWords(ctx)
        XCTAssertEqual(scorer.contexts.last, "あます。")
    }

    @MainActor func testPredictNextWordsSelectedByArrowKeys() async {
        let scorer = NextWordScorer(words: ["おります。", "ます。", "いる"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        // 上で選び始めると最後の候補から、下で次の候補 (末尾の次は先頭)
        ctx.step(Action(keyBind: .up, event: generateNSEvent(character: "p", characterIgnoringModifiers: "p", modifierFlags: .control)),
                 [.selecting("いる")])
        ctx.step(Action(keyBind: .down, event: generateNSEvent(character: "n", characterIgnoringModifiers: "n", modifierFlags: .control)),
                 [.selecting("おります。")])
        ctx.step(enterAction, [.fixedText("おります。")])
        await waitForNextWords(ctx)
        // 下で選び始めると先頭から
        ctx.step(Action(keyBind: .down, event: generateNSEvent(character: "n", characterIgnoringModifiers: "n", modifierFlags: .control)),
                 [.selecting("おります。")])
    }

    @MainActor func testPredictNextWordsDismissedByOtherKey() async {
        let scorer = NextWordScorer(words: ["おります。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        // ほかのキーは予測を消して普通に入力する
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("い")])
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "あい")
        // 選び始める前のキャンセルは予測を消して、キーはアプリに渡す (Vim などで Esc を食べないように)
        await waitForNextWords(ctx)
        ctx.step(cancelAction, returns: false)
        XCTAssertTrue(ctx.stateMachine.nextWords.isEmpty)
        // 選んでいる途中のキャンセルは未確定文字列を消す
        ctx.step(printableKeyEventAction(character: "u"), [.fixedText("う")])
        await waitForNextWords(ctx)
        ctx.step(tabAction, [.selecting("おります。")])
        ctx.step(cancelAction, [.markedText(MarkedText([]))])
        XCTAssertTrue(ctx.stateMachine.nextWords.isEmpty)
    }

    @MainActor func testPredictNextWordsAsMarkedText() async {
        let scorer = NextWordScorer(words: ["おります。", "ます。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.stateMachine.showsNextWordAsMarkedText = true
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        // 先頭の候補を薄い未確定文字列としても出す
        ctx.expect([.markedText(MarkedText([.cursor, .prediction("おります。")]))])
        ctx.step(tabAction, [.selecting("おります。")])
        ctx.step(enterAction, [.fixedText("おります。")])
        await waitForNextWords(ctx)
        ctx.expect([.markedText(MarkedText([.cursor, .prediction("おります。")]))])
        // 薄い表示のまま Enter を押すと表示どおりに確定する
        ctx.step(enterAction, [.fixedText("おります。")])
        await waitForNextWords(ctx)
        ctx.expect([.markedText(MarkedText([.cursor, .prediction("おります。")]))])
        // キャンセルで薄い表示を消す
        ctx.step(cancelAction, [.markedText(MarkedText([]))])
        ctx.step(printableKeyEventAction(character: "u"), [.fixedText("う")])
        await waitForNextWords(ctx)
        ctx.expect([.markedText(MarkedText([.cursor, .prediction("おります。")]))])
        // ほかのキーは薄い表示を消してから普通に入力する
        ctx.step(printableKeyEventAction(character: "i"), [.markedText(MarkedText([])), .fixedText("い")])
    }

    @MainActor func testPredictNextWordsDisabled() {
        let scorer = NextWordScorer(words: ["おります。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        XCTAssertTrue(scorer.contexts.isEmpty)
        // 予測がないときの Tab はアプリに渡す
        ctx.step(tabAction, returns: false)
    }

    @MainActor func testContextBufferFollowsPassedKeys() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("い")])
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "あい")
        // バックスペースは入力先で 1 文字消えるので左文脈からも消す
        ctx.step(backspaceAction, returns: false)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "あ")
        // 矢印キーはカーソルが動くので捨てる
        ctx.step(leftKeyAction, returns: false)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "")
    }

    @MainActor func testContextBufferInDirectMode() {
        // 英数モードで入力先にそのまま渡した文字は左文脈に足す
        let ctx = StateMachineTestContext(inputMode: .direct)
        ctx.step(printableKeyEventAction(character: "a"), returns: false)
        ctx.step(printableKeyEventAction(character: "b"), returns: false)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "ab")
        ctx.stateMachine.resetContext()
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "")
    }

    @MainActor func testContextBufferResetByShortcut() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        // ⌘V などのショートカットは入力先の内容が変わるので捨てる
        let commandV = Action(keyBind: nil, event: generateNSEvent(character: "v", characterIgnoringModifiers: "v", modifierFlags: .command))
        ctx.step(commandV, returns: false)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "")
    }

    // 送り仮名入力でShiftキーを押すのを子音側でするパターン
    @MainActor func testHandleComposingOkuriari() {
        Global.dictionary.setEntries(["とr": [Word("取"), Word("撮")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: "r", withShift: true), [.composing("と*r")])
        ctx.step(printableKeyEventAction(character: "u"), [.selecting("取る")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("撮る")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：と*る]")])
    }

    // 送り仮名入力でShiftキーを押すのを母音側にしたパターン
    @MainActor func testHandleComposingOkuriari2() {
        Global.dictionary.setEntries(["とらw": [Word("捕"), Word("捉")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: "r"), [.composing("とr")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("とら")])
        ctx.step(printableKeyEventAction(character: "w"), [.composing("とらw")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.selecting("捕わ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("捉わ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：とら*わ]")])
    }

    // 送り仮名入力でShiftキーを押すのを途中の子音でするパターン
    @MainActor func testHandleComposingOkuriari3() {
        Global.dictionary.setEntries(["とr": [Word("取"), Word("撮")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: "r"), [.composing("とr")])
        ctx.step(printableKeyEventAction(character: "y", withShift: true), [.composing("と*ry")])
        ctx.step(printableKeyEventAction(character: "a"), [.selecting("取りゃ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("撮りゃ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：と*りゃ]")])
    }

    // 送り仮名が空の状態で変換したとき
    @MainActor func testHandleComposingEmptyOkuri() {
        Global.dictionary.setEntries(["え": [Word("絵")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("え*")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("絵")])
        ctx.step(enterAction, [.fixedText("絵")])
        XCTAssertEqual(Global.dictionary.refer("え"), [Word("絵", okuri: nil)], "送り仮名が空文字列で登録されない (エンバグ防止)")
    }

    @MainActor func testHandleComposingOkuriariIncludeN() {
        Global.dictionary.setEntries(["かんj": [Word("感")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("かn")])
        ctx.step(printableKeyEventAction(character: "z", withShift: true), [.composing("かん*z")])
        ctx.step(printableKeyEventAction(character: "i"), [.selecting("感じ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：かん*じ]")])
    }

    @MainActor func testHandleComposingOkuriSokuon() {
        Global.dictionary.setEntries(["あt": [Word("会")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("あ*t")])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("あ*っt")])
        ctx.step(printableKeyEventAction(character: "a"), [.selecting("会った")])
    }

    @MainActor func testHandleComposingOkuriSokuon2() {
        Global.dictionary.setEntries(["あt": [Word("会")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("あ*t")])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("あ*っt")])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("あ*っっt")])
        ctx.step(printableKeyEventAction(character: "a"), [.selecting("会っった")])
    }

    @MainActor func testHandleComposingOkuriSokuon3() {
        Global.dictionary.setEntries(["やっt": [Word("八")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "y", withShift: true), [.composing("y")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("や")])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("やt")])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("やっt")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.selecting("八つ")])
    }

    @MainActor func testHandleComposingOkuriN() {
        Global.dictionary.setEntries(["あn": [Word("編")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("あ*n")])
        ctx.step(printableKeyEventAction(character: "d"), [.composing("あ*んd")])
        ctx.step(printableKeyEventAction(character: "a"), [.selecting("編んだ")])
    }

    @MainActor func testHandleComposingStickyShiftN() {
        Global.dictionary.setEntries(["あn": [Word("編")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("あn")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("あん*")])
        ctx.step(printableKeyEventAction(character: "d"), [.composing("あん*d")])
    }

    @MainActor func testHandleComposingNAndHyphen() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("あn")])
        ctx.step(printableKeyEventAction(character: "-"), [.composing("あんー")])
        ctx.step(printableKeyEventAction(character: "d", withShift: true), [.composing("あんー*d")])
    }

    @MainActor func testHandleComposingOkuriQ() {
        Global.dictionary.setEntries(["おu": [Word("追")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("お*k")])
        ctx.step(toggleAndFixKanaAction, [.composing("お*")])
        ctx.step(printableKeyEventAction(character: "u"), [.selecting("追う")])
    }

    @MainActor func testHandleComposingOkuriCursor() {
        Global.dictionary.setEntries(["あu": [Word("会")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.selectingWithCursor("会う", after: "い")])
    }

    @MainActor func testHandleComposingOkuriCancel() {
        Global.dictionary.setEntries(["あu": [Word("会")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.selecting("会う")])
        ctx.step(cancelAction, [.composing("あう")])
    }

    @MainActor func testHandleComposingCursorSpace() {
        Global.dictionary.setEntries(["え": [Word("絵")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("えい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "え", after: "い")])
        ctx.step(printableKeyEventAction(character: " "), [.selectingWithCursor("絵", after: "い")])
    }

    @MainActor func testHandleComposingAbbrevCursor() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("a")])
        ctx.step(printableKeyEventAction(character: "b"), [.composing("ab")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "a", after: "b")])
        ctx.step(printableKeyEventAction(character: "c"), [.composingWithCursor(before: "ac", after: "b")])
    }

    @MainActor func testHandleComposingCtrlJ() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("お")])
        // Ctrl-Jは未確定文字列を現在のモードで確定するだけでモードは変えない
        ctx.step(hiraganaAction, [.fixedText("お")])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("オ")])
        ctx.step(hiraganaAction, [.fixedText("オ")])
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("ア")])
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("i")])
        // Abbrev中のCtrl-Jは確定した上でAbbrevに入る前のモードに戻す
        ctx.step(hiraganaAction, [.fixedText("i"), .modeChanged(.katakana)])
        ctx.step(printableKeyEventAction(character: "i"), [.fixedText("イ")])
    }

    @MainActor func testHandleComposingPrintableOkuri() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: "r"), [.composing("えr")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true),
                 [.modeChanged(.hiragana), .markedPlain("[登録：え*る]")])
    }
    
    @MainActor func testHandleComposingSpaceAfterPrintable() {
        Global.kanaRule = try! Romaji(source: "z ,スペース", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "z", withShift: false), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: " "), [.fixedText("スペース")])
    }

    @MainActor func testHandleComposingStickyShiftAfterPrintable() {
        Global.kanaRule = try! Romaji(source: "a;,あせみころん", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: false), [.markedPlain("a")])
        ctx.step(printableKeyEventAction(character: ";"), [.fixedText("あせみころん")])
    }

    // https://github.com/mtgto/macSKK/issues/455
    @MainActor func testHandleComposeKanaRuleShiftSemicolon() {
        let ctx = StateMachineTestContext()
        Global.kanaRule = try! Romaji(source: ";,っ\nz:,：\n:,<shift>;", initialRomaji: nil)
        ctx.step(printableKeyEventAction(character: "z", withShift: true), [.markedText(MarkedText([.markerCompose, .plain("z")]))])
        // 英字配列で `:` 入力 (`:` はShift+;)
        ctx.step(printableKeyEventAction(character: ":", characterIgnoringModifier: ";", withShift: true), [.markedText(MarkedText([.markerCompose, .plain("：")]))])
    }

    @MainActor func testHandleComposingStickyShiftCustomized() {
        let ctx = StateMachineTestContext()
        // zキーをStickyShiftにカスタマイズしているという設定
        let stickyShiftZ = Action(keyBind: .stickyShift,
                                  event: generateNSEvent(character: "z", characterIgnoringModifiers: "z"))
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(stickyShiftZ, [.composing("あ*")])
        ctx.step(backspaceAction, [.composing("あ")])
        ctx.step(backspaceAction, [.composing()])
        ctx.step(stickyShiftZ, [.fixedText("ｚ")])
    }

    @MainActor func testHandleComposingQAfterPrintable() {
        Global.kanaRule = try! Romaji(source: "tq,たん", initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(toggleAndFixKanaAction, [.composing("たん")])
        ctx.step(toggleAndFixKanaAction, [.fixedText("タン")])
    }

    @MainActor func testHandleComposingRomajiKanaRuleAzik() {
        Global.kanaRule = try! Romaji(source: ["a,あ", ";,っ", ":,<shift>;"].joined(separator: "\n"), initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey(":", ";"), [.modeChanged(.hiragana), .markedPlain("[登録：あ*っ]")])
    }

    @MainActor func testHandleComposingNoAlphabetRomajiKanaRule() {
        let ctx = StateMachineTestContext()
        Global.kanaRule = try! Romaji(source: ["0a,あ", "i,い"].joined(separator: "\n"), initialRomaji: nil)
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "0"), [.composing("い0")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("いあ")])
    }

    @MainActor func testHandleComposingRomajiKanaRuleKigou() {
        let ctx = StateMachineTestContext()
        Global.kanaRule = try! Romaji(source: [".a,か", ">,<shift>."].joined(separator: "\n"), initialRomaji: nil)
        ctx.step(shiftKey(">", "."), [.composing(".")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
    }

    @MainActor func testHandleComposingRomajiKanaRuleRomaji() {
        let ctx = StateMachineTestContext()
        Global.kanaRule = try! Romaji(source: ["ka,か", ">,<shift>k"].joined(separator: "\n"), initialRomaji: nil)
        ctx.step(shiftKey(">", "."), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
    }

    @MainActor func testHandleComposingPrintableAndL() {
        let ctx = StateMachineTestContext()
        // 変換候補選択画面で登録解除へ遷移するキー。Normalではなにも起きない
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.composing("x")])
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("ぇ")])
        ctx.step(printableKeyEventAction(character: "b"), [.composing("ぇb")])
        ctx.step(printableKeyEventAction(character: "l"), [.fixedText("ぇ"), .modeChanged(.direct)])
    }

    @MainActor func testHandleComposingPrintableStickyShift() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("え*")])
        // 送り仮名入力中にstickyShift入力してもなにも反映しない
        ctx.step(printableKeyEventAction(character: ";"))
        ctx.step(printableKeyEventAction(character: "k"), [.composing("え*k")])
        ctx.step(printableKeyEventAction(character: ";"))
    }

    @MainActor func testHandleComposingPrintableSymbol() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "s", withShift: true),
                 [.composing("s")], yomi: [.other("")])
        ctx.step(printableKeyEventAction(character: "-"), [.composing("ー")], yomi: [.other("ー")])
        // 未確定ローマ字は読みに含まれないためyomiEventはremoveDuplicatesで落ちる
        ctx.step(printableKeyEventAction(character: "t"), [.composing("ーt")])
        ctx.step(printableKeyEventAction(character: "y"), [.composing("ーty")])
        ctx.step(printableKeyEventAction(character: ","), [.composing("ー、")], yomi: [.other("ー、")])
        ctx.step(shiftKey("<", ","), [.composing("ー、<")], yomi: [.other("ー、<")])
        ctx.step(printableKeyEventAction(character: "."), [.composing("ー、<。")], yomi: [.other("ー、<。")])
        ctx.step(shiftKey("?", "/"), [.composing("ー、<。?")], yomi: [.other("ー、<。?")])
    }

    @MainActor func testHandleComposingPrintableSymbolWithShift() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "z"), [.composing("あz")])
        ctx.step(shiftKey("(", "9"), [.composing("あ（")])
    }

    @MainActor func testHandleComposingCancel() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("い")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("い*")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("い*s")])
        ctx.step(cancelAction, [.composing("い")])
        ctx.step(cancelAction, [.emptyMarked])
    }

    @MainActor func testHandleComposingCancelYomi() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")], yomi: [.other("あ")])
        // 補完候補パネルを閉じるために空の読みが流れる
        ctx.step(cancelAction, [.emptyMarked], yomi: [.other("")])
    }

    @MainActor func testHandleComposingCtrlQ() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("い")])
        ctx.step(hankakuKanaAction, [.fixedText("ｲ")])
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("い*k")])
        // 送り仮名があるときはなにもしない
        ctx.step(hankakuKanaAction)
    }

    @MainActor func testHandleComposingLeftRight() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(leftKeyAction, [.composing()])
        ctx.step(rightKeyAction, [.composing()])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("い")])
        ctx.step(leftKeyAction, [.composingWithCursor(after: "い")])
        ctx.step(printableKeyEventAction(character: "a"), [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(printableKeyEventAction(character: "e"), [.composingWithCursor(before: "あえ", after: "い")])
        ctx.step(rightKeyAction, [.composing("あえい")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("あえい*k")])
    }

    @MainActor func testHandleComposingLeft() {
        Global.dictionary.setEntries(["あs": [Word("褪")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("あえ")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "え")])
        ctx.step(printableKeyEventAction(character: "r"), [.composingWithCursor(before: "あr", after: "え")])
        ctx.step(printableKeyEventAction(character: "y"), [.composingWithCursor(before: "あry", after: "え")])
        ctx.step(printableKeyEventAction(character: "u"), [.composingWithCursor(before: "ありゅ", after: "え")])
    }

    @MainActor func testHandleComposingRomajiOnly() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("k")])
        ctx.step(leftKeyAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal, "ローマ字のみで左矢印キーが押されたら未入力に戻す")
        ctx.step(leftKeyAction, returns: false)
        ctx.step(printableKeyEventAction(character: "s"), [.markedPlain("s")])
        ctx.step(rightKeyAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal, "ローマ字のみで右矢印キーが押されたら未入力に戻す")
        ctx.step(rightKeyAction, returns: false)
        ctx.step(printableKeyEventAction(character: "t"), [.markedPlain("t")])
        ctx.step(startOfLineAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal, "ローマ字のみでCtrl-Aが押されたら未入力に戻す")
        ctx.step(startOfLineAction, returns: false)
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(endOfLineAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal, "ローマ字のみでCtrl-Eが押されたら未入力に戻す")
        ctx.step(endOfLineAction, returns: false)
        ctx.step(printableKeyEventAction(character: "b"), [.markedPlain("b")])
        ctx.step(backspaceAction, [.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal, "ローマ字のみでBackspaceが押されたら未入力に戻す")
        ctx.step(backspaceAction, returns: false)
    }

    @MainActor func testHandleComposingLeftOkuri() {
        Global.dictionary.setEntries(["あs": [Word("褪")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(printableKeyEventAction(character: "s", withShift: true), [.composingWithCursor(before: "あ*s", after: "い")])
        ctx.step(printableKeyEventAction(character: "i"), [.selectingWithCursor("褪し", after: "い")])
    }

    @MainActor func testHandleComposingCursor() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        // 上下キーは受理するけど無視する
        ctx.step(upKeyAction)
        ctx.step(downKeyAction)
        // カーソル前までの文字列を登録時の読みとして使用する
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
    }

    @MainActor func testHandleComposingCursorSokuon() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(printableKeyEventAction(character: "k"), [.composingWithCursor(before: "あk", after: "い")])
        ctx.step(printableKeyEventAction(character: "k"), [.composingWithCursor(before: "あっk", after: "い")])
        ctx.step(printableKeyEventAction(character: "u"), [.composingWithCursor(before: "あっく", after: "い")])
    }

    @MainActor func testHandleComposingCursorFirst() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(leftKeyAction, [.composingWithCursor(after: "あ")])
        // カーソルが先頭にあるときに変換すると未確定文字列入力前に戻す
        ctx.step(printableKeyEventAction(character: " "), [.emptyMarked])
    }

    @MainActor func testHandleComposingCtrlACtrlE() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(startOfLineAction, [.composing()])
        ctx.step(endOfLineAction, [.composing()])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(startOfLineAction, [.composingWithCursor(after: "あい")])
        ctx.step(printableKeyEventAction(character: "u"), [.composingWithCursor(before: "う", after: "あい")])
        ctx.step(endOfLineAction, [.composing("うあい")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("うあいえ")])
    }

    @MainActor func testHandleComposingLeftAndBackspace() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(backspaceAction, [.composingWithCursor(after: "い")])
    }

    @MainActor func testHandleComposingLeftAndDelete() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        // カーソルが末尾にあるので削除するものがない
        ctx.step(deleteAction)
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(deleteAction, [.composing("あ")])
    }

    @MainActor func testHandleComposingTab() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        let yomiCandidates = ["いろは", "いしき", "いぬ"]
        ctx.step(printableKeyEventAction(character: "i", withShift: true),
                 [.composing("い")], yomi: [.other("い")])
        ctx.stateMachine.completion = .yomi(yomiCandidates, 0)
        // 補完候補の"いろは"を消費したので次の"いしき"を返す
        ctx.step(tabAction, [.composing("いろは")], yomi: [.completed("いしき")])
        XCTAssertEqual(ctx.stateMachine.completion, .yomi(yomiCandidates, 1))
        // 先頭でシフトタブしてもなにも起きない
        ctx.step(shiftTabAction)
        XCTAssertEqual(ctx.stateMachine.completion, .yomi(yomiCandidates, 1))
        ctx.step(tabAction, [.composing("いしき")], yomi: [.completed("いぬ")])
        XCTAssertEqual(ctx.stateMachine.completion, .yomi(yomiCandidates, 2))
        ctx.step(shiftTabAction, [.composing("いろは")], yomi: [.completed("いしき")])
        XCTAssertEqual(ctx.stateMachine.completion, .yomi(yomiCandidates, 1))
        ctx.step(tabAction, [.composing("いしき")], yomi: [.completed("いぬ")])
        XCTAssertEqual(ctx.stateMachine.completion, .yomi(yomiCandidates, 2))
        // 読みの補完候補の終端に到達している
        ctx.step(tabAction, [.composing("いぬ")], yomi: [.completed("")])
        XCTAssertEqual(ctx.stateMachine.completion, .yomi(yomiCandidates, 3))
        // 終端に達しているのでこれ以上は何も起きない
        ctx.step(tabAction)
    }

    @MainActor func testHandleComposingTabCursor() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("いお")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "い", after: "お")])
        ctx.stateMachine.completion = .yomi(["いろは"], 0)
        // カーソル位置は補完でリセットされる
        ctx.step(tabAction, [.composing("いろは")])
    }

    @MainActor func testHandleComposingCompletions() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.completion = .candidates([
            Candidate("色", original: Candidate.Original(midashi: "いろ", word: "色")),
            Candidate("異論", original: Candidate.Original(midashi: "いろん", word: "異論")),
        ])
        ctx.step(tabAction, [.selecting("色")])
        // 補完候補が先頭のときはShiftTab押しても何も起きない
        ctx.step(shiftTabAction)
        ctx.step(tabAction, [.selecting("異論")])
        // 補完候補が終端に達してる状態でTab押しても何も起きない
        ctx.step(tabAction)
        ctx.step(shiftTabAction, [.selecting("色")])
        ctx.step(tabAction, [.selecting("異論")])
        ctx.step(enterAction, [.fixedText("異論")])
        // "い"まで入力して変換したが、ユーザー辞書には読みは"いろん"で登録される
        XCTAssertEqual(Global.dictionary.refer("いろん"), [Word("異論")])
    }

    @MainActor func testShowPrediction() {
        Global.showInlinePrediction = true
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.completion = .candidates([
            Candidate("色", original: Candidate.Original(midashi: "いろ", word: "色")),
            Candidate("異論", original: Candidate.Original(midashi: "いろん", word: "異論")),
        ])
        // 補完候補パネルを表示したことが通知されるまでは付け足さない
        XCTAssertFalse(ctx.stateMachine.displayTextWithPrediction().elements.contains(.prediction("色")))
        ctx.stateMachine.showPrediction()
        ctx.expect([.markedText(MarkedText([.markerCompose, .plain("い"), .cursor, .prediction("色")]))])
        XCTAssertEqual(ctx.stateMachine.displayTextWithPrediction().elements.suffix(2), [.cursor, .prediction("色")])
        // 補完候補が変わったら消える
        ctx.stateMachine.completion = .yomi(["いろは"], 0)
        XCTAssertFalse(ctx.stateMachine.displayTextWithPrediction().elements.contains(.prediction("色")))
    }

    /// 初期設定では、動的補完の候補は補完候補パネルだけに出し、読みの後ろには付け足さない (macSKK と同じ)
    @MainActor func testShowPredictionDisabled() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.completion = .candidates([
            Candidate("色", original: Candidate.Original(midashi: "いろ", word: "色")),
            Candidate("異論", original: Candidate.Original(midashi: "いろん", word: "異論")),
        ])
        ctx.stateMachine.showPrediction()
        // 未確定文字列を送り直さない
        ctx.expect()
        XCTAssertFalse(ctx.stateMachine.displayTextWithPrediction().elements.contains(.prediction("色")))
        // 次の文字を打っても付け足さない
        ctx.step(printableKeyEventAction(character: "r"), [.composing("いr")])
    }

    @MainActor func testLiveConversion() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.liveConversion = (yomi: "い", text: "胃")
        // 変換した読みの続きは、新しい結果が届くまでかなのまま後ろに付ける
        ctx.step(printableKeyEventAction(character: "k"), [.markedText(MarkedText([.markerCompose, .plain("胃k")]))])
        ctx.step(printableKeyEventAction(character: "a"), [.markedText(MarkedText([.markerCompose, .plain("胃か")]))])
        // Enter で表示どおりに確定し、先頭の漢字の部分をユーザー辞書に登録する
        ctx.step(enterAction, [.fixedText("胃か")])
        XCTAssertNil(ctx.stateMachine.liveConversion)
        XCTAssertEqual(Global.dictionary.refer("い"), [Word("胃")])
    }

    func testLeadingKanjiEntry() {
        func entry(_ text: String, _ yomi: String) -> [String]? {
            StateMachine.leadingKanjiEntry(text: text, yomi: yomi).map { [$0.yomi, $0.word] }
        }
        // 表示の残りのかなを読みと突き合わせて、先頭の漢字の部分の読みを決める
        XCTAssertEqual(entry("天気予報を見た", "てんきよほうをみた"), ["てんきよほう", "天気予報"])
        XCTAssertEqual(entry("今日は", "きょうは"), ["きょう", "今日"])
        XCTAssertEqual(entry("漢字", "かんじ"), ["かんじ", "漢字"])
        // 々やヶも漢字として扱う
        XCTAssertEqual(entry("人々が", "ひとびとが"), ["ひとびと", "人々"])
        XCTAssertEqual(entry("三ヶ月", "さんかげつ"), ["さんかげつ", "三ヶ月"])
        // カタカナはひらがなにして比べる
        XCTAssertEqual(entry("東京タワーへ", "とうきょうたわーへ"), ["とうきょう", "東京"])
        XCTAssertEqual(entry("新ヴァージョン", "しんう゛ぁーじょん"), ["しん", "新"])
        // 漢字で始まらないときは登録しない
        XCTAssertNil(entry("お茶", "おちゃ"))
        XCTAssertNil(entry("テスト中", "てすとちゅう"))
        // 読みが一通りに決まらないとき、表示と読みが合わないときは登録しない
        XCTAssertNil(entry("母は母", "はははは"))
        XCTAssertNil(entry("雨が", "あめを"))
        XCTAssertNil(entry("雨", ""))
    }

    @MainActor func testLiveConversionIgnoredWhenYomiChanged() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.liveConversion = (yomi: "う", text: "鵜")
        ctx.step(enterAction, [.fixedText("い")])
    }

    /// ライブ変換を有効にして (何もしない採点器を設定して) body を実行する
    @MainActor private func withLiveConversion(_ body: () -> Void) {
        struct NoopScorer: CandidateScorer {
            func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
        }
        let originalRanker = Global.candidateRanker
        let originalLiveConversion = Global.liveConversion
        defer {
            Global.candidateRanker = originalRanker
            Global.liveConversion = originalLiveConversion
        }
        Global.candidateRanker = CandidateRanker(scorer: NoopScorer())
        Global.liveConversion = true
        body()
    }

    @MainActor func testLiveConversionUsesLearnedWord() {
        withLiveConversion {
            // 読み全体がユーザー辞書にあるときは、言語モデルに頼まず前回選んだ語 (ユーザー辞書の先頭) をすぐに表示する
            Global.dictionary.setEntries(["かんじ": [Word("幹事"), Word("漢字")]])
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
            ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
            ctx.stateMachine.requestLiveConversion(yomi: "か")
            // ユーザー辞書にない読みは言語モデルの結果を待つ (何もしない採点器なので表示は変わらない)
            ctx.expect()
            XCTAssertNil(ctx.stateMachine.liveConversion)
            ctx.step(printableKeyEventAction(character: "n"), [.composing("かn")])
            ctx.step(printableKeyEventAction(character: "j"), [.composing("かんj")])
            ctx.step(printableKeyEventAction(character: "i"), [.composing("かんじ")])
            ctx.stateMachine.requestLiveConversion(yomi: "かんじ")
            ctx.expect([.markedText(MarkedText([.markerCompose, .plain("幹事")]))])
            // Enter で表示どおりに確定する
            ctx.step(enterAction, [.fixedText("幹事")])
        }
    }

    /// 学習した語を残すかの判断に使う、読み全体の変換結果と、先頭を決めたときの変換結果を返す採点器
    private final class LearnedHeadScorer: CandidateScorer, @unchecked Sendable {
        let conversions: [String: String]
        /// 「先頭の表記|読み」ごとの結果
        let prefixed: [String: String]
        init(_ conversions: [String: String], prefixed: [String: String]) {
            self.conversions = conversions
            self.prefixed = prefixed
        }
        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
        func convert(context: String, yomi: String, deadline: Date) -> String? { conversions[yomi] }
        func convert(context: String, yomi: String, prefix: String, deadline: Date) -> String? { prefixed[prefix + "|" + yomi] }
    }

    /// scorer でライブ変換を有効にし、InputController と同じように読みが変わるたびにライブ変換を頼みながら body を実行する
    @MainActor private func withLearnedHead(_ scorer: LearnedHeadScorer,
                                            _ body: @MainActor (StateMachineTestContext, MockTextInput) async -> Void) async {
        let originalRanker = Global.candidateRanker
        let originalLiveConversion = Global.liveConversion
        defer {
            Global.candidateRanker = originalRanker
            Global.liveConversion = originalLiveConversion
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.liveConversion = true
        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        let cancellable = requestLiveConversionOnYomiChange(ctx)
        await body(ctx, textInput)
        cancellable.cancel()
    }

    /// 打鍵を送る。先頭のキーは Shift を押して ▽ を始める
    @MainActor private func typeKeys(_ keys: String, _ ctx: StateMachineTestContext, startsComposing: Bool = true) {
        for (index, key) in keys.enumerated() {
            ctx.step(printableKeyEventAction(character: key, withShift: startsComposing && index == 0))
        }
    }

    /// ライブ変換の結果が text になるまで待つ
    @MainActor private func waitForLiveConversion(_ ctx: StateMachineTestContext, _ text: String,
                                                  file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where ctx.stateMachine.liveConversion?.text != text {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(ctx.stateMachine.liveConversion?.text, text, file: file, line: line)
    }

    @MainActor func testLiveConversionKeepsLearnedHead() async {
        // 「せつ」で「節」を選んでいれば、続きを打っても言語モデルの「説」に替えない
        let scorer = LearnedHeadScorer(["せつは": "説は", "せつはな": "説話", "7せつは": "7説は"],
                                       prefixed: ["節|せつは": "節は", "7節|7せつは": "7節は"])
        await withLearnedHead(scorer) { ctx, textInput in
            Global.dictionary.setEntries(["せつ": [Word("節"), Word("説")]])
            typeKeys("setuha", ctx)
            await waitForLiveConversion(ctx, "節は")
            // 確定すると、選んだ語が学習したまま残る
            ctx.step(enterAction)
            XCTAssertEqual(textInput.text, "節は")
            XCTAssertEqual(Global.dictionary.refer("せつ").first, Word("節"))

            // ▽ の中で先に数字を打ったとき
            typeKeys("q7setuha", ctx)
            await waitForLiveConversion(ctx, "7節は")
        }
    }

    @MainActor func testLiveConversionReplacesLearnedHeadWithLongerEntry() async {
        let scorer = LearnedHeadScorer(["せつめ": "説め", "せつめい": "説明"], prefixed: ["節|せつめ": "節め", "節|せつめい": "節名"])
        await withLearnedHead(scorer) { ctx, _ in
            // 長い見出しは、ユーザー辞書にないもの (ほかの辞書の見出し) でもよい
            let originalDicts = Global.dictionary.dicts
            defer { Global.dictionary.dicts = originalDicts }
            Global.dictionary.dicts = [ReadonlyMemoryDict(entries: ["せつめい": [Word("説明")]])]
            Global.dictionary.setEntries(["せつ": [Word("節")]])
            typeKeys("setume", ctx)
            await waitForLiveConversion(ctx, "節め")
            typeKeys("i", ctx, startsComposing: false)
            await waitForLiveConversion(ctx, "説明")
        }
    }

    @MainActor func testLiveConversionDoesNotKeepRejectedLearnedHead() async {
        // 見えた語をバックスペースで取り消したら、続きを打っても残さない
        let scorer = LearnedHeadScorer(["せつは": "説は"], prefixed: ["節|せつは": "節は"])
        await withLearnedHead(scorer) { ctx, _ in
            Global.dictionary.setEntries(["せつ": [Word("節")]])
            typeKeys("setu", ctx)
            await waitForLiveConversion(ctx, "節")
            ctx.step(backspaceAction)
            XCTAssertNil(ctx.stateMachine.liveConversion)
            typeKeys("ha", ctx, startsComposing: false)
            await waitForLiveConversion(ctx, "説は")
        }
    }

    @MainActor func testFixByPunctuationKeepsLearnedHead() async {
        // 結果が届く前に句読点で確定するときも、学習した語を残す
        let scorer = LearnedHeadScorer(["せつは": "説は"], prefixed: ["節|せつは": "節は"])
        await withLearnedHead(scorer) { ctx, textInput in
            Global.fixByPunctuation = true
            Global.dictionary.setEntries(["せつ": [Word("節")]])
            typeKeys("setuha,", ctx)
            XCTAssertEqual(textInput.text, "節は、")
        }
    }

    @MainActor func testLiveConversionRomajiInFullWidth() {
        withLiveConversion {
            // ライブ変換の表示の後ろに付けるローマ字も全角にする
            Global.showRomajiInFullWidth = true
            defer { Global.showRomajiInFullWidth = false }
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
            ctx.step(printableKeyEventAction(character: "m"), [.composing("いｍ")])
            ctx.step(printableKeyEventAction(character: "a"), [.composing("いま")])
            ctx.step(printableKeyEventAction(character: "h"), [.composing("いまｈ")])
            ctx.step(printableKeyEventAction(character: "a"), [.composing("いまは")])
            ctx.stateMachine.liveConversion = (yomi: "いまは", text: "今は")
            ctx.step(printableKeyEventAction(character: "k", withShift: true),
                     [.markedText(MarkedText([.markerCompose, .plain("今は*ｋ")]))])
        }
    }

    @MainActor func testLiveConversionOkuriWithoutCandidatesStartsNextComposing() {
        withLiveConversion {
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
            ctx.step(printableKeyEventAction(character: "m"), [.composing("いm")])
            ctx.step(printableKeyEventAction(character: "a"), [.composing("いま")])
            ctx.step(printableKeyEventAction(character: "h"), [.composing("いまh")])
            ctx.step(printableKeyEventAction(character: "a"), [.composing("いまは")])
            ctx.stateMachine.liveConversion = (yomi: "いまは", text: "今は")
            // 送り仮名の入力中も、読みの部分はライブ変換の結果で表示する
            ctx.step(printableKeyEventAction(character: "k", withShift: true),
                     [.markedText(MarkedText([.markerCompose, .plain("今は*k")]))])
            // 「いまはk」の候補は辞書になく、送り仮名の前がひらがななので、単語登録には入らず、
            // 表示どおりに確定して送り仮名から次の▽を始める。先頭の漢字の部分はユーザー辞書に登録する
            ctx.step(printableKeyEventAction(character: "a"), [.fixedText("今は"), .composing("か")])
            XCTAssertNil(ctx.stateMachine.liveConversion)
            XCTAssertEqual(Global.dictionary.refer("いま"), [Word("今")])
            // 母音の大文字も同じ。ライブ変換の結果が届いていないときはかなのまま確定する
            ctx.step(printableKeyEventAction(character: "e", withShift: true), [.fixedText("か"), .composing("え")])
            // 「ん」が確定してから送り仮名を始めたときは「ん」まで確定する
            ctx.step(printableKeyEventAction(character: "n"), [.composing("えn")])
            ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("えん*t")])
            ctx.step(printableKeyEventAction(character: "o"), [.fixedText("えん"), .composing("と")])
        }
    }

    @MainActor func testLiveConversionOkuriWordStartsRegistration() async {
        // 送り仮名の前がライブ変換で漢字かカタカナで終わっていれば、辞書にない送りありの語として単語登録に入り、案も出す
        let scorer = SuggestionScorer(["ググる"])
        let originalRanker = Global.candidateRanker
        let originalLiveConversion = Global.liveConversion
        let originalSuggest = Global.suggestUnknownWords
        defer {
            Global.candidateRanker = originalRanker
            Global.liveConversion = originalLiveConversion
            Global.suggestUnknownWords = originalSuggest
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.liveConversion = true
        Global.suggestUnknownWords = true

        let ctx = StateMachineTestContext()
        let prompt = "[登録：ぐぐ*る]"
        ctx.step(printableKeyEventAction(character: "g", withShift: true), [.composing("g")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("ぐ")])
        ctx.step(printableKeyEventAction(character: "g"), [.composing("ぐg")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("ぐぐ")])
        ctx.stateMachine.liveConversion = (yomi: "ぐぐ", text: "ググ")
        ctx.step(printableKeyEventAction(character: "r", withShift: true),
                 [.markedText(MarkedText([.markerCompose, .plain("ググ*r")]))])
        ctx.step(printableKeyEventAction(character: "u"), [.modeChanged(.hiragana), .markedPlain(prompt)])
        await waitForRegisterSuggestion(ctx)
        ctx.expect([.markedText(MarkedText([.plain(prompt), .cursor, .prediction("ググ")]))])
        XCTAssertEqual(scorer.requests.map(\.okuri), ["る"])
        ctx.step(tabAction, [.markedText(MarkedText([.plain(prompt), .plain("ググ")]))])
        ctx.step(enterAction, [.fixedText("ググる")])
        XCTAssertEqual(Global.dictionary.refer("ぐぐr"), [Word("ググ", okuri: "る")])
    }

    @MainActor func testLiveConversionOkuriWithCandidates() {
        Global.dictionary.setEntries(["とr": [Word("取")]])
        withLiveConversion {
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
            ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
            ctx.stateMachine.liveConversion = (yomi: "と", text: "都")
            ctx.step(printableKeyEventAction(character: "r", withShift: true),
                     [.markedText(MarkedText([.markerCompose, .plain("都*r")]))])
            // 送り仮名つきの候補が辞書にあれば、これまでどおり変換する
            ctx.step(printableKeyEventAction(character: "u"), [.selecting("取る")])
            ctx.step(enterAction, [.fixedText("取る")])
        }
    }

    @MainActor func testLiveConversionEnterWhileTypingOkuri() {
        withLiveConversion {
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
            ctx.stateMachine.liveConversion = (yomi: "い", text: "胃")
            ctx.step(printableKeyEventAction(character: "t", withShift: true),
                     [.markedText(MarkedText([.markerCompose, .plain("胃*t")]))])
            // 送り仮名の入力中の Enter は、通常の確定と同じく送り仮名を捨てて、読みの部分を表示どおりに確定する
            ctx.step(enterAction, [.fixedText("胃")])
            XCTAssertEqual(Global.dictionary.refer("い"), [Word("胃")])
        }
    }

    /// ▽の表示がライブ変換の結果になっているイベント
    private func live(_ text: String) -> InputMethodEvent {
        .markedText(MarkedText([.markerCompose, .plain(text)]))
    }

    /// InputController と同じく、読みが変わるたびにライブ変換を頼む。
    /// ユーザー辞書にある読みはその場で表示が変わるので、結果を待たずに確かめられる
    @MainActor private func requestLiveConversionOnYomiChange(_ ctx: StateMachineTestContext) -> AnyCancellable {
        ctx.stateMachine.yomiEvent.sink { [weak stateMachine = ctx.stateMachine] event in
            if case .other(let yomi) = event {
                stateMachine?.requestLiveConversion(yomi: yomi)
            }
        }
    }

    @MainActor func testLiveConversionBackspaceRevertsToPreviousText() {
        Global.dictionary.setEntries(["い": [Word("胃")], "いま": [Word("今")]])
        withLiveConversion {
            let ctx = StateMachineTestContext()
            let cancellable = requestLiveConversionOnYomiChange(ctx)
            defer { cancellable.cancel() }
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い"), live("胃")])
            ctx.step(printableKeyEventAction(character: "m"), [live("胃m")])
            ctx.step(printableKeyEventAction(character: "a"), [live("胃ま"), live("今")])
            // 表示が変わった直後のバックスペースは、1文字消さずに変わる前の表示に戻す
            ctx.step(backspaceAction, [live("胃ま")])
            // もう一度押すと1文字消す
            ctx.step(backspaceAction, [live("胃")])
            ctx.step(backspaceAction, [.composing()])
        }
    }

    @MainActor func testLiveConversionBackspaceRevertsToKana() {
        Global.dictionary.setEntries(["い": [Word("胃")]])
        withLiveConversion {
            let ctx = StateMachineTestContext()
            let cancellable = requestLiveConversionOnYomiChange(ctx)
            defer { cancellable.cancel() }
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い"), live("胃")])
            // かなから変わったときは、かなに戻す
            ctx.step(backspaceAction, [.composing("い")])
            // 戻した表示のまま確定し、取り消した語はユーザー辞書に登録しない
            Global.dictionary.setEntries([:])
            ctx.step(enterAction, [.fixedText("い")])
            XCTAssertEqual(Global.dictionary.refer("い"), [])
            // 確定したあとに同じ読みを打ったときは、またライブ変換する
            Global.dictionary.setEntries(["い": [Word("胃")]])
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い"), live("胃")])
        }
    }

    @MainActor func testLiveConversionBackspaceDeletesRepeatedly() {
        Global.dictionary.setEntries(["い": [Word("胃")], "いま": [Word("今")], "いまは": [Word("居間は")]])
        withLiveConversion {
            let ctx = StateMachineTestContext()
            let cancellable = requestLiveConversionOnYomiChange(ctx)
            defer { cancellable.cancel() }
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い"), live("胃")])
            ctx.step(printableKeyEventAction(character: "m"), [live("胃m")])
            ctx.step(printableKeyEventAction(character: "a"), [live("胃ま"), live("今")])
            ctx.step(printableKeyEventAction(character: "h"), [live("今h")])
            ctx.step(printableKeyEventAction(character: "a"), [live("今は"), live("居間は")])
            ctx.step(backspaceAction, [live("今は")])
            ctx.step(backspaceAction, [live("今")])
            // 消したあとの読みがライブ変換されて表示が変わっても、続けて押したときは戻さずに消す
            ctx.step(backspaceAction, [.composing("い"), live("胃")])
            ctx.step(backspaceAction, [.composing()])
        }
    }

    @MainActor func testLiveConversionBackspaceAfterAnotherKeyDeletes() {
        Global.dictionary.setEntries(["い": [Word("胃")], "いま": [Word("胃ま")]])
        withLiveConversion {
            let ctx = StateMachineTestContext()
            let cancellable = requestLiveConversionOnYomiChange(ctx)
            defer { cancellable.cancel() }
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い"), live("胃")])
            // 表示が変わったあとに別のキーを打っていたら、これまでどおり 1 文字消す
            ctx.step(printableKeyEventAction(character: "m"), [live("胃m")])
            ctx.step(backspaceAction, [live("胃")])
            ctx.step(printableKeyEventAction(character: "m"), [live("胃m")])
            // ライブ変換しても表示が変わらなければ、これまでどおり 1 文字消す
            ctx.step(printableKeyEventAction(character: "a"), [live("胃ま"), live("胃ま")])
            ctx.step(backspaceAction, [.composing("い"), live("胃")])
        }
    }

    @MainActor func testLiveConversionRevertedYomiIsNotConvertedAgain() {
        Global.dictionary.setEntries(["い": [Word("胃")]])
        withLiveConversion {
            Global.fixByPunctuation = true
            let ctx = StateMachineTestContext()
            let cancellable = requestLiveConversionOnYomiChange(ctx)
            defer { cancellable.cancel() }
            ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い"), live("胃")])
            ctx.step(backspaceAction, [.composing("い")])
            // 送り仮名の入力を始めてやめても、取り消したライブ変換は出さない
            ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("い*t")])
            ctx.step(backspaceAction, [.composing("い*")])
            ctx.step(backspaceAction, [.composing("い")])
            // 句読点で確定するときも、戻した表示のまま確定する
            ctx.step(printableKeyEventAction(character: "."), [.fixedText("い。")])
        }
    }

    @MainActor func testLiveConversionBackspaceRevertsResultFromModel() async {
        // 言語モデルの結果が裏で届いて表示が変わったときも、変わる前の表示に戻す
        let scorer = ConvertScorer(["い": "胃", "いま": "今"])
        let originalRanker = Global.candidateRanker
        let originalLiveConversion = Global.liveConversion
        defer {
            Global.candidateRanker = originalRanker
            Global.liveConversion = originalLiveConversion
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.liveConversion = true

        func waitForDisplay(_ ctx: StateMachineTestContext, _ text: String) async {
            let expected = live(text)
            let expectation = expectation(description: "liveConversion")
            let cancellable = ctx.stateMachine.inputMethodEvent.sink { event in
                if event == expected {
                    expectation.fulfill()
                }
            }
            await fulfillment(of: [expectation], timeout: 2)
            cancellable.cancel()
            ctx.expect([expected])
        }

        let ctx = StateMachineTestContext()
        let cancellable = requestLiveConversionOnYomiChange(ctx)
        defer { cancellable.cancel() }
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        await waitForDisplay(ctx, "胃")
        ctx.step(printableKeyEventAction(character: "m"), [live("胃m")])
        ctx.step(printableKeyEventAction(character: "a"), [live("胃ま")])
        await waitForDisplay(ctx, "今")
        ctx.step(backspaceAction, [live("胃ま")])
        ctx.step(backspaceAction, [live("胃")])
        XCTAssertEqual(scorer.yomis, ["い", "いま"], "戻したあとに同じ読みを頼み直さない")
    }

    /// 言語モデルには読みの数字を半角で渡し、全角で打った数字は結果でも全角で表示する
    @MainActor func testLiveConversionFullWidthDigits() async {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        let scorer = ConvertScorer(["い1": "胃1"])
        let originalRanker = Global.candidateRanker
        let originalLiveConversion = Global.liveConversion
        defer {
            Global.candidateRanker = originalRanker
            Global.liveConversion = originalLiveConversion
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.liveConversion = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "1"), [.composing("い１")])
        let expectation = expectation(description: "liveConversion")
        let expected = live("胃１")
        let cancellable = ctx.stateMachine.inputMethodEvent.sink { event in
            if event == expected {
                expectation.fulfill()
            }
        }
        ctx.stateMachine.requestLiveConversion(yomi: "い１")
        await fulfillment(of: [expectation], timeout: 2)
        cancellable.cancel()
        ctx.expect([expected])
        XCTAssertEqual(scorer.yomis, ["い1"])
        ctx.step(enterAction, [.fixedText("胃１")])
    }

    @MainActor func testFixByPunctuationOff() {
        // 初期値 (オフ) では macSKK と同じく、▽ で打った句読点は読みに付ける
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "m"), [.composing("あm")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("あめ")])
        ctx.step(printableKeyEventAction(character: ","), [.composing("あめ、")])
    }

    @MainActor func testFixByPunctuation() {
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext()
        // ▽ で句読点を打つと、表示どおりに (ライブ変換を使っていなければかなのまま) 確定して句読点を入れる
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "m"), [.composing("あm")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("あめ")])
        ctx.step(printableKeyEventAction(character: ","), [.fixedText("あめ、")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        // 未確定ローマ字の n は「ん」にして確定する
        ctx.step(printableKeyEventAction(character: "h", withShift: true), [.composing("h")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("ほ")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("ほn")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("ほん。")])
        // ほかの未確定ローマ字は捨てる (Enter と同じ)
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
        ctx.step(printableKeyEventAction(character: "k"), [.composing("かk")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("か。")])
        // ▽ でないときはこれまでどおり
        ctx.step(printableKeyEventAction(character: ","), [.fixedText("、")])
        // ローマ字かな変換で句読点にならないとき ("z," は "‥") は読みに付ける
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "z"), [.composing("あz")])
        ctx.step(printableKeyEventAction(character: ","), [.composing("あ‥")])
        ctx.step(enterAction, [.fixedText("あ‥")])
    }

    @MainActor func testFixByPunctuationWithPunctuationSetting() {
        let originalPunctuation = Global.punctuation
        defer { Global.punctuation = originalPunctuation }
        Global.fixByPunctuation = true
        Global.punctuation = Punctuation(comma: .comma, period: .period)
        let ctx = StateMachineTestContext()
        // カンマ・ピリオドの挙動の設定で「，」「．」を入れるときも確定する
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: ","), [.fixedText("あ，")])
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("い．")])
    }

    @MainActor func testFixByPunctuationKatakana() {
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext(inputMode: .katakana)
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("ア")])
        ctx.step(printableKeyEventAction(character: "m"), [.composing("アm")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("アメ")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("アメ。")])
    }

    @MainActor func testFixByPunctuationKeepsPunctuationInYomi() {
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext()
        // カーソルを動かしているときは、これまでどおりカーソル位置の読みに付ける
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(printableKeyEventAction(character: ","), [.composingWithCursor(before: "あ、", after: "い")])
        ctx.step(cancelAction, [.emptyMarked])
        // ▽ だけで読みが空のときも読みに付ける
        ctx.step(printableKeyEventAction(character: "q", withShift: true), [.composing()])
        ctx.step(printableKeyEventAction(character: ","), [.composing("、")])
    }

    @MainActor func testFixByPunctuationOverridesFixedCompletionByPeriod() {
        Global.fixByPunctuation = true
        Global.fixedCompletionByPeriod = true
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])
        // ピリオドキーでも最初の補完候補では確定せず、表示どおりに確定して句読点を入れる
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("あ。")])
        XCTAssertEqual(Global.dictionary.refer("あさ"), [])
    }

    @MainActor func testFixByPunctuationInRegistering() {
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        ctx.step(printableKeyEventAction(character: "i", withShift: true),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .markerCompose, .plain("い")]))])
        // 単語登録中も、▽ の部分を確定して句読点と一緒に登録欄に入れる
        ctx.step(printableKeyEventAction(character: ","),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .plain("い、")]))])
    }

    @MainActor func testFixByPunctuationWithLiveConversion() {
        Global.fixByPunctuation = true
        withLiveConversion {
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
            ctx.step(printableKeyEventAction(character: "m"), [.composing("あm")])
            ctx.step(printableKeyEventAction(character: "e"), [.composing("あめ")])
            ctx.stateMachine.liveConversion = (yomi: "あめ", text: "雨")
            // ライブ変換の表示どおりに確定して句読点を入れる。先頭の漢字の部分はユーザー辞書に登録する
            ctx.step(printableKeyEventAction(character: ","), [.fixedText("雨、")])
            XCTAssertNil(ctx.stateMachine.liveConversion)
            XCTAssertEqual(Global.dictionary.refer("あめ"), [Word("雨")])
        }
    }

    @MainActor func testFullWidthQuestionExclamation() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthMarks: true)
        let ctx = StateMachineTestContext()
        // ▽ でないときは全角で入れる
        ctx.step(shiftKey("?", "/"), [.fixedText("？")])
        ctx.step(shiftKey("!", "1"), [.fixedText("！")])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(shiftKey("!", "1"), [.fixedText("ん"), .fixedText("！")])
        // ▽ では読みに付ける (句読点で確定する設定がオフのとき)。Shift を押していても記号は送り仮名にしない
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey("?", "/"), [.composing("あ？")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("あ？n")])
        ctx.step(shiftKey("!", "1"), [.composing("あ？ん！")])
        ctx.step(enterAction, [.fixedText("あ？ん！")])
    }

    @MainActor func testFullWidthQuestionExclamationKatakanaAndHankaku() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthMarks: true)
        let katakana = StateMachineTestContext(inputMode: .katakana)
        katakana.step(shiftKey("?", "/"), [.fixedText("？")])
        // 半角カナでは半角のまま
        let hankaku = StateMachineTestContext(inputMode: .hankaku)
        hankaku.step(shiftKey("?", "/"), [.fixedText("?")])
    }

    @MainActor func testFullWidthQuestionExclamationOff() {
        // 初期値 (オフ) では macSKK と同じく半角のまま (デフォルトのローマ字かな変換ルールに "?" "!" はない)
        let ctx = StateMachineTestContext()
        ctx.step(shiftKey("?", "/"), [.fixedText("?")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey("!", "1"), [.composing("あ!")])
    }

    @MainActor func testFullWidthSymbols() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        let ctx = StateMachineTestContext()
        ctx.step(shiftKey("(", "8"), [.fixedText("（")])
        ctx.step(shiftKey(")", "9"), [.fixedText("）")])
        ctx.step(shiftKey("%", "5"), [.fixedText("％")])
        // "?" と "!" の設定がオフでも全角にする
        ctx.step(shiftKey("!", "1"), [.fixedText("！")])
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("１")])
        // ローマ字かな変換ルールにある記号はルールに従う
        ctx.step(printableKeyEventAction(character: "-"), [.fixedText("ー")])
        ctx.step(printableKeyEventAction(character: "["), [.fixedText("「")])
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.step(printableKeyEventAction(character: "2"), [.fixedText("ん"), .fixedText("２")])

        let katakana = StateMachineTestContext(inputMode: .katakana)
        katakana.step(shiftKey("(", "8"), [.fixedText("（")])
        katakana.step(printableKeyEventAction(character: "1"), [.fixedText("１")])
        // 半角カナと英数では半角のまま
        let hankaku = StateMachineTestContext(inputMode: .hankaku)
        hankaku.step(shiftKey("(", "8"), [.fixedText("(")])
        hankaku.step(printableKeyEventAction(character: "1"), [.fixedText("1")])
        hankaku.step(printableKeyEventAction(character: "¥"), [.fixedText("¥")])
        let direct = StateMachineTestContext(inputMode: .direct)
        direct.step(shiftKey("(", "8"), returns: false)
        direct.step(printableKeyEventAction(character: "1"), returns: false)
    }

    @MainActor func testFullWidthSymbolsComposing() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        // 句読点で確定する設定でも、かっこや数字では確定しない
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey("(", "8"), [.composing("あ（")])
        ctx.step(printableKeyEventAction(character: "1"), [.composing("あ（１")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("あ（１n")])
        ctx.step(shiftKey(")", "9"), [.composing("あ（１ん）")])
        ctx.step(enterAction, [.fixedText("あ（１ん）")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey("!", "1"), [.fixedText("あ！")])
    }

    /// 送り仮名の入力中は、半角のときと同じく記号と数字を無視する
    @MainActor func testFullWidthSymbolsOkuri() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.markedText(MarkedText([.markerCompose, .plain("あ*k")]))])
        let state = ctx.stateMachine.state
        ctx.step(printableKeyEventAction(character: "1"))
        ctx.step(shiftKey("(", "8"))
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, state.inputMethod)
    }

    /// 読みの数字を全角で表示していても、辞書は半角の数字で引く
    @MainActor func testFullWidthSymbolsNumberConversion() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        Global.dictionary.setEntries(["だい#": [Word("第#1"), Word("第#0")]])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "d", withShift: true), [.composing("d")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("だ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("だい")])
        ctx.step(printableKeyEventAction(character: "1"), [.composing("だい１")])
        ctx.step(printableKeyEventAction(character: "0"), [.composing("だい１０")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第１０")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第10")])
        ctx.step(enterAction, [.fixedText("第10")])
    }

    /// キー操作に使う記号と接尾辞の ">" は、これまでどおり操作に使う
    @MainActor func testFullWidthSymbolsKeyBinding() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        Global.dictionary.setEntries([">し": [Word("氏")]])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.markedText(MarkedText([.markerCompose]))])
        ctx.step(shiftKey(">", "."), [.composing(">")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing(">s")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing(">し")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("氏")])
        ctx.step(enterAction, [.fixedText("氏")])
        // ローマ字の途中の ";" は送り仮名の開始
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "k"), [.composing("あk")])
        ctx.step(printableKeyEventAction(character: ";"), [.markedText(MarkedText([.markerCompose, .plain("あ*k")]))])
        guard case .composing(let composing) = ctx.stateMachine.state.inputMethod else { return XCTFail() }
        XCTAssertEqual(composing.text, ["あ"])
        XCTAssertNotNil(composing.okuri)
    }

    /// Chromiumでは全角の記号や数字もキー入力として渡るので、いったん未確定文字列にする
    @MainActor func testFullWidthSymbolsThroughMarkedText() {
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthSymbols: true)
        let ctx = StateMachineTestContext(fixesCharacterThroughMarkedText: true)
        ctx.step(shiftKey("(", "8"), [.markedPlain("（")])
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("（"), .markedPlain("１")])
        ctx.stateMachine.fixImmediateText()
        ctx.expect([.fixedText("１")])

        // 「1文字目を未確定扱い」の設定でも未確定文字列にする
        let workaround = StateMachineTestContext(enableMarkedTextWorkaround: true)
        workaround.step(shiftKey("(", "8"), [.markedPlain("（")])
        workaround.step(printableKeyEventAction(character: "1"), [.fixedText("（"), .markedPlain("１")])
        workaround.step(enterAction, [.fixedText("１")])
    }

    @MainActor func testFullWidthSymbolsOff() {
        // 初期値 (オフ) では macSKK と同じく半角のまま
        let ctx = StateMachineTestContext()
        ctx.step(shiftKey("(", "8"), [.fixedText("(")])
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("1")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(shiftKey(")", "9"), [.composing("あ)")])
        ctx.step(printableKeyEventAction(character: "1"), [.composing("あ)1")])
    }

    @MainActor func testFixByPunctuationQuestionExclamation() {
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext()
        // ▽ で "?" "!" を打つと、表示どおりに確定して半角のまま入れる
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "m"), [.composing("あm")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("あめ")])
        ctx.step(shiftKey("?", "/"), [.fixedText("あめ?")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        // 未確定ローマ字の n は「ん」にして確定する
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("な")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("なn")])
        ctx.step(shiftKey("!", "1"), [.fixedText("なん!")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        // ほかの未確定ローマ字は捨てる
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("k")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("か")])
        ctx.step(printableKeyEventAction(character: "k"), [.composing("かk")])
        ctx.step(shiftKey("?", "/"), [.fixedText("か?")])
        // ▽ だけで読みが空のときは読みに付ける
        ctx.step(printableKeyEventAction(character: "q", withShift: true), [.composing()])
        ctx.step(shiftKey("!", "1"), [.composing("!")])
    }

    @MainActor func testFixByPunctuationFullWidthQuestionExclamation() {
        Global.fixByPunctuation = true
        Global.punctuation = Punctuation(comma: .default, period: .default, fullWidthMarks: true)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "m"), [.composing("あm")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("あめ")])
        ctx.step(shiftKey("?", "/"), [.fixedText("あめ？")])
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("な")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("なn")])
        ctx.step(shiftKey("!", "1"), [.fixedText("なん！")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
    }

    @MainActor func testFixByPunctuationQuestionExclamationKeepsInYomi() {
        Global.fixByPunctuation = true
        let ctx = StateMachineTestContext()
        // カーソルを動かしているときは、これまでどおりカーソル位置の読みに付ける
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あ", after: "い")])
        ctx.step(shiftKey("?", "/"), [.composingWithCursor(before: "あ?", after: "い")])
    }

    @MainActor func testFixByPunctuationQuestionExclamationWithLiveConversion() {
        Global.fixByPunctuation = true
        withLiveConversion {
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
            ctx.step(printableKeyEventAction(character: "m"), [.composing("あm")])
            ctx.step(printableKeyEventAction(character: "e"), [.composing("あめ")])
            ctx.stateMachine.liveConversion = (yomi: "あめ", text: "雨")
            // ライブ変換の表示どおりに確定して "?" を入れる
            ctx.step(shiftKey("?", "/"), [.fixedText("雨?")])
            XCTAssertNil(ctx.stateMachine.liveConversion)
            XCTAssertEqual(Global.dictionary.refer("あめ"), [Word("雨")])
        }
    }

    @MainActor func testLiveConversionPeriodDoesNotFixCompletion() {
        Global.fixedCompletionByPeriod = true
        withLiveConversion {
            let ctx = StateMachineTestContext()
            ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
            ctx.stateMachine.liveConversion = (yomi: "あ", text: "亜")
            ctx.stateMachine.completion = .candidates([
                Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
                Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
            ])
            // ライブ変換中は補完候補が▽に見えていないので、句読点で確定する設定がオフでも、
            // ピリオドキーで最初の補完候補を確定せず、これまでどおり句読点を読みに付ける
            ctx.step(printableKeyEventAction(character: "."), [.composing("亜。")])
            XCTAssertEqual(Global.dictionary.refer("あさ"), [])
            // 句読点で確定する設定がオンなら、表示どおりに確定する
            Global.fixByPunctuation = true
            ctx.step(printableKeyEventAction(character: "."), [.fixedText("亜。。")])
        }
    }

    /// ライブ変換で読みごとに決まった結果を返し、頼まれた読みを覚えておく採点器
    private final class ConvertScorer: CandidateScorer, @unchecked Sendable {
        let conversions: [String: String]
        private let lock = NSLock()
        private var _yomis: [String] = []
        var yomis: [String] { lock.withLock { _yomis } }
        init(_ conversions: [String: String]) { self.conversions = conversions }
        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? { nil }
        func convert(context: String, yomi: String, deadline: Date) -> String? {
            lock.withLock { _yomis.append(yomi) }
            return conversions[yomi]
        }
    }

    @MainActor func testFixByPunctuationWaitsForLiveConversion() {
        let scorer = ConvertScorer(["あめがふった": "雨が降った", "ほん": "本"])
        let originalRanker = Global.candidateRanker
        let originalLiveConversion = Global.liveConversion
        defer {
            Global.candidateRanker = originalRanker
            Global.liveConversion = originalLiveConversion
        }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.liveConversion = true
        Global.fixByPunctuation = true

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        for (character, withShift) in [("a", true), ("m", false), ("e", false), ("g", false), ("a", false),
                                       ("f", false), ("u", false), ("t", false), ("t", false), ("a", false)] {
            ctx.step(printableKeyEventAction(character: Character(character), withShift: withShift))
        }
        // 裏で頼んだライブ変換の結果が届く前に句読点を打っても、結果を待ってから表示どおりに確定する
        // (InputController は読みが変わるたびに頼む)
        ctx.stateMachine.requestLiveConversion(yomi: "あめがふった")
        ctx.step(printableKeyEventAction(character: "."))
        XCTAssertEqual(textInput.text, "雨が降った。")
        XCTAssertEqual(scorer.yomis, ["あめがふった"], "裏で頼んだ変換の結果を使い、頼み直さない")

        // 今の読みでまだ頼んでいないとき (n が句読点で「ん」になったときなど) は、その場で変換する
        ctx.step(printableKeyEventAction(character: "h", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: "n"))
        ctx.step(printableKeyEventAction(character: ","))
        XCTAssertEqual(textInput.text, "雨が降った。本、")
        XCTAssertEqual(scorer.yomis, ["あめがふった", "ほん"])

        // 変換できなかったときは、今の表示 (かな) のまま確定する
        ctx.step(printableKeyEventAction(character: "k", withShift: true))
        ctx.step(printableKeyEventAction(character: "a"))
        ctx.step(printableKeyEventAction(character: "s"))
        ctx.step(printableKeyEventAction(character: "a"))
        ctx.step(printableKeyEventAction(character: "."))
        XCTAssertEqual(textInput.text, "雨が降った。本、かさ。")
    }

    @MainActor func testHandleComposingAbbrevSpace() {
        Global.dictionary.setEntries(["n": [Word("美")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("n")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("美")])
        ctx.step(enterAction, [.fixedText("美"), .modeChanged(.hiragana)])
    }
    
    @MainActor func testHandleComposingCtrlY() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        // 単語登録中でないときのCtrl-Yはtrueを返してなにもしない
        ctx.step(registerPasteAction)
    }

    @MainActor func testHandleComposingReconvert() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        // trueを返してなにもしない
        ctx.step(reconvertAction)
    }

    @MainActor func testHandleComposingUnregisteredKeyEventWithModifiers() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        // キーバインドとして登録されてないC-kはhandleはtrueを返して無視する
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: "k", characterIgnoringModifiers: "k", modifierFlags: .control)))
        // Cmd-cもhandleせずtrueを返して無視する
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: "c", characterIgnoringModifiers: "c", modifierFlags: .command)))
    }

    @MainActor func testHandleComposingShiftSpace() {
        Global.dictionary.setEntries(["あさ": [Word("朝"), Word("麻")]])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .yomi(["あさ"], 0)
        ctx.step(printableKeyEventAction(character: " ", withShift: true), [.selecting("朝")])
        ctx.step(enterAction, [.fixedText("朝")])
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.completion = .candidates([Candidate("井の頭公園", original: Candidate.Original(midashi: "いのかしらこうえん", word: "井の頭公園"))])
        // 補完が変換候補の場合はなにもしない
        ctx.step(printableKeyEventAction(character: " ", withShift: true))
    }

    @MainActor func testHandleComposingSelectCompletionByKey() {
        let ctx = StateMachineTestContext()

        let candidates: Completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])

        // 表示から規定時間以内に数字キーを押すと読みとして入力される
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = candidates
        ctx.stateMachine.completionSetAt = Date()
        ctx.step(printableKeyEventAction(character: "1"), [.composing("あ1")])
        // ESCで ▽あ1 を破棄
        ctx.step(cancelAction, [.emptyMarked])

        // completionSetAt が 規定時間以上前なら補完候補で確定する
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = candidates
        ctx.stateMachine.completionSetAt = Date(timeIntervalSinceNow: -(Global.completionConfirmationTimeLimit + 0.1))
        ctx.step(printableKeyEventAction(character: "1"), [.fixedText("朝")])
        XCTAssertEqual(Global.dictionary.refer("あさ"), [Word("朝")])

        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = candidates
        ctx.stateMachine.completionSetAt = Date(timeIntervalSinceNow: -(Global.completionConfirmationTimeLimit + 0.1))
        Global.displayCandidateCount = 1
        // 候補表示数が1なので2を押しても補完候補では確定せず読みとして入力される
        ctx.step(printableKeyEventAction(character: "2"), [.composing("あ2")])
    }

    @MainActor func testHandleComposingSelectCompletionByShiftedKey() {
        let ctx = StateMachineTestContext()

        let candidates: Completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])

        // 規定時間以上経っていても、Shift-1 は補完候補の選択に使わず "!" として入力する
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = candidates
        ctx.stateMachine.completionSetAt = Date(timeIntervalSinceNow: -(Global.completionConfirmationTimeLimit + 0.1))
        ctx.step(printableKeyEventAction(character: "!", characterIgnoringModifier: "1", withShift: true), [.composing("あ!")])
    }

    @MainActor func testHandleComposingPeriod() {
        let ctx = StateMachineTestContext()
        Global.fixedCompletionByPeriod = true

        // fixedCompletionByPeriodがtrueならピリオドキーで最初の補完候補で確定する
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("朝")])
        XCTAssertEqual(Global.dictionary.refer("あさ"), [Word("朝")])

        // 補完候補が読みのみの場合はピリオドキーで確定はしない
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .yomi(["あさ"], 0)
        ctx.step(printableKeyEventAction(character: "."), [.composing("あ。")])
        // "z." のようなピリオドを含む入力はそちらを優先する
        ctx.step(enterAction, [.fixedText("あ。")])
        ctx.step(printableKeyEventAction(character: "z"), [.markedPlain("z")])
        ctx.step(printableKeyEventAction(character: "."), [.fixedText("…")])
    }

    @MainActor func testHandleComposingOkuriRuleWithShift() {
        // kana-rule.conf の <okuri> デリミタを含むルール (gq,が<okuri>い) のテスト
        // ▽ね + g + Shift+Q → ねが に対して い を送り仮名として辞書変換を開始する
        // 辞書に "ねがi" エントリがないため単語登録モードへ
        Global.kanaRule = try! Romaji(source: ["ne,ね", "gq,が<okuri>い"].joined(separator: "\n"), initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("ね")])
        ctx.step(printableKeyEventAction(character: "g"), [.composing("ねg")])
        ctx.step(printableKeyEventAction(character: "q", withShift: true),
                 [.modeChanged(.hiragana), .markedPlain("[登録：ねが*い]")])
        ctx.step(cancelAction, [.composing("ねがい")])
        ctx.step(cancelAction, [.emptyMarked])
        ctx.step(printableKeyEventAction(character: "g", withShift: true), [.composing("g")])
        ctx.step(printableKeyEventAction(character: "q", withShift: true),
                 [.modeChanged(.hiragana), .markedPlain("[登録：が*い]")])
        ctx.step(cancelAction, [.composing("がい")])
        ctx.step(cancelAction, [.emptyMarked])
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("ね")])
        ctx.step(printableKeyEventAction(character: "g", withShift: true), [.composing("ね*g")])
        ctx.step(printableKeyEventAction(character: "q"),
                 [.modeChanged(.hiragana), .markedPlain("[登録：ね*がい]")])
    }

    @MainActor func testHandleComposingOkuriRuleWithoutShift() {
        // kana-rule.conf の <okuri> デリミタを含むルール (gq,が<okuri>い) で
        // シフトなし入力の場合: ▽ね + g + q → ▽ねがい（変換起動しない）
        Global.kanaRule = try! Romaji(source: ["ne,ね", "gq,が<okuri>い"].joined(separator: "\n"), initialRomaji: nil)
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "n", withShift: true), [.composing("n")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("ね")])
        ctx.step(printableKeyEventAction(character: "g"), [.composing("ねg")])
        ctx.step(printableKeyEventAction(character: "q"), [.composing("ねがい")])
    }

    @MainActor func testHandleComposingOkuriRuleWithShiftCursor() {
        // kana-rule.conf の <okuri> デリミタを含むルール (gq,が<okuri>い) のテストのカーソル移動あり
        Global.kanaRule = try! Romaji(source: ["a,あ", "ne,ね", "gq,が<okuri>い"].joined(separator: "\n"), initialRomaji: nil)
        Global.dictionary.setEntries(["ねがi": [Word("願")]])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(leftKeyAction, [.composingWithCursor(after: "あ")])
        ctx.step(printableKeyEventAction(character: "n", withShift: true),
                 [.composingWithCursor(before: "n", after: "あ")])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.composingWithCursor(before: "ね", after: "あ")])
        ctx.step(printableKeyEventAction(character: "g"),
                 [.composingWithCursor(before: "ねg", after: "あ")])
        ctx.step(printableKeyEventAction(character: "q", withShift: true),
                 [.selectingWithCursor("願い", after: "あ")])
        ctx.step(enterAction, [.fixedText("願い"), .composing("あ")])
    }

    @MainActor func testHandleRegisteringEnter() {
        Global.dictionary.setEntries(["お": [Word("尾")]])

        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(prompt), .plain("s")]))])
        ctx.step(printableKeyEventAction(character: "o"),
                 [.markedText(MarkedText([.plain(prompt), .plain("そ")]))])
        ctx.step(printableKeyEventAction(character: "o", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .plain("そ"), .markerCompose, .plain("お")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.markedText(MarkedText([.plain(prompt), .plain("そ"), .markerSelect, .emphasized("尾")]))])
        ctx.step(enterAction, [.markedText(MarkedText([.plain(prompt), .plain("そ尾")]))])
        ctx.step(enterAction, [.fixedText("そ尾")])
        XCTAssertEqual(Global.dictionary.refer("あ"), [Word("そ尾")])
    }

    @MainActor func testHandleRegisteringEnterEmpty() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        // 空文字列を登録しようとしたらキャンセル扱いとする
        ctx.step(enterAction, [.composing("あ")])
        XCTAssertEqual(Global.dictionary.refer("あ"), [])
    }

    @MainActor func testHandleRegisteringStickyShift() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: ";"),
                 [.markedText(MarkedText([.plain(prompt), .markerCompose]))])
        ctx.step(printableKeyEventAction(character: "l"),
                 [.markedPlain(prompt), .modeChanged(.direct), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: ";"),
                 [.markedText(MarkedText([.plain(prompt), .plain(";")]))])
    }

    @MainActor func testHandleRegisteringEmptyOkuri() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: ";"), [.composing("あ*")])
        // 送り仮名が未入力時は見出しに送り仮名を表示しない
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
    }

    @MainActor func testHandleRegisteringLeftRight() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い*う]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true),
                 [.modeChanged(.hiragana), .markedPlain(prompt)])
        // 登録する単語が空の間は左右キーを押してもカーソルは動かない
        ctx.step(leftKeyAction, [.markedPlain(prompt)])
        ctx.step(rightKeyAction, [.markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(prompt), .plain("え")]))])
        ctx.step(leftKeyAction,
                 [.markedText(MarkedText([.plain(prompt), .cursor, .plain("え")]))])
        // 先頭まで来ているのでこれ以上は左に動かない
        ctx.step(leftKeyAction,
                 [.markedText(MarkedText([.plain(prompt), .cursor, .plain("え")]))])
        // "あ"と"え"の間にカーソル
        ctx.step(printableKeyEventAction(character: "a"),
                 [.markedText(MarkedText([.plain(prompt), .plain("あ"), .cursor, .plain("え")]))])
        ctx.step(rightKeyAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("あえ")]))])
        ctx.step(leftKeyAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("あ"), .cursor, .plain("え")]))])
        ctx.step(printableKeyEventAction(character: "o", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .plain("あ"), .markerCompose, .plain("お"), .cursor, .plain("え")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(prompt), .plain("あ"), .markerCompose, .plain("おs"), .cursor, .plain("え")]))])
        ctx.step(printableKeyEventAction(character: "o"),
                 [.markedText(MarkedText([.plain(prompt), .plain("あ"), .markerCompose, .plain("おそ"), .cursor, .plain("え")]))])
        ctx.step(printableKeyEventAction(character: "k", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .plain("あ"), .markerCompose, .plain("おそ*k"), .cursor, .plain("え")]))])
    }

    @MainActor func testHandleRegisteringBackspace() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(prompt), .plain("うえ")]))])
        ctx.step(leftKeyAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("う"), .cursor, .plain("え")]))])
        ctx.step(backspaceAction,
                 [.markedText(MarkedText([.plain(prompt), .cursor, .plain("え")]))])
    }

    @MainActor func testHandleRegisteringDelete() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(prompt), .plain("うえ")]))])
        ctx.step(leftKeyAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("う"), .cursor, .plain("え")]))])
        ctx.step(deleteAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
    }

    @MainActor func testHandleRegisteringCancel() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(printableKeyEventAction(character: "e", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .plain("う"), .markerCompose, .plain("え")]))])
        ctx.step(cancelAction, [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(cancelAction, [.composing("い")])
    }

    @MainActor func testHandleRegisteringOkuriCancel() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true),
                 [.modeChanged(.hiragana), .markedPlain("[登録：い*う]")])
        ctx.step(cancelAction, [.composing("いう")])
    }

    @MainActor func testHandleRegisteringRecursive() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        let nestedPrompt = "[[登録：う]]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "u", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("う")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain(nestedPrompt)])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(nestedPrompt), .plain("え")]))])
        ctx.step(enterAction, [.markedText(MarkedText([.plain(prompt), .plain("え")]))])
        ctx.step(enterAction, [.fixedText("え")])
        XCTAssertEqual(Global.dictionary.refer("い"), [Word("え")])
        XCTAssertEqual(Global.dictionary.refer("う"), [Word("え")])
    }

    @MainActor func testHandleRegisteringRecursiveWithCandidates() {
        Global.dictionary.setEntries(["あ": [Word("亜")]])

        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        let nestedPrompt = "[[登録：あ]]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "a", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("あ")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.markedText(MarkedText([.plain(prompt), .markerSelect, .emphasized("亜")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain(nestedPrompt)])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(nestedPrompt), .plain("う")]))])
        ctx.step(enterAction, [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(enterAction, [.fixedText("う")])
        XCTAssertEqual(Global.dictionary.refer("あ"), [Word("う"), Word("亜")])
        XCTAssertEqual(Global.dictionary.refer("い"), [Word("う")])
    }
    
    @MainActor func testHandleRegisteringRecursiveCancel() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        let nestedPrompt = "[[登録：え*お]]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(printableKeyEventAction(character: "e", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .plain("う"), .markerCompose, .plain("え")]))])
        ctx.step(printableKeyEventAction(character: "o", withShift: true),
                 [.modeChanged(.hiragana), .markedPlain(nestedPrompt)])
        ctx.step(printableKeyEventAction(character: "b"),
                 [.markedText(MarkedText([.plain(nestedPrompt), .plain("b")]))])
        ctx.step(printableKeyEventAction(character: "a"),
                 [.markedText(MarkedText([.plain(nestedPrompt), .plain("ば")]))])
        ctx.step(cancelAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("う"), .markerCompose, .plain("えお")]))])
        ctx.step(cancelAction, [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        ctx.step(cancelAction, [.composing("い")])
    }

    @MainActor func testHandleRegisteringRecursiveDelete() {
        Global.dictionary.setEntries(["あ": [Word("亜")]])
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        let unregisterPrompt = "あ /亜/ を削除します(yes/no)"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "a", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("あ")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.markedText(MarkedText([.plain(prompt), .markerSelect, .emphasized("亜")]))])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain(unregisterPrompt)])
        ctx.step(printableKeyEventAction(character: "y"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("y")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("ye")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("yes")]))])
        ctx.step(enterAction, [.modeChanged(.hiragana), .markedPlain(prompt)])
    }

    @MainActor func testHandleRegisteringUnregisteredKeyEventWithModifiers() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：い]")])
        // キーバインドとして登録されてないC-kはhandleは単語登録中はtrueを返す (未確定文字列がないときはfalseを返す)
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: "k", characterIgnoringModifiers: "k", modifierFlags: .control)))
        // Cmd-cも処理せずtrueを返す
        ctx.step(Action(keyBind: nil, event: generateNSEvent(character: "c", characterIgnoringModifiers: "c", modifierFlags: .command)))
    }

    @MainActor func testHandleCancelUnregisterWhileRegistering() {
        Global.dictionary.setEntries(["あ": [Word("亜")]])
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        // 読み「い」の単語登録中に「あ→亜」で変換する
        ctx.step(printableKeyEventAction(character: "a", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("あ")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.markedText(MarkedText([.plain(prompt), .markerSelect, .emphasized("亜")]))])
        // 単語登録中に変換した単語「亜」を登録削除開始
        ctx.step(printableKeyEventAction(character: "x", withShift: true),
                 [.markedPlain("あ /亜/ を削除します(yes/no)")])
        // 単語登録中に変換した単語の登録削除をキャンセルしたら、単語登録画面の単語変換中に戻る
        ctx.step(cancelAction,
                 [.markedText(MarkedText([.plain(prompt), .markerSelect, .emphasized("亜")]))])
    }

    @MainActor func testHandleRegisterN() {
        Global.dictionary.setEntries(["もん": [Word("門")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: ";"), [.composing()])
        ctx.step(printableKeyEventAction(character: "m"), [.composing("m")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("も")])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("もn")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("門")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：もん]")])
        ctx.step(cancelAction, [.composing("もん")])
    }

    @MainActor func testHandleRegisteringUpDown() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：い]")])
        // 上下キーは受理するけどなにも起きない
        ctx.step(upKeyAction)
        ctx.step(downKeyAction)
        Pasteboard.stringForTest = nil
    }

    @MainActor func testHandleRegisteringLeadingSpace() {
        Global.ignoreLeadingSpacesWhenRegistering = false
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        // 単語登録に入る
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        // スペースが追加される
        ctx.step(printableKeyEventAction(character: " "),
                 [.markedText(MarkedText([.plain(prompt), .plain(" ")]))])
    }

    @MainActor func testHandleRegisteringIgnoreLeadingSpaces() {
        Global.ignoreLeadingSpacesWhenRegistering = true
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        // 単語登録に入る
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        // スペースが無視される
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
    }

    @MainActor func testHandleRegisteringDoesNotIgnoreSpaceActionAssignedToNonSpaceKey() {
        Global.ignoreLeadingSpacesWhenRegistering = true
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        // .spaceとして割り当てられている他の文字は無視しない
        ctx.step(Action(keyBind: .space,
                        event: generateNSEvent(character: "u", characterIgnoringModifiers: "u")),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
    }

    @MainActor func testHandleRegisteringBackToSelecting() {
        // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻る（設定されているときの前候補キーの挙動）
        Global.backToSelectingFromRegistering = true
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：と]")])
        // 前候補キーで単語登録から候補選択に戻る
        ctx.step(Action(keyBind: .backwardCandidate,
                        event: generateNSEvent(character: "x", characterIgnoringModifiers: "x")),
                 [.selecting("都")])
        XCTAssertNil(ctx.stateMachine.state.specialState)
        ctx.step(printableKeyEventAction(character: "x"), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
    }

    @MainActor func testHandleRegisteringBackToSelectingDisabled() {
        // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻る（設定されていないときの前候補キーの挙動）
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        let prompt = "[登録：と]"
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        // 設定が無効なので前候補キーはそのまま文字として入力される
        ctx.step(Action(keyBind: .backwardCandidate,
                        event: generateNSEvent(character: "x", characterIgnoringModifiers: "x")),
                 [.markedText(MarkedText([.plain(prompt), .plain("x")]))])
    }

    @MainActor func testHandleRegisteringBackToSelectingByBackspace() {
        // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻る（設定されているときのバックスペースキーの挙動）
        Global.backToSelectingFromRegistering = true
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：と]")])
        // バックスペースキーで単語登録から候補選択に戻る
        ctx.step(backspaceAction, [.selecting("都")])
        XCTAssertNil(ctx.stateMachine.state.specialState)
        ctx.step(printableKeyEventAction(character: "x"), [.selecting("戸")])
    }

    @MainActor func testHandleRegisteringBackToSelectingByBackspaceDisabled() {
        // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻る（設定されていないときのバックスペースキーの挙動）
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        let prompt = "[登録：と]"
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        // 設定が無効なので単語登録のまま変化しない
        ctx.step(backspaceAction, [.markedPlain(prompt)])
        XCTAssertNotNil(ctx.stateMachine.state.specialState)
    }

    @MainActor func testHandleRegisteringCtrlY() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：い]"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        Pasteboard.stringForTest = "クリップボード"
        ctx.step(registerPasteAction,
                 [.markedText(MarkedText([.plain(prompt), .plain("クリップボード")]))])
        Pasteboard.stringForTest = nil
    }

    @MainActor func testHandleRegisteringOkuri() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ*け]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("あ*k")])
        ctx.step(printableKeyEventAction(character: "e"), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "i"),
                 [.markedText(MarkedText([.plain(prompt), .plain("い")]))])
        // 辞書登録後は単語登録時に使用した送り仮名つきで確定する
        ctx.step(enterAction, [.fixedText("いけ")])
        XCTAssertEqual(Global.dictionary.refer("あk"), [Word("い", okuri: "け")], "単語登録時に使用した送り仮名が辞書にセットされる")
    }

    @MainActor func testHandleRegisteringCtrlJ() {
        let ctx = StateMachineTestContext()
        let prompt = "[登録：あ]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "i", withShift: true),
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("い")]))])
        ctx.step(hiraganaAction, [.markedText(MarkedText([.plain(prompt), .plain("い")]))])
        Pasteboard.stringForTest = nil
    }

    @MainActor func testHandleRegisteringTab() {
        Global.yomiCompletionByTabInRegistering = true
        let ctx = StateMachineTestContext()
        let prompt = "[登録：あい]"
        let okuriPrompt = "[登録：あい*く]"
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain(prompt)])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.markedText(MarkedText([.plain(prompt), .plain("う")]))])
        // 単語登録モードで文字が入力されているので補完されない
        ctx.step(tabAction)
        ctx.step(backspaceAction, [.markedPlain(prompt)])
        // 単語登録で空文字列のときにTabキーを押すと単語登録までの読みが補完される
        ctx.step(tabAction,
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("あい")]))])
        // 補完済みなら何も起きない
        ctx.step(tabAction)
        ctx.step(backspaceAction,
                 [.markedText(MarkedText([.plain(prompt), .markerCompose, .plain("あ")]))])
        ctx.step(cancelAction, [.markedPlain(prompt)])
        ctx.step(cancelAction, [.composing("あい")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("あい*k")])
        ctx.step(printableKeyEventAction(character: "u"),
                 [.modeChanged(.hiragana), .markedPlain(okuriPrompt)])
        ctx.step(tabAction,
                 [.markedText(MarkedText([.plain(okuriPrompt), .markerCompose, .plain("あい*く")]))])
    }

    @MainActor func testHandleSelectingEnter() {
        Global.dictionary.setEntries(["と": [Word("戸")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(enterAction, [.fixedText("戸")])
    }

    @MainActor func testHandleSelectingToggleDirect() {
        Global.dictionary.setEntries(["と": [Word("戸")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        // 選択中の変換候補で確定する
        ctx.step(toggleDirectAction, [.fixedText("戸"), .modeChanged(.direct)])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
    }

    @MainActor func testHandleSelectingEnterOkuriari() {
        Global.dictionary.setEntries(["とr": [Word("取")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: "r", withShift: true), [.composing("と*r")])
        ctx.step(printableKeyEventAction(character: "o"), [.selecting("取ろ")])
        ctx.step(enterAction, [.fixedText("取ろ")])
    }

    @MainActor func testHandleSelectingOkuriBlock() {
        Global.dictionary.setEntries(["おおk": [Word("多"), Word("大", okuri: "き")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("おお")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("おお*k")])
        // 送りありブロックが優先されて辞書順では後ろの "大" から選択される
        ctx.step(printableKeyEventAction(character: "i"), [.selecting("大き")])
        ctx.step(enterAction, [.fixedText("大き")])
    }

    @MainActor func testHandleSelectingEnterRemain() {
        Global.dictionary.setEntries(["あい": [Word("愛")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("あいう")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あい", after: "う")])
        ctx.step(printableKeyEventAction(character: " "), [.selectingWithCursor("愛", after: "う")])
        ctx.step(enterAction, [.fixedText("愛"), .composing("う")])
    }

    @MainActor func testHandleSelectingEnterNewLine() {
        Global.dictionary.setEntries(["と": [Word("戸")]])
        Global.enterNewLine = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(enterAction, [.fixedText("戸")], returns: false)
    }

    @MainActor func testHandleSelectingCtrlJ() {
        Global.dictionary.setEntries(["と": [Word("戸")]])
        Global.enterNewLine = true

        let ctx = StateMachineTestContext(inputMode: .katakana)
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("ト")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(hiraganaAction, [.fixedText("戸")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("ア")])
    }

    @MainActor func testHandleSelectingPrintableRemain() {
        Global.dictionary.setEntries(["あい": [Word("愛")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("あいう")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あい", after: "う")])
        ctx.step(printableKeyEventAction(character: " "), [.selectingWithCursor("愛", after: "う")])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.fixedText("愛"), .composing("う"), .composing("うえ")])
    }

    @MainActor func testHandleSelectingPrintableRemainEnterNewLine() {
        Global.dictionary.setEntries(["あい": [Word("愛")]])
        Global.enterNewLine = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("あいう")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あい", after: "う")])
        ctx.step(printableKeyEventAction(character: " "), [.selectingWithCursor("愛", after: "う")])
        // カーソルの右に未確定文字列が残っていても確定される
        ctx.step(enterAction, [.fixedText("愛"), .composing("う"), .fixedText("う")], returns: false)
    }

    @MainActor func testHandleSelectingBackspaceCancel() throws {
        Global.selectingBackspace = .cancel
        let dict = ReadonlyMemoryDict(entries: ["あu": [Word("会"), Word("合")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.selecting("会う")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("合う")])
        ctx.step(backspaceAction, [.selecting("会う")])
    }

    @MainActor func testHandleSelectingBackspaceDropLastInlineOnly() throws {
        Global.selectingBackspace = .dropLastInlineOnly
        let dict = ReadonlyMemoryDict(entries: ["あu": [Word("会"), Word("合")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.selecting("会う")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("合う")])
        ctx.step(backspaceAction, [.fixedText("合")])
        // バックスペースで確定した場合も送り仮名ありでユーザー辞書に登録される (ddskkと同様)
        XCTAssertEqual(Global.dictionary.userDict?.refer("あu", option: nil), [Word("合", okuri: "う")])
    }

    @MainActor func testHandleSelectingBackspaceDropLastAlways() throws {
        // この行以外 testHandleSelectingBackspaceDropLastInlineOnly と全く同じ
        Global.selectingBackspace = .dropLastAlways
        let dict = ReadonlyMemoryDict(entries: ["あu": [Word("会"), Word("合")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.selecting("会う")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("合う")])
        ctx.step(backspaceAction, [.fixedText("合")])
        // バックスペースで確定した場合も送り仮名ありでユーザー辞書に登録される (ddskkと同様)
        XCTAssertEqual(Global.dictionary.userDict?.refer("あu", option: nil), [Word("合", okuri: "う")])
    }

    @MainActor func testHandleSelectingBackspaceBackwardCandidate() throws {
        Global.selectingBackspace = .backwardCandidate
        let dict = ReadonlyMemoryDict(entries: ["あu": [Word("会"), Word("合")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.markedText(MarkedText([.markerCompose, .plain("あ")]))])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.markedText(MarkedText([.markerSelect, .emphasized("会う")]))])
        ctx.step(printableKeyEventAction(character: " "), [.markedText(MarkedText([.markerSelect, .emphasized("合う")]))])
        ctx.step(backspaceAction, [.markedText(MarkedText([.markerSelect, .emphasized("会う")]))])
    }

    @MainActor func testHandleSelectingTab() {
        Global.dictionary.setEntries(["お": [Word("尾")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("尾")])
        // 変換候補選択中のTabはなにもしない
        ctx.step(tabAction)
    }

    // 動的補完の候補は上下キーでも選び始められる
    @MainActor func testSelectCompletionByArrowKeys() throws {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .candidates([
            Candidate("合図", original: .init(midashi: "あいず", word: "合図")),
            Candidate("亜鉛", original: .init(midashi: "あえん", word: "亜鉛")),
        ])
        // 下は先頭から
        ctx.step(Action(keyBind: .down, event: generateNSEvent(character: "n", characterIgnoringModifiers: "n", modifierFlags: .control)),
                 [.selecting("合図")])
        ctx.step(Action(keyBind: .down, event: generateNSEvent(character: "n", characterIgnoringModifiers: "n", modifierFlags: .control)),
                 [.selecting("亜鉛")])
        ctx.step(enterAction, [.fixedText("亜鉛")])

        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .candidates([
            Candidate("合図", original: .init(midashi: "あいず", word: "合図")),
            Candidate("亜鉛", original: .init(midashi: "あえん", word: "亜鉛")),
        ])
        // 上は末尾から
        ctx.step(Action(keyBind: .up, event: generateNSEvent(character: "p", characterIgnoringModifiers: "p", modifierFlags: .control)),
                 [.selecting("亜鉛")])
    }

    // 補完候補で変換結果を表示しているときのタブ操作。selectingBackspaceがcancelのとき。
    @MainActor func testHandleSelectingBackspaceCancelCompletion() throws {
        Global.selectingBackspace = .cancel
        let dict = ReadonlyMemoryDict(entries: ["あいず": [Word("合図")], "あえん": [Word("亜鉛")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .candidates([
            Candidate("合図", original: .init(midashi: "あいず", word: "合図")),
            Candidate("亜鉛", original: .init(midashi: "あえん", word: "亜鉛")),
        ])
        ctx.step(tabAction, [.selecting("合図")])
        // 先頭なので何も起きない
        ctx.step(backspaceAction)
        ctx.step(tabAction, [.selecting("亜鉛")])
        // 1つ前に戻る
        ctx.step(backspaceAction, [.selecting("合図")])
    }

    // 補完候補で変換結果を表示しているときのタブ操作。selectingBackspaceがdropLastInlineOnlyのとき。
    @MainActor func testHandleSelectingBackspaceDropLastInlineOnlyCompletion() throws {
        Global.selectingBackspace = .dropLastInlineOnly
        let dict = ReadonlyMemoryDict(entries: ["あいず": [Word("合図")], "あえん": [Word("亜鉛")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         privateMode: CurrentValueSubject<Bool, Never>(false),
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])
        Global.dictionary.setEntries([:])
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.stateMachine.completion = .candidates([
            Candidate("合図", original: .init(midashi: "あいず", word: "合図")),
            Candidate("亜鉛", original: .init(midashi: "あえん", word: "亜鉛")),
        ])
        ctx.step(tabAction, [.selecting("合図")])
        // 補完候補の変換候補表示時は変換候補とほとんど同じ処理なのでインライン変換時のみテストしてます
        ctx.step(backspaceAction, [.fixedText("合")])
    }

    @MainActor func testHandleSelectingStickyShift() {
        Global.dictionary.setEntries(["と": [Word("戸")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: ";"), [.fixedText("戸"), .composing()])
    }

    @MainActor func testHandleSelectingCancel() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])

        ctx.step(cancelAction, [.composing("と")])
    }

    @MainActor func testHandleSelectingSpaceBackspace() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "1") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "2") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "3") }])
        // 変換候補パネルが表示開始
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "4")
                     XCTAssertEqual($0?.page?.current, 0, "0オリジン")
                     XCTAssertEqual($0?.page?.total, 4, "35個の変換候補があり、最初3つはインライン表示して残りを4ページで表示する")
                 }])
        // 9個先のDを表示
        ctx.step(printableKeyEventAction(character: " "), [.selecting("D")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "D")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
        // 9個先のMを表示
        ctx.step(printableKeyEventAction(character: " "), [.selecting("M")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "M")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        ctx.step(downKeyAction, [.selecting("N")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "N")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        // Mの9個先のVを表示
        ctx.step(printableKeyEventAction(character: " "), [.selecting("V")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "V")
                     XCTAssertEqual($0?.page?.current, 3)
                 }])
        ctx.step(downKeyAction, [.selecting("W")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "W")
                     XCTAssertEqual($0?.page?.current, 3)
                 }])
        // 前ページ移動。Vの9個前のMを表示
        ctx.step(leftKeyAction, [.selecting("M")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "M")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        Global.selectingBackspace = .dropLastInlineOnly
        // selectingBackspaceがdropLastAlwaysじゃないときは前ページ遷移として機能する
        ctx.step(backspaceAction, [.selecting("D")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "D")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
    }

    // スペースで次の変換候補に進む設定。インラインで表示する変換候補の数が0のとき
    @MainActor func testHandleSelectingSpaceNextCandidate() {
        Global.selectingSpace = .nextCandidate
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.stateMachine.inlineCandidateCount = 0
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        // 最初から変換候補パネルで表示する
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "1")
                     XCTAssertEqual($0?.page?.current, 0)
                     XCTAssertEqual($0?.page?.total, 4, "35個の変換候補を9個ずつ4ページで表示する")
                 }])
        // 次ページではなく次の変換候補に進む
        for word in "23456789" {
            ctx.step(printableKeyEventAction(character: " "), [.selecting(String(word))],
                     candidate: [{
                         XCTAssertEqual($0?.selected.word, String(word))
                         XCTAssertEqual($0?.page?.current, 0)
                     }])
        }
        // ページの末尾からは次ページの先頭に進む
        ctx.step(printableKeyEventAction(character: " "), [.selecting("A")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "A")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
        // Shift-Spaceも同じ
        ctx.step(printableKeyEventAction(character: " ", withShift: true), [.selecting("B")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "B")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
        // バックスペースも前ページではなく前の変換候補に戻る
        ctx.step(backspaceAction, [.selecting("A")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "A")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
        ctx.step(backspaceAction, [.selecting("9")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "9")
                     XCTAssertEqual($0?.page?.current, 0)
                 }])
        Global.selectingBackspace = .dropLastInlineOnly
        ctx.step(backspaceAction, [.selecting("8")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "8")
                     XCTAssertEqual($0?.page?.current, 0)
                 }])
    }

    // スペースで次の変換候補に進む設定でも、インライン表示はこれまでどおり
    @MainActor func testHandleSelectingSpaceNextCandidateWithInline() {
        Global.selectingSpace = .nextCandidate
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")],
                 candidate: [{ XCTAssertNil($0?.page) }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")],
                 candidate: [{ XCTAssertNil($0?.page) }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")],
                 candidate: [{ XCTAssertNil($0?.page) }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "4")
                     XCTAssertEqual($0?.page?.current, 0)
                 }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("5")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "5")
                     XCTAssertEqual($0?.page?.current, 0)
                 }])
        // パネルの先頭からバックスペースで戻るとインライン表示に戻る
        ctx.step(backspaceAction, [.selecting("4")],
                 candidate: [{ XCTAssertEqual($0?.page?.current, 0) }])
        ctx.step(backspaceAction, [.selecting("3")],
                 candidate: [{ XCTAssertNil($0?.page) }])
    }

    @MainActor func testHandleSelectingDisplayCandidateCount() {
        Global.dictionary.setEntries(["あ": "123456789".map { Word(String($0)) }])
        Global.displayCandidateCount = 3

        let ctx = StateMachineTestContext(verifying: [.candidate])
        ctx.step(printableKeyEventAction(character: "a", withShift: true))
        // インライン表示中 (page == nil)
        ctx.step(printableKeyEventAction(character: " "), candidate: [{ XCTAssertNil($0?.page) }])
        ctx.step(printableKeyEventAction(character: " "), candidate: [{ XCTAssertNil($0?.page) }])
        ctx.step(printableKeyEventAction(character: " "), candidate: [{ XCTAssertNil($0?.page) }])
        // パネル表示 page 0: "4","5","6"
        ctx.step(printableKeyEventAction(character: " "), candidate: [{
            XCTAssertEqual($0?.selected.word, "4")
            XCTAssertEqual($0?.page?.words.map(\.word), ["4", "5", "6"])
            XCTAssertEqual($0?.page?.current, 0)
            XCTAssertEqual($0?.page?.total, 2)
        }])
        // スペースで次ページ: page 1: "7","8","9"
        ctx.step(printableKeyEventAction(character: " "), candidate: [{
            XCTAssertEqual($0?.selected.word, "7")
            XCTAssertEqual($0?.page?.words.map(\.word), ["7", "8", "9"])
            XCTAssertEqual($0?.page?.current, 1)
            XCTAssertEqual($0?.page?.total, 2)
        }])
    }

    @MainActor func testHandleSelectingLeftRight() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "1") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "2") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "3") }])
        // 変換候補パネルが表示開始
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "4")
                     XCTAssertEqual($0?.page?.current, 0, "0オリジン")
                     XCTAssertEqual($0?.page?.total, 4, "35個の変換候補があり、最初3つはインライン表示して残りを4ページで表示する")
                 }])
        // 9個先のDを表示
        ctx.step(rightKeyAction, [.selecting("D")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "D")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
        // 9個先のMを表示
        ctx.step(rightKeyAction, [.selecting("M")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "M")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        ctx.step(downKeyAction, [.selecting("N")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "N")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        // Mの9個先のVを表示
        ctx.step(rightKeyAction, [.selecting("V")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "V")
                     XCTAssertEqual($0?.page?.current, 3)
                 }])
        ctx.step(downKeyAction, [.selecting("W")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "W")
                     XCTAssertEqual($0?.page?.current, 3)
                 }])
        // 最後の候補まで到達しているので単語登録に遷移する
        ctx.step(rightKeyAction, [.modeChanged(.hiragana), .markedPlain("[登録：あ]")],
                 candidate: [{ XCTAssertNil($0) }])
    }

    // testHandleSelectingLeftRight の上下と左右を入れ換えたもの
    @MainActor func testHandleSelectingHorizontalUpDown() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])
        Global.candidateListDirection.send(.horizontal)

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "1") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "2") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "3") }])
        // 変換候補パネルが表示開始
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "4")
                     XCTAssertEqual($0?.page?.current, 0, "0オリジン")
                     XCTAssertEqual($0?.page?.total, 4, "35個の変換候補があり、最初3つはインライン表示して残りを4ページで表示する")
                 }])
        // 横型candidatesでは下キーが次ページ。9個先のDを表示
        ctx.step(downKeyAction, [.selecting("D")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "D")
                     XCTAssertEqual($0?.page?.current, 1)
                 }])
        // 9個先のMを表示
        ctx.step(downKeyAction, [.selecting("M")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "M")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        ctx.step(rightKeyAction, [.selecting("N")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "N")
                     XCTAssertEqual($0?.page?.current, 2)
                 }])
        // Mの9個先のVを表示
        ctx.step(downKeyAction, [.selecting("V")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "V")
                     XCTAssertEqual($0?.page?.current, 3)
                 }])
        ctx.step(rightKeyAction, [.selecting("W")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.word, "W")
                     XCTAssertEqual($0?.page?.current, 3)
                 }])
        // 最後の候補まで到達しているので単語登録に遷移する
        ctx.step(downKeyAction, [.modeChanged(.hiragana), .markedPlain("[登録：あ]")],
                 candidate: [{ XCTAssertNil($0) }])
    }

    @MainActor func testHandleSelectingCtrlACtrlE() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都"), Word("徒"), Word("途"), Word("斗")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("徒")])
        // 変換候補パネルが表示開始
        ctx.step(printableKeyEventAction(character: " "), [.selecting("途")])
        // Ctrl-eでは候補選択の現在のページの末尾候補が選択される
        ctx.step(endOfLineAction, [.selecting("斗")])
        // Ctrl-aでは候補選択の現在のページの先頭候補が選択される
        ctx.step(startOfLineAction, [.selecting("途")])
        ctx.step(endOfLineAction, [.selecting("斗")])
        ctx.step(startOfLineAction, [.selecting("途")])
    }

    @MainActor func testHandleSelectingPrev() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都"), Word("徒"), Word("途"), Word("斗")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(upKeyAction, [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(printableKeyEventAction(character: "x"), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
    }

    @MainActor func testHandleSelectingCtrlY() {
        Global.dictionary.setEntries(["と": [Word("戸")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        // 単語登録中でないときのCtrl-Yはtrueを返してなにもしない
        ctx.step(registerPasteAction)
    }

    @MainActor func testHandleSelectingReconvert() {
        Global.dictionary.setEntries(["と": [Word("戸")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        // trueを返してなにもしない
        ctx.step(reconvertAction)
    }

    @MainActor func testHandleSelectingNum() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "1") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "2") }])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "3") }])
        // 変換候補パネルが表示開始
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "4") }])
        ctx.step(downKeyAction, [.selecting("5")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "5") }])
        ctx.step(downKeyAction, [.selecting("6")],
                 candidate: [{ XCTAssertEqual($0?.selected.word, "6") }])
        // 数字キーでパネル上の候補を選んで確定する
        ctx.step(printableKeyEventAction(character: "2"), [.fixedText("5")],
                 candidate: [{ XCTAssertNil($0) }])
    }

    @MainActor func testHandleSelectingByAlphabet() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])
        Global.selectCandidateKeys = "asdfghjkl".map { $0 }

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")])
        // 変換候補パネルが表示開始
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")])
        // 5番目で決定
        ctx.step(printableKeyEventAction(character: "g"), [.fixedText("8")])
    }

    @MainActor func testHandleSelectingByShiftedKey() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])
        let ctx = StateMachineTestContext()

        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")])
        // Shift-1 は charactersIgnoringModifiers が "1" でも選択キーとして扱わず、選択中の候補で確定して "!" を入力する
        ctx.step(printableKeyEventAction(character: "!", characterIgnoringModifier: "1", withShift: true),
                 [.fixedText("4"), .fixedText("!")])
    }

    @MainActor func testHandleSelectingByShiftedAlphabet() {
        Global.dictionary.setEntries(["あ": "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { Word(String($0)) }])
        Global.selectCandidateKeys = "asdfghjkl".map { $0 }
        let ctx = StateMachineTestContext()

        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("1")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("2")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("3")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("4")])
        // Shift-A は選択キーとして扱わず、選択中の候補で確定して次の変換を始める
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.fixedText("4"), .composing("あ")])
    }

    @MainActor func testHandleSelectingUnregister() {
        Global.dictionary.setEntries(["え": [Word("絵")]])

        let ctx = StateMachineTestContext()
        let unregisterPrompt = "え /絵/ を削除します(yes/no)"
        ctx.step(printableKeyEventAction(character: "E", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("絵")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain(unregisterPrompt)])
        // 上キーやC-pは無視
        ctx.step(upKeyAction)
        // 下キーやC-nは無視
        ctx.step(downKeyAction)
        // Ctrl-Jも無視
        ctx.step(hiraganaAction)
        ctx.step(printableKeyEventAction(character: "y"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("y")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("ye")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("yes")]))])
        ctx.step(enterAction, [.modeChanged(.hiragana), .emptyMarked])
        XCTAssertEqual(Global.dictionary.refer("え"), [])
    }

    @MainActor func testHandleSelectingUnregisterCompletion() {
        Global.dictionary.setEntries(["いろん": [Word("異論")]])

        let ctx = StateMachineTestContext()
        let unregisterPrompt = "いろん /異論/ を削除します(yes/no)"
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.completion = .candidates([
            Candidate("異論", original: Candidate.Original(midashi: "いろん", word: "異論")),
        ])
        ctx.step(tabAction, [.selecting("異論")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain(unregisterPrompt)])
        ctx.step(printableKeyEventAction(character: "y"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("y")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("ye")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("yes")]))])
        // 入力した読み "い" ではなく辞書上の見出し "いろん" から削除する
        ctx.step(enterAction, [.modeChanged(.hiragana), .emptyMarked])
        XCTAssertEqual(Global.dictionary.refer("いろん"), [])
    }

    @MainActor func testHandleSelectingUnregisterNumber() {
        Global.dictionary.setEntries(["だい#": [Word("第#1")]])

        let ctx = StateMachineTestContext()
        let unregisterPrompt = "だい# /第#1/ を削除します(yes/no)"
        ctx.step(printableKeyEventAction(character: "d", withShift: true), [.composing("d")])
        ctx.step(printableKeyEventAction(character: "a"), [.composing("だ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("だい")])
        ctx.step(printableKeyEventAction(character: "5"), [.composing("だい5")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("第５")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain(unregisterPrompt)])
        ctx.step(printableKeyEventAction(character: "y"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("y")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("ye")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("yes")]))])
        // 辞書上の表記 "だい#" "第#1" で削除する
        ctx.step(enterAction, [.modeChanged(.hiragana), .emptyMarked])
        XCTAssertEqual(Global.dictionary.refer("だい#"), [])
    }

    @MainActor func testHandleSelectingUnregisterCancel() {
        Global.dictionary.setEntries(["え": [Word("絵")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("絵")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain("え /絵/ を削除します(yes/no)")])
        ctx.step(enterAction, [.selecting("絵")])
        XCTAssertEqual(Global.dictionary.refer("え"), [Word("絵")])
    }

    @MainActor func testHandleSelectingUnregisterOkuri() {
        Global.dictionary.setEntries([
            "おおk": [Word("多", okuri: "く"), Word("大", okuri: "き")],
            "おおi": [Word("多", okuri: "い")],
        ])

        let ctx = StateMachineTestContext()
        let unregisterPrompt = "おおk /大/ を削除します(yes/no)"
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("おお")])
        ctx.step(printableKeyEventAction(character: "k", withShift: true), [.composing("おお*k")])
        ctx.step(printableKeyEventAction(character: "i"), [.selecting("大き")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true), [.markedPlain(unregisterPrompt)])
        ctx.step(printableKeyEventAction(character: "y"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("y")]))])
        ctx.step(printableKeyEventAction(character: "e"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("ye")]))])
        ctx.step(printableKeyEventAction(character: "s"),
                 [.markedText(MarkedText([.plain(unregisterPrompt), .plain("yes")]))])
        ctx.step(enterAction, [.modeChanged(.hiragana), .emptyMarked])
        XCTAssertEqual(Global.dictionary.refer("おおk", option: .okuri("き")), [])
        // 送り仮名オプションがないため "おおk" で "多" がヒットする
        XCTAssertEqual(Global.dictionary.refer("おおk"), [Word("多", okuri: "く")])
    }

    @MainActor func testHandleSelectingUnregisterToggleDirect() {
        Global.dictionary.setEntries(["と": [Word("戸")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true),
                 [.markedPlain("と /戸/ を削除します(yes/no)")])
        // 登録解除確認への遷移時にinputModeは.directに固定される (yes/noを入力するため)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
        ctx.step(toggleDirectAction)
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct, "登録解除確認中はモードを変更しない")
    }

    @MainActor func testHandleSelectingRememberCursor() {
        Global.dictionary.setEntries(["え": [Word("絵")], "えr": [Word("得")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.composing("う")])
        ctx.step(leftKeyAction, [.composingWithCursor(after: "う")])
        ctx.step(printableKeyEventAction(character: "e", withShift: true),
                 [.composingWithCursor(before: "え", after: "う")])
        ctx.step(printableKeyEventAction(character: " "), [.selectingWithCursor("絵", after: "う")])
        ctx.step(cancelAction, [.composingWithCursor(before: "え", after: "う")])
        ctx.step(printableKeyEventAction(character: "r", withShift: true),
                 [.composingWithCursor(before: "え*r", after: "う")])
        ctx.step(printableKeyEventAction(character: "u"), [.selectingWithCursor("得る", after: "う")])
        ctx.step(cancelAction, [.composingWithCursor(before: "える", after: "う")])
        // 変換をキャンセルした後もカーソルは左に移動できる
        ctx.step(leftKeyAction, [.composingWithCursor(before: "え", after: "るう")])
    }

    @MainActor func testHandleSelectingMergeAnnotations() {
        let annotation0 = Annotation(dictId: Annotation.userDictId, text: "user")
        Global.dictionary.setEntries(["う": [Word("雨", annotation: annotation0)]])
        let annotation1 = Annotation(dictId: "dict1", text: "dict1")
        let annotation2 = Annotation(dictId: "dict2", text: "dict2")
        let annotation3 = Annotation(dictId: "dict3", text: "dict2")
        let dict1 = ReadonlyMemoryDict(entries: ["う": [Word("雨", annotation: annotation1)]])
        let dict2 = ReadonlyMemoryDict(entries: ["う": [Word("雨", annotation: annotation2)]])
        let dict3 = ReadonlyMemoryDict(entries: ["う": [Word("雨", annotation: annotation3)]])
        Global.dictionary.dicts = [dict1, dict2, dict3]

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.composing("う")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("雨")],
                 candidate: [{
                     XCTAssertEqual($0?.selected.annotations, [annotation0, annotation1, annotation2],
                                    "テキストが同じ注釈は含まれない")
                 }])
    }

    @MainActor func testHandleSelectingToggleHiragana() {
        Global.dictionary.setEntries(["う": [Word("雨")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "u", withShift: true), [.composing("う")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("雨")])
        // selecting時にはqキーはtoggleKanaとして扱い、Normalモード時にtoggleKanaしたとして扱わせたい
        ctx.step(toggleKanaAction, [.fixedText("雨"), .modeChanged(.katakana)])
    }

    @MainActor func testPrivateMode() throws {
        let privateMode = CurrentValueSubject<Bool, Never>(false)
        // プライベートモードが有効ならユーザー辞書を参照はするが保存はしない
        let dict = ReadonlyMemoryDict(entries: ["と": [Word("都")]])
        Global.dictionary = try UserDict(dicts: [dict],
                                         userDictEntries: [:],
                                         privateMode: privateMode,
                                         ignoreUserDictInPrivateMode: CurrentValueSubject<Bool, Never>(false),
                                         dateYomis: [],
                                         dateConversions: [])

        let ctx = StateMachineTestContext()
        privateMode.send(true)
        XCTAssertNil(Global.dictionary.entries())
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("都")])
        ctx.step(enterAction, [.fixedText("都")])
        XCTAssertNil(Global.dictionary.entries())
    }

    @MainActor func testCommitCompositionComposing() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "k"), [.markedPlain("k")])
        ctx.stateMachine.commitComposition()
        ctx.expect([.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        ctx.step(printableKeyEventAction(character: "n"), [.markedPlain("n")])
        ctx.stateMachine.commitComposition()
        // nが未確定になってても空文字列になる
        ctx.expect([.emptyMarked])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        ctx.step(printableKeyEventAction(character: "i", withShift: true), [.composing("い")])
        ctx.stateMachine.commitComposition()
        ctx.expect([.fixedText("い")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
    }

    @MainActor func testCommitCompositionSelecting() {
        Global.dictionary.setEntries(["え": [Word("絵")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "e", withShift: true), [.composing("え")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("絵")])
        ctx.stateMachine.commitComposition()
        ctx.expect([.fixedText("絵")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
    }

    @MainActor func testCommitCompositionRegister() {
        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：お]")])
        XCTAssertNotNil(ctx.stateMachine.state.specialState)
        ctx.stateMachine.commitComposition()
        ctx.expect([.emptyMarked])
        XCTAssertNil(ctx.stateMachine.state.specialState)
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
    }

    @MainActor func testCommitCompositionRegisterYomi() {
        let ctx = StateMachineTestContext(verifying: [.inputMethod, .yomi])
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")], yomi: [.other("お")])
        ctx.step(printableKeyEventAction(character: " "),
                 [.modeChanged(.hiragana), .markedPlain("[登録：お]")], yomi: [.other("")])
        ctx.step(printableKeyEventAction(character: "a", withShift: true),
                 [.markedText(MarkedText([.plain("[登録：お]"), .markerCompose, .plain("あ")]))], yomi: [.other("あ")])
        ctx.stateMachine.commitComposition()
        // 補完候補パネルを閉じるために空の読みが流れる
        ctx.expect([.emptyMarked], yomi: [.other("")])
    }

    @MainActor func testCommitCompositionUnregister() {
        Global.dictionary.setEntries(["お": [Word("尾")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "o", withShift: true), [.composing("お")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("尾")])
        ctx.step(printableKeyEventAction(character: "x", withShift: true),
                 [.markedPlain("お /尾/ を削除します(yes/no)")])
        XCTAssertNotNil(ctx.stateMachine.state.specialState)
        ctx.stateMachine.commitComposition()
        ctx.expect([.emptyMarked])
        XCTAssertNil(ctx.stateMachine.state.specialState)
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
    }

    @MainActor func testAddWordToUserDict() {
        let stateMachine = StateMachine(initialState: IMEState(inputMode: .hiragana))
        stateMachine.addWordToUserDict(yomi: "あ", okuri: nil, candidate: Candidate("あああ"))
        XCTAssertEqual(Global.dictionary.refer("あ"), [Word("あああ", annotation: nil)])
        let annotation = Annotation(dictId: "test", text: "test辞書の注釈")
        stateMachine.addWordToUserDict(yomi: "い", okuri: nil, candidate: Candidate("いいい"), annotation: annotation)
        XCTAssertEqual(Global.dictionary.refer("い"), [Word("いいい", annotation: annotation)])
        stateMachine.addWordToUserDict(yomi: "だい1", okuri: nil, candidate: Candidate("第一", original: Candidate.Original(midashi: "だい#", word: "第#3")))
        XCTAssertEqual(Global.dictionary.refer("だい#"), [Word("第#3", annotation: nil)])
        stateMachine.addWordToUserDict(yomi: "いt", okuri: "った", candidate: Candidate("言"))
        XCTAssertEqual(Global.dictionary.refer("いt"), [Word("言", okuri: "った", annotation: nil)])
    }

    @MainActor func testAddWordToUserDictRecentRegisteredCandidate() {
        let stateMachine = StateMachine(initialState: IMEState(inputMode: .hiragana))
        let recentRegisteredCandidateCount = Global.dictionary.recentRegisteredCandidates.count

        stateMachine.addWordToUserDict(yomi: "あ", okuri: nil, candidate: Candidate("亜"))
        XCTAssertEqual(Global.dictionary.recentRegisteredCandidates.count, recentRegisteredCandidateCount)

        stateMachine.addWordToUserDict(yomi: "い", okuri: nil, candidate: Candidate("伊"), source: .registering)
        XCTAssertEqual(Global.dictionary.recentRegisteredCandidates.count, recentRegisteredCandidateCount + 1)
        XCTAssertEqual(Global.dictionary.recentRegisteredCandidates.first, RecentRegisteredCandidate(yomi: "い", word: Word("伊")))
    }

    @MainActor func testKakuteiUndo() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都"), Word("徒")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "戸")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼戸", "確定した文字列が未確定文字列に戻る")
        XCTAssertEqual(textInput.markedText, "▼戸")
        if case .selecting(let selecting) = ctx.stateMachine.state.inputMethod {
            XCTAssertEqual(selecting.yomi, "と")
            XCTAssertEqual(selecting.candidates[selecting.candidateIndex].word, "戸",
                           "確定した変換候補が選択された状態で戻る")
        } else {
            XCTFail("変換候補選択に戻ること")
        }
        ctx.step(printableKeyEventAction(character: " "))
        XCTAssertEqual(textInput.text, "▼都", "戻ったあとは通常の変換候補選択と同じようにスペースで次の変換候補に進む")
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "都")
        XCTAssertEqual(Global.dictionary.refer("と", option: nil), [Word("都"), Word("戸"), Word("徒")],
                       "選び直した変換候補が学習される")
    }

    @MainActor func testKakuteiUndoWithoutMarkedTextMarker() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])
        Global.showMarkedTextMarker = false
        defer { Global.showMarkedTextMarker = true }

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "戸")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "戸", "マーカーを表示しない設定では未確定文字列にもマーカーを付けない")
        XCTAssertEqual(textInput.markedText, "戸", "確定した文字列が未確定文字列に戻っている")
        if case .selecting = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("変換候補選択に戻ること")
        }
    }

    @MainActor func testKakuteiUndoBackToComposing() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼戸")
        ctx.step(printableKeyEventAction(character: "x"))
        XCTAssertEqual(textInput.text, "▽と", "前候補キーを続けると読みまで戻れる")
    }

    @MainActor func testKakuteiUndoCancelRestoresFixedText() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(printableKeyEventAction(character: "a"))
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼戸あ")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "▽とあ", "1回目のキャンセルで読みに戻る")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "戸あ", "選択テキストの再変換と同じく、2回目のキャンセルで元の確定文字列に戻る")
        XCTAssertEqual(textInput.markedText, "")
        XCTAssertEqual(textInput.caret, 1)
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("確定した状態に戻ること")
        }
    }

    @MainActor func testKakuteiUndoCancelRestoresFixedTextWithOkuri() {
        Global.dictionary.setEntries(["とr": [Word("取"), Word("撮")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: "r", withShift: true))
        ctx.step(printableKeyEventAction(character: "u"))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "取る")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼取る")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "▽とる", "送り仮名は読みに結合される")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "取る", "送り仮名も含めて元の確定文字列に戻る")
    }

    /// 変換候補パネルは選択中の変換候補を反映したときにもdidSelectCandidateを通知してくる。
    /// ChromiumのWebコンテンツはキー処理中に受けたsetMarkedTextのうち最後の1回しか反映しないので、
    /// ここで範囲なしの未確定文字列を送り直すと確定アンドゥの範囲指定が失われる
    @MainActor func testKakuteiUndoIgnoresSelectingSameCandidate() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(enterAction, [.fixedText("戸")])
        ctx.step(kakuteiUndoAction, [.undoFixedText(MarkedText([.markerSelect, .emphasized("戸")]), replacementRange: NSRange(location: 0, length: 1))])
        // 選択中の変換候補と同じなら未確定文字列を送り直さない
        ctx.stateMachine.didSelectCandidate(Candidate("戸"))
        ctx.expect([])
        // 別の変換候補が選ばれたときは反映する
        ctx.stateMachine.didSelectCandidate(Candidate("都"))
        ctx.expect([.selecting("都")])
        XCTAssertEqual(textInput.text, "▼都")
    }

    @MainActor func testKakuteiUndoAfterMoreInput() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        // 確定したあとに続きを入力する
        ctx.step(printableKeyEventAction(character: "a"))
        XCTAssertEqual(textInput.text, "戸あ")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼戸あ", "続きを打った後でも確定した文字列だけが未確定文字列に戻る")
        ctx.step(printableKeyEventAction(character: " "))
        XCTAssertEqual(textInput.text, "▼都あ")
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "都あ")
        XCTAssertEqual(textInput.caret, 1, "キャレットは確定し直した文字列の直後に来る")
    }

    /// ddskkと同じく、確定したあとに入力モードを変えていたら今のモードのまま変換候補選択に戻す
    @MainActor func testKakuteiUndoKeepsCurrentInputMode() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(enterAction, [.fixedText("戸")])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        // 今のモード (カタカナ) のままなので.modeChangedは送られない
        ctx.step(kakuteiUndoAction, [.undoFixedText(MarkedText([.markerSelect, .emphasized("戸")]), replacementRange: NSRange(location: 0, length: 1))])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .katakana)
        // キャンセルで戻った読みもカタカナで表示する
        ctx.step(cancelAction, [.composing("ト")])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .katakana)
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.step(enterAction, [.fixedText("戸")])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .katakana, "確定したあともカタカナのまま")
        XCTAssertEqual(textInput.text, "戸")
    }

    /// Abbrevから確定した場合はAbbrevの変換候補選択に戻し、確定し直したら今のモードに戻る
    @MainActor func testKakuteiUndoFromAbbrev() {
        Global.dictionary.setEntries(["test": [Word("TEST")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(textInput: textInput)
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "e"), [.composing("te")])
        ctx.step(printableKeyEventAction(character: "s"), [.composing("tes")])
        ctx.step(printableKeyEventAction(character: "t"), [.composing("test")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("TEST")])
        ctx.step(enterAction, [.fixedText("TEST"), .modeChanged(.hiragana)])
        ctx.step(printableKeyEventAction(character: "q"), [.modeChanged(.katakana)])
        ctx.step(kakuteiUndoAction, [.modeChanged(.direct),
                                     .undoFixedText(MarkedText([.markerSelect, .emphasized("TEST")]), replacementRange: NSRange(location: 0, length: 4))])
        ctx.step(enterAction, [.fixedText("TEST"), .modeChanged(.katakana)])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .katakana, "確定アンドゥしたときのモードに戻る")
        XCTAssertEqual(textInput.text, "TEST")
    }

    /// ▽の途中にカーソルを移動して変換し確定した文字列も確定アンドゥできる
    @MainActor func testKakuteiUndoAfterFixWithCursor() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")], "え": [Word("絵"), Word("柄")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(printableKeyEventAction(character: "e", withShift: true))
        ctx.step(printableKeyEventAction(character: "i"))
        ctx.step(leftKeyAction)
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "戸絵▽い", "カーソルより右の読みは▽のまま残る")
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "戸絵い")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "戸▼絵い", "前に確定した「戸」ではなく、カーソルを移動して確定した「絵」が戻る")
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "戸柄い", "確定し直したときにカーソルより右だった読みを再び入力しない")
        XCTAssertEqual(textInput.caret, 2)
    }

    /// ▽の途中にカーソルを移動して確定した文字列を確定アンドゥして読みまで戻ったとき、カーソルより右の読みは含めない
    @MainActor func testKakuteiUndoAfterFixWithCursorCancel() {
        Global.dictionary.setEntries(["え": [Word("絵"), Word("柄")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "e", withShift: true))
        ctx.step(printableKeyEventAction(character: "i"))
        ctx.step(leftKeyAction)
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "絵い")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼絵い")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "▽えい", "カーソルより右だった「い」はすでに入力済みなので読みに含めない")
        XCTAssertEqual(textInput.markedText, "▽え")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "絵い", "読みからキャンセルすると元の確定文字列に戻る")
        XCTAssertEqual(textInput.caret, 1)
    }

    /// 接辞変換で確定した文字列も確定アンドゥできる
    @MainActor func testKakuteiUndoAfterFixWithAffix() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")], "あ": [Word("阿"), Word("亜")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(printableKeyEventAction(character: "a", withShift: true))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(shiftKey(">", "."))
        XCTAssertEqual(textInput.text, "戸阿▽>")
        // 接尾辞の入力をやめる
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "戸阿")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "戸▼阿", "前に確定した「戸」ではなく、接辞変換の前に確定した「阿」が戻る")
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "戸亜")
    }

    /// Terminal.appはキャレットの直前で終わらない範囲を指定したsetMarkedTextを無視するので、続きを打った後は戻さない
    /// あとから変換の文ごとの変換を返す採点器。頼まれた左文脈と読みを覚えておく
    private final class RetroScorer: CandidateScorer, @unchecked Sendable {
        let conversions: [String: String]
        let nbest: [String]?
        var contexts: [String] = []
        var yomis: [String] = []

        init(_ conversions: [String: String], nbest: [String]? = nil) {
            self.conversions = conversions
            self.nbest = nbest
        }

        func convertCandidates(context: String, yomi: String, count: Int, deadline: Date) -> [String]? {
            nbest.map { Array($0.prefix(count)) }
        }

        func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? {
            candidates.map { _ in 0 }
        }

        func convert(context: String, yomi: String, deadline: Date) -> String? {
            contexts.append(context)
            yomis.append(yomi)
            return conversions[yomi]
        }
    }

    @MainActor func testRetroConversion() {
        Global.retroConversion = true
        let scorer = RetroScorer(["きょうはいいてんき": "今日はいい天気"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)

        let textInput = MockTextInput(text: "晴れ。 kyou ha ii tenki")
        let ctx = StateMachineTestContext(inputMode: .direct, textInput: textInput)
        ctx.step(hiraganaAction, [.replaceText("今日はいい天気", replacementRange: NSRange(location: 4, length: 16))])
        XCTAssertEqual(textInput.text, "晴れ。 今日はいい天気")
        XCTAssertEqual(scorer.contexts, ["晴れ。 "], "変換する範囲の手前を左文脈にする")
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct, "英数モードのまま")
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "晴れ。 今日はいい天気")
    }

    @MainActor func testRetroConversionReopen() {
        Global.retroConversion = true
        let scorer = RetroScorer(["きょうはいいてんき": "今日はいい天気"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)

        let textInput = MockTextInput(text: "kyou ha ii tenki")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "今日はいい天気")
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "▼きょうはいいてんき", "続けて押すと ▼ に戻して 2 番目の候補を選ぶ")
        ctx.step(printableKeyEventAction(character: " "))
        XCTAssertEqual(textInput.text, "▼キョウハイイテンキ")
        ctx.step(printableKeyEventAction(character: " "))
        XCTAssertEqual(textInput.text, "▼kyou ha ii tenki", "元のローマ字も候補にある")
        ctx.step(printableKeyEventAction(character: " "))
        XCTAssertEqual(textInput.text, "▼kyou ha ii tenki", "最後まで見ても単語登録に入らない")
        XCTAssertNil(ctx.stateMachine.state.specialState)
        ctx.step(printableKeyEventAction(character: "x"))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "キョウハイイテンキ")
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct, "確定しても英数モードのまま")
        XCTAssertEqual(Global.dictionary.refer("きょうはいいてんき", option: nil), [], "文はユーザー辞書に覚えない")
    }

    @MainActor func testRetroConversionReopenWithModelCandidates() {
        Global.retroConversion = true
        let scorer = RetroScorer(["きょうはいいてんき": "今日はいい天気"], nbest: ["今日はいい天気", "京はいい天気", "今日は良い天気"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)

        let textInput = MockTextInput(text: "kyou ha ii tenki")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "▼京はいい天気", "言語モデルの別の候補を置き換えた文字列のすぐ後ろに足す")
        if case .selecting(let selecting) = ctx.stateMachine.state.inputMethod {
            XCTAssertEqual(selecting.candidates.map(\.word),
                           ["今日はいい天気", "京はいい天気", "今日は良い天気", "きょうはいいてんき", "キョウハイイテンキ", "kyou ha ii tenki"])
        } else {
            XCTFail("候補選択になること")
        }
    }

    @MainActor func testRetroConversionPrefersPreviousChoice() {
        Global.retroConversion = true
        // 読み全体がユーザー辞書にあれば、言語モデルの変換より前に選んだ語を先にする (ライブ変換と同じ)
        Global.dictionary.setEntries(["かんじ": [Word("感じ")]])
        Global.dictionary.dicts.append(ReadonlyMemoryDict(entries: ["かんじ": [Word("漢字"), Word("感じ")]]))
        let scorer = RetroScorer(["かんじ": "漢字"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)

        let textInput = MockTextInput(text: "kanji")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "感じ")
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "▼漢字")
        ctx.step(enterAction)
        XCTAssertEqual(Global.dictionary.refer("かんじ", option: nil).first, Word("漢字"), "辞書にある語は言語モデルの候補でも覚える")
    }

    @MainActor func testRetroConversionOkuri() {
        Global.retroConversion = true
        // 2 文字目以降の大文字は送り仮名の始まり (SKK と同じ)。辞書で変換する
        Global.dictionary.setEntries(["とr": [Word("取"), Word("撮")]])
        let textInput = MockTextInput(text: "写真を toRu")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "写真を 取る")
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "写真を ▼撮る", "候補には送り仮名を付けて表示する")
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "写真を 撮る")
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
        XCTAssertEqual(Global.dictionary.refer("とr", option: .okuri("る")).first, Word("撮", okuri: "る"), "送りありで覚える")

        let other = MockTextInput(text: "toRu")
        let otherCtx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: other)
        otherCtx.step(hiraganaAction)
        XCTAssertEqual(other.text, "撮る", "覚えた語が先になる")
        otherCtx.step(hiraganaAction)
        otherCtx.step(cancelAction)
        XCTAssertEqual(other.text, "toRu", "キャンセルすると元のローマ字に戻る")
        XCTAssertEqual(otherCtx.stateMachine.state.inputMode, .direct, "送りありの候補選択から戻っても英数モードのまま")
    }

    @MainActor func testRetroConversionCancel() {
        Global.retroConversion = true
        let scorer = RetroScorer(["きょうはいいてんき": "今日はいい天気"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)

        let textInput = MockTextInput(text: "method/kyou ha ii tenki")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "method今日はいい天気", "区切りの / は消す")
        ctx.step(hiraganaAction)
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "method/kyou ha ii tenki", "キャンセルすると置き換える前に戻る")
        XCTAssertEqual(textInput.markedText, "")
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .direct)
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("入力前の状態に戻ること")
        }
    }

    @MainActor func testRetroConversionWithDictionary() {
        Global.retroConversion = true
        // 言語モデルがないときは辞書の候補を使う
        Global.dictionary.setEntries(["かんじ": [Word("漢字"), Word("感じ")]])
        let textInput = MockTextInput(text: "Kanji")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "漢字")
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "▼感じ")
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "感じ")
        XCTAssertEqual(Global.dictionary.refer("かんじ", option: nil), [Word("感じ"), Word("漢字")], "辞書の候補は覚える")
    }

    @MainActor func testRetroConversionFallsBackToModeChange() {
        Global.retroConversion = true
        let textInput = MockTextInput(text: "Claude")
        let ctx = StateMachineTestContext(inputMode: .direct, textInput: textInput)
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        XCTAssertEqual(textInput.text, "Claude", "かなにできる語がなければこれまでどおりかなモードへ")

        let spaced = MockTextInput(text: "kyou ")
        let spacedCtx = StateMachineTestContext(inputMode: .direct, textInput: spaced)
        spacedCtx.step(hiraganaAction, [.modeChanged(.hiragana)])
        XCTAssertEqual(spaced.text, "kyou ")
    }

    @MainActor func testRetroConversionDisabled() {
        Global.retroConversion = false
        let textInput = MockTextInput(text: "kyou")
        let ctx = StateMachineTestContext(inputMode: .direct, textInput: textInput)
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        XCTAssertEqual(textInput.text, "kyou")
    }

    @MainActor func testRetroConversionUnsupportedClient() {
        Global.retroConversion = true
        let textInput = MockTextInput(text: "kyou", bundleIdentifier: "com.googlecode.iterm2")
        let ctx = StateMachineTestContext(inputMode: .direct, textInput: textInput)
        ctx.step(hiraganaAction, [.modeChanged(.hiragana)])
        XCTAssertEqual(textInput.text, "kyou", "範囲を指定して置き換えられないアプリでは変換しない")
    }

    @MainActor func testKakuteiUndoInTerminalOnlyBeforeCaret() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput(bundleIdentifier: "com.apple.Terminal")
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(printableKeyEventAction(character: "a"))
        XCTAssertEqual(textInput.text, "戸あ")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "戸あ", "続きを打った後は何もしない")
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("状態が変わらないこと")
        }
        // 続きを消してキャレットの直前に確定した文字列がある状態に戻す
        textInput.insertText("", replacementRange: NSRange(location: 1, length: 1))
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼戸", "キャレットの直前にあれば戻せる")
    }

    /// iTerm2はsetMarkedTextの範囲指定を使わないので、確定した文字列が見つかっても戻さない
    @MainActor func testKakuteiUndoInITerm2() {
        Global.dictionary.setEntries(["てすと": [Word("TEST")]])

        let textInput = MockTextInput(bundleIdentifier: "com.googlecode.iterm2")
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "e"))
        ctx.step(printableKeyEventAction(character: "s"))
        ctx.step(printableKeyEventAction(character: "u"))
        ctx.step(printableKeyEventAction(character: "t"))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        XCTAssertEqual(textInput.text, "TEST")
        // 戻さなくても修飾キー付きのキーはアプリに渡さない
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "TEST", "キャレットの直前にあっても何もしない")
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("状態が変わらないこと")
        }
    }

    @MainActor func testKakuteiUndoAfterEditedBeforeFixedText() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        // 確定した文字列より前をmacSKK以外の方法で編集する
        textInput.moveCaret(to: 0)
        textInput.insertText("あいう", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(textInput.text, "あいう戸")
        textInput.moveCaret(to: 4)
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "あいう▼戸", "覚えた位置になくてもキャレットの直前にあれば戻せる")
    }

    @MainActor func testKakuteiUndoNotFound() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        // 確定した文字列をmacSKK以外の方法で別の文字列にする
        textInput.insertText("凸", replacementRange: NSRange(location: 0, length: 1))
        XCTAssertEqual(textInput.text, "凸")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "凸", "確定した文字列が見つからないときは何もしない")
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("状態が変わらないこと")
        }
    }

    @MainActor func testKakuteiUndoFromCompletionByPeriod() {
        let fixedCompletionByPeriod = Global.fixedCompletionByPeriod
        Global.fixedCompletionByPeriod = true
        defer { Global.fixedCompletionByPeriod = fixedCompletionByPeriod }

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "a", withShift: true))
        ctx.stateMachine.completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])
        ctx.step(printableKeyEventAction(character: "."))
        XCTAssertEqual(textInput.text, "朝")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼朝", "ピリオドキーで補完候補から確定した文字列も未確定文字列に戻る")
        if case .selecting(let selecting) = ctx.stateMachine.state.inputMethod {
            XCTAssertTrue(selecting.completion, "Tabキーで補完候補を選択したときと同じ状態に戻る")
        } else {
            XCTFail("変換候補選択に戻ること")
        }
        ctx.step(tabAction)
        XCTAssertEqual(textInput.text, "▼麻", "Tabキーで次の補完候補に進む")
        ctx.step(cancelAction)
        XCTAssertEqual(textInput.text, "▽あ", "キャンセルすると補完する前の読みに戻る")
    }

    @MainActor func testKakuteiUndoFromCompletionBySelectCandidateKey() {
        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "a", withShift: true))
        ctx.stateMachine.completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])
        ctx.stateMachine.completionSetAt = Date(timeIntervalSinceNow: -(Global.completionConfirmationTimeLimit + 0.1))
        ctx.step(printableKeyEventAction(character: "2"))
        XCTAssertEqual(textInput.text, "麻")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼麻", "選択用のキーで補完候補から確定した文字列も未確定文字列に戻る")
    }

    @MainActor func testKakuteiUndoFromClickCandidate() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都"), Word("徒")]])

        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.stateMachine.didClickCandidate(Candidate("都"), textInput: textInput)
        XCTAssertEqual(textInput.text, "都")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼都", "変換候補パネルのクリックで確定した文字列も未確定文字列に戻る")
    }

    @MainActor func testClickCandidate() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都"), Word("徒")]])

        let ctx = StateMachineTestContext(verifying: [.inputMethod, .candidate])
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")], candidate: [{ XCTAssertEqual($0?.selected.word, "戸") }])
        ctx.stateMachine.didClickCandidate(Candidate("徒"))
        ctx.expect([.fixedText("徒")], candidate: [{ XCTAssertNil($0, "変換候補パネルを閉じる") }])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "徒")
        XCTAssertEqual(Global.dictionary.refer("と", option: nil).first, Word("徒"), "クリックで確定した語も覚える")
    }

    /// 変換候補パネルを出した時点で先頭の変換候補は選択中なので、選択中の変換候補をクリックしたときも確定する
    @MainActor func testClickSelectedCandidate() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.stateMachine.didClickCandidate(Candidate("戸"))
        ctx.expect([.fixedText("戸")])
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
    }

    /// マウスボタンを押したときに選択、離したときにクリックが通知される
    @MainActor func testClickCandidateAfterSelect() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.stateMachine.didSelectCandidate(Candidate("都"))
        ctx.expect([.selecting("都")])
        ctx.stateMachine.didClickCandidate(Candidate("都"))
        ctx.expect([.fixedText("都")])
    }

    /// 改行も行う設定でも、クリックでは選択用のキーと同じく確定だけする
    @MainActor func testClickCandidateOkuriari() {
        Global.dictionary.setEntries(["とr": [Word("取"), Word("撮")]])
        Global.enterNewLine = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.step(printableKeyEventAction(character: "r", withShift: true), [.composing("と*r")])
        ctx.step(printableKeyEventAction(character: "u"), [.selecting("取る")])
        ctx.stateMachine.didClickCandidate(Candidate("撮"))
        ctx.expect([.fixedText("撮る")])
        XCTAssertEqual(Global.dictionary.refer("とr", option: .okuri("る")).first, Word("撮", okuri: "る"), "送りありで覚える")
    }

    @MainActor func testClickCandidateRemain() {
        Global.dictionary.setEntries(["あい": [Word("愛"), Word("藍")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: "i"), [.composing("あい")])
        ctx.step(printableKeyEventAction(character: "u"), [.composing("あいう")])
        ctx.step(leftKeyAction, [.composingWithCursor(before: "あい", after: "う")])
        ctx.step(printableKeyEventAction(character: " "), [.selectingWithCursor("愛", after: "う")])
        ctx.stateMachine.didClickCandidate(Candidate("藍"))
        ctx.expect([.fixedText("藍"), .composing("う")])
    }

    /// Abbrevモードで変換したときは、クリックで確定したあとも元の入力モードに戻る
    @MainActor func testClickCandidateAbbrev() {
        Global.dictionary.setEntries(["n": [Word("美"), Word("実")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "/"), [.modeChanged(.direct), .composing()])
        ctx.step(printableKeyEventAction(character: "n"), [.composing("n")])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("美")])
        ctx.stateMachine.didClickCandidate(Candidate("実"))
        ctx.expect([.fixedText("実"), .modeChanged(.hiragana)])
        XCTAssertEqual(ctx.stateMachine.state.inputMode, .hiragana)
    }

    @MainActor func testClickCandidateRegistering() {
        Global.dictionary.setEntries(["い": [Word("胃"), Word("意")]])

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a", withShift: true), [.composing("あ")])
        ctx.step(printableKeyEventAction(character: " "), [.modeChanged(.hiragana), .markedPlain("[登録：あ]")])
        ctx.step(printableKeyEventAction(character: "i", withShift: true),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .markerCompose, .plain("い")]))])
        ctx.step(printableKeyEventAction(character: " "),
                 [.markedText(MarkedText([.plain("[登録：あ]"), .markerSelect, .emphasized("胃")]))])
        // 単語登録中は登録する語に足す
        ctx.stateMachine.didClickCandidate(Candidate("意"))
        ctx.expect([.markedText(MarkedText([.plain("[登録：あ]"), .plain("意")]))])
    }

    /// 変換候補パネルは全てのクライアントで共有しているので、自分の変換候補でないクリックは無視する
    @MainActor func testClickCandidateIgnored() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let ctx = StateMachineTestContext()
        ctx.stateMachine.didClickCandidate(Candidate("戸"))
        ctx.expect([])
        ctx.step(printableKeyEventAction(character: "t", withShift: true), [.composing("t")])
        ctx.step(printableKeyEventAction(character: "o"), [.composing("と")])
        ctx.stateMachine.didClickCandidate(Candidate("戸"))
        ctx.expect([])
        ctx.step(printableKeyEventAction(character: " "), [.selecting("戸")])
        ctx.stateMachine.didClickCandidate(Candidate("亜"))
        ctx.expect([])
        ctx.step(enterAction, [.fixedText("戸")])
    }

    /// あとから変換の候補をクリックで確定したあと、次の▽で置き換える前の文字列に戻らない
    @MainActor func testClickCandidateRetroConversion() {
        Global.retroConversion = true
        Global.dictionary.setEntries(["とr": [Word("取"), Word("撮")]])
        let textInput = MockTextInput(text: "写真を toRu")
        let ctx = StateMachineTestContext(inputMode: .direct, verifying: [], textInput: textInput)
        ctx.step(hiraganaAction)
        ctx.step(hiraganaAction)
        XCTAssertEqual(textInput.text, "写真を ▼撮る")
        ctx.stateMachine.didClickCandidate(Candidate("取"), textInput: textInput)
        XCTAssertEqual(textInput.text, "写真を 取る")
        ctx.stateMachine.setMode(.hiragana)
        ctx.step(printableKeyEventAction(character: "a", withShift: true))
        if case .composing = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("▽のままになること")
        }
        XCTAssertEqual(textInput.text, "写真を 取る▽あ")
    }

    @MainActor func testClickCompletionCandidate() {
        let textInput = MockTextInput()
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "a", withShift: true))
        ctx.stateMachine.completion = .candidates([
            Candidate("朝", original: Candidate.Original(midashi: "あさ", word: "朝")),
            Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")),
        ])
        // 自分が出している補完候補でなければ無視する
        ctx.stateMachine.didClickCompletionCandidate(Candidate("亜"), textInput: textInput)
        XCTAssertEqual(textInput.text, "▽あ")
        ctx.stateMachine.didClickCompletionCandidate(Candidate("麻", original: Candidate.Original(midashi: "あさ", word: "麻")), textInput: textInput)
        XCTAssertEqual(textInput.text, "麻")
        XCTAssertEqual(ctx.stateMachine.state.inputMethod, .normal)
        XCTAssertNil(ctx.stateMachine.completion)
        XCTAssertEqual(Global.dictionary.refer("あさ", option: nil).first, Word("麻"), "補完した読みで覚える")
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "▼麻")
    }

    /// 予測入力の候補は、Tabで選び始めるまで補完候補パネルに出している
    @MainActor func testClickNextWordInCompletionPanel() async {
        let scorer = NextWordScorer(words: ["おります。", "ます。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        ctx.stateMachine.didClickCompletionCandidate(Candidate("ます。"))
        ctx.expect([.fixedText("ます。")])
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "あます。")
    }

    /// 予測入力の候補を選んでいるときも変換候補パネルに出しているので、クリックで確定する
    @MainActor func testClickNextWord() async {
        let scorer = NextWordScorer(words: ["おります。", "ます。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        ctx.step(tabAction, [.selecting("おります。")])
        ctx.stateMachine.didClickCandidate(Candidate("ます。"))
        ctx.expect([.fixedText("ます。")])
        XCTAssertNil(ctx.stateMachine.nextWordIndex)
        XCTAssertEqual(ctx.stateMachine.contextBuffer.text, "あます。")
        // 確定したらその続きをまた予測する
        await waitForNextWords(ctx)
        XCTAssertEqual(scorer.contexts.last, "あます。")
    }

    /// 注釈を表示するときは1回目のクリックで選択だけする。そのあとキーで確定したときは、選択した候補で確定する
    @MainActor func testSelectNextWordByClick() async {
        let scorer = NextWordScorer(words: ["おります。", "ます。"])
        let originalRanker = Global.candidateRanker
        defer { Global.candidateRanker = originalRanker }
        Global.candidateRanker = CandidateRanker(scorer: scorer)
        Global.predictNextWords = true

        let ctx = StateMachineTestContext()
        ctx.step(printableKeyEventAction(character: "a"), [.fixedText("あ")])
        await waitForNextWords(ctx)
        ctx.step(tabAction, [.selecting("おります。")])
        ctx.stateMachine.didSelectCandidate(Candidate("ます。"))
        ctx.expect([.selecting("ます。")])
        XCTAssertEqual(ctx.stateMachine.nextWordIndex, 1)
        ctx.step(enterAction, [.fixedText("ます。")])
    }

    /// 範囲指定を無視するクライアントではキャレット位置に未確定文字列が置かれる。
    /// ChromiumのWebコンテンツは書き込みをキー処理が終わるまで読み取りに反映しないので、置けたかどうかは判定しない
    @MainActor func testKakuteiUndoWhenReplacementRangeIgnored() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        let textInput = MockTextInput(supportsMarkedTextReplacementRange: false)
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "戸▼戸")
        if case .selecting = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("変換候補選択の状態になること")
        }
    }

    @MainActor func testKakuteiUndoSwallowsModifiedKey() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        // カーソル位置を返さないクライアントなので取り消せない
        let textInput = MockTextInput(supportsSelectedRange: false)
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        // 取り消せなくても修飾キー付きのキーはアプリに渡さない (Ctrl-Backspaceのようなキーを割り当てた場合にターミナルで単語が削除されてしまうため)
        ctx.step(kakuteiUndoAction)
        XCTAssertEqual(textInput.text, "戸")
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("状態が変わらないこと")
        }
    }

    @MainActor func testKakuteiUndoWithCharacterKeyNotUndoable() {
        Global.dictionary.setEntries(["と": [Word("戸"), Word("都")]])

        // カーソル位置を返さないクライアントなので取り消せない
        let textInput = MockTextInput(supportsSelectedRange: false)
        let ctx = StateMachineTestContext(verifying: [], textInput: textInput)
        ctx.step(printableKeyEventAction(character: "t", withShift: true))
        ctx.step(printableKeyEventAction(character: "o"))
        ctx.step(printableKeyEventAction(character: " "))
        ctx.step(enterAction)
        // 取り消せなくても文字キーはアプリに渡さず、文字も入力しない
        ctx.step(kakuteiUndoCharacterAction)
        XCTAssertEqual(textInput.text, "戸")
        if case .normal = ctx.stateMachine.state.inputMethod {} else {
            XCTFail("状態が変わらないこと")
        }
    }

    // MARK: - 打ち間違いの補完に使う打鍵

    @MainActor func testCurrentComposingKeys() {
        let ctx = StateMachineTestContext(verifying: [])
        XCTAssertNil(ctx.stateMachine.currentComposingKeys, "▽の外では nil")
        ctx.step(printableKeyEventAction(character: "s", withShift: true))
        "higoy".forEach { ctx.step(printableKeyEventAction(character: $0)) }
        XCTAssertEqual(ctx.stateMachine.currentComposingKeys, "shigoy", "打った綴りのまま覚え、未確定のローマ字も含める")
        ctx.step(printableKeyEventAction(character: "o"))
        XCTAssertEqual(ctx.stateMachine.currentComposingKeys, "shigoyo")
        // バックスペースで消した分は打鍵からも消す
        ctx.step(backspaceAction)
        XCTAssertEqual(ctx.stateMachine.currentComposingKeys, "shigo")
        "to".forEach { ctx.step(printableKeyEventAction(character: $0)) }
        XCTAssertEqual(ctx.stateMachine.currentComposingKeys, "shigoto")
        ctx.step(enterAction)
        XCTAssertNil(ctx.stateMachine.currentComposingKeys, "確定したら nil")
        // 次の▽は空から覚える
        ctx.step(printableKeyEventAction(character: "k", withShift: true))
        ctx.step(printableKeyEventAction(character: "a"))
        XCTAssertEqual(ctx.stateMachine.currentComposingKeys, "ka")
    }

    @MainActor func testCurrentComposingKeysWithCursor() {
        let ctx = StateMachineTestContext(verifying: [])
        ctx.step(printableKeyEventAction(character: "k", withShift: true))
        "aisha".forEach { ctx.step(printableKeyEventAction(character: $0)) }
        XCTAssertEqual(ctx.stateMachine.currentComposingKeys, "kaisha")
        // カーソルを動かしているあいだは nil
        ctx.step(leftKeyAction)
        XCTAssertNil(ctx.stateMachine.currentComposingKeys)
    }

    @MainActor func testCurrentComposingKeysNotInOkuri() {
        let ctx = StateMachineTestContext(verifying: [])
        ctx.step(printableKeyEventAction(character: "k", withShift: true))
        ctx.step(printableKeyEventAction(character: "a"))
        ctx.step(printableKeyEventAction(character: "k", withShift: true))
        XCTAssertNil(ctx.stateMachine.currentComposingKeys, "送り仮名を打っているあいだは nil")
    }

    // Ctrl-Shift-rを押した (デフォルトのキー割り当て。normalのときは確定アンドゥ)
    var kakuteiUndoAction: Action {
        Action(keyBind: .kakuteiUndo,
               event: generateNSEvent(character: "\u{12}", characterIgnoringModifiers: "R", modifierFlags: [.control, .shift]))
    }

    // kakuteiUndoに文字キー (Shift-x) を割り当てた場合
    var kakuteiUndoCharacterAction: Action {
        Action(keyBind: .kakuteiUndo,
               event: generateNSEvent(character: "X", characterIgnoringModifiers: "x", modifierFlags: [.shift]))
    }

    // Ctrl-jを押した
    var hiraganaAction: Action {
        Action(keyBind: .hiragana, event: generateNSEvent(character: "j", characterIgnoringModifiers: "j", modifierFlags: .control))
    }
    // 直接入力の切り替えキーを押した。
    // toggleDirectにはデフォルトのキー割り当てがないので、ここでは例としてCtrl-\を割り当てた場合としている
    var toggleDirectAction: Action {
        Action(keyBind: .toggleDirect, event: generateNSEvent(character: "\\", characterIgnoringModifiers: "\\", modifierFlags: .control))
    }
    // Ctrl-qを押した
    var hankakuKanaAction: Action {
        Action(keyBind: .hankakuKana, event: generateNSEvent(character: "q", characterIgnoringModifiers: "q", modifierFlags: .control))
    }
    // エンターキーを押した
    var enterAction: Action {
        Action(keyBind: .enter, event: generateNSEvent(character: "\r", characterIgnoringModifiers: "\r"))
    }
    // タブキーを押した
    var tabAction: Action {
        Action(keyBind: .tab, event: generateNSEvent(character: "\t", characterIgnoringModifiers: "\t"))
    }
    var shiftTabAction: Action {
        Action(keyBind: .tab, event: generateNSEvent(character: "\t", characterIgnoringModifiers: "\t", modifierFlags: .shift))
    }
    // Ctrl-gキーを押した
    var cancelAction: Action {
        Action(keyBind: .cancel, event: generateNSEvent(character: "g", characterIgnoringModifiers: "g", modifierFlags: .control))
    }
    // Ctrl-aキーを押した
    var startOfLineAction: Action {
        Action(keyBind: .startOfLine, event: generateNSEvent(character: "a", characterIgnoringModifiers: "a", modifierFlags: .control))
    }
    // Ctrl-eキーを押した
    var endOfLineAction: Action {
        Action(keyBind: .endOfLine, event: generateNSEvent(character: "e", characterIgnoringModifiers: "e", modifierFlags: .control))
    }
    // Ctrl-yキーを押した
    var registerPasteAction: Action {
        Action(keyBind: .registerPaste, event: generateNSEvent(character: "y", characterIgnoringModifiers: "y", modifierFlags: .control))
    }
    // 矢印の上キーを押した
    var upKeyAction: Action {
        Action(keyBind: .up, event: generateNSEvent(character: "\u{63232}", characterIgnoringModifiers: "\u{63232}", modifierFlags: [.function, .numericPad]))
    }
    // 矢印の下キーを押した
    var downKeyAction: Action {
        Action(keyBind: .down, event: generateNSEvent(character: "\u{63233}", characterIgnoringModifiers: "\u{63233}", modifierFlags: [.function, .numericPad]))
    }
    // Ctrl-nキーを押した
    var ctrlNAction: Action {
        Action(keyBind: .endOfLine, event: generateNSEvent(character: "n", characterIgnoringModifiers: "n", modifierFlags: .control))
    }
    // 矢印の左キーを押した
    var leftKeyAction: Action {
        Action(keyBind: .left, event: generateNSEvent(character: "\u{63234}", characterIgnoringModifiers: "\u{63234}", modifierFlags: [.function, .numericPad]))
    }
    // 矢印の右キーを押した
    var rightKeyAction: Action {
        Action(keyBind: .right, event: generateNSEvent(character: "\u{63235}", characterIgnoringModifiers: "\u{63235}", modifierFlags: [.function, .numericPad]))
    }
    // Backspaceを押した
    var backspaceAction: Action {
        Action(keyBind: .backspace, event: generateNSEvent(character: "\u{127}", characterIgnoringModifiers: "\u{127}"))
    }
    // Deleteを押した
    var deleteAction: Action {
        Action(keyBind: .delete, event: generateNSEvent(character: "\u{f728}", characterIgnoringModifiers: "\u{f728}", modifierFlags: .function))
    }
    // 英数キーを押した
    var eisuKeyAction: Action {
        Action(keyBind: .eisu, event: generateNSEvent(character: "\u{10}", characterIgnoringModifiers: "\u{10}"))
    }
    // かなキーを押した
    var kanaKeyAction: Action {
        Action(keyBind: .kana, event: generateNSEvent(character: "\u{10}", characterIgnoringModifiers: "\u{10}"))
    }
    // PageDownキーを押した
    var pagedownKeyAction: Action {
        Action(keyBind: nil, event: generateNSEvent(character: "\u{f72d}", characterIgnoringModifiers: "\u{f72d}", modifierFlags: .function))
    }

    // NormalモードまたはSelectingモードでqキーを押した
    var toggleKanaAction: Action {
        Action(keyBind: .toggleKana, event: generateNSEvent(character: "q", characterIgnoringModifiers: "q"))
    }

    // Composingモードでqキーを押した
    var toggleAndFixKanaAction: Action {
        Action(keyBind: .toggleAndFixKana, event: generateNSEvent(character: "q", characterIgnoringModifiers: "q"))
    }

    // Ctrl-uキーを押した
    var reconvertAction: Action {
        Action(keyBind: .reconvert, event: generateNSEvent(character: "/", characterIgnoringModifiers: "/", modifierFlags: [.control]))
    }

    /// Shift + 特殊文字キー入力のヘルパー (例: shiftKey("!", "1") → Shift+1 で "!" 入力)
    private func shiftKey(_ char: Character, _ base: Character) -> Action {
        printableKeyEventAction(character: char, characterIgnoringModifier: base, withShift: true)
    }

    private func printableKeyEventAction(character: Character, characterIgnoringModifier: Character? = nil, withShift: Bool = false) -> Action {
        let characterIgnoringModifiers = characterIgnoringModifier ?? character
        if withShift {
            if let characterIgnoringModifier {
                return Action(
                    keyBind: keyBind(character: characterIgnoringModifiers, withShift: withShift),
                    event: generateNSEvent(character: character,
                                           characterIgnoringModifiers: characterIgnoringModifier,
                                           modifierFlags: [.shift])
                )
            } else {
                return Action(
                    keyBind: keyBind(character: characterIgnoringModifiers, withShift: withShift),
                    event: generateKeyEventWithShift(character: character)
                )
            }
        } else {
            return Action(
                keyBind: keyBind(character: characterIgnoringModifiers, withShift: withShift),
                event: generateNSEvent(
                    character: character,
                    characterIgnoringModifiers: characterIgnoringModifier ?? character)
            )
        }
    }

    private func keyBind(character: Character, withShift: Bool) -> KeyBinding.Action? {
        switch character {
        case "l":
            return withShift ? .zenkaku : .direct
        case "q":
            return withShift ? .japanese : .toggleKana
        case "x":
            return withShift ? .unregister : .backwardCandidate
        case ";":
            return withShift ? nil : .stickyShift
        case ".":
            return withShift ? .affix : nil
        case "/":
            return withShift ? nil : .abbrev
        case " ":
            return withShift ? .shiftSpace : .space
        case "\r":
            return .enter
        case "\t":
            return .tab
        default:
            return nil
        }
    }

    private func generateKeyEventWithShift(character: Character) -> NSEvent {
        return generateNSEvent(
            character: character.uppercased().first!,
            characterIgnoringModifiers: character.lowercased().first!,
            modifierFlags: [.shift])
    }

    private func generateNSEvent(
        character: Character, characterIgnoringModifiers: Character, modifierFlags: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        return NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifierFlags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: String(character),
            charactersIgnoringModifiers: String(characterIgnoringModifiers),
            isARepeat: false,
            keyCode: characterIgnoringModifiers.keyCode ?? UInt16(0)
        )!
    }
}

/// テスト内で `InputMethodEvent` の `markedText` ケースを簡潔に書くための拡張
fileprivate extension InputMethodEvent {
    static var emptyMarked: Self { .markedText(MarkedText([])) }

    static func markedPlain(_ text: String) -> Self {
        .markedText(MarkedText([.plain(text)]))
    }

    static func composing(_ text: String = "") -> Self {
        .markedText(text.isEmpty
            ? MarkedText([.markerCompose])
            : MarkedText([.markerCompose, .plain(text)]))
    }

    static func selecting(_ text: String) -> Self {
        .markedText(MarkedText([.markerSelect, .emphasized(text)]))
    }

    static func composingWithCursor(before: String = "", after: String) -> Self {
        .markedText(before.isEmpty
            ? MarkedText([.markerCompose, .cursor, .plain(after)])
            : MarkedText([.markerCompose, .plain(before), .cursor, .plain(after)]))
    }

    static func selectingWithCursor(_ text: String, after: String) -> Self {
        .markedText(MarkedText([.markerSelect, .emphasized(text), .cursor, .plain(after)]))
    }
}

/// `StateMachine` にキーを1つ送るたびに、そのキーで流れたイベントを検証するためのヘルパー。
///
/// `StateMachine.handle` は同期的に各 publisher へイベントを送るので、`handle` から戻った時点で
/// そのキーにより流れるイベントは出揃っている。よって `XCTestExpectation` による待ち合わせは不要で、
/// バッファに溜めたイベントをそのまま検証できる。
@MainActor final class StateMachineTestContext {
    /// `step` で厳密に検証する対象のイベント。
    enum Channel {
        case inputMethod
        case yomi
        case candidate
    }

    let stateMachine: StateMachine

    private let verifying: Set<Channel>
    private let textInput: MockTextInput?
    private var cancellables: Set<AnyCancellable> = []
    private var inputMethodBuffer: [InputMethodEvent] = []
    private var yomiBuffer: [YomiEvent] = []
    private var candidateBuffer: [Candidates?] = []

    /// - Parameters:
    ///   - verifying: `step` で厳密に検証するイベント。ここに含めたイベントは `step` の引数と完全一致することを検証する
    ///                (引数を省略した場合は「そのキーでは何も流れない」ことの検証になる)。
    ///   - textInput: 指定した場合は `step` で送るActionにこのクライアントを付け、
    ///                `inputMethodEvent` をInputControllerと同じようにこのクライアントに書き込む。
    init(inputMode: InputMode = .hiragana,
         verifying: Set<Channel> = [.inputMethod],
         enableMarkedTextWorkaround: Bool = false,
         fixesCharacterThroughMarkedText: Bool = false,
         textInput: MockTextInput? = nil) {
        stateMachine = StateMachine(initialState: IMEState(inputMode: inputMode))
        stateMachine.enableMarkedTextWorkaround = enableMarkedTextWorkaround
        stateMachine.fixesCharacterThroughMarkedText = fixesCharacterThroughMarkedText
        self.verifying = verifying
        self.textInput = textInput
        // yomiEvent, candidateEvent には removeDuplicates が挟まっており、その状態は購読ごとに持たれる。
        // stepごとに購読しなおすと重複除去がリセットされて本番と挙動が変わってしまうため、
        // 検証対象でないイベントも含めて購読はテスト全体で1回だけ行う。
        stateMachine.inputMethodEvent.sink { [weak self] event in
            self?.inputMethodBuffer.append(event)
            self?.apply(event)
        }.store(in: &cancellables)
        stateMachine.yomiEvent.sink { [weak self] in self?.yomiBuffer.append($0) }
            .store(in: &cancellables)
        stateMachine.candidateEvent.sink { [weak self] in self?.candidateBuffer.append($0) }
            .store(in: &cancellables)
    }

    /// キーを1つ送り、そのキーで流れたイベントが期待通りかを検証する。
    ///
    /// - Parameters:
    ///   - action: 送るキー入力。
    ///   - inputMethod: このキーで流れる `InputMethodEvent`。
    ///   - returns: `StateMachine.handle` の期待される戻り値。
    ///   - yomi: このキーで流れる `YomiEvent`。`verifying` に `.yomi` を含めた場合のみ検証される。
    ///   - candidate: このキーで流れる `Candidates?` を1イベントずつ検証するクロージャ。
    ///                `verifying` に `.candidate` を含めた場合のみ検証される。
    @discardableResult
    func step(_ action: Action,
              _ inputMethod: [InputMethodEvent] = [],
              returns: Bool = true,
              yomi: [YomiEvent] = [],
              candidate: [(Candidates?) -> Void] = [],
              file: StaticString = #filePath,
              line: UInt = #line) -> Bool {
        // InputControllerは常にクライアントを付けてActionを送るので、それに合わせる
        let action = textInput.map { action.with(textInput: $0) } ?? action
        let result = stateMachine.handle(action)
        XCTAssertEqual(result, returns, "handle()の戻り値", file: file, line: line)
        expect(inputMethod, yomi: yomi, candidate: candidate, file: file, line: line)
        return result
    }

    /// 直前の操作で流れたイベントが期待通りかを検証する。
    ///
    /// `commitComposition` のようにキー入力を伴わない操作の検証に使う。
    /// 検証後はイベントを破棄するので、次の `step` はそれ以降に流れたイベントだけを見る。
    func expect(_ inputMethod: [InputMethodEvent] = [],
                yomi: [YomiEvent] = [],
                candidate: [(Candidates?) -> Void] = [],
                file: StaticString = #filePath,
                line: UInt = #line) {
        if verifying.contains(.inputMethod) {
            XCTAssertEqual(inputMethodBuffer, inputMethod, "inputMethodEvent", file: file, line: line)
        }
        if verifying.contains(.yomi) {
            XCTAssertEqual(yomiBuffer, yomi, "yomiEvent", file: file, line: line)
        }
        if verifying.contains(.candidate) {
            XCTAssertEqual(candidateBuffer.count, candidate.count, "candidateEventの個数", file: file, line: line)
            zip(candidateBuffer, candidate).forEach { $1($0) }
        }
        inputMethodBuffer.removeAll()
        yomiBuffer.removeAll()
        candidateBuffer.removeAll()
    }

    /// InputControllerがクライアントに書き込む処理を模倣する
    private func apply(_ event: InputMethodEvent) {
        guard let textInput else { return }
        let notFoundRange = NSRange(location: NSNotFound, length: NSNotFound)
        switch event {
        case .fixedText(let text):
            textInput.insertText(text, replacementRange: notFoundRange)
        case .markedText(let markedText):
            textInput.setMarkedText(Self.string(of: markedText),
                                    selectionRange: notFoundRange,
                                    replacementRange: notFoundRange)
        case .undoFixedText(let markedText, let replacementRange):
            textInput.setMarkedText(Self.string(of: markedText),
                                    selectionRange: notFoundRange,
                                    replacementRange: replacementRange)
        case .replaceText(let text, let replacementRange):
            textInput.insertText(text, replacementRange: replacementRange)
        case .modeChanged:
            break
        }
    }

    /// InputControllerがクライアントに渡すのと同じ未確定文字列を求める
    private static func string(of markedText: MarkedText) -> String {
        NSAttributedString(markedText.attributedString(Global.showMarkedTextMarker)).string
    }
}

extension Action {
    /// クライアントを指定したActionを返す
    func with(textInput: MockTextInput) -> Action {
        Action(keyBind: keyBind, event: event, textInput: textInput, treatAsAlphabet: treatAsAlphabet)
    }
}
