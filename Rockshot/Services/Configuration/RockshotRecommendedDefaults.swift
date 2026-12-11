//
//  RockshotRecommendedDefaults.swift
//  Rockshot
//
//  [INPUT]: PreferencesKeys、AnnotationToolType、GIFQualityPreset、ClipboardLibraryPreferences、LogCleanupScheduler
//  [OUTPUT]: RockshotRecommendedDefaults（开箱即用推荐默认值的单一事实源与版本化一次性迁移）
//  [POS]: 应用启动早期与“恢复默认设置”的基准入口，确保新安装与从旧版升级的未自定义配置均获得最佳默认体验
//  [PROTOCOL]: 变更时更新此头部，然后检查 GEMINI.md
//

import Foundation

@MainActor
enum RockshotRecommendedDefaults {
  static let currentProfileVersion = 5

  static func recommendedValues() -> [String: Any] {
    [
      // Annotate
      PreferencesKeys.annotateRememberLastTool: false,
      PreferencesKeys.annotateDefaultTool: AnnotateToolPreference.fallbackTool.rawValue,
      PreferencesKeys.annotateQuickPropertiesSyncEnabled: true,
      PreferencesKeys.annotateCombineSaveAsEdit: true,
      PreferencesKeys.annotateAutoExpandCanvasEnabled: true,
      PreferencesKeys.annotateCropSnapToEdgesEnabled: true,
      PreferencesKeys.annotateHighlighterTextSnappingEnabled: true,
      PreferencesKeys.annotateShowsSidebarOnOpen: true,

      // Capture & Recording
      PreferencesKeys.screenshotAutoDetectWindowUnderCursor: true,
      PreferencesKeys.screenshotFreezeArea: true,
      PreferencesKeys.screenshotShowMagnifierByDefault: true,
      PreferencesKeys.recordingGIFQuality: GIFQualityPreset.wechat.rawValue,
      PreferencesKeys.recordingRememberLastArea: true,
      PreferencesKeys.recordingShowCursor: true,
      PreferencesKeys.recordingDimNonSelectedArea: true,

      // Quick Access
      PreferencesKeys.quickAccessPinZoomMode: QuickAccessPinZoomMode.defaultMode.rawValue,

      // General & Diagnostics
      PreferencesKeys.diagnosticsRetentionDays: LogCleanupScheduler.defaultRetentionDays,
      PreferencesKeys.urlSchemeEnabled: true,
      PreferencesKeys.cliEnabled: true,

      // History
      PreferencesKeys.historyEnabled: true,
      PreferencesKeys.historyRetentionDays: 30,
      PreferencesKeys.historyMaxCount: 500,
      PreferencesKeys.historyOpenOnLaunch: false,
      "history.floating.enabled": true,
      "history.floating.position": "topCenter",
      "history.floating.maxDisplayedItems": 10,
    ]
  }

  static func registerDefaults(_ userDefaults: UserDefaults = .standard) {
    userDefaults.register(defaults: recommendedValues())
    ClipboardLibraryPreferences.registerDefaults(userDefaults)
  }

  /// Registers curated defaults and runs one-time idempotent upgrades for legacy factory values.
  /// Returns `true` when existing persisted keys were upgraded so configuration sync can update `config.toml`.
  @discardableResult
  static func bootstrap(userDefaults: UserDefaults = .standard) -> Bool {
    registerDefaults(userDefaults)

    let appliedVersion = userDefaults.integer(forKey: PreferencesKeys.recommendedDefaultsProfileVersion)
    guard appliedVersion < currentProfileVersion else {
      return false
    }

    var didMigrate = false

    if userDefaults.object(forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor) == nil {
      userDefaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor)
    }

    // Profile v3: enable Snipaste-style magnifier + color picker by default once for existing installs
    // that inherited the old factory `false` default.
    if appliedVersion < 3 {
      if userDefaults.object(forKey: PreferencesKeys.screenshotShowMagnifierByDefault) as? Bool != true {
        userDefaults.set(true, forKey: PreferencesKeys.screenshotShowMagnifierByDefault)
        didMigrate = true
      }
    }

    // Profile v4: migrate legacy v2.5.0 `fixedViewport` default (including values re-imported from
    // an older `config.toml` during launch) to `windowFollowsImage` once, then force-sync `config.toml`.
    if appliedVersion < 4 {
      let persistedZoomMode = userDefaults.string(forKey: PreferencesKeys.quickAccessPinZoomMode)
      if persistedZoomMode == QuickAccessPinZoomMode.fixedViewport.rawValue {
        userDefaults.set(
          QuickAccessPinZoomMode.windowFollowsImage.rawValue,
          forKey: PreferencesKeys.quickAccessPinZoomMode
        )
        if userDefaults === UserDefaults.standard {
          QuickAccessPinZoomModeStore.shared.setMode(.windowFollowsImage)
          QuickAccessPinWindowManager.shared.setPinZoomMode(.windowFollowsImage)
        }
        didMigrate = true
      } else if userDefaults === UserDefaults.standard && QuickAccessPinZoomModeStore.shared.didMigrateLegacyDefault {
        didMigrate = true
      }
      userDefaults.set(true, forKey: PreferencesKeys.quickAccessPinZoomModeMigratedToWindowFollows)
    }

    // Profile v5: enable WYSIWYG frozen screen by default once for existing installs
    // that inherited the old factory `false` default (including values re-imported from
    // an older `config.toml` during launch), then force-sync `config.toml`.
    if appliedVersion < 5 {
      if userDefaults.object(forKey: PreferencesKeys.screenshotFreezeArea) as? Bool != true {
        userDefaults.set(true, forKey: PreferencesKeys.screenshotFreezeArea)
        didMigrate = true
      }
    }

    if userDefaults.string(forKey: PreferencesKeys.recordingGIFQuality) == nil {
      userDefaults.set(GIFQualityPreset.wechat.rawValue, forKey: PreferencesKeys.recordingGIFQuality)
    }

    userDefaults.set(currentProfileVersion, forKey: PreferencesKeys.recommendedDefaultsProfileVersion)
    return didMigrate
  }
}
