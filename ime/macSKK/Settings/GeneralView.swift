// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct GeneralView: View {
    @StateObject var settingsViewModel: SettingsViewModel
    @State private var isShowingInputModeSettings = false
    @State private var isShowingSelectCandidateKeysSheet = false
    @Environment(\.openURL) private var openURL

    /// Pickerで「カスタム…」を表すタグ。空文字列は選択キーとして不正なので実際の値と衝突しない
    private static let customSelectCandidateKeysTag = ""

    /// 「カスタム…」が選ばれたときは値を変えずにシートを開く。キャンセルされたらPickerは元の値のまま
    private var selectCandidateKeysSelection: Binding<String> {
        Binding {
            settingsViewModel.selectCandidateKeys
        } set: { newValue in
            if newValue == Self.customSelectCandidateKeysTag {
                isShowingSelectCandidateKeysSheet = true
            } else {
                settingsViewModel.selectCandidateKeys = newValue
            }
        }
    }

    var body: some View {
        VStack {
            Form {
                Toggle(isOn: $settingsViewModel.enterNewLine, label: {
                    Text("Enter Key confirms a candidate and sends a newline")
                })
                Picker("Keyboard Layout", selection: $settingsViewModel.selectedInputSourceId) {
                    ForEach(settingsViewModel.inputSources) { inputSource in
                        Text(inputSource.localizedName)
                    }
                }
                Toggle(isOn: $settingsViewModel.kanaInput, label: {
                    Text("Kana input (JIS)")
                    Text("KanaInputDescription")
                })
                Picker("Direction of candidate list", selection: $settingsViewModel.candidateListDirection) {
                    ForEach(CandidateListDirection.allCases, id: \.id) { listDirection in
                        Text(listDirection.description).tag(listDirection)
                    }
                }
                Picker("Number of candidates in panel", selection: $settingsViewModel.displayCandidateCount) {
                    ForEach(1..<10) { count in
                        Text("\(count)").tag(count)
                    }
                }
                Toggle(isOn: $settingsViewModel.showAnnotation, label: {
                    Text("Show Annotation")
                })
                Picker("System Dictionary for annotation", selection: $settingsViewModel.systemDict) {
                    Text("SystemDictDaijirin").tag(SystemDict.Kind.daijirin)
                    Text("SystemDictWisdom").tag(SystemDict.Kind.wisdom)
                }.disabled(!settingsViewModel.showAnnotation)
                Picker("Keys of selecting candidates", selection: selectCandidateKeysSelection) {
                    ForEach(SelectCandidateKeys.presets, id: \.self) { keys in
                        Text(keys).tag(keys)
                    }
                    if !SelectCandidateKeys.presets.contains(settingsViewModel.selectCandidateKeys) {
                        Divider()
                        Text(settingsViewModel.selectCandidateKeys).tag(settingsViewModel.selectCandidateKeys)
                    }
                    Divider()
                    Text("Custom…").tag(Self.customSelectCandidateKeysTag)
                }
                .sheet(isPresented: $isShowingSelectCandidateKeysSheet) {
                    SelectCandidateKeysView(settingsViewModel: settingsViewModel,
                                            keys: settingsViewModel.selectCandidateKeys)
                }
                Picker("Behavior of Comma", selection: $settingsViewModel.comma) {
                    ForEach(Punctuation.Comma.allCases, id: \.id) { comma in
                        Text(comma.description).tag(comma)
                    }
                }
                Picker("Behavior of Period", selection: $settingsViewModel.period) {
                    ForEach(Punctuation.Period.allCases, id: \.id) { period in
                        Text(period.description).tag(period)
                    }
                }
                Toggle(isOn: $settingsViewModel.fullWidthQuestionExclamation, label: {
                    Text("Enter ? and ! in full width")
                    Text("FullWidthQuestionExclamationDescription")
                })
                Toggle(isOn: $settingsViewModel.fullWidthSymbols, label: {
                    Text("Enter symbols and digits in full width")
                    Text("FullWidthSymbolsDescription")
                })
                Toggle(isOn: $settingsViewModel.fixByPunctuation, label: {
                    Text("Confirm by punctuation")
                    Text("FixByPunctuationDescription")
                })
                Toggle(isOn: $settingsViewModel.registerKatakana, label: {
                    Text("Register fixed katakana word to dict")
                })
                Toggle(isOn: $settingsViewModel.ignoreLeadingSpacesWhenRegistering, label: {
                    Text("Ignore leading spaces when registering a word")
                })
                Toggle(isOn: $settingsViewModel.backToSelectingFromRegistering, label: {
                    Text("Back to selecting candidates from empty word registration")
                })
                Toggle(isOn: $settingsViewModel.yomiCompletionByTabInRegistering, label: {
                    Text("Complete yomi by Tab key in word registration")
                })
                Toggle(isOn: $settingsViewModel.showInputIconModal, label: {
                    Text("Show Input Mode Modal")
                })
                Toggle("Show Marked Text Marker", isOn: $settingsViewModel.showMarkedTextMarker)
                    .toggleStyle(.switch)
                Toggle(isOn: $settingsViewModel.showRomajiInFullWidth, label: {
                    Text("Show romaji in full width")
                    Text("ShowRomajiInFullWidthDescription")
                })
                HStack {
                    Spacer()
                    Button("Customize Input Mode Colors…") {
                        isShowingInputModeSettings = true
                    }
                    .sheet(isPresented: $isShowingInputModeSettings) {
                        InputModeSettingsView(settingsViewModel: settingsViewModel)
                    }
                }
                Section {
                    Picker("Number of inline candidates", selection: $settingsViewModel.inlineCandidateCount) {
                        ForEach(0..<10) { count in
                            Text("\(count)")
                        }
                    }
                    Picker("Backspace in selecting candidates", selection: $settingsViewModel.selectingBackspace) {
                        ForEach(SelectingBackspace.allCases, id: \.id) { selectingBackspace in
                            Text(selectingBackspace.description).tag(selectingBackspace)
                        }
                    }
                    Picker("Space in candidates panel", selection: $settingsViewModel.selectingSpace) {
                        ForEach(SelectingSpace.allCases, id: \.id) { selectingSpace in
                            Text(selectingSpace.description).tag(selectingSpace)
                        }
                    }
                }
                Section {
                    Toggle(isOn: $settingsViewModel.ignoreUserDictInPrivateMode, label: {
                        Text("Ignore User Dict in Private Mode")
                    })
                }
                Section {
                    Toggle(isOn: $settingsViewModel.rerankCandidates, label: {
                        Text("Rerank candidates by context")
                        Text("RerankCandidatesDescription")
                    })
                    Toggle(isOn: $settingsViewModel.liveConversion, label: {
                        Text("Live Conversion")
                        Text("LiveConversionDescription")
                    })
                    .disabled(!settingsViewModel.rerankCandidates)
                    Toggle(isOn: $settingsViewModel.predictNextWords, label: {
                        Text("Predict Next Words")
                        Text("PredictNextWordsDescription")
                    })
                    .disabled(!settingsViewModel.rerankCandidates)
                    Toggle(isOn: $settingsViewModel.suggestUnknownWords, label: {
                        Text("Suggest Unknown Words")
                        Text("SuggestUnknownWordsDescription")
                    })
                    .disabled(!settingsViewModel.rerankCandidates)
                    Toggle(isOn: $settingsViewModel.fixTyposInConversion, label: {
                        Text("Fix Typos in Conversion")
                        Text("FixTyposInConversionDescription")
                    })
                    .disabled(!settingsViewModel.rerankCandidates)
                    Toggle(isOn: $settingsViewModel.retroConversion, label: {
                        Text("Retro Conversion")
                        Text("RetroConversionDescription")
                    })
                    candidateScorerStatusText
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !settingsViewModel.installedModels.isEmpty {
                        Picker("Model to use", selection: zenzModelSelection) {
                            ForEach(settingsViewModel.installedModels) { model in
                                Text(model.displayName).tag(model.filename)
                            }
                        }
                        .disabled(!settingsViewModel.rerankCandidates)
                    }
                    // 手動: 「モデルを追加」の配布ページでダウンロードして Models フォルダに置き、読み込み直す
                    HStack {
                        Button("Open Models Folder") {
                            // SwiftUI の openURL ではフォルダが開かないので、「辞書フォルダをFinderで表示」と同じく NSWorkspace で開く
                            if let url = CandidateScorerLoader.prepareModelsDirectory() {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Spacer()
                        Button("Reload Model") {
                            settingsViewModel.reloadCandidateScorer()
                        }
                        .disabled(!settingsViewModel.rerankCandidates)
                    }
                }
                Section {
                    // 自動: ダウンロードして公開時のファイルと一致したときだけ Models フォルダに入れ、そのモデルに切り替える
                    Text("AddModelsDescription")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(DownloadableModel.all) { model in
                        DownloadableResourceRow(title: model.displayName,
                                                size: model.resource.size,
                                                summaryKey: model.summaryKey,
                                                isInstalled: settingsViewModel.isInstalled(model),
                                                state: settingsViewModel.modelInstallStates[model.id] ?? .idle) {
                            settingsViewModel.installModel(model)
                        }
                    }
                    HStack {
                        Button("Open Model Distribution Page") {
                            openURL(DownloadableModel.distributionPageURL)
                        }
                        Spacer()
                    }
                    Text("ZenzModelCredit")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("AddModelsTitle")
                }
            }
            .formStyle(.grouped)
        }.onAppear {
            settingsViewModel.loadInputSources()
            settingsViewModel.refreshInstalledModels()
        }
    }
}

extension GeneralView {
    /// 「使うモデル」の選択。選んでいないときやファイルがないときは、実際に使っている名前順で最初のものを選んだことにする
    private var zenzModelSelection: Binding<String> {
        Binding {
            settingsViewModel.effectiveZenzModel ?? ""
        } set: { newValue in
            // すでに使っているモデルを選び直しただけなら読み込み直さない
            if newValue != settingsViewModel.effectiveZenzModel {
                settingsViewModel.zenzModel = newValue
            }
        }
    }

    private var candidateScorerStatusText: Text {
        switch settingsViewModel.candidateScorerStatus {
        case .disabled:
            Text("CandidateScorerStatusDisabled")
        case .loading:
            Text("CandidateScorerStatusLoading")
        case .ready(let name):
            Text("CandidateScorerStatusReady \(settingsViewModel.installedModels.first { $0.filename == name }?.displayName ?? name)")
        case .modelNotFound:
            Text("CandidateScorerStatusModelNotFound")
        case .modelUnreadable:
            Text("CandidateScorerStatusModelUnreadable")
        case .failed:
            Text("CandidateScorerStatusFailed")
        }
    }
}

#Preview {
    GeneralView(settingsViewModel: try! SettingsViewModel(inputSources: [InputSource(id: "com.example.qwerty", localizedName: "Qwerty")]))
}
