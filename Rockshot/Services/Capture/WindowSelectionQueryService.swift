//
//  WindowSelectionQueryService.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics (CGWindowListCopyWindowInfo)、ScreenCaptureKit、CaptureChromeWindowRegistry 与 WindowCaptureSelectionPolicy。
 * [OUTPUT]: 提供 WindowSelectionCandidate、WindowSelectionSnapshot 与 WindowSelectionQueryService（同步即时窗口快照 prepareImmediateSnapshot 与 SCK 增强异步快照 prepareSnapshot）。
 * [POS]: Services/Capture 的窗口候选查询层；供 AreaSelectionController、InlineAreaAnnotateSession 与 HeadlessCapture 统一构建前到后排序的窗口命中表。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Foundation
import ScreenCaptureKit

struct WindowSelectionCandidate: Equatable, Sendable {
  let target: WindowCaptureTarget
  let ownerName: String
  let windowLayer: Int

  func contains(_ point: CGPoint) -> Bool {
    target.frame.contains(point)
  }
}

struct WindowSelectionSnapshot: Sendable {
  let orderedCandidates: [WindowSelectionCandidate]

  func hitTest(at point: CGPoint) -> WindowSelectionCandidate? {
    orderedCandidates.first { $0.contains(point) }
  }

  func merging(_ laterSnapshot: WindowSelectionSnapshot?) -> WindowSelectionSnapshot {
    guard let laterSnapshot else { return self }
    var seenWindowIDs = Set(orderedCandidates.map(\.target.windowID))
    return WindowSelectionSnapshot(
      orderedCandidates: orderedCandidates + laterSnapshot.orderedCandidates.filter {
        seenWindowIDs.insert($0.target.windowID).inserted
      }
    )
  }

  /// Preserves candidates from `fallback` for any display that is missing from `self`.
  /// Prevents a later async snapshot from wiping out secondary-display windows that an
  /// earlier snapshot captured.
  nonisolated func preservingMissingDisplays(from fallback: WindowSelectionSnapshot?) -> WindowSelectionSnapshot {
    guard let fallback else { return self }
    if orderedCandidates.isEmpty {
      return fallback
    }
    let presentDisplayIDs = Set(orderedCandidates.map(\.target.displayID))
    var seenWindowIDs = Set(orderedCandidates.map(\.target.windowID))
    let preserved = fallback.orderedCandidates.filter {
      !presentDisplayIDs.contains($0.target.displayID)
        && seenWindowIDs.insert($0.target.windowID).inserted
    }
    guard !preserved.isEmpty else { return self }
    return WindowSelectionSnapshot(orderedCandidates: orderedCandidates + preserved)
  }
}

@MainActor
enum WindowSelectionQueryService {
  struct RawWindowInfo: Sendable {
    let windowID: CGWindowID
    let layer: Int?
    let quartzBounds: CGRect?
    let alpha: Double
    let ownerPID: Int32?
    let ownerName: String?
    let title: String?
  }

  /// Synchronous WindowServer snapshot (<2ms) so auto-snap works on frame 1 without waiting
  /// for ScreenCaptureKit's async enumeration or failing when SCK transiently errors.
  static func prepareImmediateSnapshot(
    excludeOwnApplication: Bool
  ) -> WindowSelectionSnapshot {
    buildSnapshot(
      from: rawWindowInfoList(),
      shareableWindowsByID: [:],
      excludeOwnApplication: excludeOwnApplication
    )
  }

  static func prepareSnapshot(
    prefetchedContentTask: ShareableContentPrefetchTask?,
    excludeOwnApplication: Bool
  ) async -> WindowSelectionSnapshot? {
    let shareableWindowsByID: [CGWindowID: SCWindow]
    do {
      let content = try await loadShareableContent(prefetchedContentTask: prefetchedContentTask)
      shareableWindowsByID = Dictionary(
        uniqueKeysWithValues: content.windows.filter { $0.isOnScreen }.map { ($0.windowID, $0) }
      )
    } catch {
      // ScreenCaptureKit can transiently fail or lag; fall back to WindowServer bounds so
      // window auto-snap keeps working instead of dropping every candidate.
      DiagnosticLogger.shared.log(
        .warning,
        .capture,
        "Shareable content unavailable for window candidates; falling back to WindowServer list",
        context: ["error": error.localizedDescription]
      )
      shareableWindowsByID = [:]
    }

    let rawList = await Task.detached {
      Self.rawWindowInfoList()
    }.value

    return buildSnapshot(
      from: rawList,
      shareableWindowsByID: shareableWindowsByID,
      excludeOwnApplication: excludeOwnApplication
    )
  }

