// swift-tools-version:5.9
// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

// llama.cpp 公式リリースの xcframework (MIT License) を llmskk から使うためのパッケージ。
// 更新するときは url のタグと checksum (zip の SHA-256。`swift package compute-checksum` で計算できる) を書き換える。
// API が変わることがあるので、更新したら CandidateScorerService/ZenzScorer.swift がビルドできるか、非推奨の警告が出ていないかを確かめること。

import PackageDescription

let package = Package(
    name: "LlamaFramework",
    platforms: [.macOS("13.3")],
    products: [
        .library(name: "LlamaFramework", targets: ["llama"]),
    ],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b12600/llama-b12600-xcframework.zip",
            checksum: "a4b6dd9aeb426491f5569be9e27989b9f653be7bbbb6f026f028551088b58877"
        ),
    ]
)
