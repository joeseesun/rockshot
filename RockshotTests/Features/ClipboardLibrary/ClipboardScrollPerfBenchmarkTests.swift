//
//  ClipboardScrollPerfBenchmarkTests.swift
//  RockshotTests
//
//  [INPUT]: ClipboardPanelView, ClipboardPanelViewModel, ClipLibraryStore, DatabaseManager
//  [OUTPUT]: ClipboardScrollPerfBenchmarkTests（真实 880×600 NSHostingView 挂载下的 NSView/NSTrackingArea 计数与 7 轮滚动/焦点移动耗时基准及硬门禁）
//  [POS]: 剪贴板面板性能基准与回归门禁测试，直接测量 AppKit 宿主树规模、真实视口滚动重排与焦点步进延迟。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class ClipboardScrollPerfBenchmarkTests: XCTestCase {
  private static var retainedViewModels: [ClipboardPanelViewModel] = []
  private static var retainedStores: [ClipLibraryStore] = []
  private static var retainedCaptureStores: [CaptureHistoryStore] = []
  private static var retainedTempDirs: [URL] = []

  private func countViewTree(_ root: NSView) -> (views: Int, trackingAreas: Int) {
    var views = 1
    var areas = root.trackingAreas.count
    for child in root.subviews {
      let sub = countViewTree(child)
      views += sub.views
      areas += sub.trackingAreas
    }
    return (views, areas)
  }

  private func findScrollViews(in root: NSView) -> [NSScrollView] {
    var result: [NSScrollView] = []
    if let sv = root as? NSScrollView {
      result.append(sv)
    }
    for child in root.subviews {
      result.append(contentsOf: findScrollViews(in: child))
    }
    return result
  }

  private func simulateUpdateTrackingAreasRecursively(_ root: NSView) {
    root.updateTrackingAreas()
    for child in root.subviews {
      simulateUpdateTrackingAreasRecursively(child)
    }
  }

  private func medianAndRange(_ samplesMs: [Double]) -> (median: Double, min: Double, max: Double) {
    let sorted = samplesMs.sorted()
    guard !sorted.isEmpty else { return (0, 0, 0) }
    return (sorted[sorted.count / 2], sorted.first!, sorted.last!)
  }

  func testListScrollAndFocusBenchmark500Items() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotPerfBench-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    // Retain tempDir while retainedStores keeps SQLite descriptors open so teardown never triggers vnode-unlinked warnings.
    Self.retainedTempDirs.append(tempDir)

    let dbManager = try DatabaseManager.openDatabase(at: tempDir.appendingPathComponent("bench.db"))
    let payloads = ClipPayloadStore(rootURL: tempDir.appendingPathComponent("payloads", isDirectory: true))
    let suiteName = "RockshotPerfBench-\(UUID().uuidString)"
    let isolatedDefaults = UserDefaults(suiteName: suiteName)!
    defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
    ClipboardLibraryPreferences.registerDefaults(isolatedDefaults)
    isolatedDefaults.set(2000, forKey: PreferencesKeys.clipboardLibraryMaxCount)
    isolatedDefaults.set(false, forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)

    let store = ClipLibraryStore(dbPool: dbManager.dbPool, payloads: payloads, defaults: isolatedDefaults)
    let captures = CaptureHistoryStore(databasePoolProvider: { [pool = dbManager.dbPool] in pool })
    captures.userDefaults = isolatedDefaults
    Self.retainedStores.append(store)
    Self.retainedCaptureStores.append(captures)

    let baseNow = Date()
    let apps = [
      ("com.apple.Safari", "Safari"),
      ("com.tencent.xinWeChat", "WeChat"),
      ("com.microsoft.VSCode", "Code"),
      ("com.apple.Terminal", "Terminal"),
      ("com.apple.Notes", "Notes"),
    ]
    for i in 0..<500 {
      let app = apps[i % apps.count]
      let text: String
      switch i % 6 {
      case 0:
        text = "收费管理免费车员工 (FW.GL.58): 免费车申请 #\(i)\n第二行审批明细备注 \(i)"
      case 1:
        text = "func computeLayoutMetrics_\(i)(width: CGFloat) -> CGRect { return CGRect(x: 0, y: 0, width: width, height: 36) }"
      case 2:
        text = "https://blog.qiaomu.ai/posts/perf-engineering-\(i)?utm_source=twitter"
      case 3:
        text = "sk-proj-TestSecretTokenValueForBench\(100000 + i)ABCDEFG1234567890"
      case 4:
        text = "#3B82F6"
      default:
        text = "日常工作剪贴记录条目 \(i) · 快速检索与滑动帧率压测"
      }
      let snap = ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]],
        plainText: text,
        fileURLs: [],
        hasImageData: false,
        hasRichText: false,
        imageSize: nil,
        sourceAppBundleID: app.0,
        sourceAppName: app.1
      )
      _ = store.ingest(snap, now: baseNow.addingTimeInterval(Double(i) * 0.1))
    }

    let vm = ClipboardPanelViewModel(store: store, captures: captures, monitor: .shared)
    vm.layout = .list
    Self.retainedViewModels.append(vm)

    // 500 inputs with 83 "#3B82F6" copies deduplicate into 418 unique items (exact pre-fix baseline dataset).
    for _ in 0..<40 where vm.flatItems.count < 418 {
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertEqual(vm.flatItems.count, 418)

    // 1. Measure 7 runs of fresh 880x600 list mount + layout
    var mountSamplesMs: [Double] = []
    var activeWindow: NSWindow!
    var activeHost: NSHostingView<ClipboardPanelView>!
    for run in 0..<7 {
      let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      let t0 = CFAbsoluteTimeGetCurrent()
      let host = NSHostingView(rootView: ClipboardPanelView(viewModel: vm))
      host.frame = NSRect(x: 0, y: 0, width: 880, height: 600)
      panel.contentView = host
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.015))
      host.layoutSubtreeIfNeeded()
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      mountSamplesMs.append(elapsedMs)
      if run == 6 {
        activeWindow = panel
        activeHost = host
      } else {
        panel.contentView = nil
        panel.orderOut(nil)
        panel.close()
      }
    }
    defer {
      activeWindow?.contentView = nil
      activeWindow?.orderOut(nil)
      activeWindow?.close()
    }

    let treeStatsBeforeScroll = countViewTree(activeHost)
    let scrollViews = findScrollViews(in: activeHost)
    let contentScrollView = try XCTUnwrap(
      scrollViews.max(by: { $0.frame.width < $1.frame.width }),
      "Expected content NSScrollView inside ClipboardPanelView"
    )
    let docHeight = contentScrollView.documentView?.frame.height ?? 0
    XCTAssertGreaterThan(docHeight, 1200, "Content scroll view must have scrollable document height")

    // 2. Measure 7 runs of 30-frame continuous trackpad scroll sweep (y: 0 -> 2400)
    var scrollSweepSamplesMs: [Double] = []
    for _ in 0..<7 {
      contentScrollView.contentView.scroll(to: .zero)
      contentScrollView.reflectScrolledClipView(contentScrollView.contentView)
      activeHost.layoutSubtreeIfNeeded()

      let t0 = CFAbsoluteTimeGetCurrent()
      for step in 1...30 {
        let targetY = min(CGFloat(step) * 80.0, max(0, (contentScrollView.documentView?.frame.height ?? 2400) - 500))
        contentScrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        contentScrollView.reflectScrolledClipView(contentScrollView.contentView)
        activeHost.layoutSubtreeIfNeeded()
        simulateUpdateTrackingAreasRecursively(contentScrollView)
      }
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      scrollSweepSamplesMs.append(elapsedMs)
    }

    let treeStatsAfterScroll = countViewTree(activeHost)

    // 3. Measure 7 runs of 30-step keyboard Down-Arrow focus navigation
    var focusSweepSamplesMs: [Double] = []
    for _ in 0..<7 {
      vm.focusedID = vm.flatItems.first?.id
      activeHost.layoutSubtreeIfNeeded()

      let t0 = CFAbsoluteTimeGetCurrent()
      for _ in 0..<30 {
        vm.moveFocus(.down)
        activeHost.layoutSubtreeIfNeeded()
      }
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      focusSweepSamplesMs.append(elapsedMs)
    }

    let mountStats = medianAndRange(mountSamplesMs)
    let scrollStats = medianAndRange(scrollSweepSamplesMs)
    let focusStats = medianAndRange(focusSweepSamplesMs)

    print("""
    ================ CLIPBOARD PERF BENCHMARK (418 ITEMS, LIST MODE) ================
    [ViewTree Initial] NSViews: \(treeStatsBeforeScroll.views), NSTrackingAreas: \(treeStatsBeforeScroll.trackingAreas), DocHeight: \(Int(docHeight))pt
    [ViewTree Scrolled] NSViews: \(treeStatsAfterScroll.views), NSTrackingAreas: \(treeStatsAfterScroll.trackingAreas)
    [Mount 7 runs] p50 = \(String(format: "%.2f", mountStats.median)) ms (range \(String(format: "%.2f", mountStats.min))...\(String(format: "%.2f", mountStats.max)) ms)
    [Scroll 30 frames, 7 runs] p50 = \(String(format: "%.2f", scrollStats.median)) ms total / \(String(format: "%.2f", scrollStats.median / 30.0)) ms/frame (range \(String(format: "%.2f", scrollStats.min))...\(String(format: "%.2f", scrollStats.max)) ms)
    [Focus 30 steps, 7 runs] p50 = \(String(format: "%.2f", focusStats.median)) ms total / \(String(format: "%.2f", focusStats.median / 30.0)) ms/step (range \(String(format: "%.2f", focusStats.min))...\(String(format: "%.2f", focusStats.max)) ms)
    =================================================================================
    """)

    XCTAssertLessThan(treeStatsBeforeScroll.views, 150)
    XCTAssertLessThan(treeStatsBeforeScroll.trackingAreas, 40)
    XCTAssertLessThan(scrollStats.median / 30.0, 4.0)
    XCTAssertLessThan(focusStats.median / 30.0, 5.0)
  }

  /// 网格卡片是更重的渲染路径（缩略图 GeometryReader、逐卡几何汇报），单独设门禁。
  func testGridScrollBenchmark500Items() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotPerfBenchGrid-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    Self.retainedTempDirs.append(tempDir)

    let dbManager = try DatabaseManager.openDatabase(at: tempDir.appendingPathComponent("bench.db"))
    let payloads = ClipPayloadStore(rootURL: tempDir.appendingPathComponent("payloads", isDirectory: true))
    let suiteName = "RockshotPerfBenchGrid-\(UUID().uuidString)"
    let isolatedDefaults = UserDefaults(suiteName: suiteName)!
    defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
    ClipboardLibraryPreferences.registerDefaults(isolatedDefaults)
    isolatedDefaults.set(2000, forKey: PreferencesKeys.clipboardLibraryMaxCount)
    isolatedDefaults.set(false, forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)

    let store = ClipLibraryStore(dbPool: dbManager.dbPool, payloads: payloads, defaults: isolatedDefaults)
    let captures = CaptureHistoryStore(databasePoolProvider: { [pool = dbManager.dbPool] in pool })
    captures.userDefaults = isolatedDefaults
    Self.retainedStores.append(store)
    Self.retainedCaptureStores.append(captures)

    let baseNow = Date()
    for i in 0..<500 {
      let text: String
      switch i % 4 {
      case 0:
        text = "网格模式压测文本条目 \(i)\n第二行明细备注 \(i)"
      case 1:
        text = "func gridLayout_\(i)(columns: Int) -> [GridItem] { Array(repeating: GridItem(.flexible()), count: columns) }"
      case 2:
        text = "https://blog.qiaomu.ai/posts/grid-perf-\(i)?utm_source=test"
      default:
        text = "日常网格卡片剪贴记录 \(i) · 滚动帧率压测专用"
      }
      let snap = ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]],
        plainText: text,
        fileURLs: [],
        hasImageData: false,
        hasRichText: false,
        imageSize: nil,
        sourceAppBundleID: "com.apple.Safari",
        sourceAppName: "Safari"
      )
      _ = store.ingest(snap, now: baseNow.addingTimeInterval(Double(i) * 0.1))
    }

    let vm = ClipboardPanelViewModel(store: store, captures: captures, monitor: .shared)
    vm.layout = .grid
    Self.retainedViewModels.append(vm)

    for _ in 0..<40 where vm.flatItems.count < 500 {
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertEqual(vm.flatItems.count, 500)

    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    let host = NSHostingView(rootView: ClipboardPanelView(viewModel: vm))
    host.frame = NSRect(x: 0, y: 0, width: 880, height: 600)
    panel.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.015))
    host.layoutSubtreeIfNeeded()
    defer {
      panel.contentView = nil
      panel.orderOut(nil)
      panel.close()
    }

    let treeStats = countViewTree(host)
    let scrollViews = findScrollViews(in: host)
    let contentScrollView = try XCTUnwrap(
      scrollViews.max(by: { $0.frame.width < $1.frame.width }),
      "Expected content NSScrollView inside ClipboardPanelView"
    )
    let docHeight = contentScrollView.documentView?.frame.height ?? 0
    XCTAssertGreaterThan(docHeight, 1200, "Grid content must have scrollable document height")

    var scrollSweepSamplesMs: [Double] = []
    for _ in 0..<7 {
      contentScrollView.contentView.scroll(to: .zero)
      contentScrollView.reflectScrolledClipView(contentScrollView.contentView)
      host.layoutSubtreeIfNeeded()

      let t0 = CFAbsoluteTimeGetCurrent()
      for step in 1...30 {
        let targetY = min(CGFloat(step) * 80.0, max(0, (contentScrollView.documentView?.frame.height ?? 2400) - 500))
        contentScrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        contentScrollView.reflectScrolledClipView(contentScrollView.contentView)
        host.layoutSubtreeIfNeeded()
        simulateUpdateTrackingAreasRecursively(contentScrollView)
      }
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      scrollSweepSamplesMs.append(elapsedMs)
    }
    let scrollStats = medianAndRange(scrollSweepSamplesMs)

    print("""
    ================ CLIPBOARD PERF BENCHMARK (500 ITEMS, GRID MODE) ================
    [ViewTree] NSViews: \(treeStats.views), NSTrackingAreas: \(treeStats.trackingAreas), DocHeight: \(Int(docHeight))pt
    [Scroll 30 frames, 7 runs] p50 = \(String(format: "%.2f", scrollStats.median)) ms total / \(String(format: "%.2f", scrollStats.median / 30.0)) ms/frame (range \(String(format: "%.2f", scrollStats.min))...\(String(format: "%.2f", scrollStats.max)) ms)
    ===============================================================================
    """)

    XCTAssertLessThan(treeStats.views, 200)
    XCTAssertLessThan(scrollStats.median / 30.0, 4.0)
  }
}
