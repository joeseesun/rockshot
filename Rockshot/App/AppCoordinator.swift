//
//  AppCoordinator.swift
//  Rockshot
//
//  [INPUT]: AppEnvironment、RockshotRecommendedDefaults、RockshotDefaultOnFeatures、CLIServer、AutomationStore、SparkleUpdater
//  [OUTPUT]: AppCoordinator（应用启动编排、默认开启项落地、配置同步与退出清理）
//  [POS]: Rockshot/App 的生命周期总管，由 AppDelegate 驱动，统一串联首启引导、推荐默认值、CLI 服务与自动化快捷键注册
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import Foundation
import RockshotCLIProtocol

@MainActor
final class AppCoordinator {
  private let environment: AppEnvironment
  private var observers: [NSObjectProtocol] = []
  private var automationShortcutsSubscription: AnyCancellable?

  init(environment: AppEnvironment) {
    self.environment = environment
    AutomationLauncher.shared.captureStarter = environment.screenCaptureViewModel
    // Custom uploaders resolve `{secret:NAME}` from the automation secret store.
    CustomUploaderSecrets.provider = AutomationSecretStore.shared
    AutomationNotificationRouter.install()
  }

  func applicationDidFinishLaunching() {
    AppIdentityManager.shared.refreshInBackground(force: false)
    let didCrash = CrashSentinel.shared.checkAndReset()
    DiagnosticLogger.shared.startSession()
    DiagnosticLogger.shared.log(
      .info,
      .lifecycle,
      "App launch sequence started",
      context: ["previousCrash": didCrash ? "true" : "false"]
    )
    LegacyLicenseCleanupService.shared.runIfNeeded()
    // 预载截图快门与复制/保存微交互音效，首次点击零延迟。
    SoundManager.warmUp()
    // The default after-capture automations own the matrix from here on: load
    // (or migrate) them before anything, a config import included, writes it.
    _ = AutomationStore.shared
    // Finder ▸ Quick Actions / Services ▸ "Run Rockshot Automation…".
    AutomationServicesProvider.shared.install()
    // Event triggers (milestone 7): watchers start only for automations that use them.
    AutomationEventMonitor.shared.start()
    #if DEBUG
      AutomationRunHUDController.shared.runDemoIfRequested()
    #endif

    let defaults = UserDefaults.standard
    RockshotRecommendedDefaults.registerDefaults(defaults)

    let isFreshInstall = RockshotDefaultOnFeatures.isFreshInstall(defaults)
    let configurationAutoImportResult = applyUserConfigurationIfNeeded()
    if isFreshInstall {
      RockshotDefaultOnFeatures.noteFreshInstall(
        hasUserConfigFile: configurationAutoImportResult.status != .skippedMissingFile,
        defaults: defaults
      )
    }
    let didMigrateRecommendedDefaults = RockshotRecommendedDefaults.bootstrap(userDefaults: defaults)
    startConfigurationSync(
      after: configurationAutoImportResult,
      forceSync: didMigrateRecommendedDefaults
    )

    LogCleanupScheduler.shared.start()
    RecordingMetadataCleanupScheduler.shared.start()
    CaptureHistoryRetentionService.shared.start()
    MemoryPressureCoordinator.shared.start()
    // 剪贴板历史：清理过期项 → 开始监听 → 为图片补齐识别文字
    ClipLibraryStore.shared.startRetentionSchedule()
    ClipboardMonitor.shared.startIfEnabled()
    ClipOCRIndexer.shared.start()
    InstantReplayService.shared.startObservingPreferences()
    DiagnosticLogger.shared.log(.debug, .lifecycle, "Background schedulers started")

    AppStatusBarController.shared.setup(
      viewModel: environment.screenCaptureViewModel,
      updater: UpdaterManager.shared.updater,
      didCrash: didCrash && DiagnosticLogger.shared.isEnabled
    )
    AppIconManager.shared.applyCurrentIcon()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
      let captures = CaptureHistoryStore.shared.records
      let clips = ClipLibraryStore.shared.records
      let clipReuseTotal = clips.reduce(0) { $0 + $1.useCount }
      AppIconManager.shared.backfillFromExistingHistory(
        captureDates: captures.map(\.capturedAt),
        hasVideoCapture: captures.contains { $0.captureType == .video },
        clipReuseTotal: clipReuseTotal,
        clipDates: clips.map(\.createdAt),
        announce: true
      )
    }
    DiagnosticLogger.shared.log(
      .debug,
      .ui,
      "Status bar controller configured",
      context: ["crashPrompt": (didCrash && DiagnosticLogger.shared.isEnabled) ? "true" : "false"]
    )

