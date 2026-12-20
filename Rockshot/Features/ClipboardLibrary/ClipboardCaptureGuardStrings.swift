//
//  ClipboardCaptureGuardStrings.swift
//  Rockshot
//
//  [INPUT]: L10n.string / L10n.format；ClipboardRetentionTier；Resources/Localization/Features/ClipboardLibrary.xcstrings 的 guard.* / retention.* / reuse.* / drop-shelf.* / inspector.* 键
//  [OUTPUT]: L10n.ClipboardLibrary 的收录模式、保留时长档位、去重累计次数、类型开关、体积/配额门槛、应用图片过滤、定时暂停、清理图片、放入中转架与分栏预览文案扩展
//  [POS]: 剪贴板准入守卫与存储瘦身的文案入口。
//         以 extension 追加到 L10n.ClipboardLibrary，采用计算属性支持实时切语言，不触碰共享 L10n 文件以避免并行分支冲突。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

extension L10n.ClipboardLibrary {
  // MARK: - Capture Mode
  static var guardModeTitle: String {
    L10n.string("clipboard-library.guard.mode.title", defaultValue: "Capture mode", comment: "Preferences picker label")
  }
  static var guardModeAll: String {
    L10n.string("clipboard-library.guard.mode.all", defaultValue: "Full — follow content switches below", comment: "Capture mode option")
  }
  static var guardModeLight: String {
    L10n.string("clipboard-library.guard.mode.light", defaultValue: "Light — text & Rockshot screenshots only", comment: "Capture mode option")
  }
  static var guardModeCollectOnly: String {
    L10n.string("clipboard-library.guard.mode.collect-only", defaultValue: "On-demand — Live Collect & screenshots only", comment: "Capture mode option")
  }
  static var guardModeAllHint: String {
    L10n.string("clipboard-library.guard.mode.all-hint", defaultValue: "Captures text, copied images, and file references based on the switches below.", comment: "Mode hint")
  }
  static var guardModeLightHint: String {
    L10n.string("clipboard-library.guard.mode.light-hint", defaultValue: "Skips images and files copied in other apps so random web or chat images never pile up on disk.", comment: "Mode hint")
  }
  static var guardModeCollectOnlyHint: String {
    L10n.string("clipboard-library.guard.mode.collect-only-hint", defaultValue: "Stays idle in the background; records external copies only while Live Collect is active.", comment: "Mode hint")
  }

