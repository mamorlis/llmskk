// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/**
 * 設定画面の一覧から自動で入れられるファイル (SKK 辞書と zenz のモデル)。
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

    /// skk-dev/dict の辞書。自動では skkDevDictCommit のファイルを、手動では配布ページ (gh-pages) の .gz を取得する
    static func skkDevDict(filename: String, size: Int, sha256: String) -> DownloadableResource {
        DownloadableResource(
            filename: filename,
            url: URL(string: "https://raw.githubusercontent.com/skk-dev/dict/\(skkDevDictCommit)/\(filename)")!,
            size: size,
            sha256: sha256,
            browserURL: URL(string: "https://skk-dev.github.io/dict/\(filename).gz")!)
    }

    /// Miwa-Keita さんが Hugging Face で公開している zenz の gguf (Q5_K_M)。自動では commit のファイルを、手動では main のファイルを取得する。
    /// どのリポジトリもファイル名が ggml-model-Q5_K_M.gguf なので、Models フォルダには並べて置けるようにリポジトリの名前で入れる
    static func zenzModel(repository: String, commit: String, size: Int, sha256: String) -> DownloadableResource {
        let modelName = repository.hasSuffix("-gguf") ? String(repository.dropLast("-gguf".count)) : repository
        return DownloadableResource(
            filename: "\(modelName)-Q5_K_M.gguf",
            url: URL(string: "https://huggingface.co/Miwa-Keita/\(repository)/resolve/\(commit)/ggml-model-Q5_K_M.gguf")!,
            size: size,
            sha256: sha256,
            browserURL: URL(string: "https://huggingface.co/Miwa-Keita/\(repository)/resolve/main/ggml-model-Q5_K_M.gguf")!)
    }
}

/**
 * 設定画面の「辞書を追加」の一覧から入れられる SKK 辞書。
 *
 * どれも skk-dev/dict の辞書で、GPL 2 以降で公開されている。入れたあとは ``encoding`` で読み込むように設定して有効にする。
 * 一覧に足すときは、ファイルの先頭の coding 指定で文字コードを確かめ、配布ページ (https://skk-dev.github.io/dict/) に
 * .gz があるものにする (手動で入れるときのリンク)。
 */
struct DownloadableDictionary: Sendable, Identifiable {
    let resource: DownloadableResource
    /// 辞書の文字コード。EUC-JIS-2004 の辞書も .japaneseEUC (macSKK は EUC-JP を EUC-JIS-2004 として読む)
    let encoding: String.Encoding
    /// 一覧に出す説明のローカライズのキー
    let summaryKey: String

    var id: String { resource.filename }
    var filename: String { resource.filename }
    var type: FileDictType { .traditional(encoding) }

    /// 基本の辞書でいちばん大きなもの
    static let skkJisyoL = DownloadableDictionary(resource: .skkJisyoL, encoding: .japaneseEUC, summaryKey: "DictSummarySKKJisyoL")

    /// 一覧に出す辞書。SKK-JISYO.L と、配布ページが SKK-JISYO.L との併用を勧める固有名詞の辞書、
    /// SKK-JISYO.L にない JIS 第 3・第 4 水準の漢字 (「川﨑」の「﨑」など) の辞書
    static let all: [DownloadableDictionary] = [
        skkJisyoL,
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.jinmei",
                                  size: 627_829,
                                  sha256: "4da9ae6277170f9a3a493cfa1b529442a97585b648dddb0e6c4e4090f32c8224"),
            encoding: .japaneseEUC,
            summaryKey: "DictSummaryJinmei"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.geo",
                                  size: 2_857_056,
                                  sha256: "02499290a221703678e0bd07803980b6bcf8481149dc1f982f7ab512b327d078"),
            encoding: .japaneseEUC,
            summaryKey: "DictSummaryGeo"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.station",
                                  size: 536_697,
                                  sha256: "000708bf1b678c4b5365ebfa0415bfe72d29c0d7cdcca908880d2207fe4c34be"),
            encoding: .japaneseEUC,
            summaryKey: "DictSummaryStation"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.propernoun",
                                  size: 497_518,
                                  sha256: "1522693c2c7a009e159aed06c4d1d5ed07c7616903a53a947f505e96cc9db428"),
            encoding: .japaneseEUC,
            summaryKey: "DictSummaryPropernoun"),
        DownloadableDictionary(
            resource: .skkDevDict(filename: "SKK-JISYO.JIS3_4",
                                  size: 226_238,
                                  sha256: "356f6be023a19b8d9e0dc190ea69ba2ff49bbd149521d05db0b125debaa6a183"),
            encoding: .japaneseEUC,
            summaryKey: "DictSummaryJIS3_4"),
    ]

    /// 手動で入れるときにブラウザで開く skk-dev/dict の配布ページ
    static let distributionPageURL = URL(string: "https://skk-dev.github.io/dict/")!
}

