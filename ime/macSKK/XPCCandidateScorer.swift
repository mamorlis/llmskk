// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * 変換候補の採点を XPC サービス (CandidateScorerService) に頼む。
 *
 * 言語モデルは別プロセスで動くので、サービスが落ちても IME 本体は辞書順のまま変換を続ける。
 * サービスが落ちたら次の呼び出しで macOS がサービスを起動し直すので、モデルを読み込み直す。
 * 読み込み直しても落ち続けるときは、何度か試したところで諦める (設定画面の「読み込み直す」でやり直せる)。
 *
 * 採点はメインスレッドから同期的に呼ばれるので、締め切りまでだけ応答を待つ。
 */
final class XPCCandidateScorer: CandidateScorer, @unchecked Sendable {
    enum State: Equatable {
        case loading
        case ready
        case failed(String)
    }

    static let serviceName = "io.github.mamorlis.inputmethod.llmskk.CandidateScorerService"
    /// サービスが落ちたときにモデルを読み込み直す回数の上限
    static let maxRestarts = 3
    /// 締め切りに加えて、プロセス間通信のために待つ秒数
    static let replyMargin: TimeInterval = 0.01

    private let modelURL: URL
    private let maxCandidates: Int
    /// 状態が変わったときに呼ばれる。呼ばれるスレッドは決まっていない
    private let stateHandler: @Sendable (State) -> Void

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var state: State = .loading
    private var restarts = 0

    init(modelURL: URL, maxCandidates: Int, stateHandler: @escaping @Sendable (State) -> Void) {
        self.modelURL = modelURL
        self.maxCandidates = maxCandidates
        self.stateHandler = stateHandler
    }

    deinit {
        connection?.invalidate()
    }

    /// サービスにモデルを読み込ませる。結果は stateHandler で知らせる
    func load() {
        let connection = lock.withLock {
            state = .loading
            return currentConnection()
        }
        stateHandler(.loading)
        guard FileManager.default.isReadableFile(atPath: modelURL.path) else {
            update(.failed("model file not found: \(modelURL.lastPathComponent)"))
            return
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            logger.error("採点サービスにモデルを渡せませんでした: \(String(describing: error), privacy: .public)")
            // サービスが読み込み中に落ちたときは interruptionHandler でもう一度読み込む
            if (error as NSError).code != NSXPCConnectionInterrupted {
                self?.update(.failed(String(describing: error)))
            }
        } as? any CandidateScorerServiceProtocol
        proxy?.loadModel(path: modelURL.path, maxCandidates: maxCandidates) { [weak self] error in
            guard let self else { return }
            if let error {
                self.update(.failed(error))
            } else {
                self.update(.ready)
            }
        }
    }

    func score(context: String, yomi: String, candidates: [String], deadline: Date) -> [Double]? {
        request(count: candidates.count, deadline: deadline) { proxy, timeout, reply in
            proxy.score(context: context, kana: yomi.toKatakana(), candidates: candidates, timeout: timeout, reply: reply)
        }
    }

    func scoreCompletions(context: String, entries: [(yomi: String, word: String)], deadline: Date) -> [Double]? {
        request(count: entries.count, deadline: deadline) { proxy, timeout, reply in
            proxy.scoreCompletions(context: context,
                                   kanas: entries.map { $0.yomi.toKatakana() },
                                   words: entries.map(\.word),
                                   timeout: timeout,
                                   reply: reply)
        }
    }

    func convert(context: String, yomi: String, deadline: Date) -> String? {
        convert(context: context, yomi: yomi, prefix: "", deadline: deadline)
    }

