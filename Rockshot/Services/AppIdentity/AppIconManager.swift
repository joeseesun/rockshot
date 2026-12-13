//
//  AppIconManager.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppIconStyle、AppIconUnlockEvaluator、PreferencesKeys、AppToastManager、
 *           PreferencesWindowController、NSApplication
 * [OUTPUT]: 对外提供 AppIconManager（@MainActor ObservableObject，管理当前图标应用、解锁统计、
 *           历史数据回溯、菜单栏联动开关与解锁通知弹窗）
 * [POS]: Services/AppIdentity 的图标状态总控。被 AppCoordinator 启动恢复、业务模块埋点、
 *        AppStatusBarController 菜单栏联动以及设置页（通用/关于）共同消费。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import Foundation

@MainActor
final class AppIconManager: ObservableObject {
  static let shared = AppIconManager()

  static let iconSelectionDidChangeNotification = Notification.Name("Rockshot.AppIconSelectionDidChange")

  @Published private(set) var selectedIcon: AppIconStyle
  @Published private(set) var syncMenuBarIcon: Bool
  @Published private(set) var progress: AppIconProgressSnapshot
  @Published private(set) var lastUnlockedIcon: AppIconStyle?

  private let defaults: UserDefaults
  private let isProductionSingleton: Bool
  private let calendar: Calendar

  init(
    defaults: UserDefaults = .standard,
    calendar: Calendar = .current,
    isProductionSingleton: Bool = false
  ) {
    self.defaults = defaults
    self.calendar = calendar
    self.isProductionSingleton = isProductionSingleton

    var loadedProgress = Self.loadSnapshot(from: defaults)
    loadedProgress.unlockedIcons = AppIconUnlockEvaluator.evaluatedUnlockedSet(for: loadedProgress)
    self.progress = loadedProgress

    let storedStyle = defaults.string(forKey: PreferencesKeys.appIconStyle)
      .flatMap(AppIconStyle.init(rawValue:)) ?? .rockDark
    self.selectedIcon = loadedProgress.unlockedIcons.contains(storedStyle) ? storedStyle : .rockDark

    if defaults.object(forKey: PreferencesKeys.appIconSyncMenuBar) == nil {
      self.syncMenuBarIcon = true
    } else {
      self.syncMenuBarIcon = defaults.bool(forKey: PreferencesKeys.appIconSyncMenuBar)
    }
  }

  /// 显式 nonisolated deinit 避免 macOS 13-15 下合成主线程 deinit 触发崩溃 (#668)。
  nonisolated deinit {}

  // MARK: - Queries

  /// 设置页展示顺序：4 款主线图标常驻展示，彩蛋款仅在解锁后现身。
  var visibleCatalog: [AppIconStyle] {
    AppIconStyle.allCases.filter { !$0.isSecretUntilUnlocked || isUnlocked($0) }
  }

  func isUnlocked(_ style: AppIconStyle) -> Bool {
    progress.unlockedIcons.contains(style)
  }

  func unlockProgress(for style: AppIconStyle) -> AppIconUnlockProgress {
    AppIconUnlockEvaluator.progress(for: style, snapshot: progress)
  }

  var unlockedCount: Int {
    progress.unlockedIcons.count
  }

  /// 当前生效的菜单栏模板图资源名（用于默认风格联动）。
  var effectiveMenuBarAssetName: String {
    syncMenuBarIcon ? selectedIcon.pairedMenuBarAssetName : AppIconStyle.rockDark.pairedMenuBarAssetName
  }

  private var previewCache: [AppIconStyle: NSImage] = [:]

