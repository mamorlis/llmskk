// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

/// IME 本体と同じサブシステムに出して、log stream で一緒に見られるようにする
let logger = Logger(subsystem: "io.github.mamorlis.inputmethod.llmskk", category: "scorer")

/**
 * サービスのプロセスで 1 つだけ持つモデル。
 *
 * 設定画面の「読み込み直す」で接続を作り直したときなど、一時的に接続が 2 つになることがあるので、
 * モデルは接続ごとではなくプロセスで共有する。最後の接続が切れたらモデルを捨ててメモリを返す。
 */
final class ScorerHost: @unchecked Sendable {
    static let shared = ScorerHost()

    private let lock = NSLock()
    private var scorer: ZenzScorer?
    private var connectionCount = 0

    func load(path: String, maxCandidates: Int) -> String? {
        // 読み込み中は採点を受け付けない (score は tryLock で諦める)
        lock.lock()
        defer { lock.unlock() }
        scorer = nil
        let start = Date()
        do {
            scorer = try ZenzScorer(modelURL: URL(fileURLWithPath: path), maxCandidates: maxCandidates)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.log("モデルを読み込みました (\(ms) ms)")
            return nil
        } catch {
            logger.error("モデルの読み込みに失敗しました: \(String(describing: error), privacy: .public)")
            return String(describing: error)
        }
    }

    func score(context: String, kana: String, candidates: [String], timeout: TimeInterval) -> [Double]? {
        // 読み込み中や前の採点がまだ終わっていないときは待たずに諦める (IME 本体は辞書順で表示する)
        guard lock.try() else {
            logger.info("採点しません: 読み込み中か別の採点中")
            return nil
        }
        defer { lock.unlock() }
        guard let scorer else { return nil }
        return scorer.score(context: context, kana: kana, candidates: candidates,
                            deadline: Date(timeIntervalSinceNow: timeout))
    }

    func connectionOpened() {
        lock.withLock { connectionCount += 1 }
    }

    func connectionClosed() {
        lock.lock()
        defer { lock.unlock() }
        connectionCount -= 1
        if connectionCount <= 0 {
            connectionCount = 0
            scorer = nil
        }
    }
}

final class CandidateScorerService: NSObject, CandidateScorerServiceProtocol {
    func loadModel(path modelPath: String, maxCandidates: Int, reply: @escaping @Sendable (String?) -> Void) {
        reply(ScorerHost.shared.load(path: modelPath, maxCandidates: maxCandidates))
    }

    func score(context: String, kana: String, candidates: [String], timeout: TimeInterval,
               reply: @escaping @Sendable ([NSNumber]?) -> Void) {
        let scores = ScorerHost.shared.score(context: context, kana: kana, candidates: candidates, timeout: timeout)
        reply(scores?.map { NSNumber(value: $0) })
    }
}
