// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class ReleaseVersionTests: XCTestCase {
    func testComparable() {
        XCTAssertTrue(ver(1, 0, 0) > ver(0, 9, 9))
        XCTAssertTrue(ver(10, 0, 0) > ver(9, 9, 9))
        XCTAssertTrue(ver(0, 10, 0) > ver(0, 9, 9))
        XCTAssertTrue(ver(0, 0, 10) > ver(0, 0, 9))
        XCTAssertTrue(ver(0, 2, 0, 1) > ver(0, 2, 0), "開発版は同じ番号の安定版より新しい")
        XCTAssertTrue(ver(0, 2, 0, 10) > ver(0, 2, 0, 9))
        XCTAssertTrue(ver(0, 2, 1) > ver(0, 2, 0, 99), "次の安定版は開発版より新しい")
        XCTAssertFalse(ver(0, 2, 0) > ver(0, 2, 0))
    }

    func testDevelopment() {
        XCTAssertEqual(ver(0, 2, 0, 57).description, "0.2.0.57")
        XCTAssertEqual(ver(0, 2, 0).description, "0.2.0")
        XCTAssertTrue(ver(0, 2, 0, 57).isDevelopment)
        XCTAssertFalse(ver(0, 2, 0).isDevelopment)
        XCTAssertTrue(ver(0, 2, 0).isStableRelease(of: ver(0, 2, 0, 57)))
        XCTAssertFalse(ver(0, 1, 0).isStableRelease(of: ver(0, 2, 0, 57)), "前の番号の安定版には戻さない")
        XCTAssertFalse(ver(0, 2, 0, 56).isStableRelease(of: ver(0, 2, 0, 57)), "前の開発版には戻さない")
        XCTAssertFalse(ver(0, 2, 0).isStableRelease(of: ver(0, 2, 0)))
        XCTAssertFalse(ver(0, 1, 0).isStableRelease(of: ver(0, 2, 0)))
    }

    func testInit() {
        XCTAssertEqual(try? ReleaseVersion(string: "1.2.30"), ver(1, 2, 30))
        XCTAssertEqual(try? ReleaseVersion(string: "0.2.0.57"), ver(0, 2, 0, 57))
        XCTAssertNil(try? ReleaseVersion(string: "0.2.0.0"), "開発版の番号は1から")
        XCTAssertNil(try? ReleaseVersion(string: "0.2.0.1.2"))
        XCTAssertNil(try? ReleaseVersion(string: "0.2.0.99999999999999999999"))
        XCTAssertNil(try? ReleaseVersion(string: "v1.0.0"), "数字以外つけてはいけない")
        XCTAssertNil(try? ReleaseVersion(string: "2.0"), "数字は3つないといけない")
        XCTAssertNil(try? ReleaseVersion(string: "0.f.0"), "数字は10進数じゃないといけない")
        XCTAssertNil(try? ReleaseVersion(string: "0.1.0-beta1"), "ベータバージョンのような形式は受理しない")
    }

    private func ver(_ major: Int = 0, _ minor: Int = 0, _ patch: Int = 0, _ build: Int? = nil) -> ReleaseVersion {
        return ReleaseVersion(major: major, minor: minor, patch: patch, build: build)
    }
}
