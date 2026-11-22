// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// 設定画面のボタンで自動で入れているファイル (SKK 辞書や zenz のモデル) の進み具合や失敗の理由を表示する
struct ResourceInstallStatusView: View {
    let state: ResourceInstallState

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .installing(let fraction):
            HStack {
                ProgressView(value: fraction)
                    .frame(maxWidth: 160)
                Text("ResourceInstallProgress \(Int(fraction * 100))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let error):
            Text(Self.message(for: error))
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    static func message(for error: ResourceInstallError) -> LocalizedStringKey {
        switch error {
        case .sizeMismatch, .hashMismatch:
            "ResourceInstallFailedVerification"
        case .download(let reason):
            "ResourceInstallFailedDownload \(reason)"
        case .file(let reason):
            "ResourceInstallFailedFile \(reason)"
        }
    }
}

#Preview {
    Form {
        ResourceInstallStatusView(state: .installing(0.42))
        ResourceInstallStatusView(state: .failed(.hashMismatch(expected: "0", actual: "1")))
        ResourceInstallStatusView(state: .failed(.download("HTTP 404")))
    }
    .formStyle(.grouped)
}
