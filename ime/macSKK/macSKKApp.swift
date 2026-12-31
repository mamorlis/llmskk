// SPDX-FileCopyrightText: 2022 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import InputMethodKit
import SwiftUI
@preconcurrency import UserNotifications
import os

let logger: Logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "main")
// 直接入力モードを切り替えたいときに通知される通知の名前。
let notificationNameToggleDirectMode = Notification.Name("toggleDirectMode")
// 空文字挿入のワークアラウンドの有効無効を切り替えたいときに通知される通知の名前。
let notificationNameToggleInsertBlankString = Notification.Name("toggleInsertBlankString")
// 1文字目を常に未確定扱いするワークアラウンドの有効無効を切り替えたいときに通知される通知の名前。
let notificationNameToggleTreatFirstCharacterAsMarkedText = Notification.Name("toggleTreatFirstCharacterAsMarkedText")
// 空のときには▽▼を表示するワークアラウンドの有効無効を切り替えたいときに通知される通知の名前。
let notificationNameToggleShowMarkerWhenEmpty = Notification.Name("toggleShowMarkerWhenEmpty")
// 設定画面を開きたいときに通知される通知の名前
let notificationNameOpenSettings = Notification.Name("openSettings")
/// 設定画面を開くときに最初に見せる項目 (SettingsView.Section の rawValue) を入れる userInfo のキー
let notificationUserInfoSettingsSection = "section"
// インラインで表示する変換候補の数を変更したときに通知される通知の名前
let notificationNameInlineCandidateCount = Notification.Name("inlineCandidateCount")
// skkservへの接続エラーが連続して自動無効化されたときに通知される通知の名前
let notificationNameSKKServAutoDisabled = Notification.Name("skkservAutoDisabled")
// skkservの有効無効を切り替えたいときに通知される通知の名前
let notificationNameToggleSKKServ = Notification.Name("toggleSKKServ")

func isTest() -> Bool {
    return ProcessInfo.processInfo.environment["MACSKK_IS_TEST"] == "1"
}

