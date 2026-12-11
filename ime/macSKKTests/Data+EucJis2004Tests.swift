// SPDX-FileCopyrightText: 2024 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class URLEucJis2004Tests: XCTestCase {
    func testLoad() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "euc-jis-2004", withExtension: "txt"))
        let data = try Data(contentsOf: fileURL)
        XCTAssertEqual(try data.eucJis2004String(), "川﨑")
    }

    func testLoadFail() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SKK-JISYO.test", withExtension: "utf8"))
        let data = try Data(contentsOf: fileURL)
        XCTAssertThrowsError(try data.eucJis2004String()) {
            XCTAssertEqual($0 as! EucJis2004Error, EucJis2004Error.convert)
        }
    }

    func testLoadEmpty() throws {
        let fileURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "empty", withExtension: "txt"))
        let data = try Data(contentsOf: fileURL)
        XCTAssertEqual(try data.eucJis2004String(), "")
    }
}

// 一時的な調査: macOS の iconv (EUC-JISX0213) が JIS X 0213 のどの字で失敗するかを調べる
final class IconvProbeTests: XCTestCase {
    func testProbe() throws {
        var lines: [String] = []
        func probe(_ bytes: [UInt8]) -> String {
            let hex = bytes.map { String(format: "%02X", $0) }.joined()
            do {
                let s = try Data(bytes).eucJis2004String()
                return "\(hex)=" + s.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: "+")
            } catch {
                return "\(hex)=ERR"
            }
        }
        for code in ["A4F7", "A5F7", "A6F8", "ABC4", "ABE5", "A1EF", "A1B1", "A1BD", "A1C0", "A1C1", "A1C2", "A1DD", "A1F1", "A1F2", "A2CC", "A2D6", "A1A1", "8EB1", "8FA1A1", "8FA1A2", "8FFEF6", "AEA2", "F9A1", "FCF3"] {
            var bytes: [UInt8] = []
            var i = code.startIndex
            while i < code.endIndex {
                let j = code.index(i, offsetBy: 2)
                bytes.append(UInt8(code[i..<j], radix: 16)!)
                i = j
            }
            lines.append(probe(bytes))
        }
        // 全部の 2 バイト・3 バイトの符号で失敗するものを数える
        var failures: [String] = []
        var total = 0
        for prefix in [[], [UInt8(0x8F)]] {
            for a in UInt8(0xA1)...UInt8(0xFE) {
                for b in UInt8(0xA1)...UInt8(0xFE) {
                    let bytes = prefix + [a, b]
                    total += 1
                    if (try? Data(bytes).eucJis2004String()) == nil {
                        failures.append(bytes.map { String(format: "%02X", $0) }.joined())
                    }
                }
            }
        }
        lines.append("failures \(failures.count)/\(total)")
        lines.append("plane1 failures: " + failures.filter { !$0.hasPrefix("8F") }.joined(separator: " "))
        lines.append("plane2 failure rows: " + Set(failures.filter { $0.hasPrefix("8F") }.map { String($0.dropFirst(2).prefix(2)) }).sorted().joined(separator: " "))
        XCTFail(lines.joined(separator: "\n"))
    }
}
