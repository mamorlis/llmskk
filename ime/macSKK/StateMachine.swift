// SPDX-FileCopyrightText: 2022 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Cocoa
import Combine
import InputMethodKit

/// ActionによってIMEに関する状態が変更するイベントの列挙
enum InputMethodEvent: Equatable {
    /// 確定文字列
    case fixedText(String)
    /// 下線付きの未確定文字列
    ///
    /// 登録モード時は "[登録：あああ]ほげ" のように長くなる
    case markedText(MarkedText)
    /// すでにクライアントに送った確定文字列を下線付きの未確定文字列で置き換える。確定アンドゥで使う。
    ///
    /// replacementRangeはクライアントのドキュメント先頭からの範囲。
    /// ChromiumのWebコンテンツやターミナルのように範囲指定を無視するクライアントでは
    /// キャレット位置に未確定文字列が置かれてしまうため、送ったあとに置けたかを確認すること。
    case undoFixedText(MarkedText, replacementRange: NSRange)
    /// すでにクライアントにある文字列を確定文字列で置き換える。あとから変換 (``RetroConversion``) で使う。
    ///
    /// replacementRangeはクライアントのドキュメント先頭からの範囲で、キャレットの直前で終わる。
    case replaceText(String, replacementRange: NSRange)
    /// qやlなどにより入力モードを変更する
    case modeChanged(InputMode)
}

/// 読み入力部分が変更されたイベント。
enum YomiEvent: Equatable {
    /// Tabにより読み部分が補完されたとき。このイベントが渡されたときは補完候補は検索しなくてよい。
    /// Associated Valueは次の読みの補完候補。次の補完候補がない場合は空文字列。
    case completed(String)
    /// 補完のとき以外。キーボード操作により読み部分が変更されたとき、読み部分が空文字列になったとき。
    /// 補完が有効なら補完候補の検索が行われる。
    case other(String)
}

final class StateMachine {
    private(set) var state: IMEState
    /// 直前に確定した文字列。変換候補の並べ替えに左文脈として使う
    private(set) var contextBuffer = ContextBuffer()
    let inputMethodEvent: AnyPublisher<InputMethodEvent, Never>
    private let inputMethodEventSubject = PassthroughSubject<InputMethodEvent, Never>()
    let candidateEvent: AnyPublisher<Candidates?, Never>
    private let candidateEventSubject = PassthroughSubject<Candidates?, Never>()
    /**
     * 現在入力中の未変換の読み部分の文字列が更新されたときに通知される。
     * 補完が行われたときはStateMachineのプロパティcompletionがCompletion.yomiのときだけ通知される。
     *
     * 通知される文字列は全角ひらがな(Abbrev以外)もしくは英数(Abbrev)。
     * 送り仮名がローマ字で一文字でも入力されたときは新しく通知はされない。
     * 入力中の文字列のカーソルを左右に移動した場合はカーソルの左側までが更新された文字列として通知される。
     */
    let yomiEvent: AnyPublisher<YomiEvent, Never>
    private let yomiEventSubject = PassthroughSubject<YomiEvent, Never>()
    /// 読みの一部と補完結果(読み)のペア
    var completion: Completion? = nil {
        didSet {
            completionSetAt = completion == nil ? nil : Date()
            showsPrediction = false
        }
    }
    /// 動的補完の先頭の候補を未確定文字列の後ろに薄く表示するか。補完候補パネルを表示したときに CompletionPresenter が立てる
    private var showsPrediction = false
    /// ライブ変換の結果。yomi はそのとき変換した読み (ひらがな、未確定ローマ字を含まない)
    var liveConversion: (yomi: String, text: String)?
    /// ライブ変換の問い合わせの番号。読みが変わったら古い結果を捨てる
    private var liveConversionGeneration = 0
    /// 裏で頼んでいる最新のライブ変換。句読点で確定するとき (``Global/fixByPunctuation``) に結果を待つのに使う
    private var pendingLiveConversion: LiveConversionRequest?
    /// ライブ変換で▽の表示が変わったときの、変わる前の表示。すぐ次のキーがバックスペースなら、1文字消さずにこれに戻す
    /// (``revertLiveConversion(_:)``)。次のキーを打ったら捨てる
    private var liveConversionUndo: LiveConversionUndo?
    /// バックスペースでライブ変換を取り消した読み。読みが変わるまで、同じ読みをもう一度ライブ変換しない
    private var revertedLiveConversionYomi: String?
    /// バックスペースで取り消した、学習した語 (``LearnedHead``) の読み。違う語がほしいとわかっているので、
    /// 読みがこれで始まるあいだは続きを打っても残さない
    private var rejectedLearnedYomi: String?
    /// 直前のキーが読みを消すキー (バックスペース、delete) だったか。
    /// 消したあとの読みをライブ変換し直しても ``liveConversionUndo`` は残さない (続けて押したら 1 文字ずつ消えるように)
    private var lastKeyDeletes = false
    /// 単語登録の案 (``UnknownWordSuggestion``) の問い合わせの番号。新しく単語登録に入ったら古い結果を捨てる
    private var registerSuggestionGeneration = 0
    /// ▽で読みを打った打鍵 (小文字)。打ち間違いの補完 (``FuzzyCompletion``) と変換で打ち間違いを直す (``TypoCorrection``) のに使う。
    /// ▽の外では空。送り仮名の入力中は送り仮名の前の打鍵も残す。今の読みと合っているかは使うときに確かめる
    /// (``currentComposingKeys``、``typoCorrectionKeys(composing:)``)
    private var composingKeys = ""
    /// 変換を始めたときの、送り仮名の前の読みとその打鍵。候補を最後まで見たときに打ち間違いを直す (``TypoCorrection``) のに使う。
    /// yomi は変換の読み (``SelectingState/yomi``) で、今の候補選択がこの変換のものか確かめるのに使う
    private var conversionKeys: (yomi: String, stem: String, keys: String)?
    /// かな入力で、直前に打った送り仮名。次のキーが濁点か半濁点なら、付けた送り仮名で変換し直す。次のキーを打ったら捨てる
    private var kanaOkuri: KanaOkuri?
    /// かな入力で、濁点か半濁点が付くかなを▽の読みに足す前のライブ変換の結果。
    /// 濁点を付けて読みが変わったとき、新しい結果が届くまでこれに続けて表示する (全体がかなに戻ってちらつかないように)
    private var liveConversionBeforeKana: (yomi: String, text: String)?
    /// 予測入力の候補 (確定した文の続き。``Global/predictNextWords``)。入力前の状態 (未確定の文字がない) のときだけ持つ
    private(set) var nextWords: [String] = []
    /// 予測入力で選んでいる候補の位置。Tab を押すまでは nil
    private(set) var nextWordIndex: Int?
    /// 予測入力の問い合わせの番号。キーを打ったら古い結果を捨てる
    private var nextWordGeneration = 0
    /// 確定した回数。キー処理の前後で比べて、確定したら続きを予測する
    private var fixedTextCount = 0
    /// 予測入力の候補が変わったときに通知される。空配列のときは候補を消す
    let nextWordEvent: AnyPublisher<[String], Never>
    private let nextWordEventSubject = PassthroughSubject<[String], Never>()
    /// 予測入力で出す候補の数
    static let nextWordCount = 5
    /// 予測入力の先頭の候補を薄い未確定文字列としても出すか。
    /// Terminal は未確定文字列がないと Tab を IME に渡さないので、未確定文字列を置いてキーが IME に届くようにする
    var showsNextWordAsMarkedText = false
    /// 予測入力の先頭の候補を薄い未確定文字列としても出すアプリ
    static let nextWordMarkedTextBundleIdentifiers: Set<String> = ["com.apple.Terminal"]
    /// 予測入力の未確定文字列 (薄い先頭候補か、選んでいる候補) を出しているか
    private var nextWordMarkedTextShown = false
    /// 未確定のローマ字を全角で表示するか。キーを受けるたびに ``Global/showRomajiInFullWidth`` の設定を写す
    /// (Globalはメインスレッド専用なので、メインスレッド以外からも呼ばれる表示の処理ではこちらを見る)
    private var romajiInFullWidth = false
    /// completionがセットされた日時。一定時間経過後に確定キーが押されたら確定とみなすために使用する
    var completionSetAt: Date? = nil

    /// 変換候補パネルを表示するまで表示する変換候補の数
    var inlineCandidateCount: Int
    /// 変換候補をインラインで表示する個数。動的補完から選ぶときは、補完候補パネルの続きとしてすぐにパネルで表示する
    func inlineCount(for selecting: SelectingState) -> Int {
        selecting.completion ? 0 : inlineCandidateCount
    }
    /// 1文字で確定するローマ字やq/lなどのモード変更などで未確定文字列を一度表示するワークグラウンドが有効かどうか
    /// xterm.jsを利用しているVSCodeのターミナルやHyperなどaiueoで直接入力されてしまう環境向け
    var enableMarkedTextWorkaround: Bool
    /// 1打鍵で確定する1文字 (「ー」「「」「あ」など) を、いったん未確定文字列にしてからすぐ確定するか。
    ///
    /// Chromiumは、未確定文字列がないときに1文字だけ確定すると、変換した文字ではなくキー入力 (keydown/keypress) としてページに渡す。
    /// そのときページから見えるキー (KeyboardEvent.key) は元の "-" や "[" なので、それを見て入力するページでは半角の文字が入ってしまう。
    /// 未確定文字列があればOS標準の日本語入力と同じくIMEの入力 (compositionイベント) として渡るので、元のキーは使われない。
    /// ``enableMarkedTextWorkaround`` と違い、次のキーを待たずに ``fixImmediateText()`` で確定する
    var fixesCharacterThroughMarkedText = false
    /// ``fixesCharacterThroughMarkedText`` を有効にするChromium系のブラウザ。
    /// Chromeの「アプリとしてインストール」したサイト (com.google.Chrome.app.〜) やベータ版のように、後ろに続きがあるものも含む
    private static let chromiumBundleIdentifiers = [
        "com.google.Chrome",
        "org.chromium.Chromium",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "company.thebrowser.Browser", // Arc
        "company.thebrowser.dia",
    ]
    static func fixesCharacterThroughMarkedText(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return chromiumBundleIdentifiers.contains { bundleIdentifier == $0 || bundleIdentifier.hasPrefix($0 + ".") }
    }
    /// 直前に変換候補選択から確定した内容。確定アンドゥ (``KeyBinding/Action/kakuteiUndo``) で使う。
    /// 確定したあとに続きを入力しても捨てない (``addFixedText(_:)`` を参照)。
    private var lastFix: LastFix?

    /// 直前にあとから変換 (``RetroConversion``) で置き換えた内容。続けて C-j を押したときに候補を出すのに使う
    private var lastRetroConversion: LastRetroConversion?
    /// あとから変換の候補を選んでいるときの、置き換える前の文字列。キャンセルしたときにこれに戻す。候補選択の外では nil
    private var retroConversionOriginal: String?

    /// あとから変換で置き換えた内容
    private struct LastRetroConversion {
        /// クライアント上で置き換えた文字列が始まる位置
        let location: Int
        /// 置き換えた文字列
        let text: String
        /// 置き換える前の文字列 (区切りの "/" を含む)
        let original: String
        /// 読み (ひらがな)。送りありは送り仮名を含む
        let yomi: String
        /// 言語モデルに渡した左文脈
        let context: String
        /// 送りありの語 ("kanJi") を辞書で変換したときの読み。候補は送り仮名を含まない。それ以外は nil
        let skkWord: RetroConversion.SKKWord?
        /// 候補。先頭が置き換えた文字列
        let candidates: [Candidate]
    }

    /// ライブ変換で▽の表示が変わる前の状態
    private struct LiveConversionUndo {
        /// 変換した読み。未確定文字列の読みは表示が変わっても同じ
        let yomi: String
        /// 変わる前に表示に使っていたライブ変換の結果。かなで表示していたときは nil
        let previous: (yomi: String, text: String)?
    }

    /// かな入力で直前に打った、濁点か半濁点が付く送り仮名
    private struct KanaOkuri {
        /// その送り仮名を打つ前の状態
        let composing: ComposingState
        /// 打った送り仮名 (ひらがな)
        let kana: String
        /// 辞書に候補がなく、濁点か半濁点が来るかもしれないので次のキーを待っているか。false なら候補を出している
        let isWaiting: Bool
    }

    /// 直前に変換候補選択から確定した内容
    private struct LastFix {
        /// 確定したときの変換候補選択状態
        let selecting: SelectingState
        /// クライアント上で確定文字列が始まる位置。
        /// 確定した直後にキャレット位置から求める。取得できないクライアントではnil
        let location: Int?
        /// クライアントに送った確定文字列
        let text: String
    }

    init(initialState: IMEState = IMEState(), inlineCandidateCount: Int = 3, enableMarkedTextWorkaround: Bool = false) {
        state = initialState
        inputMethodEvent = inputMethodEventSubject.eraseToAnyPublisher()
        candidateEvent = candidateEventSubject.removeDuplicates().eraseToAnyPublisher()
        yomiEvent = yomiEventSubject.removeDuplicates().eraseToAnyPublisher()
        nextWordEvent = nextWordEventSubject.eraseToAnyPublisher()
        self.inlineCandidateCount = inlineCandidateCount
        self.enableMarkedTextWorkaround = enableMarkedTextWorkaround
    }

    /// `Action`をハンドルした場合には`true`、しなかった場合は`false`を返す
    @MainActor func handle(_ action: Action) -> Bool {
        nextWordGeneration += 1
        romajiInFullWidth = Global.showRomajiInFullWidth
        let undo = liveConversionUndo
        liveConversionUndo = nil
        lastKeyDeletes = action.keyBind == .backspace || action.keyBind == .delete
        if action.keyBind == .backspace, let undo, revertLiveConversion(undo) {
            return true
        }
        if Global.predictNextWords {
            logger.info("キー: \(String(describing: action.keyBind), privacy: .public) 予測入力の候補 \(self.nextWords.count) 個")
        }
        if !nextWords.isEmpty, let handled = handleNextWords(action) {
            return handled
        }
        let fixedTextCountBefore = fixedTextCount
        recordComposingKey(action)
        let handled = handleAction(action)
        finishRetroConversionSelecting()
        // バックスペースなどで読みと合わなくなった打鍵は、合うように直しておく (このあとの打鍵を正しく付け足すため)。
        // 送り仮名の入力中は、送り仮名の前の打鍵を変換で打ち間違いを直すのに使うので残す
        let isTypingOkuri = if case .composing(let composing) = state.inputMethod { composing.isShift && composing.okuri != nil } else { false }
        if !isTypingOkuri {
            composingKeys = currentComposingKeys ?? ""
        }
        if !handled, case .normal = state.inputMethod, state.specialState == nil {
            updateContextForPassedEvent(action)
        }
        if fixedTextCount != fixedTextCountBefore {
            requestNextWords()
        }
        return handled
    }

    @MainActor private func handleAction(_ action: Action) -> Bool {
        if Global.kanaInput, action.event.keyCode == KeyCode.jisKana, action.event.isARepeat {
            // かなキーを押し続けても、ひらがなモードにしたり送り仮名を始めたりするのは1回だけにする
            return true
        }
        if let handled = handleKanaOkuri(action) {
            return handled
        }
        if let key = kanaInputKey(action), let handled = handleKanaInput(key, action: action.asKanaInput()) {
            return handled
        }
        switch state.inputMethod {
        case .normal:
            return handleNormal(action, specialState: state.specialState)
        case .composing(let composing):
            return handleComposing(action, composing: composing, specialState: state.specialState)
        case .selecting(let selecting):
            return handleSelecting(action, selecting: selecting, specialState: state.specialState)
        }
    }

    /// macSKKで取り扱わないキーイベントを処理するかどうかを返す
    @MainActor func handleUnhandledEvent(_ event: NSEvent) -> Bool {
        if state.specialState != nil {
            return true
        }
        switch state.inputMethod {
        case .normal:
            if event.type == .keyDown {
                // ファンクションキーなど。入力先で何が起きるかわからないので左文脈を捨てる
                contextBuffer.reset()
                clearNextWords()
            }
            return false
        case .composing(let composing) where composing.fixedWorkaroundText?.soundMarkBase != nil && !enableMarkedTextWorkaround:
            // 濁点を待っているかなは確定済みと同じなので、確定してからキーを入力先に渡す
            commitComposition()
            return handleUnhandledEvent(event)
        case .composing, .selecting:
            return true
        }
    }