  /// 返回指定款式的清晰预降采样预览图（256px Retina 抗锯齿，消除 1024px 直接缩放至 56pt 的锯齿）。
  func previewImage(for style: AppIconStyle) -> NSImage {
    if let cached = previewCache[style] {
      return cached
    }
    if let raw = NSImage(named: style.assetName) {
      let crisp = Self.makeCrispPreview(from: raw, pointSize: 128)
      previewCache[style] = crisp
      return crisp
    }
    if let appIcon = NSImage(named: NSImage.applicationIconName) {
      return appIcon
    }
    return NSImage(size: NSSize(width: 128, height: 128))
  }

  private static func makeCrispPreview(from source: NSImage, pointSize: CGFloat) -> NSImage {
    let pixelSize = Int(pointSize * 2)
    guard
      let cgSource = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return source
    }
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.draw(cgSource, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    guard let rendered = ctx.makeImage() else {
      return source
    }
    return NSImage(cgImage: rendered, size: NSSize(width: pointSize, height: pointSize))
  }

  var currentIconImage: NSImage {
    previewImage(for: selectedIcon)
  }

  // MARK: - Selection & Runtime Application

  /// 将当前已选图标应用到运行中的 Dock 与应用内图标，不修改 app bundle，保持公证签名完整。
  func applyCurrentIcon() {
    guard isProductionSingleton, !Self.isRunningUnderXCTest else { return }
    guard let app = NSApp else { return }

    if selectedIcon.isDefault {
      app.applicationIconImage = nil
    } else if let customImage = NSImage(named: selectedIcon.assetName) {
      app.applicationIconImage = customImage
    }
    postSelectionChange()
  }

  @discardableResult
  func selectIcon(_ style: AppIconStyle) -> Bool {
    guard isUnlocked(style) else { return false }
    guard selectedIcon != style else { return true }

    selectedIcon = style
    defaults.set(style.rawValue, forKey: PreferencesKeys.appIconStyle)
    applyCurrentIcon()
    return true
  }

  func setSyncMenuBarIcon(_ enabled: Bool) {
    guard syncMenuBarIcon != enabled else { return }
    syncMenuBarIcon = enabled
    defaults.set(enabled, forKey: PreferencesKeys.appIconSyncMenuBar)
    postSelectionChange()
  }

  // MARK: - Usage & Milestone Recording

  func recordCapture(date: Date = Date(), isRecording: Bool = false) {
    guard !shouldIgnoreProductionTelemetry else { return }
    var next = progress
    next.totalCaptures += 1
    next.recordActiveDay(date, calendar: calendar)
    if isRecording {
      next.triedSuperpowers.insert(.recordOrClipboardSearch)
    }
    commit(next, announceNewUnlocks: true)
  }

  func recordClipReuse(date: Date = Date()) {
    guard !shouldIgnoreProductionTelemetry else { return }
    var next = progress
    next.totalClipReuses += 1
    next.recordActiveDay(date, calendar: calendar)
    commit(next, announceNewUnlocks: true)
  }

  func recordSuperpower(_ superpower: AppIconSuperpower, date: Date = Date()) {
    guard !shouldIgnoreProductionTelemetry else { return }
    var next = progress
    let inserted = next.triedSuperpowers.insert(superpower).inserted
    let dayKey = AppIconProgressSnapshot.dayKey(for: date, calendar: calendar)
    let dayInserted = next.activeDayKeys.insert(dayKey).inserted
    guard inserted || dayInserted else { return }
    commit(next, announceNewUnlocks: true)
  }

  func recordStatsCardShared(date: Date = Date()) {
    guard !shouldIgnoreProductionTelemetry else { return }
    var next = progress
    next.hasSharedStatsCard = true
    next.recordActiveDay(date, calendar: calendar)
    commit(next, announceNewUnlocks: true)
  }

  /// 关于页彩蛋触发：返回 true 表示本次为首次解锁。
  @discardableResult
  func unlockEasterEgg(date: Date = Date()) -> Bool {
    let wasUnlocked = isUnlocked(.classicPixelR)
    var next = progress
    next.easterEggUnlocked = true
    next.recordActiveDay(date, calendar: calendar)
    commit(next, announceNewUnlocks: false)
    return !wasUnlocked
  }

