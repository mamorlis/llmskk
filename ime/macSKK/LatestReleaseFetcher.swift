// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum LatestReleaseFetcherError: Error {
    case invalidData
}

@globalActor
actor LatestReleaseFetcher {
    public static let shared = LatestReleaseFetcher()
    /// 前回取得を開始した時間
    private(set) var lastFetchedDate: Date? = nil
    /// 前回の取得で開発版も確認したか
    private var lastFetchedDevelopment = false
    private(set) var latestRelease: Release? = nil
    private let updateChecker = UpdateChecker()

    func fetch(development: Bool) async throws -> Release {
        // 安定版だけか開発版も使うかを切り替えたときは、待たずに取り直す
        if let lastFetchedDate, development == lastFetchedDevelopment {
            let interval = -lastFetchedDate.timeIntervalSinceNow
            if interval < 60 {
                logger.log("前回の更新取得から60秒経っていないため \(Int(interval))秒スリープします")
                try await Task.sleep(for: .seconds(interval))
            }
        }

        lastFetchedDate = Date()
        lastFetchedDevelopment = development
        let latestRelease = try await updateChecker.fetch(development: development)
        self.latestRelease = latestRelease
        return latestRelease
    }
}
