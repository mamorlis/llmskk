// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct SoftwareUpdateView: View {
    @Environment(\.openURL) private var openURL
    @StateObject var settingsViewModel: SettingsViewModel

    var body: some View {
        VStack {
            Form {
                Section {
                    LabeledContent("Current Version:") {
                        Text(Bundle.main.infoDictionary!["CFBundleShortVersionString"] as! String)
                        if SettingsViewModel.currentVersion?.isDevelopment == true {
                            Text("DevelopmentVersion")
                                .foregroundStyle(.secondary)
                        }
                        if let latestRelease = settingsViewModel.latestRelease {
                            Text("Latest Version: \(latestRelease.version.description)")
                                .padding(.leading)
                        }
                    }
                    Toggle(isOn: $settingsViewModel.usesDevelopmentReleases) {
                        Text("UseDevelopmentReleases")
                        Text("UseDevelopmentReleasesDescription")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(settingsViewModel.fetchingRelease || settingsViewModel.updateInstallState.isInProgress)
                    .onChange(of: settingsViewModel.usesDevelopmentReleases) { _ in
                        fetchReleases()
                    }
                    if let latestRelease = settingsViewModel.latestRelease, !latestRelease.content.isEmpty {
                        ReleaseNotesView(markdown: latestRelease.content)
                    }
                    if let release = settingsViewModel.availableUpdate {
                        updateRow(release)
                    }
                    HStack {
                        Spacer()
                        Button("Check For Update") {
                            fetchReleases()
                        }
                        .disabled(settingsViewModel.fetchingRelease || settingsViewModel.updateInstallState.isInProgress)
                        if settingsViewModel.fetchingRelease {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .padding(.leading)
                        }
                    }
                } footer: {
                    Button("Open Release Page") {
                        if let url = URL(string: "https://github.com/mamorlis/llmskk/releases") {
                            openURL(url)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .padding()
            Spacer()
        }
    }

    /// 新しい版に更新するボタンと、進み具合や失敗の理由
    private func updateRow(_ release: Release) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("UpdateInstallDescription")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                switch settingsViewModel.updateInstallState {
                case .idle:
                    EmptyView()
                case .downloading(let fraction):
                    ResourceInstallStatusView(state: .installing(fraction))
                case .installing:
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text("UpdateInstalling")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .failed(let error):
                    Text(Self.message(for: error))
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            Button(Self.buttonTitle(for: release.version, current: SettingsViewModel.currentVersion)) {
                settingsViewModel.installUpdate(release)
            }
            .buttonStyle(.borderedProminent)
            .disabled(settingsViewModel.updateInstallState.isInProgress)
        }
    }

    static func buttonTitle(for version: ReleaseVersion, current: ReleaseVersion?) -> LocalizedStringKey {
        if version.isDevelopment {
            "Update To Development \(version.description)"
        } else if let current, version.isStableRelease(of: current) {
            "Back To Stable \(version.description)"
        } else {
            "Update To \(version.description)"
        }
    }

    static func message(for error: UpdateInstallError) -> LocalizedStringKey {
        switch error {
        case .noPackage:
            "UpdateFailedNoPackage"
        case .download(let error):
            switch error {
            case .sizeMismatch, .hashMismatch:
                "UpdateFailedVerification"
            case .download, .file:
                ResourceInstallStatusView.message(for: error)
            }
        case .install(.verification):
            "UpdateFailedVerification"
        case .install(.unsupported):
            "UpdateFailedUnsupported"
        case .install(.installer), .install(.cancelled):
            "UpdateFailedInstaller"
        }
    }

    private func fetchReleases() {
        Task {
            do {
                try await _ = settingsViewModel.fetchLatestRelease()
            } catch {
                logger.error("最新バージョンの取得に失敗しました: \(error)")
            }
        }
    }
}

struct SoftwareUpdateView_Previews: PreviewProvider {
    static var previews: some View {
        let viewModel = try! SettingsViewModel(dictSettings: [])
        viewModel.latestRelease = Release(version: ReleaseVersion(major: 1, minor: 0, patch: 0),
                                          updated: Date(),
                                          url: URL(string: "https://example.com")!,
                                          content: "## 変更点\n- すばらしい**機能**を実装しました (#9999)\n- バグを修正しました (#10000)",
                                          assets: [])
        return SoftwareUpdateView(settingsViewModel: viewModel)
    }
}
