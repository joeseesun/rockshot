//
//  AnnotateTextResizeTests.swift
//  RockshotTests
//
//  Unit tests for 4-edge text box width/height resizing, anti-corner-swallowing
//  hit-test geometry, rotated/callout anchoring, and persistence round-trip.
//

import AppKit
import CoreGraphics
import XCTest
@testable import Rockshot

@MainActor
final class AnnotateTextResizeTests: XCTestCase {
  private static var retainedAnnotateStates: [AnnotateState] = []

  private func makeAnnotateState() -> AnnotateState {
    let state = AnnotateState(defaults: UserDefaultsFactory.make())
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    Self.retainedAnnotateStates.append(state)
    return state
  }

  private func makeText(
    _ text: String = "Hello",
    fontSize: CGFloat = 16,
    presentation: TextPresentation = .plain,
    rotationDegrees: CGFloat = 0,
    minimumTextHeight: CGFloat? = nil
  ) -> AnnotationItem {
    var properties = AnnotationProperties(fontSize: fontSize, rotationDegrees: rotationDegrees)
    properties.textPresentation = presentation
    properties.minimumTextHeight = minimumTextHeight
    let font = AnnotateTextLayout.resolvedFont(
      size: fontSize,
      fontName: properties.fontName,
      isBold: properties.isBold
    ).font
    let bounds = AnnotateTextLayout.bounds(
      text: text,
      font: font,
      origin: CGPoint(x: 100, y: 100),
      constrainedWidth: 120,
      presentation: presentation,
      minimumBoxHeight: minimumTextHeight
    )
    return AnnotationItem(type: .text(text), bounds: bounds, properties: properties)
  }

  // MARK: - Single-line Hit-Test Golden Matrix (20pt tall box)

