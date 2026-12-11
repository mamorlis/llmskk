// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation

/// 変換候補を並べ替えるモデルの状態
enum CandidateScorerStatus: Equatable {
    /// 設定で無効
    case disabled
    /// モデルの読み込み中
    case loading
    /// 読み込み済み。値はモデルのファイル名
    case ready(String)
    /// モデルのファイルが見つからない
    case modelNotFound
    /// モデルのファイルはあるが、採点サービスから読めない (Team なしで署名した開発版など)
    case modelUnreadable
    /// 読み込みに失敗した
    case failed

    /// 採点サービスが返した読み込みの失敗の理由から状態を決める
    static func failure(reason: String) -> Self {
        CandidateScorerLoadFailure.isUnreadable(reason) ? .modelUnreadable : .failed
    }
}

/**
 * zenz のモデルを採点サービスに読み込ませ、その採点器を ``Global/candidateRanker`` に設定する。
 *
 * モデルは "~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Models" に置いた
 * gguf ファイルのうち、設定の「使うモデル」で選んだもの (選んでいないときやそのファイルがないときは名前順で最初のもの) を使う。
 * モデルは XPC サービス (CandidateScorerService) で読み込んで動かし、読み込みが終わるまでやサービスが落ちたときは辞書順のまま変換する。
 * 採点は同時に 1 つのモデルで行う。モデルを切り替えたときは、サービスが前のモデルを捨ててから新しいモデルを読み込む。
 *
 * IME 本体はネットワークに接続しない (入力した文字を扱うプロセスなので)。モデルは設定画面のボタンで XPC サービス
 * (FetchUpdateService) にダウンロードさせて確かめてから入れるか (``ResourceInstaller``)、利用者がブラウザでダウンロードして置く。
 */
@MainActor enum CandidateScorerLoader {
    static let status = CurrentValueSubject<CandidateScorerStatus, Never>(.disabled)
    /// 読み込み中に設定が変わったとき、古い読み込み結果を捨てるための番号
    private static var generation = 0

    /// Models フォルダがなければ作って、その URL を返す
    static func prepareModelsDirectory() -> URL? {
        guard let directory = try? modelsDirectoryURL() else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func modelsDirectoryURL() throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appending(path: "Models")
    }

    /// 使うモデル。selected (設定の「使うモデル」のファイル名) が Models フォルダにあればそれ、なければ名前順で最初の gguf ファイル
    static func findModel(selected: String?) -> URL? {
        guard let directory = try? modelsDirectoryURL() else { return nil }
        return ModelFiles.resolve(in: directory, selected: selected)
    }

    /// 設定に合わせてモデルを読み込む。selected は設定の「使うモデル」のファイル名 (空なら名前順で最初のもの)
    static func update(enabled: Bool, model selected: String?) {
        generation += 1
        let current = generation
        // ユニットテストでは手元のモデルの有無で結果が変わらないように読み込まない
        guard enabled, !isTest() else {
            Global.candidateRanker.scorer = nil
            status.send(.disabled)
            return
        }
        guard let url = findModel(selected: selected) else {
            logger.log("変換候補を並べ替えるモデルが見つかりません")
            // 置き場所がわかるように空のフォルダを作っておく
            _ = prepareModelsDirectory()
            Global.candidateRanker.scorer = nil
            status.send(.modelNotFound)
            return
        }
        let name = url.lastPathComponent
        let scorer = XPCCandidateScorer(modelURL: url, maxCandidates: Global.candidateRanker.policy.maxCandidates) { state in
            Task { @MainActor in
                guard current == generation else { return }
                switch state {
                case .loading:
                    status.send(.loading)
                case .ready:
                    status.send(.ready(name))
                    logger.log("変換候補を並べ替えるモデル \(name, privacy: .public) を読み込みました")
                case .failed(let reason):
                    status.send(.failure(reason: reason))
                    logger.error("変換候補を並べ替えるモデルの読み込みに失敗しました: \(reason, privacy: .public)")
                }
            }
        }
        // 読み込みが終わるまでは採点器が nil を返すので辞書順のまま変換する
        Global.candidateRanker.scorer = scorer
        scorer.load()
    }
}

