/**
 * [INPUT]: 依赖 XCTest、AppKit、ImageIO 与 @testable import Rockshot 的 QuickAccessPinShelfModels、
 *          DropShelfIngestor、QuickAccessPinShelfController、DropShelfEdgeWakeMonitor 及 ClipboardPanelViewModel。
 * [OUTPUT]: 提供 DropShelfTests：覆盖未锁定拖出自动销毁与取消保留、锁定无限次复用与全锁/清理、Stack 合并拆分保序往返、
 *           零拷贝入架与异源沙盒容器隔离、位图/文本剪贴板物化、一键 ZIP 打包、转 PNG 及剪贴板面板一键放入中转架。
 * [POS]: 统一临时中转架（Plan A Unified Drop Shelf）的行为级单元测试集，全部使用隔离临时目录与独立 UserDefaults。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import ImageIO
import XCTest
@testable import Rockshot

@MainActor
final class DropShelfTests: XCTestCase {
  // Retain ObservableObjects for process lifetime to avoid macOS 15+ back-deployed XCTest deinit crash.
  private static var retainedObjects: [AnyObject] = []

  private var tempRoot: URL!
  private var suiteName: String!
  private var defaults: UserDefaults!
  private var ingestor: DropShelfIngestor!
  private var shelfStore: QuickAccessPinShelfStore!
  private var shelfController: QuickAccessPinShelfController!

  override func setUpWithError() throws {
    tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotDropShelfTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

    suiteName = "DropShelfTests-\(UUID().uuidString)"
    defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    ingestor = DropShelfIngestor(rootURL: tempRoot.appendingPathComponent("DropShelfRoot", isDirectory: true))
    shelfStore = QuickAccessPinShelfStore(defaults: defaults)
    Self.retainedObjects.append(shelfStore)
    shelfController = QuickAccessPinShelfController(store: shelfStore, ingestor: ingestor, managesWindow: false)
  }

  override func tearDownWithError() throws {
    if let suiteName {
      defaults?.removePersistentDomain(forName: suiteName)
    }
    if let tempRoot {
      try? FileManager.default.removeItem(at: tempRoot)
    }
  }

  // ==========================================================================
  // MARK: - 1. 未锁定条目拖出成功自动消耗并清理磁盘，取消拖拽原样保留
  // ==========================================================================

  func testUnlockedStashedItemAutoConsumesOnSuccessfulDragAndSurvivesCancelledDrag() throws {
    XCTAssertFalse(shelfStore.defaultLockNewItems)
    XCTAssertTrue(shelfController.stashText("Temporary note for WeChat", suggestedTitle: "Note"))
    XCTAssertEqual(shelfStore.count, 1)

    let item = try XCTUnwrap(shelfStore.items.first)
    XCTAssertFalse(item.isLocked)
    let ownedDir = try XCTUnwrap(item.ownsMaterializedDirectory)
    XCTAssertTrue(FileManager.default.fileExists(atPath: ownedDir.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: item.primaryURL.path))

    // Cancelled external drag (`succeeded == false`): item & materialized folder stay intact.
    shelfController.handleDragOutCompleted(items: [item], succeeded: false)
    XCTAssertEqual(shelfStore.count, 1)
    XCTAssertTrue(FileManager.default.fileExists(atPath: ownedDir.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: item.primaryURL.path))

    // Successful external drag (`succeeded == true`): unlocked item auto-consumes & deletes directory.
    shelfController.handleDragOutCompleted(items: [item], succeeded: true)
    XCTAssertTrue(shelfStore.isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: ownedDir.path))
  }

  // ==========================================================================
  // MARK: - 2. 锁定条目跨连续拖出常驻复用、全量锁定切换与仅清未锁定项
  // ==========================================================================

  func testLockedStashedItemPersistsAcrossRepeatedDragsAndToggleLockAllAndRemoveUnlocked() throws {
    XCTAssertTrue(shelfController.stashText("Reusable signature", suggestedTitle: "Signature"))
    let reusableID = try XCTUnwrap(shelfStore.items.first?.id)
    shelfController.toggleLock(id: reusableID)

    let lockedItem = try XCTUnwrap(shelfStore.items.first(where: { $0.id == reusableID }))
    XCTAssertTrue(lockedItem.isLocked)
    let lockedDir = try XCTUnwrap(lockedItem.ownsMaterializedDirectory)

    // 3 consecutive successful external drags keep the locked item and its file on disk.
    for _ in 0..<3 {
      shelfController.handleDragOutCompleted(items: [lockedItem], succeeded: true)
      XCTAssertEqual(shelfStore.count, 1)
      XCTAssertTrue(FileManager.default.fileExists(atPath: lockedItem.primaryURL.path))
      XCTAssertTrue(FileManager.default.fileExists(atPath: lockedDir.path))
    }

    // Add an unlocked stashed item and a tucked desktop pin (`isLocked == true` by default).
    XCTAssertTrue(shelfController.stashText("One-shot snippet"))
    let unlockedItem = try XCTUnwrap(shelfStore.items.first(where: { !$0.isLocked }))
    let unlockedDir = try XCTUnwrap(unlockedItem.ownsMaterializedDirectory)

    let pinImg = makeSolidImage(width: 48, height: 36, color: .systemBlue)
    let tuckedPin = QuickAccessPinShelfItem(
      id: UUID(),
      url: tempRoot.appendingPathComponent("pin.png"),
      displayImage: pinImg,
      cleanImage: pinImg,
      thumbnail: pinImg,
      isBeautifyEnabled: false,
      tuckedAt: Date()
    )
    XCTAssertTrue(tuckedPin.isTuckedPin)
    XCTAssertTrue(tuckedPin.isLocked)
    shelfStore.upsert(tuckedPin)
    XCTAssertEqual(shelfStore.count, 3)

    // `clearUnlocked()` removes only unlocked stashed items, sparing locked items & tucked pins.
    shelfController.clearUnlocked()
    XCTAssertEqual(shelfStore.count, 2)
    XCTAssertFalse(FileManager.default.fileExists(atPath: unlockedDir.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: lockedDir.path))
    XCTAssertTrue(shelfStore.items.contains(where: { $0.id == reusableID }))
    XCTAssertTrue(shelfStore.items.contains(where: { $0.id == tuckedPin.id }))

    // Add another unlocked item -> `toggleLock(applyToAll: true)` locks all, then unlocks all.
    XCTAssertTrue(shelfController.stashText("Batch toggle target"))
    XCTAssertTrue(shelfStore.hasUnlockedItems)
    shelfStore.toggleLock(id: reusableID, applyToAll: true)
    XCTAssertTrue(shelfStore.items.allSatisfy(\.isLocked))

    shelfStore.toggleLock(id: reusableID, applyToAll: true)
    XCTAssertTrue(shelfStore.items.allSatisfy { !$0.isLocked })

    // Even when unlocked via applyToAll, `removeUnlockedItems()` spares tucked desktop pins.
    let removed = shelfStore.removeUnlockedItems()
    XCTAssertEqual(removed.count, 2)
    XCTAssertEqual(shelfStore.items.map(\.id), [tuckedPin.id])
  }

  // ==========================================================================
  // MARK: - 3. Stack 合并与拆分往返保持精确顺序与有效磁盘 URL
  // ==========================================================================

  func testStackMergeAndSplitRoundTripPreservesExactFileOrderAndValidURLs() throws {
    let pdfURL = tempRoot.appendingPathComponent("alpha.pdf")
    let pngURL = tempRoot.appendingPathComponent("gamma.png")
    try Data("%PDF-1.4 mock".utf8).write(to: pdfURL)
    try makePNGData(width: 40, height: 30, color: .systemGreen).write(to: pngURL)

    let itemA = try XCTUnwrap(ingestor.ingestFileURLs([pdfURL], isLocked: false).first)
    let itemB = try XCTUnwrap(ingestor.ingestText("Middle materialized snippet", isLocked: true).first)
    let itemC = try XCTUnwrap(ingestor.ingestFileURLs([pngURL], isLocked: false).first)
    let originalBDir = try XCTUnwrap(itemB.ownsMaterializedDirectory)

    shelfStore.appendStashedItems([itemA, itemB, itemC], autoSelectBatch: false)
    // Select in custom order: C -> B -> A
    shelfStore.handleSelection(id: itemC.id)
    shelfStore.handleSelection(id: itemB.id)
    shelfStore.handleSelection(id: itemA.id)

    shelfController.mergeSelectedIntoStack()
    XCTAssertEqual(shelfStore.count, 1)

    let stack = try XCTUnwrap(shelfStore.items.first)
    XCTAssertTrue(stack.isFileStack)
    XCTAssertTrue(stack.isLocked, "Merged stack inherits lock when any member was locked")
    XCTAssertEqual(stack.fileCount, 3)
    XCTAssertEqual(stack.urls[0].standardizedFileURL, pngURL.standardizedFileURL)
    XCTAssertEqual(stack.urls[2].standardizedFileURL, pdfURL.standardizedFileURL)
    XCTAssertTrue(stack.urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    XCTAssertEqual(try String(contentsOf: stack.urls[1], encoding: .utf8), "Middle materialized snippet")
    XCTAssertFalse(FileManager.default.fileExists(atPath: originalBDir.path))
    let stackDir = try XCTUnwrap(stack.ownsMaterializedDirectory)

    // Split stack back into 3 individual items in-place.
    shelfController.splitStack(id: stack.id)
    XCTAssertEqual(shelfStore.count, 3)
    XCTAssertFalse(FileManager.default.fileExists(atPath: stackDir.path))

    let splitURLs = shelfStore.items.map(\.primaryURL)
    XCTAssertEqual(splitURLs[0].standardizedFileURL, pngURL.standardizedFileURL)
    XCTAssertEqual(splitURLs[2].standardizedFileURL, pdfURL.standardizedFileURL)
    XCTAssertNil(shelfStore.items[0].ownsMaterializedDirectory)
    XCTAssertNotNil(shelfStore.items[1].ownsMaterializedDirectory)
    XCTAssertNil(shelfStore.items[2].ownsMaterializedDirectory)
    XCTAssertTrue(splitURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    XCTAssertEqual(try String(contentsOf: splitURLs[1], encoding: .utf8), "Middle materialized snippet")
  }

  // ==========================================================================
  // MARK: - 4. 零拷贝入架、异源容器隔离、Pasteboard 物化、ZIP 与转 PNG
  // ==========================================================================

  func testIngestorZeroCopyForeignContainerIsolationPasteboardMaterializationZipAndPNGConversion() throws {
    // 4a. Zero-copy local file ingest (.pdf & .mp4)
    let localDir = tempRoot.appendingPathComponent("UserFiles", isDirectory: true)
    try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
    let pdfURL = localDir.appendingPathComponent("contract.pdf")
    let mp4URL = localDir.appendingPathComponent("demo.mp4")
    try Data("%PDF-1.7 sample".utf8).write(to: pdfURL)
    try Data("ftypisom-mock-mp4".utf8).write(to: mp4URL)

    let fileBoard = NSPasteboard.withUniqueName()
    defer { fileBoard.releaseGlobally() }
    fileBoard.clearContents()
    XCTAssertTrue(fileBoard.writeObjects([pdfURL as NSURL, mp4URL as NSURL]))
    XCTAssertTrue(DropShelfIngestor.canAccept(pasteboard: fileBoard))

    let localItems = ingestor.ingest(from: fileBoard, isLocked: false)
    XCTAssertEqual(localItems.count, 2)
    XCTAssertEqual(localItems[0].primaryURL.standardizedFileURL, pdfURL.standardizedFileURL)
    XCTAssertEqual(localItems[1].primaryURL.standardizedFileURL, mp4URL.standardizedFileURL)
    XCTAssertNil(localItems[0].ownsMaterializedDirectory)
    XCTAssertNil(localItems[1].ownsMaterializedDirectory)

    // 4b. Foreign App-Sandbox container isolation + automatic TIFF -> PNG transcoding for WeChat Moments
    let foreignWeChatDir = tempRoot
      .appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Temp", isDirectory: true)
    try FileManager.default.createDirectory(at: foreignWeChatDir, withIntermediateDirectories: true)
    let foreignTIFFURL = foreignWeChatDir.appendingPathComponent("moment_photo.tiff")
    try makeTIFFData(width: 64, height: 48, color: .systemOrange).write(to: foreignTIFFURL)

    let isolatedItems = ingestor.ingestFileURLs([foreignTIFFURL], isLocked: false)
    let isolatedItem = try XCTUnwrap(isolatedItems.first)
    XCTAssertNotNil(isolatedItem.ownsMaterializedDirectory)
    XCTAssertNotEqual(isolatedItem.primaryURL.standardizedFileURL, foreignTIFFURL.standardizedFileURL)
    XCTAssertEqual(isolatedItem.primaryURL.pathExtension.lowercased(), "png")
    XCTAssertTrue(isolatedItem.isVisualPreview)
    let isolatedBytes = try Data(contentsOf: isolatedItem.primaryURL)
    XCTAssertTrue(isolatedBytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

    // 4c. Raw TIFF bitmap pasteboard materialization -> .png
    let bitmapBoard = NSPasteboard.withUniqueName()
    defer { bitmapBoard.releaseGlobally() }
    bitmapBoard.clearContents()
    bitmapBoard.setData(try makeTIFFData(width: 52, height: 40, color: .systemPurple), forType: .tiff)
    XCTAssertTrue(DropShelfIngestor.canAccept(pasteboard: bitmapBoard))

    let bitmapItem = try XCTUnwrap(ingestor.ingest(from: bitmapBoard, isLocked: false).first)
    XCTAssertEqual(bitmapItem.primaryURL.pathExtension.lowercased(), "png")
    XCTAssertTrue(bitmapItem.isVisualPreview)
    XCTAssertEqual(bitmapItem.subtitle, "52×40")
    XCTAssertTrue(try Data(contentsOf: bitmapItem.primaryURL).starts(with: [0x89, 0x50, 0x4E, 0x47]))

    // 4d. Plain text pasteboard materialization -> .txt
    let textBoard = NSPasteboard.withUniqueName()
    defer { textBoard.releaseGlobally() }
    textBoard.clearContents()
    textBoard.setString("Drop shelf text payload 2026", forType: .string)
    let textItem = try XCTUnwrap(ingestor.ingest(from: textBoard, isLocked: false).first)
    XCTAssertEqual(textItem.primaryURL.pathExtension.lowercased(), "txt")
    XCTAssertEqual(try String(contentsOf: textItem.primaryURL, encoding: .utf8), "Drop shelf text payload 2026")

    // 4e. 1-click ZIP archiving (`PK\x03\x04` magic bytes)
    let zipItem = try XCTUnwrap(ingestor.createZipItem(from: [pdfURL, mp4URL], isLocked: false))
    XCTAssertEqual(zipItem.primaryURL.pathExtension.lowercased(), "zip")
    let zipData = try Data(contentsOf: zipItem.primaryURL)
    XCTAssertGreaterThan(zipData.count, 32)
    XCTAssertTrue(zipData.starts(with: [0x50, 0x4B, 0x03, 0x04]))

    // 4f. `convertImageToPNGItem` transcoding TIFF/WebP image to lossless PNG
    let localTIFF = localDir.appendingPathComponent("poster.tiff")
    try makeTIFFData(width: 80, height: 60, color: .systemRed).write(to: localTIFF)
    let sourceItem = try XCTUnwrap(ingestor.ingestFileURLs([localTIFF], isLocked: true).first)
    XCTAssertTrue(sourceItem.canConvertWebImageToPNG)

    let convertedPNG = try XCTUnwrap(ingestor.convertImageToPNGItem(from: localTIFF, isLocked: true))
    XCTAssertEqual(convertedPNG.primaryURL.pathExtension.lowercased(), "png")
    XCTAssertTrue(convertedPNG.isLocked)
    XCTAssertEqual(convertedPNG.subtitle, "80×60")
    let pngData = try Data(contentsOf: convertedPNG.primaryURL)
    XCTAssertTrue(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

    // 4g. Edge-wake receptor layout & multi-display seam suppression
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let visible = CGRect(x: 0, y: 40, width: 1440, height: 835)
    let receptorFrame = QuickAccessPinShelfLayout.panelFrame(
      itemCount: 0,
      isExpanded: false,
      anchorY: 500,
      screenFrame: screen,
      visibleFrame: visible
    )
    XCTAssertEqual(receptorFrame.size, QuickAccessPinShelfLayout.edgeWakeReceptorSize)
    XCTAssertEqual(receptorFrame.maxX, screen.maxX)
    XCTAssertTrue(
      DropShelfEdgeWakeMonitor.isNearExposedRightEdge(
        mouseLocation: CGPoint(x: 1425, y: 500),
        screenFrame: screen,
        otherScreenFrames: []
      )
    )
    XCTAssertFalse(
      DropShelfEdgeWakeMonitor.isNearExposedRightEdge(
        mouseLocation: CGPoint(x: 1425, y: 500),
        screenFrame: screen,
        otherScreenFrames: [CGRect(x: 1440, y: 0, width: 1440, height: 900)]
      )
    )
  }

  // ==========================================================================
  // MARK: - 5. 剪贴板面板一键放入中转架（图片 + 文本批量入架并自动顺序编号）
  // ==========================================================================

  func testClipboardPanelViewModelAddToDropShelfStashesImageAndTextClips() async throws {
    let clipDir = tempRoot.appendingPathComponent("ClipDB", isDirectory: true)
    try FileManager.default.createDirectory(at: clipDir, withIntermediateDirectories: true)

    let dbManager = try DatabaseManager.openDatabase(at: clipDir.appendingPathComponent("test.db"))
    let clipStore = ClipLibraryStore(
      dbPool: dbManager.dbPool,
      payloads: ClipPayloadStore(rootURL: clipDir.appendingPathComponent("payloads", isDirectory: true))
    )
    let captureStore = CaptureHistoryStore(databasePoolProvider: { [dbPool = dbManager.dbPool] in dbPool })
    captureStore.userDefaults = defaults
    let viewModel = ClipboardPanelViewModel(store: clipStore, captures: captureStore, monitor: .shared)
    Self.retainedObjects.append(clipStore)
    Self.retainedObjects.append(captureStore)
    Self.retainedObjects.append(viewModel)

    let pngBytes = try makePNGData(width: 44, height: 32, color: .systemTeal)
    let now = Date()
    let textClip = try XCTUnwrap(clipStore.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("Clip to shelf".utf8))]],
        plainText: "Clip to shelf",
        fileURLs: [],
        hasImageData: false,
        hasRichText: false,
        imageSize: nil,
        sourceAppBundleID: "com.apple.Notes",
        sourceAppName: "Notes"
      ),
      now: now
    ))
    let imageClip = try XCTUnwrap(clipStore.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngBytes)]],
        plainText: nil,
        fileURLs: [],
        hasImageData: true,
        hasRichText: false,
        imageSize: CGSize(width: 44, height: 32),
        sourceAppBundleID: "com.apple.Safari",
        sourceAppName: "Safari"
      ),
      now: now.addingTimeInterval(2)
    ))

    for _ in 0..<25 where viewModel.flatItems.count < 2 {
      try? await Task.sleep(nanoseconds: 25_000_000)
    }
    XCTAssertEqual(viewModel.flatItems.count, 2)

    var closeRequestCount = 0
    let closeCancellable = viewModel.closeRequests.sink { closeRequestCount += 1 }
    defer { closeCancellable.cancel() }

    viewModel.isPinned = false
    viewModel.selectedIDs = [imageClip.id, textClip.id]
    let added = viewModel.addToDropShelf(shelfController: shelfController, showToast: false)
    XCTAssertEqual(added, 2)
    XCTAssertEqual(shelfStore.count, 2)
    XCTAssertEqual(closeRequestCount, 0, "放入中转架后应保持剪贴板面板打开，方便连续放入其他条目")
    XCTAssertTrue(viewModel.selectedIDs.isEmpty, "Clipboard multi-selection clears after stashing")
    XCTAssertEqual(shelfStore.selectionNumber(for: shelfStore.items[0].id), 1)
    XCTAssertEqual(shelfStore.selectionNumber(for: shelfStore.items[1].id), 2)

    XCTAssertTrue(shelfStore.items[0].isSingleImageFile)
    XCTAssertTrue(FileManager.default.fileExists(atPath: shelfStore.items[0].primaryURL.path))
    XCTAssertEqual(shelfStore.items[1].primaryURL.pathExtension.lowercased(), "txt")
    XCTAssertEqual(try String(contentsOf: shelfStore.items[1].primaryURL, encoding: .utf8), "Clip to shelf")
  }

  // ==========================================================================
  // MARK: - 7. 拖动晃两下检测、原地浮岛、菜单栏 Dropzone 与文件夹支持
  // ==========================================================================

  func testDragShakeDetectorTriggersOnHorizontalShakeAndRespectsCooldown() {
    var detector = DragShakeDetector()
    let points: [(CGFloat, CGFloat, TimeInterval)] = [
      (500, 500, 0.00),
      (545, 502, 0.06),
      (495, 500, 0.12),
      (548, 501, 0.18),
      (492, 499, 0.24),
    ]
    var triggered = false
    for (x, y, t) in points {
      if detector.record(point: CGPoint(x: x, y: y), timestamp: t) {
        triggered = true
      }
    }
    XCTAssertTrue(triggered, "快速左右晃两下应触发中转浮岛")

    // 冷却期内（< 1.0s）再次快速晃动不得重复触发
    let cooldownPoints: [(CGFloat, CGFloat, TimeInterval)] = [
      (500, 500, 0.40),
      (550, 500, 0.46),
      (495, 500, 0.52),
      (555, 500, 0.58),
      (490, 500, 0.64),
    ]
    var triggeredDuringCooldown = false
    for (x, y, t) in cooldownPoints {
      if detector.record(point: CGPoint(x: x, y: y), timestamp: t) {
        triggeredDuringCooldown = true
      }
    }
    XCTAssertFalse(triggeredDuringCooldown, "冷却期内不应重复触发")
  }

  func testDragShakeDetectorIgnoresStraightDragAndTinyJitter() {
    var straight = DragShakeDetector()
    for step in 0..<20 {
      let fired = straight.record(
        point: CGPoint(x: CGFloat(100 + step * 35), y: CGFloat(300 + step * 10)),
        timestamp: Double(step) * 0.025
      )
      XCTAssertFalse(fired, "普通长距离直线拖动不应误触发晃动唤醒")
    }

    var jitter = DragShakeDetector()
    for step in 0..<16 {
      let x: CGFloat = step.isMultiple(of: 2) ? 500 : 508
      let fired = jitter.record(point: CGPoint(x: x, y: 500), timestamp: Double(step) * 0.025)
      XCTAssertFalse(fired, "小于最小折返幅度的微颤不应误触发")
    }
  }

  func testMenuBarDropzoneGeometryAndSlotHitTesting() {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
    let statusItemFrame = CGRect(x: 1180, y: 948, width: 26, height: 24)

    XCTAssertTrue(
      DropShelfEdgeWakeMonitor.isNearMenuBarDropzone(
        mouseLocation: CGPoint(x: 1140, y: 960),
        statusItemFrame: statusItemFrame,
        screenFrame: screen
      )
    )
    // 提前感应区：鼠标在菜单栏下方 ~60pt 即可呼出 Dropzone，无需顶到屏幕上沿触发多桌面
    XCTAssertTrue(
      DropShelfEdgeWakeMonitor.isNearMenuBarDropzone(
        mouseLocation: CGPoint(x: 1180, y: 900),
        statusItemFrame: statusItemFrame,
        screenFrame: screen
      )
    )
    XCTAssertFalse(
      DropShelfEdgeWakeMonitor.isNearMenuBarDropzone(
        mouseLocation: CGPoint(x: 500, y: 960),
        statusItemFrame: statusItemFrame,
        screenFrame: screen
      )
    )
    XCTAssertFalse(
      DropShelfEdgeWakeMonitor.isNearMenuBarDropzone(
        mouseLocation: CGPoint(x: 1190, y: 800),
        statusItemFrame: statusItemFrame,
        screenFrame: screen
      )
    )

    let panelFrame = DropShelfMenuBarDropzoneLayout.panelFrame(
      anchorRect: statusItemFrame,
      screenFrame: screen,
      visibleFrame: visible
    )
    XCTAssertTrue(visible.contains(panelFrame))

    let size = panelFrame.size
    // NSWindow 左下原点：上方命中主寄存框，下方命中 4 个核心动作格（标注 / 拼图 / 翻译 / 压缩）
    XCTAssertEqual(
      DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: CGPoint(x: size.width / 2, y: size.height - 40), in: size),
      .stash
    )
    XCTAssertEqual(
      DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: CGPoint(x: 40, y: 36), in: size),
      .annotate
    )
    XCTAssertEqual(
      DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: CGPoint(x: 130, y: 36), in: size),
      .collage
    )
    XCTAssertEqual(
      DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: CGPoint(x: 215, y: 36), in: size),
      .translate
    )
    XCTAssertEqual(
      DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: CGPoint(x: size.width - 40, y: 36), in: size),
      .compress
    )
    XCTAssertNil(
      DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: CGPoint(x: -10, y: 36), in: size)
    )
  }

  func testFloatingIslandSpawnsRightOfCursorFlipsNearEdgeAndSupportsFolderStashAndZip() throws {
    let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)

    // 拖文件直出右缘统一浮岛：右侧留出干净边距，接收态共享 4 大核心动作格分槽判定
    let rightEdgeIsland = DropShelfFloatingIslandLayout.rightSideReceptorFrame(anchorY: 450, visibleFrame: visible)
    XCTAssertEqual(rightEdgeIsland.size, DropShelfFloatingIslandLayout.receptorSize)
    XCTAssertEqual(rightEdgeIsland.maxX, visible.maxX - DropShelfFloatingIslandLayout.screenMargin)
    XCTAssertTrue(visible.contains(rightEdgeIsland))
    XCTAssertEqual(
      DropShelfFloatingIslandLayout.receptorSlot(
        atWindowPoint: CGPoint(x: rightEdgeIsland.width / 2, y: rightEdgeIsland.height - 40),
        in: rightEdgeIsland.size
      ),
      .stash
    )
    XCTAssertEqual(
      DropShelfFloatingIslandLayout.receptorSlot(
        atWindowPoint: CGPoint(x: rightEdgeIsland.width - 36, y: 36),
        in: rightEdgeIsland.size
      ),
      .compress
    )

    // 常规位置：应出现在光标右侧并保留间距，不遮挡正在拖动的文件
    let pointer = CGPoint(x: 600, y: 450)
    let rightSideFrame = DropShelfFloatingIslandLayout.receptorFrame(beside: pointer, visibleFrame: visible)
    XCTAssertEqual(rightSideFrame.minX, pointer.x + DropShelfFloatingIslandLayout.cursorHorizontalGap)
    XCTAssertEqual(rightSideFrame.midY, pointer.y, accuracy: 1)

    // 紧贴屏幕右缘：自动翻转到光标左侧且不超出可见区
    let nearRightPointer = CGPoint(x: 1380, y: 450)
    let flippedLeftFrame = DropShelfFloatingIslandLayout.receptorFrame(beside: nearRightPointer, visibleFrame: visible)
    XCTAssertLessThan(flippedLeftFrame.maxX, nearRightPointer.x)
    XCTAssertTrue(visible.contains(flippedLeftFrame))

    // 左下角边界裁剪与远距自动收起
    let cornerFrame = DropShelfFloatingIslandLayout.receptorFrame(
      centeredAt: CGPoint(x: 10, y: 10),
      visibleFrame: visible
    )
    XCTAssertGreaterThanOrEqual(cornerFrame.minX, visible.minX + DropShelfFloatingIslandLayout.screenMargin)
    XCTAssertGreaterThanOrEqual(cornerFrame.minY, visible.minY + DropShelfFloatingIslandLayout.screenMargin)
    XCTAssertFalse(
      DropShelfFloatingIslandLayout.shouldDismissReceptor(
        mouseLocation: CGPoint(x: cornerFrame.maxX + 120, y: cornerFrame.midY),
        panelFrame: cornerFrame
      )
    )
    XCTAssertTrue(
      DropShelfFloatingIslandLayout.shouldDismissReceptor(
        mouseLocation: CGPoint(x: cornerFrame.maxX + DropShelfFloatingIslandLayout.dismissOutwardDistance + 10, y: cornerFrame.midY),
        panelFrame: cornerFrame
      )
    )

    // 文件夹入架与 ZIP 打包
    let folder = tempRoot.appendingPathComponent("ProjectAssets", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let nestedFile = folder.appendingPathComponent("notes.txt")
    try Data("hello folder".utf8).write(to: nestedFile)

    let stashed = ingestor.ingestFileURLs([folder], groupAsStack: false, isLocked: false)
    XCTAssertEqual(stashed.count, 1)
    XCTAssertEqual(stashed[0].primaryURL.standardizedFileURL, folder.standardizedFileURL)
    XCTAssertEqual(stashed[0].subtitle, L10n.SuperPin.shelfFolderSubtitle)

    let zipItem = try XCTUnwrap(ingestor.createZipItem(from: [folder], isLocked: false))
    XCTAssertEqual(zipItem.primaryURL.pathExtension.lowercased(), "zip")
    XCTAssertTrue(FileManager.default.fileExists(atPath: zipItem.primaryURL.path))
  }

  func testPasteboardMultiFileIngestMatchesFinderNaturalOrder() throws {
    let dir = tempRoot.appendingPathComponent("FinderOrder", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let names = ["shot_10.png", "shot_2.png", "shot_1.png", "shot_3.png"]
    let pngBytes = try makePNGData(width: 24, height: 24, color: .systemBlue)
    let urls = try names.map { name -> URL in
      let url = dir.appendingPathComponent(name)
      try pngBytes.write(to: url)
      return url
    }

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    XCTAssertTrue(board.writeObjects(urls as [NSURL]))

    let count = shelfController.stashFromPasteboard(board, groupAsStack: false)
    XCTAssertEqual(count, 4)
    XCTAssertEqual(
      shelfStore.items.map(\.title),
      ["shot_1.png", "shot_2.png", "shot_3.png", "shot_10.png"],
      "拖入多个文件后中转站内应按 Finder 自然排序展示，而非拖拽剪贴板的乱序"
    )
    XCTAssertEqual(
      shelfStore.actionTargetItems.map(\.title),
      ["shot_1.png", "shot_2.png", "shot_3.png", "shot_10.png"],
      "自动编号与批量拖出顺序应与中转站顺序完全一致"
    )
  }

  func testRemoteUniversalClipboardIsSkippedWithoutBlockingMainThread() {
    let remoteBoard = NSPasteboard.withUniqueName()
    defer { remoteBoard.releaseGlobally() }
    remoteBoard.clearContents()

    let item = NSPasteboardItem()
    item.setString("iPhone Continuity Text", forType: .string)
    item.setData(Data([1]), forType: NSPasteboard.PasteboardType("com.apple.is-remote-clipboard"))
    XCTAssertTrue(remoteBoard.writeObjects([item]))

    XCTAssertFalse(DropShelfIngestor.canAccept(pasteboard: remoteBoard))
    XCTAssertNil(ClipboardSnapshotReader.read(from: remoteBoard, sourceApp: nil))
  }

  func testCreateZipItemAsyncArchivesDirectoryOffMainWithoutPipeHang() async throws {
    let folder = tempRoot.appendingPathComponent("BatchFolder", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for i in 0..<12 {
      let file = folder.appendingPathComponent("doc-\(i).txt")
      try Data(String(repeating: "rockshot-line-\(i)\n", count: 200).utf8).write(to: file)
    }

    let maybeZip = await ingestor.createZipItemAsync(from: [folder], isLocked: false)
    let zipItem = try XCTUnwrap(maybeZip)
    XCTAssertEqual(zipItem.primaryURL.pathExtension.lowercased(), "zip")
    XCTAssertTrue(FileManager.default.fileExists(atPath: zipItem.primaryURL.path))
  }

  // ==========================================================================
  // MARK: - Helpers
  // ==========================================================================

  private func makeSolidImage(width: Int, height: Int, color: NSColor) -> NSImage {
    let size = NSSize(width: width, height: height)
    return NSImage(size: size, flipped: false) { rect in
      color.setFill()
      rect.fill()
      return true
    }
  }

  private func makeBitmapRep(width: Int, height: Int, color: NSColor) throws -> NSBitmapImageRep {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: width,
      pixelsHigh: height,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  private func makePNGData(width: Int, height: Int, color: NSColor) throws -> Data {
    let rep = try makeBitmapRep(width: width, height: height, color: color)
    return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
  }

  private func makeTIFFData(width: Int, height: Int, color: NSColor) throws -> Data {
    let rep = try makeBitmapRep(width: width, height: height, color: color)
    return try XCTUnwrap(rep.representation(using: .tiff, properties: [:]))
  }
}
