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
  static let currentProfileVersion = 8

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
      PreferencesKeys.annotateInlineToolbarSide: InlineAreaVerticalSide.below.rawValue,

      // Capture & Recording
      PreferencesKeys.screenshotAreaSelectionStyle: AreaSelectionStyleOption.instant.rawValue,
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

    // Profile v6: QQ/PixPin-style unified floating bar docked below the selection by default.
    if appliedVersion < 6 {
      if userDefaults.string(forKey: PreferencesKeys.annotateInlineToolbarSide) == InlineAreaVerticalSide.above.rawValue {
        userDefaults.set(InlineAreaVerticalSide.below.rawValue, forKey: PreferencesKeys.annotateInlineToolbarSide)
        didMigrate = true
      }
    }

    // Profile v7: keep ⇧⌘4 on instant capture by default (⇧⌘7 owns the unified floating bar),
    // and heal enabled-but-empty Snip to Translate when default ⇧⌘1 is free.
    if appliedVersion < 7 {
      if userDefaults.string(forKey: PreferencesKeys.screenshotAreaSelectionStyle) == AreaSelectionStyleOption.floating.rawValue {
        userDefaults.set(AreaSelectionStyleOption.instant.rawValue, forKey: PreferencesKeys.screenshotAreaSelectionStyle)
        didMigrate = true
      }
      if userDefaults === UserDefaults.standard, !DatabaseManager.isRunningUnderXCTest {
        let shortcutManager = KeyboardShortcutManager.shared
        let defaultTranslate = ShortcutConfig.defaultTranslate
        let isDefaultTaken = GlobalShortcutKind.allCases.contains { other in
          other != .translate
            && shortcutManager.isShortcutEnabled(for: other)
            && shortcutManager.shortcut(for: other) == defaultTranslate
        }
        if shortcutManager.isShortcutEnabled(for: .translate),
           shortcutManager.shortcut(for: .translate) == nil,
           !isDefaultTaken {
          shortcutManager.setTranslateShortcut(defaultTranslate)
          didMigrate = true
        }
      }
    }

    // Profile v8: open Annotate's left Beautify/Backdrop Studio sidebar by default (upgrading legacy
    // v6/v7 `false` installs once), and sync `recording.includeOwnApp` when the user already opted into
    // `screenshot.includeOwnApp` before the Recording settings pane exposed its own toggle.
    if appliedVersion < 8 {
      if userDefaults.object(forKey: PreferencesKeys.annotateShowsSidebarOnOpen) as? Bool == false {
        userDefaults.set(true, forKey: PreferencesKeys.annotateShowsSidebarOnOpen)
        didMigrate = true
      }
      if userDefaults.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp),
         userDefaults.object(forKey: PreferencesKeys.recordingIncludeOwnApp) as? Bool != true {
        userDefaults.set(true, forKey: PreferencesKeys.recordingIncludeOwnApp)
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
