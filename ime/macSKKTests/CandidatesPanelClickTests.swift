// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import XCTest

@testable import llmskk

/// 変換候補パネルを実際に表示して、マウスのクリックが変換候補のクリックとして届くことを確かめる
final class CandidatesPanelClickTests: XCTestCase {
    /// クリックされたと通知された変換候補
    @MainActor private final class Recorder {
        var clicked: [String] = []
    }

    private let words = [Candidate("戸"),
                         Candidate("都", annotations: [Annotation(dictId: "SKK-JISYO.L", text: "みやこ")]),
                         Candidate("徒")]
    private var originalDirection: CandidateListDirection!

    /// マウスのボタンを離す
    @MainActor private final class Releaser: NSObject {
        let panel: CandidatesPanel
        let point: NSPoint
        private(set) var selectedBeforeRelease: Candidate?

        init(panel: CandidatesPanel, point: NSPoint) {
            self.panel = panel
            self.point = point
        }

        @objc func releaseButton() {
            selectedBeforeRelease = panel.viewModel.selected
            CandidatesPanelClickTests.post(.leftMouseUp, to: panel, at: point)
        }
    }

    override func setUp() async throws {
        originalDirection = await MainActor.run { Global.candidateListDirection.value }
        await MainActor.run { Global.candidateListDirection.send(.vertical) }
    }

    override func tearDown() async throws {
        let direction: CandidateListDirection = originalDirection
        await MainActor.run { Global.candidateListDirection.send(direction) }
    }

    @MainActor func testClickWithoutAnnotation() throws {
        XCTAssertEqual(try click(row: 1, showAnnotation: false), ["都"])
        XCTAssertEqual(try click(row: 0, showAnnotation: false), ["戸"], "選択中の変換候補")
    }

    /// 注釈を表示するときは、1回目のクリックで選択して2回目のクリックで確定する
    @MainActor func testClickWithAnnotation() throws {
        XCTAssertEqual(try click(row: 1, showAnnotation: true), [], "1回目")
        XCTAssertEqual(try click(row: 1, showAnnotation: true, count: 2), ["都"], "注釈のある変換候補")
        XCTAssertEqual(try click(row: 2, showAnnotation: true, count: 2), ["徒"], "注釈のない変換候補")
        XCTAssertEqual(try click(row: 0, showAnnotation: true), ["戸"], "選択中の変換候補")
    }

    @MainActor func testClickWithAnnotationInLeft() throws {
        XCTAssertEqual(try click(row: 1, showAnnotation: true, annotationInLeft: true, count: 2), ["都"])
        XCTAssertEqual(try click(row: 0, showAnnotation: true, annotationInLeft: true), ["戸"])
    }

    /// システム辞書の注釈は選択が変わったあとに設定されて、パネルを表示し直す
    @MainActor func testClickWithSystemAnnotation() throws {
        XCTAssertEqual(try click(row: 2, showAnnotation: true, systemAnnotation: "システム辞書の注釈", count: 2), ["徒"])
    }

    /// 長い注釈は変換候補のリストより高くなる
    @MainActor func testClickWithLongAnnotation() throws {
        let long = String(repeating: "これはシステム辞書の長い注釈です。", count: 60)
        for row in 0..<3 {
            for left in [false, true] {
                let result = try click(row: row, showAnnotation: true, annotationInLeft: left, systemAnnotation: long, count: row == 0 ? 1 : 2)
                XCTAssertEqual(result.count, 1, "row=\(row) left=\(left)")
            }
        }
    }

