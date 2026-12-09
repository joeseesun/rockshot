//
//  SystemScreenshotShortcutManager.swift
//  Rockshot
//
//  [INPUT]: KeyboardShortcutManager（Rockshot 当前全局快捷键）；SystemSymbolicHotKeys（WindowServer 实时状态与开关）；
//           com.apple.symbolichotkeys 偏好（读自定义键位与回退状态）
//  [OUTPUT]: SystemScreenshotShortcutControlling 协议；SystemScreenshotShortcutManager（实时冲突检测 Conflicts / ActiveSystemConflict、按类开关、单次批量一键接管、一键还原、打开系统设置）
//  [POS]: 引导第 3 步演示窗、偏好设置 ▸ 快捷键与运行时快捷键守卫共用的唯一入口。冲突判断优先查 WindowServer 实时状态（CGSIsSymbolicHotKeyEnabled），
//         无冲突热路径直返零 cfprefsd I/O；接管只关与 Rockshot 撞键的系统快捷键并记住实际关掉的 ID，
//         还原时只打开这些。私有接口不可用时回落到偏好读取与打开系统设置。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Carbon.HIToolbox
import Foundation

/// 引导第 3 步依赖的最小接口（DIP）：测试注入假实现，真机用 SystemScreenshotShortcutManager。
@MainActor
protocol SystemScreenshotShortcutControlling: AnyObject {
  func currentConflicts() -> SystemScreenshotShortcutManager.Conflicts
  @discardableResult func setSystemShortcutsEnabled(_ enabled: Bool, for kind: GlobalShortcutKind) -> Bool
  @discardableResult func takeOverConflictingSystemShortcuts() -> Bool
  func openSystemScreenshotSettings()
}

extension SystemScreenshotShortcutManager: SystemScreenshotShortcutControlling {}

/// Manages detection and resolution of conflicts between active Rockshot shortcuts
/// and macOS built-in screenshot shortcuts.
///
/// Requires entitlement:
///   com.apple.security.temporary-exception.shared-preference.read-only
///   → com.apple.symbolichotkeys
@MainActor
final class SystemScreenshotShortcutManager {

  static let shared = SystemScreenshotShortcutManager()

  /// 单条 `com.apple.symbolichotkeys` 偏好的纯数据视图，便于跨线程与单测传递。
  nonisolated struct RawPlistEntry: Sendable, Equatable {
    let enabled: Bool?
    let keyCode: Int?
    let systemFlags: UInt64?

    init(enabled: Bool? = nil, keyCode: Int? = nil, systemFlags: UInt64? = nil) {
      self.enabled = enabled
      self.keyCode = keyCode
      self.systemFlags = systemFlags
    }
  }

  /// 底层系统热键后端，便于单测注入而不触碰真实系统设置。
  nonisolated struct Backend: Sendable {
    let isAvailable: @Sendable () -> Bool
    let isLiveEnabled: @Sendable (Int) -> Bool?
    let setEnabled: @Sendable (Bool, [Int]) -> Bool
    let readPlistEntries: @Sendable () -> [Int: RawPlistEntry]?

    static let live = Backend(
      isAvailable: { SystemSymbolicHotKeys.isAvailable },
      isLiveEnabled: { SystemSymbolicHotKeys.isEnabled($0) },
      setEnabled: { SystemSymbolicHotKeys.setEnabled($0, ids: $1) },
      readPlistEntries: { SystemScreenshotShortcutManager.readSystemHotkeyPlistEntries() }
    )
  }

  private let backend: Backend
  private let userDefaults: UserDefaults
  private let shortcutProvider: @MainActor (GlobalShortcutKind) -> ShortcutConfig?
  private let shortcutEnabledProvider: @MainActor (GlobalShortcutKind) -> Bool

  init(
    backend: Backend = .live,
    userDefaults: UserDefaults = .standard,
    shortcutProvider: @escaping @MainActor (GlobalShortcutKind) -> ShortcutConfig? = {
      KeyboardShortcutManager.shared.shortcut(for: $0)
    },
    shortcutEnabledProvider: @escaping @MainActor (GlobalShortcutKind) -> Bool = {
      KeyboardShortcutManager.shared.isShortcutEnabled(for: $0)
    }
  ) {
    self.backend = backend
    self.userDefaults = userDefaults
    self.shortcutProvider = shortcutProvider
    self.shortcutEnabledProvider = shortcutEnabledProvider
  }

