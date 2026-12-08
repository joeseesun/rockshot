//
//  L10n+ClipboardLibrary.swift
//  Rockshot
//
//  [INPUT]: L10n.string / L10n.format；Resources/Localization/Features/ClipboardLibrary.xcstrings
//  [OUTPUT]: L10n.ClipboardLibrary（剪贴板面板与偏好页的全部文案）
//  [POS]: ClipboardLibrary 功能的文案入口；由 scratchpad 生成脚本与 xcstrings 同源生成。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

extension L10n {
  nonisolated enum ClipboardLibrary {
    static var panelTitle: String { string("clipboard-library.panel.title", defaultValue: "Clipboard", comment: "Clipboard panel title") }
    static var openAction: String { string("clipboard-library.action.open", defaultValue: "Open Clipboard History", comment: "Action/menu title that opens the clipboard panel") }
    static var openActionDescription: String { string("clipboard-library.action.open-description", defaultValue: "Browse everything you copied and every screenshot in one panel.", comment: "Shortcut description") }
    static var searchPlaceholder: String { string("clipboard-library.search.placeholder", defaultValue: "Search", comment: "Search field placeholder") }
    static var categoryAll: String { string("clipboard-library.category.all", defaultValue: "All", comment: "Category") }
    static var categoryFrequent: String { string("clipboard-library.category.frequent", defaultValue: "Frequently Used", comment: "Category") }
    static var categoryFrequentSectionTitle: String { string("clipboard-library.section.frequent", defaultValue: "Sorted by Frequency", comment: "Frequent section header") }
    static var categoryFavorites: String { string("clipboard-library.category.favorites", defaultValue: "Favorites", comment: "Category") }
    static var categoryText: String { string("clipboard-library.category.text", defaultValue: "Text", comment: "Category") }
    static var categoryLinks: String { string("clipboard-library.category.links", defaultValue: "Links", comment: "Category") }
    static var categoryCode: String { string("clipboard-library.category.code", defaultValue: "Code", comment: "Category") }
    static var categoryColors: String { string("clipboard-library.category.colors", defaultValue: "Colors", comment: "Category") }
    static var categoryImages: String { string("clipboard-library.category.images", defaultValue: "Images", comment: "Category") }
    static var categoryFiles: String { string("clipboard-library.category.files", defaultValue: "Files", comment: "Category") }
    static var categoryCaptures: String { string("clipboard-library.category.captures", defaultValue: "Screenshots", comment: "Category for Rockshot captures") }
    static var today: String { string("clipboard-library.section.today", defaultValue: "Today", comment: "Day section header") }
    static var yesterday: String { string("clipboard-library.section.yesterday", defaultValue: "Yesterday", comment: "Day section header") }
    static var emptyTitle: String { string("clipboard-library.empty.title", defaultValue: "Nothing here yet", comment: "Empty state title") }
    static var emptyMessage: String { string("clipboard-library.empty.message", defaultValue: "Copy anything, or take a screenshot. It shows up here.", comment: "Empty state message") }
    static var noMatches: String { string("clipboard-library.empty.no-matches", defaultValue: "No matches", comment: "Empty search result") }
    static var paste: String { string("clipboard-library.action.paste", defaultValue: "Paste", comment: "Context menu") }
    static var pastePlain: String { string("clipboard-library.action.paste-plain", defaultValue: "Paste as Plain Text", comment: "Context menu") }
    static var copy: String { string("clipboard-library.action.copy", defaultValue: "Copy", comment: "Context menu") }
    static var copyPlain: String { string("clipboard-library.action.copy-plain", defaultValue: "Copy as Plain Text", comment: "Context menu") }
    static var transform: String { string("clipboard-library.action.transform", defaultValue: "Transform & Copy", comment: "Context submenu") }
    static var favorite: String { string("clipboard-library.action.favorite", defaultValue: "Add to Favorites", comment: "Context menu") }
    static var unfavorite: String { string("clipboard-library.action.unfavorite", defaultValue: "Remove from Favorites", comment: "Context menu") }
    static var editTags: String { string("clipboard-library.action.edit-tags", defaultValue: "Edit Tags…", comment: "Context menu") }
    static var delete: String { string("clipboard-library.action.delete", defaultValue: "Delete", comment: "Context menu") }
    static var revealInFinder: String { string("clipboard-library.action.reveal", defaultValue: "Show in Finder", comment: "Context menu") }
    static var openInEditor: String { string("clipboard-library.action.open-editor", defaultValue: "Open in Editor", comment: "Context menu for screenshots") }
    static var openLink: String { string("clipboard-library.action.open-link", defaultValue: "Open Link", comment: "Context menu") }
    static var clearHistory: String { string("clipboard-library.action.clear", defaultValue: "Clear History…", comment: "Toolbar menu") }
    static var clearConfirmTitle: String { string("clipboard-library.clear.title", defaultValue: "Clear clipboard history?", comment: "Alert title") }
    static var clearConfirmMessage: String { string("clipboard-library.clear.message", defaultValue: "Favorites are kept. Screenshots are not affected.", comment: "Alert message") }
    static var clearConfirm: String { string("clipboard-library.clear.confirm", defaultValue: "Clear", comment: "Alert button") }
    static var pause: String { string("clipboard-library.toolbar.pause", defaultValue: "Pause Recording", comment: "Toolbar tooltip") }
    static var resume: String { string("clipboard-library.toolbar.resume", defaultValue: "Resume Recording", comment: "Toolbar tooltip") }
    static var paused: String { string("clipboard-library.toolbar.paused", defaultValue: "Paused", comment: "Badge when paused") }
    static var pin: String { string("clipboard-library.toolbar.pin", defaultValue: "Keep Open", comment: "Toolbar tooltip") }
    static var layoutGrid: String { string("clipboard-library.toolbar.grid", defaultValue: "Grid", comment: "Toolbar tooltip") }
    static var layoutList: String { string("clipboard-library.toolbar.list", defaultValue: "List", comment: "Toolbar tooltip") }
    static var settings: String { string("clipboard-library.toolbar.settings", defaultValue: "Clipboard Settings", comment: "Toolbar tooltip") }
    static var tagsTitle: String { string("clipboard-library.tags.title", defaultValue: "Edit Tags", comment: "Tag sheet title") }
    static var tagsPrompt: String { string("clipboard-library.tags.prompt", defaultValue: "Separate tags with spaces, e.g. design invoice", comment: "Tag sheet hint") }
    static var save: String { string("clipboard-library.common.save", defaultValue: "Save", comment: "Button") }
    static var cancel: String { string("clipboard-library.common.cancel", defaultValue: "Cancel", comment: "Button") }
    static var copied: String { string("clipboard-library.toast.copied", defaultValue: "Copied", comment: "Toast") }
    static var copiedNeedsAccessibility: String { string("clipboard-library.toast.needs-accessibility", defaultValue: "Copied. Allow Accessibility access to paste automatically.", comment: "Toast") }
    static var recognizedText: String { string("clipboard-library.preview.recognized-text", defaultValue: "Recognized Text", comment: "Preview section") }
    static var hintBar: String { string("clipboard-library.hint.bar", defaultValue: "↩ Paste  ⌥↩ Plain  Space Preview  ⌘-click Multi-select  ⌘A Select All  ⌘⌫ Delete", comment: "Keyboard hint footer") }
    static var hotkeyCyclingHint: String { string("clipboard-library.hint.hotkey-cycling", defaultValue: "Cycle mode — press shortcut or arrows to pick, release modifiers to copy · Esc to cancel", comment: "Bottom pill hint during hold/repeat hotkey cycling") }
    static var categoryVideos: String { string("clipboard-library.category.videos", defaultValue: "Videos", comment: "Category") }
    static var categoryAudio: String { string("clipboard-library.category.audio", defaultValue: "Audio", comment: "Category") }
    static var categoryAllFiles: String { string("clipboard-library.category.all-files", defaultValue: "All Files", comment: "Category") }
    static var categoryPDF: String { string("clipboard-library.category.pdf", defaultValue: "PDF", comment: "Category") }
    static var categoryDocuments: String { string("clipboard-library.category.documents", defaultValue: "Documents", comment: "Category") }
    static var categorySpreadsheets: String { string("clipboard-library.category.spreadsheets", defaultValue: "Spreadsheets", comment: "Category") }
    static var categoryPresentations: String { string("clipboard-library.category.presentations", defaultValue: "Presentations", comment: "Category") }
    static var categoryWebpages: String { string("clipboard-library.category.webpages", defaultValue: "Web Pages", comment: "Category") }
    static var categoryArchives: String { string("clipboard-library.category.archives", defaultValue: "Archives", comment: "Category") }
    static var groupContent: String { string("clipboard-library.group.content", defaultValue: "Content", comment: "Sidebar group") }
    static var groupMedia: String { string("clipboard-library.group.media", defaultValue: "Media", comment: "Sidebar group") }
    static var groupTags: String { string("clipboard-library.group.tags", defaultValue: "Tags", comment: "Sidebar group") }
    static var filterSource: String { string("clipboard-library.filter.source", defaultValue: "Source", comment: "Source app filter menu") }
    static var filterAllApps: String { string("clipboard-library.filter.all-apps", defaultValue: "All Apps", comment: "Source app filter option") }
    static var clearFilters: String { string("clipboard-library.filter.clear", defaultValue: "Clear Filters", comment: "Button") }
    static var selectAll: String { string("clipboard-library.selection.select-all", defaultValue: "Select All", comment: "Button") }
    static var deselect: String { string("clipboard-library.selection.deselect", defaultValue: "Deselect", comment: "Button") }
    static var deselectAll: String { string("clipboard-library.selection.deselect-all", defaultValue: "Deselect All", comment: "Button") }
    static var multiSelect: String { string("clipboard-library.selection.multi-select", defaultValue: "Multi-select", comment: "Toolbar button tooltip") }
    static var exitMultiSelect: String { string("clipboard-library.selection.exit-multi-select", defaultValue: "Exit Multi-select", comment: "Toolbar button tooltip") }
    static var done: String { string("clipboard-library.selection.done", defaultValue: "Done", comment: "Button") }
    static var select: String { string("clipboard-library.selection.select", defaultValue: "Select", comment: "Context menu") }
    static var selectDay: String { string("clipboard-library.selection.select-day", defaultValue: "Select Day", comment: "Section header button") }
    static var deselectDay: String { string("clipboard-library.selection.deselect-day", defaultValue: "Deselect Day", comment: "Section header button") }
    static var selectionHint: String { string("clipboard-library.selection.hint", defaultValue: "Click cards to select · ⇧-click for range", comment: "Selection bar hint when zero selected") }
    static var deleteSelectionMessage: String { string("clipboard-library.selection.delete-message", defaultValue: "This can’t be undone. Screenshot files stay on disk.", comment: "Alert message") }
    static var viewLarge: String { string("clipboard-library.action.view-large", defaultValue: "View Large", comment: "Button") }
    static var zoomFit: String { string("clipboard-library.lightbox.fit", defaultValue: "Fit", comment: "Button") }
    static var zoomActual: String { string("clipboard-library.lightbox.actual", defaultValue: "Actual Size", comment: "Button") }
    static var close: String { string("clipboard-library.common.close", defaultValue: "Close", comment: "Button") }
    static func selectionCount(_ value: Int) -> String {
      format("clipboard-library.selection.count", defaultValue: "%d selected", comment: "Selection count", value)
    }
    static func deleteCount(_ value: Int) -> String {
      format("clipboard-library.selection.delete-count", defaultValue: "Delete (%d)", comment: "Batch delete button title", value)
    }
    static func deleteSelectionTitle(_ value: Int) -> String {
      format("clipboard-library.selection.delete-title", defaultValue: "Delete %d items?", comment: "Alert title", value)
    }
    static func charCount(_ value: Int) -> String {
      format("clipboard-library.count.chars", defaultValue: "%d characters", comment: "Text length", value)
    }
    static func itemCount(_ value: Int) -> String {
      format("clipboard-library.count.items", defaultValue: "%d items", comment: "Item count", value)
    }
    static var prefsTitle: String { string("clipboard-library.prefs.title", defaultValue: "Clipboard", comment: "Preferences tab") }
    static var prefsSubtitle: String { string("clipboard-library.prefs.subtitle", defaultValue: "Keep everything you copy, next to your screenshots.", comment: "Preferences hero") }
    static var prefsEnable: String { string("clipboard-library.prefs.enable", defaultValue: "Record clipboard history", comment: "Toggle") }
    static var prefsEnableHint: String { string("clipboard-library.prefs.enable-hint", defaultValue: "Rockshot checks only whether the clipboard changed, then reads new content. Nothing leaves this Mac.", comment: "Toggle hint") }
    static var prefsMaxCount: String { string("clipboard-library.prefs.max-count", defaultValue: "Keep up to", comment: "Picker label") }
    static var prefsRetention: String { string("clipboard-library.prefs.retention", defaultValue: "Delete items older than", comment: "Picker label") }
    static var prefsForever: String { string("clipboard-library.prefs.forever", defaultValue: "Never", comment: "Picker option") }
    static var prefsUnlimited: String { string("clipboard-library.prefs.unlimited", defaultValue: "Unlimited", comment: "Picker option") }
    static func prefsDays(_ value: Int) -> String {
      format("clipboard-library.prefs.days", defaultValue: "%d days", comment: "Picker option", value)
    }
    static var prefsPasteOnSelect: String { string("clipboard-library.prefs.paste-on-select", defaultValue: "Paste into the front app when pressing Return", comment: "Toggle") }
    static var prefsPasteOnSelectHint: String { string("clipboard-library.prefs.paste-on-select-hint", defaultValue: "Requires Accessibility access. Without it, Return only copies.", comment: "Toggle hint") }
    static var prefsOCR: String { string("clipboard-library.prefs.ocr", defaultValue: "Recognize text in images and screenshots", comment: "Toggle") }
    static var prefsOCRHint: String { string("clipboard-library.prefs.ocr-hint", defaultValue: "Uses on-device Vision only, so you can search words inside images.", comment: "Toggle hint") }
    static var prefsIncludeCaptures: String { string("clipboard-library.prefs.include-captures", defaultValue: "Show screenshots in the clipboard panel", comment: "Toggle") }
    static var prefsExcluded: String { string("clipboard-library.prefs.excluded", defaultValue: "Never record from these apps", comment: "Section") }
    static var prefsExcludedHint: String { string("clipboard-library.prefs.excluded-hint", defaultValue: "Content marked as concealed (passwords) is always skipped.", comment: "Section hint") }
    static var prefsAddApp: String { string("clipboard-library.prefs.add-app", defaultValue: "Add App…", comment: "Button") }
    static var prefsRemove: String { string("clipboard-library.prefs.remove", defaultValue: "Remove", comment: "Button") }
    static var prefsStorage: String { string("clipboard-library.prefs.storage", defaultValue: "Storage used", comment: "Label") }
    static var prefsShortcut: String { string("clipboard-library.prefs.shortcut", defaultValue: "Open the panel", comment: "Label") }
  }
}