  private static func buildSnapshot(
    from rawWindowInfoList: [RawWindowInfo],
    shareableWindowsByID: [CGWindowID: SCWindow],
    excludeOwnApplication: Bool
  ) -> WindowSelectionSnapshot {
    let ownBundleIdentifier = Bundle.main.bundleIdentifier
    let excludedChromeWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
    let screensByDisplayID = Dictionary(
      NSScreen.screens.compactMap { screen in screen.displayID.map { ($0, screen) } },
      uniquingKeysWith: { first, _ in first }
    )
    var runningAppsByPID: [pid_t: NSRunningApplication?] = [:]
    var seenWindowIDs = Set<CGWindowID>()
    var orderedCandidates: [WindowSelectionCandidate] = []

    for info in rawWindowInfoList {
      let windowID = info.windowID
      guard !excludedChromeWindowIDs.contains(windowID) else { continue }
      guard seenWindowIDs.insert(windowID).inserted else { continue }
      let shareableWindow = shareableWindowsByID[windowID]

      let windowLayer = info.layer ?? shareableWindow?.windowLayer ?? 0
      guard let quartzBounds = info.quartzBounds else { continue }
      let frame = appKitGlobalRect(fromQuartzGlobalRect: quartzBounds).integral
      guard frame.width > 32, frame.height > 32 else { continue }
      guard let displayID = displayID(for: frame) else { continue }
      guard info.alpha > 0.01 else { continue }

      let runningApp: NSRunningApplication?
      if let pid = info.ownerPID {
        if let cached = runningAppsByPID[pid] {
          runningApp = cached
        } else {
          let resolved = NSRunningApplication(processIdentifier: pid)
          runningAppsByPID[pid] = resolved
          runningApp = resolved
        }
      } else {
        runningApp = nil
      }
      let bundleIdentifier = shareableWindow?.owningApplication?.bundleIdentifier
        ?? runningApp?.bundleIdentifier

      let isOwnApplication = bundleIdentifier == ownBundleIdentifier
      if excludeOwnApplication, isOwnApplication {
        continue
      }

      let title = (shareableWindow?.title?.isEmpty == false)
        ? shareableWindow?.title
        : (info.title?.isEmpty == false ? info.title : nil)
      let ownerNameVal = (shareableWindow?.owningApplication?.applicationName.isEmpty == false
        ? shareableWindow?.owningApplication?.applicationName
        : nil)
        ?? (runningApp?.localizedName?.isEmpty == false ? runningApp?.localizedName : nil)
        ?? info.ownerName
        ?? ""
      let targetKind = WindowCaptureSelectionPolicy.targetKind(
        windowLayer: windowLayer,
        frame: frame,
        visibleFrame: screensByDisplayID[displayID]?.visibleFrame,
        alpha: info.alpha,
        isOwnApplication: isOwnApplication,
        isSystemOwned: WindowCaptureSelectionPolicy.isSystemOwned(
          bundleIdentifier: bundleIdentifier,
          ownerName: ownerNameVal
        )
      )
      guard let targetKind else { continue }
      // Nonzero-layer popovers are intentionally accepted only by the synchronous
      // pre-overlay collector. Adding them from this later live query would broaden the
      // feature beyond UI that was already visible when capture began.
      guard targetKind != .menuBarPopover else { continue }

      orderedCandidates.append(
        WindowSelectionCandidate(
          target: WindowCaptureTarget(
            windowID: windowID,
            frame: frame,
            displayID: displayID,
            title: title,
            bundleIdentifier: bundleIdentifier,
            ownerPID: info.ownerPID,
            kind: targetKind
          ),
          ownerName: ownerNameVal,
          windowLayer: windowLayer
        )
      )
    }

    return WindowSelectionSnapshot(orderedCandidates: orderedCandidates)
  }