  // MARK: - Content & Size Guardrails
  static var guardSectionContent: String {
    L10n.string("clipboard-library.guard.section.content", defaultValue: "Allowed Content & Size Limits", comment: "Preferences section header")
  }
  static var guardCaptureText: String {
    L10n.string("clipboard-library.guard.capture-text", defaultValue: "Text, links, code, and colors", comment: "Toggle")
  }
  static var guardCaptureImages: String {
    L10n.string("clipboard-library.guard.capture-images", defaultValue: "Images copied from other apps", comment: "Toggle")
  }
  static var guardCaptureImagesHint: String {
    L10n.string("clipboard-library.guard.capture-images-hint", defaultValue: "Turning this off stops saving bitmaps copied in browsers, chat, or design tools. Rockshot’s own screenshots still appear.", comment: "Toggle hint")
  }
  static var guardCaptureFiles: String {
    L10n.string("clipboard-library.guard.capture-files", defaultValue: "Copied files and folders", comment: "Toggle")
  }
  static var guardCaptureFilesHint: String {
    L10n.string("clipboard-library.guard.capture-files-hint", defaultValue: "Stores file path references only without duplicating source files.", comment: "Toggle hint")
  }
  static var guardStripCompanion: String {
    L10n.string("clipboard-library.guard.strip-companion", defaultValue: "Strip companion bitmaps from rich text & spreadsheets", comment: "Toggle")
  }
  static var guardStripCompanionHint: String {
    L10n.string("clipboard-library.guard.strip-companion-hint", defaultValue: "Drops cell or slide preview images attached when copying text from Excel, Keynote, or web pages.", comment: "Toggle hint")
  }
  static var guardIgnoreSmallImages: String {
    L10n.string("clipboard-library.guard.ignore-small-images", defaultValue: "Ignore tiny images (< 32 × 32 px)", comment: "Toggle")
  }
  static var guardIgnoreSmallImagesHint: String {
    L10n.string("clipboard-library.guard.ignore-small-images-hint", defaultValue: "Skips tracking pixels, tiny inline icons, and UI fragments.", comment: "Toggle hint")
  }
  static var guardMaxItemSize: String {
    L10n.string("clipboard-library.guard.max-item-size", defaultValue: "Maximum single clip size", comment: "Picker label")
  }
  static var guardMaxStorage: String {
    L10n.string("clipboard-library.guard.max-storage", defaultValue: "Maximum disk quota", comment: "Picker label")
  }
  static var guardMaxStorageHint: String {
    L10n.string("clipboard-library.guard.max-storage-hint", defaultValue: "Evicts the oldest non-favorite clips automatically when total payload size exceeds this limit.", comment: "Picker hint")
  }
  static func guardMegabytes(_ mb: Int) -> String {
    if mb >= 1024, mb % 1024 == 0 {
      return L10n.format("clipboard-library.guard.gigabytes", defaultValue: "%d GB", comment: "Size option in GB", mb / 1024)
    }
    return L10n.format("clipboard-library.guard.megabytes", defaultValue: "%d MB", comment: "Size option in MB", mb)
  }

  // MARK: - App Filter & Image Exclusion
  static var guardSectionApps: String {
    L10n.string("clipboard-library.guard.section.apps", defaultValue: "Application Rules", comment: "Preferences section header")
  }
  static var guardAppFilterMode: String {
    L10n.string("clipboard-library.guard.app-filter.mode", defaultValue: "App filter mode", comment: "Picker label")
  }
  static var guardAppFilterExclude: String {
    L10n.string("clipboard-library.guard.app-filter.exclude", defaultValue: "Blocklist — ignore listed apps", comment: "Picker option")
  }
  static var guardAppFilterInclude: String {
    L10n.string("clipboard-library.guard.app-filter.include", defaultValue: "Allowlist — record only listed apps", comment: "Picker option")
  }
  static var guardAllowedHint: String {
    L10n.string("clipboard-library.guard.app-filter.allowed-hint", defaultValue: "Only copies from the apps below will be recorded. Password managers are always skipped.", comment: "Section hint")
  }
  static var guardImageExcludedTitle: String {
    L10n.string("clipboard-library.guard.image-excluded.title", defaultValue: "Skip images only from these apps", comment: "Section header")
  }
  static var guardImageExcludedHint: String {
    L10n.string("clipboard-library.guard.image-excluded.hint", defaultValue: "Text, links, and color codes from these apps are still saved, while heavy copied images are ignored.", comment: "Section hint")
  }
  static var guardQuickAddSuggestions: String {
    L10n.string("clipboard-library.guard.image-excluded.suggestions", defaultValue: "Quick add installed image-heavy apps:", comment: "Suggestion label")
  }

