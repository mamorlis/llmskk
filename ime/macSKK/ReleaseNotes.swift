// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/**
 * GitHub のリリースの本文 (Markdown) を、設定画面に出すために段落ごとに分けたもの。
 *
 * SwiftUI の Text は太字やリンクなど行の中の書式しか表示できないので、見出し・箇条書き・コードブロックはここで分ける。
 * リリースノートで使う書き方だけに対応し、表や引用などほかの書き方は書かれたとおりの文字で出す。
 */
struct ReleaseNotes: Equatable, Sendable {
    enum Block: Equatable, Sendable {
        case heading(level: Int, text: String)
        /// 箇条書きの 1 項目。level はいちばん外側が 0。marker は「•」か「1.」のような番号
        case item(level: Int, marker: String, text: String)
        case code(String)
        case paragraph(String)
    }

    let blocks: [Block]

    init(markdown: String) {
        var blocks: [Block] = []
        /// 入れ子になっている箇条書きの、それぞれの字下げの幅
        var indents: [Int] = []
        /// 前の行に続けて書かれた行か (空行や見出しを挟むと false)
        var continues = false
        var code: [String]?

        let source = markdown.replacing(/(?s)<!--.*?-->/, with: "")
        // GitHub の API が返す本文の改行は CRLF のことがある。Swift では CRLF で 1 文字なので isNewline で分ける
        for line in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    code = []
                }
                continues = false
                continue
            }
            if code != nil {
                code?.append(String(line))
                continue
            }
            if trimmed.isEmpty {
                continues = false
                continue
            }
            if let match = trimmed.wholeMatch(of: /(#{1,6})\s+(.+?)(?:\s+#+)?/) {
                blocks.append(.heading(level: match.1.count, text: String(match.2)))
                indents = []
                continues = false
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if let match = trimmed.wholeMatch(of: /([-*+]|[0-9]+[.)])\s+(.+)/) {
                while let last = indents.last, last > indent {
                    indents.removeLast()
                }
                if indents.last != indent {
                    indents.append(indent)
                }
                let marker = match.1.first?.isNumber == true ? String(match.1) : "•"
                blocks.append(.item(level: indents.count - 1, marker: marker, text: String(match.2)))
                continues = true
                continue
            }
            // 続きの行は前の項目や段落に足す。GitHub のリリースと同じく、改行はそのまま残す
            if continues, let last = blocks.last {
                switch last {
                case .item(let level, let marker, let text):
                    blocks[blocks.count - 1] = .item(level: level, marker: marker, text: text + "\n" + trimmed)
                    continue
                case .paragraph(let text):
                    blocks[blocks.count - 1] = .paragraph(text + "\n" + trimmed)
                    continue
                case .heading, .code:
                    break
                }
            }
            if indent == 0 {
                indents = []
            }
            blocks.append(.paragraph(trimmed))
            continues = true
        }
        // 閉じていないコードブロックも落とさない
        if let code, !code.isEmpty {
            blocks.append(.code(code.joined(separator: "\n")))
        }
        self.blocks = blocks
    }

    /// 太字・コード・リンクなど、行の中の書式を付ける
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
