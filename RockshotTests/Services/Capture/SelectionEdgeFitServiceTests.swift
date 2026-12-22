//
//  SelectionEdgeFitServiceTests.swift
//  RockshotTests
//

import CoreGraphics
import RockshotMeasureCore
import XCTest
@testable import Rockshot

final class SelectionEdgeFitServiceTests: XCTestCase {
  private func makeImage(width: Int, height: Int, fill: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
      for x in 0..<width {
        let (r, g, b) = fill(x, y)
        let offset = (y * width + x) * 4
        bytes[offset] = r
        bytes[offset + 1] = g
        bytes[offset + 2] = b
        bytes[offset + 3] = 255
      }
    }
    let data = Data(bytes)
    let provider = CGDataProvider(data: data as CFData)!
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: false,
      intent: .defaultIntent
    )!
  }

  func testFitShrinksAroundDarkCardInsideWhiteBackdrop() throws {
    let image = makeImage(width: 240, height: 180) { x, y in
      if x >= 60 && x < 180 && y >= 50 && y < 130 {
        return (28, 36, 48)
      }
      return (255, 255, 255)
    }

    let fitted = SelectionEdgeFitService.fit(
      selectionRect: CGRect(x: 20, y: 20, width: 200, height: 140),
      in: image,
      imageFrameInLocalCoords: CGRect(x: 0, y: 0, width: 240, height: 180),
      tolerance: 4
    )

    let rect = try XCTUnwrap(fitted)
    XCTAssertEqual(rect.minX, 60, accuracy: 1.0)
    XCTAssertEqual(rect.minY, 50, accuracy: 1.0)
    XCTAssertEqual(rect.width, 120, accuracy: 1.0)
    XCTAssertEqual(rect.height, 80, accuracy: 1.0)
  }

  func testFitReturnsNilOnUniformBackdrop() {
    let image = makeImage(width: 120, height: 120) { _, _ in (240, 240, 240) }
    let fitted = SelectionEdgeFitService.fit(
      selectionRect: CGRect(x: 10, y: 10, width: 100, height: 100),
      in: image,
      imageFrameInLocalCoords: CGRect(x: 0, y: 0, width: 120, height: 120)
    )
    XCTAssertNil(fitted)
  }

  func testFitReturnsNilWhenTargetIsSmallerThanMinimumSide() {
    let image = makeImage(width: 100, height: 100) { x, y in
      if x >= 45 && x < 55 && y >= 45 && y < 55 {
        return (0, 0, 0)
      }
      return (255, 255, 255)
    }
    let fitted = SelectionEdgeFitService.fit(
      selectionRect: CGRect(x: 20, y: 20, width: 60, height: 60),
      in: image,
      imageFrameInLocalCoords: CGRect(x: 0, y: 0, width: 100, height: 100)
    )
    XCTAssertNil(fitted)
  }

  func testFitToggleRestoresOriginalRectOnSecondPress() {
    let original = CGRect(x: 20, y: 20, width: 200, height: 140)
    let first = SelectionEdgeFitService.resolveToggle(currentRect: original, preFitRect: nil)
    XCTAssertNil(first.restoreRect)
    XCTAssertTrue(first.shouldScan)

    let second = SelectionEdgeFitService.resolveToggle(
      currentRect: CGRect(x: 60, y: 50, width: 120, height: 80),
      preFitRect: original
    )
    XCTAssertEqual(second.restoreRect, original)
    XCTAssertFalse(second.shouldScan)
  }
}
