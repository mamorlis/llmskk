// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum UpdateInstallError: Error, Equatable {
    /// リリースに使えるインストーラが添付されていない
    case noPackage
    /// ダウンロードできなかった、または公開時のファイルと一致しなかった
    case download(ResourceInstallError)
    /// 新しい版を入れられなかった
    case install(UpdateInstallFailure)

    /// どんなエラーも UpdateInstallError にする
    init(_ error: any Error) {
        switch error {
        case let error as UpdateInstallError: self = error
        case let error as ResourceInstallError: self = .download(error)
        default: self = .install(.installer)
        }
    }
}

/// 設定画面からの更新の状態
enum UpdateInstallState: Equatable {
    case idle
    /// ダウンロードして確かめているところ。値は 0〜1 の進み具合
    case downloading(Double)
    /// 新しい版に入れ替えているところ (管理者の認証を待っているあいだも含む)
    case installing
    case failed(UpdateInstallError)

    var isInProgress: Bool {
        switch self {
        case .downloading, .installing: true
        case .idle, .failed: false
        }
    }
}

/**
 * 新しい版のインストーラ (pkg) をダウンロードして入れる。
 *
 * IME 本体はネットワークに接続せず、サンドボックスの外にも出ない。ダウンロードは FetchUpdateService に、
 * 署名と公証の確認と入れ替えは UpdateInstallerService に頼む。
 */
enum UpdateInstaller {
    /// 確かめた pkg を入れる
    typealias Install = @Sendable (_ package: FileHandle, _ version: ReleaseVersion) async throws -> Void

    /**
     * - Parameters:
     *   - release: 入れる版
     *   - download: ダウンロードの方法。テストで差し替える
     *   - install: 入れる方法。テストで差し替える
     *   - onChange: 状態が変わったときに呼ぶ
     */
    @MainActor
    static func update(to release: Release,
                       download: ResourceInstaller.Download = { try await ResourceFetcher.download(from: $0, to: $1, maxBytes: $2) },
                       install: Install = { try await UpdateInstallerClient.install(package: $0, version: $1) },
                       onChange: @escaping @MainActor @Sendable (UpdateInstallState) -> Void) async throws {
        guard let package = release.package else {
            throw UpdateInstallError.noPackage
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "Update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            onChange(.downloading(0))
            let packageURL = try await ResourceInstaller.install(package, into: directory, download: download, progress: { onChange(.downloading($0)) })
            let fileHandle = try FileHandle(forReadingFrom: packageURL)
            defer { try? fileHandle.close() }
            onChange(.installing)
            try await install(fileHandle, release.version)
        } catch {
            throw UpdateInstallError(error)
        }
    }
}

/// XPC サービス (UpdateInstallerService) に新しい版を入れるよう頼む
enum UpdateInstallerClient {
    static let serviceName = "io.github.mamorlis.inputmethod.llmskk.UpdateInstallerService"

    static func install(package: FileHandle, version: ReleaseVersion) async throws {
        let connection = NSXPCConnection(serviceName: serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: (any UpdateInstallerServiceProtocol).self)
        connection.resume()
        defer { connection.invalidate() }
        let prompt = String(format: String(localized: "UpdateAuthorizationPrompt", comment: "llmskk を更新します"), version.description)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            // サービスが落ちたときは返事が来ずにエラーハンドラだけが呼ばれるので、どちらか先に来たほうで再開する
            let resumer = ContinuationResumer(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                logger.error("更新用のサービスとの通信に失敗しました: \(error, privacy: .public)")
                resumer.resume(throwing: UpdateInstallError.install(.installer))
            } as? any UpdateInstallerServiceProtocol
            guard let proxy else {
                resumer.resume(throwing: UpdateInstallError.install(.installer))
                return
            }
            proxy.install(package: package, version: version.description, prompt: prompt) { reason, detail in
                guard let reason else {
                    resumer.resume(throwing: nil)
                    return
                }
                logger.error("更新できませんでした: \(reason, privacy: .public) \(detail ?? "", privacy: .public)")
                resumer.resume(throwing: UpdateInstallError.install(UpdateInstallFailure(rawValue: reason) ?? .installer))
            }
        }
    }
}