  /// 启动时一次性回溯老用户的本地历史记录，让存量截图、录屏、剪贴复用与活跃天数直接计入成就。
  func backfillFromExistingHistory(
    captureDates: [Date],
    hasVideoCapture: Bool,
    clipReuseTotal: Int,
    clipDates: [Date],
    announce: Bool = true
  ) {
    guard !shouldIgnoreProductionTelemetry else { return }
    var next = progress
    let hadBackfilled = next.didBackfillHistory

    next.totalCaptures = max(next.totalCaptures, captureDates.count)
    next.totalClipReuses = max(next.totalClipReuses, clipReuseTotal)
    for date in captureDates {
      next.recordActiveDay(date, calendar: calendar)
    }
    for date in clipDates {
      next.recordActiveDay(date, calendar: calendar)
    }
    if hasVideoCapture {
      next.triedSuperpowers.insert(.recordOrClipboardSearch)
    }
    next.didBackfillHistory = true

    let changed = next != progress || !hadBackfilled
    guard changed else { return }
    commit(next, announceNewUnlocks: announce)
  }

  // MARK: - Persistence & Unlock Announcements

  private func commit(_ candidate: AppIconProgressSnapshot, announceNewUnlocks: Bool) {
    var updated = candidate
    let previouslyUnlocked = progress.unlockedIcons
    let evaluated = AppIconUnlockEvaluator.evaluatedUnlockedSet(for: updated)
    updated.unlockedIcons = evaluated

    let newlyUnlocked = evaluated.subtracting(previouslyUnlocked)
    progress = updated
    Self.saveSnapshot(updated, to: defaults)

    if let highlighted = AppIconStyle.allCases.last(where: { newlyUnlocked.contains($0) }) {
      lastUnlockedIcon = highlighted
      if announceNewUnlocks, isProductionSingleton, !Self.isRunningUnderXCTest {
        announceUnlock(newlyUnlocked: newlyUnlocked, highlighted: highlighted)
      }
    }
  }

  private func announceUnlock(newlyUnlocked: Set<AppIconStyle>, highlighted: AppIconStyle) {
    let message: String
    if newlyUnlocked.count == 1 {
      message = "已解锁新应用图标「\(highlighted.displayName)」"
    } else {
      message = "老朋友专属：已解锁 \(newlyUnlocked.count) 款限定应用图标"
    }

    AppToastManager.shared.show(
      message: message,
      style: .success,
      position: .bottomCenter,
      duration: 5.0,
      actionTitle: "去换图标",
      action: {
        PreferencesWindowController.shared.show(tab: .general)
      }
    )
  }

  private func postSelectionChange() {
    guard isProductionSingleton else { return }
    NotificationCenter.default.post(name: Self.iconSelectionDidChangeNotification, object: self)
  }

  private var shouldIgnoreProductionTelemetry: Bool {
    isProductionSingleton && Self.isRunningUnderXCTest
  }

  private static var isRunningUnderXCTest: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
  }

  private static func loadSnapshot(from defaults: UserDefaults) -> AppIconProgressSnapshot {
    guard let data = defaults.data(forKey: PreferencesKeys.appIconProgressSnapshot),
          let decoded = try? JSONDecoder().decode(AppIconProgressSnapshot.self, from: data) else {
      return AppIconProgressSnapshot()
    }
    return decoded
  }

  private static func saveSnapshot(_ snapshot: AppIconProgressSnapshot, to defaults: UserDefaults) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    guard let data = try? encoder.encode(snapshot) else { return }
    defaults.set(data, forKey: PreferencesKeys.appIconProgressSnapshot)
  }
}

extension AppIconManager {
  /// 生产单例专用构造，开启真实 Dock 切换与 Toast 播报。
  private convenience init() {
    self.init(defaults: .standard, calendar: .current, isProductionSingleton: true)
  }
}
