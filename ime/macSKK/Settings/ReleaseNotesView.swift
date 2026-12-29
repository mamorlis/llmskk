// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// リリースの本文を、見出しや箇条書きの形にして表示する
struct ReleaseNotesView: View {
    let notes: ReleaseNotes

    init(markdown: String) {
        notes = ReleaseNotes(markdown: markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(notes.blocks.enumerated()), id: \.offset) { offset, block in
                view(for: block)
                    // 見出しの前を少し空ける
                    .padding(.top, isHeading(block) && offset > 0 ? 8 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: ReleaseNotes.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(ReleaseNotes.inline(text))
                .font(level <= 2 ? .title3.bold() : .headline)
                .accessibilityAddTraits(.isHeader)
        case .item(let level, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                Text(ReleaseNotes.inline(text))
            }
            .padding(.leading, CGFloat(level) * 16)
        case .code(let text):
            Text(text)
                .font(.body.monospaced())
        case .paragraph(let text):
            Text(ReleaseNotes.inline(text))
        }
    }

    private func isHeading(_ block: ReleaseNotes.Block) -> Bool {
        if case .heading = block { true } else { false }
    }
}

#Preview {
    ReleaseNotesView(markdown: """
        ## 新しい機能

        - **候補をクリックで確定**: `変換候補` をクリックして確定できます。(#32)
          - 変換候補: 1 回目のクリックで選択、2 回目のクリックで確定します。
        - [README](https://github.com/mamorlis/llmskk) も見てください。

        ## 直したこと

        1. バグを修正しました。
        """)
    .padding()
}
