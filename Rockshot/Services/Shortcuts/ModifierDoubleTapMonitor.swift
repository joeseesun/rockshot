//
//  ModifierDoubleTapMonitor.swift
//  Rockshot
//
//  Pure state machine + zero-idle-cost NSEvent monitor for double-tapping a single
//  modifier key (⌘⌘, ⌥⌥, ⌃⌃, ⇧⇧). Monitors are only installed when at least one
//  double-tap binding exists.
//

import AppKit
import Carbon.HIToolbox
import Foundation

nonisolated struct ModifierDoubleTapDetector: Sendable {
  enum Event: Sendable {
    case flagsChanged(NSEvent.ModifierFlags, timestamp: TimeInterval)
    case otherInput(timestamp: TimeInterval)
  }

  private enum State: Sendable {
    case idle
    case firstDown(modifier: NSEvent.ModifierFlags, pressedAt: TimeInterval)
    case firstUp(modifier: NSEvent.ModifierFlags, releasedAt: TimeInterval)
    case secondDown(modifier: NSEvent.ModifierFlags, pressedAt: TimeInterval)
  }

  let maxTapDuration: TimeInterval
  let maxIntervalBetweenTaps: TimeInterval
  private var state: State = .idle

  static let supportedModifiers: [NSEvent.ModifierFlags] = [.command, .option, .control, .shift]
  static let relevantMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

  init(
    maxTapDuration: TimeInterval = 0.25,
    maxIntervalBetweenTaps: TimeInterval = 0.35
  ) {
    self.maxTapDuration = maxTapDuration
    self.maxIntervalBetweenTaps = maxIntervalBetweenTaps
  }

  mutating func reset() {
    state = .idle
  }

  /// Processes one event and returns the modifier flag when a clean double-tap completes.
  mutating func process(_ event: Event) -> NSEvent.ModifierFlags? {
    switch event {
    case .otherInput:
      state = .idle
      return nil

    case .flagsChanged(let rawFlags, let timestamp):
      let flags = rawFlags.intersection(Self.relevantMask)
      let activeSingle = Self.singleModifier(from: flags)

      switch state {
      case .idle:
        if let mod = activeSingle {
          state = .firstDown(modifier: mod, pressedAt: timestamp)
        }
        return nil

      case .firstDown(let expected, let pressedAt):
        if flags.isEmpty {
          let held = timestamp - pressedAt
          if held >= 0 && held <= maxTapDuration {
            state = .firstUp(modifier: expected, releasedAt: timestamp)
          } else {
            state = .idle
          }
        } else if activeSingle != expected {
          state = .idle
        }
        return nil

      case .firstUp(let expected, let releasedAt):
        let gap = timestamp - releasedAt
        if let mod = activeSingle {
          if mod == expected && gap >= 0 && gap <= maxIntervalBetweenTaps {
            state = .secondDown(modifier: expected, pressedAt: timestamp)
          } else {
            state = .firstDown(modifier: mod, pressedAt: timestamp)
          }
        } else if !flags.isEmpty {
          state = .idle
        }
        return nil

      case .secondDown(let expected, let pressedAt):
        if flags.isEmpty {
          let held = timestamp - pressedAt
          state = .idle
          if held >= 0 && held <= maxTapDuration {
            return expected
          }
        } else if activeSingle != expected {
          state = .idle
        }
        return nil
      }
    }
  }

  static func singleModifier(from flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags? {
    let cleaned = flags.intersection(relevantMask)
    var found: NSEvent.ModifierFlags?
    for mod in supportedModifiers {
      if cleaned.contains(mod) {
        if found != nil { return nil }
        found = mod
      }
    }
    return found
  }

  static func carbonModifier(for flag: NSEvent.ModifierFlags) -> UInt32? {
    switch flag {
    case .command: return UInt32(cmdKey)
    case .option: return UInt32(optionKey)
    case .control: return UInt32(controlKey)
    case .shift: return UInt32(shiftKey)
    default: return nil
    }
  }
}

@MainActor
final class ModifierDoubleTapMonitor {
  private var bindings: [UInt: () -> Void] = [:]
  private var detector = ModifierDoubleTapDetector()
  private var globalMonitor: Any?
  private var localMonitor: Any?

  func updateBindings(_ newBindings: [(modifier: NSEvent.ModifierFlags, action: () -> Void)]) {
    bindings.removeAll(keepingCapacity: true)
    for binding in newBindings {
      bindings[binding.modifier.rawValue] = binding.action
    }
    detector.reset()

    if bindings.isEmpty {
      removeMonitors()
    } else {
      installMonitorsIfNeeded()
    }
  }

  func stop() {
    bindings.removeAll()
    detector.reset()
    removeMonitors()
  }

  private func installMonitorsIfNeeded() {
    let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]
    if globalMonitor == nil {
      globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
        let type = event.type
        let flags = event.modifierFlags
        let timestamp = event.timestamp
        MainActor.assumeIsolated {
          self?.handleEvent(type: type, flags: flags, timestamp: timestamp)
        }
      }
    }
    if localMonitor == nil {
      localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
        let type = event.type
        let flags = event.modifierFlags
        let timestamp = event.timestamp
        MainActor.assumeIsolated {
          self?.handleEvent(type: type, flags: flags, timestamp: timestamp)
        }
        return event
      }
    }
  }

  private func removeMonitors() {
    if let globalMonitor {
      NSEvent.removeMonitor(globalMonitor)
      self.globalMonitor = nil
    }
    if let localMonitor {
      NSEvent.removeMonitor(localMonitor)
      self.localMonitor = nil
    }
  }

  private func handleEvent(
    type: NSEvent.EventType,
    flags: NSEvent.ModifierFlags,
    timestamp: TimeInterval
  ) {
    switch type {
    case .flagsChanged:
      if let triggered = detector.process(.flagsChanged(flags, timestamp: timestamp)),
         let action = bindings[triggered.rawValue] {
        action()
      }
    default:
      _ = detector.process(.otherInput(timestamp: timestamp))
    }
  }
}
