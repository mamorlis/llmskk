// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// 新しい版を入れられなかった理由。XPC では rawValue で渡す
enum UpdateInstallFailure: String, Sendable {
    /// 決まった場所 (Input Methods) にない版や、Team なしで署名した開発版など、この方法では更新できない
    case unsupported
    /// 署名・公証・識別子・バージョンのどれかが想定と違う
    case verification
    /// 管理者の認証の画面でキャンセルされた
    case cancelled
    /// installer が失敗した、またはほかの理由で入れられなかった
    case installer
}

/**
 * ダウンロードした新しい版の pkg を確かめて入れるサービス。
 *
 * インストーラを動かすには App Sandbox の外に出る必要があるので、llmskk のなかでこのサービスだけがサンドボックスを使わない。
 * 頼めることを「llmskk の新しい版を入れる」だけに絞り、コマンドや場所を外から指定できないようにしている。
 */
@objc protocol UpdateInstallerServiceProtocol {
    /**
     * - Parameters:
     *   - package: pkg を読むための FileHandle。IME 本体のコンテナのファイルなので、パスではなく中身を受け取る
     *   - version: pkg に入っているはずのバージョン (X.Y.Z)
     *   - prompt: 管理者の認証の画面に出す説明
     *   - reply: 成功したら (nil, nil)。失敗したら UpdateInstallFailure の rawValue とログ用の詳細
     */
    func install(package: FileHandle, version: String, prompt: String, reply: @escaping @Sendable (String?, String?) -> Void)
}