  // MARK: - Symbolic Hotkey IDs

  /// macOS symbolic hotkey IDs for screenshot shortcuts
  /// Reference: ~/Library/Preferences/com.apple.symbolichotkeys.plist
  private enum SystemHotkeyID: Int, CaseIterable {
    // 实测 macOS 27 偏好：28/29 是整屏（⌘⇧3），30/31 是选区（⌘⇧4）。
    case saveScreenToFile = 28      // ⌘⇧3 — Save picture of screen as file
    case copyScreenToClipboard = 29 // ⌃⌘⇧3 — Copy picture of screen to clipboard
    case saveAreaToFile = 30        // ⌘⇧4 — Save picture of selected area as file
    case copyAreaToClipboard = 31   // ⌃⌘⇧4 — Copy picture of selected area to clipboard
    case screenshotOptions = 184    // ⌘⇧5 — Screenshot and recording options

    var fallbackShortcut: ShortcutConfig {
      switch self {
      case .saveAreaToFile:
        return .defaultArea
      case .copyAreaToClipboard:
        return ShortcutConfig(
          keyCode: UInt32(kVK_ANSI_4),
          modifiers: UInt32(cmdKey | shiftKey | controlKey)
        )
      case .saveScreenToFile:
        return .defaultFullscreen
      case .copyScreenToClipboard:
        return ShortcutConfig(
          keyCode: UInt32(kVK_ANSI_3),
          modifiers: UInt32(cmdKey | shiftKey | controlKey)
        )
      case .screenshotOptions:
        return .defaultRecording
      }
    }

    var displayName: String {
      switch self {
      case .saveAreaToFile:
        return L10n.SystemShortcuts.macOSCaptureArea
      case .copyAreaToClipboard:
        return L10n.SystemShortcuts.macOSCopyArea
      case .saveScreenToFile:
        return L10n.SystemShortcuts.macOSCaptureFullscreen
      case .copyScreenToClipboard:
        return L10n.SystemShortcuts.macOSCopyFullscreen
      case .screenshotOptions:
        return L10n.SystemShortcuts.macOSScreenshotOptions
      }
    }
  }

  // MARK: - UserDefaults Keys

  private let promptSeenKey = "systemShortcutsDisablePromptSeen"

  // MARK: - Public API

  /// Whether the user has already been prompted to disable system shortcuts
  var hasSeenDisablePrompt: Bool {
    get { userDefaults.bool(forKey: promptSeenKey) }
    set { userDefaults.set(newValue, forKey: promptSeenKey) }
  }

  /// Async conflict check: reads WindowServer state and `com.apple.symbolichotkeys` off the main thread
  /// so opening the Shortcuts preferences pane never stalls first paint.
  func checkHasConflictingSystemShortcuts() async -> Bool {
    let activeShortcuts: [(kind: GlobalShortcutKind, config: ShortcutConfig)] = GlobalShortcutKind.allCases
      .filter(\.isSystemConflictRelevant)
      .compactMap { kind in
        guard shortcutEnabledProvider(kind),
              let config = shortcutProvider(kind) else { return nil }
        return (kind, config)
      }
    guard !activeShortcuts.isEmpty else { return false }

    let backend = self.backend
    let snapshots = await Task.detached(priority: .utility) {
      Self.buildSnapshots(using: backend)
    }.value

    guard let snapshots else { return false }

    for (kind, rockshotShortcut) in activeShortcuts {
      for hotkeyID in relevantSystemHotkeys(for: kind) {
        guard let snapshot = snapshots[hotkeyID.rawValue], snapshot.enabled else { continue }
        let systemShortcut = snapshot.parsedConfig ?? hotkeyID.fallbackShortcut
        if systemShortcut == rockshotShortcut {
          return true
        }
      }
    }
    return false
  }