    func convert(context: String, yomi: String, prefix: String, deadline: Date) -> String? {
        let connection: NSXPCConnection? = lock.withLock {
            state == .ready ? currentConnection() : nil
        }
        guard let connection else { return nil }
        let timeout = deadline.timeIntervalSinceNow
        guard timeout > 0 else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        let result = ConvertResult()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            semaphore.signal()
        } as? any CandidateScorerServiceProtocol
        guard let proxy else { return nil }
        proxy.convert(context: context, kana: yomi.toKatakana(), prefix: prefix, timeout: timeout) { text in
            result.set(text)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + Self.replyMargin) == .timedOut {
            return nil
        }
        return result.get()
    }

    func predict(context: String, count: Int, deadline: Date) -> [String]? {
        let connection: NSXPCConnection? = lock.withLock {
            state == .ready ? currentConnection() : nil
        }
        guard let connection else { return nil }
        let timeout = deadline.timeIntervalSinceNow
        guard timeout > 0 else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        let result = PredictResult()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            semaphore.signal()
        } as? any CandidateScorerServiceProtocol
        guard let proxy else { return nil }
        proxy.predict(context: context, count: count, timeout: timeout) { texts in
            result.set(texts)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + Self.replyMargin) == .timedOut {
            return nil
        }
        return result.get()
    }

    func suggest(context: String, yomi: String, okuri: String?, excluded: [String], count: Int, deadline: Date) -> [String]? {
        let connection: NSXPCConnection? = lock.withLock {
            state == .ready ? currentConnection() : nil
        }
        guard let connection else { return nil }
        let timeout = deadline.timeIntervalSinceNow
        guard timeout > 0 else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        let result = PredictResult()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            semaphore.signal()
        } as? any CandidateScorerServiceProtocol
        guard let proxy else { return nil }
        proxy.suggest(context: context, kana: yomi.toKatakana(), okuri: okuri, excluded: excluded, count: count,
                      timeout: timeout) { texts in
            result.set(texts)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + Self.replyMargin) == .timedOut {
            return nil
        }
        return result.get()
    }

    func convertCandidates(context: String, yomi: String, count: Int, deadline: Date) -> [String]? {
        let connection: NSXPCConnection? = lock.withLock {
            state == .ready ? currentConnection() : nil
        }
        guard let connection else { return nil }
        let timeout = deadline.timeIntervalSinceNow
        guard timeout > 0 else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        let result = PredictResult()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            semaphore.signal()
        } as? any CandidateScorerServiceProtocol
        guard let proxy else { return nil }
        proxy.convertCandidates(context: context, kana: yomi.toKatakana(), count: count, timeout: timeout) { texts in
            result.set(texts)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + Self.replyMargin) == .timedOut {
            return nil
        }
        return result.get()
    }

    /// サービスに採点を頼み、締め切りまで応答を待つ。モデルを読み込んでいないときは問い合わせずに nil を返す
    private func request(count: Int,
                         deadline: Date,
                         _ send: (any CandidateScorerServiceProtocol, TimeInterval, @escaping @Sendable ([NSNumber]?) -> Void) -> Void) -> [Double]? {
        let connection: NSXPCConnection? = lock.withLock {
            state == .ready ? currentConnection() : nil
        }
        guard let connection else { return nil }
        let timeout = deadline.timeIntervalSinceNow
        guard timeout > 0 else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        let result = ScoreResult()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            semaphore.signal()
        } as? any CandidateScorerServiceProtocol
        guard let proxy else { return nil }
        send(proxy, timeout) { scores in
            result.set(scores?.map(\.doubleValue))
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout + Self.replyMargin) == .timedOut {
            logger.info("採点サービスの応答が締め切りに間に合いませんでした")
            return nil
        }
        guard let scores = result.get(), scores.count == count else { return nil }
        return scores
    }

    private func update(_ newState: State) {
        lock.withLock {
            state = newState
            if newState == .ready {
                restarts = 0
            }
        }
        stateHandler(newState)
    }

    /// lock を取った状態で呼ぶこと
    private func currentConnection() -> NSXPCConnection {
        if let connection {
            return connection
        }
        let connection = NSXPCConnection(serviceName: Self.serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: (any CandidateScorerServiceProtocol).self)
        connection.interruptionHandler = { [weak self] in
            self?.serviceInterrupted()
        }
        connection.invalidationHandler = { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.connection = nil }
        }
        connection.resume()
        self.connection = connection
        return connection
    }

    /// サービスのプロセスが終了した (落ちた、またはメモリ不足などで macOS に止められた)
    private func serviceInterrupted() {
        let shouldRestart: Bool = lock.withLock {
            if case .failed = state { return false }
            guard restarts < Self.maxRestarts else {
                state = .failed("restart limit")
                return false
            }
            restarts += 1
            return true
        }
        if shouldRestart {
            logger.error("採点サービスが終了したので、モデルを読み込み直します")
            load()
        } else {
            logger.error("採点サービスが終了しました。辞書順のまま変換します")
            stateHandler(lock.withLock { state })
        }
    }
}

/// XPC の応答スレッドから結果を受け取る入れ物
private final class ScoreResult: @unchecked Sendable {
    private let lock = NSLock()
    private var scores: [Double]?

    func set(_ scores: [Double]?) {
        lock.withLock { self.scores = scores }
    }

    func get() -> [Double]? {
        lock.withLock { scores }
    }
}

/// XPC の応答スレッドから変換結果を受け取る入れ物
private final class ConvertResult: @unchecked Sendable {
    private let lock = NSLock()
    private var text: String?

    func set(_ text: String?) {
        lock.withLock { self.text = text }
    }

    func get() -> String? {
        lock.withLock { text }
    }
}

/// XPC の応答スレッドから予測入力の候補や単語登録の案を受け取る入れ物
private final class PredictResult: @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String]?

    func set(_ texts: [String]?) {
        lock.withLock { self.texts = texts }
    }

    func get() -> [String]? {
        lock.withLock { texts }
    }
}
