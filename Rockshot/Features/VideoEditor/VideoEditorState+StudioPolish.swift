//
//  VideoEditorState+StudioPolish.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AVFoundation、AppKit、CoreGraphics，以及 VideoEditorState、VideoEditorSmartAutoZoomEngine、VideoEditorAgentAnalyzer、AnnotateBackdropPalette 与 AnnotateBeautifyStyle。
 * [OUTPUT]: 提供 StudioPolishResult 与 VideoEditorState 的一键大片精修单事务编排（applyStudioPolish / performStudioPolish）。
 * [POS]: VideoEditor 状态层的旗舰一键精修扩展，将智能缩放、丝滑光标与闲置隐藏、长静止 3× 加速与同心圆角丝绸背景封装为单步可撤销事务。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import AVFoundation
import CoreGraphics
import Foundation

nonisolated struct StudioPolishResult: Equatable, Sendable {
  static let empty = StudioPolishResult(
    addedZoomCount: 0,
    didConfigureCursorGlide: false,
    didEnableMotionBlur: false,
    addedIdleSpeedCount: 0,
    didApplySilkBackdrop: false
  )

  var addedZoomCount: Int
  var didConfigureCursorGlide: Bool
  var didEnableMotionBlur: Bool
  var addedIdleSpeedCount: Int
  var didApplySilkBackdrop: Bool

  var didApplyAnyChange: Bool {
    addedZoomCount > 0
      || didConfigureCursorGlide
      || didEnableMotionBlur
      || addedIdleSpeedCount > 0
      || didApplySilkBackdrop
  }
}

extension VideoEditorState {
  nonisolated static let studioPolishCursorSmoothing: Double = 0.68
  nonisolated static let studioPolishIdleMinDuration: TimeInterval = 3.0
  nonisolated static let studioPolishIdleSpeedRate: Double = 3.0
  nonisolated static let studioPolishIdleBreathingMargin: TimeInterval = 0.25
  nonisolated static let studioPolishClickIdleMargin: TimeInterval = 0.45
  nonisolated static let studioPolishDefaultShadow: CGFloat = 0.36

  /// True when Studio Polish effects are meaningfully active on the current timeline.
  var isStudioPolishApplied: Bool {
    !isGIF
      && (!zoomSegments.isEmpty || hasSpeedSegments)
      && cursorSettings.hideWhenIdle
      && cursorSettings.smoothing >= Self.studioPolishCursorSmoothing - 0.01
      && backgroundStyle != .none
  }

  /// Asynchronous Studio Polish entry point for UI: analyzes visual UI outcomes and microphone
  /// silences off the main actor first, then commits all 4 enhancements inside ONE undoable transaction.
  @discardableResult
  func performStudioPolish(style: SmartAutoZoomStyle = .balanced) async -> StudioPolishResult {
    guard !isGIF, !isExporting, !clips.isEmpty else { return .empty }

    let capturedAsset = asset
    let capturedMetadata = recordingMetadata
    let capturedPlacements = placements
    let capturedRoles = audioTrackRoles
    let capturedDuration = CMTimeGetSeconds(duration)
    let capturedTransition = zoomTransitionDuration
    let preferredZoom = VideoEditorAutoPreparationPreferences.defaultZoomLevel(for: style)
    let preferredFollow = VideoEditorAutoPreparationPreferences.defaultFollowSpeed()
    let preferredMargin = VideoEditorAutoPreparationPreferences.defaultFocusMargin()
    let activeMetadataSnapshot = capturedMetadata.map {
      Self.activeTimelineMetadata(from: $0, placements: capturedPlacements)
    }

    // Precompute visual outcomes + microphone silences off-main-actor before opening the synchronous undo group.
    let enriched: (plan: VideoEditorSmartAutoZoomEngine.Plan?, micSilences: [ClosedRange<TimeInterval>]?) =
      await Task.detached(priority: .userInitiated) {
        var smartPlan: VideoEditorSmartAutoZoomEngine.Plan?
        if let activeMeta = activeMetadataSnapshot {
          smartPlan = await VideoEditorSmartAutoZoomEngine.generatePlan(
            from: activeMeta,
            asset: capturedAsset,
            duration: capturedDuration > 0 ? capturedDuration : nil,
            style: style,
            transitionDuration: capturedTransition,
            customBaseZoom: preferredZoom,
            followSpeed: preferredFollow,
            focusMargin: preferredMargin
          )
        }

        var silences: [ClosedRange<TimeInterval>]?
        if let activity = try? await VideoEditorAgentAnalyzer.analyze(
          asset: capturedAsset,
          roles: capturedRoles,
          samples: capturedMetadata?.mouseSamples ?? [],
          coordinateSpace: capturedMetadata?.coordinateSpace ?? .topLeftNormalized,
          duration: max(capturedDuration, 0)
        ), activity.audio == .microphone {
          silences = activity.silences
        }

        return (smartPlan, silences)
      }.value

    guard !Task.isCancelled, !isGIF, !isExporting, !clips.isEmpty else { return .empty }
    return applyStudioPolish(
      style: style,
      precomputedSmartPlan: enriched.plan,
      microphoneSilences: enriched.micSilences
    )
  }

