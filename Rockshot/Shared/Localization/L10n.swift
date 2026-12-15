//
//  L10n.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation Bundle 本地化表与运行时语言覆写标识 `overrideLocaleIdentifier`。
 * [OUTPUT]: 对外提供 `L10n` 动态本地化访问入口，支持应用内即时切换语言而无需重启。
 * [POS]: `Rockshot/Shared/Localization` 核心入口，统一路由所有 `.xcstrings` 表查询与格式化。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation

nonisolated enum L10n {
  private nonisolated static let overrideLock = NSLock()
  private nonisolated(unsafe) static var _overrideLocaleIdentifier: String?
  private nonisolated(unsafe) static var bundleCache: [String: Bundle] = [:]

  /// Runtime locale override used by Onboarding and Settings so switching language updates all `L10n` surfaces immediately.
  nonisolated static var overrideLocaleIdentifier: String? {
    get {
      overrideLock.lock()
      defer { overrideLock.unlock() }
      return _overrideLocaleIdentifier
    }
    set {
      overrideLock.lock()
      _overrideLocaleIdentifier = newValue
      overrideLock.unlock()
    }
  }
  private nonisolated static let tableMappings: [(prefix: String, tableName: String)] = [
    ("action.", "Common"),
    ("automations.", "Automations"),
    ("combine.", "Combine"),
    ("clipboard-library.", "ClipboardLibrary"),
    ("rockshot-setup.", "RockshotSetup"),
    ("command-line.", "CommandLine"),
    ("menu.", "Menubar"),
    ("common.", "Common"),
    ("whats-new.", "WhatsNew"),
    ("appearance.", "Common"),
    ("splash.", "Onboarding"),
    ("app-identity.", "Common"),
    ("permission-row.", "Permissions"),
    ("crash-report.", "Errors"),
    ("onboarding.", "Onboarding"),
    ("sponsor.", "Onboarding"),
    ("preferences.tab.", "Settings"),
    ("preferences-general.", "Settings"),
    ("preferences-menubar.", "Settings"),
    ("preferences-capture.", "Capture"),
    ("preferences-shortcuts.", "Shortcuts"),
    ("preferences-cloud-history.", "Cloud"),
    ("preferences-about.", "Settings"),
    ("preferences-quick-access.", "QuickAccess"),
    ("preferences-history.", "Settings"),
    ("preferences-advanced.", "Settings"),
    ("preferences-permissions.", "Permissions"),
    ("history-background-style.", "Settings"),
    ("history-panel-position.", "Settings"),
    ("after-capture.", "Capture"),
    ("capture-kind.", "Capture"),
    ("capture-storage.", "Capture"),
    ("file-access.", "Permissions"),
    ("foreground-cutout.", "Capture"),
    ("ocr.", "Capture"),
    ("translate.", "Capture"),
    ("screen-capture.", "Capture"),
    ("scrolling-capture.", "Capture"),
    ("scrolling-capture-status.", "Capture"),
    ("gif.", "Recording"),
    ("keystroke-position.", "Recording"),
    ("microphone.", "Recording"),
    ("camera.", "Recording"),
    ("recording.", "Recording"),
    ("recording-annotation.", "Recording"),
    ("recording-toolbar.", "Recording"),
    ("annotate.", "Annotate"),
    ("annotate-context.", "Annotate"),
    ("quick-access.", "QuickAccess"),
    ("video-editor.", "VideoEditor"),
    ("video-editor-timeline.", "VideoEditor"),
    ("video-export.", "VideoEditor"),
    ("zoom-compositor.", "VideoEditor"),
    ("cloud-expire.", "Cloud"),
    ("cloud-operation.", "Cloud"),
    ("cloud-password.", "Cloud"),
    ("cloud-provider.", "Cloud"),
    ("cloud-settings.", "Cloud"),
    ("cloud-transfer.", "Cloud"),
    ("cloud-usage.", "Cloud"),
    ("cloud.custom-uploader.", "Cloud"),
    ("shortcut-overlay.", "Shortcuts"),
    ("shortcut-recorder.", "Shortcuts"),
    ("shortcut-validation.", "Shortcuts"),
    ("system-shortcuts.", "Shortcuts"),
  ]

  private nonisolated static func tableName(for key: String) -> String? {
    for mapping in tableMappings where key.hasPrefix(mapping.prefix) {
      return mapping.tableName
    }

    assertionFailure("Missing localization table mapping for key: \(key)")
    return nil
  }

  private nonisolated static func bundle(for localeIdentifier: String) -> Bundle {
    guard !localeIdentifier.isEmpty else { return .main }

    overrideLock.lock()
    if let cached = bundleCache[localeIdentifier] {
      overrideLock.unlock()
      return cached
    }
    overrideLock.unlock()

    guard
      let resourcePath = Bundle.main.path(forResource: localeIdentifier, ofType: "lproj"),
      let resolved = Bundle(path: resourcePath)
    else {
      return .main
    }

    overrideLock.lock()
    bundleCache[localeIdentifier] = resolved
    overrideLock.unlock()
    return resolved
  }

  nonisolated static func string(_ key: String, defaultValue: String, comment: String) -> String {
    if let overrideLocale = overrideLocaleIdentifier, !overrideLocale.isEmpty {
      return string(
        key,
        defaultValue: defaultValue,
        localeIdentifier: overrideLocale,
        comment: comment
      )
    }

    return NSLocalizedString(
      key,
      tableName: tableName(for: key),
      bundle: .main,
      value: defaultValue,
      comment: comment
    )
  }

  nonisolated static func string(
    _ key: String,
    defaultValue: String,
    localeIdentifier: String,
    comment _: String
  ) -> String {
    let lookupBundle = bundle(for: localeIdentifier)
    return lookupBundle.localizedString(
      forKey: key,
      value: defaultValue,
      table: tableName(for: key)
    )
  }

  nonisolated static func format(
    _ key: String,
    defaultValue: String,
    comment: String,
    _ arguments: CVarArg...
  ) -> String {
    if let overrideLocale = overrideLocaleIdentifier, !overrideLocale.isEmpty {
      let formatString = string(
        key,
        defaultValue: defaultValue,
        localeIdentifier: overrideLocale,
        comment: comment
      )
      return String(
        format: formatString,
        locale: Locale(identifier: overrideLocale),
        arguments: arguments
      )
    }

    let format = string(key, defaultValue: defaultValue, comment: comment)
    return String(format: format, locale: Locale.current, arguments: arguments)
  }

  nonisolated static func format(
    _ key: String,
    defaultValue: String,
    localeIdentifier: String,
    comment: String,
    _ arguments: CVarArg...
  ) -> String {
    let format = string(
      key,
      defaultValue: defaultValue,
      localeIdentifier: localeIdentifier,
      comment: comment
    )
    return String(
      format: format,
      locale: Locale(identifier: localeIdentifier),
      arguments: arguments
    )
  }

  enum Preferences {
    static var generalTab: String {
      string(
        "preferences.tab.general",
        defaultValue: "General",
        comment: "Preferences tab title"
      )
    }
    static var captureTab: String {
      string(
        "preferences.tab.capture",
        defaultValue: "Capture",
        comment: "Preferences tab title"
      )
    }
    static var menuBarTab: String {
      string(
        "preferences.tab.menu-bar",
        defaultValue: "Menu Bar",
        comment: "Preferences tab title"
      )
    }
    static var annotateTab: String {
      string(
        "preferences.tab.annotate",
        defaultValue: "Annotate",
        comment: "Preferences tab title"
      )
    }
    static var quickAccessTab: String {
      string(
        "preferences.tab.quick-access",
        defaultValue: "Quick Access",
        comment: "Preferences tab title"
      )
    }
    static var historyTab: String {
      string(
        "preferences.tab.history",
        defaultValue: "History",
        comment: "Preferences tab title"
      )
    }
    static var shortcutsTab: String {
      string(
        "preferences.tab.shortcuts",
        defaultValue: "Shortcuts",
        comment: "Preferences tab title"
      )
    }
    static var permissionsTab: String {
      string(
        "preferences.tab.permissions",
        defaultValue: "Permissions",
        comment: "Preferences tab title"
      )
    }
    static var cloudTab: String {
      string(
        "preferences.tab.cloud",
        defaultValue: "Cloud",
        comment: "Preferences tab title"
      )
    }
    static var aiTab: String {
      string(
        "preferences.tab.ai",
        defaultValue: "AI",
        comment: "Preferences tab title for the Annotate AI prompt (Ask) settings"
      )
    }
    static var automationsTab: String {
      string(
        "preferences.tab.automations",
        defaultValue: "Automations",
        comment: "Settings sidebar tab title for automations"
      )
    }
    static var commandLineTab: String {
      string(
        "preferences.tab.command-line",
        defaultValue: "Command Line",
        comment: "Preferences tab title for the rockshot command line tool"
      )
    }
    static var advancedTab: String {
      string(
        "preferences.tab.advanced",
        defaultValue: "Advanced",
        comment: "Preferences tab title"
      )
    }
    static var aboutTab: String {
      string(
        "preferences.tab.about",
        defaultValue: "About",
        comment: "Preferences tab title"
      )
    }
  }

  enum PreferencesMenuBar {
    static var iconSection: String {
      string(
        "preferences-menubar.icon-section",
        defaultValue: "Menu Bar Icon",
        comment: "Menu Bar preferences icon customization section title"
      )
    }
    static var iconSectionDescription: String {
      string(
        "preferences-menubar.icon-section-description",
        defaultValue: "Choose a built-in icon, or click + or drop a PNG to add your own (18×18 recommended). Icons render as monochrome templates in the menu bar.",
        comment: "Menu Bar preferences icon customization section description"
      )
    }
    static var showItemIconsTitle: String {
      string(
        "preferences-menubar.show-item-icons-title",
        defaultValue: "Show icons in menus",
        comment: "Menu Bar preferences toggle opting back into menu item icons on macOS 27"
      )
    }
    static var showItemIconsDescription: String {
      string(
        "preferences-menubar.show-item-icons-description",
        defaultValue: "macOS 27 hides icons in menus by default. Turn this on to show them again.",
        comment: "Menu Bar preferences explanation for the menu item icons toggle"
      )
    }
    static var iconDefault: String {
      string(
        "preferences-menubar.icon-default",
        defaultValue: "Default",
        comment: "Menu Bar preferences default icon choice label"
      )
    }
    static var iconCustom: String {
      string(
        "preferences-menubar.icon-custom",
        defaultValue: "Custom",
        comment: "Menu Bar preferences custom icon choice label"
      )
    }
    static var importButton: String {
      string(
        "preferences-menubar.import-button",
        defaultValue: "Import PNG…",
        comment: "Menu Bar preferences import custom icon button title"
      )
    }
    static var importFailedTitle: String {
      string(
        "preferences-menubar.import-failed-title",
        defaultValue: "Import Failed",
        comment: "Menu Bar preferences custom icon import failure alert title"
      )
    }
    static var importFailedMessage: String {
      string(
        "preferences-menubar.import-failed-message",
        defaultValue: "The selected file could not be read. Please choose a valid PNG image.",
        comment: "Menu Bar preferences custom icon import failure alert message"
      )
    }
    static var removeCustomButton: String {
      string(
        "preferences-menubar.remove-custom-button",
        defaultValue: "Remove",
        comment: "Menu Bar preferences remove custom icon button title"
      )
    }
    static var captureSection: String {
      string(
        "preferences-menubar.capture-section",
        defaultValue: "Capture",
        comment: "Menu Bar preferences capture items section title"
      )
    }
    static var recordingSection: String {
      string(
        "preferences-menubar.recording-section",
        defaultValue: "Recording",
        comment: "Menu Bar preferences recording items section title"
      )
    }
    static var toolsSection: String {
      string(
        "preferences-menubar.tools-section",
        defaultValue: "Tools",
        comment: "Menu Bar preferences tools items section title"
      )
    }
    static var appSection: String {
      string(
        "preferences-menubar.app-section",
        defaultValue: "App",
        comment: "Menu Bar preferences app items section title"
      )
    }
    static var itemsDescription: String {
      string(
        "preferences-menubar.items-description",
        defaultValue: "Toggle items to show or hide them in the menu bar. Drag the handle to reorder within a section. Hidden features remain available via keyboard shortcuts.",
        comment: "Menu Bar preferences menu items customization description"
      )
    }
    static var resetButton: String {
      string(
        "preferences-menubar.reset-button",
        defaultValue: "Reset to Defaults",
        comment: "Menu Bar preferences reset customization button title"
      )
    }
  }

  enum PreferencesAdvanced {
    static var backupSection: String {
      string(
        "preferences-advanced.backup-section",
        defaultValue: "Backup",
        comment: "Advanced preferences backup section title"
      )
    }
    static var integrationSection: String {
      string(
        "preferences-advanced.section-integration",
        defaultValue: "Integration",
        comment: "Advanced preferences integration section title"
      )
    }
    static var urlSchemeTitle: String {
      string(
        "preferences-advanced.url-scheme-title",
        defaultValue: "URL Scheme integration",
        comment: "Advanced preferences setting title"
      )
    }
    static var urlSchemeDescription: String {
      string(
        "preferences-advanced.url-scheme-description",
        defaultValue: "Allow external triggers via rockshot:// URLs",
        comment: "Advanced preferences setting description"
      )
    }
    static var diagnosticsSection: String { PreferencesGeneral.diagnosticsSection }
    static var diagnosticLoggingTitle: String { PreferencesGeneral.diagnosticLoggingTitle }
    static var diagnosticLoggingDescription: String { PreferencesGeneral.diagnosticLoggingDescription }
    static var logFilesTitle: String { PreferencesGeneral.logFilesTitle }
    static var logRetentionTitle: String { PreferencesGeneral.logRetentionTitle }
    static func logRetentionDescription(_ days: Int) -> String {
      PreferencesGeneral.logRetentionDescription(days)
    }

    static var openFolderButton: String { PreferencesGeneral.openFolderButton }
    static var calculating: String { PreferencesGeneral.calculating }
    static var noLogs: String { PreferencesGeneral.noLogs }
    static var exportTitle: String {
      string(
        "preferences-advanced.export-title",
        defaultValue: "Export backup",
        comment: "Advanced preferences export row title"
      )
    }
    static var exportDescription: String {
      string(
        "preferences-advanced.export-description",
        defaultValue: "Save portable copy",
        comment: "Advanced preferences export row description"
      )
    }
    static var importTitle: String {
      string(
        "preferences-advanced.import-title",
        defaultValue: "Import backup",
        comment: "Advanced preferences import row title"
      )
    }
    static var importDescription: String {
      string(
        "preferences-advanced.import-description",
        defaultValue: "Replace from .toml file",
        comment: "Advanced preferences import row description"
      )
    }
    static var restoreDefaultsTitle: String {
      string(
        "preferences-advanced.restore-defaults-title",
        defaultValue: "Restore defaults",
        comment: "Advanced preferences restore defaults row title"
      )
    }
    static var restoreDefaultsDescription: String {
      string(
        "preferences-advanced.restore-defaults-description",
        defaultValue: "Reset all settings",
        comment: "Advanced preferences restore defaults row description"
      )
    }
    static var exportButton: String {
      string(
        "preferences-advanced.export-button",
        defaultValue: "Export",
        comment: "Export config button"
      )
    }
    static var importButton: String {
      string(
        "preferences-advanced.import-button",
        defaultValue: "Import",
        comment: "Import config button"
      )
    }
    static var restoreDefaultsButton: String {
      string(
        "preferences-advanced.restore-defaults-button",
        defaultValue: "Restore",
        comment: "Restore default config button"
      )
    }
    static var restoreDefaultsConfirmButton: String {
      string(
        "preferences-advanced.restore-defaults-confirm-button",
        defaultValue: "Restore Defaults",
        comment: "Destructive confirmation button for restoring default settings"
      )
    }
    static var openConfigButton: String {
      string(
        "preferences-advanced.open-config-button",
        defaultValue: "Open config.toml",
        comment: "Open TOML config file button"
      )
    }
    static var configSyncStatusTitle: String {
      string(
        "preferences-advanced.config-sync-status-title",
        defaultValue: "config.toml sync",
        comment: "Settings row title for config.toml background sync status"
      )
    }
    static var syncNowButton: String {
      string(
        "preferences-advanced.sync-now-button",
        defaultValue: "Sync Now",
        comment: "Button title for manually syncing current settings into config.toml"
      )
    }
    static var configSyncBadgeSynced: String {
      string(
        "preferences-advanced.config-sync-badge-synced",
        defaultValue: "Synced",
        comment: "Badge label when config.toml matches current settings"
      )
    }
    static var configSyncBadgeQueued: String {
      string(
        "preferences-advanced.config-sync-badge-queued",
        defaultValue: "Queued",
        comment: "Badge label when config.toml sync is queued"
      )
    }
    static var configSyncBadgeSyncing: String {
      string(
        "preferences-advanced.config-sync-badge-syncing",
        defaultValue: "Syncing",
        comment: "Badge label while config.toml is syncing"
      )
    }
    static var configSyncBadgeAccessNeeded: String {
      string(
        "preferences-advanced.config-sync-badge-access-needed",
        defaultValue: "Access Needed",
        comment: "Badge label when config folder access is required before syncing config.toml"
      )
    }
    static var configSyncBadgeReviewNeeded: String {
      string(
        "preferences-advanced.config-sync-badge-review-needed",
        defaultValue: "Review Needed",
        comment: "Badge label when config.toml has external changes that need user review"
      )
    }
    static var configSyncBadgeFailed: String {
      string(
        "preferences-advanced.config-sync-badge-failed",
        defaultValue: "Failed",
        comment: "Badge label when config.toml sync failed"
      )
    }
    static var configSyncIdleDescription: String {
      string(
        "preferences-advanced.config-sync-idle-description",
        defaultValue: "Current settings will sync to config.toml automatically.",
        comment: "Config sync row description before the first sync result is available"
      )
    }
    static var configSyncQueuedDescription: String {
      string(
        "preferences-advanced.config-sync-queued-description",
        defaultValue: "Sync queued. Rockshot will update config.toml shortly.",
        comment: "Config sync row description when sync is queued"
      )
    }
    static var configSyncWritingDescription: String {
      string(
        "preferences-advanced.config-sync-writing-description",
        defaultValue: "Writing current settings to config.toml.",
        comment: "Config sync row description while sync is writing config.toml"
      )
    }
    static func configSyncUpToDateDescription(_ time: String) -> String {
      format(
        "preferences-advanced.config-sync-up-to-date-description",
        defaultValue: "config.toml already matches current settings. Last checked at %@.",
        comment: "Config sync row description when config.toml was already current. %@ is a localized time.",
        time
      )
    }

    static func configSyncSyncedDescription(_ time: String) -> String {
      format(
        "preferences-advanced.config-sync-synced-description",
        defaultValue: "config.toml updated from current settings at %@.",
        comment: "Config sync row description after config.toml is written. %@ is a localized time.",
        time
      )
    }

    static var configAccessWarningTitle: String {
      string(
        "preferences-advanced.config-access-warning-title",
        defaultValue: "Config folder access needed",
        comment: "Warning title when Rockshot has not been granted config folder access"
      )
    }
    static func configAccessWarningDescription(_ path: String) -> String {
      format(
        "preferences-advanced.config-access-warning-description",
        defaultValue: "Grant access to %@ once so Rockshot can create config.toml and apply direct edits on launch.",
        comment: "Warning description when config folder access is missing. %@ is the expected config directory path.",
        path
      )
    }

    static var grantConfigAccessButton: String {
      string(
        "preferences-advanced.grant-config-access-button",
        defaultValue: "Grant Access",
        comment: "Button title to grant config folder access"
      )
    }
    static var configAccessRequiredToast: String {
      string(
        "preferences-advanced.config-access-required-toast",
        defaultValue: "Grant config folder access first.",
        comment: "Toast shown when a config backup action requires folder access first"
      )
    }
    static var configAccessReady: String {
      string(
        "preferences-advanced.config-access-ready",
        defaultValue: "config.toml is ready.",
        comment: "Toast shown after config folder access is granted"
      )
    }
    static var exportSucceeded: String {
      string(
        "preferences-advanced.export-succeeded",
        defaultValue: "Config backup exported.",
        comment: "Toast shown after config export succeeds"
      )
    }
    static var openConfigSucceeded: String {
      string(
        "preferences-advanced.open-config-succeeded",
        defaultValue: "config.toml opened.",
        comment: "Toast shown after config.toml is opened"
      )
    }
    static var configSyncNeedsConfirmation: String {
      string(
        "preferences-advanced.config-sync-needs-confirmation",
        defaultValue: "config.toml has external changes.",
        comment: "Toast shown when Rockshot needs confirmation before replacing externally changed config.toml"
      )
    }
    static var configSyncConfirmationTitle: String {
      string(
        "preferences-advanced.config-sync-confirmation-title",
        defaultValue: "Sync config.toml?",
        comment: "Confirmation alert title before replacing a config file with external changes"
      )
    }
    static var configSyncConfirmationMessage: String {
      string(
        "preferences-advanced.config-sync-confirmation-message",
        defaultValue: "config.toml no longer matches Rockshot settings and may have edits from outside the app. Syncing will replace it with current settings.",
        comment: "Confirmation alert message before replacing a config file with external changes"
      )
    }
    static var syncConfigConfirmButton: String {
      string(
        "preferences-advanced.sync-config-confirm-button",
        defaultValue: "Sync & Open",
        comment: "Confirmation button that replaces config.toml with current settings and opens it"
      )
    }
    static var openExistingConfigButton: String {
      string(
        "preferences-advanced.open-existing-config-button",
        defaultValue: "Open Existing",
        comment: "Confirmation button that opens config.toml without syncing current settings"
      )
    }
    static var importSucceeded: String {
      string(
        "preferences-advanced.import-succeeded",
        defaultValue: "Backup imported and config.toml replaced.",
        comment: "Toast shown after a backup import replaces the managed config file"
      )
    }
    static var restoreDefaultsSucceeded: String {
      string(
        "preferences-advanced.restore-defaults-succeeded",
        defaultValue: "Defaults restored.",
        comment: "Toast shown after settings are restored to defaults"
      )
    }
    static var operationFinished: String {
      string(
        "preferences-advanced.operation-finished",
        defaultValue: "Done.",
        comment: "Fallback toast when a config backup operation completes"
      )
    }
    static var openConfigUnavailable: String {
      string(
        "preferences-advanced.open-config-unavailable",
        defaultValue: "Could not open config.toml.",
        comment: "Open config file unavailable result message"
      )
    }
    static var exportPanelTitle: String {
      string(
        "preferences-advanced.export-panel-title",
        defaultValue: "Export Rockshot Config",
        comment: "Config export save panel title"
      )
    }
    static var importPanelTitle: String {
      string(
        "preferences-advanced.import-panel-title",
        defaultValue: "Import Rockshot Config",
        comment: "Config import open panel title"
      )
    }
    static var configDirectoryPanelTitle: String {
      string(
        "preferences-advanced.config-directory-panel-title",
        defaultValue: "Grant Config Folder Access",
        comment: "Config directory access panel title"
      )
    }
    static func configDirectoryPanelMessage(_ path: String) -> String {
      format(
        "preferences-advanced.config-directory-panel-message",
        defaultValue: "Grant access for %@. If the folder is missing, Rockshot will create it automatically.",
        comment: "Config directory access panel message. %@ is the suggested directory path.",
        path
      )
    }

    static var configDirectoryPanelPrompt: String {
      string(
        "preferences-advanced.config-directory-panel-prompt",
        defaultValue: "Grant Access",
        comment: "Config directory access panel confirmation button"
      )
    }
    static func configDirectoryPanelOnboardingMessage(_ path: String) -> String {
      format(
        "preferences-advanced.config-directory-panel-onboarding-message",
        defaultValue: "Grant access for %@. Rockshot will create config.toml there if it is missing.",
        comment: "Config directory access panel message from onboarding. %@ is the suggested directory path.",
        path
      )
    }

    static func configDirectoryMismatch(_ path: String) -> String {
      format(
        "preferences-advanced.config-directory-mismatch",
        defaultValue: "Choose %@ to keep Rockshot config in the default dotfiles location.",
        comment: "Config directory mismatch validation message. %@ is the expected directory path.",
        path
      )
    }

    static func exported(_ path: String) -> String {
      format(
        "preferences-advanced.exported",
        defaultValue: "Exported config to %@",
        comment: "Config export success message",
        path
      )
    }

    static var exportFailed: String {
      string(
        "preferences-advanced.export-failed",
        defaultValue: "Config export failed.",
        comment: "Config export failure message"
      )
    }
    static var importFailed: String {
      string(
        "preferences-advanced.import-failed",
        defaultValue: "Config import failed.",
        comment: "Config import failure message"
      )
    }
    static var restoreDefaultsFailed: String {
      string(
        "preferences-advanced.restore-defaults-failed",
        defaultValue: "Could not restore defaults.",
        comment: "Config restore defaults failure message"
      )
    }
    static var restoreDefaultsConfirmationTitle: String {
      string(
        "preferences-advanced.restore-defaults-confirmation-title",
        defaultValue: "Restore default settings?",
        comment: "Restore defaults confirmation alert title"
      )
    }
    static var restoreDefaultsConfirmationMessage: String {
      string(
        "preferences-advanced.restore-defaults-confirmation-message",
        defaultValue: "If you confirm, Rockshot will replace config.toml with default values, reset app settings, and clear cloud credentials. Saved captures are not deleted.",
        comment: "Restore defaults confirmation alert message"
      )
    }
    static func importFailedWithErrors(_ count: Int) -> String {
      format(
        "preferences-advanced.import-failed-with-errors",
        defaultValue: "Config import failed with %d error(s).",
        comment: "Config import validation error summary",
        count
      )
    }

    static func imported(_ count: Int) -> String {
      format(
        "preferences-advanced.imported",
        defaultValue: "Imported %d config setting(s).",
        comment: "Config import success summary",
        count
      )
    }

    static func importedWithWarnings(_ count: Int, _ warningCount: Int) -> String {
      format(
        "preferences-advanced.imported-with-warnings",
        defaultValue: "Imported %d config setting(s) with %d warning(s).",
        comment: "Config import success with warnings summary",
        count,
        warningCount
      )
    }
  }

  enum Actions {
    static var captureArea: String {
      string(
        "action.capture-area",
        defaultValue: "Capture Area",
        comment: "Action title for area screenshot capture"
      )
    }
    static var captureRepeatArea: String {
      string(
        "action.capture-repeat-area",
        defaultValue: "Repeat Area Screenshot",
        comment: "Action title for repeating the last area screenshot"
      )
    }
    static var captureDelayed: String {
      string(
        "action.capture-delayed",
        defaultValue: "Delayed Capture",
        comment: "Action title for capturing an area after a countdown"
      )
    }
    static var captureDelayedFullscreen: String {
      string(
        "action.capture-delayed-fullscreen",
        defaultValue: "Delayed Fullscreen",
        comment: "Action title for capturing the full screen after a countdown"
      )
    }
    static var captureAreaAnnotate: String {
      string(
        "action.capture-area-annotate",
        defaultValue: "Capture Markup",
        comment: "Action title for the inline capture markup flow"
      )
    }
    static var capturePin: String {
      string(
        "action.capture-pin",
        defaultValue: "Capture & Pin",
        comment: "Action title for capturing a region and pinning it directly to the desktop"
      )
    }
    static var pinClipboard: String {
      string(
        "action.pin-clipboard",
        defaultValue: "Pin from Clipboard",
        comment: "Action title for pinning clipboard image, color, or text directly to the desktop"
      )
    }
    static var captureFullscreen: String {
      string(
        "action.capture-fullscreen",
        defaultValue: "Capture Fullscreen",
        comment: "Action title for fullscreen screenshot capture"
      )
    }
    static var captureActiveWindow: String {
      string(
        "action.capture-active-window",
        defaultValue: "Capture Active Window",
        comment: "Action title for instant active-window screenshot capture"
      )
    }
    static var scrollingCapture: String {
      string(
        "action.scrolling-capture",
        defaultValue: "Scrolling Capture",
        comment: "Action title for scrolling screenshot capture"
      )
    }
    static var captureTextOCR: String {
      string(
        "action.capture-text-ocr",
        defaultValue: "Capture Text (OCR)",
        comment: "Action title for OCR capture"
      )
    }
    static var captureSmartElement: String {
      string(
        "action.capture-smart-element",
        defaultValue: "Smart Element Capture",
        comment: "Action title for smart element capture"
      )
    }
    static var captureSubject: String {
      string(
        "action.capture-subject",
        defaultValue: "Capture Subject",
        comment: "Action title for subject cutout capture"
      )
    }
    static var pickColor: String {
      string(
        "action.pick-color",
        defaultValue: "Pick Color",
        comment: "Action title for picking a color from the screen and copying its hex value"
      )
    }
    static var measureScreen: String {
      string(
        "action.measure-screen",
        defaultValue: "Measure Screen",
        comment: "Action title for the screen ruler that measures distances and sizes on screen"
      )
    }
    static var recordVideo: String {
      string(
        "action.record-video",
        defaultValue: "Record Video",
        comment: "Action title for video recording shortcut"
      )
    }
    static var pauseResumeRecording: String {
      string(
        "action.pause-resume-recording",
        defaultValue: "Pause/Resume Recording",
        comment: "Action title for the optional pause/resume recording shortcut"
      )
    }
    static var togglePenRecording: String {
      string(
        "action.toggle-pen-recording",
        defaultValue: "Toggle Pen/Annotations",
        comment: "Action title for toggling drawing/annotations overlay"
      )
    }
    static var restartRecording: String {
      string(
        "action.restart-recording",
        defaultValue: "Re-record / Restart",
        comment: "Action title for restarting the recording session"
      )
    }
    static var deleteRecording: String {
      string(
        "action.delete-recording",
        defaultValue: "Delete / Cancel",
        comment: "Action title for cancelling and deleting the active recording"
      )
    }
    static var openAnnotate: String {
      string(
        "action.open-annotate",
        defaultValue: "Open Editor",
        comment: "Action title for opening editor"
      )
    }
    static var openVideoEditor: String {
      string(
        "action.open-video-editor",
        defaultValue: "Open Video Editor",
        comment: "Action title for opening the video editor"
      )
    }
    static var cloudUploads: String {
      string(
        "action.cloud-uploads",
        defaultValue: "Cloud Uploads",
        comment: "Action title for opening cloud uploads"
      )
    }
    static var showShortcutList: String {
      string(
        "action.show-shortcut-list",
        defaultValue: "Show Shortcut List",
        comment: "Action title for showing shortcut list"
      )
    }
    static var showQuickAccessOverlay: String {
      string(
        "action.show-quick-access-overlay",
        defaultValue: "Show Floating Preview",
        comment: "Action title for showing the floating preview card after capture"
      )
    }
    static var openHistory: String {
      string(
        "action.open-history",
        defaultValue: "Open History",
        comment: "Action title for opening capture history"
      )
    }
  }

  enum Menu {
    static var releaseNotes: String {
      string(
        "menu.release-notes",
        defaultValue: "Release Notes…",
        comment: "Status bar menu item title for viewing version release notes"
      )
    }

    static var releaseNotesUpdateAvailable: String {
      string(
        "menu.release-notes-update-available",
        defaultValue: "Update Available · View Release Notes…",
        comment: "Status bar menu item title when a newer version is available"
      )
    }

    static func delayedCapture(_ seconds: Int) -> String {
      format(
        "menu.delayed-capture",
        defaultValue: "Delayed Capture (%ds)",
        comment: "Status bar menu item title for Delayed Capture. %d is the countdown length in seconds.",
        seconds
      )
    }

    static func delayedFullscreenCapture(_ seconds: Int) -> String {
      format(
        "menu.delayed-fullscreen-capture",
        defaultValue: "Delayed Fullscreen (%ds)",
        comment: "Status bar menu item title for Delayed Fullscreen. %d is the countdown length in seconds.",
        seconds
      )
    }

    static func stopRecording(_ duration: String) -> String {
      format(
        "menu.stop-recording",
        defaultValue: "Stop Recording (%@)",
        comment: "Status bar menu item title while recording. %@ is the formatted recording duration.",
        duration
      )
    }

    static var recordScreen: String {
      string(
        "menu.record-screen",
        defaultValue: "Record Screen",
        comment: "Status bar menu item title for screen recording"
      )
    }
    static var editVideo: String {
      string(
        "menu.edit-video",
        defaultValue: "Edit Video...",
        comment: "Status bar menu item title for opening the video editor"
      )
    }
    static var keyboardShortcuts: String {
      string(
        "menu.keyboard-shortcuts",
        defaultValue: "Keyboard Shortcuts",
        comment: "Status bar menu item title for shortcut list"
      )
    }
    static var grantPermission: String {
      string(
        "menu.grant-permission",
        defaultValue: "Grant Permission...",
        comment: "Status bar menu item title to request missing permissions"
      )
    }
    static var checkForUpdates: String {
      string(
        "menu.check-for-updates",
        defaultValue: "Check for Updates...",
        comment: "Status bar menu item title for update checking"
      )
    }
    static var preferences: String {
      string(
        "menu.preferences",
        defaultValue: "Preferences...",
        comment: "Status bar menu item title for opening preferences"
      )
    }
    static var quitRockshot: String {
      string(
        "menu.quit-rockshot",
        defaultValue: "Quit Rockshot",
        comment: "Status bar menu item title for quitting the app"
      )
    }
  }

  enum Combine {
    static var mode: String { string("combine.mode", defaultValue: "Combine mode", comment: "Label for combine mode picker") }
    static var autoStitch: String {
      string(
        "combine.auto-stitch",
        defaultValue: "Auto Stitch",
        comment: "Automatic image stitching mode"
      )
    }
    static var freeCanvas: String {
      string(
        "combine.free-canvas",
        defaultValue: "Free Canvas",
        comment: "Free image arrangement mode"
      )
    }
    static var spacing: String { string("combine.spacing", defaultValue: "Spacing", comment: "Combine spacing section title") }
    static var imageGap: String { string("combine.image-gap", defaultValue: "Image Gap", comment: "Gap between combined images") }

    static var open: String { string("combine.open", defaultValue: "Combine Images", comment: "Open combine images action") }
    static var pickerTitle: String {
      string(
        "combine.picker-title",
        defaultValue: "Choose Images to Combine",
        comment: "Combine image picker title"
      )
    }
    static var pickerMessage: String {
      string(
        "combine.picker-message",
        defaultValue: "Select two or more images.",
        comment: "Combine image picker message"
      )
    }
    static var pickerConfirm: String {
      string(
        "combine.picker-confirm",
        defaultValue: "Combine",
        comment: "Combine image picker confirmation"
      )
    }
    static var saveTitle: String {
      string(
        "combine.save-title",
        defaultValue: "Save Combined Image",
        comment: "Combine save dialog title"
      )
    }
    static var saveMessage: String {
      string(
        "combine.save-message",
        defaultValue: "Choose how to export the stitched result.",
        comment: "Combine save dialog message"
      )
    }
    static var saveToFile: String {
      string(
        "combine.save-to-file",
        defaultValue: "Save to File…",
        comment: "Save combined image to file"
      )
    }
    static var copyToClipboard: String {
      string(
        "combine.copy-to-clipboard",
        defaultValue: "Copy to Clipboard",
        comment: "Copy combined image to clipboard"
      )
    }
  }

  enum Common {
    static var next: String {
      string(
        "common.next",
        defaultValue: "Next",
        comment: "Primary next action button title"
      )
    }
    static var continueAction: String {
      string(
        "common.continue",
        defaultValue: "Continue",
        comment: "Generic continue button title"
      )
    }
    static var close: String {
      string(
        "common.close",
        defaultValue: "Close",
        comment: "Generic close button title"
      )
    }
    static var off: String {
      string(
        "common.off",
        defaultValue: "Off",
        comment: "Label shown when a shortcut or feature is turned off"
      )
    }
    static var preferences: String {
      string(
        "common.preferences",
        defaultValue: "Preferences",
        comment: "Generic label for preferences without an ellipsis"
      )
    }
    static var width: String {
      string(
        "common.width",
        defaultValue: "Width",
        comment: "Generic label for width"
      )
    }
    static var height: String {
      string(
        "common.height",
        defaultValue: "Height",
        comment: "Generic label for height"
      )
    }
    static var on: String {
      string(
        "common.on",
        defaultValue: "On",
        comment: "Label shown when a shortcut or feature is turned on"
      )
    }
    static var display: String {
      string(
        "common.display",
        defaultValue: "Display",
        comment: "Generic label for display settings or options"
      )
    }
    static var cancel: String {
      string(
        "common.cancel",
        defaultValue: "Cancel",
        comment: "Generic cancel button title"
      )
    }
    static var ok: String {
      string(
        "common.ok",
        defaultValue: "OK",
        comment: "Generic confirmation button title"
      )
    }
    static var notGranted: String {
      string(
        "common.not-granted",
        defaultValue: "Not Granted",
        comment: "Status label shown when a permission or access has not been granted"
      )
    }
    static var openSettings: String {
      string(
        "common.open-settings",
        defaultValue: "Open Settings",
        comment: "Generic button title to open System Settings"
      )
    }
    static var refresh: String {
      string(
        "common.refresh",
        defaultValue: "Refresh",
        comment: "Generic refresh button title"
      )
    }
    static var disable: String {
      string(
        "common.disable",
        defaultValue: "Disable",
        comment: "Generic destructive disable button title"
      )
    }
    static var openSystemSettings: String {
      string(
        "common.open-system-settings",
        defaultValue: "Open System Settings",
        comment: "Generic button title to open System Settings"
      )
    }
    static var resetToDefault: String {
      string(
        "common.reset-to-default",
        defaultValue: "Reset to Default",
        comment: "Generic button title to reset a setting to its default value"
      )
    }
    static var importAction: String {
      string(
        "common.import",
        defaultValue: "Import",
        comment: "Generic import button title"
      )
    }
    static var exportAction: String {
      string(
        "common.export",
        defaultValue: "Export",
        comment: "Generic export button title"
      )
    }
    static var share: String {
      string(
        "common.share",
        defaultValue: "Share",
        comment: "Generic share button title"
      )
    }
    static var saveAs: String {
      string(
        "common.save-as",
        defaultValue: "Save as...",
        comment: "Generic save as button title"
      )
    }
    static var save: String {
      string(
        "common.save",
        defaultValue: "Save",
        comment: "Generic save button title"
      )
    }
    static var none: String {
      string(
        "common.none",
        defaultValue: "None",
        comment: "Generic none option label"
      )
    }
    static var more: String {
      string(
        "common.more",
        defaultValue: "More",
        comment: "Generic more button title"
      )
    }
    static var reset: String {
      string(
        "common.reset",
        defaultValue: "Reset",
        comment: "Generic reset button title"
      )
    }
    static var done: String {
      string(
        "common.done",
        defaultValue: "Done",
        comment: "Generic done button title"
      )
    }
    static var apply: String {
      string(
        "common.apply",
        defaultValue: "Apply",
        comment: "Generic apply button title"
      )
    }
    static var deleteAction: String {
      string(
        "common.delete",
        defaultValue: "Delete",
        comment: "Generic delete button title"
      )
    }
    static var delete: String { deleteAction }
    static var overwrite: String {
      string(
        "common.overwrite",
        defaultValue: "Overwrite",
        comment: "Generic overwrite button title"
      )
    }
    static var undo: String {
      string(
        "common.undo",
        defaultValue: "Undo",
        comment: "Generic undo button title"
      )
    }
    static var redo: String {
      string(
        "common.redo",
        defaultValue: "Redo",
        comment: "Generic redo button title"
      )
    }
    static var copyToClipboard: String {
      string(
        "common.copy-to-clipboard",
        defaultValue: "Copy to Clipboard",
        comment: "Generic copy to clipboard button title"
      )
    }
    static var copiedToClipboard: String {
      string(
        "common.copied-to-clipboard",
        defaultValue: "Copied to clipboard",
        comment: "Generic toast shown after copying content to the clipboard"
      )
    }
    static var copy: String {
      string(
        "common.copy",
        defaultValue: "Copy",
        comment: "Generic copy button title"
      )
    }
    static var edit: String {
      string(
        "common.edit",
        defaultValue: "Edit",
        comment: "Generic edit button title"
      )
    }
    static var open: String {
      string(
        "common.open",
        defaultValue: "Open",
        comment: "Generic open button title"
      )
    }
    static var restore: String {
      string(
        "common.restore",
        defaultValue: "Restore",
        comment: "Generic restore button title"
      )
    }
    static var openInFinder: String {
      string(
        "common.open-in-finder",
        defaultValue: "Open in Finder",
        comment: "Generic button or tooltip title for opening a file in Finder"
      )
    }
    static var moveToTrash: String {
      string(
        "common.move-to-trash",
        defaultValue: "Move to Trash",
        comment: "Generic destructive action title for moving a file to the system Trash"
      )
    }
    static var renameFile: String {
      string(
        "common.rename-file",
        defaultValue: "Rename file",
        comment: "Generic tooltip or label for renaming a file"
      )
    }
    static var preview: String {
      string(
        "common.preview",
        defaultValue: "Preview",
        comment: "Generic preview section title"
      )
    }
    static var file: String {
      string(
        "common.file",
        defaultValue: "File",
        comment: "Generic file section title"
      )
    }
    static var name: String {
      string(
        "common.name",
        defaultValue: "Name",
        comment: "Generic name field label"
      )
    }
    static var path: String {
      string(
        "common.path",
        defaultValue: "Path",
        comment: "Generic path field label"
      )
    }
    static var size: String {
      string(
        "common.size",
        defaultValue: "Size",
        comment: "Generic size field label"
      )
    }
    static var scale: String {
      string(
        "common.scale",
        defaultValue: "Scale",
        comment: "Generic scale field label"
      )
    }
    static var format: String {
      string(
        "common.format",
        defaultValue: "Format",
        comment: "Generic format field label"
      )
    }
    static var resolution: String {
      string(
        "common.resolution",
        defaultValue: "Resolution",
        comment: "Generic resolution field label"
      )
    }
    static var aspectRatio: String {
      string(
        "common.aspect-ratio",
        defaultValue: "Aspect Ratio",
        comment: "Generic aspect ratio field label"
      )
    }
    static var duration: String {
      string(
        "common.duration",
        defaultValue: "Duration",
        comment: "Generic duration field label"
      )
    }
    static var created: String {
      string(
        "common.created",
        defaultValue: "Created",
        comment: "Generic created date field label"
      )
    }
    static var modified: String {
      string(
        "common.modified",
        defaultValue: "Modified",
        comment: "Generic modified date field label"
      )
    }
    static var status: String {
      string(
        "common.status",
        defaultValue: "Status",
        comment: "Generic status field label"
      )
    }
    static var currentSize: String {
      string(
        "common.current-size",
        defaultValue: "Current Size",
        comment: "Generic current file size label"
      )
    }
    static var estimated: String {
      string(
        "common.estimated",
        defaultValue: "Estimated",
        comment: "Generic estimated value label"
      )
    }
    static var estimatedSize: String {
      string(
        "common.estimated-size",
        defaultValue: "Estimated Size",
        comment: "Generic estimated file size label"
      )
    }
    static var quality: String {
      string(
        "common.quality",
        defaultValue: "Quality",
        comment: "Generic quality section title"
      )
    }
    static var dimensions: String {
      string(
        "common.dimensions",
        defaultValue: "Dimensions",
        comment: "Generic dimensions section title"
      )
    }
    static var audio: String {
      string(
        "common.audio",
        defaultValue: "Audio",
        comment: "Generic audio section title"
      )
    }
    static var video: String {
      string(
        "common.video",
        defaultValue: "Video",
        comment: "Generic video section title"
      )
    }
    static var background: String {
      string(
        "common.background",
        defaultValue: "Background",
        comment: "Generic background section title"
      )
    }
    static var colors: String {
      string(
        "common.colors",
        defaultValue: "Colors",
        comment: "Generic colors section title"
      )
    }
    static var gradients: String {
      string(
        "common.gradients",
        defaultValue: "Gradients",
        comment: "Generic gradients section title"
      )
    }
    static var wallpapers: String {
      string(
        "common.wallpapers",
        defaultValue: "Wallpapers",
        comment: "Generic wallpapers section title"
      )
    }
    static var padding: String {
      string(
        "common.padding",
        defaultValue: "Padding",
        comment: "Generic padding setting label"
      )
    }
    static var inset: String {
      string(
        "common.inset",
        defaultValue: "Inset",
        comment: "Generic inset setting label"
      )
    }
    static var shadow: String {
      string(
        "common.shadow",
        defaultValue: "Shadow",
        comment: "Generic shadow setting label"
      )
    }
    static var corners: String {
      string(
        "common.corners",
        defaultValue: "Corners",
        comment: "Generic corners setting label"
      )
    }
    static var rotation: String {
      string(
        "common.rotation",
        defaultValue: "Rotation",
        comment: "Generic rotation section title"
      )
    }
    static var perspective: String {
      string(
        "common.perspective",
        defaultValue: "Perspective",
        comment: "Generic perspective section title"
      )
    }
    static var style: String {
      string(
        "common.style",
        defaultValue: "Style",
        comment: "Generic style setting label"
      )
    }
    static var fill: String {
      string(
        "common.fill",
        defaultValue: "Fill",
        comment: "Generic fill setting label"
      )
    }
    static var text: String {
      string(
        "common.text",
        defaultValue: "Text",
        comment: "Generic text label"
      )
    }
    static var color: String {
      string(
        "common.color",
        defaultValue: "Color",
        comment: "Generic color label"
      )
    }
    static var stroke: String {
      string(
        "common.stroke",
        defaultValue: "Stroke",
        comment: "Generic stroke setting label"
      )
    }
    static var solid: String {
      string(
        "common.solid",
        defaultValue: "Solid",
        comment: "Generic solid color label"
      )
    }
    static var free: String {
      string(
        "common.free",
        defaultValue: "Free",
        comment: "Generic free-form option label"
      )
    }
    static var dates: String {
      string(
        "common.dates",
        defaultValue: "Dates",
        comment: "Generic dates section title"
      )
    }
    static var low: String {
      string(
        "common.low",
        defaultValue: "Low",
        comment: "Generic low option label"
      )
    }
    static var medium: String {
      string(
        "common.medium",
        defaultValue: "Medium",
        comment: "Generic medium option label"
      )
    }
    static var high: String {
      string(
        "common.high",
        defaultValue: "High",
        comment: "Generic high option label"
      )
    }
    static var original: String {
      string(
        "common.original",
        defaultValue: "Original",
        comment: "Generic original option label"
      )
    }
    static var favorite: String {
      string(
        "common.favorite",
        defaultValue: "Favorite",
        comment: "Generic favorite section title"
      )
    }
    static var dragColorsHere: String {
      string(
        "common.drag-colors-here",
        defaultValue: "Drag colors here",
        comment: "Instruction shown in color favorite drop zones"
      )
    }
    static var custom: String {
      string(
        "common.custom",
        defaultValue: "Custom",
        comment: "Generic custom option label"
      )
    }
    static var unsaved: String {
      string(
        "common.unsaved",
        defaultValue: "Unsaved",
        comment: "Generic unsaved status label"
      )
    }
    static var active: String {
      string(
        "common.active",
        defaultValue: "Active",
        comment: "Generic active status label"
      )
    }
    static var ready: String {
      string(
        "common.ready",
        defaultValue: "Ready",
        comment: "Generic ready status label"
      )
    }
    static var enabled: String {
      string(
        "common.enabled",
        defaultValue: "Enabled",
        comment: "Generic enabled state label"
      )
    }
    static var disabled: String {
      string(
        "common.disabled",
        defaultValue: "Disabled",
        comment: "Generic disabled state label"
      )
    }
    static var options: String {
      string(
        "common.options",
        defaultValue: "Options",
        comment: "Generic options menu title"
      )
    }
    static func withShortcut(_ title: String, _ shortcut: String) -> String {
      L10n.format(
        "common.with-shortcut",
        defaultValue: "%@ (%@)",
        comment: "Generic label that appends a keyboard shortcut hint to a title. First %@ is the title, second %@ is the shortcut.",
        title,
        shortcut
      )
    }
  }

  enum CaptureKind {
    static var screenshot: String {
      string(
        "capture-kind.screenshot",
        defaultValue: "Screenshot",
        comment: "Generic label for screenshot capture type"
      )
    }
    static var recording: String {
      string(
        "capture-kind.recording",
        defaultValue: "Recording",
        comment: "Generic label for recording capture type"
      )
    }
  }

  enum Appearance {
    static var system: String {
      string(
        "appearance.system",
        defaultValue: "System",
        comment: "Appearance mode label"
      )
    }
    static var light: String {
      string(
        "appearance.light",
        defaultValue: "Light",
        comment: "Appearance mode label"
      )
    }
    static var dark: String {
      string(
        "appearance.dark",
        defaultValue: "Dark",
        comment: "Appearance mode label"
      )
    }
  }

  enum Splash {
    static var welcomeTitle: String {
      string(
        "splash.welcome-title",
        defaultValue: "Welcome to Rockshot",
        comment: "Splash screen welcome title"
      )
    }
    static var welcomeSubtitle: String {
      string(
        "splash.welcome-subtitle",
        defaultValue: "Screenshot & recording, simplified.",
        comment: "Splash screen welcome subtitle"
      )
    }
    static var pressEnter: String {
      string(
        "splash.press-enter",
        defaultValue: "Press Enter ↵",
        comment: "Hint shown on splash and onboarding completion to press Enter"
      )
    }
    static var doNotShowAgain: String {
      string(
        "splash.do-not-show-again",
        defaultValue: "Do not show again",
        comment: "Checkbox label on splash screen"
      )
    }
  }

  enum PermissionRow {
    static var required: String {
      string(
        "permission-row.required",
        defaultValue: "Required",
        comment: "Badge shown for required permissions"
      )
    }
    static var optional: String {
      string(
        "permission-row.optional",
        defaultValue: "Optional",
        comment: "Badge shown for optional permissions"
      )
    }
    static var granted: String {
      string(
        "permission-row.granted",
        defaultValue: "Granted",
        comment: "Status badge shown when a permission is granted"
      )
    }
  }

  enum Sponsor {
    static var recurringSupport: String {
      string(
        "sponsor.recurring-support",
        defaultValue: "Recurring support",
        comment: "Subtitle for GitHub Sponsors option"
      )
    }
    static var oneTimeTip: String {
      string(
        "sponsor.one-time-tip",
        defaultValue: "One-time tip",
        comment: "Subtitle for Ko-fi option"
      )
    }
    static var directSupport: String {
      string(
        "sponsor.direct-support",
        defaultValue: "Direct support",
        comment: "Subtitle for PayPal option"
      )
    }
  }

  enum Onboarding {
    static var welcomeHeadline: String {
      string(
        "onboarding.welcome.headline",
        defaultValue: "Meet Rockshot.",
        comment: "Large headline on the welcome bloom screen that opens onboarding"
      )
    }
    static var welcomeSubtitle: String {
      string(
        "onboarding.welcome.subtitle",
        defaultValue: "A powerful screenshot & screen recording app for macOS",
        comment: "Welcome onboarding subtitle"
      )
    }
    static var welcomeFeatureCapture: String {
      string(
        "onboarding.welcome.feature-capture",
        defaultValue: "Capture area or fullscreen screenshots",
        comment: "Welcome onboarding feature highlight"
      )
    }
    static var welcomeFeatureRecord: String {
      string(
        "onboarding.welcome.feature-record",
        defaultValue: "Record screen with audio",
        comment: "Welcome onboarding feature highlight"
      )
    }
    static var welcomeFeatureAnnotate: String {
      string(
        "onboarding.welcome.feature-annotate",
        defaultValue: "Annotate and edit captures",
        comment: "Welcome onboarding feature highlight"
      )
    }
    static var letsDoIt: String {
      string(
        "onboarding.welcome.cta",
        defaultValue: "Let's do it!",
        comment: "Primary call to action on onboarding welcome screen"
      )
    }
    static var languageTitle: String {
      string(
        "onboarding.language.title",
        defaultValue: "Choose your language",
        comment: "Onboarding language step title"
      )
    }
    static var languageSubtitle: String {
      string(
        "onboarding.language.subtitle",
        defaultValue: "Rockshot can follow your Mac or preview a specific app language during setup.",
        comment: "Onboarding language step subtitle"
      )
    }
    static var languageAutoTitle: String {
      string(
        "onboarding.language.auto-title",
        defaultValue: "Auto",
        comment: "Auto language option title shown during onboarding"
      )
    }
    static func languageAutoDescription(_ languageName: String) -> String {
      format(
        "onboarding.language.auto-description",
        defaultValue: "Follow macOS. Currently %@.",
        comment: "Description for the onboarding auto language option. %@ is the resolved language display name.",
        languageName
      )
    }

    static var languageApplyLater: String {
      string(
        "onboarding.language.apply-later",
        defaultValue: "Continue and Apply on Finish",
        comment: "Primary button title when onboarding language changes will be applied after completing onboarding"
      )
    }
    static var languagePreferencesHint: String {
      string(
        "onboarding.language.preferences-hint",
        defaultValue: "You can change this anytime in Preferences -> General.",
        comment: "Hint shown below the onboarding language picker"
      )
    }

    static var permissionsTitle: String {
      string(
        "onboarding.permissions.title",
        defaultValue: "Grant Permissions",
        comment: "Onboarding permissions step title"
      )
    }
    static var permissionsSubtitle: String {
      string(
        "onboarding.permissions.subtitle",
        defaultValue: "Rockshot needs permissions for capture, audio, notifications, and save location.",
        comment: "Onboarding permissions step subtitle"
      )
    }
    static var screenRecording: String {
      string(
        "onboarding.permissions.screen-recording",
        defaultValue: "Screen Recording",
        comment: "Screen recording permission label"
      )
    }
    static var saveFolder: String {
      string(
        "onboarding.permissions.save-folder",
        defaultValue: "Save Folder",
        comment: "Save folder permission label"
      )
    }
    static var microphone: String {
      string(
        "onboarding.permissions.microphone",
        defaultValue: "Microphone",
        comment: "Microphone permission label"
      )
    }
    static var accessibility: String {
      string(
        "onboarding.permissions.accessibility",
        defaultValue: "Accessibility",
        comment: "Accessibility permission label"
      )
    }
    static var requiredForCaptures: String {
      string(
        "onboarding.permissions.required-for-captures",
        defaultValue: "Required for screenshots and recordings",
        comment: "Permission description for required capture-related permissions"
      )
    }
    static var optionalForVoiceRecording: String {
      string(
        "onboarding.permissions.optional-voice-recording",
        defaultValue: "Optional for voice recording",
        comment: "Permission description for microphone access"
      )
    }
    static var optionalForGlobalShortcuts: String {
      string(
        "onboarding.permissions.optional-global-shortcuts",
        defaultValue: "Optional for global shortcuts",
        comment: "Permission description for accessibility access"
      )
    }
    static var notifications: String {
      string(
        "onboarding.permissions.notifications",
        defaultValue: "Notifications",
        comment: "Notifications permission label"
      )
    }
    static var optionalForNotifications: String {
      string(
        "onboarding.permissions.optional-notifications",
        defaultValue: "Optional for OCR results and capture alerts",
        comment: "Permission description for notification access"
      )
    }
    static var turnedOff: String {
      string(
        "onboarding.permissions.turned-off",
        defaultValue: "Turned Off",
        comment: "Badge shown when notifications are switched off for Rockshot in System Settings"
      )
    }
    static var grantAccess: String {
      string(
        "onboarding.permissions.grant-access",
        defaultValue: "Grant Access",
        comment: "Button title to grant permission or folder access"
      )
    }
    static var refreshStatus: String {
      string(
        "onboarding.permissions.refresh-status",
        defaultValue: "Refresh Status",
        comment: "Button title to refresh permission or identity status"
      )
    }
    static var unavailable: String {
      string(
        "onboarding.permissions.unavailable",
        defaultValue: "Unavailable",
        comment: "Badge shown when permission is unavailable due to app identity state"
      )
    }
    static var buildIdentityNeedsAttention: String {
      string(
        "onboarding.permissions.identity-attention",
        defaultValue: "Build Identity Needs Attention",
        comment: "Warning title when app identity health issues block permission usage"
      )
    }
    static var chooseFolderMessage: String {
      string(
        "onboarding.permissions.choose-folder-message",
        defaultValue: "Choose a folder for Rockshot captures (default: Desktop/Rockshot)",
        comment: "Open panel message for selecting export directory during onboarding"
      )
    }
    static var screenRecordingIdentityBlocked: String {
      string(
        "onboarding.permissions.identity-blocked-description",
        defaultValue: "Granted in System Settings, but this build cannot use the permission until the identity issues below are fixed.",
        comment: "Description shown when screen recording permission exists but app identity prevents using it"
      )
    }

    static var configAccessTitle: String {
      string(
        "onboarding.config-access.title",
        defaultValue: "Set Up config.toml",
        comment: "Onboarding config access step title"
      )
    }
    static var configAccessSubtitle: String {
      string(
        "onboarding.config-access.subtitle",
        defaultValue: "Rockshot uses a TOML file for portable settings, backups, and dotfile workflows.",
        comment: "Onboarding config access step subtitle"
      )
    }
    static var configAccessFolderTitle: String {
      string(
        "onboarding.config-access.folder-title",
        defaultValue: "Config Folder",
        comment: "Onboarding config access permission row title"
      )
    }
    static var configAccessFolderCardDescription: String {
      string(
        "onboarding.config-access.folder-card-description",
        defaultValue: "Required for config.toml",
        comment: "Short permission row description for config folder access"
      )
    }
    static var configAccessFolderDescription: String {
      string(
        "onboarding.config-access.folder-description",
        defaultValue: "Grant access once. Rockshot will create config.toml if needed and apply valid direct edits on launch.",
        comment: "Onboarding config access description"
      )
    }
    static var configAccessPrivacyNote: String {
      string(
        "onboarding.config-access.privacy-note",
        defaultValue: "This only grants Rockshot access to its config folder. It does not import secrets or scan your files.",
        comment: "Privacy note on onboarding config access step"
      )
    }
    static var configAccessReady: String {
      string(
        "onboarding.config-access.ready",
        defaultValue: "config.toml is ready.",
        comment: "Success message after config folder access is granted"
      )
    }
    static var configAccessLater: String {
      string(
        "onboarding.config-access.later",
        defaultValue: "Later",
        comment: "Secondary action to skip config access setup for now"
      )
    }

    static var shortcutsTitle: String {
      string(
        "onboarding.shortcuts.title",
        defaultValue: "Set as default screenshot tool?",
        comment: "Onboarding shortcuts step title"
      )
    }
    static var shortcutsSubtitle: String {
      string(
        "onboarding.shortcuts.subtitle",
        defaultValue: "Assign system shortcuts to Rockshot for quick access.",
        comment: "Onboarding shortcuts step subtitle"
      )
    }
    static var recordingSection: String {
      string(
        "onboarding.shortcuts.section-recording",
        defaultValue: "Recording",
        comment: "Shortcut group title in onboarding"
      )
    }
    static var toolsSection: String {
      string(
        "onboarding.shortcuts.section-tools",
        defaultValue: "Tools",
        comment: "Shortcut group title in onboarding"
      )
    }
    static var resolveShortcutOverlap: String {
      string(
        "onboarding.shortcuts.resolve-overlap",
        defaultValue: "Resolve macOS shortcut overlap",
        comment: "Warning title when system screenshot shortcuts overlap with Rockshot shortcuts"
      )
    }
    static var openSettings: String {
      string(
        "onboarding.shortcuts.open-settings",
        defaultValue: "Open Settings →",
        comment: "Action hint to open system settings"
      )
    }
    static var guideStep1: String {
      string(
        "onboarding.shortcuts.guide-step-1",
        defaultValue: "Open System Settings → Keyboard → Keyboard Shortcuts",
        comment: "Step 1 in onboarding shortcut conflict resolution guide"
      )
    }
    static var guideStep2: String {
      string(
        "onboarding.shortcuts.guide-step-2",
        defaultValue: "Select Screenshots from the sidebar",
        comment: "Step 2 in onboarding shortcut conflict resolution guide"
      )
    }
    static var guideStep3: String {
      string(
        "onboarding.shortcuts.guide-step-3",
        defaultValue: "Uncheck the macOS screenshot shortcuts that overlap with the Rockshot shortcuts you want to keep on",
        comment: "Step 3 in onboarding shortcut conflict resolution guide"
      )
    }
    static var noConflictDetected: String {
      string(
        "onboarding.shortcuts.no-conflict",
        defaultValue: "No overlapping macOS screenshot shortcuts detected — ready to go!",
        comment: "Success message when no system shortcut conflict exists"
      )
    }
    static var customizeHint: String {
      string(
        "onboarding.shortcuts.customize-hint",
        defaultValue: "You can customize or turn off shortcuts anytime in Preferences → Shortcuts.",
        comment: "Hint text below shortcut setup card"
      )
    }
    static var noThanks: String {
      string(
        "onboarding.shortcuts.no-thanks",
        defaultValue: "No, thanks",
        comment: "Secondary decline button on shortcut setup screen"
      )
    }
    static var enableShortcuts: String {
      string(
        "onboarding.shortcuts.enable",
        defaultValue: "Yes, enable shortcuts",
        comment: "Primary accept button on shortcut setup screen"
      )
    }

    static var diagnosticsTitle: String {
      string(
        "onboarding.diagnostics.title",
        defaultValue: "Help Us Improve",
        comment: "Diagnostics opt-in title"
      )
    }
    static var diagnosticsDescription: String {
      string(
        "onboarding.diagnostics.description",
        defaultValue: "Rockshot can collect anonymous diagnostic logs when something goes wrong. These logs help us find and fix bugs faster.",
        comment: "Diagnostics opt-in description"
      )
    }
    static var enableDiagnosticLogging: String {
      string(
        "onboarding.diagnostics.enable-crash-logging",
        defaultValue: "Enable Diagnostic Logging",
        comment: "Diagnostics toggle title"
      )
    }
    static var logsStoredLocally: String {
      string(
        "onboarding.diagnostics.logs-stored-locally",
        defaultValue: "Logs are stored locally on your device",
        comment: "Diagnostics toggle description"
      )
    }
    static var diagnosticsPrivacyNote: String {
      string(
        "onboarding.diagnostics.privacy-note",
        defaultValue: "No personal data is collected. Nothing is sent without your action.",
        comment: "Diagnostics opt-in privacy note"
      )
    }

    static var skipTitle: String {
      string(
        "onboarding.skip.title",
        defaultValue: "Skip remaining setup?",
        comment: "Skip onboarding confirmation title"
      )
    }
    static var skipDescription: String {
      string(
        "onboarding.skip.description",
        defaultValue: "All remaining settings will use their defaults. You can always change them later in Preferences.",
        comment: "Skip onboarding confirmation description"
      )
    }
    static var skipShortcutDefaults: String {
      string(
        "onboarding.skip.shortcut-defaults",
        defaultValue: "Keyboard shortcuts — system defaults",
        comment: "List item describing what will be skipped during onboarding"
      )
    }
    static var goBack: String {
      string(
        "onboarding.skip.go-back",
        defaultValue: "Go Back",
        comment: "Button title to return from skip onboarding confirmation"
      )
    }
    static var skipSetup: String {
      string(
        "onboarding.skip.skip-setup",
        defaultValue: "Skip Setup",
        comment: "Button title to confirm skipping onboarding setup"
      )
    }

    static var sponsorTitle: String {
      string(
        "onboarding.sponsor.title",
        defaultValue: "Sponsor the Author",
        comment: "Onboarding sponsor step title"
      )
    }
    static var sponsorDescription: String {
      string(
        "onboarding.sponsor.description",
        defaultValue: "Rockshot is now open-source. If it saves you time, consider supporting ongoing development.",
        comment: "Onboarding sponsor step description"
      )
    }
    static var sponsorOptionalNote: String {
      string(
        "onboarding.sponsor.optional-note",
        defaultValue: "Support is optional. Rockshot remains fully usable without sponsoring.",
        comment: "Note under sponsor options"
      )
    }

    static var completionTitle: String {
      string(
        "onboarding.completion.title",
        defaultValue: "You're all set!",
        comment: "Onboarding completion title"
      )
    }
    static var completionDescription: String {
      string(
        "onboarding.completion.description",
        defaultValue: "Rockshot is ready. Access it from the menu bar or use your keyboard shortcuts.",
        comment: "Onboarding completion description"
      )
    }
    static var menuBar: String {
      string(
        "onboarding.completion.menu-bar",
        defaultValue: "Menu Bar",
        comment: "Completion card title"
      )
    }
    static var menuBarHint: String {
      string(
        "onboarding.completion.menu-bar-hint",
        defaultValue: "Look for the camera icon in your menu bar",
        comment: "Completion card description"
      )
    }
    static var shortcutsHint: String {
      string(
        "onboarding.completion.shortcuts-hint",
        defaultValue: "Use ⇧⌘3, ⇧⌘4, ⇧⌘5 to capture anytime",
        comment: "Completion card description"
      )
    }
    static var preferencesHint: String {
      string(
        "onboarding.completion.preferences-hint",
        defaultValue: "Customize shortcuts, output format, and more",
        comment: "Completion card description"
      )
    }
    static var openPreferences: String {
      string(
        "onboarding.completion.open-preferences",
        defaultValue: "Open Preferences",
        comment: "Secondary action on onboarding completion screen"
      )
    }
    static var getStarted: String {
      string(
        "onboarding.completion.get-started",
        defaultValue: "Get Started",
        comment: "Primary action on onboarding completion screen"
      )
    }

    /// Action bar & hints
    static var actionSkip: String {
      string(
        "onboarding.action.skip",
        defaultValue: "Skip",
        comment: "Skip onboarding step action button"
      )
    }
    static var actionContinue: String {
      string(
        "onboarding.action.continue",
        defaultValue: "Continue",
        comment: "Continue onboarding step action button"
      )
    }
    static var actionFinish: String {
      string(
        "onboarding.action.finish",
        defaultValue: "Finish",
        comment: "Finish onboarding step action button"
      )
    }
    static var goBackHint: String {
      string(
        "onboarding.action.go-back-hint",
        defaultValue: "Go back a step",
        comment: "Escape key hint when navigation back is available"
      )
    }
    static var closeHint: String {
      string(
        "onboarding.action.close-hint",
        defaultValue: "Close onboarding",
        comment: "Escape key hint when at first step or closing onboarding"
      )
    }
    static var continueHint: String {
      string(
        "onboarding.action.continue-hint",
        defaultValue: "Click Continue to proceed",
        comment: "Hint arrow pointing to continue button when step completed"
      )
    }

    /// Chrome
    static var chromeCloseAccessibility: String {
      string(
        "onboarding.chrome.close-accessibility",
        defaultValue: "Close onboarding",
        comment: "Accessibility label for onboarding close button"
      )
    }
    static var chromeLanguageAutoSystem: String {
      string(
        "onboarding.chrome.language-auto-system",
        defaultValue: "Auto (System)",
        comment: "Onboarding header language menu system auto option"
      )
    }
    static var chromeLanguageAuto: String {
      string(
        "onboarding.chrome.language-auto",
        defaultValue: "Auto",
        comment: "Fallback short label for system auto language"
      )
    }
    static var chromeLanguageLabel: String {
      string(
        "onboarding.chrome.language-label",
        defaultValue: "Language",
        comment: "Fallback label for language selector pill"
      )
    }
    static func stepIndicator(_ current: Int, _ total: Int) -> String {
      format(
        "onboarding.step-indicator",
        defaultValue: "Step %d of %d",
        comment: "Step indicator in onboarding instruction panel",
        current,
        total
      )
    }

    static var demoOverline: String {
      string(
        "onboarding.demo.overline",
        defaultValue: "Interactive Preview · Click a step, press Space, or try on the right",
        comment: "Overline header for prompt card"
      )
    }
    static var demoTooltip: String {
      string(
        "onboarding.demo.tooltip",
        defaultValue: "Run simulation on mock stage",
        comment: "Tooltip for interactive simulation prompt card"
      )
    }

    /// Step 1: Capture
    static var stepCaptureShortTitle: String {
      string(
        "onboarding.step.capture.short-title",
        defaultValue: "Capture",
        comment: "Short title for Step 1 Capture"
      )
    }
    static var stepCaptureTitle: String {
      string(
        "onboarding.step.capture.title",
        defaultValue: "Screen Capture & Annotate",
        comment: "Title for Step 1 Capture"
      )
    }
    static var stepCaptureSubtitle: String {
      string(
        "onboarding.step.capture.subtitle",
        defaultValue: "Press ⇧⌘4 to freeze and select an area. Your capture instantly lands in a floating Quick Access card—ready to copy, save, or open in Annotate.",
        comment: "Subtitle narrative for Step 1 Capture"
      )
    }
    static var stepCaptureTip: String {
      string(
        "onboarding.step.capture.tip",
        defaultValue: "Clicking the Quick Access card directly opens the full vector Annotate window.",
        comment: "Tip footer for Step 1 Capture"
      )
    }
    static var stepCapturePromptReady: String {
      string(
        "onboarding.step.capture.prompt-ready",
        defaultValue: "Press ⇧⌘4 or Space, or click any step or the right preview to walk through area capture (system shortcuts are handed over in Step 3).",
        comment: "Simulation prompt for Step 1 ready to capture"
      )
    }
    static var stepCapturePromptSelecting: String {
      string(
        "onboarding.step.capture.prompt-selecting",
        defaultValue: "Area selected! Click to complete capture and send to Quick Access.",
        comment: "Simulation prompt for Step 1 selecting area"
      )
    }
    static var stepCapturePromptFloating: String {
      string(
        "onboarding.step.capture.prompt-floating",
        defaultValue: "Capture is in Quick Access! Click card or ✎ to open Annotate window.",
        comment: "Simulation prompt for Step 1 quick access floating"
      )
    }
    static var stepCapturePromptOpen: String {
      string(
        "onboarding.step.capture.prompt-open",
        defaultValue: "Annotate window open! Click to replay the complete flow from the beginning.",
        comment: "Simulation prompt for Step 1 annotate window open"
      )
    }

    /// Step 2: Recording
    static var stepRecordingShortTitle: String {
      string(
        "onboarding.step.recording.short-title",
        defaultValue: "Recording",
        comment: "Short title for Step 2 Recording"
      )
    }
    static var stepRecordingTitle: String {
      string(
        "onboarding.step.recording.title",
        defaultValue: "Screen Recording & Video Editor",
        comment: "Title for Step 2 Recording"
      )
    }
    static var stepRecordingSubtitle: String {
      string(
        "onboarding.step.recording.subtitle",
        defaultValue: "Press ⇧⌘5 to frame any region. Capture system audio & microphone, trim in the timeline, and export crisp MP4 or GIF.",
        comment: "Subtitle narrative for Step 2 Recording"
      )
    }
    static var stepRecordingTip: String {
      string(
        "onboarding.step.recording.tip",
        defaultValue: "You can pause, resume, and annotate on screen while recording video.",
        comment: "Tip footer for Step 2 Recording"
      )
    }
    static var stepRecordingPromptReady: String {
      string(
        "onboarding.step.recording.prompt-ready",
        defaultValue: "Press ⇧⌘5 or Space, or click any step or the right preview to walk through screen recording (system shortcuts are handed over in Step 3).",
        comment: "Simulation prompt for Step 2 ready to record"
      )
    }
    static var stepRecordingPromptFramed: String {
      string(
        "onboarding.step.recording.prompt-framed",
        defaultValue: "Region framed! Click 'Record MP4' or tap here to start 3s countdown.",
        comment: "Simulation prompt for Step 2 region framed"
      )
    }
    static func stepRecordingPromptActive(_ seconds: Int) -> String {
      format(
        "onboarding.step.recording.prompt-active",
        defaultValue: "Recording in progress (%ds)... Tap Stop or wait 3s.",
        comment: "Simulation prompt for Step 2 recording active",
        seconds
      )
    }

    static var stepRecordingPromptFloating: String {
      string(
        "onboarding.step.recording.prompt-floating",
        defaultValue: "Video in Quick Access! Click card or tap here to open Video Editor.",
        comment: "Simulation prompt for Step 2 video quick access"
      )
    }
    static var stepRecordingPromptOpen: String {
      string(
        "onboarding.step.recording.prompt-open",
        defaultValue: "Video Editor open! Click here or 'Replay' to test the recording flow again.",
        comment: "Simulation prompt for Step 2 video editor open"
      )
    }

    /// Step 3: Shortcuts
    static var stepShortcutsShortTitle: String {
      string(
        "onboarding.step.shortcuts.short-title",
        defaultValue: "Shortcuts",
        comment: "Short title for Step 3 Shortcuts"
      )
    }
    static var stepShortcutsTitle: String {
      string(
        "onboarding.step.shortcuts.title",
        defaultValue: "Set your shortcuts",
        comment: "Title for Step 3 Shortcuts"
      )
    }
    static var stepShortcutsSubtitle: String {
      string(
        "onboarding.step.shortcuts.subtitle",
        defaultValue: "Turn off the system screenshot shortcuts so ⇧⌘3/4/5 go to Rockshot.",
        comment: "Subtitle narrative for Step 3 Shortcuts"
      )
    }
    static var stepShortcutsTip: String {
      string(
        "onboarding.step.shortcuts.tip",
        defaultValue: "Change them later in Preferences → Shortcuts.",
        comment: "Tip footer for Step 3 Shortcuts"
      )
    }
    static var stepShortcutsPromptConflicts: String {
      string(
        "onboarding.step.shortcuts.prompt-conflicts",
        defaultValue: "Conflicts with the system shortcuts. Click to fix.",
        comment: "Simulation prompt for Step 3 conflicts active"
      )
    }
    static var stepShortcutsPromptResolved: String {
      string(
        "onboarding.step.shortcuts.prompt-resolved",
        defaultValue: "No conflicts. Try a shortcut.",
        comment: "Simulation prompt for Step 3 conflicts resolved"
      )
    }

    /// Step 4: Permissions
    static var stepPermissionsShortTitle: String {
      string(
        "onboarding.step.permissions.short-title",
        defaultValue: "Permissions",
        comment: "Short title for Step 4 Permissions"
      )
    }
    static var stepPermissionsTitle: String {
      string(
        "onboarding.step.permissions.title",
        defaultValue: "Permissions & Privacy",
        comment: "Title for Step 4 Permissions"
      )
    }
    static var stepPermissionsSubtitle: String {
      string(
        "onboarding.step.permissions.subtitle",
        defaultValue: "Rockshot runs entirely on your Mac. These macOS grants enable screen capture, audio recording, and global shortcuts.",
        comment: "Subtitle narrative for Step 4 Permissions"
      )
    }
    static var stepPermissionsTip: String {
      string(
        "onboarding.step.permissions.tip",
        defaultValue: "All OCR and processing happen on-device using Apple Vision.",
        comment: "Tip footer for Step 4 Permissions"
      )
    }

    /// Challenges
    static var challengeSelectArea: String {
      string(
        "onboarding.challenge.select-area",
        defaultValue: "Select an area on the screen.",
        comment: "Challenge label for selectArea"
      )
    }
    static var challengeAddAnnotation: String {
      string(
        "onboarding.challenge.add-annotation",
        defaultValue: "Pick an annotation tool (arrow, rect, blur).",
        comment: "Challenge label for addAnnotation"
      )
    }
    static var challengeCaptureToQuickAccess: String {
      string(
        "onboarding.challenge.capture-to-quick-access",
        defaultValue: "Capture lands in Quick Access card.",
        comment: "Challenge label for captureToQuickAccess"
      )
    }
    static var challengeOpenAnnotateWindow: String {
      string(
        "onboarding.challenge.open-annotate-window",
        defaultValue: "Click card to open Annotate window.",
        comment: "Challenge label for openAnnotateWindow"
      )
    }
    static var challengeSelectRecordArea: String {
      string(
        "onboarding.challenge.select-record-area",
        defaultValue: "Select an area for screen recording.",
        comment: "Challenge label for selectRecordArea"
      )
    }
    static var challengeRecordVideo3s: String {
      string(
        "onboarding.challenge.record-video-3s",
        defaultValue: "Record a short 3-second video clip.",
        comment: "Challenge label for recordVideo3s"
      )
    }
    static var challengeOpenVideoEditor: String {
      string(
        "onboarding.challenge.open-video-editor",
        defaultValue: "Open the video editor from the card.",
        comment: "Challenge label for openVideoEditor"
      )
    }
    static var challengeHoverCard: String {
      string(
        "onboarding.challenge.hover-card",
        defaultValue: "Hover over the Quick Access card.",
        comment: "Challenge label for hoverCard"
      )
    }
    static var challengeTriggerQuickAction: String {
      string(
        "onboarding.challenge.trigger-quick-action",
        defaultValue: "Press ⌘C to copy or ⌘E to edit.",
        comment: "Challenge label for triggerQuickAction"
      )
    }
    static var challengeCheckShortcuts: String {
      string(
        "onboarding.challenge.check-shortcuts",
        defaultValue: "Turn off the system screenshot shortcuts",
        comment: "Challenge label for checkShortcuts"
      )
    }
    static var challengeGrantScreenRecording: String {
      string(
        "onboarding.challenge.grant-screen-recording",
        defaultValue: "Allow Screen Recording.",
        comment: "Challenge label for grantScreenRecording"
      )
    }
    static var challengeGrantSaveFolder: String {
      string(
        "onboarding.challenge.grant-save-folder",
        defaultValue: "Select captures save folder.",
        comment: "Challenge label for grantSaveFolder"
      )
    }
    static var challengeGrantAccessibility: String {
      string(
        "onboarding.challenge.grant-accessibility",
        defaultValue: "Allow Accessibility (optional).",
        comment: "Challenge label for grantAccessibility"
      )
    }

    /// Permissions Grid & Assurances
    static var permissionsAdjustAnytime: String {
      string(
        "onboarding.permissions.adjust-anytime",
        defaultValue: "Take them all or take some — you can adjust permissions in System Settings anytime.",
        comment: "Hint on permissions step that grants can be adjusted anytime"
      )
    }
    static var permissionsScreenRecordingPromise: String {
      string(
        "onboarding.permissions.screen-recording-promise",
        defaultValue: "Captures your displays, windows, and selections with pixel precision",
        comment: "Promise description for Screen Recording permission"
      )
    }
    static var permissionsScreenRecordingAssurance1: String {
      string(
        "onboarding.permissions.screen-recording-assurance-1",
        defaultValue: "Captures only when you invoke a shortcut or action.",
        comment: "Assurance 1 for Screen Recording"
      )
    }
    static var permissionsScreenRecordingAssurance2: String {
      string(
        "onboarding.permissions.screen-recording-assurance-2",
        defaultValue: "No background streaming or hidden recording.",
        comment: "Assurance 2 for Screen Recording"
      )
    }
    static var permissionsScreenRecordingAssurance3: String {
      string(
        "onboarding.permissions.screen-recording-assurance-3",
        defaultValue: "OCR text extraction runs completely on-device.",
        comment: "Assurance 3 for Screen Recording"
      )
    }
    static var permissionsScreenRecordingAction: String {
      string(
        "onboarding.permissions.screen-recording-action",
        defaultValue: "Allow Screen Recording…",
        comment: "Action button title for Screen Recording"
      )
    }
    static var permissionsSaveFolderPromise: String {
      string(
        "onboarding.permissions.save-folder-promise",
        defaultValue: "Stores your captures in your chosen folder without permission prompts",
        comment: "Promise description for Save Folder permission"
      )
    }
    static var permissionsSaveFolderAssurance1: String {
      string(
        "onboarding.permissions.save-folder-assurance-1",
        defaultValue: "Rockshot only touches its assigned folder (default: Desktop/Rockshot).",
        comment: "Assurance 1 for Save Folder"
      )
    }
    static var permissionsSaveFolderAssurance2: String {
      string(
        "onboarding.permissions.save-folder-assurance-2",
        defaultValue: "Saves with customizable naming tokens and subfolders.",
        comment: "Assurance 2 for Save Folder"
      )
    }
    static var permissionsSaveFolderAssurance3: String {
      string(
        "onboarding.permissions.save-folder-assurance-3",
        defaultValue: "Files remain completely local on your Mac.",
        comment: "Assurance 3 for Save Folder"
      )
    }
    static var permissionsSaveFolderAction: String {
      string(
        "onboarding.permissions.save-folder-action",
        defaultValue: "Choose Folder…",
        comment: "Action button title for Save Folder"
      )
    }
    static var permissionsAccessibilityPromise: String {
      string(
        "onboarding.permissions.accessibility-promise",
        defaultValue: "Listens for ⇧⌘4 and your custom global hotkeys from any application",
        comment: "Promise description for Accessibility permission"
      )
    }
    static var permissionsAccessibilityAssurance1: String {
      string(
        "onboarding.permissions.accessibility-assurance-1",
        defaultValue: "Only checks keys against configured capture shortcuts.",
        comment: "Assurance 1 for Accessibility"
      )
    }
    static var permissionsAccessibilityAssurance2: String {
      string(
        "onboarding.permissions.accessibility-assurance-2",
        defaultValue: "Never reads passwords or logs your keystrokes.",
        comment: "Assurance 2 for Accessibility"
      )
    }
    static var permissionsAccessibilityAssurance3: String {
      string(
        "onboarding.permissions.accessibility-assurance-3",
        defaultValue: "Can be toggled off anytime in System Settings.",
        comment: "Assurance 3 for Accessibility"
      )
    }
    static var permissionsAccessibilityAction: String {
      string(
        "onboarding.permissions.accessibility-action",
        defaultValue: "Enable Shortcuts…",
        comment: "Action button title for Accessibility"
      )
    }
    static var permissionsBadgeRequired: String {
      string(
        "onboarding.permissions.badge-required",
        defaultValue: "REQUIRED",
        comment: "Badge for required permissions"
      )
    }
    static var permissionsBadgeOptional: String {
      string(
        "onboarding.permissions.badge-optional",
        defaultValue: "OPTIONAL",
        comment: "Badge for optional permissions"
      )
    }
    static var permissionsStatusGranted: String {
      string(
        "onboarding.permissions.status-granted",
        defaultValue: "Granted",
        comment: "Status indicator when permission is granted"
      )
    }
    static var permissionsPrivacyOverline: String {
      string(
        "onboarding.permissions.privacy-overline",
        defaultValue: "No matter what you choose",
        comment: "Overline for privacy band in permissions step"
      )
    }
    static var permissionsPrivacyTriggerTitle: String {
      string(
        "onboarding.permissions.privacy-trigger-title",
        defaultValue: "You trigger every capture",
        comment: "Title for user-triggered capture guarantee"
      )
    }
    static var permissionsPrivacyTriggerDetail: String {
      string(
        "onboarding.permissions.privacy-trigger-detail",
        defaultValue: "Rockshot stays completely idle until you press a shortcut. There is zero background scanning of your display.",
        comment: "Detail for user-triggered capture guarantee"
      )
    }
    static var permissionsPrivacyLocalTitle: String {
      string(
        "onboarding.permissions.privacy-local-title",
        defaultValue: "100% On-Device & Private",
        comment: "Title for on-device processing guarantee"
      )
    }
    static var permissionsPrivacyLocalDetail: String {
      string(
        "onboarding.permissions.privacy-local-detail",
        defaultValue: "Vision OCR, image annotations, and audio capture are processed entirely locally on your Mac's hardware.",
        comment: "Detail for on-device processing guarantee"
      )
    }
    static var permissionsPrivacySettingsTitle: String {
      string(
        "onboarding.permissions.privacy-settings-title",
        defaultValue: "Undo anytime in Settings",
        comment: "Title for revocable permissions guarantee"
      )
    }
    static var permissionsPrivacySettingsDetail: String {
      string(
        "onboarding.permissions.privacy-settings-detail",
        defaultValue: "Withdraw grants in System Settings whenever you like, and Rockshot gracefully continues with remaining tools.",
        comment: "Detail for revocable permissions guarantee"
      )
    }

    /// Completion Card
    static var completionCardOverline: String {
      string(
        "onboarding.completion.card-overline",
        defaultValue: "SETUP COMPLETE",
        comment: "Overline badge on onboarding completion card"
      )
    }
    static var completionCardTitle: String {
      string(
        "onboarding.completion.card-title",
        defaultValue: "You're All Set!",
        comment: "Title on onboarding completion card"
      )
    }
    static var completionCardSubtitle: String {
      string(
        "onboarding.completion.card-subtitle",
        defaultValue: "Rockshot is ready in your menu bar. Take screenshots, record clips, extract text, and annotate anytime.",
        comment: "Subtitle on onboarding completion card"
      )
    }
    static var completionAreaCaptureTitle: String {
      string(
        "onboarding.completion.area-capture-title",
        defaultValue: "Area Capture",
        comment: "Title for Area Capture capability card"
      )
    }
    static var completionAreaCaptureDetail: String {
      string(
        "onboarding.completion.area-capture-detail",
        defaultValue: "Freeze, crop, and drop straight into Annotate or copy.",
        comment: "Detail for Area Capture capability card"
      )
    }
    static var completionScreenRecordingTitle: String {
      string(
        "onboarding.completion.screen-recording-title",
        defaultValue: "Screen Recording",
        comment: "Title for Screen Recording capability card"
      )
    }
    static var completionScreenRecordingDetail: String {
      string(
        "onboarding.completion.screen-recording-detail",
        defaultValue: "Capture mic, system audio, and clicks. Export MP4 or GIF.",
        comment: "Detail for Screen Recording capability card"
      )
    }
    static var completionOcrTitle: String {
      string(
        "onboarding.completion.ocr-title",
        defaultValue: "Text Grab (OCR)",
        comment: "Title for Text Grab OCR capability card"
      )
    }
    static var completionOcrDetail: String {
      string(
        "onboarding.completion.ocr-detail",
        defaultValue: "Extract text on-device with Apple Vision to clipboard.",
        comment: "Detail for Text Grab OCR capability card"
      )
    }
    static var completionMenubarHubTitle: String {
      string(
        "onboarding.completion.menubar-hub-title",
        defaultValue: "Menu Bar Hub",
        comment: "Title for Menu Bar Hub capability card"
      )
    }
    static var completionMenubarHubDetail: String {
      string(
        "onboarding.completion.menubar-hub-detail",
        defaultValue: "Access recent captures, history, hotkeys, and preferences.",
        comment: "Detail for Menu Bar Hub capability card"
      )
    }
    static var completionStarGithub: String {
      string(
        "onboarding.completion.star-github",
        defaultValue: "Star on GitHub",
        comment: "Button label for starring on GitHub"
      )
    }
    static var completionJoinDiscord: String {
      string(
        "onboarding.completion.join-discord",
        defaultValue: "Join Discord",
        comment: "Button label for joining Discord"
      )
    }
    static var completionSponsorProject: String {
      string(
        "onboarding.completion.sponsor-project",
        defaultValue: "Sponsor Project",
        comment: "Button label for sponsoring project"
      )
    }
    static var completionStartUsing: String {
      string(
        "onboarding.completion.start-using",
        defaultValue: "Start Using Rockshot",
        comment: "Primary action button title on completion screen"
      )
    }
    static var completionReviewHint: String {
      string(
        "onboarding.completion.review-hint",
        defaultValue: "Press Esc to review previous steps",
        comment: "Hint for escaping back to previous steps from completion screen"
      )
    }

    /// Interactive Mockups
    static var mockPressToCapture: String {
      string(
        "onboarding.mock.press-to-capture",
        defaultValue: "Press ⇧⌘4 or Click to Capture",
        comment: "Stage banner on Area Capture mock screen"
      )
    }
    static var mockRecordHint: String {
      string(
        "onboarding.mock.record-hint",
        defaultValue: "Click Record to start (3s demo)",
        comment: "Hint arrow text pointing to record button"
      )
    }
    static var mockRecordMp4: String {
      string(
        "onboarding.mock.record-mp4",
        defaultValue: "Record MP4",
        comment: "Button label on prerecord toolbar"
      )
    }
    static var mockStop: String {
      string(
        "onboarding.mock.stop",
        defaultValue: "Stop",
        comment: "Button label on recording status bar"
      )
    }
    static var mockReplay: String {
      string(
        "onboarding.mock.replay",
        defaultValue: "Replay Demo",
        comment: "Button label on mock video editor window"
      )
    }
    static var mockExportMp4: String {
      string(
        "onboarding.mock.export-mp4",
        defaultValue: "Export MP4 (⌘S)",
        comment: "Button label on mock video editor window"
      )
    }
    static var mockSwipeToDismiss: String {
      string(
        "onboarding.mock.swipe-to-dismiss",
        defaultValue: "Swipe to dismiss",
        comment: "Instruction hint above floating quick access card"
      )
    }
    static var mockConflictsDetected: String {
      string(
        "onboarding.mock.conflicts-detected",
        defaultValue: "macOS shortcut conflicts detected (⇧⌘3, ⇧⌘4, ⇧⌘5)",
        comment: "Banner text when shortcut conflicts are active in mock"
      )
    }
    static var mockResolveAll: String {
      string(
        "onboarding.mock.resolve-all",
        defaultValue: "Resolve All",
        comment: "Action button to resolve all conflicts in mock"
      )
    }
    static var mockShortcutsActive: String {
      string(
        "onboarding.mock.shortcuts-active",
        defaultValue: "All global shortcuts active & conflict-free",
        comment: "Banner text when shortcuts are conflict-free in mock"
      )
    }
    static func mockCapturedMode(_ mode: String) -> String {
      format(
        "onboarding.mock.captured-mode",
        defaultValue: "Captured %@!",
        comment: "Notification banner after capture in mock HUD",
        mode
      )
    }

    static var mockPortableConfig: String {
      string(
        "onboarding.mock.portable-config",
        defaultValue: "Portable plaintext settings",
        comment: "Subtitle for config.toml card in mock"
      )
    }
    static var mockLinked: String {
      string(
        "onboarding.mock.linked",
        defaultValue: "Linked",
        comment: "Status badge when config.toml is linked in mock"
      )
    }
    static var mockGrant: String {
      string(
        "onboarding.mock.grant",
        defaultValue: "Grant",
        comment: "Action button to link config.toml in mock"
      )
    }
    static var mockAnonymousDiagnostics: String {
      string(
        "onboarding.mock.anonymous-diagnostics",
        defaultValue: "Anonymous Diagnostics",
        comment: "Title for anonymous diagnostics toggle in mock"
      )
    }
    static var mockDiagnosticsDetail: String {
      string(
        "onboarding.mock.diagnostics-detail",
        defaultValue: "Crash reports only, zero capture content",
        comment: "Detail for anonymous diagnostics toggle in mock"
      )
    }
    static var mockRestoreDefaults: String {
      string(
        "onboarding.mock.restore-defaults",
        defaultValue: "Restore Defaults",
        comment: "Button label in mock system settings window"
      )
    }
    static var mockOpenSystemSettings: String {
      string(
        "onboarding.mock.open-system-settings",
        defaultValue: "Open System Settings...",
        comment: "Button label in mock system settings window"
      )
    }
    static var mockUncheckToResolve: String {
      string(
        "onboarding.mock.uncheck-to-resolve",
        defaultValue: "Uncheck to Resolve",
        comment: "Instruction header in mock system settings window"
      )
    }
    static var mockShortcutsReady: String {
      string(
        "onboarding.mock.shortcuts-ready",
        defaultValue: "Rockshot shortcuts ready",
        comment: "Success message in mock system settings window"
      )
    }
    static var mockConflictBadge: String {
      string(
        "onboarding.mock.conflict-badge",
        defaultValue: "Conflict",
        comment: "Warning badge next to conflicting shortcut row in mock"
      )
    }
    static var mockUncheckInstruction: String {
      string(
        "onboarding.mock.uncheck-instruction",
        defaultValue: "Uncheck ⇧⌘3, ⇧⌘4, ⇧⌘5 below to disable macOS native shortcuts.",
        comment: "Instruction text in mock system settings window"
      )
    }
    static var mockConflictsActive: String {
      string(
        "onboarding.mock.conflicts-active",
        defaultValue: "Conflicts active",
        comment: "Status badge when conflicts are active in mock system settings"
      )
    }
    static var mockNoConflicts: String {
      string(
        "onboarding.mock.no-conflicts",
        defaultValue: "No conflicts",
        comment: "Status badge when no conflicts exist in mock system settings"
      )
    }
    static var mockDone: String {
      string(
        "onboarding.mock.done",
        defaultValue: "Done",
        comment: "Done button in mock system settings window"
      )
    }
    static var mockToastCopied: String {
      string(
        "onboarding.mock.toast-copied",
        defaultValue: "Copied to Clipboard (⌘C)",
        comment: "Feedback toast inside the onboarding capture mock"
      )
    }
    static var mockToastSaved: String {
      string(
        "onboarding.mock.toast-saved",
        defaultValue: "Saved to Desktop (⌘S)",
        comment: "Feedback toast inside the onboarding capture mock"
      )
    }
    static var mockToastPinned: String {
      string(
        "onboarding.mock.toast-pinned",
        defaultValue: "Pinned on Screen (⌘P)",
        comment: "Feedback toast inside the onboarding capture mock"
      )
    }
    static var mockToastUnpinned: String {
      string(
        "onboarding.mock.toast-unpinned",
        defaultValue: "Unpinned",
        comment: "Feedback toast inside the onboarding capture mock"
      )
    }
    static var mockToastExported: String {
      string(
        "onboarding.mock.toast-exported",
        defaultValue: "Exported MP4 (⌘S)",
        comment: "Feedback toast after exporting in the onboarding recording mock"
      )
    }
    static var mockPressToRecord: String {
      string(
        "onboarding.mock.press-to-record",
        defaultValue: "Simulate ⇧⌘5 Area Selection",
        comment: "Stage banner on Screen Recording mock screen"
      )
    }
    static var mockOpenEditorHint: String {
      string(
        "onboarding.mock.open-editor-hint",
        defaultValue: "Click card to open Video Editor",
        comment: "Hint arrow text pointing to the video quick access card"
      )
    }
    static var mockModeArea: String {
      string(
        "onboarding.mock.mode-area",
        defaultValue: "Area",
        comment: "Short HUD label for the area capture mode in mock"
      )
    }
    static var mockModeFull: String {
      string(
        "onboarding.mock.mode-full",
        defaultValue: "Full",
        comment: "Short HUD label for the fullscreen capture mode in mock"
      )
    }
    static var mockModeRecord: String {
      string(
        "onboarding.mock.mode-record",
        defaultValue: "Record",
        comment: "Short HUD label for the recording mode in mock"
      )
    }
  }

  enum ShortcutOverlay {
    static var title: String {
      string(
        "shortcut-overlay.title",
        defaultValue: "Keyboard Shortcuts",
        comment: "Shortcut overlay title"
      )
    }
    static var subtitle: String {
      string(
        "shortcut-overlay.subtitle",
        defaultValue: "Press Esc or click outside to close",
        comment: "Shortcut overlay subtitle"
      )
    }
    static var closeHelp: String {
      string(
        "shortcut-overlay.close-help",
        defaultValue: "Close",
        comment: "Tooltip on close button in shortcut overlay"
      )
    }
    static var customizeInSettings: String {
      string(
        "shortcut-overlay.customize-in-settings",
        defaultValue: "Customize in Settings…",
        comment: "Button title to open settings from shortcut overlay"
      )
    }
    static var captureSection: String {
      string(
        "shortcut-overlay.section-capture",
        defaultValue: "Capture",
        comment: "Shortcut overlay section title"
      )
    }
    static var toolsSection: String {
      string(
        "shortcut-overlay.section-tools",
        defaultValue: "Tools",
        comment: "Shortcut overlay section title"
      )
    }
    static var annotateActions: String {
      string(
        "shortcut-overlay.annotate-actions",
        defaultValue: "Annotate Actions",
        comment: "Shortcut overlay section title"
      )
    }
    static var annotateToolKeys: String {
      string(
        "shortcut-overlay.annotate-tool-keys",
        defaultValue: "Annotate Tool Keys",
        comment: "Shortcut overlay section title"
      )
    }
    static var annotateReference: String {
      string(
        "shortcut-overlay.annotate-reference",
        defaultValue: "Annotate Reference",
        comment: "Shortcut overlay section title"
      )
    }
    static var insideAnnotateEditor: String {
      string(
        "shortcut-overlay.inside-annotate-editor",
        defaultValue: "Inside annotate editor",
        comment: "Subtitle for annotate action shortcuts in overlay"
      )
    }

    static var videoEditorActions: String {
      string(
        "shortcut-overlay.video-editor-actions",
        defaultValue: "Video Editor Actions",
        comment: "Shortcut overlay section title and Settings → Shortcuts card title for Video Editor action shortcuts"
      )
    }

    static var insideVideoEditor: String {
      string(
        "shortcut-overlay.inside-video-editor",
        defaultValue: "Inside video editor",
        comment: "Subtitle for Video Editor action shortcuts in overlay"
      )
    }
    static func applicationCapture(_ shortcut: String) -> String {
      format(
        "shortcut-overlay.application-capture",
        defaultValue: "Application Capture: %@",
        comment: "Subtitle for the Capture Area shortcut row in the overlay. %@ is the current single-key toggle used inside the area capture overlay.",
        shortcut
      )
    }

    static func applicationRecording(_ shortcut: String) -> String {
      format(
        "shortcut-overlay.application-recording",
        defaultValue: "Application Recording: %@",
        comment: "Subtitle for the Record Video shortcut row in the overlay. %@ is the current single-key toggle used inside the recording selection and pre-record toolbar.",
        shortcut
      )
    }

    static var saveDone: String {
      string(
        "shortcut-overlay.save-done",
        defaultValue: "Save (Done)",
        comment: "Annotate reference item title"
      )
    }
    static var saveAs: String {
      string(
        "shortcut-overlay.save-as",
        defaultValue: "Save As…",
        comment: "Annotate reference item title"
      )
    }
    static var undo: String {
      string(
        "shortcut-overlay.undo",
        defaultValue: "Undo",
        comment: "Annotate reference item title"
      )
    }
    static var redo: String {
      string(
        "shortcut-overlay.redo",
        defaultValue: "Redo",
        comment: "Annotate reference item title"
      )
    }
    static var deleteAnnotation: String {
      string(
        "shortcut-overlay.delete-annotation",
        defaultValue: "Delete Annotation",
        comment: "Annotate reference item title"
      )
    }
    static var cancelDeselect: String {
      string(
        "shortcut-overlay.cancel-deselect",
        defaultValue: "Cancel / Deselect",
        comment: "Annotate reference item title"
      )
    }
    static var confirmCrop: String {
      string(
        "shortcut-overlay.confirm-crop",
        defaultValue: "Confirm Crop",
        comment: "Annotate reference item title"
      )
    }
    static var nudgeAnnotation: String {
      string(
        "shortcut-overlay.nudge-annotation",
        defaultValue: "Nudge Annotation",
        comment: "Annotate reference item title"
      )
    }
    static var nudgeTenPixels: String {
      string(
        "shortcut-overlay.nudge-10px",
        defaultValue: "Nudge 10px",
        comment: "Annotate reference item title"
      )
    }
    static var screenshotAndRecording: String {
      string(
        "shortcut-overlay.screenshot-and-recording",
        defaultValue: "Screenshot + Recording",
        comment: "Subtitle for annotate tools available in both screenshot and recording contexts"
      )
    }
    static var recordingOnly: String {
      string(
        "shortcut-overlay.recording-only",
        defaultValue: "Recording only",
        comment: "Subtitle for annotate tools available only in recording context"
      )
    }
    static var screenshotOnly: String {
      string(
        "shortcut-overlay.screenshot-only",
        defaultValue: "Screenshot only",
        comment: "Subtitle for annotate tools available only in screenshot context"
      )
    }
    static var copyAndClose: String {
      string(
        "shortcut-overlay.copy-and-close",
        defaultValue: "Copy & Close",
        comment: "Annotate action shortcut title"
      )
    }
    static var togglePin: String {
      string(
        "shortcut-overlay.toggle-pin",
        defaultValue: "Toggle Pin",
        comment: "Annotate action shortcut title"
      )
    }
    static var cloudUpload: String {
      string(
        "shortcut-overlay.cloud-upload",
        defaultValue: "Cloud Upload",
        comment: "Annotate action shortcut title"
      )
    }
    static var autoRedactSensitiveData: String {
      string(
        "shortcut-overlay.auto-redact-sensitive-data",
        defaultValue: "Auto Redact Sensitive Data",
        comment: "Annotate action shortcut title"
      )
    }
  }

  enum ShortcutRecorder {
    static var pressKeys: String {
      string(
        "shortcut-recorder.press-keys",
        defaultValue: "Press keys...",
        comment: "Placeholder text shown while recording a shortcut"
      )
    }
    static var clickToRecord: String {
      string(
        "shortcut-recorder.click-to-record",
        defaultValue: "Click to record a shortcut.",
        comment: "Help text for shortcut recorder button"
      )
    }
    static var turnOnToEdit: String {
      string(
        "shortcut-recorder.turn-on-to-edit",
        defaultValue: "Turn this shortcut on to edit it.",
        comment: "Help text shown when shortcut recorder is disabled"
      )
    }
    static func usedBy(_ displayName: String) -> String {
      format(
        "shortcut-recorder.used-by",
        defaultValue: "Used by %@",
        comment: "Conflict label for a shortcut already used by another action or tool. %@ is the conflicting action name.",
        displayName
      )
    }
    static var swap: String {
      string(
        "shortcut-recorder.swap",
        defaultValue: "Swap",
        comment: "Button in the duplicate-shortcut popover that swaps shortcuts between the two actions"
      )
    }
    static var swapHelp: String {
      string(
        "shortcut-recorder.swap-help",
        defaultValue: "Use this shortcut here and give this action's previous shortcut to the other action.",
        comment: "Help text for the Swap button in the duplicate-shortcut popover"
      )
    }
  }

  enum ShortcutValidation {
    static func alreadyUsedBy(_ displayName: String) -> String {
      format(
        "shortcut-validation.already-used-by",
        defaultValue: "Already used by %@.",
        comment: "Validation error for duplicate shortcut. %@ is the conflicting action name.",
        displayName
      )
    }

    static func alreadyUsedByInAnnotate(_ displayName: String) -> String {
      format(
        "shortcut-validation.already-used-by-annotate",
        defaultValue: "Already used by %@ in Annotate Editor.",
        comment: "Validation error for duplicate shortcut in annotate editor. %@ is the conflicting action name.",
        displayName
      )
    }

    static func alreadyUsedByInVideoEditor(_ displayName: String) -> String {
      format(
        "shortcut-validation.already-used-by-video-editor",
        defaultValue: "Already used by %@ in Video Editor.",
        comment: "Validation error for duplicate shortcut in the video editor. %@ is the conflicting action name.",
        displayName
      )
    }

    static var reservedByVideoEditor: String {
      string(
        "shortcut-validation.reserved-by-video-editor",
        defaultValue: "The Video Editor already uses this shortcut.",
        comment: "Validation error when a Video Editor action shortcut matches a built-in editor shortcut such as ⌘Z or ⌘S"
      )
    }

    static func matchesSystemConflict(_ displayName: String) -> String {
      format(
        "shortcut-validation.matches-system-conflict",
        defaultValue: "Matches %@. macOS may win.",
        comment: "Validation warning when shortcut overlaps with a macOS system shortcut. %@ is the system shortcut description.",
        displayName
      )
    }

    static var quickAccessModifierRequired: String {
      string(
        "shortcut-validation.quick-access-modifier-required",
        defaultValue: "Add ⌘, ⌥, or ⌃. Card shortcuts capture the key while you hover.",
        comment: "Validation error when a Quick Access card shortcut has no command, option, or control modifier"
      )
    }

    static var quickAccessFnUnsupported: String {
      string(
        "shortcut-validation.quick-access-fn-unsupported",
        defaultValue: "The fn key is not supported for card shortcuts.",
        comment: "Validation error when a Quick Access card shortcut uses the fn modifier"
      )
    }

    static func quickAccessShadowsGlobal(_ displayName: String) -> String {
      format(
        "shortcut-validation.quick-access-shadows-global",
        defaultValue: "Overrides %@ while you hover a card.",
        comment: "Validation warning when a Quick Access card shortcut matches a global shortcut. %@ is the global action name.",
        displayName
      )
    }
  }

  enum PreferencesGeneral {
    static var startupSection: String {
      string(
        "preferences-general.section-startup",
        defaultValue: "Startup",
        comment: "General preferences section title"
      )
    }
    static var appearanceSection: String {
      string(
        "preferences-general.section-appearance",
        defaultValue: "Appearance",
        comment: "General preferences section title"
      )
    }
    static var storageSection: String {
      string(
        "preferences-general.section-storage",
        defaultValue: "Storage",
        comment: "General preferences section title"
      )
    }
    static var updatesSection: String {
      string(
        "preferences-general.section-updates",
        defaultValue: "Software Updates",
        comment: "General preferences section title"
      )
    }
    static var diagnosticsSection: String {
      string(
        "preferences-general.section-diagnostics",
        defaultValue: "Diagnostics",
        comment: "General preferences section title"
      )
    }
    static var helpSection: String {
      string(
        "preferences-general.section-help",
        defaultValue: "Help",
        comment: "General preferences section title"
      )
    }
    static var startAtLoginTitle: String {
      string(
        "preferences-general.start-at-login-title",
        defaultValue: "Start at login",
        comment: "General preferences setting title"
      )
    }
    static var startAtLoginDescription: String {
      string(
        "preferences-general.start-at-login-description",
        defaultValue: "Launch Rockshot when you log in",
        comment: "General preferences setting description"
      )
    }
    static var playSoundsTitle: String {
      string(
        "preferences-general.play-sounds-title",
        defaultValue: "Play sounds",
        comment: "General preferences setting title"
      )
    }
    static var playSoundsDescription: String {
      string(
        "preferences-general.play-sounds-description",
        defaultValue: "Audio feedback for captures",
        comment: "General preferences setting description"
      )
    }
    static var screenshotSoundTitle: String {
      string(
        "preferences-general.screenshot-sound",
        defaultValue: "Screenshot sound",
        comment: "General preferences screenshot sound title"
      )
    }
    static var screenshotSoundDescription: String {
      string(
        "preferences-general.screenshot-sound-description",
        defaultValue: "Played when a screenshot is taken. Choosing one plays a preview.",
        comment: "General preferences screenshot sound description"
      )
    }
    static var screenshotSoundTick: String {
      string(
        "preferences-general.screenshot-sound-tick",
        defaultValue: "Crisp tick",
        comment: "General preferences screenshot sound option"
      )
    }
    static var screenshotSoundRangefinder: String {
      string(
        "preferences-general.screenshot-sound-rangefinder",
        defaultValue: "Rangefinder",
        comment: "General preferences screenshot sound option: short rangefinder camera shutter"
      )
    }
    static var screenshotSoundRangefinderFull: String {
      string(
        "preferences-general.screenshot-sound-rangefinder-full",
        defaultValue: "Rangefinder (full)",
        comment: "General preferences screenshot sound option: rangefinder shutter with wind"
      )
    }
    static var screenshotSoundRangefinderChime: String {
      string(
        "preferences-general.screenshot-sound-rangefinder-chime",
        defaultValue: "Rangefinder + chime",
        comment: "General preferences screenshot sound option: rangefinder shutter followed by a low chime"
      )
    }
    static func screenshotSoundCamera(_ number: Int) -> String {
      format(
        "preferences-general.screenshot-sound-camera",
        defaultValue: "Camera shutter %lld",
        comment: "General preferences screenshot sound option; %lld is a number 1-3",
        Int64(number)
      )
    }
    static var screenshotSoundPreview: String {
      string(
        "preferences-general.screenshot-sound-preview",
        defaultValue: "Play preview",
        comment: "Tooltip for the button that replays the selected screenshot sound"
      )
    }
    static var screenshotSoundSystem: String {
      string(
        "preferences-general.screenshot-sound-system",
        defaultValue: "macOS shutter",
        comment: "General preferences screenshot sound option"
      )
    }
    static var screenshotSoundClassic: String {
      string(
        "preferences-general.screenshot-sound-classic",
        defaultValue: "Classic shutter",
        comment: "General preferences screenshot sound option"
      )
    }
    static var screenshotSoundSilent: String {
      string(
        "preferences-general.screenshot-sound-silent",
        defaultValue: "None",
        comment: "General preferences screenshot sound option"
      )
    }
    static var menuBarIconTitle: String {
      string(
        "preferences-general.menu-bar-icon-title",
        defaultValue: "Show menu bar icon",
        comment: "General preferences setting title"
      )
    }
    static var menuBarIconDescription: String {
      string(
        "preferences-general.menu-bar-icon-description",
        defaultValue: "Access Rockshot from the menu bar. When hidden, open Rockshot again to show settings.",
        comment: "General preferences setting description"
      )
    }
    static var themeTitle: String {
      string(
        "preferences-general.theme-title",
        defaultValue: "Theme",
        comment: "General preferences setting title"
      )
    }
    static var themeDescription: String {
      string(
        "preferences-general.theme-description",
        defaultValue: "Choose your preferred appearance",
        comment: "General preferences setting description"
      )
    }
    static var liquidGlassTitle: String {
      string(
        "preferences-general.liquid-glass-title",
        defaultValue: "Liquid Glass Effect",
        comment: "General preferences setting title"
      )
    }
    static var liquidGlassDescription: String {
      string(
        "preferences-general.liquid-glass-description",
        defaultValue: "Use translucent Liquid Glass on macOS 26+. Turn off to use solid native controls.",
        comment: "General preferences setting description"
      )
    }
    static var languageTitle: String {
      string(
        "preferences-general.language-title",
        defaultValue: "App Language",
        comment: "General preferences setting title"
      )
    }
    static var languageDescription: String {
      string(
        "preferences-general.language-description",
        defaultValue: "Choose the language used across Rockshot",
        comment: "General preferences setting description"
      )
    }
    static var languageSystem: String {
      string(
        "preferences-general.language-system",
        defaultValue: "System Default",
        comment: "General preferences picker option that follows the macOS app language"
      )
    }
    static var languageRestartHint: String {
      string(
        "preferences-general.language-restart-hint",
        defaultValue: "Language changes apply after relaunch",
        comment: "General preferences helper text shown when a language change is pending"
      )
    }
    static var languageRelaunchConfirmationTitle: String {
      string(
        "preferences-general.language-relaunch-confirmation-title",
        defaultValue: "Relaunch Rockshot?",
        comment: "Alert title shown before the app relaunches to apply a language change"
      )
    }
    static var languageRelaunchConfirmationMessage: String {
      string(
        "preferences-general.language-relaunch-confirmation-message",
        defaultValue: "Rockshot needs to quit and reopen to apply this language change everywhere.",
        comment: "Alert message shown before the app relaunches to apply a language change"
      )
    }
    static var languageRelaunchConfirmationAction: String {
      string(
        "preferences-general.language-relaunch-confirmation-action",
        defaultValue: "Relaunch Rockshot",
        comment: "Alert button title that confirms relaunching the app after changing language"
      )
    }
    static var languageRelaunchErrorTitle: String {
      string(
        "preferences-general.language-relaunch-error-title",
        defaultValue: "Could Not Relaunch Rockshot",
        comment: "Alert title shown when the app cannot relaunch after changing language"
      )
    }
    static var saveLocationTitle: String {
      string(
        "preferences-general.save-location-title",
        defaultValue: "Save location",
        comment: "General preferences setting title"
      )
    }
    static var chooseButton: String {
      string(
        "preferences-general.choose-button",
        defaultValue: "Choose...",
        comment: "General preferences button title"
      )
    }
    static var checkAutomaticallyTitle: String {
      string(
        "preferences-general.check-automatically-title",
        defaultValue: "Check automatically",
        comment: "General preferences setting title"
      )
    }
    static var checkAutomaticallyDescription: String {
      string(
        "preferences-general.check-automatically-description",
        defaultValue: "Look for updates on launch",
        comment: "General preferences setting description"
      )
    }
    static var downloadAutomaticallyTitle: String {
      string(
        "preferences-general.download-automatically-title",
        defaultValue: "Download automatically",
        comment: "General preferences setting title"
      )
    }
    static var downloadAutomaticallyDescription: String {
      string(
        "preferences-general.download-automatically-description",
        defaultValue: "Download updates in background",
        comment: "General preferences setting description"
      )
    }
    static var lastCheckedTitle: String {
      string(
        "preferences-general.last-checked-title",
        defaultValue: "Last checked",
        comment: "General preferences setting title"
      )
    }
    static var never: String {
      string(
        "preferences-general.never",
        defaultValue: "Never",
        comment: "Label shown when an event has never happened"
      )
    }
    static var diagnosticLoggingTitle: String {
      string(
        "preferences-general.crash-logging-title",
        defaultValue: "Diagnostic Logging",
        comment: "General preferences setting title"
      )
    }
    static var diagnosticLoggingDescription: String {
      string(
        "preferences-general.crash-logging-description",
        defaultValue: "Save local logs for app, capture, recording, and crash diagnostics",
        comment: "General preferences setting description"
      )
    }
    static var logFilesTitle: String {
      string(
        "preferences-general.log-files-title",
        defaultValue: "Log Files",
        comment: "General preferences setting title"
      )
    }
    static var logRetentionTitle: String {
      string(
        "preferences-general.log-retention-title",
        defaultValue: "Keep Logs For",
        comment: "General preferences setting title"
      )
    }
    static func logRetentionDescription(_ days: Int) -> String {
      format(
        "preferences-general.log-retention-description",
        defaultValue: "Keep one diagnostic log file per day for %d days",
        comment: "General preferences setting description. %d is the number of days.",
        days
      )
    }

    static var openFolderButton: String {
      string(
        "preferences-general.open-folder-button",
        defaultValue: "Open Folder",
        comment: "General preferences button title"
      )
    }
    static var openReportPageButton: String {
      string(
        "preferences-general.open-report-page-button",
        defaultValue: "Open Report Page",
        comment: "General preferences button title"
      )
    }
    static var reportIssueTitle: String {
      string(
        "preferences-general.report-issue-title",
        defaultValue: "Report a Problem",
        comment: "General preferences setting title"
      )
    }
    static func reportIssueDescription(_ destination: String) -> String {
      format(
        "preferences-general.report-issue-description",
        defaultValue: "Send a diagnostic log bundle at %@ when something goes wrong",
        comment: "General preferences setting description. %@ is the problem report destination.",
        destination
      )
    }

    static var restartOnboardingTitle: String {
      string(
        "preferences-general.restart-onboarding-title",
        defaultValue: "Restart Onboarding",
        comment: "General preferences setting title"
      )
    }
    static var restartOnboardingDescription: String {
      string(
        "preferences-general.restart-onboarding-description",
        defaultValue: "Show the welcome tutorial again",
        comment: "General preferences setting description"
      )
    }
    static var restartButton: String {
      string(
        "preferences-general.restart-button",
        defaultValue: "Restart",
        comment: "General preferences button title"
      )
    }
    static var calculating: String {
      string(
        "preferences-general.calculating",
        defaultValue: "Calculating...",
        comment: "Placeholder while a storage value is being calculated"
      )
    }
    static var noLogs: String {
      string(
        "preferences-general.no-logs",
        defaultValue: "No logs",
        comment: "Label shown when there are no diagnostic log files"
      )
    }
    static var defaultSaveLocation: String {
      string(
        "preferences-general.default-save-location",
        defaultValue: "Desktop/Rockshot",
        comment: "Default export location display label"
      )
    }
    static func accessNotGranted(_ folderName: String) -> String {
      format(
        "preferences-general.access-not-granted",
        defaultValue: "%@ (Access not granted)",
        comment: "Export folder display when bookmark access is missing. %@ is the folder name.",
        folderName
      )
    }

    static var chooseSaveLocationMessage: String {
      string(
        "preferences-general.choose-save-location-message",
        defaultValue: "Choose where Rockshot saves captures",
        comment: "Open panel message for selecting the default export location"
      )
    }
    static var saveHereButton: String {
      string(
        "preferences-general.save-here-button",
        defaultValue: "Save Here",
        comment: "Open panel prompt for choosing export location"
      )
    }
    static var sidebarAccessibilityLabel: String {
      string(
        "preferences-general.sidebar-accessibility-label",
        defaultValue: "Settings categories",
        comment: "Accessibility label for settings sidebar categories"
      )
    }
    static var sidebarSearchPlaceholder: String {
      string(
        "preferences-general.sidebar-search-placeholder",
        defaultValue: "Search settings",
        comment: "Placeholder for the settings sidebar search field"
      )
    }
    static var sidebarSearchNoResults: String {
      string(
        "preferences-general.sidebar-search-no-results",
        defaultValue: "No matching settings",
        comment: "Shown in the settings sidebar when the search matches no page"
      )
    }
    static var navigationBack: String {
      string(
        "preferences-general.navigation-back",
        defaultValue: "Back (⌘[)",
        comment: "Tooltip for preferences back navigation button"
      )
    }
    static var navigationForward: String {
      string(
        "preferences-general.navigation-forward",
        defaultValue: "Forward (⌘])",
        comment: "Tooltip for preferences forward navigation button"
      )
    }
  }

  enum PreferencesPermissions {
    static var intro: String {
      string(
        "preferences-permissions.intro",
        defaultValue: "Rockshot requires certain permissions to capture your screen and audio.",
        comment: "Introductory text for the permissions preferences tab"
      )
    }
  }

  enum PreferencesQuickAccess {
    static var pinZoomSection: String { string("preferences-quick-access.pin-zoom-section", defaultValue: "Pinned Image", comment: "Quick access section for pinned image zoom behavior") }
    static var pinZoomModeWindow: String { string("preferences-quick-access.pin-zoom-mode-window", defaultValue: "Resize window with image", comment: "Pinned image zoom mode that grows the window with the image") }
    static var pinZoomModeFixed: String { string("preferences-quick-access.pin-zoom-mode-fixed", defaultValue: "Keep window size fixed", comment: "Pinned image zoom mode that keeps a fixed viewport") }
    static var actionDisabledFootnote: String {
      string(
        "preferences-quick-access.action-disabled-footnote",
        defaultValue: "Turned off in Quick Access settings",
        comment: "Footnote shown when a card action shortcut points at an action the user removed from the card"
      )
    }
    static var positionSection: String {
      string(
        "preferences-quick-access.section-position",
        defaultValue: "Position",
        comment: "Quick access preferences section title"
      )
    }
    static var appearanceSection: String {
      string(
        "preferences-quick-access.section-appearance",
        defaultValue: "Appearance",
        comment: "Quick access preferences section title"
      )
    }
    static var hideCardWhenWindowOpenTitle: String {
      string(
        "preferences-quick-access.hide-card-when-window-open-title",
        defaultValue: "Auto-hide Opened Items",
        comment: "Quick access preferences setting title"
      )
    }
    static var hideCardWhenWindowOpenDescription: String {
      string(
        "preferences-quick-access.hide-card-when-window-open-description",
        defaultValue: "Temporarily hide the item from the stack when its window is open.",
        comment: "Quick access preferences setting description"
      )
    }
    static var animationStyleTitle: String {
      string(
        "preferences-quick-access.animation-style-title",
        defaultValue: "Animation Style",
        comment: "Quick access preferences setting title"
      )
    }
    static var animationStyleDescription: String {
      string(
        "preferences-quick-access.animation-style-description",
        defaultValue: "Choose how cards animate in and out of the stack.",
        comment: "Quick access preferences setting description"
      )
    }
    static var animationStyleSlide: String {
      string(
        "preferences-quick-access.animation-style-slide",
        defaultValue: "Slide",
        comment: "Quick access animation style option"
      )
    }
    static var animationStyleScale: String {
      string(
        "preferences-quick-access.animation-style-scale",
        defaultValue: "Scale & Fade",
        comment: "Quick access animation style option"
      )
    }

    static var behaviorsSection: String {
      string(
        "preferences-quick-access.section-behaviors",
        defaultValue: "Behaviors",
        comment: "Quick access preferences section title"
      )
    }
    static var screenEdgeTitle: String {
      string(
        "preferences-quick-access.screen-edge-title",
        defaultValue: "Screen Edge",
        comment: "Quick access preferences setting title"
      )
    }
    static var screenEdgeDescription: String {
      string(
        "preferences-quick-access.screen-edge-description",
        defaultValue: "Where the overlay appears",
        comment: "Quick access preferences setting description"
      )
    }
    static var left: String {
      string(
        "preferences-quick-access.left",
        defaultValue: "Left",
        comment: "Quick access side label"
      )
    }
    static var right: String {
      string(
        "preferences-quick-access.right",
        defaultValue: "Right",
        comment: "Quick access side label"
      )
    }
    static var overlaySizeTitle: String {
      string(
        "preferences-quick-access.overlay-size-title",
        defaultValue: "Overlay Size",
        comment: "Quick access preferences setting title"
      )
    }
    static var overlaySizeDescription: String {
      string(
        "preferences-quick-access.overlay-size-description",
        defaultValue: "Adjust the floating preview size",
        comment: "Quick access preferences setting description"
      )
    }
    static var floatingOverlayTitle: String {
      string(
        "preferences-quick-access.floating-overlay-title",
        defaultValue: "Floating Overlay",
        comment: "Quick access preferences setting title"
      )
    }
    static var floatingOverlayDescription: String {
      string(
        "preferences-quick-access.floating-overlay-description",
        defaultValue: "Show preview after capture",
        comment: "Quick access preferences setting description"
      )
    }
    static var soundEffectsTitle: String {
      string(
        "preferences-quick-access.sound-effects-title",
        defaultValue: "Sound Effects",
        comment: "Quick access preferences setting title"
      )
    }
    static var soundEffectsDescription: String {
      string(
        "preferences-quick-access.sound-effects-description",
        defaultValue: "Play sounds when the overlay appears or an action completes",
        comment: "Quick access preferences setting description"
      )
    }
    static var openInFinderAfterSaveTitle: String {
      string(
        "preferences-quick-access.open-in-finder-after-save-title",
        defaultValue: "Open in Finder After Saving",
        comment: "Quick access preferences setting title"
      )
    }
    static var openInFinderAfterSaveDescription: String {
      string(
        "preferences-quick-access.open-in-finder-after-save-description",
        defaultValue: "Show the saved file in Finder when saving from the overlay",
        comment: "Quick access preferences setting description"
      )
    }
    static var autoCloseTitle: String {
      string(
        "preferences-quick-access.auto-close-title",
        defaultValue: "Auto-close",
        comment: "Quick access preferences setting title"
      )
    }
    static var closeAfter: String {
      string(
        "preferences-quick-access.close-after",
        defaultValue: "Close after",
        comment: "Quick access slider label"
      )
    }
    static var pauseOnHoverTitle: String {
      string(
        "preferences-quick-access.pause-on-hover-title",
        defaultValue: "Pause on Hover",
        comment: "Quick access preferences setting title"
      )
    }
    static var pauseOnHoverDescription: String {
      string(
        "preferences-quick-access.pause-on-hover-description",
        defaultValue: "Pause countdown when hovering over the card",
        comment: "Quick access preferences setting description"
      )
    }
    static var dragAndDropTitle: String {
      string(
        "preferences-quick-access.drag-and-drop-title",
        defaultValue: "Drag & Drop",
        comment: "Quick access preferences setting title"
      )
    }
    static var dragAndDropDescription: String {
      string(
        "preferences-quick-access.drag-and-drop-description",
        defaultValue: "Drag captures to other apps",
        comment: "Quick access preferences setting description"
      )
    }
    static var twoFingerSwipeTitle: String {
      string(
        "preferences-quick-access.two-finger-swipe-title",
        defaultValue: "Two-finger Swipe",
        comment: "Quick access preferences setting title"
      )
    }
    static var twoFingerSwipeDescription: String {
      string(
        "preferences-quick-access.two-finger-swipe-description",
        defaultValue: "Swipe horizontally on the preview to close it",
        comment: "Quick access preferences setting description"
      )
    }
    static var swipeTowardEdgeCollapsesTitle: String {
      string(
        "preferences-quick-access.swipe-toward-edge-collapses-title",
        defaultValue: "Swipe Toward Edge to Collapse",
        comment: "Quick access preferences setting title"
      )
    }
    static var swipeTowardEdgeCollapsesDescription: String {
      string(
        "preferences-quick-access.swipe-toward-edge-collapses-description",
        defaultValue: "Tuck the preview into the screen edge instead of running the swipe action for that side. Click the strip to bring it back.",
        comment: "Quick access preferences setting description"
      )
    }
    static var swipeSensitivityTitle: String {
      string(
        "preferences-quick-access.swipe-sensitivity-title",
        defaultValue: "Swipe Sensitivity",
        comment: "Quick access preferences setting title"
      )
    }
    static var swipeSensitivityDescription: String {
      string(
        "preferences-quick-access.swipe-sensitivity-description",
        defaultValue: "Adjust how fast the card follows your trackpad swipe",
        comment: "Quick access preferences setting description"
      )
    }
    static var trackpadSwipeModeTitle: String {
      string(
        "preferences-quick-access.trackpad-swipe-mode-title",
        defaultValue: "Trackpad Swipe Direction",
        comment: "Quick access trackpad swipe mode setting title"
      )
    }
    static var trackpadSwipeModeDescription: String {
      string(
        "preferences-quick-access.trackpad-swipe-mode-description",
        defaultValue: "Choose whether the card follows your finger or moves in the opposite direction",
        comment: "Quick access trackpad swipe mode setting description"
      )
    }
    static var trackpadSwipeModeNatural: String {
      string(
        "preferences-quick-access.trackpad-swipe-mode-natural",
        defaultValue: "Natural (follow finger)",
        comment: "Quick access trackpad swipe mode option"
      )
    }
    static var trackpadSwipeModeInverted: String {
      string(
        "preferences-quick-access.trackpad-swipe-mode-inverted",
        defaultValue: "Inverted (follow scroll)",
        comment: "Quick access trackpad swipe mode option"
      )
    }
    static func closesAfter(_ seconds: Int) -> String {
      format(
        "preferences-quick-access.closes-after",
        defaultValue: "Closes after %d seconds",
        comment: "Quick access auto-close description. %d is the number of seconds.",
        seconds
      )
    }

    static var keepOpenUntilDismissed: String {
      string(
        "preferences-quick-access.keep-open",
        defaultValue: "Keep overlay open until dismissed",
        comment: "Quick access description when auto-close is disabled"
      )
    }
    static var previewSection: String {
      string(
        "preferences-quick-access.section-preview",
        defaultValue: "Preview",
        comment: "Quick access preferences section title"
      )
    }
    static var quickActionsSection: String {
      string(
        "preferences-quick-access.section-quick-actions",
        defaultValue: "Quick Actions",
        comment: "Quick access preferences section title"
      )
    }
    static var quickActionsDescription: String {
      string(
        "preferences-quick-access.quick-actions-description",
        defaultValue: "Drag list rows to reorder the context menu. Drag actions onto the preview to set card positions.",
        comment: "Quick access preferences quick actions helper text"
      )
    }
    static var resetActions: String {
      string(
        "preferences-quick-access.reset-actions",
        defaultValue: "Reset Actions",
        comment: "Quick access preferences reset button title"
      )
    }
    static var saveOrOpenAction: String {
      string(
        "preferences-quick-access.action-save-or-open",
        defaultValue: "Save / Open",
        comment: "Quick access configurable action title"
      )
    }
    static var editAction: String {
      string(
        "preferences-quick-access.action-edit",
        defaultValue: "Edit",
        comment: "Quick access configurable action title"
      )
    }
    static var pinToScreenAction: String {
      string(
        "preferences-quick-access.action-pin-to-screen",
        defaultValue: "Pin to Screen",
        comment: "Quick access configurable action title"
      )
    }
    static var optimizeAction: String {
      string(
        "preferences-quick-access.action-optimize",
        defaultValue: "Optimize",
        comment: "Quick access configurable action title for shrinking a screenshot"
      )
    }
    static var optimizePresetsSection: String {
      string(
        "preferences-quick-access.optimize-presets-section",
        defaultValue: "Optimize Presets",
        comment: "Quick access settings section listing Optimize presets"
      )
    }
    static var optimizePresetsDescription: String {
      string(
        "preferences-quick-access.optimize-presets-description",
        defaultValue: "Presets appear in the Optimize menu and the card’s context menu.",
        comment: "Footer of the Optimize presets settings section"
      )
    }
    static var optimizePresetsEmpty: String {
      string(
        "preferences-quick-access.optimize-presets-empty",
        defaultValue: "No presets yet.",
        comment: "Shown when there are no Optimize presets"
      )
    }
    static var addOptimizePreset: String {
      string(
        "preferences-quick-access.add-optimize-preset",
        defaultValue: "Add Preset",
        comment: "Button that adds an Optimize preset"
      )
    }
    static var newOptimizePresetTitle: String {
      string(
        "preferences-quick-access.new-optimize-preset-title",
        defaultValue: "New Preset",
        comment: "Title of the sheet that creates an Optimize preset"
      )
    }
    static var editOptimizePresetTitle: String {
      string(
        "preferences-quick-access.edit-optimize-preset-title",
        defaultValue: "Edit Preset",
        comment: "Title of the sheet that edits an Optimize preset"
      )
    }
    static var optimizePresetNameLabel: String {
      string(
        "preferences-quick-access.optimize-preset-name-label",
        defaultValue: "Name",
        comment: "Label of the name field in the Optimize preset editor"
      )
    }
    static var unpinAction: String {
      string(
        "preferences-quick-access.action-unpin",
        defaultValue: "Unpin",
        comment: "Quick access configurable action title"
      )
    }
    static var primaryActionBadge: String {
      string(
        "preferences-quick-access.badge-primary",
        defaultValue: "Primary",
        comment: "Quick access configurable action placement badge"
      )
    }
    static var cornerActionBadge: String {
      string(
        "preferences-quick-access.badge-corner",
        defaultValue: "Corner",
        comment: "Quick access configurable action placement badge"
      )
    }
    static var notOnCard: String {
      string(
        "preferences-quick-access.not-on-card",
        defaultValue: "Not on card",
        comment: "Quick access configurable action placement badge when action is not assigned to the preview card"
      )
    }
    static var slotCenterTop: String {
      string(
        "preferences-quick-access.slot-center-top",
        defaultValue: "Center top",
        comment: "Quick access preview placement slot title"
      )
    }
    static var slotCenterBottom: String {
      string(
        "preferences-quick-access.slot-center-bottom",
        defaultValue: "Center bottom",
        comment: "Quick access preview placement slot title"
      )
    }
    static var slotTopRight: String {
      string(
        "preferences-quick-access.slot-top-right",
        defaultValue: "Top right",
        comment: "Quick access preview placement slot title"
      )
    }
    static var slotTopLeft: String {
      string(
        "preferences-quick-access.slot-top-left",
        defaultValue: "Top left",
        comment: "Quick access preview placement slot title"
      )
    }
    static var slotBottomLeft: String {
      string(
        "preferences-quick-access.slot-bottom-left",
        defaultValue: "Bottom left",
        comment: "Quick access preview placement slot title"
      )
    }
    static var slotBottomRight: String {
      string(
        "preferences-quick-access.slot-bottom-right",
        defaultValue: "Bottom right",
        comment: "Quick access preview placement slot title"
      )
    }
    static var swipeActionsSection: String {
      string(
        "preferences-quick-access.section-swipe-actions",
        defaultValue: "Swipe Actions",
        comment: "Quick access preferences section title for swipe action zones"
      )
    }
    static var swipeLeftAction: String {
      string(
        "preferences-quick-access.swipe-left-action",
        defaultValue: "Swipe Left",
        comment: "Quick access swipe direction label"
      )
    }
    static var swipeRightAction: String {
      string(
        "preferences-quick-access.swipe-right-action",
        defaultValue: "Swipe Right",
        comment: "Quick access swipe direction label"
      )
    }
    static var swipeActionDismiss: String {
      string(
        "preferences-quick-access.swipe-action-dismiss",
        defaultValue: "Dismiss",
        comment: "Quick access swipe action label for dismiss behavior"
      )
    }
    static var swipeActionsDescription: String {
      string(
        "preferences-quick-access.swipe-actions-description",
        defaultValue: "Drag actions onto the circular swipe targets to choose what runs after a two-finger swipe.",
        comment: "Quick access swipe actions helper text"
      )
    }
    static var swipeZoneResetToDismiss: String {
      string(
        "preferences-quick-access.swipe-zone-reset-to-dismiss",
        defaultValue: "Reset to Dismiss",
        comment: "Quick access swipe zone context menu reset action"
      )
    }
    static var swipeZoneClearAction: String {
      string(
        "preferences-quick-access.swipe-zone-clear-action",
        defaultValue: "Clear Action",
        comment: "Quick access swipe zone context menu clear action"
      )
    }
  }

  enum PreferencesCapture {
    static var appWindowsSection: String {
      string(
        "preferences-capture.section-app-windows",
        defaultValue: "App Windows",
        comment: "Capture preferences section title"
      )
    }
    static var desktopSection: String {
      string(
        "preferences-capture.section-desktop",
        defaultValue: "Desktop",
        comment: "Capture preferences section title"
      )
    }
    static var screenshotFormatSection: String {
      string(
        "preferences-capture.section-screenshot-format",
        defaultValue: "Format",
        comment: "Capture preferences section title"
      )
    }
    static var screenshotPresetSection: String {
      string(
        "preferences-capture.section-screenshot-preset",
        defaultValue: "Preset",
        comment: "Capture preferences section title"
      )
    }

    static var scrollingCaptureSection: String {
      string(
        "preferences-capture.section-scrolling-capture",
        defaultValue: "Scrolling Capture",
        comment: "Capture preferences section title"
      )
    }
    static var outputNamingSection: String {
      string(
        "preferences-capture.section-output-naming",
        defaultValue: "Output Naming",
        comment: "Capture preferences section title"
      )
    }
    static var recordingFormatSection: String {
      string(
        "preferences-capture.section-recording-format",
        defaultValue: "Recording Format",
        comment: "Capture preferences section title"
      )
    }
    static var recordingQualitySection: String {
      string(
        "preferences-capture.section-recording-quality",
        defaultValue: "Recording Quality",
        comment: "Capture preferences section title"
      )
    }
    static var recordingBehaviorSection: String {
      string(
        "preferences-capture.section-recording-behavior",
        defaultValue: "Recording Behavior",
        comment: "Capture preferences section title"
      )
    }
    static var recordingControlsSection: String {
      string(
        "preferences-capture.section-recording-controls",
        defaultValue: "Recording Controls",
        comment: "Capture preferences section title"
      )
    }
    static var mouseHighlightSection: String {
      string(
        "preferences-capture.section-mouse-highlight",
        defaultValue: "Mouse Highlight",
        comment: "Capture preferences section title"
      )
    }
    static var keystrokeOverlaySection: String {
      string(
        "preferences-capture.section-keystroke-overlay",
        defaultValue: "Keystroke Overlay",
        comment: "Capture preferences section title"
      )
    }
    static var audioSection: String {
      string(
        "preferences-capture.section-audio",
        defaultValue: "Audio",
        comment: "Capture preferences section title"
      )
    }
    static var afterCaptureSection: String {
      string(
        "preferences-capture.section-after-capture",
        defaultValue: "After Capture & Recording",
        comment: "Capture preferences section title"
      )
    }

    static var includeInScreenshotsTitle: String {
      string(
        "preferences-capture.include-in-screenshots-title",
        defaultValue: "Include in Screenshots",
        comment: "Capture preferences setting title"
      )
    }
    static var includeInScreenshotsDescription: String {
      string(
        "preferences-capture.include-in-screenshots-description",
        defaultValue: "Show Rockshot windows such as Annotate in captured images",
        comment: "Capture preferences setting description"
      )
    }
    static var includeInRecordingsTitle: String {
      string(
        "preferences-capture.include-in-recordings-title",
        defaultValue: "Include in Recordings",
        comment: "Capture preferences setting title"
      )
    }
    static var includeInRecordingsDescription: String {
      string(
        "preferences-capture.include-in-recordings-description",
        defaultValue: "Show Rockshot windows such as Annotate in recorded videos",
        comment: "Capture preferences setting description"
      )
    }
    static var hideDesktopIconsTitle: String {
      string(
        "preferences-capture.hide-desktop-icons-title",
        defaultValue: "Hide desktop icons",
        comment: "Capture preferences setting title"
      )
    }
    static var hideDesktopIconsDescription: String {
      string(
        "preferences-capture.hide-desktop-icons-description",
        defaultValue: "Temporarily hide icons during capture",
        comment: "Capture preferences setting description"
      )
    }
    static var hideDesktopWidgetsTitle: String {
      string(
        "preferences-capture.hide-desktop-widgets-title",
        defaultValue: "Hide desktop widgets",
        comment: "Capture preferences setting title"
      )
    }
    static var hideDesktopWidgetsDescription: String {
      string(
        "preferences-capture.hide-desktop-widgets-description",
        defaultValue: "Temporarily hide widgets during capture",
        comment: "Capture preferences setting description"
      )
    }
    static var showSelectionAreaOverlayTitle: String {
      string(
        "preferences-capture.show-selection-area-overlay-title",
        defaultValue: "Show selection area overlay",
        comment: "Capture preferences setting title"
      )
    }
    static var showSelectionAreaOverlayDescription: String {
      string(
        "preferences-capture.show-selection-area-overlay-description",
        defaultValue: "Dim the background outside the selection area during capture",
        comment: "Capture preferences setting description"
      )
    }
    static var autoDetectWindowUnderCursorTitle: String {
      string(
        "preferences-capture.auto-detect-window-under-cursor-title",
        defaultValue: "Automatically detect window under cursor",
        comment: "Capture preferences setting title"
      )
    }
    static var autoDetectWindowUnderCursorDescription: String {
      string(
        "preferences-capture.auto-detect-window-under-cursor-description",
        defaultValue: "Highlight and select the window under the cursor without pressing a key first; drag to draw a manual selection instead",
        comment: "Capture preferences setting description"
      )
    }
    static var autoDetectElementUnderCursorTitle: String {
      string(
        "preferences-capture.auto-detect-element-under-cursor-title",
        defaultValue: "Also detect specific elements, not just windows",
        comment: "Capture preferences setting title"
      )
    }
    static var autoDetectElementUnderCursorDescription: String {
      string(
        "preferences-capture.auto-detect-element-under-cursor-description",
        defaultValue: "Highlight a specific button, popup, or webpage element when hovering, instead of the whole window. Requires the setting above.",
        comment: "Capture preferences setting description"
      )
    }
    static var reverseMagnifierZoomDirectionTitle: String {
      string(
        "preferences-capture.reverse-magnifier-zoom-direction-title",
        defaultValue: "Reverse magnifier zoom direction",
        comment: "Capture preferences setting title"
      )
    }
    static var reverseMagnifierZoomDirectionDescription: String {
      string(
        "preferences-capture.reverse-magnifier-zoom-direction-description",
        defaultValue: "Invert the scroll wheel zoom direction (scroll down to zoom in)",
        comment: "Capture preferences setting description"
      )
    }
    static var showMagnifierByDefaultTitle: String {
      string(
        "preferences-capture.show-magnifier-by-default-title",
        defaultValue: "Show magnifier by default",
        comment: "Capture preferences setting title"
      )
    }
    static var showMagnifierByDefaultDescription: String {
      string(
        "preferences-capture.show-magnifier-by-default-description",
        defaultValue: "Start area selection with the magnifier already active, instead of requiring ⌘+scroll",
        comment: "Capture preferences setting description"
      )
    }
    static var showMagnifierColorPanelTitle: String {
      string(
        "preferences-capture.show-magnifier-color-panel-title",
        defaultValue: "Show color picker panel",
        comment: "Capture preferences setting title"
      )
    }
    static var showMagnifierColorPanelDescription: String {
      string(
        "preferences-capture.show-magnifier-color-panel-description",
        defaultValue: "Show the color swatch and hex value below the magnifier preview; turn off to keep only the pixel grid and crosshair",
        comment: "Capture preferences setting description"
      )
    }
    static var magnifierSizeTitle: String {
      string(
        "preferences-capture.magnifier-size-title",
        defaultValue: "Magnifier size",
        comment: "Capture preferences setting title"
      )
    }
    static var magnifierSizeDescription: String {
      string(
        "preferences-capture.magnifier-size-description",
        defaultValue: "Size of the magnifier preview and the color picker panel below it",
        comment: "Capture preferences setting description"
      )
    }
    static var magnifierSizeSmall: String {
      string(
        "preferences-capture.magnifier-size.small",
        defaultValue: "Small",
        comment: "Magnifier size option"
      )
    }
    static var magnifierSizeMedium: String {
      string(
        "preferences-capture.magnifier-size.medium",
        defaultValue: "Medium",
        comment: "Magnifier size option"
      )
    }
    static var magnifierSizeLarge: String {
      string(
        "preferences-capture.magnifier-size.large",
        defaultValue: "Large",
        comment: "Magnifier size option"
      )
    }
    static var overlaySection: String {
      string(
        "preferences-capture.overlay-section",
        defaultValue: "Overlay",
        comment: "Capture preferences section title"
      )
    }
    static var magnifierZoomSection: String {
      string(
        "preferences-capture.magnifier-zoom-section",
        defaultValue: "Magnifier Zoom",
        comment: "Capture preferences section title"
      )
    }
    static var showCursorTitle: String {
      string(
        "preferences-capture.show-cursor-title",
        defaultValue: "Show cursor",
        comment: "Capture preferences setting title"
      )
    }
    static var showCursorDescription: String {
      string(
        "preferences-capture.show-cursor-description",
        defaultValue: "Include mouse pointer in captured screenshots",
        comment: "Capture preferences setting description"
      )
    }
    static var includeWindowShadowTitle: String {
      string(
        "preferences-capture.include-window-shadow-title",
        defaultValue: "Include window shadow",
        comment: "Capture preferences setting title"
      )
    }
    static var includeWindowShadowDescription: String {
      string(
        "preferences-capture.include-window-shadow-description",
        defaultValue: "Show the window drop shadow in Application Capture",
        comment: "Capture preferences setting description"
      )
    }
    static var freezeAreaTitle: String {
      string(
        "preferences-capture.freeze-area-title",
        defaultValue: "Freeze screen",
        comment: "Capture preferences setting title"
      )
    }
    static var freezeAreaDescription: String {
      string(
        "preferences-capture.freeze-area-description",
        defaultValue: "Freeze the screen while selecting. Enable to hold a still snapshot.",
        comment: "Capture preferences setting description"
      )
    }
    static var delayedCaptureTitle: String {
      string(
        "preferences-capture.delayed-capture-title",
        defaultValue: "Delayed capture countdown",
        comment: "Capture preferences setting title"
      )
    }
    static var delayedCaptureDescription: String {
      string(
        "preferences-capture.delayed-capture-description",
        defaultValue: "How long Delayed Capture waits before taking the screenshot. Open menus or hover states during the countdown.",
        comment: "Capture preferences setting description"
      )
    }
    static func delayedCaptureSeconds(_ seconds: Int) -> String {
      format(
        "preferences-capture.delayed-capture-seconds",
        defaultValue: "%d seconds",
        comment: "Delayed capture countdown option. %d is the number of seconds.",
        seconds
      )
    }
    static var livePassthroughTitle: String {
      string(
        "preferences-capture.live-passthrough-title",
        defaultValue: "Hover passthrough",
        comment: "Capture preferences setting title"
      )
    }
    static var livePassthroughDescription: String {
      string(
        "preferences-capture.live-passthrough-description",
        defaultValue: "Freeze interaction with apps beneath so visible tooltips and hover states can be captured. Requires Accessibility permission.",
        comment: "Capture preferences setting description"
      )
    }
    static var livePassthroughPermissionHint: String {
      string(
        "preferences-capture.live-passthrough-permission-hint",
        defaultValue: "Hover passthrough needs Accessibility permission to observe global mouse and keyboard events.",
        comment: "Capture preferences permission hint"
      )
    }
    static var recordingStudioModeTitle: String {
      string(
        "preferences-capture.recording-studio-mode-title",
        defaultValue: "Studio Recording",
        comment: "Recording preferences setting title"
      )
    }
    static var recordingStudioModeDescription: String {
      string(
        "preferences-capture.recording-studio-mode-description",
        defaultValue: "Edit the cursor after recording in the Video Editor. Saved videos take a few extra seconds to process after you stop.",
        comment: "Recording preferences setting description"
      )
    }
    static var recordingShowCursorDescription: String {
      string(
        "preferences-capture.recording-show-cursor-description",
        defaultValue: "Include mouse pointer in recorded videos and GIFs",
        comment: "Recording preferences setting description"
      )
    }
    static var recordingDimNonSelectedAreaTitle: String {
      string(
        "preferences-capture.recording-dim-non-selected-area-title",
        defaultValue: "Dim Non-Selected Area",
        comment: "Recording preferences setting title"
      )
    }
    static var recordingDimNonSelectedAreaDescription: String {
      string(
        "preferences-capture.recording-dim-non-selected-area-description",
        defaultValue: "Darken everything outside the recording region while recording so the captured area stands out. Turn off to keep other windows fully visible and usable during recording.",
        comment: "Recording preferences setting description"
      )
    }
    static var recordingShowAreaBorderTitle: String {
      string(
        "preferences-capture.recording-show-area-border-title",
        defaultValue: "Show Recording Area Border",
        comment: "Recording preferences setting title"
      )
    }
    static var recordingShowAreaBorderDescription: String {
      string(
        "preferences-capture.recording-show-area-border-description",
        defaultValue: "Draw a thin frame around the recording region while recording so you always know what is captured. The frame is not included in the video.",
        comment: "Recording preferences setting description"
      )
    }
    static var imageFormatTitle: String {
      string(
        "preferences-capture.image-format-title",
        defaultValue: "Image Format",
        comment: "Capture preferences setting title"
      )
    }
    static var imageFormatDescription: String {
      string(
        "preferences-capture.image-format-description",
        defaultValue: "Output format for captured screenshots",
        comment: "Capture preferences setting description"
      )
    }
    static var clipboardContentTitle: String {
      string(
        "preferences-capture.clipboard-content-title",
        defaultValue: "Clipboard content",
        comment: "Capture preferences setting title"
      )
    }
    static var clipboardContentDescription: String {
      string(
        "preferences-capture.clipboard-content-description",
        defaultValue: "What copied images put on the clipboard. Choose Image only if pasting into a remote desktop (Citrix, RDP) or a terminal adds a file instead of an inline image",
        comment: "Capture preferences setting description"
      )
    }
    static var clipboardContentImageAndFile: String {
      string(
        "preferences-capture.clipboard-content.image-and-file",
        defaultValue: "Image and file",
        comment: "Clipboard content option: image data plus a file reference"
      )
    }
    static var clipboardContentImageOnly: String {
      string(
        "preferences-capture.clipboard-content.image-only",
        defaultValue: "Image only",
        comment: "Clipboard content option: image data without a file reference"
      )
    }
    static var webpWarning: String {
      string(
        "preferences-capture.webp-warning",
        defaultValue: "WebP encoding is slower than other formats. For faster capture speed, consider using PNG or JPEG.",
        comment: "Warning shown when WebP screenshot format is selected"
      )
    }
    static func imageFormatUnavailableOption(_ format: String) -> String {
      L10n.format(
        "preferences-capture.image-format-unavailable-option",
        defaultValue: "%@ (not supported on this Mac)",
        comment: "Screenshot format menu item for a format this macOS cannot encode. %@ is the format name, e.g. AVIF.",
        format
      )
    }
    static func imageFormatUnavailableNote(_ format: String) -> String {
      L10n.format(
        "preferences-capture.image-format-unavailable-note",
        defaultValue: "This version of macOS can't encode %@ images. Rockshot saves screenshots as PNG until you choose another format.",
        comment: "Warning shown when the saved screenshot format cannot be encoded on this macOS. %@ is the format name, e.g. AVIF.",
        format
      )
    }
    static var jpegCutoutNote: String {
      string(
        "preferences-capture.jpeg-cutout-note",
        defaultValue: "Object cutout captures require transparency. Rockshot will save them as PNG even when JPEG is selected.",
        comment: "Informational note shown when JPEG screenshot format is selected"
      )
    }
    static var defaultPresetTitle: String {
      string(
        "preferences-capture.default-preset-title",
        defaultValue: "Default Preset",
        comment: "Capture preferences setting title"
      )
    }
    static var defaultPresetRecentBackdrop: String {
      string(
        "preferences-capture.default-preset-recent-backdrop",
        defaultValue: "Recent Backdrop",
        comment: "Default preset menu item: apply the backdrop last used in the editor to every screenshot"
      )
    }
    static var defaultPresetDescription: String {
      string(
        "preferences-capture.default-preset-description",
        defaultValue: "Apply an Annotate preset right after each screenshot capture",
        comment: "Capture preferences setting description"
      )
    }

    static var showSessionHintsTitle: String {
      string(
        "preferences-capture.show-session-hints-title",
        defaultValue: "Show Session Hints",
        comment: "Capture preferences setting title"
      )
    }
    static var showSessionHintsDescription: String {
      string(
        "preferences-capture.show-session-hints-description",
        defaultValue: "Keep guidance visible when starting a scrolling capture session",
        comment: "Capture preferences setting description"
      )
    }
    static var scrollingCaptureInfo: String {
      string(
        "preferences-capture.scrolling-capture-info",
        defaultValue: "Best results come from selecting only the moving content, then scrolling in one direction at a steady pace.",
        comment: "Informational note for scrolling capture preferences"
      )
    }
    static var screenshotTemplateTitle: String {
      string(
        "preferences-capture.screenshot-template-title",
        defaultValue: "Screenshot Template",
        comment: "Capture preferences setting title"
      )
    }
    static var screenshotTemplateDescription: String {
      string(
        "preferences-capture.screenshot-template-description",
        defaultValue: "Pattern for auto-saved screenshot filename or subfolder path",
        comment: "Capture preferences setting description"
      )
    }
    static var recordingTemplateTitle: String {
      string(
        "preferences-capture.recording-template-title",
        defaultValue: "Recording Template",
        comment: "Capture preferences setting title"
      )
    }
    static var recordingTemplateDescription: String {
      string(
        "preferences-capture.recording-template-description",
        defaultValue: "Pattern for auto-saved recording filename or subfolder path",
        comment: "Capture preferences setting description"
      )
    }
    static var availableTokens: String {
      string(
        "preferences-capture.available-tokens",
        defaultValue: "Available tokens: {datetime}, {date}, {year}, {yearShort}, {month}, {monthName}, {monthShort}, {day}, {time}, {ms}, {timestamp}, {type}, {appName}. Use / to create subfolders.",
        comment: "Informational text listing available filename template tokens"
      )
    }
    static func screenshotPreview(_ preview: String) -> String {
      format(
        "preferences-capture.screenshot-preview",
        defaultValue: "Screenshot preview: %@",
        comment: "Filename template preview label. %@ is the preview filename.",
        preview
      )
    }

    static func recordingPreview(_ preview: String) -> String {
      format(
        "preferences-capture.recording-preview",
        defaultValue: "Recording preview: %@",
        comment: "Filename template preview label. %@ is the preview filename.",
        preview
      )
    }

    static var resetNamingDefaults: String {
      string(
        "preferences-capture.reset-naming-defaults",
        defaultValue: "Reset Naming Defaults",
        comment: "Button title to reset filename templates"
      )
    }
    static var videoFormatTitle: String {
      string(
        "preferences-capture.video-format-title",
        defaultValue: "Video Format",
        comment: "Capture preferences setting title"
      )
    }
    static var videoFormatDescription: String {
      string(
        "preferences-capture.video-format-description",
        defaultValue: "MOV offers better quality. MP4 provides wider compatibility.",
        comment: "Capture preferences setting description"
      )
    }
    static var frameRateTitle: String {
      string(
        "preferences-capture.frame-rate-title",
        defaultValue: "Frame Rate",
        comment: "Capture preferences setting title"
      )
    }
    static var frameRateDescription: String {
      string(
        "preferences-capture.frame-rate-description",
        defaultValue: "Higher FPS for smoother motion",
        comment: "Capture preferences setting description"
      )
    }
    static var maxResolutionTitle: String {
      string(
        "preferences-capture.max-resolution-title",
        defaultValue: "Max Resolution",
        comment: "Capture preferences setting title"
      )
    }
    static var maxResolutionDescription: String {
      string(
        "preferences-capture.max-resolution-description",
        defaultValue: "Improves H.264 browser compatibility by limiting recording resolution.",
        comment: "Capture preferences setting description"
      )
    }
    static var qualityTitle: String {
      string(
        "preferences-capture.quality-title",
        defaultValue: "Quality",
        comment: "Capture preferences setting title"
      )
    }
    static var qualityDescription: String {
      string(
        "preferences-capture.quality-description",
        defaultValue: "Higher quality = larger file size",
        comment: "Capture preferences setting description"
      )
    }
    static var gifQualityTitle: String {
      string(
        "preferences-capture.gif-quality-title",
        defaultValue: "GIF Quality",
        comment: "Capture preferences GIF recording quality preset picker title"
      )
    }
    static var rememberLastAreaTitle: String {
      string(
        "preferences-capture.remember-last-area-title",
        defaultValue: "Remember Last Area",
        comment: "Capture preferences setting title"
      )
    }
    static var rememberLastAreaDescription: String {
      string(
        "preferences-capture.remember-last-area-description",
        defaultValue: "Restore previous recording area on next capture",
        comment: "Capture preferences setting description"
      )
    }
    static var hoverBarVisibleTitle: String {
      string(
        "preferences-capture.hover-bar-visible-title",
        defaultValue: "Show Floating Controls",
        comment: "Capture preferences setting title"
      )
    }
    static var hoverBarVisibleDescription: String {
      string(
        "preferences-capture.hover-bar-visible-description",
        defaultValue: "Display controls on screen during recording. When hidden, use the menu bar icon to stop.",
        comment: "Capture preferences setting description"
      )
    }
    static var menuBarTimeTitle: String {
      string(
        "preferences-capture.menu-bar-time-title",
        defaultValue: "Show Timer in Menu Bar",
        comment: "Capture preferences setting title"
      )
    }
    static var menuBarTimeDescription: String {
      string(
        "preferences-capture.menu-bar-time-description",
        defaultValue: "Display elapsed duration next to the status icon.",
        comment: "Capture preferences setting description"
      )
    }
    static var highlightSizeTitle: String {
      string(
        "preferences-capture.highlight-size-title",
        defaultValue: "Highlight Size",
        comment: "Capture preferences setting title"
      )
    }
    static func highlightSizeDescription(_ pixels: Int) -> String {
      format(
        "preferences-capture.highlight-size-description",
        defaultValue: "Diameter of ripple effect (%dpx)",
        comment: "Mouse highlight size description. %d is the pixel size.",
        pixels
      )
    }

    static var animationDurationTitle: String {
      string(
        "preferences-capture.animation-duration-title",
        defaultValue: "Animation Duration",
        comment: "Capture preferences setting title"
      )
    }
    static func animationDurationDescription(_ seconds: String) -> String {
      format(
        "preferences-capture.animation-duration-description",
        defaultValue: "Ripple expand speed (%@s)",
        comment: "Mouse highlight animation duration description. %@ is the formatted seconds value.",
        seconds
      )
    }

    static var rippleCountTitle: String {
      string(
        "preferences-capture.ripple-count-title",
        defaultValue: "Ripple Count",
        comment: "Capture preferences setting title"
      )
    }
    static var rippleCountDescription: String {
      string(
        "preferences-capture.ripple-count-description",
        defaultValue: "Number of expanding rings",
        comment: "Capture preferences setting description"
      )
    }
    static var highlightColorTitle: String {
      string(
        "preferences-capture.highlight-color-title",
        defaultValue: "Highlight Color",
        comment: "Capture preferences setting title"
      )
    }
    static var highlightColorDescription: String {
      string(
        "preferences-capture.highlight-color-description",
        defaultValue: "Color of click rings",
        comment: "Capture preferences setting description"
      )
    }
    static var opacityTitle: String {
      string(
        "preferences-capture.opacity-title",
        defaultValue: "Opacity",
        comment: "Capture preferences setting title"
      )
    }
    static func opacityDescription(_ percent: Int) -> String {
      format(
        "preferences-capture.opacity-description",
        defaultValue: "Ring transparency (%d%%)",
        comment: "Mouse highlight opacity description. %d is the percentage.",
        percent
      )
    }

    static var fontSizeTitle: String {
      string(
        "preferences-capture.font-size-title",
        defaultValue: "Font Size",
        comment: "Capture preferences setting title"
      )
    }
    static func fontSizeDescription(_ points: Int) -> String {
      format(
        "preferences-capture.font-size-description",
        defaultValue: "Badge text size (%dpt)",
        comment: "Keystroke overlay font size description. %d is the font size in points.",
        points
      )
    }

    static var positionTitle: String {
      string(
        "preferences-capture.position-title",
        defaultValue: "Position",
        comment: "Capture preferences setting title"
      )
    }
    static var positionDescription: String {
      string(
        "preferences-capture.position-description",
        defaultValue: "Badge placement in recording area",
        comment: "Capture preferences setting description"
      )
    }
    static var displayDurationTitle: String {
      string(
        "preferences-capture.display-duration-title",
        defaultValue: "Display Duration",
        comment: "Capture preferences setting title"
      )
    }
    static func displayDurationDescription(_ seconds: String) -> String {
      format(
        "preferences-capture.display-duration-description",
        defaultValue: "Time before badge fades (%@s)",
        comment: "Keystroke overlay display duration description. %@ is the formatted seconds value.",
        seconds
      )
    }

    static var systemAudioTitle: String {
      string(
        "preferences-capture.system-audio-title",
        defaultValue: "System Audio",
        comment: "Capture preferences setting title"
      )
    }
    static var systemAudioDescription: String {
      string(
        "preferences-capture.system-audio-description",
        defaultValue: "Capture sounds from apps",
        comment: "Capture preferences setting description"
      )
    }
    static var microphoneDescription: String {
      string(
        "preferences-capture.microphone-description",
        defaultValue: "Capture your voice",
        comment: "Capture preferences setting description"
      )
    }
    static var microphoneInputTitle: String {
      string(
        "preferences-capture.microphone-input-title",
        defaultValue: "Microphone Input",
        comment: "Capture preferences setting title"
      )
    }
    static var microphoneInputDescription: String {
      string(
        "preferences-capture.microphone-input-description",
        defaultValue: "Choose the built-in or external microphone used for recordings",
        comment: "Capture preferences setting description"
      )
    }
    static var removeBackground: String {
      string(
        "preferences-capture.remove-background",
        defaultValue: "Remove Background",
        comment: "Caption label for background removal settings"
      )
    }
    static var autoCropSubjectTitle: String {
      string(
        "preferences-capture.auto-crop-subject-title",
        defaultValue: "Auto-Crop Subject",
        comment: "Capture preferences setting title"
      )
    }
    static var autoCropSubjectDescription: String {
      string(
        "preferences-capture.auto-crop-subject-description",
        defaultValue: "Applies to background removal in capture and Annotate",
        comment: "Capture preferences setting description"
      )
    }
    static var ocrTab: String {
      string(
        "preferences-capture.ocr-tab",
        defaultValue: "OCR",
        comment: "Capture preferences pane title for the OCR (text extraction) tab"
      )
    }
    static var ocrNotificationsSection: String {
      string(
        "preferences-capture.ocr-notifications-section",
        defaultValue: "Notifications",
        comment: "Capture preferences section title grouping OCR notification settings"
      )
    }
    static var ocrTextActionsSection: String {
      string(
        "preferences-capture.ocr-text-actions-section",
        defaultValue: "Text Actions",
        comment: "Capture preferences section title grouping actions performed on recognized OCR text"
      )
    }
    static var ocrNotificationAllowHint: String {
      string(
        "preferences-capture.ocr-notification-allow-hint",
        defaultValue: "Allow notifications so Rockshot can show you the recognized text.",
        comment: "Hint shown in OCR preferences when macOS notification permission has not been requested yet"
      )
    }
    static var ocrNotificationAllowAction: String {
      string(
        "preferences-capture.ocr-notification-allow-action",
        defaultValue: "Allow",
        comment: "Button title that asks macOS for notification permission"
      )
    }
    static var ocrNotificationDeniedHint: String {
      string(
        "preferences-capture.ocr-notification-denied-hint",
        defaultValue: "Notifications are turned off for Rockshot in System Settings. OCR still works and copies text to the clipboard.",
        comment: "Hint shown in OCR preferences when macOS notification permission is denied"
      )
    }
    static var ocrSuccessNotificationTitle: String {
      string(
        "preferences-capture.ocr-success-notification-title",
        defaultValue: "OCR Notifications",
        comment: "Capture preferences setting title"
      )
    }
    static var ocrSuccessNotificationDescription: String {
      string(
        "preferences-capture.ocr-success-notification-description",
        defaultValue: "Show a system notification with the recognized text after OCR",
        comment: "Capture preferences setting description"
      )
    }
    static var ocrLinkDetectionTitle: String {
      string(
        "preferences-capture.ocr-link-detection-title",
        defaultValue: "Detect Links",
        comment: "Capture preferences setting title"
      )
    }
    static var ocrLinkDetectionDescription: String {
      string(
        "preferences-capture.ocr-link-detection-description",
        defaultValue: "Offer to open web links found in captured text",
        comment: "Capture preferences setting description"
      )
    }

    // MARK: - OCR Model

    static var ocrModelSection: String {
      string(
        "preferences-capture.ocr-model-section",
        defaultValue: "OCR Model",
        comment: "Capture preferences section title for OCR model selection and management"
      )
    }
    static var ocrModelBuiltinTitle: String {
      string(
        "preferences-capture.ocr-model-builtin-title",
        defaultValue: "Built-in OCR",
        comment: "OCR model list row title for the Apple Vision model bundled with macOS"
      )
    }
    static var ocrModelBuiltinDescription: String {
      string(
        "preferences-capture.ocr-model-builtin-description",
        defaultValue: "Apple Vision on-device recognition",
        comment: "OCR model list row subtitle describing the built-in Apple Vision model"
      )
    }
    static var ocrModelDefaultBadge: String {
      string(
        "preferences-capture.ocr-model-default-badge",
        defaultValue: "Default",
        comment: "Badge shown on the built-in OCR model row marking it as the default"
      )
    }
    static var ocrModelCustomBadge: String {
      string(
        "preferences-capture.ocr-model-custom-badge",
        defaultValue: "Custom",
        comment: "Badge shown on user-added custom OCR endpoint rows"
      )
    }
    static var ocrModelRemove: String {
      string(
        "preferences-capture.ocr-model-remove",
        defaultValue: "Remove",
        comment: "Button or menu item title that removes an OCR model"
      )
    }
    static var ocrModelRemoveCustomTitle: String {
      string(
        "preferences-capture.ocr-model-remove-custom-title",
        defaultValue: "Remove Custom Model?",
        comment: "Confirmation alert title shown before removing a custom OCR endpoint"
      )
    }
    static func ocrModelRemoveCustomMessage(_ modelName: String) -> String {
      format(
        "preferences-capture.ocr-model-remove-custom-message",
        defaultValue: "“%@” and its stored API key will be deleted.",
        comment: "Confirmation alert message shown before removing a custom OCR endpoint. %@ is the model name.",
        modelName
      )
    }

    static var ocrModelAddCustom: String {
      string(
        "preferences-capture.ocr-model-add-custom",
        defaultValue: "Add Custom Model…",
        comment: "Button title that opens the sheet to add a custom OCR endpoint"
      )
    }
    static var ocrModelEdit: String {
      string(
        "preferences-capture.ocr-model-edit",
        defaultValue: "Edit",
        comment: "Menu item title that opens the edit sheet for a custom OCR endpoint"
      )
    }
    static var ocrModelTestConnection: String {
      string(
        "preferences-capture.ocr-model-test-connection",
        defaultValue: "Test Connection",
        comment: "Button or menu item title that probes a custom OCR endpoint"
      )
    }
    static var ocrModelTestSuccessTitle: String {
      string(
        "preferences-capture.ocr-model-test-success-title",
        defaultValue: "Connection Successful",
        comment: "Alert title shown when a custom OCR endpoint test succeeds"
      )
    }
    static var ocrModelTestFailedTitle: String {
      string(
        "preferences-capture.ocr-model-test-failed-title",
        defaultValue: "Connection Failed",
        comment: "Alert title shown when a custom OCR endpoint test fails"
      )
    }
    static func ocrModelTestSuccessLatency(_ milliseconds: Int) -> String {
      format(
        "preferences-capture.ocr-model-test-success-latency",
        defaultValue: "Connected (%d ms)",
        comment: "Message shown when a custom OCR endpoint test succeeds. %d is the latency in milliseconds.",
        milliseconds
      )
    }

    static var ocrModelSheetAddTitle: String {
      string(
        "preferences-capture.ocr-model-sheet-add-title",
        defaultValue: "Add Custom Model",
        comment: "Title of the sheet that adds a custom OCR endpoint"
      )
    }
    static var ocrModelSheetEditTitle: String {
      string(
        "preferences-capture.ocr-model-sheet-edit-title",
        defaultValue: "Edit Custom Model",
        comment: "Title of the sheet that edits a custom OCR endpoint"
      )
    }
    static var ocrModelSheetDescription: String {
      string(
        "preferences-capture.ocr-model-sheet-description",
        defaultValue: "Connect an OpenAI-compatible endpoint — LLM APIs, Ollama, vLLM, or LM Studio.",
        comment: "Description text at the top of the custom OCR endpoint sheet"
      )
    }
    static var ocrModelSheetName: String {
      string(
        "preferences-capture.ocr-model-sheet-name",
        defaultValue: "Name",
        comment: "Field label for the custom OCR endpoint display name"
      )
    }
    static var ocrModelSheetBaseURL: String {
      string(
        "preferences-capture.ocr-model-sheet-base-url",
        defaultValue: "Server / API Base URL",
        comment: "Field label for the custom OCR endpoint base URL"
      )
    }
    static var ocrModelSheetModelIdentifier: String {
      string(
        "preferences-capture.ocr-model-sheet-model-identifier",
        defaultValue: "Model Identifier",
        comment: "Field label for the provider-side model name of a custom OCR endpoint"
      )
    }
    static var ocrModelSheetAPIKey: String {
      string(
        "preferences-capture.ocr-model-sheet-api-key",
        defaultValue: "API Key (optional)",
        comment: "Field label for the custom OCR endpoint API key"
      )
    }
    static var ocrModelSheetAPIKeyKeepHint: String {
      string(
        "preferences-capture.ocr-model-sheet-api-key-keep-hint",
        defaultValue: "Leave blank to keep the existing key.",
        comment: "Hint shown when editing a custom OCR endpoint that already has an API key"
      )
    }
    static var ocrModelSheetPrompt: String {
      string(
        "preferences-capture.ocr-model-sheet-prompt",
        defaultValue: "Prompt (optional)",
        comment: "Field label for the custom OCR endpoint prompt override"
      )
    }
    static var selectionDesktopSection: String {
      string(
        "preferences-capture.section-selection-desktop",
        defaultValue: "Selection & Desktop",
        comment: "Capture preferences section title for window detection and desktop visibility"
      )
    }
    static var moreGeneralOptions: String {
      string(
        "preferences-capture.more-general-options",
        defaultValue: "More General Options (Magnifier, Naming & App Windows)",
        comment: "Collapsible group label for secondary general capture preferences"
      )
    }
    static var screenshotOptionsSection: String {
      string(
        "preferences-capture.section-screenshot-options",
        defaultValue: "Screenshot Options",
        comment: "Capture preferences section title for screenshot options"
      )
    }
    static var moreScreenshotOptions: String {
      string(
        "preferences-capture.more-screenshot-options",
        defaultValue: "More Screenshot Options",
        comment: "Collapsible group label for secondary screenshot preferences"
      )
    }
    static var recordingFormatQualitySection: String {
      string(
        "preferences-capture.section-recording-format-quality",
        defaultValue: "Format & Quality",
        comment: "Capture preferences section title for recording format, frame rate, and quality"
      )
    }
    static var moreRecordingOptions: String {
      string(
        "preferences-capture.more-recording-options",
        defaultValue: "More Recording & Overlay Options (Studio, Effects, Keystrokes)",
        comment: "Collapsible group label for advanced recording and overlay preferences"
      )
    }
  }

  enum PreferencesAnnotate {
    static var toolsSection: String {
      string(
        "preferences-capture.section-annotate-tools",
        defaultValue: "Tools",
        comment: "Annotate preferences section title for tools the editor starts with"
      )
    }
    static var drawingSection: String {
      string(
        "preferences-capture.section-annotate-drawing",
        defaultValue: "Drawing Helpers",
        comment: "Annotate preferences section title for snapping aids while drawing and cropping"
      )
    }
    static var openSaveSection: String {
      string(
        "preferences-capture.section-annotate-open-save",
        defaultValue: "Opening & Saving",
        comment: "Annotate preferences section title for opening clipboard images and saving combined results"
      )
    }
    static var dragSection: String {
      string(
        "preferences-capture.section-annotate-drag",
        defaultValue: "Drag & Drop",
        comment: "Annotate preferences section title for what happens after dragging an image out of the editor"
      )
    }
    static var defaultToolTitle: String {
      string(
        "preferences-capture.annotate-default-tool-title",
        defaultValue: "Fallback Tool",
        comment: "Annotate preferences setting title for the initial screenshot annotation tool"
      )
    }
    static var defaultToolDescription: String {
      string(
        "preferences-capture.annotate-default-tool-description",
        defaultValue: "Used on first launch or when remembering the last drawing tool is off",
        comment: "Annotate preferences setting description for the initial screenshot annotation tool"
      )
    }
    static var interfaceSection: String {
      string(
        "preferences-capture.section-annotate-interface",
        defaultValue: "Editor Interface",
        comment: "Annotate preferences section title for optional editor entries"
      )
    }
    static var showSidebarOnOpenTitle: String {
      string(
        "preferences-capture.annotate-show-sidebar-on-open-title",
        defaultValue: "Open Sidebar by Default",
        comment: "Annotate preferences setting title for opening the left sidebar when the editor opens"
      )
    }
    static var showSidebarOnOpenDescription: String {
      string(
        "preferences-capture.annotate-show-sidebar-on-open-description",
        defaultValue: "Show the background and mockup sidebar on the left when the editor opens",
        comment: "Annotate preferences setting description for opening the left sidebar when the editor opens"
      )
    }
    static var showAIDockTitle: String {
      string(
        "preferences-capture.annotate-show-ai-dock-title",
        defaultValue: "Show AI Button",
        comment: "Annotate preferences setting title for showing the AI orb on the canvas"
      )
    }
    static var showAIDockDescription: String {
      string(
        "preferences-capture.annotate-show-ai-dock-description",
        defaultValue: "Show the AI orb for translation and AI annotation at the bottom of the canvas",
        comment: "Annotate preferences setting description for showing the AI orb on the canvas"
      )
    }
    static var showModeSwitcherTitle: String {
      string(
        "preferences-capture.annotate-show-mode-switcher-title",
        defaultValue: "Show Mode Switcher",
        comment: "Annotate preferences setting title for showing the Annotate / 3D / Preview switcher"
      )
    }
    static var showModeSwitcherDescription: String {
      string(
        "preferences-capture.annotate-show-mode-switcher-description",
        defaultValue: "Show the Annotate, 3D and Preview switcher in the bottom bar",
        comment: "Annotate preferences setting description for showing the Annotate / 3D / Preview switcher"
      )
    }
    static var toolbarLayoutTitle: String {
      string(
        "preferences-capture.annotate-toolbar-layout-title",
        defaultValue: "Toolbar Tools",
        comment: "Annotate preferences setting title for customizing the editor toolbar"
      )
    }
    static var toolbarLayoutDescription: String {
      string(
        "preferences-capture.annotate-toolbar-layout-description",
        defaultValue: "Choose which tools show in the editor toolbar and in what order",
        comment: "Annotate preferences setting description for customizing the editor toolbar"
      )
    }
    static var toolbarLayoutButton: String {
      string(
        "preferences-capture.annotate-toolbar-layout-button",
        defaultValue: "Customize…",
        comment: "Button that opens the annotate toolbar customization sheet from preferences"
      )
    }
    static var inlineToolbarLayoutTitle: String {
      string(
        "preferences-capture.annotate-inline-toolbar-layout-title",
        defaultValue: "Capture Markup Tools",
        comment: "Annotate preferences setting title for customizing the Capture Markup toolbar"
      )
    }
    static var inlineToolbarLayoutDescription: String {
      string(
        "preferences-capture.annotate-inline-toolbar-layout-description",
        defaultValue: "Choose which tools show on the Capture Markup toolbar and in what order",
        comment: "Annotate preferences setting description for customizing the Capture Markup toolbar"
      )
    }
    static var inlineToolbarSideTitle: String {
      string(
        "preferences-capture.annotate-inline-toolbar-side-title",
        defaultValue: "Capture Markup Toolbar",
        comment: "Annotate preferences setting title for which side of the selection the Capture Markup toolbar prefers"
      )
    }
    static var inlineToolbarSideDescription: String {
      string(
        "preferences-capture.annotate-inline-toolbar-side-description",
        defaultValue: "Preferred side of the selection. Moves to the other side when there is no room",
        comment: "Annotate preferences setting description for the Capture Markup toolbar side"
      )
    }
    static var inlineToolbarSideAbove: String {
      string(
        "preferences-capture.annotate-inline-toolbar-side-above",
        defaultValue: "Above Selection",
        comment: "Option: Capture Markup toolbar above the selection"
      )
    }
    static var inlineToolbarSideBelow: String {
      string(
        "preferences-capture.annotate-inline-toolbar-side-below",
        defaultValue: "Below Selection",
        comment: "Option: Capture Markup toolbar below the selection"
      )
    }
    static var rememberLastToolTitle: String {
      string(
        "preferences-capture.annotate-remember-last-tool-title",
        defaultValue: "Remember Last Tool",
        comment: "Annotate preferences setting title for remembering the last screenshot annotation tool"
      )
    }
    static var rememberLastToolDescription: String {
      string(
        "preferences-capture.annotate-remember-last-tool-description",
        defaultValue: "Start each screenshot annotation with the last tool you chose",
        comment: "Annotate preferences setting description for remembering the last screenshot annotation tool"
      )
    }
    static var quickPropertiesSyncTitle: String {
      string(
        "preferences-capture.annotate-quick-properties-sync-title",
        defaultValue: "Sync tool defaults",
        comment: "Annotate preferences setting title for synchronizing quick annotation properties"
      )
    }
    static var quickPropertiesSyncDescription: String {
      string(
        "preferences-capture.annotate-quick-properties-sync-description",
        defaultValue: "Use one set of defaults for compatible annotation tools. Turn off to keep each tool's color, stroke, radius, text size, and watermark values separate.",
        comment: "Annotate preferences setting description for synchronizing quick annotation properties"
      )
    }
    static var moreAnnotateOptions: String {
      string(
        "preferences-capture.more-annotate-options",
        defaultValue: "More Editor Options (Interface & Drag Behavior)",
        comment: "Collapsible group label for secondary annotate preferences"
      )
    }
    static var combineSaveAsEditTitle: String {
      string(
        "preferences-capture.combine-save-as-edit-title",
        defaultValue: "Save combined result as part of current edit",
        comment: "Annotate preferences toggle title for saving stitched images silently into the current edit"
      )
    }
    static var combineSaveAsEditDescription: String {
      string(
        "preferences-capture.combine-save-as-edit-description",
        defaultValue: "When stitching images in the editor, saving updates the current screenshot instead of asking to export a new combined image.",
        comment: "Annotate preferences toggle description for combine save-as-edit behavior"
      )
    }
    static var clipboardTitle: String {
      string(
        "preferences-capture.annotate-clipboard-title",
        defaultValue: "Clipboard image on Open Annotate",
        comment: "Annotate preferences setting title for clipboard image behavior"
      )
    }
    static var clipboardDescription: String {
      string(
        "preferences-capture.annotate-clipboard-description",
        defaultValue: "Choose what happens when a clipboard image is available while opening Annotate",
        comment: "Annotate preferences setting description for clipboard image behavior"
      )
    }
    static var clipboardAsk: String {
      string(
        "preferences-capture.annotate-clipboard-ask",
        defaultValue: "Ask every time",
        comment: "Picker option for asking before loading a clipboard image into Annotate"
      )
    }
    static var clipboardLoadAutomatically: String {
      string(
        "preferences-capture.annotate-clipboard-load-automatically",
        defaultValue: "Load automatically",
        comment: "Picker option for automatically loading a clipboard image into Annotate"
      )
    }
    static var clipboardDoNothing: String {
      string(
        "preferences-capture.annotate-clipboard-do-nothing",
        defaultValue: "Do nothing",
        comment: "Picker option for not loading a clipboard image into Annotate"
      )
    }
    static var closeAfterInlineCopyTitle: String {
      string(
        "preferences-capture.annotate-close-after-inline-copy-title",
        defaultValue: "Close Capture Markup after copy",
        comment: "Annotate preferences setting title for exiting Capture Markup after copying the image"
      )
    }
    static var closeAfterInlineCopyDescription: String {
      string(
        "preferences-capture.annotate-close-after-inline-copy-description",
        defaultValue: "Automatically exit Capture Markup after copying the image to clipboard (hold ⌥ while clicking Copy to keep open)",
        comment: "Annotate preferences setting description for exiting Capture Markup after copying the image"
      )
    }
    static var closeAfterDragTitle: String {
      string(
        "preferences-capture.annotate-close-after-drag-title",
        defaultValue: "Close after drop",
        comment: "Annotate preferences setting title for closing Annotate after drag-to-app"
      )
    }
    static var closeAfterDragDescription: String {
      string(
        "preferences-capture.annotate-close-after-drag-description",
        defaultValue: "Automatically close the Annotate editor after a successful drag-to-app drop",
        comment: "Annotate preferences setting description for closing Annotate after drag-to-app"
      )
    }
    static var bringForwardAfterDragTitle: String {
      string(
        "preferences-capture.annotate-bring-forward-after-drag-title",
        defaultValue: "Reactivate after drop",
        comment: "Annotate preferences setting title for activating Annotate after drag-to-app"
      )
    }
    static var bringForwardAfterDragDescription: String {
      string(
        "preferences-capture.annotate-bring-forward-after-drag-description",
        defaultValue: "When the editor stays open, bring Rockshot to the front and focus Annotate after the drop completes",
        comment: "Annotate preferences setting description for activating Annotate after drag-to-app"
      )
    }
    static var scrollWheelAdjustTitle: String {
      string(
        "preferences-capture.annotate-scroll-wheel-adjust-title",
        defaultValue: "Adjust properties with scroll wheel",
        comment: "Annotate preferences setting title for using the scroll wheel to adjust stroke width, font size, blur, etc."
      )
    }
    static var scrollWheelAdjustDescription: String {
      string(
        "preferences-capture.annotate-scroll-wheel-adjust-description",
        defaultValue: "Scroll to change stroke width, font size, blur intensity, or opacity (hold Option or scroll horizontally for secondary property; Cmd+scroll always zooms)",
        comment: "Annotate preferences setting description for scroll wheel property adjustment"
      )
    }
  }

  enum PreferencesShortcuts {
    static var actionRequired: String {
      string(
        "preferences-shortcuts.action-required",
        defaultValue: "Action Required",
        comment: "Shortcuts preferences section header"
      )
    }
    static var systemShortcuts: String {
      string(
        "preferences-shortcuts.system-shortcuts",
        defaultValue: "System Shortcuts",
        comment: "Shortcuts preferences section header"
      )
    }
    static var systemConflictTitle: String {
      string(
        "preferences-shortcuts.system-conflict-title",
        defaultValue: "macOS screenshot shortcuts overlap with Rockshot",
        comment: "Title for system shortcut conflict warning"
      )
    }
    static var systemConflictDescription: String {
      string(
        "preferences-shortcuts.system-conflict-description",
        defaultValue: "Turn off the overlapping macOS shortcuts to avoid conflicts with the Rockshot shortcuts you keep enabled.",
        comment: "Description for system shortcut conflict warning"
      )
    }
    static var howToDisable: String {
      string(
        "preferences-shortcuts.how-to-disable",
        defaultValue: "HOW TO DISABLE",
        comment: "Caption heading for shortcut conflict resolution steps"
      )
    }
    static var openKeyboardShortcutsSettings: String {
      string(
        "preferences-shortcuts.open-keyboard-shortcuts-settings",
        defaultValue: "Open Keyboard Shortcuts Settings",
        comment: "Button title to open macOS keyboard shortcut settings"
      )
    }
    static var noConflictsDetected: String {
      string(
        "preferences-shortcuts.no-conflicts-detected",
        defaultValue: "No conflicts detected",
        comment: "Title for success state when there are no system shortcut conflicts"
      )
    }
    static var noConflictsDescription: String {
      string(
        "preferences-shortcuts.no-conflicts-description",
        defaultValue: "No overlapping macOS screenshot shortcuts were found for the Rockshot shortcuts you currently have enabled.",
        comment: "Description for success state when there are no system shortcut conflicts"
      )
    }
    static var noConflictsBadge: String {
      string(
        "preferences-shortcuts.no-conflicts-badge",
        defaultValue: "No Conflicts",
        comment: "Toolbar badge shown when no system shortcut conflicts exist"
      )
    }
    static var conflictBadge: String {
      string(
        "preferences-shortcuts.conflict-badge",
        defaultValue: "Conflict",
        comment: "Toolbar badge shown when macOS screenshot shortcuts conflict with Rockshot"
      )
    }
    static var globalSection: String {
      string(
        "preferences-shortcuts.global-section",
        defaultValue: "Global Shortcuts",
        comment: "Shortcuts preferences section title"
      )
    }
    static var globalSectionDescription: String {
      string(
        "preferences-shortcuts.global-section-description",
        defaultValue: "Use keyboard shortcuts to capture from anywhere.",
        comment: "Shortcuts preferences section description"
      )
    }
    static var fnAccessibilityHint: String {
      string(
        "preferences-shortcuts.fn-accessibility-hint",
        defaultValue: "Shortcuts that use the Fn key need Accessibility permission to work from other apps.",
        comment: "Warning shown when an Fn-based shortcut is configured but Accessibility permission is missing"
      )
    }
    static var enableShortcutsTitle: String {
      string(
        "preferences-shortcuts.enable-shortcuts-title",
        defaultValue: "Enable Shortcuts",
        comment: "Shortcuts preferences setting title"
      )
    }
    static var enableShortcutsDescription: String {
      string(
        "preferences-shortcuts.enable-shortcuts-description",
        defaultValue: "Capture from any app",
        comment: "Shortcuts preferences setting description"
      )
    }
    static var disableShortcutsTitle: String {
      string(
        "preferences-shortcuts.disable-shortcuts-title",
        defaultValue: "Disable Keyboard Shortcuts?",
        comment: "Alert title for disabling global shortcuts"
      )
    }
    static var disableShortcutsMessage: String {
      string(
        "preferences-shortcuts.disable-shortcuts-message",
        defaultValue: "You won't be able to capture screenshots or recordings using keyboard shortcuts from any app. You'll need to open Rockshot manually to use capture features.",
        comment: "Alert message for disabling global shortcuts"
      )
    }
    static var captureSection: String {
      string(
        "preferences-shortcuts.capture-section",
        defaultValue: "Capture Shortcuts",
        comment: "Shortcuts preferences section title"
      )
    }
    static var captureFullscreenDescription: String {
      string(
        "preferences-shortcuts.capture-fullscreen-description",
        defaultValue: "Capture entire screen instantly",
        comment: "Description for fullscreen capture shortcut"
      )
    }
    static var captureAreaDescription: String {
      string(
        "preferences-shortcuts.capture-area-description",
        defaultValue: "Select a region to capture",
        comment: "Description for area capture shortcut"
      )
    }
    static var captureRepeatAreaDescription: String {
      string(
        "preferences-shortcuts.capture-repeat-area-description",
        defaultValue: "Capture the previously selected area again",
        comment: "Description for repeat area capture shortcut"
      )
    }
    static var captureDelayedDescription: String {
      string(
        "preferences-shortcuts.capture-delayed-description",
        defaultValue: "Count down, then select an area on a frozen screen",
        comment: "Description for delayed capture shortcut"
      )
    }
    static var captureDelayedFullscreenDescription: String {
      string(
        "preferences-shortcuts.capture-delayed-fullscreen-description",
        defaultValue: "Count down, then capture the full screen",
        comment: "Description for delayed fullscreen capture shortcut"
      )
    }
    static var captureAreaAnnotateDescription: String {
      string(
        "preferences-shortcuts.capture-area-annotate-description",
        defaultValue: "Select a region, annotate in place, then finish with ⌘S or Enter",
        comment: "Description for inline area annotate capture shortcut"
      )
    }
    static var capturePinDescription: String {
      string(
        "preferences-shortcuts.capture-pin-description",
        defaultValue: "Select any region or window and pin it directly onto the desktop",
        comment: "Description for capture and pin to screen shortcut"
      )
    }
    static var pinClipboardDescription: String {
      string(
        "preferences-shortcuts.pin-clipboard-description",
        defaultValue: "Float copied image, color value, or text snippet on screen as a reference pin",
        comment: "Description for pin from clipboard shortcut"
      )
    }
    static var captureActiveWindowDescription: String {
      string(
        "preferences-shortcuts.capture-active-window-description",
        defaultValue: "Instantly captures the focused window, no selection step",
        comment: "Description for instant active-window capture shortcut"
      )
    }
    static var applicationCaptureTitle: String {
      string(
        "preferences-shortcuts.application-capture-title",
        defaultValue: "Application Capture",
        comment: "Title for the single-key shortcut that toggles application capture inside the area capture overlay"
      )
    }
    static var applicationCaptureDescription: String {
      string(
        "preferences-shortcuts.application-capture-description",
        defaultValue: "Single key (A) pairs with Capture Area; modifier combo (⇧⌘A)\nworks independently.",
        comment: "Description for the shortcut that toggles or starts application capture"
      )
    }
    static var applicationRecordingTitle: String {
      string(
        "preferences-shortcuts.application-recording-title",
        defaultValue: "Application Recording",
        comment: "Title for the single-key shortcut that toggles application window recording inside the recording selection flow"
      )
    }
    static var applicationRecordingDescription: String {
      string(
        "preferences-shortcuts.application-recording-description",
        defaultValue: "Single key (A) pairs with Record Screen; modifier combo (⇧⌘A)\nworks independently.",
        comment: "Description for the shortcut that toggles or starts application recording"
      )
    }
    static var captureTextDescription: String {
      string(
        "preferences-shortcuts.capture-text-description",
        defaultValue: "Extract text from screen region",
        comment: "Description for OCR capture shortcut"
      )
    }
    static var smartElementCaptureDescription: String {
      string(
        "preferences-shortcuts.smart-element-capture-description",
        defaultValue: "Live-highlight an accessible UI element, then click to capture it",
        comment: "Description for smart element capture shortcut"
      )
    }
    static var pickColorDescription: String {
      string(
        "preferences-shortcuts.pick-color-description",
        defaultValue: "Magnify the screen, then click a pixel to copy its hex color",
        comment: "Description for the pick color shortcut"
      )
    }
    static var measureScreenDescription: String {
      string(
        "preferences-shortcuts.measure-screen-description",
        defaultValue: "Freeze the screen, then measure gaps and sizes between edges",
        comment: "Description for the measure screen (screen ruler) shortcut"
      )
    }
    static var recordingSection: String {
      string(
        "preferences-shortcuts.recording-section",
        defaultValue: "Recording Shortcuts",
        comment: "Shortcuts preferences section title"
      )
    }
    static var recordVideoDescription: String {
      string(
        "preferences-shortcuts.record-video-description",
        defaultValue: "Start or stop screen recording",
        comment: "Description for recording shortcut"
      )
    }
    static var pauseResumeRecordingDescription: String {
      string(
        "preferences-shortcuts.pause-resume-recording-description",
        defaultValue: "Pause or resume an active recording. Optional. Recommended: ⌘⇧Space.",
        comment: "Description for the optional pause/resume recording shortcut"
      )
    }
    static var togglePenRecordingDescription: String {
      string(
        "preferences-shortcuts.toggle-pen-recording-description",
        defaultValue: "Toggle drawing toolbar and overlays. Optional.",
        comment: "Description for the optional toggle pen recording shortcut"
      )
    }
    static var restartRecordingDescription: String {
      string(
        "preferences-shortcuts.restart-recording-description",
        defaultValue: "Restart/Re-record from scratch. Optional.",
        comment: "Description for the optional restart recording shortcut"
      )
    }
    static var deleteRecordingDescription: String {
      string(
        "preferences-shortcuts.delete-recording-description",
        defaultValue: "Delete active recording and cancel. Optional.",
        comment: "Description for the optional delete/cancel recording shortcut"
      )
    }
    static var activeOnlyWhileRecording: String {
      string(
        "preferences-shortcuts.active-only-while-recording",
        defaultValue: "Active only while recording",
        comment: "Footnote for recording-session shortcuts that only hold a global hotkey during an active recording"
      )
    }
    static var toolsSection: String {
      string(
        "preferences-shortcuts.tools-section",
        defaultValue: "Tools Shortcuts",
        comment: "Shortcuts preferences section title"
      )
    }
    static var openAnnotateDescription: String {
      string(
        "preferences-shortcuts.open-annotate-description",
        defaultValue: "Open image annotation editor",
        comment: "Description for annotate shortcut"
      )
    }
    static var openVideoEditorDescription: String {
      string(
        "preferences-shortcuts.open-video-editor-description",
        defaultValue: "Open video editing tools",
        comment: "Description for video editor shortcut"
      )
    }
    static var cloudUploadsDescription: String {
      string(
        "preferences-shortcuts.cloud-uploads-description",
        defaultValue: "Toggle cloud upload history",
        comment: "Description for cloud uploads shortcut"
      )
    }
    static var shortcutListDescription: String {
      string(
        "preferences-shortcuts.shortcut-list-description",
        defaultValue: "Open keyboard shortcuts overlay",
        comment: "Description for shortcut list shortcut"
      )
    }
    static var historySection: String {
      string(
        "preferences-shortcuts.history-section",
        defaultValue: "History Shortcuts",
        comment: "Shortcuts preferences section title for history browser and panels"
      )
    }
    static var historySectionDescription: String {
      string(
        "preferences-shortcuts.history-section-description",
        defaultValue: "Manage keyboard shortcuts for capture history browser and floating mode toggle.",
        comment: "Description for the History shortcuts section"
      )
    }
    static var openHistoryDescription: String {
      string(
        "preferences-shortcuts.open-history-description",
        defaultValue: "Open the capture history browser",
        comment: "Description for open history shortcut"
      )
    }
    static var quickAccessSection: String {
      string(
        "preferences-shortcuts.quick-access-section",
        defaultValue: "Quick Access",
        comment: "Shortcuts preferences section title for Quick Access preview actions"
      )
    }
    static var quickAccessSectionDescription: String {
      string(
        "preferences-shortcuts.quick-access-section-description",
        defaultValue: "Shortcuts active while a Quick Access preview is on screen.",
        comment: "Description for the Quick Access shortcuts section"
      )
    }
    static var editLatestCapture: String {
      string(
        "preferences-shortcuts.edit-latest-capture",
        defaultValue: "Edit latest capture",
        comment: "Label for the shortcut that opens the editor for the most recent capture"
      )
    }
    static var editLatestCaptureDescription: String {
      string(
        "preferences-shortcuts.edit-latest-capture-description",
        defaultValue: "Open the editor for the most recent capture while its preview is showing",
        comment: "Description for the edit latest capture shortcut"
      )
    }
    static var cardActionsSection: String {
      string(
        "preferences-shortcuts.card-actions-section",
        defaultValue: "Quick Access Card Actions",
        comment: "Shortcuts preferences section title for hover-activated Quick Access card actions"
      )
    }
    static var cardActionsSectionDescription: String {
      string(
        "preferences-shortcuts.card-actions-section-description",
        defaultValue: "Hover a Quick Access card, then press a shortcut to run that action. These keys only work while the pointer is over a card.",
        comment: "Description for the Quick Access card action shortcuts section"
      )
    }
    static var cardActionsEnableTitle: String {
      string(
        "preferences-shortcuts.card-actions-enable-title",
        defaultValue: "Card action shortcuts",
        comment: "Title for the master toggle of Quick Access card action shortcuts"
      )
    }
    static var cardActionsEnableDescription: String {
      string(
        "preferences-shortcuts.card-actions-enable-description",
        defaultValue: "Turn every card shortcut on or off at once",
        comment: "Description for the master toggle of Quick Access card action shortcuts"
      )
    }
    static var cardActionsHoverFootnote: String {
      string(
        "preferences-shortcuts.card-actions-hover-footnote",
        defaultValue: "Active only while hovering a card",
        comment: "Footnote shown on each Quick Access card action shortcut row"
      )
    }
    static var recorderHint: String {
      string(
        "preferences-shortcuts.recorder-hint",
        defaultValue: "Click a shortcut to record new keys. Press Backspace/Delete while recording to clear it. Press Esc to cancel.",
        comment: "Hint explaining how shortcut recording works"
      )
    }
    static var setShortcut: String {
      string(
        "preferences-shortcuts.set-shortcut",
        defaultValue: "Set shortcut",
        comment: "CTA shown on an empty shortcut recorder button"
      )
    }
    static var setKey: String {
      string(
        "preferences-shortcuts.set-key",
        defaultValue: "Set key",
        comment: "CTA shown on an empty single-key shortcut recorder button"
      )
    }
    static var annotateActionsDescription: String {
      string(
        "preferences-shortcuts.annotate-actions-description",
        defaultValue: "Shortcuts for common actions inside the annotation editor.",
        comment: "Description for annotate action shortcuts section"
      )
    }
    static var copyAndCloseDescription: String {
      string(
        "preferences-shortcuts.copy-and-close-description",
        defaultValue: "Copy annotated image to clipboard and close",
        comment: "Description for annotate copy and close shortcut"
      )
    }
    static var togglePinDescription: String {
      string(
        "preferences-shortcuts.toggle-pin-description",
        defaultValue: "Pin or unpin the annotation window",
        comment: "Description for annotate pin shortcut"
      )
    }
    static var cloudUploadDescription: String {
      string(
        "preferences-shortcuts.cloud-upload-description",
        defaultValue: "Upload annotated image to cloud",
        comment: "Description for annotate cloud upload shortcut"
      )
    }
    static var autoRedactSensitiveDataDescription: String {
      string(
        "preferences-shortcuts.auto-redact-sensitive-data-description",
        defaultValue: "Find sensitive text locally and add editable blur annotations",
        comment: "Description for annotate auto redaction shortcut"
      )
    }
    static var annotationToolDescription: String {
      string(
        "preferences-shortcuts.annotation-tool-description",
        defaultValue: "Single-key shortcuts for switching tools in the annotation editor.",
        comment: "Description for annotation tool shortcut section"
      )
    }
    static var singleKeyHint: String {
      string(
        "preferences-shortcuts.single-key-hint",
        defaultValue: "Click to record. Press Backspace/Delete while recording to clear it. Press Esc to cancel.",
        comment: "Hint explaining how single-key shortcut recording works"
      )
    }
    static var referenceDescription: String {
      string(
        "preferences-shortcuts.reference-description",
        defaultValue: "Standard macOS shortcuts used in the annotation editor.",
        comment: "Description for read-only annotate shortcut reference section"
      )
    }
    static var resetToDefaults: String {
      string(
        "preferences-shortcuts.reset-to-defaults",
        defaultValue: "Reset to Defaults",
        comment: "Button title for resetting shortcut settings"
      )
    }
    static var heroSubtitle: String {
      string(
        "preferences-shortcuts.hero-subtitle",
        defaultValue: "Every key combination Rockshot listens for, all in one place.",
        comment: "Subtitle under the Shortcuts page hero"
      )
    }
    static var inAppSection: String {
      string(
        "preferences-shortcuts.in-app-section",
        defaultValue: "In-App Shortcuts",
        comment: "Shortcuts overview group title for shortcuts that work inside Rockshot windows"
      )
    }
    static var shortcutsOff: String {
      string(
        "preferences-shortcuts.shortcuts-off",
        defaultValue: "Shortcuts are turned off. Use the switch in the toolbar to turn them back on.",
        comment: "Notice on the Shortcuts page while the master switch is off"
      )
    }
    static var recordingPage: String {
      string(
        "preferences-shortcuts.recording-page",
        defaultValue: "Recording",
        comment: "Shortcuts overview card title for recording shortcuts"
      )
    }
    static var capturePageDescription: String {
      string(
        "preferences-shortcuts.capture-page-description",
        defaultValue: "Screenshots, scrolling capture, OCR, and more.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var recordingPageDescription: String {
      string(
        "preferences-shortcuts.recording-page-description",
        defaultValue: "Start a recording and control it while it runs.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var toolsPageDescription: String {
      string(
        "preferences-shortcuts.tools-page-description",
        defaultValue: "Open the editors, cloud uploads, and the color picker.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var historyPageDescription: String {
      string(
        "preferences-shortcuts.history-page-description",
        defaultValue: "Open your capture history and switch its panel mode.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var quickAccessPageDescription: String {
      string(
        "preferences-shortcuts.quick-access-page-description",
        defaultValue: "Edit the latest capture and act on the card you hover.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var annotateActionsPageDescription: String {
      string(
        "preferences-shortcuts.annotate-actions-page-description",
        defaultValue: "Copy, pin, upload, and redact from the editor.",
        comment: "Shortcuts overview card subtitle"
      )
    }

    static var videoEditorActionsPageDescription: String {
      string(
        "preferences-shortcuts.video-editor-actions-page-description",
        defaultValue: "Open the AI prompt from the video editor.",
        comment: "Shortcuts overview card subtitle for Video Editor actions"
      )
    }

    static var videoEditorActionsDescription: String {
      string(
        "preferences-shortcuts.video-editor-actions-description",
        defaultValue: "Shortcuts that work only while a Video Editor window is focused. Built-in editor keys such as ⌘Z, ⌘S, ⌘U, and ⌘B can't be reassigned.",
        comment: "Help text for the Video Editor action shortcuts card"
      )
    }
    static var annotateToolsPageDescription: String {
      string(
        "preferences-shortcuts.annotate-tools-page-description",
        defaultValue: "Single keys that switch tools in the editor.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var annotateReferencePageDescription: String {
      string(
        "preferences-shortcuts.annotate-reference-page-description",
        defaultValue: "Built-in editor keys, for reference.",
        comment: "Shortcuts overview card subtitle"
      )
    }
    static var coreGlobalSection: String {
      string(
        "preferences-shortcuts.core-global-section",
        defaultValue: "Essential Global Shortcuts",
        comment: "Shortcuts preferences section title for the 8 core global shortcuts"
      )
    }
    static var coreGlobalSectionDescription: String {
      string(
        "preferences-shortcuts.core-global-section-description",
        defaultValue: "Only these 8 high-frequency global shortcuts (⌘⇧1–7 & ⌘⇧V) are enabled by default to avoid conflicting with other apps.",
        comment: "Shortcuts preferences section description for the core global shortcuts"
      )
    }
    static var optionalGlobalHint: String {
      string(
        "preferences-shortcuts.optional-global-hint",
        defaultValue: "Secondary global shortcuts ship unbound by default to avoid conflicting with other apps. Click any field to assign one if needed.",
        comment: "Hint explaining why secondary global shortcuts are unbound by default"
      )
    }
    static var inlineSectionTitle: String {
      string(
        "preferences-shortcuts.inline-section-title",
        defaultValue: "Shortcuts",
        comment: "Section title for inline shortcuts shown inside capture/recording/OCR preference tabs"
      )
    }
    static var manageAllShortcuts: String {
      string(
        "preferences-shortcuts.manage-all-shortcuts",
        defaultValue: "Manage All Shortcuts…",
        comment: "Button label to jump to the full Shortcuts preferences tab"
      )
    }
    static var captureScrollingDescription: String {
      string(
        "preferences-shortcuts.capture-scrolling-description",
        defaultValue: "Guided session for long screenshots",
        comment: "Description for scrolling capture shortcut"
      )
    }
    static var captureCutoutDescription: String {
      string(
        "preferences-shortcuts.capture-cutout-description",
        defaultValue: "Select an area, isolate the subject, and optionally auto-crop",
        comment: "Description for object cutout capture shortcut"
      )
    }
  }

  enum PreferencesAbout {
    static var appSubtitle: String {
      string(
        "preferences-about.app-subtitle",
        defaultValue: "Screenshot & Recording for macOS",
        comment: "About screen app subtitle"
      )
    }
    static var madeBy: String {
      string(
        "preferences-about.made-by",
        defaultValue: "Made by",
        comment: "Label for creator attribution in About"
      )
    }
    static var specialThanks: String {
      string(
        "preferences-about.special-thanks",
        defaultValue: "Special thanks",
        comment: "Label for contributor thanks section in About"
      )
    }
    static var allContributors: String {
      string(
        "preferences-about.all-contributors",
        defaultValue: "and all GitHub contributors",
        comment: "Suffix label for GitHub contributors list"
      )
    }
    static var viewAllContributors: String {
      string(
        "preferences-about.view-all-contributors",
        defaultValue: "View all contributors on GitHub",
        comment: "Tooltip for GitHub contributors link"
      )
    }
    static var seeMore: String {
      string(
        "preferences-about.see-more",
        defaultValue: "See more",
        comment: "Button to expand all contributors in About"
      )
    }
    static var seeLess: String {
      string(
        "preferences-about.see-less",
        defaultValue: "See less",
        comment: "Button to collapse contributors in About"
      )
    }
    static var appVersion: String {
      string(
        "preferences-about.app-version",
        defaultValue: "App version",
        comment: "About screen app version header"
      )
    }
    static var checkedLabel: String {
      string(
        "preferences-about.checked-label",
        defaultValue: "Checked",
        comment: "About screen label before relative update check time"
      )
    }
    static var checkForUpdates: String {
      string(
        "preferences-about.check-for-updates",
        defaultValue: "Check for Updates",
        comment: "Button title on the about screen"
      )
    }
    static var website: String {
      string(
        "preferences-about.website",
        defaultValue: "Website",
        comment: "Tooltip for website link"
      )
    }
    static var github: String {
      string(
        "preferences-about.github",
        defaultValue: "GitHub",
        comment: "Tooltip for GitHub link"
      )
    }
    static var reportBug: String {
      string(
        "preferences-about.report-bug",
        defaultValue: "Report a Bug",
        comment: "Tooltip for issue reporting link"
      )
    }
    static var support: String {
      string(
        "preferences-about.support",
        defaultValue: "Support",
        comment: "About screen support section header"
      )
    }
    static var discordCommunity: String {
      string(
        "preferences-about.discord-community",
        defaultValue: "Discord Community",
        comment: "Label for Discord community link"
      )
    }
    static var supportTitle: String {
      string(
        "preferences-about.support-title",
        defaultValue: "Support Rockshot",
        comment: "About screen sponsor card title"
      )
    }
    static var updateChannelTitle: String {
      string(
        "preferences-about.update-channel-title",
        defaultValue: "Update Channel",
        comment: "About screen update channel row title"
      )
    }
    static var updateChannelDescription: String {
      string(
        "preferences-about.update-channel-description",
        defaultValue: "Choose which releases you receive",
        comment: "About screen update channel row description"
      )
    }
    static var updateChannelStable: String {
      string(
        "preferences-about.update-channel-stable",
        defaultValue: "Stable",
        comment: "Update channel picker option for stable releases"
      )
    }
    static var updateChannelBeta: String {
      string(
        "preferences-about.update-channel-beta",
        defaultValue: "Beta",
        comment: "Update channel picker option for beta releases"
      )
    }
    static var updateChannelBetaWarning: String {
      string(
        "preferences-about.update-channel-beta-warning",
        defaultValue: "Beta builds are early previews and may contain bugs or unfinished features. If you switch back to Stable, this beta stays installed until the next stable release is newer than it.",
        comment: "Warning shown when the beta update channel is selected"
      )
    }
  }

  enum PreferencesCloudHistory {
    static var windowTitle: String {
      string(
        "preferences-cloud-history.window-title",
        defaultValue: "Cloud Upload History",
        comment: "Window title for cloud upload history"
      )
    }
    static var statusAll: String {
      string(
        "preferences-cloud-history.status-all",
        defaultValue: "All",
        comment: "Cloud upload history status filter label"
      )
    }
    static var statusActive: String {
      string(
        "preferences-cloud-history.status-active",
        defaultValue: "Active",
        comment: "Cloud upload history status filter label"
      )
    }
    static var statusExpired: String {
      string(
        "preferences-cloud-history.status-expired",
        defaultValue: "Expired",
        comment: "Cloud upload history status filter label"
      )
    }
    static var newestFirst: String {
      string(
        "preferences-cloud-history.newest-first",
        defaultValue: "Newest First",
        comment: "Cloud upload history sort order label"
      )
    }
    static var oldestFirst: String {
      string(
        "preferences-cloud-history.oldest-first",
        defaultValue: "Oldest First",
        comment: "Cloud upload history sort order label"
      )
    }
    static var largestFirst: String {
      string(
        "preferences-cloud-history.largest-first",
        defaultValue: "Largest First",
        comment: "Cloud upload history sort order label"
      )
    }
    static var smallestFirst: String {
      string(
        "preferences-cloud-history.smallest-first",
        defaultValue: "Smallest First",
        comment: "Cloud upload history sort order label"
      )
    }
    static var clearAllTitle: String {
      string(
        "preferences-cloud-history.clear-all-title",
        defaultValue: "Clear All Upload History?",
        comment: "Alert title for clearing cloud upload history"
      )
    }
    static var deleteFromCloudAndClear: String {
      string(
        "preferences-cloud-history.delete-from-cloud-and-clear",
        defaultValue: "Delete from Cloud & Clear",
        comment: "Button title for deleting cloud files and clearing history"
      )
    }
    static var clearHistoryOnly: String {
      string(
        "preferences-cloud-history.clear-history-only",
        defaultValue: "Clear History Only",
        comment: "Button title for clearing local cloud upload history only"
      )
    }
    static var clearAllMessage: String {
      string(
        "preferences-cloud-history.clear-all-message",
        defaultValue: "\"Delete from Cloud & Clear\" removes files from cloud storage and local history.\n\"Clear History Only\" removes local records but keeps files on cloud.",
        comment: "Alert message for clearing cloud upload history"
      )
    }
    static var searchUploads: String {
      string(
        "preferences-cloud-history.search-uploads",
        defaultValue: "Search uploads...",
        comment: "Placeholder text for cloud upload history search field"
      )
    }
    static var filters: String {
      string(
        "preferences-cloud-history.filters",
        defaultValue: "Filters",
        comment: "Tooltip for cloud upload history filter button"
      )
    }
    static func uploadsCount(_ count: Int) -> String {
      format(
        "preferences-cloud-history.uploads-count",
        defaultValue: "%d uploads",
        comment: "Cloud upload history count label. %d is the number of uploads.",
        count
      )
    }

    static var clearAllHistory: String {
      string(
        "preferences-cloud-history.clear-all-history",
        defaultValue: "Clear all history",
        comment: "Tooltip for clearing all cloud upload history"
      )
    }
    static var status: String {
      string(
        "preferences-cloud-history.status",
        defaultValue: "Status",
        comment: "Cloud upload history filter section title"
      )
    }
    static var provider: String {
      string(
        "preferences-cloud-history.provider",
        defaultValue: "Provider",
        comment: "Cloud upload history filter section title"
      )
    }
    static var expireTime: String {
      string(
        "preferences-cloud-history.expire-time",
        defaultValue: "Expire Time",
        comment: "Cloud upload history filter section title"
      )
    }
    static var sortBy: String {
      string(
        "preferences-cloud-history.sort-by",
        defaultValue: "Sort By",
        comment: "Cloud upload history filter section title"
      )
    }
    static var resetFilters: String {
      string(
        "preferences-cloud-history.reset-filters",
        defaultValue: "Reset Filters",
        comment: "Button title for resetting cloud upload history filters"
      )
    }
    static var dismiss: String {
      string(
        "preferences-cloud-history.dismiss",
        defaultValue: "Dismiss",
        comment: "Button title for dismissing the cloud upload history error banner"
      )
    }
    static var noUploadsYet: String {
      string(
        "preferences-cloud-history.no-uploads-yet",
        defaultValue: "No uploads yet",
        comment: "Empty state title for cloud upload history"
      )
    }
    static var noResultsFound: String {
      string(
        "preferences-cloud-history.no-results-found",
        defaultValue: "No results found",
        comment: "Empty state title for cloud upload history when filters remove all matches"
      )
    }
    static func failedToDelete(_ fileName: String, _ message: String) -> String {
      format(
        "preferences-cloud-history.failed-to-delete",
        defaultValue: "Failed to delete %@: %@",
        comment: "Error shown when deleting a cloud upload history record fails. First %@ is the file name. Second %@ is the lower-level error message.",
        fileName,
        message
      )
    }

    static func someFilesCouldNotBeDeleted(_ message: String) -> String {
      format(
        "preferences-cloud-history.some-files-could-not-be-deleted",
        defaultValue: "Some files could not be deleted: %@",
        comment: "Error shown when deleting all cloud upload history records partially fails. %@ is the lower-level error message.",
        message
      )
    }

    static var expired: String {
      string(
        "preferences-cloud-history.expired",
        defaultValue: "Expired",
        comment: "Status badge shown for expired cloud uploads"
      )
    }
    static var copyLink: String {
      string(
        "preferences-cloud-history.copy-link",
        defaultValue: "Copy link",
        comment: "Tooltip for copying a cloud upload link"
      )
    }
  }

  enum Microphone {
    static var accessRequiredTitle: String {
      string(
        "microphone.access-required-title",
        defaultValue: "Microphone Access Required",
        comment: "Alert title when microphone permission is missing"
      )
    }
    static var preferencesMessage: String {
      string(
        "microphone.preferences-message",
        defaultValue: "Rockshot needs microphone permission. Please enable it in System Settings > Privacy & Security > Microphone.",
        comment: "Alert message when microphone permission is missing from preferences or toolbar"
      )
    }
    static var recordingMessage: String {
      string(
        "microphone.recording-message",
        defaultValue: "Rockshot needs microphone permission to record audio. Please grant access in System Settings.",
        comment: "Alert message when microphone permission is missing while starting a recording"
      )
    }
    static var continueWithoutMic: String {
      string(
        "microphone.continue-without-mic",
        defaultValue: "Continue Without Mic",
        comment: "Alert button title to continue recording without microphone access"
      )
    }
    static var doNotUse: String {
      string(
        "microphone.do-not-use",
        defaultValue: "Do Not Use Microphone",
        comment: "Microphone menu option to disable microphone capture"
      )
    }
    static var mute: String {
      string(
        "microphone.mute",
        defaultValue: "Mute microphone",
        comment: "Accessibility label for muting the microphone"
      )
    }
    static var on: String {
      string(
        "microphone.on",
        defaultValue: "Microphone on",
        comment: "Tooltip when microphone capture is enabled"
      )
    }
    static var off: String {
      string(
        "microphone.off",
        defaultValue: "Microphone off",
        comment: "Tooltip when microphone capture is disabled"
      )
    }
    static var options: String {
      string(
        "microphone.options",
        defaultValue: "Microphone options",
        comment: "Accessibility label for the microphone options menu button"
      )
    }
    static var chooseInput: String {
      string(
        "microphone.choose-input",
        defaultValue: "Choose a microphone input",
        comment: "Accessibility hint for the microphone options menu button"
      )
    }
    static var systemDefault: String {
      string(
        "microphone.system-default",
        defaultValue: "System Default Microphone",
        comment: "Microphone picker option for the current macOS default input device"
      )
    }
    static var unavailable: String {
      string(
        "microphone.unavailable",
        defaultValue: "Unavailable",
        comment: "Microphone picker suffix for a stored input device that is not currently connected"
      )
    }
  }

  enum Camera {
    static var accessRequiredTitle: String {
      string(
        "camera.access-required-title",
        defaultValue: "Camera Access Required",
        comment: "Alert title when camera permission is missing"
      )
    }
    static var preferencesMessage: String {
      string(
        "camera.preferences-message",
        defaultValue: "Rockshot needs camera permission. Please enable it in System Settings > Privacy & Security > Camera.",
        comment: "Alert message when camera permission is missing from the recording toolbar"
      )
    }
    static var recordingMessage: String {
      string(
        "camera.recording-message",
        defaultValue: "Rockshot needs camera permission to add camera video to the recording. Please grant access in System Settings.",
        comment: "Alert message when camera permission is missing while starting a recording"
      )
    }
    static var doNotUse: String {
      string(
        "camera.do-not-use",
        defaultValue: "Do Not Use Camera",
        comment: "Camera menu option to disable camera capture"
      )
    }
    static var disconnected: String {
      string(
        "camera.disconnected",
        defaultValue: "Camera disconnected. Waiting to reconnect…",
        comment: "Message shown in the camera overlay while the selected camera is unavailable"
      )
    }
    static var on: String {
      string(
        "camera.on",
        defaultValue: "Camera on",
        comment: "Tooltip when camera capture is enabled"
      )
    }
    static var off: String {
      string(
        "camera.off",
        defaultValue: "Camera off",
        comment: "Tooltip when camera capture is disabled"
      )
    }
    static var options: String {
      string(
        "camera.options",
        defaultValue: "Camera options",
        comment: "Accessibility label for the camera options menu button"
      )
    }
    static var chooseInput: String {
      string(
        "camera.choose-input",
        defaultValue: "Choose a camera input",
        comment: "Accessibility hint for the camera options menu button"
      )
    }
    static var systemDefault: String {
      string(
        "camera.system-default",
        defaultValue: "System Default Camera",
        comment: "Camera picker option for the current macOS default video device"
      )
    }
    static var unavailable: String {
      string(
        "camera.unavailable",
        defaultValue: "Unavailable",
        comment: "Camera picker suffix for a stored video device that is not currently connected"
      )
    }
    static var continuity: String {
      string(
        "camera.continuity",
        defaultValue: "Continuity Camera",
        comment: "Camera picker suffix for an iPhone Continuity Camera device"
      )
    }
    static var shape: String {
      string(
        "camera.shape",
        defaultValue: "Shape",
        comment: "Camera shape menu section title"
      )
    }
    static var shapeRectangle: String {
      string(
        "camera.shape.rectangle",
        defaultValue: "Default (Rectangle)",
        comment: "Camera rectangle shape option"
      )
    }
    static var shapeSquare: String {
      string(
        "camera.shape.square",
        defaultValue: "Square",
        comment: "Camera square shape option"
      )
    }
    static var shapeCircle: String {
      string(
        "camera.shape.circle",
        defaultValue: "Circle",
        comment: "Camera circle shape option"
      )
    }
    static var size: String {
      string(
        "camera.size",
        defaultValue: "Size",
        comment: "Camera size menu section title"
      )
    }
    static var sizeSmall: String {
      string(
        "camera.size.small",
        defaultValue: "Small",
        comment: "Camera small size option"
      )
    }
    static var sizeMedium: String {
      string(
        "camera.size.medium",
        defaultValue: "Medium",
        comment: "Camera medium size option"
      )
    }
    static var sizeLarge: String {
      string(
        "camera.size.large",
        defaultValue: "Large",
        comment: "Camera large size option"
      )
    }
    static var mirrorCamera: String {
      string(
        "camera.mirror-camera",
        defaultValue: "Mirror Camera",
        comment: "Camera mirror horizontal toggle option"
      )
    }
    static var studioNote: String {
      string(
        "camera.studio-note",
        defaultValue: "Studio Recording: the camera is saved separately, so you can move, resize or hide it in the editor.",
        comment: "Recording toolbar camera menu note when Studio Recording is on"
      )
    }
    static var turnOffCamera: String {
      string(
        "camera.turn-off-camera",
        defaultValue: "Turn Off Camera",
        comment: "Action to turn off camera from overlay context menu"
      )
    }
  }

  enum CloudTransfer {
    static var importTitle: String {
      string(
        "cloud-transfer.import-title",
        defaultValue: "Import Cloud Credentials",
        comment: "Title for cloud credential import sheet"
      )
    }
    static var importDescription: String {
      string(
        "cloud-transfer.import-description",
        defaultValue: "Unlock the encrypted archive to load its values into the Cloud form.",
        comment: "Description for cloud credential import sheet"
      )
    }
    static var selectedArchive: String {
      string(
        "cloud-transfer.selected-archive",
        defaultValue: "Selected Archive",
        comment: "Label for selected archive file"
      )
    }
    static var archivePassphrase: String {
      string(
        "cloud-transfer.archive-passphrase",
        defaultValue: "Archive Passphrase",
        comment: "Label for archive passphrase field"
      )
    }
    static var enterArchivePassphrase: String {
      string(
        "cloud-transfer.enter-archive-passphrase",
        defaultValue: "Enter archive passphrase",
        comment: "Placeholder for archive passphrase field"
      )
    }
    static var exportTitle: String {
      string(
        "cloud-transfer.export-title",
        defaultValue: "Export Cloud Credentials",
        comment: "Title for cloud credential export sheet"
      )
    }
    static var exportDescription: String {
      string(
        "cloud-transfer.export-description",
        defaultValue: "Create an encrypted archive you can import on another Mac. Rockshot does not store this archive passphrase.",
        comment: "Description for cloud credential export sheet"
      )
    }
    static var archiveContents: String {
      string(
        "cloud-transfer.archive-contents",
        defaultValue: "Archive Contents",
        comment: "Label for archive contents summary"
      )
    }
    static func archiveContentsSummary(_ provider: String, bucket: String) -> String {
      format(
        "cloud-transfer.archive-contents-summary",
        defaultValue: "%@ • Bucket: %@",
        comment: "Archive contents summary. First %@ is provider name, second %@ is bucket name.",
        provider,
        bucket
      )
    }

    static func minimumPassphrase(_ count: Int) -> String {
      format(
        "cloud-transfer.minimum-passphrase",
        defaultValue: "At least %d characters",
        comment: "Placeholder for minimum archive passphrase length. %d is the minimum number of characters.",
        count
      )
    }

    static var confirmPassphrase: String {
      string(
        "cloud-transfer.confirm-passphrase",
        defaultValue: "Confirm Passphrase",
        comment: "Label for confirming an archive passphrase"
      )
    }
    static var reenterPassphrase: String {
      string(
        "cloud-transfer.reenter-passphrase",
        defaultValue: "Re-enter archive passphrase",
        comment: "Placeholder for confirming an archive passphrase"
      )
    }
    static var chooseDestination: String {
      string(
        "cloud-transfer.choose-destination",
        defaultValue: "Choose Destination",
        comment: "Button title to choose an export destination"
      )
    }
    static func passphraseTooShort(_ count: Int) -> String {
      format(
        "cloud-transfer.passphrase-too-short",
        defaultValue: "Passphrase must be at least %d characters.",
        comment: "Validation message when archive passphrase is too short. %d is the minimum number of characters.",
        count
      )
    }

    static var passphrasesDoNotMatch: String {
      string(
        "cloud-transfer.passphrases-do-not-match",
        defaultValue: "Passphrases do not match.",
        comment: "Validation message when archive passphrase confirmation does not match"
      )
    }
    static var savePanelMessage: String {
      string(
        "cloud-transfer.save-panel-message",
        defaultValue: "Choose where Rockshot should save the encrypted credential archive.",
        comment: "Message shown in the save panel for exporting cloud credentials"
      )
    }
    static var chooserMessage: String {
      string(
        "cloud-transfer.chooser-message",
        defaultValue: "Choose a Rockshot encrypted credential archive.",
        comment: "Message shown in the open panel for importing cloud credentials"
      )
    }
    static func archiveSaved(_ path: String) -> String {
      format(
        "cloud-transfer.archive-saved",
        defaultValue: "Encrypted archive saved to %@.",
        comment: "Success message shown after exporting cloud credentials. %@ is the saved archive path.",
        path
      )
    }

    static var importedCredentialsLoaded: String {
      string(
        "cloud-transfer.imported-credentials-loaded",
        defaultValue: "Imported credentials loaded. Review the values, then click Save & Test to apply them.",
        comment: "Notice shown after importing encrypted cloud credentials into the preferences form"
      )
    }
    static func exportPassphraseTooShort(_ minimumLength: Int) -> String {
      format(
        "cloud-transfer.error.passphrase-too-short-export",
        defaultValue: "Export passphrase must be at least %d characters.",
        comment: "Error shown when export passphrase is too short. %d is the minimum length.",
        minimumLength
      )
    }

    static var invalidArchive: String {
      string(
        "cloud-transfer.error.invalid-archive",
        defaultValue: "The selected file is not a valid Rockshot cloud credential archive.",
        comment: "Error shown when an imported cloud credential archive is invalid"
      )
    }
    static func unsupportedSchemaVersion(_ version: Int) -> String {
      format(
        "cloud-transfer.error.unsupported-schema-version",
        defaultValue: "This archive uses unsupported schema version %d.",
        comment: "Error shown when imported cloud credential archive has an unsupported schema version. %d is the archive schema version.",
        version
      )
    }

    static var unsupportedArchiveFormat: String {
      string(
        "cloud-transfer.error.unsupported-archive-format",
        defaultValue: "This archive uses an unsupported encryption format.",
        comment: "Error shown when imported cloud credential archive uses an unsupported encryption format"
      )
    }
    static var unlockFailed: String {
      string(
        "cloud-transfer.error.unlock-failed",
        defaultValue: "Couldn't unlock the archive. Check the passphrase or choose a valid archive.",
        comment: "Error shown when a cloud credential archive cannot be decrypted"
      )
    }
    static var randomizationFailed: String {
      string(
        "cloud-transfer.error.randomization-failed",
        defaultValue: "Couldn't generate secure random bytes for the archive.",
        comment: "Error shown when secure random bytes cannot be generated for archive encryption"
      )
    }
  }

  enum CloudProvider {
    static var awsS3: String {
      string(
        "cloud-provider.aws-s3",
        defaultValue: "AWS S3",
        comment: "Cloud provider display name"
      )
    }
    static var cloudflareR2: String {
      string(
        "cloud-provider.cloudflare-r2",
        defaultValue: "Cloudflare R2",
        comment: "Cloud provider display name"
      )
    }
    static var googleDrive: String {
      string(
        "cloud-provider.google-drive",
        defaultValue: "Google Drive",
        comment: "Cloud provider display name"
      )
    }
    static var imgbb: String {
      string(
        "cloud-provider.imgbb",
        defaultValue: "imgbb",
        comment: "Cloud provider display name for the imgbb image host"
      )
    }
    static var customHTTP: String {
      string(
        "cloud-provider.custom-http",
        defaultValue: "Custom Uploader",
        comment: "Cloud provider display name for a user-defined HTTP uploader (ShareX-style)"
      )
    }
  }

  enum CloudExpire {
    static var day1: String {
      string(
        "cloud-expire.1-day",
        defaultValue: "1 day",
        comment: "Cloud file expiration option label"
      )
    }
    static var day3: String {
      string(
        "cloud-expire.3-days",
        defaultValue: "3 days",
        comment: "Cloud file expiration option label"
      )
    }
    static var day7: String {
      string(
        "cloud-expire.7-days",
        defaultValue: "7 days",
        comment: "Cloud file expiration option label"
      )
    }
    static var day14: String {
      string(
        "cloud-expire.14-days",
        defaultValue: "14 days",
        comment: "Cloud file expiration option label"
      )
    }
    static var day30: String {
      string(
        "cloud-expire.30-days",
        defaultValue: "30 days",
        comment: "Cloud file expiration option label"
      )
    }
    static var day60: String {
      string(
        "cloud-expire.60-days",
        defaultValue: "60 days",
        comment: "Cloud file expiration option label"
      )
    }
    static var day90: String {
      string(
        "cloud-expire.90-days",
        defaultValue: "90 days",
        comment: "Cloud file expiration option label"
      )
    }
    static var permanent: String {
      string(
        "cloud-expire.permanent",
        defaultValue: "Permanent",
        comment: "Cloud file expiration option label"
      )
    }
  }

  enum CloudOperation {
    static var notConfigured: String {
      string(
        "cloud-operation.not-configured",
        defaultValue: "Cloud storage is not configured. Please set up your credentials in Preferences -> Cloud.",
        comment: "Error shown when a cloud operation is attempted without cloud configuration"
      )
    }
    static var invalidCredentials: String {
      string(
        "cloud-operation.invalid-credentials",
        defaultValue: "Invalid cloud credentials. Please verify your Access Key and Secret Key.",
        comment: "Error shown when cloud credentials are invalid"
      )
    }
    static var googleDriveAuthExpired: String {
      string(
        "cloud-operation.google-drive-auth-expired",
        defaultValue: "Google Drive sign-in expired or was revoked. Reconnect Google Drive in Preferences -> Cloud.",
        comment: "Error shown when Google rejects the saved Google Drive sign-in and the user must reconnect"
      )
    }
    static func uploadFailed(_ code: Int, message: String) -> String {
      format(
        "cloud-operation.upload-failed",
        defaultValue: "Upload failed (HTTP %d): %@",
        comment: "Error shown when a cloud request fails. %d is the HTTP status code and %@ is the provider-specific message.",
        code,
        message
      )
    }

    static func networkError(_ message: String) -> String {
      format(
        "cloud-operation.network-error",
        defaultValue: "Network error: %@",
        comment: "Error shown when a cloud request encounters a network error. %@ is the underlying network error message.",
        message
      )
    }

    static func fileNotFound(_ fileName: String) -> String {
      format(
        "cloud-operation.file-not-found",
        defaultValue: "File not found: %@",
        comment: "Error shown when a local file for cloud upload cannot be found. %@ is the file name.",
        fileName
      )
    }

    static func signingFailed(_ reason: String) -> String {
      format(
        "cloud-operation.signing-failed",
        defaultValue: "Request signing failed: %@",
        comment: "Error shown when cloud request signing fails. %@ is the lower-level reason.",
        reason
      )
    }

    static var invalidResponse: String {
      string(
        "cloud-operation.invalid-response",
        defaultValue: "Invalid response from cloud provider.",
        comment: "Error shown when the cloud provider response is invalid"
      )
    }
    static func unsupportedFileType(_ provider: String) -> String {
      format(
        "cloud-operation.unsupported-file-type",
        defaultValue: "%@ only accepts images. Videos can't be uploaded there.",
        comment: "Error shown when a video is uploaded to an image-only cloud provider. %@ is the provider name.",
        provider
      )
    }

    static func fileTooLarge(_ provider: String, limit: String) -> String {
      format(
        "cloud-operation.file-too-large",
        defaultValue: "This file is too large for %1$@, which accepts files up to %2$@.",
        comment: "Error shown when a file exceeds the provider size limit. %1$@ is the provider name. %2$@ is the size limit, e.g. 32 MB.",
        provider,
        limit
      )
    }

    static func keychainError(_ reason: String) -> String {
      format(
        "cloud-operation.keychain-error",
        defaultValue: "Keychain error: %@",
        comment: "Error shown when a cloud-related Keychain operation fails. %@ is the lower-level reason.",
        reason
      )
    }

    static var bucketValidationFailed: String {
      string(
        "cloud-operation.bucket-validation-failed",
        defaultValue: "Bucket validation failed",
        comment: "Reason shown when cloud bucket validation fails"
      )
    }
    static func deleteFailed(_ body: String) -> String {
      format(
        "cloud-operation.delete-failed",
        defaultValue: "Delete failed: %@",
        comment: "Reason shown when deleting a cloud object fails. %@ is the provider response body.",
        body
      )
    }

    static func getLifecycleConfigFailed(_ body: String) -> String {
      format(
        "cloud-operation.get-lifecycle-config-failed",
        defaultValue: "Failed to get lifecycle config: %@",
        comment: "Reason shown when fetching cloud lifecycle configuration fails. %@ is the provider response body.",
        body
      )
    }

    static func setLifecycleConfigFailed(_ body: String) -> String {
      format(
        "cloud-operation.set-lifecycle-config-failed",
        defaultValue: "Failed to set lifecycle config: %@",
        comment: "Reason shown when updating cloud lifecycle configuration fails. %@ is the provider response body.",
        body
      )
    }

    static func deleteLifecycleConfigFailed(_ body: String) -> String {
      format(
        "cloud-operation.delete-lifecycle-config-failed",
        defaultValue: "Failed to delete lifecycle config: %@",
        comment: "Reason shown when deleting cloud lifecycle configuration fails. %@ is the provider response body.",
        body
      )
    }

    static var failedToEncodeKeychainValue: String {
      string(
        "cloud-operation.failed-to-encode-keychain-value",
        defaultValue: "Failed to encode keychain value",
        comment: "Reason shown when a value cannot be encoded for the Keychain"
      )
    }
    static func secItemUpdateFailed(_ status: Int) -> String {
      format(
        "cloud-operation.sec-item-update-failed",
        defaultValue: "SecItemUpdate failed: %d",
        comment: "Reason shown when a Keychain item update fails. %d is the OSStatus code.",
        status
      )
    }

    static func secItemAddFailed(_ status: Int) -> String {
      format(
        "cloud-operation.sec-item-add-failed",
        defaultValue: "SecItemAdd failed: %d",
        comment: "Reason shown when adding a Keychain item fails. %d is the OSStatus code.",
        status
      )
    }

    static var invalidRequestURLOrMethod: String {
      string(
        "cloud-operation.invalid-request-url-or-method",
        defaultValue: "Invalid request URL or method",
        comment: "Reason shown when a cloud request URL or HTTP method is invalid for signing"
      )
    }
    static var invalidURLForPresigning: String {
      string(
        "cloud-operation.invalid-url-for-presigning",
        defaultValue: "Invalid URL for presigning",
        comment: "Reason shown when a presigned cloud URL cannot be created because the base URL is invalid"
      )
    }
    static var failedToConstructPresignedURL: String {
      string(
        "cloud-operation.failed-to-construct-presigned-url",
        defaultValue: "Failed to construct presigned URL",
        comment: "Reason shown when a presigned cloud URL cannot be constructed"
      )
    }
  }

  enum CloudPassword {
    static var notConfigured: String {
      string(
        "cloud-password.not-configured",
        defaultValue: "Protection password is not configured.",
        comment: "Error shown when cloud password verification is requested but no password has been configured"
      )
    }
    static var keychainAccessDenied: String {
      string(
        "cloud-password.keychain-access-denied",
        defaultValue: "Keychain access was not granted. Allow access and try again.",
        comment: "Error shown when cloud password verification cannot access the Keychain"
      )
    }
    static var keychainInteractionUnavailable: String {
      string(
        "cloud-password.keychain-interaction-unavailable",
        defaultValue: "Keychain interaction is unavailable right now. Unlock your Mac and try again.",
        comment: "Error shown when cloud password verification cannot interact with the Keychain"
      )
    }
    static var couldntReadSavedPassword: String {
      string(
        "cloud-password.couldnt-read-saved-password",
        defaultValue: "Couldn't read the saved protection password from Keychain.",
        comment: "Error shown when the saved cloud protection password cannot be read from the Keychain"
      )
    }
  }

  enum CloudUsage {
    static var loadingStats: String {
      string(
        "cloud-usage.loading-stats",
        defaultValue: "Loading stats...",
        comment: "Placeholder shown while cloud usage statistics are loading"
      )
    }
    static var storage: String {
      string(
        "cloud-usage.storage",
        defaultValue: "Storage",
        comment: "Cloud usage stat label"
      )
    }
    static var objects: String {
      string(
        "cloud-usage.objects",
        defaultValue: "Objects",
        comment: "Cloud usage stat label"
      )
    }
    static var lifecycle: String {
      string(
        "cloud-usage.lifecycle",
        defaultValue: "Lifecycle",
        comment: "Cloud usage stat label"
      )
    }
    static var estimatedCostPerMonth: String {
      string(
        "cloud-usage.estimated-cost-per-month",
        defaultValue: "Est. Cost/mo",
        comment: "Cloud usage stat label"
      )
    }
    static var updatedPrefix: String {
      string(
        "cloud-usage.updated-prefix",
        defaultValue: "Updated",
        comment: "Prefix shown before a relative cloud usage timestamp"
      )
    }
    static var agoSuffix: String {
      string(
        "cloud-usage.ago-suffix",
        defaultValue: "ago",
        comment: "Suffix shown after a relative cloud usage timestamp"
      )
    }
    static var cloudStatus: String {
      string(
        "cloud-usage.cloud-status",
        defaultValue: "Cloud Status",
        comment: "Header title for the cloud usage section in preferences"
      )
    }
    static var none: String {
      string(
        "cloud-usage.none",
        defaultValue: "None",
        comment: "Value shown when no cloud lifecycle rule exists"
      )
    }
    static func daysExpire(_ days: Int) -> String {
      format(
        "cloud-usage.days-expire",
        defaultValue: "%dd expire",
        comment: "Short cloud lifecycle label. %d is the number of days before expiration.",
        days
      )
    }

    static var freeTier: String {
      string(
        "cloud-usage.free-tier",
        defaultValue: "Free tier",
        comment: "Cloud usage pricing label when estimated storage cost is covered by the free tier"
      )
    }
    static var notConfigured: String {
      string(
        "cloud-usage.not-configured",
        defaultValue: "Cloud not configured",
        comment: "Error shown when cloud usage stats cannot be loaded because cloud is not configured"
      )
    }
    static var couldntRefreshShowingCached: String {
      string(
        "cloud-usage.couldnt-refresh-showing-cached",
        defaultValue: "Couldn't refresh cloud stats. Showing cached data.",
        comment: "Error shown when refreshing cloud usage stats fails but cached data is still available"
      )
    }
    static var missingBucketListPermission: String {
      string(
        "cloud-usage.missing-bucket-list-permission",
        defaultValue: "Cloud status check failed: missing bucket list permission (e.g. s3:ListBucket).",
        comment: "Error shown when cloud usage fetch lacks permission to list bucket objects"
      )
    }
    static var unauthorizedR2: String {
      string(
        "cloud-usage.unauthorized-r2",
        defaultValue: "Cloud status check failed: unauthorized. Verify R2 endpoint and API credentials.",
        comment: "Error shown when R2 cloud usage fetch is unauthorized"
      )
    }
    static var unauthorizedGeneric: String {
      string(
        "cloud-usage.unauthorized-generic",
        defaultValue: "Cloud status check failed: unauthorized. Verify endpoint, region, and credentials.",
        comment: "Error shown when S3-compatible cloud usage fetch is unauthorized"
      )
    }
    static func listObjectsFailed(_ body: String) -> String {
      format(
        "cloud-usage.list-objects-failed",
        defaultValue: "ListObjectsV2 failed: %@",
        comment: "Error shown when fetching cloud object listing fails. %@ is the provider response body.",
        body
      )
    }
  }

  enum CloudSettings {
    static var heroSubtitle: String {
      string(
        "cloud-settings.hero-subtitle",
        defaultValue: "Upload captures to your own storage and share them with a link.",
        comment: "Cloud settings page subtitle"
      )
    }
    static var connected: String {
      string(
        "cloud-settings.connected",
        defaultValue: "Connected",
        comment: "Status shown next to the configured cloud provider"
      )
    }
    static var resetConfigurationTitle: String {
      string(
        "cloud-settings.reset-configuration-title",
        defaultValue: "Reset Cloud Configuration?",
        comment: "Alert title for resetting cloud configuration"
      )
    }
    static var resetConfigurationMessage: String {
      string(
        "cloud-settings.reset-configuration-message",
        defaultValue: "This will remove all cloud credentials, protection password, and settings. This action cannot be undone.",
        comment: "Alert message for resetting cloud configuration"
      )
    }
    static var importCredentialsTitle: String {
      string(
        "cloud-settings.import-credentials-title",
        defaultValue: "Import Cloud Credentials?",
        comment: "Alert title for importing cloud credentials over an existing configuration"
      )
    }
    static var importCredentialsMessage: String {
      string(
        "cloud-settings.import-credentials-message",
        defaultValue: "Rockshot will load the imported values into the editor. Your current saved configuration stays unchanged until you click Save & Test.",
        comment: "Alert message for importing cloud credentials over an existing configuration"
      )
    }
    static var transferAlertTitle: String {
      string(
        "cloud-settings.transfer-alert-title",
        defaultValue: "Cloud Transfer",
        comment: "Alert title for cloud import/export operations"
      )
    }
    static var providerSection: String {
      string(
        "cloud-settings.provider-section",
        defaultValue: "Cloud Provider",
        comment: "Section title in cloud preferences"
      )
    }
    static func bucketDescription(_ bucket: String) -> String {
      format(
        "cloud-settings.bucket-description",
        defaultValue: "Bucket: %@",
        comment: "Description shown for configured cloud bucket. %@ is the bucket name.",
        bucket
      )
    }

    static var accessKey: String {
      string(
        "cloud-settings.access-key",
        defaultValue: "Access Key",
        comment: "Cloud settings label for access key"
      )
    }
    static var region: String {
      string(
        "cloud-settings.region",
        defaultValue: "Region",
        comment: "Cloud settings label for region"
      )
    }
    static var endpoint: String {
      string(
        "cloud-settings.endpoint",
        defaultValue: "Endpoint",
        comment: "Cloud settings label for endpoint"
      )
    }
    static var expireTime: String {
      string(
        "cloud-settings.expire-time",
        defaultValue: "Expire Time",
        comment: "Cloud settings label for expiration time"
      )
    }
    static var customDomain: String {
      string(
        "cloud-settings.custom-domain",
        defaultValue: "Custom Domain",
        comment: "Cloud settings label for custom domain"
      )
    }
    static var googleCredentialsSection: String {
      string(
        "cloud-settings.google-credentials-section",
        defaultValue: "Google Drive Credentials",
        comment: "Section title for Google Drive client credentials"
      )
    }
    static var googleClientId: String {
      string(
        "cloud-settings.google-client-id",
        defaultValue: "Client ID",
        comment: "Google Drive Client ID field label"
      )
    }
    static var googleClientSecret: String {
      string(
        "cloud-settings.google-client-secret",
        defaultValue: "Client Secret",
        comment: "Google Drive Client Secret field label"
      )
    }
    static var googleSetupGuide: String {
      string(
        "cloud-settings.google-setup-guide",
        defaultValue: "Bring your own credentials to protect privacy. Create a Desktop App OAuth Client ID in your Google Cloud Console.",
        comment: "Google Drive client setup guide text"
      )
    }
    static var imgbbCredentialsSection: String {
      string(
        "cloud-settings.imgbb-credentials-section",
        defaultValue: "imgbb API Key",
        comment: "Section title for the imgbb API key"
      )
    }
    static var imgbbAPIKey: String {
      string(
        "cloud-settings.imgbb-api-key",
        defaultValue: "API Key",
        comment: "Label for the imgbb API key field"
      )
    }
    static var imgbbAPIKeyTooltip: String {
      string(
        "cloud-settings.imgbb-api-key-tooltip",
        defaultValue: "Your imgbb API key. Rockshot stores it only in the macOS Keychain.",
        comment: "Tooltip for the imgbb API key field"
      )
    }
    static var imgbbGetAPIKey: String {
      string(
        "cloud-settings.imgbb-get-api-key",
        defaultValue: "Get an API key",
        comment: "Link that opens the imgbb API key page"
      )
    }
    static var imgbbPublicWarning: String {
      string(
        "cloud-settings.imgbb-public-warning",
        defaultValue: "imgbb links are public. Anyone with the link can view the image, so don't upload anything private.",
        comment: "Warning that images uploaded to imgbb are publicly accessible"
      )
    }
    static var imgbbExpirationInfo: String {
      string(
        "cloud-settings.imgbb-expiration-info",
        defaultValue: "imgbb deletes each image after the selected period. Permanent keeps images until you delete them.",
        comment: "Note about how imgbb expiration works"
      )
    }
    static var imgbbDeleteInfo: String {
      string(
        "cloud-settings.imgbb-delete-info",
        defaultValue: "imgbb has no delete API. Deleting an upload in Rockshot opens its imgbb delete page in your browser. imgbb accepts images up to 32 MB, not videos.",
        comment: "Note about deleting imgbb uploads and imgbb limits"
      )
    }
    static var googleAuthSection: String {
      string(
        "cloud-settings.google-auth-section",
        defaultValue: "Google Authorization",
        comment: "Section title for Google Drive OAuth authorization"
      )
    }
    static var googleAuthorize: String {
      string(
        "cloud-settings.google-authorize",
        defaultValue: "Authorize with Google",
        comment: "Button text to authorize Google Drive"
      )
    }
    static var googleAuthorizing: String {
      string(
        "cloud-settings.google-authorizing",
        defaultValue: "Authorizing…",
        comment: "Button text when Google Drive authorization is in progress"
      )
    }
    static var googleAuthorized: String {
      string(
        "cloud-settings.google-authorized",
        defaultValue: "Authorized",
        comment: "Status text when Google Drive authorization is successful"
      )
    }
    static func googleConnectedAs(_ email: String) -> String {
      format(
        "cloud-settings.google-connected-as",
        defaultValue: "Connected as: %@",
        comment: "Label showing the authorized Google account email",
        email
      )
    }

    static var googleFolderSection: String {
      string(
        "cloud-settings.google-folder-section",
        defaultValue: "Google Drive Folder",
        comment: "Section title for Google Drive folder settings"
      )
    }
    static var googleFolderName: String {
      string(
        "cloud-settings.google-folder-name",
        defaultValue: "Folder Name",
        comment: "Google Drive Folder Name field label"
      )
    }
    static var googleFolderDescription: String {
      string(
        "cloud-settings.google-folder-description",
        defaultValue: "Screenshots and videos will be saved under this folder in your Google Drive (default: Rockshot).",
        comment: "Google Drive Folder Name description"
      )
    }
    static var shareLinksSection: String {
      string(
        "cloud-settings.share-links-section",
        defaultValue: "Share Links",
        comment: "Section title for Cloud share link settings"
      )
    }
    static var shareLinkStyleTitle: String {
      string(
        "cloud-settings.share-link-style-title",
        defaultValue: "Link Style",
        comment: "Cloud settings title for choosing how new share links look"
      )
    }
    static var shareLinkStyleDescription: String {
      string(
        "cloud-settings.share-link-style-description",
        defaultValue: "Short hides the file name and capture time from the link. Existing links don't change.",
        comment: "Cloud settings description for choosing how new share links look"
      )
    }
    static var shareLinkStyleDescriptive: String {
      string(
        "cloud-settings.share-link-style-descriptive",
        defaultValue: "Descriptive",
        comment: "Share link style option: the link shows the capture time and file name"
      )
    }
    static var shareLinkStyleShort: String {
      string(
        "cloud-settings.share-link-style-short",
        defaultValue: "Short",
        comment: "Share link style option: the link is short and random"
      )
    }
    static var uploadsWindowSection: String {
      string(
        "cloud-settings.uploads-window-section",
        defaultValue: "Uploads Window",
        comment: "Section title for Cloud Uploads window settings"
      )
    }
    static var uploadsWindowPositionTitle: String {
      string(
        "cloud-settings.uploads-window-position-title",
        defaultValue: "Floating Position",
        comment: "Cloud settings title for choosing the Cloud Uploads floating window position"
      )
    }
    static var uploadsWindowPositionDescription: String {
      string(
        "cloud-settings.uploads-window-position-description",
        defaultValue: "Choose where Cloud Uploads opens on screen",
        comment: "Cloud settings description for choosing the Cloud Uploads floating window position"
      )
    }
    static var uploadsWindowPositionTop: String {
      string(
        "cloud-settings.uploads-window-position-top",
        defaultValue: "Top",
        comment: "Cloud Uploads floating window position option"
      )
    }
    static var uploadsWindowPositionCenter: String {
      string(
        "cloud-settings.uploads-window-position-center",
        defaultValue: "Center",
        comment: "Cloud Uploads floating window position option"
      )
    }
    static var uploadsWindowPositionBottom: String {
      string(
        "cloud-settings.uploads-window-position-bottom",
        defaultValue: "Bottom",
        comment: "Cloud Uploads floating window position option"
      )
    }
    static var storedSecurelyInKeychain: String {
      string(
        "cloud-settings.stored-securely-in-keychain",
        defaultValue: "Stored securely in Keychain",
        comment: "Status text shown when cloud credentials are stored securely in the Keychain"
      )
    }
    static var edit: String {
      string(
        "cloud-settings.edit",
        defaultValue: "Edit",
        comment: "Button title for editing cloud settings"
      )
    }
    static var skip: String {
      string(
        "cloud-settings.skip",
        defaultValue: "Skip",
        comment: "Button title for skipping a cloud password-related step"
      )
    }
    static var reset: String {
      string(
        "cloud-settings.reset",
        defaultValue: "Reset",
        comment: "Button title for resetting cloud settings"
      )
    }
    static var editCredentialsPasswordPrompt: String {
      string(
        "cloud-settings.edit-credentials-password-prompt",
        defaultValue: "Enter your protection password to edit cloud credentials.",
        comment: "Password prompt shown before editing protected cloud credentials"
      )
    }
    static var importCredentialsPasswordPrompt: String {
      string(
        "cloud-settings.import-credentials-password-prompt",
        defaultValue: "Enter your protection password to import credentials over the current cloud setup.",
        comment: "Password prompt shown before importing protected cloud credentials"
      )
    }
    static var exportCredentialsPasswordPrompt: String {
      string(
        "cloud-settings.export-credentials-password-prompt",
        defaultValue: "Enter your protection password to export the current cloud credentials.",
        comment: "Password prompt shown before exporting protected cloud credentials"
      )
    }
    static var passwordRequiredTitle: String {
      string(
        "cloud-settings.password-required-title",
        defaultValue: "Password Required",
        comment: "Title for the cloud password gate sheet"
      )
    }
    static var protectionPassword: String {
      string(
        "cloud-settings.protection-password",
        defaultValue: "Protection Password",
        comment: "Cloud settings password field title or placeholder"
      )
    }
    static var verify: String {
      string(
        "cloud-settings.verify",
        defaultValue: "Verify",
        comment: "Button title for verifying the cloud protection password"
      )
    }
    static var forgotPasswordResetConfiguration: String {
      string(
        "cloud-settings.forgot-password-reset-configuration",
        defaultValue: "Forgot Password? Reset Configuration",
        comment: "Button title for resetting cloud configuration when the password is forgotten"
      )
    }
    static func incorrectPasswordAttempts(_ attempts: Int) -> String {
      format(
        "cloud-settings.incorrect-password-attempts",
        defaultValue: "Incorrect password. Please try again. (%d failed attempts)",
        comment: "Error shown when the cloud protection password is incorrect. %d is the number of failed attempts.",
        attempts
      )
    }

    static var protectCredentialsTitle: String {
      string(
        "cloud-settings.protect-credentials-title",
        defaultValue: "Protect Your Cloud Credentials",
        comment: "Title for the initial cloud password setup view"
      )
    }
    static var protectCredentialsDescription: String {
      string(
        "cloud-settings.protect-credentials-description",
        defaultValue: "Set a password to prevent unauthorized access to your cloud configuration. This password will be required to view or edit your credentials.",
        comment: "Description for the initial cloud password setup view"
      )
    }
    static var confirmPassword: String {
      string(
        "cloud-settings.confirm-password",
        defaultValue: "Confirm Password",
        comment: "Cloud settings label for confirming a password"
      )
    }
    static var setPassword: String {
      string(
        "cloud-settings.set-password",
        defaultValue: "Set Password",
        comment: "Button title for saving a cloud protection password"
      )
    }
    static var skipForNow: String {
      string(
        "cloud-settings.skip-for-now",
        defaultValue: "Skip for Now",
        comment: "Button title for skipping cloud password setup"
      )
    }
    static var forgotPasswordInfo: String {
      string(
        "cloud-settings.forgot-password-info",
        defaultValue: "If you forget this password, you will need to reset your cloud configuration and re-enter all credentials.",
        comment: "Informational note about forgetting the cloud protection password"
      )
    }
    static var skipPasswordProtectionTitle: String {
      string(
        "cloud-settings.skip-password-protection-title",
        defaultValue: "Skip Password Protection?",
        comment: "Alert title for skipping cloud password protection"
      )
    }
    static var skipPasswordProtectionMessage: String {
      string(
        "cloud-settings.skip-password-protection-message",
        defaultValue: "Without a password, anyone with access to your Mac can view and modify your cloud credentials. We strongly recommend setting a password.",
        comment: "Alert message for skipping cloud password protection"
      )
    }
    static var passwordsDoNotMatch: String {
      string(
        "cloud-settings.passwords-do-not-match",
        defaultValue: "Passwords do not match.",
        comment: "Validation error when cloud password confirmation does not match"
      )
    }
    static func passwordMinimumLength(_ minimumLength: Int) -> String {
      format(
        "cloud-settings.password-minimum-length",
        defaultValue: "Password must be at least %d characters.",
        comment: "Validation error when cloud password is too short. %d is the minimum length.",
        minimumLength
      )
    }

    static func failedToSavePassword(_ message: String) -> String {
      format(
        "cloud-settings.failed-to-save-password",
        defaultValue: "Failed to save password: %@",
        comment: "Error shown when saving the cloud protection password fails. %@ is the lower-level error message.",
        message
      )
    }

    static var transferSection: String {
      string(
        "cloud-settings.transfer-section",
        defaultValue: "Transfer",
        comment: "Section title for cloud credential transfer actions"
      )
    }
    static var importEncryptedArchive: String {
      string(
        "cloud-settings.import-encrypted-archive",
        defaultValue: "Import Encrypted Archive",
        comment: "Button title for importing an encrypted cloud credential archive"
      )
    }
    static var importEncryptedArchiveDescription: String {
      string(
        "cloud-settings.import-encrypted-archive-description",
        defaultValue: "Load a previously exported Rockshot cloud archive to prefill this form.",
        comment: "Description for importing an encrypted cloud credential archive"
      )
    }
    static var provider: String {
      string(
        "cloud-settings.provider",
        defaultValue: "Provider",
        comment: "Cloud settings label for provider selection"
      )
    }
    static var providerTooltip: String {
      string(
        "cloud-settings.provider-tooltip",
        defaultValue: "Select your cloud storage provider",
        comment: "Tooltip for the cloud provider picker"
      )
    }
    static var credentialsSection: String {
      string(
        "cloud-settings.credentials-section",
        defaultValue: "Credentials",
        comment: "Section title for cloud credentials"
      )
    }
    static var accessKeyID: String {
      string(
        "cloud-settings.access-key-id",
        defaultValue: "Access Key ID",
        comment: "Cloud settings label for access key ID"
      )
    }
    static var accessKeyTooltip: String {
      string(
        "cloud-settings.access-key-tooltip",
        defaultValue: "Your cloud provider access key",
        comment: "Tooltip for the access key field"
      )
    }
    static var secretAccessKey: String {
      string(
        "cloud-settings.secret-access-key",
        defaultValue: "Secret Access Key",
        comment: "Cloud settings label for secret access key"
      )
    }
    static var secretKeyTooltip: String {
      string(
        "cloud-settings.secret-key-tooltip",
        defaultValue: "Your cloud provider secret key",
        comment: "Tooltip for the secret key field"
      )
    }
    static var storageSection: String {
      string(
        "cloud-settings.storage-section",
        defaultValue: "Storage",
        comment: "Section title for cloud storage configuration"
      )
    }
    static var bucketName: String {
      string(
        "cloud-settings.bucket-name",
        defaultValue: "Bucket Name",
        comment: "Cloud settings label for bucket name"
      )
    }
    static var bucketTooltip: String {
      string(
        "cloud-settings.bucket-tooltip",
        defaultValue: "S3 or R2 bucket name",
        comment: "Tooltip for the bucket name field"
      )
    }
    static var regionTooltip: String {
      string(
        "cloud-settings.region-tooltip",
        defaultValue: "AWS region (e.g. us-east-1)",
        comment: "Tooltip for the cloud region field"
      )
    }
    static var endpointTooltipS3: String {
      string(
        "cloud-settings.endpoint-tooltip-s3",
        defaultValue: "Optional custom S3 endpoint for LocalStack or other S3-compatible storage",
        comment: "Tooltip for the optional S3 endpoint field"
      )
    }
    static var endpointTooltipR2: String {
      string(
        "cloud-settings.endpoint-tooltip-r2",
        defaultValue: "R2 account endpoint URL",
        comment: "Tooltip for the R2 endpoint field"
      )
    }
    static var customDomainTooltip: String {
      string(
        "cloud-settings.custom-domain-tooltip",
        defaultValue: "Public access domain (optional)",
        comment: "Tooltip for the custom domain field"
      )
    }
    static var fileExpirationSection: String {
      string(
        "cloud-settings.file-expiration-section",
        defaultValue: "File Expiration",
        comment: "Section title for cloud file expiration settings"
      )
    }
    static var noLifecycleRuleWarning: String {
      string(
        "cloud-settings.no-lifecycle-rule-warning",
        defaultValue: "No lifecycle rule will be set. Files will remain permanently unless manually deleted.",
        comment: "Warning shown when cloud file expiration is set to permanent"
      )
    }
    static var lifecycleRuleInfo: String {
      string(
        "cloud-settings.lifecycle-rule-info",
        defaultValue: "A lifecycle rule will be configured on your bucket to auto-delete files after the selected period. Deletion may take up to 24 hours after expiration.",
        comment: "Informational note shown when cloud file expiration is set to an auto-delete period"
      )
    }
    static var protectionPasswordSection: String {
      string(
        "cloud-settings.protection-password-section",
        defaultValue: "Protection Password",
        comment: "Section title for the cloud protection password settings"
      )
    }
    static var password: String {
      string(
        "cloud-settings.password",
        defaultValue: "Password",
        comment: "Cloud settings label for password"
      )
    }
    static var passwordTooltip: String {
      string(
        "cloud-settings.password-tooltip",
        defaultValue: "Optional password to protect credentials from unauthorized access",
        comment: "Tooltip for the cloud protection password field"
      )
    }
    static var optional: String {
      string(
        "cloud-settings.optional",
        defaultValue: "Optional",
        comment: "Placeholder shown for an optional field"
      )
    }
    static var confirmPasswordTooltip: String {
      string(
        "cloud-settings.confirm-password-tooltip",
        defaultValue: "Re-enter the protection password",
        comment: "Tooltip for confirming the cloud protection password"
      )
    }
    static var protectionRecommendation: String {
      string(
        "cloud-settings.protection-recommendation",
        defaultValue: "We recommend setting a password to protect your cloud credentials from unauthorized access. This password will be required to view or edit your configuration.",
        comment: "Informational note recommending a cloud protection password"
      )
    }
    static var connectionVerifiedSuccessfully: String {
      string(
        "cloud-settings.connection-verified-successfully",
        defaultValue: "Connection verified successfully!",
        comment: "Success message shown after validating cloud credentials"
      )
    }
    static var limitedPermissionsWarning: String {
      string(
        "cloud-settings.limited-permissions-warning",
        defaultValue: "Connected with limited permissions. Auto-cleanup (lifecycle rules) is unavailable — files will remain until manually deleted.",
        comment: "Warning shown when cloud credentials lack lifecycle management permissions"
      )
    }
    static var testing: String {
      string(
        "cloud-settings.testing",
        defaultValue: "Testing...",
        comment: "Button label shown while cloud credentials are being validated"
      )
    }
    static var saveAndTest: String {
      string(
        "cloud-settings.save-and-test",
        defaultValue: "Save & Test",
        comment: "Button title for saving and validating cloud credentials"
      )
    }
    static var proceedWithoutPasswordTitle: String {
      string(
        "cloud-settings.proceed-without-password-title",
        defaultValue: "Proceed Without Password?",
        comment: "Alert title for proceeding without a cloud protection password"
      )
    }
    static var proceedWithoutPasswordMessage: String {
      string(
        "cloud-settings.proceed-without-password-message",
        defaultValue: "Without a password, anyone with access to your Mac can view and modify your cloud credentials. We strongly recommend setting a password to protect your configuration.",
        comment: "Alert message for proceeding without a cloud protection password"
      )
    }
    static var protectionPasswordsDoNotMatch: String {
      string(
        "cloud-settings.protection-passwords-do-not-match",
        defaultValue: "Protection passwords do not match.",
        comment: "Validation error when cloud protection passwords do not match"
      )
    }
    static func protectionPasswordMinimumLength(_ minimumLength: Int) -> String {
      format(
        "cloud-settings.protection-password-minimum-length",
        defaultValue: "Protection password must be at least %d characters.",
        comment: "Validation error when cloud protection password is too short. %d is the minimum length.",
        minimumLength
      )
    }

    static func configurationSavedButPasswordSetupFailed(_ message: String) -> String {
      format(
        "cloud-settings.configuration-saved-password-setup-failed",
        defaultValue: "Configuration saved, but password setup failed: %@",
        comment: "Validation error shown when cloud configuration is saved but password setup fails. %@ is the lower-level error message.",
        message
      )
    }
  }

  enum AnnotateUI {
    static var cloudNotConfiguredTitle: String {
      string(
        "annotate.cloud-not-configured-title",
        defaultValue: "Cloud Not Configured",
        comment: "Alert title shown when annotate cloud upload is unavailable because cloud is not configured"
      )
    }
    static var cloudNotConfiguredMessage: String {
      string(
        "annotate.cloud-not-configured-message",
        defaultValue: "Please set up your cloud credentials in Preferences -> Cloud before uploading.",
        comment: "Alert message shown when annotate cloud upload is unavailable because cloud is not configured"
      )
    }
    static var moveSelection: String {
      string(
        "annotate.move-selection",
        defaultValue: "Move selected area (Space + mouse drag)",
        comment: "Tooltip for dragging the inline area annotate selected region"
      )
    }
    static var overwriteCloudFileTitle: String {
      string(
        "annotate.overwrite-cloud-file-title",
        defaultValue: "Overwrite Cloud File?",
        comment: "Alert title shown before replacing an existing cloud file from annotate"
      )
    }
    static var overwriteCloudFileMessage: String {
      string(
        "annotate.overwrite-cloud-file-message",
        defaultValue: "This image was previously uploaded to cloud. Re-uploading will replace the existing file with your changes.",
        comment: "Alert message shown before replacing an existing cloud file from annotate"
      )
    }
    static func fitWithShortcut(_ shortcut: String) -> String {
      format(
        "annotate.fit-with-shortcut",
        defaultValue: "Fit (%@)",
        comment: "Zoom menu item for fitting the annotated image to the canvas. %@ is the keyboard shortcut.",
        shortcut
      )
    }

    static var modeAnnotate: String {
      string(
        "annotate.mode-annotate",
        defaultValue: "Annotate",
        comment: "Annotate editor mode label"
      )
    }
    static var modeMockup: String {
      string(
        "annotate.mode-mockup",
        defaultValue: "3D",
        comment: "Annotate editor mode label"
      )
    }
    static var modePreview: String {
      string(
        "annotate.mode-preview",
        defaultValue: "Preview",
        comment: "Annotate editor mode label"
      )
    }
    static var dragToApp: String {
      string(
        "annotate.drag-to-app",
        defaultValue: "Drag to app",
        comment: "Annotate drag handle label"
      )
    }
    static var dragToAppHelp: String {
      string(
        "annotate.drag-to-app-help",
        defaultValue: "Drag this to another app to share the annotated image",
        comment: "Tooltip shown for the annotate drag handle"
      )
    }
    static var extractText: String {
      string(
        "annotate.extract-text",
        defaultValue: "Extract Text",
        comment: "Context-menu action that extracts text from the underlying annotate image"
      )
    }
    static var arrange: String {
      string(
        "annotate.arrange",
        defaultValue: "Arrange",
        comment: "Context-menu submenu for changing layer stacking order"
      )
    }
    static var wheelHudStroke: String {
      string("annotate.wheel-hud.stroke", defaultValue: "Stroke", comment: "HUD label for stroke width")
    }
    static var wheelHudBlur: String {
      string("annotate.wheel-hud.blur", defaultValue: "Blur", comment: "HUD label for blur intensity")
    }
    static var wheelHudDim: String {
      string("annotate.wheel-hud.dim", defaultValue: "Dim", comment: "HUD label for spotlight dim opacity")
    }
    static var wheelHudCounterSize: String {
      string("annotate.wheel-hud.counter-size", defaultValue: "Size", comment: "HUD label for counter size")
    }
    static var wheelHudFontSize: String {
      string("annotate.wheel-hud.font-size", defaultValue: "Font", comment: "HUD label for text font size")
    }
    static var wheelHudZoom: String {
      string("annotate.wheel-hud.zoom", defaultValue: "Zoom", comment: "HUD label for magnifier zoom")
    }
    static var wheelHudCornerRadius: String {
      string("annotate.wheel-hud.corner-radius", defaultValue: "Radius", comment: "HUD label for corner radius")
    }
    static var wheelHudScale: String {
      string("annotate.wheel-hud.scale", defaultValue: "Size", comment: "HUD label for uniform scale")
    }
    static var wheelHudOpacity: String {
      string("annotate.wheel-hud.opacity", defaultValue: "Opacity", comment: "HUD label for watermark opacity")
    }
    static var wheelHudRotate: String {
      string("annotate.wheel-hud.rotate", defaultValue: "Rotate", comment: "HUD label for rotation degrees")
    }
    static var bringToFront: String {
      string(
        "annotate.arrange.bring-to-front",
        defaultValue: "Bring to Front",
        comment: "Move the selected layer above all others"
      )
    }
    static var bringForward: String {
      string(
        "annotate.arrange.bring-forward",
        defaultValue: "Bring Forward",
        comment: "Move the selected layer one step up"
      )
    }
    static var sendBackward: String {
      string(
        "annotate.arrange.send-backward",
        defaultValue: "Send Backward",
        comment: "Move the selected layer one step down"
      )
    }
    static var sendToBack: String {
      string(
        "annotate.arrange.send-to-back",
        defaultValue: "Send to Back",
        comment: "Move the selected layer below all others"
      )
    }
    static var newWindow: String {
      string(
        "annotate.new-window",
        defaultValue: "New Annotate Window",
        comment: "Tooltip shown for opening another independent annotate window"
      )
    }
    static var clipboardImagePromptTitle: String {
      string(
        "annotate.clipboard-image-prompt-title",
        defaultValue: "Load Clipboard Image?",
        comment: "Alert title shown when opening Annotate with an image in the clipboard"
      )
    }
    static var clipboardImagePromptMessage: String {
      string(
        "annotate.clipboard-image-prompt-message",
        defaultValue: "Annotate found an image in your clipboard. Load it onto the canvas?",
        comment: "Alert message shown when opening Annotate with an image in the clipboard"
      )
    }
    static var loadImageButton: String {
      string(
        "annotate.load-image-button",
        defaultValue: "Load Image",
        comment: "Button title for loading a clipboard image into Annotate"
      )
    }
    static var notNowButton: String {
      string(
        "annotate.not-now-button",
        defaultValue: "Not Now",
        comment: "Button title for skipping clipboard image loading"
      )
    }
    static var dontAskAgain: String {
      string(
        "annotate.dont-ask-again",
        defaultValue: "Don't ask again",
        comment: "Checkbox label for remembering the clipboard image prompt choice"
      )
    }
    static var uploadedToCloud: String {
      string(
        "annotate.uploaded-to-cloud",
        defaultValue: "Uploaded to Cloud",
        comment: "Tooltip shown when the annotate asset has already been uploaded to cloud"
      )
    }
    static var reuploadToCloud: String {
      string(
        "annotate.reupload-to-cloud",
        defaultValue: "Re-upload to Cloud",
        comment: "Tooltip shown when the annotate asset can be re-uploaded to cloud"
      )
    }
    static var uploadToCloud: String {
      string(
        "annotate.upload-to-cloud",
        defaultValue: "Upload to Cloud",
        comment: "Tooltip shown when the annotate asset can be uploaded to cloud"
      )
    }
    static var pinWindow: String {
      string(
        "annotate.pin-window",
        defaultValue: "Pin window",
        comment: "Tooltip shown for pinning the annotate window"
      )
    }
    static var unpinWindow: String {
      string(
        "annotate.unpin-window",
        defaultValue: "Unpin window",
        comment: "Tooltip shown for unpinning the annotate window"
      )
    }
    static var copyToClipboard: String {
      string(
        "annotate.copy-to-clipboard",
        defaultValue: "Copy to clipboard",
        comment: "Tooltip shown for copying the annotated image to the clipboard"
      )
    }
    static var deleteScreenshotTitle: String {
      string(
        "annotate.delete-screenshot-title",
        defaultValue: "Delete Screenshot",
        comment: "Alert title shown before deleting the source screenshot from annotate"
      )
    }
    static func deleteScreenshotMessage(_ filename: String) -> String {
      format(
        "annotate.delete-screenshot-message",
        defaultValue: "This will move \"%@\" to Trash.",
        comment: "Alert message shown before deleting the source screenshot from annotate. %@ is the file name.",
        filename
      )
    }

    static var backgroundCutoutTitle: String {
      string(
        "annotate.background-cutout-title",
        defaultValue: "Background Cutout",
        comment: "Alert title for annotate background cutout errors"
      )
    }
    static var unableToRemoveBackground: String {
      string(
        "annotate.unable-to-remove-background",
        defaultValue: "Unable to remove background.",
        comment: "Fallback error shown when background removal fails without a specific localized message"
      )
    }
    static var crop: String {
      string(
        "annotate.crop",
        defaultValue: "Crop",
        comment: "Tooltip for entering crop mode in annotate"
      )
    }
    static var cutOut: String {
      string(
        "annotate.cut-out",
        defaultValue: "Cut Out",
        comment: "Tooltip for entering the cut out mode in annotate"
      )
    }
    static var cutOutHint: String {
      string(
        "annotate.cut-out-hint",
        defaultValue: "Drag on the image to select a strip",
        comment: "Hint shown in cut out mode before a strip is drawn"
      )
    }
    static var cutOutHorizontal: String {
      string(
        "annotate.cut-out-horizontal",
        defaultValue: "Horizontal strip",
        comment: "Cut out orientation toggle: horizontal band, image shrinks vertically"
      )
    }
    static var cutOutVertical: String {
      string(
        "annotate.cut-out-vertical",
        defaultValue: "Vertical strip",
        comment: "Cut out orientation toggle: vertical band, image shrinks horizontally"
      )
    }
    static var cutOutRemove: String {
      string(
        "annotate.cut-out-remove",
        defaultValue: "Remove and join",
        comment: "Cut out mode: remove the strip and join the halves"
      )
    }
    static var cutOutInsert: String {
      string(
        "annotate.cut-out-insert",
        defaultValue: "Add empty space",
        comment: "Cut out mode: push content apart and add an empty strip"
      )
    }
    static var cutOutRemoveBadge: String {
      string(
        "annotate.cut-out-remove-badge",
        defaultValue: "−%@",
        comment: "Strip size badge in remove mode. %@ is the pixel dimension"
      )
    }
    static var cutOutInsertBadge: String {
      string(
        "annotate.cut-out-insert-badge",
        defaultValue: "+%@",
        comment: "Strip size badge in insert mode. %@ is the pixel dimension"
      )
    }
    static var rotateLeft: String {
      string(
        "annotate.rotate-left",
        defaultValue: "Rotate left 90°",
        comment: "Tooltip for rotating the source image 90° counter-clockwise"
      )
    }
    static var rotateRight: String {
      string(
        "annotate.rotate-right",
        defaultValue: "Rotate right 90°",
        comment: "Tooltip for rotating the source image 90° clockwise"
      )
    }
    static var flipHorizontal: String {
      string(
        "annotate.flip-horizontal",
        defaultValue: "Flip horizontal",
        comment: "Menu item for mirroring the source image left to right"
      )
    }
    static var flipVertical: String {
      string(
        "annotate.flip-vertical",
        defaultValue: "Flip vertical",
        comment: "Menu item for mirroring the source image top to bottom"
      )
    }
    static var rotateNinetyHelp: String {
      string(
        "annotate.rotate-ninety-help",
        defaultValue: "Rotate 90° clockwise",
        comment: "Tooltip for the inspector button that rotates the selected annotations by 90°"
      )
    }
    static var rotateCustomAngleHelp: String {
      string(
        "annotate.rotate-custom-angle-help",
        defaultValue: "Click to enter a custom angle",
        comment: "Tooltip for the rotation angle readout; clicking turns it into a text field"
      )
    }
    static var rotateAndFlip: String {
      string(
        "annotate.rotate-and-flip",
        defaultValue: "Rotate & flip",
        comment: "Tooltip for the toolbar menu that rotates or flips the source image"
      )
    }
    static var imageMenu: String {
      string(
        "annotate.image-menu",
        defaultValue: "Image",
        comment: "Tooltip for the toolbar menu with whole-image actions: add image, cut out, rotate, flip, remove background"
      )
    }
    static var customizeToolbarEllipsis: String {
      string(
        "annotate.customize-toolbar-ellipsis",
        defaultValue: "Customize Toolbar…",
        comment: "Menu item in the annotate toolbar More menu and context menu that opens the toolbar customization sheet"
      )
    }
    static var customizeToolbarTitle: String {
      string(
        "annotate.customize-toolbar-title",
        defaultValue: "Customize Toolbar",
        comment: "Title of the annotate toolbar customization sheet"
      )
    }
    static var customizeInlineToolbarTitle: String {
      string(
        "annotate.customize-inline-toolbar-title",
        defaultValue: "Customize Capture Markup Toolbar",
        comment: "Title of the Capture Markup toolbar customization sheet"
      )
    }
    static var allToolsPinnedHint: String {
      string(
        "annotate.all-tools-pinned-hint",
        defaultValue: "All tools are shown on the toolbar",
        comment: "Empty-state message in the Capture Markup More popover when every drawable tool is pinned"
      )
    }
    static var scrollingCaptureDisabledAfterAnnotating: String {
      string(
        "annotate.scrolling-capture-disabled-after-annotating",
        defaultValue: "Scrolling Capture (available before adding annotations)",
        comment: "Tooltip shown on the Capture Markup Scrolling Capture action once annotations exist"
      )
    }
    static var customizeToolbarHint: String {
      string(
        "annotate.customize-toolbar-hint",
        defaultValue: "Drag to reorder. Unchecked tools move to the More menu and keep their shortcuts.",
        comment: "Hint in the annotate toolbar customization sheet"
      )
    }
    static var restoreDefaultToolbar: String {
      string(
        "annotate.restore-default-toolbar",
        defaultValue: "Restore Defaults",
        comment: "Button that restores the default annotate toolbar layout"
      )
    }
    static var toolFamilySwitchHint: String {
      string(
        "annotate.tool-family-switch-hint",
        defaultValue: "Click again to switch",
        comment: "Tooltip suffix on a toolbar tool that groups variants (e.g. rectangle / oval): clicking the active tool again opens the variants"
      )
    }
    static var toggleSidebar: String {
      string(
        "annotate.toggle-sidebar",
        defaultValue: "Toggle sidebar",
        comment: "Tooltip for toggling the annotate sidebar"
      )
    }
    static var autoRedactSensitiveData: String {
      string(
        "annotate.auto-redact-sensitive-data",
        defaultValue: "Auto Redact Sensitive Data",
        comment: "Tooltip for triggering automatic sensitive-data redaction in annotate"
      )
    }
    static var autoRedact: String {
      string(
        "annotate.auto-redact",
        defaultValue: "Auto Redact",
        comment: "Label for auto redaction button"
      )
    }
    static var autoRedactionScanning: String {
      string(
        "annotate.auto-redaction-scanning",
        defaultValue: "Scanning for sensitive data...",
        comment: "Toast and tooltip shown while annotate scans locally for sensitive data"
      )
    }
    static var autoRedactionNoMatches: String {
      string(
        "annotate.auto-redaction-no-matches",
        defaultValue: "No sensitive data found.",
        comment: "Toast shown when automatic sensitive-data redaction finds no matches"
      )
    }
    static var autoRedactionImageUnavailable: String {
      string(
        "annotate.auto-redaction-image-unavailable",
        defaultValue: "No image available to scan.",
        comment: "Toast shown when automatic sensitive-data redaction cannot run because no image is loaded"
      )
    }
    static var autoRedactFaces: String {
      string(
        "annotate.auto-redact-faces",
        defaultValue: "Auto Redact Faces",
        comment: "Tooltip for blurring every face Vision detects in the image"
      )
    }
    static var autoRedactPeople: String {
      string(
        "annotate.auto-redact-people",
        defaultValue: "Auto Redact People",
        comment: "Tooltip for blurring every person Vision detects in the image"
      )
    }
    static func autoRedact(_ target: AnnotateVisualRedactionTarget) -> String {
      switch target {
      case .faces: return autoRedactFaces
      case .people: return autoRedactPeople
      }
    }
    static func autoRedactionScanning(_ target: AnnotateVisualRedactionTarget) -> String {
      switch target {
      case .faces:
        return string(
          "annotate.auto-redaction-scanning-faces",
          defaultValue: "Detecting faces...",
          comment: "Toast shown while annotate detects faces locally for redaction"
        )
      case .people:
        return string(
          "annotate.auto-redaction-scanning-people",
          defaultValue: "Detecting people...",
          comment: "Toast shown while annotate detects people locally for redaction"
        )
      }
    }
    static func autoRedactionNoMatches(_ target: AnnotateVisualRedactionTarget) -> String {
      switch target {
      case .faces:
        return string(
          "annotate.auto-redaction-no-faces",
          defaultValue: "No faces found.",
          comment: "Toast shown when automatic face redaction finds no faces"
        )
      case .people:
        return string(
          "annotate.auto-redaction-no-people",
          defaultValue: "No people found.",
          comment: "Toast shown when automatic people redaction finds no people"
        )
      }
    }
    static func autoRedactionComplete(_ count: Int) -> String {
      format(
        "annotate.auto-redaction-complete",
        defaultValue: "Added %d redactions.",
        comment: "Toast shown after automatic sensitive-data redaction completes. %d is the number of blur annotations added.",
        count
      )
    }

    static var backgroundRemovedClickToRestore: String {
      string(
        "annotate.background-removed-click-to-restore",
        defaultValue: "Background Removed (Click to restore)",
        comment: "Tooltip shown when background cutout is active and can be restored"
      )
    }
    static var removeBackgroundAutoCropsWhenSafe: String {
      string(
        "annotate.remove-background-auto-crops-when-safe",
        defaultValue: "Remove Background (Auto-crops when safe)",
        comment: "Tooltip shown when background cutout will auto-crop after removing the background"
      )
    }
    static var removeBackgroundAutoCropDisabledInSettings: String {
      string(
        "annotate.remove-background-auto-crop-disabled",
        defaultValue: "Remove Background (Auto-crop disabled in Settings)",
        comment: "Tooltip shown when background cutout is available but auto-crop is disabled in settings"
      )
    }
    static var requiresMacOS14OrLater: String {
      string(
        "annotate.requires-macos-14",
        defaultValue: "Requires macOS 14+",
        comment: "Tooltip shown when background cutout is unavailable on older macOS versions"
      )
    }
    static var dropImageHere: String {
      string(
        "annotate.drop-image-here",
        defaultValue: "Drop an image here",
        comment: "Empty state title for annotate when no image is loaded"
      )
    }
    static var captureScreenshotToAnnotate: String {
      string(
        "annotate.capture-screenshot-to-annotate",
        defaultValue: "or capture a screenshot to annotate",
        comment: "Empty state subtitle for annotate when no image is loaded"
      )
    }
    static var backgroundRatio: String {
      string(
        "annotate.background-ratio",
        defaultValue: "Background Ratio",
        comment: "Section label for choosing the annotation background canvas aspect ratio"
      )
    }
    static var toggleRuleOfThirdsGrid: String {
      string(
        "annotate.toggle-rule-of-thirds-grid",
        defaultValue: "Toggle rule of thirds grid",
        comment: "Tooltip for showing or hiding the crop grid"
      )
    }
    static var toggleCropOrientation: String {
      string(
        "annotate.toggle-crop-orientation",
        defaultValue: "Switch crop orientation",
        comment: "Tooltip for switching crop aspect ratio between landscape and portrait"
      )
    }
    static var cropSnapToEdges: String {
      string(
        "annotate.crop-snap-to-edges",
        defaultValue: "Snap to Edges",
        comment: "Tooltip and settings title for snapping crop edges to content borders while dragging"
      )
    }
    static var cropSnapToEdgesHint: String {
      string(
        "annotate.crop-snap-to-edges-hint",
        defaultValue: "Hold ⌘ to temporarily disable snapping",
        comment: "Hint appended to the snap-to-edges tooltip"
      )
    }
    static var cropSnapToEdgesDescription: String {
      string(
        "annotate.crop-snap-to-edges-description",
        defaultValue: "Snap crop edges to content borders while dragging. Hold ⌘ to temporarily disable.",
        comment: "Settings description for snapping crop edges to content borders"
      )
    }
    static var autoExpandCanvas: String {
      string(
        "annotate.auto-expand-canvas",
        defaultValue: "Expand Canvas Automatically",
        comment: "Settings title for growing the Annotate canvas when an annotation goes past the image edge"
      )
    }
    static var autoExpandCanvasDescription: String {
      string(
        "annotate.auto-expand-canvas-description",
        defaultValue: "Grow the canvas when you draw, move or resize an annotation past the image edge. The new area is transparent and is included when you save or copy.",
        comment: "Settings description for growing the Annotate canvas when an annotation goes past the image edge"
      )
    }
    static var highlighterTextSnapping: String {
      string(
        "annotate.highlighter-text-snapping",
        defaultValue: "Snap Highlight to Text",
        comment: "Settings title for snapping the highlighter to detected text lines"
      )
    }
    static var measureGestureHint: String {
      string(
        "annotate.measure-gesture-hint",
        defaultValue: "Click to measure · Drag for a box · ⌘ keeps the box",
        comment: "Hint for the Measure tool: a click pins the span under the pointer; a drag measures a box that snaps to content; holding Command keeps the dragged box"
      )
    }
    static var measureAxis: String {
      string(
        "annotate.measure-axis",
        defaultValue: "Axis",
        comment: "Quick properties group title: which directions the Measure tool measures"
      )
    }
    static var measureAxisBoth: String {
      string(
        "annotate.measure-axis.both",
        defaultValue: "Width and height",
        comment: "Measure axis option: measure both directions"
      )
    }
    static var measureAxisHorizontal: String {
      string(
        "annotate.measure-axis.horizontal",
        defaultValue: "Width only",
        comment: "Measure axis option: measure horizontally only"
      )
    }
    static var measureAxisVertical: String {
      string(
        "annotate.measure-axis.vertical",
        defaultValue: "Height only",
        comment: "Measure axis option: measure vertically only"
      )
    }
    static var measureUnit: String {
      string(
        "annotate.measure-unit",
        defaultValue: "Unit",
        comment: "Quick properties group title: unit of Measure labels"
      )
    }
    static var measureUnitPoints: String {
      string(
        "annotate.measure-unit.points",
        defaultValue: "Points",
        comment: "Measure unit option: logical points"
      )
    }
    static var measureUnitPixels: String {
      string(
        "annotate.measure-unit.pixels",
        defaultValue: "Pixels",
        comment: "Measure unit option: image pixels"
      )
    }
    static var magnifierGestureHint: String {
      string(
        "annotate.magnifier-gesture-hint",
        defaultValue: "Click to magnify in place · Drag around an area to call it out · Scroll or +/− to zoom",
        comment: "Hint for the Magnifier tool: a click puts the lens over the spot; dragging a box around an area places a zoomed lens beside it; scroll wheel or + / - over a selected lens changes its zoom"
      )
    }
    static var magnifierZoom: String {
      string(
        "annotate.magnifier-zoom",
        defaultValue: "Zoom",
        comment: "Quick properties group title: how much the Magnifier lens enlarges"
      )
    }
    static var magnifierShape: String {
      string(
        "annotate.magnifier-shape",
        defaultValue: "Shape",
        comment: "Quick properties group title: shape of the Magnifier lens"
      )
    }
    static var magnifierShapeCircle: String {
      string(
        "annotate.magnifier-shape.circle",
        defaultValue: "Circle",
        comment: "Magnifier lens shape option"
      )
    }
    static var magnifierShapeRoundedRect: String {
      string(
        "annotate.magnifier-shape.rounded-rect",
        defaultValue: "Rounded Rectangle",
        comment: "Magnifier lens shape option"
      )
    }
    static var magnifierShadow: String {
      string(
        "annotate.magnifier-shadow",
        defaultValue: "Shadow",
        comment: "Magnifier toggle: draw a drop shadow under the lens"
      )
    }
    static var magnifierConnector: String {
      string(
        "annotate.magnifier-connector",
        defaultValue: "Connector",
        comment: "Magnifier toggle: outline the magnified area and connect it to the lens with a line"
      )
    }
    static var counterGestureHint: String {
      string(
        "annotate.counter-gesture-hint",
        defaultValue: "Click to place · Drag to point",
        comment: "Hint for the Counter tool: click places a numbered badge; dragging adds an attached arrow"
      )
    }
    static var textSnap: String {
      string(
        "annotate.text-snap",
        defaultValue: "Snap",
        comment: "Compact quick-properties label for the highlighter text-snapping toggle"
      )
    }
    static var highlighterTextSnappingDescription: String {
      string(
        "annotate.highlighter-text-snapping-description",
        defaultValue: "Align highlighter strokes to nearby text lines while dragging. Hold ⌘ to temporarily disable.",
        comment: "Settings description for snapping the highlighter to detected text lines"
      )
    }
    static var autoCropToContent: String {
      string(
        "annotate.auto-crop-to-content",
        defaultValue: "Auto-Crop to Content",
        comment: "Tooltip for the auto-crop button that tightens the crop rect to detected content"
      )
    }
    static var autoCropNoContent: String {
      string(
        "annotate.auto-crop-no-content",
        defaultValue: "No content detected to crop to",
        comment: "Toast shown when auto-crop finds no content borders or subject inside the crop selection"
      )
    }
    static var toggleAspectRatioOrientation: String {
      string(
        "annotate.toggle-aspect-ratio-orientation",
        defaultValue: "Switch aspect ratio orientation",
        comment: "Tooltip for switching annotate background aspect ratio between horizontal and vertical"
      )
    }
    static var unsavedChangesTitle: String {
      string(
        "annotate.unsaved-changes-title",
        defaultValue: "Unsaved Changes",
        comment: "Alert title shown when closing annotate with unsaved changes"
      )
    }
    static var unsavedChangesMessage: String {
      string(
        "annotate.unsaved-changes-message",
        defaultValue: "You have unsaved changes. Do you want to save before closing?",
        comment: "Alert message shown when closing annotate with unsaved changes"
      )
    }
    static var dontSave: String {
      string(
        "annotate.dont-save",
        defaultValue: "Don't Save",
        comment: "Button title for discarding annotate changes"
      )
    }
    static var saveFailedTitle: String {
      string(
        "annotate.save-failed-title",
        defaultValue: "Save Failed",
        comment: "Alert title shown when annotate save fails"
      )
    }
    static var saveFailedMessage: String {
      string(
        "annotate.save-failed-message",
        defaultValue: "Rockshot couldn't write to the selected location. Please choose another folder.",
        comment: "Alert message shown when annotate save fails"
      )
    }
    static var overwriteCloudFileOnSaveMessage: String {
      string(
        "annotate.overwrite-cloud-file-on-save-message",
        defaultValue: "This image was previously uploaded to cloud. Saving will replace the cloud file with your changes.",
        comment: "Alert message shown before overwriting a cloud file while saving annotate changes"
      )
    }
    static var defaultAnnotatedFileName: String {
      string(
        "annotate.default-annotated-file-name",
        defaultValue: "annotated_image",
        comment: "Default file name for a new annotated image without a source URL"
      )
    }
    static var jpegRemovesTransparencyTitle: String {
      string(
        "annotate.jpeg-removes-transparency-title",
        defaultValue: "JPEG Removes Transparency",
        comment: "Alert title shown before saving a transparent cutout image as JPEG"
      )
    }
    static var jpegRemovesTransparencyMessage: String {
      string(
        "annotate.jpeg-removes-transparency-message",
        defaultValue: "This image uses a transparent background cutout. Saving as JPEG will flatten transparency to an opaque background. Use PNG or WebP to keep transparency.",
        comment: "Alert message shown before saving a transparent cutout image as JPEG"
      )
    }
    static var saveAsJPEG: String {
      string(
        "annotate.save-as-jpeg",
        defaultValue: "Save as JPEG",
        comment: "Button title for confirming JPEG export without transparency"
      )
    }
    static var presets: String {
      string(
        "annotate.presets",
        defaultValue: "Presets",
        comment: "Section title for annotate canvas presets"
      )
    }
    static var selectPreset: String {
      string(
        "annotate.select-preset",
        defaultValue: "Select preset",
        comment: "Placeholder label for choosing an annotate canvas preset"
      )
    }
    static var resetCanvasEffectsHelp: String {
      string(
        "annotate.reset-canvas-effects-help",
        defaultValue: "Reset background, padding, shadow, and corners",
        comment: "Tooltip for resetting annotate canvas effects"
      )
    }
    static var applySavedStylePreset: String {
      string(
        "annotate.apply-saved-style-preset",
        defaultValue: "Apply a saved style preset",
        comment: "Tooltip for opening the annotate saved preset picker"
      )
    }
    static var addNewPreset: String {
      string(
        "annotate.add-new-preset",
        defaultValue: "Add new preset",
        comment: "Button title for creating a new annotate preset"
      )
    }
    static var noPresetsYet: String {
      string(
        "annotate.no-presets-yet",
        defaultValue: "No presets yet",
        comment: "Empty state label when no annotate presets have been saved"
      )
    }
    static var deletePresetHelp: String {
      string(
        "annotate.delete-preset-help",
        defaultValue: "Delete preset",
        comment: "Tooltip for deleting an annotate preset"
      )
    }
    static var setDefaultPresetHelp: String {
      string(
        "annotate.set-default-preset-help",
        defaultValue: "Use as default preset",
        comment: "Tooltip for setting an annotate preset as the default"
      )
    }
    static var clearDefaultPresetHelp: String {
      string(
        "annotate.clear-default-preset-help",
        defaultValue: "Clear default preset",
        comment: "Tooltip for clearing the default annotate preset"
      )
    }
    static var updatePreset: String {
      string(
        "annotate.update-preset",
        defaultValue: "Update preset",
        comment: "Button title for updating the selected annotate preset"
      )
    }
    static var updateSelectedPresetHelp: String {
      string(
        "annotate.update-selected-preset-help",
        defaultValue: "Update selected preset with current values",
        comment: "Tooltip for updating the selected annotate preset"
      )
    }
    static var savePresetTitle: String {
      string(
        "annotate.save-preset-title",
        defaultValue: "Save Preset",
        comment: "Alert title for saving a new annotate preset"
      )
    }
    static var savePresetMessage: String {
      string(
        "annotate.save-preset-message",
        defaultValue: "Enter a name for this canvas preset.",
        comment: "Alert message for saving a new annotate preset"
      )
    }
    static var updatePresetTitle: String {
      string(
        "annotate.update-preset-title",
        defaultValue: "Update Preset",
        comment: "Alert title for updating an annotate preset"
      )
    }
    static func updatePresetMessage(_ presetName: String) -> String {
      format(
        "annotate.update-preset-message",
        defaultValue: "Replace \"%@\" with current settings?",
        comment: "Alert message for updating an annotate preset. %@ is the preset name.",
        presetName
      )
    }

    static var deletePresetTitle: String {
      string(
        "annotate.delete-preset-title",
        defaultValue: "Delete Preset",
        comment: "Alert title for deleting an annotate preset"
      )
    }
    static func deletePresetMessage(_ presetName: String) -> String {
      format(
        "annotate.delete-preset-message",
        defaultValue: "Delete \"%@\"?",
        comment: "Alert message for deleting an annotate preset. %@ is the preset name.",
        presetName
      )
    }

    static var presetNamePlaceholder: String {
      string(
        "annotate.preset-name-placeholder",
        defaultValue: "Preset name",
        comment: "Placeholder text for the annotate preset name field"
      )
    }
    static var presetLimitReachedTitle: String {
      string(
        "annotate.preset-limit-reached-title",
        defaultValue: "Preset Limit Reached",
        comment: "Alert title shown when the annotate preset limit is reached"
      )
    }
    static var presetLimitReachedMessage: String {
      string(
        "annotate.preset-limit-reached-message",
        defaultValue: "You can save up to 20 presets. Delete one to add a new preset.",
        comment: "Alert message shown when the annotate preset limit is reached"
      )
    }
    static var unableToSavePresetTitle: String {
      string(
        "annotate.unable-to-save-preset-title",
        defaultValue: "Unable to Save Preset",
        comment: "Alert title shown when the current annotate canvas style cannot be saved as a preset"
      )
    }
    static var unableToSavePresetMessage: String {
      string(
        "annotate.unable-to-save-preset-message",
        defaultValue: "Current canvas style cannot be stored as a preset right now.",
        comment: "Alert message shown when the current annotate canvas style cannot be saved as a preset"
      )
    }
    static var styleSection: String {
      string(
        "annotate.style-section",
        defaultValue: "Style",
        comment: "Sidebar section header for flat backdrop style strip"
      )
    }
    static var originalCanvas: String {
      string(
        "annotate.original-canvas",
        defaultValue: "Original",
        comment: "Short label under the Original (no-backdrop) style card"
      )
    }
    static var recentStyle: String {
      string(
        "annotate.recent-style",
        defaultValue: "Recent",
        comment: "Short label under the most recently used backdrop style card"
      )
    }
    static var addPresetShort: String {
      string(
        "annotate.add-preset-short",
        defaultValue: "Add",
        comment: "Short label under the add-new-preset dashed card"
      )
    }
    static var saveAsNewPreset: String {
      string(
        "annotate.save-as-new-preset",
        defaultValue: "Save as Preset",
        comment: "Popover header and tooltip for saving current canvas style as a new preset"
      )
    }
    static var renamePreset: String {
      string(
        "annotate.rename-preset",
        defaultValue: "Rename Preset",
        comment: "Context menu item and popover title for renaming a saved canvas preset"
      )
    }
    static func updateNamedPreset(_ presetName: String) -> String {
      format(
        "annotate.update-named-preset",
        defaultValue: "Update \"%@\"",
        comment: "Button title to update a named canvas preset with current settings. %@ is the preset name.",
        presetName
      )
    }
    static var moveInspectorToBottom: String {
      string(
        "annotate.move-inspector-bottom",
        defaultValue: "Move bar to bottom",
        comment: "Tooltip for moving the floating properties bar to the bottom of the canvas"
      )
    }
    static var moveInspectorToTop: String {
      string(
        "annotate.move-inspector-top",
        defaultValue: "Move bar to top",
        comment: "Tooltip for moving the floating properties bar to the top of the canvas"
      )
    }
    static var loadingWallpapers: String {
      string(
        "annotate.loading-wallpapers",
        defaultValue: "Loading wallpapers...",
        comment: "Loading label shown while annotate wallpapers are being loaded"
      )
    }
    static var removeCustomWallpaper: String {
      string(
        "annotate.remove-custom-wallpaper",
        defaultValue: "Remove custom wallpaper",
        comment: "Tooltip for removing a custom annotate wallpaper"
      )
    }
    static var textStyle: String {
      string(
        "annotate.text-style",
        defaultValue: "Text Style",
        comment: "Section title for annotate text styling controls"
      )
    }
    static var textFont: String {
      string(
        "annotate.text-font",
        defaultValue: "Font",
        comment: "Title of the annotate text font picker"
      )
    }
    static var textFontMore: String {
      string(
        "annotate.text-font-more",
        defaultValue: "More Fonts",
        comment: "Font picker submenu that lists every font family installed on this Mac"
      )
    }
    static var textFontSystem: String {
      string(
        "annotate.text-font-system",
        defaultValue: "System",
        comment: "Font picker item that uses the macOS system font"
      )
    }
    static var textColor: String {
      string(
        "annotate.text-color",
        defaultValue: "Text Color",
        comment: "Label for annotate text color controls"
      )
    }
    static var annotation: String {
      string(
        "annotate.annotation",
        defaultValue: "Annotation",
        comment: "Section title for annotate item properties"
      )
    }
    static var alignment: String {
      string(
        "annotate.alignment",
        defaultValue: "Alignment",
        comment: "Section title for annotate image alignment controls"
      )
    }
    static var blurType: String {
      string(
        "annotate.blur-type",
        defaultValue: "Blur Type",
        comment: "Section title for annotate blur type controls"
      )
    }
    static var pixelated: String {
      string(
        "annotate.pixelated",
        defaultValue: "Pixelated",
        comment: "Label for pixelated blur style"
      )
    }
    static var gaussian: String {
      string(
        "annotate.gaussian",
        defaultValue: "Gaussian",
        comment: "Label for gaussian blur style"
      )
    }
    static var pixelatedBlurDescription: String {
      string(
        "annotate.pixelated-blur-description",
        defaultValue: "Pixelated blur for redacting sensitive content",
        comment: "Description shown for the pixelated blur style"
      )
    }
    static var gaussianBlurDescription: String {
      string(
        "annotate.gaussian-blur-description",
        defaultValue: "Smooth Gaussian blur similar to CSS filter",
        comment: "Description shown for the gaussian blur style"
      )
    }
    static var hexagonal: String {
      string(
        "annotate.hexagonal",
        defaultValue: "Hexagonal",
        comment: "Label for hexagonal blur style"
      )
    }
    static var crystallized: String {
      string(
        "annotate.crystallized",
        defaultValue: "Starry",
        comment: "Label for starry tape cover style"
      )
    }
    static var pointillism: String {
      string(
        "annotate.pointillism",
        defaultValue: "Grid",
        comment: "Label for grid tape cover style"
      )
    }
    static var halftone: String {
      string(
        "annotate.halftone",
        defaultValue: "Gingham",
        comment: "Label for gingham tape cover style"
      )
    }
    static var tape: String {
      string(
        "annotate.tape",
        defaultValue: "Tape",
        comment: "Label for tape cover style"
      )
    }
    static var washi: String {
      string(
        "annotate.washi",
        defaultValue: "Washi",
        comment: "Label for washi cover style"
      )
    }
    static var hexagonalBlurDescription: String {
      string(
        "annotate.hexagonal-blur-description",
        defaultValue: "Artistic hexagonal pixelation effect",
        comment: "Description shown for the hexagonal blur style"
      )
    }
    static var crystallizedBlurDescription: String {
      string(
        "annotate.crystallized-blur-description",
        defaultValue: "Lavender paper tape with a starry pattern",
        comment: "Description shown for the starry tape style"
      )
    }
    static var pointillismBlurDescription: String {
      string(
        "annotate.pointillism-blur-description",
        defaultValue: "Peach paper tape with a grid line pattern",
        comment: "Description shown for the grid tape style"
      )
    }
    static var halftoneBlurDescription: String {
      string(
        "annotate.halftone-blur-description",
        defaultValue: "Cream paper tape with a gingham check pattern",
        comment: "Description shown for the gingham tape style"
      )
    }
    static var tapeBlurDescription: String {
      string(
        "annotate.tape-blur-description",
        defaultValue: "Off-white paper tape with diagonal patterns",
        comment: "Description shown for the tape cover style"
      )
    }
    static var washiBlurDescription: String {
      string(
        "annotate.washi-blur-description",
        defaultValue: "Pastel teal paper tape with grid dot patterns",
        comment: "Description shown for the washi cover style"
      )
    }
    static var blurredBackground: String {
      string(
        "annotate.blurred-background",
        defaultValue: "Blurred",
        comment: "Section title for annotate blurred background controls"
      )
    }
    static var blurredBackgroundSoft: String {
      string(
        "annotate.blurred-background-soft",
        defaultValue: "Soft",
        comment: "Label for the soft blurred background preset"
      )
    }
    static var blurredBackgroundFrosted: String {
      string(
        "annotate.blurred-background-frosted",
        defaultValue: "Frosted",
        comment: "Label for the frosted blurred background preset"
      )
    }
    static var blurredBackgroundVivid: String {
      string(
        "annotate.blurred-background-vivid",
        defaultValue: "Vivid",
        comment: "Label for the vivid blurred background preset"
      )
    }
    static var blurredBackgroundDim: String {
      string(
        "annotate.blurred-background-dim",
        defaultValue: "Dim",
        comment: "Label for the dim blurred background preset"
      )
    }
    static var watermarkSingle: String {
      string(
        "annotate.watermark-single",
        defaultValue: "Single",
        comment: "Label for a single watermark style"
      )
    }
    static var watermarkDiagonal: String {
      string(
        "annotate.watermark-diagonal",
        defaultValue: "Diagonal",
        comment: "Label for a centered diagonal watermark style"
      )
    }
    static var watermarkTiled: String {
      string(
        "annotate.watermark-tiled",
        defaultValue: "Tiled",
        comment: "Label for a repeated tiled watermark style"
      )
    }
    static var watermarkOpacity: String {
      string(
        "annotate.watermark-opacity",
        defaultValue: "Opacity",
        comment: "Label for watermark opacity controls"
      )
    }
    static var spotlightOpacity: String {
      string(
        "annotate.spotlight-opacity",
        defaultValue: "Darkness",
        comment: "Label for spotlight darkness controls"
      )
    }
    static var straight: String {
      string(
        "annotate.straight",
        defaultValue: "Straight",
        comment: "Label for the straight arrow style"
      )
    }
    static var curvedRight: String {
      string(
        "annotate.curvedRight",
        defaultValue: "Curved Right",
        comment: "Label for the curved right arrow style"
      )
    }
    static var curvedLeft: String {
      string(
        "annotate.curvedLeft",
        defaultValue: "Curved Left",
        comment: "Label for the curved left arrow style"
      )
    }
    static var straightArrowHelp: String {
      string(
        "annotate.straight-arrow-help",
        defaultValue: "Direct line from start to end",
        comment: "Helper text for the straight arrow style"
      )
    }
    static var curvedRightArrowHelp: String {
      string(
        "annotate.curved-right-arrow-help",
        defaultValue: "Arrow curving to the right",
        comment: "Helper text for the curved right arrow style"
      )
    }
    static var curvedLeftArrowHelp: String {
      string(
        "annotate.curved-left-arrow-help",
        defaultValue: "Arrow curving to the left",
        comment: "Helper text for the curved left arrow style"
      )
    }
    static var arrowBend: String {
      string(
        "annotate.arrow-bend",
        defaultValue: "Bend",
        comment: "Label for arrow bend direction controls"
      )
    }
    static var arrowBendNormal: String {
      string(
        "annotate.arrow-bend-normal",
        defaultValue: "Normal",
        comment: "Label for the default arrow bend direction"
      )
    }
    static var arrowBendReversed: String {
      string(
        "annotate.arrow-bend-reversed",
        defaultValue: "Reversed",
        comment: "Label for the reversed arrow bend direction"
      )
    }
    static var flipArrowBend: String {
      string(
        "annotate.flip-arrow-bend",
        defaultValue: "Flip bend",
        comment: "Tooltip and accessibility label for flipping arrow bend direction"
      )
    }
    static var arrowTypeClassic: String {
      string(
        "annotate.arrow-type-classic",
        defaultValue: "Classic",
        comment: "Label for the classic line-based arrow type"
      )
    }
    static var arrowTypeTapered: String {
      string(
        "annotate.arrow-type-tapered",
        defaultValue: "Tapered",
        comment: "Label for the tapered arrow type"
      )
    }
    static var arrowStartHead: String {
      string(
        "annotate.arrow-start-head",
        defaultValue: "Start",
        comment: "Label for the arrow start endpoint style picker"
      )
    }
    static var arrowEndHead: String {
      string(
        "annotate.arrow-end-head",
        defaultValue: "End",
        comment: "Label for the arrow end endpoint style picker"
      )
    }
    static var arrowPath: String {
      string(
        "annotate.arrow-path",
        defaultValue: "Path",
        comment: "Inspector group label for arrow path shape (straight, curved left, curved right)"
      )
    }
    static var arrowEndpoints: String {
      string(
        "annotate.arrow-endpoints",
        defaultValue: "Ends",
        comment: "Inspector group label for arrow start and end point decorations"
      )
    }
    static var arrowHeadNone: String {
      string(
        "annotate.arrow-head-none",
        defaultValue: "None",
        comment: "Arrow endpoint style with no decoration"
      )
    }
    static var arrowHeadArrow: String {
      string(
        "annotate.arrow-head-arrow",
        defaultValue: "Arrow",
        comment: "Arrow endpoint style drawn as an arrowhead"
      )
    }
    static var arrowHeadCircle: String {
      string(
        "annotate.arrow-head-circle",
        defaultValue: "Circle",
        comment: "Arrow endpoint style drawn as a filled circle"
      )
    }
    static var lineStyle: String {
      string(
        "annotate.line-style",
        defaultValue: "Line Style",
        comment: "Title for the line dash style picker"
      )
    }
    static var lineStyleSolid: String {
      string(
        "annotate.line-style-solid",
        defaultValue: "Solid",
        comment: "Line style drawn as a continuous stroke"
      )
    }
    static var lineStyleDashed: String {
      string(
        "annotate.line-style-dashed",
        defaultValue: "Dashed",
        comment: "Line style drawn as dashes"
      )
    }
    static var lineStyleDotted: String {
      string(
        "annotate.line-style-dotted",
        defaultValue: "Dotted",
        comment: "Line style drawn as dots"
      )
    }
    static var xAxis: String {
      string(
        "annotate.x-axis",
        defaultValue: "X Axis",
        comment: "Label for the X axis rotation slider in mockup controls"
      )
    }
    static var yAxis: String {
      string(
        "annotate.y-axis",
        defaultValue: "Y Axis",
        comment: "Label for the Y axis rotation slider in mockup controls"
      )
    }
    static var zAxis: String {
      string(
        "annotate.z-axis",
        defaultValue: "Z Axis",
        comment: "Label for the Z axis rotation slider in mockup controls"
      )
    }
    static var depth: String {
      string(
        "annotate.depth",
        defaultValue: "Depth",
        comment: "Label for the perspective depth slider in mockup controls"
      )
    }
    static var resetMockup: String {
      string(
        "annotate.reset-mockup",
        defaultValue: "Reset 3D",
        comment: "Button title for resetting mockup controls"
      )
    }
    static var autoBalance: String {
      string(
        "annotate.auto-balance",
        defaultValue: "Auto-balance",
        comment: "Toggle label for automatically balancing canvas effects in annotate"
      )
    }
    static var resetToDefaults: String {
      string(
        "annotate.reset-to-defaults",
        defaultValue: "Reset to Defaults",
        comment: "Tooltip for resetting mockup values to defaults"
      )
    }
  }

  enum AnnotateBackdrop {
    static var outerCorners: String {
      string(
        "annotate.backdrop.outer-corners",
        defaultValue: "Backdrop Corners",
        comment: "Slider in the background panel: corner radius of the whole backdrop frame"
      )
    }
    static var outerCornersAuto: String {
      string(
        "annotate.backdrop.outer-corners-auto",
        defaultValue: "Match screenshot",
        comment: "Checkbox under Backdrop Corners: radius follows the screenshot corners and padding"
      )
    }
    static var outerCornersHelp: String {
      string(
        "annotate.backdrop.outer-corners-help",
        defaultValue: "Keeps the backdrop concentric with the screenshot. JPEG fills the cut corners with white.",
        comment: "Tooltip of the Match screenshot checkbox for backdrop corners"
      )
    }
    static var moreOptions: String {
      string(
        "annotate.backdrop.more-options",
        defaultValue: "More options",
        comment: "Disclosure in the background panel that reveals inset, frame, alignment and ratio"
      )
    }
    static var sourceGradient: String {
      string(
        "annotate.backdrop.source-gradient",
        defaultValue: "Gradient",
        comment: "Background source segment: generated gradients"
      )
    }
    static var sourceWallpaper: String {
      string(
        "annotate.backdrop.source-wallpaper",
        defaultValue: "Wallpaper",
        comment: "Background source segment: wallpaper images"
      )
    }
    static var sourceSolid: String {
      string(
        "annotate.backdrop.source-solid",
        defaultValue: "Solid",
        comment: "Background source segment: a single solid color"
      )
    }
    static var auto: String {
      string(
        "annotate.backdrop.auto",
        defaultValue: "Auto",
        comment: "Backdrop preset that derives colors from the screenshot"
      )
    }
    static var aurora: String {
      string(
        "annotate.backdrop.aurora",
        defaultValue: "Aurora",
        comment: "Backdrop preset name"
      )
    }
    static var nebula: String {
      string(
        "annotate.backdrop.nebula",
        defaultValue: "Nebula",
        comment: "Backdrop preset name"
      )
    }
    static var dusk: String {
      string(
        "annotate.backdrop.dusk",
        defaultValue: "Dusk",
        comment: "Backdrop preset name"
      )
    }
    static var ember: String {
      string(
        "annotate.backdrop.ember",
        defaultValue: "Ember",
        comment: "Backdrop preset name"
      )
    }
    static var ocean: String {
      string(
        "annotate.backdrop.ocean",
        defaultValue: "Ocean",
        comment: "Backdrop preset name"
      )
    }
    static var lagoon: String {
      string(
        "annotate.backdrop.lagoon",
        defaultValue: "Lagoon",
        comment: "Backdrop preset name"
      )
    }
    static var bloom: String {
      string(
        "annotate.backdrop.bloom",
        defaultValue: "Bloom",
        comment: "Backdrop preset name"
      )
    }
    static var glacier: String {
      string(
        "annotate.backdrop.glacier",
        defaultValue: "Glacier",
        comment: "Backdrop preset name"
      )
    }
    static var citrus: String {
      string(
        "annotate.backdrop.citrus",
        defaultValue: "Citrus",
        comment: "Backdrop preset name"
      )
    }
    static var meadow: String {
      string(
        "annotate.backdrop.meadow",
        defaultValue: "Meadow",
        comment: "Backdrop preset name"
      )
    }
    static var rosewater: String {
      string(
        "annotate.backdrop.rosewater",
        defaultValue: "Rosewater",
        comment: "Backdrop preset name"
      )
    }
    static var pinkOrange: String {
      string(
        "annotate.backdrop.pink-orange",
        defaultValue: "Coral",
        comment: "Backdrop preset name"
      )
    }
    static var bluePurple: String {
      string(
        "annotate.backdrop.blue-purple",
        defaultValue: "Indigo",
        comment: "Backdrop preset name"
      )
    }
    static var greenBlue: String {
      string(
        "annotate.backdrop.green-blue",
        defaultValue: "Seafoam",
        comment: "Backdrop preset name"
      )
    }
    static var orangeRed: String {
      string(
        "annotate.backdrop.orange-red",
        defaultValue: "Flame",
        comment: "Backdrop preset name"
      )
    }
    static var purplePink: String {
      string(
        "annotate.backdrop.purple-pink",
        defaultValue: "Orchid",
        comment: "Backdrop preset name"
      )
    }
    static var blueGreen: String {
      string(
        "annotate.backdrop.blue-green",
        defaultValue: "Tide",
        comment: "Backdrop preset name"
      )
    }
    static var yellowOrange: String {
      string(
        "annotate.backdrop.yellow-orange",
        defaultValue: "Sunrise",
        comment: "Backdrop preset name"
      )
    }
    static var cyanBlue: String {
      string(
        "annotate.backdrop.cyan-blue",
        defaultValue: "Sky",
        comment: "Backdrop preset name"
      )
    }
    static var graphite: String {
      string(
        "annotate.backdrop.graphite",
        defaultValue: "Graphite",
        comment: "Backdrop preset name"
      )
    }
    static var midnight: String {
      string(
        "annotate.backdrop.midnight",
        defaultValue: "Midnight",
        comment: "Backdrop preset name"
      )
    }
    static var paper: String {
      string(
        "annotate.backdrop.paper",
        defaultValue: "Paper",
        comment: "Backdrop preset name"
      )
    }
    static var mist: String {
      string(
        "annotate.backdrop.mist",
        defaultValue: "Mist",
        comment: "Backdrop preset name"
      )
    }
    static var sand: String {
      string(
        "annotate.backdrop.sand",
        defaultValue: "Sand",
        comment: "Backdrop preset name"
      )
    }
    static var frameHairline: String {
      string(
        "annotate.backdrop.frame-hairline",
        defaultValue: "Hairline",
        comment: "Frame style: thin dark outline around the screenshot"
      )
    }
    static var frameGlass: String {
      string(
        "annotate.backdrop.frame-glass",
        defaultValue: "Glass",
        comment: "Frame style: translucent light rim around the screenshot"
      )
    }
    static var sourcePattern: String {
      string("annotate.backdrop.source-pattern", defaultValue: "Pattern", comment: "Background source segment: procedural patterns")
    }
    static var customizeGradient: String {
      string("annotate.backdrop.customize-gradient", defaultValue: "Custom…", comment: "Button opening custom gradient studio popover")
    }
    static var randomizeBackdrop: String {
      string("annotate.backdrop.randomize-backdrop", defaultValue: "Shuffle", comment: "Tooltip for randomizing custom silk gradient")
    }
    static var gradientStyleSilk: String {
      string("annotate.backdrop.gradient-style-silk", defaultValue: "Silk", comment: "Custom gradient style: silk flow field")
    }
    static var gradientStyleLinear: String {
      string("annotate.backdrop.gradient-style-linear", defaultValue: "Linear", comment: "Custom gradient style: linear")
    }
    static var gradientStyleRadial: String {
      string("annotate.backdrop.gradient-style-radial", defaultValue: "Radial", comment: "Custom gradient style: radial")
    }
    static var gradientStyleConic: String {
      string("annotate.backdrop.gradient-style-conic", defaultValue: "Conic", comment: "Custom gradient style: conic")
    }
    static var gradientAngle: String {
      string("annotate.backdrop.gradient-angle", defaultValue: "Angle", comment: "Slider for custom gradient angle")
    }
    static var gradientGrain: String {
      string("annotate.backdrop.gradient-grain", defaultValue: "Grain", comment: "Slider for backdrop film grain")
    }
    static var gradientColors: String {
      string("annotate.backdrop.gradient-colors", defaultValue: "Colors", comment: "Label for custom gradient color stops")
    }
    static var patternDots: String {
      string("annotate.backdrop.pattern-dots", defaultValue: "Dots", comment: "Pattern preset: dot grid")
    }
    static var patternGrid: String {
      string("annotate.backdrop.pattern-grid", defaultValue: "Grid", comment: "Pattern preset: engineering grid")
    }
    static var patternDiagonal: String {
      string("annotate.backdrop.pattern-diagonal", defaultValue: "Diagonal", comment: "Pattern preset: diagonal lines")
    }
    static var patternCrosshatch: String {
      string("annotate.backdrop.pattern-crosshatch", defaultValue: "Crosshatch", comment: "Pattern preset: crosshatch")
    }
    static var patternRipples: String {
      string("annotate.backdrop.pattern-ripples", defaultValue: "Ripples", comment: "Pattern preset: concentric ripples")
    }
    static var patternTopo: String {
      string("annotate.backdrop.pattern-topo", defaultValue: "Topo", comment: "Pattern preset: topographic contours")
    }
    static var patternPaper: String {
      string("annotate.backdrop.pattern-paper", defaultValue: "Paper", comment: "Pattern preset: editorial paper")
    }
    static var patternFluted: String {
      string("annotate.backdrop.pattern-fluted", defaultValue: "Fluted", comment: "Pattern preset: fluted glass")
    }
    static var patternInvertTone: String {
      string("annotate.backdrop.pattern-invert-tone", defaultValue: "Light / Dark", comment: "Toggle pattern between light and dark tone")
    }
    static var patternTune: String {
      string("annotate.backdrop.pattern-tune", defaultValue: "Tune…", comment: "Open pattern customization popover")
    }
    static var patternDensity: String {
      string("annotate.backdrop.pattern-density", defaultValue: "Scale", comment: "Pattern scale slider")
    }
    static var patternStrength: String {
      string("annotate.backdrop.pattern-strength", defaultValue: "Strength", comment: "Pattern opacity slider")
    }
    static var wallpaperCurrentDesktop: String {
      string("annotate.backdrop.wallpaper-current-desktop", defaultValue: "Current Desktop", comment: "Current macOS desktop wallpaper tile")
    }
    static var wallpaperPasteClipboard: String {
      string("annotate.backdrop.wallpaper-paste", defaultValue: "Paste Image", comment: "Import clipboard image as custom wallpaper")
    }
    static var wallpaperDropHint: String {
      string("annotate.backdrop.wallpaper-drop-hint", defaultValue: "Drop image to use as background", comment: "Hint when dragging image onto wallpaper grid")
    }
    static var wallpaperFineTune: String {
      string("annotate.backdrop.wallpaper-fine-tune", defaultValue: "Adjust…", comment: "Popover for wallpaper blur, dim, and fit")
    }
    static var wallpaperCustomBlur: String {
      string("annotate.backdrop.wallpaper-custom-blur", defaultValue: "Blur", comment: "Wallpaper continuous blur slider")
    }
    static var wallpaperDim: String {
      string("annotate.backdrop.wallpaper-dim", defaultValue: "Dim", comment: "Wallpaper dim overlay slider")
    }
    static var wallpaperFill: String {
      string("annotate.backdrop.wallpaper-fill", defaultValue: "Fill", comment: "Wallpaper content mode: fill")
    }
    static var wallpaperFit: String {
      string("annotate.backdrop.wallpaper-fit", defaultValue: "Fit", comment: "Wallpaper content mode: fit")
    }
    static var wallpaperTile: String {
      string("annotate.backdrop.wallpaper-tile", defaultValue: "Tile", comment: "Wallpaper content mode: tile")
    }
    static var lightingSection: String {
      string("annotate.backdrop.lighting-section", defaultValue: "Lighting", comment: "Natural lighting overlay section header")
    }
    static var lightingWindow: String {
      string("annotate.backdrop.lighting-window", defaultValue: "Window", comment: "Lighting overlay: sunlit window frame")
    }
    static var lightingFoliage: String {
      string("annotate.backdrop.lighting-foliage", defaultValue: "Foliage", comment: "Lighting overlay: dappled foliage")
    }
    static var lightingBlinds: String {
      string("annotate.backdrop.lighting-blinds", defaultValue: "Blinds", comment: "Lighting overlay: venetian blinds")
    }
    static var lightingBeam: String {
      string("annotate.backdrop.lighting-beam", defaultValue: "Beam", comment: "Lighting overlay: studio light beam")
    }
    static var lightingPrism: String {
      string("annotate.backdrop.lighting-prism", defaultValue: "Prism", comment: "Lighting overlay: soft prism light")
    }
    static var lightingIntensity: String {
      string("annotate.backdrop.lighting-intensity", defaultValue: "Intensity", comment: "Lighting overlay intensity slider")
    }
    static var ambientShadow: String {
      string("annotate.backdrop.ambient-shadow", defaultValue: "Tinted shadow", comment: "Checkbox: tint screenshot drop shadow from backdrop color")
    }
    static var insetColorAuto: String {
      string("annotate.backdrop.inset-color-auto", defaultValue: "Auto", comment: "Reset inset fill color to automatic edge sampling")
    }
    static var insetColorHelp: String {
      string("annotate.backdrop.inset-color-help", defaultValue: "Inset fill color", comment: "Tooltip for inset color dot")
    }
    static var frameTitlePlaceholder: String {
      string("annotate.backdrop.frame-title-placeholder", defaultValue: "Window title or URL (optional)", comment: "Placeholder for editable window chrome title")
    }
    static var canvasWatermarkPlaceholder: String {
      string("annotate.backdrop.watermark-placeholder", defaultValue: "Footer signature (optional)", comment: "Placeholder for bottom backdrop watermark text")
    }
    static var canvasWatermarkLabel: String {
      string("annotate.backdrop.watermark-label", defaultValue: "Signature", comment: "Label for bottom backdrop watermark input")
    }
    static var frame: String {
      string(
        "annotate.backdrop.frame",
        defaultValue: "Frame",
        comment: "Sidebar label for the screenshot frame picker"
      )
    }
    static var showMore: String {
      string(
        "annotate.backdrop.show-more",
        defaultValue: "Show more",
        comment: "Button that expands the backdrop grid"
      )
    }
    static var showLess: String {
      string(
        "annotate.backdrop.show-less",
        defaultValue: "Show less",
        comment: "Button that collapses the backdrop grid"
      )
    }
    static var autoHelp: String {
      string(
        "annotate.backdrop.auto-help",
        defaultValue: "Colors picked from your screenshot",
        comment: "Tooltip for the Auto backdrop"
      )
    }
    static var autoBalanceHelp: String {
      string(
        "annotate.backdrop.auto-balance-help",
        defaultValue: "Evens out the margins around the content and extends the screenshot’s own edge color",
        comment: "Tooltip for the Auto-balance toggle"
      )
    }
    static var backgroundTool: String {
      string(
        "annotate.backdrop.background-tool",
        defaultValue: "Beautify: Background, Frame & Shadow",
        comment: "Toolbar tooltip for the beautify panel: backdrop, frame, padding, shadow and corners"
      )
    }
    static var backgrounds: String {
      string(
        "annotate.backdrop.backgrounds",
        defaultValue: "Backgrounds",
        comment: "Sidebar header for the backdrop grid"
      )
    }
  }

  enum VideoEditor {
    static var uploadToCloudMessage: String {
      string(
        "video-editor.upload-to-cloud-message",
        defaultValue: "Would you like to upload the exported video to cloud?",
        comment: "Informative message in alert asking whether to upload exported video to cloud"
      )
    }
    static var invalidFileTitle: String {
      string(
        "video-editor.invalid-file-title",
        defaultValue: "Invalid File",
        comment: "Alert title shown when an invalid file is dropped or selected in the video editor"
      )
    }
    static var dropVideoHereToEdit: String {
      string(
        "video-editor.drop-video-here-to-edit",
        defaultValue: "Drop a video here to edit",
        comment: "Empty state title for the video editor"
      )
    }
    static var supportsVideoFormats: String {
      string(
        "video-editor.supports-video-formats",
        defaultValue: "Supports MOV, MP4, GIF, and other video formats",
        comment: "Empty state subtitle for the video editor"
      )
    }
    static var browseFiles: String {
      string(
        "video-editor.browse-files",
        defaultValue: "Browse Files...",
        comment: "Button title for browsing for a video file"
      )
    }
    static var unsupportedFileType: String {
      string(
        "video-editor.unsupported-file-type",
        defaultValue: "Unsupported file type",
        comment: "Error shown when the dropped file type is not supported by the video editor"
      )
    }
    static func failedToLoadFile(_ message: String) -> String {
      format(
        "video-editor.failed-to-load-file",
        defaultValue: "Failed to load file: %@",
        comment: "Error shown when the video editor cannot load a selected file. %@ is the lower-level error message.",
        message
      )
    }

    static var couldNotReadFile: String {
      string(
        "video-editor.could-not-read-file",
        defaultValue: "Could not read file",
        comment: "Error shown when the video editor cannot read a dropped file"
      )
    }
    static func failedToPrepareFile(_ message: String) -> String {
      format(
        "video-editor.failed-to-prepare-file",
        defaultValue: "Failed to prepare file: %@",
        comment: "Error shown when the video editor cannot prepare a dropped file for editing. %@ is the lower-level error message.",
        message
      )
    }

    static var fileNotFound: String {
      string(
        "video-editor.file-not-found",
        defaultValue: "File not found",
        comment: "Error shown when the selected video file no longer exists"
      )
    }
    static var selectValidVideoOrGIFFile: String {
      string(
        "video-editor.select-valid-video-or-gif-file",
        defaultValue: "Please select a valid video or GIF file",
        comment: "Error shown when the selected file is not a supported video or GIF"
      )
    }
    static var exportingVideo: String {
      string(
        "video-editor.exporting-video",
        defaultValue: "Exporting Video",
        comment: "Title shown in the video editor export progress overlay"
      )
    }
    static var savingVideo: String {
      string(
        "video-editor.saving-video",
        defaultValue: "Saving Video",
        comment: "Title shown while the Video Editor replaces the current video with saved edits"
      )
    }
    static var cursorSection: String {
      string(
        "video-editor.cursor-section",
        defaultValue: "Cursor",
        comment: "Video editor cursor panel title"
      )
    }
    static var cursorBakedNotice: String {
      string(
        "video-editor.cursor-baked-notice",
        defaultValue: "The cursor is part of this video's pixels. Turn on Studio Recording before you record to edit the cursor here.",
        comment: "Video editor cursor panel notice for recordings without editable cursor"
      )
    }
    static var cursorShow: String {
      string(
        "video-editor.cursor-show",
        defaultValue: "Show Cursor",
        comment: "Video editor cursor panel toggle"
      )
    }
    static var cursorSize: String {
      string(
        "video-editor.cursor-size",
        defaultValue: "Size",
        comment: "Video editor cursor panel size slider"
      )
    }
    static var cursorSmoothing: String {
      string(
        "video-editor.cursor-smoothing",
        defaultValue: "Smoothing",
        comment: "Video editor cursor panel smoothing slider"
      )
    }
    static var cursorHideWhenIdle: String {
      string(
        "video-editor.cursor-hide-when-idle",
        defaultValue: "Hide When Idle",
        comment: "Video editor cursor panel toggle"
      )
    }
    static var cursorIdleDelay: String {
      string(
        "video-editor.cursor-idle-delay",
        defaultValue: "Hide After",
        comment: "Video editor cursor panel idle delay slider"
      )
    }
    static var cursorAlwaysArrow: String {
      string(
        "video-editor.cursor-always-arrow",
        defaultValue: "Always Use Arrow",
        comment: "Video editor cursor panel toggle"
      )
    }
    static var cursorClickEffect: String {
      string(
        "video-editor.cursor-click-effect",
        defaultValue: "Click Effect",
        comment: "Video editor cursor panel click effect picker"
      )
    }
    static var cursorClickRipple: String {
      string(
        "video-editor.cursor-click-ripple",
        defaultValue: "Ripple",
        comment: "Video editor click effect option"
      )
    }
    static var cursorClickRing: String {
      string(
        "video-editor.cursor-click-ring",
        defaultValue: "Ring",
        comment: "Video editor click effect option"
      )
    }
    static var cursorClickColor: String {
      string(
        "video-editor.cursor-click-color",
        defaultValue: "Effect Color",
        comment: "Video editor click effect color picker"
      )
    }
    static var cursorClickSound: String {
      string(
        "video-editor.cursor-click-sound",
        defaultValue: "Click Sound",
        comment: "Video editor cursor panel click sound toggle"
      )
    }
    static var cursorClickSoundVolume: String {
      string(
        "video-editor.cursor-click-sound-volume",
        defaultValue: "Click Volume",
        comment: "Video editor cursor panel click sound volume slider"
      )
    }
    static var cameraSection: String {
      string(
        "video-editor.camera-section",
        defaultValue: "Camera",
        comment: "Video editor camera panel title"
      )
    }
    static var cameraUnavailableNotice: String {
      string(
        "video-editor.camera-unavailable-notice",
        defaultValue: "This video has no separate camera track. Record with the camera and Studio Recording on to edit the camera here.",
        comment: "Video editor camera panel notice for recordings without a camera sidecar"
      )
    }
    static var cameraShow: String {
      string(
        "video-editor.camera-show",
        defaultValue: "Show Camera",
        comment: "Video editor camera panel toggle"
      )
    }
    static var cameraPosition: String {
      string(
        "video-editor.camera-position",
        defaultValue: "Position",
        comment: "Video editor camera panel position grid"
      )
    }
    static var cameraMirror: String {
      string(
        "video-editor.camera-mirror",
        defaultValue: "Mirror",
        comment: "Video editor camera panel mirror toggle"
      )
    }
    static var cameraResetToRecorded: String {
      string(
        "video-editor.camera-reset-to-recorded",
        defaultValue: "Reset to Recording Layout",
        comment: "Video editor camera panel reset button"
      )
    }
    static var cameraHidden: String {
      string(
        "video-editor.camera-hidden",
        defaultValue: "Hidden",
        comment: "Video editor camera track block for a stretch where the camera is hidden"
      )
    }
    static var cameraShowHere: String {
      string(
        "video-editor.camera-show-here",
        defaultValue: "Show Camera Here",
        comment: "Video editor camera track context menu item removing a hidden stretch"
      )
    }
    static var cameraHideAtPlayhead: String {
      string(
        "video-editor.camera-hide-at-playhead",
        defaultValue: "Hide Camera at Playhead",
        comment: "Video editor camera panel button hiding the camera for two seconds from the playhead"
      )
    }
    static var cameraTrackHint: String {
      string(
        "video-editor.camera-track-hint",
        defaultValue: "Double-click the Camera track to hide the camera there; drag a block to change when. Drag the camera in the preview to move it.",
        comment: "Video editor hint for the camera timeline track"
      )
    }
    static var captionsSection: String {
      string(
        "video-editor.captions-section",
        defaultValue: "Captions",
        comment: "Video editor captions panel and timeline track title"
      )
    }
    static var captionsHint: String {
      string(
        "video-editor.captions-hint",
        defaultValue: "Create captions from the speech in this video. Speech is recognized on this Mac.",
        comment: "Video editor captions panel explanation before captions exist"
      )
    }
    static var captionsUnavailableNotice: String {
      string(
        "video-editor.captions-unavailable-notice",
        defaultValue: "Captions need a video with sound.",
        comment: "Video editor captions panel notice when the video has no audio or is a GIF"
      )
    }
    static var captionsGenerate: String {
      string(
        "video-editor.captions-generate",
        defaultValue: "Generate Captions",
        comment: "Video editor button that creates captions from speech"
      )
    }
    static var captionsRegenerate: String {
      string(
        "video-editor.captions-regenerate",
        defaultValue: "Regenerate",
        comment: "Video editor button that replaces captions with newly generated ones"
      )
    }
    static var captionsLanguage: String {
      string(
        "video-editor.captions-language",
        defaultValue: "Language",
        comment: "Video editor captions speech language picker label"
      )
    }
    static func captionsLanguageAutomatic(_ name: String) -> String {
      format(
        "video-editor.captions-language-automatic",
        defaultValue: "Automatic (%@)",
        comment: "Video editor captions language option that follows the app language. %@ is the resolved language name.",
        name
      )
    }
    static var captionsShow: String {
      string(
        "video-editor.captions-show",
        defaultValue: "Show on Video",
        comment: "Video editor toggle that shows captions on the video and burns them into the export"
      )
    }
    static var captionsPosition: String {
      string(
        "video-editor.captions-position",
        defaultValue: "Position",
        comment: "Video editor captions position picker label"
      )
    }
    static var captionsPositionBottom: String {
      string(
        "video-editor.captions-position-bottom",
        defaultValue: "Bottom",
        comment: "Video editor captions position option"
      )
    }
    static var captionsPositionTop: String {
      string(
        "video-editor.captions-position-top",
        defaultValue: "Top",
        comment: "Video editor captions position option"
      )
    }
    static var captionsTextSize: String {
      string(
        "video-editor.captions-text-size",
        defaultValue: "Text Size",
        comment: "Video editor captions text size slider"
      )
    }
    static var captionsBackground: String {
      string(
        "video-editor.captions-background",
        defaultValue: "Background",
        comment: "Video editor captions background opacity slider"
      )
    }
    static var captionsBold: String {
      string(
        "video-editor.captions-bold",
        defaultValue: "Bold Text",
        comment: "Video editor captions bold text toggle"
      )
    }
    static var captionsTextColor: String {
      string(
        "video-editor.captions-text-color",
        defaultValue: "Text Color",
        comment: "Video editor captions text color picker"
      )
    }
    static var captionsHideFastSpeed: String {
      string(
        "video-editor.captions-hide-fast-speed",
        defaultValue: "Hide When Faster Than 2×",
        comment: "Video editor toggle hiding captions where the video plays faster than 2x"
      )
    }
    static var captionsExportSRT: String {
      string(
        "video-editor.captions-export-srt",
        defaultValue: "Export SRT…",
        comment: "Video editor button that saves captions as an SRT file"
      )
    }
    static var captionsExportVTT: String {
      string(
        "video-editor.captions-export-vtt",
        defaultValue: "Export WebVTT…",
        comment: "Video editor button that saves captions as a WebVTT file"
      )
    }
    static var captionsExportFailed: String {
      string(
        "video-editor.captions-export-failed",
        defaultValue: "The caption file could not be saved.",
        comment: "Video editor captions panel message when a subtitle file cannot be written"
      )
    }
    static var captionsClear: String {
      string(
        "video-editor.captions-clear",
        defaultValue: "Remove All Captions",
        comment: "Video editor button removing all captions"
      )
    }
    static var captionsDelete: String {
      string(
        "video-editor.captions-delete",
        defaultValue: "Delete Caption",
        comment: "Video editor help text for the button deleting one caption"
      )
    }
    static var captionsNoSpeech: String {
      string(
        "video-editor.captions-no-speech",
        defaultValue: "No speech was found in this video.",
        comment: "Video editor captions message when transcription found no words"
      )
    }
    static func captionsPartial(_ count: Int) -> String {
      format(
        "video-editor.captions-partial",
        defaultValue: "%d part(s) of the audio could not be recognized and have no captions.",
        comment: "Video editor captions message when some audio chunks failed. %d is the number of failed parts.",
        count
      )
    }
    static var captionsErrorNoAudio: String {
      string(
        "video-editor.captions-error-no-audio",
        defaultValue: "This video has no audio to transcribe.",
        comment: "Video editor captions error when the video has no audio track"
      )
    }
    static var captionsErrorDenied: String {
      string(
        "video-editor.captions-error-denied",
        defaultValue: "Speech Recognition is off for Rockshot. Allow it in System Settings › Privacy & Security › Speech Recognition, then try again.",
        comment: "Video editor captions error when Speech Recognition permission is off"
      )
    }
    static func captionsErrorUnsupported(_ name: String) -> String {
      format(
        "video-editor.captions-error-unsupported",
        defaultValue: "On-device speech recognition isn’t available for %@ on this Mac. Choose another language.",
        comment: "Video editor captions error when the language has no on-device recognizer. %@ is the language name.",
        name
      )
    }
    static var captionsErrorFailed: String {
      string(
        "video-editor.captions-error-failed",
        defaultValue: "Captions could not be generated. Try again.",
        comment: "Video editor captions error for an unexpected transcription failure"
      )
    }
    static var generatingCaptions: String {
      string(
        "video-editor.generating-captions",
        defaultValue: "Generating Captions",
        comment: "Video editor progress overlay title while captions are generated"
      )
    }
    static var transcribingSpeech: String {
      string(
        "video-editor.transcribing-speech",
        defaultValue: "Recognizing speech…",
        comment: "Video editor progress overlay status while speech is transcribed"
      )
    }
    static var downloadingSpeechModel: String {
      string(
        "video-editor.downloading-speech-model",
        defaultValue: "Downloading Speech Model",
        comment: "Video editor progress overlay title while the speech model downloads"
      )
    }
    static var downloadingSpeechModelDetail: String {
      string(
        "video-editor.downloading-speech-model-detail",
        defaultValue: "Needed once per language.",
        comment: "Video editor progress overlay status while the on-device speech model downloads"
      )
    }
    static var zoomSettings: String {
      string(
        "video-editor.zoom-settings",
        defaultValue: "Zoom Settings",
        comment: "Title shown in the zoom settings popover"
      )
    }
    static var zoomLevel: String {
      string(
        "video-editor.zoom-level",
        defaultValue: "Zoom Level",
        comment: "Label for zoom level controls in the video editor"
      )
    }
    static var zoomCenter: String {
      string(
        "video-editor.zoom-center",
        defaultValue: "Zoom Center",
        comment: "Label for zoom center controls in the video editor"
      )
    }
    static var topLeft: String {
      string(
        "video-editor.top-left",
        defaultValue: "Top Left",
        comment: "Label for the top-left zoom center preset"
      )
    }
    static var topRight: String {
      string(
        "video-editor.top-right",
        defaultValue: "Top Right",
        comment: "Label for the top-right zoom center preset"
      )
    }
    static var center: String {
      string(
        "video-editor.center",
        defaultValue: "Center",
        comment: "Label for the center zoom preset"
      )
    }
    static var bottomLeft: String {
      string(
        "video-editor.bottom-left",
        defaultValue: "Bottom Left",
        comment: "Label for the bottom-left zoom center preset"
      )
    }
    static var bottomRight: String {
      string(
        "video-editor.bottom-right",
        defaultValue: "Bottom Right",
        comment: "Label for the bottom-right zoom center preset"
      )
    }
    static var zooms: String {
      string(
        "video-editor.zooms",
        defaultValue: "Zooms",
        comment: "Label for the zoom track in the video editor timeline"
      )
    }
    static var addZoomHere: String {
      string(
        "video-editor.add-zoom-here",
        defaultValue: "Add Zoom Here",
        comment: "Context menu label for adding a zoom segment at the hovered location"
      )
    }
    static var addZoomAtPlayhead: String {
      string(
        "video-editor.add-zoom-at-playhead",
        defaultValue: "Add Zoom at Playhead",
        comment: "Context menu label for adding a zoom segment at the playhead"
      )
    }
    static var disableZoom: String {
      string(
        "video-editor.disable-zoom",
        defaultValue: "Disable Zoom",
        comment: "Context menu label for disabling a zoom segment"
      )
    }
    static var enableZoom: String {
      string(
        "video-editor.enable-zoom",
        defaultValue: "Enable Zoom",
        comment: "Context menu label for enabling a zoom segment"
      )
    }
    static var deleteZoom: String {
      string(
        "video-editor.delete-zoom",
        defaultValue: "Delete Zoom",
        comment: "Context menu label for deleting a zoom segment"
      )
    }
    static var removeAllZooms: String {
      string(
        "video-editor.remove-all-zooms",
        defaultValue: "Remove All Zooms",
        comment: "Context menu label for removing every zoom segment"
      )
    }
    static var clickToAdd: String {
      string(
        "video-editor.click-to-add",
        defaultValue: "Click to add",
        comment: "Placeholder label shown on the zoom track"
      )
    }
    static var speeds: String {
      string(
        "video-editor.speeds",
        defaultValue: "Speed",
        comment: "Label for the speed (timelapse) track in the video editor timeline"
      )
    }
    static var addSpeedHere: String {
      string(
        "video-editor.add-speed-here",
        defaultValue: "Add Speed Here",
        comment: "Context menu label for adding a speed segment at the hovered location"
      )
    }
    static var addSpeedAtPlayhead: String {
      string(
        "video-editor.add-speed-at-playhead",
        defaultValue: "Add Speed at Playhead",
        comment: "Context menu label for adding a speed segment at the playhead"
      )
    }
    static var disableSpeed: String {
      string(
        "video-editor.disable-speed",
        defaultValue: "Disable Speed",
        comment: "Context menu label for disabling a speed segment"
      )
    }
    static var enableSpeed: String {
      string(
        "video-editor.enable-speed",
        defaultValue: "Enable Speed",
        comment: "Context menu label for enabling a speed segment"
      )
    }
    static var deleteSpeed: String {
      string(
        "video-editor.delete-speed",
        defaultValue: "Delete Speed",
        comment: "Context menu label for deleting a speed segment"
      )
    }
    static var removeAllSpeeds: String {
      string(
        "video-editor.remove-all-speeds",
        defaultValue: "Remove All Speeds",
        comment: "Context menu label for removing every speed segment"
      )
    }
    static var speedClickToAdd: String {
      string(
        "video-editor.speed-click-to-add",
        defaultValue: "Drag to set speed",
        comment: "Placeholder label shown on the speed track"
      )
    }
    static var speedTrackTooltip: String {
      string(
        "video-editor.speed-track-tooltip",
        defaultValue: "Speed up or slow down a region (timelapse)",
        comment: "Tooltip describing the speed track"
      )
    }
    static var speedZoomOverlapHint: String {
      string(
        "video-editor.speed-zoom-overlap-hint",
        defaultValue: "This region overlaps a zoom — the zoom plays at the adjusted speed.",
        comment: "Informational hint when a speed segment overlaps a zoom segment"
      )
    }
    static var zoomItem: String {
      string(
        "video-editor.zoom-item",
        defaultValue: "Zoom Item",
        comment: "Header title for the selected zoom item in the video editor sidebar"
      )
    }
    static var smartAutoZoomTitle: String {
      string(
        "video-editor.smart-auto-zoom-title",
        defaultValue: "Smart Auto-Zoom",
        comment: "Section header for action- and outcome-aware smart auto-zoom in the video editor zoom sidebar"
      )
    }
    static var smartAutoZoomSubtle: String {
      string(
        "video-editor.smart-auto-zoom-subtle",
        defaultValue: "Subtle",
        comment: "Subtle intensity preset for Smart Auto-Zoom"
      )
    }
    static var smartAutoZoomBalanced: String {
      string(
        "video-editor.smart-auto-zoom-balanced",
        defaultValue: "Balanced",
        comment: "Balanced intensity preset for Smart Auto-Zoom"
      )
    }
    static var smartAutoZoomDynamic: String {
      string(
        "video-editor.smart-auto-zoom-dynamic",
        defaultValue: "Dynamic",
        comment: "Dynamic intensity preset for Smart Auto-Zoom"
      )
    }
    static var smartAutoZoomGenerate: String {
      string(
        "video-editor.smart-auto-zoom-generate",
        defaultValue: "Auto-Generate Zooms",
        comment: "Button label to generate Smart Auto-Zoom segments"
      )
    }
    static var smartAutoZoomRegenerate: String {
      string(
        "video-editor.smart-auto-zoom-regenerate",
        defaultValue: "Regenerate Smart Zooms",
        comment: "Button label to regenerate Smart Auto-Zoom segments"
      )
    }
    static var smartAutoZoomAnalyzing: String {
      string(
        "video-editor.smart-auto-zoom-analyzing",
        defaultValue: "Analyzing Actions…",
        comment: "Status label shown while Smart Auto-Zoom analyzes actions and visual outcomes"
      )
    }
    static var smartAutoZoomDescription: String {
      string(
        "video-editor.smart-auto-zoom-description",
        defaultValue: "Zooms into clicks, drags, and typing, reframes for UI results, and zooms out cleanly on transitions.",
        comment: "Description of Smart Auto-Zoom behavior in the video editor sidebar"
      )
    }
    static var smartAutoZoomNoActionsDetected: String {
      string(
        "video-editor.smart-auto-zoom-no-actions",
        defaultValue: "No actions detected. Existing zooms were left unchanged.",
        comment: "Notice shown when Smart Auto-Zoom finds no actions to zoom into"
      )
    }
    static var smartAutoZoomConfirmTitle: String {
      string(
        "video-editor.smart-auto-zoom-confirm-title",
        defaultValue: "Existing Zooms Found",
        comment: "Alert title when Smart Auto-Zoom is triggered on a timeline with user zooms"
      )
    }
    static var smartAutoZoomConfirmMessage: String {
      string(
        "video-editor.smart-auto-zoom-confirm-message",
        defaultValue: "You already have custom zooms on this timeline. Keep them and fill the open gaps, or replace all zooms?",
        comment: "Alert message explaining options when user zooms already exist"
      )
    }
    static var smartAutoZoomKeepAndFillGaps: String {
      string(
        "video-editor.smart-auto-zoom-keep-fill-gaps",
        defaultValue: "Keep My Zooms & Fill Gaps",
        comment: "Default action button that preserves user zooms and adds generated zooms only in non-overlapping gaps"
      )
    }
    static var smartAutoZoomReplaceAll: String {
      string(
        "video-editor.smart-auto-zoom-replace-all",
        defaultValue: "Replace All",
        comment: "Destructive action button that replaces all zooms on the timeline with generated Smart Auto-Zooms"
      )
    }
    static var motionBlurTitle: String {
      string(
        "video-editor.motion-blur-title",
        defaultValue: "Motion Blur",
        comment: "Section header for camera and cursor motion blur in the video editor sidebar"
      )
    }
    static var motionBlurStrength: String {
      string(
        "video-editor.motion-blur-strength",
        defaultValue: "Shutter Strength",
        comment: "Slider label for motion blur shutter strength"
      )
    }
    static var motionBlurCursor: String {
      string(
        "video-editor.motion-blur-cursor",
        defaultValue: "Cursor Motion Blur",
        comment: "Toggle label for directional cursor motion blur"
      )
    }
    static var motionBlurDescription: String {
      string(
        "video-editor.motion-blur-description",
        defaultValue: "Adds GPU shutter-angle blur during fast zoom transitions, pans, and cursor flicks.",
        comment: "Description of motion blur in the video editor sidebar"
      )
    }
    static var followMouse: String {
      string(
        "video-editor.follow-mouse",
        defaultValue: "Follow Mouse",
        comment: "Label for the automatic zoom mode that follows the cursor"
      )
    }
    static var manual: String {
      string(
        "video-editor.manual",
        defaultValue: "Manual",
        comment: "Label for the manual zoom mode"
      )
    }
    static var auto: String {
      string(
        "video-editor.auto",
        defaultValue: "Auto",
        comment: "Label for the automatic zoom mode"
      )
    }
    static var mouseTrackingDataUnavailable: String {
      string(
        "video-editor.mouse-tracking-data-unavailable",
        defaultValue: "Mouse tracking data unavailable",
        comment: "Warning title shown when mouse tracking data is not available for follow-mouse zooms"
      )
    }
    static var followMouseOnlyWorksWithRockshot: String {
      string(
        "video-editor.follow-mouse-only-works-with-rockshot",
        defaultValue: "Follow Mouse only works with videos recorded by Rockshot after mouse tracking was added.",
        comment: "Warning message shown when follow-mouse zoom mode is unavailable"
      )
    }
    static var followMouseActiveDescription: String {
      string(
        "video-editor.follow-mouse-active-description",
        defaultValue: "Camera position follows the recorded mouse path only while this zoom item is active.",
        comment: "Description shown when follow-mouse zoom mode is active"
      )
    }
    static var manualModeDescription: String {
      string(
        "video-editor.manual-mode-description",
        defaultValue: "Manual mode keeps camera framing fixed. Switch to Auto when this zoom item should follow the mouse.",
        comment: "Description shown when manual zoom mode is active and mouse tracking data is available"
      )
    }
    static var noZoomSelected: String {
      string(
        "video-editor.no-zoom-selected",
        defaultValue: "No Zoom Selected",
        comment: "Empty state title shown when no zoom segment is selected"
      )
    }
    static var pressZToAddZoom: String {
      string(
        "video-editor.press-z-to-add-zoom",
        defaultValue: "Press Z to add a zoom at the playhead, or click a zoom item in the timeline.",
        comment: "Empty state description shown when no zoom segment is selected"
      )
    }
    static var followSpeed: String {
      string(
        "video-editor.follow-speed",
        defaultValue: "Follow Speed",
        comment: "Label for the follow speed control"
      )
    }
    static var followSpeedDescription: String {
      string(
        "video-editor.follow-speed-description",
        defaultValue: "Lower values feel calmer. Higher values react faster when the cursor changes direction.",
        comment: "Description shown for the follow speed control"
      )
    }
    static var fast: String {
      string(
        "video-editor.fast",
        defaultValue: "Fast",
        comment: "Preset label for a fast zoom transition"
      )
    }
    static var balanced: String {
      string(
        "video-editor.balanced",
        defaultValue: "Balanced",
        comment: "Preset label for a balanced zoom transition"
      )
    }
    static var smooth: String {
      string(
        "video-editor.smooth",
        defaultValue: "Smooth",
        comment: "Preset label for a smooth zoom transition"
      )
    }
    static var transitionSmoothness: String {
      string(
        "video-editor.transition-smoothness",
        defaultValue: "Transition Smoothness",
        comment: "Label for the zoom transition smoothness control"
      )
    }
    static var transitionAppliesDescription: String {
      string(
        "video-editor.transition-applies-description",
        defaultValue: "Applies to all zoom items in this editor. Higher values feel calmer when entering or leaving zoom.",
        comment: "Description shown for the zoom transition smoothness control"
      )
    }
    static var focusMargin: String {
      string(
        "video-editor.focus-margin",
        defaultValue: "Focus Margin",
        comment: "Label for the focus margin control"
      )
    }
    static var focusMarginDescription: String {
      string(
        "video-editor.focus-margin-description",
        defaultValue: "Adds a stability zone so tiny cursor motion does not keep nudging the camera.",
        comment: "Description shown for the focus margin control"
      )
    }
    static var manualCameraControlOnlyInManualMode: String {
      string(
        "video-editor.manual-camera-control-only-in-manual-mode",
        defaultValue: "Manual camera control is available only in Manual mode.",
        comment: "Description shown below zoom center controls"
      )
    }
    static var save: String {
      string(
        "video-editor.save",
        defaultValue: "Save",
        comment: "Primary action title for saving a temp-capture video editor session"
      )
    }
    static var convert: String {
      string(
        "video-editor.convert",
        defaultValue: "Convert",
        comment: "Primary action title for converting an existing video editor session"
      )
    }
    static var unsavedChangesTitle: String {
      string(
        "video-editor.unsaved-changes-title",
        defaultValue: "Unsaved Changes",
        comment: "Alert title shown when closing the video editor with unsaved changes"
      )
    }
    static var unsavedChangesMessage: String {
      string(
        "video-editor.unsaved-changes-message",
        defaultValue: "You have unsaved video edits. Do you want to save before closing?",
        comment: "Alert message shown when closing the video editor with unsaved changes"
      )
    }
    static var dontSave: String {
      string(
        "video-editor.dont-save",
        defaultValue: "Don't Save",
        comment: "Button title for discarding video editor changes"
      )
    }
    static var saveEditedVideoTitle: String {
      string(
        "video-editor.save-edited-video-title",
        defaultValue: "Save Edited Video",
        comment: "Alert title for choosing how to save an edited video"
      )
    }
    static func saveEditedVideoMessage(_ filename: String) -> String {
      format(
        "video-editor.save-edited-video-message",
        defaultValue: "How would you like to save the edited video \"%@\"?",
        comment: "Alert message for choosing how to save an edited video. %@ is the file name.",
        filename
      )
    }

    static var replaceOriginal: String {
      string(
        "video-editor.replace-original",
        defaultValue: "Replace Original",
        comment: "Button title for replacing the original edited video file"
      )
    }
    static var saveAsCopy: String {
      string(
        "video-editor.save-as-copy",
        defaultValue: "Save as Copy",
        comment: "Button title for saving an edited video as a copy"
      )
    }
    static var saveGIFTitle: String {
      string(
        "video-editor.save-gif-title",
        defaultValue: "Save GIF",
        comment: "Save panel title for GIF export"
      )
    }
    static var chooseWhereToSaveFile: String {
      string(
        "video-editor.choose-where-to-save-file",
        defaultValue: "Choose where to save the file",
        comment: "Save panel message for video editor export"
      )
    }
    static var chooseWhereToSaveEditedVideo: String {
      string(
        "video-editor.choose-where-to-save-edited-video",
        defaultValue: "Choose where to save the edited video",
        comment: "Save panel message for saving an edited video copy"
      )
    }
    static var fileNameLabel: String {
      string(
        "video-editor.file-name-label",
        defaultValue: "File Name:",
        comment: "Save panel name field label for video editor export"
      )
    }
    static var preparingSave: String {
      string(
        "video-editor.preparing-save",
        defaultValue: "Preparing save...",
        comment: "Progress message shown while preparing to save an edited file"
      )
    }
    static var preparingExport: String {
      string(
        "video-editor.preparing-export",
        defaultValue: "Preparing export...",
        comment: "Progress message shown while preparing to export a video"
      )
    }
    static var exporting: String {
      string(
        "video-editor.exporting",
        defaultValue: "Exporting...",
        comment: "Generic progress message shown while exporting a video"
      )
    }
    static var resizingFrames: String {
      string(
        "video-editor.resizing-frames",
        defaultValue: "Resizing frames...",
        comment: "Progress message shown while resizing GIF frames"
      )
    }
    static var finalizing: String {
      string(
        "video-editor.finalizing",
        defaultValue: "Finalizing...",
        comment: "Progress message shown while finalizing an export"
      )
    }
    static var noChangesTitle: String {
      string(
        "video-editor.no-changes-title",
        defaultValue: "No Changes",
        comment: "Alert title shown when no video resize changes were made"
      )
    }
    static var gifDimensionsNotChanged: String {
      string(
        "video-editor.gif-dimensions-not-changed",
        defaultValue: "The GIF dimensions haven't changed. Select a different size preset to resize.",
        comment: "Alert message shown when no GIF resize changes were made"
      )
    }
    static var saveResizedGIFTitle: String {
      string(
        "video-editor.save-resized-gif-title",
        defaultValue: "Save Resized GIF",
        comment: "Alert and save panel title for resized GIF export"
      )
    }
    static func resizeGifMessage(
      _ filename: String,
      _ sourceWidth: Int,
      _ sourceHeight: Int,
      _ targetWidth: Int,
      _ targetHeight: Int
    ) -> String {
      format(
        "video-editor.resize-gif-message",
        defaultValue: "Resize \"%@\" from %d×%d to %d×%d?",
        comment: "Alert message for resizing a GIF. %@ is the file name. The four %d values are source width, source height, target width, and target height.",
        filename,
        sourceWidth,
        sourceHeight,
        targetWidth,
        targetHeight
      )
    }

    static var resizingGIF: String {
      string(
        "video-editor.resizing-gif",
        defaultValue: "Resizing GIF...",
        comment: "Progress message shown while resizing a GIF"
      )
    }
    static var saveVideoCopyTitle: String {
      string(
        "video-editor.save-video-copy-title",
        defaultValue: "Save Video Copy",
        comment: "Save panel title for saving an edited video copy"
      )
    }
    static var processingVideo: String {
      string(
        "video-editor.processing-video",
        defaultValue: "Processing video...",
        comment: "Progress message shown while processing video frames"
      )
    }
    static var applyingEffects: String {
      string(
        "video-editor.applying-effects",
        defaultValue: "Applying effects...",
        comment: "Progress message shown while applying video effects"
      )
    }
    static var encodingFrames: String {
      string(
        "video-editor.encoding-frames",
        defaultValue: "Encoding frames...",
        comment: "Progress message shown while encoding frames"
      )
    }
    static var completing: String {
      string(
        "video-editor.completing",
        defaultValue: "Completing...",
        comment: "Progress message shown at the end of a video export"
      )
    }
    static var exportFailedTitle: String {
      string(
        "video-editor.export-failed-title",
        defaultValue: "Export Failed",
        comment: "Alert title shown when video export fails"
      )
    }
    static var cannotReplaceOriginalTitle: String {
      string(
        "video-editor.cannot-replace-original-title",
        defaultValue: "Cannot Replace Original",
        comment: "Alert title shown when replacing the original video file is not allowed"
      )
    }
    static func cannotReplaceOriginalMessage(_ details: String) -> String {
      format(
        "video-editor.cannot-replace-original-message",
        defaultValue: "Rockshot doesn't have write access to this file location. Save as a copy instead.\n\n%@",
        comment: "Alert message shown when replacing the original video file is not allowed. %@ is the lower-level error message.",
        details
      )
    }

    static var gifInfo: String {
      string(
        "video-editor.gif-info",
        defaultValue: "GIF Info",
        comment: "Section title for GIF metadata in the video editor"
      )
    }
    static func framesCount(_ count: Int) -> String {
      format(
        "video-editor.frames-count",
        defaultValue: "%d frames",
        comment: "Label showing the number of GIF frames. %d is the frame count.",
        count
      )
    }

    static var keepOriginal: String {
      string(
        "video-editor.keep-original",
        defaultValue: "Keep Original",
        comment: "Label for keeping the original audio while exporting video"
      )
    }
    static var mute: String {
      string(
        "video-editor.mute",
        defaultValue: "Mute",
        comment: "Label for muting audio while exporting video"
      )
    }
    static var customVolume: String {
      string(
        "video-editor.custom-volume",
        defaultValue: "Custom Volume",
        comment: "Label for using a custom audio volume while exporting video"
      )
    }
    static var audioVolume: String {
      string(
        "video-editor.audio-volume",
        defaultValue: "Volume",
        comment: "Label for a single mixed audio volume control in the video editor"
      )
    }
    static var systemAudio: String {
      string(
        "video-editor.system-audio",
        defaultValue: "System Audio",
        comment: "Label for the system audio volume control in the video editor"
      )
    }
    static var systemAudioShort: String {
      string(
        "video-editor.system-audio-short",
        defaultValue: "Sys",
        comment: "Short label for system audio in the video editor audio summary"
      )
    }
    static var microphoneAudio: String {
      string(
        "video-editor.microphone-audio",
        defaultValue: "Microphone",
        comment: "Label for the microphone volume control in the video editor"
      )
    }
    static var microphoneAudioShort: String {
      string(
        "video-editor.microphone-audio-short",
        defaultValue: "Mic",
        comment: "Short label for microphone audio in the video editor audio summary"
      )
    }
    static func additionalAudioTrack(_ index: Int) -> String {
      format(
        "video-editor.additional-audio-track",
        defaultValue: "Audio Track %d",
        comment: "Label for an additional audio track in the video editor. %d is the 1-based track index.",
        index
      )
    }

    static func additionalAudioTrackShort(_ index: Int) -> String {
      format(
        "video-editor.additional-audio-track-short",
        defaultValue: "A%d",
        comment: "Short label for an additional audio track in the video editor. %d is the 1-based track index.",
        index
      )
    }

    static var videoDetails: String {
      string(
        "video-editor.video-details",
        defaultValue: "Video Details",
        comment: "Title for the video editor metadata sidebar"
      )
    }
    static var zoomEffects: String {
      string(
        "video-editor.zoom-effects",
        defaultValue: "Zoom Effects",
        comment: "Section title for zoom effect metadata in the video editor"
      )
    }
    static var smartCamera: String {
      string(
        "video-editor.smart-camera",
        defaultValue: "Smart Camera",
        comment: "Section title for smart camera metadata in the video editor"
      )
    }
    static var segments: String {
      string(
        "video-editor.segments",
        defaultValue: "Segments",
        comment: "Label for the number of zoom segments in the video editor"
      )
    }
    static var mouseSamples: String {
      string(
        "video-editor.mouse-samples",
        defaultValue: "Mouse Samples",
        comment: "Label for the number of mouse tracking samples in the video editor"
      )
    }
    static var sampleRate: String {
      string(
        "video-editor.sample-rate",
        defaultValue: "Sample Rate",
        comment: "Label for the mouse sample rate in the video editor"
      )
    }
    static var coordSpace: String {
      string(
        "video-editor.coord-space",
        defaultValue: "Coord Space",
        comment: "Label for the coordinate space in the video editor metadata sidebar"
      )
    }
    static var autoSegments: String {
      string(
        "video-editor.auto-segments",
        defaultValue: "Auto Segments",
        comment: "Label for the number of auto-generated zoom segments in the video editor"
      )
    }
    static func originalDimensionsLabel(_ width: Int, _ height: Int) -> String {
      format(
        "video-editor.original-dimensions-label",
        defaultValue: "Original (%d×%d)",
        comment: "Label for the original export dimension preset. The two %d values are width and height.",
        width,
        height
      )
    }

    static var showVideoInfoHint: String {
      string(
        "video-editor.show-video-info-hint",
        defaultValue: "Show Video Info (I)",
        comment: "Tooltip for showing the video info sidebar in the video editor"
      )
    }
    static var hideVideoInfoHint: String {
      string(
        "video-editor.hide-video-info-hint",
        defaultValue: "Hide Video Info (I)",
        comment: "Tooltip for hiding the video info sidebar in the video editor"
      )
    }
    static var filenamePlaceholder: String {
      string(
        "video-editor.filename-placeholder",
        defaultValue: "Filename",
        comment: "Placeholder for the rename field in the video editor toolbar"
      )
    }
    static var showLeftSidebarHint: String {
      string(
        "video-editor.show-left-sidebar-hint",
        defaultValue: "Show Left Sidebar (⌘B)",
        comment: "Tooltip for showing the left background sidebar in the video editor"
      )
    }
    static var hideLeftSidebarHint: String {
      string(
        "video-editor.hide-left-sidebar-hint",
        defaultValue: "Hide Left Sidebar (⌘B)",
        comment: "Tooltip for hiding the left background sidebar in the video editor"
      )
    }
    static var undoShortcutHint: String {
      string(
        "video-editor.undo-shortcut-hint",
        defaultValue: "Undo (⌘Z)",
        comment: "Tooltip for undo in the video editor toolbar"
      )
    }
    static var redoShortcutHint: String {
      string(
        "video-editor.redo-shortcut-hint",
        defaultValue: "Redo (⌘⇧Z)",
        comment: "Tooltip for redo in the video editor toolbar"
      )
    }
    static var splitAtPlayheadHint: String {
      string(
        "video-editor.split-at-playhead-hint",
        defaultValue: "Split at Playhead (S)",
        comment: "Tooltip for the split button in the video editor toolbar"
      )
    }
    static var deleteClipHint: String {
      string(
        "video-editor.delete-clip-hint",
        defaultValue: "Delete Clip (⌫)",
        comment: "Tooltip for the delete-clip button in the video editor toolbar"
      )
    }
    static var addClipHint: String {
      string(
        "video-editor.add-clip-hint",
        defaultValue: "Insert Video at Playhead",
        comment: "Tooltip for the insert-video button in the video editor toolbar"
      )
    }
    static var addClipPickerMessage: String {
      string(
        "video-editor.add-clip-picker-message",
        defaultValue: "Choose videos to insert into the timeline",
        comment: "Message shown in the open panel when picking videos to insert"
      )
    }
    static var splitAtPlayhead: String {
      string(
        "video-editor.split-at-playhead",
        defaultValue: "Split Here",
        comment: "Context menu label for splitting a clip at the playhead"
      )
    }
    static var clipTrimStartHint: String {
      string(
        "video-editor.clip-trim-start-hint",
        defaultValue: "Drag to change where this clip starts",
        comment: "Tooltip for a clip's leading trim handle on the video editor timeline"
      )
    }
    static var clipTrimEndHint: String {
      string(
        "video-editor.clip-trim-end-hint",
        defaultValue: "Drag to change where this clip ends",
        comment: "Tooltip for a clip's trailing trim handle on the video editor timeline"
      )
    }
    static var clipPrimaryLabel: String {
      string(
        "video-editor.clip-primary-label",
        defaultValue: "Recording",
        comment: "Tooltip label for a clip cut from the original recording"
      )
    }
    static var moveClipLeft: String {
      string(
        "video-editor.move-clip-left",
        defaultValue: "Move Clip Left",
        comment: "Context menu label for reordering a merged clip left"
      )
    }
    static var moveClipRight: String {
      string(
        "video-editor.move-clip-right",
        defaultValue: "Move Clip Right",
        comment: "Context menu label for reordering a merged clip right"
      )
    }
    static var removeClip: String {
      string(
        "video-editor.remove-clip",
        defaultValue: "Remove Clip",
        comment: "Context menu label for removing a merged clip"
      )
    }
    static var aspectRatio: String {
      string(
        "video-editor.aspect-ratio",
        defaultValue: "Aspect Ratio",
        comment: "Field label for aspect ratio in the video editor metadata sidebar"
      )
    }
    static var outputFormat: String {
      string(
        "video-editor.output-format",
        defaultValue: "Format",
        comment: "Label for export output format row in the video editor settings drawer"
      )
    }
    static var formatOriginalVideo: String {
      string(
        "video-editor.format-original-video",
        defaultValue: "Video",
        comment: "Option label for exporting in video format"
      )
    }
    static var formatConvertToGIF: String {
      string(
        "video-editor.format-convert-to-gif",
        defaultValue: "GIF",
        comment: "Option label for converting a video to GIF"
      )
    }
    static var exportAsGIF: String {
      string(
        "video-editor.export-as-gif",
        defaultValue: "Export GIF",
        comment: "Primary button title when converting a video to GIF in the editor"
      )
    }
    static var gifCompression: String {
      string(
        "video-editor.gif-compression",
        defaultValue: "Compress",
        comment: "Tab label for GIF compression presets in the video editor bottom bar"
      )
    }
    static var gifCompressionLossless: String {
      string(
        "video-editor.gif-compression-lossless",
        defaultValue: "Lossless",
        comment: "Option label for keeping original GIF quality with lossless optimization"
      )
    }
    static var gifCompressionLosslessSummary: String {
      string(
        "video-editor.gif-compression-lossless-summary",
        defaultValue: "Keep original frames with lossless -O3 optimization",
        comment: "Description for lossless GIF export option"
      )
    }
    static func fileSizeBadgeTooltip(current: String, estimated: String, hasChanges: Bool) -> String {
      if hasChanges {
        return format(
          "video-editor.file-size-badge-tooltip-changed",
          defaultValue: "Current size: %@ · Estimated output: %@ (click to adjust quality or format)",
          comment: "Tooltip for bottom-bar file size summary badge when changes alter estimated size",
          current,
          estimated
        )
      }
      return format(
        "video-editor.file-size-badge-tooltip",
        defaultValue: "Current size: %@ (click to adjust quality, dimensions, or convert to GIF)",
        comment: "Tooltip for bottom-bar file size summary badge",
        current
      )
    }
    static var saveEditedGIFTitle: String {
      string(
        "video-editor.save-edited-gif-title",
        defaultValue: "Save Edited GIF",
        comment: "Alert title when saving an edited or compressed GIF"
      )
    }
    static func saveEditedGIFMessage(_ filename: String, _ current: String, _ estimated: String) -> String {
      format(
        "video-editor.save-edited-gif-message",
        defaultValue: "Save changes to \"%@\"? (%@ → %@)",
        comment: "Alert message when saving an edited or compressed GIF",
        filename,
        current,
        estimated
      )
    }
    static var noGIFChangesToSave: String {
      string(
        "video-editor.no-gif-changes-to-save",
        defaultValue: "No timeline edits, dimension changes, or compression changes to save.",
        comment: "Alert message shown when saving an unmodified GIF"
      )
    }
  }

  enum ScrollingCapture {
    static var autoScroll: String {
      string(
        "scrolling-capture.auto-scroll",
        defaultValue: "Auto Scroll",
        comment: "Scrolling capture HUD button title for starting automatic scrolling"
      )
    }
    static var runtimeReady: String {
      string(
        "scrolling-capture.runtime-ready",
        defaultValue: "Ready",
        comment: "Runtime state label for scrolling capture before starting"
      )
    }
    static var runtimeCapturing: String {
      string(
        "scrolling-capture.runtime-capturing",
        defaultValue: "Capturing",
        comment: "Runtime state label for active scrolling capture"
      )
    }
    static var runtimeLive: String {
      string(
        "scrolling-capture.runtime-live",
        defaultValue: "Live",
        comment: "Runtime state label for live scrolling capture preview"
      )
    }
    static var runtimeProcessing: String {
      string(
        "scrolling-capture.runtime-processing",
        defaultValue: "Processing",
        comment: "Runtime state label for processing scrolling capture frames"
      )
    }
    static var runtimePaused: String {
      string(
        "scrolling-capture.runtime-paused",
        defaultValue: "Paused",
        comment: "Runtime state label for paused scrolling capture recovery"
      )
    }
    static var runtimeFinishing: String {
      string(
        "scrolling-capture.runtime-finishing",
        defaultValue: "Finishing",
        comment: "Runtime state label for finalizing scrolling capture"
      )
    }
    static var runtimeSaving: String {
      string(
        "scrolling-capture.runtime-saving",
        defaultValue: "Saving",
        comment: "Runtime state label for saving scrolling capture output"
      )
    }
    static var badgeCaptured: String {
      string(
        "scrolling-capture.badge-captured",
        defaultValue: "Captured",
        comment: "Badge label for committed scrolling capture preview"
      )
    }
    static var badgeLive: String {
      string(
        "scrolling-capture.badge-live",
        defaultValue: "Live",
        comment: "Badge label for live scrolling capture preview"
      )
    }
    static var badgeSyncing: String {
      string(
        "scrolling-capture.badge-syncing",
        defaultValue: "Syncing",
        comment: "Badge label for scrolling capture preview while syncing"
      )
    }
    static var badgePaused: String {
      string(
        "scrolling-capture.badge-paused",
        defaultValue: "Paused",
        comment: "Badge label for paused scrolling capture preview"
      )
    }
    static var badgeFinishing: String {
      string(
        "scrolling-capture.badge-finishing",
        defaultValue: "Finishing",
        comment: "Badge label for finalizing scrolling capture preview"
      )
    }
    static var badgeSaving: String {
      string(
        "scrolling-capture.badge-saving",
        defaultValue: "Saving",
        comment: "Badge label for saving scrolling capture preview"
      )
    }
    static var previewPressStartToBegin: String {
      string(
        "scrolling-capture.preview-press-start-to-begin",
        defaultValue: "Press Start Capture to begin.",
        comment: "Preview description shown before scrolling capture starts"
      )
    }
    static var previewShowingLatestStitchedCapture: String {
      string(
        "scrolling-capture.preview-showing-latest-stitched-capture",
        defaultValue: "Showing the latest stitched capture.",
        comment: "Preview description shown when the committed stitched capture is displayed"
      )
    }
    static var previewMatchesStitchedCapture: String {
      string(
        "scrolling-capture.preview-matches-stitched-capture",
        defaultValue: "Preview matches the stitched capture.",
        comment: "Preview description shown when the live preview matches the stitched output"
      )
    }
    static var previewShowingLatestWhileLockingNewerContent: String {
      string(
        "scrolling-capture.preview-showing-latest-while-locking-newer-content",
        defaultValue: "Showing the latest stitched result while Rockshot locks newer content.",
        comment: "Preview description shown while scrolling capture syncs newer content"
      )
    }
    static var previewPausedScrollSlowly: String {
      string(
        "scrolling-capture.preview-paused-scroll-slowly",
        defaultValue: "Preview paused - scroll slowly so Rockshot can re-align.",
        comment: "Preview description shown when scrolling capture needs recovery"
      )
    }
    static var previewFinishingSavingCapture: String {
      string(
        "scrolling-capture.preview-finishing-saving-capture",
        defaultValue: "Finishing up - saving your capture.",
        comment: "Preview description shown when scrolling capture is finalizing"
      )
    }
    static var previewSavingCapture: String {
      string(
        "scrolling-capture.preview-saving-capture",
        defaultValue: "Saving your capture...",
        comment: "Preview description shown while scrolling capture is saving"
      )
    }
    static var guidanceReleaseToLockArea: String {
      string(
        "scrolling-capture.guidance-release-to-lock-area",
        defaultValue: "Release to lock area",
        comment: "Selection guidance title shown after moving or resizing the scrolling capture region"
      )
    }
    static var guidanceKeepOnlyScrollingContent: String {
      string(
        "scrolling-capture.guidance-keep-only-scrolling-content",
        defaultValue: "Keep only the scrolling content",
        comment: "Selection guidance detail reminding users to frame only scrolling content"
      )
    }
    static var guidanceAreaUpdated: String {
      string(
        "scrolling-capture.guidance-area-updated",
        defaultValue: "Area updated",
        comment: "Selection guidance title shown after the scrolling capture region is updated"
      )
    }
    static var guidancePlaceMouseInsideSelection: String {
      string(
        "scrolling-capture.guidance-place-mouse-inside-selection",
        defaultValue: "Place mouse inside the capture area",
        comment: "Selection guidance title shown when auto-scroll pauses because the pointer left the capture region"
      )
    }
    static var guidanceReturnMouseInsideSelection: String {
      string(
        "scrolling-capture.guidance-return-mouse-inside-selection",
        defaultValue: "Move the pointer back into the selection to continue auto-scrolling",
        comment: "Selection guidance detail shown when auto-scroll pauses because the pointer left the capture region"
      )
    }
    static var guidanceAutoScrolling: String {
      string(
        "scrolling-capture.guidance-auto-scrolling",
        defaultValue: "Auto-scrolling",
        comment: "Selection guidance title shown while Auto Scroll is running"
      )
    }
    static var guidanceAutoScrollingDetail: String {
      string(
        "scrolling-capture.guidance-auto-scrolling-detail",
        defaultValue: "Keep pointer inside to continue; move out to pause",
        comment: "Selection guidance detail shown while Auto Scroll is running"
      )
    }
    static var guidanceFrameOnlyScrollingContent: String {
      string(
        "scrolling-capture.guidance-frame-only-scrolling-content",
        defaultValue: "Frame only the scrolling content",
        comment: "Selection guidance title shown before starting scrolling capture"
      )
    }
    static var guidanceThenPressStartCapture: String {
      string(
        "scrolling-capture.guidance-then-press-start-capture",
        defaultValue: "Then press Start Capture",
        comment: "Selection guidance detail shown before starting scrolling capture"
      )
    }
    static var guidanceKeepOneDirection: String {
      string(
        "scrolling-capture.guidance-keep-one-direction",
        defaultValue: "Keep one direction",
        comment: "Selection guidance title shown when scrolling direction changes"
      )
    }
    static var guidanceReverseScrollingCanBreakStitch: String {
      string(
        "scrolling-capture.guidance-reverse-scrolling-can-break-stitch",
        defaultValue: "Reverse scrolling can break the stitch",
        comment: "Selection guidance detail shown when scrolling direction changes"
      )
    }
    static var guidanceKeepCapturing: String {
      string(
        "scrolling-capture.guidance-keep-capturing",
        defaultValue: "Keep capturing",
        comment: "Selection guidance title shown when scrolling capture has no savable result yet"
      )
    }
    static var guidanceThenTryDoneAgain: String {
      string(
        "scrolling-capture.guidance-then-try-done-again",
        defaultValue: "Then try Done again",
        comment: "Selection guidance detail shown when scrolling capture has no savable result yet"
      )
    }
    static var guidanceTryDoneAgain: String {
      string(
        "scrolling-capture.guidance-try-done-again",
        defaultValue: "Try Done again",
        comment: "Selection guidance title shown when scrolling capture save failed but current result remains available"
      )
    }
    static var guidanceCurrentResultStillReady: String {
      string(
        "scrolling-capture.guidance-current-result-still-ready",
        defaultValue: "Current result is still ready",
        comment: "Selection guidance detail shown when scrolling capture save failed but current result remains available"
      )
    }
    static var guidanceHeightLimitReached: String {
      string(
        "scrolling-capture.guidance-height-limit-reached",
        defaultValue: "Height limit reached",
        comment: "Selection guidance title shown when scrolling capture reaches the output height limit"
      )
    }
    static var guidancePressDoneToSave: String {
      string(
        "scrolling-capture.guidance-press-done-to-save",
        defaultValue: "Press Done to save",
        comment: "Selection guidance detail shown when the current scrolling capture result can be saved"
      )
    }
    static var guidanceNoNewContentDetected: String {
      string(
        "scrolling-capture.guidance-no-new-content-detected",
        defaultValue: "No new content was detected",
        comment: "Selection guidance detail shown when scrolling capture reaches the end of content"
      )
    }
    static var guidanceCurrentStitchedResultReady: String {
      string(
        "scrolling-capture.guidance-current-stitched-result-ready",
        defaultValue: "Current stitched result is ready",
        comment: "Selection guidance detail shown when scrolling capture can be saved"
      )
    }
    static var guidanceContinueManually: String {
      string(
        "scrolling-capture.guidance-continue-manually",
        defaultValue: "Continue manually",
        comment: "Selection guidance title shown when users should keep scrolling manually"
      )
    }
    static var guidancePressDoneWhenReady: String {
      string(
        "scrolling-capture.guidance-press-done-when-ready",
        defaultValue: "Press Done when you're ready",
        comment: "Selection guidance detail shown when users should continue scrolling manually"
      )
    }
    static var guidanceHoldSteady: String {
      string(
        "scrolling-capture.guidance-hold-steady",
        defaultValue: "Hold steady",
        comment: "Selection guidance title shown while the first scrolling capture frame is locking"
      )
    }
    static var guidanceRockshotLockingFirstFrame: String {
      string(
        "scrolling-capture.guidance-rockshot-locking-first-frame",
        defaultValue: "Rockshot is locking the first frame",
        comment: "Selection guidance detail shown while the first scrolling capture frame is locking"
      )
    }
    static var guidanceSlowDown: String {
      string(
        "scrolling-capture.guidance-slow-down",
        defaultValue: "Scroll back to the preview’s end",
        comment: "Selection guidance title shown for an unaligned gap in a scrolling capture"
      )
    }
    static var guidanceKeepOneDirectionSoRockshotCanRealign: String {
      string(
        "scrolling-capture.guidance-keep-one-direction-so-rockshot-can-realign",
        defaultValue: "Once aligned, continue scrolling down",
        comment: "Selection guidance detail shown when scrolling capture needs recovery"
      )
    }
    static var guidanceKeepSteadierPace: String {
      string(
        "scrolling-capture.guidance-keep-steadier-pace",
        defaultValue: "Keep a steadier pace",
        comment: "Selection guidance title shown when scrolling capture cannot align a frame"
      )
    }
    static var guidanceStayOnOneDirection: String {
      string(
        "scrolling-capture.guidance-stay-on-one-direction",
        defaultValue: "Stay on one direction",
        comment: "Selection guidance detail shown when scrolling capture cannot align a frame"
      )
    }
    static var guidancePreviewNeedsRecovery: String {
      string(
        "scrolling-capture.guidance-preview-needs-recovery",
        defaultValue: "Preview needs recovery",
        comment: "Selection guidance title shown when scrolling capture preview refresh fails"
      )
    }
    static var guidanceKeepOneDirectionOrRestart: String {
      string(
        "scrolling-capture.guidance-keep-one-direction-or-restart",
        defaultValue: "Keep one direction or restart",
        comment: "Selection guidance detail shown when scrolling capture preview refresh fails"
      )
    }
    static var guidanceKeepScrollingDown: String {
      string(
        "scrolling-capture.guidance-keep-scrolling-down",
        defaultValue: "Keep scrolling down",
        comment: "Selection guidance title shown while scrolling capture waits for new content"
      )
    }
    static var guidanceOneDirectionSteadyPace: String {
      string(
        "scrolling-capture.guidance-one-direction-steady-pace",
        defaultValue: "One direction, steady pace",
        comment: "Selection guidance detail shown while scrolling capture waits for new content"
      )
    }
    static var guidanceScrollDownSteadily: String {
      string(
        "scrolling-capture.guidance-scroll-down-steadily",
        defaultValue: "Scroll down steadily",
        comment: "Selection guidance title shown during active scrolling capture"
      )
    }
    static var guidanceKeepOneDirectionForCleanStitch: String {
      string(
        "scrolling-capture.guidance-keep-one-direction-for-clean-stitch",
        defaultValue: "Keep one direction for a clean stitch",
        comment: "Selection guidance detail shown during active scrolling capture"
      )
    }
    static var guidanceSavingCurrentResult: String {
      string(
        "scrolling-capture.guidance-saving-current-result",
        defaultValue: "Saving current result",
        comment: "Selection guidance title shown while scrolling capture saves after reaching a limit"
      )
    }
    static var guidanceLockingCurrentCapture: String {
      string(
        "scrolling-capture.guidance-locking-current-capture",
        defaultValue: "Locking current capture",
        comment: "Selection guidance title shown while scrolling capture finalizes"
      )
    }
    static var guidanceRockshotSealingStitchedResult: String {
      string(
        "scrolling-capture.guidance-rockshot-sealing-stitched-result",
        defaultValue: "Rockshot is sealing the stitched result",
        comment: "Selection guidance detail shown while scrolling capture finalizes"
      )
    }
    static var guidanceSavingLongScreenshot: String {
      string(
        "scrolling-capture.guidance-saving-long-screenshot",
        defaultValue: "Saving long screenshot",
        comment: "Selection guidance title shown while scrolling capture saves the final image"
      )
    }
    static var guidancePleaseWait: String {
      string(
        "scrolling-capture.guidance-please-wait",
        defaultValue: "Please wait",
        comment: "Selection guidance detail shown while scrolling capture saves the final image"
      )
    }
    static var startCapture: String {
      string(
        "scrolling-capture.start-capture",
        defaultValue: "Start Capture",
        comment: "Primary button title for starting scrolling capture"
      )
    }
    static var stopAutoScroll: String {
      string(
        "scrolling-capture.stop-auto-scroll",
        defaultValue: "Stop",
        comment: "Scrolling capture HUD button title for stopping automatic scrolling"
      )
    }
    static var captionStartCaptureToLockFirstFrame: String {
      string(
        "scrolling-capture.caption-start-capture-to-lock-first-frame",
        defaultValue: "Start Capture to lock the first frame",
        comment: "Preview caption shown before scrolling capture starts"
      )
    }
    static var captionNoSavableResultReady: String {
      string(
        "scrolling-capture.caption-no-savable-result-ready",
        defaultValue: "No savable stitched result is ready yet",
        comment: "Preview caption shown when scrolling capture has no savable result yet"
      )
    }
    static var captionSavingStitchedResult: String {
      string(
        "scrolling-capture.caption-saving-stitched-result",
        defaultValue: "Saving stitched result...",
        comment: "Preview caption shown while scrolling capture saves the stitched output"
      )
    }
    static var captionSaveFailedResultStillReady: String {
      string(
        "scrolling-capture.caption-save-failed-result-still-ready",
        defaultValue: "Save failed • stitched result is still ready",
        comment: "Preview caption shown when scrolling capture save fails but the result remains ready"
      )
    }
    static func framesStitchedNoNewContent(_ count: Int) -> String {
      format(
        "scrolling-capture.caption-frames-stitched-no-new-content",
        defaultValue: "%d frames stitched • no new content",
        comment: "Preview caption shown when scrolling capture reaches the end of new content. %d is the stitched frame count.",
        count
      )
    }

    static func framesStitchedHeightLimitReached(_ count: Int) -> String {
      format(
        "scrolling-capture.caption-frames-stitched-height-limit-reached",
        defaultValue: "%d frames stitched • height limit reached",
        comment: "Preview caption shown when scrolling capture reaches the height limit. %d is the stitched frame count.",
        count
      )
    }

    static var captionLivePreviewRunning: String {
      string(
        "scrolling-capture.caption-live-preview-running",
        defaultValue: "Live preview running while Rockshot locks the stitched frame.",
        comment: "Preview caption shown while the scrolling capture live preview stream is active"
      )
    }
    static var captionFinalizingStitchedResult: String {
      string(
        "scrolling-capture.caption-finalizing-stitched-result",
        defaultValue: "Finalizing stitched result...",
        comment: "Preview caption shown while scrolling capture finalizes"
      )
    }
    static var captionFirstFrameLocked: String {
      string(
        "scrolling-capture.caption-first-frame-locked",
        defaultValue: "First frame locked",
        comment: "Preview caption shown after the first scrolling capture frame is locked"
      )
    }
    static func framesStitchedDelta(_ count: Int, _ delta: Int) -> String {
      format(
        "scrolling-capture.caption-frames-stitched-delta",
        defaultValue: "%d frames stitched • +%d px",
        comment: "Preview caption shown after appending a scrolling capture frame. %d values are stitched frame count and appended pixel delta.",
        count,
        delta
      )
    }

    static func finalizingFramesLocked(_ count: Int) -> String {
      format(
        "scrolling-capture.caption-finalizing-frames-locked",
        defaultValue: "Finalizing stitched result • %d frames locked",
        comment: "Preview caption shown while finalizing a scrolling capture with locked frames. %d is the stitched frame count.",
        count
      )
    }

    static func finalFrameLocked(_ count: Int, _ delta: Int) -> String {
      format(
        "scrolling-capture.caption-final-frame-locked",
        defaultValue: "Final frame locked • %d frames • +%d px",
        comment: "Preview caption shown when the final scrolling capture frame is locked. %d values are stitched frame count and appended pixel delta.",
        count,
        delta
      )
    }

    static var captionFinalizingCurrentResultNoNewContent: String {
      string(
        "scrolling-capture.caption-finalizing-current-result-no-new-content",
        defaultValue: "Finalizing current result • no new content",
        comment: "Preview caption shown when finalizing scrolling capture with no new content"
      )
    }
    static var captionFinalizingCurrentResultLastFrameSkipped: String {
      string(
        "scrolling-capture.caption-finalizing-current-result-last-frame-skipped",
        defaultValue: "Finalizing current stitched result • last frame skipped",
        comment: "Preview caption shown when the last scrolling capture frame could not be aligned cleanly"
      )
    }
    static var toastNoStitchedFrameReady: String {
      string(
        "scrolling-capture.toast-no-stitched-frame-ready",
        defaultValue: "No stitched frame is ready yet.",
        comment: "Toast shown when scrolling capture cannot save because no stitched frame is ready"
      )
    }
    static var toastSavedPartialStitchedImage: String {
      string(
        "scrolling-capture.toast-saved-partial-stitched-image",
        defaultValue: "Saved the stitched portion. The last screen may be incomplete.",
        comment: "Warning after saving a scrolling capture when the last screen could not be aligned"
      )
    }
    static var toastSavedStitchedImage: String {
      string(
        "scrolling-capture.toast-saved-stitched-image",
        defaultValue: "Scrolling Capture saved the stitched image.",
        comment: "Toast shown after scrolling capture saves successfully"
      )
    }
    static var toastSessionAlreadyActive: String {
      string(
        "scrolling-capture.toast-session-already-active",
        defaultValue: "A scrolling capture session is already active.",
        comment: "Toast shown when the user tries to start a second scrolling capture session while one is already active"
      )
    }
  }

  enum RecordingToolbar {
    static var options: String {
      string(
        "recording-toolbar.options",
        defaultValue: "Options",
        comment: "Button title for recording toolbar options"
      )
    }
    static var recordingOptionsAccessibility: String {
      string(
        "recording-toolbar.options-accessibility",
        defaultValue: "Recording options",
        comment: "Accessibility label for recording toolbar options button"
      )
    }
    static var recordingOptionsHint: String {
      string(
        "recording-toolbar.options-hint",
        defaultValue: "Opens settings for format, quality, and overlays",
        comment: "Accessibility hint for recording toolbar options button"
      )
    }
    static var settingsTitle: String {
      string(
        "recording-toolbar.settings-title",
        defaultValue: "Recording Settings",
        comment: "Popover title for recording toolbar settings"
      )
    }
    static var formatSection: String {
      string(
        "recording-toolbar.format-section",
        defaultValue: "Format",
        comment: "Recording toolbar settings section title"
      )
    }
    static var qualitySection: String {
      string(
        "recording-toolbar.quality-section",
        defaultValue: "Quality",
        comment: "Recording toolbar settings section title"
      )
    }
    static var audioSection: String {
      string(
        "recording-toolbar.audio-section",
        defaultValue: "Audio",
        comment: "Recording toolbar settings section title"
      )
    }
    static var overlaysSection: String {
      string(
        "recording-toolbar.overlays-section",
        defaultValue: "Overlays",
        comment: "Recording toolbar settings section title"
      )
    }
    static var systemAudio: String {
      string(
        "recording-toolbar.system-audio",
        defaultValue: "System Audio",
        comment: "Recording toolbar setting label"
      )
    }
    static var microphoneInput: String {
      string(
        "recording-toolbar.microphone-input",
        defaultValue: "Microphone",
        comment: "Recording toolbar microphone input picker label"
      )
    }
    static var highlightClicks: String {
      string(
        "recording-toolbar.highlight-clicks",
        defaultValue: "Highlight Clicks",
        comment: "Recording toolbar setting label"
      )
    }
    static var showKeystrokes: String {
      string(
        "recording-toolbar.show-keystrokes",
        defaultValue: "Show Keystrokes",
        comment: "Recording toolbar setting label"
      )
    }
    static var studioRecording: String {
      string(
        "recording-toolbar.studio-recording",
        defaultValue: "Studio Recording",
        comment: "Recording toolbar setting label"
      )
    }
    static var studioRecordingHelp: String {
      string(
        "recording-toolbar.studio-recording-help",
        defaultValue: "Edit the cursor after recording. Takes a few extra seconds to process after you stop.",
        comment: "Recording toolbar Studio recording toggle tooltip"
      )
    }
    static var showCursor: String {
      string(
        "recording-toolbar.show-cursor",
        defaultValue: "Show Cursor",
        comment: "Recording toolbar setting label"
      )
    }
    static var dimNonSelectedArea: String {
      string(
        "recording-toolbar.dim-non-selected-area",
        defaultValue: "Dim Non-Selected Area",
        comment: "Recording toolbar setting label"
      )
    }
    static var outputModeAccessibilityPrefix: String {
      string(
        "recording-toolbar.output-mode-accessibility-prefix",
        defaultValue: "Output mode",
        comment: "Accessibility label prefix for current output mode"
      )
    }
    static var outputModeHint: String {
      string(
        "recording-toolbar.output-mode-hint",
        defaultValue: "Opens output format selection",
        comment: "Accessibility hint for output mode selector"
      )
    }
    static var record: String {
      string(
        "recording-toolbar.record",
        defaultValue: "Record",
        comment: "Recording toolbar primary action button title"
      )
    }
    static func startRecordingAs(_ mode: String) -> String {
      format(
        "recording-toolbar.start-recording-as",
        defaultValue: "Start recording as %@",
        comment: "Accessibility label for recording button. %@ is the output mode name.",
        mode
      )
    }

    static var startRecordingHint: String {
      string(
        "recording-toolbar.start-recording-hint",
        defaultValue: "Begins screen recording with current settings",
        comment: "Accessibility hint for recording button"
      )
    }
    static var stop: String {
      string(
        "recording-toolbar.stop",
        defaultValue: "Stop",
        comment: "Recording status bar stop button title"
      )
    }
    static func stopRecordingAccessibility(_ duration: String) -> String {
      format(
        "recording-toolbar.stop-recording-accessibility",
        defaultValue: "Stop recording - Duration: %@",
        comment: "Accessibility label for stop recording button. %@ is the formatted duration.",
        duration
      )
    }

    static var stopRecordingHint: String {
      string(
        "recording-toolbar.stop-recording-hint",
        defaultValue: "Stops and saves the recording",
        comment: "Accessibility hint for stop recording button"
      )
    }
    static func clickToStop(_ duration: String) -> String {
      format(
        "recording-toolbar.click-to-stop",
        defaultValue: "Click to stop recording (%@)",
        comment: "Menu bar tooltip when the recording controls bar is hidden. %@ is the formatted duration.",
        duration
      )
    }

    static var statusBarAccessibility: String {
      string(
        "recording-toolbar.status-bar-accessibility",
        defaultValue: "Recording status bar",
        comment: "Accessibility label for recording status bar container"
      )
    }
    static var recordingInProgress: String {
      string(
        "recording-toolbar.recording-in-progress",
        defaultValue: "Recording in progress",
        comment: "Accessibility label for recording status indicator while active"
      )
    }
    static var recordingPaused: String {
      string(
        "recording-toolbar.recording-paused",
        defaultValue: "Recording paused",
        comment: "Accessibility label for recording status indicator while paused"
      )
    }
    static var resumeRecording: String {
      string(
        "recording-toolbar.resume-recording",
        defaultValue: "Resume recording",
        comment: "Accessibility label for resume recording button"
      )
    }
    static var pauseRecording: String {
      string(
        "recording-toolbar.pause-recording",
        defaultValue: "Pause recording",
        comment: "Accessibility label for pause recording button"
      )
    }
    static var enableAnnotations: String {
      string(
        "recording-toolbar.enable-annotations",
        defaultValue: "Enable annotations",
        comment: "Accessibility label for enabling live annotations during recording"
      )
    }
    static var disableAnnotations: String {
      string(
        "recording-toolbar.disable-annotations",
        defaultValue: "Disable annotations",
        comment: "Accessibility label for disabling live annotations during recording"
      )
    }
    static var restartRecording: String {
      string(
        "recording-toolbar.restart-recording",
        defaultValue: "Restart recording",
        comment: "Accessibility label for restarting a recording"
      )
    }
    static var deleteRecording: String {
      string(
        "recording-toolbar.delete-recording",
        defaultValue: "Delete recording",
        comment: "Accessibility label for deleting a recording"
      )
    }
    static var outputVideo: String {
      string(
        "recording-toolbar.output-video",
        defaultValue: "Video",
        comment: "Recording output mode label"
      )
    }
    static var outputGIF: String {
      string(
        "recording-toolbar.output-gif",
        defaultValue: "GIF",
        comment: "Recording output mode label"
      )
    }
    static var qualityHigh: String {
      string(
        "recording-toolbar.quality-high",
        defaultValue: "High",
        comment: "Recording quality preset label"
      )
    }
    static var qualityMedium: String {
      string(
        "recording-toolbar.quality-medium",
        defaultValue: "Medium",
        comment: "Recording quality preset label"
      )
    }
    static var qualityLow: String {
      string(
        "recording-toolbar.quality-low",
        defaultValue: "Low",
        comment: "Recording quality preset label"
      )
    }
    static var gifQualitySection: String {
      string(
        "recording-toolbar.gif-quality-section",
        defaultValue: "GIF Quality",
        comment: "Recording toolbar GIF quality preset section title"
      )
    }
    static var gifQualityWeChat: String {
      string(
        "recording-toolbar.gif-quality-wechat",
        defaultValue: "WeChat",
        comment: "GIF quality preset label tailored for WeChat Official Accounts"
      )
    }
    static var gifQualityCompact: String {
      string(
        "recording-toolbar.gif-quality-compact",
        defaultValue: "Compact",
        comment: "GIF quality preset label for maximum compression"
      )
    }
    static var gifQualityBalanced: String {
      string(
        "recording-toolbar.gif-quality-balanced",
        defaultValue: "Balanced",
        comment: "GIF quality preset label balancing clarity and size"
      )
    }
    static var gifQualityHigh: String {
      string(
        "recording-toolbar.gif-quality-high",
        defaultValue: "High",
        comment: "GIF quality preset label prioritizing detail and smooth motion"
      )
    }
    static var gifQualityWeChatSummary: String {
      string(
        "recording-toolbar.gif-quality-wechat-summary",
        defaultValue: "≤6 MB · ≤300 frames · 640px · 15 FPS · merges static frames",
        comment: "GIF quality preset summary for WeChat Official Accounts"
      )
    }
    static var gifQualityCompactSummary: String {
      string(
        "recording-toolbar.gif-quality-compact-summary",
        defaultValue: "≤3 MB · ≤240 frames · 560px · 12 FPS · max compression",
        comment: "GIF quality preset summary for Compact mode"
      )
    }
    static var gifQualityBalancedSummary: String {
      string(
        "recording-toolbar.gif-quality-balanced-summary",
        defaultValue: "≤10 MB · ≤450 frames · 960px · 15 FPS · clear UI & small size",
        comment: "GIF quality preset summary for Balanced mode"
      )
    }
    static var gifQualityHighSummary: String {
      string(
        "recording-toolbar.gif-quality-high-summary",
        defaultValue: "1280px · 20 FPS · lossless static merge · crisp detail",
        comment: "GIF quality preset summary for High mode"
      )
    }
    static var gifNoAudioHint: String {
      string(
        "recording-toolbar.gif-no-audio-hint",
        defaultValue: "Audio is not recorded in GIF mode",
        comment: "Tooltip shown on mic and system audio toggles when GIF output is selected"
      )
    }
    static var maxResolutionSection: String {
      string(
        "recording-toolbar.max-resolution-section",
        defaultValue: "Max Resolution",
        comment: "Recording toolbar options section title"
      )
    }
    static var maxResolutionAuto: String {
      string(
        "recording-toolbar.max-resolution-auto",
        defaultValue: "Auto",
        comment: "Recording max resolution preset label"
      )
    }
    static var maxResolutionNative: String {
      string(
        "recording-toolbar.max-resolution-native",
        defaultValue: "Native",
        comment: "Recording max resolution preset label"
      )
    }
    static var fullscreenCapture: String {
      string(
        "recording-toolbar.fullscreen-capture",
        defaultValue: "Fullscreen capture",
        comment: "Tooltip and accessibility label for fullscreen capture mode"
      )
    }
    static var areaSelection: String {
      string(
        "recording-toolbar.area-selection",
        defaultValue: "Area selection",
        comment: "Tooltip for area selection capture mode"
      )
    }
    static var areaSelectionCapture: String {
      string(
        "recording-toolbar.area-selection-capture",
        defaultValue: "Area selection capture",
        comment: "Accessibility label for area selection capture mode"
      )
    }
    static var cancelRecording: String {
      string(
        "recording-toolbar.cancel-recording",
        defaultValue: "Cancel recording",
        comment: "Accessibility label for cancelling recording before it starts"
      )
    }
    static var captureScreenshot: String {
      string(
        "recording-toolbar.capture-screenshot",
        defaultValue: "Capture screenshot",
        comment: "Accessibility label for capturing a screenshot from the recording toolbar"
      )
    }
    static var toolbarAccessibility: String {
      string(
        "recording-toolbar.toolbar-accessibility",
        defaultValue: "Recording toolbar",
        comment: "Accessibility label for the recording toolbar container"
      )
    }
  }

  enum KeystrokePosition {
    static var bottomCenter: String {
      string(
        "keystroke-position.bottom-center",
        defaultValue: "Bottom Center",
        comment: "Keystroke overlay position label"
      )
    }
    static var bottomLeft: String {
      string(
        "keystroke-position.bottom-left",
        defaultValue: "Bottom Left",
        comment: "Keystroke overlay position label"
      )
    }
    static var bottomRight: String {
      string(
        "keystroke-position.bottom-right",
        defaultValue: "Bottom Right",
        comment: "Keystroke overlay position label"
      )
    }
    static var topCenter: String {
      string(
        "keystroke-position.top-center",
        defaultValue: "Top Center",
        comment: "Keystroke overlay position label"
      )
    }
    static var topLeft: String {
      string(
        "keystroke-position.top-left",
        defaultValue: "Top Left",
        comment: "Keystroke overlay position label"
      )
    }
    static var topRight: String {
      string(
        "keystroke-position.top-right",
        defaultValue: "Top Right",
        comment: "Keystroke overlay position label"
      )
    }
  }

  enum Recording {
    static var failedTitle: String {
      string(
        "recording.failed-title",
        defaultValue: "Recording Failed",
        comment: "Alert title shown when starting or running a recording fails"
      )
    }
    static var screenshotFailedTitle: String {
      string(
        "recording.screenshot-failed-title",
        defaultValue: "Screenshot Failed",
        comment: "Alert title shown when taking a screenshot during recording fails"
      )
    }
    static var restartConfirmTitle: String {
      string(
        "recording.restart-confirm-title",
        defaultValue: "Restart Recording?",
        comment: "Confirmation alert title shown before discarding the current recording and starting over"
      )
    }
    static var restartConfirmMessage: String {
      string(
        "recording.restart-confirm-message",
        defaultValue: "The current recording will be discarded and a new one will start. This can't be undone.",
        comment: "Confirmation alert message shown before discarding the current recording and starting over"
      )
    }
    static var restartConfirmButton: String {
      string(
        "recording.restart-confirm-button",
        defaultValue: "Discard and Restart",
        comment: "Destructive button title that discards the current recording and starts over"
      )
    }
    static var deleteConfirmTitle: String {
      string(
        "recording.delete-confirm-title",
        defaultValue: "Delete Recording?",
        comment: "Confirmation alert title shown before deleting the current recording"
      )
    }
    static var deleteConfirmMessage: String {
      string(
        "recording.delete-confirm-message",
        defaultValue: "The current recording will be discarded and won't be saved. This can't be undone.",
        comment: "Confirmation alert message shown before deleting the current recording"
      )
    }
    static var deleteConfirmButton: String {
      string(
        "recording.delete-confirm-button",
        defaultValue: "Delete Recording",
        comment: "Destructive button title that deletes the current recording"
      )
    }
    static var keepRecordingButton: String {
      string(
        "recording.keep-recording-button",
        defaultValue: "Keep Recording",
        comment: "Button title that dismisses the discard confirmation and keeps recording"
      )
    }
    static var saveLocationAccessRequiredTitle: String {
      string(
        "recording.save-location-access-required-title",
        defaultValue: "Save Location Access Required",
        comment: "Alert title shown when save location access is missing"
      )
    }
    static var saveLocationAccessRequiredMessage: String {
      string(
        "recording.save-location-access-required-message",
        defaultValue: "Rockshot needs a save folder permission to continue. Please choose a folder in onboarding or grant it now.",
        comment: "Alert message shown when save location access is missing"
      )
    }
    static var chooseSaveLocationMessage: String {
      string(
        "recording.choose-save-location-message",
        defaultValue: "Choose where Rockshot should save screenshots and recordings",
        comment: "Prompt shown when asking for an export directory during recording flows"
      )
    }
    static var screenPermissionDenied: String {
      string(
        "recording.error.screen-permission-denied",
        defaultValue: "Screen recording permission denied",
        comment: "Error description when screen recording permission is denied"
      )
    }
    static var microphonePermissionDenied: String {
      string(
        "recording.error.microphone-permission-denied",
        defaultValue: "Microphone permission denied",
        comment: "Error description when microphone permission is denied"
      )
    }
    static var noDisplayFound: String {
      string(
        "recording.error.no-display-found",
        defaultValue: "No display found",
        comment: "Error description when no display matches the selected recording area"
      )
    }
    static func shareableContentLoadFailed(_ message: String) -> String {
      format(
        "recording.error.shareable-content-load-failed",
        defaultValue: "ScreenCaptureKit could not load shareable content: %@",
        comment: "Error description when ScreenCaptureKit cannot load shareable content. %@ is the underlying error message.",
        message
      )
    }

    static func setupFailed(_ message: String) -> String {
      format(
        "recording.error.setup-failed",
        defaultValue: "Setup failed: %@",
        comment: "Error description when recording setup fails. %@ is the lower-level error message.",
        message
      )
    }

    static var failedToStartWriting: String {
      string(
        "recording.error.failed-to-start-writing",
        defaultValue: "Failed to start writing",
        comment: "Error description when the asset writer fails to start"
      )
    }
    static var noOutputURL: String {
      string(
        "recording.error.no-output-url",
        defaultValue: "No output URL",
        comment: "Error description when the recording output URL is missing"
      )
    }
    static var cannotAddVideoWriterInput: String {
      string(
        "recording.error.cannot-add-video-writer-input",
        defaultValue: "Cannot add video writer input",
        comment: "Error description when the video writer input cannot be added"
      )
    }
    static var cannotAddSystemAudioWriterInput: String {
      string(
        "recording.error.cannot-add-system-audio-writer-input",
        defaultValue: "Cannot add system audio writer input",
        comment: "Error description when the system audio writer input cannot be added"
      )
    }
    static var cannotAddMicrophoneWriterInput: String {
      string(
        "recording.error.cannot-add-microphone-writer-input",
        defaultValue: "Cannot add microphone writer input",
        comment: "Error description when the microphone writer input cannot be added"
      )
    }
    static var selectionOutsideDisplayBounds: String {
      string(
        "recording.error.selection-outside-display-bounds",
        defaultValue: "Selection area is outside display bounds",
        comment: "Error description when the selected recording area is outside the display bounds"
      )
    }
    static func writeFailed(_ message: String) -> String {
      format(
        "recording.error.write-failed",
        defaultValue: "Write failed: %@",
        comment: "Error description when writing recording output fails. %@ is the lower-level error message.",
        message
      )
    }

    static var cancelled: String {
      string(
        "recording.error.cancelled",
        defaultValue: "Recording cancelled",
        comment: "Error description when recording is cancelled"
      )
    }
  }

  enum CrashReport {
    static var alertTitle: String {
      string(
        "crash-report.alert-title",
        defaultValue: "Report a Problem",
        comment: "Alert title shown when presenting a problem report dialog"
      )
    }
    static var alertMessage: String {
      string(
        "crash-report.alert-message",
        defaultValue: "Rockshot bundled your diagnostic logs into one file. Drag the file below to the report page.",
        comment: "Alert message shown when presenting a problem report dialog with a log bundle"
      )
    }
    static var alertMessageNoLogBundle: String {
      string(
        "crash-report.alert-message-no-log-bundle",
        defaultValue: "Rockshot could not prepare a diagnostic log bundle. You can still open the report page and describe the problem.",
        comment: "Alert message shown when presenting a problem report dialog without a log bundle"
      )
    }
    static var submit: String {
      string(
        "crash-report.submit",
        defaultValue: "Open Report Page",
        comment: "Primary button title for problem report alert"
      )
    }
    static var dismiss: String {
      string(
        "crash-report.dismiss",
        defaultValue: "Close",
        comment: "Secondary button title for problem report alert"
      )
    }
    static var accessoryHint: String {
      string(
        "crash-report.accessory-hint",
        defaultValue: "Drag log bundle to the report page",
        comment: "Hint shown below the draggable problem report log bundle"
      )
    }
  }

  enum FileAccess {
    nonisolated static var chooseCapturesFolderMessage: String {
      string(
        "file-access.choose-captures-folder-message",
        defaultValue: "Choose where Rockshot should save screenshots and recordings",
        comment: "Open panel message shown when Rockshot asks the user to grant access to a save folder"
      )
    }
    nonisolated static var grantAccessPrompt: String {
      string(
        "file-access.grant-access-prompt",
        defaultValue: "Grant Access",
        comment: "Open panel prompt shown when Rockshot asks the user to grant folder access"
      )
    }
    nonisolated static var chooseFolderPrompt: String {
      string(
        "file-access.choose-folder-prompt",
        defaultValue: "Choose Folder",
        comment: "Open panel prompt shown when Rockshot asks the user to choose a folder"
      )
    }
    static var bookmarkSaveFailedTitle: String {
      string(
        "file-access.bookmark-save-failed-title",
        defaultValue: "Folder Access Not Granted",
        comment: "Alert title when security-scoped bookmark persistence fails"
      )
    }
    static var bookmarkSaveFailedMessage: String {
      string(
        "file-access.bookmark-save-failed-message",
        defaultValue: "Rockshot could not persist access to this folder. Please choose the folder again and confirm permission.",
        comment: "Alert message when security-scoped bookmark persistence fails"
      )
    }
  }

  enum AfterCapture {
    static var copyFileAction: String {
      string(
        "after-capture.copy-file-action",
        defaultValue: "Copy to Clipboard",
        comment: "After capture action title"
      )
    }
    static var saveAction: String {
      string(
        "after-capture.save-action",
        defaultValue: "Save to Folder",
        comment: "After capture action title"
      )
    }
    static var openAnnotateAction: String {
      string(
        "after-capture.open-annotate-action",
        defaultValue: "Open Editor",
        comment: "After capture action title"
      )
    }

    static var showQuickAccessDescription: String {
      string(
        "after-capture.show-quick-access-description",
        defaultValue: "Show a corner preview card for quick copy, edit, or drag",
        comment: "After capture action description"
      )
    }
    static var copyFileDescription: String {
      string(
        "after-capture.copy-file-description",
        defaultValue: "Copy screenshots as images and recordings as files for instant ⌘V",
        comment: "After capture action description"
      )
    }
    static var saveDescription: String {
      string(
        "after-capture.save-description",
        defaultValue: "Save directly to your export folder; turn off to keep temporary",
        comment: "After capture action description"
      )
    }
    static var openAnnotateDescription: String {
      string(
        "after-capture.open-annotate-description",
        defaultValue: "Open screenshots in Annotate and recordings/GIFs in Editor",
        comment: "After capture action description"
      )
    }

    static func accessibilityLabel(_ action: String, captureKind: String) -> String {
      format(
        "after-capture.accessibility-label",
        defaultValue: "%@ for %@",
        comment: "Accessibility label for after-capture action toggle. First %@ is the action label, second %@ is the capture kind.",
        action,
        captureKind
      )
    }
  }

  enum Annotate {
    static var selectionTool: String {
      string(
        "annotate.tool.selection",
        defaultValue: "Selection",
        comment: "Annotation tool display name"
      )
    }
    static var cropTool: String {
      string(
        "annotate.tool.crop",
        defaultValue: "Crop",
        comment: "Annotation tool display name"
      )
    }
    static var cutOutTool: String {
      string(
        "annotate.tool.cut-out",
        defaultValue: "Cut Out",
        comment: "Annotation tool display name"
      )
    }
    static var rectangleTool: String {
      string(
        "annotate.tool.rectangle",
        defaultValue: "Rectangle",
        comment: "Annotation tool display name"
      )
    }
    static var filledRectangleTool: String {
      string(
        "annotate.tool.filled-rectangle",
        defaultValue: "Filled Rectangle",
        comment: "Annotation tool display name"
      )
    }
    static var ovalTool: String {
      string(
        "annotate.tool.oval",
        defaultValue: "Oval",
        comment: "Annotation tool display name"
      )
    }
    static var arrowTool: String {
      string(
        "annotate.tool.arrow",
        defaultValue: "Arrow",
        comment: "Annotation tool display name"
      )
    }
    static var lineTool: String {
      string(
        "annotate.tool.line",
        defaultValue: "Line",
        comment: "Annotation tool display name"
      )
    }
    static var textTool: String {
      string(
        "annotate.tool.text",
        defaultValue: "Text",
        comment: "Annotation tool display name"
      )
    }
    static var highlighterTool: String {
      string(
        "annotate.tool.highlighter",
        defaultValue: "Highlighter",
        comment: "Annotation tool display name"
      )
    }
    static var blurTool: String {
      string(
        "annotate.tool.blur",
        defaultValue: "Mosaic",
        comment: "Annotation tool display name"
      )
    }
    static var spotlightTool: String {
      string(
        "annotate.tool.spotlight",
        defaultValue: "Spotlight",
        comment: "Annotation tool display name"
      )
    }
    static var counterTool: String {
      string(
        "annotate.tool.counter",
        defaultValue: "Counter",
        comment: "Annotation tool display name"
      )
    }
    static var measureTool: String {
      string(
        "annotate.tool.measure",
        defaultValue: "Measure",
        comment: "Annotation tool display name: measures distances and sizes in the image"
      )
    }
    static var magnifierTool: String {
      string(
        "annotate.tool.magnifier",
        defaultValue: "Magnifier",
        comment: "Annotation tool display name: a loupe that shows a zoomed-in copy of part of the image"
      )
    }
    static var watermarkTool: String {
      string(
        "annotate.tool.watermark",
        defaultValue: "Watermark",
        comment: "Annotation tool display name"
      )
    }
    static var pencilTool: String {
      string(
        "annotate.tool.pencil",
        defaultValue: "Pencil",
        comment: "Annotation tool display name"
      )
    }
    static var mockupTool: String {
      string(
        "annotate.tool.mockup",
        defaultValue: "3D",
        comment: "Annotation tool display name"
      )
    }
  }

  enum QuickAccess {
    static var beautify: String {
      string(
        "quick-access.beautify",
        defaultValue: "Beautify",
        comment: "Quick Access action that copies the screenshot with a backdrop, shadow and rounded corners"
      )
    }
    static var beautifyHelp: String {
      string(
        "quick-access.beautify-help",
        defaultValue: "Beautify: Copy with Background, Shadow & Corners",
        comment: "Tooltip of the Quick Access Beautify button: copies a decorated version, the original file is unchanged"
      )
    }
    static var collapseToEdge: String {
      string(
        "quick-access.collapse-to-edge",
        defaultValue: "Collapse to Edge",
        comment: "Quick Access card context menu item that tucks the card into the screen edge"
      )
    }
    static var restoreCollapsedCard: String {
      string(
        "quick-access.restore-collapsed-card",
        defaultValue: "Click to restore",
        comment: "Tooltip on a collapsed Quick Access card peeking out of the screen edge"
      )
    }
    static var optimizeMenuTitle: String {
      string(
        "quick-access.optimize.title",
        defaultValue: "Optimize",
        comment: "Title of the Quick Access list that shrinks a screenshot"
      )
    }
    static var optimizeOriginal: String {
      string(
        "quick-access.optimize.original",
        defaultValue: "Original",
        comment: "Optimize list entry that keeps or restores the original screenshot size"
      )
    }
    static var optimizeEstimating: String {
      string(
        "quick-access.optimize.estimating",
        defaultValue: "Estimating…",
        comment: "Shown while the file size of an Optimize level is being calculated"
      )
    }
    static var optimizeFailed: String {
      string(
        "quick-access.optimize.failed",
        defaultValue: "Couldn't optimize this screenshot.",
        comment: "Toast shown when shrinking a screenshot fails"
      )
    }
    static var optimizeCustom: String {
      string(
        "quick-access.optimize.custom",
        defaultValue: "Custom…",
        comment: "Optimize menu entry that opens the custom size/format/quality editor"
      )
    }
    static var optimizeCustomHelp: String {
      string(
        "quick-access.optimize.custom-help",
        defaultValue: "Choose size, format, quality and a file-size limit",
        comment: "Tooltip of the Custom… entry in the Optimize menu"
      )
    }
    static var optimizeCustomTitle: String {
      string(
        "quick-access.optimize.custom-title",
        defaultValue: "Custom Optimize",
        comment: "Title of the custom Optimize editor"
      )
    }
    static var optimizeSizeLabel: String {
      string(
        "quick-access.optimize.size-label",
        defaultValue: "Size",
        comment: "Label of the size slider in the custom Optimize editor"
      )
    }
    static var optimizeFormatLabel: String {
      string(
        "quick-access.optimize.format-label",
        defaultValue: "Format",
        comment: "Label of the format picker in the custom Optimize editor"
      )
    }
    static var optimizeFormatOriginal: String {
      string(
        "quick-access.optimize.format-original",
        defaultValue: "Original",
        comment: "Format option that keeps the screenshot file format"
      )
    }
    static func optimizeFormatKeep(_ value: String) -> String {
      format(
        "quick-access.optimize.format-keep",
        defaultValue: "Keep %@",
        comment: "Format option that keeps the file format. %@ is the format name, e.g. PNG.",
        value
      )
    }
    static var optimizeQualityLabel: String {
      string(
        "quick-access.optimize.quality-label",
        defaultValue: "Quality",
        comment: "Label of the quality slider in the custom Optimize editor"
      )
    }
    static var optimizeQualityLossless: String {
      string(
        "quick-access.optimize.quality-lossless",
        defaultValue: "Lossless",
        comment: "Shown instead of a quality value when the output format is lossless (PNG)"
      )
    }
    static var optimizeMaxSizeLabel: String {
      string(
        "quick-access.optimize.max-size-label",
        defaultValue: "Max size",
        comment: "Label of the file-size limit picker in the custom Optimize editor"
      )
    }
    static func optimizeLimitNotMet(_ value: String) -> String {
      format(
        "quick-access.optimize.limit-not-met",
        defaultValue: "Couldn't get under %@; this is the smallest result.",
        comment: "Warning when the file-size limit could not be reached. %@ is the limit, e.g. 500 KB.",
        value
      )
    }
    static var optimizeSaveAsPreset: String {
      string(
        "quick-access.optimize.save-as-preset",
        defaultValue: "Save as Preset…",
        comment: "Button in the custom Optimize editor that saves the settings as a preset"
      )
    }
    static var optimizePresetNamePlaceholder: String {
      string(
        "quick-access.optimize.preset-name-placeholder",
        defaultValue: "Preset name",
        comment: "Placeholder of the preset name field"
      )
    }
    static func optimizePresetSaved(_ value: String) -> String {
      format(
        "quick-access.optimize.preset-saved",
        defaultValue: "Saved “%@”",
        comment: "Confirmation after saving an Optimize preset. %@ is the preset name.",
        value
      )
    }
    static var optimizePresetUntitled: String {
      string(
        "quick-access.optimize.preset-untitled",
        defaultValue: "Untitled Preset",
        comment: "Name given to an Optimize preset saved without a name"
      )
    }
    static var optimizePresetStarterChat: String {
      string(
        "quick-access.optimize.preset-starter-chat",
        defaultValue: "Chat",
        comment: "Name of the built-in Optimize preset for sharing in chat apps (WebP, half size)"
      )
    }
    static var optimizePresetStarterUnderOneMB: String {
      string(
        "quick-access.optimize.preset-starter-under-1mb",
        defaultValue: "Under 1 MB",
        comment: "Name of the built-in Optimize preset that keeps the file under 1 MB"
      )
    }
    static var editVideo: String {
      string(
        "quick-access.edit-video",
        defaultValue: "Edit Video",
        comment: "Quick Access tooltip for opening the video editor"
      )
    }
    static var lockPinnedWindow: String {
      string(
        "quick-access.pin-window.lock",
        defaultValue: "Lock and hide on mouse over",
        comment: "Pinned screenshot window tooltip for enabling click-through lock mode"
      )
    }
    static var unlockPinnedWindow: String {
      string(
        "quick-access.pin-window.unlock",
        defaultValue: "Unlock pinned window",
        comment: "Pinned screenshot window tooltip for disabling click-through lock mode"
      )
    }
    static var zoomPinnedWindow: String {
      string(
        "quick-access.pin-window.zoom",
        defaultValue: "Zoom pinned window",
        comment: "Pinned screenshot window tooltip for the zoom menu"
      )
    }
    static var fitPinnedWindow: String {
      string(
        "quick-access.pin-window.fit",
        defaultValue: "Fit",
        comment: "Pinned screenshot window zoom menu item that returns to fitted size"
      )
    }
  }

  enum AnnotateContext {
    static func selected(_ toolName: String) -> String {
      format(
        "annotate-context.selected",
        defaultValue: "Selected %@",
        comment: "Quick properties title for a selected annotation. %@ is the localized tool name.",
        toolName
      )
    }

    static func defaults(_ toolName: String) -> String {
      format(
        "annotate-context.defaults",
        defaultValue: "%@ Defaults",
        comment: "Quick properties title for annotation tool defaults. %@ is the localized tool name.",
        toolName
      )
    }

    static var wallpaperOcean: String {
      string(
        "annotate-context.wallpaper-ocean",
        defaultValue: "Ocean",
        comment: "Wallpaper preset name in annotate and video editor"
      )
    }
    static var wallpaperSunset: String {
      string(
        "annotate-context.wallpaper-sunset",
        defaultValue: "Sunset",
        comment: "Wallpaper preset name in annotate and video editor"
      )
    }
    static var wallpaperForest: String {
      string(
        "annotate-context.wallpaper-forest",
        defaultValue: "Forest",
        comment: "Wallpaper preset name in annotate and video editor"
      )
    }
  }

  enum RecordingAnnotation {
    static func autoClear(_ toolName: String) -> String {
      format(
        "recording-annotation.auto-clear",
        defaultValue: "Auto-clear: %@",
        comment: "Menu header for annotation auto-clear settings during recording. %@ is the localized tool name.",
        toolName
      )
    }

    static var persist: String {
      string(
        "recording-annotation.persist",
        defaultValue: "Persist",
        comment: "Annotation auto-clear option that keeps annotations until manually cleared"
      )
    }
    static func lastCount(_ count: Int) -> String {
      format(
        "recording-annotation.last-count",
        defaultValue: "Last %d",
        comment: "Annotation auto-clear option that keeps the last N annotations. %d is the number of annotations to keep.",
        count
      )
    }

    static var modifierShift: String {
      string(
        "recording-annotation.modifier-shift",
        defaultValue: "Shift (⇧)",
        comment: "Modifier key option for recording annotation shortcuts"
      )
    }
    static var modifierControl: String {
      string(
        "recording-annotation.modifier-control",
        defaultValue: "Control (⌃)",
        comment: "Modifier key option for recording annotation shortcuts"
      )
    }
    static var modifierOption: String {
      string(
        "recording-annotation.modifier-option",
        defaultValue: "Option (⌥)",
        comment: "Modifier key option for recording annotation shortcuts"
      )
    }
  }

  enum SystemShortcuts {
    static var macOSCaptureArea: String {
      string(
        "system-shortcuts.macos-capture-area",
        defaultValue: "macOS Capture Area",
        comment: "Human-readable label for the macOS system shortcut that captures a selected area"
      )
    }
    static var macOSCopyArea: String {
      string(
        "system-shortcuts.macos-copy-area",
        defaultValue: "macOS Copy Area",
        comment: "Human-readable label for the macOS system shortcut that copies a selected area to the clipboard"
      )
    }
    static var macOSCaptureFullscreen: String {
      string(
        "system-shortcuts.macos-capture-fullscreen",
        defaultValue: "macOS Capture Fullscreen",
        comment: "Human-readable label for the macOS system shortcut that captures the full screen"
      )
    }
    static var macOSCopyFullscreen: String {
      string(
        "system-shortcuts.macos-copy-fullscreen",
        defaultValue: "macOS Copy Fullscreen",
        comment: "Human-readable label for the macOS system shortcut that copies the full screen to the clipboard"
      )
    }
    static var macOSScreenshotOptions: String {
      string(
        "system-shortcuts.macos-screenshot-options",
        defaultValue: "macOS Screenshot & Recording Options",
        comment: "Human-readable label for the macOS system shortcut that opens the screenshot and recording options"
      )
    }
    static var takeOverAction: String {
      string(
        "system-shortcuts.take-over-action",
        defaultValue: "Take Over",
        comment: "Toast action button to disable conflicting macOS screenshot shortcuts in one click"
      )
    }
    static var openSettingsAction: String {
      string(
        "system-shortcuts.open-settings-action",
        defaultValue: "Open Settings",
        comment: "Toast action button to open macOS Keyboard Screenshot shortcut settings"
      )
    }
    static func conflictBlockedToast(_ shortcut: String) -> String {
      format(
        "system-shortcuts.conflict-blocked-toast",
        defaultValue: "%@ conflicts with macOS Screenshot. Press Esc, then click Take Over.",
        comment: "Warning toast shown when a triggered global shortcut collides with an enabled macOS screenshot hotkey. %@ is the shortcut display string.",
        shortcut
      )
    }
    static func conflictOpenSettingsToast(_ shortcut: String) -> String {
      format(
        "system-shortcuts.conflict-open-settings-toast",
        defaultValue: "%@ conflicts with macOS Screenshot. Disable it in System Settings.",
        comment: "Fallback warning toast when one-click takeover is unavailable and the user must disable the system screenshot shortcut manually. %@ is the shortcut display string.",
        shortcut
      )
    }
    static func takeOverSuccessToast(_ shortcut: String) -> String {
      format(
        "system-shortcuts.take-over-success-toast",
        defaultValue: "System screenshot shortcuts disabled. Press %@ to capture.",
        comment: "Confirmation toast after disabling conflicting macOS screenshot shortcuts from a conflict warning. %@ is the shortcut display string.",
        shortcut
      )
    }
    static var takeOverAllSuccessToast: String {
      string(
        "system-shortcuts.take-over-all-success-toast",
        defaultValue: "System screenshot shortcuts disabled.",
        comment: "Confirmation toast after disabling all conflicting macOS screenshot shortcuts from the startup check"
      )
    }
    static var startupConflictToast: String {
      string(
        "system-shortcuts.startup-conflict-toast",
        defaultValue: "Screenshot shortcut conflicts with macOS Screenshot and may freeze selection.",
        comment: "Warning toast shown shortly after launch when an active Rockshot shortcut conflicts with an enabled macOS screenshot hotkey"
      )
    }
  }

  enum ScreenCapture {
    static var captureDelayCancelHint: String {
      string(
        "screen-capture.capture-delay-cancel-hint",
        defaultValue: "Esc to cancel",
        comment: "Hint under the screenshot countdown"
      )
    }
    static var captureDelayFullscreenHint: String {
      string(
        "screen-capture.capture-delay-fullscreen-hint",
        defaultValue: "Full screen",
        comment: "Label under the delayed fullscreen countdown"
      )
    }
    static var permissionDenied: String {
      string(
        "screen-capture.permission-denied",
        defaultValue: "Screen capture permission denied",
        comment: "Error shown when screenshot capture is attempted without screen recording permission"
      )
    }
    static var noDisplayFound: String {
      string(
        "screen-capture.no-display-found",
        defaultValue: "No display found to capture",
        comment: "Error shown when no display matches the selected screenshot target"
      )
    }
    static var repeatAreaNoPreviousSelection: String {
      string(
        "screen-capture.repeat-area-no-previous-selection",
        defaultValue: "No previous area — select an area with ⇧⌘4 first",
        comment: "Toast shown when repeat area capture is triggered before any area selection exists"
      )
    }
    nonisolated static var saveLocationPermissionRequired: String {
      string(
        "screen-capture.save-location-permission-required",
        defaultValue: "Save location permission is required.",
        comment: "Error shown when Rockshot cannot save a screenshot because folder access has not been granted"
      )
    }
    nonisolated static var unableToCaptureSelectedArea: String {
      string(
        "screen-capture.unable-to-capture-selected-area",
        defaultValue: "Unable to capture the selected area.",
        comment: "Error shown when Rockshot cannot capture the selected screenshot area"
      )
    }
    nonisolated static var failedToCropCapturedImage: String {
      string(
        "screen-capture.failed-to-crop-captured-image",
        defaultValue: "Failed to crop the captured image",
        comment: "Error shown when Rockshot captures an image but fails to crop it to the selected area"
      )
    }
    nonisolated static func couldNotCreateDirectory(_ message: String) -> String {
      format(
        "screen-capture.could-not-create-directory",
        defaultValue: "Could not create the save folder: %@",
        comment: "Error shown when Rockshot cannot create the selected save folder. %@ is the underlying filesystem error.",
        message
      )
    }

    nonisolated static var webpEncodingFailed: String {
      string(
        "screen-capture.webp-encoding-failed",
        defaultValue: "WebP encoding failed",
        comment: "Error shown when Rockshot cannot encode a screenshot as WebP"
      )
    }
    nonisolated static var couldNotCreateImageDestination: String {
      string(
        "screen-capture.could-not-create-image-destination",
        defaultValue: "Could not create the image destination",
        comment: "Error shown when Rockshot cannot create an image writer for the screenshot"
      )
    }
    nonisolated static var failedToWriteImageToDisk: String {
      string(
        "screen-capture.failed-to-write-image-to-disk",
        defaultValue: "Failed to write the image to disk",
        comment: "Error shown when Rockshot fails while writing a screenshot to disk"
      )
    }
    nonisolated static func fileWriteVerificationFailed(_ fileName: String) -> String {
      format(
        "screen-capture.file-write-verification-failed",
        defaultValue: "File write verification failed for %@",
        comment: "Error shown when Rockshot writes a screenshot file but cannot verify it afterward. %@ is the file name.",
        fileName
      )
    }

    nonisolated static var selectionOutsideDisplayBounds: String {
      string(
        "screen-capture.selection-outside-display-bounds",
        defaultValue: "The selected area is outside the display bounds",
        comment: "Error shown when the screenshot selection falls outside the active display bounds"
      )
    }
    nonisolated static var failedToCreateImageFromFrame: String {
      string(
        "screen-capture.failed-to-create-image-from-frame",
        defaultValue: "Failed to create an image from the captured frame",
        comment: "Error shown when Rockshot cannot convert a captured stream frame into an image"
      )
    }
    nonisolated static var captureTimedOut: String {
      string(
        "screen-capture.capture-timed-out",
        defaultValue: "Capture timed out. Please try again.",
        comment: "Error shown when the capture stream does not deliver a frame within the time limit"
      )
    }
    static func applicationModeHint(_ shortcut: String) -> String {
      format(
        "screen-capture.application-mode-hint",
        defaultValue: "Press %@ to select an app window",
        comment: "Hint shown in screenshot area selection when manual mode is active and application mode can be toggled on. %@ is the current single-key shortcut.",
        shortcut
      )
    }

    static func manualModeHint(_ shortcut: String) -> String {
      format(
        "screen-capture.manual-mode-hint",
        defaultValue: "Press %@ for manual area selection",
        comment: "Hint shown in screenshot area selection when application mode is active and manual mode can be toggled on. %@ is the current single-key shortcut.",
        shortcut
      )
    }

    static var recordingClickFullScreenHint: String {
      string(
        "screen-capture.recording-click-full-screen-hint",
        defaultValue: "Click for full screen",
        comment: "Recording area selection hint segment, manual mode: a plain click records the whole display. Joined to other segments with ' · '."
      )
    }

    static var recordingEnterDisplayHint: String {
      string(
        "screen-capture.recording-enter-display-hint",
        defaultValue: "Enter to pick a display",
        comment: "Recording area selection hint segment: pressing Enter switches to whole-display mode, where a click picks the display to record. Joined to other segments with ' · '."
      )
    }

    static func recordingWindowHint(_ shortcut: String) -> String {
      format(
        "screen-capture.recording-window-hint",
        defaultValue: "%@ for a window",
        comment: "Recording area selection hint segment, manual mode: pressing the key switches to window selection. %@ is the current single-key shortcut. Joined to other segments with ' · '.",
        shortcut
      )
    }

    static var recordingClickDisplayHint: String {
      string(
        "screen-capture.recording-click-display-hint",
        defaultValue: "Click a display to record it",
        comment: "Recording area selection hint segment, whole-display mode: a click selects the highlighted display. Joined to other segments with ' · '."
      )
    }

    static var recordingEnterAreaHint: String {
      string(
        "screen-capture.recording-enter-area-hint",
        defaultValue: "Enter for area selection",
        comment: "Recording area selection hint segment, whole-display mode: pressing Enter returns to drawing an area. Joined to other segments with ' · '."
      )
    }

    /// Text shown before the "C" key cap in the screenshot magnifier's color panel, e.g. the
    /// "Press" in "Press [C] to Copy". Empty for languages where the natural phrasing puts
    /// nothing before the key (e.g. Japanese "[C] キーでコピー").
    static var magnifierCopyColorHintPrefix: String {
      string(
        "screen-capture.magnifier-copy-color-hint-prefix",
        defaultValue: "Press",
        comment: "Text shown before the \"C\" key cap in the screenshot magnifier's color panel, e.g. \"Press [C] to Copy\". Can be empty if the language's phrasing has nothing before the key."
      )
    }
    /// Text shown after the "C" key cap, e.g. the "to Copy" in "Press [C] to Copy".
    static var magnifierCopyColorHintSuffix: String {
      string(
        "screen-capture.magnifier-copy-color-hint-suffix",
        defaultValue: "Copy · X RGB",
        comment: "Text shown after the \"C\" key cap in the screenshot magnifier's color panel, e.g. \"Press [C] to Copy\""
      )
    }
    static var magnifierColorCopiedFeedback: String {
      string(
        "screen-capture.magnifier-color-copied-feedback",
        defaultValue: "Copied",
        comment: "Brief confirmation shown in the screenshot magnifier's color panel after the sampled color is copied to the clipboard"
      )
    }
    static var colorPickerHint: String {
      string(
        "screen-capture.color-picker-hint",
        defaultValue: "C copy · X switch RGB/HEX · Click more",
        comment: "Hint under the Pick Color loupe: click copies the color, arrow keys move the loupe one pixel"
      )
    }
    static var clipboardPinEmpty: String {
      string(
        "screen-capture.clipboard-pin-empty",
        defaultValue: "Clipboard has no image, color, or text to pin",
        comment: "Toast message when user triggers Pin from Clipboard with an empty pasteboard"
      )
    }
    static var colorPickerUnavailable: String {
      string(
        "screen-capture.color-picker-unavailable",
        defaultValue: "Couldn't read the screen to pick a color",
        comment: "Toast shown when Pick Color cannot snapshot the displays"
      )
    }
    static var colorPickerRecent: String {
      string(
        "screen-capture.color-picker-recent",
        defaultValue: "Recent",
        comment: "Pick Color result window: label above the recently picked colors"
      )
    }
    static var colorPickerCopyOnPick: String {
      string(
        "screen-capture.color-picker-copy-on-pick",
        defaultValue: "Copy on pick",
        comment: "Pick Color result window: menu choosing which notation (HEX, RGB, ...) a pick copies"
      )
    }
    static var colorPickerPickAgain: String {
      string(
        "screen-capture.color-picker-pick-again",
        defaultValue: "Pick Again",
        comment: "Button on the Pick Color result window that starts another pick"
      )
    }
    static var screenRulerHint: String {
      string(
        "screen-capture.screen-ruler-hint",
        defaultValue: "Click to pin · Drag for a box · H/V lock axis · U units · C copy · Return save · Esc quit",
        comment: "Hint bar on the Measure Screen overlay listing its mouse and keyboard controls"
      )
    }
    static var screenRulerUnavailable: String {
      string(
        "screen-capture.screen-ruler-unavailable",
        defaultValue: "Couldn't read the screen to measure",
        comment: "Toast shown when Measure Screen cannot snapshot the displays"
      )
    }

    static func screenRulerCopied(_ value: String) -> String {
      format(
        "screen-capture.screen-ruler-copied",
        defaultValue: "Copied %@",
        comment: "Feedback on the Measure Screen overlay after a measurement is copied. %@ is the value, e.g. \"120 × 48 pt\".",
        value
      )
    }

    static func screenRulerTolerance(_ value: Int) -> String {
      format(
        "screen-capture.screen-ruler-tolerance",
        defaultValue: "Edge tolerance: %lld",
        comment: "Feedback on the Measure Screen overlay after [ or ] changes how different a pixel must be to count as an edge. %lld is 0–64.",
        Int64(value)
      )
    }

    static func captureFailed(_ reason: String) -> String {
      format(
        "screen-capture.capture-failed",
        defaultValue: "Capture failed: %@",
        comment: "Error shown when screenshot capture fails. %@ is the lower-level reason.",
        reason
      )
    }

    static func saveFailed(_ reason: String) -> String {
      format(
        "screen-capture.save-failed",
        defaultValue: "Failed to save screenshot: %@",
        comment: "Error shown when saving a screenshot fails. %@ is the lower-level reason.",
        reason
      )
    }

    static var cancelled: String {
      string(
        "screen-capture.cancelled",
        defaultValue: "Capture was cancelled",
        comment: "Error shown when screenshot capture is cancelled"
      )
    }
  }

  enum Translate {
    static var actionTitle: String {
      string(
        "translate.action-title",
        defaultValue: "Capture & Translate Text",
        comment: "Menu item, shortcut and action name for Snip to Translate: select an area, recognize its text and translate it"
      )
    }
    static var shortcutDescription: String {
      string(
        "translate.shortcut-description",
        defaultValue: "Select an area, recognize its text and show a translation",
        comment: "Shortcut settings description for Snip to Translate"
      )
    }
    static var cardTitle: String {
      string(
        "translate.card-title",
        defaultValue: "Translation",
        comment: "Title of the floating translation card"
      )
    }
    static var chooseLanguagePrompt: String {
      string(
        "translate.choose-language-prompt",
        defaultValue: "Choose the language to translate into. Rockshot remembers it for next time.",
        comment: "Shown on the translation card the first time, before any target language is chosen"
      )
    }
    static var translateButton: String {
      string(
        "translate.translate-button",
        defaultValue: "Translate",
        comment: "Button that starts translating on the translation card"
      )
    }
    static var translating: String {
      string(
        "translate.translating",
        defaultValue: "Translating…",
        comment: "Progress text while a translation is running"
      )
    }
    static var targetLanguageLabel: String {
      string(
        "translate.target-language-label",
        defaultValue: "Translate to",
        comment: "Label of the target language picker (translation card and settings)"
      )
    }
    static var originalText: String {
      string(
        "translate.original-text",
        defaultValue: "Original text",
        comment: "Disclosure title that shows the recognized source text on the translation card"
      )
    }
    static var copyTranslation: String {
      string(
        "translate.copy-translation",
        defaultValue: "Copy Translation",
        comment: "Button that copies the translated text"
      )
    }
    static var copyOriginal: String {
      string(
        "translate.copy-original",
        defaultValue: "Copy Original",
        comment: "Button that copies the recognized source text"
      )
    }
    static var copied: String {
      string(
        "translate.copied",
        defaultValue: "Copied",
        comment: "Short confirmation shown on a copy button after copying"
      )
    }
    static var engineAppleFooter: String {
      string(
        "translate.engine-apple-footer",
        defaultValue: "Translated on this Mac with Apple Translation.",
        comment: "Footer on the translation card when Apple Translation produced the result"
      )
    }
    static func engineRemoteFooter(_ value: String) -> String {
      format(
        "translate.engine-remote-footer",
        defaultValue: "Translated by %@. The text was sent to this endpoint.",
        comment: "Footer on the translation card when a custom endpoint produced the result. %@ is the endpoint name.",
        value
      )
    }
    static func alreadyInTarget(_ value: String) -> String {
      format(
        "translate.already-in-target",
        defaultValue: "The text is already in %@.",
        comment: "Note on the translation card when the recognized text is already in the target language. %@ is the language name.",
        value
      )
    }
    static var errorUnsupportedPair: String {
      string(
        "translate.error-unsupported-pair",
        defaultValue: "Apple Translation can’t translate between these languages.",
        comment: "Error on the translation card when Apple Translation does not support the language pair"
      )
    }
    static var errorUnidentifiedLanguage: String {
      string(
        "translate.error-unidentified-language",
        defaultValue: "Apple Translation couldn’t tell which language this text is in.",
        comment: "Error on the translation card when the source language can't be identified"
      )
    }
    static var errorCancelled: String {
      string(
        "translate.error-cancelled",
        defaultValue: "Translation was cancelled.",
        comment: "Error on the translation card when the translation or language download was cancelled"
      )
    }
    static func errorGeneric(_ value: String) -> String {
      format(
        "translate.error-generic",
        defaultValue: "Translation failed: %@",
        comment: "Error on the translation card. %@ is the underlying error description.",
        value
      )
    }
    static var retry: String {
      string(
        "translate.retry",
        defaultValue: "Try Again",
        comment: "Button that retries a failed translation"
      )
    }
    static func useEndpoint(_ value: String) -> String {
      format(
        "translate.use-endpoint",
        defaultValue: "Translate with %@",
        comment: "Button offered after an Apple Translation failure to translate with a custom endpoint instead. %@ is the endpoint name.",
        value
      )
    }
    static var useEndpointCaption: String {
      string(
        "translate.use-endpoint-caption",
        defaultValue: "The text will be sent to this endpoint.",
        comment: "Privacy caption next to choosing a custom endpoint for translation"
      )
    }
    static var openSettings: String {
      string(
        "translate.open-settings",
        defaultValue: "Translation Settings…",
        comment: "Button on the translation card that opens the translation settings"
      )
    }
    static var requiresMacOS15Title: String {
      string(
        "translate.requires-macos15-title",
        defaultValue: "Apple Translation requires macOS 15 or later.",
        comment: "Shown when Snip to Translate is used with Apple Translation on macOS 13 or 14"
      )
    }
    static var requiresMacOS15MessageWithEndpoint: String {
      string(
        "translate.requires-macos15-with-endpoint",
        defaultValue: "To translate on this Mac, choose one of your custom endpoints as the translation engine in Settings.",
        comment: "Shown on macOS 13/14 when Apple Translation is selected and at least one custom endpoint exists"
      )
    }
    static var requiresMacOS15MessageNoEndpoint: String {
      string(
        "translate.requires-macos15-no-endpoint",
        defaultValue: "To translate on this Mac, add a custom OpenAI-compatible endpoint in Settings and choose it as the translation engine.",
        comment: "Shown on macOS 13/14 when Apple Translation is selected and no custom endpoint exists"
      )
    }
    static var settingsSection: String {
      string(
        "translate.settings-section",
        defaultValue: "Snip to Translate",
        comment: "Settings section title for the translation feature"
      )
    }
    static var settingsTargetDescription: String {
      string(
        "translate.settings-target-description",
        defaultValue: "Language that captured text is translated into.",
        comment: "Settings description for the target language picker"
      )
    }
    static var settingsTargetAsk: String {
      string(
        "translate.settings-target-ask",
        defaultValue: "Ask on first use",
        comment: "Target language picker option when no language is chosen yet"
      )
    }
    static var settingsEngineTitle: String {
      string(
        "translate.settings-engine-title",
        defaultValue: "Translation engine",
        comment: "Settings row title for choosing the translation engine"
      )
    }
    static var settingsEngineDescription: String {
      string(
        "translate.settings-engine-description",
        defaultValue: "Apple Translation runs on this Mac. Custom endpoints (from the OCR Model list) send the text to that server.",
        comment: "Settings description for the translation engine picker"
      )
    }
    static var settingsEngineApple: String {
      string(
        "translate.settings-engine-apple",
        defaultValue: "Apple Translation (on this Mac)",
        comment: "Translation engine option for Apple Translation"
      )
    }
    static var settingsEngineAppleUnavailable: String {
      string(
        "translate.settings-engine-apple-unavailable",
        defaultValue: "Apple Translation (requires macOS 15)",
        comment: "Translation engine option for Apple Translation on macOS 13/14"
      )
    }
  }

  enum OCR {
    static var capturingContent: String {
      string(
        "ocr.capturing-content",
        defaultValue: "Capturing...",
        comment: "Progress toast shown the moment an OCR capture starts, while the selected area is still being captured"
      )
    }
    static var alreadyRunning: String {
      string(
        "ocr.already-running",
        defaultValue: "Hang tight, still reading text…",
        comment: "Friendly bubble that follows the pointer when the user triggers OCR capture again while a previous OCR capture is still processing"
      )
    }
    static var engineUnavailable: String {
      string(
        "ocr.engine-unavailable",
        defaultValue: "Text recognition couldn't load. Try again, or quit and reopen Rockshot if it keeps happening.",
        comment: "Error shown when the system text recognition engine fails to run"
      )
    }
    static var preparingModel: String {
      string(
        "ocr.preparing-model",
        defaultValue: "Still reading text. macOS may be preparing the recognition model, which can take over a minute.",
        comment: "Progress toast shown when built-in text recognition is taking much longer than usual"
      )
    }
    static var takingLonger: String {
      string(
        "ocr.taking-longer",
        defaultValue: "Still reading text. This is taking longer than usual.",
        comment: "Progress toast shown when text recognition by a custom model is taking much longer than usual"
      )
    }
    static var stillPreparing: String {
      string(
        "ocr.still-preparing",
        defaultValue: "Still preparing text recognition…",
        comment: "Bubble at the pointer when OCR capture is triggered again while recognition is slow"
      )
    }
    static var pendingTitle: String {
      string(
        "ocr.pending-title",
        defaultValue: "Text is ready",
        comment: "Title of the prompt shown when slow text recognition finishes and the result is waiting for the user"
      )
    }
    static var pendingCopyMessage: String {
      string(
        "ocr.pending-copy-message",
        defaultValue: "Your clipboard changed in the meantime, so it wasn't replaced.",
        comment: "Explanation in the prompt shown when OCR did not overwrite a newer clipboard"
      )
    }
    static var pendingCopyAction: String {
      string(
        "ocr.pending-copy-action",
        defaultValue: "Copy Text",
        comment: "Button that copies recognized text to the clipboard"
      )
    }
    static var pendingTranslateMessage: String {
      string(
        "ocr.pending-translate-message",
        defaultValue: "Reading took a while. Open the translation when you're ready.",
        comment: "Explanation in the prompt shown when slow recognition finishes before translating"
      )
    }
    static var pendingTranslateAction: String {
      string(
        "ocr.pending-translate-action",
        defaultValue: "Translate",
        comment: "Button that opens the translation of recognized text"
      )
    }
    static var extractingContent: String {
      string(
        "ocr.extracting-content",
        defaultValue: "Extracting content...",
        comment: "Progress toast shown while OCR is extracting text or QR content from the selected area"
      )
    }
    static var imageConversionFailed: String {
      string(
        "ocr.image-conversion-failed",
        defaultValue: "Failed to convert image for OCR processing",
        comment: "Error shown when OCR cannot convert an image into a processable format"
      )
    }
    static var noTextFound: String {
      string(
        "ocr.no-text-found",
        defaultValue: "No text found in the selected area",
        comment: "Error shown when OCR cannot detect text in the selected area"
      )
    }
    static var notificationCopiedTitle: String {
      string(
        "ocr.notification-copied-title",
        defaultValue: "Text has been copied",
        comment: "System notification title shown when OCR copies recognized text to the clipboard"
      )
    }
    static var notificationNoTextTitle: String {
      string(
        "ocr.notification-no-text-title",
        defaultValue: "No Text Detected",
        comment: "System notification title shown when OCR finds no readable text"
      )
    }
    static var notificationNoTextBody: String {
      string(
        "ocr.notification-no-text-body",
        defaultValue: "Rockshot could not find readable text in the selected area.",
        comment: "System notification body shown when OCR finds no readable text"
      )
    }
    static var notificationFailedTitle: String {
      string(
        "ocr.notification-failed-title",
        defaultValue: "OCR Failed",
        comment: "System notification title shown when OCR recognition fails"
      )
    }
    static var notificationFailedBody: String {
      string(
        "ocr.notification-failed-body",
        defaultValue: "Rockshot could not recognize text from the selected area.",
        comment: "System notification body shown when OCR recognition fails"
      )
    }
    static var qrCodesLabel: String {
      string(
        "ocr.qr-codes-label",
        defaultValue: "QR Codes",
        comment: "Clipboard section title shown before multiple QR code payloads copied from OCR capture"
      )
    }
    static var qrTextOnlyUnsupported: String {
      string(
        "ocr.qr-text-only-unsupported",
        defaultValue: "QR code detected, but Rockshot can only copy text-based QR content.",
        comment: "Warning shown when OCR capture detects a QR code whose content cannot be represented as text"
      )
    }
    static func recognitionFailed(_ message: String) -> String {
      format(
        "ocr.recognition-failed",
        defaultValue: "OCR recognition failed: %@",
        comment: "Error shown when OCR recognition fails. %@ is the underlying error message.",
        message
      )
    }

    static var linkDetectedTitle: String {
      string(
        "ocr.link-detected-title",
        defaultValue: "Link detected",
        comment: "Title of the prompt shown when OCR capture finds one web link in the recognized text"
      )
    }
    static func linksDetectedTitle(_ count: Int) -> String {
      format(
        "ocr.links-detected-title",
        defaultValue: "%d links detected",
        comment: "Title of the prompt shown when OCR capture finds multiple web links. %d is the link count.",
        count
      )
    }

    static func openLinkAccessibility(_ link: String) -> String {
      format(
        "ocr.open-link-accessibility",
        defaultValue: "Open %@",
        comment: "Accessibility label for a button that opens a web link detected in OCR text. %@ is the link.",
        link
      )
    }

    static var openAllLinks: String {
      string(
        "ocr.open-all-links",
        defaultValue: "Open All",
        comment: "Button label to open all detected OCR links at once"
      )
    }
    static var copyLink: String {
      string(
        "ocr.copy-link",
        defaultValue: "Copy link",
        comment: "Tooltip for copying a detected web link"
      )
    }
    static var linkCopiedToast: String {
      string(
        "ocr.link-copied-toast",
        defaultValue: "Link copied to clipboard",
        comment: "Toast message shown when a detected link is copied to the clipboard"
      )
    }
    static var remoteErrorInvalidBaseURL: String {
      string(
        "ocr.remote-error-invalid-base-url",
        defaultValue: "The custom OCR endpoint URL is invalid",
        comment: "Error shown when the custom OCR endpoint URL cannot be parsed"
      )
    }
    static var remoteErrorImageEncodingFailed: String {
      string(
        "ocr.remote-error-image-encoding-failed",
        defaultValue: "Failed to encode the image for the OCR request",
        comment: "Error shown when the image cannot be encoded for a custom OCR endpoint request"
      )
    }
    static var remoteErrorUnauthorized: String {
      string(
        "ocr.remote-error-unauthorized",
        defaultValue: "The custom OCR endpoint rejected the request — check the API key",
        comment: "Error shown when the custom OCR endpoint answers with HTTP 401 or 403"
      )
    }
    static func remoteErrorHTTPStatus(_ statusCode: Int) -> String {
      format(
        "ocr.remote-error-http-status",
        defaultValue: "The custom OCR endpoint returned an error (HTTP %d)",
        comment: "Error shown when the custom OCR endpoint answers with an HTTP error. %d is the status code.",
        statusCode
      )
    }

    static var remoteErrorInvalidResponse: String {
      string(
        "ocr.remote-error-invalid-response",
        defaultValue: "The custom OCR endpoint returned an unreadable or empty response",
        comment: "Error shown when the custom OCR endpoint response cannot be decoded"
      )
    }
    static func remoteErrorUnreachable(_ description: String) -> String {
      format(
        "ocr.remote-error-unreachable",
        defaultValue: "The custom OCR endpoint could not be reached: %@",
        comment: "Error shown when the custom OCR endpoint is unreachable. %@ is the system network error.",
        description
      )
    }
  }

  enum GIF {
    static var invalidVideo: String {
      string(
        "gif.invalid-video",
        defaultValue: "Invalid or empty video file",
        comment: "Error shown when converting an invalid video to GIF"
      )
    }
    static var noFramesFromVideo: String {
      string(
        "gif.no-frames-from-video",
        defaultValue: "Could not extract any frames from video",
        comment: "Error shown when converting a video to GIF but no frames can be extracted"
      )
    }
    static var cannotReadSource: String {
      string(
        "gif.cannot-read-source",
        defaultValue: "Cannot read GIF file",
        comment: "Error shown when a GIF source file cannot be read"
      )
    }
    static var noFramesInGIF: String {
      string(
        "gif.no-frames-in-gif",
        defaultValue: "GIF contains no frames",
        comment: "Error shown when a GIF file contains no frames"
      )
    }
    static var cannotCreateOutputFile: String {
      string(
        "gif.cannot-create-output-file",
        defaultValue: "Failed to create GIF output file",
        comment: "Error shown when a GIF destination file cannot be created"
      )
    }
    static var finalizeFailed: String {
      string(
        "gif.finalize-failed",
        defaultValue: "Failed to finalize GIF file",
        comment: "Error shown when GIF generation or resizing cannot be finalized"
      )
    }
    static var finalizeResizedFailed: String {
      string(
        "gif.finalize-resized-failed",
        defaultValue: "Failed to finalize resized GIF",
        comment: "Error shown when a resized GIF cannot be finalized"
      )
    }
  }

  enum ForegroundCutout {
    static var unsupportedOS: String {
      string(
        "foreground-cutout.unsupported-os",
        defaultValue: "Background cutout requires macOS 14 or newer.",
        comment: "Error shown when foreground cutout is unavailable on the current macOS version"
      )
    }
    static var noSubjectDetected: String {
      string(
        "foreground-cutout.no-subject-detected",
        defaultValue: "No foreground subject was detected in the selected area.",
        comment: "Error shown when no foreground subject can be detected for background removal"
      )
    }
    static var noSubjectDetectedTryTighterArea: String {
      string(
        "foreground-cutout.no-subject-detected-try-tighter-area",
        defaultValue: "No subject detected. Try selecting a tighter area around the subject.",
        comment: "Toast shown when background removal cannot find a subject and the user should tighten the selection"
      )
    }
    static func cutoutFailed(_ message: String) -> String {
      format(
        "foreground-cutout.cutout-failed",
        defaultValue: "Background cutout failed: %@",
        comment: "Error shown when background removal fails. %@ is the lower-level error message.",
        message
      )
    }

    static var imageConversionFailed: String {
      string(
        "foreground-cutout.image-conversion-failed",
        defaultValue: "Unable to convert cutout result to image.",
        comment: "Error shown when the cutout result cannot be converted back to an image"
      )
    }
    static var unableToProcessImageTryAgain: String {
      string(
        "foreground-cutout.unable-to-process-image-try-again",
        defaultValue: "Unable to process the cutout image. Please try again.",
        comment: "Toast shown when background removal fails while processing the cutout image"
      )
    }
    static var genericFailure: String {
      string(
        "foreground-cutout.generic-failure",
        defaultValue: "Background cutout failed. Please try again.",
        comment: "Generic toast shown when background removal fails for an unknown reason"
      )
    }
  }

  enum CaptureStorage {
    static var empty: String {
      string(
        "capture-storage.empty",
        defaultValue: "Empty",
        comment: "Label shown when the capture cache is empty"
      )
    }
    static var operationInProgress: String {
      string(
        "capture-storage.operation-in-progress",
        defaultValue: "Cannot clear cache while a capture or recording is in progress.",
        comment: "Error shown when cache cleanup is attempted while a capture or recording is active"
      )
    }
  }

  enum VideoEditorTimeline {
    static var extractingFrames: String {
      string(
        "video-editor-timeline.extracting-frames",
        defaultValue: "Extracting frames...",
        comment: "Loading label shown while the video timeline frame strip is extracting thumbnails"
      )
    }
    static var zoomIn: String {
      string(
        "video-editor-timeline.zoom-in",
        defaultValue: "Zoom In",
        comment: "Tooltip for the video editor timeline zoom-in control"
      )
    }
    static var zoomOut: String {
      string(
        "video-editor-timeline.zoom-out",
        defaultValue: "Zoom Out",
        comment: "Tooltip for the video editor timeline zoom-out control"
      )
    }
    static var fit: String {
      string(
        "video-editor-timeline.fit",
        defaultValue: "Fit",
        comment: "Label for the video editor timeline fit-to-window zoom control"
      )
    }
  }

  enum VideoExport {
    nonisolated static var sessionCreationFailed: String {
      string(
        "video-export.session-creation-failed",
        defaultValue: "Failed to create export session",
        comment: "Error shown when the video editor cannot create an export session"
      )
    }
    nonisolated static var exportFailed: String {
      string(
        "video-export.export-failed",
        defaultValue: "Video export failed",
        comment: "Error shown when exporting a video fails"
      )
    }
  }

  enum ZoomCompositor {
    static var noVideoTrack: String {
      string(
        "zoom-compositor.no-video-track",
        defaultValue: "Video file format is incompatible or corrupted. Please try re-recording.",
        comment: "Error shown when the video editor export cannot find a usable video track"
      )
    }
    static var compositionFailed: String {
      string(
        "zoom-compositor.composition-failed",
        defaultValue: "Failed to apply zoom effects. The video may be corrupted or in an unsupported format.",
        comment: "Error shown when applying zoom effects during video export fails"
      )
    }
    static func trackMismatch(_ expected: String, _ available: String) -> String {
      format(
        "zoom-compositor.track-mismatch",
        defaultValue: "Track ID mismatch: expected %@, available: %@. Please try re-exporting.",
        comment: "Error shown when the compositor cannot find the expected track. First %@ is the expected track id, second %@ is the list of available track ids.",
        expected,
        available
      )
    }
  }

  enum ScrollingCaptureStatus {
    static var adjustRegion: String {
      string(
        "scrolling-capture-status.adjust-region",
        defaultValue: "Adjust the region so only the moving content stays inside, then press Start Capture. Press Esc to cancel.",
        comment: "Status shown before a scrolling capture starts"
      )
    }
    static var releaseToLockUpdatedRegion: String {
      string(
        "scrolling-capture-status.release-to-lock-updated-region",
        defaultValue: "Release to lock the updated scrolling region.",
        comment: "Status shown while dragging or resizing the scrolling capture region"
      )
    }
    static var regionUpdated: String {
      string(
        "scrolling-capture-status.region-updated",
        defaultValue: "Region updated. Keep only the moving content inside, then press Start Capture. Press Esc to cancel.",
        comment: "Status shown after updating the scrolling capture region"
      )
    }
    static var capturingFirstFrame: String {
      string(
        "scrolling-capture-status.capturing-first-frame",
        defaultValue: "Capturing the first frame. After that, keep scrolling downward at a steady pace.",
        comment: "Status shown when the scrolling capture session starts"
      )
    }
    static var noSavableResultReady: String {
      string(
        "scrolling-capture-status.no-savable-result-ready",
        defaultValue: "Rockshot couldn't lock a savable stitched image yet. You can keep capturing, try Done again, or Cancel.",
        comment: "Status shown when Done is pressed before a savable stitched result exists"
      )
    }
    static var savingStitchedImage: String {
      string(
        "scrolling-capture-status.saving-stitched-image",
        defaultValue: "Saving the stitched long image.",
        comment: "Status shown while saving a scrolling capture result"
      )
    }
    static var saveFailedResultStillReady: String {
      string(
        "scrolling-capture-status.save-failed-result-still-ready",
        defaultValue: "Save failed. The stitched result is frozen, so you can try Done again or Cancel.",
        comment: "Status shown when saving a scrolling capture result fails but the stitched image is still available"
      )
    }
    static var directionChanged: String {
      string(
        "scrolling-capture-status.direction-changed",
        defaultValue: "Direction changed. Keep scrolling the same way or restart the session.",
        comment: "Status shown when the user reverses scrolling direction during scrolling capture"
      )
    }
    static var aligningLatestContent: String {
      string(
        "scrolling-capture-status.aligning-latest-content",
        defaultValue: "Capturing and aligning the latest visible content...",
        comment: "Status shown while the live preview is being aligned into the stitched result"
      )
    }
    static var autoScrollNeedsAccessibility: String {
      string(
        "scrolling-capture-status.auto-scroll-needs-accessibility",
        defaultValue: "Auto Scroll needs Accessibility permission. Enable Rockshot in System Settings > Privacy & Security > Accessibility.",
        comment: "Status shown when auto-scroll cannot start because Accessibility permission is missing"
      )
    }
    static var autoScrollPausedMoveMouseInside: String {
      string(
        "scrolling-capture-status.auto-scroll-paused-move-mouse-inside",
        defaultValue: "Auto-scroll paused. Move the pointer back into the selected region to continue.",
        comment: "Status shown when auto-scroll pauses because the pointer left the selected region"
      )
    }
    static var mixedDirectionsFinalizing: String {
      string(
        "scrolling-capture-status.mixed-directions-finalizing",
        defaultValue: "Finalizing the current stitched result after mixed scroll directions.",
        comment: "Status shown when finalizing after mixed scroll directions were detected"
      )
    }
    static var mixedDirectionsDetected: String {
      string(
        "scrolling-capture-status.mixed-directions-detected",
        defaultValue: "Mixed scroll directions detected. Keep one direction so Rockshot can align.",
        comment: "Status shown when mixed scroll directions are detected during scrolling capture"
      )
    }
    static var couldntCaptureLastFrame: String {
      string(
        "scrolling-capture-status.couldnt-capture-last-frame",
        defaultValue: "Couldn't capture the last frame. Rockshot will save the current stitched result.",
        comment: "Status shown when the final scrolling capture frame cannot be captured"
      )
    }
    static var unableToCaptureArea: String {
      string(
        "scrolling-capture-status.unable-to-capture-area",
        defaultValue: "Unable to capture the selected area.",
        comment: "Status shown when the selected scrolling capture area cannot be captured"
      )
    }
    static var couldntRefreshLastFrame: String {
      string(
        "scrolling-capture-status.couldnt-refresh-last-frame",
        defaultValue: "Couldn't refresh the last frame. Rockshot will save the current stitched result.",
        comment: "Status shown when the final scrolling capture refresh fails"
      )
    }
    static var unableToRenderPreview: String {
      string(
        "scrolling-capture-status.unable-to-render-preview",
        defaultValue: "Unable to render the stitched preview.",
        comment: "Status shown when the scrolling capture preview cannot be rendered"
      )
    }
    static var firstFrameLocked: String {
      string(
        "scrolling-capture-status.first-frame-locked",
        defaultValue: "First frame locked. Keep the pointer over the highlighted region and scroll downward steadily.",
        comment: "Status shown after the first scrolling capture frame is locked"
      )
    }
    static func sessionActive(_ frameCount: Int, _ outputHeight: Int) -> String {
      format(
        "scrolling-capture-status.session-active",
        defaultValue: "Session active. %d frames stitched into %d px.",
        comment: "Status shown while a scrolling capture session is actively stitching frames. First %d is the frame count, second %d is the output height in pixels.",
        frameCount,
        outputHeight
      )
    }

    static var endReachedNoNewContent: String {
      string(
        "scrolling-capture-status.end-reached-no-new-content",
        defaultValue: "No new content detected. You're probably at the end of the scrollable content. Press Done to save.",
        comment: "Status shown when the end of scrollable content is likely reached"
      )
    }
    static var waitingForNewContent: String {
      string(
        "scrolling-capture-status.waiting-for-new-content",
        defaultValue: "Waiting for new content. Keep the scroll moving in one direction.",
        comment: "Status shown while waiting for the next scrollable content to appear"
      )
    }
    static var alignmentPaused: String {
      string(
        "scrolling-capture-status.alignment-paused",
        defaultValue: "Couldn’t align this screen. Scroll back up to the end of the preview to reconnect.",
        comment: "Status shown when scrolling capture pauses to recover alignment"
      )
    }
    static var couldntAlignFrame: String {
      string(
        "scrolling-capture-status.couldnt-align-frame",
        defaultValue: "Couldn't align that frame. Keep the same direction and a steadier pace.",
        comment: "Status shown when a scrolling capture frame cannot be aligned"
      )
    }
    static func heightLimitReached(_ maxHeight: Int) -> String {
      format(
        "scrolling-capture-status.height-limit-reached",
        defaultValue: "Reached the %d px output limit. Press Done to save the current result.",
        comment: "Status shown when a scrolling capture reaches the output height limit. %d is the maximum output height in pixels.",
        maxHeight
      )
    }

    static var previewRefreshFailed: String {
      string(
        "scrolling-capture-status.preview-refresh-failed",
        defaultValue: "Preview refresh failed. You can Cancel and try again.",
        comment: "Status shown when a scrolling capture preview refresh fails"
      )
    }
    static var finalizingCurrentCapture: String {
      string(
        "scrolling-capture-status.finalizing-current-capture",
        defaultValue: "Finalizing the current capture. Rockshot is locking the latest stitched result before saving.",
        comment: "Status shown when the scrolling capture result is being finalized"
      )
    }
    static func finalizingFrames(_ count: Int) -> String {
      format(
        "scrolling-capture-status.finalizing-frames",
        defaultValue: "Locking the current capture. Rockshot is sealing %d stitched frames before saving.",
        comment: "Status shown while finalizing a scrolling capture with stitched frames. %d is the number of stitched frames.",
        count
      )
    }

    static var finalizingNoNewContent: String {
      string(
        "scrolling-capture-status.finalizing-no-new-content",
        defaultValue: "No new content was detected. Rockshot is saving the current stitched result.",
        comment: "Status shown while finalizing a scrolling capture after reaching the end of content"
      )
    }
    static var finalizingCouldntAlignLastFrame: String {
      string(
        "scrolling-capture-status.finalizing-couldnt-align-last-frame",
        defaultValue: "Couldn't align the last frame cleanly. Rockshot will save the current stitched result.",
        comment: "Status shown while finalizing when the last frame could not be aligned"
      )
    }
    static var finalizingHeightLimitReached: String {
      string(
        "scrolling-capture-status.finalizing-height-limit-reached",
        defaultValue: "Height limit reached. Rockshot is saving the current stitched result.",
        comment: "Status shown while finalizing after the scrolling capture reaches the height limit"
      )
    }
    static var readyHintToast: String {
      string(
        "scrolling-capture-status.ready-hint-toast",
        defaultValue: "Select only the moving content, press Start Capture, then keep scrolling in one direction at a steady pace.",
        comment: "Toast shown when a scrolling capture session first appears"
      )
    }
  }

  enum AppIdentity {
    static func unexpectedBundleIdentifier(_ currentIdentifier: String) -> String {
      format(
        "app-identity.unexpected-bundle-id",
        defaultValue: "Expected bundle ID %@, found %@.",
        comment: "Identity issue message. First %@ is expected bundle identifier. Second %@ is current bundle identifier.",
        AppBundleIdentity.expected,
        currentIdentifier
      )
    }

    static var invalidSignature: String {
      string(
        "app-identity.invalid-signature",
        defaultValue: "This app bundle does not pass macOS code-signature validation.",
        comment: "Identity issue message when bundle signature validation fails"
      )
    }

    static func outsideApplications(_ bundlePath: String) -> String {
      format(
        "app-identity.outside-applications",
        defaultValue: "Install Rockshot in /Applications before granting permissions. Current path: %@",
        comment: "Identity issue message. %@ is the current app bundle path.",
        bundlePath
      )
    }

    static var quarantined: String {
      string(
        "app-identity.quarantined",
        defaultValue: "This app still has the macOS quarantine flag. Reinstall with the installer script or remove quarantine before granting permissions.",
        comment: "Identity issue message when app is quarantined"
      )
    }

    static var healthy: String {
      string(
        "app-identity.healthy",
        defaultValue: "App identity is healthy.",
        comment: "Identity summary when no issues exist"
      )
    }
  }

  enum PreferencesHistory {
    static var enableTitle: String {
      string(
        "preferences-history.enable-title",
        defaultValue: "Record capture history",
        comment: "History settings toggle for recording screenshots and recordings"
      )
    }
    static var enableDescription: String {
      string(
        "preferences-history.enable-description",
        defaultValue: "Save screenshots and recordings to History and show them in the Clipboard panel.",
        comment: "History settings description for recording capture history"
      )
    }
    static var fileMissing: String {
      string(
        "preferences-history.file-missing",
        defaultValue: "File missing",
        comment: "Label displayed over a history item card when the underlying capture file cannot be found"
      )
    }
    static var floatingPanelSection: String {
      string(
        "preferences-history.floating-panel-section",
        defaultValue: "Floating Panel",
        comment: "History settings section title for floating panel"
      )
    }
    static var floatingPanelTitle: String {
      string(
        "preferences-history.floating-panel-title",
        defaultValue: "Enable Floating Panel",
        comment: "History settings toggle for floating panel"
      )
    }
    static var floatingPanelDescription: String {
      string(
        "preferences-history.floating-panel-description",
        defaultValue: "Show a floating panel for quick access to recent captures",
        comment: "History settings description for floating panel"
      )
    }
    static var toggleModeShortcutTitle: String {
      string(
        "preferences-history.toggle-mode-shortcut-title",
        defaultValue: "Toggle Mode Shortcut",
        comment: "History settings title for toggle mode shortcut"
      )
    }
    static var toggleModeShortcutDescription: String {
      string(
        "preferences-history.toggle-mode-shortcut-description",
        defaultValue: "Toggle between floating and expanded history mode when the panel is active",
        comment: "History settings description for toggle mode shortcut"
      )
    }
    static var panelPositionTitle: String {
      string(
        "preferences-history.panel-position-title",
        defaultValue: "Panel Position",
        comment: "History settings title for panel position"
      )
    }
    static var panelPositionDescription: String {
      string(
        "preferences-history.panel-position-description",
        defaultValue: "Choose where the floating panel appears on screen",
        comment: "History settings description for panel position"
      )
    }
    static var pinPanel: String {
      string(
        "preferences-history.pin-panel",
        defaultValue: "Pin Panel (⌘P)",
        comment: "Tooltip for pinning the history floating panel"
      )
    }
    static var unpinPanel: String {
      string(
        "preferences-history.unpin-panel",
        defaultValue: "Unpin Panel (⌘P)",
        comment: "Tooltip for unpinning the history floating panel"
      )
    }
    static var displaySection: String {
      string(
        "preferences-history.display-section",
        defaultValue: "Display",
        comment: "History settings section title for display options"
      )
    }
    static var backgroundStyleTitle: String {
      string(
        "preferences-history.background-style-title",
        defaultValue: "Background Style",
        comment: "History settings title for choosing the History background style"
      )
    }
    static var backgroundStyleDescription: String {
      string(
        "preferences-history.background-style-description",
        defaultValue: "Applies to the History window and floating panel",
        comment: "History settings description for choosing the History background style"
      )
    }
    static var defaultFilterTitle: String {
      string(
        "preferences-history.default-filter-title",
        defaultValue: "Default Filter",
        comment: "History settings title for default filter"
      )
    }
    static var defaultFilterDescription: String {
      string(
        "preferences-history.default-filter-description",
        defaultValue: "Filter shown when opening the floating panel",
        comment: "History settings description for default filter"
      )
    }
    static var defaultFilterAll: String {
      string(
        "preferences-history.default-filter-all",
        defaultValue: "All",
        comment: "History settings default filter option for all capture types"
      )
    }
    static var defaultFilterScreenshots: String {
      string(
        "preferences-history.default-filter-screenshots",
        defaultValue: "Screenshots",
        comment: "History settings default filter option for screenshots"
      )
    }
    static var defaultFilterVideos: String {
      string(
        "preferences-history.default-filter-videos",
        defaultValue: "Videos",
        comment: "History settings default filter option for videos"
      )
    }
    static var defaultFilterGifs: String {
      string(
        "preferences-history.default-filter-gifs",
        defaultValue: "GIFs",
        comment: "History settings default filter option for GIFs"
      )
    }
    static var floatingSearchPlaceholder: String {
      string(
        "preferences-history.floating-search-placeholder",
        defaultValue: "Search captures",
        comment: "Placeholder for the search field in the floating history panel"
      )
    }
    static var searchByFilename: String {
      string(
        "preferences-history.search-by-filename",
        defaultValue: "Search by filename",
        comment: "Placeholder for the search field in the history window"
      )
    }
    static var collapsePanel: String {
      string(
        "preferences-history.collapse-panel",
        defaultValue: "Collapse",
        comment: "Tooltip for the button that collapses the expanded floating history panel"
      )
    }
    static var timeFilterAnyTime: String {
      string(
        "preferences-history.time-filter-any-time",
        defaultValue: "Any Time",
        comment: "Floating history time filter that shows captures from any date"
      )
    }
    static var emptyNoMatches: String {
      string(
        "preferences-history.empty-no-matches",
        defaultValue: "No matches found",
        comment: "History empty state title when a search has no results"
      )
    }
    static var emptyNoScreenshots: String {
      string(
        "preferences-history.empty-no-screenshots",
        defaultValue: "No screenshots yet",
        comment: "History empty state title when there are no screenshots"
      )
    }
    static var emptyNoVideos: String {
      string(
        "preferences-history.empty-no-videos",
        defaultValue: "No videos yet",
        comment: "History empty state title when there are no videos"
      )
    }
    static var emptyNoGifs: String {
      string(
        "preferences-history.empty-no-gifs",
        defaultValue: "No GIFs yet",
        comment: "History empty state title when there are no GIFs"
      )
    }
    static var emptyNoCaptures: String {
      string(
        "preferences-history.empty-no-captures",
        defaultValue: "No captures yet",
        comment: "History empty state title when there are no captures"
      )
    }
    static var emptySearchHint: String {
      string(
        "preferences-history.empty-search-hint",
        defaultValue: "Try a different search term.",
        comment: "History empty state hint when a search has no results"
      )
    }
    static var emptyHint: String {
      string(
        "preferences-history.empty-hint",
        defaultValue: "Take a screenshot or record your screen to see them here.",
        comment: "History empty state hint when there are no captures"
      )
    }
    static var maxItemsTitle: String {
      string(
        "preferences-history.max-items-title",
        defaultValue: "Max Displayed Items",
        comment: "History settings title for max displayed items"
      )
    }
    static var panelSizeTitle: String {
      string(
        "preferences-history.panel-size-title",
        defaultValue: "Panel Size",
        comment: "History settings title for floating panel size"
      )
    }
    static var panelSizeDescription: String {
      string(
        "preferences-history.panel-size-description",
        defaultValue: "Resize the floating panel and its preview cards",
        comment: "History settings description for floating panel size"
      )
    }
    static var panelSizeSmall: String {
      string(
        "preferences-history.panel-size-small",
        defaultValue: "S",
        comment: "History settings short label for the small end of the panel size slider"
      )
    }
    static var panelSizeLarge: String {
      string(
        "preferences-history.panel-size-large",
        defaultValue: "L",
        comment: "History settings short label for the large end of the panel size slider"
      )
    }
    static var maxItemsDescription: String {
      string(
        "preferences-history.max-items-description",
        defaultValue: "Maximum number of items shown in the floating panel",
        comment: "History settings description for max displayed items"
      )
    }
    static var retentionSection: String {
      string(
        "preferences-history.retention-section",
        defaultValue: "Retention",
        comment: "History settings section title for retention"
      )
    }
    static var retentionDaysTitle: String {
      string(
        "preferences-history.retention-days-title",
        defaultValue: "Auto-Clear After",
        comment: "History settings title for retention days"
      )
    }
    static func deleteAfterDays(_ days: Int) -> String {
      format(
        "preferences-history.delete-after-days",
        defaultValue: "Delete captures older than %d days",
        comment: "History settings description for retention days. %d is the number of days.",
        days
      )
    }

    static var keepForever: String {
      string(
        "preferences-history.keep-forever",
        defaultValue: "Keep captures forever",
        comment: "History settings description when retention is disabled"
      )
    }
    static var maxCountTitle: String {
      string(
        "preferences-history.max-count-title",
        defaultValue: "Max Stored Items",
        comment: "History settings title for max stored items"
      )
    }
    static var maxCountDescription: String {
      string(
        "preferences-history.max-count-description",
        defaultValue: "Maximum number of captures stored in history",
        comment: "History settings description for max stored items"
      )
    }
    static var storageSection: String {
      string(
        "preferences-history.storage-section",
        defaultValue: "Storage",
        comment: "History settings section title for storage"
      )
    }
    static var captureStorageTitle: String {
      string(
        "preferences-history.capture-storage-title",
        defaultValue: "Capture Storage",
        comment: "History settings title for local capture storage"
      )
    }
    static var openCaptureStorageButton: String {
      string(
        "preferences-history.open-capture-storage-button",
        defaultValue: "Open Folder",
        comment: "History settings button for opening local capture storage in Finder"
      )
    }
    static var clearHistoryTitle: String {
      string(
        "preferences-history.clear-history-title",
        defaultValue: "Clear All History",
        comment: "History settings title for clearing history"
      )
    }
    static var clearHistoryDescription: String {
      string(
        "preferences-history.clear-history-description",
        defaultValue: "Move all captures to Trash and clear History",
        comment: "History settings description for clearing history"
      )
    }
    static var clearHistoryButton: String {
      string(
        "preferences-history.clear-history-button",
        defaultValue: "Clear History",
        comment: "History settings button for clearing history"
      )
    }
    static var clearHistoryAlertTitle: String {
      string(
        "preferences-history.clear-history-alert-title",
        defaultValue: "Clear All History?",
        comment: "Alert title when clearing history"
      )
    }
    static var clearHistoryAlertMessage: String {
      string(
        "preferences-history.clear-history-alert-message",
        defaultValue: "This will move all capture files to Trash and remove them from History. This action cannot be undone in Rockshot.",
        comment: "Alert message when clearing history"
      )
    }
    static var clearHistoryConfirm: String {
      string(
        "preferences-history.clear-history-confirm",
        defaultValue: "Clear",
        comment: "Confirm button for clearing history"
      )
    }
    static func selectedCaptures(_ count: Int) -> String {
      format(
        "preferences-history.selected-captures",
        defaultValue: "%d selected",
        comment: "History browser selection count label. %d is the number of selected captures.",
        count
      )
    }

    static var selectAll: String {
      string(
        "preferences-history.select-all",
        defaultValue: "Select All",
        comment: "Button title for selecting all visible history captures"
      )
    }
    static var clearSelection: String {
      string(
        "preferences-history.clear-selection",
        defaultValue: "Clear",
        comment: "Button title for clearing selected history captures"
      )
    }
    static var deleteSelectedAlertTitle: String {
      string(
        "preferences-history.delete-selected-alert-title",
        defaultValue: "Delete Selected Captures?",
        comment: "Alert title when deleting selected capture history items"
      )
    }
    static func deleteSelectedAlertMessage(_ count: Int) -> String {
      format(
        "preferences-history.delete-selected-alert-message",
        defaultValue: "Move %d selected capture item(s) to Trash and remove them from History.",
        comment: "Alert message when deleting selected capture history items. %d is the number of selected captures.",
        count
      )
    }

    static func deletedCaptures(_ count: Int) -> String {
      format(
        "preferences-history.deleted-captures",
        defaultValue: "Deleted %d capture item(s)",
        comment: "Toast shown after deleting capture history items. %d is the number of deleted captures.",
        count
      )
    }

    static var uploadToCloud: String {
      string(
        "preferences-history.upload-to-cloud",
        defaultValue: "Upload to Cloud",
        comment: "Context menu title for uploading a capture history item to cloud storage"
      )
    }
    static var uploadingToCloud: String {
      string(
        "preferences-history.uploading-to-cloud",
        defaultValue: "Uploading to Cloud...",
        comment: "Loading label shown while a capture history item is uploading to cloud storage"
      )
    }
    static var uploadedToCloud: String {
      string(
        "preferences-history.uploaded-to-cloud",
        defaultValue: "Uploaded to Cloud",
        comment: "Success label shown after a capture history item has uploaded to cloud storage"
      )
    }
    static var uploadedToCloudAndCopiedLink: String {
      string(
        "preferences-history.uploaded-to-cloud-and-copied-link",
        defaultValue: "Uploaded to Cloud and copied link",
        comment: "Toast shown after a capture history item uploads to cloud and its public link is copied"
      )
    }
  }

  enum HistoryPanelPosition {
    static var topCenter: String {
      string(
        "history-panel-position.top-center",
        defaultValue: "Top Center",
        comment: "History panel position option"
      )
    }
    static var bottomCenter: String {
      string(
        "history-panel-position.bottom-center",
        defaultValue: "Bottom Center",
        comment: "History panel position option"
      )
    }
    static var center: String {
      string(
        "history-panel-position.center",
        defaultValue: "Center",
        comment: "History panel position option"
      )
    }
  }

  enum HistoryBackgroundStyle {
    static var hud: String {
      string(
        "history-background-style.hud",
        defaultValue: "HUD",
        comment: "History background style option"
      )
    }
    static var solid: String {
      string(
        "history-background-style.solid",
        defaultValue: "Solid",
        comment: "History background style option"
      )
    }
    static var glass: String {
      string(
        "history-background-style.glass",
        defaultValue: "Glass",
        comment: "History background style option"
      )
    }
    static var gradient: String {
      string(
        "history-background-style.gradient",
        defaultValue: "Gradient",
        comment: "History background style option"
      )
    }
  }

  enum WhatsNew {
    static var title: String {
      string(
        "whats-new.title",
        defaultValue: "What's new in Rockshot",
        comment: "Welcome screen title"
      )
    }
    static func desc(_ version: String) -> String {
      format(
        "whats-new.desc",
        defaultValue: "Discover the latest features in version %@.",
        comment: "Welcome screen description",
        version
      )
    }

    static var notarizationTitle: String {
      string(
        "whats-new.notarization.title",
        defaultValue: "Apple Notarization",
        comment: "Notarization feature title"
      )
    }
    static var notarizationDesc: String {
      string(
        "whats-new.notarization.desc",
        defaultValue: "Rockshot is now officially registered with the Apple Developer Program and certified by Apple, bypassing Gatekeeper's protections for a secure launch.",
        comment: "Notarization feature description"
      )
    }
  }
}

// MARK: - Annotate Auto Translate

extension L10n {
  nonisolated enum AnnotateTranslate {
    static var actionTitle: String {
      string("annotate.translate.action-title", defaultValue: "Auto Translate",
             comment: "Annotate action that detects text on the image and places a translation over it")
    }
    static var shortcutDescription: String {
      string("annotate.translate.shortcut-description",
             defaultValue: "Detect text on the image and place a translation over it",
             comment: "Shortcut settings description for Annotate Auto Translate")
    }
    static var reading: String {
      string("annotate.translate.reading", defaultValue: "Reading text…",
             comment: "Auto Translate status while text is being detected on the image")
    }
    static var cancelHint: String {
      string("annotate.translate.cancel-hint", defaultValue: "Esc to cancel",
             comment: "Hint under the Auto Translate status telling the user how to cancel")
    }
    static func success(_ count: Int, _ language: String) -> String {
      format("annotate.translate.success", defaultValue: "Translated %d blocks into %@",
             comment: "Auto Translate result: number of translated text blocks and the target language", count, language)
    }
    static var noText: String {
      string("annotate.translate.no-text", defaultValue: "No text to translate was found on this image.",
             comment: "Auto Translate found no translatable text")
    }
    static var imageUnavailable: String {
      string("annotate.translate.image-unavailable", defaultValue: "The image can’t be read for translation.",
             comment: "Auto Translate could not read the image")
    }
    static var alreadyInTarget: String {
      string("annotate.translate.already-in-target", defaultValue: "The text is already in the target language.",
             comment: "Auto Translate found that all text is already in the target language")
    }
    static var peekHint: String {
      string("annotate.translate.peek-hint", defaultValue: "Hold ⌥ to see the original",
             comment: "Hint telling the user to hold Option to temporarily hide translations")
    }
    static var showOriginal: String {
      string("annotate.translate.show-original", defaultValue: "Show Original",
             comment: "Press-and-hold button that temporarily hides translations")
    }
    static var includeInExport: String {
      string("annotate.translate.include-in-export", defaultValue: "Include Translations in Export",
             comment: "Toggle: whether translations are drawn into saved, copied and shared images")
    }
    static var notInExport: String {
      string("annotate.translate.not-in-export", defaultValue: "Not in export",
             comment: "Badge shown when translations are excluded from exported images")
    }
    static var removeTranslations: String {
      string("annotate.translate.remove", defaultValue: "Remove Translations",
             comment: "Menu item that removes all Auto Translate overlays")
    }
    static var engineApple: String {
      string("annotate.translate.engine-apple", defaultValue: "Apple Translation, on this Mac",
             comment: "Auto Translate menu: current engine is Apple Translation")
    }
    static func engineRemote(_ name: String) -> String {
      format("annotate.translate.engine-remote", defaultValue: "%@ (text is sent to this endpoint)",
             comment: "Auto Translate menu: current engine is a custom endpoint", name)
    }
    static var layoutNote: String {
      string("annotate.translate.layout-note",
             defaultValue: "Auto Translate in Annotate (⌘⇧T) uses these settings. It always finds text positions on this Mac, even when OCR uses a custom endpoint.",
             comment: "Settings note explaining how Annotate Auto Translate uses the translation settings")
    }
    static var translationTitle: String {
      string("annotate.translate.translation-title", defaultValue: "Translation",
             comment: "Quick properties group and editor title for a selected translation")
    }
    static var editTranslation: String {
      string("annotate.translate.edit", defaultValue: "Edit Translation",
             comment: "Button that opens the editor for the selected translation")
    }
    static var original: String {
      string("annotate.translate.original", defaultValue: "Original",
             comment: "Label above the source text in the translation editor")
    }
    static var fitText: String {
      string("annotate.translate.fit-text", defaultValue: "Fit Text",
             comment: "Button that re-fits the translation's text size to its box")
    }
    static var cover: String {
      string("annotate.translate.cover", defaultValue: "Cover",
             comment: "How the original text under a translation is hidden")
    }
    static var coverSolid: String {
      string("annotate.translate.cover-solid", defaultValue: "Solid", comment: "Cover style: flat color")
    }
    static var coverFrosted: String {
      string("annotate.translate.cover-frosted", defaultValue: "Frosted", comment: "Cover style: blurred background")
    }
    static var coverNone: String {
      string("annotate.translate.cover-none", defaultValue: "None", comment: "Cover style: no cover")
    }
    static var bold: String {
      string("annotate.translate.bold", defaultValue: "Bold", comment: "Toggle bold text for a translation")
    }
    static var smallerText: String {
      string("annotate.translate.smaller-text", defaultValue: "Smaller Text", comment: "Decrease a translation's text size")
    }
    static var largerText: String {
      string("annotate.translate.larger-text", defaultValue: "Larger Text", comment: "Increase a translation's text size")
    }
    static var translateWholeImage: String {
      string("annotate.translate.whole-image-action", defaultValue: "Translate Whole Image",
             comment: "Menu item: detect and translate all text on the image")
    }
    static var translateArea: String {
      string("annotate.translate.area-action", defaultValue: "Translate Area…",
             comment: "Menu item and shortcut name: drag over part of the image to translate only that text")
    }
    static var translateAreaDescription: String {
      string("annotate.translate.area-description",
             defaultValue: "Drag over part of the image to translate only the text there",
             comment: "Shortcut settings description for Annotate Translate Area")
    }
    static var cancelAreaSelection: String {
      string("annotate.translate.cancel-area", defaultValue: "Cancel Area Selection",
             comment: "Menu item that leaves Translate Area without translating")
    }
    static func areaHint(_ language: String) -> String {
      format("annotate.translate.area-hint", defaultValue: "Drag over the text to translate into %@",
             comment: "Hint shown while waiting for the user to drag the area to translate; argument is the target language", language)
    }
    static var wholeImage: String {
      string("annotate.translate.whole-image", defaultValue: "Whole Image",
             comment: "Button in the Translate Area hint that translates the whole image instead")
    }
    static var aiTools: String {
      string("annotate.ai.tools", defaultValue: "AI Tools",
             comment: "Floating dock at the bottom of the Annotate canvas that holds AI actions such as Auto Translate")
    }
    static var dockTranslate: String {
      string("annotate.translate.dock-translate", defaultValue: "Translate",
             comment: "Short AI dock button: translate all text on the image")
    }
    static var dockArea: String {
      string("annotate.translate.dock-area", defaultValue: "Area",
             comment: "Short AI dock button: drag over part of the image to translate only that text")
    }
    static var options: String {
      string("annotate.translate.options", defaultValue: "Translation Options",
             comment: "AI dock menu button with translation engine, settings, export and removal options")
    }
    static var textColor: String {
      string("annotate.translate.text-color", defaultValue: "Text", comment: "Color of the translated text")
    }
    static var coverColor: String {
      string("annotate.translate.cover-color", defaultValue: "Cover", comment: "Color of the cover behind a translation")
    }
  }

  /// Video Editor AI prompt. Shares button words (Send, Stop, Back…) with `AnnotateAI`.
  nonisolated enum VideoEditorAI {
    static var askHelp: String {
      string("video-editor.ai.ask-help", defaultValue: "Ask AI", comment: "Tooltip and shortcut name for the Video Editor AI prompt")
    }
    static var shortcutDescription: String {
      string("video-editor.ai.shortcut-description", defaultValue: "Open the AI prompt to edit the timeline by describing the change.", comment: "Settings → Shortcuts description for the Video Editor AI prompt shortcut")
    }
    static var placeholder: String {
      string("video-editor.ai.placeholder", defaultValue: "Describe how to edit the video…", comment: "Placeholder of the Video Editor AI prompt field")
    }
    static var notConfigured: String {
      string("video-editor.ai.not-configured", defaultValue: "Turn on Apple Intelligence, or pick an endpoint or agent CLI, to edit videos with AI", comment: "Shown when no AI provider can edit videos")
    }
    static var busy: String {
      string("video-editor.ai.busy", defaultValue: "Wait until the video finishes loading or exporting", comment: "Shown when the Video Editor AI prompt is sent while the editor is busy")
    }
    static var statusReading: String {
      string("video-editor.ai.status-reading", defaultValue: "Reading the timeline…", comment: "AI working status")
    }
    static var statusCut: String {
      string("video-editor.ai.status-cut", defaultValue: "Cutting…", comment: "AI working status")
    }
    static var statusTrim: String {
      string("video-editor.ai.status-trim", defaultValue: "Trimming a clip…", comment: "AI working status")
    }
    static var statusSplit: String {
      string("video-editor.ai.status-split", defaultValue: "Splitting…", comment: "AI working status")
    }
    static var statusMove: String {
      string("video-editor.ai.status-move", defaultValue: "Moving a clip…", comment: "AI working status")
    }
    static var statusDelete: String {
      string("video-editor.ai.status-delete", defaultValue: "Removing a clip…", comment: "AI working status")
    }
    static var statusZoom: String {
      string("video-editor.ai.status-zoom", defaultValue: "Adding a zoom…", comment: "AI working status")
    }
    static var statusEditZoom: String {
      string("video-editor.ai.status-edit-zoom", defaultValue: "Adjusting zooms…", comment: "AI working status")
    }
    static var statusSpeed: String {
      string("video-editor.ai.status-speed", defaultValue: "Changing speed…", comment: "AI working status")
    }
    static var statusBackground: String {
      string("video-editor.ai.status-background", defaultValue: "Styling the frame…", comment: "AI working status")
    }
    static var statusAudio: String {
      string("video-editor.ai.status-audio", defaultValue: "Adjusting audio…", comment: "AI working status")
    }
    static var statusAnalyzing: String {
      string("video-editor.ai.status-analyzing", defaultValue: "Listening to the recording…", comment: "AI working status while the audio and cursor are analyzed")
    }
    static var statusSilences: String {
      string("video-editor.ai.status-silences", defaultValue: "Cutting silences…", comment: "AI working status")
    }
    static var statusIdle: String {
      string("video-editor.ai.status-idle", defaultValue: "Speeding up idle parts…", comment: "AI working status")
    }
    static var statusAutoZoom: String {
      string("video-editor.ai.status-auto-zoom", defaultValue: "Zooming on activity…", comment: "AI working status")
    }
    static var statusLooking: String {
      string("video-editor.ai.status-looking", defaultValue: "Looking at the video…", comment: "AI working status while it reads a video frame")
    }
    static var statusFinding: String {
      string("video-editor.ai.status-finding", defaultValue: "Reading the screen…", comment: "AI working status while it searches the video for text on screen")
    }
    static var statusTranscribing: String {
      string("video-editor.ai.status-transcribing", defaultValue: "Transcribing…", comment: "AI working status while speech is transcribed on this Mac")
    }
    static var statusCursor: String {
      string("video-editor.ai.status-cursor", defaultValue: "Styling the cursor…", comment: "AI working status while the cursor layer is styled")
    }
    static var statusCamera: String {
      string("video-editor.ai.status-camera", defaultValue: "Adjusting the camera…", comment: "AI working status while the camera layer is adjusted")
    }
    static var statusCaptions: String {
      string("video-editor.ai.status-captions", defaultValue: "Writing captions…", comment: "AI working status while captions are generated from speech")
    }
    static var statusEditCaption: String {
      string("video-editor.ai.status-edit-caption", defaultValue: "Editing captions…", comment: "AI working status while a caption is edited")
    }
    static var suggestionSilences: String {
      string("video-editor.ai.suggestion-silences", defaultValue: "Remove silences", comment: "Quick action chip above the Video Editor AI prompt")
    }
    static var suggestionIdle: String {
      string("video-editor.ai.suggestion-idle", defaultValue: "Speed up idle parts", comment: "Quick action chip above the Video Editor AI prompt")
    }
    static var suggestionAutoZoom: String {
      string("video-editor.ai.suggestion-auto-zoom", defaultValue: "Zoom on activity", comment: "Quick action chip above the Video Editor AI prompt")
    }
    static func removedSilences(_ count: Int, _ seconds: String) -> String {
      format("video-editor.ai.removed-silences", defaultValue: "Removed %lld silences (%@ s)", comment: "Result of the Remove silences quick action. %lld = number of cuts, %@ = seconds removed", count, seconds)
    }
    static var noSilences: String {
      string("video-editor.ai.no-silences", defaultValue: "No pauses long enough to cut", comment: "Result of the Remove silences quick action when nothing was cut")
    }
    static func spedUpIdle(_ count: Int) -> String {
      format("video-editor.ai.sped-up-idle", defaultValue: "Sped up %lld idle parts", comment: "Result of the Speed up idle parts quick action. %lld = number of speed blocks added", count)
    }
    static var noIdle: String {
      string("video-editor.ai.no-idle", defaultValue: "No idle parts found", comment: "Result of the Speed up idle parts quick action when nothing changed")
    }
    static func addedZooms(_ count: Int) -> String {
      format("video-editor.ai.added-zooms", defaultValue: "Added %lld zooms on activity", comment: "Result of the Zoom on activity quick action. %lld = number of zooms added", count)
    }
    static var noActivity: String {
      string("video-editor.ai.no-activity", defaultValue: "No focused activity to zoom on", comment: "Result of the Zoom on activity quick action when nothing changed")
    }
    static var suggestionClickZoom: String {
      string("video-editor.ai.suggestion-click-zoom", defaultValue: "Zoom on clicks", comment: "Quick action chip above the Video Editor AI prompt")
    }
    static var suggestionCaptions: String {
      string("video-editor.ai.suggestion-captions", defaultValue: "Add captions", comment: "Quick action chip above the Video Editor AI prompt")
    }
    static func addedClickZooms(_ count: Int) -> String {
      format("video-editor.ai.added-click-zooms", defaultValue: "Added %lld zooms on clicks", comment: "Result of the Zoom on clicks quick action. %lld = number of zooms added", count)
    }
    static var noClicks: String {
      string("video-editor.ai.no-clicks", defaultValue: "No clicks to zoom on", comment: "Result of the Zoom on clicks quick action when nothing changed")
    }
    static var statusTranslateCaptions: String {
      string("video-editor.ai.status-translate-captions", defaultValue: "Translating captions…", comment: "AI working status while captions are translated")
    }
    static var panelTitle: String {
      string("video-editor.ai.panel-title", defaultValue: "AI Assistant", comment: "Title of the Video Editor AI side panel")
    }
    static var settingsSection: String {
      string("video-editor.ai.settings-section", defaultValue: "Video Editor", comment: "Settings › AI section title for Video Editor options")
    }
    static var layoutTitle: String {
      string("video-editor.ai.layout-title", defaultValue: "Assistant layout", comment: "Settings › AI row title: where the Video Editor AI assistant shows")
    }
    static var layoutDescription: String {
      string("video-editor.ai.layout-description", defaultValue: "Sidebar keeps the whole conversation and each edit beside the editor. Dock is a compact prompt floating over the player.", comment: "Settings › AI row description for the Video Editor AI layout")
    }
    static var layoutSidebar: String {
      string("video-editor.ai.layout-sidebar", defaultValue: "Sidebar", comment: "Video Editor AI layout option: right side panel")
    }
    static var layoutDock: String {
      string("video-editor.ai.layout-dock", defaultValue: "Floating dock", comment: "Video Editor AI layout option: floating prompt over the player")
    }
    static var togglePanelHelp: String {
      string("video-editor.ai.toggle-panel-help", defaultValue: "AI Assistant", comment: "Tooltip of the toolbar button that shows or hides the Video Editor AI panel")
    }
    static var emptyTitle: String {
      string("video-editor.ai.empty-title", defaultValue: "Edit by describing it", comment: "Empty state title of the Video Editor AI panel")
    }
    static var emptySubtitle: String {
      string("video-editor.ai.empty-subtitle", defaultValue: "Cut, zoom, speed up or restyle the video. Every change is listed here and can be undone in one step.", comment: "Empty state subtitle of the Video Editor AI panel")
    }
    static var quickActionsHeader: String {
      string("video-editor.ai.quick-actions-header", defaultValue: "One-click edits", comment: "Header above quick actions in the Video Editor AI panel")
    }
    static var examplesHeader: String {
      string("video-editor.ai.examples-header", defaultValue: "Try asking", comment: "Header above example prompts in the Video Editor AI panel")
    }
    static var exampleCut: String {
      string("video-editor.ai.example-cut", defaultValue: "Cut the first 5 seconds", comment: "Example prompt in the Video Editor AI panel")
    }
    static var exampleZoom: String {
      string("video-editor.ai.example-zoom", defaultValue: "Zoom in on the cursor at 0:12", comment: "Example prompt in the Video Editor AI panel")
    }
    static var exampleSpeed: String {
      string("video-editor.ai.example-speed", defaultValue: "Speed up 0:30 to 1:00 to 4×", comment: "Example prompt in the Video Editor AI panel")
    }
    static var exampleBackground: String {
      string("video-editor.ai.example-background", defaultValue: "Add a gradient background with rounded corners", comment: "Example prompt in the Video Editor AI panel")
    }
    static var newConversation: String {
      string("video-editor.ai.new-conversation", defaultValue: "New conversation", comment: "Video Editor AI panel button that clears the conversation")
    }
    static var you: String {
      string("video-editor.ai.you", defaultValue: "You", comment: "Accessibility label of the user's message in the Video Editor AI panel")
    }
    static var undone: String {
      string("video-editor.ai.undone", defaultValue: "Undone", comment: "Label on an AI reply whose changes were undone")
    }
    static var jumpHelp: String {
      string("video-editor.ai.jump-help", defaultValue: "Move the playhead here", comment: "Tooltip of an edit step in the Video Editor AI panel")
    }
    static var stepAll: String {
      string("video-editor.ai.step-all", defaultValue: "all", comment: "Used in AI edit steps for every zoom or speed block, e.g. 'Removed zooms all'")
    }
    static func stepCut(_ start: String, _ end: String) -> String {
      format("video-editor.ai.step-cut", defaultValue: "Cut %@ – %@", comment: "AI edit step. %@ = start and end time", start, end)
    }
    static func stepTrim(_ clip: String) -> String {
      format("video-editor.ai.step-trim", defaultValue: "Trimmed clip %@", comment: "AI edit step. %@ = clip id like C1", clip)
    }
    static func stepSplit(_ time: String) -> String {
      format("video-editor.ai.step-split", defaultValue: "Split at %@", comment: "AI edit step. %@ = time", time)
    }
    static func stepMove(_ clip: String, _ position: Int) -> String {
      format("video-editor.ai.step-move", defaultValue: "Moved clip %@ to position %lld", comment: "AI edit step. %@ = clip id, %lld = new position", clip, position)
    }
    static func stepDeleteClip(_ clip: String) -> String {
      format("video-editor.ai.step-delete-clip", defaultValue: "Removed clip %@", comment: "AI edit step. %@ = clip id", clip)
    }
    static func stepZoom(_ level: String, _ time: String) -> String {
      format("video-editor.ai.step-zoom", defaultValue: "Zoom %@× at %@", comment: "AI edit step. First %@ = zoom factor, second = time", level, time)
    }
    static func stepEditZoom(_ id: String) -> String {
      format("video-editor.ai.step-edit-zoom", defaultValue: "Adjusted zoom %@", comment: "AI edit step. %@ = zoom id like Z1", id)
    }
    static func stepRemoveZoom(_ ids: String) -> String {
      format("video-editor.ai.step-remove-zoom", defaultValue: "Removed zoom %@", comment: "AI edit step. %@ = zoom ids", ids)
    }
    static func stepSpeed(_ rate: String) -> String {
      format("video-editor.ai.step-speed", defaultValue: "Speed %@×", comment: "AI edit step. %@ = playback rate", rate)
    }
    static func stepEditSpeed(_ id: String) -> String {
      format("video-editor.ai.step-edit-speed", defaultValue: "Adjusted speed %@", comment: "AI edit step. %@ = speed block id like S1", id)
    }
    static func stepRemoveSpeed(_ ids: String) -> String {
      format("video-editor.ai.step-remove-speed", defaultValue: "Removed speed %@", comment: "AI edit step. %@ = speed block ids", ids)
    }
    static var stepBackground: String {
      string("video-editor.ai.step-background", defaultValue: "Changed the background", comment: "AI edit step")
    }
    static var stepCursor: String {
      string("video-editor.ai.step-cursor", defaultValue: "Changed the cursor", comment: "AI edit step")
    }
    static var stepCamera: String {
      string("video-editor.ai.step-camera", defaultValue: "Changed the camera", comment: "AI edit step")
    }
    static func stepCaptions(_ count: Int) -> String {
      format("video-editor.ai.step-captions", defaultValue: "Added captions (%lld)", comment: "AI edit step. %lld = number of captions created", count)
    }
    static var stepEditCaption: String {
      string("video-editor.ai.step-edit-caption", defaultValue: "Edited captions", comment: "AI edit step")
    }
    static var stepAddCaption: String {
      string("video-editor.ai.step-add-caption", defaultValue: "Added a caption", comment: "AI edit step")
    }
    static func stepRemoveCaptions(_ count: Int) -> String {
      format("video-editor.ai.step-remove-captions", defaultValue: "Removed captions (%lld)", comment: "AI edit step. %lld = number of captions removed", count)
    }
    static func stepFixCaptions(_ count: Int) -> String {
      format("video-editor.ai.step-fix-captions", defaultValue: "Fixed captions (%lld)", comment: "AI edit step: words replaced across captions. %lld = number of captions changed", count)
    }
    static func stepTranslateCaptions(_ language: String) -> String {
      format("video-editor.ai.step-translate-captions", defaultValue: "Translated captions to %@", comment: "AI edit step. %@ = target language name", language)
    }
    static var stepMuted: String {
      string("video-editor.ai.step-muted", defaultValue: "Muted the audio", comment: "AI edit step")
    }
    static var stepAudio: String {
      string("video-editor.ai.step-audio", defaultValue: "Changed the volume", comment: "AI edit step")
    }
    static func consentTitle(_ name: String) -> String {
      format("video-editor.ai.consent-title", defaultValue: "Send this video’s timeline to %@?", comment: "Alert title before the first Video Editor AI prompt goes to an off-device provider. %@ is the provider name", name)
    }
    static func consentMessage(_ host: String) -> String {
      format("video-editor.ai.consent-message", defaultValue: "To answer, the video’s timeline (clips, zooms, speeds, frame and audio settings), text read off the screen, what is said (transcribed on this Mac) and, when sending images is on, video frames are sent to %@. Rockshot asks once for each provider.", comment: "Alert message before the first Video Editor AI prompt goes to an off-device provider. %@ is the server host", host)
    }
    static func consentMessageCLI(_ name: String) -> String {
      format("video-editor.ai.consent-message-cli", defaultValue: "%@ gets the video’s timeline (clips, zooms, speeds, frame and audio settings), text read off the screen, what is said (transcribed on this Mac) and, when sending images is on, video frames, and sends them to its model provider. It may also load your own MCP servers, hooks and instructions. Rockshot asks once for each provider.", comment: "Alert message before the first Video Editor AI prompt goes to an agent CLI. %@ is the CLI name", name)
    }
  }

  nonisolated enum AnnotateAI {
    static var ask: String {
      string("annotate.ai.ask", defaultValue: "Ask", comment: "Annotate AI dock: button that opens the natural-language prompt")
    }
    static var askHelp: String {
      string("annotate.ai.ask-help", defaultValue: "Ask AI", comment: "Tooltip and shortcut name for the Annotate AI prompt")
    }
    static var shortcutDescription: String {
      string("annotate.ai.shortcut-description", defaultValue: "Describe what to annotate and let AI add it", comment: "Shortcut settings description for the Annotate AI prompt")
    }
    static var placeholder: String {
      string("annotate.ai.placeholder", defaultValue: "Describe what to annotate…", comment: "Placeholder of the Annotate AI prompt field")
    }
    static var followUpPlaceholder: String {
      string("annotate.ai.follow-up-placeholder", defaultValue: "Ask a follow-up…", comment: "Placeholder of the AI prompt field after a first request")
    }
    static var back: String {
      string("annotate.ai.back", defaultValue: "Back", comment: "Button that leaves the AI prompt and returns to the AI tools")
    }
    static var send: String {
      string("annotate.ai.send", defaultValue: "Send", comment: "Button that sends the AI prompt")
    }
    static var stop: String {
      string("annotate.ai.stop", defaultValue: "Stop", comment: "Button that stops the running AI request")
    }
    static var newConversation: String {
      string("annotate.ai.new-conversation", defaultValue: "New Conversation", comment: "Menu item that forgets earlier AI prompts in this window")
    }
    static var settings: String {
      string("annotate.ai.settings", defaultValue: "AI Settings…", comment: "Menu item that opens AI settings")
    }
    static var notConfigured: String {
      string("annotate.ai.not-configured", defaultValue: "AI isn’t set up yet", comment: "Shown when no AI provider is available for the Annotate prompt")
    }
    static var failed: String {
      string("annotate.ai.failed", defaultValue: "The AI request didn’t finish", comment: "Generic error when an AI request fails")
    }
    static var appleRefused: String {
      string("annotate.ai.apple-refused", defaultValue: "Apple Intelligence can’t help with this request", comment: "Apple Intelligence declined to answer for safety reasons")
    }
    static var appleUnsupportedLanguage: String {
      string("annotate.ai.apple-unsupported-language", defaultValue: "Apple Intelligence doesn’t support this language yet", comment: "Apple Intelligence does not support the prompt's language")
    }
    static var appleUnavailable: String {
      string("annotate.ai.apple-unavailable", defaultValue: "Apple Intelligence isn’t ready yet. Check System Settings › Apple Intelligence & Siri", comment: "Apple Intelligence model is not ready (downloading or disabled)")
    }
    static var appleBusy: String {
      string("annotate.ai.apple-busy", defaultValue: "Apple Intelligence is busy. Try again in a moment", comment: "Apple Intelligence is rate limited or busy")
    }
    static var appleTooLong: String {
      string("annotate.ai.apple-too-long", defaultValue: "Too much to handle on-device. Try a shorter request", comment: "The prompt plus screenshot did not fit the on-device model's context")
    }
    static var stopped: String {
      string("annotate.ai.stopped", defaultValue: "Stopped", comment: "Result after the user stopped an AI request")
    }
    static var noChanges: String {
      string("annotate.ai.no-changes", defaultValue: "No changes", comment: "AI request finished without changing anything")
    }
    static func changes(_ count: Int) -> String {
      format("annotate.ai.changes", defaultValue: "Changes: %lld", comment: "Number of changes an AI request made", count)
    }
    static func selected(_ count: Int) -> String {
      format("annotate.ai.selected", defaultValue: "Selected: %lld", comment: "Chip in the AI prompt: number of selected annotations the prompt applies to", count)
    }
    static var clearSelection: String {
      string("annotate.ai.clear-selection", defaultValue: "Clear Selection", comment: "Removes the selection chip from the AI prompt")
    }
    static var statusReading: String {
      string("annotate.ai.status-reading", defaultValue: "Reading the screenshot…", comment: "AI working status")
    }
    static var statusThinking: String {
      string("annotate.ai.status-thinking", defaultValue: "Thinking…", comment: "AI working status")
    }
    static var statusFindingText: String {
      string("annotate.ai.status-finding-text", defaultValue: "Looking for text…", comment: "AI working status")
    }
    static var statusBox: String {
      string("annotate.ai.status-box", defaultValue: "Drawing a box…", comment: "AI working status")
    }
    static var statusOval: String {
      string("annotate.ai.status-oval", defaultValue: "Circling…", comment: "AI working status")
    }
    static var statusArrow: String {
      string("annotate.ai.status-arrow", defaultValue: "Adding an arrow…", comment: "AI working status")
    }
    static var statusLine: String {
      string("annotate.ai.status-line", defaultValue: "Drawing a line…", comment: "AI working status")
    }
    static var statusText: String {
      string("annotate.ai.status-text", defaultValue: "Writing a note…", comment: "AI working status")
    }
    static var statusHighlight: String {
      string("annotate.ai.status-highlight", defaultValue: "Highlighting…", comment: "AI working status")
    }
    static var statusBlur: String {
      string("annotate.ai.status-blur", defaultValue: "Blurring…", comment: "AI working status")
    }
    static var statusSpotlight: String {
      string("annotate.ai.status-spotlight", defaultValue: "Adding a spotlight…", comment: "AI working status")
    }
    static var statusCounter: String {
      string("annotate.ai.status-counter", defaultValue: "Numbering steps…", comment: "AI working status")
    }
    static var statusWatermark: String {
      string("annotate.ai.status-watermark", defaultValue: "Adding a watermark…", comment: "AI working status")
    }
    static var statusEdit: String {
      string("annotate.ai.status-edit", defaultValue: "Editing annotations…", comment: "AI working status")
    }
    static var statusDelete: String {
      string("annotate.ai.status-delete", defaultValue: "Removing annotations…", comment: "AI working status")
    }
    static var statusArrange: String {
      string("annotate.ai.status-arrange", defaultValue: "Arranging layers…", comment: "AI working status")
    }
    static var statusCanvas: String {
      string("annotate.ai.status-canvas", defaultValue: "Styling the canvas…", comment: "AI working status")
    }
    static func statusStarting(_ name: String) -> String {
      format("annotate.ai.status-starting", defaultValue: "Starting %@…", comment: "AI working status while an agent CLI starts. %@ is the CLI name (Claude Code, Codex, OpenCode)", name)
    }
    static func cliNotInstalled(_ name: String) -> String {
      format("annotate.ai.cli-not-installed", defaultValue: "%@ isn’t installed. Install it or pick another provider", comment: "Agent CLI not found on this Mac. %@ is the CLI name", name)
    }
    static var cliHelperMissing: String {
      string("annotate.ai.cli-helper-missing", defaultValue: "Rockshot’s command line helper is missing. Reinstall Rockshot", comment: "Rockshot's embedded rockshot command line helper is missing from the app bundle")
    }
    static func cliConnectionFailed(_ name: String) -> String {
      format("annotate.ai.cli-connection-failed", defaultValue: "Couldn’t open the connection %@ needs", comment: "Rockshot could not open the local connection the agent CLI needs. %@ is the CLI name", name)
    }
    static func cliFailed(_ name: String, _ detail: String) -> String {
      format("annotate.ai.cli-failed", defaultValue: "%1$@: %2$@", comment: "Agent CLI failed. %1$@ is the CLI name, %2$@ is its error message", name, detail)
    }
    static func cliTimedOut(_ name: String) -> String {
      format("annotate.ai.cli-timed-out", defaultValue: "%@ took too long and was stopped", comment: "Agent CLI did not finish in time. %@ is the CLI name", name)
    }
    static func statusContacting(_ name: String) -> String {
      format("annotate.ai.status-contacting", defaultValue: "Asking %@…", comment: "AI working status while waiting for a custom endpoint. %@ is the endpoint name", name)
    }
    static var invalidReply: String {
      string("annotate.ai.invalid-reply", defaultValue: "The model’s answer couldn’t be read. Try again or choose another model", comment: "A custom AI endpoint answered with something Rockshot can't use")
    }
    static var automatic: String {
      string("annotate.ai.automatic", defaultValue: "Automatic", comment: "AI provider menu: let Rockshot pick the on-device provider")
    }
    static func consentTitle(_ name: String) -> String {
      format("annotate.ai.consent-title", defaultValue: "Send this screenshot to %@?", comment: "Alert title before the first AI prompt goes to an off-device provider. %@ is the provider name", name)
    }
    static func consentMessage(_ host: String) -> String {
      format("annotate.ai.consent-message", defaultValue: "To answer, the screenshot and the text recognized in it are sent to %@. Rockshot asks once for each provider.", comment: "Alert message before the first AI prompt goes to an off-device provider. %@ is the server host", host)
    }
    static var consentSend: String {
      string("annotate.ai.consent-send", defaultValue: "Send", comment: "Alert button that allows sending the screenshot to an AI provider")
    }
    static func consentMessageCLI(_ name: String) -> String {
      format("annotate.ai.consent-message-cli", defaultValue: "%@ gets the screenshot and the text recognized in it, and sends them to its model provider. It may also load your own MCP servers, hooks and instructions. Rockshot asks once for each provider.", comment: "Alert message before the first AI prompt goes to an agent CLI. %@ is the CLI name (Claude Code, Codex, OpenCode)", name)
    }
    static var settingsHeroSubtitle: String {
      string("annotate.ai.settings-hero-subtitle", defaultValue: "Choose who answers Ask in Annotate: Apple Intelligence on this Mac, your own endpoint, or an agent CLI.", comment: "Settings › AI page subtitle")
    }
    static var settingsProviderSection: String {
      string("annotate.ai.settings-provider-section", defaultValue: "Provider", comment: "Settings › AI section title")
    }
    static var settingsProviderTitle: String {
      string("annotate.ai.settings-provider-title", defaultValue: "Ask AI with", comment: "Settings › AI row title: which provider answers the Annotate AI prompt")
    }
    static var settingsProviderDescription: String {
      string("annotate.ai.settings-provider-description", defaultValue: "Automatic uses Apple Intelligence when it’s ready. Endpoints and agent CLIs are never picked for you, since they send the screenshot off this Mac.", comment: "Settings › AI provider row description")
    }
    static var settingsAppleSection: String {
      string("annotate.ai.settings-apple-section", defaultValue: "Apple Intelligence", comment: "Settings › AI section title (product name)")
    }
    static var settingsAppleStatusTitle: String {
      string("annotate.ai.settings-apple-status-title", defaultValue: "On-device model", comment: "Settings › AI row title: status of the Apple Intelligence model")
    }
    static var settingsAppleAvailable: String {
      string("annotate.ai.settings-apple-available", defaultValue: "Ready on this Mac", comment: "Apple Intelligence status in Settings")
    }
    static var settingsAppleUnsupportedOS: String {
      string("annotate.ai.settings-apple-unsupported-os", defaultValue: "Requires macOS 26 or later", comment: "Apple Intelligence status in Settings")
    }
    static var settingsAppleNotEligible: String {
      string("annotate.ai.settings-apple-not-eligible", defaultValue: "This Mac doesn’t support Apple Intelligence", comment: "Apple Intelligence status in Settings")
    }
    static var settingsAppleNotEnabled: String {
      string("annotate.ai.settings-apple-not-enabled", defaultValue: "Turned off in System Settings", comment: "Apple Intelligence status in Settings")
    }
    static var settingsAppleNotReady: String {
      string("annotate.ai.settings-apple-not-ready", defaultValue: "Still downloading or not ready yet", comment: "Apple Intelligence status in Settings")
    }
    static var settingsOpenSystemSettings: String {
      string("annotate.ai.settings-open-system-settings", defaultValue: "Open System Settings…", comment: "Button that opens System Settings › Apple Intelligence & Siri")
    }
    static var settingsEndpointsSection: String {
      string("annotate.ai.settings-endpoints-section", defaultValue: "Custom Endpoints", comment: "Settings › AI section title: OpenAI-compatible endpoints")
    }
    static var settingsEndpointsFooter: String {
      string("annotate.ai.settings-endpoints-footer", defaultValue: "OpenAI-compatible endpoints, shared with OCR and Translate. Test checks whether the model can call tools and read images; Rockshot also learns this while you use it.", comment: "Settings › AI endpoints section footer")
    }
    static var settingsEndpointsEmpty: String {
      string("annotate.ai.settings-endpoints-empty", defaultValue: "No custom endpoints yet", comment: "Settings › AI: the endpoint list is empty")
    }
    static var settingsManageEndpoints: String {
      string("annotate.ai.settings-manage-endpoints", defaultValue: "Manage Endpoints…", comment: "Button that opens the shared custom endpoint list (Capture › OCR)")
    }
    static var settingsTest: String {
      string("annotate.ai.settings-test", defaultValue: "Test", comment: "Button that checks what a custom AI endpoint supports")
    }
    static var settingsTesting: String {
      string("annotate.ai.settings-testing", defaultValue: "Testing…", comment: "Shown while a custom AI endpoint is being tested")
    }
    static var settingsCapabilityTools: String {
      string("annotate.ai.settings-capability-tools", defaultValue: "Tools", comment: "Badge: the endpoint's model can call tools (function calling)")
    }
    static var settingsCapabilityVision: String {
      string("annotate.ai.settings-capability-vision", defaultValue: "Vision", comment: "Badge: the endpoint's model accepts images")
    }
    static var settingsCapabilitySupported: String {
      string("annotate.ai.settings-capability-supported", defaultValue: "Supported", comment: "Tooltip of a capability badge")
    }
    static var settingsCapabilityUnsupported: String {
      string("annotate.ai.settings-capability-unsupported", defaultValue: "Not supported", comment: "Tooltip of a capability badge")
    }
    static var settingsCapabilityUnknown: String {
      string("annotate.ai.settings-capability-unknown", defaultValue: "Not checked yet", comment: "Tooltip of a capability badge")
    }
    static var settingsCLISection: String {
      string("annotate.ai.settings-cli-section", defaultValue: "Agent CLIs", comment: "Settings › AI section title: Claude Code, Codex, OpenCode on this Mac")
    }
    static var settingsCLIFooter: String {
      string("annotate.ai.settings-cli-footer", defaultValue: "Rockshot runs the CLI in the background and gives it only Rockshot’s annotation tools. Sign-in, model and usage belong to the CLI.", comment: "Settings › AI agent CLI section footer")
    }
    static var settingsCLIWarning: String {
      string("annotate.ai.settings-cli-warning", defaultValue: "Agent CLIs may still load your own MCP servers, hooks and instructions. Text in a screenshot could steer the model toward them, so only use a CLI you trust with your screenshots.", comment: "Settings › AI warning about agent CLIs")
    }
    static var settingsRefresh: String {
      string("annotate.ai.settings-refresh", defaultValue: "Refresh", comment: "Button that looks for agent CLIs again")
    }
    static var settingsCLINotFound: String {
      string("annotate.ai.settings-cli-not-found", defaultValue: "Not found", comment: "Agent CLI status: not installed")
    }
    static var settingsCLIModelTitle: String {
      string("annotate.ai.settings-cli-model-title", defaultValue: "Model", comment: "Settings › AI agent CLI row: model override")
    }
    static var settingsCLIModelDescription: String {
      string("annotate.ai.settings-cli-model-description", defaultValue: "Pick a model the CLI offers, or keep the CLI’s own default.", comment: "Settings › AI agent CLI model override description")
    }
    static var settingsCLIModelPlaceholder: String {
      string("annotate.ai.settings-cli-model-placeholder", defaultValue: "Default", comment: "Placeholder of the agent CLI model field")
    }
    static var settingsCLIModelPickerDescription: String {
      string("annotate.ai.settings-cli-model-picker-description", defaultValue: "Models this CLI can use. CLI default follows its own settings.", comment: "Settings › AI agent CLI model picker description")
    }
    static var settingsCLILocationDescription: String {
      string("annotate.ai.settings-cli-location-description", defaultValue: "Found in your shell’s PATH unless you choose a file.", comment: "Settings › AI agent CLI location row description")
    }
    static var settingsCLIModelDefault: String {
      string("annotate.ai.settings-cli-model-default", defaultValue: "CLI default", comment: "Agent CLI model picker: use the CLI's own model")
    }
    static var settingsCLIModelCustom: String {
      string("annotate.ai.settings-cli-model-custom", defaultValue: "Custom…", comment: "Agent CLI model picker: type a model id")
    }
    static var settingsCLIModelLoading: String {
      string("annotate.ai.settings-cli-model-loading", defaultValue: "Loading models…", comment: "Agent CLI model picker while the list loads")
    }
    static var settingsCLIModelNone: String {
      string("annotate.ai.settings-cli-model-none", defaultValue: "No models found", comment: "Agent CLI model picker: the CLI listed no models")
    }
    static var settingsCLIModelCustomPlaceholder: String {
      string("annotate.ai.settings-cli-model-custom-placeholder", defaultValue: "Model id, e.g. provider/model", comment: "Placeholder of the custom agent CLI model field")
    }
    static var settingsCLIEffortTitle: String {
      string("annotate.ai.settings-cli-effort-title", defaultValue: "Reasoning effort", comment: "Settings › AI agent CLI row: reasoning effort")
    }
    static var settingsCLIEffortDescription: String {
      string("annotate.ai.settings-cli-effort-description", defaultValue: "Higher effort handles complex edits better, but replies slower.", comment: "Settings › AI agent CLI reasoning effort description")
    }
    static var settingsCLIEffortNeedsModel: String {
      string("annotate.ai.settings-cli-effort-needs-model", defaultValue: "Pick a model to set its effort.", comment: "OpenCode effort needs an explicit model")
    }
    static func settingsCLIEffortLevel(_ level: String) -> String {
      switch level {
      case "minimal": string("annotate.ai.settings-cli-effort-minimal", defaultValue: "Minimal", comment: "Reasoning effort level")
      case "low": string("annotate.ai.settings-cli-effort-low", defaultValue: "Low", comment: "Reasoning effort level")
      case "medium": string("annotate.ai.settings-cli-effort-medium", defaultValue: "Medium", comment: "Reasoning effort level")
      case "high": string("annotate.ai.settings-cli-effort-high", defaultValue: "High", comment: "Reasoning effort level")
      case "xhigh": string("annotate.ai.settings-cli-effort-xhigh", defaultValue: "Extra high", comment: "Reasoning effort level")
      case "max": string("annotate.ai.settings-cli-effort-max", defaultValue: "Max", comment: "Reasoning effort level")
      default: level.prefix(1).uppercased() + level.dropFirst()
      }
    }
    static var settingsCLIPathTitle: String {
      string("annotate.ai.settings-cli-path-title", defaultValue: "Location", comment: "Settings › AI agent CLI row: path to the executable")
    }
    static var settingsCLIPathDescription: String {
      string("annotate.ai.settings-cli-path-description", defaultValue: "Leave empty to find it in your shell’s PATH.", comment: "Settings › AI agent CLI path description")
    }
    static var settingsCLIPathPlaceholder: String {
      string("annotate.ai.settings-cli-path-placeholder", defaultValue: "Automatic", comment: "Placeholder of the agent CLI path field")
    }
    static var settingsCLIPathInvalid: String {
      string("annotate.ai.settings-cli-path-invalid", defaultValue: "No runnable file at this location", comment: "Agent CLI path points to nothing runnable")
    }
    static var settingsChoose: String {
      string("annotate.ai.settings-choose", defaultValue: "Choose…", comment: "Button that opens a file picker")
    }
    static var settingsPrivacySection: String {
      string("annotate.ai.settings-privacy-section", defaultValue: "Privacy", comment: "Settings › AI section title")
    }
    static var settingsSendImageTitle: String {
      string("annotate.ai.settings-send-image-title", defaultValue: "Send screenshot image", comment: "Settings › AI toggle title")
    }
    static var settingsSendImageDescription: String {
      string("annotate.ai.settings-send-image-description", defaultValue: "Endpoints and agent CLIs get the screenshot along with the recognized text. When off, only the text and its layout are sent.", comment: "Settings › AI send image description")
    }
    static var settingsTimeoutTitle: String {
      string("annotate.ai.settings-timeout-title", defaultValue: "Agent CLI time limit", comment: "Settings › AI row title")
    }
    static var settingsTimeoutDescription: String {
      string("annotate.ai.settings-timeout-description", defaultValue: "Stop an agent CLI that takes longer than this to answer.", comment: "Settings › AI time limit description")
    }
    static var settingsConsentTitle: String {
      string("annotate.ai.settings-consent-title", defaultValue: "Sending permissions", comment: "Settings › AI row title: providers allowed to receive screenshots")
    }
    static var settingsConsentDescription: String {
      string("annotate.ai.settings-consent-description", defaultValue: "Rockshot asks once before the first screenshot goes to each endpoint or agent CLI. Reset to be asked again.", comment: "Settings › AI sending permissions description")
    }
    static var settingsConsentReset: String {
      string("annotate.ai.settings-consent-reset", defaultValue: "Reset", comment: "Button that forgets which AI providers may receive screenshots")
    }
    static func settingsConsentCount(_ count: String) -> String {
      format("annotate.ai.settings-consent-count", defaultValue: "Allowed: %@", comment: "Number of AI providers allowed to receive screenshots. %@ is a number", count)
    }
  }
}
