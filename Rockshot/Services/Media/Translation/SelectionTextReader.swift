//
//  SelectionTextReader.swift
//  Rockshot
//
/**
 * [INPUT]: depends on AppKit, ApplicationServices, Carbon.HIToolbox, ClipboardMonitor, and RockshotPasteboardWrites
 * [OUTPUT]: provides SelectionTextReader (reads currently selected text in any app via Accessibility first, with non-destructive clipboard snapshot + synthetic ⌘C fallback)
 * [POS]: Services/Media/Translation helper powering global Selection Translate (⌥⇧D) without polluting the user's clipboard or Clipboard Library history
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
enum SelectionTextReader {
  private struct PasteboardSnapshot {
    private static let maxRestoreBytes = 16 * 1024 * 1024
    let items: [[NSPasteboard.PasteboardType: Data]]
    let skippedDueToRemoteClipboard: Bool

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
      if let topTypes = pasteboard.types, AutomationClipboardWatcher.containsRemoteClipboard(topTypes) {
        return PasteboardSnapshot(items: [], skippedDueToRemoteClipboard: true)
      }
      let rawItems = pasteboard.pasteboardItems ?? []
      if rawItems.contains(where: { AutomationClipboardWatcher.containsRemoteClipboard($0.types) }) {
        return PasteboardSnapshot(items: [], skippedDueToRemoteClipboard: true)
      }
      var totalBytes = 0
      let tiffRaw = NSPasteboard.PasteboardType.tiff.rawValue
      let captured: [[NSPasteboard.PasteboardType: Data]] = rawItems.map { item in
        var dict: [NSPasteboard.PasteboardType: Data] = [:]
        let hasCompressedImage = item.types.contains {
          $0 != .tiff && ClipboardSnapshotReader.imageTypes.contains($0.rawValue)
        }
        for type in item.types {
          let raw = type.rawValue
          if ClipboardSnapshotReader.isSkippable(raw) { continue }
          if raw == tiffRaw && hasCompressedImage { continue }
          let isEssential = raw == NSPasteboard.PasteboardType.string.rawValue
            || raw == NSPasteboard.PasteboardType.fileURL.rawValue
            || raw == NSPasteboard.PasteboardType.URL.rawValue
          if !isEssential && totalBytes >= maxRestoreBytes { continue }
          if let data = item.data(forType: type) {
            if !isEssential && (totalBytes + data.count > maxRestoreBytes) { continue }
            dict[type] = data
            totalBytes += data.count
          }
        }
        return dict
      }
      return PasteboardSnapshot(items: captured, skippedDueToRemoteClipboard: false)
    }

    func restore(to pasteboard: NSPasteboard) {
      guard !skippedDueToRemoteClipboard else { return }
      pasteboard.clearContents()
      guard !items.isEmpty else {
        RockshotPasteboardWrites.record(pasteboard, skipClipboardLibrary: true)
        return
      }
      let rebuilt: [NSPasteboardItem] = items.compactMap { dict in
        guard !dict.isEmpty else { return nil }
        let pbItem = NSPasteboardItem()
        for (type, data) in dict {
          pbItem.setData(data, forType: type)
        }
        return pbItem
      }
      if !rebuilt.isEmpty {
        pasteboard.writeObjects(rebuilt)
      }
      RockshotPasteboardWrites.record(pasteboard, skipClipboardLibrary: true)
    }
  }

  /// Reads the currently highlighted text in the frontmost app.
  /// Tries Accessibility first (0ms, zero clipboard touch); falls back to a non-destructive
  /// synthetic ⌘C that immediately restores the user's previous pasteboard contents.
  static func readSelectedText() async -> String? {
    if let axText = readViaAccessibility() {
      return axText
    }
    return await readViaNonDestructiveCopy()
  }

  static func readViaAccessibility() -> String? {
    guard AXIsProcessTrusted() else { return nil }
    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, 0.2)
    var focusedRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
          let focused = focusedRef else {
      return nil
    }
    var selectedRef: CFTypeRef?
    let element = unsafeBitCast(focused, to: AXUIElement.self)
    AXUIElementSetMessagingTimeout(element, 0.2)
    guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
          let raw = selectedRef as? String else {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func readViaNonDestructiveCopy() async -> String? {
    let pasteboard = NSPasteboard.general
    let originalSnapshot = PasteboardSnapshot.capture(from: pasteboard)
    let beforeCount = pasteboard.changeCount

    let monitor = ClipboardMonitor.shared
    let wasPaused = monitor.isPaused
    if !wasPaused {
      monitor.isPaused = true
    }
    defer {
      originalSnapshot.restore(to: pasteboard)
      if !wasPaused {
        monitor.isPaused = false
      }
    }

    guard postSyntheticCopyShortcut() else { return nil }

    // Poll up to 180ms for the target app to write the selection to NSPasteboard.
    for _ in 0..<12 {
      try? await Task.sleep(nanoseconds: 15_000_000)
      if pasteboard.changeCount != beforeCount {
        let copied = pasteboard.string(forType: .string)?
          .trimmingCharacters(in: .whitespacesAndNewlines)
        return (copied?.isEmpty == false) ? copied : nil
      }
    }
    return nil
  }

  private static func postSyntheticCopyShortcut() -> Bool {
    guard let source = CGEventSource(stateID: .combinedSessionState),
          let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
          let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else {
      return false
    }
    keyDown.flags = .maskCommand
    keyUp.flags = .maskCommand
    keyDown.post(tap: .cghidEventTap)
    keyUp.post(tap: .cghidEventTap)
    return true
  }
}
