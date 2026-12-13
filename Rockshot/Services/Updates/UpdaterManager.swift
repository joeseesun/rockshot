//
//  UpdaterManager.swift
//  Rockshot
//
//  [INPUT]: Sparkle（SPUStandardUpdaterController / SPUUpdaterDelegate / SPUStandardUserDriverDelegate）、
//           PreferencesUpdateStatus、AppToastManager、ReleaseNotesCatalog、ReleaseNotesWindowController
//  [OUTPUT]: UpdateChannel、UpdaterManager（Gentle Reminders 无打扰后台提醒、默认静默预下载、升级后更新说明轻提示）
//  [POS]: Services/Updates 的唯一 Sparkle 协调中心，保证菜单栏常驻应用后台检查不抢焦点、更新丝滑且升级后可查阅更新内容
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Foundation
import Sparkle

/// Sparkle update channel. Stable is the default; beta opts into pre-release builds.
enum UpdateChannel: String, CaseIterable {
  case stable
  case beta
}

final class UpdaterManager: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
  static let shared = UpdaterManager()

  /// Sparkle's own UserDefaults key for `automaticallyDownloadsUpdates`.
  private static let sparkleAutoDownloadKey = "SUAutomaticallyUpdate"

  /// Current channel from UserDefaults; missing or invalid value resolves to stable.
  static var channel: UpdateChannel {
    UpdateChannel(rawValue: UserDefaults.standard.string(forKey: PreferencesKeys.updateChannel) ?? "") ?? .stable
  }

  private(set) var controller: SPUStandardUpdaterController!

  var updater: SPUUpdater {
    controller.updater
  }

  private override init() {
    super.init()
    controller = SPUStandardUpdaterController(
      startingUpdater: true,
      updaterDelegate: self,
      userDriverDelegate: self
    )
    applyDefaultSilentDownloadIfNeeded()
    DiagnosticLogger.shared.log(.info, .update, "Updater initialized with gentle reminders")
  }

  /// 默认开启一次后台自动预下载（用户未显式配置过时），让更新在后台静默下好、点击即可秒级重启替换。
  func applyDefaultSilentDownloadIfNeeded(defaults: UserDefaults = .standard) {
    guard !defaults.bool(forKey: PreferencesKeys.autoDownloadDefaultApplied) else { return }
    defaults.set(true, forKey: PreferencesKeys.autoDownloadDefaultApplied)
    if defaults.object(forKey: Self.sparkleAutoDownloadKey) == nil {
      updater.automaticallyDownloadsUpdates = true
      DiagnosticLogger.shared.log(.info, .update, "Enabled default background update pre-download")
    }
  }

  /// 启动后检查是否刚完成版本升级；老用户升到新版本时以非抢焦点轻提示展示「查看更新说明」。
  @MainActor
  func announcePostUpdateIfNeeded(defaults: UserDefaults = .standard) {
    let current = ReleaseNotesCatalog.currentShortVersion
    let lastSeen = defaults.string(forKey: PreferencesKeys.lastSeenAppVersion)
    let onboardingCompleted = defaults.bool(forKey: PreferencesKeys.onboardingCompleted)

    if !onboardingCompleted {
      // 新装用户引导尚未完成：静默记下当前版本，避免引导结束后误弹“已更新”。
      defaults.set(current, forKey: PreferencesKeys.lastSeenAppVersion)
      return
    }

    guard let upgradedVersion = ReleaseNotesCatalog.upgradeVersionToAnnounce(
      currentVersion: current,
      lastSeenVersion: lastSeen,
      onboardingCompleted: onboardingCompleted
    ) else {
      return
    }

    defaults.set(upgradedVersion, forKey: PreferencesKeys.lastSeenAppVersion)
    DiagnosticLogger.shared.log(.info, .update, "Post-update banner triggered for v\(upgradedVersion)")

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
      AppToastManager.shared.show(
        message: "已更新至 Rockshot v\(upgradedVersion)",
        style: .success,
        position: .topCenter,
        duration: 7.0,
        variant: .regular,
        actionTitle: "查看更新说明",
        action: {
          ReleaseNotesWindowController.shared.show()
        }
      )
    }
  }

  func checkForUpdates() {
    DiagnosticLogger.shared.log(.info, .update, "Manual check for updates triggered")
    updater.checkForUpdates()
  }

  // ============================================================
  // MARK: - SPUStandardUserDriverDelegate (Gentle Reminders)
  // ============================================================

  var supportsGentleScheduledUpdateReminders: Bool {
    true
  }

  func standardUserDriverShouldHandleShowingScheduledUpdate(
    _ update: SUAppcastItem,
    andInImmediateFocus immediateFocus: Bool
  ) -> Bool {
    let version = update.displayVersionString
    Task { @MainActor in
      PreferencesUpdateStatus.shared.didFind(version: version)
    }
    // 后台常驻菜单栏时绝不强行弹出模态更新窗打断用户，改为顶部轻巧非抢焦点提示。
    guard !immediateFocus else { return true }

    DiagnosticLogger.shared.log(.info, .update, "Gentle update reminder shown for v\(version)")
    Task { @MainActor in
      AppToastManager.shared.show(
        message: "发现新版本 Rockshot v\(version)",
        style: .info,
        position: .topCenter,
        duration: 6.5,
        variant: .regular,
        actionTitle: "查看更新",
        action: {
          UpdaterManager.shared.checkForUpdates()
        }
      )
    }
    return false
  }

  func standardUserDriverWillHandleShowingUpdate(
    _ handleShowingUpdate: Bool,
    forUpdate update: SUAppcastItem,
    state: SPUUserUpdateState
  ) {
    let version = update.displayVersionString
    DiagnosticLogger.shared.log(
      .info, .update,
      "User driver showing update=\(handleShowingUpdate) for v\(version) (downloaded=\(state.stage == .downloaded))"
    )
  }

  func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
    DiagnosticLogger.shared.log(.debug, .update, "User attended to update v\(update.displayVersionString)")
  }

  // ============================================================
  // MARK: - SPUUpdaterDelegate
  // ============================================================

  func allowedChannels(for updater: SPUUpdater) -> Set<String> {
    let channel = Self.channel
    DiagnosticLogger.shared.log(.info, .update, "Allowed channels: \(channel == .beta ? "[beta]" : "[] (stable)")")
    return channel == .beta ? ["beta"] : []
  }

  func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
    let count = appcast.items.count
    DiagnosticLogger.shared.log(.info, .update, "Appcast loaded: \(count) item(s)")
  }

  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
    let version = item.displayVersionString
    let build = item.versionString
    DiagnosticLogger.shared.log(.info, .update, "Update available: v\(version) (\(build))")
    Task { @MainActor in
      PreferencesUpdateStatus.shared.didFind(version: version)
    }
  }

  func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
    let nsError = error as NSError
    let isRealError = !(nsError.domain == SUSparkleErrorDomain && nsError.code == 1001)
    DiagnosticLogger.shared.log(
      isRealError ? .warning : .info,
      .update,
      isRealError
        ? "No update found: \(error.localizedDescription) [code=\(nsError.code), domain=\(nsError.domain)]"
        : "Already on latest version"
    )
    Task { @MainActor in
      PreferencesUpdateStatus.shared.didNotFind(isError: isRealError)
    }
  }

  func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
    let version = item.displayVersionString
    DiagnosticLogger.shared.log(.info, .update, "Downloaded update: v\(version)")
  }

  func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
    let version = item.displayVersionString
    DiagnosticLogger.shared.log(.info, .update, "Installing update: v\(version)")
  }

  private static let websiteDownloadURL = URL(string: "https://rockshot.qiaomu.ai")!

  func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
    let nsError = error as NSError
    // Sparkle invokes didAbortWithError with code 1001 after a manual "already up to date" check,
    // and 4007 when the user explicitly cancels installation.
    if nsError.domain == SUSparkleErrorDomain && (nsError.code == 1001 || nsError.code == 4007) {
      return
    }
    DiagnosticLogger.shared.log(
      .error, .update,
      "Update aborted: \(nsError.localizedDescription) [code=\(nsError.code), domain=\(nsError.domain), info=\(nsError.userInfo)]"
    )
    Task { @MainActor in
      PreferencesUpdateStatus.shared.didNotFind(isError: true)
      AppToastManager.shared.show(
        message: "检查更新失败，可直接前往官网获取最新版",
        style: .warning,
        position: .topCenter,
        duration: 8.0,
        variant: .regular,
        actionTitle: "前往官网",
        action: {
          NSWorkspace.shared.open(Self.websiteDownloadURL)
        }
      )
    }
  }

  func updater(_ updater: SPUUpdater, didCancelInstallUpdateOnQuit item: SUAppcastItem) {
    let version = item.displayVersionString
    DiagnosticLogger.shared.log(.warning, .update, "User cancelled install on quit: v\(version)")
  }
}
