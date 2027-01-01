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
        // 先に開けるかだけ確かめる。IME 本体から読めてもサービスのサンドボックスで拒まれることがあり (Team なしで
        // 署名した開発版など)、llama.cpp のエラーだけではファイルが壊れているのと見分けられないため
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else {
            let reason = String(cString: strerror(errno))
            logger.error("モデルのファイルを開けません: \(reason, privacy: .public)")
            return CandidateScorerLoadFailure.unreadablePrefix + reason
        }
        close(fd)
        let start = Date()
        do {
            let scorer = try ZenzScorer(modelURL: URL(fileURLWithPath: path), maxCandidates: maxCandidates)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.log("モデルを読み込みました (\(ms) ms, 計算装置: \(ZenzScorer.deviceDescriptions().joined(separator: ", "), privacy: .public))")
            // 最初の数回の計算は GPU (Metal) のシェーダーの準備で数百 ms かかり、締め切りに間に合わない。
            // 読み込みの完了を返す前に、候補数や文脈の長さを変えて何度か計算して準備を済ませておく
            let warmups: [(String, String, [String])] = [
                ("今日は", "テンキ", ["天気", "転機"]),
                ("昨日は朝から晩までずっと雨が", "フッタ", ["降った", "振った", "古った", "経った", "踏った", "吹った", "噴った", "ふった"]),
                ("", "キカン", ["期間", "機関", "帰還", "器官", "気管"]),
            ]
            for (context, kana, candidates) in warmups + warmups {
                _ = scorer.score(context: context, kana: kana, candidates: candidates, deadline: Date(timeIntervalSinceNow: 10))
            }
            self.scorer = scorer
            return nil
        } catch {
            logger.error("モデルの読み込みに失敗しました: \(String(describing: error), privacy: .public)")
            return String(describing: error)
        }
    }

    func score(context: String, kana: String, candidates: [String], timeout: TimeInterval) -> [Double]? {
        withScorer(timeout: timeout) { scorer, deadline in
            scorer.score(context: context, kana: kana, candidates: candidates, deadline: deadline)
        }
    }

    func scoreCompletions(context: String, entries: [(kana: String, word: String)], timeout: TimeInterval) -> [Double]? {
        withScorer(timeout: timeout) { scorer, deadline in
            scorer.scoreCompletions(context: context, entries: entries, deadline: deadline)
        }
    }

    func convert(context: String, kana: String, prefix: String, timeout: TimeInterval) -> String? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        guard lock.lock(before: deadline) else {
            logger.info("変換しません: 読み込み中か採点中")
            return nil
        }
        defer { lock.unlock() }
        return scorer?.convert(context: context, kana: kana, prefix: prefix, deadline: deadline)
    }

    func predict(context: String, count: Int, timeout: TimeInterval) -> [String]? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        guard lock.lock(before: deadline) else {
            logger.info("続きを予測しません: 読み込み中か採点中")
            return nil
        }
        defer { lock.unlock() }
        return scorer?.predict(context: context, count: count, deadline: deadline)
    }

    func suggest(context: String, kana: String, okuri: String?, excluded: [String], count: Int, timeout: TimeInterval) -> [String]? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        guard lock.lock(before: deadline) else {
            logger.info("単語登録の案を作りません: 読み込み中か採点中")
            return nil
        }
        defer { lock.unlock() }
        return scorer?.suggest(context: context, kana: kana, okuri: okuri, excluded: Set(excluded), count: count, deadline: deadline)
    }

    func convertCandidates(context: String, kana: String, count: Int, timeout: TimeInterval) -> [String]? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        guard lock.lock(before: deadline) else {
            logger.info("変換の候補を作りません: 読み込み中か採点中")
            return nil
        }
        defer { lock.unlock() }
        return scorer?.convertCandidates(context: context, kana: kana, count: count, deadline: deadline)
    }

    /// 読み込み中や別の採点 (動的補完と変換が重なったときなど) が締め切りまでに終わらなければ諦める (IME 本体は辞書順で表示する)
    private func withScorer(timeout: TimeInterval, _ body: (ZenzScorer, Date) -> [Double]?) -> [Double]? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        guard lock.lock(before: deadline) else {
            logger.info("採点しません: 読み込み中か別の採点中")
            return nil
        }
        defer { lock.unlock() }
        guard let scorer else { return nil }
        return body(scorer, deadline)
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

    func scoreCompletions(context: String, kanas: [String], words: [String], timeout: TimeInterval,
                          reply: @escaping @Sendable ([NSNumber]?) -> Void) {
        guard kanas.count == words.count else {
            reply(nil)
            return
        }
        let entries = zip(kanas, words).map { (kana: $0, word: $1) }
        let scores = ScorerHost.shared.scoreCompletions(context: context, entries: entries, timeout: timeout)
        reply(scores?.map { NSNumber(value: $0) })
    }

    func convert(context: String, kana: String, prefix: String, timeout: TimeInterval, reply: @escaping @Sendable (String?) -> Void) {
        reply(ScorerHost.shared.convert(context: context, kana: kana, prefix: prefix, timeout: timeout))
    }

    func predict(context: String, count: Int, timeout: TimeInterval, reply: @escaping @Sendable ([String]?) -> Void) {
        reply(ScorerHost.shared.predict(context: context, count: count, timeout: timeout))
    }

    func suggest(context: String, kana: String, okuri: String?, excluded: [String], count: Int, timeout: TimeInterval,
                 reply: @escaping @Sendable ([String]?) -> Void) {
        reply(ScorerHost.shared.suggest(context: context, kana: kana, okuri: okuri, excluded: excluded, count: count, timeout: timeout))
    }

    func convertCandidates(context: String, kana: String, count: Int, timeout: TimeInterval,
                           reply: @escaping @Sendable ([String]?) -> Void) {
        reply(ScorerHost.shared.convertCandidates(context: context, kana: kana, count: count, timeout: timeout))
    }
}
