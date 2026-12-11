// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/**
 * 設定画面のボタンで自動で入れられるファイル (SKK 辞書と zenz のモデル)。
 *
 * 版を固定した URL (コミットを指定したもの) から取得し、ここに書いたサイズと SHA-256 が一致したときだけ入れる。
 * 配布元のファイルが差し替えられたものや、途中で書き換えられたものは入れない。
 * 配布元で新しい版が出ても固定した URL の中身は変わらないので、ハッシュは合ったままになる。
 * 新しい版に上げるときは、URL のコミットとサイズ、SHA-256 をまとめて書き換える (DEVELOPMENT.md)。
 *
 * MD5 ではなく SHA-256 を使うのは、MD5 は同じハッシュになる 2 つのファイルを意図して作れることが知られていて、
 * 改ざんの検知には勧められないため。
 */
struct DownloadableResource: Sendable, Equatable {
    /// 入れるときのファイル名
    let filename: String
    /// 取得元。中身が変わらないように、コミットを指定した URL にする
    let url: URL
    /// ファイルのバイト数
    let size: Int
    /// ファイルの SHA-256 (16 進の小文字)
    let sha256: String
    /// 手動で入れるときにブラウザで開く URL。配布元の最新の版で、llmskk は中身を確かめない
    let browserURL: URL

    /// SKK-JISYO.L (GPL-2.0-or-later)
    static let skkJisyoL = skkDevDict(filename: "SKK-JISYO.L",
                                      size: 4_489_815,
                                      sha256: "c791f578d1b4040fce282db29bc22b2cc7ea46f83e269fab2e0fa779e2967e40")

    /// 辞書を取得する skk-dev/dict のコミット。master の 2026-04-12 のもの
    static let skkDevDictCommit = "0a164e6b990c5eb5b59eb7d8789f08865dc2f644"

    /**
     * skk-dev/dict の辞書。自動では skkDevDictCommit のファイルを、手動では配布ページ (gh-pages) の .gz を取得する
     *
     * - Parameters:
     *   - directory: リポジトリの中のフォルダ (郵便番号辞書は zipcode/ にある)。nil ならいちばん上
     *   - archive: 配布ページでのファイル名。nil なら filename に .gz を付けたもの (edict と郵便番号辞書は .tar.gz にまとめてある)
     */
    static func skkDevDict(filename: String, size: Int, sha256: String, directory: String? = nil, archive: String? = nil) -> DownloadableResource {
        let path = directory.map { "\($0)/\(filename)" } ?? filename
        return DownloadableResource(
            filename: filename,
            url: URL(string: "https://raw.githubusercontent.com/skk-dev/dict/\(skkDevDictCommit)/\(path)")!,
            size: size,
            sha256: sha256,
            browserURL: URL(string: "https://skk-dev.github.io/dict/\(archive ?? "\(filename).gz")")!)
    }

    /// zenz v3.2 small (CC BY-SA 4.0) の gguf。Hugging Face の 2026-11-07 のコミットのもの
    static let zenzModel = DownloadableResource(
        filename: "ggml-model-Q5_K_M.gguf",
        url: URL(string: "https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/ef3e66e3665fe6a19598e6578e9b88a994b647fd/ggml-model-Q5_K_M.gguf")!,
        size: 73_871_936,
        sha256: "29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673",
        browserURL: URL(string: "https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf/resolve/main/ggml-model-Q5_K_M.gguf")!)
}

/**
 * 設定画面の「辞書を追加」の一覧から入れられる SKK 辞書。
 *
 * 配布ページ (https://skk-dev.github.io/dict/) にある skk-dev/dict の辞書のうち、編纂用辞書 (wrong・wrong.annotated・pubdic+) を除いたもの。
 * 並びと分類は配布ページに合わせ、基本辞書だけはおすすめの SKK-JISYO.L を先頭に、大きい順にした。
 * どれも EUC-JP (EUC-JIS-2004 を含む) なので .japaneseEUC で読み込むように設定して有効にする。
 * 一覧に足すときは、ファイルの先頭の coding 指定で文字コードを、先頭の説明でライセンスを確かめる。
 */
struct DownloadableDictionary: Sendable, Identifiable {
    /// 配布ページの分類
    enum Category: CaseIterable, Sendable {
        /// 基本辞書
        case basic
        /// 専門辞書のうち固有名詞系
        case properNoun
        /// 専門辞書のうち専門分野系
        case field
        /// 専門辞書のうち特殊変換系
        case specialConversion
        /// 特殊辞書
        case special

        /// 見出しのローカライズのキー
        var titleKey: String {
            switch self {
            case .basic: "DictCategoryBasic"
            case .properNoun: "DictCategoryProperNoun"
            case .field: "DictCategoryField"
            case .specialConversion: "DictCategorySpecialConversion"
            case .special: "DictCategorySpecial"
            }
        }
    }

