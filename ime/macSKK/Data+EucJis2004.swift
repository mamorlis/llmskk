// SPDX-FileCopyrightText: 2024 mtgto <hogerappa@gmail.com>
// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

enum EucJis2004Error: Error {
    /// EUC-JIS-2004 として正しくないバイト列があった
    case convert
}

extension Data {
    /**
     * EUC-JIS-2004 (JIS X 0213:2004 の EUC 形式) としてデコードする。
     *
     * EUC-JIS-2004 は EUC-JP (JIS X 0208) の上位互換なので、EUC-JP の辞書もこれで読む。
     * 以前は iconv の EUC-JISX0213 を使っていたが、macOS 14 からの iconv は GNU libiconv から別の実装に変わり、
     * か゚ のように Unicode の 2 つの値で表す字などで失敗して、SKK-JISYO.JIS3_4 などの辞書を読めなかった。
     * そのため ``EucJis2004Table`` の表で自前で変換する。表は GNU libiconv の EUC-JISX0213 と同じ結果になるようにしてある。
     *
     * - EUC として正しくないバイト列 (UTF-8 のファイルを読んだときなど) があれば ``EucJis2004Error/convert`` を投げる
     * - 形は正しいが JIS X 0213 に字のない区点 (JIS X 0212 の補助漢字など) は U+FFFD にして、数をログに出す
     */
    func eucJis2004String() throws -> String {
        if isEmpty {
            return ""
        }
        let table = EucJis2004Mapping.shared
        var utf8: [UInt8] = []
        // 2 バイトの字は UTF-8 で 3 バイト、3 バイトの字は 4 バイトまでなので、ほとんどの場合は 1.5 倍で足りる
        utf8.reserveCapacity(count + count / 2 + 16)
        var unmappedCount = 0

        func append(_ scalar: UInt32) {
            switch scalar {
            case 0..<0x80:
                utf8.append(UInt8(scalar))
            case 0x80..<0x800:
                utf8.append(UInt8(0xC0 | (scalar >> 6)))
                utf8.append(UInt8(0x80 | (scalar & 0x3F)))
            case 0x800..<0x10000:
                utf8.append(UInt8(0xE0 | (scalar >> 12)))
                utf8.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
                utf8.append(UInt8(0x80 | (scalar & 0x3F)))
            default:
                utf8.append(UInt8(0xF0 | (scalar >> 18)))
                utf8.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
                utf8.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
                utf8.append(UInt8(0x80 | (scalar & 0x3F)))
            }
        }

        try withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            let bytes = buffer.bindMemory(to: UInt8.self)
            let length = bytes.count
            var i = 0
            while i < length {
                let byte = bytes[i]
                if byte < 0x80 {
                    utf8.append(byte)
                    i += 1
                    continue
                }
                let index: Int
                switch byte {
                case 0x8E:
                    // 半角カナ (JIS X 0201 の片仮名)
                    guard i + 1 < length, (0xA1...0xDF).contains(bytes[i + 1]) else {
                        throw EucJis2004Error.convert
                    }
                    append(0xFF61 + UInt32(bytes[i + 1] - 0xA1))
                    i += 2
                    continue
                case 0x8F:
                    // 第 2 面
                    guard i + 2 < length, EucJis2004Mapping.isCellByte(bytes[i + 1]), EucJis2004Mapping.isCellByte(bytes[i + 2]) else {
                        throw EucJis2004Error.convert
                    }
                    index = EucJis2004Mapping.planeSize + EucJis2004Mapping.index(bytes[i + 1], bytes[i + 2])
                    i += 3
                case 0xA1...0xFE:
                    // 第 1 面
                    guard i + 1 < length, EucJis2004Mapping.isCellByte(bytes[i + 1]) else {
                        throw EucJis2004Error.convert
                    }
                    index = EucJis2004Mapping.index(byte, bytes[i + 1])
                    i += 2
                default:
                    throw EucJis2004Error.convert
                }
                let value = table.values[index]
                if value == 0 {
                    unmappedCount += 1
                    append(0xFFFD)
                } else if value & EucJis2004Mapping.pairFlag != 0 {
                    let pair = Int(value & ~EucJis2004Mapping.pairFlag) * 2
                    append(table.pairs[pair])
                    append(table.pairs[pair + 1])
                } else {
                    append(value)
                }
            }
        }
        if unmappedCount > 0 {
            logger.warning("EUC-JIS-2004 にない字が \(unmappedCount) 文字あったため U+FFFD にしました")
        }
        return String(decoding: utf8, as: UTF8.self)
    }
}

/// ``EucJis2004Table`` を読み込んだ表
struct EucJis2004Mapping: Sendable {
    /// 1 面の区点の数
    static let planeSize = 94 * 94
    /// ``values`` の値でこのビットが立っていれば、残りのビットは ``pairs`` の何組目か
    static let pairFlag: UInt32 = 0x8000_0000

    /// 第 1 面、第 2 面の順に区点ごとの Unicode の値。0 は字なし
    let values: [UInt32]
    /// 2 つの値で表す字の値を 2 つずつ並べたもの
    let pairs: [UInt32]

    static let shared = EucJis2004Mapping(source: EucJis2004Table.source)

    /// 区と点を表すバイト (0xA1〜0xFE) か
    static func isCellByte(_ byte: UInt8) -> Bool {
        (0xA1...0xFE).contains(byte)
    }

    /// 1 面の中での区点の添字
    static func index(_ row: UInt8, _ cell: UInt8) -> Int {
        Int(row - 0xA1) * 94 + Int(cell - 0xA1)
    }

    /// ``EucJis2004Table/source`` の形の表を読む
    init(source: String) {
        var values: [UInt32] = []
        values.reserveCapacity(Self.planeSize * 2)
        var pairs: [UInt32] = []
        var current: UInt32 = 0
        var first: UInt32? = nil
        var hasDigits = false

        func finishCell() {
            guard hasDigits else { return }
            if let first {
                values.append(Self.pairFlag | UInt32(pairs.count / 2))
                pairs.append(first)
                pairs.append(current)
            } else {
                values.append(current)
            }
            current = 0
            first = nil
            hasDigits = false
        }

        for byte in source.utf8 {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                current = current << 4 | UInt32(byte - UInt8(ascii: "0"))
                hasDigits = true
            case UInt8(ascii: "A")...UInt8(ascii: "F"):
                current = current << 4 | UInt32(byte - UInt8(ascii: "A") + 10)
                hasDigits = true
            case UInt8(ascii: "+"):
                first = current
                current = 0
            default:
                // 空白と改行
                finishCell()
            }
        }
        finishCell()
        precondition(values.count == Self.planeSize * 2, "EUC-JIS-2004 の表の大きさが違います: \(values.count)")
        self.values = values
        self.pairs = pairs
    }
}
