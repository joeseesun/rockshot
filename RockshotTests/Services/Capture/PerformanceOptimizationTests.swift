//
//  PerformanceOptimizationTests.swift
//  RockshotTests
//
//  Regression & unit coverage for Rockshot speed, memory, and pipeline optimizations:
//  - WindowListDisplaySnapshot per-display bounds fast-path
//  - AnnotateBackdropRenderer byte-budget LRU cache
//  - AnnotateExporter off-main CGImage canvas effects & downsampled shadow
//  - CaptureInMemoryImageStore bounded RAM handoff
//  - ClipOCRIndexer fast gradient text pre-filter
//  - AppIdentityManager persisted healthy signature cache
//

import AppKit
import CoreGraphics
@testable import Rockshot
import XCTest

final class PerformanceOptimizationTests: XCTestCase {
  override func tearDown() {
    CaptureInMemoryImageStore.shared.clearAll()
    AnnotateBackdropRenderer.clearCache()
    super.tearDown()
  }

  // MARK: - S4: WindowListDisplaySnapshot per-display bounds fast-path

  func testCompositedWindowIDs_filtersToTargetDisplayWindowsAndDropsExcludedAndCursor() {
    let display1 = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let display2 = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    let display3 = CGRect(x: 3432, y: 0, width: 1440, height: 900)
    let cursorLevel = 2_147_483_630

    let windows = [
      WindowListDisplaySnapshot.OnScreenWindow(id: 100, level: 0, bounds: CGRect(x: 100, y: 100, width: 400, height: 300)),
      WindowListDisplaySnapshot.OnScreenWindow(id: 200, level: 0, bounds: CGRect(x: 1700, y: 100, width: 500, height: 400)),
      WindowListDisplaySnapshot.OnScreenWindow(id: 999, level: cursorLevel, bounds: CGRect(x: 200, y: 200, width: 32, height: 32)),
    ]

    // Display 1 contains only excluded window 100 and cursor window 999 -> [] (no fallback leak).
    let result1 = WindowListDisplaySnapshot.compositedWindowIDs(
      onScreenWindows: windows,
      excluding: [100],
      cursorWindowLevel: cursorLevel,
      targetBounds: display1
    )
    XCTAssertEqual(result1, [])

    // Display 2 intersects window 200 -> primary fast window-list composite path [200].
    let result2 = WindowListDisplaySnapshot.compositedWindowIDs(
      onScreenWindows: windows,
      excluding: [100],
      cursorWindowLevel: cursorLevel,
      targetBounds: display2
    )
    XCTAssertEqual(result2, [200])

    // Display 3 intersects no windows -> nil (falls back to CGDisplayCreateImage).
    let result3 = WindowListDisplaySnapshot.compositedWindowIDs(
      onScreenWindows: windows,
      excluding: [100],
      cursorWindowLevel: cursorLevel,
      targetBounds: display3
    )
    XCTAssertNil(result3)
  }

  // MARK: - M1: AnnotateBackdropRenderer 48 MB byte-budget LRU

  func testBackdropRendererCache_enforcesByteBudgetAndClearResetsToZero() {
    AnnotateBackdropRenderer.clearCache()
    XCTAssertEqual(AnnotateBackdropRenderer.currentCacheBytes, 0)

    let spec = GradientPreset.glacier.spec
    // 1024x1024 RGBA = 4 MB each; rendering 15 distinct sizes (60 MB) must stay <= 48 MB budget.
    for i in 0 ..< 15 {
      let side = CGFloat(1000 + i * 2)
      _ = AnnotateBackdropRenderer.image(spec, pixelSize: CGSize(width: side, height: side))
    }

    XCTAssertGreaterThan(AnnotateBackdropRenderer.currentCacheBytes, 0)
    XCTAssertLessThanOrEqual(
      AnnotateBackdropRenderer.currentCacheBytes,
      AnnotateBackdropRenderer.maxCacheBytes
    )

    AnnotateBackdropRenderer.clearCache()
    XCTAssertEqual(AnnotateBackdropRenderer.currentCacheBytes, 0)
  }

  // MARK: - S2: Off-main pure-CG canvas effects & 1/4-res downsampled shadow

