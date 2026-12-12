//
//  WindowListDisplaySnapshot.swift
//  Rockshot
//
//  Core Graphics display snapshots that leave out specific windows by ID
//

/**
 * [INPUT]: 依赖 CoreGraphics 的 CGWindowListCopyWindowInfo 与 CGImage(windowListFromArrayScreenBounds:)；
 *          排除集合由调用方从 CaptureChromeWindowRegistry 取得
 * [OUTPUT]: 对外提供 WindowListDisplaySnapshot.captureDisplay / captureOnScreenWindows，
 *           以及可测纯函数 compositedWindowIDs(onScreenWindows:excluding:cursorWindowLevel:targetBounds:)
 * [POS]: Services/Capture 的 Core Graphics 快速截屏入口。优先按在屏窗口列表合成（约 15-20ms，
 *        快于 CGDisplayCreateImage 5-10×），同时排除叠加层与软件光标；窗口列表为空或合成失败时回退原 API
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

/// Drop-in replacements for the Core Graphics fast paths (`CGDisplayCreateImage`,
/// `CGWindowListCreateImage(.optionOnScreenOnly)`) that leave out Rockshot's capture chrome
/// and the system cursor.
///
/// Primary fast path: composite the intersecting on-screen window list via
/// `CGImage(windowListFromArrayScreenBounds:windowArray:imageOption:)` (~15–20ms on macOS 15+
/// vs ~70–200ms for `CGDisplayCreateImage`), excluding capture chrome and cursor-level windows.
/// Falls back to `CGDisplayCreateImage` / `CGWindowListCreateImage` only when no on-screen
/// windows are available or window-list compositing returns `nil`.
///
/// The system cursor is not a screenshot pixel. With a hardware cursor it never reaches
/// these calls. When WindowServer falls back to a software cursor (enlarged pointer size,
/// custom pointer colors, shake-to-locate, some external displays), the cursor becomes an
/// on-screen window at the cursor level, so windows at or above `cursorWindowLevel` are never
/// composited.
enum WindowListDisplaySnapshot {
  /// One on-screen window: its ID, its window level (`kCGWindowLayer`), and Quartz global bounds.
  struct OnScreenWindow: Equatable {
    let id: CGWindowID
    let level: Int
    let bounds: CGRect

    init(id: CGWindowID, level: Int, bounds: CGRect = .null) {
      self.id = id
      self.level = level
      self.bounds = bounds
    }
  }

  /// `CGWindowLevelForKey(.cursorWindow)`. Windows at this level or above are cursor
  /// surfaces, never screen content.
  nonisolated static var systemCursorWindowLevel: Int {
    Int(CGWindowLevelForKey(.cursorWindow))
  }

  /// Front-to-back on-screen window IDs intersecting `targetBounds`, minus `excluded` and
  /// cursor-level windows. Returns `nil` only when no relevant on-screen windows exist (so
  /// callers fall back to `CGDisplayCreateImage` / `CGWindowListCreateImage`); returns `[]`
  /// when every relevant window was excluded or a cursor surface (preventing fallback leaks).
  nonisolated static func compositedWindowIDs(
    onScreenWindows: [OnScreenWindow],
    excluding excluded: Set<CGWindowID>,
    cursorWindowLevel: Int,
    targetBounds: CGRect? = nil
  ) -> [CGWindowID]? {
    let relevantWindows: [OnScreenWindow]
    if let targetBounds, !targetBounds.isNull, !targetBounds.isEmpty {
      relevantWindows = onScreenWindows.filter { $0.bounds.isNull || $0.bounds.intersects(targetBounds) }
    } else {
      relevantWindows = onScreenWindows
    }
    guard !relevantWindows.isEmpty else { return nil }
    let isCursor: (OnScreenWindow) -> Bool = { $0.level >= cursorWindowLevel }
    return relevantWindows
      .filter { !excluded.contains($0.id) && !isCursor($0) }
      .map(\.id)
  }

  /// `CGDisplayCreateImage(displayID)` replacement without `excluded` windows and the cursor.
  /// Uses `CGImage(windowListFromArrayScreenBounds:)` as the primary fast path, falling back
  /// to `CGDisplayCreateImage` only if the window list is empty or compositing returns `nil`.
  nonisolated static func captureDisplay(
    _ displayID: CGDirectDisplayID,
    excluding excluded: Set<CGWindowID>
  ) -> CGImage? {
    let displayBounds = CGDisplayBounds(displayID)
    guard let windowIDs = compositedWindowIDs(
      onScreenWindows: onScreenWindows(),
      excluding: excluded,
      cursorWindowLevel: systemCursorWindowLevel,
      targetBounds: displayBounds
    ) else {
      return CGDisplayCreateImage(displayID)
    }
    guard !windowIDs.isEmpty else {
      return image(bounds: displayBounds, windowIDs: windowIDs, imageOption: .bestResolution)
    }
    return image(bounds: displayBounds, windowIDs: windowIDs, imageOption: .bestResolution)
      ?? CGDisplayCreateImage(displayID)
  }

  /// `CGWindowListCreateImage(bounds, .optionOnScreenOnly, kCGNullWindowID, imageOption)`
  /// without the `excluded` windows and the cursor.
  nonisolated static func captureOnScreenWindows(
    bounds: CGRect,
    imageOption: CGWindowImageOption,
    excluding excluded: Set<CGWindowID>
  ) -> CGImage? {
    guard let windowIDs = compositedWindowIDs(
      onScreenWindows: onScreenWindows(),
      excluding: excluded,
      cursorWindowLevel: systemCursorWindowLevel,
      targetBounds: bounds
    ) else {
      return CGWindowListCreateImage(bounds, .optionOnScreenOnly, kCGNullWindowID, imageOption)
    }
    guard !windowIDs.isEmpty else {
      return image(bounds: bounds, windowIDs: windowIDs, imageOption: imageOption)
    }
    return image(bounds: bounds, windowIDs: windowIDs, imageOption: imageOption)
      ?? CGWindowListCreateImage(bounds, .optionOnScreenOnly, kCGNullWindowID, imageOption)
  }

  private nonisolated static func onScreenWindows() -> [OnScreenWindow] {
    let windowInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return windowInfo.compactMap { info -> OnScreenWindow? in
      guard let id = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
      let bounds: CGRect
      if let dict = info[kCGWindowBounds as String] as? NSDictionary,
         let parsed = CGRect(dictionaryRepresentation: dict) {
        bounds = parsed
      } else {
        bounds = .null
      }
      return OnScreenWindow(
        id: id,
        level: info[kCGWindowLayer as String] as? Int ?? 0,
        bounds: bounds
      )
    }
  }

  private nonisolated static func image(
    bounds: CGRect,
    windowIDs: [CGWindowID],
    imageOption: CGWindowImageOption
  ) -> CGImage? {
    var pointers = windowIDs.map { UnsafeRawPointer(bitPattern: UInt($0)) }
    let windowArray = pointers.withUnsafeMutableBufferPointer {
      CFArrayCreate(kCFAllocatorDefault, $0.baseAddress, $0.count, nil)
    }
    guard let windowArray else { return nil }
    return CGImage(windowListFromArrayScreenBounds: bounds, windowArray: windowArray, imageOption: imageOption)
  }
}
