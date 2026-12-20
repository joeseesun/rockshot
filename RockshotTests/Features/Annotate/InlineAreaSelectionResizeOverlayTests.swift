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

  func testInteriorDoubleAndTripleClickTriggerFinishWithoutZeroMoveCommit() throws {
    let view = InlineAreaSelectionResizeNSView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
    view.viewportRect = selectionRect
    view.desktopRect = selectionRect
    view.containerSize = CGSize(width: 600, height: 400)
    view.isInteractionEnabled = true
    view.allowsInteriorMove = true

    var finishCount = 0
    var moveCommitCount = 0
    view.onDoubleClickFinish = { finishCount += 1 }
    view.onMoveCommit = { _ in moveCommitCount += 1 }

    let point = CGPoint(x: 250, y: 190)
    let singleDown = try XCTUnwrap(NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: point,
      modifierFlags: [],
      timestamp: 1.0,
      windowNumber: 0,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1.0
    ))
    let singleUp = try XCTUnwrap(NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: point,
      modifierFlags: [],
      timestamp: 1.04,
      windowNumber: 0,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 0.0
    ))
    view.mouseDown(with: singleDown)
    view.mouseUp(with: singleUp)
    XCTAssertEqual(finishCount, 0)
    XCTAssertEqual(moveCommitCount, 0)

    for clickCount in [2, 3] {
      let down = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: point,
        modifierFlags: [],
        timestamp: 1.2 + Double(clickCount) * 0.1,
        windowNumber: 0,
        context: nil,
        eventNumber: 0,
        clickCount: clickCount,
        pressure: 1.0
      ))
      view.mouseDown(with: down)
    }
    XCTAssertEqual(finishCount, 2)
  }
}
