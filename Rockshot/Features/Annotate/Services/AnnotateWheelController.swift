//
//  AnnotateWheelController.swift
//  Rockshot
//
//  [INPUT]: depends on CoreGraphics, Foundation, AnnotationToolType, ArrowStyle
//  [OUTPUT]: provides AnnotateWheelParameter, AnnotateWheelSelectionItem, AnnotateWheelAction, AnnotateWheelRouter, and AnnotateWheelStepper
//  [POS]: Pure nonisolated scroll-wheel routing, stepping, inertia suppression, and parameter mapping shared by AnnotateWindow and InlineAreaAnnotateSession
//  [PROTOCOL]: Update this header on change, then check CLAUDE.md
//

import CoreGraphics
import Foundation

nonisolated enum AnnotateWheelParameter: Equatable, Sendable {
  case strokeWidth
  case blurIntensity
  case spotlightOpacity
  case counterSize
  case fontSize
  case magnifierZoom
  case cornerRadius
  case uniformScale
  case opacity
  case rotation
}

nonisolated struct AnnotateWheelSelectionItem: Equatable, Sendable {
  let tool: AnnotationToolType
  let isEmbeddedImage: Bool
  let arrowStyle: ArrowStyle?

  init(tool: AnnotationToolType, isEmbeddedImage: Bool = false, arrowStyle: ArrowStyle? = nil) {
    self.tool = tool
    self.isEmbeddedImage = isEmbeddedImage
    self.arrowStyle = arrowStyle
  }
}

nonisolated struct AnnotateWheelInput: Equatable, Sendable {
  let deltaX: CGFloat
  let deltaY: CGFloat
  let hasPreciseDeltas: Bool
  let isMomentum: Bool
  let phaseBegan: Bool
  let phaseEndedOrCancelled: Bool
  let isCommandDown: Bool
  let isOptionDown: Bool
  let isShiftDown: Bool
  let isScrollWheelAdjustEnabled: Bool
  let isEditingText: Bool
  let canPanInteractively: Bool
  let isPointerOverSelectedAnnotation: Bool
  let selectedItems: [AnnotateWheelSelectionItem]
  let activeTool: AnnotationToolType
  let activeArrowStyle: ArrowStyle
  let hasExistingWatermark: Bool
}

nonisolated enum AnnotateWheelAction: Equatable, Sendable {
  case zoom(delta: CGFloat)
  case pan
  case adjust(parameter: AnnotateWheelParameter, steps: Int, isPreDraw: Bool)
  case consumed
  case passThrough
}

nonisolated struct AnnotateWheelResolution: Equatable, Sendable {
  let parameter: AnnotateWheelParameter
  let isPreDraw: Bool
}

