// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Security
import os

let logger = Logger(subsystem: "io.github.mamorlis.inputmethod.llmskk", category: "update")

final class UpdateInstallerService: NSObject, UpdateInstallerServiceProtocol {
    /// 途中で投げるエラー
    private struct Failure: Error {
        let reason: UpdateInstallFailure
        let detail: String
    }

    func install(package: FileHandle, version: String, prompt: String, reply: @escaping @Sendable (String?, String?) -> Void) {
        if version == "probe" {
            reply("probe", Self.probe())
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try Self.install(package: package, version: version, prompt: prompt)
                logger.log("\(version, privacy: .public) を入れました")
                reply(nil, nil)
            } catch let failure as Failure {
                logger.error("更新できませんでした: \(failure.reason.rawValue, privacy: .public) \(failure.detail, privacy: .public)")
                reply(failure.reason.rawValue, failure.detail)
            } catch {
                logger.error("更新できませんでした: \(error, privacy: .public)")
                reply(UpdateInstallFailure.installer.rawValue, error.localizedDescription)
            }
        }
    }

    /// packagePath の pkg を更新のときと同じ方法で確かめる。入れはしない
    static func verify(packagePath: String, version: String) -> Bool {
        do {
            guard let team = teamIdentifier() else {
                throw Failure(reason: .unsupported, detail: "not signed by a team")
            }
            try run("/bin/bash", UpdateInstallScript.arguments(mode: .verify, package: URL(filePath: packagePath), team: team, version: ReleaseVersion(string: version)))
            return true
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            return false
        }
    }

    private static func install(package: FileHandle, version: String, prompt: String) throws {
        // このサービスは llmskk.app/Contents/XPCServices/ にある
        let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let mode = mode(for: appURL) else {
            throw Failure(reason: .unsupported, detail: "location: \(appURL.path)")
        }
        guard let team = teamIdentifier() else {
            throw Failure(reason: .unsupported, detail: "not signed by a team")
        }
        // 署名が正しくても、古い版に戻す pkg は入れない
        guard let newVersion = try? ReleaseVersion(string: version),
              let currentString = Bundle(url: appURL)?.infoDictionary?["CFBundleShortVersionString"] as? String,
              let currentVersion = try? ReleaseVersion(string: currentString),
              newVersion > currentVersion else {
            throw Failure(reason: .verification, detail: "not newer: \(version)")
        }

        let directory = FileManager.default.temporaryDirectory.appending(path: "llmskk-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let packageURL = directory.appending(path: "llmskk.pkg")
        try copy(package, to: packageURL)

        switch mode {
        case .system:
            // パスワードを聞く前に確かめておき、入れられない pkg では聞かないようにする
            try run("/bin/bash", UpdateInstallScript.arguments(mode: .verify, package: packageURL, team: team, version: newVersion))
            let command = UpdateInstallScript.command(mode: .system, package: packageURL, team: team, version: newVersion)
            try run("/usr/bin/osascript", [
                "-e", "on run argv",
                "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
                "-e", "end run",
                command, prompt,
            ])
        case .user, .verify:
            try run("/bin/bash", UpdateInstallScript.arguments(mode: mode, package: packageURL, team: team, version: newVersion))
        }
    }

    /// llmskk.app の場所から入れ方を決める。インストーラが入れる 2 か所のほかは nil
    private static func mode(for appURL: URL) -> UpdateInstallScript.Mode? {
        let path = appURL.standardizedFileURL.path
        if path == "/Library/Input Methods/llmskk.app" {
            return .system
        }
        let userURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Input Methods/llmskk.app")
        return path == userURL.standardizedFileURL.path ? .user : nil
    }

    /// このサービス自身の署名の Team ID。新しい版も同じ Team の署名でなければ入れない
    private static func teamIdentifier() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let team = (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              team.wholeMatch(of: /[A-Z0-9]{10}/) != nil else {
            return nil
        }
        return team
    }

    private static func copy(_ source: FileHandle, to url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        let destination = try FileHandle(forWritingTo: url)
        defer { try? destination.close() }
        while let chunk = try source.read(upToCount: 1 << 20), !chunk.isEmpty {
            try destination.write(contentsOf: chunk)
        }
    }

    /// コマンドを動かして終わるのを待つ。失敗したら標準エラーから理由を読み取って投げる
    private static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        let standardError = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let (reason, detail) = UpdateInstallScript.failure(from: standardError)
            throw Failure(reason: reason, detail: detail)
        }
    }

    private static func probe() -> String {
        var session = SecuritySessionId()
        var attributes = SessionAttributeBits()
        SessionGetInfo(callerSecuritySession, &session, &attributes)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", "do shell script \"/usr/bin/id\" with prompt \"probe\" with administrator privileges"]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        do { try process.run() } catch { return "run: \(error)" }
        for _ in 0..<20 where process.isRunning { Thread.sleep(forTimeInterval: 1) }
        let waiting = process.isRunning
        if waiting { process.terminate() }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return "session \(session) graphic \(attributes.contains(.sessionHasGraphicAccess)) waiting \(waiting) output \(output)"
    }
}
