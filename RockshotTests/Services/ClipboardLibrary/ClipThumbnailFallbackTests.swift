//
//  ClipThumbnailFallbackTests.swift
//  RockshotTests
//
//  [INPUT]: ClipPayloadStore.makeThumbnail / save / ensureThumbnail；ClipRepresentation
//  [OUTPUT]: 剪贴缩略图回退与自愈的回归测试
//  [POS]: 复现微信（Qt）复制图片的剪贴板：临时文件 URL + TIFF 字节。文件读不出时，
//         旧版只试文件、不回退剪贴板字节，卡片永远没有预览。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
@testable import Rockshot
import XCTest

final class ClipThumbnailFallbackTests: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("ClipThumbnailFallbackTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  // ------------------------------------------------------------
  // 夹具
  // ------------------------------------------------------------

  private func makeTIFFData(width: Int = 64, height: Int = 40) throws -> Data {
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.systemTeal.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return try XCTUnwrap(rep.tiffRepresentation)
  }

  /// 扩展名是 .png、内容解不出：模拟读不到的他人容器文件或写了一半的临时文件。
  private func makeUndecodableImageFile() throws -> URL {
    let url = directory.appendingPathComponent("6fe8bbded4b66d1efa0437e70efeeee8.png")
    try Data("not an image".utf8).write(to: url)
    return url
  }

  /// 微信复制图片时剪贴板的样子：一个 item 里有文件 URL、空的 Qt 类型和 TIFF。
  private func weChatItems(fileURL: URL, tiff: Data) -> [[ClipRepresentation]] {
    [[
      ClipRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(fileURL.absoluteString.utf8)),
      ClipRepresentation(type: "com.trolltech.anymime.text--uri-list", data: Data()),
      ClipRepresentation(type: NSPasteboard.PasteboardType.tiff.rawValue, data: tiff),
      ClipRepresentation(type: "com.trolltech.anymime.application--x-qt-image", data: Data()),
    ]]
  }

  // ------------------------------------------------------------
  // 测试
  // ------------------------------------------------------------

  func testFallsBackToPasteboardImageWhenFileCannotBeDecoded() throws {
    let file = try makeUndecodableImageFile()
    let items = weChatItems(fileURL: file, tiff: try makeTIFFData())

    let thumb = try XCTUnwrap(ClipPayloadStore.makeThumbnail(fileURLs: [file], items: items))
    XCTAssertEqual(thumb.width, 64)
    XCTAssertEqual(thumb.height, 40)
  }

  func testFindsImageRepresentationInLaterPasteboardItem() throws {
    let items: [[ClipRepresentation]] = [
      [ClipRepresentation(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("caption".utf8))],
      [ClipRepresentation(type: NSPasteboard.PasteboardType.tiff.rawValue, data: try makeTIFFData())],
    ]
    XCTAssertNotNil(ClipPayloadStore.makeThumbnail(fileURLs: [], items: items))
  }

  func testCandidatesPreferFileThenNonTIFFThenTIFF() throws {
    let file = directory.appendingPathComponent("a.png")
    let items: [[ClipRepresentation]] = [[
      ClipRepresentation(type: NSPasteboard.PasteboardType.tiff.rawValue, data: Data([1])),
      ClipRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: Data([2])),
      ClipRepresentation(type: "com.trolltech.anymime.application--x-qt-image", data: Data()),
    ]]
    XCTAssertEqual(ClipPayloadStore.thumbnailCandidates(fileURLs: [file], items: items).count, 3)
    XCTAssertEqual(ClipPayloadStore.thumbnailCandidates(fileURLs: [], items: items).count, 2)
  }

  func testSaveWritesThumbnailForWeChatSnapshot() throws {
    let store = ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    let file = try makeUndecodableImageFile()
    let snapshot = ClipboardSnapshot(
      items: weChatItems(fileURL: file, tiff: try makeTIFFData()),
      plainText: nil,
      fileURLs: [file],
      hasImageData: true,
      hasRichText: false,
      imageSize: CGSize(width: 64, height: 40),
      sourceAppBundleID: "com.tencent.xinWeChat",
      sourceAppName: "WeChat"
    )
    let id = UUID()
    try store.save(snapshot, id: id)
    XCTAssertNotNil(store.thumbnailURL(for: id))
  }

  func testEnsureThumbnailRepairsEntrySavedWithoutOne() throws {
    let store = ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    let file = try makeUndecodableImageFile()
    let snapshot = ClipboardSnapshot(
      items: weChatItems(fileURL: file, tiff: try makeTIFFData()),
      plainText: nil, fileURLs: [file], hasImageData: true, hasRichText: false,
      imageSize: nil, sourceAppBundleID: nil, sourceAppName: nil
    )
    let id = UUID()
    try store.save(snapshot, id: id)
    // 模拟旧版入库：没有缩略图。
    if let thumb = store.thumbnailURL(for: id) { try FileManager.default.removeItem(at: thumb) }
    XCTAssertNil(store.thumbnailURL(for: id))

    XCTAssertNotNil(store.ensureThumbnail(id: id, fileURLs: [file]))
    XCTAssertNotNil(store.thumbnailURL(for: id))
  }

  func testEnsureThumbnailReturnsNilForMissingEntry() {
    let store = ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    XCTAssertNil(store.ensureThumbnail(id: UUID(), fileURLs: []))
  }

  func testMaterializeEditorImageFallsBackWhenFileCannotBeDecoded() throws {
    let store = ClipPayloadStore(rootURL: directory.appendingPathComponent("payloads", isDirectory: true))
    let badFile = try makeUndecodableImageFile()
    let snapshot = ClipboardSnapshot(
      items: weChatItems(fileURL: badFile, tiff: try makeTIFFData()),
      plainText: nil, fileURLs: [badFile], hasImageData: true, hasRichText: false,
      imageSize: CGSize(width: 64, height: 40), sourceAppBundleID: "com.tencent.xinWeChat", sourceAppName: "WeChat"
    )
    let id = UUID()
    try store.save(snapshot, id: id)

    let editorURL = try XCTUnwrap(store.materializeEditorImageURL(id: id, fallbackFileURL: badFile))
    XCTAssertNotEqual(editorURL, badFile)
    XCTAssertTrue(editorURL.lastPathComponent.hasPrefix("Rockshot_Clip_"))
    XCTAssertEqual(editorURL.pathExtension, "png")
    XCTAssertNotNil(NSImage(contentsOf: editorURL))
  }
}
