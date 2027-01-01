// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// ``CandidateScorerServiceProtocol/loadModel(path:maxCandidates:reply:)`` が失敗の理由として返す文字列の決まり
enum CandidateScorerLoadFailure {
    /// サービスがモデルのファイルを開けなかったときの理由の先頭。後ろに OS のエラーの説明が付く。
    ///
    /// IME 本体からは読めているのにサービスから読めないのは、たいてい署名のせい (Team なしで署名した開発版など)。
    /// macOS は別のアプリのコンテナを読ませるかを署名で決めるので、そのときは壊れたファイルとは別の案内を出す。
    static let unreadablePrefix = "unreadable: "

    static func isUnreadable(_ reason: String) -> Bool {
        reason.hasPrefix(unreadablePrefix)
    }
}

/**
 * 変換候補を採点する XPC サービスのインターフェース。
 *
 * 言語モデル (llama.cpp) を IME 本体とは別のプロセスで動かし、モデルの読み込みや推論で落ちても
 * IME 本体は辞書順のまま変換を続けられるようにする。
 */
@objc protocol CandidateScorerServiceProtocol {
    /**
     * モデルを読み込む。読み込み済みのモデルは置き換える。
     *
     * サービスは IME 本体とは別のサンドボックスで動くが、IME 本体のコンテナにある Models フォルダだけは
     * 読めるようにしてある (CandidateScorerService.entitlements)。
     *
     * - Parameters:
     *   - modelPath: gguf ファイルのパス
     *   - maxCandidates: 一度に採点する候補の最大数
     *   - reply: 成功したら nil、失敗したらその理由。ファイルを開けなかったときは
     *     ``CandidateScorerLoadFailure/unreadablePrefix`` で始まる
     */
    func loadModel(path modelPath: String, maxCandidates: Int, reply: @escaping @Sendable (String?) -> Void)

    /**
     * 変換候補を採点する。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - kana: 読み (カタカナ)。送りありのときは送り仮名を含む。
     *   - candidates: 採点する変換候補の表記
     *   - timeout: 採点に使える秒数。超えたら打ち切る
     *   - reply: candidates と同じ長さの対数尤度。モデルがない、打ち切った、他の採点中などのときは nil
     */
    func score(context: String, kana: String, candidates: [String], timeout: TimeInterval,
               reply: @escaping @Sendable ([NSNumber]?) -> Void)

    /**
     * 動的補完の候補を採点する。候補ごとに読みが違うので、読みと表記の組の対数尤度を返す。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - kanas: 候補の読み (カタカナ)
     *   - words: 候補の表記。kanas と同じ長さ
     *   - timeout: 採点に使える秒数。超えたら打ち切る
     *   - reply: kanas と同じ長さの対数尤度。採点できなかったときは nil
     */
    func scoreCompletions(context: String, kanas: [String], words: [String], timeout: TimeInterval,
                          reply: @escaping @Sendable ([NSNumber]?) -> Void)

    /**
     * 読み全体を漢字かな交じりに変換する (ライブ変換)。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - kana: 読み (カタカナ)
     *   - prefix: 変換結果の先頭を決めておくときの表記 (ライブ変換で残す学習した語)。続きだけを生成する。決めないときは空
     *   - timeout: 変換に使える秒数。超えたら打ち切る
     *   - reply: 変換結果 (prefix を含む)。変換できなかったときは nil
     */
    func convert(context: String, kana: String, prefix: String, timeout: TimeInterval, reply: @escaping @Sendable (String?) -> Void)

    /**
     * 左文脈の続き (まだ打っていない語) を予測する。
     *
     * - Parameters:
     *   - context: 左文脈 (直前に確定した文字列)
     *   - count: 予測する候補の数の上限
     *   - timeout: 予測に使える秒数。超えたら打ち切る
     *   - reply: 続きの候補 (もっともらしい順)。予測できなかったときは nil
     */
    func predict(context: String, count: Int, timeout: TimeInterval, reply: @escaping @Sendable ([String]?) -> Void)

    /**
     * 辞書にない語の案 (単語登録の案) を作る。IME 本体はこの中から 1 つだけ選んで単語登録の欄に出す。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - kana: 読み (カタカナ)。送りありのときは送り仮名を含む。
     *   - okuri: 送り仮名 (ひらがな)。送りなしは nil。送りありは送り仮名で終わる案だけを返す
     *   - excluded: 案にしない表記 (見せた辞書の候補。送りありは送り仮名を付けたもの)
     *   - count: 案の数の上限
     *   - timeout: 生成に使える秒数。超えたら打ち切る
     *   - reply: 案 (もっともらしい順)。作れなかったときは nil
     */
    func suggest(context: String, kana: String, okuri: String?, excluded: [String], count: Int, timeout: TimeInterval,
                 reply: @escaping @Sendable ([String]?) -> Void)

    /**
     * 読み全体を漢字かな交じりに変換した候補をいくつか返す (あとから変換で、もう一度 C-j を押したときの候補)。
     *
     * - Parameters:
     *   - context: 左文脈。空文字列のこともある。
     *   - kana: 読み (カタカナ)
     *   - count: 候補の数の上限
     *   - timeout: 生成に使える秒数。超えたら打ち切る
     *   - reply: 変換結果 (もっともらしい順)。作れなかったときは nil
     */
    func convertCandidates(context: String, kana: String, count: Int, timeout: TimeInterval,
                           reply: @escaping @Sendable ([String]?) -> Void)
}
