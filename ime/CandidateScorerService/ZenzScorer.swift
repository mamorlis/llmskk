// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import llama
import os

/**
 * zenz (かな漢字変換に特化した GPT-2) で変換候補を採点する。
 *
 * プロンプトは「U+EE02 左文脈 U+EE00 読み(カタカナ) U+EE01」で、続けて候補と文末記号を置いたときの対数尤度を返す。
 * プロンプト部分は一度だけ計算して KV キャッシュを全候補で共有し、候補はまとめて 1 回のバッチで計算する。
 * 締め切りを過ぎたら計算を打ち切って nil を返す。
 * llama.cpp には拡張バッチ (llama_batch_ext) を llama_process で渡す (llama_batch と llama_decode は非推奨になった)。
 *
 * zenz の gguf は Hugging Face で配布されているものをそのまま使える (pre-tokenizer 名は読み込み時に上書きする)。
 */
final class ZenzScorer: @unchecked Sendable {
    enum LoadError: Error {
        case model(URL)
        case context
    }

    /// zenz の区切り文字 (Unicode 私用領域)
    private static let inputTag = "\u{EE00}"
    private static let outputTag = "\u{EE01}"
    private static let contextTag = "\u{EE02}"

    private static let backendInit: Void = {
        // llama.cpp の警告とエラーを os_log に流す (標準エラー出力は XPC サービスでは見えない)
        llama_log_set({ level, text, _ in
            guard level == GGML_LOG_LEVEL_WARN || level == GGML_LOG_LEVEL_ERROR, let text else { return }
            let message = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
            // 締め切りで打ち切ったときも llama.cpp はエラーとして出す (compute status 1 = 打ち切り) ので、情報として出す
            logger.info("llama.cpp: \(message, privacy: .public)")
        }, nil)
        llama_backend_init()
    }()

    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    /// 計算に渡すバッチ (llama_batch_ext)。ロックの中でしか使わないので 1 つを空にしながら使い回す
    private let batch: OpaquePointer
    private let eos: llama_token
    private let nVocab: Int
    private let maxSequences: Int
    private let maxBatch: Int
    /// score を同時に 1 つしか走らせないためのロック
    private let lock = NSLock()
    /// 打ち切りの時刻 (timeIntervalSinceReferenceDate)。abort コールバックから読むので score のロックとは分ける
    private let deadline = OSAllocatedUnfairLock<TimeInterval>(initialState: .infinity)

