// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// GitHubのReleaseページにあるatom+xmlをFetchUpdateService XPC取得し、パースした結果を返します。
struct UpdateChecker {
    /// 最新の安定版を取得する。development が true なら、開発版と比べて新しいほうを返す
    func fetch(development: Bool) async throws -> Release {
        let stable = try await fetchRelease(development: false)
        guard development else {
            return stable
        }
        do {
            return Self.newer(stable, try await fetchRelease(development: true))
        } catch {
            // 開発版がまだ 1 つもないときなど
            logger.error("開発版の情報を取得できなかったので安定版だけを確認します: \(error, privacy: .public)")
            return stable
        }
    }

    static func newer(_ stable: Release, _ development: Release) -> Release {
        development.version > stable.version ? development : stable
    }

    private func fetchRelease(development: Bool) async throws -> Release {
        let service = NSXPCConnection(serviceName: "io.github.mamorlis.inputmethod.llmskk.FetchUpdateService")
        service.remoteObjectInterface = NSXPCInterface(with: (any FetchUpdateServiceProtocol).self)
        service.resume()
        
        defer {
            service.invalidate()
        }

        guard let proxy = service.remoteObjectProxy as? any FetchUpdateServiceProtocol else {
            throw FetchUpdateServiceError.invalidProxy
        }
        let response = try await proxy.fetch(development: development)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Release.self, from: response)
    }
}

/// 定期的な更新確認の予定。毎月 1 日 (この Mac のタイムゾーンで 0 時) を過ぎてから最初の機会に 1 回確認する。
enum ScheduledUpdateCheck {
    /// 最後に確認した日時から見て、次に確認する日時 (その翌月の 1 日の 0 時) を返します。
    ///
    /// 「毎月 1 日」は和暦などほかの暦を選んでいても西暦の 1 日にする。
    static func nextCheckDate(after lastChecked: Date, timeZone: TimeZone = .current) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if let month = calendar.dateInterval(of: .month, for: lastChecked) {
            return month.end
        }
        // 西暦では起きないはずだが、念のため 1 か月ほど後にする
        return lastChecked.addingTimeInterval(30 * 24 * 60 * 60)
    }
}