    /// 横に並べて表示するときも同じように確定する
    @MainActor func testClickHorizontal() throws {
        Global.candidateListDirection.send(.horizontal)
        for showAnnotation in [false, true] {
            let panel = try showPanel(showAnnotation: showAnnotation)
            defer { panel.orderOut(nil) }
            let recorder = Recorder()
            var cancellables: Set<AnyCancellable> = []
            panel.viewModel.clicked.sink { recorder.clicked.append($0.word) }.store(in: &cancellables)
            // 1つの変換候補の幅は 添字(16px) + 余白(4px) + テキスト + 余白(8px)
            let width = 28 + ("都" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
            let point = NSPoint(x: panel.frame.minX + width * 1.5, y: panel.frame.maxY - 12)
            press(panel, at: point)
            XCTAssertEqual(recorder.clicked, showAnnotation ? [] : ["都"], "frame=\(panel.frame)")
            if showAnnotation {
                XCTAssertEqual(panel.viewModel.selected?.word, "都")
                press(panel, at: NSPoint(x: point.x, y: panel.frame.maxY - 12))
                XCTAssertEqual(recorder.clicked, ["都"], "2回目")
            }
        }
    }

    /// 確定してパネルを閉じたあとに選択が変わると、注釈を引いてパネルをもう一度表示してしまう
    @MainActor func testPanelStaysClosedAfterClick() throws {
        for row in 0..<3 {
            let panel = try showPanel(showAnnotation: true)
            defer { panel.orderOut(nil) }
            var cancellables: Set<AnyCancellable> = []
            // InputControllerと同じく、クリックされたら確定してパネルを閉じ、選択が変わったら注釈を設定して表示し直す
            panel.viewModel.clicked.sink { _ in panel.orderOut(nil) }.store(in: &cancellables)
            panel.viewModel.$selected.dropFirst().compactMap { $0 }.sink { selected in
                panel.setSystemAnnotation("システム辞書の注釈", for: selected.word)
                panel.show(windowLevel: .floating)
            }.store(in: &cancellables)
            let (_, point) = try location(row: row, in: panel)
            if row != 0 {
                press(panel, at: point)
                XCTAssertTrue(panel.isVisible, "1回目は選択だけ")
                XCTAssertEqual(panel.viewModel.selected, words[row])
            }
            press(panel, at: point)
            XCTAssertFalse(panel.isVisible, "row=\(row)")
        }
    }

    /// 注釈をクリックしたら選択中の変換候補のクリックとして扱う
    @MainActor func testClickAnnotation() throws {
        for left in [false, true] {
            for (dy, name) in [(CGFloat(24), "辞書の名前"), (45, "注釈の文"), (8, "上の余白"), (68, "下の余白")] {
                let panel = try showPanel(showAnnotation: true, annotationInLeft: left)
                defer { panel.orderOut(nil) }
                panel.setSystemAnnotation(String(repeating: "注釈", count: 10), for: "戸")
                panel.show(windowLevel: .floating)
                pumpEvents(for: 0.3)
                let recorder = Recorder()
                var cancellables: Set<AnyCancellable> = []
                panel.viewModel.clicked.sink { recorder.clicked.append($0.word) }.store(in: &cancellables)
                let x = left ? panel.frame.minX + 60 : panel.frame.maxX - 240
                press(panel, at: NSPoint(x: x, y: panel.frame.maxY - dy))
                XCTAssertEqual(recorder.clicked, ["戸"], "\(name) left=\(left) frame=\(panel.frame)")
            }
        }
    }

    /// 変換候補をインラインで表示しているときは注釈だけを表示する
    @MainActor func testClickInlineAnnotation() throws {
        let panel = try showPanel(showAnnotation: true)
        defer { panel.orderOut(nil) }
        let candidate = Candidate("都", annotations: [Annotation(dictId: "SKK-JISYO.L", text: "みやこ")])
        panel.setCandidates(.inline, selected: candidate)
        panel.show(windowLevel: .floating)
        pumpEvents(for: 0.3)
        let recorder = Recorder()
        var cancellables: Set<AnyCancellable> = []
        panel.viewModel.clicked.sink { recorder.clicked.append($0.word) }.store(in: &cancellables)
        press(panel, at: NSPoint(x: panel.frame.midX, y: panel.frame.midY))
        XCTAssertEqual(recorder.clicked, ["都"], "frame=\(panel.frame)")
    }

    /// マウスのボタンを押して、少しあとに同じところで離す
    @MainActor private func press(_ panel: CandidatesPanel, at point: NSPoint) {
        Self.post(.leftMouseDown, to: panel, at: point)
        // ボタンを押している間のイベントの処理 (トラッキング) のなかでも動くように.commonで登録する
        let releaser = Releaser(panel: panel, point: point)
        let timer = Timer(timeInterval: 0.15, target: releaser, selector: #selector(Releaser.releaseButton), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        pumpEvents(for: 0.8)
    }

    /// ボタンを押して変換候補の外で離したときは選択を変えない
    @MainActor func testMouseDownDoesNotChangeSelection() throws {
        let panel = try showPanel(showAnnotation: true)
        defer { panel.orderOut(nil) }
        let (tableView, point) = try location(row: 1, in: panel)
        Self.post(.leftMouseDown, to: panel, at: point)
        // 変換候補のないところで離す
        let releaser = Releaser(panel: panel, point: NSPoint(x: point.x, y: panel.frame.minY - 100))
        RunLoop.main.add(Timer(timeInterval: 0.15, target: releaser, selector: #selector(Releaser.releaseButton), userInfo: nil, repeats: false), forMode: .common)
        pumpEvents(for: 0.8)
        XCTAssertEqual(releaser.selectedBeforeRelease?.word, "戸")
        XCTAssertEqual(panel.viewModel.selected?.word, "戸")
        XCTAssertEqual(tableView.selectedRow, 0, "見た目の選択も変わらない")
    }

    /// 変換候補パネルを表示する
    @MainActor private func showPanel(showAnnotation: Bool, annotationInLeft: Bool = false) throws -> CandidatesPanel {
        let panel = CandidatesPanel(showAnnotationPopover: showAnnotation, candidatesFontSize: 13, annotationFontSize: 13)
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        panel.setCursorPosition(NSRect(x: annotationInLeft ? screen.maxX - 60 : screen.minX + 400, y: screen.midY, width: 1, height: 16))
        panel.setCandidates(.panel(words: words, currentPage: 0, totalPageCount: 1), selected: words[0])
        panel.show(windowLevel: .floating)
        pumpEvents(for: 0.3)
        return panel
    }

    /// row番目の変換候補の真ん中の画面上の位置
    @MainActor private func location(row: Int, in panel: CandidatesPanel) throws -> (NSTableView, NSPoint) {
        let tableView = try XCTUnwrap(Self.findTableView(in: XCTUnwrap(panel.contentView)))
        let rect = tableView.convert(tableView.rect(ofRow: row), to: nil)
        return (tableView, panel.convertPoint(toScreen: NSPoint(x: rect.midX, y: rect.midY)))
    }

    /// 変換候補パネルを表示して、row番目の変換候補の上でマウスのボタンを押して離す
    /// - Returns: クリックされたと通知された変換候補
    @MainActor private func click(row: Int,
                                  showAnnotation: Bool,
                                  annotationInLeft: Bool = false,
                                  systemAnnotation: String? = nil,
                                  count: Int = 1) throws -> [String] {
        let panel = try showPanel(showAnnotation: showAnnotation, annotationInLeft: annotationInLeft)
        defer { panel.orderOut(nil) }
        let recorder = Recorder()
        var cancellables: Set<AnyCancellable> = []
        panel.viewModel.clicked.sink { recorder.clicked.append($0.word) }.store(in: &cancellables)
        // InputControllerと同じく、選択が変わったらシステム辞書の注釈を設定してパネルを表示し直す
        panel.viewModel.$selected.dropFirst().compactMap { $0 }.sink { selected in
            if let systemAnnotation {
                panel.setSystemAnnotation(systemAnnotation, for: selected.word)
                panel.show(windowLevel: .floating)
            }
        }.store(in: &cancellables)

        // マウスカーソルは画面の同じ位置にとどまる
        let (_, point) = try location(row: row, in: panel)
        for _ in 0..<count {
            press(panel, at: point)
        }
        return recorder.clicked
    }

    @MainActor fileprivate static func post(_ type: NSEvent.EventType, to panel: CandidatesPanel, at point: NSPoint) {
        guard let event = NSEvent.mouseEvent(with: type,
                                             location: panel.convertPoint(fromScreen: point),
                                             modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber,
                                             context: nil,
                                             eventNumber: 0,
                                             clickCount: 1,
                                             pressure: type == .leftMouseDown ? 1 : 0) else {
            XCTFail("イベントを作れない")
            return
        }
        NSApp.postEvent(event, atStart: false)
    }

    /// 指定した時間、アプリのイベントを処理する
    @MainActor private func pumpEvents(for seconds: TimeInterval) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.02), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    /// SwiftUIのListは内部でNSTableViewを使っている
    @MainActor fileprivate static func findTableView(in view: NSView) -> NSTableView? {
        if let tableView = view as? NSTableView {
            return tableView
        }
        return view.subviews.lazy.compactMap { findTableView(in: $0) }.first
    }
}