  /// Retain a visible third-party menu-bar popover before Rockshot creates selection windows.
  /// Menu extras may close as a side effect of global-hotkey handling, so a later async query
  /// cannot reliably discover or capture them.
  static func captureImmediateMenuBarPopoverCaptures(
    excludeOwnApplication: Bool,
    existingDisplaySnapshots: [CGDirectDisplayID: CGImage] = [:]
  ) -> [ImmediateMenuBarPopoverCapture] {
    let ownBundleIdentifier = Bundle.main.bundleIdentifier
    let screensByDisplayID = Dictionary(
      NSScreen.screens.compactMap { screen in screen.displayID.map { ($0, screen) } },
      uniquingKeysWith: { first, _ in first }
    )
    var runningAppsByPID: [pid_t: NSRunningApplication?] = [:]
    var captures: [ImmediateMenuBarPopoverCapture] = []
    var displaySnapshots = existingDisplaySnapshots

    for info in rawWindowInfoList() {
      let windowLayer = info.layer ?? 0
      guard windowLayer != 0, let quartzBounds = info.quartzBounds else { continue }

      let frame = appKitGlobalRect(fromQuartzGlobalRect: quartzBounds).integral
      guard frame.width > 32, frame.height > 32, info.alpha > 0 else { continue }
      guard let displayID = displayID(for: frame) else { continue }
      guard let display = screensByDisplayID[displayID] else { continue }

      let bundleIdentifier: String?
      if let pid = info.ownerPID {
        if let cached = runningAppsByPID[pid] {
          bundleIdentifier = cached?.bundleIdentifier
        } else {
          let resolved = NSRunningApplication(processIdentifier: pid)
          runningAppsByPID[pid] = resolved
          bundleIdentifier = resolved?.bundleIdentifier
        }
      } else {
        bundleIdentifier = nil
      }
      let isOwnApplication = bundleIdentifier == ownBundleIdentifier
      if excludeOwnApplication, isOwnApplication { continue }

      let ownerName = info.ownerName ?? ""
      guard WindowCaptureSelectionPolicy.targetKind(
        windowLayer: windowLayer,
        frame: frame,
        visibleFrame: display.visibleFrame,
        alpha: info.alpha,
        isOwnApplication: isOwnApplication,
        isSystemOwned: WindowCaptureSelectionPolicy.isSystemOwned(
          bundleIdentifier: bundleIdentifier,
          ownerName: ownerName
        )
      ) == .menuBarPopover else {
        continue
      }

      // These transient WindowServer windows can be enumerated but cannot always be
      // independently rendered by Core Graphics. Capture the containing display before
      // Rockshot presents any overlay, then retain only this popover's already-visible pixels.
      let displayImage: CGImage
      if let snapshot = displaySnapshots[displayID] {
        displayImage = snapshot
      } else if let snapshot = WindowListDisplaySnapshot.captureDisplay(
        displayID,
        excluding: CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
      ) {
        displaySnapshots[displayID] = snapshot
        displayImage = snapshot
      } else {
        continue
      }
      guard let cropRect = WindowCaptureSelectionPolicy.displaySnapshotCropRect(
        frame: frame,
        displayFrame: display.frame,
        imagePixelWidth: displayImage.width,
        imagePixelHeight: displayImage.height
      ), let croppedImage = displayImage.cropping(to: cropRect) else {
        continue
      }

      let target = WindowCaptureTarget(
        windowID: info.windowID,
        frame: frame,
        displayID: displayID,
        title: info.title,
        bundleIdentifier: bundleIdentifier,
        ownerPID: info.ownerPID,
        kind: .menuBarPopover
      )
      let scaleFactor = max(
        CGFloat(croppedImage.width) / max(frame.width, 1),
        CGFloat(croppedImage.height) / max(frame.height, 1),
        1
      )
      guard let image = WindowCaptureSelectionPolicy.alphaMaskedMenuBarPopoverImage(
        croppedImage,
        scaleFactor: scaleFactor
      ) else {
        continue
      }
      captures.append(ImmediateMenuBarPopoverCapture(target: target, image: image, scaleFactor: scaleFactor))
    }

    return captures
  }

