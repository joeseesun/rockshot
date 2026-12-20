//
//  ClipboardLibraryTests.swift
//  RockshotTests
//
//  [INPUT]: Rockshot 的 ClipboardLibrary 服务（存储、保留时长档位与实时淘汰、去重累计次数、存盘、图片安全物化、监听采集）
//  [OUTPUT]: ClipLibraryStoreTests / ClipboardMonitorCaptureTests / ClipboardLibraryTests
//  [POS]: 剪贴板历史的存储、保留策略、物化与监听集成测试；纯函数分类/检索拆在 ClipClassifierAndSearchTests.swift。存储测试使用独立临时数据库和目录，不碰用户数据。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import GRDB
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Rockshot

// ============================================================
// MARK: - Helpers
// ============================================================

private func snapshot(
  text: String? = nil,
  extraTypes: [ClipRepresentation] = [],
  files: [URL] = [],
  source: String? = nil
) -> ClipboardSnapshot {
  var reps: [ClipRepresentation] = []
  if let text { reps.append(ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))) }
  reps += extraTypes
  for url in files {
    reps.append(ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(url.absoluteString.utf8)))
  }
  return ClipboardSnapshot(
    items: [reps],
    plainText: text,
    fileURLs: files,
    hasImageData: extraTypes.contains { ClipboardSnapshotReader.imageTypes.contains($0.type) },
    hasRichText: extraTypes.contains { ClipboardSnapshotReader.richTextTypes.contains($0.type) },
    imageSize: nil,
    sourceAppBundleID: source,
    sourceAppName: source.map { _ in "Xcode" }
  )
}

// ============================================================
// MARK: - Store
// ============================================================