    CLIServer.shared.startIfEnabled()
    // 开机启动（仅新装）与 rockshot 命令默认开启，用户关过的不覆盖。
    RockshotDefaultOnFeatures.applyIfNeeded(defaults: defaults)
    UpdaterManager.shared.announcePostUpdateIfNeeded(defaults: defaults)
    // Shortcuts / Spotlight list automations by name; refresh when they change.
    automationShortcutsSubscription = AutomationStore.shared.$automations
      .map { automations in automations.map { [$0.id.uuidString, $0.displayName, "\($0.externalInvocation)", "\($0.isEnabled)"] } }
      .removeDuplicates()
      .debounce(for: .seconds(1), scheduler: RunLoop.main)
      .sink { _ in AutomationIntentSupport.refreshAppShortcuts() }

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      DiagnosticLogger.shared.log(.debug, .ui, "Splash presentation scheduled")
      self.presentStartupExperience(configurationAutoImportResult: configurationAutoImportResult)
    }

    observeNotifications()
  }

  func applicationWillTerminate() {
    AutomationRunLog.shared.flush()
    flushConfigurationSyncBeforeTermination()
    CLIServer.shared.shutdown()
    DiagnosticLogger.shared.log(.info, .lifecycle, "App terminated normally")
    CrashSentinel.shared.markTerminated()
    LogCleanupScheduler.shared.stop()
    RecordingMetadataCleanupScheduler.shared.stop()
    MemoryPressureCoordinator.shared.stop()
    RockshotConfigurationSyncCoordinator.shared.stop()

    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
    observers.removeAll()
  }

  func handleDeepLink(_ url: URL) {
    RockshotDeepLinkHandler(screenCaptureViewModel: environment.screenCaptureViewModel)
      .handle(url)
  }

  private func observeNotifications() {
    let onboardingObserver = NotificationCenter.default.addObserver(
      forName: .showOnboarding,
      object: nil,
      queue: .main
    ) { _ in
      Task { @MainActor in
        DiagnosticLogger.shared.log(.info, .ui, "Onboarding requested from notification")
        SplashWindowController.shared.show(forceOnboarding: true)
      }
    }

    observers.append(onboardingObserver)
    DiagnosticLogger.shared.log(
      .debug,
      .lifecycle,
      "App notifications observed",
      context: ["observerCount": "\(observers.count)"]
    )
  }

  private func applyUserConfigurationIfNeeded() -> RockshotConfigurationAutoImportResult {
    let result = RockshotConfigurationAutoImporter.applyIfNeededOnLaunch()
    let context = [
      "file": result.fileURL.path,
      "changes": "\(result.appliedChangeCount)",
      "warnings": "\(result.warningCount)",
      "errors": "\(result.errorCount)"
    ]

    switch result.status {
    case .applied:
      DiagnosticLogger.shared.log(
        .info,
        .preferences,
        "TOML configuration auto-applied",
        context: context
      )
    case .failed:
      var failedContext = context
      if let errorMessage = result.errorMessage {
        failedContext["error"] = errorMessage
      }
      DiagnosticLogger.shared.log(
        .warning,
        .preferences,
        "TOML configuration auto-apply failed",
        context: failedContext
      )
    case .skippedMissingFile:
      DiagnosticLogger.shared.log(
        .debug,
        .preferences,
        "TOML configuration auto-apply skipped; file missing",
        context: ["file": result.fileURL.path]
      )
    case .skippedPermissionRequired:
      DiagnosticLogger.shared.log(
        .debug,
        .preferences,
        "TOML configuration auto-apply skipped; folder access required",
        context: ["file": result.fileURL.path]
      )
    case .skippedUnchanged:
      DiagnosticLogger.shared.log(
        .debug,
        .preferences,
        "TOML configuration auto-apply skipped; file unchanged",
        context: ["file": result.fileURL.path]
      )
    }

    return result
  }

  private func startConfigurationSync(
    after autoImportResult: RockshotConfigurationAutoImportResult,
    forceSync: Bool = false
  ) {
    let coordinator = RockshotConfigurationSyncCoordinator.shared
    coordinator.start()

    guard forceSync || autoImportResult.status != .applied else { return }
    coordinator.scheduleSync(reason: forceSync ? .defaultsChanged : .appLaunch)
  }

  private func flushConfigurationSyncBeforeTermination() {
    do {
      try RockshotConfigurationSyncCoordinator.shared.flushPendingSync(reason: .appTerminate)
    } catch {
      DiagnosticLogger.shared.logError(
        .preferences,
        error,
        "TOML configuration sync before termination failed"
      )
    }
  }

  private func presentStartupExperience(
    configurationAutoImportResult: RockshotConfigurationAutoImportResult
  ) {
    if shouldPresentConfigurationAccessOnboarding(for: configurationAutoImportResult) {
      UserDefaults.standard.set(true, forKey: PreferencesKeys.configurationAccessOnboardingPrompted)
      DiagnosticLogger.shared.log(.info, .ui, "Configuration access onboarding scheduled")
      SplashWindowController.shared.showConfigurationAccess()
      return
    }

    // Started in the background by `rockshot`: stay out of the way. Onboarding
    // still shows when incomplete, because the CLI cannot capture until it is done.
    if Self.wasLaunchedByCLI, OnboardingFlowView.hasCompletedOnboarding {
      DiagnosticLogger.shared.log(.info, .lifecycle, "Launched by CLI; skipping splash and feature intro")
      return
    }

    SplashWindowController.shared.show()
    UserDefaults.standard.removeObject(forKey: "hasSeenSmartElementIntro")

    SystemScreenshotConflictGuard.shared.scheduleStartupCheckIfNeeded(
      isOnboardingCompleted: OnboardingFlowView.hasCompletedOnboarding,
      launchedByCLI: Self.wasLaunchedByCLI
    )
  }

  private static var wasLaunchedByCLI: Bool {
    ProcessInfo.processInfo.arguments.contains(CLILaunchArguments.launchedByCLI)
  }

  private func shouldPresentConfigurationAccessOnboarding(
    for result: RockshotConfigurationAutoImportResult
  ) -> Bool {
    guard result.status == .skippedPermissionRequired else {
      return false
    }

    guard OnboardingFlowView.hasCompletedOnboarding else {
      return false
    }

    return !UserDefaults.standard.bool(forKey: PreferencesKeys.configurationAccessOnboardingPrompted)
  }
}
