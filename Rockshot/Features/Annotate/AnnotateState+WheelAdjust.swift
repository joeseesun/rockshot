//
//  AnnotateState+WheelAdjust.swift
//  Rockshot
//
//  [INPUT]: depends on AnnotateState, AnnotateWheelController, AnnotationItem, and PreferencesManager
//  [OUTPUT]: provides AnnotateWheelHudState, PendingWheelUndoTransaction, wheel input factory, coalesced Undo transaction lifecycle, and applyWheelStep
//  [POS]: Scroll-wheel parameter adjustment state extension for AnnotateState, decoupled from window event monitors
//  [PROTOCOL]: Update this header on change, then check CLAUDE.md
//

import CoreGraphics
import Foundation
import SwiftUI

struct AnnotateWheelHudState: Equatable {
  let label: String
  let valueText: String
  let dotPreviewDiameter: CGFloat?
}

extension AnnotateState {
  struct PendingWheelUndoTransaction {
    let snapshotBefore: AnnotationSnapshot
    let parameter: AnnotateWheelParameter
    let targetIDs: Set<UUID>
  }

  static let wheelUndoFlushDelayNanoseconds: UInt64 = 450_000_000
  static let wheelHudDismissDelayNanoseconds: UInt64 = 800_000_000

  var isPointerOverSelectedAnnotation: Bool {
    guard let point = canvasMouseLocation else { return false }
    return selectedAnnotations.contains { $0.containsPoint(point, baseTolerance: 6) }
  }

  var wheelSelectionItems: [AnnotateWheelSelectionItem] {
    selectedAnnotations.map { annotation in
      let isEmbedded: Bool = {
        if case .embeddedImage = annotation.type { return true }
        return false
      }()
      let arrowStyle: ArrowStyle? = {
        if case .arrow(let geometry) = annotation.type { return geometry.style }
        return nil
      }()
      return AnnotateWheelSelectionItem(
        tool: annotation.type.toolType,
        isEmbeddedImage: isEmbedded,
        arrowStyle: arrowStyle
      )
    }
  }

