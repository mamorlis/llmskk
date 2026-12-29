// SPDX-FileCopyrightText: 2023 mtgto <hogerappa@gmail.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import UserNotifications

class UserNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier == Release.userNotificationIdentifier {
            // 設定画面の「ソフトウェアアップデート」を開く。そこから更新できる
            openSettings(section: .softwareUpdate)
        } else if response.notification.request.identifier == UNNotifier.userNotificationSettingsSyncedIdentifier {
            // 取り込んだ設定を確認できるよう設定画面を開く
            openSettings()
        }
        completionHandler()
    }

    private func openSettings(section: SettingsView.Section? = nil) {
        if #available(macOS 14, *) {
            var userInfo: [String: Any] = [:]
            if let section {
                userInfo[notificationUserInfoSettingsSection] = section.rawValue
            }
            NotificationCenter.default.post(name: notificationNameOpenSettings, object: nil, userInfo: userInfo)
        } else {
            Task { @MainActor in
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