  /// Retain visible Quick Look previews before Rockshot presents selection UI.
  ///
  /// On recent macOS releases Quick Look is backed by `QuickLookUIService` and
  /// appears in the WindowServer display image, but its `SCWindow` can report
  /// `isOnScreen == false`. Capturing its pixels from the display snapshot is
  /// therefore more reliable than asking ScreenCaptureKit for the window.
  static func captureImmediateQuickLookCaptures() -> [ImmediateQuickLookCapture] {
    var captures: [ImmediateQuickLookCapture] = []
    var displaySnapshots: [CGDirectDisplayID: CGImage] = [:]
    // Can run while the selection overlay is up (it covers the preview), so leave chrome out.
    let excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()

    for info in rawWindowInfoList(includeOffscreen: true) {
      guard isQuickLookWindow(info), let quartzBounds = info.quartzBounds else { continue }

      let frame = appKitGlobalRect(fromQuartzGlobalRect: quartzBounds).integral
      guard frame.width > 32, frame.height > 32, info.alpha > 0 else { continue }
      guard let displayID = displayID(for: frame),
            let display = NSScreen.screens.first(where: { $0.displayID == displayID })
      else { continue }

      let displayImage: CGImage
      if let snapshot = displaySnapshots[displayID] {
        displayImage = snapshot
      } else if let snapshot = WindowListDisplaySnapshot.captureDisplay(displayID, excluding: excludedWindowIDs) {
        displaySnapshots[displayID] = snapshot
        displayImage = snapshot
      } else {
        continue
      }

      guard let cropRect = WindowCaptureSelectionPolicy.displaySnapshotCropRect(
        frame: frame,
        displayFrame: display.frame,
        imagePixelWidth: displayImage.width,
        imagePixelHeight: displayImage.height
      ), let croppedImage = displayImage.cropping(to: cropRect) else {
        continue
      }

      let capturedFrame = frame.intersection(display.frame)
      guard !capturedFrame.isEmpty else { continue }

      let scaleFactor = max(
        CGFloat(croppedImage.width) / max(capturedFrame.width, 1),
        CGFloat(croppedImage.height) / max(capturedFrame.height, 1),
        1
      )
      captures.append(
        ImmediateQuickLookCapture(
          windowID: info.windowID,
          displayID: displayID,
          frame: capturedFrame,
          image: croppedImage,
          scaleFactor: scaleFactor
        )
      )
    }

    return captures
  }

  static func resolveWindow(
    windowID: CGWindowID,
    prefetchedContentTask: ShareableContentPrefetchTask?
  ) async -> SCWindow? {
    do {
      let content = try await loadShareableContent(prefetchedContentTask: prefetchedContentTask)
      if let prefetchedMatch = content.windows.first(where: { $0.windowID == windowID && $0.isOnScreen }) {
        let currentFrame = currentQuartzBounds(windowID: windowID)
        guard WindowCaptureResolution.isFrameStale(prefetchedMatch.frame, currentFrame: currentFrame) else {
          return prefetchedMatch
        }
        DiagnosticLogger.shared.log(
          .debug,
          .capture,
          "Cached shareable window frame is stale; refreshing",
          context: [
            "windowID": "\(windowID)",
            "cached": "\(prefetchedMatch.frame)",
            "current": currentFrame.map { "\($0)" } ?? "unknown",
          ]
        )
      }

      let refreshedContent = try await ShareableContentQuery.onScreen()
      return refreshedContent.windows.first { $0.windowID == windowID && $0.isOnScreen }
    } catch {
      DiagnosticLogger.shared.logError(
        .capture,
        error,
        "Failed to resolve shareable window \(windowID)"
      )
      return nil
    }
  }