    /**
     * 状態がnormalのときのhandle
     */
    @MainActor func handleNormal(_ action: Action, specialState: SpecialState?) -> Bool {
        switch action.keyBind {
        case .hiragana, .kana:
            if case .unregister = specialState {
                return true
            } else if action.keyBind == .hiragana, state.inputMode == .direct, specialState == nil,
                      Global.retroConversion, let textInput = action.textInput, retroConvert(textInput: textInput) {
                // あとから変換。変換するローマ字がなければ、これまでどおりかなモードに切り替える
                return true
            } else {
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
                if specialState != nil {
                    updateMarkedText()
                } else if enableMarkedTextWorkaround && action.keyBind != .kana {
                    // 確定文字を未確定文字列として入力するワークアラウンド
                    state.inputMethod = .composing(
                        ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: "", displayText: "[かな]")))
                    updateMarkedText()
                }
                return true
            }
        case .japanese:
            switch state.inputMode {
            case .hiragana, .katakana, .hankaku:
                // 見出し語入力へ遷移する
                state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: ""))
                updateMarkedText()
                return true
            case .eisu, .direct:
                break
            }
        case .toggleKana:
            switch state.inputMode {
            case .hiragana:
                state.inputMode = .katakana
                inputMethodEventSubject.send(.modeChanged(.katakana))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                } else if enableMarkedTextWorkaround {
                    // 確定文字を未確定文字列として入力するワークアラウンド
                    state.inputMethod = .composing(
                        ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: "", displayText: "[カナ]")))
                    updateMarkedText()
                }
                return true
            case .katakana, .hankaku:
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                } else if enableMarkedTextWorkaround {
                    // 確定文字を未確定文字列として入力するワークアラウンド
                    state.inputMethod = .composing(
                        ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: "", displayText: "[かな]")))
                    updateMarkedText()
                }
                return true
            case .eisu, .direct:
                break
            }
        case .hankakuKana:
            switch state.inputMode {
            case .hiragana, .katakana:
                state.inputMode = .hankaku
                inputMethodEventSubject.send(.modeChanged(.hankaku))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                }
                return true
            case .hankaku:
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                }
                return true
            default:
                break
            }
        case .direct:
            switch state.inputMode {
            case .hiragana, .katakana, .hankaku:
                state.inputMode = .direct
                inputMethodEventSubject.send(.modeChanged(.direct))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                } else if enableMarkedTextWorkaround {
                    // 確定文字を未確定文字列として入力するワークアラウンド
                    state.inputMethod = .composing(
                        ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: "", displayText: "[英数]")))
                    updateMarkedText()
                }
                return true
            case .eisu, .direct:
                break
            }
        case .toggleDirect:
            // 登録解除確認中はyes/noを入力する場面なのでモードを変更しない
            if case .unregister = specialState {
                return true
            }
            switch state.inputMode {
            case .hiragana, .katakana, .hankaku, .eisu:
                state.inputMode = .direct
                inputMethodEventSubject.send(.modeChanged(.direct))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                } else if enableMarkedTextWorkaround {
                    // 確定文字を未確定文字列として入力するワークアラウンド
                    state.inputMethod = .composing(
                        ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: "", displayText: "[英数]")))
                    updateMarkedText()
                }
            case .direct:
                // 切り替え前のモードは記憶せず常にひらがなに戻す (Windowsのかなキーと同じ挙動)
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                } else if enableMarkedTextWorkaround {
                    // 確定文字を未確定文字列として入力するワークアラウンド
                    state.inputMethod = .composing(
                        ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: "", displayText: "[かな]")))
                    updateMarkedText()
                }
            }
            return true
        case .zenkaku:
            switch state.inputMode {
            case .hiragana, .katakana, .hankaku:
                state.inputMode = .eisu
                inputMethodEventSubject.send(.modeChanged(.eisu))
                if specialState != nil {
                    inputMethodEventSubject.send(.markedText(currentDisplayText()))
                }
                return true
            case .eisu, .direct:
                break
            }
        case .abbrev:
            switch state.inputMode {
            case .hiragana, .katakana, .hankaku:
                state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: "", prevMode: state.inputMode))
                state.inputMode = .direct
                inputMethodEventSubject.send(.modeChanged(.direct))
                inputMethodEventSubject.send(.markedText(currentDisplayText()))
                return true
            case .eisu, .direct:
                break
            }
        case .directAbbrev:
            if state.inputMode == .direct {
                state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: "", prevMode: state.inputMode))
                state.inputMode = .direct
                inputMethodEventSubject.send(.modeChanged(.direct))
                inputMethodEventSubject.send(.markedText(currentDisplayText()))
                return true
            }
            break
        case .enter:
            if let specialState {
                if case .register(let registerState, let prev) = specialState {
                    if registerState.text.isEmpty {
                        state.inputMode = registerState.prev.mode
                        state.inputMethod = .composing(registerState.prev.composing)
                        if let last = prev.last {
                            state.specialState = .register(last, prev: prev.dropLast())
                        } else {
                            state.specialState = nil
                        }
                        updateMarkedText()
                    } else {
                        addWordToUserDict(
                            yomi: registerState.yomi,
                            okuri: registerState.okuri,
                            candidate: Candidate(registerState.text),
                            source: .registering)
                        if let last = prev.last {
                            state.specialState = .register(last, prev: prev.dropLast())
                        } else {
                            state.specialState = nil
                        }
                        if let prevMode = registerState.prev.composing.prevMode {
                            // Abbrevモードの終了時の戻り先が指定されていれば、そちらに戻る
                            if state.inputMode != prevMode {
                                state.inputMode = prevMode
                                inputMethodEventSubject.send(.modeChanged(prevMode))
                            }
                        } else {
                            let prevMode = registerState.prev.mode
                            if state.inputMode != prevMode {
                                state.inputMode = prevMode
                                inputMethodEventSubject.send(.modeChanged(prevMode))
                            }
                        }
                        if let okuri = registerState.okuri {
                            addFixedText(registerState.text + okuri)
                        } else {
                            addFixedText(registerState.text)
                        }
                    }
                    return true
                } else if case .unregister(let unregisterState, let prev) = specialState {
                    if unregisterState.text == "yes" {
                        let selecting = unregisterState.prev.selecting
                        let word = selecting.candidates[selecting.candidateIndex]
                        _ = Global.dictionary.delete(yomi: word.toMidashiString(yomi: selecting.yomi),
                                                     word: Word(word.candidateString, okuri: selecting.okuri))

                        if let prevMode = unregisterState.prev.selecting.prev.composing.prevMode {
                            // Abbrevモードの終了時の戻り先が指定されていれば、そちらに戻る
                            if state.inputMode != prevMode {
                                state.inputMode = prevMode
                                inputMethodEventSubject.send(.modeChanged(prevMode))
                            }
                        } else {
                            let prevMode = unregisterState.prev.mode
                            if state.inputMode != prevMode {
                                state.inputMode = unregisterState.prev.mode
                                inputMethodEventSubject.send(.modeChanged(prevMode))
                            }
                        }
                        state.inputMethod = .normal
                        if let prev {
                            state.specialState = .register(prev.0, prev: prev.1)
                        } else {
                            state.specialState = nil
                        }
                        updateMarkedText()
                    } else {
                        state.inputMode = unregisterState.prev.mode
                        updateCandidates(selecting: unregisterState.prev.selecting)
                        state.inputMethod = .selecting(unregisterState.prev.selecting)
                        if let prev {
                            // 登録状態から登録解除状態に行き、また登録状態に戻る
                            state.specialState = .register(prev.0, prev: prev.1)
                        } else {
                            state.specialState = nil
                        }
                        updateMarkedText()
                    }
                    return true
                }
            }
            return false
        case .backspace:
            if let specialState = state.specialState {
                // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻る（設定されている場合）
                if Global.backToSelectingFromRegistering,
                    case .register(let registerState, let prevRegisterStates) = specialState,
                    registerState.text.isEmpty
                {
                    backToSelectingFromRegister(registerState: registerState, prevRegisterStates: prevRegisterStates)
                    return true
                }
                state.specialState = specialState.dropLast()
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .tab:
            if case .register(let registerState, let prev) = state.specialState {
                if registerState.text.isEmpty, let suggestion = registerState.suggestion {
                    // 薄く出している単語登録の案を登録欄に入れる。登録は Enter で行う (手直しもできる)
                    state.specialState = .register(registerState.appendText(suggestion), prev: prev)
                    updateMarkedText()
                } else if Global.yomiCompletionByTabInRegistering, registerState.text.isEmpty {
                    state.inputMethod = .composing(registerState.prev.composing)
                    updateMarkedText()
                }
                return true
            }
            return false
        case .stickyShift:
            switch state.inputMode {
            case .hiragana, .katakana, .hankaku:
                state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: ""))
                updateMarkedText()
                return true
            case .eisu, .direct:
                break
            }
        case .cancel:
            if let specialState = state.specialState {
                switch specialState {
                case .register(let registerState, let prevRegisterStates):
                    state.inputMode = registerState.prev.mode
                    // 送り仮名がある場合は読みに結合する。例えば `Na I` という入力("な*い")をしてからキャンセルするときは
                    // `Nai` という入力をしたときの状態に戻す。
                    state.inputMethod = .composing(registerState.prev.composing.uniteOkuri())
                    if let prevRegisterState = prevRegisterStates.last {
                        state.specialState = .register(prevRegisterState, prev: prevRegisterStates.dropLast())
                    } else {
                        state.specialState = nil
                    }
                case .unregister(let unregisterState, let prev):
                    state.inputMode = unregisterState.prev.mode
                    updateCandidates(selecting: unregisterState.prev.selecting)
                    state.inputMethod = .selecting(unregisterState.prev.selecting)
                    if let prev {
                        state.specialState = .register(prev.0, prev: prev.1)
                    } else {
                        state.specialState = nil
                    }
                }
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .left:
            if let specialState = state.specialState {
                state.specialState = specialState.moveCursorLeft()
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .right:
            if let specialState = state.specialState {
                state.specialState = specialState.moveCursorRight()
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .startOfLine:
            if let specialState = state.specialState {
                state.specialState = specialState.moveCursorFirst()
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .endOfLine:
            if let specialState = state.specialState {
                state.specialState = specialState.moveCursorLast()
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .delete:
            if let specialState = state.specialState {
                state.specialState = specialState.dropForward()
                updateMarkedText()
                return true
            } else {
                return false
            }
        case .down, .up:
            if state.specialState != nil {
                return true
            } else {
                return false
            }
        case .registerPaste:
            if case .register = state.specialState {
                if let text = Pasteboard.getString() {
                    addFixedText(text)
                    return true
                } else {
                    return false
                }
            } else {
                return false
            }
        case .reconvert:
            if let textInput = action.textInput {
                if let substring = textInput.attributedSubstring(from: textInput.selectedRange()) {
                    let word = substring.string
                    // TODO: 言う などのように送り仮名つきであれば "言" で検索する (送り仮名もセットで検索したほうがいい)
                    if let yomi = Global.dictionary.reverseRefer(word) {
                        // TODO: いu などのように送り仮名つきの読みかを確認する
                        state.inputMethod = .composing(
                            ComposingState(isShift: true,
                                           text: yomi.map { String($0) },
                                           romaji: "",
                                           reconvertText: word))
                        updateMarkedText()
                    }
                }
            }
            return true
        case .kakuteiUndo:
            // 取り消せない場合も、割り当てられたキーはアプリに渡さずなにもせずに握り潰す。
            // Ctrl-BackspaceやCtrl-uのように、アプリに渡るとターミナルなどで直前の単語や
            // 行が削除されてしまうキーを割り当てられるため
            // (ターミナルによっては握り潰してもターミナル側で処理されてしまう)。
            // 文字キーを割り当てた場合も、取り消せないときにその文字が入力されるよりは何も起きないほうがよい
            _ = kakuteiUndo(action: action)
            return true
        case .eisu:
            // 何もしない (OSがIMEの切り替えはしてくれる)
            return true
        case .backwardCandidate:
            // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻る（設定されている場合）
            if Global.backToSelectingFromRegistering,
                case .register(let registerState, let prevRegisterStates) = specialState,
                registerState.text.isEmpty
            {
                backToSelectingFromRegister(registerState: registerState, prevRegisterStates: prevRegisterStates)
                return true
            }
            break
        case .space, .shiftSpace, .unregister, .toggleAndFixKana, .affix, nil:
            break
        }

        // 直接入力時かつ下線が引かれた未確定文字列がないときはなにもしない
        if state.inputMode == .direct && state.specialState == nil {
            return false
        }
        let event = action.event
        guard let input = event.charactersIgnoringModifiers else {
            return false
        }
        // 単語登録中は先頭のスペースを無視する（設定されている場合）
        if input == " ",
           case .register(let registerState, _) = specialState,
           Global.ignoreLeadingSpacesWhenRegistering,
           registerState.text.isEmpty {
            return true
        }
        if event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command) || event.modifierFlags.contains(.function) {
            // 単語登録中や登録解除中はtrueを返してなにもしない
            return state.specialState != nil
        } else {
            return handleNormalPrintable(input: input, action: action, specialState: specialState)
        }
    }

    /**
     * 確定アンドゥのために、変換候補選択から確定した内容を覚えておく。
     *
     * 確定した文字列をクライアントに送った直後に呼ぶこと。
     * 単語登録中はクライアントに文字列を送らない (登録中の文字列に追加される) ので対象外。
     *
     * - Parameter selecting: 確定したときの変換候補選択状態。補完候補から確定したときは組み立てて渡す。
     */
    @MainActor private func rememberLastFix(selecting: SelectingState, textInput: (any IMKTextInput)?) {
        let fixedText = selecting.fixedText(dropLast: false)
        guard state.specialState == nil, !fixedText.isEmpty else {
            lastFix = nil
            return
        }
        // 確定した文字列が始まる位置を覚えておく。
        // あとから読み取ってもキャレットが動いていると分からなくなるので、確定した直後に求める
        let location: Int?
        if let selectedRange = textInput?.selectedRange(), selectedRange.location != NSNotFound {
            let start = selectedRange.location - (fixedText as NSString).length
            location = start >= 0 ? start : nil
        } else {
            location = nil
        }
        // ▽の途中にカーソルを移動して確定した場合、カーソルより右の読みはすでに入力済みなので覚えない。
        // 覚えると確定アンドゥして確定し直したときやキャンセルしたときに、同じ読みが二重に入る
        lastFix = LastFix(selecting: selecting.dropRemain(), location: location, text: fixedText)
    }

    /**
     * 直前の確定を取り消して変換候補選択に戻る (確定アンドゥ)。
     *
     * ddskkの確定アンドゥ (skk-undo-kakutei) と同じく、確定した文字列を未確定文字列 (▼) に戻す。
     * 確定したときの変換候補が選択された状態で戻るので、そこからスペースで次の変換候補、
     * 前候補キーを続ければ読み (▽) まで戻れる。辞書は引き直さないので、
     * 確定時の学習で変換候補の順序が変わっていても戻したときの表示は確定前と同じになる。
     *
     * 確定した文字列がクライアントに残っているときのみ有効。後ろに続きを入力していてもよい。
     *
     * 読み (▽) まで戻ってからキャンセルすると、選択テキストの再変換 (reconvert) と同じく元の確定文字列に戻る。
     *
     * 確定済み文字列はsetMarkedTextの範囲指定で未確定文字列に置き換える。範囲指定を無視するクライアントでは
     * キャレット位置に未確定文字列が置かれてしまうが、置けたかどうかは判定しない。
     * ChromiumのWebコンテンツはキー処理が終わるまで書き込みを読み取りに反映しないため、
     * 書き込んだあとに読み直すと置けていても置けていないことになる。
     *
     * - Returns: 取り消した場合はtrue、取り消さなかった場合はfalse。
     */
    @MainActor private func kakuteiUndo(action: Action) -> Bool {
        // 単語登録中の確定はクライアントに文字列を送っていないので対象外
        guard state.specialState == nil, case .normal = state.inputMethod,
              let lastFix, let textInput = action.textInput else {
            return false
        }
        switch state.inputMode {
        case .hiragana, .katakana, .hankaku:
            break
        case .direct, .eisu:
            return false
        }
        let selectedRange = textInput.selectedRange()
        // 選択範囲があるときは再変換 (reconvert) の対象なので確定アンドゥはしない
        guard selectedRange.location != NSNotFound, selectedRange.length == 0 else {
            return false
        }
        guard let range = fixedTextRange(lastFix: lastFix, caret: selectedRange.location, textInput: textInput) else {
            return false
        }
        undoToSelecting(lastFix: lastFix, range: range)
        return true
    }

    /**
     * クライアント上で ``LastFix/text`` が占めている範囲を返す。見つからないときはnilを返す。
     *
     * 確定した直後に覚えた位置を優先し、そこに無ければキャレットの直前を見る。
     * 確定した位置より前を編集されていると覚えた位置はずれるが、その場合は何もしない
     * (ddskkが確定した位置を追い続けられるのはEmacsのマーカーがあるからで、入力メソッドからは追えない)。
     *
     * setMarkedTextの範囲指定を扱えないクライアントでは、範囲指定が無視されて画面に▼が出ないまま
     * 変換候補選択の状態になり、続けて確定すると確定文字列が二重に入ってしまう。
     * そのようなクライアントでは ``ReplacementRangeSupport`` に従って探す範囲を絞るか、見つからないことにする。
     */
    @MainActor private func fixedTextRange(lastFix: LastFix, caret: Int, textInput: any IMKTextInput) -> NSRange? {
        let length = (lastFix.text as NSString).length
        let locations: [Int?]
        switch ReplacementRangeSupport(bundleIdentifier: textInput.bundleIdentifier()) {
        case .full:
            locations = [lastFix.location, caret - length]
        case .beforeCaretOnly:
            locations = [caret - length]
        case .unsupported:
            return nil
        }
        for location in locations {
            guard let location, location >= 0 else {
                continue
            }
            let range = NSRange(location: location, length: length)
            if textInput.attributedSubstring(from: range)?.string == lastFix.text {
                return range
            }
        }
        return nil
    }

    /// クライアントがsetMarkedTextの範囲指定をどこまで扱えるか
    private enum ReplacementRangeSupport {
        /// どの範囲でも置き換えられる
        case full
        /// キャレットの直前で終わる範囲だけ置き換えられる。
        /// Terminal.appはそれ以外の範囲を指定したsetMarkedTextを無視する
        case beforeCaretOnly
        /// 範囲指定を使わない。
        /// iTerm2は未確定文字列を常にカーソル位置に描く。位置を画面のセルで数えるので全角の確定文字列は見つからないが、
        /// 半角だけの確定文字列は見つかってしまう
        /// Hyperは未確定文字列をカーソル位置に表示まではできるが、確定しても入力されない
        case unsupported

        init(bundleIdentifier: String?) {
            switch bundleIdentifier {
            case "com.apple.Terminal":
                self = .beforeCaretOnly
            case "com.googlecode.iterm2", "co.zeit.hyper":
                self = .unsupported
            default:
                self = .full
            }
        }
    }

    /**
     * 確定済み文字列を未確定文字列で置き換えて変換候補選択の状態に戻す。
     *
     * - Parameter range: クライアント上で確定済み文字列が占めている範囲。
     */
    @MainActor private func undoToSelecting(lastFix: LastFix, range: NSRange) {
        // 読みまで戻ってキャンセルしたときに元の確定文字列に戻せるよう、再変換と同じく確定文字列を持たせる
        let composing = lastFix.selecting.prev.composing.with(reconvertText: lastFix.text)
        // ddskkと同じく、確定したあとにqなどで入力モードを変えていても、ひらがな・カタカナ・半角カナは切り替えずに今のモードのまま戻す。
        // 変換候補選択からキャンセルするとprev.modeに戻るので、prev.modeも今のモードにしておく。
        // Abbrevから確定した場合はAbbrevの変換候補選択に戻し、変換を終えたら今のモードに戻るようにする
        let prev: SelectingState.PrevState
        if lastFix.selecting.prev.mode == .direct {
            prev = SelectingState.PrevState(mode: .direct, composing: composing.with(prevMode: state.inputMode))
        } else {
            prev = SelectingState.PrevState(mode: state.inputMode, composing: composing)
        }
        let selecting = SelectingState(
            prev: prev,
            yomi: lastFix.selecting.yomi,
            candidates: lastFix.selecting.candidates,
            candidateIndex: lastFix.selecting.candidateIndex,
            remain: lastFix.selecting.remain,
            completion: lastFix.selecting.completion,
        )
        state.inputMethod = .selecting(selecting)
        // .modeChangedを受けたInputControllerは空文字挿入のワークアラウンドでsetMarkedTextを呼ぶことがあり、
        // undoFixedTextの後に送ると戻した未確定文字列が上書きされるので、先に送る
        if state.inputMode != prev.mode {
            state.inputMode = prev.mode
            inputMethodEventSubject.send(.modeChanged(prev.mode))
        }
        inputMethodEventSubject.send(.undoFixedText(currentDisplayText(), replacementRange: range))
        self.lastFix = nil
        updateCandidates(selecting: selecting)
    }

    /**
     * あとから変換。英数モードで C-j を押したとき、キャレットの直前のローマ字を漢字かな交じりにして置き換える (``RetroConversion``)。
     *
     * 置き換えた直後 (キャレットが置き換えた文字列の末尾にある) にもう一度押したときは、置き換えた文字列を ▼ に戻して候補を選べるようにする。
     * 置き換えは確定アンドゥと同じく範囲を指定した書き込みなので、範囲の指定を扱えないクライアント (``ReplacementRangeSupport``) では何もしない。
     *
     * - Returns: 変換したか候補に戻したときは true。変換するものがないときは false (かなモードへの切り替えになる)
     */
    @MainActor private func retroConvert(textInput: any IMKTextInput) -> Bool {
        let selectedRange = textInput.selectedRange()
        guard selectedRange.location != NSNotFound, selectedRange.length == 0, let kanaRule = Global.kanaRule else {
            return false
        }
        switch ReplacementRangeSupport(bundleIdentifier: textInput.bundleIdentifier()) {
        case .full, .beforeCaretOnly:
            break
        case .unsupported:
            return false
        }
        let caret = selectedRange.location
        if reopenRetroConversion(textInput: textInput, caret: caret) {
            return true
        }
        let lookBehind = min(caret, RetroConversion.lookBehindLength)
        guard lookBehind > 0,
              let before = textInput.attributedSubstring(from: NSRange(location: caret - lookBehind, length: lookBehind))?.string,
              let target = RetroConversion.target(before: before, kanaRule: kanaRule, punctuation: Global.punctuation),
              let yomi = RetroConversion.kana(of: target.romaji, kanaRule: kanaRule, punctuation: Global.punctuation) else {
            return false
        }
        let context = String(target.context.suffix(Global.candidateRanker.contextLength))
        // 大文字で書いた 1 語 ("Kanji"、"kanJi") は SKK と同じく辞書で変換する (Sekka と同じ)。辞書にないときは文として変換する
        let skkWord = target.words.count == 1 ? RetroConversion.skkWord(target.romaji, kanaRule: kanaRule, punctuation: Global.punctuation) : nil
        var okuriWord: RetroConversion.SKKWord?
        var candidates: [Candidate] = []
        if let skkWord, skkWord.okuri != nil {
            candidates = retroConversionOkuriCandidates(skkWord, context: context)
            okuriWord = candidates.isEmpty ? nil : skkWord
        }
        if candidates.isEmpty {
            candidates = retroConversionCandidates(context: context, yomi: yomi, romaji: target.romaji,
                                                   dictionaryFirst: skkWord != nil)
        }
        guard let first = candidates.first else {
            return false
        }
        let text = first.word + (okuriWord?.okuriKana ?? "")
        let original = (before as NSString).substring(from: (before as NSString).length - target.length)
        let range = NSRange(location: caret - target.length, length: target.length)
        logger.info("あとから変換: \(target.length) 文字を \(text.count) 文字に置き換えます (候補 \(candidates.count) 個)")
        inputMethodEventSubject.send(.replaceText(text, replacementRange: range))
        // 辞書の候補で置き換えたときは、SKK で確定したときと同じく覚える
        addWordToUserDict(yomi: okuriWord?.midashi ?? yomi, okuri: okuriWord?.okuriKana, candidate: first)
        lastRetroConversion = LastRetroConversion(location: range.location,
                                                  text: text,
                                                  original: original,
                                                  yomi: yomi,
                                                  context: context,
                                                  skkWord: okuriWord,
                                                  candidates: candidates)
        lastFix = nil
        contextBuffer.reset()
        contextBuffer.append(target.context + text)
        return true
    }

    /**
     * あとから変換で置き換えた直後なら、置き換えた文字列を ▼ に戻して 2 番目の候補を選んだ状態にする。
     *
     * 言語モデルで文ごと変換した別の候補 (ビームサーチの上位) をここで作り、置き換えた文字列のすぐ後ろに足す
     * (eval では、置き換えた文字列が正解なのは 9 割弱、上位 4 つまで見れば 9 割 7 分)。
     * スペースで次の候補、Enter か C-j で確定、キャンセルで置き換える前の文字列に戻る。英数モードのまま。
     */
    @MainActor private func reopenRetroConversion(textInput: any IMKTextInput, caret: Int) -> Bool {
        guard let last = lastRetroConversion else {
            return false
        }
        let length = (last.text as NSString).length
        let range = NSRange(location: caret - length, length: length)
        guard range.location == last.location, textInput.attributedSubstring(from: range)?.string == last.text else {
            return false
        }
        var candidates = last.candidates
        if last.skkWord == nil, let scorer = Global.candidateRanker.scorer,
           let converted = scorer.convertCandidates(context: last.context,
                                                    yomi: last.yomi,
                                                    count: RetroConversion.candidateCount,
                                                    deadline: Date(timeIntervalSinceNow: RetroConversion.timeBudget)) {
            let extra = converted.filter { word in !candidates.contains { $0.word == word } }
            candidates.insert(contentsOf: extra.map { Candidate($0, saveToUserDict: false) }, at: min(1, candidates.count))
        }
        // 送りありは ▽ で打ったときと同じく、候補に送り仮名をひらがなで付けて表示し、選んだら送りありで覚える
        let composing = if let skkWord = last.skkWord {
            ComposingState(isShift: true, text: skkWord.stem.map { String($0) }, okuri: skkWord.okuri, romaji: "", reconvertText: last.original)
        } else {
            ComposingState(isShift: true, text: last.yomi.map { String($0) }, romaji: "", reconvertText: last.original)
        }
        let selecting = SelectingState(
            prev: SelectingState.PrevState(mode: last.skkWord == nil ? state.inputMode : .hiragana, composing: composing),
            yomi: last.skkWord?.midashi ?? last.yomi,
            candidates: candidates,
            candidateIndex: candidates.count > 1 ? 1 : 0,
            remain: nil,
            completion: false,
        )
        state.inputMethod = .selecting(selecting)
        retroConversionOriginal = last.original
        lastRetroConversion = nil
        inputMethodEventSubject.send(.undoFixedText(currentDisplayText(), replacementRange: range))
        updateCandidates(selecting: selecting)
        return true
    }

    /**
     * あとから変換の候補を作る。先頭が置き換える文字列。
     *
     * 1. 読み全体がユーザー辞書の見出しなら、前に選んだ語 (ライブ変換と同じく、SKK どおり前に選んだ語を先にする)
     * 2. 言語モデルで文ごと変換したもの (ライブ変換と同じ。読みと合わないもの、間に合わないものは使わない)
     * 3. 読み全体が辞書の見出しなら、その候補 (左文脈で並べ替える)
     * 4. ひらがな、カタカナ、置き換える前のローマ字
     *
     * 辞書にない言語モデルの変換と、ひらがな・カタカナ・ローマ字はユーザー辞書に覚えない (文を覚えてしまわないため)。
     *
     * - Parameter dictionaryFirst: 大文字で書いた 1 語 ("Kanji") のとき。SKK で変換したときと同じく、言語モデルの変換より辞書の候補を先にする
     */
    @MainActor private func retroConversionCandidates(context: String, yomi: String, romaji: String, dictionaryFirst: Bool) -> [Candidate] {
        var words: [Candidate] = []
        func append(_ candidate: Candidate) {
            if !candidate.word.isEmpty, !words.contains(where: { $0.word == candidate.word }) {
                words.append(candidate)
            }
        }
        let ranker = Global.candidateRanker
        var dictionaryCandidates = candidates(for: yomi)
        let userDictWords = Global.dictionary.refer(yomi.replacing("う゛", with: "ゔ"), option: nil).map(\.word)
        if !dictionaryCandidates.isEmpty {
            var buffer = ContextBuffer()
            buffer.append(context)
            dictionaryCandidates = ranker.rerank(dictionaryCandidates, userDictWords: Set(userDictWords), yomi: yomi, okuri: nil, context: buffer)
        }
        if let previous = userDictWords.first, let candidate = dictionaryCandidates.first(where: { $0.word == previous }) {
            append(candidate)
        }
        if dictionaryFirst {
            dictionaryCandidates.forEach(append)
        }
        if let scorer = ranker.scorer,
           let converted = scorer.convert(context: context, yomi: yomi, deadline: Date(timeIntervalSinceNow: RetroConversion.timeBudget)) {
            // 辞書にある語なら辞書の候補として出す (選べば覚える)
            append(dictionaryCandidates.first { $0.word == converted } ?? Candidate(converted, saveToUserDict: false))
        }
        dictionaryCandidates.forEach(append)
        append(Candidate(yomi, saveToUserDict: false))
        append(Candidate(yomi.toKatakana(), saveToUserDict: false))
        append(Candidate(romaji, saveToUserDict: false))
        return words
    }

    /**
     * 送りありの語 ("kanJi") のあとから変換の候補。▽ で打って変換したときと同じく辞書を引いて左文脈で並べ替え、最後に読みのひらがなを足す。
     * 候補は送り仮名を含まない。辞書に候補がなければ空 (文として変換する)。
     */
    @MainActor private func retroConversionOkuriCandidates(_ skkWord: RetroConversion.SKKWord, context: String) -> [Candidate] {
        guard let okuri = skkWord.okuriKana else { return [] }
        let option = DictReferringOption.okuri(okuri)
        let found = candidates(for: skkWord.midashi, option: option)
        guard !found.isEmpty else { return [] }
        var buffer = ContextBuffer()
        buffer.append(context)
        let userDictWords = Set(Global.dictionary.refer(skkWord.midashi.replacing("う゛", with: "ゔ"), option: option).map(\.word))
        let ranked = Global.candidateRanker.rerank(found, userDictWords: userDictWords, yomi: skkWord.stem, okuri: okuri, context: buffer)
        return ranked + (ranked.contains { $0.word == skkWord.stem } ? [] : [Candidate(skkWord.stem, saveToUserDict: false)])
    }

    /**
     * あとから変換の候補選択を抜けたときの後始末。キー処理のたびに呼ぶ。
     *
     * キャンセルや前候補で ▼ から ▽ に戻ったときは、▽ の読みにはせず置き換える前の文字列に戻す。
     */
    @MainActor private func finishRetroConversionSelecting() {
        guard let original = retroConversionOriginal else { return }
        switch state.inputMethod {
        case .selecting:
            return
        case .composing:
            // 候補選択の前のモード (送りありは表示のためにひらがなモードにしている) に戻ったので、英数モードに戻す
            state.inputMethod = .normal
            state.inputMode = .direct
            retroConversionOriginal = nil
            updateCandidates(selecting: nil)
            addFixedText(original)
        case .normal:
            retroConversionOriginal = nil
        }
    }

    /**
     * 状態がnormalのときのprintableイベントのhandle
     *
     * - Parameters:
     *   - input: ``Action/KeyEvent/printable(_:)`` の引数であるcharacterIgnoringModifiersな文字列
     *   - specialState: 単語登録モードや単語登録解除モード
     */
    @MainActor func handleNormalPrintable(input: String, action: Action, specialState: SpecialState?) -> Bool {
        switch state.inputMode {
        case .hiragana, .katakana, .hankaku:
            if Global.kanaRule.isPrefix(input, modifierFlags: action.event.modifierFlags, treatAsAlphabet: action.treatAsAlphabet) {
                let result = Global.kanaRule.convert(input, punctuation: Global.punctuation)
                if let moji = result.kakutei {
                    if action.shiftIsPressed() {
                        state.inputMethod = .composing(
                            ComposingState(isShift: true, text: moji.kana.map { String($0) }, romaji: result.input))
                        updateMarkedText()
                    } else if enableMarkedTextWorkaround {
                        // 確定文字を未確定文字列として入力するワークアラウンド
                        let text = moji.string(for: state.inputMode)
                        state.inputMethod = .composing(
                            ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: text, displayText: text)))
                        updateMarkedText()
                    } else {
                        addFixedCharacter(moji.string(for: state.inputMode), specialState: specialState)
                    }
                } else {
                    state.inputMethod = .composing(
                        ComposingState(isShift: action.shiftIsPressed(), text: [], okuri: nil, romaji: input))
                    updateMarkedText()
                }
            } else {
                // Option-Shift-2のような入力のときには€が入力されるようにする
                if let characters = action.characters() {
                    // lowercaseMapにエントリがある場合はエントリの方のキーが入力されたと見做す
                    if let mappedEvent = Global.kanaRule.convertKeyEvent(action.event) {
                        return handleNormal(
                            Action(keyBind: Global.keyBindingAction(event: mappedEvent, inputMode: state.inputMode, inputMethod: state.inputMethod),
                                   event: mappedEvent,
                                   textInput: action.textInput,
                                   treatAsAlphabet: true),
                            specialState: specialState)
                    }
                    let result = Global.kanaRule.convert(characters, punctuation: Global.punctuation)
                    if let moji = result.kakutei {
                        if action.shiftIsPressed() && moji.kana.isHiragana {
                            state.inputMethod = .composing(
                                ComposingState(isShift: true, text: moji.kana.map { String($0) }, romaji: result.input))
                            updateMarkedText()
                        } else {
                            let text = moji.string(for: state.inputMode)
                            if enableMarkedTextWorkaround && specialState == nil && text != characters {
                                // 全角にした記号や数字も、確定文字を未確定文字列として入力するワークアラウンドの対象にする
                                state.inputMethod = .composing(
                                    ComposingState(isShift: false, text: [], romaji: "", fixedWorkaroundText: FixedWorkaroundText(text: text, displayText: text)))
                                updateMarkedText()
                            } else {
                                addFixedCharacter(text, specialState: specialState)
                            }
                        }
                    } else {
                        addFixedCharacter(characters, specialState: specialState)
                    }
                }
            }
            return true
        case .eisu:
            if let characters = action.characters() {
                addFixedCharacter(characters.toZenkaku(), specialState: specialState)
            } else {
                logger.error("Can not find printable characters in keyEvent")
                return false
            }
            return true
        case .direct:
            if let characters = action.characters() {
                addFixedText(characters)
            } else {
                logger.error("Can not find printable characters in keyEvent")
                return false
            }
            return true
        }
    }

    @MainActor func handleComposing(_ action: Action, composing: ComposingState, specialState: SpecialState?) -> Bool {
        let isShift = composing.isShift
        let text = composing.text
        let okuri = composing.okuri
        let romaji = composing.romaji
        let event = action.event
        let input = event.charactersIgnoringModifiers
        let converted: Romaji.ConvertedMoji?

        if let fixedWorkaroundText = composing.fixedWorkaroundText, fixedWorkaroundText.soundMarkBase != nil,
           action.keyBind == .backspace, specialState == nil {
            // かな入力で濁点を待っているかなは、まだ確定していないので取り消すだけでよい
            state.inputMethod = .normal
            updateMarkedText()
            return true
        }

        if let fixedWorkaroundText = composing.fixedWorkaroundText, specialState == nil,
           fixedWorkaroundText.fixesImmediately || (fixedWorkaroundText.soundMarkBase != nil && !enableMarkedTextWorkaround) {
            // すぐに確定するはずの文字 (fixesCharacterThroughMarkedText) を確定する前に次のキーが来たか、
            // かな入力で濁点を待っているかなのあとに、かな以外のキーが来た。
            // 先に確定して、次のキーは未確定文字列がないときと同じように処理する (Enterも横取りしない)
            addFixedText(fixedWorkaroundText.text)
            state.inputMethod = .normal
            let keyBind = Global.keyBindingAction(event: event, inputMode: state.inputMode, inputMethod: .normal)
            return handleNormal(action.with(keyBind: keyBind), specialState: nil)
        }

        // xterm.jsを利用したアプリでaiueoなどの1文字で確定するひらがなが入力できなかったり、
        // qやlのモード変更でそのまま入力されてしまう問題のワークアラウンド。
        // すでにmarkedTextがあるときは問題が起きないため、specialStateはnilじゃなければならない
        // (specialStateがあるときはfixedWorkaroundTextを使ってはいけない)
        if let fixedWorkaroundText = composing.fixedWorkaroundText, enableMarkedTextWorkaround && specialState == nil {
            addFixedText(fixedWorkaroundText.text)
            state.inputMethod = .normal
            if case .enter = action.keyBind {
                // Enterキーは単に未確定文字列の確定として使用する
                return true
            } else {
                let keyBind = Global.keyBindingAction(event: event, inputMode: .hiragana, inputMethod: .normal)
                let newAction = action.with(keyBind: keyBind)
                return handleNormal(newAction, specialState: nil)
            }
        }

        // ローマ字かな変換ルールで変換できる場合、そちらを優先する ("z " で全角スペース、"zl" で右矢印など)
        // Controlが押されているときは変換しない (s + Ctrl-a だと "さ" にはせずCtrl-aを優先する)
        // Optionが押されていても無視するようにしている (そちらのほうがうれしい人が多いかな程度の消極的理由)
        if action.keyBind == nil && (event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command)) {
            return true
        } else if let input, !event.modifierFlags.contains(.control) {
            if case .candidates(let candidateWords) = completion, let candidate = candidateWords.first, let original = candidate.original {
                /// 補完候補から確定したときに確定アンドゥで戻る変換候補選択状態。Tabキーで補完候補を選択したときと同じ状態にする
                func completionSelecting(candidateIndex: Int) -> SelectingState {
                    let trimmedComposing = composing.trim(kanaRule: Global.kanaRule)
                    return SelectingState(
                        prev: SelectingState.PrevState(mode: state.inputMode, composing: trimmedComposing),
                        yomi: trimmedComposing.yomi(for: state.inputMode, kanaRule: Global.kanaRule),
                        candidates: candidateWords,
                        candidateIndex: candidateIndex,
                        remain: nil,
                        completion: true,
                    )
                }
                // 補完候補が変換候補であり、fixedCompletionByPeriodが有効で、ピリオドキーが入力された場合先頭の補完候補で確定する。
                // ただしライブ変換中は▽にライブ変換の結果を出していて補完候補は見えないので、補完候補では確定しない
                // (表示と違う語が確定してしまう)。句読点で確定する設定でピリオドキーが句読点になるときも、
                // そちら (表示どおりに確定して句読点を入れる) を優先する
                if input == "." && !event.modifierFlags.contains(.shift) && fixesCompletionByPeriod(composing: composing, specialState: specialState) {
                    let selecting = completionSelecting(candidateIndex: 0)
                    addWordToUserDict(yomi: original.midashi,  okuri: nil, candidate: candidate)
                    state.inputMethod = .normal
                    addFixedText(candidate.word)
                    rememberLastFix(selecting: selecting, textInput: action.textInput)
                    return true
                }
                // 補完候補が表示されてから一定時間経過後に確定キーが押された場合は補完候補で確定する
                // 変換候補の選択と同じく、Shiftを押しながらの入力 (Shift-1の"!"や送り仮名の開始) は選択に使わない
                if let displayedAt = completionSetAt,
                   displayedAt.timeIntervalSinceNow <= -Global.completionConfirmationTimeLimit,
                   !event.modifierFlags.contains(.shift),
                   let first = input.lowercased().first,
                   let index = Global.selectCandidateKeys.firstIndex(of: first), index < candidateWords.count, index < Global.displayCandidateCount {
                    let candidate = candidateWords[index]
                    let selecting = completionSelecting(candidateIndex: index)
                    if let original = candidate.original {
                        addWordToUserDict(yomi: original.midashi, okuri: nil, candidate: candidate)
                    }
                    completion = nil
                    state.inputMethod = .normal
                    addFixedText(candidate.word)
                    rememberLastFix(selecting: selecting, textInput: action.textInput)
                    return true
                }
            }
            if !input.isAlphabet, let characters = action.characters() {
                converted = useKanaRuleIfPresent(inputMode: state.inputMode, romaji: romaji, input: characters)
            } else {
                converted = useKanaRuleIfPresent(inputMode: state.inputMode, romaji: romaji, input: input)
            }
        } else {
            converted = nil
        }
        if let input, let converted {
            return handleComposingPrintable(
                input: input,
                converted: converted,
                action: action,
                composing: composing,
                specialState: specialState)
        }

        func updateModeIfPrevModeExists() {
            if let prevMode = composing.prevMode {
                state.inputMode = prevMode
                inputMethodEventSubject.send(.modeChanged(prevMode))
            }
        }

        switch action.keyBind {
        case .hiragana:
            if let converted, converted.kakutei != nil {
                break
            }
            fallthrough
        case .enter:
            // 未確定ローマ字はn以外は入力されずに削除される. nだけは"ん"として変換する
            state.inputMethod = .normal
            // ライブ変換を表示しているときは表示どおりに確定する。先頭の漢字の部分はユーザー辞書に登録する
            // 送り仮名の入力中は、通常の確定と同じく送り仮名を捨てて読みの部分を確定する
            if let live = liveConversionText(composing: composing) {
                // 未確定ローマ字は通常の確定と同じく n だけ「ん」にする
                let n = composing.romaji == "n" ? "ん" : ""
                addLiveConversionToUserDict(text: live + n, yomi: composing.text.joined() + n)
                addFixedText(live + n)
            } else {
                addFixedText(composing.string(for: state.inputMode, kanaRule: Global.kanaRule))
            }
            liveConversion = nil
            updateModeIfPrevModeExists()
            if action.keyBind == .enter && Global.enterNewLine {
                return handle(action)
            }
            return true
        case .toggleAndFixKana:
            if text.isEmpty {
                // 入力中ローマ字を今のモードで確定してからモードを変更する
                switch state.inputMode {
                case .hiragana:
                    state.inputMethod = .normal
                    addFixedText(composing.string(for: state.inputMode, kanaRule: Global.kanaRule))
                    state.inputMode = .katakana
                    inputMethodEventSubject.send(.modeChanged(.katakana))
                    return true
                case .katakana, .hankaku:
                    state.inputMethod = .normal
                    addFixedText(composing.string(for: state.inputMode, kanaRule: Global.kanaRule))
                    state.inputMode = .hiragana
                    inputMethodEventSubject.send(.modeChanged(.hiragana))
                    return true
                case .eisu, .direct:
                    break
                }
            } else if okuri == nil {
                // ひらがな入力中ならカタカナ、カタカナ入力中ならひらがな、半角カタカナ入力中なら全角カタカナで確定する。
                // 未確定ローマ字はn以外は入力されずに削除される. nだけは"ん"が入力されているとする
                state.inputMethod = .normal
                switch state.inputMode {
                case .hiragana:
                    let fixedText = composing.string(for: .katakana, kanaRule: Global.kanaRule)
                    if Global.registerKatakana {
                        let yomi = composing.string(for: .hiragana, kanaRule: Global.kanaRule).toHankakuDigits()
                        addWordToUserDict(yomi: yomi, okuri: nil, candidate: Candidate(fixedText))
                    }
                    addFixedText(fixedText)
                    return true
                case .hankaku:
                    addFixedText(composing.string(for: .katakana, kanaRule: Global.kanaRule))
                    return true
                case .katakana:
                    addFixedText(composing.string(for: .hiragana, kanaRule: Global.kanaRule))
                    return true
                case .direct:
                    // 普通に入力させる
                    break
                default:
                    fatalError("inputMode=\(state.inputMode), handleComposingでqが入力された")
                }
            } else {
                // 送り仮名があるときはローマ字部分をリセットする
                state.inputMethod = .composing(ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                updateMarkedText()
                return true
            }
        case .hankakuKana:
            if okuri == nil {
                if case .direct = state.inputMode {
                    // 全角英数で確定する
                    state.inputMethod = .normal
                    addFixedText(text.map { $0.toZenkaku() }.joined())
                    // TODO: AquaSKKはAbbrevに入る前のモードに戻しているのでそれに合わせる?
                    state.inputMode = .hiragana
                    inputMethodEventSubject.send(.modeChanged(.hiragana))
                } else {
                    // 半角カタカナで確定する。
                    state.inputMethod = .normal
                    addFixedText(composing.string(for: .hankaku, kanaRule: nil))
                }
                return true
            } else {
                // 送り仮名があるときはなにもしない
                return true
            }
        case .toggleDirect:
            // 送り仮名の有無にかかわらず、未確定文字列を現在のモードで確定してからnormalと同じ処理をする。
            // .directと違って送り仮名があるときもモードを切り替える。
            // 修飾キー付きのキーを押してモードが切り替わらずアプリ側にキーが渡るのはトグルキーとして不自然なため。
            // composing.string(for:)はinputMode == .eisuを想定していないため、composingでinputMode == .eisuになることはない前提。
            // Abbrev中 (inputMode == .directでcomposing) はprevModeに戻してからトグルを評価するので、
            // 候補選択中に押した場合 (handleSelectingのfixCurrentSelect) と同じ結果になる。
            state.inputMethod = .normal
            addFixedText(composing.string(for: state.inputMode, kanaRule: Global.kanaRule))
            updateModeIfPrevModeExists()
            return handleNormal(action, specialState: specialState)
        case .direct, .zenkaku:
            // 入力済みを確定してからlを打ったのと同じ処理をする
            if okuri == nil {
                switch state.inputMode {
                case .hiragana, .katakana, .hankaku:
                    state.inputMethod = .normal
                    addFixedText(composing.string(for: state.inputMode, kanaRule: Global.kanaRule))
                    return handleNormal(action, specialState: specialState)
                case .direct:
                    // 普通にlを入力させる
                    break
                default:
                    fatalError("inputMode=\(state.inputMode), handleComposingでlが入力された")
                }
            } else {
                // 送り仮名があるときはローマ字部分をリセットする
                state.inputMethod = .composing(
                    ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                return false
            }
        case .japanese:
            if okuri == nil {
                // AquaSKKの挙動に合わせて送り無視で確定、次の入力へ進む
                switch state.inputMode {
                case .hiragana:
                    if !text.isEmpty {
                        addFixedText(text.joined())
                        state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: ""))
                        updateMarkedText()
                    }
                    return true
                case .katakana, .hankaku:
                    if !text.isEmpty {
                        addFixedText(text.map { $0.toKatakana() }.joined())
                        state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: ""))
                        updateMarkedText()
                    }
                    return true
                case .direct:
                    break
                default:
                    // FIXME: KeyBindにdebugDescriptionを実装したい
                    fatalError("inputMode=\(state.inputMode), handleComposingでShift-Qが入力された")
                }
            } else {
                // 送り仮名があるときはローマ字部分をリセットする
                state.inputMethod = .composing(
                    ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                updateMarkedText()
                return true
            }
            break
        case .backspace:
            if let newComposingState = composing.dropLast() {
                state.inputMethod = .composing(newComposingState)
            } else {
                state.inputMethod = .normal
                updateModeIfPrevModeExists()
            }
            updateMarkedText()
            return true
        case .space:
            // "z " のようなスペースを使ったローマ字変換ルールがある場合は漢字変換よりも優先する
            if let converted, let input {
                return handleComposingPrintable(
                    input: input,
                    converted: converted,
                    action: action,
                    composing: composing,
                    specialState: specialState
                )
            }
            if text.isEmpty {
                // 未確定ローマ字はn以外は入力されずに削除される. nだけは"ん"として変換する
                let fixedText = composing.string(for: state.inputMode, kanaRule: Global.kanaRule)
                addFixedText(fixedText + " ")
                state.inputMethod = .normal
                updateModeIfPrevModeExists()
                return true
            } else if composing.cursor == 0 {
                state.inputMethod = .normal
                updateMarkedText()
                return true
            } else {
                if state.inputMode != .direct {
                    return handleComposingStartConvert(action, composing: composing.trim(kanaRule: Global.kanaRule), specialState: specialState)
                } else {
                    return handleComposingStartConvert(action, composing: composing, specialState: specialState)
                }
            }
        case .shiftSpace:
            // 補完が読みのときは変換開始する。そうじゃないときはなにもしない
            // NOTE: 補完が変換候補のときはシフトをうっかり押しちゃっただけのspaceと同じ挙動でもいいかも?
            if case .yomi(let yomis, let yomiIndex) = completion, 0 <= yomiIndex && yomiIndex < yomis.count {
                // 最初の読みで変換開始
                let yomi = yomis[yomiIndex]
                let newText = yomi.map({ String($0) })
                let completionState = ComposingState(isShift: true,
                                                     text: newText,
                                                     okuri: nil,
                                                     romaji: "",
                                                     cursor: nil,
                                                     prevMode: composing.prevMode)
                return handleComposingStartConvert(action, composing: completionState, specialState: specialState)
            }
            return true
        case .tab:
            // FIXME: この記号がローマ字に含まれていることも考慮するべき?
            if case .yomi(let yomis, let yomiIndex) = completion {
                if action.shiftIsPressed() {
                    if yomiIndex > 1 {
                        let yomi = yomis[yomiIndex - 2]
                        let newText = yomi.map({ String($0) })
                        state.inputMethod = .composing(ComposingState(isShift: composing.isShift,
                                                                      text: newText,
                                                                      okuri: nil,
                                                                      romaji: "",
                                                                      cursor: nil,
                                                                      prevMode: composing.prevMode))
                        let nextYomiCompletion = yomis[yomiIndex - 1]
                        self.completion = .yomi(yomis, yomiIndex - 1)
                        updateMarkedText(nextCompletion: nextYomiCompletion)
                    } else {
                        // 補完候補の先頭だったらなにもしない
                        return true
                    }
                } else {
                    if yomiIndex < yomis.count {
                        // カーソル位置に関わらずカーソル位置はリセットされる
                        let yomi = yomis[yomiIndex]
                        let newText = yomi.map({ String($0) })
                        state.inputMethod = .composing(ComposingState(isShift: composing.isShift,
                                                                      text: newText,
                                                                      okuri: nil,
                                                                      romaji: "",
                                                                      cursor: nil,
                                                                      prevMode: composing.prevMode))
                        let nextYomiCompletion = yomiIndex + 1 < yomis.count ? yomis[yomiIndex + 1] : ""
                        self.completion = .yomi(yomis, yomiIndex + 1)
                        updateMarkedText(nextCompletion: nextYomiCompletion)
                    } else {
                        // 補完候補の終端だったらなにもしない
                        return true
                    }
                }
            } else if case .candidates(let candidateWords) = completion {
                selectCompletionCandidate(candidateWords, index: 0, composing: composing)
            }
            return true
        case .stickyShift:
            if state.inputMode == .direct {
                break
            }

            // "k;"のようなセミコロンを使ったルールがある場合はそれを優先させる
            if let input, let converted = useKanaRuleIfPresent(inputMode: state.inputMode, romaji: romaji, input: input) {
                return handleComposingPrintable(
                    input: input,
                    converted: converted,
                    action: action,
                    composing: composing,
                    specialState: specialState
                )
            }

            if okuri != nil {
                // 送り仮名入力中は無視する
                // AquaSKKは送り仮名の末尾に"；"をつけて変換処理もしくは単語登録に遷移
                return true
            } else {
                // 空文字列のときはAquaSKKと同様に全角で入力、それ以外のときは送り仮名モードへ
                // NOTE: 空文字列のときは無視する、でもいいかも?
                if text.isEmpty && Global.kanaInput {
                    // かなキーと Option-; には打つ文字がないので、▽のまま何もしない
                    return true
                } else if text.isEmpty {
                    state.inputMethod = .normal
                    if let characters = action.characters() {
                        addFixedText(characters.toZenkaku())
                    }
                } else {
                    // ローマ字がnのときは「ん」と確定する
                    if romaji == "n" {
                        state.inputMethod = .composing(
                            ComposingState(isShift: true,
                                           text: text + [Romaji.n.kana],
                                           okuri: [],
                                           romaji: ""))
                    } else {
                        state.inputMethod = .composing(
                            ComposingState(isShift: true,
                                           text: text,
                                           okuri: [],
                                           romaji: romaji))
                    }
                    updateMarkedText()
                }
                return true
            }
        case .cancel:
            if text.isEmpty || romaji.isEmpty {
                // 下線テキストをリセットする
                state.inputMethod = .normal
                let fixedText: String
                if let reconvertText = composing.reconvertText {
                    fixedText = reconvertText
                } else if !isShift {
                    // `n` だけ入力した状態でESC押したときは `ん` を確定させる。Shiftが押されているときは確定させない
                    fixedText = composing.string(for: state.inputMode, kanaRule: Global.kanaRule)
                } else {
                    fixedText = ""
                }
                addFixedText(fixedText)
                updateModeIfPrevModeExists()
                return true
            }
            state.inputMethod = .composing(ComposingState(isShift: isShift, text: text, okuri: nil, romaji: ""))
            updateMarkedText()
            return true
        case .left:
            if okuri == nil { // 一度変換候補選択に遷移してからキャンセルで戻ると送り仮名ありになっている
                if romaji.isEmpty {
                    state.inputMethod = .composing(composing.moveCursorLeft())
                } else if text.isEmpty {
                    // 未確定ローマ字しかないときは入力前に戻す (.cancelと同じ)
                    // AquaSKKとほぼ同じだがAquaSKKはカーソル移動も機能するのでreturn falseになってそう
                    state.inputMethod = .normal
                } else {
                    // 未確定ローマ字があるときはローマ字を消す (AquaSKKと同じ)
                    state.inputMethod = .composing(ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                }
                updateMarkedText()
            }
            return true
        case .right:
            if okuri == nil { // 一度変換候補選択に遷移してからキャンセルで戻ると送り仮名ありになっている
                if romaji.isEmpty {
                    state.inputMethod = .composing(composing.moveCursorRight())
                } else if text.isEmpty {
                    // 未確定ローマ字しかないときは入力前に戻す (.cancelと同じ)
                    // AquaSKKとほぼ同じだがAquaSKKはカーソル移動も機能するのでreturn falseになってそう
                    state.inputMethod = .normal
                } else {
                    state.inputMethod = .composing(ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                }
                updateMarkedText()
            }
            return true
        case .startOfLine:
            if okuri == nil { // 一度変換候補選択に遷移してからキャンセルで戻ると送り仮名ありになっている
                if romaji.isEmpty {
                    state.inputMethod = .composing(composing.moveCursorFirst())
                } else if text.isEmpty {
                    // 未確定ローマ字しかないときは入力前に戻す (.cancelと同じ)
                    // AquaSKKとほぼ同じだがAquaSKKはカーソル移動も機能するのでreturn falseになってそう
                    state.inputMethod = .normal
                } else {
                    // 未確定ローマ字があるときはローマ字を消す (AquaSKKと同じ)
                    state.inputMethod = .composing(ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                }
                updateMarkedText()
            }
            return true
        case .endOfLine:
            if okuri == nil { // 一度変換候補選択に遷移してからキャンセルで戻ると送り仮名ありになっている
                if romaji.isEmpty {
                    state.inputMethod = .composing(composing.moveCursorLast())
                } else if text.isEmpty {
                    // 未確定ローマ字しかないときは入力前に戻す (.cancelと同じ)
                    // AquaSKKとほぼ同じだがAquaSKKはカーソル移動も機能するのでreturn falseになってそう
                    state.inputMethod = .normal
                } else {
                    state.inputMethod = .composing(ComposingState(isShift: isShift, text: text, okuri: okuri, romaji: ""))
                }
                updateMarkedText()
            }
            return true
        case .delete:
            if composing.cursor != nil {
                state.inputMethod = .composing(composing.dropForward())
                updateMarkedText()
            }
            return true
        case .affix:
            if state.inputMode == .direct {
                break
            } else if composing.text.isEmpty && Global.kanaInput {
                // かな入力では Option を押しながら打つので、打った文字は ">" ではない
                state.inputMethod = .composing(composing.resetRomaji().appendText(Romaji.Moji(firstRomaji: "", kana: ">")))
                updateMarkedText()
                return true
            } else if composing.text.isEmpty {
                // 接尾辞の入力開始として扱う。見出し語の一部なので、記号を全角で入力する設定でも半角のままにする
                let converted = Global.kanaRule.convert(romaji + ">", punctuation: Global.punctuation.with(fullWidthSymbols: false))
                return handleComposingPrintable(
                    input: ">",
                    converted: converted,
                    action: action,
                    composing: composing,
                    specialState: specialState)
            } else {
                // 接頭辞が入力されたものとして ">" より前で変換を開始する
                let newComposing = composing.trim(kanaRule: Global.kanaRule).appendText(Romaji.Moji(firstRomaji: "", kana: ">"))
                return handleComposingStartConvert(action, composing: newComposing, specialState: specialState)
            }
        case .up, .down:
            // 動的補完 (変換候補の補完) のパネルが出ているときは、上下キーでも選び始める。下は先頭から、上は末尾から
            if case .candidates(let candidateWords) = completion, !candidateWords.isEmpty {
                selectCompletionCandidate(candidateWords,
                                          index: action.keyBind == .up ? candidateWords.count - 1 : 0,
                                          composing: composing)
            }
            return true
        case .registerPaste, .eisu, .kana, .toggleKana, .reconvert:
            return true
        case .abbrev, .directAbbrev, .unregister, .backwardCandidate, .kakuteiUndo, .none:
            break
        }

        if let input {
            let converted: Romaji.ConvertedMoji
            if !input.isAlphabet, let characters = action.characters() {
                converted = Global.kanaRule.convert(romaji + characters, punctuation: Global.punctuation)
            } else {
                converted = Global.kanaRule.convert(romaji + input, punctuation: Global.punctuation)
            }

            return handleComposingPrintable(
                input: input,
                converted: converted,
                action: action,
                composing: composing,
                specialState: specialState)
        } else {
            return false
        }
    }

    /**
     * 状態がcomposingのときのprintableイベントのhandle
     *
     * - Parameters:
     *   - input: NSEvent.characterIgnoringModifiersと同等
     *   - converted: ローマ字変換結果
     *   - action: キー入力
     *   - composing: 現在の状態
     *   - specialState: 単語登録モードや単語登録解除モード
     */
    @MainActor func handleComposingPrintable(
        input: String, converted: Romaji.ConvertedMoji, action: Action, composing: ComposingState,
        specialState: SpecialState?
    ) -> Bool {
        let isShift = composing.isShift
        let text = composing.text
        let okuri = composing.okuri

        switch state.inputMode {
        case .hiragana, .katakana, .hankaku:
            // ローマ字が確定してresult.inputがない
            // StickyShiftでokuriが[]になっている、またはShift押しながら入力した
            if let moji = converted.kakutei {
                if converted.input.isEmpty {
                    // いまの入力が送り仮名とならないことを判定
                    // まだ読み部分が空ならば常に送り仮名ではない
                    // シフトを押しながら入力した文字がアルファベットじゃないなら送り仮名ではない (記号なので)
                    // 未確定文字列の先頭にカーソルがあるときはシフト押していてもいなくても送り仮名ではない
                    if text.isEmpty || (okuri == nil && !(action.shiftIsPressed() && moji.kana.isHiragana)) || composing.cursor == 0 {
                        if isShift || (action.shiftIsPressed() && moji.kana.isHiragana) {
                            // シフトを押しながら入力し、`gq,が<okuri>い` のように送り仮名ありのルールを含んでいる場合は送り仮名あり
                            if let ruleOkuri = Global.kanaRule.okuriTable[composing.romaji + input], action.shiftIsPressed() {
                                // <okuri> ルール + シフトあり
                                let yomi = String(moji.kana.dropLast(ruleOkuri.kana.count))
                                if text.isEmpty && !isShift {
                                    // 通常モードから <okuri> ルール + シフトあり → かなを確定出力し okuri かなを読みとして composing 開始
                                    addFixedText(Romaji.Moji(firstRomaji: moji.firstRomaji, kana: yomi).string(for: state.inputMode))
                                    state.inputMethod = .composing(
                                        ComposingState(isShift: true, text: ruleOkuri.kana.map { String($0) }, romaji: ""))
                                    updateMarkedText()
                                    return true
                                }
                                // composingモードから <okuri> ルール + シフトあり → 辞書変換起動
                                let convertComposing = ComposingState(isShift: true,
                                                                      text: composing.text + [yomi],
                                                                      okuri: [ruleOkuri],
                                                                      romaji: "")
                                return handleComposingStartConvert(action, composing: convertComposing, specialState: specialState)
                            }
                            if fixComposingByPunctuation(moji, composing: composing, specialState: specialState) {
                                return true
                            }
                            state.inputMethod = .composing(composing.appendText(moji).resetRomaji().with(isShift: true))
                        } else {
                            state.inputMethod = .normal
                            addFixedText(moji.string(for: state.inputMode))
                            return true
                        }
                    } else if okuri != nil && Global.punctuation.fullWidthSymbol(moji.firstRomaji) == moji.kana {
                        // 記号と数字は送り仮名にならないので、半角のときと同じく入力しなかった扱いとする
                        return true
                    } else {
                        // 送り仮名が1文字以上確定した時点で変換を開始する
                        // 変換候補がないときは辞書登録へ
                        // カーソル位置がnilじゃないときはその前までで変換を試みる
                        // 自動送り仮名検出かつ <okuri> ルールがある場合のみ自動分割
                        if okuri == nil, let ruleOkuri = Global.kanaRule.okuriTable[composing.romaji + input] {
                            // <okuri> ルール: kana から okuri を除いた部分をよみに追加し ruleOkuri を送り仮名として変換開始
                            // カーソルがある場合はカーソル位置に挿入してカーソルを進める
                            let yomi = String(moji.kana.dropLast(ruleOkuri.kana.count))
                            let yomiMojis = yomi.map { String($0) }
                            let newText: [String]
                            if let cursor = composing.cursor {
                                newText = Array(composing.text[0..<cursor]) + yomiMojis + Array(composing.text[cursor...])
                            } else {
                                newText = composing.text + yomiMojis
                            }
                            let newComposing = ComposingState(isShift: true,
                                                              text: newText,
                                                              okuri: [ruleOkuri],
                                                              romaji: "",
                                                              cursor: composing.cursor.map({ $0 + yomi.count }))
                            return handleComposingStartConvert(action, composing: newComposing, specialState: specialState)
                        }
                        let newComposing = ComposingState(isShift: true,
                                                          text: composing.text,
                                                          okuri: (okuri ?? []) + [moji],
                                                          romaji: "",
                                                          cursor: composing.cursor)
                        return handleComposingStartConvert(action, composing: newComposing, specialState: specialState)
                    }
                } else {  // !converted.input.isEmpty
                    // n + 母音以外を入力して「ん」が確定したときや同一の子音を連続入力して促音が確定したときなど
                    if isShift {
                        let newComposingState: ComposingState
                        if let okuri {
                            newComposingState = ComposingState(isShift: true,
                                                               text: text,
                                                               okuri: okuri + [moji],
                                                               romaji: converted.input)
                        } else {
                            // シフトを押しながら入力した文字がアルファベットじゃないなら送り仮名ではない (記号なので)。
                            // 「▽なn」のあとに Shift-/ の "?" を打ったときに、送り仮名を始めて変換してしまわない (llmskk)
                            let startsOkuri = action.shiftIsPressed() && (converted.input.isAlphabet || action.treatAsAlphabet)
                            newComposingState = ComposingState(isShift: true,
                                                               text: composing.subText() + [moji.kana] + (composing.remain() ?? []),
                                                               okuri: startsOkuri ? [] : nil,
                                                               romaji: converted.input,
                                                               cursor: composing.cursor.map { $0 + 1 })
                        }
                        if let inputConverted = useKanaRuleIfPresent(inputMode: state.inputMode, romaji: converted.input, input: "") {
                            return handleComposingPrintable(input: inputConverted.input,
                                                            converted: inputConverted,
                                                            action: action,
                                                            composing: newComposingState,
                                                            specialState: specialState)
                        } else if fixComposingByPunctuation(Romaji.Moji(firstRomaji: converted.input, kana: converted.input),
                                                            composing: newComposingState.resetRomaji(),
                                                            specialState: specialState) {
                            // 句読点で確定する設定で、「▽なn」のあとにローマ字かな変換ルールにない "?" "!" を打ったとき (llmskk)。
                            // 「ん」まで表示どおりに確定して "?" "!" を入れる
                            return true
                        } else {
                            state.inputMethod = .composing(newComposingState)
                        }
                    } else {
                        addFixedText(moji.string(for: state.inputMode))
                        state.inputMethod = .normal
                        return handleNormalPrintable(input: converted.input, action: action, specialState: specialState)
                    }
                }
                updateMarkedText()
            } else if Global.kanaRule.isPrefix(input, modifierFlags: action.event.modifierFlags, treatAsAlphabet: action.treatAsAlphabet) {
                // ローマ字の一部が入力された場合
                // シフトが押されているかどうかで送り仮名入力かそうでないかに分岐
                if !text.isEmpty && okuri == nil && action.shiftIsPressed() && composing.cursor != 0 {
                    state.inputMethod = .composing(
                        ComposingState(isShift: isShift,
                                       text: text,
                                       okuri: [],
                                       romaji: converted.input,
                                       cursor: composing.cursor))
                } else {
                    state.inputMethod = .composing(
                        ComposingState(isShift: isShift,
                                       text: text,
                                       okuri: okuri,
                                       romaji: converted.input,
                                       cursor: composing.cursor))
                }
                updateMarkedText()
            } else {
                // lowercaseMapにエントリがある場合はエントリの方のキーが入力されたと見做す
                if let mappedEvent = Global.kanaRule.convertKeyEvent(action.event) {
                    return handleComposing(
                        Action(keyBind: Global.keyBindingAction(event: mappedEvent, inputMode: state.inputMode, inputMethod: state.inputMethod),
                               event: mappedEvent,
                               textInput: action.textInput,
                               treatAsAlphabet: true),
                        composing: composing,
                        specialState: specialState
                    )
                }
                // 非ローマ字で特殊な記号でない場合。数字が読みとして使われている場合などを想定。
                if okuri == nil {
                    // 句読点で確定する設定では、ローマ字かな変換ルールにない "?" "!" (半角のまま入れる) でも
                    // 表示どおりに確定してから入れる (llmskk)
                    let typed = action.characters() ?? input
                    if fixComposingByPunctuation(Romaji.Moji(firstRomaji: typed, kana: typed), composing: composing, specialState: specialState) {
                        return true
                    }
                    // ローマ字が残っていた場合は消去してキー入力をそのままくっつける
                    if let characters = action.characters() {
                        state.inputMethod = .composing(composing.resetRomaji().appendText(Romaji.Moji(firstRomaji: "", kana: characters)))
                    } else {
                        state.inputMethod = .composing(composing.resetRomaji().appendText(Romaji.Moji(firstRomaji: "", kana: input)))
                    }
                    updateMarkedText()
                } else {
                    // 送り仮名入力モード時は入力しなかった扱いとする
                    return true
                }
            }
            return true
        case .direct:
            if let characters = action.characters() {
                state.inputMethod = .composing(composing.appendText(Romaji.Moji(firstRomaji: "", kana: characters)))
                updateMarkedText()
            }
            return true
        default:
            fatalError("inputMode=\(state.inputMode), handleComposingで\(input)が入力された")
        }
    }

    @MainActor private func useKanaRuleIfPresent(inputMode: InputMode, romaji: String, input: String) -> Romaji.ConvertedMoji? {
        if inputMode != .direct && !romaji.isEmpty {
            // 記号を全角で入力する設定でも、ルールにない記号 (";" や "/") はキー操作を優先する。inputが空のときは入力済みの記号なので全角にする
            let punctuation = input.isEmpty ? Global.punctuation : Global.punctuation.with(fullWidthSymbols: false)
            let converted = Global.kanaRule.convert(romaji + input, punctuation: punctuation)
            if converted.kakutei != nil && converted.input == "" {
                return converted
            } else {
                return nil
            }
        } else {
            return nil
        }
    }

    /**
     * - Parameter waitsForSoundMark: かな入力で、送り仮名に濁点か半濁点が続くかもしれないとき true。
     *   辞書に候補がなければ、単語登録などに進まずに次のキーを待つ (``handleKanaOkuri(_:)``)
     */
    @MainActor func handleComposingStartConvert(_ action: Action, composing: ComposingState, specialState: SpecialState?,
                                                waitsForSoundMark: Bool = false) -> Bool {
        // 未確定ローマ字はn以外は入力されずに削除される. nだけは"ん"として変換する
        // 変換候補がないときは辞書登録へ
        let trimmedComposing = composing.trim(kanaRule: Global.kanaRule)
        var yomiText = trimmedComposing.yomi(for: self.state.inputMode, kanaRule: Global.kanaRule)
        let candidateWords: [Candidate]
        // FIXME: Abbrevモードでも接頭辞、接尾辞を検索するべきか再検討する。
        // いまは ">"で終わる・始まる場合は、Abbrevモードであっても接頭辞・接尾辞を探しているものとして検索する
        // ">" 単体のように ">" を除くと読みが空になる場合は接頭辞・接尾辞変換とはみなさず、
        // ">" をそのまま見出しとして通常変換する (ddskkと同様)。空見出しでの辞書登録を防ぐ。
        if yomiText.hasSuffix(">") && yomiText.count > 1 {
            yomiText = String(yomiText.dropLast())
            candidateWords = candidates(for: yomiText, option: .prefix) + candidates(for: yomiText, option: nil)
        } else if yomiText.hasPrefix(">") && yomiText.count > 1 {
            yomiText = String(yomiText.dropFirst())
            candidateWords = candidates(for: yomiText, option: .suffix) + candidates(for: yomiText, option: nil)
        } else if let okuri = composing.okuri, !okuri.isEmpty {
            let okuriKana = okuri.map { $0.kana }.joined()
            candidateWords = rerankCandidates(candidates(for: yomiText, option: .okuri(okuriKana)),
                                              yomi: yomiText,
                                              okuri: okuriKana)
        } else {
            candidateWords = rerankCandidates(candidates(for: yomiText, option: nil), yomi: yomiText, okuri: nil)
        }
        let isAffix = yomiText != trimmedComposing.yomi(for: self.state.inputMode, kanaRule: Global.kanaRule)
        let correctionKeys = isAffix ? nil : typoCorrectionKeys(composing: composing)
        conversionKeys = correctionKeys.map { (yomi: yomiText, stem: $0.stem, keys: $0.keys) }
        if candidateWords.isEmpty {
            if waitsForSoundMark {
                state.inputMethod = .composing(composing)
                updateMarkedText()
                return true
            }
            if startNextComposingIfLiveConversion(composing: composing, specialState: specialState) {
                return true
            }
            // 単語登録に入る前に、打ち間違いを直した候補があれば 1 つだけ出す。もう一度スペースを押すと単語登録に入る
            if let correctionKeys,
               let corrected = typoCorrectionCandidate(stem: correctionKeys.stem,
                                                       keys: correctionKeys.keys,
                                                       okuri: composing.okuri,
                                                       excluded: []) {
                let selectingState = SelectingState(
                    prev: SelectingState.PrevState(mode: state.inputMode, composing: trimmedComposing),
                    yomi: yomiText,
                    candidates: [corrected],
                    candidateIndex: 0,
                    remain: composing.remain(),
                    completion: false,
                )
                updateCandidates(selecting: selectingState)
                state.inputMethod = .selecting(selectingState)
                updateMarkedText()
                return true
            }
            if case .register(let registerState, let prev) = specialState {
                // 単語登録中に単語登録する
                state.specialState = .register(
                    RegisterState(
                        prev: RegisterState.PrevState(mode: state.inputMode, composing: trimmedComposing),
                        yomi: yomiText),
                    prev: prev + [registerState])
                state.inputMethod = .normal
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
            } else {
                // 単語登録に遷移する
                state.specialState = .register(
                    RegisterState(
                        prev: RegisterState.PrevState(mode: state.inputMode, composing: trimmedComposing),
                        yomi: yomiText),
                    prev: [])
                state.inputMethod = .normal
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
            }
            requestRegisterSuggestion(shown: [])
        } else {
            let selectingState = SelectingState(
                prev: SelectingState.PrevState(mode: state.inputMode, composing: trimmedComposing),
                yomi: yomiText,
                candidates: candidateWords,
                candidateIndex: 0,
                remain: composing.remain(),
                completion: false,
            )
            updateCandidates(selecting: selectingState)
            state.inputMethod = .selecting(selectingState)
        }
        updateMarkedText()
        return true
    }

    /**
     * 変換候補選択状態で選択中の変換候補で確定する。
     *
     * - Parameters:
     *   - selecting: 確定する変換候補を選択した状態
     *   - dropLast: 末尾の一文字を削って確定するかどうか
     *   - textInput: 確定アンドゥのために確定した位置を求めるクライアント
     */
    @MainActor private func fixSelecting(_ selecting: SelectingState, dropLast: Bool = false, textInput: (any IMKTextInput)?) {
        // 一文字の変換でバックスペースで確定した場合など、利用者が変換をキャンセルする意図と思われるときは辞書登録しない
        // 二文字以上の変換でバックスペースで確定した場合などは、削除された一文字を含む変換候補として辞書登録する
        // (ddskkと同様)
        let fixedText = selecting.fixedText(dropLast: dropLast)
        if !fixedText.isEmpty {
            addWordToUserDict(yomi: selecting.yomi, okuri: selecting.okuri, candidate: selecting.candidates[selecting.candidateIndex])
        }
        func rememberFix() {
            // バックスペースで末尾を削って確定した場合は変換候補と確定文字列が一致しないので確定アンドゥの対象外
            if dropLast {
                lastFix = nil
            } else {
                rememberLastFix(selecting: selecting, textInput: textInput)
            }
        }
        updateCandidates(selecting: nil)
        if let remain = selecting.remain {
            addFixedText(fixedText)
            // 残りの読みを未確定文字列として書き込むとキャレットがその後ろに移るので、先に確定した位置を覚える
            rememberFix()
            state.inputMethod = .composing(ComposingState(isShift: true, text: remain, romaji: ""))
            updateMarkedText()
        } else {
            state.inputMethod = .normal
            addFixedText(fixedText)
            rememberFix()
            if let prevMode = selecting.prev.composing.prevMode {
                state.inputMode = prevMode
                inputMethodEventSubject.send(.modeChanged(prevMode))
            }
        }
    }

    @MainActor func handleSelecting(_ action: Action, selecting: SelectingState, specialState: SpecialState?) -> Bool {
        /**
         * 選択中の変換候補で確定
         */
        func fixCurrentSelect(selecting: SelectingState = selecting, dropLast: Bool = false) {
            fixSelecting(selecting, dropLast: dropLast, textInput: action.textInput)
        }

        switch action.keyBind {
        case .hiragana:
            // 選択中の変換候補で確定
            fixCurrentSelect()
            return true
        case .enter:
            // 選択中の変換候補で確定
            fixCurrentSelect()
            if Global.enterNewLine {
                return handle(action)
            }
            return true
        case .backspace:
            // 動的補完から選んでいるときはパネル表示でも、ページ単位ではなくインライン表示と同じく1つずつ扱う
            let backspaceInlineCount = selecting.completion ? selecting.candidates.count : inlineCount(for: selecting)
            // パネル表示中に戻る数。スペースで次の変換候補に進む設定のときは、ページ単位ではなく1つずつ戻る
            let panelPreviousDiff = Global.selectingSpace == .nextCandidate ? -1 :
                -((selecting.candidateIndex - inlineCount(for: selecting)) % Global.displayCandidateCount) - Global.displayCandidateCount
            switch Global.selectingBackspace {
            case .cancel:
                let diff: Int
                if selecting.candidateIndex >= backspaceInlineCount {
                    // 前ページの先頭 (スペースで次の変換候補に進む設定では前の変換候補)
                    diff = panelPreviousDiff
                } else {
                    diff = -1
                }
                return handleSelectingPrevious(diff: diff, selecting: selecting)
            case .dropLastInlineOnly:
                if selecting.candidateIndex >= backspaceInlineCount {
                    // 前ページの先頭 (スペースで次の変換候補に進む設定では前の変換候補)
                    return handleSelectingPrevious(diff: panelPreviousDiff, selecting: selecting)
                } else {
                    // インライン選択中は変換候補の末尾を一字消して確定
                    fixCurrentSelect(dropLast: true)
                    return true
                }
            case .dropLastAlways:
                // 変換候補の末尾を一字消して確定
                fixCurrentSelect(dropLast: true)
                return true
            case .backwardCandidate:
                // 前候補キーと同じ動き
                return handleSelectingPrevious(diff: -1, selecting: selecting)
            }
        case .up:
            if case .vertical = Global.candidateListDirection.value {
                return handleSelectingPrevious(diff: -1, selecting: selecting)
            } else {
                return handleSelectingPreviousPage(selecting: selecting)
            }
        case .down:
            if case .vertical = Global.candidateListDirection.value {
                return handleSelectingNext(action, diff: 1, selecting: selecting, specialState: specialState)
            } else {
                return handleSelectingNextPage(action, selecting: selecting, specialState: specialState)
            }
        case .space, .shiftSpace:
            if selecting.completion {
                // TODO 補完を中断して現在の読みで変換開始する
                return true
            }
            if Global.selectingSpace == .nextCandidate {
                // パネル表示中もインライン表示と同じく次の変換候補に進む
                return handleSelectingNext(action, diff: 1, selecting: selecting, specialState: specialState)
            }
            return handleSelectingNextPage(action, selecting: selecting, specialState: specialState)
        case .backwardCandidate:
            return handleSelectingPrevious(diff: -1, selecting: selecting)
        case .tab:
            if selecting.completion {
                if action.shiftIsPressed() {
                    // 補完候補を前に戻す
                    return handleSelectingPrevious(diff: -1, selecting: selecting)
                } else {
                    // 補完候補を次に進める
                    return handleSelectingNext(action, diff: 1, selecting: selecting, specialState: specialState)
                }
            }
            return true
        case .stickyShift, .hankakuKana:
            fixCurrentSelect()
            return handle(action)
        case .cancel:
            // 送り仮名がある場合は読みに結合する。例えば `Na I` という入力("な*い")をしてからキャンセルするときは
            // `Nai` という入力をしたときの状態に戻す。
            state.inputMethod = .composing(selecting.prev.composing.uniteOkuri())
            state.inputMode = selecting.prev.mode
            updateCandidates(selecting: nil)
            updateMarkedText()
            return true
        case .left:
            if case .vertical = Global.candidateListDirection.value {
                return handleSelectingPreviousPage(selecting: selecting)
            } else {
                return handleSelectingPrevious(diff: -1, selecting: selecting)
            }
        case .right:
            if case .vertical = Global.candidateListDirection.value {
                return handleSelectingNextPage(action, selecting: selecting, specialState: specialState)
            } else {
                return handleSelectingNext(action, diff: 1, selecting: selecting, specialState: specialState)
            }
        case .startOfLine:
            // 現ページの先頭
            let diff = -(selecting.candidateIndex - inlineCount(for: selecting)) % Global.displayCandidateCount
            if diff < 0 {
                let newSelectingState = selecting.addCandidateIndex(diff: diff)
                state.inputMethod = .selecting(newSelectingState)
                updateCandidates(selecting: newSelectingState)
                updateMarkedText()
            }
            return true
        case .endOfLine:
            // 現ページの末尾
            let diff = min(
                Global.displayCandidateCount - (selecting.candidateIndex - inlineCount(for: selecting)) % Global.displayCandidateCount,
                selecting.candidates.count - selecting.candidateIndex - 1
            )
            if diff > 0 {
                let newSelectingState = selecting.addCandidateIndex(diff: diff)
                state.inputMethod = .selecting(newSelectingState)
                updateCandidates(selecting: newSelectingState)
                updateMarkedText()
            }
            return true
        case .unregister:
            let prevRegisterState: (RegisterState, [RegisterState])?
            if case .register(let registerState, let prev) = specialState {
                prevRegisterState = (registerState, prev)
            } else {
                prevRegisterState = nil
            }
            state.specialState = .unregister(
                UnregisterState(prev: UnregisterState.PrevState(mode: state.inputMode, selecting: selecting)),
                prev: prevRegisterState)
            state.inputMethod = .normal
            state.inputMode = .direct
            updateCandidates(selecting: nil)
            updateMarkedText()
            return true
        case .affix:
            // 選択中候補で確定し、接尾辞入力に移行。
            // カーソル位置より右に文字列がある場合は接頭辞入力として扱う (無視してもいいかも)
            addWordToUserDict(yomi: selecting.yomi, okuri: selecting.okuri, candidate: selecting.candidates[selecting.candidateIndex])
            updateCandidates(selecting: nil)
            addFixedText(selecting.fixedText(dropLast: false))
            // 接尾辞の入力をやめたときにも確定アンドゥできるようにする。
            // 接尾辞や残りの読みを未確定文字列として書き込むとキャレットがその後ろに移るので、先に確定した位置を覚える
            rememberLastFix(selecting: selecting, textInput: action.textInput)
            if let remain = selecting.remain {
                state.inputMethod = .composing(ComposingState(isShift: true, text: remain, romaji: ""))
                updateMarkedText()
            } else {
                state.inputMethod = .composing(ComposingState(isShift: true, text: [], okuri: nil, romaji: ""))
            }
            return handle(action)
        case .registerPaste, .delete, .eisu, .kana, .reconvert:
            return true
        case .toggleKana, .toggleAndFixKana, .direct, .toggleDirect, .zenkaku, .abbrev, .directAbbrev, .japanese, .kakuteiUndo:
            break
        case nil:
            break
        }

        // Shiftを押しながらの入力は変換候補の選択に使わない。
        // charactersIgnoringModifiersはShift-1でも"1"を返すので、"!"を入力したつもりで候補を選んでしまう。
        // またアルファベットの選択キーでも、Shift-Aは選択中の候補を確定して次の変換を始めるのに使いたい。
        // かな入力では数字のキーもかななので、逆にShiftを押しながら打って選ぶ (小書きのかなで始まる語はないので困らない)。
        // Optionを押しながら打った数字と記号は、候補を選ばずにそのまま入れる
        if let input = action.event.charactersIgnoringModifiers, !action.optionIsPressed() || !Global.kanaInput,
           action.shiftIsPressed() == (kanaInputKey(action) != nil) {
            if selecting.candidateIndex >= inlineCount(for: selecting) {
                if let first = input.lowercased().first, let index = Global.selectCandidateKeys.firstIndex(of: first), index < Global.displayCandidateCount {
                    let diff = index - (selecting.candidateIndex - inlineCount(for: selecting)) % Global.displayCandidateCount
                    if selecting.candidateIndex + diff < selecting.candidates.count {
                        let newSelecting = selecting.addCandidateIndex(diff: diff)
                        fixCurrentSelect(selecting: newSelecting)
                        return true
                    }
                }
            }
        }
        // ここまでのどれにも該当しない入力のときは、選択中候補で確定して未処理のアクションとして処理する
        fixCurrentSelect()
        return handle(action)
    }

    @MainActor private func handleSelectingPrevious(diff: Int, selecting: SelectingState) -> Bool {
        if selecting.candidateIndex + diff >= 0 {
            let newSelectingState = selecting.addCandidateIndex(diff: diff)
            updateCandidates(selecting: newSelectingState)
            state.inputMethod = .selecting(newSelectingState)
        } else if selecting.completion {
            // 変換候補の表示中は先頭のときは何もしない
            return true
        } else {
            updateCandidates(selecting: nil)
            // 送り仮名がある場合は読みに結合する。例えば `Na I` という入力("な*い")をしてからキャンセルするときは
            // `Nai` という入力をしたときの状態に戻す。
            state.inputMethod = .composing(selecting.prev.composing.uniteOkuri())
            state.inputMode = selecting.prev.mode
        }
        updateMarkedText()
        return true
    }

    @MainActor private func handleSelectingNext(_ action: Action, diff: Int, selecting: SelectingState, specialState: SpecialState?) -> Bool {
        if selecting.candidateIndex + diff < selecting.candidates.count {
            let newSelectingState = selecting.addCandidateIndex(diff: diff)
            state.inputMethod = .selecting(newSelectingState)
            updateCandidates(selecting: newSelectingState)
        } else if retroConversionOriginal != nil {
            // あとから変換の候補は最後まで見ても単語登録に入らない (読みが文のこともある)
            return true
        } else if let corrected = typoCorrectionCandidate(afterAllOf: selecting, specialState: specialState) {
            // 単語登録に入る前に、打ち間違いを直した候補を 1 つだけ後ろに足す。もう一度スペースを押すと単語登録に入る
            let newSelectingState = SelectingState(
                prev: selecting.prev,
                yomi: selecting.yomi,
                candidates: selecting.candidates + [corrected],
                candidateIndex: selecting.candidates.count,
                remain: selecting.remain,
                completion: false,
            )
            state.inputMethod = .selecting(newSelectingState)
            updateCandidates(selecting: newSelectingState)
        } else {
            if case .register(let registerState, let prev) = specialState {
                state.specialState = .register(RegisterState(
                    prev: RegisterState.PrevState(
                        mode: selecting.prev.mode,
                        composing: selecting.prev.composing,
                        selecting: selecting),
                    yomi: selecting.yomi),
                prev: prev + [registerState])
                state.inputMethod = .normal
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
                requestRegisterSuggestion(shown: selecting.candidates.map(\.word))
            } else if specialState != nil {
                state.inputMethod = .normal
                state.inputMode = selecting.prev.mode
            } else if selecting.completion {
                // 変換候補の表示中は終端のときに何も行わない
                return true
            } else {
                state.specialState = .register(
                    RegisterState(
                        prev: RegisterState.PrevState(
                            mode: selecting.prev.mode,
                            composing: selecting.prev.composing,
                            selecting: selecting),
                        yomi: selecting.yomi),
                    prev: [])
                state.inputMethod = .normal
                state.inputMode = .hiragana
                inputMethodEventSubject.send(.modeChanged(.hiragana))
                requestRegisterSuggestion(shown: selecting.candidates.map(\.word))
            }
            updateCandidates(selecting: nil)
        }
        updateMarkedText()
        return true
    }

    /**
     * 選択候補をインライン表示中なら一つ前、リスト表示なら前ページの先頭へ動かす。
     * すでに変換候補の先頭だった場合は読み入力に戻す。
     */
    @MainActor private func handleSelectingPreviousPage(selecting: SelectingState) -> Bool {
        if selecting.candidateIndex >= inlineCount(for: selecting) {
            // 前ページの先頭
            let diff = -((selecting.candidateIndex - inlineCount(for: selecting)) % Global.displayCandidateCount) - Global.displayCandidateCount
            return handleSelectingPrevious(diff: diff, selecting: selecting)
        } else {
            return handleSelectingPrevious(diff: -1, selecting: selecting)
        }
    }

    /**
     * 選択候補がインライン表示なら一つ先、リスト表示なら次ページの先頭へ動かす。
     * 次ページがなければ単語登録に遷移する。
     */
    @MainActor private func handleSelectingNextPage(_ action: Action, selecting: SelectingState, specialState: SpecialState?) -> Bool {
        if selecting.candidateIndex >= inlineCount(for: selecting) {
            let diff = Global.displayCandidateCount - (selecting.candidateIndex - inlineCount(for: selecting)) % Global.displayCandidateCount
            return handleSelectingNext(action, diff: diff, selecting: selecting, specialState: specialState)
        } else {
            return handleSelectingNext(action, diff: 1, selecting: selecting, specialState: specialState)
        }
    }

    func setMode(_ mode: InputMode) {
        state.inputMode = mode
    }

    /// 現在の入力中文字列を確定して状態を入力前に戻す。カーソル位置が文字列の途中でも末尾にあるものとして扱う
    ///
    /// 仕様はどうあるべきか検討中。不明なものは仮としている。
    /// - 状態がNormalおよびローマ字未確定入力中
    ///   - 空文字列で確定させる
    ///   - nだけ入力してるときも空文字列 (仮)
    /// - 状態がComposing (未確定)
    ///   - "▽" より後ろの文字列を確定で入力する
    /// - 状態がSelecting (変換候補選択中)
    ///   - 現在選択中の変換候補の "▼" より後ろの文字列を確定で入力する
    ///   - ユーザー辞書には登録しない (仮)
    /// - 状態が上記でないときは仮で次のように実装してみる。いろんなソフトで不具合があるかどうかを見る
    ///   - 状態がRegister (単語登録中)
    ///     - 空文字列で確定する
    ///   - 状態がUnregister (ユーザー辞書から削除するか質問中)
    ///     - 空文字列で確定する
    @MainActor func commitComposition() {
        // 予測入力の候補を選んでいる途中なら、選んでいる候補 (未確定文字列) は確定せずに消す
        if !nextWords.isEmpty {
            logger.info("入力先が確定を求めたので予測入力の候補を消します")
        }
        clearNextWords()
        if state.specialState != nil {
            state.inputMethod = .normal
            state.specialState = nil
            addFixedText("")
        } else {
            switch state.inputMethod {
            case .normal:
                return
            case .composing(let composing):
                // ワークアラウンドで未確定文字列にしている確定済みの文字は、読みではないのでそのまま確定する
                let fixedText = composing.fixedWorkaroundText?.text ?? composing.string(for: state.inputMode, kanaRule: nil)
                state.inputMethod = .normal
                addFixedText(fixedText)
            case .selecting(let selecting):
                // エンター押したときと違って辞書登録はスキップ (仮)
                updateCandidates(selecting: nil)
                state.inputMethod = .normal
                addFixedText(selecting.fixedText(dropLast: false))
            }
        }
    }

    /**
     * 未確定文字列がない状態で打ったキーで確定する文字列を入力する。
     *
     * ``fixesCharacterThroughMarkedText`` が有効なら、1文字のときはいったん未確定文字列にする。
     * 半角の記号や数字は元のキーと同じ文字なので、そのまま確定する。
     *
     * - Parameter differsFromKey: 半角でも元のキーと違う文字か (かな入力で Option を押しながら打った数字と記号)
     */
    private func addFixedCharacter(_ text: String, specialState: SpecialState?, differsFromKey: Bool = false) {
        guard fixesCharacterThroughMarkedText, specialState == nil, text.utf16.count == 1,
              differsFromKey || !text.allSatisfy(\.isASCII) else {
            addFixedText(text)
            return
        }
        state.inputMethod = .composing(
            ComposingState(isShift: false, text: [], romaji: "",
                           fixedWorkaroundText: FixedWorkaroundText(text: text, displayText: text, fixesImmediately: true)))
        updateMarkedText()
    }

    /// 未確定文字列にしただけで、キー処理が終わったらすぐ確定する文字 (``fixesCharacterThroughMarkedText``) があるか
    var hasImmediateText: Bool {
        if case .composing(let composing) = state.inputMethod, state.specialState == nil {
            return composing.fixedWorkaroundText?.fixesImmediately == true
        }
        return false
    }

    /// ``hasImmediateText`` の文字を確定する。
    /// キー処理の途中で確定するとChromiumには未確定文字列がなかったことになるので、キー処理が終わってから呼ぶ
    @MainActor func fixImmediateText() {
        guard hasImmediateText, case .composing(let composing) = state.inputMethod,
              let text = composing.fixedWorkaroundText?.text else { return }
        state.inputMethod = .normal
        addFixedText(text)
        requestNextWords()
    }

    private func addFixedText(_ text: String) {
        // 確定アンドゥは続きを入力したあとでも使えるようにしたいので、ここではlastFixを捨てない。
        // 変換候補選択や補完候補から確定したときはrememberLastFixで設定し直す。
        // 確定した文字列がクライアントに残っているかどうかは確定アンドゥの実行時に確かめる
        if let specialState = state.specialState {
            // state.markedTextを更新してinputMethodEventSubjectにstate.displayText()をsendする
            state.specialState = specialState.appendText(text)
            updateMarkedText()
        } else {
            if text.isEmpty {
                // 空文字列で確定するときは先にmarkedTextを削除する
                // (そうしないとエディタには未確定文字列が残ってしまう)
                inputMethodEventSubject.send(.markedText(MarkedText([])))
            } else {
                inputMethodEventSubject.send(.fixedText(text))
                contextBuffer.append(text)
                fixedTextCount += 1
            }
            yomiEventSubject.send(.other(""))
        }
    }

    /// 今の状態の未確定文字列 (``IMEState/displayText(romajiInFullWidth:)``)。
    /// 「未確定のローマ字を全角で表示する」 (``Global/showRomajiInFullWidth``) の設定を反映する
    private func currentDisplayText() -> MarkedText {
        state.displayText(romajiInFullWidth: romajiInFullWidth)
    }

    /**
     * 現在のMarkedText状態をinputMethodEventSubject.sendする
     *
     * - Parameter nextCompletion: 次の読みの補完要素。Tabキー入力による補完が発生した場合のみ渡される。
     */
    private func updateMarkedText(nextCompletion: String? = nil) {
        inputMethodEventSubject.send(.markedText(displayTextWithPrediction()))
        // 読み部分を取得してyomiEventに通知する
        if case let .composing(composing) = state.inputMethod, composing.okuri == nil {
            // ComposingState#yomi(for:) とComposingState#subText()の違いは未確定ローマ字が"n"のときに「ん」として扱うか否か
            let yomi = composing.subText().joined()
            if let nextCompletion {
                // 次の読みの補完候補 (ない場合は空文字列) を送信する。
                // 補完候補が読みでなく見出し候補のときはなにも送信しない
                if case .yomi = self.completion {
                    yomiEventSubject.send(.completed(nextCompletion))
                }
            } else {
                yomiEventSubject.send(.other(yomi))
            }
        } else {
            yomiEventSubject.send(.other(""))
        }
    }

    /// 現在の変換候補選択状態をcandidateEventSubject.sendする
    @MainActor private func updateCandidates(selecting: SelectingState?) {
        if let selecting {
            if selecting.candidateIndex < inlineCount(for: selecting) {
                candidateEventSubject.send(
                    Candidates(page: nil,
                               selected: selecting.candidates[selecting.candidateIndex]))
            } else {
                var start = selecting.candidateIndex - inlineCount(for: selecting)
                let currentPage = start / Global.displayCandidateCount
                let totalPageCount = (selecting.candidates.count - inlineCount(for: selecting) - 1) / Global.displayCandidateCount + 1
                start = start - start % Global.displayCandidateCount + inlineCount(for: selecting)
                let candidates = selecting.candidates[start..<min(start + Global.displayCandidateCount, selecting.candidates.count)]
                candidateEventSubject.send(
                    Candidates(page: Candidates.Page(words: Array(candidates), current: currentPage, total: totalPageCount),
                               selected: selecting.candidates[selecting.candidateIndex]))
            }
        } else {
            candidateEventSubject.send(nil)
        }
    }

    /// 見出し語で辞書を引く。同じ文字列である変換候補が複数の辞書にある場合は最初の1つにまとめる。
    /// 「う゛」は「ゔ」にしてから引く
    @MainActor func candidates(for yomi: String, option: DictReferringOption? = nil) -> [Candidate] {
        return Global.dictionary.referDicts(yomi.replacing("う゛", with: "ゔ"), option: option)
    }

    /**
     * IME が処理せず入力先に渡したキーに合わせて左文脈を更新する。
     *
     * - バックスペースは入力先で直前の 1 文字が消えるので、左文脈からも 1 文字消す
     * - 修飾キーなしの印字できる文字 (英数モードでの入力など) はそのまま入力されるので左文脈に足す
     * - それ以外 (矢印キー、Enter、⌘V などのショートカット) はカーソル位置や内容が変わるので左文脈を捨てる
     */
    @MainActor private func updateContextForPassedEvent(_ action: Action) {
        guard action.event.type == .keyDown else { return }
        if action.keyBind == .backspace {
            contextBuffer.dropLast()
            return
        }
        let modifiers = action.event.modifierFlags.intersection([.command, .control, .option, .function])
        if action.keyBind == nil, modifiers.isEmpty, let characters = action.event.characters, !characters.isEmpty,
           characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            contextBuffer.append(characters)
            return
        }
        contextBuffer.reset()
    }

    /// 左文脈を捨てる。入力先が切り替わったときやクリックでカーソルが動いたときに呼ぶ
    func resetContext() {
        contextBuffer.reset()
        nextWordGeneration += 1
        if !nextWords.isEmpty {
            logger.info("入力先が変わったかクリックされたので予測入力の候補を消します")
        }
        clearNextWords()
    }

    /**
     * 左文脈を使って変換候補を並べ替える。
     *
     * 採点器が設定されていないとき、Abbrev モードのときは辞書順のまま返す。
     * 前回選んだ候補 (ユーザー辞書の先頭の候補) は、標準の SKK と同じくいつも先頭に置く (``CandidateRanker/protectedCount(_:hasContext:inUserDict:)``)。
     */
    @MainActor private func rerankCandidates(_ candidates: [Candidate], yomi: String, okuri: String?) -> [Candidate] {
        guard Global.candidateRanker.scorer != nil, state.inputMode != .direct, candidates.count >= 2 else {
            return candidates
        }
        let option: DictReferringOption? = okuri.map { .okuri($0) }
        let userDictWords = Set(Global.dictionary.refer(yomi.replacing("う゛", with: "ゔ"), option: option).map(\.word))
        return Global.candidateRanker.rerank(candidates,
                                             userDictWords: userDictWords,
                                             yomi: yomi,
                                             okuri: okuri,
                                             context: contextBuffer)
    }

    /// 単語登録中から候補選択に戻る
    @MainActor private func backToSelectingFromRegister(registerState: RegisterState, prevRegisterStates: [RegisterState]) {
        state.inputMode = registerState.prev.mode
        state.specialState = prevRegisterStates.last.map { .register($0, prev: prevRegisterStates.dropLast()) }
        if let selectingState = registerState.prev.selecting {
            state.inputMethod = .selecting(selectingState)
            updateCandidates(selecting: selectingState)
        } else {
            state.inputMethod = .composing(registerState.prev.composing.uniteOkuri())
            updateCandidates(selecting: nil)
        }
        updateMarkedText()
    }

    /**
     * ユーザー辞書にエントリを追加します。
     *
     * 他の辞書から選択した変換を追加する場合はその辞書の注釈は保存しないこと。
     *
     * - Parameters:
     *   - yomi: ユーザーが入力した見出し語。送り仮名を含むときは "いr" のように送り仮名の一文字目の母音を除いたローマ字。整数変換エントリの辞書の見出しは "だい#" のような形式だが、この値は "だい5" のようにユーザーが入力したときの文字列なので "#" を含まない。
     *   - okuri: 送り仮名として確定したひらがな。"A Ru" のように入力した場合 "る" の部分。
     *   - candidate: 追加したい変換候補
     */
    @MainActor func addWordToUserDict(
        yomi: String,
        okuri: String?,
        candidate: Candidate,
        annotation: Annotation? = nil,
        source: UserDictAddSource = .conversion
    ) {
        if candidate.saveToUserDict {
            Global.dictionary.add(yomi: candidate.toMidashiString(yomi: yomi),
                                  word: Word(candidate.candidateString, okuri: okuri, annotation: annotation),
                                  source: source)
        }
    }

    /// StateMachine外で選択されている変換候補が更新されたときに通知される
    func didSelectCandidate(_ candidate: Candidate) {
        if let nextWordIndex {
            // 予測入力の候補を選んでいるときは、変換候補パネルに予測入力の候補を出している
            if let index = nextWords.firstIndex(of: candidate.word), index != nextWordIndex {
                self.nextWordIndex = index
                inputMethodEventSubject.send(.markedText(MarkedText([.markerSelect, .emphasized(nextWords[index])])))
            }
            return
        }
        if case .selecting(var selecting) = state.inputMethod {
            // 自分で変換候補パネルに反映したときも通知されるので、選択中の変換候補と同じときはなにもしない。
            // ChromiumのWebコンテンツはキー処理中に受けたsetMarkedTextのうち最後の1回しか反映しないため、
            // 確定アンドゥで範囲を指定して書き込んだ直後に範囲なしで書き込むと範囲指定が失われる
            if let candidateIndex = selecting.candidates.firstIndex(of: candidate),
               candidateIndex != selecting.candidateIndex {
                selecting.candidateIndex = candidateIndex
                state.inputMethod = .selecting(selecting)
                updateMarkedText()
            }
        }
    }

    /**
     * 変換候補パネルの変換候補がマウスでクリックされたときに通知される。その変換候補で確定する。
     *
     * 選択用のキー (``Global/selectCandidateKeys``) で選んだときと同じように確定する。
     * 変換候補の選択中でなければ (予測入力の候補を選んでいるときを除いて) なにもしない。
     */
    @MainActor func didClickCandidate(_ candidate: Candidate, textInput: (any IMKTextInput)? = nil) {
        if nextWordIndex != nil {
            // 予測入力の候補を選んでいるときは、変換候補パネルに予測入力の候補を出している
            if nextWords.contains(candidate.word) {
                nextWordGeneration += 1
                fixNextWord(candidate.word)
            }
            return
        }
        // パネルは全てのクライアントで共有しているので、自分が出している変換候補でなければ無視する
        guard case .selecting(let selecting) = state.inputMethod,
              let candidateIndex = selecting.candidates.firstIndex(of: candidate) else {
            return
        }
        fixClickedCandidate(selecting: selecting.addCandidateIndex(diff: candidateIndex - selecting.candidateIndex), textInput: textInput)
    }

    /**
     * 補完候補パネルの候補がマウスでクリックされたときに通知される。その候補で確定する。
     *
     * Tabキーで選び始めてから確定したときと同じように確定する。予測入力の候補も補完候補パネルに出している。
     */
    @MainActor func didClickCompletionCandidate(_ candidate: Candidate, textInput: (any IMKTextInput)? = nil) {
        if !nextWords.isEmpty {
            if nextWords.contains(candidate.word) {
                nextWordGeneration += 1
                fixNextWord(candidate.word)
            }
            return
        }
        // パネルは全てのクライアントで共有しているので、自分が出している補完候補でなければ無視する
        guard case .composing(let composing) = state.inputMethod, case .candidates(let candidateWords) = completion,
              let index = candidateWords.firstIndex(of: candidate) else {
            return
        }
        let selecting = completionSelectingState(candidateWords, index: index, composing: composing)
        completion = nil
        fixClickedCandidate(selecting: selecting, textInput: textInput)
    }

    /// クリックされた変換候補で確定する。キー処理 (``handle(_:)``) を通らないので、確定の前後の処理もここで行う
    @MainActor private func fixClickedCandidate(selecting: SelectingState, textInput: (any IMKTextInput)?) {
        nextWordGeneration += 1
        let fixedTextCountBefore = fixedTextCount
        fixSelecting(selecting, textInput: textInput)
        finishRetroConversionSelecting()
        composingKeys = currentComposingKeys ?? ""
        if fixedTextCount != fixedTextCountBefore {
            requestNextWords()
        }
    }
}

