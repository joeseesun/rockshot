//
//  ScrollingCaptureSpeedGuard.swift
//  Rockshot
//
//  Limit only very large manual wheel bursts within the active selection.
//

import AppKit
import ApplicationServices

/// One frame in flight plus a bounded burst. Never queue a wheel event to
/// replay into another window or to keep scrolling after the user stops.
nonisolated struct ScrollingCaptureTravelBudget {
  private var remaining: Double = 1
  private var lastInput: TimeInterval?
  private var lastFrame: TimeInterval?

  mutating func observedFrame(at time: TimeInterval) {
    guard time > (lastFrame ?? 0) else { return }
    lastFrame = time
    if time >= (lastInput ?? 0) { remaining = 1 }
  }

  mutating func allowed(_ distance: Double, viewport: Double, now: TimeInterval) -> Double {
    guard viewport >= 48, distance.isFinite, distance != 0 else { return distance }
    let capacity = viewport * 0.30
    let elapsed = max(0, now - (lastInput ?? now))
    // If the display stops delivering frames (e.g., page boundary), still
    // allow continuous scrolling, at a pace the still fallback can follow.
    let fresh = now - (lastFrame ?? 0) < 0.055
    remaining = min(1, remaining + elapsed * (fresh ? 32 : 7))
    lastInput = now
    let allowed = min(abs(distance), floor(remaining * capacity))
    remaining = max(0, remaining - allowed / capacity)
    return distance < 0 ? -allowed : allowed
  }
}

@MainActor
final class ScrollingCaptureSpeedGuard {
  private var port: CFMachPort?
  private var source: CFRunLoopSource?
  private var region = CGRect.zero
  private var budget = ScrollingCaptureTravelBudget()
  var isAutomatic = false

  func start(region: CGRect) {
    stop()
    // This enhancement never prompts for access. Without it the frame
    // history and overlap recovery still operate normally.
    guard AXIsProcessTrusted(), region.height >= 48 else { return }
    self.region = region
    guard let tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
      eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue,
      callback: Self.callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
    ) else { return }
    guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
      CFMachPortInvalidate(tap)
      return
    }
    port = tap
    self.source = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
  }

  func stop() {
    if let port { CGEvent.tapEnable(tap: port, enable: false) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    if let port { CFMachPortInvalidate(port) }
    port = nil
    source = nil
    budget = ScrollingCaptureTravelBudget()
    isAutomatic = false
  }

  func observedFrame(at time: TimeInterval) {
    budget.observedFrame(at: time)
  }

  // Installed on the main run loop. The coordinator owns this object for the
  // whole session and invalidates its port on Done, Cancel and replacement.
  private static let callback: CGEventTapCallBack = { _, type, event, context in
    guard type == .scrollWheel, let context else { return Unmanaged.passUnretained(event) }
    let owner = Unmanaged<ScrollingCaptureSpeedGuard>.fromOpaque(context).takeUnretainedValue()
    return owner.limit(event)
  }

  private func limit(_ event: CGEvent) -> Unmanaged<CGEvent>? {
    let pass = Unmanaged.passUnretained(event)
    guard !isAutomatic, region.contains(event.location),
          event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]).isEmpty
    else { return pass }
    let precise = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
    let points = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
    let lines = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
    let y = precise ? Double(points) : Double(lines) * 18
    let x = precise ? Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
      : Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * 18
    guard y != 0, abs(y) > abs(x) else { return pass }
    let allowed = budget.allowed(y, viewport: region.height, now: ProcessInfo.processInfo.systemUptime)
    guard abs(allowed) < abs(y) else { return pass }
    // Preserve gesture phase, device identity, natural direction and momentum
    // metadata. Zero-distance phase transitions must still reach the client.
    let ratio = allowed / y
    let scaledLines = Int64(Double(lines) * ratio)
    let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
    event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: scaledLines)
    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fixed * ratio)
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(Double(points) * ratio))
    return pass
  }
}
