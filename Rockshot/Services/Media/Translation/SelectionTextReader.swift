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
    let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
      let captured: [[NSPasteboard.PasteboardType: Data]] = (pasteboard.pasteboardItems ?? []).map { item in
        var dict: [NSPasteboard.PasteboardType: Data] = [:]
        for type in item.types {
          if let data = item.data(forType: type) {
            dict[type] = data
          }
        }
        return dict
      }
      return PasteboardSnapshot(items: captured)
    }

    func restore(to pasteboard: NSPasteboard) {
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
    var focusedRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
          let focused = focusedRef else {
      return nil
    }
    var selectedRef: CFTypeRef?
    let element = unsafeBitCast(focused, to: AXUIElement.self)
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
