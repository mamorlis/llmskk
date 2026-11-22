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
    /// 読み込みに失敗した
    case failed
}

/**
 * zenz のモデルを読み込んで ``Global/candidateRanker`` に設定する。
 *
 * モデルは "~/Library/Containers/io.github.mamorlis.inputmethod.llmskk/Data/Documents/Models" に置いた
 * gguf ファイル (名前順で最初のもの) を使う。読み込みは別スレッドで行い、終わるまでは辞書順のまま変換する。
 *
 * IME 本体はネットワークに接続しない (入力した文字を扱うプロセスなので)。モデルは利用者がブラウザでダウンロードして置く。
 */
@MainActor enum CandidateScorerLoader {
    static let status = CurrentValueSubject<CandidateScorerStatus, Never>(.disabled)
    /// 読み込み中に設定が変わったとき、古い読み込み結果を捨てるための番号
    private static var generation = 0

    /// zenz v3.2 small (CC BY-SA 4.0) の gguf。設定画面の「モデルをダウンロード」でブラウザに開く
    static let modelDownloadURL = URL(string: "https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/main/ggml-model-Q5_K_M.gguf")!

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

    /// Models フォルダにある gguf ファイルのうち名前順で最初のもの
    static func findModel() -> URL? {
        guard let directory = try? modelsDirectoryURL(),
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        return urls
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    static func update(enabled: Bool) {
        generation += 1
        let current = generation
        // ユニットテストでは手元のモデルの有無で結果が変わらないように読み込まない
        guard enabled, !isTest() else {
            Global.candidateRanker.scorer = nil
            status.send(.disabled)
            return
        }
        guard let url = findModel() else {
            logger.log("変換候補を並べ替えるモデルが見つかりません")
            // 置き場所がわかるように空のフォルダを作っておく
            _ = prepareModelsDirectory()
            Global.candidateRanker.scorer = nil
            status.send(.modelNotFound)
            return
        }
        status.send(.loading)
        let maxCandidates = Global.candidateRanker.policy.maxCandidates
        Task.detached(priority: .utility) {
            let result = Result { try ZenzScorer(modelURL: url, maxCandidates: maxCandidates) }
            await MainActor.run {
                guard current == generation else { return }
                switch result {
                case .success(let scorer):
                    Global.candidateRanker.scorer = scorer
                    status.send(.ready(url.lastPathComponent))
                    logger.log("変換候補を並べ替えるモデル \(url.lastPathComponent, privacy: .public) を読み込みました")
                case .failure(let error):
                    Global.candidateRanker.scorer = nil
                    status.send(.failed)
                    logger.error("変換候補を並べ替えるモデルの読み込みに失敗しました: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }
}
