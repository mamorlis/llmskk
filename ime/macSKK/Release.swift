// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct Release: Sendable, Decodable {
    let version: ReleaseVersion
    let updated: Date
    let url: URL
    /// リリースの本文 (Markdown)
    let content: String
    /// リリースに添付されたファイル
    let assets: [Asset]

    struct Asset: Sendable, Decodable {
        let name: String
        let url: URL
        /// バイト数
        let size: Int
        /// GitHub が計算したハッシュ。"sha256:16進数" の形
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name
            case url = "browser_download_url"
            case size
            case digest
        }
    }

    enum CodingKeys: String, CodingKey {
        case version = "name"
        case updated = "published_at"
        case url = "html_url"
        case content = "body"
        case assets
    }
}

extension Release {
    /// 開発版を置くプレリリースのタグ。1 つのリリースを新しい開発版で書き換えていく (.github/workflows/dev.yml)
    private static let developmentTag = "dev"
    /// インストーラの大きさの上限。想定より大きなファイルはダウンロードしない
    private static let maxPackageSize = 200 << 20

    /**
     * アプリの中から更新するときにダウンロードするインストーラ (pkg)。
     *
     * release と dev のワークフローが添付する名前と場所のもので、GitHub がハッシュを付けているものだけを使う。なければ nil。
     * ハッシュは壊れたファイルを見つけるためのもので、配布元の確認は UpdateInstallerService が pkg の署名と公証で行う。
     */
    var package: DownloadableResource? {
        let filename = "llmskk-\(version).pkg"
        let tag = version.isDevelopment ? Self.developmentTag : version.description
        guard let asset = assets.first(where: { $0.name == filename }),
              asset.url.absoluteString == "https://github.com/mamorlis/llmskk/releases/download/\(tag)/\(filename)",
              (1...Self.maxPackageSize).contains(asset.size),
              let match = asset.digest?.wholeMatch(of: /sha256:([0-9a-f]{64})/) else {
            return nil
        }
        return DownloadableResource(filename: filename, url: asset.url, size: asset.size, sha256: String(match.1), browserURL: url)
    }
}
