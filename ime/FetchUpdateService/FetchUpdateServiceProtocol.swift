// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum FetchUpdateServiceError: Error {
    case invalidProxy // remoteObjectProxyが想定したプロトコルを満たしていない
    case invalidResponse
    case network
}

@objc protocol FetchUpdateServiceProtocol {
    /// GitHubのAPIから最新のリリースの情報 (JSON) を取得して返す。development が true なら開発版のリリースの情報を返す
    func fetch(development: Bool) async throws -> Data

    /**
     * 設定画面のボタンで自動で入れるファイル (SKK 辞書や zenz のモデル) をダウンロードする。
     *
     * IME 本体はネットワークに接続しないので、このサービスがダウンロードして IME 本体が開いたファイルに書き込む。
     * 中身が正しいか (サイズと SHA-256) は IME 本体が確かめる。
     *
     * - Parameters:
     *   - url: 取得元。https だけ受け付ける
     *   - fileHandle: 書き込み先。IME 本体が自分のコンテナに作ったファイル
     *   - maxBytes: これを超えたら止める (想定より大きなファイルでディスクを埋めないため)
     *   - reply: 成功したら nil、失敗したらその理由
     */
    func download(from url: URL, to fileHandle: FileHandle, maxBytes: Int, reply: @escaping @Sendable (String?) -> Void)
}