  /// Synchronous deterministic 1-click Studio Polish transaction:
  /// ① Smart Auto-Zoom on clicks/activity (+ cinema shutter motion blur)
  /// ② Smooth cursor glide & idle cursor auto-hide
  /// ③ Speed up long idle stretches (≥ 3s → 3x)
  /// ④ Silk Auto Backdrop with concentric corner radius & soft shadow when bare
  /// All mutations execute inside ONE single `EditorAction` undo group (1-step ⌘Z undo / ⇧⌘Z redo).
  @discardableResult
  func applyStudioPolish(
    style: SmartAutoZoomStyle = .balanced,
    precomputedSmartPlan: VideoEditorSmartAutoZoomEngine.Plan? = nil,
    microphoneSilences: [ClosedRange<TimeInterval>]? = nil
  ) -> StudioPolishResult {
    guard !isGIF, !isExporting, !clips.isEmpty else { return .empty }

    var summary = StudioPolishResult.empty
    let totalTimelineSeconds = CMTimeGetSeconds(timelineDuration)
    guard totalTimelineSeconds > 0 else { return .empty }

    beginUndoGroup()
    defer {
      _ = endUndoGroup()
      updateHasUnsavedChanges()
    }

    // ① Smart Auto-Zoom on clicks / localized activity + Shutter Motion Blur
    if let metadata = recordingMetadata, totalTimelineSeconds >= ZoomSegment.minDuration {
      let activeMeta = Self.activeTimelineMetadata(from: metadata, placements: placements)
      let sourceSeconds = max(
        CMTimeGetSeconds(duration),
        metadata.mouseSamples.last?.time ?? totalTimelineSeconds
      )
      let preferredZoom = VideoEditorAutoPreparationPreferences.defaultZoomLevel(for: style)
      let preferredFollow = VideoEditorAutoPreparationPreferences.defaultFollowSpeed()
      let preferredMargin = VideoEditorAutoPreparationPreferences.defaultFocusMargin()
      let plan = precomputedSmartPlan ?? VideoEditorSmartAutoZoomEngine.generatePlan(
        from: activeMeta,
        duration: sourceSeconds,
        style: style,
        transitionDuration: zoomTransitionDuration,
        customBaseZoom: preferredZoom,
        followSpeed: preferredFollow,
        focusMargin: preferredMargin
      )

      var generatedZooms = Self.mapSmartSegments(
        plan.segments,
        onto: placements,
        timelineDuration: totalTimelineSeconds
      )
      if generatedZooms.isEmpty {
        generatedZooms = Self.fallbackActivityZooms(
          from: metadata,
          placements: placements,
          timelineDuration: totalTimelineSeconds,
          zoomLevel: preferredZoom
        )
      }

      if !generatedZooms.isEmpty {
        let oldZooms = zoomSegments
        let merged = Self.mergeSmartAutoZoomSegments(
          existing: oldZooms,
          generated: generatedZooms,
          policy: .fillGaps
        )
        if merged != oldZooms {
          zoomSegments = merged
          selectedZoomId = merged.first(where: \.isSmartAutoZoom)?.id ?? merged.first?.id
          recordAction(.replaceZooms(old: oldZooms, new: merged))
          summary.addedZoomCount = max(0, merged.count - oldZooms.filter { !$0.isSmartAutoZoom }.count)
        }
      }
    }

    if !zoomSegments.isEmpty && !motionBlurSettings.isEnabled {
      setMotionBlurSettings(.default, recordUndo: true)
      summary.didEnableMotionBlur = motionBlurSettings.isEnabled
    }

    // ② Smooth Cursor Glide + Idle Cursor Auto-Hide
    var polishedCursor = cursorSettings
    polishedCursor.isVisible = true
    polishedCursor.smoothing = max(polishedCursor.smoothing, Self.studioPolishCursorSmoothing)
    polishedCursor.hideWhenIdle = true
    polishedCursor.idleDelay = min(
      max(polishedCursor.idleDelay, VideoEditorCursorSettings.idleDelayRange.lowerBound),
      1.5
    )
    if polishedCursor != cursorSettings {
      setCursorSettings(polishedCursor, recordUndo: true)
      summary.didConfigureCursorGlide = true
    }

    // ③ Speed up long idle stretches (≥ 3.0s → 3.0x)
    let idleSpans = Self.detectPolishIdleTimelineSpans(
      metadata: recordingMetadata,
      sourceDuration: max(CMTimeGetSeconds(duration), totalTimelineSeconds),
      placements: placements,
      timelineDuration: totalTimelineSeconds,
      existingSpeeds: speedSegments,
      microphoneSilences: microphoneSilences
    )
    for span in idleSpans {
      if addSpeed(range: span, rate: Self.studioPolishIdleSpeedRate) != nil {
        summary.addedIdleSpeedCount += 1
      }
    }

    // ④ Apply Silk Auto Backdrop with concentric corner radius & soft shadow if currently bare
    if backgroundStyle == .none && backgroundPadding <= 0 {
      let refSize = resolvedPolishReferenceSize()
      let padding = Self.suggestedStudioPadding(for: refSize)
      let cornerRadius = Self.suggestedConcentricCornerRadius(for: refSize, padding: padding)
      let preset = Self.selectSilkBackdropPreset(for: frameThumbnails.first)

      var updatedFrame = frameSettings
      updatedFrame.style = .gradient(preset)
      updatedFrame.padding = padding
      updatedFrame.cornerRadius = cornerRadius
      updatedFrame.shadowIntensity = max(updatedFrame.shadowIntensity, Self.studioPolishDefaultShadow)
      setFrameSettings(updatedFrame)
      summary.didApplySilkBackdrop = true
    }

    return summary
  }

