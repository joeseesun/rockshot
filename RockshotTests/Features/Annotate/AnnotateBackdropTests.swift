//
//  AnnotateBackdropTests.swift
//  RockshotTests
//
//  Backdrop renderer, adaptive palette, auto-balance/inset layout and frame styles.
//  Set ROCKSHOT_BACKDROP_PREVIEW_DIR to write a contact sheet and sample exports as PNGs.
//

import AppKit
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class AnnotateBackdropTests: XCTestCase {
  private static var retainedStates: [AnnotateState] = []

  // MARK: - Fixtures

  private let white = RGBAPixel(r: 255, g: 255, b: 255, a: 255)
  private let ink = RGBAPixel(r: 20, g: 20, b: 30, a: 255)

  /// White bitmap with an ink block at the given pixel insets.
  private func bitmap(width: Int, height: Int, left: Int, right: Int, top: Int, bottom: Int) -> RGBABitmap {
    var pixels = [RGBAPixel](repeating: white, count: width * height)
    for y in top ..< (height - bottom) {
      for x in left ..< (width - right) {
        pixels[y * width + x] = ink
      }
    }
    return RGBABitmap(width: width, height: height, pixels: pixels)
  }

  /// A screenshot-like CGImage: solid edge color with a darker card off-center.
  private func screenshot(
    size: CGSize,
    edge: NSColor,
    card: CGRect,
    cardColor: NSColor = NSColor(srgbRed: 0.1, green: 0.32, blue: 0.85, alpha: 1)
  ) -> CGImage {
    let context = CGContext(
      data: nil,
      width: Int(size.width),
      height: Int(size.height),
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(edge.cgColor)
    context.fill(CGRect(origin: .zero, size: size))
    context.setFillColor(cardColor.cgColor)
    context.addPath(CGPath(roundedRect: card, cornerWidth: 18, cornerHeight: 18, transform: nil))
    context.fillPath()
    context.setFillColor(NSColor.white.cgColor)
    context.fill(card.insetBy(dx: 30, dy: 40).offsetBy(dx: 0, dy: 20).insetBy(dx: 0, dy: card.height * 0.3))
    return context.makeImage()!
  }

  // MARK: - Analysis

  func testAnalyzeFindsContentInsets() throws {
    let analysis = try XCTUnwrap(
      AnnotateContentBalancer.analyze(bitmap(width: 120, height: 80, left: 10, right: 50, top: 5, bottom: 30))
    )
    XCTAssertEqual(analysis.left, 10)
    XCTAssertEqual(analysis.right, 50)
    XCTAssertEqual(analysis.top, 5)
    XCTAssertEqual(analysis.bottom, 30)
    XCTAssertEqual(analysis.edgeColor.red, 1, accuracy: 0.01)
  }

  func testAnalyzeRejectsContentTouchingAnEdge() {
    XCTAssertNil(AnnotateContentBalancer.analyze(bitmap(width: 120, height: 80, left: 0, right: 50, top: 5, bottom: 30)))
  }

  func testAnalyzeRejectsUniformImage() {
    let pixels = [RGBAPixel](repeating: white, count: 40 * 40)
    XCTAssertNil(AnnotateContentBalancer.analyze(RGBABitmap(width: 40, height: 40, pixels: pixels)))
  }

  func testAnalyzeIgnoresStrayNoisePixels() throws {
    var bitmap = bitmap(width: 400, height: 200, left: 100, right: 100, top: 50, bottom: 50)
    // One stray dark pixel in the top margin must not count as content.
    var pixels = (0 ..< 400 * 200).map { bitmap.pixel($0 % 400, $0 / 400) }
    pixels[10 * 400 + 30] = ink
    bitmap = RGBABitmap(width: 400, height: 200, pixels: pixels)
    let analysis = try XCTUnwrap(AnnotateContentBalancer.analyze(bitmap))
    XCTAssertEqual(analysis.top, 50)
  }

  // MARK: - Layout

  func testBalancedMarginMovesTowardComfortableSpacing() {
    let content = CGSize(width: 400, height: 300)
    // Preferred = 4.5% of 400 = 18. Smallest 4, largest 60 -> 18.
    XCTAssertEqual(AnnotateContentBalancer.balancedMargin([4, 60, 10, 30], contentSize: content), 18)
    // All margins wide: trim down to the narrowest.
    XCTAssertEqual(AnnotateContentBalancer.balancedMargin([40, 60, 50, 45], contentSize: content), 40)
    // All margins tight: grow up to the widest.
    XCTAssertEqual(AnnotateContentBalancer.balancedMargin([2, 6, 4, 5], contentSize: content), 6)
  }

  func testLayoutCentersContentWithEqualMargins() throws {
    let image = screenshot(
      size: CGSize(width: 600, height: 400),
      edge: .white,
      card: CGRect(x: 20, y: 30, width: 400, height: 300)
    )
    let layout = try XCTUnwrap(AnnotateContentBalancer.layout(
      for: image,
      region: CGRect(x: 0, y: 0, width: 600, height: 400),
      imagePointSize: CGSize(width: 600, height: 400)
    ))
    // Card occupies x 20...420, y 30...330 (y-up). Margins 20/180/70/30, preferred 18 -> 20.
    XCTAssertEqual(layout.canvasRect.minX, 0, accuracy: 1)
    XCTAssertEqual(layout.canvasRect.maxX, 440, accuracy: 1)
    XCTAssertEqual(layout.canvasRect.minY, 10, accuracy: 1)
    XCTAssertEqual(layout.canvasRect.maxY, 350, accuracy: 1)
    XCTAssertEqual(layout.fill.red, 1, accuracy: 0.01)
  }

  func testInsetExtendsCanvasWithoutBalancing() throws {
    let image = screenshot(
      size: CGSize(width: 300, height: 200),
      edge: .white,
      card: CGRect(x: 40, y: 40, width: 200, height: 120)
    )
    let layout = try XCTUnwrap(AnnotateContentBalancer.layout(
      for: image,
      region: CGRect(x: 0, y: 0, width: 300, height: 200),
      imagePointSize: CGSize(width: 300, height: 200),
      balances: false,
      inset: 25
    ))
    XCTAssertEqual(layout.canvasRect, CGRect(x: -25, y: -25, width: 350, height: 250))
  }

  /// 内容贴边（四边不是纯色）时，Inset 仍用四边最多的颜色向外补边；自动平衡不改画布。
  func testInsetWorksWhenContentTouchesTheEdge() throws {
    let image = screenshot(
      size: CGSize(width: 300, height: 200),
      edge: .white,
      card: CGRect(x: -20, y: 40, width: 200, height: 120)
    )
    let region = CGRect(x: 0, y: 0, width: 300, height: 200)
    let analysis = try XCTUnwrap(AnnotateContentBalancer.analyze(
      image: image, region: region, imagePointSize: region.size
    ))
    XCTAssertFalse(analysis.hasSolidEdges)
    XCTAssertNil(AnnotateContentBalancer.layout(for: analysis, balances: true, inset: 0))
    let layout = try XCTUnwrap(AnnotateContentBalancer.layout(for: analysis, balances: true, inset: 16))
    XCTAssertEqual(layout.canvasRect, CGRect(x: -16, y: -16, width: 332, height: 232))
    XCTAssertEqual(layout.fill.red, 1, accuracy: 0.01)
  }

  func testLayoutIsNilWhenAlreadyBalanced() {
    let image = screenshot(
      size: CGSize(width: 440, height: 340),
      edge: .white,
      card: CGRect(x: 20, y: 20, width: 400, height: 300)
    )
    XCTAssertNil(AnnotateContentBalancer.layout(
      for: image,
      region: CGRect(x: 0, y: 0, width: 440, height: 340),
      imagePointSize: CGSize(width: 440, height: 340)
    ))
  }

  // MARK: - Backdrops

  func testEveryPresetRendersDistinctPixels() throws {
    var seen = Set<Data>()
    for preset in GradientPreset.allCases {
      let image = try XCTUnwrap(AnnotateBackdropRenderer.image(preset.spec, pixelSize: CGSize(width: 32, height: 32)))
      let data = try XCTUnwrap(image.dataProvider?.data as Data?)
      seen.insert(data)
      XCTAssertFalse(preset.displayName.isEmpty)
    }
    XCTAssertEqual(seen.count, GradientPreset.allCases.count)
  }

  func testFlowFieldIsDeterministicAndUsesTheWholePalette() throws {
    let flow = try XCTUnwrap(GradientPreset.dusk.spec.flow)
    let first = try XCTUnwrap(AnnotateBackdropFlowField.render(flow, width: 48, height: 32))
    let second = try XCTUnwrap(AnnotateBackdropFlowField.render(flow, width: 48, height: 32))
    XCTAssertEqual(first.dataProvider?.data as Data?, second.dataProvider?.data as Data?)

    // 归一化后色场两端都被用到：最暗与最亮像素的亮度差要足够大。
    let bytes = try XCTUnwrap(first.dataProvider?.data as Data?)
    var lowest = 255.0
    var highest = 0.0
    for index in stride(from: 0, to: bytes.count, by: 4) {
      let luma = 0.2126 * Double(bytes[index]) + 0.7152 * Double(bytes[index + 1]) + 0.0722 * Double(bytes[index + 2])
      lowest = min(lowest, luma)
      highest = max(highest, luma)
    }
    XCTAssertGreaterThan(highest - lowest, 90)
  }

  func testOriginalPresetRawValuesStillDecode() {
    for raw in ["pinkOrange", "bluePurple", "greenBlue", "orangeRed", "purplePink", "blueGreen", "yellowOrange", "cyanBlue"] {
      XCTAssertNotNil(GradientPreset(rawValue: raw), raw)
    }
  }

  func testAdaptiveSpecFollowsScreenshotHue() throws {
    let blueShot = screenshot(
      size: CGSize(width: 300, height: 200),
      edge: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1),
      card: CGRect(x: 20, y: 20, width: 260, height: 160)
    )
    let spec = AnnotateBackdropPalette.adaptiveSpec(for: blueShot)
    let palette = try XCTUnwrap(spec.flow?.palette)
    let lead = palette[1]
    XCTAssertGreaterThan(lead.blue, lead.red)
    // Light screenshot gets a dark base for contrast.
    XCTAssertTrue(spec.isDark)
  }

  func testCanvasPresetPayloadDecodesWithoutNewFields() throws {
    let legacy = """
    {"backgroundStyle":{"kind":"gradient","gradientPresetRawValue":"bluePurple"},
     "padding":40,"shadowIntensity":0.3,"cornerRadius":12}
    """
    let payload = try JSONDecoder().decode(AnnotateCanvasPresetPayload.self, from: Data(legacy.utf8))
    XCTAssertTrue(payload.autoBalance)
    XCTAssertEqual(payload.inset, 0)
    XCTAssertEqual(payload.frameStyle, .none)
  }

  // MARK: - Export

  func testExportFillsBalancedAreaWithEdgeColor() throws {
    let size = CGSize(width: 600, height: 400)
    let source = NSImage(
      cgImage: screenshot(size: size, edge: .white, card: CGRect(x: 4, y: 30, width: 400, height: 300)),
      size: size
    )
    var effects = AnnotationCanvasEffects()
    effects.backgroundStyle = .gradient(.midnight)
    effects.padding = 40
    effects.cornerRadius = 0
    effects.shadowIntensity = 0
    effects.autoBalance = true

    let output = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: source, effects: effects))
    // Margins 4/196/70/30 balance to 18: canvas 436x336, plus 40pt padding on each side.
    XCTAssertEqual(output.size.width, 516, accuracy: 1)
    XCTAssertEqual(output.size.height, 416, accuracy: 1)
    let rep = try XCTUnwrap(output.representations.first as? NSBitmapImageRep)
    // x 42 is 2pt into the 14pt strip added left of the image: filled with the edge white,
    // not the dark backdrop.
    let color = try XCTUnwrap(rep.colorAt(x: 42, y: 210)?.usingColorSpace(.sRGB))
    XCTAssertGreaterThan(color.redComponent, 0.95)
  }

  func testDefaultAutoAspectRatioRendersEqualHorizontalAndVerticalPaddingOnWideAndTallCaptures() throws {
    for captureSize in [CGSize(width: 600, height: 200), CGSize(width: 200, height: 600)] {
      let source = NSImage(
        cgImage: screenshot(
          size: captureSize,
          edge: .white,
          card: .zero
        ),
        size: captureSize
      )
      var effects = AnnotationCanvasEffects()
      effects.backgroundStyle = .solidColor(.black)
      effects.padding = 32
      effects.cornerRadius = 0
      effects.outerCornerRadius = 0
      effects.shadowIntensity = 0
      effects.autoBalance = false

      XCTAssertEqual(effects.aspectRatio, .auto)
      let output = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: source, effects: effects))
      XCTAssertEqual(output.size.width, captureSize.width + 64, accuracy: 0.001)
      XCTAssertEqual(output.size.height, captureSize.height + 64, accuracy: 0.001)

      let rep = try XCTUnwrap(output.representations.first as? NSBitmapImageRep)
      let midX = rep.pixelsWide / 2
      let midY = rep.pixelsHigh / 2

      // Just outside the 32pt padding border = black backdrop; just inside = white capture.
      XCTAssertLessThan(try XCTUnwrap(rep.colorAt(x: 31, y: midY)?.usingColorSpace(.sRGB)).redComponent, 0.1)
      XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: 32, y: midY)?.usingColorSpace(.sRGB)).redComponent, 0.9)
      XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 33, y: midY)?.usingColorSpace(.sRGB)).redComponent, 0.9)
      XCTAssertLessThan(try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 32, y: midY)?.usingColorSpace(.sRGB)).redComponent, 0.1)

      XCTAssertLessThan(try XCTUnwrap(rep.colorAt(x: midX, y: 31)?.usingColorSpace(.sRGB)).redComponent, 0.1)
      XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: midX, y: 32)?.usingColorSpace(.sRGB)).redComponent, 0.9)
      XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: midX, y: rep.pixelsHigh - 33)?.usingColorSpace(.sRGB)).redComponent, 0.9)
      XCTAssertLessThan(try XCTUnwrap(rep.colorAt(x: midX, y: rep.pixelsHigh - 32)?.usingColorSpace(.sRGB)).redComponent, 0.1)
    }
  }

  // MARK: - Visual preview

  /// Writes a contact sheet of every preset and sample exports for eyeballing.
  func testWriteVisualPreviewWhenRequested() throws {
    guard let directory = ProcessInfo.processInfo.environment["ROCKSHOT_BACKDROP_PREVIEW_DIR"] else {
      throw XCTSkip("Set ROCKSHOT_BACKDROP_PREVIEW_DIR to write previews")
    }
    let folder = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    // Contact sheet: 5 columns, 240x150 tiles.
    let presets = GradientPreset.displayOrder
    let tile = CGSize(width: 240, height: 150)
    let gap: CGFloat = 12
    let columns = 5
    let rows = Int(ceil(Double(presets.count) / Double(columns)))
    let sheetSize = CGSize(
      width: CGFloat(columns) * (tile.width + gap) + gap,
      height: CGFloat(rows) * (tile.height + gap) + gap
    )
    let sheet = CGContext(
      data: nil,
      width: Int(sheetSize.width),
      height: Int(sheetSize.height),
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    sheet.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor)
    sheet.fill(CGRect(origin: .zero, size: sheetSize))
    for (index, preset) in presets.enumerated() {
      let column = CGFloat(index % columns)
      let row = CGFloat(index / columns)
      let rect = CGRect(
        x: gap + column * (tile.width + gap),
        y: sheetSize.height - gap - tile.height - row * (tile.height + gap),
        width: tile.width,
        height: tile.height
      )
      sheet.saveGState()
      sheet.addPath(CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil))
      sheet.clip()
      AnnotateBackdropRenderer.draw(preset.spec, in: sheet, rect: rect)
      sheet.restoreGState()
    }
    try write(sheet.makeImage()!, to: folder.appendingPathComponent("backdrops.png"))

    // Sample exports: off-center card on a light screenshot.
    let size = CGSize(width: 900, height: 600)
    let source = NSImage(
      cgImage: screenshot(
        size: size,
        edge: NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1),
        card: CGRect(x: 30, y: 40, width: 560, height: 420)
      ),
      size: size
    )
    let samples: [(String, GradientPreset, Bool, CGFloat, CanvasFrameStyle)] = [
      ("export-original-auto", .auto, false, 0, .none),
      ("export-balanced-auto", .auto, true, 0, .none),
      ("export-balanced-inset-glass", .aurora, true, 30, .glass),
      ("export-balanced-hairline-paper", .paper, true, 0, .hairline),
    ]
    for (name, preset, balances, inset, frame) in samples {
      var effects = AnnotationCanvasEffects()
      effects.backgroundStyle = .gradient(preset)
      effects.padding = 64
      effects.cornerRadius = 14
      effects.shadowIntensity = 0.35
      effects.autoBalance = balances
      effects.inset = inset
      effects.frameStyle = frame
      let output = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: source, effects: effects))
      let cgImage = try XCTUnwrap(output.cgImage(forProposedRect: nil, context: nil, hints: nil))
      try write(cgImage, to: folder.appendingPathComponent("\(name).png"))
    }
  }

  func testInsetClipsDarkWindowCornerArtifactOnNonSolidEdges() throws {
    let size = CGSize(width: 400, height: 300)
    let ctx = CGContext(
      data: nil,
      width: Int(size.width),
      height: Int(size.height),
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    // Light window body with a different-colored bottom strip (non-solid edges)
    ctx.setFillColor(NSColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1).cgColor)
    ctx.fill(CGRect(origin: .zero, size: size))
    ctx.setFillColor(NSColor(srgbRed: 0.78, green: 0.95, blue: 0.87, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 150, y: 0, width: 250, height: 60))
    // Black 6x6 top-left corner artifact (CG y-up: near maxY)
    ctx.setFillColor(NSColor(srgbRed: 0.06, green: 0.06, blue: 0.06, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: size.height - 6, width: 6, height: 6))
    let sourceCG = try XCTUnwrap(ctx.makeImage())

    var effects = AnnotationCanvasEffects()
    effects.backgroundStyle = .gradient(.midnight)
    effects.padding = 20
    effects.inset = 12
    effects.cornerRadius = 14
    effects.shadowIntensity = 0
    effects.autoBalance = true

    let rendered = try XCTUnwrap(AnnotateExporter.renderCanvasEffectsCGImage(
      sourceCGImage: sourceCG,
      logicalSize: size,
      scale: 1,
      effects: effects
    ))
    let rep = NSBitmapImageRep(cgImage: rendered.image)
    // Inner top-left corner sits at x = 20 + 12 = 32, y = 20 + 12 = 32 (NSBitmapImageRep y-down).
    // With concentric inner corner clipping, the black 6x6 artifact must be clipped to the light inset fill.
    let cornerPixel = try XCTUnwrap(rep.colorAt(x: 33, y: 33)?.usingColorSpace(.sRGB))
    XCTAssertGreaterThan(cornerPixel.redComponent, 0.8, "Expected black corner artifact to be clipped by inner rounded corner")
  }

  func testBackdropOuterStripsHaveNoFractionalAlphaSeam() throws {
    let size = CGSize(width: 600, height: 400)
    let sourceCG = screenshot(size: size, edge: .white, card: CGRect(x: 40, y: 40, width: 520, height: 320))
    var effects = AnnotationCanvasEffects()
    effects.backgroundStyle = .gradient(.aurora)
    effects.padding = 17.263569
    effects.inset = 11.838942
    effects.cornerRadius = 14
    effects.outerCornerRadius = 10.935855
    effects.shadowIntensity = 0
    effects.autoBalance = true

    let rendered = try XCTUnwrap(AnnotateExporter.renderCanvasEffectsCGImage(
      sourceCGImage: sourceCG,
      logicalSize: size,
      scale: 2,
      effects: effects
    ))
    let rep = NSBitmapImageRep(cgImage: rendered.image)
    // Sample vertical line at x = 10 inside left backdrop strip, well clear of outer corner radius (y = 30 ..< height - 30).
    for y in 30 ..< (rep.pixelsHigh - 30) {
      let color = try XCTUnwrap(rep.colorAt(x: 10, y: y))
      XCTAssertGreaterThanOrEqual(color.alphaComponent, 0.99, "Found transparent strip seam at y=\(y), alpha=\(color.alphaComponent)")
    }
  }

  func testEveryPatternPresetRendersDistinctPixels() throws {
    var seen = Set<Data>()
    for preset in BackdropPatternSpec.presets {
      let image = try XCTUnwrap(AnnotateBackdropRenderer.image(preset.backdropSpec, pixelSize: CGSize(width: 64, height: 64)))
      let data = try XCTUnwrap(image.dataProvider?.data as Data?)
      seen.insert(data)
    }
    XCTAssertEqual(seen.count, BackdropPatternSpec.presets.count)
  }

  func testCustomGradientKindsRenderAndRoundTripCodable() throws {
    var seen = Set<Data>()
    for kind in CustomGradientKind.allCases {
      let recipe = CustomBackdropRecipe(
        kind: kind,
        colors: [RGBAColor(hex: 0x0F172A), RGBAColor(hex: 0x6366F1), RGBAColor(hex: 0x38BDF8)],
        angle: 120,
        seed: 77,
        grain: 0.02,
        vignette: 0.15
      )
      let img = try XCTUnwrap(AnnotateBackdropRenderer.image(recipe.backdropSpec, pixelSize: CGSize(width: 64, height: 64)))
      let data = try XCTUnwrap(img.dataProvider?.data as Data?)
      seen.insert(data)

      let codableStyle = try XCTUnwrap(CodableBackgroundStyle(from: .customGradient(recipe)))
      let payload = AnnotateCanvasPresetPayload(
        backgroundStyle: codableStyle,
        padding: 36,
        shadowIntensity: 0.35,
        cornerRadius: 14,
        inset: 10,
        insetColor: RGBAColor(hex: 0xFFFFFF),
        frameStyle: .macosLight,
        frameTitle: "rockshot.qiaomu.ai",
        canvasWatermark: "@vista8",
        lightingStyle: .windowFrame,
        lightingIntensity: 0.5,
        usesAmbientShadow: true,
        wallpaperAdjustments: WallpaperAdjustments(customBlurRadius: 12, dimOpacity: 0.25, contentMode: .fit),
        aspectRatio: .ratio235x1
      )
      let encoded = try JSONEncoder().encode(payload)
      let decoded = try JSONDecoder().decode(AnnotateCanvasPresetPayload.self, from: encoded)
      XCTAssertTrue(payload.approximatelyEquals(decoded))
      XCTAssertEqual(decoded.frameTitle, "rockshot.qiaomu.ai")
      XCTAssertEqual(decoded.canvasWatermark, "@vista8")
      XCTAssertEqual(decoded.lightingStyle, .windowFrame)
      XCTAssertTrue(decoded.usesAmbientShadow)
      XCTAssertEqual(decoded.aspectRatio, .ratio235x1)
    }
    XCTAssertEqual(seen.count, CustomGradientKind.allCases.count)
  }

  func testLightingOverlaysRenderDistinctly() throws {
    var seen = Set<Data>()
    for style in BackdropLightingStyle.allCases where style != .none {
      let overlay = try XCTUnwrap(AnnotateLightingOverlayRenderer.previewImage(style, aspectRatio: 1.5))
      let data = try XCTUnwrap(overlay.dataProvider?.data as Data?)
      seen.insert(data)
    }
    XCTAssertEqual(seen.count, BackdropLightingStyle.allCases.count - 1)
  }

  func testBeautify2EffectsRenderFullExportCleanly() throws {
    let size = CGSize(width: 480, height: 320)
    let source = NSImage(
      cgImage: screenshot(size: size, edge: .white, card: CGRect(x: 20, y: 20, width: 440, height: 280)),
      size: size
    )
    var effects = AnnotationCanvasEffects()
    effects.backgroundStyle = .pattern(BackdropPatternSpec.presets[0])
    effects.padding = 48
    effects.inset = 12
    effects.insetColor = RGBAColor(hex: 0xFFFFFF)
    effects.cornerRadius = 14
    effects.frameStyle = .macosDark
    effects.frameTitle = "rockshot.qiaomu.ai"
    effects.canvasWatermark = "@vista8 · Rockshot"
    effects.lightingStyle = .foliage
    effects.lightingIntensity = 0.5
    effects.usesAmbientShadow = true
    effects.shadowIntensity = 0.45
    effects.aspectRatio = .ratio191x1

    let output = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: source, effects: effects))
    XCTAssertGreaterThan(output.size.width, size.width)
    XCTAssertGreaterThan(output.size.height, size.height)
    XCTAssertEqual(output.size.width / output.size.height, 1.91, accuracy: 0.03)
  }

  private func write(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    try data.write(to: url)
  }
}
