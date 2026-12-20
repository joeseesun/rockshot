//
//  ClipboardPanelViewModelTests.swift
//  RockshotTests
//
//  [INPUT]: ClipboardPanelViewModel, ClipLibraryStore, DatabaseManager, ClipboardLibraryPreferences, NativeDragPayload
//  [OUTPUT]: ClipboardPanelViewModelTests（多选模式、复选框切换、按天全选、截图收藏、删除确认、偏好热更新、多文件/多选保序拖出、访达定位与列表分栏预览默认注册/挂载/窄窗自动折叠）
//  [POS]: 剪贴板面板视图模型的回归测试，使用独立临时数据库，不碰用户数据。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class ClipboardPanelViewModelTests: XCTestCase {
  // Retain ObservableObjects for process lifetime to avoid macOS 15+ back-deployed XCTest deinit crash.
  private static var retainedViewModels: [ClipboardPanelViewModel] = []
  private static var retainedStores: [ClipLibraryStore] = []
  private static var retainedCaptureStores: [CaptureHistoryStore] = []

  private var directory: URL!
  private var dbManager: DatabaseManager!
  private var store: ClipLibraryStore!
  private var captures: CaptureHistoryStore!
  private var viewModel: ClipboardPanelViewModel!
  private var originalIncludeCaptures: Any?

  override func setUpWithError() throws {
    originalIncludeCaptures = UserDefaults.standard.object(forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)
    UserDefaults.standard.set(true, forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)

    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotTests-ClipVM-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    dbManager = try DatabaseManager.openDatabase(at: directory.appendingPathComponent("test.db"))
    store = ClipLibraryStore(
      dbPool: dbManager.dbPool,
      payloads: ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    )
    captures = CaptureHistoryStore(databasePoolProvider: { [dbPool = dbManager.dbPool] in dbPool })
    captures.userDefaults = UserDefaults(suiteName: "RockshotTests-ClipVM-\(UUID().uuidString)") ?? .standard
    captures.userDefaults.set(true, forKey: PreferencesKeys.historyEnabled)
    Self.retainedStores.append(store)
    Self.retainedCaptureStores.append(captures)

    viewModel = ClipboardPanelViewModel(store: store, captures: captures, monitor: .shared)
    Self.retainedViewModels.append(viewModel)
  }

  override func tearDownWithError() throws {
    if let originalIncludeCaptures {
      UserDefaults.standard.set(originalIncludeCaptures, forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)
    } else {
      UserDefaults.standard.removeObject(forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)
    }
    try? FileManager.default.removeItem(at: directory)
  }

  private func waitForFeedCount(_ expectedAtLeast: Int) async {
    for _ in 0..<25 where viewModel.flatItems.count < expectedAtLeast {
      try? await Task.sleep(nanoseconds: 25_000_000)
    }
  }

  private func makeTextSnapshot(_ text: String) -> ClipboardSnapshot {
    ClipboardSnapshot(
      items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]],
      plainText: text,
      fileURLs: [],
      hasImageData: false,
      hasRichText: false,
      imageSize: nil,
      sourceAppBundleID: "com.apple.Notes",
      sourceAppName: "Notes"
    )
  }

  func testCheckboxAndSelectionModeClickNeverCopyOrClearSelection() async throws {
    let now = Date()
    let r1 = try XCTUnwrap(store.ingest(makeTextSnapshot("Alpha-\(UUID().uuidString)"), now: now))
    let r2 = try XCTUnwrap(store.ingest(makeTextSnapshot("Beta-\(UUID().uuidString)"), now: now.addingTimeInterval(1)))
    let r3 = try XCTUnwrap(store.ingest(makeTextSnapshot("Gamma-\(UUID().uuidString)"), now: now.addingTimeInterval(2)))
    await waitForFeedCount(3)

    let item1 = try XCTUnwrap(viewModel.flatItems.first { $0.id == r1.id })
    let item2 = try XCTUnwrap(viewModel.flatItems.first { $0.id == r2.id })
    let item3 = try XCTUnwrap(viewModel.flatItems.first { $0.id == r3.id })

    // 1. Direct checkbox toggle never sets lastCopiedID
    viewModel.toggleSelection(item1)
    XCTAssertTrue(viewModel.isSelectionActive)
    XCTAssertEqual(viewModel.selectedIDs, [item1.id])
    XCTAssertNil(viewModel.lastCopiedID)

    // 2. Ordinary click while selection is active toggles item2 without clearing item1 and without copying
    viewModel.click(item2, modifiers: [])
    XCTAssertEqual(viewModel.selectedIDs, [item1.id, item2.id])
    XCTAssertNil(viewModel.lastCopiedID)

    // 3. Clicking already selected item1 deselects only item1
    viewModel.click(item1, modifiers: [])
    XCTAssertEqual(viewModel.selectedIDs, [item2.id])
    XCTAssertNil(viewModel.lastCopiedID)

    // 4. Explicit selection mode stays active even if selectedIDs becomes empty; ordinary click adds item3
    viewModel.toggleSelectionMode()
    XCTAssertTrue(viewModel.isSelectionMode)
    viewModel.click(item2, modifiers: [])
    XCTAssertTrue(viewModel.selectedIDs.isEmpty)
    XCTAssertTrue(viewModel.isSelectionActive)
    viewModel.click(item3, modifiers: [])
    XCTAssertEqual(viewModel.selectedIDs, [item3.id])
    XCTAssertNil(viewModel.lastCopiedID)

    // 5. clearSelection exits selection mode and clears selectedIDs
    viewModel.clearSelection()
    XCTAssertFalse(viewModel.isSelectionActive)
    XCTAssertTrue(viewModel.selectedIDs.isEmpty)
  }

  func testSectionSelectionAndBatchFavoriteAndDeleteConfirmation() async throws {
    let now = Date()
    let r1 = try XCTUnwrap(store.ingest(makeTextSnapshot("One-\(UUID().uuidString)"), now: now))
    let r2 = try XCTUnwrap(store.ingest(makeTextSnapshot("Two-\(UUID().uuidString)"), now: now.addingTimeInterval(1)))
    await waitForFeedCount(2)

    let section = try XCTUnwrap(viewModel.sections.first)
    viewModel.toggleSectionSelection(section)
    XCTAssertTrue(viewModel.isSectionFullySelected(section))
    XCTAssertTrue(viewModel.selectedIDs.isSuperset(of: [r1.id, r2.id]))

    // Batch favorite turns on for both
    viewModel.toggleFavoriteSelection()
    try? await Task.sleep(nanoseconds: 50_000_000)
    let fetchedAfterFav = try store.fetchRecords().filter { $0.id == r1.id || $0.id == r2.id }
    XCTAssertTrue(fetchedAfterFav.allSatisfy(\.isFavorite))

    // Batch delete sets pendingDeletion instead of deleting immediately
    viewModel.requestDelete()
    XCTAssertEqual(viewModel.pendingDeletion?.count, viewModel.selectedIDs.count)
    XCTAssertEqual(try store.fetchRecords().filter { $0.id == r1.id || $0.id == r2.id }.count, 2)

    viewModel.confirmPendingDeletion()
    XCTAssertNil(viewModel.pendingDeletion)
    XCTAssertEqual(try store.fetchRecords().filter { $0.id == r1.id || $0.id == r2.id }.count, 0)
  }

  func testSingleDeleteDeletesWithoutConfirmation() async throws {
    let r1 = try XCTUnwrap(store.ingest(makeTextSnapshot("Single-\(UUID().uuidString)")))
    await waitForFeedCount(1)
    let item1 = try XCTUnwrap(viewModel.flatItems.first { $0.id == r1.id })

    viewModel.requestDelete(item1)
    XCTAssertNil(viewModel.pendingDeletion)
    XCTAssertTrue(try store.fetchRecords().filter { $0.id == r1.id }.isEmpty)
  }

  func testCaptureFavoriteAndIncludeCapturesPreferenceReload() async throws {
    let captureID = UUID()
    let captureRecord = CaptureHistoryRecord(
      id: captureID, filePath: "/tmp/shot-\(captureID.uuidString).png",
      fileName: "shot.png", captureType: .screenshot, fileSize: 100,
      capturedAt: Date(), width: 100, height: 100, duration: nil,
      thumbnailPath: nil, isDeleted: false
    )
    let item = ClipFeedItem.capture(captureRecord, recognizedText: nil, isFavorite: false)

    viewModel.toggleFavorite(item)
    XCTAssertTrue(store.favoriteCaptureIDs.contains(captureID))
    viewModel.toggleFavorite(.capture(captureRecord, recognizedText: nil, isFavorite: true))
    XCTAssertFalse(store.favoriteCaptureIDs.contains(captureID))

    // Toggle includeCaptures preference and verify NotificationCenter triggers viewModel refresh path
    UserDefaults.standard.set(false, forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertFalse(viewModel.flatItems.contains {
      if case .capture = $0 { return true }
      return false
    })
  }

  func testCardHoverButtonsAndCheckboxNeverTriggerPrimaryCopyOnMouseClick() throws {
    let record = ClipRecord(
      id: UUID(), kind: .text, title: "Click test", plainText: "Click test",
      ocrText: nil, contentHash: UUID().uuidString, sourceAppBundleID: nil,
      sourceAppName: nil, createdAt: Date(), lastUsedAt: Date(), useCount: 0,
      isFavorite: false, tagsStorage: "", byteSize: 10, imageWidth: nil,
      imageHeight: nil, filePaths: nil
    )
    var primaryTapCount = 0
    var toggleSelectCount = 0
    var stashCount = 0
    var copyCount = 0
    var favoriteCount = 0
    var deleteCount = 0

    let card = ClipCardView(
      item: .clip(record),
      isFocused: false,
      isSelected: false,
      isSelectionActive: false,
      isJustCopied: false,
      shortcutIndex: nil,
      actions: ClipCardActions(
        primaryTap: { _, _ in primaryTapCount += 1 },
        toggleSelect: { _ in toggleSelectCount += 1 },
        stashToShelf: { stashCount += 1 },
        copy: { copyCount += 1 },
        favorite: { favoriteCount += 1 },
        delete: { deleteCount += 1 },
        enlarge: {}
      ),
      initialHoveringForTesting: true
    )

    let cardSize = NSSize(width: 240, height: 178)
    let hostingView = NSHostingView(rootView: card.frame(width: cardSize.width, height: cardSize.height))
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: cardSize),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.contentView = hostingView
    window.orderFrontRegardless()
    hostingView.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    defer { window.orderOut(nil) }

    func click(at point: NSPoint) throws {
      let down = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: point,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 1,
        clickCount: 1,
        pressure: 1
      ))
      let up = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: point,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 2,
        clickCount: 1,
        pressure: 0
      ))
      window.sendEvent(down)
      window.sendEvent(up)
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    // NSWindow coordinates have origin at bottom-left; header is at top (y ≈ 157).
    // Delete (top-trailing): right=230, 22×22 -> midX=219, midY=157
    try click(at: NSPoint(x: 219, y: 157))
    XCTAssertEqual(deleteCount, 1)
    XCTAssertEqual(primaryTapCount, 0, "Clicking delete must NOT trigger card primaryTap/copy")

    // Favorite (middle of 3 buttons, spacing 2): midX=195, midY=157
    try click(at: NSPoint(x: 195, y: 157))
    XCTAssertEqual(favoriteCount, 1)
    XCTAssertEqual(primaryTapCount, 0, "Clicking favorite must NOT trigger card primaryTap/copy")

    // Copy (3rd from right of 4 buttons): midX=171, midY=157
    try click(at: NSPoint(x: 171, y: 157))
    XCTAssertEqual(copyCount, 1)
    XCTAssertEqual(primaryTapCount, 0, "Clicking copy button must NOT trigger card primaryTap")

    // Stash to Drop Shelf (leftmost of 4 buttons): midX=147, midY=157
    try click(at: NSPoint(x: 147, y: 157))
    XCTAssertEqual(stashCount, 1)
    XCTAssertEqual(primaryTapCount, 0, "Clicking stash-to-shelf button must NOT trigger card primaryTap")

    // Selection checkbox (top-leading padding top 9, leading 8, 22×22): midX=19, midY=158
    try click(at: NSPoint(x: 19, y: 158))
    XCTAssertEqual(toggleSelectCount, 1)
    XCTAssertEqual(primaryTapCount, 0, "Clicking selection checkbox must NOT trigger card primaryTap/copy")

    // Card body center MUST trigger primaryTap
    try click(at: NSPoint(x: 120, y: 80))
    XCTAssertEqual(primaryTapCount, 1, "Clicking card surface should trigger primaryTap")
  }

  func testToggleSelectionSelectsOnlyClickedItemAndImageClipCanMaterializeForEditor() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotTests-ClipEditor-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbManager = try DatabaseManager.openDatabase(at: tempDir.appendingPathComponent("test.db"))
    let payloads = ClipPayloadStore(rootURL: tempDir.appendingPathComponent("payloads", isDirectory: true))
    let store = ClipLibraryStore(dbPool: dbManager.dbPool, payloads: payloads)
    let captures = CaptureHistoryStore(databasePoolProvider: { dbManager.dbPool })
    Self.retainedCaptureStores.append(captures)
    let vm = ClipboardPanelViewModel(store: store, captures: captures, monitor: ClipboardMonitor.shared)
    Self.retainedStores.append(store)
    Self.retainedViewModels.append(vm)

    let now = Date()
    _ = store.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("One".utf8))]],
        plainText: "One",
        fileURLs: [],
        hasImageData: false,
        hasRichText: false,
        imageSize: nil,
        sourceAppBundleID: nil,
        sourceAppName: nil
      ),
      now: now
    )
    let rep = try XCTUnwrap(
      NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 32,
        pixelsHigh: 24,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      )
    )
    let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    let imgClip = try XCTUnwrap(
      store.ingest(
        ClipboardSnapshot(
          items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngData)]],
          plainText: nil,
          fileURLs: [],
          hasImageData: true,
          hasRichText: false,
          imageSize: CGSize(width: 32, height: 24),
          sourceAppBundleID: nil,
          sourceAppName: nil
        ),
        now: now.addingTimeInterval(2)
      )
    )

    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    XCTAssertEqual(vm.flatItems.count, 2)
    vm.focusedID = vm.flatItems[0].id

    // 点击第二张卡片的复选框时只应选中第二张，不应连带把第一张默认焦点项勾进多选
    vm.toggleSelection(vm.flatItems[1])
    XCTAssertEqual(vm.selectedIDs, [vm.flatItems[1].id])

    // 外部复制的图片 Clip 支持打开编辑器并物化 PNG
    XCTAssertTrue(vm.canOpenInEditor(.clip(imgClip)))
    let editorURL = try XCTUnwrap(payloads.materializeEditorImageURL(id: imgClip.id, fallbackFileURL: nil))
    XCTAssertTrue(FileManager.default.fileExists(atPath: editorURL.path))
  }

  func testDeleteImmediatelyUpdatesSidebarCategoryCountsForClipsAndCaptures() async throws {
    let shotURL = directory.appendingPathComponent("shot.png")
    try Data("png".utf8).write(to: shotURL)
    let capture = CaptureHistoryRecord(
      id: UUID(),
      filePath: shotURL.path,
      fileName: shotURL.lastPathComponent,
      captureType: .screenshot,
      fileSize: 3,
      capturedAt: Date().addingTimeInterval(2),
      width: 100,
      height: 100,
      duration: nil,
      thumbnailPath: nil,
      isDeleted: false
    )
    captures.add(capture)
    captures.refreshRecords()

    let textClip = try XCTUnwrap(store.ingest(makeTextSnapshot("Note-\(UUID().uuidString)"), now: Date()))
    await waitForFeedCount(2)

    XCTAssertEqual(viewModel.categoryCounts[.all], 2)
    XCTAssertEqual(viewModel.categoryCounts[.captures], 1)
    XCTAssertEqual(viewModel.categoryCounts[.image], 1)
    XCTAssertEqual(viewModel.categoryCounts[.text], 1)

    let textItem = try XCTUnwrap(viewModel.flatItems.first { $0.id == textClip.id })
    viewModel.requestDelete(textItem)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertEqual(viewModel.categoryCounts[.all], 1)
    XCTAssertNil(viewModel.categoryCounts[.text])
    XCTAssertEqual(viewModel.categoryCounts[.captures], 1)

    let captureItem = try XCTUnwrap(viewModel.flatItems.first { $0.id == capture.id })
    viewModel.requestDelete(captureItem)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertNil(viewModel.categoryCounts[.all])
    XCTAssertNil(viewModel.categoryCounts[.captures])
    XCTAssertNil(viewModel.categoryCounts[.image])
  }

  func testReconcileDeletedFilesRemovesMissingDiskItemsAndPreservesInAppPayloads() async throws {
    let existingFileURL = directory.appendingPathComponent("kept.txt")
    let missingFileURL = directory.appendingPathComponent("deleted.mp4")
    let existingShotURL = directory.appendingPathComponent("kept-shot.png")
    let missingShotURL = directory.appendingPathComponent("deleted-shot.png")
    try Data("kept".utf8).write(to: existingFileURL)
    try Data("video".utf8).write(to: missingFileURL)
    try Data("img".utf8).write(to: existingShotURL)
    try Data("img".utf8).write(to: missingShotURL)

    let fileSnap: (URL) -> ClipboardSnapshot = { url in
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(url.absoluteString.utf8))]],
        plainText: nil,
        fileURLs: [url],
        hasImageData: false,
        hasRichText: false,
        imageSize: nil,
        sourceAppBundleID: "com.apple.finder",
        sourceAppName: "Finder"
      )
    }

    let keptFileClip = try XCTUnwrap(store.ingest(fileSnap(existingFileURL), now: Date()))
    let deletedFileClip = try XCTUnwrap(store.ingest(fileSnap(missingFileURL), now: Date().addingTimeInterval(1)))
    let textClip = try XCTUnwrap(store.ingest(makeTextSnapshot("Always kept text-\(UUID().uuidString)"), now: Date().addingTimeInterval(2)))

    let keptCapture = CaptureHistoryRecord(
      id: UUID(), filePath: existingShotURL.path, fileName: existingShotURL.lastPathComponent,
      captureType: .screenshot, fileSize: 3, capturedAt: Date().addingTimeInterval(3),
      width: 10, height: 10, duration: nil, thumbnailPath: nil, isDeleted: false
    )
    let missingCapture = CaptureHistoryRecord(
      id: UUID(), filePath: missingShotURL.path, fileName: missingShotURL.lastPathComponent,
      captureType: .screenshot, fileSize: 3, capturedAt: Date().addingTimeInterval(4),
      width: 10, height: 10, duration: nil, thumbnailPath: nil, isDeleted: false
    )
    captures.add(keptCapture)
    captures.add(missingCapture)
    captures.refreshRecords()
    await waitForFeedCount(5)
    XCTAssertEqual(viewModel.categoryCounts[.all], 5)

    // Delete one capture and one file directly from disk
    try FileManager.default.removeItem(at: missingShotURL)
    try FileManager.default.removeItem(at: missingFileURL)

    // 磁盘扫描在后台执行，等删除落回主线程
    viewModel.reconcileDeletedFiles()
    for _ in 0..<40 where viewModel.flatItems.count != 3 {
      try? await Task.sleep(nanoseconds: 25_000_000)
    }

    XCTAssertEqual(viewModel.categoryCounts[.all], 3)
    XCTAssertEqual(viewModel.categoryCounts[.captures], 1)
    XCTAssertEqual(viewModel.categoryCounts[.file], 1)
    XCTAssertEqual(viewModel.categoryCounts[.text], 1)
    XCTAssertNil(viewModel.categoryCounts[.video])
    XCTAssertTrue(viewModel.flatItems.contains { $0.id == keptFileClip.id })
    XCTAssertTrue(viewModel.flatItems.contains { $0.id == textClip.id })
    XCTAssertTrue(viewModel.flatItems.contains { $0.id == keptCapture.id })
    XCTAssertFalse(try store.fetchRecords().contains { $0.id == deletedFileClip.id })
    XCTAssertFalse(captures.records.contains { $0.id == missingCapture.id })
  }

  func testMultiFileClipAndMultiSelectionPreserveAllFileURLsAndOrderInDragPayload() async throws {
    let mp4URL = directory.appendingPathComponent("demo.mp4")
    let pdfURL = directory.appendingPathComponent("spec.pdf")
    let zipURL = directory.appendingPathComponent("archive.zip")
    try Data("mp4-bytes".utf8).write(to: mp4URL)
    try Data("pdf-bytes".utf8).write(to: pdfURL)
    try Data("zip-bytes".utf8).write(to: zipURL)

    let repA = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 28, pixelsHigh: 20,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let pngA = try XCTUnwrap(repA.representation(using: .png, properties: [:]))

    let repB = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 24,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let pngB = try XCTUnwrap(repB.representation(using: .png, properties: [:]))

    let t0 = Date()
    let olderImageClip = try XCTUnwrap(store.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngB)]],
        plainText: nil, fileURLs: [], hasImageData: true, hasRichText: false,
        imageSize: CGSize(width: 36, height: 24), sourceAppBundleID: nil, sourceAppName: nil
      ),
      now: t0
    ))
    let multiFileClip = try XCTUnwrap(store.ingest(
      ClipboardSnapshot(
        items: [
          [ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(mp4URL.absoluteString.utf8))],
          [ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(pdfURL.absoluteString.utf8))],
          [ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(zipURL.absoluteString.utf8))],
        ],
        plainText: nil,
        fileURLs: [mp4URL, pdfURL, zipURL],
        hasImageData: false,
        hasRichText: false,
        imageSize: nil,
        sourceAppBundleID: "com.apple.finder",
        sourceAppName: "Finder"
      ),
      now: t0.addingTimeInterval(1)
    ))
    let newerImageClip = try XCTUnwrap(store.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngA)]],
        plainText: nil, fileURLs: [], hasImageData: true, hasRichText: false,
        imageSize: CGSize(width: 28, height: 20), sourceAppBundleID: nil, sourceAppName: nil
      ),
      now: t0.addingTimeInterval(2)
    ))

    await waitForFeedCount(3)

    let multiFileItem = try XCTUnwrap(viewModel.flatItems.first { $0.id == multiFileClip.id })
    let resolvedMultiURLs = viewModel.resolvableFileURLs(for: multiFileItem)
    XCTAssertEqual(resolvedMultiURLs, [mp4URL, pdfURL, zipURL])

    guard case .files(let singleDragEntries) = viewModel.dragPayload(startingFrom: multiFileItem) else {
      return XCTFail("Expected .files drag payload for multi-file clip")
    }
    XCTAssertEqual(singleDragEntries.map(\.url), [mp4URL, pdfURL, zipURL])

    // Multi-select all 3 items (visual feed order: newerImageClip -> multiFileClip -> olderImageClip)
    viewModel.selectedIDs = [newerImageClip.id, multiFileClip.id, olderImageClip.id]
    guard case .files(let combinedEntries) = viewModel.dragPayload(startingFrom: multiFileItem) else {
      return XCTFail("Expected combined .files drag payload for multi-selected clips")
    }
    XCTAssertEqual(combinedEntries.count, 5)
    XCTAssertEqual(Array(combinedEntries.map(\.url)[1...3]), [mp4URL, pdfURL, zipURL])
    XCTAssertTrue(combinedEntries[0].url.lastPathComponent.hasPrefix("Rockshot_Clip_"))
    XCTAssertTrue(combinedEntries[4].url.lastPathComponent.hasPrefix("Rockshot_Clip_"))
    XCTAssertNotEqual(combinedEntries[0].url.lastPathComponent, combinedEntries[4].url.lastPathComponent)
  }

  func testRevealMaterializesBitmapImageAndClosesPanelOnlyWhenUnpinned() async throws {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 24,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    let imgClip = try XCTUnwrap(store.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngData)]],
        plainText: nil, fileURLs: [], hasImageData: true, hasRichText: false,
        imageSize: CGSize(width: 32, height: 24), sourceAppBundleID: "com.apple.Safari", sourceAppName: "Safari"
      )
    ))
    let txtClip = try XCTUnwrap(store.ingest(makeTextSnapshot("Plain text-\(UUID().uuidString)")))
    await waitForFeedCount(2)

    let imageItem = try XCTUnwrap(viewModel.flatItems.first { $0.id == imgClip.id })
    let textItem = try XCTUnwrap(viewModel.flatItems.first { $0.id == txtClip.id })

    XCTAssertTrue(viewModel.canRevealInFinder(imageItem))
    XCTAssertFalse(viewModel.canRevealInFinder(textItem))

    var eventOrder: [String] = []
    var revealedURLs: [URL] = []
    let closeSub = viewModel.closeRequests.sink {
      eventOrder.append("close")
    }
    defer { closeSub.cancel() }

    viewModel.fileRevealer = { urls in
      eventOrder.append("reveal")
      revealedURLs = urls
    }

    // 1. Unpinned panel: closeRequests MUST fire BEFORE fileRevealer so the floating panel never covers Finder
    viewModel.isPinned = false
    viewModel.reveal(imageItem)
    XCTAssertEqual(eventOrder, ["close", "reveal"])
    XCTAssertEqual(revealedURLs.count, 1)
    let materializedURL = try XCTUnwrap(revealedURLs.first)
    XCTAssertTrue(FileManager.default.fileExists(atPath: materializedURL.path))
    XCTAssertTrue(materializedURL.lastPathComponent.hasPrefix("Rockshot_Clip_"))

    // 2. Pinned panel: closeRequests MUST NOT fire, fileRevealer still receives the materialized URL
    eventOrder.removeAll()
    revealedURLs.removeAll()
    viewModel.isPinned = true
    viewModel.reveal(imageItem)
    XCTAssertEqual(eventOrder, ["reveal"])
    XCTAssertEqual(revealedURLs, [materializedURL])
  }

  func testPointerTrackerSingleHoverScrollSuppressionAndWhitespaceDisplayMeta() async throws {
    let legacyWhitespace = ClipRecord(
      id: UUID(),
      kind: .text,
      title: "",
      plainText: "\n\n",
      ocrText: nil,
      contentHash: "legacy-whitespace-hash",
      sourceAppBundleID: "com.apple.Terminal",
      sourceAppName: "Terminal",
      createdAt: Date(),
      lastUsedAt: Date(),
      useCount: 0,
      isFavorite: false,
      tagsStorage: "",
      byteSize: 2,
      imageWidth: nil,
      imageHeight: nil,
      filePaths: nil
    )
    let meta = ClipDisplayMeta.build(for: .clip(legacyWhitespace))
    XCTAssertTrue(meta.isWhitespaceOnly)
    XCTAssertFalse(meta.singleLineTitle.isEmpty)
    XCTAssertTrue(meta.singleLineTitle.contains("2"))

    let now = Date()
    let r1 = try XCTUnwrap(store.ingest(makeTextSnapshot("RowAlpha"), now: now))
    let r2 = try XCTUnwrap(store.ingest(makeTextSnapshot("RowBeta"), now: now.addingTimeInterval(1)))
    await waitForFeedCount(2)
    viewModel.layout = .list

    let window = NSPanel(
      contentRect: NSRect(x: 80, y: 80, width: 880, height: 600),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: ClipboardPanelView(viewModel: viewModel))
    host.frame = NSRect(x: 0, y: 0, width: 880, height: 600)
    window.contentView = host
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    host.layoutSubtreeIfNeeded()
    defer {
      window.contentView = nil
      window.orderOut(nil)
      window.close()
    }

    let rectNewest = try XCTUnwrap(viewModel.pointerTracker.windowRect(for: r2.id, in: window))
    let rectOlder = try XCTUnwrap(viewModel.pointerTracker.windowRect(for: r1.id, in: window))

    let ptNewest = NSPoint(x: rectNewest.midX, y: rectNewest.midY)
    let ptOlder = NSPoint(x: rectOlder.midX, y: rectOlder.midY)

    viewModel.pointerTracker.updateHover(at: ptNewest, in: window)
    XCTAssertEqual(viewModel.pointerTracker.hoveredID, r2.id)

    viewModel.pointerTracker.updateHover(at: ptOlder, in: window)
    XCTAssertEqual(viewModel.pointerTracker.hoveredID, r1.id)

    // Scroll wheel immediately clears hover and suppresses hover churn until scrolling settles
    viewModel.pointerTracker.handleScrollWheel(in: window)
    XCTAssertNil(viewModel.pointerTracker.hoveredID)
    XCTAssertTrue(viewModel.pointerTracker.isScrolling)
    viewModel.pointerTracker.updateHover(at: ptNewest, in: window)
    XCTAssertNil(viewModel.pointerTracker.hoveredID)

    viewModel.pointerTracker.clearHover()
    XCTAssertFalse(viewModel.pointerTracker.isScrolling)
  }

  func testShowListInspectorDefaultAndSplitInspectorMountAndAutoCollapse() async throws {
    let isolatedSuite = "RockshotTests-InspectorDefaults-\(UUID().uuidString)"
    let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: isolatedSuite))
    defer { isolatedDefaults.removePersistentDomain(forName: isolatedSuite) }

    ClipboardLibraryPreferences.registerDefaults(isolatedDefaults)
    XCTAssertEqual(isolatedDefaults.object(forKey: PreferencesKeys.clipboardLibraryShowListInspector) as? Bool, true)
    XCTAssertTrue(ClipboardLibraryPreferences.showListInspector(isolatedDefaults))
    XCTAssertFalse(L10n.ClipboardLibrary.toggleInspector.isEmpty)

    let originalInspectorPref = UserDefaults.standard.object(forKey: PreferencesKeys.clipboardLibraryShowListInspector)
    UserDefaults.standard.set(true, forKey: PreferencesKeys.clipboardLibraryShowListInspector)
    defer {
      if let originalInspectorPref {
        UserDefaults.standard.set(originalInspectorPref, forKey: PreferencesKeys.clipboardLibraryShowListInspector)
      } else {
        UserDefaults.standard.removeObject(forKey: PreferencesKeys.clipboardLibraryShowListInspector)
      }
    }

    let now = Date()
    let colorClip = try XCTUnwrap(store.ingest(makeTextSnapshot("#3B82F6"), now: now))
    let textClip = try XCTUnwrap(store.ingest(makeTextSnapshot("Split Inspector Text-\(UUID().uuidString)"), now: now.addingTimeInterval(1)))
    await waitForFeedCount(2)
    viewModel.layout = .list
    viewModel.focusedID = colorClip.id

    let colorMeta = viewModel.displayMeta(for: try XCTUnwrap(viewModel.item(for: colorClip.id)))
    XCTAssertEqual(colorMeta.parsedColor?.rgbCaption, "rgb(59, 130, 246)")
    let hints = viewModel.contextualShortcutsSummary
    XCTAssertLessThanOrEqual(hints.count, 5)
    XCTAssertTrue(hints.contains { $0.key == "⌘⇧E" && $0.label == "中转架" })

    let window = NSPanel(
      contentRect: NSRect(x: 80, y: 80, width: 880, height: 600),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: ClipboardPanelView(viewModel: viewModel))
    host.frame = NSRect(x: 0, y: 0, width: 880, height: 600)
    window.contentView = host
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    host.layoutSubtreeIfNeeded()
    defer {
      window.contentView = nil
      window.orderOut(nil)
      window.close()
    }

    // At 880pt width (content well ~691.5pt >= 520pt), split inspector (276pt) reserves the right pane,
    // leaving the master list feedScrollView at ~415pt wide.
    let feedSV = try XCTUnwrap(viewModel.pointerTracker.feedScrollView)
    XCTAssertEqual(feedSV.frame.width, 415, accuracy: 8, "Expected master list scroll view width ~415pt alongside 276pt split inspector")
    XCTAssertNotNil(viewModel.pointerTracker.windowRect(for: textClip.id, in: window))

    // Toggling showListInspector off at 880pt expands master list to full content well width (~691.5pt).
    UserDefaults.standard.set(false, forKey: PreferencesKeys.clipboardLibraryShowListInspector)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    host.layoutSubtreeIfNeeded()
    let expandedFeedSV = try XCTUnwrap(viewModel.pointerTracker.feedScrollView)
    XCTAssertEqual(expandedFeedSV.frame.width, 691.5, accuracy: 8, "Expected master list to expand to full content well when inspector toggled off")

    // Toggling showListInspector back on and narrowing panel to 640pt (content well ~451.5pt < 520pt) auto-collapses the split inspector.
    UserDefaults.standard.set(true, forKey: PreferencesKeys.clipboardLibraryShowListInspector)
    window.setFrame(NSRect(x: 80, y: 80, width: 640, height: 480), display: true)
    host.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    host.layoutSubtreeIfNeeded()

    let narrowFeedSV = try XCTUnwrap(viewModel.pointerTracker.feedScrollView)
    XCTAssertEqual(narrowFeedSV.frame.width, 451.5, accuracy: 8, "Expected split inspector to auto-collapse when content well < 520pt")
  }

  func testFrequentCategoryFiltersAndSortsByUseCountDescending() async throws {
    let now = Date()
    let once = try XCTUnwrap(store.ingest(makeTextSnapshot("Used once-\(UUID().uuidString)"), now: now))
    let twice = try XCTUnwrap(store.ingest(makeTextSnapshot("Used twice-\(UUID().uuidString)"), now: now.addingTimeInterval(1)))
    let fiveTimes = try XCTUnwrap(store.ingest(makeTextSnapshot("Used five-\(UUID().uuidString)"), now: now.addingTimeInterval(2)))

    // Duplicate ingest increments useCount (twice -> useCount 1, fiveTimes -> useCount 4)
    _ = store.ingest(makeTextSnapshot(twice.plainText ?? ""), now: now.addingTimeInterval(10))
    for step in 1...4 {
      _ = store.ingest(makeTextSnapshot(fiveTimes.plainText ?? ""), now: now.addingTimeInterval(Double(10 + step)))
    }
    await waitForFeedCount(3)

    XCTAssertEqual(viewModel.categoryCounts[.frequent], 2)
    XCTAssertTrue(viewModel.visibleCategories.contains(.frequent))

    viewModel.category = .frequent
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertEqual(viewModel.flatItems.map(\.id), [fiveTimes.id, twice.id])
    XCTAssertFalse(viewModel.flatItems.contains { $0.id == once.id })
    XCTAssertEqual(viewModel.sections.count, 1)
  }

  func testRealGridPanelHoverDeleteAndCopyAfterSwitchingToSmallCategory() async throws {
    let now = Date()
    for i in 0..<8 {
      _ = store.ingest(makeTextSnapshot("Ordinary note \(i)-\(UUID().uuidString)"), now: now.addingTimeInterval(Double(i)))
    }
    let code1 = try XCTUnwrap(store.ingest(
      makeTextSnapshot("func greet(_ name: String) -> String {\n  return \"Hello, \\(name)!\"\n}"),
      now: now.addingTimeInterval(20)
    ))
    let code2 = try XCTUnwrap(store.ingest(
      makeTextSnapshot("struct Point { let x: Int; let y: Int }"),
      now: now.addingTimeInterval(21)
    ))
    await waitForFeedCount(10)
    viewModel.layout = .grid

    let panel = ClipboardPanel(
      contentRect: NSRect(x: 80, y: 80, width: 880, height: 600),
      viewModel: viewModel
    )
    panel.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: ClipboardPanelView(viewModel: viewModel))
    host.frame = NSRect(x: 0, y: 0, width: 880, height: 600)
    panel.contentView = ClipboardPanelResizeHandles.container(wrapping: host, pointerTracker: viewModel.pointerTracker)
    panel.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    host.layoutSubtreeIfNeeded()
    defer {
      panel.contentView = nil
      panel.orderOut(nil)
      panel.close()
    }

    // Switch from All (10 items) to Code (2 items) — reproduces the short-viewport category switch.
    viewModel.category = .code
    RunLoop.main.run(until: Date().addingTimeInterval(0.10))
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))

    XCTAssertEqual(viewModel.flatItems.count, 2)
    let firstCardID = viewModel.flatItems[0].id
    let secondCardID = viewModel.flatItems[1].id
    XCTAssertTrue([code1.id, code2.id].contains(firstCardID))

    // Stale cells from .all must be pruned so they cannot shadow the 2 visible code cards.
    XCTAssertTrue(Set(viewModel.pointerTracker.mountedCells.keys).isSubset(of: Set([firstCardID, secondCardID])))

    let firstRect = try XCTUnwrap(
      viewModel.pointerTracker.windowRect(for: firstCardID, in: panel),
      "First code card must resolve a valid windowRect after category switch"
    )
    let centerPt = NSPoint(x: firstRect.midX, y: firstRect.midY)
    viewModel.pointerTracker.updateHover(at: centerPt, in: panel)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertEqual(
      viewModel.pointerTracker.hoveredID,
      firstCardID,
      "Hovering over code card after category switch must update hoveredID so action buttons mount"
    )

    // Click the trash button at top-right of the hovered card (NSWindow bottom-left origin: maxY - 21, maxX - 21)
    let trashPt = NSPoint(x: firstRect.maxX - 21, y: firstRect.maxY - 21)
    func sendClick(at pt: NSPoint) throws {
      let down = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: pt,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: 1,
        clickCount: 1,
        pressure: 1
      ))
      let up = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: pt,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: 2,
        clickCount: 1,
        pressure: 0
      ))
      panel.sendEvent(down)
      panel.sendEvent(up)
      RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }

    try sendClick(at: trashPt)
    XCTAssertEqual(viewModel.flatItems.map(\.id), [secondCardID], "Clicking hover trash button must delete the hovered card")

    // After deletion, the remaining second card shifted left into slot 0; its geometry MUST update so hover & click copy work.
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    let shiftedRect = try XCTUnwrap(viewModel.pointerTracker.windowRect(for: secondCardID, in: panel))
    let shiftedCenter = NSPoint(x: shiftedRect.midX, y: shiftedRect.midY)
    viewModel.pointerTracker.updateHover(at: shiftedCenter, in: panel)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertEqual(viewModel.pointerTracker.hoveredID, secondCardID, "Remaining card must remain hoverable after sibling deletion")

    try sendClick(at: shiftedCenter)
    XCTAssertEqual(viewModel.lastCopiedID, secondCardID, "Clicking remaining card body must copy and show feedback")
    XCTAssertEqual(viewModel.inspectorSync.lastCopiedID, secondCardID, "Inspector sync state must mirror copied item")
  }

  func testPreviewPayloadTruncatesMultiMegabytePlainTextAndStorePreservesFullCopy() async throws {
    let tailToken = "TAIL_TOKEN_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    let hugeText = String(repeating: "A", count: 80_000) + tailToken
    let record = try XCTUnwrap(store.ingest(makeTextSnapshot(hugeText), now: Date()))

    let payload = ClipPreviewView.makePreviewPayload(
      fullText: hugeText,
      byteSize: record.byteSize,
      prefersChinese: true
    )
    XCTAssertEqual(payload.displayText.unicodeScalars.count, ClipPreviewView.maxPreviewTextScalars)
    XCTAssertNotNil(payload.truncationNotice)
    XCTAssertEqual(store.fullPlainText(for: record.id), hugeText)
  }

  func testAsyncLongClipTailSearchMergesTruncatedClipOffMain() async throws {
    let tailToken = "uniqtail\(Int.random(in: 100_000...999_999))"
    let longText = String(repeating: "prefix ", count: 900) + " " + tailToken
    XCTAssertGreaterThan(longText.unicodeScalars.count, ClipRecord.inMemoryPlainTextMaxScalars)

    let record = try XCTUnwrap(store.ingest(makeTextSnapshot(longText), now: Date()))
    await waitForFeedCount(1)

    viewModel.queryText = tailToken
    // Wait past the 120ms debounce for the off-main SQLite tail match to merge back
    let deadline = Date().addingTimeInterval(1.5)
    while !viewModel.flatItems.contains(where: { $0.id == record.id }), Date() < deadline {
      try await Task.sleep(for: .milliseconds(40))
    }
    XCTAssertEqual(viewModel.flatItems.map(\.id), [record.id])
  }

  func testMagnifierSamplesExactPixelFromBackdropIOSurface() throws {
    let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
    let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    let ctx = try XCTUnwrap(CGContext(
      data: nil,
      width: 8,
      height: 8,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    ))
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [200.0 / 255.0, 90.0 / 255.0, 40.0 / 255.0, 1.0])!)
    ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let cgImage = try XCTUnwrap(ctx.makeImage())
    let surface = try XCTUnwrap(BackdropIOSurfaceBuilder.makeSurface(from: cgImage))
    XCTAssertNotNil(IOSurfaceCopyValue(surface, kIOSurfaceColorSpace))

    let rootLayer = CALayer()
    rootLayer.frame = CGRect(x: 0, y: 0, width: 8, height: 8)
    let magnifier = AreaSelectionMagnifier()
    magnifier.resetZoom(showByDefault: true)
    magnifier.update(
      at: CGPoint(x: 4, y: 4),
      bounds: CGRect(x: 0, y: 0, width: 8, height: 8),
      backdropImage: cgImage,
      backdropSurface: surface,
      contentsScale: 2.0,
      in: rootLayer
    )
    let sampled = try XCTUnwrap(magnifier.lastSampledColor)
    XCTAssertEqual(Int(sampled.red), 200, accuracy: 2)
    XCTAssertEqual(Int(sampled.green), 90, accuracy: 2)
    XCTAssertEqual(Int(sampled.blue), 40, accuracy: 2)
  }

  func testPasteFromSystemClipboardIngestsPromotesAndRejectsConcealed() throws {
    let pb = NSPasteboard(name: NSPasteboard.Name("RockshotTests.PanelPaste.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }

    pb.clearContents()
    pb.setString("Pasted manually into Rockshot", forType: .string)

    // Even while filtered on another category, manual paste switches to .all and focuses the new item
    viewModel.category = .favorites
    XCTAssertTrue(viewModel.pasteFromSystemClipboard(pasteboard: pb))
    XCTAssertEqual(viewModel.category, .all)
    XCTAssertEqual(store.records.count, 1)
    let firstID = try XCTUnwrap(store.records.first?.id)
    XCTAssertEqual(viewModel.focusedID, firstID)

    // Pasting the same content again promotes without duplicating
    XCTAssertTrue(viewModel.pasteFromSystemClipboard(pasteboard: pb))
    XCTAssertEqual(store.records.count, 1)
    XCTAssertEqual(viewModel.focusedID, firstID)

    // Concealed password items are rejected
    let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    pb.clearContents()
    pb.declareTypes([.string, concealedType], owner: nil)
    pb.setString("hidden-password", forType: .string)
    pb.setData(Data(), forType: concealedType)
    XCTAssertFalse(viewModel.pasteFromSystemClipboard(pasteboard: pb))
    XCTAssertEqual(store.records.count, 1)
  }
}
