//
//  VideoEditorCursorResolver.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics、Foundation，以及 RecordingCursorCapture、RecordedMouseSample 与 VideoEditorCursorSettings。
 * [OUTPUT]: 提供 VideoEditorCursorFrame 与 VideoEditorCursorResolver（速度自适应零相位高斯去抖、点击坐标零误差锚定与单调安全三次 Catmull-Rom/Hermite 轨迹插值）。
 * [POS]: VideoEditor/Services 的 Studio 光标纯函数求解器，由导出合成层 VideoEditorCursorLayer 与实时预览 VideoEditorCursorOverlayView 共用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

nonisolated struct VideoEditorCursorFrame: Equatable, Sendable {
  nonisolated enum PulseKind: Equatable, Sendable {
    case strokeRing
    case filledDisc
  }

  struct Pulse: Equatable, Sendable {
    /// Normalized, top-left.
    var point: CGPoint
    /// 0 at mouse-down → 1 when the effect ends.
    var progress: CGFloat
    var kind: PulseKind = .strokeRing
    var color: VideoEditorRGBAColor? = nil
    var radiusMultiplier: CGFloat = 1.0
  }

  /// Normalized cursor position, top-left origin.
  var position: CGPoint
  /// Captured image to draw; `nil` means the arrow fallback.
  var imageID: Int?
  var opacity: CGFloat
  var pulses: [Pulse]
  /// Points where a button is held down (ring effect).
  var held: [CGPoint]
  var heldColors: [VideoEditorRGBAColor] = []
  /// Press-bounce scale multiplier anchored at the cursor hotspot.
  var pressScale: CGFloat = 1.0
  /// Instantaneous cursor velocity in normalized top-left units per second.
  var velocity: CGVector = .zero
}

