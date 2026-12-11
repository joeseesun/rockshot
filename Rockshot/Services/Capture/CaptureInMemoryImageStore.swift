//
//  CaptureInMemoryImageStore.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics、Foundation（NSLock / ProcessInfo）。
 * [OUTPUT]: 提供线程安全、有界短周期的 CaptureInMemoryImageStore.shared（store / entry / clearAll）。
 * [POS]: Services/Capture 的截后内存直传缓存；连接 ScreenCaptureManager、ScreenshotPresetAutoApplier、
 *        ClipboardHelper 与 AnnotateWindowController，消除新鲜截图的多余磁盘读取与 PNG 重复解码，
 *        并在 MemoryPressureCoordinator 内存压力事件时立即清空。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import Foundation

nonisolated final class CaptureInMemoryImageStore: @unchecked Sendable {
  static let shared = CaptureInMemoryImageStore()

  struct Entry: @unchecked Sendable {
    let cgImage: CGImage
    let scaleFactor: CGFloat
    let encodedData: Data?
    let storedAt: TimeInterval

    var logicalSize: CGSize {
      let resolvedScale = max(scaleFactor, 1)
      return CGSize(
        width: CGFloat(cgImage.width) / resolvedScale,
        height: CGFloat(cgImage.height) / resolvedScale
      )
    }

    func makeNSImage() -> NSImage {
      NSImage(cgImage: cgImage, size: logicalSize)
    }
  }

  /// Keep at most 4 recent captures in RAM and expire automatically after 30s.
  static let maxEntries = 4
  static let ttlSeconds: TimeInterval = 30.0

  private let lock = NSLock()
  private var entries: [URL: Entry] = [:]
  private var order: [URL] = []

  private init() {}

  func store(
    url: URL,
    cgImage: CGImage,
    scaleFactor: CGFloat,
    encodedData: Data?
  ) {
    let key = url.standardizedFileURL
    let now = ProcessInfo.processInfo.systemUptime
    let entry = Entry(
      cgImage: cgImage,
      scaleFactor: max(scaleFactor, 1),
      encodedData: encodedData,
      storedAt: now
    )
    lock.lock()
    purgeExpiredLocked(now: now)
    if let existingIndex = order.firstIndex(of: key) {
      order.remove(at: existingIndex)
    }
    entries[key] = entry
    order.append(key)
    while order.count > Self.maxEntries {
      let oldest = order.removeFirst()
      entries.removeValue(forKey: oldest)
    }
    lock.unlock()
  }

  func entry(for url: URL) -> Entry? {
    let key = url.standardizedFileURL
    let now = ProcessInfo.processInfo.systemUptime
    lock.lock()
    defer { lock.unlock() }
    purgeExpiredLocked(now: now)
    return entries[key]
  }

  func remove(for url: URL) {
    let key = url.standardizedFileURL
    lock.lock()
    entries.removeValue(forKey: key)
    if let idx = order.firstIndex(of: key) {
      order.remove(at: idx)
    }
    lock.unlock()
  }

  func clearAll() {
    lock.lock()
    entries.removeAll()
    order.removeAll()
    lock.unlock()
  }

  private func purgeExpiredLocked(now: TimeInterval) {
    guard !order.isEmpty else { return }
    var remaining: [URL] = []
    remaining.reserveCapacity(order.count)
    for key in order {
      if let entry = entries[key], (now - entry.storedAt) < Self.ttlSeconds {
        remaining.append(key)
      } else {
        entries.removeValue(forKey: key)
      }
    }
    order = remaining
  }
}
