//
//  CaptureChromeWindowRegistry.swift
//  Rockshot
//
//  Tracks Rockshot's capture chrome windows so captures can exclude them by window ID
//

import AppKit

/// Single source of truth for Rockshot's capture chrome: the overlays, HUDs and recording
/// controls that sit on screen while a capture or recording is in progress.
///
/// Chrome stays visible to screen recorders (Rockshot's own and third-party ones, like
/// CleanShot X), so it cannot rely on `sharingType = .none` to stay out of Rockshot's
/// screenshots. Every capture path instead excludes `windowIDs(roles:)` explicitly.
@MainActor
final class CaptureChromeWindowRegistry {
  nonisolated enum Role: CaseIterable {
    /// Selection overlays, HUDs and countdowns. Shown in Rockshot's own recordings.
    case captureOverlay
    /// Recording toolbar and region overlay. Never shown in Rockshot's own recordings.
    case recordingControls
    /// Quick Access and toasts. Follow the "Include Rockshot in screenshots/recordings" prefs.
    case appWindow
  }

  static let shared = CaptureChromeWindowRegistry()

  private struct Entry {
    weak var window: NSWindow?
    let role: Role
  }

  private var entries: [ObjectIdentifier: Entry] = [:]

  /// Fired after a window is registered or unregistered.
  var onChange: (() -> Void)?

  init() {}

  // Explicit and nonisolated: the synthesized main-actor deinit hops through the
  // back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
  deinit {}

  /// Refreshes capture exclusion observers after the user toggles
  /// "Include Rockshot in Screenshots / Recordings".
  func refreshAppWindowSharingTypes(
    includeInScreenshots: Bool,
    includeInRecordings: Bool
  ) {
    let targetType = Self.appWindowSharingType(
      includeInScreenshots: includeInScreenshots,
      includeInRecordings: includeInRecordings
    )
    entries = entries.filter { $0.value.window != nil }
    for entry in entries.values where entry.role == .appWindow {
      if let window = entry.window, window.sharingType != targetType {
        window.sharingType = targetType
      }
    }
    onChange?()
  }

  func refreshAppWindowSharingTypes(defaults: UserDefaults = .standard) {
    refreshAppWindowSharingTypes(
      includeInScreenshots: defaults.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp),
      includeInRecordings: defaults.bool(forKey: PreferencesKeys.recordingIncludeOwnApp)
    )
  }

  /// Marks `window` as capture chrome: visible to screen recorders, excluded from
  /// Rockshot's screenshots by window ID.
  static func configure(_ window: NSWindow, role: Role) {
    window.sharingType = .readOnly
    shared.register(window, role: role)
  }

  /// Marks `window` as a Rockshot app window (Quick Access, DropShelf, toasts).
  /// Always stays `.readOnly` because macOS WindowServer permanently latches `.none`
  /// on an `NSWindow` instance (preventing live toggle of "Include Rockshot in Screenshots").
  /// Rockshot's own captures exclude `.appWindow` by window ID / `excludeOwnApplication`
  /// whenever the user preference is off.
  static func configureAppWindow(_ window: NSWindow) {
    let defaults = UserDefaults.standard
    window.sharingType = appWindowSharingType(
      includeInScreenshots: defaults.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp),
      includeInRecordings: defaults.bool(forKey: PreferencesKeys.recordingIncludeOwnApp)
    )
    shared.register(window, role: .appWindow)
  }

  nonisolated static func appWindowSharingType(
    includeInScreenshots: Bool,
    includeInRecordings: Bool
  ) -> NSWindow.SharingType {
    // `.none` is irreversible per-window on macOS 26 WindowServer; keep `.readOnly` and let
    // `screenshotExcludedWindowIDs` / `SCContentFilter` control own-app visibility dynamically.
    _ = (includeInScreenshots, includeInRecordings)
    return .readOnly
  }

  func register(_ window: NSWindow, role: Role) {
    let key = ObjectIdentifier(window)
    if let entry = entries[key], entry.window === window, entry.role == role { return }
    entries[key] = Entry(window: window, role: role)
    onChange?()
  }

  func unregister(_ window: NSWindow) {
    guard entries.removeValue(forKey: ObjectIdentifier(window)) != nil else { return }
    onChange?()
  }

  func windowIDs(roles: Set<Role> = Set(Role.allCases), visibleOnly: Bool = false) -> Set<CGWindowID> {
    entries = entries.filter { $0.value.window != nil }
    return Set(entries.values.compactMap { entry -> CGWindowID? in
      guard roles.contains(entry.role), let window = entry.window, window.windowNumber > 0 else {
        return nil
      }
      guard !visibleOnly || window.isVisible else { return nil }
      return CGWindowID(window.windowNumber)
    })
  }

  /// Windows Rockshot's screenshots must leave out. App windows are kept only when
  /// "Include Rockshot in screenshots" is on.
  func screenshotExcludedWindowIDs(visibleOnly: Bool = false) -> Set<CGWindowID> {
    let includeOwnApp = UserDefaults.standard.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp)
    return windowIDs(
      roles: includeOwnApp ? [.captureOverlay, .recordingControls] : Set(Role.allCases),
      visibleOnly: visibleOnly
    )
  }
}