/// Models フォルダにある gguf ファイル
struct InstalledModel: Sendable, Identifiable, Equatable {
    let filename: String
    /// 「モデルを追加」の一覧のモデルと同じファイルなら、そのモデル
    let model: DownloadableModel?

    var id: String { filename }

    /// 「使うモデル」に出す名前。一覧のモデルを別の名前で置いたとき (ブラウザで入れたものなど) は、どのファイルかわかるように名前を添える
    var displayName: String {
        guard let model else { return filename }
        return model.filename == filename ? model.displayName : String(localized: "InstalledModelName \(model.displayName) \(filename)")
    }
}

/**
 * Models フォルダの gguf ファイルを並べ、「モデルを追加」の一覧のどのモデルかを調べる。
 *
 * 一覧から入れたファイル (一覧のモデルと名前とサイズが同じもの) はそのモデルとみなす。名前が違ってもサイズが一覧のモデルと
 * 同じものは、SHA-256 で確かめる。ブラウザで入れたファイル (Hugging Face ではどのモデルも ggml-model-Q5_K_M.gguf) や、
 * 前の版の llmskk が ggml-model-Q5_K_M.gguf という名前で入れた zenz v3.2 small も、どのモデルかわかる。
 * ハッシュはファイルのパス・サイズ・更新日時ごとに覚えておき、同じファイルでは求め直さない。
 * 70 MB ほどのファイルを読むことがあるので、メインスレッドの外で呼ぶ。
 */
enum ModelFiles {
    /// directory にある gguf ファイル。名前順
    static func ggufFiles(in directory: URL) -> [URL] {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                      includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                                      options: [.skipsHiddenFiles]) else {
            return []
        }
        return urls
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// 使うモデル。selected が directory にあればそれ、なければ名前順で最初の gguf ファイル
    static func resolve(in directory: URL, selected: String?) -> URL? {
        let files = ggufFiles(in: directory)
        if let selected, let url = files.first(where: { $0.lastPathComponent == selected }) {
            return url
        }
        return files.first
    }

    /// directory にある gguf ファイルと、それぞれが models のどれか
    static func installedModels(in directory: URL, models: [DownloadableModel] = DownloadableModel.all) -> [InstalledModel] {
        ggufFiles(in: directory).map { url in
            InstalledModel(filename: url.lastPathComponent, model: identify(url, models: models))
        }
    }

    /// url のファイルが models のどれか。どれでもなければ nil
    static func identify(_ url: URL, models: [DownloadableModel]) -> DownloadableModel? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let size = values?.fileSize else { return nil }
        let candidates = models.filter { $0.resource.size == size }
        guard !candidates.isEmpty else { return nil }
        if let model = candidates.first(where: { $0.filename == url.lastPathComponent }) {
            return model
        }
        guard let hash = hashCache.sha256(ofFileAt: url, size: size, modified: values?.contentModificationDate) else { return nil }
        return candidates.first { $0.resource.sha256 == hash }
    }

    private static let hashCache = FileHashCache()
}

/// ファイルの SHA-256 を、パス・サイズ・更新日時ごとに覚えておく
private final class FileHashCache: @unchecked Sendable {
    private struct Key: Hashable {
        let path: String
        let size: Int
        let modified: Date?
    }

    private let lock = NSLock()
    private var hashes: [Key: String] = [:]

    func sha256(ofFileAt url: URL, size: Int, modified: Date?) -> String? {
        let key = Key(path: url.path, size: size, modified: modified)
        if let hash = lock.withLock({ hashes[key] }) {
            return hash
        }
        guard let hash = try? ResourceInstaller.sha256(ofFileAt: url) else { return nil }
        lock.withLock { hashes[key] = hash }
        return hash
    }
}
