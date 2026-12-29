// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

@testable import llmskk

final class ReleaseNotesTests: XCTestCase {
    func testReleaseNotes() {
        let markdown = """
            ## インストール

            `llmskk-0.2.0.pkg` を開いてください。

            ## 新しい機能

            - **クリックで確定**: 確定できます。(#32)
              - 変換候補: 2 回
                - 注釈
              - 補完候補: 1 回
            - **戻す**: 戻ります。(#33)

            ### 直したこと ###
            1. ひとつめ
            2. ふたつめ

            **すべての変更**: https://github.com/mamorlis/llmskk/compare/0.1.3...0.2.0
            """
        let expected: [ReleaseNotes.Block] = [
            .heading(level: 2, text: "インストール"),
            .paragraph("`llmskk-0.2.0.pkg` を開いてください。"),
            .heading(level: 2, text: "新しい機能"),
            .item(level: 0, marker: "•", text: "**クリックで確定**: 確定できます。(#32)"),
            .item(level: 1, marker: "•", text: "変換候補: 2 回"),
            .item(level: 2, marker: "•", text: "注釈"),
            .item(level: 1, marker: "•", text: "補完候補: 1 回"),
            .item(level: 0, marker: "•", text: "**戻す**: 戻ります。(#33)"),
            .heading(level: 3, text: "直したこと"),
            .item(level: 0, marker: "1.", text: "ひとつめ"),
            .item(level: 0, marker: "2.", text: "ふたつめ"),
            .paragraph("**すべての変更**: https://github.com/mamorlis/llmskk/compare/0.1.3...0.2.0"),
        ]
        XCTAssertEqual(ReleaseNotes(markdown: markdown).blocks, expected)
        XCTAssertEqual(ReleaseNotes(markdown: markdown.replacingOccurrences(of: "\n", with: "\r\n")).blocks, expected, "改行が CRLF でも同じ")
    }

    func testGeneratedNotes() {
        // GitHub が自動で作る本文にはコメントが付く
        let markdown = "<!-- Release notes generated using\nconfiguration -->\n\n## What's Changed\n* バグを修正 by @mamorlis in #1\n"
        XCTAssertEqual(ReleaseNotes(markdown: markdown).blocks, [
            .heading(level: 2, text: "What's Changed"),
            .item(level: 0, marker: "•", text: "バグを修正 by @mamorlis in #1"),
        ])
    }

    func testContinuationLines() {
        XCTAssertEqual(ReleaseNotes(markdown: "- 項目\n  続き\n\n一行目\n二行目\n\n別の段落").blocks, [
            .item(level: 0, marker: "•", text: "項目\n続き"),
            .paragraph("一行目\n二行目"),
            .paragraph("別の段落"),
        ])
    }

    func testCodeBlock() {
        XCTAssertEqual(ReleaseNotes(markdown: "```sh\n# コメント\n  - a\n\n```\n後ろ").blocks, [
            .code("# コメント\n  - a\n"),
            .paragraph("後ろ"),
        ])
        XCTAssertEqual(ReleaseNotes(markdown: "```\n閉じていない").blocks, [.code("閉じていない")])
    }

    func testTextThatLooksLikeMarkers() {
        XCTAssertEqual(ReleaseNotes(markdown: "#32 を直しました\n\n**太字**で始まる\n\n0.2.0 の変更").blocks, [
            .paragraph("#32 を直しました"),
            .paragraph("**太字**で始まる"),
            .paragraph("0.2.0 の変更"),
        ])
        XCTAssertEqual(ReleaseNotes(markdown: "").blocks, [])
    }

    func testInline() throws {
        let text = ReleaseNotes.inline("**太字**と [README](https://example.com/)")
        XCTAssertEqual(String(text.characters), "太字と README")
        XCTAssertEqual(text.runs.compactMap(\.link), [URL(string: "https://example.com/")])
        XCTAssertEqual(text.runs.first?.inlinePresentationIntent, .stronglyEmphasized)
    }
}