  func testHitTest_20ptSingleLineTextBoxDoesNotSwallowEdges() {
    let size = CGSize(width: 100, height: 20)

    // 1. Rotation grip above top edge
    XCTAssertEqual(
      AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: -28), screenSize: size, hasRotationHandle: true),
      .rotation
    )
    XCTAssertNil(
      AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: -28), screenSize: size, hasRotationHandle: false)
    )

    // 2. Callout tail priority when outside box
    XCTAssertEqual(
      AnnotateTextResizeHitTest.hitTest(
        localScreenPoint: CGPoint(x: 80, y: 38),
        screenSize: size,
        hasRotationHandle: true,
        calloutTailLocalScreenPoint: CGPoint(x: 80, y: 38)
      ),
      .calloutTail
    )

    // 3. Four corners (including outward diagonal quadrant)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 0, y: 0), screenSize: size, hasRotationHandle: true), .topLeft)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: -8, y: -8), screenSize: size, hasRotationHandle: true), .topLeft)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 100, y: 0), screenSize: size, hasRotationHandle: true), .topRight)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 0, y: 20), screenSize: size, hasRotationHandle: true), .bottomLeft)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 100, y: 20), screenSize: size, hasRotationHandle: true), .bottomRight)

    // 4. Left & right pure middle edge bands (y in (4, 16) for h = 20)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 0, y: 10), screenSize: size, hasRotationHandle: true), .left)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: -4, y: 10), screenSize: size, hasRotationHandle: true), .left)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 100, y: 10), screenSize: size, hasRotationHandle: true), .right)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 104, y: 10), screenSize: size, hasRotationHandle: true), .right)

    // 5. Top & bottom full edge bands (away from corner bands)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: 0), screenSize: size, hasRotationHandle: true), .top)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: -4), screenSize: size, hasRotationHandle: true), .top)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: 20), screenSize: size, hasRotationHandle: true), .bottom)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: 24), screenSize: size, hasRotationHandle: true), .bottom)

    // 6. Interior body returns nil (moves box)
    XCTAssertNil(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 50, y: 10), screenSize: size, hasRotationHandle: true))
  }

  func testHitTest_tinyHeightBelow8ptDisablesTopBottomEdgeBands() {
    let size = CGSize(width: 80, height: 6)
    XCTAssertNil(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 40, y: 3), screenSize: size, hasRotationHandle: false))
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 0, y: 3), screenSize: size, hasRotationHandle: false), .left)
    XCTAssertEqual(AnnotateTextResizeHitTest.hitTest(localScreenPoint: CGPoint(x: 80, y: 3), screenSize: size, hasRotationHandle: false), .right)
  }

  func testRotatedCursorKindMatchesVisualEdgeAngle() {
    XCTAssertEqual(AnnotateTextResizeHitTest.cursorKind(for: .left, rotationDegrees: 0), .horizontal)
    XCTAssertEqual(AnnotateTextResizeHitTest.cursorKind(for: .top, rotationDegrees: 0), .vertical)
    XCTAssertEqual(AnnotateTextResizeHitTest.cursorKind(for: .left, rotationDegrees: 90), .vertical)
    XCTAssertEqual(AnnotateTextResizeHitTest.cursorKind(for: .top, rotationDegrees: 90), .horizontal)
    XCTAssertEqual(AnnotateTextResizeHitTest.cursorKind(for: .right, rotationDegrees: 45), .diagonalNESW)
  }

  // MARK: - Height & Width Edge Resizing

  func testTopAndBottomResizeSetExplicitMinHeightAndClearWhenCompressed() {
    let item = makeText("Single line")
    let old = item.bounds

    // Drag bottom edge downward (grows minY downward, anchors top maxY)
    let tallerBottom = CGRect(x: old.minX, y: old.maxY - 120, width: old.width, height: 120)
    let expanded = item.applyingTextHeightResize(to: tallerBottom, anchorBottom: false)
    XCTAssertEqual(expanded.bounds.width, old.width, accuracy: 0.01)
    XCTAssertEqual(expanded.bounds.height, 120, accuracy: 0.01)
    XCTAssertEqual(expanded.bounds.maxY, old.maxY, accuracy: 0.01)
    XCTAssertEqual(expanded.properties.fontSize, item.properties.fontSize, accuracy: 0.01)
    XCTAssertEqual(expanded.properties.minimumTextHeight ?? 0, 120, accuracy: 0.01)

    // Compress back down below natural content height -> clamps and clears minimumTextHeight to nil
    let compressedProposal = CGRect(x: old.minX, y: old.maxY - 6, width: old.width, height: 6)
    let compressed = expanded.applyingTextHeightResize(to: compressedProposal, anchorBottom: false)
    XCTAssertNil(compressed.properties.minimumTextHeight)
    XCTAssertEqual(compressed.bounds.height, old.height, accuracy: 0.01)
    XCTAssertEqual(compressed.bounds.maxY, old.maxY, accuracy: 0.01)

    // Drag top edge upward (anchors bottom minY)
    let tallerTop = CGRect(x: old.minX, y: old.minY, width: old.width, height: 100)
    let expandedTop = item.applyingTextHeightResize(to: tallerTop, anchorBottom: true)
    XCTAssertEqual(expandedTop.bounds.minY, old.minY, accuracy: 0.01)
    XCTAssertEqual(expandedTop.bounds.height, 100, accuracy: 0.01)
    XCTAssertEqual(expandedTop.properties.minimumTextHeight ?? 0, 100, accuracy: 0.01)
  }

  func testCornerScalePreservesAndScalesMinimumTextHeight() {
    let tall = makeText("Hello", fontSize: 20, minimumTextHeight: 100)
    let old = tall.bounds
    XCTAssertEqual(old.height, 100, accuracy: 0.01)

    let doubled = tall.applyingTextScale(to: CGRect(x: old.minX, y: old.maxY - 200, width: old.width * 2, height: 200))
    XCTAssertEqual(doubled.properties.fontSize, 40, accuracy: 0.01)
    XCTAssertEqual(doubled.properties.minimumTextHeight ?? 0, 200, accuracy: 0.5)
    XCTAssertEqual(doubled.bounds.height, 200, accuracy: 0.5)
  }

  func testRotatedBottomEdgeResizeKeepsOppositeEdgeAndCalloutTailPinned() throws {
    var item = makeText("Rotated callout", fontSize: 16, presentation: .callout, rotationDegrees: 30)
    let customWorldTail = CGPoint(x: 240, y: 45)
    item.properties.calloutTailTarget = customWorldTail
    let transformBefore = try XCTUnwrap(item.rotationTransform)
    let topMidWorldBefore = CGPoint(x: item.bounds.midX, y: item.bounds.maxY).applying(transformBefore)

    let old = item.bounds
    let proposed = CGRect(x: old.minX, y: old.maxY - 110, width: old.width, height: 110)
    let resized = item.applyingTextHeightResize(to: proposed, anchorBottom: false)
    let transformAfter = try XCTUnwrap(resized.rotationTransform)
    let topMidWorldAfter = CGPoint(x: resized.bounds.midX, y: resized.bounds.maxY).applying(transformAfter)

    XCTAssertEqual(topMidWorldAfter.x, topMidWorldBefore.x, accuracy: 0.01)
    XCTAssertEqual(topMidWorldAfter.y, topMidWorldBefore.y, accuracy: 0.01)
    let tailAfter = try XCTUnwrap(resized.properties.calloutTailTarget)
    XCTAssertEqual(tailAfter.x, customWorldTail.x, accuracy: 0.01)
    XCTAssertEqual(tailAfter.y, customWorldTail.y, accuracy: 0.01)
  }

  func testTypingTextInTallBoxKeepsMinimumHeightThenGrowsAndShrinksBack() throws {
    let state = makeAnnotateState()
    let item = makeText("Hi", fontSize: 16, minimumTextHeight: 110)
    state.annotations = [item]

    state.beginTextEditing(id: item.id, recordsUndo: false)
    state.updateAnnotationText(id: item.id, text: "Line 1\nLine 2")
    let stillTall = try XCTUnwrap(state.annotations.first)
    XCTAssertEqual(stillTall.bounds.height, 110, accuracy: 0.5)
    XCTAssertEqual(stillTall.properties.minimumTextHeight ?? 0, 110, accuracy: 0.5)

    state.updateAnnotationText(id: item.id, text: "1\n2\n3\n4\n5\n6\n7\n8\n9")
    let overflowed = try XCTUnwrap(state.annotations.first)
    XCTAssertGreaterThan(overflowed.bounds.height, 110)

    state.updateAnnotationText(id: item.id, text: "Hi")
    let shrunkBack = try XCTUnwrap(state.annotations.first)
    XCTAssertEqual(shrunkBack.bounds.height, 110, accuracy: 0.5)
    XCTAssertEqual(shrunkBack.properties.minimumTextHeight ?? 0, 110, accuracy: 0.5)
  }

  func testMinimumTextHeightPersistsAndBackwardDecodesNil() throws {
    let item = makeText("Persisted", minimumTextHeight: 96)
    let encoded = try JSONEncoder().encode(PersistedAnnotationProperties(properties: item.properties))
    let decoded = try JSONDecoder().decode(PersistedAnnotationProperties.self, from: encoded)
    XCTAssertEqual(decoded.annotationProperties.minimumTextHeight ?? 0, 96, accuracy: 0.01)

    let legacyJSON = #"{"strokeColor":{"red":1,"green":0,"blue":0,"alpha":1},"fillColor":{"red":0,"green":0,"blue":0,"alpha":0},"strokeWidth":3,"cornerRadius":0,"fontSize":16,"fontName":"SF Pro","opacity":1,"rotationDegrees":0,"watermarkStyle":"single"}"#
    let legacyDecoded = try JSONDecoder().decode(PersistedAnnotationProperties.self, from: Data(legacyJSON.utf8))
    XCTAssertNil(legacyDecoded.annotationProperties.minimumTextHeight)
  }
}
