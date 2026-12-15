//
//  AnnotateExporterTests.swift
//  RockshotTests
//
//  Unit tests for AnnotateExporter helpers (URL generation, image scale, encoding).
//

import AppKit
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class AnnotateExporterTests: XCTestCase {
  private static var retainedAnnotateStates: [AnnotateState] = []

  private var tempDir: URL!

  override func setUp() {
    super.setUp()
    tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: tempDir)
    super.tearDown()
  }

  // MARK: - generateCopyURL

  func testGenerateCopyURL_createsFirstCopy() {
    let original = tempDir.appendingPathComponent("screenshot.png")
    try? Data().write(to: original)
    let copyURL = AnnotateExporter.generateCopyURL(from: original)
    XCTAssertEqual(copyURL.lastPathComponent, "screenshot_copy.png")
  }

  func testGenerateCopyURL_incrementsWhenExists() throws {
    let original = tempDir.appendingPathComponent("screenshot.png")
    try Data().write(to: original)
    let copy1 = tempDir.appendingPathComponent("screenshot_copy.png")
    try Data().write(to: copy1)
    let copy2 = AnnotateExporter.generateCopyURL(from: original)
    XCTAssertEqual(copy2.lastPathComponent, "screenshot_copy2.png")
  }

  // MARK: - sourceImageScale / bestCGImage

  func testBestCGImage_extractsFromNSImage() {
    guard let cgImage = TestImageFactory.solidColor(width: 200, height: 100) else {
      XCTFail("Failed to create test image")
      return
    }
    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 200, height: 100))
    let extracted = AnnotateExporter.bestCGImage(from: nsImage)
    XCTAssertNotNil(extracted)
    XCTAssertEqual(extracted?.width, 200)
    XCTAssertEqual(extracted?.height, 100)
  }

  func testSourceImageScale_retinaImage() {
    guard let cgImage = TestImageFactory.solidColor(width: 400, height: 400) else {
      XCTFail("Failed to create test image")
      return
    }
    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 200, height: 200))
    // sourceImageScale is private; we test indirectly via bestCGImage + size
    XCTAssertEqual(AnnotateExporter.bestCGImage(from: nsImage)?.width, 400)
  }

  // MARK: - imageData

  func testImageData_pngEncoding() {
    guard let cgImage = TestImageFactory.solidColor(width: 10, height: 10) else {
      XCTFail("Failed to create test image")
      return
    }
    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 10, height: 10))
    let data = AnnotateExporter.imageData(from: nsImage, for: "png")
    XCTAssertNotNil(data)
    XCTAssertGreaterThan(data?.count ?? 0, 0)
  }

  func testImageData_jpegEncoding() {
    guard let cgImage = TestImageFactory.solidColor(width: 10, height: 10) else {
      XCTFail("Failed to create test image")
      return
    }
    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 10, height: 10))
    let data = AnnotateExporter.imageData(from: nsImage, for: "jpg")
    XCTAssertNotNil(data)
    XCTAssertGreaterThan(data?.count ?? 0, 0)
  }

  func testImageData_unknownExtension_fallsBackToPNG() {
    guard let cgImage = TestImageFactory.solidColor(width: 10, height: 10) else {
      XCTFail("Failed to create test image")
      return
    }
    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 10, height: 10))
    let data = AnnotateExporter.imageData(from: nsImage, for: "xyz")
    XCTAssertNotNil(data)
    XCTAssertGreaterThan(data?.count ?? 0, 0)
  }

  func testImageData_nilImage_returnsNil() {
    let empty = NSImage(size: NSSize(width: 0, height: 0))
    let data = AnnotateExporter.imageData(from: empty, for: "png")
    XCTAssertNil(data)
  }

  // MARK: - Canvas shadow rendering

  func testRenderCanvasEffects_rendersRoundedShadowOutsideScreenshot() throws {
    let sourceImage = try makeSolidImage(width: 80, height: 60, pointSize: CGSize(width: 40, height: 30))
    let effects = AnnotationCanvasEffects(
      backgroundStyle: .solidColor(.white),
      padding: 30,
      shadowIntensity: 0.8,
      cornerRadius: 12,
      aspectRatio: .free
    )

    let rendered = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effects))
    var effectsWithoutShadow = effects
    effectsWithoutShadow.shadowIntensity = 0
    let baseline = try XCTUnwrap(
      AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effectsWithoutShadow)
    )

    let renderedCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let baselineCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: baseline))
    let renderedBytes = try rgbaBytes(from: renderedCG)
    let baselineBytes = try rgbaBytes(from: baselineCG)
    let screenshotPixelRect = CGRect(x: 60, y: 60, width: 80, height: 60)

    XCTAssertGreaterThan(
      countDarkenedPixels(
        renderedBytes,
        comparedTo: baselineBytes,
        imageWidth: renderedCG.width,
        imageHeight: renderedCG.height,
        outside: screenshotPixelRect
      ),
      100
    )

    let center = rgbaPixel(in: renderedBytes, x: 100, y: 90, width: renderedCG.width)
    XCTAssertEqual(center, [128, 128, 128, 255])

    let roundedCorner = rgbaPixel(in: renderedBytes, x: 60, y: 60, width: renderedCG.width)
    XCTAssertNotEqual(roundedCorner, [128, 128, 128, 255])
  }

  func testRenderCanvasEffects_zeroShadowLeavesBackgroundPixelsUnchanged() throws {
    let sourceImage = try makeSolidImage(width: 40, height: 30)
    let effects = AnnotationCanvasEffects(
      backgroundStyle: .solidColor(.white),
      padding: 30,
      shadowIntensity: 0,
      cornerRadius: 0,
      // Square frame: this test checks every background pixel, including the corners.
      outerCornerRadius: 0,
      aspectRatio: .free
    )

    let rendered = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effects))
    let renderedCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let bytes = try rgbaBytes(from: renderedCG)
    let screenshotRect = CGRect(x: 30, y: 30, width: 40, height: 30)

    for y in 0..<renderedCG.height {
      for x in 0..<renderedCG.width where !screenshotRect.contains(CGPoint(x: x, y: y)) {
        XCTAssertEqual(rgbaPixel(in: bytes, x: x, y: y, width: renderedCG.width), [255, 255, 255, 255])
      }
    }
  }

  func testRenderCanvasEffects_rendersSquareShadowOverGradient() throws {
    let sourceImage = try makeSolidImage(width: 40, height: 30)
    let effects = AnnotationCanvasEffects(
      backgroundStyle: .gradient(.orangeRed),
      padding: 30,
      shadowIntensity: 0.8,
      cornerRadius: 0,
      aspectRatio: .free
    )

    let rendered = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effects))
    var effectsWithoutShadow = effects
    effectsWithoutShadow.shadowIntensity = 0
    let baseline = try XCTUnwrap(
      AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effectsWithoutShadow)
    )
    let renderedCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let baselineCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: baseline))

    XCTAssertGreaterThan(
      countDarkenedPixels(
        try rgbaBytes(from: renderedCG),
        comparedTo: try rgbaBytes(from: baselineCG),
        imageWidth: renderedCG.width,
        imageHeight: renderedCG.height,
        outside: CGRect(x: 30, y: 30, width: 40, height: 30)
      ),
      25
    )
  }

  func testRenderFinalImage_rendersShadowWithoutSofteningRetinaSource() throws {
    let sourceCG = try XCTUnwrap(TestImageFactory.verticalEdge(width: 80, height: 60))
    let sourceImage = NSImage(cgImage: sourceCG, size: CGSize(width: 40, height: 30))
    let state = AnnotateState()
    Self.retainedAnnotateStates.append(state)
    state.loadImage(sourceImage)
    state.backgroundStyle = .solidColor(.white)
    state.padding = 30
    state.shadowIntensity = 0.8
    state.cornerRadius = 0
    state.aspectRatio = .free

    let rendered = try XCTUnwrap(AnnotateExporter.renderFinalImage(state: state))
    let renderedCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let renderedBytes = try rgbaBytes(from: renderedCG)
    let sourceBytes = try rgbaBytes(from: sourceCG)

    XCTAssertEqual(renderedCG.width, 200)
    XCTAssertEqual(renderedCG.height, 180)
    for y in 0..<sourceCG.height {
      for x in 0..<sourceCG.width {
        XCTAssertEqual(
          rgbaPixel(in: renderedBytes, x: x + 60, y: y + 60, width: renderedCG.width),
          rgbaPixel(in: sourceBytes, x: x, y: y, width: sourceCG.width)
        )
      }
    }

    var intermediateEdgePixels = 0
    for x in 60..<140 {
      let red = rgbaPixel(in: renderedBytes, x: x, y: 90, width: renderedCG.width)[0]
      if red > 0 && red < 255 {
        intermediateEdgePixels += 1
      }
    }
    XCTAssertEqual(intermediateEdgePixels, 0)
  }

  func testRenderFinalImage_rendersSpotlightBorder() throws {
    let state = AnnotateState()
    Self.retainedAnnotateStates.append(state)
    state.loadImage(try makeSolidImage(width: 100, height: 100))
    state.padding = 0
    state.shadowIntensity = 0
    state.cornerRadius = 0
    state.aspectRatio = .free
    state.backgroundStyle = .solidColor(.white)
    state.annotations = [
      AnnotationItem(
        type: .spotlight,
        bounds: CGRect(x: 20, y: 20, width: 60, height: 60),
        properties: AnnotationProperties(
          strokeColor: .red,
          strokeWidth: 4,
          cornerRadius: 0,
          spotlightOpacity: 0.5
        )
      ),
    ]

    let rendered = try XCTUnwrap(AnnotateExporter.renderFinalImage(state: state))
    let renderedCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let bytes = try rgbaBytes(from: renderedCG)
    let border = rgbaPixel(in: bytes, x: 20, y: 50, width: renderedCG.width)

    XCTAssertGreaterThan(border[0], 200)
    XCTAssertLessThan(border[1], 100)
    XCTAssertLessThan(border[2], 100)
  }

  func testRenderFinalImage_rendersRotatedFilledRectangle() throws {
    let state = AnnotateState()
    Self.retainedAnnotateStates.append(state)
    state.loadImage(try makeSolidImage(width: 100, height: 100))
    state.padding = 0
    state.shadowIntensity = 0
    state.cornerRadius = 0
    state.aspectRatio = .free
    state.backgroundStyle = .solidColor(.white)
    // A horizontal 80×10 bar through the center, rotated a quarter turn so it
    // ends up vertical. Both samples are symmetric around the center, so the
    // check holds regardless of rotation direction or vertical flip.
    state.annotations = [
      AnnotationItem(
        type: .filledRectangle,
        bounds: CGRect(x: 10, y: 45, width: 80, height: 10),
        properties: AnnotationProperties(
          strokeColor: .red,
          fillColor: .red,
          strokeWidth: 1,
          rotationDegrees: 90
        )
      ),
    ]

    let rendered = try XCTUnwrap(AnnotateExporter.renderFinalImage(state: state))
    let renderedCG = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let bytes = try rgbaBytes(from: renderedCG)
    let alongRotatedBar = rgbaPixel(in: bytes, x: 50, y: 20, width: renderedCG.width)
    let alongOriginalBar = rgbaPixel(in: bytes, x: 20, y: 50, width: renderedCG.width)

    XCTAssertGreaterThan(alongRotatedBar[0], 200)
    XCTAssertLessThan(alongRotatedBar[1], 100)
    // The source image is mid-gray; outside the rotated bar no red is drawn.
    XCTAssertGreaterThan(alongOriginalBar[1], 100)
    XCTAssertLessThan(alongOriginalBar[0], 200)
  }

  func testImageEncoderSupport_hasTransparentPixelsAndFlattenedOnWhite() throws {
    let opaqueCG = try XCTUnwrap(makeRGBACGImage(width: 24, height: 24) { cg in
      cg.setFillColor(NSColor.systemBlue.cgColor)
      cg.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
    })
    XCTAssertFalse(ImageEncoderSupport.hasTransparentPixels(opaqueCG))

    let cornerTransparentCG = try XCTUnwrap(makeRGBACGImage(width: 24, height: 24) { cg in
      cg.addPath(CGPath(
        roundedRect: CGRect(x: 0, y: 0, width: 24, height: 24),
        cornerWidth: 8,
        cornerHeight: 8,
        transform: nil
      ))
      cg.clip()
      cg.setFillColor(NSColor.systemBlue.cgColor)
      cg.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
    })
    XCTAssertTrue(ImageEncoderSupport.hasTransparentPixels(cornerTransparentCG))

    let interiorCutoutCG = try XCTUnwrap(makeRGBACGImage(width: 24, height: 24) { cg in
      cg.setFillColor(NSColor.systemBlue.cgColor)
      cg.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
      cg.clear(CGRect(x: 8, y: 8, width: 8, height: 8))
    })
    XCTAssertTrue(ImageEncoderSupport.hasTransparentPixels(interiorCutoutCG))

    let flattened = ImageEncoderSupport.flattenedOnWhite(cornerTransparentCG)
    XCTAssertFalse(ImageEncoderSupport.hasAlphaChannel(flattened))
    let flattenedBytes = try rgbaBytes(from: flattened)
    XCTAssertEqual(rgbaPixel(in: flattenedBytes, x: 0, y: 0, width: flattened.width), [255, 255, 255, 255])
  }

  func testImageEncoderSupport_encodePNG_writesWhiteHiddenRGBAndBKGDChunk() throws {
    let cornerTransparentCG = try XCTUnwrap(makeRGBACGImage(width: 40, height: 40) { cg in
      cg.addPath(CGPath(
        roundedRect: CGRect(x: 0, y: 0, width: 40, height: 40),
        cornerWidth: 12,
        cornerHeight: 12,
        transform: nil
      ))
      cg.clip()
      cg.setFillColor(CGColor(srgbRed: 0, green: 0.5, blue: 1, alpha: 1))
      cg.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
    })

    let pngData = try XCTUnwrap(ImageEncoderSupport.encodePNG(cornerTransparentCG))
    let source = try XCTUnwrap(CGImageSourceCreateWithData(pngData as CFData, nil))
    let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertEqual(decoded.alphaInfo, .last)

    let rawBytes = try XCTUnwrap(decoded.dataProvider?.data as Data?)
    let bpp = decoded.bitsPerPixel / 8
    XCTAssertEqual(bpp, 4)
    // Corner pixel is transparent with white hidden RGB.
    XCTAssertEqual(Array(rawBytes[0..<4]), [255, 255, 255, 0])
    // Center pixel remains opaque blue.
    let centerOffset = (20 * decoded.bytesPerRow) + (20 * 4)
    XCTAssertEqual(rawBytes[centerOffset + 3], 255)
    XCTAssertGreaterThan(rawBytes[centerOffset + 2], 200)

    // Transparent PNG must not inject a white bKGD chunk so rounded corners stay genuinely transparent.
    XCTAssertNil(pngData.range(of: Data("bKGD".utf8)))
  }

  func testRenderCanvasEffects_lowShadowIntensityHasNoDarkBorderBleed() throws {
    // Regression test for 1/4-resolution downsampled shadow bleeding solid-black caster pixels
    // outside the vector even-odd clip when upscaled 4x on a large canvas.
    let logicalSize = CGSize(width: 900, height: 600)
    let scale: CGFloat = 2
    let sourceCG = try XCTUnwrap(makeRGBACGImage(width: Int(logicalSize.width * scale), height: Int(logicalSize.height * scale)) { cg in
      cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
      cg.fill(CGRect(x: 0, y: 0, width: logicalSize.width * scale, height: logicalSize.height * scale))
    })

    let effects = AnnotationCanvasEffects(
      backgroundStyle: .solidColor(Color(red: 0.92, green: 0.94, blue: 0.99)),
      padding: 6,
      inset: 0,
      autoBalance: false,
      shadowIntensity: 0.023,
      cornerRadius: 14,
      outerCornerRadius: 11
    )

    let rendered = try XCTUnwrap(
      AnnotateExporter.renderCanvasEffectsCGImage(
        sourceCGImage: sourceCG,
        logicalSize: logicalSize,
        scale: scale,
        effects: effects
      )
    )
    let bytes = try rgbaBytes(from: rendered.image)
    let midY = rendered.image.height / 2
    // Scan the entire left padding band (x = 0..12px at 2x): with background RGB ≈ (235, 240, 252)
    // and shadowIntensity = 0.023, NO pixel may dip dark (previously dropped to RGB ≈ 140-158!).
    for x in 0..<12 {
      let px = rgbaPixel(in: bytes, x: x, y: midY, width: rendered.image.width)
      XCTAssertGreaterThan(px[0], 220, "Unexpected dark border bleed at x=\(x): \(px)")
      XCTAssertGreaterThan(px[1], 225, "Unexpected dark border bleed at x=\(x): \(px)")
    }
  }

  func testContentBalancer_skipsTransparentWindowEdges() throws {
    let image = try XCTUnwrap(makeRGBACGImage(width: 200, height: 140) { cg in
      cg.clear(CGRect(x: 0, y: 0, width: 200, height: 140))
      cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
      cg.fill(CGRect(x: 30, y: 20, width: 140, height: 100))
    })
    let analysis = AnnotateContentBalancer.analyze(
      image: image,
      region: CGRect(x: 0, y: 0, width: 200, height: 140),
      imagePointSize: CGSize(width: 200, height: 140)
    )
    XCTAssertNil(analysis)
  }

  func testRenderFinalImage_preservesOuterCornerClipWhenSpotlightActive() throws {
    let sourceImage = try makeSolidImage(width: 120, height: 100, pointSize: CGSize(width: 120, height: 100))
    let state = AnnotateState()
    Self.retainedAnnotateStates.append(state)
    state.sourceImage = sourceImage
    state.backgroundStyle = .solidColor(.white)
    state.padding = 0
    state.cornerRadius = 10
    state.outerCornerRadius = 28
    var props = AnnotationProperties()
    props.spotlightOpacity = 0.75
    state.annotations = [
      AnnotationItem(type: .spotlight, bounds: CGRect(x: 30, y: 25, width: 60, height: 50), properties: props)
    ]

    let rendered = try XCTUnwrap(AnnotateExporter.renderFinalImage(state: state))
    let cgImage = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    let bytes = try rgbaBytes(from: cgImage)

    // Outer corner pixels outside the 28pt rounded corner must remain transparent even with spotlight overlay.
    let topLeft = rgbaPixel(in: bytes, x: 0, y: 0, width: cgImage.width)
    let topRight = rgbaPixel(in: bytes, x: cgImage.width - 1, y: 0, width: cgImage.width)
    let bottomLeft = rgbaPixel(in: bytes, x: 0, y: cgImage.height - 1, width: cgImage.width)
    let bottomRight = rgbaPixel(in: bytes, x: cgImage.width - 1, y: cgImage.height - 1, width: cgImage.width)
    XCTAssertEqual(topLeft[3], 0, "Top-left outer corner must remain clipped transparent")
    XCTAssertEqual(topRight[3], 0, "Top-right outer corner must remain clipped transparent")
    XCTAssertEqual(bottomLeft[3], 0, "Bottom-left outer corner must remain clipped transparent")
    XCTAssertEqual(bottomRight[3], 0, "Bottom-right outer corner must remain clipped transparent")

    // Center pixel inside spotlight stays opaque.
    let center = rgbaPixel(in: bytes, x: cgImage.width / 2, y: cgImage.height / 2, width: cgImage.width)
    XCTAssertEqual(center[3], 255)
  }

  private func makeRGBACGImage(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage? {
    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else { return nil }
    draw(context)
    return context.makeImage()
  }

  private func makeSolidImage(
    width: Int,
    height: Int,
    pointSize: CGSize? = nil
  ) throws -> NSImage {
    let cgImage = try XCTUnwrap(TestImageFactory.solidColor(width: width, height: height))
    return NSImage(cgImage: cgImage, size: pointSize ?? CGSize(width: width, height: height))
  }

  private func rgbaBytes(from image: CGImage) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    try bytes.withUnsafeMutableBytes { buffer in
      let context = try XCTUnwrap(CGContext(
        data: buffer.baseAddress,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: image.width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: rgbaBitmapInfo.rawValue
      ))
      context.interpolationQuality = .none
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
  }

  private func rgbaPixel(in bytes: [UInt8], x: Int, y: Int, width: Int) -> [UInt8] {
    let index = (y * width + x) * 4
    return Array(bytes[index..<(index + 4)])
  }

  private func countDarkenedPixels(
    _ rendered: [UInt8],
    comparedTo baseline: [UInt8],
    imageWidth: Int,
    imageHeight: Int,
    outside screenshotRect: CGRect
  ) -> Int {
    var count = 0
    for y in 0..<imageHeight {
      for x in 0..<imageWidth where !screenshotRect.contains(CGPoint(x: x, y: y)) {
        let index = (y * imageWidth + x) * 4
        let renderedLuminance = Int(rendered[index]) + Int(rendered[index + 1]) + Int(rendered[index + 2])
        let baselineLuminance = Int(baseline[index]) + Int(baseline[index + 1]) + Int(baseline[index + 2])
        if renderedLuminance + 6 < baselineLuminance {
          count += 1
        }
      }
    }
    return count
  }

  func testCachedWallpaperCGImageReusesBlurredImageAndClearsOnEviction() throws {
    AnnotateExporter.clearWallpaperBlurCache()
    defer { AnnotateExporter.clearWallpaperBlurCache() }

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-wallpaper-cache-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let sourceCG = try XCTUnwrap(TestImageFactory.solidColor(width: 240, height: 160, red: 40, green: 110, blue: 210))
    let pngData = try XCTUnwrap(AnnotateExporter.imageData(from: sourceCG, scale: 1.0, for: "png"))
    try pngData.write(to: tempURL, options: .atomic)

    XCTAssertNil(AnnotateExporter.peekCachedWallpaperImage(at: tempURL, blurSpec: .preset(.soft)))

    let first = try XCTUnwrap(AnnotateExporter.cachedWallpaperCGImage(at: tempURL, blurSpec: .preset(.soft)))
    XCTAssertEqual(first.width, 240)
    XCTAssertEqual(first.height, 160)

    let peeked = try XCTUnwrap(AnnotateExporter.peekCachedWallpaperImage(at: tempURL, blurSpec: .preset(.soft)))
    XCTAssertEqual(peeked.size, CGSize(width: 240, height: 160))

    let second = try XCTUnwrap(AnnotateExporter.cachedWallpaperCGImage(at: tempURL, blurSpec: .preset(.soft)))
    XCTAssertTrue(first === second, "Expected cached blurred wallpaper CGImage to be reused")

    AnnotateExporter.clearWallpaperBlurCache()
    XCTAssertNil(AnnotateExporter.peekCachedWallpaperImage(at: tempURL, blurSpec: .preset(.soft)))
  }

  func testMakeBlurredBackgroundImageProducesConcreteImage() throws {
    let source = try makeSolidImage(width: 120, height: 80)
    let blurred = try XCTUnwrap(AnnotateExporter.makeBlurredBackgroundImage(from: source, effect: .soft))
    XCTAssertEqual(blurred.size, source.size)
    XCTAssertFalse(blurred.representations.contains { $0 is NSCIImageRep })
    XCTAssertNotNil(AnnotateExporter.bestCGImage(from: blurred))
  }

  func testCachedWallpaperCGImagePresetSoftBlursTwoToneBoundary() throws {
    AnnotateExporter.clearWallpaperBlurCache()
    defer { AnnotateExporter.clearWallpaperBlurCache() }

    let width = 120
    let height = 80
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for y in 0..<height {
      for x in 0..<width {
        let offset = (y * width + x) * 4
        let isRightHalf = x >= width / 2
        pixels[offset] = isRightHalf ? 240 : 20
        pixels[offset + 1] = isRightHalf ? 240 : 20
        pixels[offset + 2] = isRightHalf ? 240 : 20
        pixels[offset + 3] = 255
      }
    }
    let data = Data(pixels)
    let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
    let cgImage = try XCTUnwrap(CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: bytesPerRow,
      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: rgbaBitmapInfo,
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent
    ))

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-blur-twotone-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: tempURL) }
    try XCTUnwrap(AnnotateExporter.imageData(from: cgImage, scale: 1.0, for: "png")).write(to: tempURL)

    let unblurred = try XCTUnwrap(AnnotateExporter.cachedWallpaperCGImage(at: tempURL, blurSpec: .none))
    let blurred = try XCTUnwrap(AnnotateExporter.cachedWallpaperCGImage(at: tempURL, blurSpec: .preset(.soft)))

    let unblurredPixels = try rgbaBytes(from: unblurred)
    let blurredPixels = try rgbaBytes(from: blurred)
    let boundaryOffset = ((height / 2) * blurred.width + (blurred.width / 2 - 2)) * 4
    let rawOffset = ((height / 2) * unblurred.width + (unblurred.width / 2 - 2)) * 4

    XCTAssertLessThanOrEqual(abs(Int(unblurredPixels[rawOffset]) - 20), 2)
    XCTAssertGreaterThan(blurredPixels[boundaryOffset], 35, "Expected vImage blur to blend across the two-tone edge")
    XCTAssertLessThan(blurredPixels[boundaryOffset], 220)
  }

  private var rgbaBitmapInfo: CGBitmapInfo {
    CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
  }

  func testEmbeddedImageCropMathPreservesVisibleContentWhenCroppedAndPersists() throws {
    let originalBounds = CGRect(x: 100, y: 100, width: 200, height: 100)
    let proposed = CGRect(x: 150, y: 125, width: 100, height: 50)
    let result = EmbeddedImageCropMath.updatedBoundsAndCrop(
      proposedBounds: proposed,
      originalBounds: originalBounds,
      originalCrop: nil
    )
    XCTAssertEqual(result.bounds, proposed)
    let crop = try XCTUnwrap(result.cropRect)
    XCTAssertEqual(crop.minX, 0.25, accuracy: 0.001)
    XCTAssertEqual(crop.minY, 0.25, accuracy: 0.001)
    XCTAssertEqual(crop.width, 0.5, accuracy: 0.001)
    XCTAssertEqual(crop.height, 0.5, accuracy: 0.001)

    let pixelCrop = EmbeddedImageCropMath.pixelCropRect(normalized: crop, imageWidth: 400, imageHeight: 200)
    XCTAssertEqual(pixelCrop, CGRect(x: 100, y: 50, width: 200, height: 100))

    let uncropped = EmbeddedImageCropMath.uncroppedBounds(croppedBounds: result.bounds, cropRect: crop)
    XCTAssertEqual(uncropped.minX, originalBounds.minX, accuracy: 0.5)
    XCTAssertEqual(uncropped.minY, originalBounds.minY, accuracy: 0.5)
    XCTAssertEqual(uncropped.width, originalBounds.width, accuracy: 0.5)
    XCTAssertEqual(uncropped.height, originalBounds.height, accuracy: 0.5)
  }
}
