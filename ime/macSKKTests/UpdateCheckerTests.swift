// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class UpdateCheckerTests: XCTestCase {
    func testDecode() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "release", withExtension: "json"))
        let data = try Data(NSData(contentsOf: fileURL))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let release = try decoder.decode(Release.self, from: data)
        XCTAssertEqual(release.version, ReleaseVersion(major: 1, minor: 11, patch: 0))
        XCTAssertEqual(release.updated.ISO8601Format(), "2025-02-23T11:36:20Z")
        XCTAssertEqual(release.url.absoluteString, "https://github.com/mtgto/macSKK/releases/tag/1.11.0")
        XCTAssertEqual(release.content, "- 補完候補をSKKServから取得するテスト機能を設定画面に追加 (#309)\r\n- abbrevモードでTab補完すると前のモードに戻れなくなるバグを修正 (#312)\r\n- Spaceにスペースキー以外を割り当てているときnormalモードでは入力されたキーの入力を優先する (#310)\r\n- 起動時に設定変更したようなログが出ていたのを修正 (#313)\r\n- ひらがなモードで文字未入力時はPageDnなどの特殊キーを無視する (#314)\r\n- 選択文字列から変換候補を逆引きして読みとして変換を再度開始 (再変換) (#294)")
    }

    func testScheduledUpdateCheckNextCheckDate() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let formatter = ISO8601DateFormatter()
        func date(_ string: String) throws -> Date {
            try XCTUnwrap(formatter.date(from: string))
        }
        // 月の途中に確認したら翌月 1 日の 0 時
        XCTAssertEqual(ScheduledUpdateCheck.nextCheckDate(after: try date("2026-11-22T21:55:00+09:00"), timeZone: tokyo),
                       try date("2026-12-01T00:00:00+09:00"))
        // 1 日の 0 時ちょうどに確認したら、その日ではなく翌月の 1 日
        XCTAssertEqual(ScheduledUpdateCheck.nextCheckDate(after: try date("2026-12-01T00:00:00+09:00"), timeZone: tokyo),
                       try date("2027-01-01T00:00:00+09:00"))
        // 年をまたぐ
        XCTAssertEqual(ScheduledUpdateCheck.nextCheckDate(after: try date("2026-12-31T23:59:59+09:00"), timeZone: tokyo),
                       try date("2027-01-01T00:00:00+09:00"))
        // 2 月 (うるう年)
        XCTAssertEqual(ScheduledUpdateCheck.nextCheckDate(after: try date("2028-02-29T12:00:00+09:00"), timeZone: tokyo),
                       try date("2028-03-01T00:00:00+09:00"))
        // UTC ではまだ 11 月でも、その Mac のタイムゾーン (東京) で 12 月なら翌年 1 月 1 日
        XCTAssertEqual(ScheduledUpdateCheck.nextCheckDate(after: try date("2026-11-30T16:00:00Z"), timeZone: tokyo),
                       try date("2027-01-01T00:00:00+09:00"))
    }
}