extension StateMachine {
    /**
     * 今の読みに対するライブ変換の表示。
     *
     * ひらがなで読みを入力中 (▽、カーソルが末尾) で、ライブ変換の結果の読みが今の読みと同じか、
     * 今の読みの先頭部分のときに返す。先頭部分のときは、新しい結果が届くまで続きのかなをそのまま後ろに付けて表示する。
     * 未確定ローマ字と送り仮名は含まない。送り仮名の入力中も、送り仮名の前の読みの部分はライブ変換の結果で表示し、
     * 送り仮名つきの候補が辞書になくて次の▽に移るときは、この表示どおりに確定する。
     */
    func liveConversionText(composing: ComposingState) -> String? {
        guard let liveConversion, state.inputMode == .hiragana, composing.isShift,
              composing.cursor == nil, composing.fixedWorkaroundText == nil else {
            return nil
        }
        let yomi = composing.text.joined()
        guard !yomi.isEmpty, yomi.hasPrefix(liveConversion.yomi) else { return nil }
        return liveConversion.text + yomi.dropFirst(liveConversion.yomi.count)
    }

    /**
     * ライブ変換中に、送り仮名つきの候補が辞書になかったときの処理。
     *
     * ライブ変換は読み全体を言語モデルで変換するので、大文字は文節の区切りとしても使う。
     * 送り仮名つきの候補が辞書にあればこれまでどおり変換する。なければ、送り仮名の前までを表示どおりに確定して、
     * 送り仮名のかなを読みとして次の▽を始める (「▽きょうは」で T E と打つと「今日は」を確定して「▽て」)。
     * 確定のしかたは Enter と同じで、先頭の漢字の部分をユーザー辞書に登録する (``addLiveConversionToUserDict(text:yomi:)``)。
     * ライブ変換の結果が届いていない部分はかなのまま確定する。
     *
     * ただし、送り仮名の前がライブ変換で漢字かカタカナで終わっているときは、辞書にない送りありの語 (「▽ぐぐ」で R U と打って「ググ*る」)
     * とみなし、ふつうと同じく単語登録に入る (単語登録の案も出る)。送り仮名は最後の漢字のすぐあとから打つので、区切りとして使うのは
     * 助詞などのひらがなのあとが多いため。名詞のすぐあとで区切ったとき (「今日」 + K a) も単語登録に入る。
     *
     * - Returns: 次の▽を始めたら true。ライブ変換を使っていないとき、単語登録中、カーソルが末尾にないとき、
     *   送り仮名の前が漢字かカタカナで終わっているときは何もせず false
     */
    @MainActor private func startNextComposingIfLiveConversion(composing: ComposingState, specialState: SpecialState?) -> Bool {
        guard Global.liveConversion, Global.candidateRanker.scorer != nil, state.inputMode == .hiragana, specialState == nil,
              composing.isShift, composing.cursor == nil, composing.fixedWorkaroundText == nil,
              let okuri = composing.okuri, !okuri.isEmpty, !composing.text.isEmpty else {
            return false
        }
        let live = liveConversionText(composing: composing)
        if let last = live?.unicodeScalars.last, Self.isWordEnd(last) {
            return false
        }
        let shown = live ?? composing.text.joined()
        if let live {
            addLiveConversionToUserDict(text: live, yomi: composing.text.joined())
        }
        liveConversion = nil
        state.inputMethod = .normal
        addFixedText(shown)
        state.inputMethod = .composing(ComposingState(isShift: true,
                                                      text: okuri.flatMap { $0.kana.map { String($0) } },
                                                      okuri: nil,
                                                      romaji: composing.romaji,
                                                      prevMode: composing.prevMode))
        updateMarkedText()
        return true
    }

