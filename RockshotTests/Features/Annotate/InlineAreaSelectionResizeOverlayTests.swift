//
//  InlineAreaSelectionResizeOverlayTests.swift
//  RockshotTests
//
//  Unit tests for selection corner, full-edge border, interior move hit-testing,
//  and cursor mapping.
//

import AppKit
import XCTest
@testable import Rockshot

@MainActor
final class InlineAreaSelectionResizeOverlayTests: XCTestCase {
  private let selectionRect = CGRect(x: 100, y: 80, width: 320, height: 220)

  func testHitZoneMatchesAllFourCornersWithPriority() {
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 100, y: 80), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.topLeft)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 420, y: 80), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.topRight)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 100, y: 300), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.bottomLeft)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 420, y: 300), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.bottomRight)
    )
  }

  func testHitZoneMatchesFullBorderEdgesAwayFromMidpoints() {
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 140, y: 80), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.top)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 380, y: 300), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.bottom)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 100, y: 120), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.left)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 420, y: 260), selectionRect: selectionRect, allowsInteriorMove: false),
      .handle(.right)
    )
  }

  func testInteriorPassesThroughWhenDrawingAndMovesWhenAllowed() {
    let center = CGPoint(x: 250, y: 190)
    XCTAssertNil(
      InlineAreaSelectionHitTester.hitZone(at: center, selectionRect: selectionRect, allowsInteriorMove: false)
    )
    XCTAssertEqual(
      InlineAreaSelectionHitTester.hitZone(at: center, selectionRect: selectionRect, allowsInteriorMove: true),
      .interiorMove
    )
    XCTAssertNil(
      InlineAreaSelectionHitTester.hitZone(at: CGPoint(x: 10, y: 10), selectionRect: selectionRect, allowsInteriorMove: true)
    )
  }

  func testCursorsResolveForAllHandlesAndMoveStates() {
    let tl = InlineAreaSelectionCursorResolver.resizeCursor(for: .topLeft)
    let tr = InlineAreaSelectionCursorResolver.resizeCursor(for: .topRight)
    XCTAssertNotEqual(tl.image.tiffRepresentation, tr.image.tiffRepresentation)
    XCTAssertEqual(
      InlineAreaSelectionCursorResolver.cursor(for: .interiorMove, isDragging: false),
      NSCursor.openHand
    )
    XCTAssertEqual(
      InlineAreaSelectionCursorResolver.cursor(for: .interiorMove, isDragging: true),
      NSCursor.closedHand
    )
  }
}