  /// Live WindowServer bounds (top-left global points, like `SCWindow.frame`).
  nonisolated private static func currentQuartzBounds(windowID: CGWindowID) -> CGRect? {
    guard
      let windowInfo = (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]])?.first,
      let boundsDictionary = windowInfo[kCGWindowBounds as String] as? NSDictionary
    else {
      return nil
    }
    return CGRect(dictionaryRepresentation: boundsDictionary)?.standardized
  }

  /// Uses WindowServer's raw list rather than ScreenCaptureKit: eligible menu-bar popovers
  /// are frequently not shareable even while they remain visible.
  nonisolated static func visibleWindowIDs(for targets: [WindowCaptureTarget]) -> Set<CGWindowID> {
    let infosByID = Dictionary(uniqueKeysWithValues: rawWindowInfoList().map { ($0.windowID, $0) })
    return Set(targets.compactMap { target in
      guard let info = infosByID[target.windowID] else { return nil }
      guard info.alpha > 0, info.quartzBounds?.isEmpty == false else { return nil }
      if let expectedOwnerPID = target.ownerPID, let actualOwnerPID = info.ownerPID,
         expectedOwnerPID != actualOwnerPID {
        return nil
      }
      return target.windowID
    })
  }

  private static func loadShareableContent(
    prefetchedContentTask: ShareableContentPrefetchTask?
  ) async throws -> SCShareableContent {
    if let prefetchedContentTask {
      return try await prefetchedContentTask.value
    }
    return try await ShareableContentQuery.onScreen()
  }

  private static func displayID(for frame: CGRect) -> CGDirectDisplayID? {
    let midpoint = CGPoint(x: frame.midX, y: frame.midY)
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(midpoint) }) {
      return screen.displayID
    }

    var bestDisplayID: CGDirectDisplayID?
    var bestIntersectionArea: CGFloat = 0
    for screen in NSScreen.screens {
      let intersection = screen.frame.intersection(frame)
      let area = intersection.width * intersection.height
      if area > bestIntersectionArea {
        bestIntersectionArea = area
        bestDisplayID = screen.displayID
      }
    }
    return bestDisplayID
  }

  private static func appKitGlobalRect(fromQuartzGlobalRect rect: CGRect) -> CGRect {
    let mainScreenHeight = NSScreen.screens.first(where: { $0.displayID == CGMainDisplayID() })?.frame.height
      ?? CGDisplayBounds(CGMainDisplayID()).height

    return CGRect(
      x: rect.origin.x,
      y: mainScreenHeight - rect.maxY,
      width: rect.width,
      height: rect.height
    )
  }

  private static func isQuickLookWindow(_ info: RawWindowInfo) -> Bool {
    let ownerName = info.ownerName?.lowercased() ?? ""
    if ownerName.contains("quicklook") {
      return true
    }

    guard let ownerPID = info.ownerPID else { return false }
    return NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier?.lowercased()
      == "com.apple.quicklook.quicklookuiservice"
  }

  nonisolated private static func rawWindowInfoList(includeOffscreen: Bool = false) -> [RawWindowInfo] {
    let options: CGWindowListOption = includeOffscreen
      ? [.optionAll, .excludeDesktopElements]
      : [.optionOnScreenOnly, .excludeDesktopElements]
    guard
      let rawWindowInfo = CGWindowListCopyWindowInfo(
        options,
        kCGNullWindowID
      ) as? [[String: Any]]
    else {
      return []
    }

    return rawWindowInfo.compactMap { windowInfo in
      guard let number = windowInfo[kCGWindowNumber as String] as? NSNumber else { return nil }
      let quartzBounds = (windowInfo[kCGWindowBounds as String] as? NSDictionary)
        .flatMap { CGRect(dictionaryRepresentation: $0)?.standardized }
      return RawWindowInfo(
        windowID: CGWindowID(number.uint32Value),
        layer: (windowInfo[kCGWindowLayer as String] as? NSNumber)?.intValue,
        quartzBounds: quartzBounds,
        alpha: (windowInfo[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0,
        ownerPID: (windowInfo[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        ownerName: windowInfo[kCGWindowOwnerName as String] as? String,
        title: windowInfo[kCGWindowName as String] as? String
      )
    }
  }
}