    /// 送りありの語の送り仮名の前の字になりうるか (漢字、々・〆、カタカナ、長音)。``startNextComposingIfLiveConversion(composing:specialState:)`` で使う
    nonisolated static func isWordEnd(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3005, 0x3006, 0x30A1...0x30FA, 0x30FC:
            return true
        default:
            return false
        }
    }

    /**
     * ライブ変換の表示を確定したときに、表示の先頭から漢字だけが続く部分 (``leadingKanjiEntry(text:yomi:)``) を
     * その読みでユーザー辞書に登録する。変換して確定したときと同じく、次からその読みの変換や動的補完で先頭に出る。
     *
     * - Parameters:
     *   - text: 確定する表示
     *   - yomi: 表示全体の読み (ひらがな)
     */
    @MainActor private func addLiveConversionToUserDict(text: String, yomi: String) {
        guard let entry = Self.leadingKanjiEntry(text: text, yomi: yomi) else { return }
        addWordToUserDict(yomi: entry.yomi, okuri: nil, candidate: Candidate(entry.word))
    }

    /// 漢字として扱う字 (漢字、々・〆、ヵ・ヶ)。ライブ変換の表示からユーザー辞書に登録する部分を切り出すのに使う
    nonisolated static func isKanji(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF, 0x3005, 0x3006, 0x30F5, 0x30F6:
            return true
        default:
            return false
        }
    }

    /**
     * ライブ変換の表示の先頭から漢字 (``isKanji(_:)``) だけが続く部分と、その読み。
     *
     * 読みは、表示の残りを読みと突き合わせて決める。漢字の並びは 1 文字以上のどんな読みとも合い、それ以外の字 (かな、句読点など) は
     * 読みの同じ字 (カタカナはひらがなにして比べる) とだけ合うとみなす。先頭の漢字の部分に当てられる読みが一通りだけのときに返す
     * (表示「天気予報を見た」、読み「てんきよほうをみた」なら「てんきよほう」と「天気予報」)。
     *
     * - Returns: 表示が漢字で始まらないとき、読みが一通りに決まらないとき、その読みがひらがなだけでないときは nil
     */
    nonisolated static func leadingKanjiEntry(text: String, yomi: String) -> (yomi: String, word: String)? {
        let characters = Array(text)
        let wordLength = characters.prefix(while: isKanji).count
        guard wordLength > 0 else { return nil }
        // nil は漢字の並び (1 文字以上の読み)、それ以外は読みのその字
        var pattern: [Character?] = []
        var previousIsKanji = false
        for character in characters {
            let kanji = isKanji(character)
            if !kanji {
                pattern.append(hiragana(of: character))
            } else if !previousIsKanji {
                pattern.append(nil)
            }
            previousIsKanji = kanji
        }
        let reading = Array(yomi.replacing("う゛", with: "ゔ"))
        // matches(i, j): pattern[i...] が reading[j...] と合うか
        var memo: [Int: Bool] = [:]
        func matches(_ i: Int, _ j: Int) -> Bool {
            if i == pattern.count {
                return j == reading.count
            }
            let key = i * (reading.count + 1) + j
            if let cached = memo[key] {
                return cached
            }
            let result: Bool
            if let expected = pattern[i] {
                result = j < reading.count && reading[j] == expected && matches(i + 1, j + 1)
            } else {
                result = ((j + 1)..<(reading.count + 1)).contains { matches(i + 1, $0) }
            }
            memo[key] = result
            return result
        }
        let lengths = (1..<(reading.count + 1)).filter { matches(1, $0) }
        guard lengths.count == 1 else { return nil }
        let wordYomi = String(reading[..<lengths[0]])
        guard wordYomi.isHiragana else { return nil }
        return (yomi: wordYomi, word: String(characters[..<wordLength]))
    }

    /// カタカナ 1 文字をひらがなにする。カタカナでなければそのまま
    nonisolated private static func hiragana(of character: Character) -> Character {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first,
              (0x30A1...0x30F6).contains(scalar.value),
              let converted = Unicode.Scalar(scalar.value - 0x60) else {
            return character
        }
        return Character(converted)
    }

    /// ライブ変換1回に使える秒数。句読点で確定するときに結果を待つ上限にも使う
    static let liveConversionTimeLimit: TimeInterval = 0.3

    /**
     * この▽の入力にライブ変換を使うか。結果が届く前 (まだかなで表示しているとき) も含む。
     *
     * ライブ変換中は▽にライブ変換の結果を出すので、動的補完の先頭の候補は▽の後ろに薄く出さない (``displayTextWithPrediction()``)。
     * 単語登録中、カーソルを動かしているとき、ひらがな以外ではライブ変換を使わない。
     */
    @MainActor private func usesLiveConversion(composing: ComposingState, specialState: SpecialState?) -> Bool {
        Global.liveConversion && Global.candidateRanker.scorer != nil && state.inputMode == .hiragana && specialState == nil
            && composing.isShift && composing.cursor == nil && composing.fixedWorkaroundText == nil
    }

    /**
     * 句読点で確定する設定 (``Global/fixByPunctuation``) で、確定のきっかけにする句読点と記号 (ローマ字かな変換の結果)。
     *
     * "？" "！" は「？と！を全角で入力する」 (``Punctuation/fullWidthMarks``) がオンのときやローマ字かな変換ルールにあるとき、
     * "?" "!" はどちらでもなく、打ったまま半角で入れるとき。
     */
    static let fixingPunctuations: Set<String> = ["、", "。", "，", "．", "？", "！", "?", "!"]

    /// 補完候補を出しているとき、ピリオドキーで先頭の補完候補を確定するか
    @MainActor private func fixesCompletionByPeriod(composing: ComposingState, specialState: SpecialState?) -> Bool {
        Global.fixedCompletionByPeriod && !usesLiveConversion(composing: composing, specialState: specialState)
            && !(composing.cursor == nil && typesFixingPunctuation(romaji: composing.romaji, input: "."))
    }

    /// 句読点で確定する設定のとき、未確定ローマ字のあとにこのキーを打つと句読点になるか
    @MainActor private func typesFixingPunctuation(romaji: String, input: String) -> Bool {
        guard Global.fixByPunctuation,
              let kana = Global.kanaRule.convert(romaji + input, punctuation: Global.punctuation).kakutei?.kana else {
            return false
        }
        return Self.fixingPunctuations.contains(kana)
    }

    /**
     * 句読点で確定する設定 (``Global/fixByPunctuation``) のとき、読みの入力中 (▽) に句読点か "?" "!" を打ったら、
     * ▽の表示どおりに確定してから句読点を入れる (「▽あめがふった」で「。」を打つと、ライブ変換の表示なら「雨が降った。」を確定)。
     *
     * 確定のしかたは Enter と同じで、ライブ変換の表示なら先頭の漢字の部分をユーザー辞書に登録する。
     * 未確定ローマ字は捨てる (「n」は句読点を打った時点で「ん」になっている)。
     * 送り仮名の入力中、カーソルを動かしているとき、読みが空のときは何もしない (これまでどおり句読点を読みに付ける)。
     *
     * - Parameters:
     *   - moji: 打ったキーのローマ字かな変換の結果。ルールにない "?" "!" は打った文字そのもの
     *   - composing: 句読点を付ける前の状態
     * - Returns: 確定したら true
     */
    @MainActor private func fixComposingByPunctuation(_ moji: Romaji.Moji, composing: ComposingState, specialState: SpecialState?) -> Bool {
        guard Global.fixByPunctuation, Self.fixingPunctuations.contains(moji.kana), composing.isShift,
              composing.okuri == nil, composing.cursor == nil, !composing.text.isEmpty else {
            return false
        }
        // 単語登録中はライブ変換の結果を表示していないので、かなのまま確定する (``displayTextWithPrediction()``)
        let live = specialState == nil ? liveConversionTextForFix(composing: composing) : nil
        if let live {
            addLiveConversionToUserDict(text: live, yomi: composing.text.joined())
        }
        let shown = live ?? composing.string(for: state.inputMode, kanaRule: nil)
        liveConversion = nil
        state.inputMethod = .normal
        addFixedText(shown + moji.string(for: state.inputMode))
        return true
    }

    /**
     * 句読点で確定するときのライブ変換の表示。今の読み全体の結果がまだ届いていなければ、少しだけ待つ。
     *
     * 句読点は読みに続けて打つので、Enter のように表示を見てから押すとは限らない。結果が届く前に確定すると
     * かなのまま (前の読みの結果 + 続きのかな) になってしまうので、裏で頼んでいる変換の結果を待つ。
     * 今の読みでまだ頼んでいなければ (「n」が句読点で「ん」になったときなど) その場で変換する。
     * どちらも ``liveConversionTimeLimit`` までに届かなければ、今の表示 (``liveConversionText(composing:)``) のまま確定する。
     * バックスペースでライブ変換を取り消した読みなら、待たずに今の表示のまま確定する。
     */
    @MainActor private func liveConversionTextForFix(composing: ComposingState) -> String? {
        let shown = liveConversionText(composing: composing)
        let yomi = composing.text.joined()
        guard Global.liveConversion, state.inputMode == .hiragana, composing.isShift, composing.cursor == nil,
              composing.fixedWorkaroundText == nil, liveConversion?.yomi != yomi, revertedLiveConversionYomi != yomi,
              let scorer = Global.candidateRanker.scorer else {
            return shown
        }
        if let learned = learnedLiveConversion(yomi: yomi) {
            return learned
        }
        let deadline = Date(timeIntervalSinceNow: Self.liveConversionTimeLimit)
        let text: String?
        if let pending = pendingLiveConversion, pending.yomi == yomi {
            text = pending.wait(until: deadline)
        } else {
            let context = contextBuffer.suffix(Global.candidateRanker.contextLength)
            text = Self.convert(scorer: scorer, context: context, yomi: yomi, learned: learnedLiveConversionHead(yomi: yomi), deadline: deadline)
        }
        if text == nil {
            logger.info("句読点で確定する前にライブ変換が間に合いませんでした")
        }
        return text ?? shown
    }

    /**
     * 読みが変わったときに呼ぶ。ライブ変換が有効なら、裏で読み全体の変換を頼み、結果が届いたら未確定文字列を置き換える。
     *
     * 読み全体がユーザー辞書にあるときは言語モデルに頼まず、前回選んだ語 (``learnedLiveConversion(yomi:)``) をすぐに表示する。
     * 読みの先頭だけがユーザー辞書にあるときは、もっと長い見出しに一致しないかぎり、その語を残して続きを変換する (``LearnedHead``)。
     *
     * - Parameter yomi: 今の読み (ひらがな、未確定ローマ字を含まない)。読みの入力中でなければ空文字列
     */
    @MainActor func requestLiveConversion(yomi: String) {
        // 送り仮名の入力中は読みが変わらないので、送り仮名を始める前の読みの結果をそのまま使う
        if yomi.isEmpty, case .composing(let composing) = state.inputMethod, composing.okuri != nil {
            return
        }
        // バックスペースで前の表示に戻したあとは、読みが変わるまで変換し直さない (送り仮名の入力をやめて同じ読みに戻ったときなど)
        if let reverted = revertedLiveConversionYomi {
            if reverted == yomi {
                return
            }
            revertedLiveConversionYomi = nil
        }
        if let rejected = rejectedLearnedYomi, !LearnedHead.normalize(yomi).hasPrefix(rejected) {
            rejectedLearnedYomi = nil
        }
        liveConversionGeneration += 1
        let generation = liveConversionGeneration
        guard Global.liveConversion, !yomi.isEmpty, state.inputMode == .hiragana,
              let scorer = Global.candidateRanker.scorer else {
            liveConversion = nil
            pendingLiveConversion = nil
            return
        }
        if liveConversion?.yomi == yomi {
            return
        }
        if let learned = learnedLiveConversion(yomi: yomi) {
            // 取り消した語でも、読みを打ち直してもう一度見えたあとは、続きを打てば残す
            rejectedLearnedYomi = nil
            showLiveConversion(yomi: yomi, text: learned)
            return
        }
        let context = contextBuffer.suffix(Global.candidateRanker.contextLength)
        let request = LiveConversionRequest(yomi: yomi)
        pendingLiveConversion = request
        // メインスレッドが句読点での確定で結果を待っていても進むよう、Task を待たずにすぐ頼む
        Self.convertInBackground(scorer: scorer, context: context, request: request, learned: learnedLiveConversionHead(yomi: yomi))
        Task { @MainActor [weak self] in
            let text = await request.value()
            guard let self, generation == self.liveConversionGeneration, let text else { return }
            guard case .composing(let composing) = self.state.inputMethod, composing.text.joined() == yomi else { return }
            self.showLiveConversion(yomi: yomi, text: text)
        }
    }

    /// 今の読みのライブ変換の結果で▽の表示を置き換える。表示が変わったら、バックスペースで戻せるように前の表示を覚える
    @MainActor private func showLiveConversion(yomi: String, text: String) {
        if !lastKeyDeletes, state.specialState == nil, case .composing(let composing) = state.inputMethod,
           composing.cursor == nil, composing.text.joined() == yomi {
            let shown = liveConversionText(composing: composing)
            if (shown ?? yomi) != text {
                liveConversionUndo = LiveConversionUndo(yomi: yomi, previous: shown == nil ? nil : liveConversion)
            }
        }
        liveConversion = (yomi: yomi, text: text)
        inputMethodEventSubject.send(.markedText(displayTextWithPrediction()))
    }

    /**
     * ライブ変換で▽の表示が変わった直後のバックスペースで、1 文字消さずに、変わる前の表示に戻す。
     *
     * 「▽今日は」に続けて「い」を打って「▽今日は胃」になったら、「▽今日はい」に戻す。読みと未確定ローマ字は変えない。
     * もう一度押すと、ふつうのバックスペースとして 1 文字消す。
     *
     * - Returns: 戻したら true。読みが変わっているなど、戻せないときは何もせず false
     */
    @MainActor private func revertLiveConversion(_ undo: LiveConversionUndo) -> Bool {
        guard state.specialState == nil, case .composing(let composing) = state.inputMethod,
              liveConversionText(composing: composing) != nil,
              composing.text.joined() == undo.yomi, liveConversion?.yomi == undo.yomi else {
            return false
        }
        if let head = learnedLiveHead(yomi: undo.yomi), head.yomi == LearnedHead.normalize(undo.yomi), liveConversion?.text == head.text {
            rejectedLearnedYomi = head.yomi
        }
        liveConversion = undo.previous
        revertedLiveConversionYomi = undo.yomi
        inputMethodEventSubject.send(.markedText(displayTextWithPrediction()))
        return true
    }

    /**
     * ライブ変換で、読み全体がユーザー辞書にあるときに表示する語。ユーザー辞書の先頭の語 (前回選んだ語) で、なければ nil。
     *
     * 変換で前回選んだ候補を先頭に固定する (``CandidateRanker/protectedCount(_:hasContext:inUserDict:)``) のと同じく、
     * 文脈によらず学習した語を使う。スペースで変換したときの最初の候補と同じになる。
     */
    @MainActor func learnedLiveConversion(yomi: String) -> String? {
        Global.dictionary.refer(LearnedHead.normalize(yomi), option: nil).first?.word
    }

    /// ライブ変換で読みの先頭に残す学習した語と、それより長い見出しを探す辞書
    private struct LearnedLiveHead: Sendable {
        let head: LearnedHead
        let dictionary: UserDict.Snapshot
    }

    /// ライブ変換で読みの先頭に残す学習した語。ないときや、バックスペースで取り消した語のときは nil
    @MainActor private func learnedLiveHead(yomi: String) -> LearnedHead? {
        let head = LearnedHead.find(yomi: LearnedHead.normalize(yomi)) { Global.dictionary.refer($0, option: nil).first?.word }
        return head?.yomi == rejectedLearnedYomi ? nil : head
    }

    /// 裏で変換するときに渡す、残す語と今の辞書。残す語がなければ nil
    @MainActor private func learnedLiveConversionHead(yomi: String) -> LearnedLiveHead? {
        learnedLiveHead(yomi: yomi).map { LearnedLiveHead(head: $0, dictionary: Global.dictionary.snapshot()) }
    }

    /**
     * 言語モデルでの変換。読みの数字は半角で渡し、全角で打った数字があれば結果の数字も全角にする。
     *
     * 学習した語を残すときは、まず読み全体を変換し、その結果をそのまま使えるか (``LearnedHead/accepts(_:yomi:words:)``) を調べる。
     * 使えなければ、先頭を学習した語に決めて続きを変換し直す。どちらも deadline までに終わらなければ nil
     * (表示は、前の結果のうしろに続きのかなを付けたまま)。
     */
    private nonisolated static func convert(scorer: any CandidateScorer, context: String, yomi: String, learned: LearnedLiveHead?,
                                            deadline: Date) -> String? {
        let hankaku = yomi.toHankakuDigits()
        var text = scorer.convert(context: context, yomi: hankaku, deadline: deadline)
        if let learned {
            let normalized = LearnedHead.normalize(yomi)
            let accepted = text.map { converted in
                learned.head.accepts(converted, yomi: normalized) { midashi, okuri in
                    learned.dictionary.referDicts(midashi, option: okuri.map { .okuri($0) }, findFromAllDicts: true).map(\.word)
                }
            } ?? false
            if !accepted {
                text = learned.head.yomi == normalized
                    ? learned.head.text
                    : scorer.convert(context: context, yomi: hankaku, prefix: learned.head.text, deadline: deadline)
            }
        }
        return hankaku == yomi ? text : text?.toZenkakuDigits()
    }

    /**
     * 変換で打ち間違いを直す (``TypoCorrection``) ときの、送り仮名の前の読みとその打鍵。
     *
     * ▽で覚えた打鍵 (``composingKeys``) の先頭から、かなにすると送り仮名の前の読みになるところまでを使う
     * (送り仮名の打鍵や、変換を始めたスペースは含めない)。合わないとき (カーソルを動かした、補完で読みを置き換えたなど) は
     * 読みのかなを打鍵に戻したもの (``FuzzyCompletion/keys(of:kanaRule:)``)。
     */
    @MainActor private func typoCorrectionKeys(composing: ComposingState) -> (stem: String, keys: String)? {
        guard composing.isShift, composing.cursor == nil, [.hiragana, .katakana, .hankaku].contains(state.inputMode),
              let kanaRule = Global.kanaRule, !Global.kanaInput else {
            // かな入力の打鍵はローマ字ではないので、打ち間違いは直さない
            return nil
        }
        var stem = composing.text.joined().toHankakuDigits()
        if composing.okuri == nil, let moji = kanaRule.table[composing.romaji] {
            stem += moji.kana
        }
        guard !stem.isEmpty else {
            return nil
        }
        var keys = composingKeys
        while !keys.isEmpty {
            let replayed = FuzzyCompletion.replay(keys, kanaRule: kanaRule)
            // 残ったローマ字は "n" のように 1 文字のかなになるときだけ読みに含める (ComposingState.yomi と同じ)
            let yomi: String? = if replayed.romaji.isEmpty {
                replayed.text
            } else {
                kanaRule.table[replayed.romaji].map { replayed.text + $0.kana }
            }
            if yomi == stem {
                return (stem, keys)
            }
            keys.removeLast()
        }
        return FuzzyCompletion.keys(of: stem, kanaRule: kanaRule).map { (stem, $0) }
    }

    /**
     * 変換で打ち間違いを直した候補 (``TypoCorrection``)。
     *
     * 設定が切れているとき、言語モデルがないとき、直した候補がないとき、打った読みのままのほうがもっともらしいとき、
     * 採点が時間内に終わらないときは nil (これまでどおり単語登録に入る)。
     *
     * - Parameters:
     *   - stem: 打った読み (送り仮名の前)
     *   - keys: その打鍵
     *   - okuri: 送り仮名。送りなしは nil
     *   - excluded: 出さない表記 (見せた候補)
     */
    @MainActor private func typoCorrectionCandidate(stem: String, keys: String, okuri: [Romaji.Moji]?, excluded: Set<String>) -> Candidate? {
        guard Global.fixTyposInConversion, let scorer = Global.candidateRanker.scorer, let kanaRule = Global.kanaRule else {
            return nil
        }
        if let okuri, okuri.isEmpty {
            return nil
        }
        let okuriConsonant = okuri?.first?.firstRomaji
        let okuriKana = okuri?.map(\.kana).joined()
        let option: DictReferringOption? = okuriKana.map { .okuri($0) }
        let start = Date()
        let snapshot = Global.dictionary.snapshot()
        let entries = TypoCorrection.entries(keys: keys,
                                             typedYomi: stem,
                                             okuriConsonant: okuriConsonant,
                                             excluded: excluded,
                                             kanaRule: kanaRule) { midashi in
            snapshot.referDicts(midashi.replacing("う゛", with: "ゔ"), option: option, findFromAllDicts: true)
        }
        guard !entries.isEmpty else {
            return nil
        }
        let suffix = okuriKana ?? ""
        let context = contextBuffer.suffix(Global.candidateRanker.contextLength)
        // 打った読みが打ち間違いでないときの表記の代わりとして、カタカナ・ひらがなと、言語モデルで変換したもの (ライブ変換と同じ) も採点する。
        // 辞書にない複合語 (読み分け) やカタカナ語を正しく打ったときに、直した語を出さないため
        var baseline = TypoCorrection.baselineWords(typedYomi: stem).map { $0 + suffix }
        let converted: String? = if okuri == nil, let liveConversion, liveConversion.yomi == stem {
            liveConversion.text
        } else {
            scorer.convert(context: context, yomi: stem + suffix, deadline: Date(timeIntervalSinceNow: TypoCorrection.timeBudget))
        }
        if let converted, !converted.isEmpty, !baseline.contains(converted) {
            baseline.append(converted)
        }
        let scored = entries.map { (yomi: $0.yomi + suffix, word: $0.candidate.word + suffix) }
            + baseline.map { (yomi: stem + suffix, word: $0) }
        let scores = scorer.scoreCompletions(context: context,
                                             entries: scored,
                                             deadline: Date(timeIntervalSinceNow: TypoCorrection.timeBudget))
        let picked = TypoCorrection.pick(entries,
                                         scores: scores,
                                         baselineCount: baseline.count,
                                         beta: Global.candidateRanker.policy.beta)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let result = scores == nil ? "採点できず出さない" : (picked == nil ? "打った読みのほうがもっともらしいので出さない" : "出す")
        logger.info("打ち間違いを直した候補 \(entries.count) 個を採点しました (\(ms) ms、\(result, privacy: .public))")
        return picked.map { TypoCorrection.candidate(for: entries[$0], okuriConsonant: okuriConsonant, okuri: okuriKana) }
    }

    /**
     * 候補を最後まで見たときに出す、打ち間違いを直した候補 (``TypoCorrection``)。見せた候補と同じ表記は出さない。
     *
     * 動的補完から選んでいるとき、もう直した候補を出したとき、単語登録で削除するか質問しているときは nil。
     */
    @MainActor private func typoCorrectionCandidate(afterAllOf selecting: SelectingState, specialState: SpecialState?) -> Candidate? {
        if let specialState, case .unregister = specialState {
            return nil
        }
        guard !selecting.completion, !selecting.candidates.contains(where: TypoCorrection.isCorrection) else {
            return nil
        }
        let stemAndKeys: (stem: String, keys: String)
        if let conversionKeys, conversionKeys.yomi == selecting.yomi {
            stemAndKeys = (conversionKeys.stem, conversionKeys.keys)
        } else if let keys = typoCorrectionKeys(composing: selecting.prev.composing) {
            stemAndKeys = keys
        } else {
            return nil
        }
        return typoCorrectionCandidate(stem: stemAndKeys.stem,
                                       keys: stemAndKeys.keys,
                                       okuri: selecting.prev.composing.okuri,
                                       excluded: Set(selecting.candidates.map(\.word)))
    }

    /**
     * 単語登録に入ったときに呼ぶ。辞書にない語の案 (``UnknownWordSuggestion``) を裏で言語モデルに頼み、
     * 届いたときにまだ同じ単語登録で登録欄が空なら、案を登録欄に薄く出す (``RegisterState/suggestion``)。
     *
     * - Parameter shown: 単語登録に入る前に見せた辞書の候補 (送り仮名を含まない)。これらは案にしない
     */
    @MainActor func requestRegisterSuggestion(shown: [String]) {
        registerSuggestionGeneration += 1
        let generation = registerSuggestionGeneration
        guard Global.suggestUnknownWords, let scorer = Global.candidateRanker.scorer,
              case .register(let registerState, _) = state.specialState,
              let reading = UnknownWordSuggestion.reading(of: registerState) else {
            return
        }
        let context = contextBuffer.suffix(Global.candidateRanker.contextLength)
        let yomi = registerState.yomi
        Task { @MainActor [weak self] in
            let word = await Self.suggestInBackground(scorer: scorer, context: context, reading: reading, shown: shown)
            // 単語登録中に単語登録してやめたときなどは、別の読みの単語登録に戻っていることがある
            guard let self, generation == self.registerSuggestionGeneration, let word else { return }
            guard case .register(let current, let prev) = self.state.specialState, current.yomi == yomi,
                  current.text.isEmpty, current.suggestion == nil else { return }
            var updated = current
            updated.suggestion = word
            self.state.specialState = .register(updated, prev: prev)
            self.inputMethodEventSubject.send(.markedText(self.displayTextWithPrediction()))
        }
    }

    /// 採点サービスの応答を同期的に待つので、メインスレッドを止めないよう別のスレッドで案を作る
    private nonisolated static func suggestInBackground(scorer: any CandidateScorer,
                                                        context: String,
                                                        reading: UnknownWordSuggestion.Reading,
                                                        shown: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let okuri = reading.okuri ?? ""
                let suggestions = scorer.suggest(context: context,
                                                 yomi: reading.kana,
                                                 okuri: reading.okuri,
                                                 excluded: shown.map { $0 + okuri },
                                                 count: UnknownWordSuggestion.candidateCount,
                                                 deadline: Date(timeIntervalSinceNow: UnknownWordSuggestion.timeBudget))
                let word = suggestions.flatMap { UnknownWordSuggestion.pick($0, reading: reading, excluded: Set(shown)) }
                continuation.resume(returning: word)
            }
        }
    }

    /// 採点サービスの応答を同期的に待つので、メインスレッドを止めないよう別のスレッドで変換する。
    /// 結果は ``LiveConversionRequest`` に入れる (非同期でも、句読点で確定するときは同期的にも待てる)
    private nonisolated static func convertInBackground(scorer: any CandidateScorer, context: String, request: LiveConversionRequest,
                                                        learned: LearnedLiveHead?) {
        let timeLimit = liveConversionTimeLimit
        DispatchQueue.global(qos: .userInitiated).async {
            request.finish(Self.convert(scorer: scorer, context: context, yomi: request.yomi, learned: learned,
                                        deadline: Date(timeIntervalSinceNow: timeLimit)))
        }
    }
}

