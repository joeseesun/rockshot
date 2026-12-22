//
//  ScreenshotComparisonViewportTests.swift
//  RockshotTests
//

import CoreGraphics
import XCTest
@testable import Rockshot

final class ScreenshotComparisonViewportTests: XCTestCase {
  func testUnionExtentAndTopLeftAlignmentStayStableAcrossDifferentSizes() {
    var viewport = ScreenshotComparisonViewport(
      firstSize: CGSize(width: 1000, height: 600),
      secondSize: CGSize(width: 800, height: 400),
      viewSize: CGSize(width: 500, height: 400),
      backingScale: 1.0
    )
    XCTAssertEqual(viewport.unionExtent, CGSize(width: 1000, height: 600))
    XCTAssertEqual(viewport.fitZoom, 0.5, accuracy: 0.0001)

    let firstRect = viewport.drawRect(for: viewport.firstSize)
    let secondRect = viewport.drawRect(for: viewport.secondSize)
    XCTAssertEqual(firstRect.minX, secondRect.minX, accuracy: 0.0001)
    XCTAssertEqual(firstRect.maxY, secondRect.maxY, accuracy: 0.0001)
    XCTAssertEqual(secondRect.width, 400, accuracy: 0.0001)
    XCTAssertEqual(secondRect.height, 200, accuracy: 0.0001)

    viewport.setActualSize()
    XCTAssertEqual(viewport.zoom, 1.0, accuracy: 0.0001)
  }

  func testZoomAroundAnchorPreservesAnchorPixelAndPanClamps() {
    var viewport = ScreenshotComparisonViewport(
      firstSize: CGSize(width: 1000, height: 800),
      secondSize: CGSize(width: 1000, height: 800),
      viewSize: CGSize(width: 500, height: 400),
      backingScale: 1.0
    )
    let anchor = CGPoint(x: 120, y: 90)
    let before = viewport.unionDrawRect()
    let beforePixelX = (anchor.x - before.minX) / viewport.pointsPerPixel
    let beforePixelY = (anchor.y - before.minY) / viewport.pointsPerPixel

    viewport.zoom(by: 2.0, around: anchor)
    let after = viewport.unionDrawRect()
    let afterPixelX = (anchor.x - after.minX) / viewport.pointsPerPixel
    let afterPixelY = (anchor.y - after.minY) / viewport.pointsPerPixel

    XCTAssertEqual(beforePixelX, afterPixelX, accuracy: 0.5)
    XCTAssertEqual(beforePixelY, afterPixelY, accuracy: 0.5)

    viewport.pan(by: CGSize(width: 10_000, height: -10_000))
    XCTAssertLessThan(abs(viewport.offset.x), 500)
    XCTAssertLessThan(abs(viewport.offset.y), 500)
  }
}