  func hasConflictingSystemShortcuts() -> Bool {
    guard let snapshots = Self.buildSnapshots(using: backend) else {
      // Can't read live state or plist — assume NO conflicts (don't nag user if we can't verify)
      DiagnosticLogger.shared.log(
        .warning, .action,
        "Cannot read system symbolic hotkeys — assuming no conflicts"
      )
      return false
    }

    for kind in GlobalShortcutKind.allCases where kind.isSystemConflictRelevant {
      guard shortcutEnabledProvider(kind) else { continue }
      guard let rockshotShortcut = shortcutProvider(kind) else { continue }

      if !matchingSystemHotkeys(for: kind, shortcut: rockshotShortcut, in: snapshots).isEmpty {
        return true
      }
    }

    DiagnosticLogger.shared.log(
      .info, .action,
      "No conflicting system screenshot shortcuts detected"
    )
    return false
  }

  /// 单次触发快捷键时命中的实时 macOS 系统截图冲突快照。
  struct ActiveSystemConflict: Equatable {
    let shortcut: ShortcutConfig
    let hotkeyIDs: [Int]
    let displayNames: [String]
  }

  /// Return human-readable system shortcut names that currently conflict with a proposed Rockshot shortcut.
  func conflictDescriptions(for kind: GlobalShortcutKind, shortcut: ShortcutConfig) -> [String] {
    guard kind.isSystemConflictRelevant,
          let snapshots = Self.buildSnapshots(using: backend) else { return [] }
    return matchingSystemHotkeys(for: kind, shortcut: shortcut, in: snapshots)
      .map(\.displayName)
  }

  func hasConflict(for kind: GlobalShortcutKind, shortcut: ShortcutConfig) -> Bool {
    !conflictDescriptions(for: kind, shortcut: shortcut).isEmpty
  }

  /// 实时检测指定快捷键是否与当前仍启用的 macOS 系统截图快捷键（28/29/30/31/184）撞键。
  /// 热路径下全部系统快捷键关闭时直接返回 nil，不触发 cfprefsd 读取。
  func activeConflict(for shortcut: ShortcutConfig) -> ActiveSystemConflict? {
    guard let snapshots = Self.buildSnapshots(
      using: backend,
      fastPathSkipPlistWhenAllDisabled: true
    ) else { return nil }

    let matches = SystemHotkeyID.allCases.filter { hotkeyID in
      guard let snapshot = snapshots[hotkeyID.rawValue], snapshot.enabled else { return false }
      let systemShortcut = snapshot.parsedConfig ?? hotkeyID.fallbackShortcut
      return systemShortcut == shortcut
    }
    guard !matches.isEmpty else { return nil }

    return ActiveSystemConflict(
      shortcut: shortcut,
      hotkeyIDs: matches.map(\.rawValue),
      displayNames: matches.map(\.displayName)
    )
  }

  /// 实时检测某个已触发的全局快捷键动作是否与当前启用的 macOS 系统截图快捷键冲突。
  func activeConflict(for action: ShortcutAction) -> ActiveSystemConflict? {
    guard let kind = GlobalShortcutKind(action: action),
          shortcutEnabledProvider(kind),
          let shortcut = shortcutProvider(kind) else { return nil }
    return activeConflict(for: shortcut)
  }

  // ============================================================
  // MARK: - 一键接管 / 还原
  // ============================================================

  private let takenOverIDsKey = "systemShortcutsTakenOverIDs"

  /// 本机能否一键接管（私有接口可用）。不可用时界面只给“打开系统设置”。
  var canTakeOver: Bool { backend.isAvailable() }

  /// 被 Rockshot 关掉、可以还原的系统快捷键。
  var hasTakenOver: Bool {
    !(userDefaults.array(forKey: takenOverIDsKey) as? [Int] ?? []).isEmpty
  }

  /// 三类截图各自是否仍被系统快捷键抢走。引导第 3 步的演示窗按它回显真实状态。
  struct Conflicts: Equatable {
    var fullscreen: Bool
    var area: Bool
    var recording: Bool
    var any: Bool { fullscreen || area || recording }
  }

  func currentConflicts() -> Conflicts {
    guard let snapshots = Self.buildSnapshots(using: backend) else {
      return Conflicts(fullscreen: false, area: false, recording: false)
    }
    func conflict(_ kind: GlobalShortcutKind) -> Bool {
      guard shortcutEnabledProvider(kind),
            let shortcut = shortcutProvider(kind) else { return false }
      return !matchingSystemHotkeys(for: kind, shortcut: shortcut, in: snapshots).isEmpty
    }
    return Conflicts(fullscreen: conflict(.fullscreen), area: conflict(.area), recording: conflict(.recording))
  }