extension StateMachine {
    /// 動的補完 (変換候補の補完) の候補を選んだ状態を返す
    @MainActor private func completionSelectingState(_ candidateWords: [Candidate], index: Int, composing: ComposingState) -> SelectingState {
        let trimmedComposing = composing.trim(kanaRule: Global.kanaRule)
        let yomiText = trimmedComposing.yomi(for: state.inputMode, kanaRule: Global.kanaRule)
        return SelectingState(
            prev: SelectingState.PrevState(mode: state.inputMode, composing: trimmedComposing),
            yomi: yomiText,
            candidates: candidateWords,
            candidateIndex: index,
            remain: composing.remain(),
            completion: true,
        )
    }

    /// 動的補完 (変換候補の補完) の候補から選ぶ状態に移る
    @MainActor func selectCompletionCandidate(_ candidateWords: [Candidate], index: Int, composing: ComposingState) {
        let selectingState = completionSelectingState(candidateWords, index: index, composing: composing)
        updateCandidates(selecting: selectingState)
        state.inputMethod = .selecting(selectingState)
        updateMarkedText()
    }

    /**
     * 予測入力の候補 (確定した文の続き) を出しているときのキー操作を処理する。
     *
     * Tab か上下で候補を選び始め、選んでいるあいだは Tab・Shift-Tab・上下で選ぶ候補を変え、Enter か選択キーで確定、
     * キャンセルで消す。それ以外のキーを打ったら予測を消して、そのキーは普通に処理する。
     *
     * - Returns: 処理したときは true、普通に処理するときは nil
     */
    @MainActor private func handleNextWords(_ action: Action) -> Bool? {
        guard case .normal = state.inputMethod, state.specialState == nil else {
            clearNextWords()
            return nil
        }
        let count = nextWords.count
        let shift = action.shiftIsPressed()
        logger.info("予測入力の候補を出しているときのキー: \(String(describing: action.keyBind), privacy: .public) (選択中 \(String(describing: self.nextWordIndex), privacy: .public))")
        guard let index = nextWordIndex else {
            // Tab か下 (↓、Ctrl-N) で先頭から、上 (↑、Ctrl-P) で末尾から選び始める
            switch action.keyBind {
            case .tab where !shift, .down:
                selectNextWord(0)
                return true
            case .up:
                selectNextWord(count - 1)
                return true
            default:
                break
            }
            // 先頭の候補を薄い未確定文字列として出しているときは、Enter で表示どおりに確定し、キャンセルで消す
            if nextWordMarkedTextShown {
                if action.keyBind == .enter {
                    fixNextWord(nextWords[0])
                    return true
                } else if action.keyBind == .cancel {
                    clearNextWords()
                    return true
                }
            }
            clearNextWords()
            return nil
        }
        switch action.keyBind {
        case .tab:
            selectNextWord((index + (shift ? count - 1 : 1)) % count)
            return true
        case .down:
            selectNextWord((index + 1) % count)
            return true
        case .up:
            selectNextWord((index + count - 1) % count)
            return true
        case .enter:
            fixNextWord(nextWords[index])
            return true
        case .cancel:
            clearNextWords()
            return true
        default:
            let modifiers = action.event.modifierFlags.intersection([.shift, .control, .command, .option])
            if modifiers == (kanaInputKey(action) != nil ? [.shift] : []), let first = action.event.charactersIgnoringModifiers?.lowercased().first,
               let selected = Global.selectCandidateKeys.firstIndex(of: first), selected < count {
                fixNextWord(nextWords[selected])
                return true
            }
            clearNextWords()
            return nil
        }
    }