    /// 辞書のライセンス (辞書の先頭の説明による)
    enum License: Sendable {
        case gpl2OrLater
        case publicDomain
        case ccBySA30

        /// 一覧に出すときのローカライズのキー
        var nameKey: String {
            switch self {
            case .gpl2OrLater: "DictLicenseGPL2OrLater"
            case .publicDomain: "DictLicensePublicDomain"
            case .ccBySA30: "DictLicenseCCBYSA30"
            }
        }
    }

    let resource: DownloadableResource
    let category: Category
    let license: License
    /// 一覧に出す説明のローカライズのキー
    let summaryKey: String

    /// 辞書の文字コード。EUC-JIS-2004 の辞書も .japaneseEUC (EUC-JIS-2004 として読む)
    var encoding: String.Encoding { .japaneseEUC }
    var id: String { resource.filename }
    var filename: String { resource.filename }
    var type: FileDictType { .traditional(encoding) }

    /// 基本の辞書でいちばん大きなもの
    static let skkJisyoL = DownloadableDictionary(resource: .skkJisyoL, category: .basic, license: .gpl2OrLater, summaryKey: "DictSummarySKKJisyoL")

    /// 一覧に出す辞書。並びは配布ページと同じ (基本辞書だけは SKK-JISYO.L から大きい順)
    static let all: [DownloadableDictionary] = [
        skkJisyoL,
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.ML",
                                  size: 952_884,
                                  sha256: "c171229dd49c1c48a3be4e245d767b1c6580c16d8406a3652483429e9beaad98"),
            category: .basic, license: .gpl2OrLater, summaryKey: "DictSummaryML"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.M",
                                  size: 144_468,
                                  sha256: "b7758c1d8f89ee3dd98a059542ac5c4db076a818c64cc0bec13ad92a71ba925f"),
            category: .basic, license: .gpl2OrLater, summaryKey: "DictSummaryM"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.S",
                                  size: 55_683,
                                  sha256: "9899d5a204bfd5e84d4bf3d52d52bcea724dadea7f5b416f2712a65411cb9285"),
            category: .basic, license: .gpl2OrLater, summaryKey: "DictSummaryS"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.L.unannotated",
                                  size: 4_076_447,
                                  sha256: "2212c2e95a65ddfa3c167875b8a611bfcbbb8af6de940649165c4cc5fdebddb1"),
            category: .basic, license: .gpl2OrLater, summaryKey: "DictSummaryLUnannotated"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.jinmei",
                                  size: 627_829,
                                  sha256: "4da9ae6277170f9a3a493cfa1b529442a97585b648dddb0e6c4e4090f32c8224"),
            category: .properNoun, license: .gpl2OrLater, summaryKey: "DictSummaryJinmei"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.fullname",
                                  size: 1_387_968,
                                  sha256: "b034502fe69b91aee8e68d93d82558136856ec6a4d8f2e92d153a6284363a8b3"),
            category: .properNoun, license: .gpl2OrLater, summaryKey: "DictSummaryFullname"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.geo",
                                  size: 2_857_056,
                                  sha256: "02499290a221703678e0bd07803980b6bcf8481149dc1f982f7ab512b327d078"),
            category: .properNoun, license: .gpl2OrLater, summaryKey: "DictSummaryGeo"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.propernoun",
                                  size: 497_518,
                                  sha256: "1522693c2c7a009e159aed06c4d1d5ed07c7616903a53a947f505e96cc9db428"),
            category: .properNoun, license: .gpl2OrLater, summaryKey: "DictSummaryPropernoun"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.station",
                                  size: 536_697,
                                  sha256: "000708bf1b678c4b5365ebfa0415bfe72d29c0d7cdcca908880d2207fe4c34be"),
            category: .properNoun, license: .gpl2OrLater, summaryKey: "DictSummaryStation"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.law",
                                  size: 397_203,
                                  sha256: "11c674dfc8b106d12ba216e07fb8762e7d89df15a81fa79cc8e48984a6af03be"),
            category: .field, license: .gpl2OrLater, summaryKey: "DictSummaryLaw"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.okinawa",
                                  size: 248_001,
                                  sha256: "88faa23b60bb2ad56aff6a68b5827f783f27af78f8851ab90b33aca5fc239dfd"),
            category: .field, license: .publicDomain, summaryKey: "DictSummaryOkinawa"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.china_taiwan",
                                  size: 7_962,
                                  sha256: "b1e1df81f0b3292e798dd7442c993c63b243c0dc8b20ce9e300e548c14993c17"),
            category: .field, license: .gpl2OrLater, summaryKey: "DictSummaryChinaTaiwan"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.assoc",
                                  size: 327_770,
                                  sha256: "251b607fcd345f438e112b2ec4f77835f4fbe728864af4dcaf8df3a5ba552b5d"),
            category: .specialConversion, license: .gpl2OrLater, summaryKey: "DictSummaryAssoc"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.edict",
                                  size: 694_872,
                                  sha256: "918635d016c958819a220d29d10440233d6ca3e3c6d225a30dc6cabd01b63cef",
                                  archive: "SKK-JISYO.edict.tar.gz"),
            category: .specialConversion, license: .ccBySA30, summaryKey: "DictSummaryEdict"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.zipcode",
                                  size: 4_130_604,
                                  sha256: "0bffb758f22e4f0fbaa1f9cdcc0b623991ffae343ade26c0eafe93af958b99c4",
                                  directory: "zipcode",
                                  archive: "zipcode.tar.gz"),
            category: .specialConversion, license: .publicDomain, summaryKey: "DictSummaryZipcode"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.office.zipcode",
                                  size: 1_649_514,
                                  sha256: "1d971b00163564565a659ac2335a9da410e8353f5ce3d81f3421d586046a24c1",
                                  directory: "zipcode",
                                  archive: "zipcode.tar.gz"),
            category: .specialConversion, license: .publicDomain, summaryKey: "DictSummaryOfficeZipcode"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.JIS2",
                                  size: 13_972,
                                  sha256: "3efd0c7b6fdbd2b8e1102863fff7537995e3982339164f28d7b98f1ffff9fa44"),
            category: .special, license: .gpl2OrLater, summaryKey: "DictSummaryJIS2"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.JIS3_4",
                                  size: 226_238,
                                  sha256: "356f6be023a19b8d9e0dc190ea69ba2ff49bbd149521d05db0b125debaa6a183"),
            category: .special, license: .gpl2OrLater, summaryKey: "DictSummaryJIS3_4"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.JIS2004",
                                  size: 2_933,
                                  sha256: "5c90675fbacfd4046a44ae807cb47b1acaafff61be65c5c3372dadee2790fc13"),
            category: .special, license: .gpl2OrLater, summaryKey: "DictSummaryJIS2004"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.itaiji",
                                  size: 16_925,
                                  sha256: "14999937504eac810742bcc6cc1f8f2adfb9fcbe90118f497d680848fd5b0f89"),
            category: .special, license: .publicDomain, summaryKey: "DictSummaryItaiji"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.itaiji.JIS3_4",
                                  size: 20_333,
                                  sha256: "a1a8fa2b4414fdfaa2c8b605a5d9f836b01512cba0b2ffcc09e99bd788340597"),
            category: .special, license: .gpl2OrLater, summaryKey: "DictSummaryItaijiJIS3_4"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.mazegaki",
                                  size: 63_718,
                                  sha256: "dbbb22dcc74cacad16af4301e977127524429c5cb2b17264c9c679f7bec92394"),
            category: .special, license: .gpl2OrLater, summaryKey: "DictSummaryMazegaki"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.lisp",
                                  size: 18_326,
                                  sha256: "2302f15c96e8ee9348c5ace2a39cc15e95bc926b9b37d5c90f90f3ec944ef451"),
            category: .special, license: .gpl2OrLater, summaryKey: "DictSummaryLisp"),
    ]

    /// 手動で入れるときにブラウザで開く skk-dev/dict の配布ページ
    static let distributionPageURL = URL(string: "https://skk-dev.github.io/dict/")!
}