  // MARK: - Studio Polish Pure Helpers

  private func resolvedPolishReferenceSize() -> CGSize {
    if naturalSize.width > 0, naturalSize.height > 0 {
      let exported = exportSettings.exportSize(from: naturalSize)
      if exported.width > 0, exported.height > 0 { return exported }
      return naturalSize
    }
    if let cap = recordingMetadata?.captureSize, cap.width > 0, cap.height > 0 {
      return cap
    }
    return CGSize(width: 1920, height: 1080)
  }

  /// Cinema studio padding proportional to capture dimensions (32...96pt).
  nonisolated static func suggestedStudioPadding(for size: CGSize) -> CGFloat {
    let longEdge = max(size.width, size.height)
    guard longEdge > 0 else { return 56 }
    return min(max((longEdge * 0.05).rounded(), 32), 96)
  }

  /// Concentric inner corner radius harmonized with outer canvas bezel & padding (clamped to 12...28pt).
  nonisolated static func suggestedConcentricCornerRadius(for size: CGSize, padding: CGFloat) -> CGFloat {
    let shortEdge = min(size.width, size.height)
    guard shortEdge > 0 else { return 18 }
    let baseRadius = shortEdge * 0.014 + padding * 0.10
    return min(max(baseRadius.rounded(), 12), 28)
  }

  /// Picks an adaptive Silk fluid backdrop preset (`spec.flow != nil`) matching the video's dominant
  /// palette and light/dark contrast when a thumbnail is available, defaulting to `.auto` Silk.
  nonisolated static func selectSilkBackdropPreset(for thumbnail: NSImage?) -> GradientPreset {
    guard let thumbnail,
          let cgImage = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
    else {
      return .auto
    }

    let adaptive = AnnotateBackdropPalette.adaptiveSpec(for: cgImage)
    let silkCandidates: [GradientPreset] = [
      .aurora, .ocean, .dusk, .nebula, .ember,
      .glacier, .lagoon, .bloom, .meadow, .citrus, .rosewater,
    ]
    let adaptiveColors = adaptive.representativeColors
    guard let targetLead = adaptiveColors.first else { return .auto }

    var bestPreset: GradientPreset = .auto
    var bestScore = Double.greatestFiniteMagnitude

    for preset in silkCandidates {
      let spec = preset.spec
      guard spec.flow != nil, let candLead = spec.representativeColors.first else { continue }
      let contrastPenalty = (spec.isDark == adaptive.isDark) ? 0.0 : 0.65
      let dr = candLead.red - targetLead.red
      let dg = candLead.green - targetLead.green
      let db = candLead.blue - targetLead.blue
      let dist = sqrt(dr * dr + dg * dg + db * db) + contrastPenalty
      if dist < bestScore {
        bestScore = dist
        bestPreset = preset
      }
    }
    return bestPreset
  }

