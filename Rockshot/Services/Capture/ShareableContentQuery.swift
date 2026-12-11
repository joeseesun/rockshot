//
//  ShareableContentQuery.swift
//  Rockshot
//
//  ScreenCaptureKit shareable-content queries used by screenshot flows
//

import AppKit
import Foundation
import ScreenCaptureKit

nonisolated enum ShareableContentQuery {
  private final class CacheBox: @unchecked Sendable {
    private let lock = NSLock()
    private var content: SCShareableContent?
    private var fetchedAt: TimeInterval = 0
    private var observersInstalled = false

    func claimObserverInstallation() -> Bool {
      lock.withLock {
        guard !observersInstalled else { return false }
        observersInstalled = true
        return true
      }
    }

    func cached(ttl: TimeInterval) -> SCShareableContent? {
      let now = ProcessInfo.processInfo.systemUptime
      return lock.withLock {
        guard let content, (now - fetchedAt) < ttl else { return nil }
        return content
      }
    }

    func store(_ fresh: SCShareableContent) {
      let now = ProcessInfo.processInfo.systemUptime
      lock.withLock {
        content = fresh
        fetchedAt = now
      }
    }

    func clear() {
      lock.withLock {
        content = nil
        fetchedAt = 0
      }
    }
  }

  static let defaultCacheTTL: TimeInterval = 8.0
  private static let cache = CacheBox()

  /// Invalidates the short-lived `SCShareableContent` cache (triggered automatically on Space
  /// and app-activation/visibility changes, and callable from tests).
  static func invalidateCache() {
    cache.clear()
  }

  private static func installInvalidationObserversIfNeeded() {
    guard cache.claimObserverInstallation() else { return }

    let workspaceCenter = NSWorkspace.shared.notificationCenter
    let names: [Notification.Name] = [
      NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didActivateApplicationNotification,
      NSWorkspace.didHideApplicationNotification,
      NSWorkspace.didUnhideApplicationNotification,
    ]
    for name in names {
      workspaceCenter.addObserver(forName: name, object: nil, queue: nil) { _ in
        invalidateCache()
      }
    }
  }

  /// On-screen windows only, desktop windows included.
  ///
  /// Uses a short 8s TTL cache invalidated on Space/app transitions to eliminate redundant
  /// 45–240ms WindowServer enumerations during back-to-back captures.
  /// Screenshot flows must not use `SCShareableContent.current`: it also walks every
  /// off-screen window of every process, which takes seconds once WindowServer holds
  /// thousands of them, and the synchronous mouse-up grab queues behind that fetch
  /// (issue #838).
  static func onScreen(useCache: Bool = true) async throws -> SCShareableContent {
    installInvalidationObserversIfNeeded()
    if useCache, let cached = cache.cached(ttl: defaultCacheTTL) {
      return cached
    }
    let fresh = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    cache.store(fresh)
    return fresh
  }

  /// Content prefetched for a capture. On-screen only, except for standard prefetches
  /// before macOS 14.4: there `ownApplications(in:)` could only recover Rockshot through a
  /// full enumeration after the mouse is released, so the full one stays up front.
  static func forCapturePrefetch(includeDesktopWindows: Bool) async throws -> SCShareableContent {
    if !includeDesktopWindows, #unavailable(macOS 14.4) {
      return try await SCShareableContent.current
    }
    return try await onScreen()
  }

  /// Rockshot's own entry for an app-level capture filter.
  ///
  /// `onScreen()` lists only apps that own an on-screen window, so a menu-bar-only Rockshot
  /// is usually missing from it. The filter still needs the entry: excluding the app also
  /// covers windows it shows after the content was fetched.
  static func ownApplications(in content: SCShareableContent) async throws -> [SCRunningApplication] {
    guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
    return try await matches(
      in: content.applications,
      where: { $0.bundleIdentifier == bundleID },
      otherwiseSearching: { try await contentListingOwnApplication().applications }
    )
  }

  /// `listed` entries passing `isIncluded`; only when there are none, the entries passing it
  /// from `fallback`, which is therefore never queried for an app that is already listed.
  static func matches<Element>(
    in listed: [Element],
    where isIncluded: (Element) -> Bool,
    otherwiseSearching fallback: () async throws -> [Element]
  ) async rethrows -> [Element] {
    let found = listed.filter(isIncluded)
    guard found.isEmpty else { return found }
    return try await fallback().filter(isIncluded)
  }

  /// macOS 14.4+ can list just this process, at a cost independent of how many windows
  /// other processes own. Earlier releases only offer the full enumeration.
  private static func contentListingOwnApplication() async throws -> SCShareableContent {
    if #available(macOS 14.4, *), let content = try? await currentProcessContent() {
      return content
    }
    return try await SCShareableContent.current
  }

  @available(macOS 14.4, *)
  private static func currentProcessContent() async throws -> SCShareableContent {
    try await withCheckedThrowingContinuation { continuation in
      SCShareableContent.getCurrentProcessShareableContent { content, error in
        if let content {
          continuation.resume(returning: content)
        } else {
          continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
        }
      }
    }
  }
}