    /// 予測入力の候補を選ぶ。変換候補パネルに出して選んでいる候補を示す
    @MainActor private func selectNextWord(_ index: Int) {
        let wasSelecting = nextWordIndex != nil
        nextWordIndex = index
        if !wasSelecting {
            // 補完候補パネルの表示は消して、変換候補パネルで選ぶ
            nextWordEventSubject.send([])
        }
        // 選んでいる候補は未確定文字列としてカーソル位置にも出す (変換候補パネルを出せないアプリでもわかるように)
        nextWordMarkedTextShown = true
        inputMethodEventSubject.send(.markedText(MarkedText([.markerSelect, .emphasized(nextWords[index])])))
        let words = nextWords.map { Candidate($0) }
        candidateEventSubject.send(Candidates(page: Candidates.Page(words: words, current: 0, total: 1), selected: words[index]))
    }

    /// 予測入力の候補で確定する。確定したらその続きをまた予測する
    @MainActor private func fixNextWord(_ word: String) {
        // 選んでいる候補の未確定文字列は確定した文字列で置き換わるので消さない
        clearNextWords(removesMarkedText: false)
        addFixedText(word)
        requestNextWords()
    }

    /// 予測入力の候補を消す。選んでいる途中なら、選んでいる候補の未確定文字列も消す (`removesMarkedText` が true のとき)
    func clearNextWords(removesMarkedText: Bool = true) {
        guard !nextWords.isEmpty else { return }
        logger.info("予測入力の候補を消します")
        let wasSelecting = nextWordIndex != nil
        nextWords = []
        nextWordIndex = nil
        nextWordEventSubject.send([])
        if wasSelecting {
            candidateEventSubject.send(nil)
        }
        if nextWordMarkedTextShown {
            nextWordMarkedTextShown = false
            if removesMarkedText {
                inputMethodEventSubject.send(.markedText(MarkedText([])))
            }
        }
    }