/**
 * 設定画面の「モデルを追加」の一覧から入れられる zenz のモデル。
 *
 * どれも Miwa-Keita さんが Hugging Face で CC BY-SA 4.0 で公開している zenz v3 系の gguf で、プロンプトの形式
 * (U+EE02 + 左文脈 + U+EE00 + 読み + U+EE01) が同じなので、どれを選んでも同じように使える。
 * 採点は同時に 1 つのモデルで行い、どれを使うかは設定画面の「使うモデル」で選ぶ。
 * 一覧に足すときは、ライセンスが再配布できるものであることと、プロンプトの形式が同じであることを確かめる。
 */
struct DownloadableModel: Sendable, Identifiable, Equatable {
    let resource: DownloadableResource
    /// 一覧と「使うモデル」に出す名前
    let displayName: String
    /// 一覧に出す説明のローカライズのキー
    let summaryKey: String

    var id: String { resource.filename }
    var filename: String { resource.filename }

    /// 初期のモデル。llmskk で精度と速さを確かめているもの
    static let zenzV32Small = DownloadableModel(
        resource: .zenzModel(repository: "zenz-v3.2-small-gguf",
                             commit: "ef3e66e3665fe6a19598e6578e9b88a994b647fd",
                             size: 73_871_936,
                             sha256: "29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673"),
        displayName: "zenz v3.2 small",
        summaryKey: "ModelSummaryZenzV32Small")

    /// 一覧に出すモデル。新しい版から、同じ版では大きいものから並べる
    static let all: [DownloadableModel] = [
        zenzV32Small,
        DownloadableModel(
            resource: .zenzModel(repository: "zenz-v3.2-xsmall-gguf",
                                 commit: "42cab8392a3727d1cf80932cf2275b7d523fbb9f",
                                 size: 20_970_304,
                                 sha256: "00c64b3d318045a708d0cad5434faccab10f5481a49e6362864551fd0995fa58"),
            displayName: "zenz v3.2 xsmall",
            summaryKey: "ModelSummaryZenzV32XSmall"),
        DownloadableModel(
            resource: .zenzModel(repository: "zenz-v3.1-small-gguf",
                                 commit: "ddf6e44b2e05ab7ea9a3e31559c5e7948761365c",
                                 size: 73_871_968,
                                 sha256: "4de930c06bef8c263aa1aa40684af206db4ce1b96375b3b8ed0ea508e0b14f6c"),
            displayName: "zenz v3.1 small",
            summaryKey: "ModelSummaryZenzV31Small"),
        DownloadableModel(
            resource: .zenzModel(repository: "zenz-v3.1-xsmall-gguf",
                                 commit: "5c0c4db8c8cc66a6ef01520475bebd56b41f6236",
                                 size: 20_970_304,
                                 sha256: "189638370c43292fd54ba5e83854b24887ddd57e8914e19095514e663f60c7f5"),
            displayName: "zenz v3.1 xsmall",
            summaryKey: "ModelSummaryZenzV31XSmall"),
        DownloadableModel(
            resource: .zenzModel(repository: "zenz-v3-small-gguf",
                                 commit: "d48369e21adb9f49903eb7c54be1a1d9723eb805",
                                 size: 72_298_816,
                                 sha256: "501f605d088f5b988791a00ae19ed46985ed7c48144f364b2f3f1f951c9b2083"),
            displayName: "zenz v3 small",
            summaryKey: "ModelSummaryZenzV3Small"),
    ]

    /// 手動で入れるときにブラウザで開く、Miwa-Keita さんの Hugging Face のページ
    static let distributionPageURL = URL(string: "https://huggingface.co/Miwa-Keita")!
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