  // MARK: - Context Menu, Pause & Cleanup
  static func guardAppRuleMenu(_ app: String) -> String {
    L10n.format("clipboard-library.guard.menu.app-rules", defaultValue: "Source Rules for “%@”", comment: "Context submenu", app)
  }
  static func guardIgnoreImagesFromApp(_ app: String) -> String {
    L10n.format("clipboard-library.guard.menu.ignore-app-images", defaultValue: "Ignore Images from “%@”", comment: "Context menu action", app)
  }
  static func guardAllowImagesFromApp(_ app: String) -> String {
    L10n.format("clipboard-library.guard.menu.allow-app-images", defaultValue: "Allow Images from “%@”", comment: "Context menu action", app)
  }
  static func guardIgnoreAllFromApp(_ app: String) -> String {
    L10n.format("clipboard-library.guard.menu.ignore-app-all", defaultValue: "Never Record from “%@”", comment: "Context menu action", app)
  }
  static func guardAllowAllFromApp(_ app: String) -> String {
    L10n.format("clipboard-library.guard.menu.allow-app-all", defaultValue: "Resume Recording from “%@”", comment: "Context menu action", app)
  }
  static var guardPause30m: String {
    L10n.string("clipboard-library.guard.pause-30m", defaultValue: "Pause for 30 Minutes", comment: "Menu action")
  }
  static var guardIgnoreNext: String {
    L10n.string("clipboard-library.guard.ignore-next", defaultValue: "Ignore Next Copy", comment: "Menu action")
  }
  static func guardPausedMinutes(_ minutes: Int) -> String {
    L10n.format("clipboard-library.guard.paused-minutes", defaultValue: "Paused · %dm", comment: "Paused badge with remaining minutes", minutes)
  }
  static var guardMenuControlTitle: String {
    L10n.string("clipboard-library.guard.menubar-title", defaultValue: "Clipboard Capture", comment: "Menu bar submenu title")
  }
  static var guardClearImages: String {
    L10n.string("clipboard-library.guard.clear-images", defaultValue: "Clear Copied Images…", comment: "Action button")
  }
  static var guardClearImagesTitle: String {
    L10n.string("clipboard-library.guard.clear-images.title", defaultValue: "Clear copied images?", comment: "Confirm dialog title")
  }
  static var guardClearImagesMessage: String {
    L10n.string("clipboard-library.guard.clear-images.message", defaultValue: "Removes non-favorite images copied from other apps to free disk space. Text clips, favorites, and Rockshot screenshots are kept.", comment: "Confirm dialog message")
  }
  static var guardClearImagesConfirm: String {
    L10n.string("clipboard-library.guard.clear-images.confirm", defaultValue: "Clear Images", comment: "Confirm button")
  }

  // MARK: - Retention Tiers & Reuse Count
  static var retentionMenuTitle: String {
    L10n.string("clipboard-library.retention.menu.title", defaultValue: "History Retention", comment: "Panel gear submenu title")
  }
  static var retentionPrefsSubtitle: String {
    L10n.string(
      "clipboard-library.retention.prefs.subtitle",
      defaultValue: "Expired clips and image payloads are cleaned up automatically. Starred favorites are kept forever.",
      comment: "Preferences retention row subtitle"
    )
  }
  static func retentionSegmentLabel(for tier: ClipboardRetentionTier) -> String {
    switch tier {
    case .oneDay:
      return L10n.string("clipboard-library.retention.tier.1d.short", defaultValue: "1 Day", comment: "Segmented retention tier: 1 day")
    case .oneWeek:
      return L10n.string("clipboard-library.retention.tier.7d.short", defaultValue: "7 Days", comment: "Segmented retention tier: 7 days")
    case .oneMonth:
      return L10n.string("clipboard-library.retention.tier.30d.short", defaultValue: "30 Days", comment: "Segmented retention tier: 30 days")
    case .unlimited:
      return L10n.string("clipboard-library.retention.tier.unlimited", defaultValue: "Unlimited", comment: "Retention tier: unlimited")
    }
  }
  static func retentionMenuLabel(for tier: ClipboardRetentionTier) -> String {
    switch tier {
    case .oneDay:
      return L10n.string("clipboard-library.retention.tier.1d.menu", defaultValue: "1 Day (24 Hours)", comment: "Gear menu retention tier: 1 day")
    case .oneWeek:
      return L10n.string("clipboard-library.retention.tier.7d.menu", defaultValue: "1 Week (7 Days)", comment: "Gear menu retention tier: 7 days")
    case .oneMonth:
      return L10n.string("clipboard-library.retention.tier.30d.menu", defaultValue: "1 Month (30 Days)", comment: "Gear menu retention tier: 30 days")
    case .unlimited:
      return L10n.string("clipboard-library.retention.tier.unlimited", defaultValue: "Unlimited", comment: "Retention tier: unlimited")
    }
  }
  static func retentionUpdatedToast(for tier: ClipboardRetentionTier) -> String {
    L10n.format(
      "clipboard-library.retention.toast.updated",
      defaultValue: "Retention set to %@ · favorites always kept",
      comment: "Toast shown when changing retention tier from clipboard panel",
      retentionSegmentLabel(for: tier)
    )
  }
  static func cumulativeUseCount(_ count: Int) -> String {
    L10n.format(
      "clipboard-library.reuse.cumulative",
      defaultValue: "Used %d×",
      comment: "Cumulative deduplicated copy/paste count in preview metadata",
      count
    )
  }
  static func compactUseCount(_ count: Int) -> String {
    L10n.format(
      "clipboard-library.reuse.compact",
      defaultValue: "×%d",
      comment: "Compact reuse count badge on clipboard card and row",
      count
    )
  }

