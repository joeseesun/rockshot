//
//  ClipboardMonitor.swift
//  Rockshot
//
//  [INPUT]: NSPasteboard.general 的 changeCount；ClipboardAccess（读取授权）；
//           RockshotPasteboardWrites（自写判定与面板回写跳过判定）；
//           AutomationClipboardWatcher.privateTypes（nspasteboard.org 隐私标记）；
//           ClipboardLibraryPreferences + ClipboardCapturePolicy；ClipboardSnapshotReader；ClipLibraryStore；PasteQueueManager
//  [OUTPUT]: ClipboardMonitor（start/stop、暂停/定时暂停、跳过下一次、@Published readAccess / pausedUntil）
//  [POS]: ClipboardLibrary 服务的唯一采集入口，由 AppCoordinator 启动。
//         轮询 changeCount 与 accessBehavior 都不触发系统询问；只有读内容会。
//         只在「始终允许」或本进程刚写入（shouldSkipClipboardLibrary == false）时读内容；
//         读取前后均经 ClipboardCapturePolicy 按模式、类型、体积、像素与应用规则过滤。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine

@MainActor
final class ClipboardMonitor: ObservableObject {
  static let shared = ClipboardMonitor()

  /// 与 AutomationClipboardWatcher 一致：显式 nonisolated deinit，规避 macOS 13–15 的回部署崩溃。
  nonisolated deinit {}

  static let pollInterval: TimeInterval = 0.5
  static let timedPauseInterval: TimeInterval = 30 * 60

  /// 暂停状态：仅本次运行有效，重启自动恢复；手动恢复时同步清理定时恢复计时器。
  @Published var isPaused = false {
    didSet {
      if !isPaused {
        clearPauseTimer()
      }
    }
  }
  /// 定时暂停的截止时间；无限期手动暂停时为 nil。
  @Published private(set) var pausedUntil: Date?
  /// 剪贴板读取授权。不是 .allowed 时不采集，面板与偏好页据此显示引导。
  @Published private(set) var readAccess: ClipboardReadAccess = .allowed

  private let pasteboard: NSPasteboard
  private let store: ClipLibraryStore
  private let defaults: UserDefaults
  private let isOwnedWrite: (Int) -> Bool
  private let shouldSkipWrite: (Int) -> Bool
  private let isLiveCollecting: @MainActor () -> Bool
  private var timer: Timer?
  private var pauseTimer: Timer?
  private var lastChangeCount: Int
  private var skipNext = false
  private var defaultsObserver: NSObjectProtocol?

  init(
    pasteboard: NSPasteboard = .general,
    store: ClipLibraryStore? = nil,
    defaults: UserDefaults = .standard,
    isOwnedWrite: @escaping (Int) -> Bool = { RockshotPasteboardWrites.isOwned(changeCount: $0) },
    shouldSkipWrite: @escaping (Int) -> Bool = { RockshotPasteboardWrites.shouldSkipClipboardLibrary(changeCount: $0) },
    isLiveCollecting: @escaping @MainActor () -> Bool = { PasteQueueManager.shared.isCollecting }
  ) {
    self.pasteboard = pasteboard
    self.store = store ?? .shared
    self.defaults = defaults
    self.isOwnedWrite = isOwnedWrite
    self.shouldSkipWrite = shouldSkipWrite
    self.isLiveCollecting = isLiveCollecting
    lastChangeCount = pasteboard.changeCount
  }

  var isRunning: Bool { timer != nil }

  /// 距离定时暂停恢复还剩多少分钟（向上取整，至少 1）。
  var remainingPauseMinutes: Int? {
    guard isPaused, let pausedUntil else { return nil }
    let remaining = pausedUntil.timeIntervalSinceNow
    guard remaining > 0 else { return nil }
    return max(1, Int(ceil(remaining / 60)))
  }