    /// 入力前の状態で、確定した文の続きを予測する。結果が届く前にキーを打っていたら捨てる
    @MainActor func requestNextWords() {
        guard Global.predictNextWords, state.inputMode == .hiragana, state.specialState == nil,
              case .normal = state.inputMethod, let scorer = Global.candidateRanker.scorer else {
            return
        }
        let context = contextBuffer.suffix(Global.candidateRanker.contextLength)
        guard !context.isEmpty else { return }
        let generation = nextWordGeneration
        Task { @MainActor [weak self] in
            let words = await Self.predictInBackground(scorer: scorer, context: context)
            guard let self, generation == self.nextWordGeneration, let words, !words.isEmpty,
                  case .normal = self.state.inputMethod, self.state.specialState == nil else { return }
            self.nextWords = words
            self.nextWordIndex = nil
            logger.info("予測入力の候補を \(words.count) 個出します")
            self.nextWordEventSubject.send(words)
            if self.showsNextWordAsMarkedText {
                self.nextWordMarkedTextShown = true
                self.inputMethodEventSubject.send(.markedText(MarkedText([.cursor, .prediction(words[0])])))
            }
        }
    }

    /// 採点サービスの応答を同期的に待つので、メインスレッドを止めないよう別のスレッドで予測する
    private nonisolated static func predictInBackground(scorer: any CandidateScorer, context: String) async -> [String]? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: scorer.predict(context: context,
                                                              count: nextWordCount,
                                                              deadline: Date(timeIntervalSinceNow: 0.5)))
            }
        }
    }
}

