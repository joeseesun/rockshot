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
 *           以及可测纯函数 compositedWindowIDs(onScreenWindows:excluding:cursorWindowLevel:)
 * [POS]: Services/Capture 的 Core Graphics 快速截屏入口。ScreenCaptureManager、
 *        CaptureViewModel 松手快照、AreaSelectionWindow 与 WindowSelectionQueryService 共用它
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

/// Drop-in replacements for the Core Graphics fast paths (`CGDisplayCreateImage`,
/// `CGWindowListCreateImage(.optionOnScreenOnly)`) that leave out Rockshot's capture chrome
/// and the system cursor.
///
/// Chrome stays visible to screen recorders, so it is no longer hidden from Core Graphics
/// by `sharingType`. When an excluded window is on screen, the snapshot composites every
/// other on-screen window instead (same cost as `CGDisplayCreateImage`, pixel-identical
/// elsewhere). When none is on screen, the original call runs unchanged.
///
/// The system cursor is not a screenshot pixel. With a hardware cursor it never reaches
/// these calls. When WindowServer falls back to a software cursor (enlarged pointer size,
/// custom pointer colors, shake-to-locate, some external displays), the cursor becomes an
/// on-screen window at the cursor level. Passing every on-screen ID would then bake it in,
/// so windows at or above `cursorWindowLevel` are never composited. The same windows also
/// force the composite path, because `CGDisplayCreateImage` would read them from the
/// framebuffer.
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

  /// Front-to-back on-screen window IDs minus `excluded` and minus cursor-level windows.
  /// When `targetBounds` is supplied (Quartz global display/crop bounds), windows outside that
  /// rect neither trigger the slower software-composite path nor enter the composite list — so
  /// displays without excluded chrome or software cursors take the 5–10× faster GPU framebuffer
  /// `CGDisplayCreateImage` path.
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
    let isCursor: (OnScreenWindow) -> Bool = { $0.level >= cursorWindowLevel }
    let hasExcluded = relevantWindows.contains { excluded.contains($0.id) }
    let hasCursor = relevantWindows.contains(where: isCursor)
    guard hasExcluded || hasCursor else { return nil }
    return relevantWindows
      .filter { !excluded.contains($0.id) && !isCursor($0) }
      .map(\.id)
  }

  /// `CGDisplayCreateImage(displayID)` without the `excluded` windows and the cursor.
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
    return image(bounds: displayBounds, windowIDs: windowIDs, imageOption: .bestResolution)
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
    return image(bounds: bounds, windowIDs: windowIDs, imageOption: imageOption)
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