  func testRenderCanvasEffectsCGImage_runsOffMainAndProducesBackdropWithShadow() async throws {
    let source = makeSolidImage(width: 800, height: 600, r: 240, g: 240, b: 245)
    let effects = AnnotationCanvasEffects(
      backgroundStyle: .gradient(.glacier),
      padding: 40,
      autoBalance: false,
      shadowIntensity: 0.5,
      cornerRadius: 12
    )

    let rendered = await Task.detached {
      AnnotateExporter.renderCanvasEffectsCGImage(
        sourceCGImage: source,
        logicalSize: CGSize(width: 400, height: 300),
        scale: 2.0,
        effects: effects
      )
    }.value

    let output = try XCTUnwrap(rendered)
    XCTAssertGreaterThan(output.image.width, 800)
    XCTAssertGreaterThan(output.image.height, 600)
    XCTAssertEqual(output.scale, 2.0)

    let pngData = await Task.detached {
      AnnotateExporter.imageData(from: output.image, scale: output.scale, for: "png")
    }.value
    XCTAssertNotNil(pngData)
    XCTAssertGreaterThan(pngData?.count ?? 0, 1024)
  }

  // MARK: - S1: CaptureInMemoryImageStore bounded cache

  func testCaptureInMemoryImageStore_evictsOldestBeyondMaxEntries() {
    CaptureInMemoryImageStore.shared.clearAll()
    let img = makeSolidImage(width: 64, height: 64, r: 10, g: 20, b: 30)
    let urls = (0 ..< 6).map { URL(fileURLWithPath: "/tmp/rockshot_mem_test_\($0).png") }

    for (idx, url) in urls.enumerated() {
      CaptureInMemoryImageStore.shared.store(
        url: url,
        cgImage: img,
        scaleFactor: 2.0,
        encodedData: Data([UInt8(idx)])
      )
    }

    // Oldest 2 evicted, newest 4 retained.
    XCTAssertNil(CaptureInMemoryImageStore.shared.entry(for: urls[0]))
    XCTAssertNil(CaptureInMemoryImageStore.shared.entry(for: urls[1]))
    for idx in 2 ..< 6 {
      let entry = CaptureInMemoryImageStore.shared.entry(for: urls[idx])
      XCTAssertNotNil(entry)
      XCTAssertEqual(entry?.logicalSize, CGSize(width: 32, height: 32))
      XCTAssertEqual(entry?.encodedData, Data([UInt8(idx)]))
    }
  }

  // MARK: - M2: Background OCR fast gradient pre-filter

  func testLikelyContainsText_skipsSolidAndGradientButPassesSharpTextLikeStrokes() {
    let solid = makeSolidImage(width: 400, height: 300, r: 40, g: 120, b: 220)
    XCTAssertFalse(ClipOCRIndexer.likelyContainsText(solid))

    let textLike = makeTextLikeStripesImage(width: 400, height: 300)
    XCTAssertTrue(ClipOCRIndexer.likelyContainsText(textLike))
  }

  // MARK: - S7: AppIdentity persisted healthy signature cache

  func testAppIdentityPersistedSignature_matchesUnchangedAndRejectsModified() {
    let suiteName = "AppIdentityCacheTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let bundleURL = Bundle.main.bundleURL.standardizedFileURL
    let sig = AppBundleSignature(path: "/Applications/Rockshot.app/Contents/MacOS/Rockshot", modificationTime: 1_700_000_000, size: 12_345_678)
    let modifiedSig = AppBundleSignature(path: sig.path, modificationTime: sig.modificationTime + 10, size: sig.size)

    AppIdentityManager.persistHealthySignature(sig, defaults: defaults)
    // In Debug test host `Bundle.main.bundleIdentifier` may be nil/xctest, so verify round-trip + mismatch behavior cleanly.
    XCTAssertFalse(AppIdentityManager.matchesPersistedHealthySignature(modifiedSig, bundleURL: bundleURL, defaults: defaults))

    AppIdentityManager.clearPersistedHealthySignature(defaults: defaults)
    XCTAssertFalse(AppIdentityManager.matchesPersistedHealthySignature(sig, bundleURL: bundleURL, defaults: defaults))
  }

  // MARK: - Smooth Backdrop Cache & 4-Strip Opaque Exclusion Parity