// MARK: - かな入力
extension StateMachine {
    /// かな入力で、このキーで入れるかな、数字、記号。ローマ字入力のとき、英数モードのとき (Abbrev を含む)、操作に使うキーのときは nil
    @MainActor private func kanaInputKey(_ action: Action) -> KanaInput.Key? {
        guard Global.kanaInput, state.inputMode.isKana, action.keyBind == nil else { return nil }
        return KanaInput.key(for: action.event, punctuation: Global.punctuation) ?? KanaInput.symbol(for: action.event).map { .symbol($0) }
    }

    /**
     * かな入力のかなのキーと、Option を押しながら打った数字と記号を処理する。
     *
     * 変換候補の選択中は、これまでどおり候補を選ぶか確定してから、そのキーをもう一度ここで処理する。
     *
     * - Returns: 処理したときは true、ほかのキーと同じように処理するときは nil
     */
    @MainActor private func handleKanaInput(_ key: KanaInput.Key, action: Action) -> Bool? {
        switch state.inputMethod {
        case .normal:
            inputKana(key, pending: "")
            return true
        case .composing(let composing):
            if let fixedWorkaroundText = composing.fixedWorkaroundText, state.specialState == nil {
                state.inputMethod = .normal
                if case .soundMark(let mark) = key, let kana = fixedWorkaroundText.soundMarkBase.flatMap({ mark.applied(to: $0) }) {
                    addFixedText(KanaInput.moji(kana).string(for: state.inputMode))
                } else {
                    inputKana(key, pending: fixedWorkaroundText.text)
                }
                return true
            }
            if key == .symbol("."), composing.okuri == nil, case .candidates(let words) = completion, words.first?.original != nil,
               fixesCompletionByPeriod(composing: composing.resetRomaji(), specialState: state.specialState) {
                // 補完候補をピリオドキーで確定する設定では、Option-. で確定する
                return nil
            }
            return handleKanaComposing(key, action: action, composing: composing)
        case .selecting:
            return nil
        }
    }

    /**
     * 読みの入力中でないときにかなを打ったとき。
     *
     * 濁点か半濁点が付くかなは、次のキーまで未確定文字列にしておく。それ以外はすぐに確定する。
     *
     * - Parameter pending: 前に打って未確定文字列にしていた文字。先に確定する
     */
    @MainActor private func inputKana(_ key: KanaInput.Key, pending: String) {
        let kana: String
        var moji: Romaji.Moji?
        switch key {
        case .kana(let text):
            kana = text
        case .symbol(let text):
            kana = text
            moji = KanaInput.symbolMoji(text, punctuation: Global.punctuation)
        case .soundMark(let mark):
            // 単語登録中は確定した文字も手元にあるので、そのまま付け直す
            if case .register(let registerState, let prev) = state.specialState,
               let replaced = registerState.applying(mark) {
                state.specialState = .register(replaced, prev: prev)
                updateMarkedText()
                return
            }
            kana = mark.text
        }
        let text = (moji ?? KanaInput.moji(kana)).string(for: state.inputMode)
        if state.specialState != nil {
            addFixedText(text)
        } else if KanaInput.takesSoundMark(kana) || enableMarkedTextWorkaround {
            if !pending.isEmpty {
                addFixedText(pending)
            }
            state.inputMethod = .composing(
                ComposingState(isShift: false, text: [], romaji: "",
                               fixedWorkaroundText: FixedWorkaroundText(text: text, displayText: text,
                                                                        soundMarkBase: KanaInput.takesSoundMark(kana) ? kana : nil)))
            updateMarkedText()
        } else if pending.isEmpty {
            // 数字と記号は半角でも、Option を押している元のキーとは違う文字になる
            addFixedCharacter(text, specialState: nil, differsFromKey: moji != nil)
        } else {
            addFixedText(pending + text)
        }
    }

    /// 読みか送り仮名の入力中 (▽) にかなを打ったとき
    @MainActor private func handleKanaComposing(_ key: KanaInput.Key, action: Action, composing: ComposingState) -> Bool {
        // ローマ字入力から切り替えたときに残っている未確定のローマ字は捨てる
        let composing = composing.resetRomaji()
        if let okuri = composing.okuri {
            return handleKanaComposingOkuri(key, action: action, composing: composing, okuri: okuri.map(\.kana))
        }
        let kana: String
        var moji: Romaji.Moji?
        switch key {
        case .symbol(let text):
            kana = text
            moji = KanaInput.symbolMoji(text, punctuation: Global.punctuation)
            liveConversionBeforeKana = nil
        case .kana(let text):
            kana = text
            liveConversionBeforeKana = KanaInput.takesSoundMark(kana) ? liveConversion : nil
        case .soundMark(let mark):
            if let replaced = composing.applying(mark) {
                let yomi = replaced.text.joined()
                if let live = liveConversion, !yomi.hasPrefix(live.yomi), let before = liveConversionBeforeKana, yomi.hasPrefix(before.yomi) {
                    liveConversion = before
                }
                liveConversionBeforeKana = nil
                state.inputMethod = .composing(replaced)
                updateMarkedText()
                return true
            }
            kana = mark.text
        }
        return handleComposingPrintable(input: "",
                                        converted: Romaji.ConvertedMoji(input: "", kakutei: moji ?? KanaInput.moji(kana)),
                                        action: action,
                                        composing: composing,
                                        specialState: state.specialState)
    }

    /**
     * 送り仮名の入力中にかなを打ったとき。
     *
     * ローマ字で打ったときと同じ送り仮名になるように、「っ」と「ん」は次のかなを待つ (「買った」は「▽か*った」)。
     * それ以外のかなはすぐに変換する。濁点か半濁点が付くかななら、続けて打ったときに変換し直せるように覚えておく。
     */
    @MainActor private func handleKanaComposingOkuri(_ key: KanaInput.Key, action: Action, composing: ComposingState, okuri: [String]) -> Bool {
        guard case .kana(let kana) = key, kana.isHiragana else {
            // 数字と記号は送り仮名にならない。「っ」か「ん」で待っていたなら、そこまでを送り仮名として変換してから記号を入れる
            if !okuri.isEmpty {
                _ = handleComposingStartConvert(action, composing: composing, specialState: state.specialState)
                return handle(action)
            }
            return true
        }
        let newComposing = composing.with(okuri: KanaInput.okuri(okuri + [kana]))
        if kana == "っ" || kana == "ん" {
            state.inputMethod = .composing(newComposing)
            updateMarkedText()
            return true
        }
        let takesSoundMark = KanaInput.takesSoundMark(kana)
        let handled = handleComposingStartConvert(action, composing: newComposing, specialState: state.specialState,
                                                  waitsForSoundMark: takesSoundMark)
        if takesSoundMark {
            let isWaiting = if case .composing = state.inputMethod { true } else { false }
            kanaOkuri = KanaOkuri(composing: composing, kana: kana, isWaiting: isWaiting)
        }
        return handled
    }

    /**
     * かな入力で、濁点か半濁点が付く送り仮名を打った次のキーを処理する。
     *
     * 濁点か半濁点なら、付けた送り仮名で変換し直す (「▽およ*く」のあとの「゛」で「泳ぐ」)。
     * 候補がなくて待っていたときにほかのキーを打ったら、単語登録など、待たずに進むはずだったところまで進めてからそのキーを処理する。
     * スペース、Enter、C-j、かなキーは、進めるだけにする。
     *
     * - Returns: 処理したときは handle の返り値、ふつうに処理するときは nil
     */
    @MainActor private func handleKanaOkuri(_ action: Action) -> Bool? {
        guard let kanaOkuri else { return nil }
        self.kanaOkuri = nil
        switch state.inputMethod {
        case .normal:
            // クリックなど、キー以外で確定した
            return nil
        case .composing(let current):
            guard kanaOkuri.isWaiting, current.okuri != nil else { return nil }
        case .selecting:
            guard !kanaOkuri.isWaiting else { return nil }
        }
        if case .soundMark(let mark) = kanaInputKey(action), let kana = mark.applied(to: kanaOkuri.kana) {
            if case .selecting = state.inputMethod {
                updateCandidates(selecting: nil)
            }
            let okuri = (kanaOkuri.composing.okuri ?? []).map(\.kana) + [kana]
            return handleComposingStartConvert(action.asKanaInput(),
                                               composing: kanaOkuri.composing.with(okuri: KanaInput.okuri(okuri)),
                                               specialState: state.specialState)
        }
        guard case .composing(let current) = state.inputMethod else { return nil }
        switch action.keyBind {
        case .backspace, .cancel:
            return nil
        case .space, .enter, .hiragana, .stickyShift:
            return handleComposingStartConvert(action, composing: current, specialState: state.specialState)
        default:
            _ = handleComposingStartConvert(action, composing: current, specialState: state.specialState)
            return handleAction(action)
        }
    }
}

extension StateMachine: CompletionStateProtocol {
    @MainActor func showPrediction() {
        guard Global.showInlinePrediction else { return }
        showsPrediction = true
        inputMethodEventSubject.send(.markedText(displayTextWithPrediction()))
    }

    /**
     * 未確定文字列に、動的補完の先頭の候補を薄い色で付け足したもの。
     *
     * 読みの入力中 (送り仮名なし、カーソルが末尾) で、表示中の補完候補が変換候補で、
     * その先頭の候補の読みが今の読みで始まるときだけ付け足す。それ以外は ``currentDisplayText()`` と同じ。
     */
    func displayTextWithPrediction() -> MarkedText {
        if state.specialState == nil, case .composing(let composing) = state.inputMethod,
           let live = liveConversionText(composing: composing) {
            // 送り仮名の入力中は、読みの部分だけライブ変換の結果にして、送り仮名は通常と同じく "*" の後ろに出す
            let okuriText = composing.okuri.map { "*" + $0.map { $0.string(for: state.inputMode) }.joined() } ?? ""
            return MarkedText([.markerCompose, .plain(live + okuriText + composing.romajiDisplayText(for: state.inputMode, fullWidth: romajiInFullWidth))])
        }
        let text = currentDisplayText()
        if case .register(let registerState, _) = state.specialState, case .normal = state.inputMethod,
           registerState.text.isEmpty, let suggestion = registerState.suggestion {
            // 単語登録の案は登録欄が空のあいだだけ、カーソルの後ろに薄く出す
            var elements = text.elements
            if !elements.contains(.cursor) {
                elements.append(.cursor)
            }
            elements.append(.prediction(suggestion))
            return MarkedText(elements)
        }
        guard showsPrediction, state.specialState == nil,
              case .composing(let composing) = state.inputMethod,
              composing.okuri == nil, composing.cursor == nil,
              case .candidates(let candidates) = completion,
              let first = candidates.first,
              let midashi = first.original?.midashi,
              case let yomi = composing.subText().joined(), !yomi.isEmpty, midashi.hasPrefix(yomi) else {
            return text
        }
        var elements = text.elements
        if !elements.contains(.cursor) {
            elements.append(.cursor)
        }
        elements.append(.prediction(first.word))
        return MarkedText(elements)
    }

    @MainActor var completionContext: ContextBuffer {
        contextBuffer
    }

    /**
     * ▽で読みを打った打鍵を覚える (打ち間違いの補完 ``FuzzyCompletion`` で使う)。
     *
     * キーを処理する前に呼ぶ。動的補完は処理の途中で読みが変わったときに探すので、それまでに打鍵を付け足しておく。
     * ▽の外 (▽を始めるキーを含む) では空から始める。打鍵が読みにならなかったとき (スペース、Enter、▽を始める ; など) も付け足すが、
     * 使うときに今の読みと照らして合わないものは捨てる (``currentComposingKeys``)。
     */
    @MainActor private func recordComposingKey(_ action: Action) {
        if case .composing(let composing) = state.inputMethod, composing.isShift {
            // ▽の途中
        } else {
            composingKeys = ""
        }
        guard !Global.kanaInput, action.event.type == .keyDown, action.event.modifierFlags.isDisjoint(with: [.control, .command, .option]),
              let characters = action.event.charactersIgnoringModifiers?.lowercased(), characters.count == 1 else {
            return
        }
        composingKeys += characters
    }

    /**
     * 読み入力中 (▽、ひらがな・カタカナ・半角カナ、送り仮名なし、カーソルが末尾) なら、今の読みを打った打鍵 (未確定のローマ字を含む)。
     *
     * 覚えた打鍵をローマ字かな変換ルールでかなにして、今の読みと未確定のローマ字に合うかを確かめる。
     * 合わないときは後ろから削って合うところを探す (バックスペースで消したとき)。それでも合わなければ (カーソルを動かした、
     * 補完で読みを置き換えたなど) 読みのかなを打鍵に戻したもの (``FuzzyCompletion/keys(of:kanaRule:)``) を返す。
     */
    @MainActor var currentComposingKeys: String? {
        guard case .composing(let composing) = state.inputMethod, composing.isShift, composing.okuri == nil, composing.cursor == nil,
              [.hiragana, .katakana, .hankaku].contains(state.inputMode), let kanaRule = Global.kanaRule, !Global.kanaInput else {
            // かな入力の打鍵はローマ字ではないので、打ち間違いの補完はしない
            return nil
        }
        let text = composing.text.joined().toHankakuDigits()
        var keys = composingKeys
        while !keys.isEmpty {
            let replayed = FuzzyCompletion.replay(keys, kanaRule: kanaRule)
            if replayed.text == text && replayed.romaji == composing.romaji {
                return keys
            }
            keys.removeLast()
        }
        return FuzzyCompletion.keys(of: text, kanaRule: kanaRule).map { $0 + composing.romaji }
    }

    /// 読み入力中(送り仮名なし)ならその読み文字列。それ以外(変換中・送り仮名入力中・未入力)はnil。
    @MainActor var currentComposingYomi: String? {
        // okuri == nilのチェックはupdateMarkedTextの補完条件と合わせるため(送り仮名入力中は補完しない)
        if case .composing(let composing) = state.inputMethod, composing.okuri == nil {
            return composing.yomi(for: .hiragana, kanaRule: Global.kanaRule)
        }
        return nil
    }
}

/// 裏で頼んでいるライブ変換の結果の入れ物。
/// 結果が届いたら未確定文字列を置き換えるために非同期で待つほか、句読点で確定するときはメインスレッドから同期的にも待てる
final class LiveConversionRequest: @unchecked Sendable {
    /// 変換する読み (ひらがな)
    let yomi: String
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var finished = false
    private var text: String?
    private var waiters: [CheckedContinuation<String?, Never>] = []

    init(yomi: String) {
        self.yomi = yomi
    }

    /// 変換が終わったときに呼ぶ。変換できなかったときは nil
    func finish(_ text: String?) {
        let pending: [CheckedContinuation<String?, Never>] = lock.withLock {
            self.text = text
            self.finished = true
            let pending = self.waiters
            self.waiters = []
            return pending
        }
        semaphore.signal()
        for waiter in pending {
            waiter.resume(returning: text)
        }
    }

    /// 変換が終わるまで (スレッドを止めずに) 待って結果を返す。変換できなかったときは nil
    func value() async -> String? {
        await withCheckedContinuation { continuation in
            let result: (finished: Bool, text: String?) = lock.withLock {
                if !self.finished {
                    self.waiters.append(continuation)
                }
                return (self.finished, self.text)
            }
            if result.finished {
                continuation.resume(returning: result.text)
            }
        }
    }

    /// 変換が終わるまで待って結果を返す。deadline までに終わらなかったときや変換できなかったときは nil
    func wait(until deadline: Date) -> String? {
        guard semaphore.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .success else {
            return nil
        }
        // 何度待ってもすぐ返るように戻しておく
        semaphore.signal()
        return lock.withLock { text }
    }
}