  /// Detects timeline stretches ≥ 3.0s where the cursor stays put (and nobody speaks on mic),
  /// excluding click neighborhoods and already-authored speed segments.
  nonisolated static func detectPolishIdleTimelineSpans(
    metadata: RecordingMetadata?,
    sourceDuration: TimeInterval,
    placements: [TimelineSequence.Placement],
    timelineDuration: TimeInterval,
    existingSpeeds: [SpeedSegment],
    microphoneSilences: [ClosedRange<TimeInterval>]? = nil
  ) -> [ClosedRange<TimeInterval>] {
    var rawTimelineIdle: [ClosedRange<TimeInterval>] = []

    if let metadata, !metadata.mouseSamples.isEmpty {
      let points = VideoEditorAgentAnalyzer.canonical(metadata.mouseSamples, metadata.coordinateSpace)
      if points.count >= 2 {
        let end = max(sourceDuration, points.last?.time ?? 0)
        var sourceStill = VideoEditorAgentAnalyzer.stillSpans(
          points,
          end: end,
          minDuration: studioPolishIdleMinDuration
        )
        if let microphoneSilences {
          sourceStill = VideoEditorAgentAnalyzer.intersect(
            sourceStill,
            microphoneSilences,
            minDuration: studioPolishIdleMinDuration
          )
        }
        rawTimelineIdle = VideoEditorAgentAnalyzer.timelineSpans(sourceStill, placements: placements)

        let downClicks = (metadata.cursorCapture?.clicks ?? []).filter { $0.phase == .down }
        let mappedClicks = VideoEditorAgentToolbox.timelineClicks(downClicks, placements: placements)
        if !mappedClicks.isEmpty {
          let clickHoles = mappedClicks.map {
            max(0, $0.time - studioPolishClickIdleMargin) ... ($0.time + studioPolishClickIdleMargin)
          }
          rawTimelineIdle = VideoEditorAgentAnalyzer.subtract(rawTimelineIdle, clickHoles)
        }
      }
    } else if let microphoneSilences, !microphoneSilences.isEmpty {
      rawTimelineIdle = VideoEditorAgentAnalyzer.timelineSpans(microphoneSilences, placements: placements)
    }

    let qualifying = rawTimelineIdle
      .filter { $0.upperBound - $0.lowerBound >= studioPolishIdleMinDuration - 1e-6 }
      .compactMap { span -> ClosedRange<TimeInterval>? in
        let insetStart = span.lowerBound <= 0.05 ? 0 : span.lowerBound + studioPolishIdleBreathingMargin
        let insetEnd = span.upperBound >= timelineDuration - 0.05
          ? timelineDuration
          : span.upperBound - studioPolishIdleBreathingMargin
        guard insetEnd - insetStart >= SpeedSegment.minDuration else { return nil }
        return insetStart ... insetEnd
      }

    let occupied = existingSpeeds.filter(\.isEnabled).map { $0.startTime ... $0.endTime }
    return VideoEditorAgentAnalyzer.subtract(qualifying, occupied)
      .filter { $0.upperBound - $0.lowerBound >= SpeedSegment.minDuration }
  }

  /// Fallback auto-zoom generator when a recording has localized cursor motion but no clicks or long dwells.
  nonisolated static func fallbackActivityZooms(
    from metadata: RecordingMetadata,
    placements: [TimelineSequence.Placement],
    timelineDuration: TimeInterval,
    zoomLevel: CGFloat
  ) -> [ZoomSegment] {
    let points = VideoEditorAgentAnalyzer.canonical(metadata.mouseSamples, metadata.coordinateSpace)
    guard points.count >= 2 else { return [] }

    let motions = VideoEditorAgentAnalyzer.motionSpans(points)
    var candidates: [ClosedRange<TimeInterval>] = []
    for motion in motions where motion.bounds.width <= 0.35 && motion.bounds.height <= 0.35 {
      for mapped in VideoEditorAgentAnalyzer.timelineSpans([motion.range], placements: placements)
      where mapped.upperBound - mapped.lowerBound >= 0.8 {
        let start = max(0, mapped.lowerBound - 0.3)
        let end = min(timelineDuration, mapped.upperBound + 0.5)
        if end - start >= ZoomSegment.minDuration {
          candidates.append(start ... end)
        }
      }
    }

    candidates.sort { $0.lowerBound < $1.lowerBound }
    var merged: [ClosedRange<TimeInterval>] = []
    for cand in candidates {
      if let last = merged.last,
         cand.lowerBound - last.upperBound < 1.0,
         cand.upperBound - last.lowerBound <= ZoomSegment.maxDuration {
        merged[merged.count - 1] = last.lowerBound ... max(last.upperBound, cand.upperBound)
      } else {
        merged.append(cand)
      }
    }

    return merged.prefix(8).map { span in
      ZoomSegment(
        startTime: span.lowerBound,
        duration: min(max(span.upperBound - span.lowerBound, ZoomSegment.minDuration), ZoomSegment.maxDuration),
        zoomLevel: zoomLevel,
        zoomCenter: ZoomCalculator.neutralCenter,
        zoomType: .auto
      ).clamped(to: timelineDuration)
    }
  }
}
