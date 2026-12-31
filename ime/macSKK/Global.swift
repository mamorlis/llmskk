// SPDX-FileCopyrightText: 2024 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine

/**
 * メインスレッドからのみ参照するグローバルな要素を保持する
 */
@MainActor struct Global {
    static let shared = Global()
    /// 利用可能な辞書の集合
    static var dictionary: UserDict!
    /// skkserv辞書
    static var skkservDict: (any SKKServDictProtocol)? = nil
    /// skkservへの接続エラーの連続回数
    static var skkservConsecutiveErrorCount: Int = 0
    /// 接続エラーが何回連続したら自動無効化するか
    static var skkservAutoDisableThreshold: Int = 3
    static let privateMode = CurrentValueSubject<Bool, Never>(false)
    /// プライベートモード時に変換候補にユーザー辞書を無視するかどうか
    static var ignoreUserDictInPrivateMode = CurrentValueSubject<Bool, Never>(false)
    // 直接入力するアプリケーションのBundleIdentifierの集合のコピー。
    // マスターはSettingsViewModelがもっているが、InputControllerからAppが参照できないのでグローバル変数にコピーしている。
    // FIXME: NotificationCenter経由で設定画面で変更したことを各InputControllerに通知するようにしてこの変数は消すかも。
    static let directModeBundleIdentifiers = CurrentValueSubject<[String], Never>([])
    /// モード変更時に空白文字を一瞬追加するワークアラウンドを適用するBundle Identifierの集合
    static let insertBlankStringBundleIdentifiers = CurrentValueSubject<[String], Never>([])
    /// 1文字目を常に未確定扱いするワークアラウンドを適用するBundle Identifierの集合
    static let treatFirstCharacterAsMarkedTextBundleIdentifiers = CurrentValueSubject<[String], Never>([])
    /// 空のときには▽▼を表示するワークアラウンドを適用するBundle Identifierの集合
    static let showMarkerWhenEmptyBundleIdentifiers = CurrentValueSubject<[String], Never>([])
    /// ユーザー辞書だけでなくすべての辞書から補完候補を検索するか？
    static var findCompletionFromAllDicts = false
    /// 動的補完の先頭の候補を、入力中の読みの後ろに薄い色で表示するか。
    /// 薄い色に対応していないアプリでは打った字の続きに見えるので、初期値は macSKK と同じく補完候補パネルだけに出す
    static var showInlinePrediction = false
    /// 打った読みで始まる語がどの辞書にもないとき、打鍵を 1 か所直すとユーザー辞書の読みになる語を補完候補に出すか (``FuzzyCompletion``)
    static var fuzzyCompletion = true
    /// ライブ変換 (入力中の読み全体を言語モデルで漢字かな交じりに変換して表示する) を使うか
    static var liveConversion = false
    /// 予測入力 (確定した文の続き、まだ打っていない語を言語モデルで予測して出す) を使うか
    static var predictNextWords = false
    /// 単語登録に入ったとき、辞書にない語の案を言語モデルで 1 つ作って登録欄に薄く出すか (``UnknownWordSuggestion``)
    static var suggestUnknownWords = false
    /// 変換で候補がないとき (または最後まで見たとき)、単語登録に入る前に打ち間違いを直した候補を 1 つ出すか (``TypoCorrection``)
    static var fixTyposInConversion = false
    /// 英数モードで C-j を押したとき、キャレットの直前のローマ字を漢字かな交じりに変換するか (あとから変換、``RetroConversion``)
    static var retroConversion = false
    /// 現在のローマ字かな変換ルール
    static var kanaRule: Romaji!
    /// デフォルトでもってるローマ字かな変換ルール
    static var defaultKanaRule: Romaji!
    /// 変換候補を左文脈で並べ替えるもの。採点器 (scorer) が nil のときは辞書順のまま
    static var candidateRanker = CandidateRanker()
    /// 現在のキーバインディング
    static var keyBinding: KeyBindingSet = KeyBindingSet.defaultKeyBindingSet
    /// かな入力 (``KanaInput``) を使うか。false ならローマ字入力
    static var kanaInput = false
    /**
     * キーに割り当てられている操作を返す。
     *
     * かな入力で、ひらがな・カタカナ・半角カナのときは次のようにする。
     * - かなのキーは操作に使わない (nil を返す)。代わりに、Option を押しながら打つと元の操作になる
     *   (Option を押したキーに別の操作を割り当てているときはそちらを優先する)
     * - かなキー (JIS キーボード) は、ひらがなモードと、読みの入力中・候補の選択中には ▽ と送り仮名を始めるキー (stickyShift) にする。
     *   カタカナ・半角カナで何も入力していないときは、これまでどおりひらがなモードに戻す
     */
    static func keyBindingAction(event: NSEvent, inputMode: InputMode, inputMethod: InputMethodState) -> KeyBinding.Action? {
        guard kanaInput, inputMode.isKana else {
            return keyBinding.action(event: event, inputMode: inputMode, inputMethod: inputMethod)
        }
        if KanaInput.key(for: event, punctuation: punctuation) != nil {
            return nil
        }
        if let action = keyBinding.action(event: event, inputMode: inputMode, inputMethod: inputMethod) {
            if action == .kana, inputMode == .hiragana || inputMethod != .normal {
                return .stickyShift
            }
            return action
        }
        return KanaInput.commandInput(for: event).flatMap {
            keyBinding.action(currentInput: $0, inputMode: inputMode, inputMethod: inputMethod)
        }
    }
    /// 変換候補パネルから選択するときに使用するキーの配列。英字の場合は小文字にしておくこと。
    static var selectCandidateKeys: [Character] = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
    /// Enterキーで変換候補の確定だけでなく改行も行うかどうか
    /// ddskkの `skk-egg-like-newline` やAquaSKKの `suppress_newline_on_commit` がfalseのときと同じ
    static var enterNewLine: Bool = false
    /// 補完候補を表示するか？
    static var showCompletion: Bool = true
    /// 変換候補の補完を表示するかどうか。例えば "ほか" まで入力したときに "補完" と表示するか
    static var showCandidateForCompletion: Bool = true
    /// 注釈で使用するシステム辞書
    static var systemDict: SystemDict.Kind = .daijirin
    /// 変換候補選択中のバックスペースの挙動
    static var selectingBackspace: SelectingBackspace = .default
    /// 変換候補パネルを表示しているときのスペースの挙動
    static var selectingSpace: SelectingSpace = .default
    /// カンマかピリオドを入力したときに入力する句読点の設定
    static var punctuation: Punctuation = .default
    /// ▽と▼を表示するか
    static var showMarkedTextMarker: Bool = true
    /// 未確定のローマ字 (かなになる前の "k" など) を全角で表示するか
    static var showRomajiInFullWidth = false
    /// 変換候補パネルに一度に表示する変換候補の数
    static var displayCandidateCount: Int = 9
    /// 読み入力から候補選択に切り替わるまでの時間
    static var completionConfirmationTimeLimit: TimeInterval = 0.5
    /// 変換候補パネルの表示方向
    static var candidateListDirection = CurrentValueSubject<CandidateListDirection, Never>(.vertical)
    /// ピリオドで補完候補の最初の要素で確定するか
    static var fixedCompletionByPeriod: Bool = true
    /// 読みの入力中 (▽) に句読点を打ったら、表示どおりに確定してから句読点を入れるか
    static var fixByPunctuation = false
    /// SKKServから補完候補を検索するか
    static var searchCompletionsSkkserv: Bool = false
    /// qキーでカタカナで確定したときに辞書に保存するか
    static var registerKatakana = false
    /// 単語登録中に先頭のスペースを無視するか
    static var ignoreLeadingSpacesWhenRegistering = true
    /// 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻るか
    static var backToSelectingFromRegistering = false
    /// 辞書登録時にタブキーで読みの文字列を補完するか
    static var yomiCompletionByTabInRegistering = false
    /// 現在のモードを表示するパネル
    private let inputModePanel: InputModePanel
    /// 変換候補を表示するパネル
    private let candidatesPanel: CandidatesPanel
    /// 補完候補を表示するパネル
    private let completionPanel: CompletionPanel

    init() {
        inputModePanel = InputModePanel()
        candidatesPanel = CandidatesPanel(
            showAnnotationPopover: UserDefaults.app.bool(forKey: UserDefaultsKeys.showAnnotation),
            candidatesFontSize: UserDefaults.app.integer(forKey: UserDefaultsKeys.candidatesFontSize),
            annotationFontSize: UserDefaults.app.integer(forKey: UserDefaultsKeys.annotationFontSize)
        )
        completionPanel = CompletionPanel(
            candidatesFontSize: UserDefaults.app.integer(forKey: UserDefaultsKeys.candidatesFontSize),
            annotationFontSize: UserDefaults.app.integer(forKey: UserDefaultsKeys.annotationFontSize)
        )
    }

    static var inputModePanel: InputModePanel {
        shared.inputModePanel
    }

    static var completionPanel: CompletionPanel {
        shared.completionPanel
    }

    static var candidatesPanel: CandidatesPanel {
        shared.candidatesPanel
    }
}
