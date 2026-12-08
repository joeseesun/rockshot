//
//  ClipboardLibraryPreferences.swift
//  Rockshot
//
//  [INPUT]: PreferencesKeys 中的 clipboardLibrary.* 键；ClipboardCapturePolicy 枚举与规则结构；UserDefaults
//  [OUTPUT]: ClipboardLibraryPreferences（默认值注册、准入规则聚合与类型化读写）、ClipboardRetentionTier、ClipPanelLayout
//  [POS]: ClipboardLibrary 服务的设置入口。监听器、存储、面板和偏好页都只经由它读设置，
//         不直接拼 UserDefaults 键。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

enum ClipPanelLayout: String, CaseIterable {
  case grid
  case list
}

nonisolated enum ClipboardRetentionTier: Int, CaseIterable, Identifiable, Sendable {
  case oneDay = 1
  case oneWeek = 7
  case oneMonth = 30
  case unlimited = 0

  var id: Int { rawValue }
}

enum ClipboardLibraryPreferences {
  nonisolated static let defaultMaxCount = 1000
  nonisolated static let defaultRetentionDays = 30
  nonisolated static let defaultMaxItemMB = 15
  nonisolated static let defaultMaxStorageMB = 500

  /// 默认排除的密码管理器与钥匙串。它们大多已标记 Concealed 类型，这里是第二道防线。
  nonisolated static let defaultExcludedBundleIDs = [
    "com.1password.1password",
    "com.agilebits.onepassword7",
    "com.bitwarden.desktop",
    "org.keepassxc.keepassxc",
    "com.dashlane.Dashlane",
    "in.sinew.Enpass-Desktop",
    "com.apple.keychainaccess",
    "com.apple.Passwords",
  ]

  /// 常见高频产生大图或临时截图的应用，供设置页一键加入「仅不收录图片」。
  nonisolated static let suggestedImageNoisyBundleIDs = [
    "com.tencent.xinWeChat",
    "com.figma.Desktop",
    "com.adobe.Photoshop",
    "com.bohemiancoding.sketch3",
    "com.apple.Keynote",
    "com.microsoft.Excel",
  ]

  /// 在启动时调用一次：只为缺失的键写默认值。
  static func registerDefaults(_ defaults: UserDefaults = .standard) {
    let values: [String: Any] = [
      PreferencesKeys.clipboardLibraryEnabled: true,
      PreferencesKeys.clipboardLibraryCaptureMode: ClipboardCaptureMode.all.rawValue,
      PreferencesKeys.clipboardLibraryCaptureText: true,
      PreferencesKeys.clipboardLibraryCaptureImages: true,
      PreferencesKeys.clipboardLibraryCaptureFiles: true,
      PreferencesKeys.clipboardLibraryMaxItemMB: defaultMaxItemMB,
      PreferencesKeys.clipboardLibraryMaxStorageMB: defaultMaxStorageMB,
      PreferencesKeys.clipboardLibraryIgnoreSmallImages: false,
      PreferencesKeys.clipboardLibraryStripCompanionImages: true,
      PreferencesKeys.clipboardLibraryAppFilterMode: ClipboardAppFilterMode.exclude.rawValue,
      PreferencesKeys.clipboardLibraryMaxCount: defaultMaxCount,
      PreferencesKeys.clipboardLibraryRetentionDays: defaultRetentionDays,
      PreferencesKeys.clipboardLibraryPasteOnSelect: true,
      PreferencesKeys.clipboardLibraryRecognizeImageText: true,
      PreferencesKeys.clipboardLibraryIncludeCaptures: true,
      PreferencesKeys.clipboardLibraryPanelLayout: ClipPanelLayout.grid.rawValue,
      PreferencesKeys.clipboardLibraryShowListInspector: true,
    ]
    for (key, value) in values where defaults.object(forKey: key) == nil {
      defaults.set(value, forKey: key)
    }
    if defaults.object(forKey: PreferencesKeys.clipboardLibraryExcludedBundleIDs) == nil {
      setExcludedBundleIDs(defaultExcludedBundleIDs, defaults: defaults)
    }
    if defaults.object(forKey: PreferencesKeys.clipboardLibraryAllowedBundleIDs) == nil {
      setAllowedBundleIDs([], defaults: defaults)
    }
    if defaults.object(forKey: PreferencesKeys.clipboardLibraryImageExcludedBundleIDs) == nil {
      setImageExcludedBundleIDs([], defaults: defaults)
    }
  }