nonisolated enum AnnotateWheelRouter {
  static let trackpadStepThreshold: CGFloat = 24
  static let uniformScaleFactorPerStep: CGFloat = 1.08
  static let rotationStepDegrees: CGFloat = 5
  static let fontSizeStep: CGFloat = 2
  static let cornerRadiusStep: CGFloat = 2
  static let maxPreDrawCornerRadius: CGFloat = 40
  static let opacityStep: CGFloat = 0.05

  static func parameter(for item: AnnotateWheelSelectionItem, secondary: Bool) -> AnnotateWheelParameter? {
    if item.isEmbeddedImage {
      return secondary ? .rotation : .uniformScale
    }

    if secondary {
      switch item.tool {
      case .rectangle, .spotlight:
        return .cornerRadius
      case .arrow:
        if item.arrowStyle == .elbow || item.arrowStyle == .polyline {
          return .cornerRadius
        }
        return nil
      case .magnifier:
        return .strokeWidth
      case .filledRectangle, .oval, .text, .stamp, .watermark:
        return .rotation
      default:
        return nil
      }
    }

    switch item.tool {
    case .rectangle, .oval, .line, .arrow, .pencil, .highlighter:
      return .strokeWidth
    case .filledRectangle:
      return .cornerRadius
    case .blur:
      return .blurIntensity
    case .spotlight:
      return .spotlightOpacity
    case .counter:
      return .counterSize
    case .text:
      return .fontSize
    case .magnifier:
      return .magnifierZoom
    case .stamp:
      return .uniformScale
    case .watermark:
      return .opacity
    case .selection, .crop, .cutOut, .measure, .mockup:
      return nil
    }
  }

  static func resolveSelectionParameter(
    items: [AnnotateWheelSelectionItem],
    secondary: Bool
  ) -> AnnotateWheelParameter? {
    guard let first = items.first,
          let firstParam = parameter(for: first, secondary: secondary) else {
      return nil
    }
    for item in items.dropFirst() {
      guard parameter(for: item, secondary: secondary) == firstParam else {
        return nil
      }
    }
    return firstParam
  }

  static func preDrawParameter(
    for tool: AnnotationToolType,
    arrowStyle: ArrowStyle,
    secondary: Bool,
    hasExistingWatermark: Bool
  ) -> AnnotateWheelParameter? {
    switch tool {
    case .selection, .crop, .cutOut, .measure, .mockup, .stamp:
      return nil
    case .watermark:
      if !hasExistingWatermark {
        return secondary ? .rotation : .opacity
      }
      return secondary ? .rotation : .opacity
    default:
      let item = AnnotateWheelSelectionItem(tool: tool, arrowStyle: tool == .arrow ? arrowStyle : nil)
      return parameter(for: item, secondary: secondary)
    }
  }

  static func resolveTarget(
    selectedItems: [AnnotateWheelSelectionItem],
    activeTool: AnnotationToolType,
    activeArrowStyle: ArrowStyle,
    secondary: Bool,
    hasExistingWatermark: Bool
  ) -> AnnotateWheelResolution? {
    if !selectedItems.isEmpty {
      guard let param = resolveSelectionParameter(items: selectedItems, secondary: secondary) else {
        return nil
      }
      return AnnotateWheelResolution(parameter: param, isPreDraw: false)
    }
    guard let param = preDrawParameter(
      for: activeTool,
      arrowStyle: activeArrowStyle,
      secondary: secondary,
      hasExistingWatermark: hasExistingWatermark
    ) else {
      return nil
    }
    let isPreDraw = !(activeTool == .watermark && hasExistingWatermark)
    return AnnotateWheelResolution(parameter: param, isPreDraw: isPreDraw)
  }

  /// Steps rotation on a 5° grid, attracting right angles cleanly and clamping watermark angles to ±45°.
  static func steppedRotation(from current: CGFloat, steps: Int, isWatermark: Bool) -> CGFloat {
    guard steps != 0 else { return current }
    let snappedBase = (current / rotationStepDegrees).rounded() * rotationStepDegrees
    let raw = snappedBase + CGFloat(steps) * rotationStepDegrees
    if isWatermark {
      return AnnotationProperties.clampedRotationDegrees(raw)
    }
    let wrapped = AnnotationProperties.normalizedRotationDegrees(raw)
    for cardinal: CGFloat in [0, 90, -90, 180, -180] where abs(wrapped - cardinal) <= 2.5 {
      return AnnotationProperties.normalizedRotationDegrees(cardinal)
    }
    return wrapped
  }

  /// Scales a box size uniformly around its center by 8% per scroll step while keeping minimum side >= 16pt.
  static func steppedScaleSize(
    from currentSize: CGSize,
    steps: Int,
    minSide: CGFloat = 16,
    maxSide: CGFloat = 4096
  ) -> CGSize {
    guard steps != 0, currentSize.width > 0, currentSize.height > 0 else { return currentSize }
    let rawFactor = pow(uniformScaleFactorPerStep, CGFloat(steps))
    let currentMin = min(currentSize.width, currentSize.height)
    let currentMax = max(currentSize.width, currentSize.height)
    let minAllowedFactor = minSide / currentMin
    let maxAllowedFactor = maxSide / currentMax
    let clampedFactor = min(max(rawFactor, minAllowedFactor), maxAllowedFactor)
    return CGSize(
      width: currentSize.width * clampedFactor,
      height: currentSize.height * clampedFactor
    )
  }
}