enum ResourceInstallError: Error, Equatable {
    /// ダウンロードできなかった。値は理由
    case download(String)
    /// サイズが違う
    case sizeMismatch(expected: Int, actual: Int)
    /// SHA-256 が違う
    case hashMismatch(expected: String, actual: String)
    /// ファイルを保存できなかった。値は理由
    case file(String)

    /// どんなエラーも ResourceInstallError にする
    init(_ error: any Error) {
        self = (error as? ResourceInstallError) ?? .download(error.localizedDescription)
    }
}

/// 設定画面のボタンで自動で入れているファイルの状態
enum ResourceInstallState: Equatable {
    case idle
    /// ダウンロードして確かめているところ。値は 0〜1 の進み具合
    case installing(Double)
    /// 入れられなかった
    case failed(ResourceInstallError)

    var isInstalling: Bool {
        if case .installing = self { true } else { false }
    }
}

/**
 * ``DownloadableResource`` をダウンロードし、サイズと SHA-256 を確かめてから入れる。
 *
 * IME 本体は入力した文字を扱うプロセスなのでネットワークに接続しない。ダウンロードはネットワークに接続できる
 * XPC サービス (FetchUpdateService) に頼み、IME 本体が開いたファイルに書き込んでもらう。
 * 確かめるのは IME 本体で、一致したときだけ置き場所に移す。途中のファイルは置き場所の外に作るので、
 * 辞書フォルダの監視やモデルの読み込みが書きかけのファイルを拾うことはない。
 */