  static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryEnabled, default: true, in: defaults)
  }

  static func captureMode(_ defaults: UserDefaults = .standard) -> ClipboardCaptureMode {
    guard let raw = defaults.string(forKey: PreferencesKeys.clipboardLibraryCaptureMode),
          let mode = ClipboardCaptureMode(rawValue: raw)
    else { return .all }
    return mode
  }

  static func setCaptureMode(_ mode: ClipboardCaptureMode, defaults: UserDefaults = .standard) {
    defaults.set(mode.rawValue, forKey: PreferencesKeys.clipboardLibraryCaptureMode)
  }

  static func captureText(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryCaptureText, default: true, in: defaults)
  }

  static func captureImages(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryCaptureImages, default: true, in: defaults)
  }

  static func captureFiles(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryCaptureFiles, default: true, in: defaults)
  }

  static func maxItemMB(_ defaults: UserDefaults = .standard) -> Int {
    int(forKey: PreferencesKeys.clipboardLibraryMaxItemMB, default: defaultMaxItemMB, in: defaults)
  }

  static func maxStorageMB(_ defaults: UserDefaults = .standard) -> Int {
    int(forKey: PreferencesKeys.clipboardLibraryMaxStorageMB, default: defaultMaxStorageMB, in: defaults)
  }

  static func ignoreSmallImages(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryIgnoreSmallImages, default: false, in: defaults)
  }

  static func stripCompanionImages(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryStripCompanionImages, default: true, in: defaults)
  }

  static func appFilterMode(_ defaults: UserDefaults = .standard) -> ClipboardAppFilterMode {
    guard let raw = defaults.string(forKey: PreferencesKeys.clipboardLibraryAppFilterMode),
          let mode = ClipboardAppFilterMode(rawValue: raw)
    else { return .exclude }
    return mode
  }

  static func maxCount(_ defaults: UserDefaults = .standard) -> Int {
    int(forKey: PreferencesKeys.clipboardLibraryMaxCount, default: defaultMaxCount, in: defaults)
  }

  static func retentionDays(_ defaults: UserDefaults = .standard) -> Int {
    int(forKey: PreferencesKeys.clipboardLibraryRetentionDays, default: defaultRetentionDays, in: defaults)
  }

  static func setRetentionDays(_ days: Int, defaults: UserDefaults = .standard) {
    defaults.set(max(0, days), forKey: PreferencesKeys.clipboardLibraryRetentionDays)
  }

  nonisolated static func retentionTier(for days: Int) -> ClipboardRetentionTier? {
    guard days >= 0 else { return nil }
    return ClipboardRetentionTier(rawValue: days)
  }

  static func pasteOnSelect(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryPasteOnSelect, default: true, in: defaults)
  }

  static func recognizeImageText(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryRecognizeImageText, default: true, in: defaults)
  }

  static func indexVideoText(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryIndexVideoText, default: true, in: defaults)
  }

  static func includeCaptures(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryIncludeCaptures, default: true, in: defaults)
  }

  static func showListInspector(_ defaults: UserDefaults = .standard) -> Bool {
    bool(forKey: PreferencesKeys.clipboardLibraryShowListInspector, default: true, in: defaults)
  }

  static func excludedBundleIDs(_ defaults: UserDefaults = .standard) -> [String] {
    decodeList(forKey: PreferencesKeys.clipboardLibraryExcludedBundleIDs, fallback: defaultExcludedBundleIDs, in: defaults)
  }

  static func setExcludedBundleIDs(_ ids: [String], defaults: UserDefaults = .standard) {
    encodeList(ids, forKey: PreferencesKeys.clipboardLibraryExcludedBundleIDs, in: defaults)
  }

  static func allowedBundleIDs(_ defaults: UserDefaults = .standard) -> [String] {
    decodeList(forKey: PreferencesKeys.clipboardLibraryAllowedBundleIDs, fallback: [], in: defaults)
  }

  static func setAllowedBundleIDs(_ ids: [String], defaults: UserDefaults = .standard) {
    encodeList(ids, forKey: PreferencesKeys.clipboardLibraryAllowedBundleIDs, in: defaults)
  }

  static func imageExcludedBundleIDs(_ defaults: UserDefaults = .standard) -> [String] {
    decodeList(forKey: PreferencesKeys.clipboardLibraryImageExcludedBundleIDs, fallback: [], in: defaults)
  }

  static func setImageExcludedBundleIDs(_ ids: [String], defaults: UserDefaults = .standard) {
    encodeList(ids, forKey: PreferencesKeys.clipboardLibraryImageExcludedBundleIDs, in: defaults)
  }

  static func toggleExcludedApp(_ bundleID: String, defaults: UserDefaults = .standard) {
    var list = excludedBundleIDs(defaults)
    if let idx = list.firstIndex(of: bundleID) {
      list.remove(at: idx)
    } else {
      list.append(bundleID)
    }
    setExcludedBundleIDs(list, defaults: defaults)
  }

  static func toggleImageExcludedApp(_ bundleID: String, defaults: UserDefaults = .standard) {
    var list = imageExcludedBundleIDs(defaults)
    if let idx = list.firstIndex(of: bundleID) {
      list.remove(at: idx)
    } else {
      list.append(bundleID)
    }
    setImageExcludedBundleIDs(list, defaults: defaults)
  }

  static func captureRules(_ defaults: UserDefaults = .standard) -> ClipboardCaptureRules {
    ClipboardCaptureRules(
      mode: captureMode(defaults),
      captureText: captureText(defaults),
      captureImages: captureImages(defaults),
      captureFiles: captureFiles(defaults),
      maxItemMB: maxItemMB(defaults),
      maxStorageMB: maxStorageMB(defaults),
      ignoreSmallImages: ignoreSmallImages(defaults),
      stripCompanionImages: stripCompanionImages(defaults),
      appFilterMode: appFilterMode(defaults),
      excludedBundleIDs: Set(excludedBundleIDs(defaults)),
      allowedBundleIDs: Set(allowedBundleIDs(defaults)),
      imageExcludedBundleIDs: Set(imageExcludedBundleIDs(defaults))
    )
  }

  // ============================================================
  // MARK: - Helpers
  // ============================================================

  private static func bool(forKey key: String, default fallback: Bool, in defaults: UserDefaults) -> Bool {
    guard defaults.object(forKey: key) != nil else { return fallback }
    return defaults.bool(forKey: key)
  }

  private static func int(forKey key: String, default fallback: Int, in defaults: UserDefaults) -> Int {
    guard defaults.object(forKey: key) != nil else { return fallback }
    return max(0, defaults.integer(forKey: key))
  }

  private static func decodeList(forKey key: String, fallback: [String], in defaults: UserDefaults) -> [String] {
    guard let data = defaults.data(forKey: key),
          let ids = try? JSONDecoder().decode([String].self, from: data)
    else { return fallback }
    return ids
  }

  private static func encodeList(_ ids: [String], forKey key: String, in defaults: UserDefaults) {
    let unique = Array(NSOrderedSet(array: ids)) as? [String] ?? ids
    if let data = try? JSONEncoder().encode(unique) {
      defaults.set(data, forKey: key)
    }
  }
}
