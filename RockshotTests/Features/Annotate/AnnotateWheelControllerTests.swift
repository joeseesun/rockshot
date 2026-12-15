//
//  AnnotateWheelControllerTests.swift
//  RockshotTests
//
//  Unit tests for scroll-wheel parameter routing, trackpad accumulation and
//  inertia suppression, Undo transaction coalescing, pre-draw defaults, and HUD state.
//

import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class AnnotateWheelControllerTests: XCTestCase {
  private static var retainedAnnotateStates: [AnnotateState] = []

  private func makeAnnotateState() -> AnnotateState {
    let defaults = UserDefaultsFactory.make()
    let state = AnnotateState(defaults: defaults)
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    Self.retainedAnnotateStates.append(state)
    return state
  }

  private func makeInput(
    deltaX: CGFloat = 0,
    deltaY: CGFloat = 1,
    hasPreciseDeltas: Bool = false,
    isMomentum: Bool = false,
    phaseBegan: Bool = false,
    phaseEndedOrCancelled: Bool = false,
    isCommandDown: Bool = false,
    isOptionDown: Bool = false,
    isShiftDown: Bool = false,
    isScrollWheelAdjustEnabled: Bool = true,
    isEditingText: Bool = false,
    canPanInteractively: Bool = false,
    isPointerOverSelectedAnnotation: Bool = false,
    selectedItems: [AnnotateWheelSelectionItem] = [],
    activeTool: AnnotationToolType = .rectangle,
    activeArrowStyle: ArrowStyle = .straight,
    hasExistingWatermark: Bool = false
  ) -> AnnotateWheelInput {
    AnnotateWheelInput(
      deltaX: deltaX,
      deltaY: deltaY,
      hasPreciseDeltas: hasPreciseDeltas,
      isMomentum: isMomentum,
      phaseBegan: phaseBegan,
      phaseEndedOrCancelled: phaseEndedOrCancelled,
      isCommandDown: isCommandDown,
      isOptionDown: isOptionDown,
      isShiftDown: isShiftDown,
      isScrollWheelAdjustEnabled: isScrollWheelAdjustEnabled,
      isEditingText: isEditingText,
      canPanInteractively: canPanInteractively,
      isPointerOverSelectedAnnotation: isPointerOverSelectedAnnotation,
      selectedItems: selectedItems,
      activeTool: activeTool,
      activeArrowStyle: activeArrowStyle,
      hasExistingWatermark: hasExistingWatermark
    )
  }

  // MARK: - Routing & Mapping

  func testPrimaryAndSecondaryParameterMappingCoversAllTools() {
    let primaryCases: [(AnnotateWheelSelectionItem, AnnotateWheelParameter?)] = [
      (AnnotateWheelSelectionItem(tool: .rectangle), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .oval), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .line), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .arrow, arrowStyle: .straight), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .pencil), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .highlighter), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .filledRectangle), .cornerRadius),
      (AnnotateWheelSelectionItem(tool: .blur), .blurIntensity),
      (AnnotateWheelSelectionItem(tool: .spotlight), .spotlightOpacity),
      (AnnotateWheelSelectionItem(tool: .counter), .counterSize),
      (AnnotateWheelSelectionItem(tool: .text), .fontSize),
      (AnnotateWheelSelectionItem(tool: .magnifier), .magnifierZoom),
      (AnnotateWheelSelectionItem(tool: .stamp), .uniformScale),
      (AnnotateWheelSelectionItem(tool: .selection, isEmbeddedImage: true), .uniformScale),
      (AnnotateWheelSelectionItem(tool: .watermark), .opacity),
      (AnnotateWheelSelectionItem(tool: .measure), nil),
    ]
    for (item, expected) in primaryCases {
      XCTAssertEqual(AnnotateWheelRouter.parameter(for: item, secondary: false), expected)
    }

    let secondaryCases: [(AnnotateWheelSelectionItem, AnnotateWheelParameter?)] = [
      (AnnotateWheelSelectionItem(tool: .rectangle), .cornerRadius),
      (AnnotateWheelSelectionItem(tool: .spotlight), .cornerRadius),
      (AnnotateWheelSelectionItem(tool: .arrow, arrowStyle: .elbow), .cornerRadius),
      (AnnotateWheelSelectionItem(tool: .arrow, arrowStyle: .polyline), .cornerRadius),
      (AnnotateWheelSelectionItem(tool: .arrow, arrowStyle: .straight), nil),
      (AnnotateWheelSelectionItem(tool: .magnifier), .strokeWidth),
      (AnnotateWheelSelectionItem(tool: .filledRectangle), .rotation),
      (AnnotateWheelSelectionItem(tool: .oval), .rotation),
      (AnnotateWheelSelectionItem(tool: .text), .rotation),
      (AnnotateWheelSelectionItem(tool: .stamp), .rotation),
      (AnnotateWheelSelectionItem(tool: .selection, isEmbeddedImage: true), .rotation),
      (AnnotateWheelSelectionItem(tool: .watermark), .rotation),
    ]
    for (item, expected) in secondaryCases {
      XCTAssertEqual(AnnotateWheelRouter.parameter(for: item, secondary: true), expected)
    }
  }

  func testTrackpadAccumulationAndMomentumSuppression() {
    let stepper = AnnotateWheelStepper()
    let rect = [AnnotateWheelSelectionItem(tool: .rectangle)]

    // Small delta accumulates without stepping
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 14, hasPreciseDeltas: true, phaseBegan: true, selectedItems: rect)),
      .consumed
    )
    // Next delta crosses 24pt threshold -> 1 step
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 12, hasPreciseDeltas: true, selectedItems: rect)),
      .adjust(parameter: .strokeWidth, steps: 1, isPreDraw: false)
    )
    // Momentum phase is swallowed cleanly
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 40, hasPreciseDeltas: true, isMomentum: true, selectedItems: rect)),
      .consumed
    )
  }

  func testPanVsAdjustConflictResolutionAndHorizontalSecondary() {
    let stepper = AnnotateWheelStepper()
    let rect = [AnnotateWheelSelectionItem(tool: .rectangle)]

    // Cmd+scroll always zooms
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 3, isCommandDown: true, selectedItems: rect)),
      .zoom(delta: 3)
    )

    // Precise trackpad over blank area pans when zoomed in
    XCTAssertEqual(
      stepper.route(makeInput(
        deltaY: 20,
        hasPreciseDeltas: true,
        canPanInteractively: true,
        isPointerOverSelectedAnnotation: false,
        selectedItems: rect
      )),
      .pan
    )

    // Precise trackpad directly over selected annotation adjusts it
    XCTAssertEqual(
      stepper.route(makeInput(
        deltaY: 25,
        hasPreciseDeltas: true,
        canPanInteractively: true,
        isPointerOverSelectedAnnotation: true,
        selectedItems: rect
      )),
      .adjust(parameter: .strokeWidth, steps: 1, isPreDraw: false)
    )

    // Horizontal scroll or Shift+scroll maps to secondary parameter (cornerRadius on rectangle)
    XCTAssertEqual(
      stepper.route(makeInput(deltaX: 1, deltaY: 0, selectedItems: rect)),
      .adjust(parameter: .cornerRadius, steps: 1, isPreDraw: false)
    )
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 1, isShiftDown: true, selectedItems: rect)),
      .adjust(parameter: .cornerRadius, steps: 1, isPreDraw: false)
    )

    // Text editing passes wheel events through
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 1, isEditingText: true, selectedItems: [.init(tool: .text)])),
      .passThrough
    )
  }

  func testHeterogeneousMultiSelectionIsSilentWhileHomogeneousSharesAdjustment() {
    let stepper = AnnotateWheelStepper()
    let mixed = [AnnotateWheelSelectionItem(tool: .rectangle), AnnotateWheelSelectionItem(tool: .text)]
    XCTAssertEqual(stepper.route(makeInput(deltaY: 1, selectedItems: mixed)), .passThrough)

    let shared = [AnnotateWheelSelectionItem(tool: .rectangle), AnnotateWheelSelectionItem(tool: .arrow)]
    XCTAssertEqual(
      stepper.route(makeInput(deltaY: 1, selectedItems: shared)),
      .adjust(parameter: .strokeWidth, steps: 1, isPreDraw: false)
    )
  }

  // MARK: - State Mutation, Undo Coalescing & Pre-Draw Defaults

  func testCoalescedWheelStepsUndoInOneStepEvenBeforeIdleTimer() throws {
    let state = makeAnnotateState()
    let rect = AnnotationItem(
      type: .rectangle,
      bounds: CGRect(x: 40, y: 40, width: 120, height: 80),
      properties: AnnotationProperties(strokeWidth: 3)
    )
    state.annotations = [rect]
    state.selectedAnnotationId = rect.id
    XCTAssertFalse(state.canUndo)

    state.applyWheelStep(parameter: .strokeWidth, steps: 2, isPreDraw: false)
    state.applyWheelStep(parameter: .strokeWidth, steps: 3, isPreDraw: false)

    let updated = try XCTUnwrap(state.annotations.first)
    XCTAssertEqual(updated.properties.strokeWidth, 8, accuracy: 0.01)
    XCTAssertNotNil(state.wheelHud)

    // Calling undo immediately flushes pending wheel transaction and reverts all 5 steps in one undo.
    state.undo()
    let reverted = try XCTUnwrap(state.annotations.first)
    XCTAssertEqual(reverted.properties.strokeWidth, 3, accuracy: 0.01)
    XCTAssertFalse(state.canUndo)
  }

  func testNetZeroWheelChangeDoesNotPushUndoEntry() throws {
    let state = makeAnnotateState()
    let rect = AnnotationItem(
      type: .rectangle,
      bounds: CGRect(x: 40, y: 40, width: 120, height: 80),
      properties: AnnotationProperties(strokeWidth: 4)
    )
    state.annotations = [rect]
    state.selectedAnnotationId = rect.id

    state.applyWheelStep(parameter: .strokeWidth, steps: 2, isPreDraw: false)
    state.applyWheelStep(parameter: .strokeWidth, steps: -2, isPreDraw: false)
    state.flushPendingWheelTransaction()

    XCTAssertEqual(state.annotations.first?.properties.strokeWidth ?? 0, 4, accuracy: 0.01)
    XCTAssertFalse(state.canUndo)
  }

  func testPreDrawWheelAdjustmentUpdatesToolDefaultsWithoutUndo() {
    let state = makeAnnotateState()
    state.selectedTool = .pencil
    let initialWidth = state.defaultAnnotationProperties(for: .pencil).strokeWidth

    state.applyWheelStep(parameter: .strokeWidth, steps: 3, isPreDraw: true)

    XCTAssertEqual(
      state.defaultAnnotationProperties(for: .pencil).strokeWidth,
      AnnotationProperties.clampedControlValue(initialWidth.rounded() + 3),
      accuracy: 0.01
    )
    XCTAssertFalse(state.canUndo)
    XCTAssertNotNil(state.wheelHud?.dotPreviewDiameter)
  }

  func testFilledRectangleUsesCornerRadiusPrimaryAndRotationSecondary() throws {
    let state = makeAnnotateState()
    let filled = AnnotationItem(
      type: .filledRectangle,
      bounds: CGRect(x: 20, y: 20, width: 100, height: 60),
      properties: AnnotationProperties(cornerRadius: 0, rotationDegrees: 0)
    )
    state.annotations = [filled]
    state.selectedAnnotationId = filled.id

    state.applyWheelStep(parameter: .cornerRadius, steps: 4, isPreDraw: false)
    XCTAssertEqual(state.annotations.first?.properties.cornerRadius ?? 0, 8, accuracy: 0.01)

    state.applyWheelStep(parameter: .rotation, steps: 18, isPreDraw: false)
    XCTAssertEqual(state.annotations.first?.properties.rotationDegrees ?? 0, 90, accuracy: 0.01)
  }

  func testUniformScaleKeepsMinimumSideAtLeast16pt() throws {
    let state = makeAnnotateState()
    let stamp = AnnotationItem(
      type: .stamp(StampAnnotation(content: .emoji("🔥"))),
      bounds: CGRect(x: 100, y: 100, width: 20, height: 20),
      properties: AnnotationProperties()
    )
    state.annotations = [stamp]
    state.selectedAnnotationId = stamp.id

    state.applyWheelStep(parameter: .uniformScale, steps: -10, isPreDraw: false)
    let scaled = try XCTUnwrap(state.annotations.first)
    XCTAssertGreaterThanOrEqual(min(scaled.bounds.width, scaled.bounds.height), 15.99)
  }
}