  // MARK: - Drop Shelf Integration
  static var dropShelfAdd: String {
    L10n.string(
      "clipboard-library.drop-shelf.add",
      defaultValue: "Add to Drop Shelf",
      comment: "Context menu action sending selected or clicked clip item(s) to the right-edge Drop Shelf"
    )
  }
  static var dropShelfShort: String {
    L10n.string(
      "clipboard-library.drop-shelf.short",
      defaultValue: "Drop Shelf",
      comment: "Short label on clipboard selection bar button to send selected items to Drop Shelf"
    )
  }
  static func dropShelfAdded(_ count: Int) -> String {
    L10n.format(
      "clipboard-library.drop-shelf.added-toast",
      defaultValue: "Added to Drop Shelf (%d)",
      comment: "Compact toast shown after stashing clipboard items into the Drop Shelf",
      count
    )
  }

  // MARK: - Whitespace Placeholder & Fast Relative Time
  static func whitespacePlaceholder(_ charCount: Int) -> String {
    if charCount > 0 {
      return L10n.format(
        "clipboard-library.placeholder.whitespace-count",
        defaultValue: "␣ Whitespace / Newline (%d chars)",
        comment: "Placeholder label for legacy clipboard items containing only whitespace or newlines",
        charCount
      )
    }
    return L10n.string(
      "clipboard-library.placeholder.empty",
      defaultValue: "␣ Empty Text",
      comment: "Placeholder label for empty clipboard text entry"
    )
  }

  static var justNow: String {
    L10n.string(
      "clipboard-library.time.just-now",
      defaultValue: "Just now",
      comment: "Fast relative timestamp for clips copied less than 5 seconds ago"
    )
  }

  static func secondsAgo(_ seconds: Int) -> String {
    L10n.format(
      "clipboard-library.time.seconds-ago",
      defaultValue: "%ds ago",
      comment: "Fast relative timestamp in seconds for clips copied less than 60 seconds ago",
      max(1, seconds)
    )
  }

  // MARK: - Split Inspector
  static var toggleInspector: String {
    L10n.string(
      "clipboard-library.inspector.toggle",
      defaultValue: "Toggle Inspector",
      comment: "Toolbar button tooltip to toggle the right-hand split inspector pane in list mode"
    )
  }

  // MARK: - Manual Paste Into Library
  static var pastedIntoLibraryToast: String {
    L10n.string(
      "clipboard-library.paste-in.toast.added",
      defaultValue: "Pasted to Clipboard",
      comment: "Compact toast shown after pasting system clipboard content into the clipboard library"
    )
  }

  static var pastedPromotedToast: String {
    L10n.string(
      "clipboard-library.paste-in.toast.promoted",
      defaultValue: "Already in Clipboard · Moved to Top",
      comment: "Compact toast shown when pasted content already exists and is moved to the top"
    )
  }
}
