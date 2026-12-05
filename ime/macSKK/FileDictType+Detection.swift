// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import zlib

/**
 * 辞書フォルダに置かれたファイルの形式と文字コードを推測する。
 *
 * 手でダウンロードした辞書を置いたときに、文字コードを選び直さなくても読めるようにする。
 * SKK の辞書は EUC-JP のものが多いが、UTF-8 のもの (SKK-JISYO.emoji など) もある。
 */
extension FileDictType {
    /// 文字コードを決めるときに見る先頭のバイト数 (gzip は展開したあとの大きさ)
    static let detectionPrefixLength = 64 * 1024

    /**
     * ファイルの名前と先頭の中身から形式と文字コードを決める。
     *
     * 名前が .json か .json.gz で終わるものは JSON 形式、ほかは従来の形式で、文字コードは ``detectEncoding(of:filename:)`` で決める。
     * ファイルを読めないときは名前だけで決める。
     */
    static func detect(fileURL: URL) -> FileDictType {
        let filename = fileURL.lastPathComponent
        if isJSONFilename(filename) {
            return .json
        }
        let prefix = (try? readPrefix(of: fileURL)) ?? Data()
        return .traditional(detectEncoding(of: prefix, filename: filename))
    }

    static func isJSONFilename(_ filename: String) -> Bool {
        let lowercased = filename.lowercased()
        return lowercased.hasSuffix(".json") || lowercased.hasSuffix(".json.gz")
    }

    /**
     * 従来の形式の辞書の先頭のバイト列 (gzip は展開したもの) から、文字コードが UTF-8 か EUC-JP かを決める。
     *
     * 1. UTF-8 の BOM で始まれば UTF-8
     * 2. ASCII 以外のバイトがあれば、UTF-8 として正しく読めるなら UTF-8、読めなければ EUC-JP。
     *    EUC-JP の日本語が UTF-8 として正しく読めることはまずない。
     *    nkf などで文字コードを変えても先頭の coding 指定は元のまま残るので、指定より中身を優先する
     * 3. ASCII だけなら、先頭の行の Emacs の coding 指定 (`;; -*- coding: utf-8 -*-` など) に従う
     * 4. 指定もなければ、名前に utf8 か utf-8 を含むものは UTF-8 (macSKK と同じ推測)、ほかは EUC-JP
     *
     * EUC-JIS-2004 の辞書も EUC-JP とする (macSKK は EUC-JP の辞書を EUC-JIS-2004 として読む)。
     */
    static func detectEncoding(of prefix: Data, filename: String) -> String.Encoding {
        if prefix.starts(with: [0xEF, 0xBB, 0xBF]) {
            return .utf8
        }
        // 途中で切れた文字を見ないように、最後の改行までにする。改行のバイトは UTF-8 でも EUC-JP でも文字の途中に現れない
        let lines = prefix.lastIndex(of: 0x0A).map { Data(prefix[prefix.startIndex...$0]) } ?? prefix
        if lines.contains(where: { $0 >= 0x80 }) {
            return String(data: lines, encoding: .utf8) != nil ? .utf8 : .japaneseEUC
        }
        if let encoding = codingCookie(in: lines) {
            return encoding
        }
        let lowercased = filename.lowercased()
        return lowercased.contains("utf8") || lowercased.contains("utf-8") ? .utf8 : .japaneseEUC
    }

    /// 先頭の行の Emacs の coding 指定が UTF-8 か EUC-JP ならその文字コードを返す
    static func codingCookie(in data: Data) -> String.Encoding? {
        let firstLine = data.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: false).first ?? Data()
        guard let line = String(data: Data(firstLine), encoding: .ascii)?.lowercased(),
              let range = line.range(of: #"coding:\s*[a-z0-9_-]+"#, options: .regularExpression) else {
            return nil
        }
        let name = line[range].dropFirst("coding:".count).trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("utf-8") || name.hasPrefix("utf8") {
            return .utf8
        } else if name.contains("euc") || name.hasPrefix("japanese-iso-8bit") {
            // euc-jp, euc-japan, euc-jis-2004, euc-jisx0213 など。japanese-iso-8bit は Emacs での EUC-JP の別名
            return .japaneseEUC
        }
        return nil
    }

    /// ファイルの先頭を最大 length バイト読む。gzip なら展開したものの先頭を返す
    static func readPrefix(of url: URL, length: Int = detectionPrefixLength) throws -> Data {
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer { try? fileHandle.close() }
        let head = try fileHandle.read(upToCount: length) ?? Data()
        return head.isGzipped ? head.gunzippedPrefix(maxLength: length) : head
    }
}

extension Data {
    /**
     * gzip のデータの先頭から、展開できたところまでを最大 maxLength バイト返す。
     *
     * ファイルの途中までしか渡さなくても、渡した分だけ展開する。展開できなければ空を返す。
     */
    func gunzippedPrefix(maxLength: Int) -> Data {
        guard isGzipped, maxLength > 0 else { return Data() }
        var stream = z_stream()
        // MAX_WBITS + 16 = 31: gzipフォーマットを強制
        guard inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return Data()
        }
        defer { inflateEnd(&stream) }
        var output = Data(count: maxLength)
        let produced = withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int in
            output.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Int in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(maxLength)
                let status = inflate(&stream, Z_SYNC_FLUSH)
                guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else { return 0 }
                return maxLength - Int(stream.avail_out)
            }
        }
        output.count = produced
        return output
    }
}