  /// 一次性关掉与 Rockshot 当前快捷键撞键的全部系统截图快捷键。之后无冲突返回 true。
  @discardableResult
  func takeOverConflictingSystemShortcuts() -> Bool {
    takeOverSystemHotkeys([])
  }

  /// 一次性关掉所有核心截图冲突的系统快捷键加上额外指定的系统热键 ID，并记录实际关闭的 ID 供还原。
  @discardableResult
  func takeOverSystemHotkeys(_ extraIDs: [Int]) -> Bool {
    hasSeenDisablePrompt = true
    guard let snapshots = Self.buildSnapshots(using: backend) else { return false }

    var idsToDisable = Set(extraIDs)
    for kind in GlobalShortcutKind.allCases where kind.isSystemConflictRelevant {
      guard shortcutEnabledProvider(kind),
            let shortcut = shortcutProvider(kind) else { continue }
      for hotkeyID in matchingSystemHotkeys(for: kind, shortcut: shortcut, in: snapshots) {
        idsToDisable.insert(hotkeyID.rawValue)
      }
    }

    let sortedIDs = idsToDisable.sorted()
    guard !sortedIDs.isEmpty else { return true }

    let ok = backend.setEnabled(false, sortedIDs)
    let disabledIDs = appliedIDs(afterSettingEnabled: false, ids: sortedIDs, overallSucceeded: ok)
    if !disabledIDs.isEmpty {
      var takenOver = Set(userDefaults.array(forKey: takenOverIDsKey) as? [Int] ?? [])
      takenOver.formUnion(disabledIDs)
      userDefaults.set(takenOver.sorted(), forKey: takenOverIDsKey)
    }
    DiagnosticLogger.shared.log(
      ok ? .info : .warning, .action,
      "Took over conflicting system screenshot shortcuts",
      context: ["ids": sortedIDs.map(String.init).joined(separator: ","), "ok": "\(ok)"]
    )

    return disabledIDs.count == sortedIDs.count
  }

  /// 开关某一类截图对应的系统快捷键。
  /// 关：只关与 Rockshot 撞键的那几个，并记进可还原清单。开：打开这一类的系统快捷键，移出清单。
  @discardableResult
  func setSystemShortcutsEnabled(_ enabled: Bool, for kind: GlobalShortcutKind) -> Bool {
    guard let shortcut = shortcutProvider(kind),
          let snapshots = Self.buildSnapshots(using: backend) else { return true }
    let ids: [Int]
    if enabled {
      // 打开：键位与这一类相同的系统快捷键，不管它现在开没开
      ids = relevantSystemHotkeys(for: kind)
        .filter { (snapshots[$0.rawValue]?.parsedConfig ?? $0.fallbackShortcut) == shortcut }
        .map(\.rawValue)
    } else {
      guard shortcutEnabledProvider(kind) else { return true }
      ids = matchingSystemHotkeys(for: kind, shortcut: shortcut, in: snapshots).map(\.rawValue)
    }
    guard !ids.isEmpty else { return true }

    let ok = backend.setEnabled(enabled, ids)
    let changedIDs = appliedIDs(afterSettingEnabled: enabled, ids: ids, overallSucceeded: ok)
    if !changedIDs.isEmpty {
      var takenOver = Set(userDefaults.array(forKey: takenOverIDsKey) as? [Int] ?? [])
      if enabled { takenOver.subtract(changedIDs) } else { takenOver.formUnion(changedIDs) }
      if takenOver.isEmpty {
        userDefaults.removeObject(forKey: takenOverIDsKey)
      } else {
        userDefaults.set(takenOver.sorted(), forKey: takenOverIDsKey)
      }
    }
    DiagnosticLogger.shared.log(
      ok ? .info : .warning, .action,
      enabled ? "Enabled system screenshot shortcuts" : "Took over system screenshot shortcuts",
      context: ["ids": ids.map(String.init).joined(separator: ","), "kind": kind.rawValue, "ok": "\(ok)"]
    )
    return ok
  }

