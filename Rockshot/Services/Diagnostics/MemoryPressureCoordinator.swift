//
//  MemoryPressureCoordinator.swift
//  Rockshot
//
//  [INPUT]: DispatchSource.makeMemoryPressureSource、NSApplication 失活通知、各模块缓存单例
//  [OUTPUT]: MemoryPressureCoordinator.shared（start / stop / reclaimIdleMemory）、Notification.Name.rockshotMemoryPressureDidFire
//  [POS]: Services/Diagnostics 的全局低开销内存守护器。监听内核内存压力事件与应用空闲态，主动回收非可见窗口图层、缩略图冷缓存与临时识别缓存并调用 malloc_zone_pressure_relief 归还空闲堆页，零主线程轮询开销。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Darwin
import Foundation

extension Notification.Name {
  static let rockshotMemoryPressureDidFire = Notification.Name("rockshotMemoryPressureDidFire")
}

@MainActor
final class MemoryPressureCoordinator {
  static let shared = MemoryPressureCoordinator()

  private var pressureSource: DispatchSourceMemoryPressure?
  private var resignActiveObserver: NSObjectProtocol?
  private var idleReclaimTask: Task<Void, Never>?

  private init() {}

  func start() {
    guard pressureSource == nil else { return }

    let source = DispatchSource.makeMemoryPressureSource(
      eventMask: [.warning, .critical],
      queue: .main
    )
    source.setEventHandler { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        let flags = source.data
        let critical = flags.contains(.critical)
        DiagnosticLogger.shared.log(
          .info,
          .lifecycle,
          "System memory pressure received; reclaiming caches",
          context: ["critical": critical ? "true" : "false"]
        )
        self.reclaimMemory(aggressive: critical, fromSystemPressure: true)
      }
    }
    source.resume()
    pressureSource = source

    resignActiveObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.scheduleIdleReclaim()
      }
    }
  }

  func stop() {
    idleReclaimTask?.cancel()
    idleReclaimTask = nil
    pressureSource?.cancel()
    pressureSource = nil
    if let resignActiveObserver {
      NotificationCenter.default.removeObserver(resignActiveObserver)
      self.resignActiveObserver = nil
    }
  }

  /// Returns freed heap pages to the OS after a heavy window closes without evicting
  /// warm screenshot pools needed for the next capture.
  func reclaimIdleMemory() {
    reclaimMemory(aggressive: false, fromSystemPressure: false)
  }

  func reclaimMemory(aggressive: Bool, fromSystemPressure: Bool = true) {
    // Only evict the warm area-selection window pool & wallpaper blur/backdrop caches on
    // real kernel memory pressure (or AreaSelectionController's own 5-minute idle timer),
    // not 15s after switching back to another app between screenshots.
    if fromSystemPressure || aggressive {
      AreaSelectionController.shared.trimIdleWindowPool()
      InlineAreaAnnotateCoordinator.shared.trimIdleWindowPool()
      SystemWallpaperManager.shared.clearMemoryCaches(aggressive: aggressive)
      AnnotateExporter.clearWallpaperBlurCache()
      AnnotateBackdropRenderer.clearCache()
    }
    AppToastManager.shared.reclaimIdlePanelIfNeeded()
    ClipboardPanelController.shared.reclaimIdleResourcesIfHidden(aggressive: aggressive)
    ClipThumbnailCache.shared.trimMemory(aggressive: aggressive)
    CaptureInMemoryImageStore.shared.clearAll()
    VisionOCRWorker.terminateIdleHelper()
    if aggressive {
      AnnotateBackdropFlowField.clearCache()
      StampRasterCache.clearCache()
      AnnotateStampThumbnail.clearCache()
      HistoryThumbnailGenerator.shared.clearMemoryCache()
      OCRStructuredCache.shared.purgeExpired(forceAll: true)
    } else {
      OCRStructuredCache.shared.purgeExpired(forceAll: false)
    }
    NotificationCenter.default.post(name: .rockshotMemoryPressureDidFire, object: nil)
    malloc_zone_pressure_relief(nil, 0)
  }

  private func scheduleIdleReclaim() {
    idleReclaimTask?.cancel()
    idleReclaimTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 15_000_000_000)
      guard let self, !Task.isCancelled, !NSApp.isActive else { return }
      self.reclaimMemory(aggressive: false, fromSystemPressure: false)
    }
  }
}