enum ResourceInstaller {
    /// url のファイルを fileHandle に書き込む。maxBytes を超えたら止める
    typealias Download = @Sendable (_ url: URL, _ fileHandle: FileHandle, _ maxBytes: Int) async throws -> Void

    /**
     * resource をダウンロードして確かめ、directory に入れる。同じ名前のファイルがあれば置き換える。
     *
     * - Parameters:
     *   - resource: 入れるファイル
     *   - directory: 置き場所。なければ作る
     *   - download: ダウンロードの方法。テストで差し替える
     *   - progress: 0〜1 の進み具合。ダウンロード中に何度か呼ぶ
     * - Returns: 入れたファイルの URL
     */
    @MainActor
    static func install(_ resource: DownloadableResource,
                        into directory: URL,
                        download: Download = { try await ResourceFetcher.download(from: $0, to: $1, maxBytes: $2) },
                        progress: @escaping @MainActor @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let destination = directory.appending(path: resource.filename)
        let workDirectory: URL
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // 置き場所と同じボリュームの一時フォルダ。確かめたあとは移すだけで済む
            workDirectory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
        } catch {
            throw ResourceInstallError.file(error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: workDirectory) }
        let temporaryURL = workDirectory.appending(path: resource.filename)
        guard FileManager.default.createFile(atPath: temporaryURL.path, contents: nil) else {
            throw ResourceInstallError.file("cannot create \(temporaryURL.path)")
        }

        // 書き込まれた大きさから進み具合を出す
        let progressTask = Task { @MainActor in
            while !Task.isCancelled {
                let written = (try? FileManager.default.attributesOfItem(atPath: temporaryURL.path)[.size] as? Int) ?? 0
                progress(min(Double(written) / Double(max(resource.size, 1)), 1))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { progressTask.cancel() }

        do {
            let fileHandle = try FileHandle(forWritingTo: temporaryURL)
            defer { try? fileHandle.close() }
            try await download(resource.url, fileHandle, resource.size)
        } catch let error as ResourceInstallError {
            throw error
        } catch {
            throw ResourceInstallError.download(error.localizedDescription)
        }

        // 70 MB ほどのハッシュを求めるのでメインスレッドの外で行う
        try await Task.detached {
            try ResourceInstaller.verify(fileAt: temporaryURL, matches: resource)
        }.value

        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporaryURL)
            } else {
                try FileManager.default.moveItem(at: temporaryURL, to: destination)
            }
        } catch {
            throw ResourceInstallError.file(error.localizedDescription)
        }
        return destination
    }

    /// ファイルのサイズと SHA-256 が resource と一致するか確かめる。一致しなければ投げる
    static func verify(fileAt url: URL, matches resource: DownloadableResource) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
        guard size == resource.size else {
            throw ResourceInstallError.sizeMismatch(expected: resource.size, actual: size)
        }
        let hash = try sha256(ofFileAt: url)
        guard hash == resource.sha256 else {
            throw ResourceInstallError.hashMismatch(expected: resource.sha256, actual: hash)
        }
    }

    /// ファイルの SHA-256 を 16 進の小文字で返す。大きなファイルでもメモリに全部は読まない
    static func sha256(ofFileAt url: URL) throws -> String {
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer { try? fileHandle.close() }
        var hasher = SHA256()
        while let chunk = try fileHandle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// XPC サービス (FetchUpdateService) にダウンロードを頼む
enum ResourceFetcher {
    static let serviceName = "io.github.mamorlis.inputmethod.llmskk.FetchUpdateService"

    static func download(from url: URL, to fileHandle: FileHandle, maxBytes: Int) async throws {
        let connection = NSXPCConnection(serviceName: serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: (any FetchUpdateServiceProtocol).self)
        connection.resume()
        defer { connection.invalidate() }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            // サービスが落ちたときは返事が来ずにエラーハンドラだけが呼ばれるので、どちらか先に来たほうで再開する
            let resumer = ContinuationResumer(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                resumer.resume(throwing: ResourceInstallError.download(error.localizedDescription))
            } as? any FetchUpdateServiceProtocol
            guard let proxy else {
                resumer.resume(throwing: FetchUpdateServiceError.invalidProxy)
                return
            }
            proxy.download(from: url, to: fileHandle, maxBytes: maxBytes) { error in
                if let error {
                    resumer.resume(throwing: ResourceInstallError.download(error))
                } else {
                    resumer.resume(throwing: nil)
                }
            }
        }
    }
}

/// continuation を一度だけ再開する
private final class ContinuationResumer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?

    init(_ continuation: CheckedContinuation<Void, any Error>) {
        self.continuation = continuation
    }

    func resume(throwing error: (any Error)?) {
        let continuation = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        if let error {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
    }
}
