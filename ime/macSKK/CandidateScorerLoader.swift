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
 * gguf ファイル (名前順で最初のもの) を使う。モデルは XPC サービス (CandidateScorerService) で読み込んで動かし、
 * 読み込みが終わるまでやサービスが落ちたときは辞書順のまま変換する。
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