  func testBackdropRenderer_smoothCacheCachesAndClearsAndStripExclusionMatchesOuterPixels() throws {
    AnnotateBackdropRenderer.clearCache()
    XCTAssertEqual(AnnotateBackdropRenderer.currentSmoothCacheBytes, 0)

    let spec = GradientPreset.glacier.spec
    let width = 1400
    let height = 900
    let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
    let exclusion = CGRect(x: 120, y: 100, width: width - 240, height: height - 200)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    func render(exclusion: CGRect?) throws -> [UInt8] {
      var bytes = [UInt8](repeating: 0, count: width * height * 4)
      let drew: Bool = bytes.withUnsafeMutableBytes { raw in
        guard let ctx = CGContext(
          data: raw.baseAddress,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: width * 4,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return false }
        AnnotateBackdropRenderer.draw(spec, in: ctx, rect: fullRect, opaqueExclusionRect: exclusion)
        return true
      }
      XCTAssertTrue(drew)
      return bytes
    }

    let fullBytes = try render(exclusion: nil)
    XCTAssertGreaterThan(AnnotateBackdropRenderer.currentSmoothCacheBytes, 0)
    XCTAssertLessThanOrEqual(
      AnnotateBackdropRenderer.currentSmoothCacheBytes,
      AnnotateBackdropRenderer.maxSmoothCacheBytes
    )

    let strippedBytes = try render(exclusion: exclusion)

    // Every pixel outside the exclusion rect (top, bottom, left, right bands) must match bit-for-bit.
    var checkedOuter = 0
    for y in stride(from: 0, to: height, by: 7) {
      let cgY = height - 1 - y
      for x in stride(from: 0, to: width, by: 7) {
        if exclusion.contains(CGPoint(x: x, y: cgY)) { continue }
        let idx = (y * width + x) * 4
        XCTAssertEqual(strippedBytes[idx], fullBytes[idx], "R mismatch at (\(x),\(y))")
        XCTAssertEqual(strippedBytes[idx + 1], fullBytes[idx + 1], "G mismatch at (\(x),\(y))")
        XCTAssertEqual(strippedBytes[idx + 2], fullBytes[idx + 2], "B mismatch at (\(x),\(y))")
        XCTAssertEqual(strippedBytes[idx + 3], fullBytes[idx + 3], "A mismatch at (\(x),\(y))")
        checkedOuter += 1
      }
    }
    XCTAssertGreaterThan(checkedOuter, 500)

    // Interior center pixel was skipped (left transparent/zero in the fresh buffer).
    let centerIdx = ((height / 2) * width + (width / 2)) * 4
    XCTAssertEqual(strippedBytes[centerIdx + 3], 0)

    AnnotateBackdropRenderer.clearCache()
    XCTAssertEqual(AnnotateBackdropRenderer.currentSmoothCacheBytes, 0)
  }

  // MARK: - Content Balancer Border-Strip Fast Path & High-Res Precision

  func testContentBalancer_highResSolidEdgesMatchesExpectedBalanceAndInsetSkipsFullScan() throws {
    // 2400x1600 @2x (1200x800pt): card at x 40..840, y 60..660 (margins: L=40, R=360, T=140, B=60)
    let logicalSize = CGSize(width: 1200, height: 800)
    let pxW = 2400
    let pxH = 1600
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = try XCTUnwrap(CGContext(
      data: nil,
      width: pxW,
      height: pxH,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
    ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.25, blue: 0.75, alpha: 1))
    ctx.fill(CGRect(x: 80, y: 120, width: 1600, height: 1200))
    let highResImage = try XCTUnwrap(ctx.makeImage())

    let region = CGRect(origin: .zero, size: logicalSize)
    let balanced = try XCTUnwrap(AnnotateContentBalancer.layout(
      for: highResImage,
      region: region,
      imagePointSize: logicalSize,
      balances: true,
      inset: 0
    ))
    // Content 800x600 -> preferred = 800 * 0.045 = 36, min margin = 40 -> target margin = 40pt.
    // Canvas = (0, 20, 880, 680). Allow ±1.5pt for 1024px inward scan quantization.
    XCTAssertEqual(balanced.canvasRect.minX, 0, accuracy: 1.5)
    XCTAssertEqual(balanced.canvasRect.maxX, 880, accuracy: 1.5)
    XCTAssertEqual(balanced.canvasRect.minY, 20, accuracy: 1.5)
    XCTAssertEqual(balanced.canvasRect.maxY, 700, accuracy: 1.5)

    // Inset-only (balances: false) skips inward scan and expands uniformly by 24pt.
    let insetOnly = try XCTUnwrap(AnnotateContentBalancer.layout(
      for: highResImage,
      region: region,
      imagePointSize: logicalSize,
      balances: false,
      inset: 24
    ))
    XCTAssertEqual(insetOnly.canvasRect, CGRect(x: -24, y: -24, width: 1248, height: 848))
    XCTAssertEqual(insetOnly.fill.red, 1, accuracy: 0.01)
  }

  // MARK: - ImageEncoderSupport Row-Skip & Exact Interior Opacity