@main
struct macSKKApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    /// ユニットテスト実行時はnil
    private let server: IMKServer?
    @ObservedObject var settingsViewModel: SettingsViewModel
    private let settingsWindowController: NSWindowController
    /// SKK辞書を配置するディレクトリ
    /// "~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Dictionaries"
    private let dictionariesDirectoryUrl: URL
    private let userNotificationDelegate = UserNotificationDelegate()
    private let settingsWatcher: SettingsWatcher?
    @State private var fetchReleaseTask: Task<Void, any Error>?
    #if DEBUG
    private let candidatesPanel: CandidatesPanel = CandidatesPanel(showAnnotationPopover: true, candidatesFontSize: 13, annotationFontSize: 13)
    private let inputModePanel = InputModePanel()
    #endif

    init() {
        // 環境設定の初期値をSettingsViewModelより先に行う
        Self.setupUserDefaults()
        Self.migrateUserDefaults()
        do {
            dictionariesDirectoryUrl = try FileManager.default.url(
                for: .documentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: false
            ).appendingPathComponent("Dictionaries")
            let settingsViewModel = try SettingsViewModel(dictionariesDirectoryUrl: dictionariesDirectoryUrl)
            let settingsWindow = SettingsWindow(settingsViewModel: settingsViewModel)
            Global.privateMode.send(UserDefaults.app.bool(forKey: UserDefaultsKeys.privateMode))
            Global.showMarkedTextMarker = UserDefaults.app.bool(forKey: UserDefaultsKeys.showsMarkedTextMarker)

            // SettingsViewModelの初期化が終わったあとにユーザー辞書を読み込まないと辞書のロード状態が設定されない
            Global.dictionary = try UserDict(dicts: [],
                                             privateMode: Global.privateMode,
                                             ignoreUserDictInPrivateMode: Global.ignoreUserDictInPrivateMode,
                                             dateYomis: settingsViewModel.dateYomis,
                                             dateConversions: settingsViewModel.dateConversions)
            settingsWindowController = NSWindowController(window: settingsWindow)
            self.settingsViewModel = settingsViewModel
            settingsWindowController.windowFrameAutosaveName = "Settings"
        } catch {
            fatalError("辞書設定でエラーが発生しました: \(error)")
        }
        if isTest() {
            settingsWatcher = nil
        } else {
            do {
                let kanaRuleFileURL = Bundle.main.url(forResource: "kana-rule", withExtension: "conf")!
                Global.defaultKanaRule = try Romaji(contentsOf: kanaRuleFileURL, initialRomaji: nil)
                let settingsDirectoryURL = try FileManager.default.url(
                    for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false
                ).appending(path: "Settings")
                settingsWatcher = try SettingsWatcher(settingsDirectoryURL: settingsDirectoryURL)
            } catch {
                fatalError("ローマ字かな変換ルールの読み込みでエラーが発生しました: \(error)")
            }
        }
        if !isTest() && Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Input Methods" {
            guard let connectionName = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String
            else {
                fatalError("InputMethodConnectionName is not set")
            }
            server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier)
        } else {
            server = nil
        }
        if !isTest() {
            do {
                if let settingsWatcher {
                    let kanaRules = try settingsWatcher.availableKanaRules()
                    settingsViewModel.kanaRules = kanaRules
                    if let selectedKanaRule = kanaRules.first(where: { $0.id == settingsViewModel.selectedKanaRule }) {
                        Global.kanaRule = selectedKanaRule
                    } else {
                        settingsViewModel.selectedKanaRule = ""
                        Global.kanaRule = Global.defaultKanaRule
                    }
                }
            } catch {
                fatalError("カスタマイズされたローマ字かな変換ルールの読み込みでエラーが発生しました: \(error)")
            }
            do {
                try setupDictionaries()
            } catch {
                logger.error("辞書の読み込みに失敗しました")
            }
            setupNotification()
            setupReleaseFetcher()
            setupDirectMode()
            setupSettingsNotification()
            // 取り込んだ設定がGlobalの各要素を更新するため、他の初期化が終わったあとに開始する
            settingsViewModel.startSyncSettingsWithiCloudIfEnabled()
            settingsViewModel.startSyncUserDictWithiCloudIfEnabled()
        }
    }

    var body: some Scene {
        Settings {
            // macOS 14 Sonomaから入力メニュー (NSMenu) からSettingsを呼び出すやりかたが塞がれたので
            // 代わりにNSWindowControllerを使う方針に変更しました。
            // SwiftUIなmacOSアプリはSettingsを置いておかないと空のウィンドウアプリを作るのがMenuItemExtraくらいしかないので
            // 空のSettingsを置いています。
            if #available(macOS 14, *) {
                EmptyView()
            } else {
                SettingsView(settingsViewModel: settingsViewModel)
            }
        }
        .commands {
            CommandGroup(after: .appSettings) {
                // macOS 14のAPI変更で入力メニューからアプリの設定を開きづらくなったため独自でウィンドウ表示するように変更
                Button("Open Settings…") {
                    NotificationCenter.default.post(name: notificationNameOpenSettings, object: nil)
                }
                Button("Save User Directory") {
                    Global.dictionary.save()
                }.keyboardShortcut("S")
                #if DEBUG
                Button("AnnotationsPanel") {
                    let word = Candidate("インライン", annotations: [Annotation(dictId: "", text: String(repeating: "これはインラインのテスト用注釈です", count: 5))])
                    candidatesPanel.setCandidates(.inline, selected: word)
                    candidatesPanel.setCursorPosition(NSRect(origin: NSPoint(x: 100, y: 640), size: CGSize(width: 0, height: 30)))
                    candidatesPanel.show(windowLevel: .floating)
                }
                Button("Hide AnnotataionsPanel") {
                    candidatesPanel.orderOut(nil)
                }
                Button("SystemAnnotation") {
                    candidatesPanel.viewModel.systemAnnotations = ["インライン": (String(repeating: "これはシステム辞書の注釈です。", count: 5))]
                }
                Button("Show CandidatesPanel") {
                    let words = [Candidate("こんにちは", annotations: [Annotation(dictId: "", text: "辞書の注釈")]),
                                 Candidate("こんばんは"),
                                 Candidate("おはようございます")]
                    candidatesPanel.setCandidates(.panel(words: words, currentPage: 0, totalPageCount: 1), selected: words.first)
                    candidatesPanel.setCursorPosition(NSRect(origin: NSPoint(x: 100, y: 20), size: CGSize(width: 0, height: 30)))
                    candidatesPanel.show(windowLevel: .floating)
                }
                Button("Add Word") {
                    let words = [Candidate("こんにちは", annotations: [Annotation(dictId: "", text: "辞書の注釈")]),
                                 Candidate("こんばんは"),
                                 Candidate("おはようございます"),
                                 Candidate("追加したよ", annotations: [Annotation(dictId: "", text: "辞書の注釈")])]
                    candidatesPanel.setCandidates(.panel(words: words, currentPage: 0, totalPageCount: 1), selected: words.last)
                    candidatesPanel.viewModel.systemAnnotations = [words.last!.word: String(repeating: "これはシステム辞書の注釈です。", count: 5)]
                }
                Button("InputMode Panel") {
                    inputModePanel.show(at: NSPoint(x: 200, y: 200), mode: .hiragana, privateMode: true, windowLevel: .floating)
                }
                Button("User Notification") {
                    let release = Release(version: ReleaseVersion(major: 0, minor: 4, patch: 0),
                                          updated: Date(),
                                          url: URL(string: "https://github.com/mamorlis/llmskk/releases/tag/0.4.0")!,
                                          content: "- すばらしい**機能**を実装しました (#9999)\n- バグを修正しました (#10000)",
                                          assets: [])
                    sendPushNotificationForRelease(release)
                }
                #endif
            }
        }
    }

    private static func migrateUserDefaults() {
        // v2.13.0 - v2.14.x まであったshowMarkedTextMarkerのマイグレーション
        if let oldValue = UserDefaults.app.string(forKey: "showMarkedTextMarker") {
            UserDefaults.app.set(oldValue != "never", forKey: UserDefaultsKeys.showsMarkedTextMarker)
            UserDefaults.app.removeObject(forKey: "showMarkedTextMarker")
        }
    }

    private static func setupUserDefaults() {
        UserDefaults.app.register(defaults: [
            UserDefaultsKeys.dictionaries: [],
            UserDefaultsKeys.directModeBundleIdentifiers: [String](),
            UserDefaultsKeys.selectedInputSource: InputSource.defaultInputSourceId,
            UserDefaultsKeys.showAnnotation: true,
            // llmskk では文脈変換で変換候補の順番が直前の文章によって変わるので、macSKK (3) と違い
            // 最初のスペースからパネルに出して並びを見せる。パネルでのスペースも1つずつ進める (selectingSpace)
            UserDefaultsKeys.inlineCandidateCount: 0,
            UserDefaultsKeys.selectCandidateKeys: "123456789",
            UserDefaultsKeys.workarounds: [
                ["bundleIdentifier": "net.kovidgoyal.kitty", "insertBlankString": true, "treatFirstCharacterAsMarkedText": false, "showMarkerWhenEmpty": true],
                ["bundleIdentifier": "jp.naver.line.mac", "insertBlankString": true, "treatFirstCharacterAsMarkedText": false, "showMarkerWhenEmpty": false],
                ["bundleIdentifier": "org.alacritty", "insertBlankString": true, "treatFirstCharacterAsMarkedText": false, "showMarkerWhenEmpty": true],
                ["bundleIdentifier": "co.zeit.hyper", "insertBlankString": false, "treatFirstCharacterAsMarkedText": true, "showMarkerWhenEmpty": true],
            ],
            // NSFont.preferredFont(forTextStyle: .body).pointSize と同じサイズ
            UserDefaultsKeys.candidatesFontSize: 13,
            UserDefaultsKeys.annotationFontSize: 13,
            UserDefaultsKeys.skkservClient: SKKServDictSetting(
                enabled: false,
                address: "127.0.0.1",
                port: 1178,
                requestEncoding: .japaneseEUC,
                responseEncoding: .japaneseEUC,
                saveToUserDict: true,
                enableCompletion: false).encode(),
            UserDefaultsKeys.findCompletionFromAllDicts: false,
            UserDefaultsKeys.usesDevelopmentReleases: false,
            UserDefaultsKeys.rerankCandidates: true,
            // 言語モデルを入れたときだけ働く。▽でのEnterや大文字の動きが変わるので、macSKKと同じにしたい人は設定でオフにする
            UserDefaultsKeys.liveConversion: true,
            UserDefaultsKeys.predictNextWords: false,
            UserDefaultsKeys.suggestUnknownWords: true,
            UserDefaultsKeys.fixTyposInConversion: true,
            // 英数モードでの C-j の動きが変わる (英単語のすぐあとに押すと変換される) ので、使う人が設定でオンにする
            UserDefaultsKeys.retroConversion: false,
            // 選んでいないときは Models フォルダの名前順で最初のモデルを使う (モデルを選べなかった版と同じ)
            UserDefaultsKeys.zenzModel: "",
            UserDefaultsKeys.keyBindingSets: [],
            UserDefaultsKeys.selectedKeyBindingSetId: KeyBindingSet.defaultKeyBindingSet.id,
            UserDefaultsKeys.enterNewLine: false,
            UserDefaultsKeys.showCompletion: true,
            UserDefaultsKeys.systemDict: SystemDict.Kind.daijirin.rawValue,
            UserDefaultsKeys.selectingBackspace: SelectingBackspace.default.rawValue,
            UserDefaultsKeys.selectingSpace: SelectingSpace.nextCandidate.rawValue,
            UserDefaultsKeys.punctuation: Punctuation.default.rawValue,
            // macSKK と同じく、▽ で句読点を打ったときは読みに付ける
            UserDefaultsKeys.fixByPunctuation: false,
            // macSKK と同じく、"?" と "!" はローマ字かな変換ルールに従う (デフォルトのルールでは半角)
            UserDefaultsKeys.fullWidthQuestionExclamation: false,
            // 記号と数字も、初期値では打ったまま半角で入れる
            UserDefaultsKeys.fullWidthSymbols: false,
            // 初期値はローマ字入力
            UserDefaultsKeys.kanaInput: false,
            UserDefaultsKeys.privateMode: false,
            UserDefaultsKeys.ignoreUserDictInPrivateMode: false,
            UserDefaultsKeys.showInputModePanel: true,
            UserDefaultsKeys.showsMarkedTextMarker: true,
            // macSKK と同じく、未確定のローマ字は半角で出す
            UserDefaultsKeys.showRomajiInFullWidth: false,
            UserDefaultsKeys.candidateListDirection: CandidateListDirection.vertical.rawValue,
            UserDefaultsKeys.dateConversions: [
                "yomis": [
                    ["yomi": "きょう", "relative": "now"],
                    ["yomi": "きのう", "relative": "yesterday"],
                    ["yomi": "あした", "relative": "tomorrow"],
                    ["yomi": "today", "relative": "now"],
                    ["yomi": "yesterday", "relative": "yesterday"],
                    ["yomi": "tomorrow", "relative": "tomorrow"],
                ],
                "conversions": [
                    ["format": "yyyy/MM/dd", "locale": "en_US", "calendar": "gregorian"],
                    ["format": "yyyy-MM-dd", "locale": "en_US", "calendar": "gregorian"],
                    ["format": "yyyy年M月d日", "locale": "en_US", "calendar": "gregorian"],
                    ["format": "Gy年M月d日", "locale": "ja_JP", "calendar": "japanese"],
                ],
            ],
            UserDefaultsKeys.showCandidateForCompletion: true,
            // macSKK と同じく、動的補完の候補は補完候補パネルだけに出す
            UserDefaultsKeys.showInlinePrediction: false,
            UserDefaultsKeys.fuzzyCompletion: true,
            UserDefaultsKeys.fixedCompletionByPeriod: true,
            UserDefaultsKeys.registerKatakana: false,
            UserDefaultsKeys.ignoreLeadingSpacesWhenRegistering: true,
            UserDefaultsKeys.backToSelectingFromRegistering: false,
            UserDefaultsKeys.yomiCompletionByTabInRegistering: false,
            UserDefaultsKeys.candidatesFontFamily: "", // 空文字列はSystem Font
            UserDefaultsKeys.overridesCandidatesBackgroundColor: false,
            UserDefaultsKeys.candidatesBackgroundColor: "#FFFFFF",
            UserDefaultsKeys.annotationFontFamily: "", // 空文字列はSystem Font
            UserDefaultsKeys.overridesAnnotationBackgroundColor: false,
            UserDefaultsKeys.annotationBackgroundColor: "#FFFFFF",
            UserDefaultsKeys.kanaRule: "kana-rule.conf",
            UserDefaultsKeys.inputModePanel: Dictionary(
                uniqueKeysWithValues: InputMode.allCases.map { mode in
                    (mode.rawValue, InputModeColorSet.defaultColorSet.encode())
                }
            ),
            UserDefaultsKeys.skkservAutoDisableThreshold: 3,
            UserDefaultsKeys.displayCandidateCount: 9,
            UserDefaultsKeys.completionConfirmationTimeLimit: 500,
            UserDefaultsKeys.syncSettingsWithiCloud: false,
            // 意図しない設定がiCloudに送られないよう、標準ではどのカテゴリも同期しない。
            // 一度iCloudに保存した設定は同期を外しても消えないので、
            // ユーザーが設定画面で選んだものだけを同期する。
            UserDefaultsKeys.syncedSettingsCategories: [String](),
            UserDefaultsKeys.syncUserDictWithiCloud: false,
        ])
    }

    // Dictionariesフォルダのファイルのうち、UserDefaultsで有効になっているものだけ読み込む
    private func setupDictionaries() throws {
        let childFileUrls = try FileManager.default.contentsOfDirectory(at: dictionariesDirectoryUrl,
                                                                        includingPropertiesForKeys: [.isReadableKey],
                                                                        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        let validFilenames = try childFileUrls.compactMap { fileURL -> String? in
            let resourceValues = try fileURL.resourceValues(forKeys: [.isReadableKey])
            if let isReadable = resourceValues.isReadable, isReadable {
                return fileURL.lastPathComponent
            }
            return nil
        }
        let dictSettings = UserDefaults.app.array(forKey: "dictionaries")?.compactMap { obj in
            if let setting = obj as? [String: Any], let dictSetting = DictSetting(setting) {
                if validFilenames.contains(dictSetting.filename) {
                    return dictSetting
                }
            }
            return nil
        }
        guard let dictSettings else {
            // 再起動してもおそらく同じ理由でこけるので、リセットしちゃう
            // TODO: Notification Center経由でユーザーにも破壊的処理が起きたことを通知してある
            logger.error("環境設定の辞書設定が壊れています")
            UserDefaults.app.removeObject(forKey: "dictionaries")
            return
        }
        settingsViewModel.dictSettings = dictSettings
        // 辞書フォルダの監視をセットアップ
        settingsViewModel.setupNotification()
    }

    // UNNotificationの設定
    private func setupNotification() {
        let center = UNUserNotificationCenter.current()
        center.delegate = userNotificationDelegate
    }

    private func setupDirectMode() {
        if let bundleIdentifiers = UserDefaults.app.array(forKey: "directModeBundleIdentifiers") as? [String] {
            Global.directModeBundleIdentifiers.send(bundleIdentifiers)
        }
    }

    private func setupReleaseFetcher() {
        guard let shortVersionString = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              let currentVersion = try? ReleaseVersion(string: shortVersionString) else {
            fatalError("現在のバージョンが不正な状態です")
        }
        fetchReleaseTask = Task.detached(priority: .low) {
            // 毎月 1 日 (この Mac のタイムゾーンで 0 時) を過ぎてから最初の機会に 1 回確認する。
            // その時刻に電源が切れていたりスリープしていたりしたら、次に起動したときかスリープから戻ったときに確認する。
            while true {
                let now = Date()
                let lastChecked: Date
                if let saved = UserDefaults.app.object(forKey: UserDefaultsKeys.lastScheduledUpdateCheck) as? Date, saved <= now {
                    lastChecked = saved
                } else {
                    // 初めて起動したとき (入れたばかりなので最新のはず) と、時計が戻されて最後の確認が未来になっているときは、
                    // いまを最後の確認として次の 1 日を待つ
                    lastChecked = now
                    UserDefaults.app.set(now, forKey: UserDefaultsKeys.lastScheduledUpdateCheck)
                }
                let nextCheck = ScheduledUpdateCheck.nextCheckDate(after: lastChecked)
                if now < nextCheck {
                    // 時計やタイムゾーンが変わることもあるので、長くても 6 時間ごとに計算し直す
                    let wait = min(nextCheck.timeIntervalSince(now), 6 * 60 * 60)
                    try await Task.sleep(for: .seconds(wait))
                    continue
                }
                // 起動した直後やスリープから戻った直後はネットワークがまだつながっていないことがあるので少し待つ
                try await Task.sleep(for: .seconds(60))
                logger.log("スケジュールされていた更新チェックを行います")
                do {
                    let release = try await settingsViewModel.fetchLatestRelease()
                    UserDefaults.app.set(Date(), forKey: UserDefaultsKeys.lastScheduledUpdateCheck)
                    if release.version > currentVersion {
                        logger.log("新しいバージョン \(release.version, privacy: .public) が見つかりました")
                        await sendPushNotificationForRelease(release)
                    } else {
                        logger.log("更新チェックをしましたが新しいバージョンは見つかりませんでした")
                    }
                } catch is CancellationError {
                    logger.log("スケジュールされていた更新チェックがキャンセルされました")
                    break
                } catch {
                    // 通信エラーなどでここに来るかも? 次回は成功するかもしれないので、3 時間後にもう一度試す
                    logger.error("更新チェックに失敗しました: \(error)")
                    try await Task.sleep(for: .seconds(3 * 60 * 60))
                }
            }
        }
    }

    private func sendPushNotificationForRelease(_ release: Release) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization { granted, error in
            if let error {
                logger.log("通知センターへの通知ができない状態です:\(error)")
                return
            }
            if !granted {
                logger.log("通知センターへの通知がユーザーに拒否されています")
                return
            }
            let request = release.userNotificationRequest()
            center.add(request) { error in
                if let error {
                    logger.error("通知センターへの通知に失敗しました: \(error)")
                }
            }
        }
    }

    private func setupSettingsNotification() {
        Task {
            for await notification in NotificationCenter.default.notifications(named: notificationNameOpenSettings) {
                if let rawValue = notification.userInfo?[notificationUserInfoSettingsSection] as? String,
                   let section = SettingsView.Section(rawValue: rawValue) {
                    settingsViewModel.requestedSection = section
                    if section == .softwareUpdate && settingsViewModel.latestRelease == nil {
                        // 通知を出したあとに起動し直していると、新しい版の情報を覚えていないので取り直す
                        Task { _ = try? await settingsViewModel.fetchLatestRelease() }
                    }
                }
                settingsWindowController.showWindow(notification.object)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
