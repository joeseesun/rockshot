//
//  RockshotBenchmarkTests.swift
//  RockshotTests
//
//  [INPUT]: ClipLibraryStore, ClipboardPanelViewModel, ClipboardSnapshotReader, ClipPayloadStore, ClipSearchQuery
//  [OUTPUT]: RockshotBenchmarkTests（可重复的基线与优化后性能/磁盘/往返正确性基准测试）
//  [POS]: 性能与内存优化的实证度量锚点，输出 7 次运行的 median / min-max / 正确性校验。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import CoreGraphics
import GRDB
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Rockshot

@MainActor
final class RockshotBenchmarkTests: XCTestCase {
  private static var retainedViewModels: [ClipboardPanelViewModel] = []
  private static var retainedStores: [ClipLibraryStore] = []
  private static var retainedCaptureStores: [CaptureHistoryStore] = []

  func testEndToEndBenchmarks() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("RockshotBench-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbManager = try DatabaseManager.openDatabase(at: tempDir.appendingPathComponent("bench.db"))
    defer { try? dbManager.dbPool.close() }
    let payloadStore = ClipPayloadStore(rootURL: tempDir.appendingPathComponent("payloads", isDirectory: true))
    let store = ClipLibraryStore(dbPool: dbManager.dbPool, payloads: payloadStore)
    let captures = CaptureHistoryStore(databasePoolProvider: { [dbPool = dbManager.dbPool] in dbPool })
    captures.userDefaults = UserDefaults(suiteName: "RockshotBench-\(UUID().uuidString)") ?? .standard
    captures.userDefaults.set(true, forKey: PreferencesKeys.historyEnabled)
    Self.retainedStores.append(store)
    Self.retainedCaptureStores.append(captures)

    // 1. Seed 1,200 realistic clips directly in one transaction (text + code + OCR + files)
    let baseDate = Date(timeIntervalSince1970: 1_765_000_000)
    var seededIDs: [UUID] = []
    let existingSampleFile = tempDir.appendingPathComponent("sample.txt")
    try Data("sample".utf8).write(to: existingSampleFile)

    try dbManager.dbPool.write { db in
      for i in 0..<1200 {
        let id = UUID()
        seededIDs.append(id)
        let isHit = (i % 40 == 0)
        let isFile = (i % 10 == 3)
        let body = isHit
          ? "Quarterly Invoice #2026-\(i) for Rockshot Enterprise deployment — latency p99 verified at 0.8ms. 发票抬头：向阳乔木科技有限公司，金额 ¥\(1000 + i).00"
          : String(
              repeating: "func renderFrame\(i)(width: Int, height: Int) -> Bool { return width * height > \(i) }\n季度架构评审纪要与渲染管线检查项第 \(i) 节。",
              count: 6
            )
        let record = ClipRecord(
          id: id,
          kind: isFile ? .file : (i % 3 == 0 ? .code : .text),
          title: String(body.prefix(120)),
          plainText: isFile ? nil : body,
          ocrText: i % 4 == 0 ? "截图识别索引段落 \(i): System Settings > Privacy & Security > Screen Recording \(isHit ? "invoice 2026 rockshot" : "")" : nil,
          contentHash: "hash-\(i)",
          sourceAppBundleID: i % 2 == 0 ? "com.apple.dt.Xcode" : "com.google.Chrome",
          sourceAppName: i % 2 == 0 ? "Xcode" : "Chrome",
          createdAt: baseDate.addingTimeInterval(Double(i)),
          lastUsedAt: baseDate.addingTimeInterval(Double(i)),
          useCount: 0,
          isFavorite: i % 15 == 0,
          tagsStorage: i % 12 == 0 ? "work\ndesign" : "",
          byteSize: Int64(body.utf8.count),
          imageWidth: nil,
          imageHeight: nil,
          filePaths: isFile ? existingSampleFile.path : nil
        )
        try record.insert(db)
      }
    }
    store.refreshRecords()

    let viewModel = ClipboardPanelViewModel(store: store, captures: captures, monitor: .shared)
    Self.retainedViewModels.append(viewModel)
    XCTAssertEqual(viewModel.flatItems.count, 1200)

    // Warmup
    store.markUsed(id: seededIDs[0])
    store.refreshRecords()

    // ---- Benchmark 1: Feed rebuild on single-clip mutation (1,200 items) ----
    var mutationSamplesMs: [Double] = []
    for trial in 0..<7 {
      let targetID = seededIDs[(trial * 97) % seededIDs.count]
      var updated = store.records
      if let idx = updated.firstIndex(where: { $0.id == targetID }) {
        updated[idx].useCount += 1
        updated[idx].lastUsedAt = Date()
      }
      let t0 = CFAbsoluteTimeGetCurrent()
      store.markUsed(id: targetID)
      store.refreshRecords()
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      mutationSamplesMs.append(elapsedMs)
      XCTAssertEqual(viewModel.flatItems.count, 1200)
      _ = updated
    }

    // ---- Benchmark 2: 25 multi-token search passes across 1,200 items ----
    let entriesItems = viewModel.flatItems
    var searchSamplesMs: [Double] = []
    var hitCount = 0
    for _ in 0..<7 {
      let t0 = CFAbsoluteTimeGetCurrent()
      var localHits = 0
      for pass in 0..<25 {
        let q = ClipSearchQuery(pass % 2 == 0 ? "invoice 2026 rockshot" : "from:xcode renderframe")
        for item in entriesItems where q.matches(item) {
          localHits += 1
        }
      }
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      searchSamplesMs.append(elapsedMs)
      hitCount = localHits
    }
    XCTAssertGreaterThan(hitCount, 0)

    // ---- Benchmark 2b: 25 live ClipboardPanelViewModel keystroke filter passes across 1,200 items ----
    var viewModelSearchSamplesMs: [Double] = []
    var viewModelHitCount = 0
    for _ in 0..<7 {
      let t0 = CFAbsoluteTimeGetCurrent()
      var localVMHits = 0
      for pass in 0..<25 {
        viewModel.queryText = (pass % 2 == 0) ? "invoice 2026 rockshot" : "app:xcode renderframe"
        localVMHits += viewModel.flatItems.count
      }
      viewModel.queryText = ""
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      viewModelSearchSamplesMs.append(elapsedMs)
      viewModelHitCount = localVMHits
    }
    XCTAssertGreaterThan(viewModelHitCount, 0)

    // ---- Benchmark 3: Retina image (2000x1300) pasteboard read + payload save + disk usage ----
    let width = 2000
    let height = 1300
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    // Draw non-trivial gradient/bars so PNG is realistic (~150-400 KB) while TIFF is ~10.4 MB
    for band in 0..<40 {
      ctx.setFillColor(
        red: CGFloat((band * 29) % 255) / 255.0,
        green: CGFloat((band * 67) % 255) / 255.0,
        blue: CGFloat((band * 131) % 255) / 255.0,
        alpha: 1.0
      )
      ctx.fill(CGRect(x: 0, y: band * (height / 40), width: width, height: height / 40))
    }
    let cgImage = try XCTUnwrap(ctx.makeImage())
    let pngData = try XCTUnwrap(ImageEncoderSupport.encodePNG(cgImage))
    let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
    let tiffData = try XCTUnwrap(bitmapRep.tiffRepresentation)

    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    pb.clearContents()
    let pbItem = NSPasteboardItem()
    pbItem.setData(tiffData, forType: .tiff)
    pbItem.setData(pngData, forType: .png)
    XCTAssertTrue(pb.writeObjects([pbItem]))

    var imageIngestSamplesMs: [Double] = []
    var lastSavedID = UUID()
    for trial in 0..<7 {
      let clipID = UUID()
      if trial == 6 { lastSavedID = clipID }
      let t0 = CFAbsoluteTimeGetCurrent()
      let snap = try XCTUnwrap(ClipboardSnapshotReader.read(from: pb, sourceApp: nil))
      _ = snap.contentHash
      try payloadStore.save(snap, id: clipID)
      let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
      imageIngestSamplesMs.append(elapsedMs)
      if trial < 6 {
        payloadStore.delete(id: clipID)
      }
    }

    let savedBytes = payloadStore.diskUsageBytes()
    let verifyPB = NSPasteboard.withUniqueName()
    defer { verifyPB.releaseGlobally() }
    XCTAssertTrue(payloadStore.write(id: lastSavedID, to: verifyPB))
    let reloadedImage = try XCTUnwrap(NSImage(pasteboard: verifyPB))
    XCTAssertEqual(Int(reloadedImage.representations.first?.pixelsWide ?? 0), width)
    XCTAssertEqual(Int(reloadedImage.representations.first?.pixelsHigh ?? 0), height)

    func stats(_ values: [Double]) -> String {
      let sorted = values.sorted()
      let med = sorted[sorted.count / 2]
      return String(format: "median=%.3fms min=%.3fms max=%.3fms", med, sorted.first ?? 0, sorted.last ?? 0)
    }

    let summary = """
    === ROCKSHOT BENCHMARK REPORT ===
    1. feed_mutation_1200_items:           \(stats(mutationSamplesMs))
    2. raw_query_matches_25x_1200_items:   \(stats(searchSamplesMs)) (hits=\(hitCount))
    3. viewmodel_keystroke_25x_1200_items: \(stats(viewModelSearchSamplesMs)) (hits=\(viewModelHitCount))
    4. retina_image_ingest:                \(stats(imageIngestSamplesMs))
    5. single_image_disk_bytes:            \(savedBytes) bytes (png=\(pngData.count), raw_tiff=\(tiffData.count))
    =================================
    """
    print(summary)
    try summary.write(
      to: URL(fileURLWithPath: "/tmp/rockshot_bench_latest.txt"),
      atomically: true,
      encoding: .utf8
    )
  }
}