  /// 打开之前被 Rockshot 关掉的系统截图快捷键。
  func restoreSystemShortcuts() {
    let ids = userDefaults.array(forKey: takenOverIDsKey) as? [Int] ?? []
    guard !ids.isEmpty else { return }
    let ok = backend.setEnabled(true, ids)
    let restoredIDs = appliedIDs(afterSettingEnabled: true, ids: ids, overallSucceeded: ok)
    var remaining = Set(ids)
    remaining.subtract(restoredIDs)
    if remaining.isEmpty {
      userDefaults.removeObject(forKey: takenOverIDsKey)
    } else {
      userDefaults.set(remaining.sorted(), forKey: takenOverIDsKey)
    }
    DiagnosticLogger.shared.log(
      ok ? .info : .warning, .action, "Restored system screenshot shortcuts",
      context: ["ids": ids.map(String.init).joined(separator: ","), "ok": "\(ok)"]
    )
  }

  /// Open System Settings to the Keyboard Shortcuts → Screenshots pane
  func openSystemScreenshotSettings() {
    // Mark prompt as seen
    hasSeenDisablePrompt = true

    // Deep link to Keyboard Settings — Screenshots section
    // Works on macOS 13+ (Ventura and later)
    let urls = [
      "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Screenshots",
      "x-apple.systempreferences:com.apple.preference.keyboard?Shortcuts",
    ]

    for urlString in urls {
      if let url = URL(string: urlString) {
        NSWorkspace.shared.open(url)
        DiagnosticLogger.shared.log(
          .info, .action,
          "Opened System Settings: \(urlString)"
        )
        return
      }
    }

    // Fallback: open general Keyboard settings
    if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
      NSWorkspace.shared.open(url)
    }
  }

  // MARK: - Private

  private struct SymbolicHotkeySnapshot: Sendable {
    let enabled: Bool
    let keyCode: Int?
    let systemFlags: UInt64?

    @MainActor
    var parsedConfig: ShortcutConfig? {
      guard let keyCode, let systemFlags else { return nil }
      var modifiers: UInt32 = 0
      if systemFlags & UInt64(NSEvent.ModifierFlags.command.rawValue) != 0 { modifiers |= UInt32(cmdKey) }
      if systemFlags & UInt64(NSEvent.ModifierFlags.shift.rawValue) != 0 { modifiers |= UInt32(shiftKey) }
      if systemFlags & UInt64(NSEvent.ModifierFlags.option.rawValue) != 0 { modifiers |= UInt32(optionKey) }
      if systemFlags & UInt64(NSEvent.ModifierFlags.control.rawValue) != 0 { modifiers |= UInt32(controlKey) }
      return ShortcutConfig(keyCode: UInt32(keyCode), modifiers: modifiers)
    }
  }

  nonisolated private static func buildSnapshots(
    using backend: Backend,
    fastPathSkipPlistWhenAllDisabled: Bool = false
  ) -> [Int: SymbolicHotkeySnapshot]? {
    let hasLiveAPI = backend.isAvailable()
    let ids = SystemSymbolicHotKeys.screenshotIDs

    var liveStates: [Int: Bool] = [:]
    for id in ids {
      if let liveEnabled = backend.isLiveEnabled(id) {
        liveStates[id] = liveEnabled
      }
    }

    if fastPathSkipPlistWhenAllDisabled,
       hasLiveAPI,
       ids.allSatisfy({ liveStates[$0] == false }) {
      return Dictionary(uniqueKeysWithValues: ids.map { id in
        (id, SymbolicHotkeySnapshot(enabled: false, keyCode: nil, systemFlags: nil))
      })
    }

    let plistEntries = backend.readPlistEntries()
    guard hasLiveAPI || plistEntries != nil else { return nil }

    var result: [Int: SymbolicHotkeySnapshot] = [:]
    for id in ids {
      let entry = plistEntries?[id]
      let enabled: Bool
      if let liveEnabled = liveStates[id] {
        enabled = liveEnabled
      } else if let entry {
        enabled = entry.enabled ?? true
      } else {
        // macOS 13+ ships screenshot hotkeys 28/29/30/31/184 enabled by default even before
        // System Settings writes an entry into com.apple.symbolichotkeys.plist.
        enabled = true
      }

      result[id] = SymbolicHotkeySnapshot(
        enabled: enabled,
        keyCode: entry?.keyCode,
        systemFlags: entry?.systemFlags
      )
    }
    return result
  }

  /// Read `AppleSymbolicHotKeys` directly from cfprefsd (avoiding stale UserDefaults caches).
  nonisolated private static func readSystemHotkeyPlistEntries() -> [Int: RawPlistEntry]? {
    let domain = "com.apple.symbolichotkeys" as CFString
    CFPreferencesAppSynchronize(domain)
    let rawHotkeys: [String: Any]?
    if let value = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any] {
      rawHotkeys = value
    } else if let prefs = UserDefaults(suiteName: "com.apple.symbolichotkeys"),
              let hotkeys = prefs.dictionary(forKey: "AppleSymbolicHotKeys") {
      rawHotkeys = hotkeys
    } else {
      rawHotkeys = nil
    }
    guard let rawHotkeys else { return nil }

    var entries: [Int: RawPlistEntry] = [:]
    for id in SystemSymbolicHotKeys.screenshotIDs {
      guard let entry = rawHotkeys[String(id)] as? [String: Any] else { continue }
      let enabled: Bool?
      if let boolVal = entry["enabled"] as? Bool {
        enabled = boolVal
      } else if let numVal = entry["enabled"] as? NSNumber {
        enabled = numVal.boolValue
      } else {
        enabled = nil
      }

      var extractedKeyCode: Int?
      var extractedFlags: UInt64?
      if let value = entry["value"] as? [String: Any],
         let parameters = value["parameters"] as? [Any],
         parameters.count >= 3 {
        extractedKeyCode = Self.integerValue(parameters[1])
        extractedFlags = Self.uint64Value(parameters[2])
      }
      entries[id] = RawPlistEntry(
        enabled: enabled,
        keyCode: extractedKeyCode,
        systemFlags: extractedFlags
      )
    }
    return entries
  }

  private func appliedIDs(afterSettingEnabled enabled: Bool, ids: [Int], overallSucceeded: Bool) -> [Int] {
    ids.filter { id in
      if let liveEnabled = backend.isLiveEnabled(id) {
        return liveEnabled == enabled
      }
      return overallSucceeded
    }
  }

  nonisolated private static func integerValue(_ value: Any) -> Int? {
    switch value {
    case let number as NSNumber:
      return number.intValue
    case let int as Int:
      return int
    case let int32 as Int32:
      return Int(int32)
    case let uint as UInt32:
      return Int(uint)
    case let uint as UInt64:
      return Int(uint)
    default:
      return nil
    }
  }

  nonisolated private static func uint64Value(_ value: Any) -> UInt64? {
    switch value {
    case let number as NSNumber:
      return number.uint64Value
    case let uint as UInt64:
      return uint
    case let int as Int where int >= 0:
      return UInt64(int)
    case let uint as UInt32:
      return UInt64(uint)
    default:
      return nil
    }
  }

  private func matchingSystemHotkeys(
    for kind: GlobalShortcutKind,
    shortcut: ShortcutConfig,
    in snapshots: [Int: SymbolicHotkeySnapshot]
  ) -> [SystemHotkeyID] {
    relevantSystemHotkeys(for: kind).filter { hotkeyID in
      guard let snapshot = snapshots[hotkeyID.rawValue], snapshot.enabled else {
        return false
      }
      let systemShortcut = snapshot.parsedConfig ?? hotkeyID.fallbackShortcut
      let matches = systemShortcut == shortcut
      if matches {
        DiagnosticLogger.shared.log(
          .info, .action,
          "System screenshot hotkey \(hotkeyID.rawValue) matches Rockshot \(kind.rawValue) shortcut"
        )
      }
      return matches
    }
  }

  /// 按真实键位比对，不按 ID 归类：用户在系统里改过截图键位时也能认出撞键。
  private func relevantSystemHotkeys(for kind: GlobalShortcutKind) -> [SystemHotkeyID] {
    kind.isSystemConflictRelevant ? SystemHotkeyID.allCases : []
  }
}