nonisolated struct VideoEditorCursorResolver: Sendable {
  static let pulseDuration: TimeInterval = 0.45
  /// Largest smoothing time constant (smoothing = 1).
  static let maxSmoothingTau: TimeInterval = 0.12
  private static let movementEpsilon: CGFloat = 0.0005

  let settings: VideoEditorCursorSettings
  let capture: RecordingCursorCapture
  let samples: [RecordedMouseSample]
  /// Precomputed Fritsch-Carlson monotone-clamped Catmull-Rom tangents per knot (active when smoothing > 0).
  private let tangents: [CGVector]
  /// Sorted times with movement or clicks (idle detection).
  private let activityTimes: [TimeInterval]

  /// Raw samples, kept so a smoothing change can re-smooth without the recording.
  private let rawSamples: [RecordedMouseSample]

  /// Shape changes shorter than this are treated as capture noise and skipped.
  static let minimumAppearanceDwell: TimeInterval = 0.1

  init(samples rawSamples: [RecordedMouseSample], capture: RecordingCursorCapture, settings: VideoEditorCursorSettings) {
    self.settings = settings
    var stabilized = capture
    stabilized.appearance = Self.stabilizedAppearance(capture.appearance)
    self.capture = stabilized
    self.rawSamples = rawSamples

    let prepared = Self.prepareTrajectory(
      rawSamples: rawSamples,
      clicks: stabilized.clicks,
      smoothing: settings.smoothing
    )
    samples = prepared.samples
    tangents = prepared.tangents

    var activity: [TimeInterval] = []
    for index in rawSamples.indices.dropFirst() {
      let a = rawSamples[index - 1], b = rawSamples[index]
      if abs(a.normalizedX - b.normalizedX) > Self.movementEpsilon || abs(a.normalizedY - b.normalizedY) > Self.movementEpsilon {
        activity.append(b.time)
      }
    }
    if let first = rawSamples.first { activity.append(first.time) }
    activity.append(contentsOf: capture.clicks.map(\.time))
    activityTimes = activity.sorted()
  }

  private init(
    settings: VideoEditorCursorSettings,
    capture: RecordingCursorCapture,
    rawSamples: [RecordedMouseSample],
    samples: [RecordedMouseSample],
    tangents: [CGVector],
    activityTimes: [TimeInterval]
  ) {
    self.settings = settings
    self.capture = capture
    self.rawSamples = rawSamples
    self.samples = samples
    self.tangents = tangents
    self.activityTimes = activityTimes
  }

  /// Drops visible cursor-shape changes that last under `minimumAppearanceDwell`, so the
  /// previous shape carries through. Recordings captured before the content-keyed cursor
  /// fix flip between a stale and the real shape every poll (~33 ms); real shape changes
  /// virtually never last that briefly. Hidden periods are always kept.
  static func stabilizedAppearance(_ appearance: [RecordedCursorChange]) -> [RecordedCursorChange] {
    guard appearance.count > 1 else { return appearance }
    var result: [RecordedCursorChange] = []
    result.reserveCapacity(appearance.count)
    for index in appearance.indices {
      let change = appearance[index]
      let isLast = index == appearance.count - 1
      let dwell = isLast ? .infinity : appearance[index + 1].time - change.time
      guard change.isHidden || dwell >= minimumAppearanceDwell || result.isEmpty else { continue }
      if let last = result.last, last.imageID == change.imageID, last.isHidden == change.isHidden {
        continue
      }
      result.append(change)
    }
    return result
  }

  /// The same recording with new settings. Activity times never depend on settings, and
  /// the smoothed path only on `smoothing`, so a slider tick on size, idle delay, click
  /// effect or volume reuses both instead of re-smoothing every mouse sample.
  func updating(settings newSettings: VideoEditorCursorSettings) -> VideoEditorCursorResolver {
    if newSettings.smoothing == settings.smoothing {
      return VideoEditorCursorResolver(
        settings: newSettings,
        capture: capture,
        rawSamples: rawSamples,
        samples: samples,
        tangents: tangents,
        activityTimes: activityTimes
      )
    }
    let prepared = Self.prepareTrajectory(
      rawSamples: rawSamples,
      clicks: capture.clicks,
      smoothing: newSettings.smoothing
    )
    return VideoEditorCursorResolver(
      settings: newSettings,
      capture: capture,
      rawSamples: rawSamples,
      samples: prepared.samples,
      tangents: prepared.tangents,
      activityTimes: activityTimes
    )
  }

  func resolve(sourceTime time: TimeInterval) -> VideoEditorCursorFrame? {
    guard settings.isVisible,
          let resolved = sampleAndVelocity(at: time)
    else { return nil }

    let sample = resolved.sample
    var pulses: [VideoEditorCursorFrame.Pulse] = []
    var held: [CGPoint] = []
    var heldColors: [VideoEditorRGBAColor] = []
    var pressScale: CGFloat = 1.0
    if settings.clickEffect != .none {
      var openDowns: [RecordedClickButton: RecordedClick] = [:]
      var lastDown: RecordedClick?
      var lastUp: RecordedClick?
      for click in capture.clicks {
        if click.time > time { break }
        let clickColor = clickColor(for: click.button)
        switch click.phase {
        case .down:
          openDowns[click.button] = click
          lastDown = click
          let age = time - click.time
          switch settings.clickEffect {
          case .none, .ring:
            break
          case .ripple:
            if age < Self.pulseDuration {
              pulses.append(.init(
                point: position(at: click.time),
                progress: CGFloat(age / Self.pulseDuration),
                kind: .strokeRing,
                color: clickColor,
                radiusMultiplier: settings.clickSizeScale
              ))
            }
          case .doubleRipple:
            let clickPoint = position(at: click.time)
            if age < Self.pulseDuration {
              pulses.append(.init(
                point: clickPoint,
                progress: CGFloat(age / Self.pulseDuration),
                kind: .strokeRing,
                color: clickColor,
                radiusMultiplier: settings.clickSizeScale
              ))
            }
            let secondaryDelay: TimeInterval = 0.13
            if age >= secondaryDelay, age - secondaryDelay < Self.pulseDuration {
              pulses.append(.init(
                point: clickPoint,
                progress: CGFloat((age - secondaryDelay) / Self.pulseDuration),
                kind: .strokeRing,
                color: clickColor,
                radiusMultiplier: 0.78 * settings.clickSizeScale
              ))
            }
          case .bounce:
            let bouncePulseDuration: TimeInterval = 0.30
            if age < bouncePulseDuration {
              pulses.append(.init(
                point: position(at: click.time),
                progress: CGFloat(age / bouncePulseDuration),
                kind: .strokeRing,
                color: clickColor,
                radiusMultiplier: 0.72 * settings.clickSizeScale
              ))
            }
          case .spotlight:
            let spotlightDuration: TimeInterval = 0.38
            if age < spotlightDuration {
              pulses.append(.init(
                point: position(at: click.time),
                progress: CGFloat(age / spotlightDuration),
                kind: .filledDisc,
                color: clickColor,
                radiusMultiplier: 1.05 * settings.clickSizeScale
              ))
            }
          }
        case .up:
          openDowns[click.button] = nil
          lastUp = click
        }
      }
      if settings.clickEffect == .ring {
        let sortedOpen = openDowns.values.sorted { $0.time < $1.time }
        held = sortedOpen.map { _ in sample.normalizedPoint }
        heldColors = sortedOpen.map { clickColor(for: $0.button) }
      }
      if settings.clickEffect == .bounce {
        pressScale = Self.resolveBounceScale(
          at: time,
          isPressed: !openDowns.isEmpty,
          lastDownTime: lastDown?.time,
          lastUpTime: lastUp?.time
        )
      }
    }

    let change = capture.appearance(at: time)
    let isHidden = change?.isHidden == true || !sample.isInsideCapture
    let opacity = isHidden ? 0 : idleOpacity(at: time)
    let imageID = settings.alwaysUseArrow ? nil : change?.imageID
    guard opacity > 0 || !pulses.isEmpty || !held.isEmpty else { return nil }
    let velocity = opacity > 0 ? resolved.velocity : .zero
    return VideoEditorCursorFrame(
      position: sample.normalizedPoint,
      imageID: imageID,
      opacity: opacity,
      pulses: pulses,
      held: held,
      heldColors: heldColors,
      pressScale: pressScale,
      velocity: velocity
    )
  }

  private func clickColor(for button: RecordedClickButton) -> VideoEditorRGBAColor {
    if settings.distinguishRightClick && button == .right {
      return settings.rightClickColor
    }
    return settings.clickColor
  }

  private static func resolveBounceScale(
    at time: TimeInterval,
    isPressed: Bool,
    lastDownTime: TimeInterval?,
    lastUpTime: TimeInterval?
  ) -> CGFloat {
    if isPressed, let downTime = lastDownTime {
      let age = max(0, time - downTime)
      let compressDuration: TimeInterval = 0.09
      if age < compressDuration {
        let t = CGFloat(age / compressDuration)
        return 1.0 - 0.24 * sin(t * .pi * 0.5)
      }
      return 0.78
    }
    if let upTime = lastUpTime {
      let releaseAge = max(0, time - upTime)
      let reboundDuration: TimeInterval = 0.18
      if releaseAge < reboundDuration {
        let t = CGFloat(releaseAge / reboundDuration)
        // Smooth overshoot back to 1.0
        return 0.78 + 0.22 * (1 - pow(1 - t, 2)) + 0.05 * sin(t * .pi)
      }
    }
    return 1.0
  }

  private func position(at time: TimeInterval) -> CGPoint {
    sampleAndVelocity(at: time)?.sample.normalizedPoint ?? .zero
  }

  /// Evaluates position + instantaneous velocity:
  /// - `smoothing == 0`: exact raw linear sample interpolation.
  /// - `smoothing > 0`: C¹ monotone-clamped Catmull-Rom / Cubic Hermite glide through click-anchored knots.
  private func sampleAndVelocity(at time: TimeInterval) -> (sample: RecordedMouseSample, velocity: CGVector)? {
    guard let first = samples.first, let last = samples.last else { return nil }

    // Raw mode (`smoothing == 0`): preserve exact recorded linear interpolation.
    if tangents.count != samples.count || settings.smoothing <= 0.0001 || samples.count < 2 {
      guard let raw = RecordedMouseSampleInterpolator.sample(at: time, in: samples) else { return nil }
      return (raw, finiteDifferenceVelocity(at: time))
    }

    if time <= first.time {
      return (first, .zero)
    }
    if time >= last.time {
      return (last, .zero)
    }

    var low = 0
    var high = samples.count - 1
    while high - low > 1 {
      let mid = (low + high) / 2
      if samples[mid].time <= time { low = mid } else { high = mid }
    }

    let a = samples[low]
    let b = samples[high]
    let dt = b.time - a.time
    guard dt > 1e-7 else {
      return (b, .zero)
    }

    // Exact knot hit (including injected click timestamps -> 0.0pt error!).
    if abs(time - a.time) <= 1e-7 {
      return (a, a.isInsideCapture ? tangents[low] : .zero)
    }
    if abs(time - b.time) <= 1e-7 {
      return (b, b.isInsideCapture ? tangents[high] : .zero)
    }

    let u = CGFloat((time - a.time) / dt)
    let isInside = u < 0.5 ? a.isInsideCapture : b.isInsideCapture

    // Do not curve across capture-boundary entry/exit discontinuities.
    guard a.isInsideCapture && b.isInsideCapture else {
      let lx = a.normalizedX + (b.normalizedX - a.normalizedX) * u
      let ly = a.normalizedY + (b.normalizedY - a.normalizedY) * u
      return (
        RecordedMouseSample(time: time, normalizedX: lx, normalizedY: ly, isInsideCapture: isInside),
        .zero
      )
    }

    let h = CGFloat(dt)
    let m0 = tangents[low]
    let m1 = tangents[high]

    let u2 = u * u
    let u3 = u2 * u
    let h00 = 2 * u3 - 3 * u2 + 1
    let h10 = u3 - 2 * u2 + u
    let h01 = -2 * u3 + 3 * u2
    let h11 = u3 - u2

    let px = (h00 * a.normalizedX + h10 * h * m0.dx + h01 * b.normalizedX + h11 * h * m1.dx).clampedUnit
    let py = (h00 * a.normalizedY + h10 * h * m0.dy + h01 * b.normalizedY + h11 * h * m1.dy).clampedUnit

    // Analytical derivative dH/dt = (1/h) * dH/du
    let dh00 = 6 * u2 - 6 * u
    let dh10 = 3 * u2 - 4 * u + 1
    let dh01 = -6 * u2 + 6 * u
    let dh11 = 3 * u2 - 2 * u

    let vx = (dh00 * a.normalizedX + dh10 * h * m0.dx + dh01 * b.normalizedX + dh11 * h * m1.dx) / h
    let vy = (dh00 * a.normalizedY + dh10 * h * m0.dy + dh01 * b.normalizedY + dh11 * h * m1.dy) / h

    return (
      RecordedMouseSample(time: time, normalizedX: px, normalizedY: py, isInsideCapture: isInside),
      CGVector(dx: vx, dy: vy)
    )
  }

  private func finiteDifferenceVelocity(at time: TimeInterval) -> CGVector {
    guard samples.count >= 2 else { return .zero }
    let halfWindow: TimeInterval = 0.008
    let t0 = max(samples[0].time, time - halfWindow)
    let t1 = min(samples[samples.count - 1].time, time + halfWindow)
    let dt = t1 - t0
    guard dt > 0.0005,
          let a = RecordedMouseSampleInterpolator.sample(at: t0, in: samples),
          let b = RecordedMouseSampleInterpolator.sample(at: t1, in: samples),
          a.isInsideCapture, b.isInsideCapture
    else { return .zero }
    return CGVector(
      dx: (b.normalizedX - a.normalizedX) / CGFloat(dt),
      dy: (b.normalizedY - a.normalizedY) / CGFloat(dt)
    )
  }

  /// 1 while active, fading to 0 over `idleFadeDuration` once idle for `idleDelay`.
  func idleOpacity(at time: TimeInterval) -> CGFloat {
    guard settings.hideWhenIdle, !activityTimes.isEmpty else { return 1 }
    var low = 0, high = activityTimes.count - 1
    guard activityTimes[0] <= time else { return 1 }
    while low < high {
      let mid = (low + high + 1) / 2
      if activityTimes[mid] <= time { low = mid } else { high = mid - 1 }
    }
    let idleFor = time - activityTimes[low] - settings.idleDelay
    guard idleFor > 0 else { return 1 }
    return CGFloat(max(0, 1 - idleFor / VideoEditorCursorSettings.idleFadeDuration))
  }

  // ============================================================
  // MARK: - 速度自适应零相位高斯平滑 + 点击零误差锚定 + Catmull-Rom 切线
  // ============================================================

  /// Backwards-compatible pure smoothing entry point without click anchors.
  static func smooth(_ samples: [RecordedMouseSample], tau: TimeInterval) -> [RecordedMouseSample] {
    guard tau > 0.0001, samples.count > 2 else { return samples }
    let normalizedSmoothing = min(max(tau / maxSmoothingTau, 0), 1.5)
    return prepareTrajectory(rawSamples: samples, clicks: [], smoothing: normalizedSmoothing).samples
  }

  /// Full Screen Studio-grade cursor glide builder:
  /// 1. Injects exact click timestamps & coordinates as hard-pinned knots (`error == 0pt` on clicks).
  /// 2. Applies velocity-adaptive zero-phase symmetric Gaussian filtering (crushes hand micro-tremor
  ///    and poll spikes while keeping purposeful movement arcs responsive with zero lag).
  /// 3. Smoothly bridges smoothing residuals into exact click coordinates via Gaussian Kriging weights.
  /// 4. Precomputes Fritsch-Carlson monotone-safe Catmull-Rom tangents for C¹ sub-frame glide.
  static func prepareTrajectory(
    rawSamples: [RecordedMouseSample],
    clicks: [RecordedClick],
    smoothing: Double
  ) -> (samples: [RecordedMouseSample], tangents: [CGVector]) {
    guard smoothing > 0.0001, !rawSamples.isEmpty else {
      return (rawSamples, [])
    }

    let sortedRaw = rawSamples.sorted { $0.time < $1.time }
    guard let firstTime = sortedRaw.first?.time, let lastTime = sortedRaw.last?.time else {
      return (rawSamples, [])
    }

    // 1. Merge raw samples with exact click coordinate anchors inside [firstTime, lastTime].
    struct WorkingKnot {
      var time: TimeInterval
      var x: CGFloat
      var y: CGFloat
      var isInside: Bool
      var anchorPoint: CGPoint?
    }

    var knots: [WorkingKnot] = []
    knots.reserveCapacity(sortedRaw.count + clicks.count)
    for s in sortedRaw {
      let k = WorkingKnot(
        time: s.time,
        x: s.normalizedX.clampedUnit,
        y: s.normalizedY.clampedUnit,
        isInside: s.isInsideCapture,
        anchorPoint: nil
      )
      if let last = knots.last, abs(last.time - k.time) < 0.0002 {
        knots[knots.count - 1] = k
      } else {
        knots.append(k)
      }
    }

    let validClicks = clicks
      .filter { $0.time >= firstTime - 0.001 && $0.time <= lastTime + 0.001 }
      .sorted { $0.time < $1.time }

    for click in validClicks {
      let clampedTime = min(max(click.time, firstTime), lastTime)
      let target = CGPoint(x: click.normalizedX.clampedUnit, y: click.normalizedY.clampedUnit)

      // Binary search nearest knot
      var low = 0
      var high = knots.count - 1
      while low < high {
        let mid = (low + high) / 2
        if knots[mid].time < clampedTime { low = mid + 1 } else { high = mid }
      }
      var nearestIdx = low
      if low > 0, abs(knots[low - 1].time - clampedTime) <= abs(knots[low].time - clampedTime) {
        nearestIdx = low - 1
      }

      if abs(knots[nearestIdx].time - clampedTime) <= 0.0015 {
        knots[nearestIdx].time = clampedTime
        knots[nearestIdx].x = target.x
        knots[nearestIdx].y = target.y
        knots[nearestIdx].isInside = true
        knots[nearestIdx].anchorPoint = target
      } else {
        let insertIdx = knots[nearestIdx].time < clampedTime ? nearestIdx + 1 : nearestIdx
        knots.insert(
          WorkingKnot(
            time: clampedTime,
            x: target.x,
            y: target.y,
            isInside: true,
            anchorPoint: target
          ),
          at: insertIdx
        )
      }
    }

    guard knots.count >= 2 else {
      let out = knots.map {
        RecordedMouseSample(time: $0.time, normalizedX: $0.x, normalizedY: $0.y, isInsideCapture: $0.isInside)
      }
      return (out, Array(repeating: .zero, count: out.count))
    }

    // 2. Velocity-adaptive zero-phase symmetric Gaussian smoothing.
    let baseSigma = max(0.006, min(smoothing, 1.5) * maxSmoothingTau)
    let macroHalfWindow: TimeInterval = 0.045
    var smoothedX = [CGFloat](repeating: 0, count: knots.count)
    var smoothedY = [CGFloat](repeating: 0, count: knots.count)

    var winLeft = 0
    var winRight = 0
    for i in knots.indices {
      let ti = knots[i].time
      guard knots[i].isInside else {
        smoothedX[i] = knots[i].x
        smoothedY[i] = knots[i].y
        continue
      }

      while winLeft < i && ti - knots[winLeft].time > macroHalfWindow { winLeft += 1 }
      while winRight + 1 < knots.count && knots[winRight + 1].time - ti <= macroHalfWindow { winRight += 1 }

      let netDx = knots[winRight].x - knots[winLeft].x
      let netDy = knots[winRight].y - knots[winLeft].y
      let netDisp = hypot(netDx, netDy)
      var pathLen: CGFloat = 0
      if winRight > winLeft {
        for k in winLeft ..< winRight {
          pathLen += hypot(knots[k + 1].x - knots[k].x, knots[k + 1].y - knots[k].y)
        }
      }
      let winDt = max(knots[winRight].time - knots[winLeft].time, 0.015)
      let netSpeed = netDisp / CGFloat(winDt)
      // High tremorRatio = erratic hand micro-tremor or poll spike -> stronger Gaussian suppression;
      // High netSpeed with straight path -> responsive glide that preserves intentional arc geometry.
      let tremorRatio = pathLen > 0.0005 ? max(0, 1.0 - (netDisp / pathLen)) : 1.0
      let speedAgility = min(1.0, Double(netSpeed) / 1.8)
      let adaptiveScale = (1.0 - 0.35 * speedAgility) + 0.45 * Double(tremorRatio)
      let sigma = max(0.004, baseSigma * adaptiveScale)
      let radius = 3.0 * sigma
      let invTwoSigmaSq = 1.0 / (2.0 * sigma * sigma)

      var sumW: Double = 1.0
      var sumX = Double(knots[i].x)
      var sumY = Double(knots[i].y)

      var j = i - 1
      while j >= 0 {
        let dt = ti - knots[j].time
        if dt > radius || !knots[j].isInside { break }
        let w = exp(-(dt * dt) * invTwoSigmaSq)
        sumW += w
        sumX += Double(knots[j].x) * w
        sumY += Double(knots[j].y) * w
        j -= 1
      }

      j = i + 1
      while j < knots.count {
        let dt = knots[j].time - ti
        if dt > radius || !knots[j].isInside { break }
        let w = exp(-(dt * dt) * invTwoSigmaSq)
        sumW += w
        sumX += Double(knots[j].x) * w
        sumY += Double(knots[j].y) * w
        j += 1
      }

      smoothedX[i] = CGFloat(sumX / sumW).clampedUnit
      smoothedY[i] = CGFloat(sumY / sumW).clampedUnit
    }

    // 3. Smooth residual pinning onto exact click coordinates (`error == 0.0pt` at click timestamps!).
    let anchorIndices = knots.indices.filter { knots[$0].anchorPoint != nil }
    if !anchorIndices.isEmpty {
      let pinSigma = max(0.032, baseSigma * 0.72)
      let pinRadius = 3.2 * pinSigma
      let invTwoPinSq = 1.0 / (2.0 * pinSigma * pinSigma)

      let residuals: [(time: TimeInterval, target: CGPoint, rx: Double, ry: Double)] = anchorIndices.map { idx in
        let target = knots[idx].anchorPoint!
        return (
          time: knots[idx].time,
          target: target,
          rx: Double(target.x - smoothedX[idx]),
          ry: Double(target.y - smoothedY[idx])
        )
      }

      for i in knots.indices {
        if let exactTarget = knots[i].anchorPoint {
          smoothedX[i] = exactTarget.x
          smoothedY[i] = exactTarget.y
          continue
        }
        guard knots[i].isInside else { continue }

        let ti = knots[i].time
        var wMax: Double = 0
        var weightedRx: Double = 0
        var weightedRy: Double = 0
        var wSum: Double = 0

        for anchor in residuals {
          let dt = abs(ti - anchor.time)
          guard dt <= pinRadius else { continue }
          let g = exp(-(dt * dt) * invTwoPinSq)
          // Inverse-distance Shepard-Gaussian weight guarantees C¹ approach when two clicks sit close together.
          let shepard = g / max(dt * dt, 1e-8)
          wMax = max(wMax, g)
          weightedRx += shepard * anchor.rx
          weightedRy += shepard * anchor.ry
          wSum += shepard
        }

        if wSum > 0, wMax > 1e-5 {
          let corrX = wMax * (weightedRx / wSum)
          let corrY = wMax * (weightedRy / wSum)
          smoothedX[i] = (smoothedX[i] + CGFloat(corrX)).clampedUnit
          smoothedY[i] = (smoothedY[i] + CGFloat(corrY)).clampedUnit
        }
      }
    }

    let finalSamples: [RecordedMouseSample] = knots.indices.map { i in
      RecordedMouseSample(
        time: knots[i].time,
        normalizedX: smoothedX[i],
        normalizedY: smoothedY[i],
        isInsideCapture: knots[i].isInside
      )
    }

    let tangents = computeMonotoneCatmullRomTangents(samples: finalSamples)
    return (finalSamples, tangents)
  }

  /// Non-uniform Bessel / Catmull-Rom tangents clamped with Fritsch-Carlson monotonicity
  /// so sub-sample cubic Hermite glide is C¹-smooth without ever overshooting UI targets.
  private static func computeMonotoneCatmullRomTangents(samples: [RecordedMouseSample]) -> [CGVector] {
    let n = samples.count
    guard n >= 2 else { return Array(repeating: .zero, count: n) }

    var secantX = [CGFloat](repeating: 0, count: n - 1)
    var secantY = [CGFloat](repeating: 0, count: n - 1)
    var stepDt = [CGFloat](repeating: 0, count: n - 1)

    for i in 0 ..< (n - 1) {
      let dt = CGFloat(max(samples[i + 1].time - samples[i].time, 1e-5))
      stepDt[i] = dt
      if samples[i].isInsideCapture && samples[i + 1].isInsideCapture {
        secantX[i] = (samples[i + 1].normalizedX - samples[i].normalizedX) / dt
        secantY[i] = (samples[i + 1].normalizedY - samples[i].normalizedY) / dt
      }
    }

    func monotoneTangent(prevSecant: CGFloat, nextSecant: CGFloat, prevDt: CGFloat, nextDt: CGFloat) -> CGFloat {
      guard prevSecant * nextSecant > 0 else { return 0 }
      let weighted = (prevDt * nextSecant + nextDt * prevSecant) / max(prevDt + nextDt, 1e-5)
      let maxMag = 3.0 * min(abs(prevSecant), abs(nextSecant))
      if abs(weighted) > maxMag {
        return weighted >= 0 ? maxMag : -maxMag
      }
      return weighted
    }

    var tangents = [CGVector](repeating: .zero, count: n)
    tangents[0] = CGVector(dx: secantX[0], dy: secantY[0])
    tangents[n - 1] = CGVector(dx: secantX[n - 2], dy: secantY[n - 2])

    if n >= 3 {
      for i in 1 ..< (n - 1) {
        guard samples[i].isInsideCapture else { continue }
        let tx = monotoneTangent(
          prevSecant: secantX[i - 1],
          nextSecant: secantX[i],
          prevDt: stepDt[i - 1],
          nextDt: stepDt[i]
        )
        let ty = monotoneTangent(
          prevSecant: secantY[i - 1],
          nextSecant: secantY[i],
          prevDt: stepDt[i - 1],
          nextDt: stepDt[i]
        )
        tangents[i] = CGVector(dx: tx, dy: ty)
      }
    }

    return tangents
  }
}

private nonisolated extension CGFloat {
  var clampedUnit: CGFloat {
    Swift.min(Swift.max(self, 0), 1)
  }
}