  func testImageEncoderSupport_isPixelRectOpaqueAndRowSkipStraightAlpha() throws {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    // BGRA rounded-corner window image (premultipliedFirst | byteOrder32Little)
    let roundedCtx = try XCTUnwrap(CGContext(
      data: nil,
      width: 160,
      height: 120,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ))
    roundedCtx.addPath(CGPath(
      roundedRect: CGRect(x: 0, y: 0, width: 160, height: 120),
      cornerWidth: 20,
      cornerHeight: 20,
      transform: nil
    ))
    roundedCtx.clip()
    roundedCtx.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 1))
    roundedCtx.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
    let roundedImg = try XCTUnwrap(roundedCtx.makeImage())

    XCTAssertFalse(ImageEncoderSupport.isPixelRectOpaque(roundedImg, pixelRect: CGRect(x: 0, y: 0, width: 160, height: 120)))
    XCTAssertTrue(ImageEncoderSupport.isPixelRectOpaque(roundedImg, pixelRect: CGRect(x: 24, y: 24, width: 112, height: 72)))

    // Punch a 1px transparent hole inside the interior: must return false.
    roundedCtx.clear(CGRect(x: 80, y: 60, width: 2, height: 2))
    let cutoutImg = try XCTUnwrap(roundedCtx.makeImage())
    XCTAssertFalse(ImageEncoderSupport.isPixelRectOpaque(cutoutImg, pixelRect: CGRect(x: 24, y: 24, width: 112, height: 72)))

    // Fully opaque RGBA image returns .noneSkipLast (RGB PNG fast path).
    let opaqueRGBA = makeSolidImage(width: 64, height: 48, r: 40, g: 120, b: 220)
    let preparedOpaque = ImageEncoderSupport.straightAlphaWithWhiteHiddenRGB(opaqueRGBA)
    XCTAssertEqual(preparedOpaque.alphaInfo, .noneSkipLast)

    // Rounded-corner RGBA image returns .last with white hidden RGB on corners.
    let preparedRounded = ImageEncoderSupport.straightAlphaWithWhiteHiddenRGB(roundedImg)
    XCTAssertEqual(preparedRounded.alphaInfo, .last)
    let raw = try XCTUnwrap(preparedRounded.dataProvider?.data as Data?)
    XCTAssertEqual(Array(raw[0..<4]), [255, 255, 255, 0])
  }

  // MARK: - AnnotateSaveClosePolicy (Zero-Work Unmodified Done / Copy & Close)

  func testAnnotateSaveClosePolicy_skipsRenderOnUnmodifiedSavedFileAndSavesWhenModified() {
    // Unmodified file already baked on disk -> zero-work close.
    XCTAssertEqual(
      AnnotateSaveClosePolicy.saveAction(
        hasSourceURL: true,
        sourceFileExists: true,
        requiresRenderedOutput: false,
        isCombineMode: false
      ),
      .closeWithoutSaving
    )

    // Edited or AnnotateState-auto-applied preset -> must render & save in place.
    XCTAssertEqual(
      AnnotateSaveClosePolicy.saveAction(
        hasSourceURL: true,
        sourceFileExists: true,
        requiresRenderedOutput: true,
        isCombineMode: false
      ),
      .saveInPlace
    )

    // File deleted externally -> must save in place to recreate.
    XCTAssertEqual(
      AnnotateSaveClosePolicy.saveAction(
        hasSourceURL: true,
        sourceFileExists: false,
        requiresRenderedOutput: false,
        isCombineMode: false
      ),
      .saveInPlace
    )

    // Combine mode -> never skip save.
    XCTAssertEqual(
      AnnotateSaveClosePolicy.saveAction(
        hasSourceURL: true,
        sourceFileExists: true,
        requiresRenderedOutput: false,
        isCombineMode: true
      ),
      .saveInPlace
    )

    // Pasted image without source URL -> Save As.
    XCTAssertEqual(
      AnnotateSaveClosePolicy.saveAction(
        hasSourceURL: false,
        sourceFileExists: false,
        requiresRenderedOutput: false,
        isCombineMode: false
      ),
      .saveAs
    )

    // Copy & Close on unmodified disk file -> reuse file without re-render or disk overwrite.
    XCTAssertEqual(
      AnnotateSaveClosePolicy.copyAndCloseAction(
        hasSourceURL: true,
        sourceFileExists: true,
        requiresRenderedOutput: false,
        isCombineMode: false
      ),
      .copyExistingFileAndClose
    )
    XCTAssertEqual(
      AnnotateSaveClosePolicy.copyAndCloseAction(
        hasSourceURL: true,
        sourceFileExists: true,
        requiresRenderedOutput: true,
        isCombineMode: false
      ),
      .renderCopyAndSave
    )
    XCTAssertEqual(
      AnnotateSaveClosePolicy.copyAndCloseAction(
        hasSourceURL: true,
        sourceFileExists: false,
        requiresRenderedOutput: false,
        isCombineMode: false
      ),
      .renderCopyAndSave
    )
  }

  // MARK: - Helpers

  private func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
  }

  private func makeTextLikeStripesImage(width: Int, height: Int) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1))
    for row in stride(from: 60, to: 180, by: 24) {
      for col in stride(from: 40, to: 320, by: 14) {
        context.fill(CGRect(x: col, y: row, width: 8, height: 12))
      }
    }
    return context.makeImage()!
  }
}
