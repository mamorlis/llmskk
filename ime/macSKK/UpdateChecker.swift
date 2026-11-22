// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// GitHubのReleaseページにあるatom+xmlをFetchUpdateService XPC取得し、パースした結果を返します。
struct UpdateChecker {
    // atomをパースして返すので新しい順で返す
    func fetch() async throws -> Release {
        let service = NSXPCConnection(serviceName: "io.github.mamorlis.inputmethod.llmskk.FetchUpdateService")
        service.remoteObjectInterface = NSXPCInterface(with: (any FetchUpdateServiceProtocol).self)
        service.resume()
        
        defer {
            service.invalidate()
        }

        guard let proxy = service.remoteObjectProxy as? any FetchUpdateServiceProtocol else {
            throw FetchUpdateServiceError.invalidProxy
        }
        let response = try await proxy.fetch()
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
