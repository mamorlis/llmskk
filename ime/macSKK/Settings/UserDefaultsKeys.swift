// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * UserDefaultsのキー。camelCaseでの命名を採用しています。
 * キーを追加するときは macSKKApp#setupUserDefaults で初期設定を設定するようにしてください。
 */
struct UserDefaultsKeys {
    static let dictionaries = "dictionaries"
    static let directModeBundleIdentifiers = "directModeBundleIdentifiers"
    // 選択中のinputSourceID
    static let selectedInputSource = "selectedInputSource"
    static let showAnnotation = "showAnnotation"
    static let inlineCandidateCount = "inlineCandidateCount"
    static let workarounds = "workarounds"
    /// 変換候補のフォントファミリー名
    static let candidatesFontFamily = "candidatesFontFamily"
    /// 変換候補のフォントサイズ
    static let candidatesFontSize = "candidatesFontSize"
    /// 変換候補の背景色
    static let candidatesBackgroundColor = "candidatesBackgroundColor"
    /// 変換候補の背景色を上書きするか
    static let overridesCandidatesBackgroundColor = "overridesCandidatesBackgroundColor"
    /// 注釈のフォントファミリー名
    static let annotationFontFamily = "annotationFontFamily"
    /// 注釈のフォントサイズ
    static let annotationFontSize = "annotationFontSize"
    /// 注釈の背景色
    static let annotationBackgroundColor = "annotationBackgroundColor"
    /// 注釈の背景色を上書きするか
    static let overridesAnnotationBackgroundColor = "overridesAnnotationBackgroundColor"
    // SKK辞書サーバーへの接続設定
    static let skkservClient = "skkserv"
    // 選択候補パネルから決定するショートカットキー。
    // 初期値は "123456789"。
    static let selectCandidateKeys = "selectCandidateKeys"
    static let findCompletionFromAllDicts = "findCompletionFromAllDicts"
    // 左文脈を使って変換候補を並べ替えるか (zenz のモデルが必要)
    static let rerankCandidates = "rerankCandidates"
    static let liveConversion = "liveConversion"
    static let predictNextWords = "predictNextWords"
    // 単語登録に入ったとき、辞書にない語の案を言語モデルで作って出すか
    static let suggestUnknownWords = "suggestUnknownWords"
    // 変換で候補がないとき、打ち間違いを直した候補を言語モデルで選んで出すか
    static let fixTyposInConversion = "fixTyposInConversion"
    // 英数モードで C-j を押したとき、直前のローマ字を変換するか (あとから変換)
    static let retroConversion = "retroConversion"
    // 文脈変換に使うモデルのファイル名 (Models フォルダの gguf)。空なら名前順で最初のもの。
    // Macごとに入れたモデルが違うので、iCloudでは同期しない
    static let zenzModel = "zenzModel"
    // 選択中のキーバインド設定ID
    static let selectedKeyBindingSetId = "selectedKeyBindingSetId"
    // キーバインド設定の配列
    static let keyBindingSets = "keyBindingSets"
    // Enterキーで変換候補の確定 + 改行も行う
    static let enterNewLine = "enterNewLine"
    // 補完を表示するか
    static let showCompletion = "showCompletion"
    // 変換候補の補完を表示するかどうか。例えば "ほか" まで入力したときに "補完" と表示するか
    static let showCandidateForCompletion = "showCandidateForCompletion"
    // 動的補完の先頭の候補を、入力中の読みの後ろに薄い色で表示するか
    static let showInlinePrediction = "showInlinePrediction"
    // 打ち間違えた読みでもユーザー辞書から補完するか (Bool)
    static let fuzzyCompletion = "fuzzyCompletion"
    // 注釈に使用するシステム辞書のID。SystemDict.Kindで定義。
    static let systemDict = "systemDict"
    // 変換候補選択中のバックスペースの挙動
    static let selectingBackspace = "selectingBackspace"
    // 変換候補パネルを表示しているときのスペースの挙動
    static let selectingSpace = "selectingSpace"
    // カンマ、ピリオド入力時の句読点
    static let punctuation = "punctuation"
    static let privateMode = "privateMode"
    // プライベートモード時に変換候補にユーザー辞書を無視するかどうか
    static let ignoreUserDictInPrivateMode = "ignoreUserDictInPrivateMode"
    // 入力モードのモーダルを表示するかどうか
    static let showInputModePanel = "showInputModePanel"
    // ▽と▼を表示するか (Bool)
    static let showsMarkedTextMarker = "showsMarkedTextMarker"
    // 未確定のローマ字 (かなになる前の "k" など) を全角で表示するか (Bool)
    static let showRomajiInFullWidth = "showRomajiInFullWidth"
    // 候補リストの表示方向
    static let candidateListDirection = "candidateListDirection"
    // 日時変換の変換後のリスト
    static let dateConversions = "dateConversions"
    // ピリオドで補完候補の最初の要素で確定するか
    static let fixedCompletionByPeriod = "fixedCompletionByPeriod"
    // 読みの入力中 (▽) に句読点を打ったら、表示どおりに確定してから句読点を入れるか
    static let fixByPunctuation = "fixByPunctuation"
    // かなモードで "?" と "!" を全角 ("？" "！") で入力するか
    static let fullWidthQuestionExclamation = "fullWidthQuestionExclamation"
    // かなモードで記号と数字を全角で入力するか
    static let fullWidthSymbols = "fullWidthSymbols"
    // かな入力 (JIS かな) を使うか。falseならローマ字入力
    static let kanaInput = "kanaInput"
    // qキーでカタカナで確定した場合に辞書に登録するか
    static let registerKatakana = "registerKatakana"
    // 単語登録中に先頭のスペースを無視するか
    static let ignoreLeadingSpacesWhenRegistering = "ignoreLeadingSpacesWhenRegistering"
    // 単語登録中に空文字列で前候補キーもしくはバックスペースキーで候補選択に戻るか
    static let backToSelectingFromRegistering = "backToSelectingFromRegistering"
    // 選択中のローマ字かな変換ルールのID
    static let kanaRule = "kanaRule"
    // 入力モードのモーダルの設定
    static let inputModePanel = "inputModePanel"
    // skkservへの接続エラーが何回連続したら自動無効化するか
    static let skkservAutoDisableThreshold = "skkservAutoDisableThreshold"
    // 単語登録中にタブキーで読みを補完する
    static let yomiCompletionByTabInRegistering = "yomiCompletionByTabInRegistering"
    // 変換候補パネルに一度に表示する変換候補の数
    static let displayCandidateCount = "displayCandidateCount"
    // 読み入力から候補選択に切り替わるまでの時間 (ミリ秒)。最小100、最大1000、100単位
    static let completionConfirmationTimeLimit = "completionConfirmationTimeLimit"
    // 設定をiCloud (NSUbiquitousKeyValueStore) で他のMacと同期するかどうか。
    // この設定自体は同期しない。
    static let syncSettingsWithiCloud = "syncSettingsWithiCloud"
    // iCloudで同期する設定のカテゴリ (SettingsSync.Category) のrawValueの配列。
    // Macごとに選べるようこの設定自体は同期しない。
    static let syncedSettingsCategories = "syncedSettingsCategories"
    // ユーザー辞書をiCloud (CloudKit) で他のMacと同期するかどうか。
    // この設定自体は同期しない。
    static let syncUserDictWithiCloud = "syncUserDictWithiCloud"
    // ユーザー辞書のiCloud同期で、初回同期が完了していない場合のモード (UserDictInitialSyncMode) のrawValue。
    // 初回同期が完了したら削除する。
    static let userDictInitialSyncMode = "userDictInitialSyncMode"
    // ユーザー辞書のiCloud同期で最後に取得に成功した日時。
    static let userDictLastSyncedAt = "userDictLastSyncedAt"
    // ユーザー辞書のiCloud同期で使うCKSyncEngineの同期状態 (CKSyncEngine.State.SerializationをJSONにしたData)。
    static let userDictSyncEngineState = "userDictSyncEngineState"
    // ユーザー辞書のiCloud同期で、同期状態なしから始めた取得に一度でも成功したか。
    static let userDictSyncCompletedFetch = "userDictSyncCompletedFetch"
    // 定期的な更新確認を最後に行った日時 (Date)。初期値はなし (初めて起動したときにその日時を入れる)。
    static let lastScheduledUpdateCheck = "lastScheduledUpdateCheck"
    // 更新で開発版も使うか。Macごとに選べるよう同期しない。
    static let usesDevelopmentReleases = "usesDevelopmentReleases"
}
