//
//  ClipboardCapturePolicyTests.swift
//  RockshotTests
//
//  [INPUT]: ClipboardCapturePolicy、ClipboardLibraryPreferences、ClipboardSnapshotReader、ClipLibraryStore、ClipboardMonitor
//  [OUTPUT]: ClipboardCapturePolicyTests（收录模式、内容三开关、伴生图剥离、最小像素、单条上限、应用仅屏蔽图片、TIFF 去重、总配额淘汰、清理图片、定时暂停）
//  [POS]: 剪贴板准入守卫与存储瘦身的完整回归测试套件，使用独立临时目录与独立 UserDefaults suite，不碰用户数据。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import GRDB
import XCTest
@testable import Rockshot

@MainActor
final class ClipboardCapturePolicyTests: XCTestCase {
  private static var retainedStores: [ClipLibraryStore] = []
  private static var retainedMonitors: [ClipboardMonitor] = []

  private var directory: URL!
  private var suiteName: String!
  private var defaults: UserDefaults!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotTests_CaptureGuard_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    suiteName = "RockshotTests.CaptureGuard.\(UUID().uuidString)"
    defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    ClipboardLibraryPreferences.registerDefaults(defaults)
  }

  override func tearDownWithError() throws {
    if let suiteName {
      defaults?.removePersistentDomain(forName: suiteName)
    }
    defaults = nil
    try? FileManager.default.removeItem(at: directory)
  }

  // ============================================================
  // MARK: - Fixtures
  // ============================================================

  private func makeTextSnapshot(_ text: String, app: String? = "com.apple.Notes") -> ClipboardSnapshot {
    ClipboardSnapshot(
      items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]],
      plainText: text,
      fileURLs: [],
      hasImageData: false,
      hasRichText: false,
      imageSize: nil,
      sourceAppBundleID: app,
      sourceAppName: "Notes"
    )
  }

  private func makeImageSnapshot(
    width: Int = 120,
    height: Int = 80,
    byteCount: Int = 2048,
    app: String? = "com.tencent.xinWeChat"
  ) -> ClipboardSnapshot {
    let data = Data(repeating: 0xAB, count: byteCount)
    return ClipboardSnapshot(
      items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: data)]],
      plainText: nil,
      fileURLs: [],
      hasImageData: true,
      hasRichText: false,
      imageSize: CGSize(width: width, height: height),
      sourceAppBundleID: app,
      sourceAppName: "WeChat"
    )
  }

  private func makeFileSnapshot(path: String, app: String? = "com.apple.finder") -> ClipboardSnapshot {
    let url = URL(fileURLWithPath: path)
    return ClipboardSnapshot(
      items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(url.absoluteString.utf8))]],
      plainText: nil,
      fileURLs: [url],
      hasImageData: false,
      hasRichText: false,
      imageSize: nil,
      sourceAppBundleID: app,
      sourceAppName: "Finder"
    )
  }

  private func makePNGData(width: Int, height: Int) throws -> Data {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
  }

  // ============================================================
  // MARK: - Capture Modes & Content Switches
  // ============================================================

  func testLightModeKeepsTextAndRockshotWritesWhileSkippingExternalImagesAndFiles() {
    var rules = ClipboardCaptureRules()
    rules.mode = .light

    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeTextSnapshot("hello"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeImageSnapshot(), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeFileSnapshot(path: "/tmp/doc.pdf"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeFileSnapshot(path: "/tmp/pic.png"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))

    // Rockshot 主动写入始终放行
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeImageSnapshot(), isRockshotWrite: true, isLiveCollecting: false, rules: rules))
  }

  func testCollectOnlyModeRequiresLiveCollectUnlessRockshotWrite() {
    var rules = ClipboardCaptureRules()
    rules.mode = .collectOnly

    XCTAssertNil(ClipboardCapturePolicy.apply(makeTextSnapshot("note"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeTextSnapshot("note"), isRockshotWrite: false, isLiveCollecting: true, rules: rules))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeImageSnapshot(), isRockshotWrite: true, isLiveCollecting: false, rules: rules))
  }

  func testIndividualContentSwitches() {
    var noImages = ClipboardCaptureRules()
    noImages.captureImages = false
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeTextSnapshot("keep"), isRockshotWrite: false, isLiveCollecting: false, rules: noImages))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeImageSnapshot(), isRockshotWrite: false, isLiveCollecting: false, rules: noImages))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeFileSnapshot(path: "/tmp/archive.zip"), isRockshotWrite: false, isLiveCollecting: false, rules: noImages))

    var noText = ClipboardCaptureRules()
    noText.captureText = false
    XCTAssertNil(ClipboardCapturePolicy.apply(makeTextSnapshot("skip"), isRockshotWrite: false, isLiveCollecting: false, rules: noText))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeImageSnapshot(), isRockshotWrite: false, isLiveCollecting: false, rules: noText))

    var noFiles = ClipboardCaptureRules()
    noFiles.captureFiles = false
    XCTAssertNil(ClipboardCapturePolicy.apply(makeFileSnapshot(path: "/tmp/report.pdf"), isRockshotWrite: false, isLiveCollecting: false, rules: noFiles))
  }

  // ============================================================
  // MARK: - Companion Stripping, Dimensions & Max Size
  // ============================================================

  func testStripsCompanionImagesFromSpreadsheetAndRichTextCopies() {
    let companion = ClipboardSnapshot(
      items: [[
        ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("A1\tB1".utf8)),
        ClipRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<table><tr><td>A1</td><td>B1</td></tr></table>".utf8)),
        ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: Data(repeating: 0xFF, count: 40_000)),
      ]],
      plainText: "A1\tB1",
      fileURLs: [],
      hasImageData: true,
      hasRichText: true,
      imageSize: CGSize(width: 400, height: 120),
      sourceAppBundleID: "com.microsoft.Excel",
      sourceAppName: "Excel"
    )

    let rules = ClipboardCaptureRules()
    let cleaned = ClipboardCapturePolicy.apply(companion, isRockshotWrite: false, isLiveCollecting: false, rules: rules)
    XCTAssertNotNil(cleaned)
    XCTAssertEqual(cleaned?.hasImageData, false)
    XCTAssertNil(cleaned?.imageSize)
    XCTAssertEqual(cleaned?.hasRichText, true)
    XCTAssertEqual(cleaned?.items.first?.count, 2)
  }

  func testIgnoreSmallImagesAndMaxItemMB() {
    var rules = ClipboardCaptureRules()
    rules.ignoreSmallImages = true
    rules.maxItemMB = 1

    XCTAssertNil(ClipboardCapturePolicy.apply(makeImageSnapshot(width: 16, height: 16), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeImageSnapshot(width: 64, height: 64, byteCount: 512 * 1024), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeImageSnapshot(width: 64, height: 64, byteCount: 2 * 1024 * 1024), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
  }

  // ============================================================
  // MARK: - App Allowlist, Blocklist & Per-App Image Exclusion
  // ============================================================

  func testAppFilterExcludeIncludeAndPerAppImageExclusion() {
    var rules = ClipboardCaptureRules()
    rules.imageExcludedBundleIDs = ["com.figma.Desktop"]

    // Figma 的文字与色号照收，图片跳过
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeTextSnapshot("#FF5500", app: "com.figma.Desktop"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeImageSnapshot(app: "com.figma.Desktop"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))

    // 白名单模式只允许列出的应用，且密码管理器始终拦截
    rules.appFilterMode = .include
    rules.allowedBundleIDs = ["com.apple.Notes", "com.1password.1password"]
    XCTAssertTrue(ClipboardCapturePolicy.shouldPollSourceApp(bundleID: "com.apple.Notes", isRockshotWrite: false, rules: rules))
    XCTAssertFalse(ClipboardCapturePolicy.shouldPollSourceApp(bundleID: "com.apple.Safari", isRockshotWrite: false, rules: rules))
    XCTAssertFalse(ClipboardCapturePolicy.shouldPollSourceApp(bundleID: "com.1password.1password", isRockshotWrite: false, rules: rules))
  }

  // ============================================================
  // MARK: - Snapshot Reader TIFF & Finder Icon Deduplication
  // ============================================================

  func testSnapshotReaderDropsUncompressedTIFFWhenPNGPresentAndDropsFinderIconTIFF() throws {
    let pngData = try makePNGData(width: 48, height: 48)
    let fakeTIFF = Data(repeating: 0x77, count: 16_384)

    // 1. 同一剪贴项同时有 PNG 与未压缩 TIFF → 采集阶段直接丢弃 TIFF
    let pb1 = NSPasteboard(name: NSPasteboard.Name("RockshotTests.TIFF1.\(UUID().uuidString)"))
    defer { pb1.releaseGlobally() }
    pb1.clearContents()
    pb1.declareTypes([.png, .tiff], owner: nil)
    pb1.setData(pngData, forType: .png)
    pb1.setData(fakeTIFF, forType: .tiff)

    let snap1 = try XCTUnwrap(ClipboardSnapshotReader.read(from: pb1, sourceApp: nil))
    let types1 = Set(snap1.items.flatMap { $0.map(\.type) })
    XCTAssertTrue(types1.contains(NSPasteboard.PasteboardType.png.rawValue))
    XCTAssertFalse(types1.contains(NSPasteboard.PasteboardType.tiff.rawValue))

    // 2. Finder 复制本地可读图片文件 + 文件图标 TIFF → 丢弃图标 TIFF，仅留 fileURL
    let localImg = directory.appendingPathComponent("local.png")
    try pngData.write(to: localImg)
    let pb2 = NSPasteboard(name: NSPasteboard.Name("RockshotTests.TIFF2.\(UUID().uuidString)"))
    defer { pb2.releaseGlobally() }
    pb2.clearContents()
    pb2.writeObjects([localImg as NSURL])
    pb2.addTypes([.tiff], owner: nil)
    pb2.setData(fakeTIFF, forType: .tiff)

    let snap2 = try XCTUnwrap(ClipboardSnapshotReader.read(from: pb2, sourceApp: nil))
    let types2 = Set(snap2.items.flatMap { $0.map(\.type) })
    XCTAssertEqual(snap2.fileURLs, [localImg])
    XCTAssertFalse(types2.contains(NSPasteboard.PasteboardType.tiff.rawValue))
    XCTAssertEqual(snap2.imageSize, CGSize(width: 48, height: 48))
  }

  // ============================================================
  // MARK: - Store Storage Quota, Clear Images & Timed Pause
  // ============================================================

  func testStorageQuotaEvictsOldestNonFavoritesAndClearImageClipsPreservesText() throws {
    defaults.set(1, forKey: PreferencesKeys.clipboardLibraryMaxStorageMB) // 1 MB 上限
    let db = try DatabaseManager.openDatabase(at: directory.appendingPathComponent("quota.db"))
    let payloads = ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    let store = ClipLibraryStore(dbPool: db.dbPool, payloads: payloads, defaults: defaults)
    Self.retainedStores.append(store)

    let t0 = Date(timeIntervalSince1970: 1_000)
    let fav = try XCTUnwrap(store.ingest(makeImageSnapshot(byteCount: 700 * 1024), now: t0))
    store.toggleFavorite(id: fav.id)

    let oldImg = try XCTUnwrap(store.ingest(makeImageSnapshot(byteCount: 650 * 1024, app: "app1"), now: t0.addingTimeInterval(10)))
    let textRec = try XCTUnwrap(store.ingest(makeTextSnapshot("important note"), now: t0.addingTimeInterval(20)))
    let newImg = try XCTUnwrap(store.ingest(makeImageSnapshot(byteCount: 600 * 1024, app: "app2"), now: t0.addingTimeInterval(30)))

    // 非收藏项合计 650KB + ~14B + 600KB > 1MB，最旧的 oldImg 被自动淘汰，收藏 fav 与较新的 textRec / newImg 保留
    let idsAfterQuota = Set(try store.fetchRecords().map(\.id))
    XCTAssertTrue(idsAfterQuota.contains(fav.id))
    XCTAssertTrue(idsAfterQuota.contains(textRec.id))
    XCTAssertTrue(idsAfterQuota.contains(newImg.id))
    XCTAssertFalse(idsAfterQuota.contains(oldImg.id))
    XCTAssertFalse(FileManager.default.fileExists(atPath: payloads.directory(for: oldImg.id).path))

    // 仅清理未收藏外部图片：删掉 newImg，保留收藏图片 fav 与文本 textRec
    let removedCount = store.clearImageClips(keepFavorites: true)
    XCTAssertEqual(removedCount, 1)
    let remainingIDs = Set(try store.fetchRecords().map(\.id))
    XCTAssertEqual(remainingIDs, [fav.id, textRec.id])
  }

  func testTimedPauseSetsRemainingMinutesAndResumes() throws {
    let db = try DatabaseManager.openDatabase(at: directory.appendingPathComponent("monitor.db"))
    let store = ClipLibraryStore(
      dbPool: db.dbPool,
      payloads: ClipPayloadStore(rootURL: directory.appendingPathComponent("mpayloads", isDirectory: true)),
      defaults: defaults
    )
    let pb = NSPasteboard(name: NSPasteboard.Name("RockshotTests.Pause.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let monitor = ClipboardMonitor(pasteboard: pb, store: store, defaults: defaults)
    Self.retainedMonitors.append(monitor)
    Self.retainedStores.append(store)

    monitor.pause(for: 1800)
    XCTAssertTrue(monitor.isPaused)
    XCTAssertEqual(monitor.remainingPauseMinutes, 30)

    monitor.resume()
    XCTAssertFalse(monitor.isPaused)
    XCTAssertNil(monitor.remainingPauseMinutes)
  }

  func testRejectsPureWhitespaceAndEmptyTextSnapshots() {
    let rules = ClipboardCaptureRules()
    XCTAssertNil(ClipboardCapturePolicy.apply(makeTextSnapshot(""), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeTextSnapshot("   "), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNil(ClipboardCapturePolicy.apply(makeTextSnapshot("\n\t\r\n "), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeTextSnapshot("  blsfs01  "), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeImageSnapshot(), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
    XCTAssertNotNil(ClipboardCapturePolicy.apply(makeFileSnapshot(path: "/tmp/file.txt"), isRockshotWrite: false, isLiveCollecting: false, rules: rules))
  }
}
