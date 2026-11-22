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
 */
@MainActor enum CandidateScorerLoader {
    static let status = CurrentValueSubject<CandidateScorerStatus, Never>(.disabled)
    /// 読み込み中に設定が変わったとき、古い読み込み結果を捨てるための番号
    private static var generation = 0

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
            if let directory = try? modelsDirectoryURL() {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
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
