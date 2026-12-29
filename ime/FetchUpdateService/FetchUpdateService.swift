// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

// Console.appで見るときにまとめて見れるようにsubsystemはアプリと同じのほうがよいかも? (categoryを変えるとか)
let logger: Logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "main")

class FetchUpdateService: NSObject, FetchUpdateServiceProtocol {
    /**
     * GitHub APIで最新のリリースを取得する。
     * APIドキュメントにもあるようにパブリックリソースのみの場合は認証不要で取得できる。
     * https://docs.github.com/ja/rest/releases/releases?apiVersion=2022-11-28#get-the-latest-release
     *
     * 開発版はプレリリースなので latest には出てこない。決まったタグ dev のリリースを取得する。
     */
    @objc func fetch(development: Bool) async throws -> Data {
        let path = development ? "tags/dev" : "latest"
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/mamorlis/llmskk/releases/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                fatalError("HTTPURLResponseになっていない")
            }
            if response.statusCode != 200 {
                logger.info("最新リリースの情報の取得時のHTTPステータスが \(response.statusCode) でした")
                throw FetchUpdateServiceError.invalidResponse
            }
            return data
        } catch {
            throw FetchUpdateServiceError.network
        }
    }

    @objc func download(from url: URL, to fileHandle: FileHandle, maxBytes: Int, reply: @escaping @Sendable (String?) -> Void) {
        guard url.scheme == "https" else {
            reply("not https: \(url.absoluteString)")
            return
        }
        logger.log("\(url.lastPathComponent, privacy: .public) をダウンロードします")
        let writer = DownloadWriter(fileHandle: fileHandle, maxBytes: maxBytes) { error in
            if let error {
                logger.error("\(url.lastPathComponent, privacy: .public) のダウンロードに失敗しました: \(error, privacy: .public)")
            } else {
                logger.log("\(url.lastPathComponent, privacy: .public) をダウンロードしました")
            }
            reply(error)
        }
        // キャッシュやクッキーを残さない。デリゲートのキューは URLSession が作る直列のもの
        let session = URLSession(configuration: .ephemeral, delegate: writer, delegateQueue: nil)
        session.dataTask(with: url).resume()
        // タスクが終わったらセッションを捨てる (デリゲートへの参照もそこで切れる)
        session.finishTasksAndInvalidate()
    }
}

/**
 * URLSession から届いたデータを順にファイルに書き込む。
 *
 * デリゲートのメソッドは URLSession の直列キューから呼ばれるので、可変の状態はそこでしか触らない。
 */
private final class DownloadWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let fileHandle: FileHandle
    private let maxBytes: Int
    private let completion: @Sendable (String?) -> Void
    private var written = 0
    private var failure: String?

    init(fileHandle: FileHandle, maxBytes: Int, completion: @escaping @Sendable (String?) -> Void) {
        self.fileHandle = fileHandle
        self.maxBytes = maxBytes
        self.completion = completion
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        // リダイレクトのあとの最終的な応答。エラーページの中身は書き込まない
        if let response = dataTask.response as? HTTPURLResponse, response.statusCode != 200 {
            fail("HTTP \(response.statusCode)", task: dataTask)
            return
        }
        written += data.count
        if written > maxBytes {
            fail("larger than \(maxBytes) bytes", task: dataTask)
            return
        }
        do {
            try fileHandle.write(contentsOf: data)
        } catch {
            fail("write failed: \(error.localizedDescription)", task: dataTask)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if failure == nil, let response = task.response as? HTTPURLResponse, response.statusCode != 200 {
            failure = "HTTP \(response.statusCode)"
        }
        // IME 本体から受け取ったファイルディスクリプタの複製を閉じる (IME 本体のものは開いたまま)
        try? fileHandle.close()
        if let failure {
            completion(failure)
        } else if let error {
            completion(error.localizedDescription)
        } else {
            completion(nil)
        }
    }

    private func fail(_ reason: String, task: URLSessionTask) {
        failure = reason
        task.cancel()
    }
}
