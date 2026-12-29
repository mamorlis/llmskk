// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// リリースされたバージョン番号。PackageDescription.Versionと同じようにセマンティックバージョニングを採用しています。
struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable, Decodable {
    enum ReleaseVersionError: Error {
        case invalidFormat
    }

    let major: Int
    let minor: Int
    let patch: Int
    /// 開発版の通し番号。0.2.0.57 は、0.2.0 のあとに main から作った開発版。安定版は nil
    let build: Int?

    /// main から自動で作った開発版か
    var isDevelopment: Bool { build != nil }

    var description: String {
        let stable = "\(major).\(minor).\(patch)"
        return build.map { "\(stable).\($0)" } ?? stable
    }

    // Comparable
    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.major != rhs.major {
            return lhs.major < rhs.major
        } else if lhs.minor != rhs.minor {
            return lhs.minor < rhs.minor
        } else if lhs.patch != rhs.patch {
            return lhs.patch < rhs.patch
        } else {
            // 開発版は、同じ番号の安定版より新しく、次の番号の安定版より古い
            return (lhs.build ?? 0) < (rhs.build ?? 0)
        }
    }

    /// 開発版 other をやめて戻せる安定版か。設定や辞書の形が変わっているかもしれないので、同じ番号の安定版にだけ戻せる
    func isStableRelease(of other: Self) -> Bool {
        !isDevelopment && other.isDevelopment && (major, minor, patch) == (other.major, other.minor, other.patch)
    }

    init(major: Int, minor: Int, patch: Int, build: Int? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.build = build
    }

    init(string: String) throws {
        guard let match = string.wholeMatch(of: /([0-9]+)\.([0-9]+)\.([0-9]+)(?:\.([1-9][0-9]*))?/),
              let major = Int(match.1),
              let minor = Int(match.2),
              let patch = Int(match.3) else {
            throw ReleaseVersionError.invalidFormat
        }
        var build: Int?
        if let string = match.4 {
            guard let number = Int(string) else {
                throw ReleaseVersionError.invalidFormat
            }
            build = number
        }
        self.init(major: major, minor: minor, patch: patch, build: build)
    }

    init(from decoder: any Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        try self.init(string: string)
    }
}