  func makeWheelInput(
    deltaX: CGFloat,
    deltaY: CGFloat,
    hasPreciseDeltas: Bool,
    isMomentum: Bool,
    phaseBegan: Bool,
    phaseEndedOrCancelled: Bool,
    isCommandDown: Bool,
    isOptionDown: Bool,
    isShiftDown: Bool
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
      isScrollWheelAdjustEnabled: AnnotateScrollWheelAdjustPreference.isEnabled(userDefaults: defaults),
      isEditingText: editingTextAnnotationId != nil,
      canPanInteractively: canPanInteractively,
      isPointerOverSelectedAnnotation: isPointerOverSelectedAnnotation,
      selectedItems: wheelSelectionItems,
      activeTool: selectedTool,
      activeArrowStyle: activeArrowStyle,
      hasExistingWatermark: annotations.contains {
        if case .watermark = $0.type { return true }
        return false
      }
    )
  }

  func flushPendingWheelTransaction() {
    wheelTransactionFlushTask?.cancel()
    wheelTransactionFlushTask = nil
    guard let tx = pendingWheelUndoTransaction else { return }
    pendingWheelUndoTransaction = nil
    guard !Self.annotationsContentEqual(tx.snapshotBefore.annotations, annotations) else { return }
    pushUndoSnapshot(tx.snapshotBefore, annotationCount: tx.snapshotBefore.annotations.count)
  }

  private static func annotationsContentEqual(_ lhs: [AnnotationItem], _ rhs: [AnnotationItem]) -> Bool {
    guard lhs.count == rhs.count else { return false }
    for (left, right) in zip(lhs, rhs) {
      if left.id != right.id
        || left.type != right.type
        || left.bounds != right.bounds
        || left.properties != right.properties {
        return false
      }
    }
    return true
  }

  private func beginOrContinueWheelTransaction(
    parameter: AnnotateWheelParameter,
    targetIDs: Set<UUID>
  ) {
    if let current = pendingWheelUndoTransaction,
       current.parameter != parameter || current.targetIDs != targetIDs {
      flushPendingWheelTransaction()
    }
    if pendingWheelUndoTransaction == nil {
      pendingWheelUndoTransaction = PendingWheelUndoTransaction(
        snapshotBefore: currentSnapshot(),
        parameter: parameter,
        targetIDs: targetIDs
      )
    }
    wheelTransactionFlushTask?.cancel()
    wheelTransactionFlushTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: Self.wheelUndoFlushDelayNanoseconds)
      guard !Task.isCancelled else { return }
      self?.flushPendingWheelTransaction()
    }
  }

  private func showWheelHud(_ hud: AnnotateWheelHudState) {
    wheelHud = hud
    wheelHudDismissTask?.cancel()
    wheelHudDismissTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: Self.wheelHudDismissDelayNanoseconds)
      guard !Task.isCancelled else { return }
      self?.wheelHud = nil
    }
  }

  func applyWheelStep(parameter: AnnotateWheelParameter, steps: Int, isPreDraw: Bool) {
    guard steps != 0 else { return }
    if isPreDraw {
      applyPreDrawWheelStep(parameter: parameter, steps: steps)
      return
    }
    applySelectionWheelStep(parameter: parameter, steps: steps)
  }

  private func applyPreDrawWheelStep(parameter: AnnotateWheelParameter, steps: Int) {
    let tool = selectedTool
    let current = defaultAnnotationProperties(for: tool)

    switch parameter {
    case .strokeWidth:
      let next = AnnotationProperties.clampedControlValue(current.strokeWidth.rounded() + CGFloat(steps))
      rememberAnnotationStrokeWidth(next, for: tool)
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudStroke,
        valueText: "\(Int(next.rounded())) px",
        dotPreviewDiameter: min(max(next, 3), 18)
      ))

    case .blurIntensity:
      let next = AnnotationProperties.clampedControlValue(current.strokeWidth.rounded() + CGFloat(steps))
      updateDefaultAnnotationProperties(for: .blur, strokeWidth: next)
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudBlur,
        valueText: "\(Int((next / AnnotationProperties.controlValueRange.upperBound * 100).rounded()))%",
        dotPreviewDiameter: nil
      ))

    case .counterSize:
      let next = AnnotationProperties.clampedControlValue(current.strokeWidth.rounded() + CGFloat(steps))
      rememberAnnotationStrokeWidth(next, for: .counter)
      let diameter = Int(AnnotationProperties.counterDiameter(for: next).rounded())
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudCounterSize,
        valueText: "\(diameter) px",
        dotPreviewDiameter: min(max(next, 4), 18)
      ))

    case .spotlightOpacity:
      let raw = current.spotlightOpacity + CGFloat(steps) * AnnotateWheelRouter.opacityStep
      let next = AnnotationProperties.clampedSpotlightOpacity((raw * 20).rounded() / 20)
      rememberAnnotationSpotlightOpacity(next, for: .spotlight)
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudDim,
        valueText: "\(Int((next * 100).rounded()))%",
        dotPreviewDiameter: nil
      ))

    case .fontSize:
      let next = min(max((current.fontSize / 2).rounded() * 2 + CGFloat(steps) * AnnotateWheelRouter.fontSizeStep, 12), 72)
      rememberAnnotationFontSize(next, for: tool)
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudFontSize,
        valueText: "\(Int(next.rounded())) pt",
        dotPreviewDiameter: nil
      ))

    case .cornerRadius:
      let raw = current.cornerRadius + CGFloat(steps) * AnnotateWheelRouter.cornerRadiusStep
      let next = min(max(raw.rounded(), 0), AnnotateWheelRouter.maxPreDrawCornerRadius)
      if tool == .arrow {
        updateDefaultAnnotationProperties(for: .arrow, cornerRadius: next)
      } else {
        rememberAnnotationCornerRadius(next, for: tool)
      }
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudCornerRadius,
        valueText: "\(Int(next.rounded())) px",
        dotPreviewDiameter: nil
      ))

    case .magnifierZoom:
      var style = magnifierStyle
      let directionUp = steps > 0
      for _ in 0 ..< abs(steps) {
        style.zoom = MagnifierGeometry.steppedZoom(from: style.zoom, up: directionUp, for: style.shape)
      }
      updateMagnifierStyle { $0.zoom = style.zoom }
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudZoom,
        valueText: String(format: "%.1f×", style.zoom),
        dotPreviewDiameter: nil
      ))

    case .opacity:
      let raw = current.opacity + CGFloat(steps) * AnnotateWheelRouter.opacityStep
      let next = AnnotationProperties.clampedOpacity((raw * 20).rounded() / 20)
      rememberWatermarkOpacity(next)
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudOpacity,
        valueText: "\(Int((next * 100).rounded()))%",
        dotPreviewDiameter: nil
      ))

    case .rotation:
      let next = AnnotateWheelRouter.steppedRotation(from: current.rotationDegrees, steps: steps, isWatermark: tool == .watermark)
      rememberWatermarkRotation(next)
      showWheelHud(AnnotateWheelHudState(
        label: L10n.AnnotateUI.wheelHudRotate,
        valueText: "\(Int(next.rounded()))°",
        dotPreviewDiameter: nil
      ))

    case .uniformScale:
      break
    }
  }

  private func applySelectionWheelStep(parameter: AnnotateWheelParameter, steps: Int) {
    let targetIndices: [Int]
    if !selectedAnnotationIds.isEmpty {
      targetIndices = annotations.indices.filter { selectedAnnotationIds.contains(annotations[$0].id) }
    } else if selectedTool == .watermark {
      targetIndices = annotations.indices.filter {
        if case .watermark = annotations[$0].type { return true }
        return false
      }
    } else {
      targetIndices = []
    }
    guard !targetIndices.isEmpty else { return }

    let targetIDs = Set(targetIndices.map { annotations[$0].id })
    beginOrContinueWheelTransaction(parameter: parameter, targetIDs: targetIDs)

    isApplyingPropertyEdit = true
    defer { isApplyingPropertyEdit = false }

    var primaryHud: AnnotateWheelHudState?

    for index in targetIndices {
      let item = annotations[index]
      let oldSelectionBounds = item.selectionBounds
      var updated = item

      switch parameter {
      case .strokeWidth:
        let next = AnnotationProperties.clampedControlValue(item.properties.strokeWidth.rounded() + CGFloat(steps))
        updated.properties.strokeWidth = next
        if case .magnifier = item.type {
          updateDefaultAnnotationProperties(for: .magnifier, strokeWidth: next)
        } else {
          rememberAnnotationStrokeWidth(next, for: item.type.toolType)
        }
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudStroke,
          valueText: "\(Int(next.rounded())) px",
          dotPreviewDiameter: min(max(next, 3), 18)
        )

      case .blurIntensity:
        let next = AnnotationProperties.clampedControlValue(item.properties.strokeWidth.rounded() + CGFloat(steps))
        updated.properties.strokeWidth = next
        updateDefaultAnnotationProperties(for: .blur, strokeWidth: next)
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudBlur,
          valueText: "\(Int((next / AnnotationProperties.controlValueRange.upperBound * 100).rounded()))%",
          dotPreviewDiameter: nil
        )

      case .counterSize:
        let next = AnnotationProperties.clampedControlValue(item.properties.strokeWidth.rounded() + CGFloat(steps))
        updated.properties.strokeWidth = next
        let center = CGPoint(x: item.bounds.midX, y: item.bounds.midY)
        updated.bounds = counterBounds(center: center, controlValue: next)
        rememberAnnotationStrokeWidth(next, for: .counter)
        let diameter = Int(AnnotationProperties.counterDiameter(for: next).rounded())
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudCounterSize,
          valueText: "\(diameter) px",
          dotPreviewDiameter: min(max(next, 4), 18)
        )

      case .spotlightOpacity:
        let raw = item.properties.spotlightOpacity + CGFloat(steps) * AnnotateWheelRouter.opacityStep
        let next = AnnotationProperties.clampedSpotlightOpacity((raw * 20).rounded() / 20)
        updated.properties.spotlightOpacity = next
        rememberAnnotationSpotlightOpacity(next, for: .spotlight)
        pendingFullCanvasInvalidation = true
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudDim,
          valueText: "\(Int((next * 100).rounded()))%",
          dotPreviewDiameter: nil
        )

      case .fontSize:
        let next = AnnotateTextLayout.clampedFontSize(
          (item.properties.fontSize / 2).rounded() * 2 + CGFloat(steps) * AnnotateWheelRouter.fontSizeStep
        )
        updated.properties.fontSize = next
        if case .text(let content) = item.type {
          updated.bounds = resizedTextBounds(
            id: item.id,
            text: content,
            properties: updated.properties,
            currentBounds: item.bounds
          )
        }
        rememberAnnotationFontSize(next, for: item.type.toolType)
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudFontSize,
          valueText: "\(Int(next.rounded())) pt",
          dotPreviewDiameter: nil
        )

      case .magnifierZoom:
        if case .magnifier(var geometry) = item.type {
          let directionUp = steps > 0
          for _ in 0 ..< abs(steps) {
            geometry.style.zoom = MagnifierGeometry.steppedZoom(
              from: geometry.style.zoom,
              up: directionUp,
              for: geometry.style.shape
            )
          }
          updated.type = .magnifier(geometry)
          magnifierStyle.zoom = geometry.style.zoom
          if let data = try? JSONEncoder().encode(magnifierStyle) {
            defaults.set(data, forKey: PreferencesKeys.annotateMagnifierStyle)
          }
          primaryHud = primaryHud ?? AnnotateWheelHudState(
            label: L10n.AnnotateUI.wheelHudZoom,
            valueText: String(format: "%.1f×", geometry.style.zoom),
            dotPreviewDiameter: nil
          )
        }

      case .cornerRadius:
        if case .arrow(var geometry) = item.type {
          let next = min(max((geometry.cornerRadius + CGFloat(steps) * AnnotateWheelRouter.cornerRadiusStep).rounded(), 0), 40)
          geometry.cornerRadius = next
          updated.type = .arrow(geometry)
          updated.bounds = geometry.bounds()
          primaryHud = primaryHud ?? AnnotateWheelHudState(
            label: L10n.AnnotateUI.wheelHudCornerRadius,
            valueText: "\(Int(next.rounded())) px",
            dotPreviewDiameter: nil
          )
        } else {
          let maxR = max(0, min(item.bounds.width, item.bounds.height) / 2)
          let next = min(max((item.properties.cornerRadius + CGFloat(steps) * AnnotateWheelRouter.cornerRadiusStep).rounded(), 0), maxR)
          updated.properties.cornerRadius = next
          rememberAnnotationCornerRadius(next, for: item.type.toolType)
          primaryHud = primaryHud ?? AnnotateWheelHudState(
            label: L10n.AnnotateUI.wheelHudCornerRadius,
            valueText: "\(Int(next.rounded())) px",
            dotPreviewDiameter: nil
          )
        }

      case .uniformScale:
        let currentSize = item.bounds.standardized.size
        let scaledSize = AnnotateWheelRouter.steppedScaleSize(from: currentSize, steps: steps)
        let center = CGPoint(x: item.bounds.midX, y: item.bounds.midY)
        let newBounds = CGRect(
          x: center.x - scaledSize.width / 2,
          y: center.y - scaledSize.height / 2,
          width: scaledSize.width,
          height: scaledSize.height
        )
        updated = item.applyingResizeBounds(newBounds)
        if isCombineMode, combineMode == .freeCanvas, case .embeddedImage = updated.type {
          freeCombineBoundsByAnnotationID[updated.id] = updated.bounds
        }
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudScale,
          valueText: "\(Int(scaledSize.width.rounded()))×\(Int(scaledSize.height.rounded()))",
          dotPreviewDiameter: nil
        )

      case .opacity:
        let raw = item.properties.opacity + CGFloat(steps) * AnnotateWheelRouter.opacityStep
        let next = AnnotationProperties.clampedOpacity((raw * 20).rounded() / 20)
        updated.properties.opacity = next
        rememberWatermarkOpacity(next)
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudOpacity,
          valueText: "\(Int((next * 100).rounded()))%",
          dotPreviewDiameter: nil
        )

      case .rotation:
        let isWatermark: Bool = {
          if case .watermark = item.type { return true }
          return false
        }()
        let next = AnnotateWheelRouter.steppedRotation(
          from: item.properties.rotationDegrees,
          steps: steps,
          isWatermark: isWatermark
        )
        updated.properties.rotationDegrees = item.type.clampedRotationDegrees(next)
        if isWatermark {
          rememberWatermarkRotation(updated.properties.rotationDegrees)
        }
        primaryHud = primaryHud ?? AnnotateWheelHudState(
          label: L10n.AnnotateUI.wheelHudRotate,
          valueText: "\(Int(updated.properties.rotationDegrees.rounded()))°",
          dotPreviewDiameter: nil
        )
      }

      annotations[index] = updated
      if !pendingFullCanvasInvalidation {
        pendingPropertyEditRects.append(oldSelectionBounds.union(updated.selectionBounds))
      }
    }

    hasUnsavedChanges = true
    if let primaryHud {
      showWheelHud(primaryHud)
    }
  }
}