@MainActor
final class ClipLibraryStoreTests: XCTestCase {
  private static var retainedStores: [ClipLibraryStore] = []
  private var directory: URL!
  private var store: ClipLibraryStore!
  private var suiteName: String!
  private var testDefaults: UserDefaults!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotTests_ClipLibrary_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    suiteName = "RockshotTests.ClipLibraryStore.\(UUID().uuidString)"
    testDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    ClipboardLibraryPreferences.registerDefaults(testDefaults)
    let manager = try DatabaseManager.openDatabase(at: directory.appendingPathComponent("test.db"))
    store = ClipLibraryStore(
      dbPool: manager.dbPool,
      payloads: ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true)),
      defaults: testDefaults
    )
    Self.retainedStores.append(store)
  }

  override func tearDownWithError() throws {
    if let suiteName {
      testDefaults?.removePersistentDomain(forName: suiteName)
    }
    testDefaults = nil
    suiteName = nil
    store = nil
    try? FileManager.default.removeItem(at: directory)
  }

  func testIngestStoresRecordAndPayload() throws {
    let record = try XCTUnwrap(store.ingest(snapshot(text: "#7B5CFF")))
    XCTAssertEqual(record.kind, .color)
    XCTAssertEqual(try store.fetchRecords().count, 1)
    let reps = store.payloads.load(id: record.id)
    XCTAssertEqual(reps.first?.first?.data, Data("#7B5CFF".utf8))
  }

  func testSameContentIsDeduplicated() throws {
    let first = try XCTUnwrap(store.ingest(snapshot(text: "same"), now: Date(timeIntervalSince1970: 100)))
    let second = try XCTUnwrap(store.ingest(snapshot(text: "same"), now: Date(timeIntervalSince1970: 200)))
    XCTAssertEqual(first.id, second.id)
    let records = try store.fetchRecords()
    XCTAssertEqual(records.count, 1)
    XCTAssertEqual(records.first?.createdAt, Date(timeIntervalSince1970: 200))
    XCTAssertEqual(records.first?.lastUsedAt, Date(timeIntervalSince1970: 200))
    XCTAssertEqual(records.first?.useCount, 1)
  }

  func testClearKeepsFavoritesAndRemovesPayloads() throws {
    let keep = try XCTUnwrap(store.ingest(snapshot(text: "keep me")))
    let drop = try XCTUnwrap(store.ingest(snapshot(text: "drop me")))
    store.toggleFavorite(id: keep.id)
    store.clearAll(keepFavorites: true)

    let records = try store.fetchRecords()
    XCTAssertEqual(records.map(\.id), [keep.id])
    XCTAssertTrue(records.first?.isFavorite == true)
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.payloads.directory(for: drop.id).path))
  }

  func testTagsAndOCRUpdates() throws {
    let record = try XCTUnwrap(store.ingest(snapshot(text: "invoice 42")))
    store.setTags(["#Invoice", "client"], for: record.id)
    store.setOCRText("recognized", for: record.id)
    let updated = try XCTUnwrap(try store.fetchRecords().first)
    XCTAssertEqual(updated.tags, ["invoice", "client"])
    XCTAssertEqual(updated.ocrText, "recognized")
  }

  func testPayloadWritesAllRepresentationsBack() throws {
    let rtf = ClipRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1 bold}".utf8))
    let record = try XCTUnwrap(store.ingest(snapshot(text: "bold", extraTypes: [rtf])))
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("RockshotTests.\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }

    XCTAssertTrue(store.payloads.write(id: record.id, to: pasteboard))
    XCTAssertEqual(pasteboard.string(forType: .string), "bold")
    XCTAssertEqual(pasteboard.data(forType: .rtf), rtf.data)
  }

  func testPayloadStoreThumbnailPreservesTransparencyAndUsesJPEGWhenOpaque() throws {
    let transparentPNG = try makePNGData(width: 80, height: 80, roundedCorner: 20)
    let transparentRep = ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: transparentPNG)
    let transparentSnapshot = ClipboardSnapshot(
      items: [[transparentRep]],
      plainText: nil,
      fileURLs: [],
      hasImageData: true,
      hasRichText: false,
      imageSize: CGSize(width: 80, height: 80),
      sourceAppBundleID: nil,
      sourceAppName: nil
    )
    let transparentRecord = try XCTUnwrap(store.ingest(transparentSnapshot))
    let transparentThumbURL = try XCTUnwrap(store.payloads.thumbnailURL(for: transparentRecord.id))
    XCTAssertEqual(transparentThumbURL.lastPathComponent, "thumb.png")
    let transparentThumbRep = try XCTUnwrap(NSBitmapImageRep(data: try Data(contentsOf: transparentThumbURL)))
    XCTAssertEqual(transparentThumbRep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0, accuracy: 0.01)

    let opaquePNG = try makePNGData(width: 80, height: 80, roundedCorner: 0)
    let opaqueRep = ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: opaquePNG)
    let opaqueSnapshot = ClipboardSnapshot(
      items: [[opaqueRep]],
      plainText: nil,
      fileURLs: [],
      hasImageData: true,
      hasRichText: false,
      imageSize: CGSize(width: 80, height: 80),
      sourceAppBundleID: nil,
      sourceAppName: nil
    )
    let opaqueRecord = try XCTUnwrap(store.ingest(opaqueSnapshot))
    let opaqueThumbURL = try XCTUnwrap(store.payloads.thumbnailURL(for: opaqueRecord.id))
    XCTAssertEqual(opaqueThumbURL.lastPathComponent, "thumb.jpg")
  }

  func testPayloadWriteOmitsRedundantTIFFWhenPNGPresent() throws {
    let pngData = try makePNGData(width: 40, height: 40, roundedCorner: 12)
    let fakeTIFF = Data([0x4D, 0x4D, 0x00, 0x2A])
    let snapshot = ClipboardSnapshot(
      items: [[
        ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngData),
        ClipRepresentation(type: NSPasteboard.PasteboardType.tiff.rawValue, data: fakeTIFF),
      ]],
      plainText: nil,
      fileURLs: [],
      hasImageData: true,
      hasRichText: false,
      imageSize: CGSize(width: 40, height: 40),
      sourceAppBundleID: nil,
      sourceAppName: nil
    )
    let record = try XCTUnwrap(store.ingest(snapshot))
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("RockshotTests.\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }

    XCTAssertTrue(store.payloads.write(id: record.id, to: pasteboard))
    let item = try XCTUnwrap(pasteboard.pasteboardItems?.first)
    XCTAssertTrue(item.types.contains(.png))
    XCTAssertFalse(item.types.contains(.tiff))
    XCTAssertNotNil(pasteboard.data(forType: .tiff))
  }

  func testCaptureFavoritesPersistAndSweepOrphans() throws {
    let dbURL = directory.appendingPathComponent("fav.db")
    let db = try DatabaseManager.openDatabase(at: dbURL)
    let payloads = ClipPayloadStore(rootURL: directory.appendingPathComponent("fav-payloads", isDirectory: true))
    let localStore = ClipLibraryStore(dbPool: db.dbPool, payloads: payloads)
    let validID = UUID()
    let orphanID = UUID()
    let capture = CaptureHistoryRecord(
      id: validID, filePath: "/tmp/a.png", fileName: "a.png",
      captureType: .screenshot, fileSize: 10, capturedAt: Date(),
      width: 10, height: 10, duration: nil, thumbnailPath: nil, isDeleted: false
    )
    try db.dbPool.write { dbConn in
      try capture.insert(dbConn)
    }

    localStore.toggleCaptureFavorite(id: validID)
    XCTAssertTrue(localStore.favoriteCaptureIDs.contains(validID))

    localStore.setCaptureFavorite(true, id: orphanID)
    XCTAssertTrue(localStore.favoriteCaptureIDs.contains(orphanID))

    // Verify a fresh store reads persisted favorites from SQLite
    let reloaded = ClipLibraryStore(dbPool: db.dbPool, payloads: payloads)
    XCTAssertTrue(reloaded.favoriteCaptureIDs.contains(validID))
    XCTAssertTrue(reloaded.favoriteCaptureIDs.contains(orphanID))

    localStore.sweep()
    XCTAssertTrue(localStore.favoriteCaptureIDs.contains(validID))
    XCTAssertFalse(localStore.favoriteCaptureIDs.contains(orphanID))

    localStore.toggleCaptureFavorite(id: validID)
    XCTAssertFalse(localStore.favoriteCaptureIDs.contains(validID))
  }

  func testSnapshotReaderReadsImageSizeEvenWhenFileURLPresent() throws {
    let pngData = try makePNGData(width: 40, height: 30, roundedCorner: 0)
    let fileURL = directory.appendingPathComponent("shot.png")
    try pngData.write(to: fileURL)

    let pasteboard = NSPasteboard(name: NSPasteboard.Name("RockshotTests.\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    pasteboard.writeObjects([fileURL as NSURL])
    pasteboard.addTypes([.png], owner: nil)
    pasteboard.setData(pngData, forType: .png)

    let snap = try XCTUnwrap(ClipboardSnapshotReader.read(from: pasteboard, sourceApp: nil))
    XCTAssertEqual(snap.fileURLs.count, 1)
    XCTAssertEqual(snap.imageSize, CGSize(width: 40, height: 30))
  }

  fileprivate func makePNGData(width: Int, height: Int, roundedCorner: CGFloat) throws -> Data {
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
    let graphicsContext = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext
    let cg = graphicsContext.cgContext
    if roundedCorner > 0 {
      cg.addPath(CGPath(
        roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
        cornerWidth: roundedCorner,
        cornerHeight: roundedCorner,
        transform: nil
      ))
      cg.clip()
    }
    cg.setFillColor(NSColor.systemBlue.cgColor)
    cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
  }
}

// ============================================================
// MARK: - Monitor & self-write separation
// ============================================================

@MainActor
final class ClipboardMonitorCaptureTests: XCTestCase {
  private static var retainedStores: [ClipLibraryStore] = []
  private static var retainedMonitors: [ClipboardMonitor] = []
  private var directory: URL!
  private var store: ClipLibraryStore!
  private var pasteboard: NSPasteboard!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotTests_ClipMonitor_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let manager = try DatabaseManager.openDatabase(at: directory.appendingPathComponent("test.db"))
    store = ClipLibraryStore(
      dbPool: manager.dbPool,
      payloads: ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    )
    pasteboard = NSPasteboard(name: NSPasteboard.Name("RockshotTests.Monitor.\(UUID().uuidString)"))
    Self.retainedStores.append(store)
  }

  override func tearDownWithError() throws {
    pasteboard?.releaseGlobally()
    pasteboard = nil
    try? FileManager.default.removeItem(at: directory)
  }

  func testRockshotActiveImageCopyIsIngestedWhilePanelRewriteIsSkipped() throws {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 18,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    let fileURL = directory.appendingPathComponent("capture-\(UUID().uuidString).png")
    try pngData.write(to: fileURL)

    var ownedChangeCount: Int?
    var skipChangeCount: Int?
    let monitor = ClipboardMonitor(
      pasteboard: pasteboard,
      store: store,
      isOwnedWrite: { $0 == ownedChangeCount },
      shouldSkipWrite: { $0 == skipChangeCount }
    )
    Self.retainedMonitors.append(monitor)

    // 1. Active Rockshot copy (skipClipboardLibrary: false) MUST be ingested
    pasteboard.clearContents()
    pasteboard.writeObjects([fileURL as NSURL])
    pasteboard.addTypes([.png], owner: nil)
    pasteboard.setData(pngData, forType: .png)
    ownedChangeCount = pasteboard.changeCount

    monitor.poll()
    let recordsAfterActive = try store.fetchRecords()
    XCTAssertEqual(recordsAfterActive.count, 1)
    XCTAssertEqual(recordsAfterActive.first?.kind, .image)
    XCTAssertEqual(recordsAfterActive.first?.imageWidth, 24)
    XCTAssertEqual(recordsAfterActive.first?.imageHeight, 18)

    // 2. History-backed copy / panel rewrite (shouldSkipWrite: true) must NOT create a duplicate clipRecord
    let fileURL2 = directory.appendingPathComponent("capture2-\(UUID().uuidString).png")
    try pngData.write(to: fileURL2)
    pasteboard.clearContents()
    pasteboard.writeObjects([fileURL2 as NSURL])
    pasteboard.addTypes([.png], owner: nil)
    pasteboard.setData(pngData, forType: .png)
    ownedChangeCount = pasteboard.changeCount
    skipChangeCount = pasteboard.changeCount

    monitor.poll()
    XCTAssertEqual(try store.fetchRecords().count, 1)

    // 3. Panel re-write (ClipPayloadStore.write) marks skipChangeCount when polled
    let id = try XCTUnwrap(recordsAfterActive.first?.id)
    XCTAssertTrue(store.payloads.write(id: id, to: pasteboard))
    ownedChangeCount = pasteboard.changeCount
    skipChangeCount = pasteboard.changeCount
    monitor.poll()
    XCTAssertEqual(try store.fetchRecords().count, 1)
  }

  func testAutoGeneratedTypeIsIngestedWhileConcealedAndTransientAreSkipped() throws {
    let suiteName = "RockshotTests.AutoGen.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    ClipboardLibraryPreferences.registerDefaults(defaults)

    let monitor = ClipboardMonitor(
      pasteboard: pasteboard,
      store: store,
      defaults: defaults,
      isOwnedWrite: { _ in false },
      shouldSkipWrite: { _ in false }
    )
    Self.retainedMonitors.append(monitor)

    // Raycast-style copy: carries org.nspasteboard.AutoGeneratedType
    let autoGenType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    pasteboard.clearContents()
    pasteboard.declareTypes([.string, autoGenType], owner: nil)
    pasteboard.setString("Copied from Raycast", forType: .string)
    pasteboard.setData(Data(), forType: autoGenType)
    monitor.poll()

    let afterRaycast = try store.fetchRecords()
    XCTAssertEqual(afterRaycast.count, 1)
    XCTAssertEqual(afterRaycast.first?.plainText, "Copied from Raycast")

    // ConcealedType (password manager) must still be skipped
    let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    pasteboard.clearContents()
    pasteboard.declareTypes([.string, concealedType], owner: nil)
    pasteboard.setString("super-secret-password", forType: .string)
    pasteboard.setData(Data(), forType: concealedType)
    monitor.poll()
    XCTAssertEqual(try store.fetchRecords().count, 1)

    // TransientType (temporary scratchpad copy) must still be skipped
    let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    pasteboard.clearContents()
    pasteboard.declareTypes([.string, transientType], owner: nil)
    pasteboard.setString("transient-text", forType: .string)
    pasteboard.setData(Data(), forType: transientType)
    monitor.poll()
    XCTAssertEqual(try store.fetchRecords().count, 1)
  }

  func testPasteboardHasNonTextPayloadDistinguishesImageFileAndText() throws {
    // Plain text -> false (let search field consume Cmd+V when focused)
    pasteboard.clearContents()
    pasteboard.setString("search keyword", forType: .string)
    XCTAssertFalse(ClipboardMonitor.pasteboardHasNonTextPayload(pasteboard))

    // Pure PNG image -> true (ingest directly even if search field is focused)
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    pasteboard.clearContents()
    pasteboard.declareTypes([.png], owner: nil)
    pasteboard.setData(pngData, forType: .png)
    XCTAssertTrue(ClipboardMonitor.pasteboardHasNonTextPayload(pasteboard))

    // Companion bitmap alongside plain text (Excel cell copy) -> false
    pasteboard.clearContents()
    pasteboard.declareTypes([.string, .png], owner: nil)
    pasteboard.setString("A1\tB1", forType: .string)
    pasteboard.setData(pngData, forType: .png)
    XCTAssertFalse(ClipboardMonitor.pasteboardHasNonTextPayload(pasteboard))

    // File URL -> true
    let fileURL = directory.appendingPathComponent("sample.png")
    try pngData.write(to: fileURL)
    pasteboard.clearContents()
    pasteboard.writeObjects([fileURL as NSURL])
    XCTAssertTrue(ClipboardMonitor.pasteboardHasNonTextPayload(pasteboard))
  }
}

