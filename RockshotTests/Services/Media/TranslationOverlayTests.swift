//
//  TranslationOverlayTests.swift
//  RockshotTests
//

import AppKit
import CoreGraphics
import XCTest
@testable import Rockshot

final class TranslationOverlayTests: XCTestCase {
  @MainActor private var target: TranslationLanguage { TranslationLanguage(identifier: "zh-Hans") }
  private var size: CGSize { CGSize(width: 300, height: 200) }
  private var canvas: CGRect { CGRect(x: 0, y: 0, width: 600, height: 400) }

  /// Input in bottom-left pixel space. The screenshot is a 2x Retina bitmap.
  private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> OCRTextLine {
    OCRTextLine(
      text: text, confidence: 1,
      boundingBox: CGRect(x: x / 600, y: y / 400, width: width / 600, height: 20 / 400)
    )
  }

  @MainActor
  private func fixture(_ lines: [OCRTextLine]) throws -> TranslationOverlay {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 600 * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(canvas)
    context.setFillColor(CGColor(gray: 0.08, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 600, height: 200))
    for line in lines {
      let rect = VisionImageGeometry.annotateRect(fromVisionBoundingBox: line.boundingBox, imageSize: canvas.size)
      context.setFillColor(CGColor(gray: rect.midY > 200 ? 0 : 1, alpha: 1))
      context.fill(rect.insetBy(dx: 3, dy: 4))
    }
    return TranslationOverlay(image: try XCTUnwrap(context.makeImage()), size: size, lines: lines)
  }

  private func pixels(_ image: CGImage, _ rect: CGRect) throws -> Data {
    let crop = try XCTUnwrap(image.cropping(to: VisionImageGeometry.flippedVertically(rect, imageHeight: canvas.height)))
    let context = try XCTUnwrap(CGContext(
      data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(crop, in: CGRect(origin: .zero, size: rect.size))
    return Data(bytes: try XCTUnwrap(context.data), count: crop.width * crop.height * 4)
  }

  @MainActor
  func testShortSidebarLabelsStaySeparateBesideAWrappedParagraph() throws {
    let layout = try fixture([
      line("Inbox", 15, 360, 54), line("Notification preferences", 155, 360, 260),
      line("Sent", 15, 326, 45), line("Receive a desktop alert when someone", 155, 326, 383),
      line("Drafts", 15, 300, 56), line("mentions you in a comment.", 155, 300, 300),
      line("Trash", 15, 274, 55), line("Settings", 15, 248, 80)
    ])
    XCTAssertEqual(layout.texts(for: target), [
      "Inbox", "Notification preferences", "Sent",
      "Receive a desktop alert when someone mentions you in a comment.", "Drafts", "Trash", "Settings"
    ])
    XCTAssertEqual(layout.regions[3].rows.count, 2)
  }

  @MainActor
  func testRetinaTranslationPreservesSkippedMissingAndUnchangedPixels() async throws {
    let layout = try fixture([
      line("Settings", 20, 340, 90), line("https://example.com", 150, 340, 192),
      line("12:55", 405, 340, 70), line("保持原文", 20, 268, 115),
      line("Network", 20, 150, 90), line("Account", 350, 150, 100), line("Rockshot", 20, 50, 93)
    ])
    XCTAssertEqual(layout.texts(for: target), ["Settings", "Network", "Account", "Rockshot"])
    let rendered = try await layout.render(["设置", nil, "账户", "Rockshot"], target: target)
    XCTAssertEqual(rendered.size, size)
    let result = try XCTUnwrap(AnnotateExporter.bestCGImage(from: rendered))
    XCTAssertEqual(result.width, 600)
    XCTAssertEqual(result.height, 400)
    for region in layout.regions {
      let box = region.bounds.integral
      let before = try pixels(layout.image, box)
      let after = try pixels(result, box)
      if ["Settings", "Account"].contains(region.text) {
        XCTAssertNotEqual(before, after)
        XCTAssertGreaterThan(Set(after).count, 8) // anti-aliased text, not a blank cover
      } else {
        XCTAssertEqual(before, after, region.text)
      }
    }
  }

  @MainActor
  func testLongLabelsRespectTheImageAndNeighbors() async throws {
    let layout = try fixture([
      line("Close", 0, 380, 48), line("12:55", 62, 380, 52), line("Preferences", 482, 380, 118),
      line("Hello", 0, 356, 50)
    ])
    let limits = layout.regions.indices.map {
      TranslationOverlayRenderer.availableArea(for: $0, regions: layout.regions, canvas: canvas)
    }
    for (index, rect) in limits.enumerated() {
      XCTAssertTrue(canvas.contains(rect))
      for other in layout.regions.indices where index != other {
        XCTAssertTrue(rect.intersection(layout.regions[other].bounds).isEmpty)
      }
    }
    let translation = String(repeating: "保留完整翻译", count: 6)
    let output = try await layout.render([translation, "偏好设置"], target: target)
    let bitmap = try XCTUnwrap(AnnotateExporter.bestCGImage(from: output))
    for index in [1, 3] {
      let box = layout.regions[index].bounds.integral
      XCTAssertEqual(try pixels(layout.image, box), try pixels(bitmap, box))
    }
  }

  @MainActor
  func testLongImageSeamsKeepOneCompleteLineAtTheCorrectHeight() {
    let strips = TranslationOverlay.strips(height: 3600)
    XCTAssertEqual(strips, [0..<1896, 1704..<3600])
    var page: [OCRTextLine] = []
    func observation(_ text: String, _ y: Int) -> OCRTextLine {
      let box = CGRect(x: 0.05, y: CGFloat(y) / 1896, width: 0.9, height: 22.0 / 1896)
      return OCRTextLine(text: text, confidence: 1, boundingBox: box)
    }
    TranslationOverlay.append(
      [observation("Top", 1800), observation("Middle", 80), observation("Cut off", 0)],
      from: strips[0], height: 3600, to: &page
    )
    TranslationOverlay.append(
      [observation("Middle", 1785), observation("Complete", 1696), observation("Bottom", 10)],
      from: strips[1], height: 3600, to: &page
    )
    XCTAssertEqual(page.map(\.text), ["Top", "Middle", "Complete", "Bottom"])
    XCTAssertEqual(page.map { Int(($0.boundingBox.minY * 3600).rounded()) }, [3504, 1784, 1696, 10])
  }
}
