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

private nonisolated final class ScrollingCaptureSpeedGuardWorker: @unchecked Sendable {
  private let lock = NSLock()
  private var port: CFMachPort?
  private var source: CFRunLoopSource?
  private var workerRunLoop: CFRunLoop?
  private var workerThread: Thread?
  private var region = CGRect.zero
  private var budget = ScrollingCaptureTravelBudget()
  private var isAutomatic = false

  func start(region: CGRect, isAutomatic: Bool) {
    stop()
    lock.withLock {
      self.region = region
      self.budget = ScrollingCaptureTravelBudget()
      self.isAutomatic = isAutomatic
    }

    let ready = DispatchSemaphore(value: 0)
    let thread = Thread { [weak self] in
      guard let self else {
        ready.signal()
        return
      }
      let rl = CFRunLoopGetCurrent()
      guard let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .tailAppendEventTap,
        options: .defaultTap,
        eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue,
        callback: Self.callback,
        userInfo: Unmanaged.passUnretained(self).toOpaque()
      ),
      let src = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
        ready.signal()
        return
      }
      self.lock.withLock {
        self.port = tap
        self.source = src
        self.workerRunLoop = rl
      }
      CFRunLoopAddSource(rl, src, .commonModes)
      CGEvent.tapEnable(tap: tap, enable: true)
      ready.signal()
      CFRunLoopRun()
    }
    thread.name = "ai.qiaomu.rockshot.scroll-speed-guard"
    thread.qualityOfService = .userInteractive
    workerThread = thread
    thread.start()
    _ = ready.wait(timeout: .now() + 0.1)
  }

  func stop() {
    let (tap, src, rl) = lock.withLock { () -> (CFMachPort?, CFRunLoopSource?, CFRunLoop?) in
      let current = (port, source, workerRunLoop)
      port = nil
      source = nil
      workerRunLoop = nil
      budget = ScrollingCaptureTravelBudget()
      isAutomatic = false
      return current
    }
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
    }
    if let src, let rl {
      CFRunLoopRemoveSource(rl, src, .commonModes)
      CFRunLoopSourceInvalidate(src)
    }
    if let tap {
      CFMachPortInvalidate(tap)
    }
    if let rl {
      CFRunLoopStop(rl)
    }
    workerThread?.cancel()
    workerThread = nil
  }

  func setAutomatic(_ automatic: Bool) {
    lock.withLock {
      isAutomatic = automatic
    }
  }

  func observedFrame(at time: TimeInterval) {
    lock.withLock {
      budget.observedFrame(at: time)
    }
  }

  private static let callback: CGEventTapCallBack = { _, type, event, context in
    guard let context else { return Unmanaged.passUnretained(event) }
    let owner = Unmanaged<ScrollingCaptureSpeedGuardWorker>.fromOpaque(context).takeUnretainedValue()
    if type == .tapDisabledByTimeout {
      // Never re-enable on timeout (#690): leave disabled so system scroll never stalls.
      return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
    return owner.limit(event)
  }

  private func limit(_ event: CGEvent) -> Unmanaged<CGEvent>? {
    let pass = Unmanaged.passUnretained(event)
    guard event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]).isEmpty else {
      return pass
    }
    let location = event.location
    let precise = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
    let points = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
    let lines = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
    let y = precise ? Double(points) : Double(lines) * 18
    let x = precise ? Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
      : Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * 18
    guard y != 0, abs(y) > abs(x) else { return pass }

    let now = ProcessInfo.processInfo.systemUptime
    let allowed: Double? = lock.withLock {
      guard !isAutomatic, region.contains(location) else { return nil }
      return budget.allowed(y, viewport: region.height, now: now)
    }
    guard let allowed, abs(allowed) < abs(y) else { return pass }
    let ratio = allowed / y
    let scaledLines = Int64(Double(lines) * ratio)
    let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
    event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: scaledLines)
    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fixed * ratio)
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(Double(points) * ratio))
    return pass
  }
}

@MainActor
final class ScrollingCaptureSpeedGuard {
  private var worker: ScrollingCaptureSpeedGuardWorker?
  var isAutomatic = false {
    didSet {
      worker?.setAutomatic(isAutomatic)
    }
  }

  func start(region: CGRect) {
    stop()
    // This enhancement never prompts for access. Without it the frame
    // history and overlap recovery still operate normally.
    guard AXIsProcessTrusted(), region.height >= 48 else { return }
    let newWorker = ScrollingCaptureSpeedGuardWorker()
    worker = newWorker
    newWorker.start(region: region, isAutomatic: isAutomatic)
  }

  func stop() {
    worker?.stop()
    worker = nil
    isAutomatic = false
  }

  func observedFrame(at time: TimeInterval) {
    worker?.observedFrame(at: time)
  }
}
