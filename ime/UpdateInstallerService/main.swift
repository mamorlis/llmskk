// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: (any UpdateInstallerServiceProtocol).self)
        newConnection.exportedObject = UpdateInstallerService()
        // pkg の postinstall は、このサービスが動いているあいだはアプリの中からの更新とみなして llmskk を終了させない。
        // 更新が終わったあとに残っていると手動のインストールでも終了しなくなるので、接続が切れたらすぐ終わる
        newConnection.invalidationHandler = { exit(0) }
        newConnection.resume()
        return true
    }
}

// リリースを作るとき (release/build-pkg.sh) に、できた pkg がアプリの中からの更新で受け付けられるかを確かめる
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--verify" {
    exit(UpdateInstallerService.verify(packagePath: CommandLine.arguments[2], version: CommandLine.arguments[3]) ? 0 : 1)
}

let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