// ============================================================
// MARK: - Shareable Image Materialization (WeChat Moments & Sandbox)
// ============================================================

@MainActor
final class ClipboardLibraryTests: XCTestCase {
  private static var retainedStores: [ClipLibraryStore] = []
  private var directory: URL!
  private var store: ClipLibraryStore!
  private var suiteName: String!
  private var testDefaults: UserDefaults!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotTests_ClipMaterialize_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    suiteName = "RockshotTests.ClipboardLibrary.\(UUID().uuidString)"
    testDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    ClipboardLibraryPreferences.registerDefaults(testDefaults)
    let manager = try DatabaseManager.openDatabase(at: directory.appendingPathComponent("test.db"))
    store = ClipLibraryStore(
      dbPool: manager.dbPool,
      payloads: ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true)),
      defaults: testDefaults
    )
    Self.retainedStores.append(store)
  }

  override func tearDownWithError() throws {
    if let suiteName {
      testDefaults?.removePersistentDomain(forName: suiteName)
    }
    testDefaults = nil
    suiteName = nil
    try? FileManager.default.removeItem(at: directory)
  }

  private func makeSolidPNG(width: Int, height: Int, color: NSColor = .systemBlue) throws -> Data {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
  }

  func testMaterializeShareableImageURLProducesCollisionFreeFilesAndConvertsTIFFToPNG() throws {
    let fixedDate = Date(timeIntervalSince1970: 1_765_170_000)
    let png1 = try makeSolidPNG(width: 36, height: 24, color: .systemBlue)
    let png2 = try makeSolidPNG(width: 48, height: 32, color: .systemGreen)

    let repJPEG = try XCTUnwrap(NSBitmapImageRep(data: png2))
    let jpegData = try XCTUnwrap(repJPEG.representation(using: .jpeg, properties: [.compressionFactor: 0.85]))
    // Small TIFF (< 64 KB) stays stored as TIFF representation so materialization exercises the PNG transcode path.
    let smallTIFFRep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 16,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let tiffData = try XCTUnwrap(smallTIFFRep.tiffRepresentation)

    func makeBitmapClip(type: String, data: Data, size: CGSize) throws -> ClipRecord {
      try XCTUnwrap(store.ingest(
        ClipboardSnapshot(
          items: [[ClipRepresentation(type: type, data: data)]],
          plainText: nil,
          fileURLs: [],
          hasImageData: true,
          hasRichText: false,
          imageSize: size,
          sourceAppBundleID: "com.apple.Safari",
          sourceAppName: "Safari"
        ),
        now: fixedDate
      ))
    }

    let pngClip1 = try makeBitmapClip(type: NSPasteboard.PasteboardType.png.rawValue, data: png1, size: CGSize(width: 36, height: 24))
    let pngClip2 = try makeBitmapClip(type: NSPasteboard.PasteboardType.png.rawValue, data: png2, size: CGSize(width: 48, height: 32))
    let jpegClip = try makeBitmapClip(type: UTType.jpeg.identifier, data: jpegData, size: CGSize(width: 48, height: 32))
    let tiffClip = try makeBitmapClip(type: NSPasteboard.PasteboardType.tiff.rawValue, data: tiffData, size: CGSize(width: 20, height: 16))

    let url1 = try XCTUnwrap(store.payloads.materializeShareableImageURL(id: pngClip1.id, createdAt: fixedDate))
    let url2 = try XCTUnwrap(store.payloads.materializeShareableImageURL(id: pngClip2.id, createdAt: fixedDate))
    let jpegURL = try XCTUnwrap(store.payloads.materializeShareableImageURL(id: jpegClip.id, createdAt: fixedDate))
    let tiffAsPNGURL = try XCTUnwrap(store.payloads.materializeShareableImageURL(id: tiffClip.id, createdAt: fixedDate))

    XCTAssertTrue(url1.lastPathComponent.hasPrefix("Rockshot_Clip_"))
    XCTAssertEqual(url1.pathExtension, "png")
    XCTAssertNotEqual(url1.lastPathComponent, "editor-source.png")
    XCTAssertNotEqual(url1.lastPathComponent, url2.lastPathComponent, "Two clips at identical timestamp must never collide on filename")

    // Subsequent materializeEditorImageURL (default Date()) reuses the already materialized file in O(1)
    let reusedEditorURL = try XCTUnwrap(store.payloads.materializeEditorImageURL(id: pngClip1.id))
    XCTAssertEqual(reusedEditorURL, url1)

    // Zero-reencode fast path preserves exact JPEG bytes
    XCTAssertEqual(jpegURL.pathExtension, "jpg")
    XCTAssertEqual(try Data(contentsOf: jpegURL), jpegData)

    // Non-WeChat-Moments format (TIFF) is transcoded to lossless PNG with valid PNG header
    XCTAssertEqual(tiffAsPNGURL.pathExtension, "png")
    let transcodedBytes = try Data(contentsOf: tiffAsPNGURL)
    XCTAssertTrue(transcodedBytes.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    XCTAssertNotNil(NSImage(contentsOf: tiffAsPNGURL))
  }

  func testMaterializeShareableImageURLNeverLeaksForeignContainerPath() throws {
    let pngData = try makeSolidPNG(width: 40, height: 30)
    let rep = try XCTUnwrap(NSBitmapImageRep(data: pngData))
    let jpegData = try XCTUnwrap(rep.representation(using: .jpeg, properties: [:]))

    // 1. Foreign container path (even when readable to Rockshot) must materialize inside Rockshot's payload directory
    //    because App-Sandboxed receivers like WeChat 4.1 cannot read other apps' container temp paths.
    let foreignDir = directory
      .appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data/Temp", isDirectory: true)
    try FileManager.default.createDirectory(at: foreignDir, withIntermediateDirectories: true)
    let foreignFile = foreignDir.appendingPathComponent("temp.jpg")
    try jpegData.write(to: foreignFile)

    let foreignClip = try XCTUnwrap(store.ingest(
      ClipboardSnapshot(
        items: [[
          ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(foreignFile.absoluteString.utf8)),
          ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: pngData),
        ]],
        plainText: nil,
        fileURLs: [foreignFile],
        hasImageData: true,
        hasRichText: false,
        imageSize: CGSize(width: 40, height: 30),
        sourceAppBundleID: "com.tencent.xinWeChat",
        sourceAppName: "WeChat"
      )
    ))

    let safeURL = try XCTUnwrap(store.payloads.materializeShareableImageURL(
      id: foreignClip.id,
      createdAt: foreignClip.createdAt,
      fallbackFileURL: foreignFile
    ))
    XCTAssertNotEqual(safeURL.standardizedFileURL, foreignFile.standardizedFileURL)
    XCTAssertFalse(safeURL.path.contains("/Library/Containers/com.tencent.xinWeChat/"))
    XCTAssertTrue(safeURL.standardizedFileURL.path.hasPrefix(store.payloads.directory(for: foreignClip.id).standardizedFileURL.path))
    XCTAssertNotNil(NSImage(contentsOf: safeURL))

    // 2. Normal user file outside /Library/Containers/ IS reused directly without redundant disk copy
    let desktopDir = directory.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)
    let localJPG = desktopDir.appendingPathComponent("photo.jpg")
    try jpegData.write(to: localJPG)

    let localClip = try XCTUnwrap(store.ingest(
      ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(localJPG.absoluteString.utf8))]],
        plainText: nil,
        fileURLs: [localJPG],
        hasImageData: false,
        hasRichText: false,
        imageSize: CGSize(width: 40, height: 30),
        sourceAppBundleID: "com.apple.finder",
        sourceAppName: "Finder"
      )
    ))

    let directURL = try XCTUnwrap(store.payloads.materializeShareableImageURL(
      id: localClip.id,
      createdAt: localClip.createdAt,
      fallbackFileURL: localJPG
    ))
    XCTAssertEqual(directURL.standardizedFileURL, localJPG.standardizedFileURL)
  }

  func testDuplicateIngestIncrementsReuseCountRefreshesTimestampsAndPreservesFavoriteAndTags() throws {
    let t0 = Date(timeIntervalSince1970: 1_000)
    let t1 = Date(timeIntervalSince1970: 2_000)
    let t2 = Date(timeIntervalSince1970: 3_500)

    let initial = try XCTUnwrap(store.ingest(snapshot(text: "reusable snippet"), now: t0))
    XCTAssertEqual(initial.useCount, 0)
    XCTAssertEqual(initial.createdAt, t0)
    XCTAssertEqual(initial.lastUsedAt, t0)

    store.toggleFavorite(id: initial.id)
    store.setTags(["#Swift", "core"], for: initial.id)
    _ = try XCTUnwrap(store.ingest(snapshot(text: "intervening clip"), now: t0.addingTimeInterval(50)))
    XCTAssertEqual(store.records.first?.plainText, "intervening clip")

    let secondCopy = try XCTUnwrap(store.ingest(snapshot(text: "reusable snippet"), now: t1))
    XCTAssertEqual(secondCopy.id, initial.id)
    XCTAssertEqual(secondCopy.useCount, 1)
    XCTAssertEqual(secondCopy.createdAt, t1)
    XCTAssertEqual(secondCopy.lastUsedAt, t1)
    XCTAssertTrue(secondCopy.isFavorite)
    XCTAssertEqual(secondCopy.tags, ["swift", "core"])
    XCTAssertEqual(store.records.count, 2)
    XCTAssertEqual(store.records.first?.id, initial.id)

    let thirdCopy = try XCTUnwrap(store.ingest(snapshot(text: "reusable snippet"), now: t2))
    XCTAssertEqual(thirdCopy.id, initial.id)
    XCTAssertEqual(thirdCopy.useCount, 2)
    XCTAssertEqual(thirdCopy.createdAt, t2)
    XCTAssertEqual(thirdCopy.lastUsedAt, t2)
    XCTAssertTrue(thirdCopy.isFavorite)
    XCTAssertEqual(thirdCopy.tags, ["swift", "core"])

    let persisted = try store.fetchRecords()
    XCTAssertEqual(persisted.count, 2)
    XCTAssertEqual(persisted.first?.id, initial.id)
    XCTAssertEqual(persisted.first?.useCount, 2)
    XCTAssertEqual(persisted.first?.lastUsedAt, t2)
    XCTAssertTrue(persisted.first?.isFavorite == true)
    XCTAssertEqual(persisted.first?.tags, ["swift", "core"])
  }

  func testMarkUsedUpdatesInMemoryRecordAndSQLiteWithoutReordering() throws {
    let t0 = Date(timeIntervalSince1970: 1_000)
    let older = try XCTUnwrap(store.ingest(snapshot(text: "older"), now: t0))
    let newer = try XCTUnwrap(store.ingest(snapshot(text: "newer"), now: t0.addingTimeInterval(60)))
    XCTAssertEqual(store.records.map(\.id), [newer.id, older.id])

    let usedAt = t0.addingTimeInterval(300)
    store.markUsed(id: older.id, now: usedAt)

    XCTAssertEqual(store.records.map(\.id), [newer.id, older.id])
    let memoryOlder = try XCTUnwrap(store.records.first { $0.id == older.id })
    XCTAssertEqual(memoryOlder.useCount, 1)
    XCTAssertEqual(memoryOlder.lastUsedAt, usedAt)

    let dbOlder = try XCTUnwrap(try store.fetchRecords().first { $0.id == older.id })
    XCTAssertEqual(dbOlder.useCount, 1)
    XCTAssertEqual(dbOlder.lastUsedAt, usedAt)
  }

  func testRetentionTiersAndPreferencesRoundTrip() {
    XCTAssertEqual(ClipboardRetentionTier.allCases, [.oneDay, .oneWeek, .oneMonth, .unlimited])
    XCTAssertEqual(ClipboardLibraryPreferences.retentionTier(for: 1), .oneDay)
    XCTAssertEqual(ClipboardLibraryPreferences.retentionTier(for: 7), .oneWeek)
    XCTAssertEqual(ClipboardLibraryPreferences.retentionTier(for: 30), .oneMonth)
    XCTAssertEqual(ClipboardLibraryPreferences.retentionTier(for: 0), .unlimited)
    XCTAssertNil(ClipboardLibraryPreferences.retentionTier(for: 90))
    XCTAssertNil(ClipboardLibraryPreferences.retentionTier(for: 365))

    for tier in ClipboardRetentionTier.allCases {
      ClipboardLibraryPreferences.setRetentionDays(tier.rawValue, defaults: testDefaults)
      XCTAssertEqual(ClipboardLibraryPreferences.retentionDays(testDefaults), tier.rawValue)
      XCTAssertEqual(ClipboardLibraryPreferences.retentionTier(for: ClipboardLibraryPreferences.retentionDays(testDefaults)), tier)
    }

    ClipboardLibraryPreferences.setRetentionDays(90, defaults: testDefaults)
    XCTAssertEqual(ClipboardLibraryPreferences.retentionDays(testDefaults), 90)
  }

  func testEnforceRetentionDaysAcrossTiersDeletesExpiredPayloadsAndPreservesFavorites() throws {
    let now = Date(timeIntervalSince1970: 100_000_000)
    ClipboardLibraryPreferences.setRetentionDays(ClipboardRetentionTier.unlimited.rawValue, defaults: testDefaults)

    let ancientNonFav = try XCTUnwrap(store.ingest(snapshot(text: "400d non-fav"), now: now.addingTimeInterval(-400 * 86_400)))
    let ancientFav = try XCTUnwrap(store.ingest(snapshot(text: "400d fav"), now: now.addingTimeInterval(-399 * 86_400)))
    store.toggleFavorite(id: ancientFav.id)
    let overMonth = try XCTUnwrap(store.ingest(snapshot(text: "31d non-fav"), now: now.addingTimeInterval(-31 * 86_400)))
    let withinMonth = try XCTUnwrap(store.ingest(snapshot(text: "15d non-fav"), now: now.addingTimeInterval(-15 * 86_400)))
    let withinWeek = try XCTUnwrap(store.ingest(snapshot(text: "3d non-fav"), now: now.addingTimeInterval(-3 * 86_400)))
    let twoDayFav = try XCTUnwrap(store.ingest(snapshot(text: "2d fav"), now: now.addingTimeInterval(-2 * 86_400)))
    store.toggleFavorite(id: twoDayFav.id)
    let withinDay = try XCTUnwrap(store.ingest(snapshot(text: "6h non-fav"), now: now.addingTimeInterval(-6 * 3_600)))

    XCTAssertEqual(store.enforceRetentionDays(now: now), 0)
    XCTAssertEqual(store.records.count, 7)
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: ancientNonFav.id).path))

    ClipboardLibraryPreferences.setRetentionDays(ClipboardRetentionTier.oneMonth.rawValue, defaults: testDefaults)
    XCTAssertEqual(store.enforceRetentionDays(now: now), 2)
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.payloads.directory(for: ancientNonFav.id).path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.payloads.directory(for: overMonth.id).path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: ancientFav.id).path))
    XCTAssertEqual(Set(store.records.map(\.id)), [withinDay.id, twoDayFav.id, withinWeek.id, withinMonth.id, ancientFav.id])
    XCTAssertEqual(store.enforceRetentionDays(now: now), 0)

    ClipboardLibraryPreferences.setRetentionDays(ClipboardRetentionTier.oneWeek.rawValue, defaults: testDefaults)
    XCTAssertEqual(store.enforceRetentionDays(now: now), 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.payloads.directory(for: withinMonth.id).path))
    XCTAssertEqual(Set(store.records.map(\.id)), [withinDay.id, twoDayFav.id, withinWeek.id, ancientFav.id])

    ClipboardLibraryPreferences.setRetentionDays(ClipboardRetentionTier.oneDay.rawValue, defaults: testDefaults)
    XCTAssertEqual(store.enforceRetentionDays(now: now), 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.payloads.directory(for: withinWeek.id).path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: withinDay.id).path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: twoDayFav.id).path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: ancientFav.id).path))
    XCTAssertEqual(Set(try store.fetchRecords().map(\.id)), [withinDay.id, twoDayFav.id, ancientFav.id])
  }

  func testLiveIngestAutoEvictsExpiredClipsAcrossSleepGap() throws {
    let beforeSleep = Date(timeIntervalSince1970: 50_000_000)
    ClipboardLibraryPreferences.setRetentionDays(ClipboardRetentionTier.oneDay.rawValue, defaults: testDefaults)

    let stale = try XCTUnwrap(store.ingest(snapshot(text: "copied yesterday morning"), now: beforeSleep))
    let starred = try XCTUnwrap(store.ingest(snapshot(text: "starred yesterday"), now: beforeSleep.addingTimeInterval(60)))
    store.toggleFavorite(id: starred.id)

    let afterWake = beforeSleep.addingTimeInterval(26 * 3_600)
    let fresh = try XCTUnwrap(store.ingest(snapshot(text: "copied after wake"), now: afterWake))

    XCTAssertEqual(Set(store.records.map(\.id)), [fresh.id, starred.id])
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.payloads.directory(for: stale.id).path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: starred.id).path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: store.payloads.directory(for: fresh.id).path))
  }

  func testCrossAppSemanticTextDeduplicationPromotesSingleRecordAndPreservesRichPayload() throws {
    let t0 = Date(timeIntervalSince1970: 10_000), t1 = Date(timeIntervalSince1970: 10_120)
    let terminalSnap = ClipboardSnapshot(
      items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("blsfs01".utf8))]],
      plainText: "blsfs01", fileURLs: [], hasImageData: false, hasRichText: false, imageSize: nil,
      sourceAppBundleID: "com.apple.Terminal", sourceAppName: "Terminal"
    )
    let htmlBytes = Data("<span data-lark-id=\"98765\" style=\"font-weight:600\">blsfs01</span>".utf8)
    let rtfBytes = Data("{\\rtf1\\ansi\\b blsfs01\\b0}".utf8)
    let safariSnap = ClipboardSnapshot(
      items: [[
        ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("blsfs01".utf8)),
        ClipRepresentation(type: NSPasteboard.PasteboardType.html.rawValue, data: htmlBytes),
        ClipRepresentation(type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtfBytes),
      ]],
      plainText: "blsfs01", fileURLs: [], hasImageData: false, hasRichText: true, imageSize: nil,
      sourceAppBundleID: "com.apple.Safari", sourceAppName: "Safari"
    )
    XCTAssertEqual(terminalSnap.contentHash, safariSnap.contentHash)

    let first = try XCTUnwrap(store.ingest(terminalSnap, now: t0))
    let second = try XCTUnwrap(store.ingest(safariSnap, now: t1))
    XCTAssertEqual(first.id, second.id)
    XCTAssertEqual(store.records.count, 1)
    let only = try XCTUnwrap(try store.fetchRecords().first)
    XCTAssertEqual(only.useCount, 1)
    XCTAssertEqual(only.sourceAppBundleID, "com.apple.Safari")
    XCTAssertEqual(only.sourceAppName, "Safari")
    XCTAssertEqual(only.createdAt, t1)

    let pb = NSPasteboard(name: NSPasteboard.Name("RockshotTests.SemanticRich.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    XCTAssertTrue(store.payloads.write(id: only.id, to: pb))
    XCTAssertEqual(pb.string(forType: .string), "blsfs01")
    XCTAssertEqual(pb.data(forType: .html), htmlBytes)
    XCTAssertEqual(pb.data(forType: .rtf), rtfBytes)
  }

  func testCompactSemanticTextDuplicatesMergesLegacyRowsOnStoreInit() throws {
    let dbURL = directory.appendingPathComponent("compact-legacy.db")
    let db = try DatabaseManager.openDatabase(at: dbURL)
    let payloads = ClipPayloadStore(rootURL: directory.appendingPathComponent("compact-payloads", isDirectory: true))

    let text = "K9#mP2$xL7@n"
    let t0 = Date(timeIntervalSince1970: 5_000)
    let idOldest = UUID()
    let idMiddle = UUID()
    let idNewest = UUID()

    let legacyRows: [ClipRecord] = [
      ClipRecord(
        id: idOldest, kind: .text, title: text, plainText: text, ocrText: nil,
        contentHash: "legacy-raw-hash-1", sourceAppBundleID: "com.apple.Terminal", sourceAppName: "Terminal",
        createdAt: t0, lastUsedAt: t0, useCount: 0, isFavorite: false,
        tagsStorage: ClipRecord.encodeTags(["prod"]), byteSize: 12,
        imageWidth: nil, imageHeight: nil, filePaths: nil
      ),
      ClipRecord(
        id: idMiddle, kind: .richText, title: text, plainText: text, ocrText: nil,
        contentHash: "legacy-raw-hash-2", sourceAppBundleID: "com.apple.Safari", sourceAppName: "Safari",
        createdAt: t0.addingTimeInterval(30), lastUsedAt: t0.addingTimeInterval(30), useCount: 0, isFavorite: true,
        tagsStorage: ClipRecord.encodeTags(["ops"]), byteSize: 48,
        imageWidth: nil, imageHeight: nil, filePaths: nil
      ),
      ClipRecord(
        id: idNewest, kind: .text, title: text, plainText: text, ocrText: nil,
        contentHash: "legacy-raw-hash-3", sourceAppBundleID: "com.apple.Notes", sourceAppName: "Notes",
        createdAt: t0.addingTimeInterval(60), lastUsedAt: t0.addingTimeInterval(60), useCount: 0, isFavorite: false,
        tagsStorage: "", byteSize: 12,
        imageWidth: nil, imageHeight: nil, filePaths: nil
      ),
    ]

    for row in legacyRows {
      let snap = ClipboardSnapshot(
        items: [[ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))]],
        plainText: text, fileURLs: [], hasImageData: false, hasRichText: false,
        imageSize: nil, sourceAppBundleID: row.sourceAppBundleID, sourceAppName: row.sourceAppName
      )
      _ = try payloads.save(snap, id: row.id)
      XCTAssertTrue(FileManager.default.fileExists(atPath: payloads.directory(for: row.id).path))
    }

    try db.dbPool.write { conn in
      for row in legacyRows {
        try row.insert(conn)
      }
    }

    let compactedStore = ClipLibraryStore(dbPool: db.dbPool, payloads: payloads, defaults: testDefaults)
    Self.retainedStores.append(compactedStore)

    XCTAssertEqual(compactedStore.records.count, 1)
    let survivor = try XCTUnwrap(compactedStore.records.first)
    XCTAssertEqual(survivor.id, idNewest)
    XCTAssertEqual(survivor.useCount, 2)
    XCTAssertTrue(survivor.isFavorite)
    XCTAssertEqual(Set(survivor.tags), ["ops", "prod"])
    XCTAssertEqual(survivor.contentHash, ClipboardSnapshot.semanticTextHash(for: text))
    XCTAssertTrue(FileManager.default.fileExists(atPath: payloads.directory(for: idNewest).path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: payloads.directory(for: idMiddle).path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: payloads.directory(for: idOldest).path))
    XCTAssertEqual(try compactedStore.fetchRecords().count, 1)
  }

  func testCaptureTagsPersistNormalizeClearAndExposeOnFeedItem() throws {
    let dbURL = directory.appendingPathComponent("capture-tags.db")
    let db = try DatabaseManager.openDatabase(at: dbURL)
    let payloads = ClipPayloadStore(rootURL: directory.appendingPathComponent("capture-tags-payloads", isDirectory: true))
    let tagStore = ClipLibraryStore(dbPool: db.dbPool, payloads: payloads, defaults: testDefaults)
    Self.retainedStores.append(tagStore)

    let captureID = UUID()
    tagStore.setCaptureTags(["#UI设计", "Bug", "bug", "  "], for: captureID)
    let stored = try XCTUnwrap(tagStore.captureTags[captureID])
    XCTAssertEqual(ClipRecord.decodeTags(stored), ["ui设计", "bug"])

    let reloaded = ClipLibraryStore(dbPool: db.dbPool, payloads: payloads, defaults: testDefaults)
    Self.retainedStores.append(reloaded)
    XCTAssertEqual(reloaded.captureTags[captureID], stored)

    let record = CaptureHistoryRecord(
      id: captureID,
      filePath: "/tmp/shot.png",
      fileName: "shot.png",
      captureType: .screenshot,
      fileSize: 1024,
      capturedAt: Date(),
      width: 400,
      height: 300,
      isDeleted: false
    )
    let item = ClipFeedItem.capture(record, recognizedText: "hello", isFavorite: false, tagsStorage: stored)
    XCTAssertEqual(item.tags, ["ui设计", "bug"])
    XCTAssertTrue(item.searchableText.contains("ui设计"))

    tagStore.setCaptureTags([], for: captureID)
    XCTAssertNil(tagStore.captureTags[captureID])
  }

  func testLongPlainTextTruncatesInMemorySnapshotWhilePreservingFullSQLiteTextAndSearch() throws {
    let prefix = String(repeating: "a", count: 18_500)
    let hiddenToken = "RockshotUniqueLongTokenXYZ"
    let suffix = String(repeating: "b", count: 1_500)
    let longText = prefix + hiddenToken + suffix
    XCTAssertGreaterThan(longText.unicodeScalars.count, ClipRecord.inMemoryPlainTextMaxScalars)

    let inserted = try XCTUnwrap(store.ingest(snapshot(text: longText)))
    XCTAssertEqual(inserted.plainText?.unicodeScalars.count, longText.unicodeScalars.count)
    XCTAssertEqual(store.records.first?.plainText?.unicodeScalars.count, ClipRecord.inMemoryPlainTextMaxScalars)
    XCTAssertFalse(store.records.first?.plainText?.contains(hiddenToken) ?? true)

    // Mutation helpers must preserve full SQLite text and full length in fetchRecords / ClipPasteService
    store.toggleFavorite(id: inserted.id)
    store.markUsed(id: inserted.id)

    XCTAssertEqual(store.fullPlainText(for: inserted.id), longText)
    XCTAssertEqual(try store.fetchRecords().first?.plainText, longText)
    let fallbackText = ClipPasteService.plainText(of: .clip(try XCTUnwrap(store.records.first)))
    XCTAssertEqual(fallbackText?.unicodeScalars.count, ClipRecord.inMemoryPlainTextMaxScalars)

    // Cold reload also keeps in-memory store capped at 4096 scalars
    let reloaded = ClipLibraryStore(
      dbPool: try DatabaseManager.openDatabase(at: directory.appendingPathComponent("test.db")).dbPool,
      payloads: store.payloads,
      defaults: testDefaults
    )
    Self.retainedStores.append(reloaded)
    XCTAssertEqual(reloaded.records.first?.plainText?.unicodeScalars.count, ClipRecord.inMemoryPlainTextMaxScalars)
    XCTAssertEqual(reloaded.fullPlainText(for: inserted.id), longText)

    // SQL fallback matches tokens located past the 4096-scalar in-memory window
    let matchedIDs = reloaded.matchingLongClipIDs(containingAllWords: [hiddenToken.lowercased()])
    XCTAssertEqual(matchedIDs, Set([inserted.id]))
    XCTAssertTrue(reloaded.matchingLongClipIDs(containingAllWords: ["absenttoken999"]).isEmpty)
  }
}