final class AnnotateWheelStepper: @unchecked Sendable {
  private var accumulator: CGFloat = 0

  func reset() {
    accumulator = 0
  }

  func route(_ input: AnnotateWheelInput) -> AnnotateWheelAction {
    if input.isCommandDown {
      guard input.deltaY != 0 else { return .passThrough }
      return .zoom(delta: input.deltaY)
    }

    if input.isEditingText {
      return .passThrough
    }

    let wantsSecondary = input.isOptionDown
      || input.isShiftDown
      || (abs(input.deltaX) > abs(input.deltaY) && input.deltaX != 0)
    let resolution = AnnotateWheelRouter.resolveTarget(
      selectedItems: input.selectedItems,
      activeTool: input.activeTool,
      activeArrowStyle: input.activeArrowStyle,
      secondary: wantsSecondary,
      hasExistingWatermark: input.hasExistingWatermark
    )

    // When the global toggle is off, preserve legacy behavior: zoom magnifier on hover or pan.
    if !input.isScrollWheelAdjustEnabled {
      let isSelectedMagnifierHover = input.isPointerOverSelectedAnnotation
        && input.selectedItems.contains { $0.tool == .magnifier }
      if isSelectedMagnifierHover, !wantsSecondary {
        return stepAdjustment(input: input, parameter: .magnifierZoom, isPreDraw: false)
      }
      if input.canPanInteractively, input.deltaX != 0 || input.deltaY != 0 {
        return .pan
      }
      return .passThrough
    }

    // Precise trackpad pan owns blank canvas space when zoomed in, unless pointer hovers a selected annotation.
    if input.hasPreciseDeltas, input.canPanInteractively, !input.isPointerOverSelectedAnnotation {
      if input.deltaX != 0 || input.deltaY != 0 {
        return .pan
      }
      return .passThrough
    }

    guard let resolution else {
      if input.canPanInteractively, input.deltaX != 0 || input.deltaY != 0 {
        return .pan
      }
      return .passThrough
    }

    return stepAdjustment(input: input, parameter: resolution.parameter, isPreDraw: resolution.isPreDraw)
  }

  private func stepAdjustment(
    input: AnnotateWheelInput,
    parameter: AnnotateWheelParameter,
    isPreDraw: Bool
  ) -> AnnotateWheelAction {
    if input.isMomentum {
      return .consumed
    }

    let rawDelta = abs(input.deltaY) >= abs(input.deltaX) ? input.deltaY : input.deltaX
    guard rawDelta != 0 || input.phaseBegan || input.phaseEndedOrCancelled else {
      return .consumed
    }

    if input.phaseBegan {
      accumulator = 0
    }

    if !input.hasPreciseDeltas {
      accumulator = 0
      let steps = rawDelta > 0 ? 1 : -1
      return .adjust(parameter: parameter, steps: steps, isPreDraw: isPreDraw)
    }

    accumulator += rawDelta
    var steps = 0
    while abs(accumulator) >= AnnotateWheelRouter.trackpadStepThreshold {
      if accumulator > 0 {
        steps += 1
        accumulator -= AnnotateWheelRouter.trackpadStepThreshold
      } else {
        steps -= 1
        accumulator += AnnotateWheelRouter.trackpadStepThreshold
      }
    }

    if input.phaseEndedOrCancelled {
      accumulator = 0
    }

    if steps == 0 {
      return .consumed
    }
    return .adjust(parameter: parameter, steps: steps, isPreDraw: isPreDraw)
  }
}