    /**
     * - Parameters:
     *   - modelURL: gguf ファイル
     *   - maxCandidates: 一度に採点する候補の最大数。これを超えた分は採点しない (nil を返す)
     */
    init(modelURL: URL, maxCandidates: Int = 20) throws {
        _ = Self.backendInit
        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = -1
        // zenz の gguf は独自の pre-tokenizer 名を持ち、そのままでは llama.cpp が読めない。
        // 文字単位 + バイト BPE なので "default" として読ませると同じトークン列になる (eval/scripts/check_tokenizer.py で確認)。
        // 配布されている gguf をそのまま使えるように、ファイルを書き換える代わりに読み込み時に上書きする。
        var overrides = [Self.stringOverride(key: "tokenizer.ggml.pre", value: "default"), llama_model_kv_override()]
        let loaded = overrides.withUnsafeMutableBufferPointer { buffer in
            modelParams.kv_overrides = UnsafePointer(buffer.baseAddress)
            return llama_model_load_from_file(modelURL.path, modelParams)
        }
        guard let model = loaded else {
            throw LoadError.model(modelURL)
        }
        maxSequences = maxCandidates + 1
        maxBatch = 1024
        var contextParams = llama_context_default_params()
        contextParams.n_ctx = UInt32(maxBatch)
        contextParams.n_batch = UInt32(maxBatch)
        contextParams.n_ubatch = UInt32(maxBatch)
        contextParams.n_seq_max = UInt32(maxSequences)
        // プロンプト部分の KV を全候補で共有するため
        contextParams.kv_unified = true
        guard let context = llama_init_from_model(model, contextParams) else {
            llama_model_free(model)
            throw LoadError.context
        }
        // 入れられるトークン数はコンテキストの n_batch (= maxBatch) まで
        guard let batch = llama_batch_ext_init(context) else {
            llama_free(context)
            llama_model_free(model)
            throw LoadError.context
        }
        self.model = model
        self.context = context
        self.batch = batch
        vocab = llama_model_get_vocab(model)
        nVocab = Int(llama_vocab_n_tokens(vocab))
        // zenz の文末記号は "</s>" で、llama_vocab_eos が返すものとは違う
        let eosTokens = Self.tokenize(vocab: vocab, "</s>")
        eos = eosTokens.count == 1 ? eosTokens[0] : llama_vocab_eos(vocab)
        llama_set_abort_callback(context, { data in
            guard let data else { return false }
            let scorer = Unmanaged<ZenzScorer>.fromOpaque(data).takeUnretainedValue()
            return Date.timeIntervalSinceReferenceDate > scorer.deadline.withLock { $0 }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    /// llama.cpp が使える計算装置 (Metal の GPU など) の一覧。ログに出して GPU が使えているか確かめる
    static func deviceDescriptions() -> [String] {
        _ = backendInit
        return (0..<ggml_backend_dev_count()).compactMap { index in
            guard let device = ggml_backend_dev_get(index) else { return nil }
            let name = ggml_backend_dev_name(device).map { String(cString: $0) } ?? "?"
            let description = ggml_backend_dev_description(device).map { String(cString: $0) } ?? ""
            return "\(name) (\(description))"
        }
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// 文字列型のメタデータを上書きする指定
    private static func stringOverride(key: String, value: String) -> llama_model_kv_override {
        var override = llama_model_kv_override()
        override.tag = LLAMA_KV_OVERRIDE_TYPE_STR
        withUnsafeMutableBytes(of: &override.key) { copyCString(key, to: $0) }
        withUnsafeMutableBytes(of: &override.val_str) { copyCString(value, to: $0) }
        return override
    }

    private static func copyCString(_ string: String, to buffer: UnsafeMutableRawBufferPointer) {
        let bytes = Array(string.utf8.prefix(buffer.count - 1)) + [0]
        buffer.copyBytes(from: bytes)
    }

    /// zenz に渡すプロンプト。左文脈が空のときは文脈の区切りを付けない
    static func prompt(context: String, kana: String) -> String {
        if context.isEmpty {
            return inputTag + kana + outputTag
        }
        return contextTag + context + inputTag + kana + outputTag
    }

    /**
     * - Parameters:
     *   - leftContext: 左文脈 (直前に確定した文字列)。空文字列のこともある。
     *   - kana: 読み (カタカナ)。送りありのときは送り仮名を含む。
     *   - candidates: 採点する変換候補の表記
     *   - deadline: この時刻までに終わらなければ nil を返す
     * - Returns: candidates と同じ長さの対数尤度の配列
     */
    func score(context leftContext: String, kana: String, candidates: [String], deadline: Date) -> [Double]? {
        score(prompt: Self.prompt(context: leftContext, kana: kana),
              continuations: candidates,
              label: "\(candidates.count) 候補を採点しました (文脈 \(leftContext.count) 文字",
              deadline: deadline)
    }

    /// 動的補完のプロンプト。読みも候補と一緒に採点するので、読みの手前までにする
    static func completionPrompt(context: String) -> String {
        context.isEmpty ? inputTag : contextTag + context + inputTag
    }

    /**
     * 動的補完の候補を採点する。候補ごとに読みが違うので、読みと表記の組の対数尤度 log P(読み, 表記 | 左文脈) を返す。
     *
     * - Parameters:
     *   - leftContext: 左文脈
     *   - entries: 候補の読み (カタカナ) と表記の組
     *   - deadline: この時刻までに終わらなければ nil を返す
     */
    func scoreCompletions(context leftContext: String, entries: [(kana: String, word: String)], deadline: Date) -> [Double]? {
        score(prompt: Self.completionPrompt(context: leftContext),
              continuations: entries.map { $0.kana + Self.outputTag + $0.word },
              label: "動的補完の \(entries.count) 候補を採点しました (文脈 \(leftContext.count) 文字",
              deadline: deadline)
    }

    /// プロンプトに続けて continuations のそれぞれと文末記号を置いたときの対数尤度を返す
    private func score(prompt promptText: String, continuations candidates: [String], label: String, deadline: Date) -> [Double]? {
        guard !candidates.isEmpty, candidates.count < maxSequences else {
            logger.info("採点しません: 候補数 \(candidates.count)")
            return nil
        }
        let start = Date()
        func fail(_ reason: String) -> [Double]? {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.info("採点を打ち切りました: \(reason, privacy: .public) (\(ms) ms)")
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        self.deadline.withLock { $0 = deadline.timeIntervalSinceReferenceDate }
        defer { self.deadline.withLock { $0 = .infinity } }

        let prompt = tokenize(promptText)
        let candidateTokens = candidates.map { tokenize($0) + [eos] }
        let total = candidateTokens.reduce(0) { $0 + $1.count }
        guard !prompt.isEmpty, prompt.count + total <= maxBatch else {
            return fail("トークン数 \(prompt.count + total)")
        }

        let memory = llama_get_memory(context)
        llama_memory_clear(memory, true)

        // プロンプトを seq 0 で計算し、最後のトークンの出力 (= 候補の 1 トークン目の分布) だけを取る
        guard setPrompt(prompt) else { return fail("バッチに入らない") }
        let promptResult = decode()
        guard promptResult == 0, let promptLogits = llama_get_logits_ith(context, -1) else {
            return fail("プロンプトの計算 \(promptResult)")
        }
        let firstLogProbs = LogSoftmax(logits: promptLogits, count: nVocab)

        // 候補 k は seq k+1 でプロンプトの KV を共有して続きを計算する
        for k in candidates.indices {
            llama_memory_seq_cp(memory, 0, Int32(k + 1), -1, -1)
        }
        llama_batch_ext_clear(batch)
        // outputIndex[k][j]: 候補 k の j トークン目の出力がバッチの何番目か (最後のトークンは出力不要)
        var outputIndex: [[Int32]] = []
        for (k, tokens) in candidateTokens.enumerated() {
            var indices: [Int32] = []
            for (j, token) in tokens.enumerated() {
                let output = j < tokens.count - 1
                guard let index = add(token, pos: Int32(prompt.count + j), seq: Int32(k + 1), output: output) else {
                    return fail("バッチに入らない")
                }
                if output {
                    indices.append(index)
                }
            }
            outputIndex.append(indices)
        }
        let needsDecode = outputIndex.contains { !$0.isEmpty }
        if needsDecode {
            let candidateResult = decode()
            guard candidateResult == 0 else {
                return fail("候補の計算 \(candidateResult)")
            }
        }

        var scores: [Double] = []
        for (k, tokens) in candidateTokens.enumerated() {
            var logProb = firstLogProbs[tokens[0]]
            for j in 1..<tokens.count {
                guard let logits = llama_get_logits_ith(context, outputIndex[k][j - 1]) else {
                    return fail("出力の取得")
                }
                logProb += LogSoftmax(logits: logits, count: nVocab)[tokens[j]]
            }
            scores.append(logProb)
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        logger.info("\(label, privacy: .public), \(ms) ms)")
        return scores
    }

    /**
     * 読み全体を漢字かな交じりに変換する (ライブ変換)。zenz に続きを貪欲に生成させる。
     *
     * - Parameters:
     *   - leftContext: 左文脈
     *   - kana: 読み (カタカナ)
     *   - prefix: 変換結果の先頭を決めておくときの表記。プロンプトに続けて置き、続きだけを生成する。決めないときは空
     *   - deadline: この時刻までに終わらなければ nil を返す
     * - Returns: 変換結果 (prefix を含む)。生成に失敗したとき、読みと合わない結果や読めない文字を含む結果になったときは nil
     */
    func convert(context leftContext: String, kana: String, prefix: String = "", deadline: Date) -> String? {
        guard !kana.isEmpty else { return nil }
        let start = Date()
        func fail(_ reason: String) -> String? {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.info("変換を打ち切りました: \(reason, privacy: .public) (\(ms) ms)")
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        self.deadline.withLock { $0 = deadline.timeIntervalSinceReferenceDate }
        defer { self.deadline.withLock { $0 = .infinity } }

        let prompt = tokenize(Self.prompt(context: leftContext, kana: kana)) + (prefix.isEmpty ? [] : tokenize(prefix))
        // 変換結果は読みよりトークンが多くなることはまずない
        let maxTokens = kana.count + 8
        guard !prompt.isEmpty, prompt.count + maxTokens <= maxBatch else {
            return fail("トークン数 \(prompt.count)")
        }
        let memory = llama_get_memory(context)
        llama_memory_clear(memory, true)
        guard setPrompt(prompt) else { return fail("バッチに入らない") }
        var result = decode()
        guard result == 0 else { return fail("プロンプトの計算 \(result)") }

        var output: [llama_token] = []
        // 文末記号の代わりに区切り文字が出たときの、その手前まで
        var beforeTag: String?
        while output.count < maxTokens {
            guard let logits = llama_get_logits_ith(context, -1) else { return fail("出力の取得") }
            var best: llama_token = 0
            var bestLogit = -Float.infinity
            for i in 0..<nVocab where logits[i] > bestLogit {
                bestLogit = logits[i]
                best = llama_token(i)
            }
            if best == eos || llama_vocab_is_eog(vocab, best) {
                break
            }
            output.append(best)
            beforeTag = GeneratedText.beforeTag(detokenize(output))
            if beforeTag != nil {
                break
            }
            llama_batch_ext_clear(batch)
            guard add(best, pos: Int32(prompt.count + output.count - 1), seq: 0, output: true) != nil else {
                return fail("バッチに入らない")
            }
            result = decode()
            guard result == 0 else { return fail("生成 \(result)") }
        }
        guard beforeTag != nil || output.count < maxTokens else { return fail("長すぎる") }
        let text = prefix + (beforeTag ?? detokenize(output))
        guard Self.isConsistent(text, kana: kana) else { return fail("読みと合わない") }
        guard GeneratedText.isReadable(text) else { return fail("読めない文字がある") }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        logger.info("読み \(kana.count) 文字を変換しました (文脈 \(leftContext.count) 文字, \(output.count) トークン, \(ms) ms)")
        return text
    }

    /**
     * 左文脈の続きを予測する (確定した文のあとにまだ打っていない語を出す)。
     *
     * zenz は読み (カタカナ) も文脈から続けて生成できるので、文脈のあとに読みを生成し、その読みを変換して続きにする。
     * 読みの 1 トークン目の確率が高い順に `count` 通りに分かれ、それぞれ貪欲に読みを伸ばす。
     * 読みは句読点を出したところか `maxKana` 文字で切る。長く伸ばすほど話がそれていくので短く切る。
     *
     * - Parameters:
     *   - leftContext: 左文脈。空のときは予測しない
     *   - count: 予測する候補の数の上限
     *   - deadline: この時刻までに終わらなければ nil を返す
     * - Returns: 続きの候補 (表記)。もっともらしい順
     */
    func predict(context leftContext: String, count: Int, deadline: Date) -> [String]? {
        guard !leftContext.isEmpty, count > 0 else { return nil }
        let start = Date()
        func fail(_ reason: String) -> [String]? {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.info("予測入力の生成を打ち切りました: \(reason, privacy: .public) (\(ms) ms)")
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        self.deadline.withLock { $0 = deadline.timeIntervalSinceReferenceDate }
        defer { self.deadline.withLock { $0 = .infinity } }

        let branches = min(count, maxSequences - 1)
        let prompt = tokenize(Self.completionPrompt(context: leftContext))
        let maxKanaTokens = Self.maxPredictionKana
        let maxOutputTokens = Self.maxPredictionKana + 8
        // 読みと表記の区切りはバイト単位の複数トークンになることがある
        let outputTokens = tokenize(Self.outputTag)
        guard !prompt.isEmpty, !outputTokens.isEmpty,
              prompt.count + branches * (maxKanaTokens + maxOutputTokens + outputTokens.count) <= maxBatch else {
            return fail("トークン数 \(prompt.count)")
        }
        let memory = llama_get_memory(context)
        llama_memory_clear(memory, true)
        guard setPrompt(prompt) else { return fail("バッチに入らない") }
        var result = decode()
        guard result == 0 else { return fail("プロンプトの計算 \(result)") }
        guard let firstLogits = llama_get_logits_ith(context, -1) else { return fail("出力の取得") }
        // 読みの 1 トークン目はカタカナだけのトークンから選ぶ
        var firstTokens: [(token: llama_token, logit: Float)] = []
        for i in 0..<nVocab {
            let token = llama_token(i)
            let logit = firstLogits[i]
            if firstTokens.count == branches, let last = firstTokens.last, logit <= last.logit {
                continue
            }
            guard Self.isPredictionKana(tokenText(token), first: true) else { continue }
            firstTokens.append((token, logit))
            firstTokens.sort { $0.logit > $1.logit }
            if firstTokens.count > branches {
                firstTokens.removeLast()
            }
        }
        guard !firstTokens.isEmpty else { return fail("読みの候補がない") }

        // 候補 k は seq k+1 でプロンプトの KV を共有して続ける
        struct Branch {
            var tokens: [llama_token]
            var kana: String
            var output: [llama_token] = []
            /// 次に入れるトークン (読みと表記の区切りの残り)。入れ終わるまで出力は使わない
            var pending: [llama_token] = []
            var converting = false
            var done = false
            var failed = false
        }
        var states = firstTokens.map { Branch(tokens: [$0.token], kana: tokenText($0.token)) }
        for k in states.indices {
            llama_memory_seq_cp(memory, 0, Int32(k + 1), -1, -1)
        }
        var nextTokens = states.map { $0.tokens[0] }
        var positions = Array(repeating: Int32(prompt.count), count: states.count)
        while true {
            llama_batch_ext_clear(batch)
            // rows: 計算する候補と、その出力がバッチの何番目か
            var rows: [(k: Int, index: Int32)] = []
            for k in states.indices where !states[k].done {
                guard let index = add(nextTokens[k], pos: positions[k], seq: Int32(k + 1), output: true) else {
                    return fail("バッチに入らない")
                }
                positions[k] += 1
                rows.append((k, index))
            }
            if rows.isEmpty { break }
            result = decode()
            guard result == 0 else { return fail("生成 \(result)") }
            for (k, index) in rows {
                if !states[k].pending.isEmpty {
                    nextTokens[k] = states[k].pending.removeFirst()
                    continue
                }
                guard let logits = llama_get_logits_ith(context, index) else { return fail("出力の取得") }
                var best: llama_token = 0
                var bestLogit = -Float.infinity
                for i in 0..<nVocab where logits[i] > bestLogit {
                    bestLogit = logits[i]
                    best = llama_token(i)
                }
                if states[k].converting {
                    if best == eos || llama_vocab_is_eog(vocab, best) {
                        states[k].done = true
                    } else if states[k].output.count >= maxOutputTokens {
                        states[k].done = true
                        states[k].failed = true
                    } else {
                        states[k].output.append(best)
                        nextTokens[k] = best
                    }
                    continue
                }
                // 読みを伸ばす。句読点を出したら、またはカタカナ以外が来たら、または長くなったら変換に移る
                let text = tokenText(best)
                let endsWithPunctuation = states[k].kana.last.map { Self.predictionPunctuation.contains($0) } ?? false
                if !endsWithPunctuation, states[k].kana.count < maxKanaTokens,
                   Self.isPredictionKana(text, first: false) {
                    states[k].tokens.append(best)
                    states[k].kana += text
                    nextTokens[k] = best
                } else {
                    states[k].converting = true
                    nextTokens[k] = outputTokens[0]
                    states[k].pending = Array(outputTokens.dropFirst())
                }
            }
        }
        var seen = Set<String>()
        var predictions: [String] = []
        for state in states where !state.failed {
            let text = detokenize(state.output)
            guard Self.isConsistent(text, kana: state.kana), Self.isPredictionText(text), seen.insert(text).inserted else { continue }
            predictions.append(text)
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        logger.info("続きを \(predictions.count) 通り予測しました (文脈 \(leftContext.count) 文字, \(ms) ms)")
        return predictions
    }

    /// 単語登録の案のビーム幅
    static let suggestionBeam = 4

    /**
     * 辞書にない語の案 (単語登録の案) を作る。読みに続く変換結果をビームサーチで生成し、もっともらしい順に返す。
     *
     * IME 本体は返した中からいちばん上を 1 つだけ、単語登録の欄に薄く出す。
     * 読みのかなと合わないもの、使えない文字を含むもの、見せた辞書の候補 (`excluded`) と同じもの、
     * 読みのひらがなそのままのものは数えない。送りありは、送り仮名で終わり、その前の字がひらがなでないものだけを数える
     * ("考え" は数え、"考" や "駆りたて" (かりた + て) は数えない)。SKK では送り仮名を最後の漢字のすぐあとから打つため。
     *
     * ビームは 1 回のバッチでまとめて計算する。ビームごとに seq を割り当て、伸ばすたびに親の seq を写してから 1 トークン足す
     * (プロンプトと共通部分の KV は写すだけで計算し直さない)。親と子が同じ seq にならないよう、seq は 2 組を交互に使う。
     *
     * - Parameters:
     *   - leftContext: 左文脈
     *   - kana: 読み (カタカナ)。送りありは送り仮名を含む
     *   - okuri: 送り仮名 (ひらがな)。送りなしは nil
     *   - excluded: 案にしない表記 (見せた辞書の候補。送りありは送り仮名を付けたもの)
     *   - count: 返す案の数の上限
     *   - deadline: この時刻までに終わらなければ nil を返す
     * - Returns: 案 (もっともらしい順)。生成に失敗したときは nil
     */
    func suggest(context leftContext: String, kana: String, okuri: String?, excluded: Set<String>, count: Int,
                 deadline: Date) -> [String]? {
        guard !kana.isEmpty, count > 0 else { return nil }
        let start = Date()
        func fail(_ reason: String) -> [String]? {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.info("単語登録の案の生成を打ち切りました: \(reason, privacy: .public) (\(ms) ms)")
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        self.deadline.withLock { $0 = deadline.timeIntervalSinceReferenceDate }
        defer { self.deadline.withLock { $0 = .infinity } }

        // 案は読みよりトークンが多くなることはまずない
        let hiragana = Self.hiragana(kana)
        guard let texts = beamSearch(prompt: tokenize(Self.prompt(context: leftContext, kana: kana)),
                                     maxTokens: kana.count + 4,
                                     count: count,
                                     accepts: { text in
                                         Self.isSuggestionText(text) && Self.isConsistent(text, kana: kana) && text != hiragana &&
                                             Self.endsWithOkuri(text, okuri: okuri) && !excluded.contains(text)
                                     },
                                     extends: { Self.isSuggestionPrefix($0, kana: kana) },
                                     fail: fail) else {
            return nil
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        logger.info("単語登録の案を \(texts.count) 個作りました (文脈 \(leftContext.count) 文字, 読み \(kana.count) 文字, \(ms) ms)")
        return texts
    }

    /**
     * 読み全体を漢字かな交じりに変換した候補を、もっともらしい順にいくつか返す (あとから変換で、もう一度 C-j を押したときの候補)。
     *
     * 単語登録の案 (``suggest(context:kana:okuri:excluded:count:deadline:)``) と同じビームサーチで、句読点やかっこも使える。
     * 読みのかなと合わないものは数えない。読みのひらがなそのままのものも数える。
     *
     * - Parameters:
     *   - leftContext: 左文脈
     *   - kana: 読み (カタカナ)
     *   - count: 返す候補の数の上限
     *   - deadline: この時刻までに終わらなければ nil を返す
     * - Returns: 変換結果 (もっともらしい順)。生成に失敗したときは nil
     */
    func convertCandidates(context leftContext: String, kana: String, count: Int, deadline: Date) -> [String]? {
        guard !kana.isEmpty, count > 0 else { return nil }
        let start = Date()
        func fail(_ reason: String) -> [String]? {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            logger.info("変換の候補の生成を打ち切りました: \(reason, privacy: .public) (\(ms) ms)")
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        self.deadline.withLock { $0 = deadline.timeIntervalSinceReferenceDate }
        defer { self.deadline.withLock { $0 = .infinity } }

        guard let texts = beamSearch(prompt: tokenize(Self.prompt(context: leftContext, kana: kana)),
                                     maxTokens: kana.count + 8,
                                     count: count,
                                     accepts: { Self.isSentenceText($0) && Self.isConsistent($0, kana: kana) },
                                     extends: { Self.isSentencePrefix($0, kana: kana) },
                                     fail: fail) else {
            return nil
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        logger.info("変換の候補を \(texts.count) 個作りました (文脈 \(leftContext.count) 文字, 読み \(kana.count) 文字, \(ms) ms)")
        return texts
    }

    /**
     * プロンプトの続きをビームサーチで生成し、対数尤度の高い順に最大 count 個返す。lock を取ってから呼ぶこと。
     *
     * ビームは 1 回のバッチでまとめて計算する。ビームごとに seq を割り当て、伸ばすたびに親の seq を写してから 1 トークン足す
     * (プロンプトと共通部分の KV は写すだけで計算し直さない)。親と子が同じ seq にならないよう、seq は 2 組を交互に使う。
     *
     * - Parameters:
     *   - accepts: 生成し終えたものを結果に数えるか
     *   - extends: 生成の途中のものを伸ばすか (枝刈り)
     *   - fail: 失敗したときに呼ぶ (ログを出して nil を返す)
     */
    private func beamSearch(prompt: [llama_token], maxTokens: Int, count: Int,
                            accepts: (String) -> Bool, extends: (String) -> Bool,
                            fail: (String) -> [String]?) -> [String]? {
        let beam = min(Self.suggestionBeam, (maxSequences - 1) / 2)
        guard beam > 0 else { return fail("seq が足りない") }
        guard !prompt.isEmpty, prompt.count + beam * (maxTokens + 1) <= maxBatch else {
            return fail("トークン数 \(prompt.count)")
        }
        let memory = llama_get_memory(context)
        llama_memory_clear(memory, true)
        guard setPrompt(prompt) else { return fail("バッチに入らない") }
        var result = decode()
        guard result == 0 else { return fail("プロンプトの計算 \(result)") }

        struct Hypothesis {
            var tokens: [llama_token]
            var score: Double
            /// KV が入っている seq と、最後のトークンの出力がバッチの何番目か
            var seq: Int32
            var outputIndex: Int32
        }
        struct Extension {
            let parent: Int
            /// nil は文末記号 (ここで終わる)
            let token: llama_token?
            let score: Double
        }
        var live = [Hypothesis(tokens: [], score: 0, seq: 0, outputIndex: -1)]
        var finished: [(text: String, score: Double)] = []
        var bank: Int32 = 0
        for _ in 0...maxTokens {
            var extensions: [Extension] = []
            for (parent, hypothesis) in live.enumerated() {
                guard let logits = llama_get_logits_ith(context, hypothesis.outputIndex) else { return fail("出力の取得") }
                let logProbs = LogSoftmax(logits: logits, count: nVocab)
                for token in Self.topTokens(logProbs.logits, count: beam) {
                    let score = hypothesis.score + logProbs[token]
                    if token == eos || llama_vocab_is_eog(vocab, token) {
                        if !hypothesis.tokens.isEmpty {
                            extensions.append(Extension(parent: parent, token: nil, score: score))
                        }
                    } else if hypothesis.tokens.count < maxTokens {
                        extensions.append(Extension(parent: parent, token: token, score: score))
                    }
                }
            }
            extensions.sort { $0.score > $1.score }
            var next: [Hypothesis] = []
            for candidate in extensions {
                // 対数尤度は伸ばすほど下がるので、上位 count 個に届かないものは伸ばしても入らない
                if finished.count >= count, let last = finished.last, candidate.score <= last.score {
                    break
                }
                let parent = live[candidate.parent]
                guard let token = candidate.token else {
                    let text = detokenize(parent.tokens)
                    if accepts(text), !finished.contains(where: { $0.text == text }) {
                        finished.append((text, candidate.score))
                        finished.sort { $0.score > $1.score }
                        if finished.count > count {
                            finished.removeLast()
                        }
                    }
                    continue
                }
                guard next.count < beam else { continue }
                let tokens = parent.tokens + [token]
                guard extends(detokenize(tokens)) else { continue }
                next.append(Hypothesis(tokens: tokens, score: candidate.score, seq: parent.seq, outputIndex: -1))
            }
            if next.isEmpty { break }
            // 子は親とは別の組の seq に入れる (プロンプトの seq 0 は写すだけで書き換えない)
            bank = bank == 1 ? 2 : 1
            llama_batch_ext_clear(batch)
            for k in next.indices {
                let seq = (bank - 1) * Int32(beam) + Int32(k) + 1
                llama_memory_seq_rm(memory, seq, -1, -1)
                llama_memory_seq_cp(memory, next[k].seq, seq, -1, -1)
                let pos = Int32(prompt.count + next[k].tokens.count - 1)
                guard let index = add(next[k].tokens[next[k].tokens.count - 1], pos: pos, seq: seq, output: true) else {
                    return fail("バッチに入らない")
                }
                next[k].seq = seq
                next[k].outputIndex = index
            }
            result = decode()
            guard result == 0 else { return fail("生成 \(result)") }
            live = next
        }
        return finished.map(\.text)
    }

    /// ロジットの大きい順に count 個のトークン
    private static func topTokens(_ logits: [Float], count: Int) -> [llama_token] {
        var top: [(token: llama_token, logit: Float)] = []
        for (i, logit) in logits.enumerated() {
            if top.count == count, let last = top.last, logit <= last.logit {
                continue
            }
            top.append((llama_token(i), logit))
            top.sort { $0.logit > $1.logit }
            if top.count > count {
                top.removeLast()
            }
        }
        return top.map(\.token)
    }

    /**
     * 送りありの案として数えてよいか。送り仮名で終わり、その前の字がひらがなでないこと ("考え" + "え" はよく、"駆りたて" + "て" はだめ)。
     * 送りなし (`okuri` が nil か空) は常に true
     */
    static func endsWithOkuri(_ text: String, okuri: String?) -> Bool {
        guard let okuri, !okuri.isEmpty else { return true }
        guard text.count > okuri.count, text.hasSuffix(okuri) else { return false }
        let last = text.dropLast(okuri.count).unicodeScalars.last!
        return !(0x3041...0x3096).contains(last.value)
    }

    /// カタカナをひらがなにする (読みのひらがなそのままの案をはじくため)
    static func hiragana(_ kana: String) -> String {
        String(String.UnicodeScalarView(kana.unicodeScalars.map { scalar in
            (0x30A1...0x30F6).contains(scalar.value) ? Unicode.Scalar(scalar.value - 0x60)! : scalar
        }))
    }

    /// 単語登録の案に使ってよい文字か。かな、漢字、長音、々・〆、中黒、英数字 (全角・半角)
    static func isSuggestionScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3041...0x3096, 0x30A1...0x30FC, 0x3005, 0x3006, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
            return true
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return true
        default:
            return false
        }
    }

    /// 単語登録の案として出してよい表記か
    static func isSuggestionText(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy(isSuggestionScalar)
    }

    /**
     * 生成の途中の文字列が、伸ばせば単語登録の案になりうるか (枝刈り用)。
     *
     * 使えない文字がなく、かなが読みのかなを順に拾った並びになっていること。
     * バイト単位のトークンで文字の途中まで生成したときは末尾が U+FFFD になるので、そこは見ない。
     */
    static func isSuggestionPrefix(_ text: String, kana: String) -> Bool {
        var scalars = Array(text.unicodeScalars)
        while scalars.last == "\u{FFFD}" {
            scalars.removeLast()
        }
        guard scalars.allSatisfy(isSuggestionScalar) else { return false }
        let reading = kana.unicodeScalars.compactMap(normalizeKana)
        var index = reading.startIndex
        for case let scalar? in scalars.map(normalizeKana) {
            guard let found = reading[index...].firstIndex(of: scalar) else { return false }
            index = reading.index(after: found)
        }
        return true
    }

    /// 文の変換結果に使ってよい文字か。単語登録の案の文字に句読点とかっこを足したもの
    static func isSentenceScalar(_ scalar: Unicode.Scalar) -> Bool {
        isSuggestionScalar(scalar) || "、。，．！？「」『』（）・".unicodeScalars.contains(scalar)
    }

    /// 文の変換結果として出してよい表記か
    static func isSentenceText(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy(isSentenceScalar)
    }

    /// 生成の途中の文字列が、伸ばせば文の変換結果になりうるか (枝刈り用、``isSuggestionPrefix(_:kana:)`` の文の版)
    static func isSentencePrefix(_ text: String, kana: String) -> Bool {
        var scalars = Array(text.unicodeScalars)
        while scalars.last == "\u{FFFD}" {
            scalars.removeLast()
        }
        guard scalars.allSatisfy(isSentenceScalar) else { return false }
        let reading = kana.unicodeScalars.compactMap(normalizeKana)
        var index = reading.startIndex
        for case let scalar? in scalars.map(normalizeKana) {
            guard let found = reading[index...].firstIndex(of: scalar) else { return false }
            index = reading.index(after: found)
        }
        return true
    }

    /// かなをカタカナにそろえる。かな以外は nil
    private static func normalizeKana(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        switch scalar.value {
        case 0x3041...0x3096: return Unicode.Scalar(scalar.value + 0x60)
        case 0x30A1...0x30FA, 0x30FC: return scalar
        default: return nil
        }
    }

    /// 予測入力で生成する読みの最大の文字数
    static let maxPredictionKana = 8
    /// 予測入力で読みを切る句読点
    static let predictionPunctuation: Set<Character> = ["、", "。", "！", "？"]

    /// 予測入力の読みに使えるトークンか。1 トークン目はカタカナだけ、2 トークン目以降は句読点も使える
    static func isPredictionKana(_ text: String, first: Bool) -> Bool {
        guard !text.isEmpty else { return false }
        return text.allSatisfy { char in
            if !first && predictionPunctuation.contains(char) { return true }
            return char.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) || $0.value == 0x30FC }
        }
    }

    /// 続きの候補として出してよい表記か。絵文字や記号の並びのような候補ははじく
    static func isPredictionText(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x3041...0x3096, 0x30A1...0x30FA, 0x30FC, 0x3005, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
                return true
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
                return true
            default:
                return predictionPunctuation.contains(Character(scalar))
            }
        }
    }

    private func tokenText(_ token: llama_token) -> String {
        detokenize([token])
    }

    /**
     * 生成した変換結果が読みと矛盾しないか。
     *
     * 漢字の読みまでは確かめられないので、変換結果のかな (ひらがな・カタカナ) が読みのかなを順に拾った並びになっているか、
     * 変換結果がかなだけのときは読みと一致するかを見る。たとえば「すもももももももものうち」から「も」が 1 つ落ちたものははじく。
     */
    static func isConsistent(_ text: String, kana: String) -> Bool {
        guard !text.isEmpty else { return false }
        func normalize(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
            switch scalar.value {
            case 0x3041...0x3096: return Unicode.Scalar(scalar.value + 0x60)
            case 0x30A1...0x30FA, 0x30FC: return scalar
            default: return nil
            }
        }
        let reading = kana.unicodeScalars.compactMap(normalize)
        let textKana = text.unicodeScalars.map(normalize)
        if textKana.allSatisfy({ $0 != nil }) {
            return textKana.compactMap { $0 } == reading
        }
        var index = reading.startIndex
        for case let scalar? in textKana {
            guard let found = reading[index...].firstIndex(of: scalar) else { return false }
            index = reading.index(after: found)
        }
        return true
    }

    private func detokenize(_ tokens: [llama_token]) -> String {
        var buffer = [CChar](repeating: 0, count: tokens.count * 16 + 16)
        let n = llama_detokenize(vocab, tokens, Int32(tokens.count), &buffer, Int32(buffer.count), true, false)
        guard n > 0 else { return "" }
        return String(decoding: buffer[0..<Int(n)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private func tokenize(_ text: String) -> [llama_token] {
        Self.tokenize(vocab: vocab, text)
    }

    private static func tokenize(vocab: OpaquePointer, _ text: String) -> [llama_token] {
        let utf8 = Array(text.utf8CString)
        let length = Int32(utf8.count - 1)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 4)
        var n = llama_tokenize(vocab, utf8, length, &tokens, Int32(tokens.count), false, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, utf8, length, &tokens, Int32(tokens.count), false, true)
        }
        return Array(tokens.prefix(Int(max(n, 0))))
    }

    /// バッチを空にしてプロンプトを seq 0 に入れる。出力 (ロジット) は最後のトークンの分だけ取る
    private func setPrompt(_ tokens: [llama_token]) -> Bool {
        llama_batch_ext_clear(batch)
        for (i, token) in tokens.enumerated() {
            guard add(token, pos: Int32(i), seq: 0, output: i == tokens.count - 1) != nil else { return false }
        }
        return true
    }

    /**
     * バッチにトークンを 1 つ足す。
     *
     * - Returns: バッチの何番目に入ったか (出力を llama_get_logits_ith で取るときに使う)。バッチがいっぱいなどで足せなければ nil
     */
    private func add(_ token: llama_token, pos: llama_pos, seq: llama_seq_id, output: Bool) -> Int32? {
        let index = llama_batch_ext_add_token(batch, seq, token)
        var pos = pos
        guard index >= 0, llama_batch_ext_set_pos(batch, index, &pos), llama_batch_ext_set_output_logits(batch, index, output) else {
            return nil
        }
        return index
    }

    /// バッチを計算する。戻り値は llama_decode と同じ (0 は成功、2 は締め切りでの打ち切り)
    private func decode() -> Int32 {
        llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
    }
}

/// ロジット 1 行分の log-softmax。llama のバッファは次の計算で上書きされるのでコピーして持つ
private struct LogSoftmax {
    let logits: [Float]
    let logSumExp: Double

    init(logits pointer: UnsafeMutablePointer<Float>, count: Int) {
        let logits = Array(UnsafeBufferPointer(start: pointer, count: count))
        let maxLogit = logits.max() ?? 0
        var sum = 0.0
        for logit in logits {
            sum += exp(Double(logit - maxLogit))
        }
        self.logits = logits
        logSumExp = Double(maxLogit) + log(sum)
    }

    subscript(token: llama_token) -> Double {
        Double(logits[Int(token)]) - logSumExp
    }
}