  /// 按偏好启停；偏好变化时自动跟随。
  func startIfEnabled() {
    applyEnabledPreference()
    guard defaultsObserver == nil else { return }
    defaultsObserver = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.applyEnabledPreference() }
    }
  }

  private func applyEnabledPreference() {
    if ClipboardLibraryPreferences.isEnabled(defaults) {
      start()
    } else {
      stop()
    }
  }

  func start() {
    guard timer == nil else { return }
    // 启动时剪贴板里已有的内容不入库，避免把旧内容当成新复制。
    lastChangeCount = pasteboard.changeCount
    refreshReadAccess()
    let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll(asyncLargePayloads: true) }
    }
    timer.tolerance = Self.pollInterval * 0.4
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    DiagnosticLogger.shared.log(.info, .clipboard, "Clipboard monitor started")
  }

  func stop() {
    guard timer != nil else { return }
    timer?.invalidate()
    timer = nil
    DiagnosticLogger.shared.log(.info, .clipboard, "Clipboard monitor stopped")
  }

  /// 定时暂停指定秒数（例如 30 分钟），到期自动恢复。
  func pause(for duration: TimeInterval) {
    clearPauseTimer()
    guard duration > 0 else {
      isPaused = true
      return
    }
    pausedUntil = Date().addingTimeInterval(duration)
    isPaused = true
    let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.resume() }
    }
    timer.tolerance = min(15, duration * 0.05)
    RunLoop.main.add(timer, forMode: .common)
    pauseTimer = timer
  }

  func resume() {
    clearPauseTimer()
    isPaused = false
  }

  private func clearPauseTimer() {
    pauseTimer?.invalidate()
    pauseTimer = nil
    pausedUntil = nil
  }

  /// 下一次复制不入库（菜单里的“忽略下一次复制”）。
  func ignoreNextCopy() {
    skipNext = true
  }

  // ============================================================
  // MARK: - Poll
  // ============================================================

  /// 系统设置里改了授权不会通知 app；面板唤出、app 激活时调用。
  func refreshReadAccess() {
    let access = ClipboardAccess.current(pasteboard)
    if access != readAccess { readAccess = access }
  }

  func poll(asyncLargePayloads: Bool = false) {
    if isPaused, let pausedUntil, pausedUntil <= Date() {
      resume()
    }
    let count = pasteboard.changeCount
    guard count != lastChangeCount else { return }
    lastChangeCount = count

    let isRockshotWrite = isOwnedWrite(count)

    // 未获「始终允许」时读外部分复制会让系统每次复制都弹询问，宁可不采集；
    // 本进程刚写入剪贴板的内容读回不弹询问，允许按策略入库。
    refreshReadAccess()
    guard readAccess.canCapture || isRockshotWrite else { return }

    if skipNext {
      skipNext = false
      return
    }
    guard !isPaused, !shouldSkipWrite(count) else { return }

    let types = Set(pasteboard.types ?? [])
    guard !types.isEmpty,
          types.isDisjoint(with: AutomationClipboardWatcher.privateTypes),
          types.isDisjoint(with: AutomationClipboardWatcher.remoteClipboardTypes) else { return }

    let rules = ClipboardLibraryPreferences.captureRules(defaults)
    let frontmost = NSWorkspace.shared.frontmostApplication
    guard ClipboardCapturePolicy.shouldPollSourceApp(
      bundleID: frontmost?.bundleIdentifier,
      isRockshotWrite: isRockshotWrite,
      rules: rules
    ) else {
      return
    }

    // Rockshot 主动写入（如截图/标注/OCR）标为 Rockshot；面板回写已在上面跳过。
    // 自己在前台但非 RockshotPasteboardWrites 的情况（如用户在搜索框内手动复制）来源未知，不记成 Rockshot。
    let isSelf = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    let sourceApp: NSRunningApplication? = isRockshotWrite ? .current : (isSelf ? nil : frontmost)
    guard let rawSnapshot = ClipboardSnapshotReader.read(from: pasteboard, sourceApp: sourceApp),
          let snapshot = ClipboardCapturePolicy.apply(
            rawSnapshot,
            isRockshotWrite: isRockshotWrite,
            isLiveCollecting: isLiveCollecting(),
            rules: rules
          )
    else { return }
    if asyncLargePayloads && (snapshot.hasImageData || snapshot.totalBytes > 65_536) {
      store.ingestAsync(snapshot)
    } else {
      store.ingest(snapshot)
    }
  }
}
