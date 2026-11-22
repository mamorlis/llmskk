// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import os

/// SKKServClientターゲット共通のロガー。
let logger: Logger = Logger(subsystem: "io.github.mamorlis.inputmethod.llmskk", category: "skkserv")

/// startからの経過ミリ秒。ログ出力用。
func elapsedMilliseconds(since start: DispatchTime) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
}
