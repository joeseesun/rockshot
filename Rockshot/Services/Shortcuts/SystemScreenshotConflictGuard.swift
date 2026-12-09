//
//  SystemScreenshotConflictGuard.swift
//  Rockshot
//
//  [INPUT]: SystemScreenshotShortcutManager（实时系统截图热键冲突检测与批量接管）；AppToastManager（顶部可操作轻提示）
//  [OUTPUT]: SystemScreenshotConflictGuard（全局快捷键触发时的运行时撞键拦停与启动期主动提醒）
//  [POS]: 位于全局快捷键分发与 macOS 系统截图热键之间的运行时边界守卫，防止 Rockshot 选区浮层叠在系统 screencaptureui 下方造成假死，
//         并提供一键接管或跳转系统设置的闭环入口。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

@MainActor
final class SystemScreenshotConflictGuard {

  typealias ToastPresenter = @MainActor (
    _ message: String,
    _ style: AppToastStyle,
    _ duration: TimeInterval,
    _ actionTitle: String?,
    _ action: (@MainActor () -> Void)?
  ) -> Void

  static let shared = SystemScreenshotConflictGuard()

  private let manager: SystemScreenshotShortcutManager
  private let showToast: ToastPresenter
  private let openSettings: @MainActor () -> Void
  private let startupDelayNanoseconds: UInt64

  private var hasScheduledStartupCheck = false
  private var startupCheckTask: Task<Void, Never>?

  init(
    manager: SystemScreenshotShortcutManager? = nil,
    showToast: @escaping ToastPresenter = { message, style, duration, actionTitle, action in
      AppToastManager.shared.show(
        message: message,
        style: style,
        position: .topCenter,
        duration: duration,
        actionTitle: actionTitle,
        action: action
      )
    },
    openSettings: (@MainActor () -> Void)? = nil,
    startupDelayNanoseconds: UInt64 = 1_200_000_000
  ) {
    let resolvedManager = manager ?? .shared
    self.manager = resolvedManager
    self.showToast = showToast
    self.openSettings = openSettings ?? { resolvedManager.openSystemScreenshotSettings() }
    self.startupDelayNanoseconds = startupDelayNanoseconds
  }

  /// 检查即将执行的全局快捷键是否正与启用中的 macOS 系统截图快捷键撞键。
  /// 命中冲突时返回 true 阻止叠层并弹出顶部操作提示；无冲突时走热路径零 I/O 返回 false。
  func blockIfConflicting(action: ShortcutAction) -> Bool {
    guard let conflict = manager.activeConflict(for: action) else {
      return false
    }

    let shortcutDisplay = conflict.shortcut.displayString
    DiagnosticLogger.shared.log(
      .warning,
      .action,
      "Blocked capture shortcut due to live macOS system screenshot hotkey conflict",
      context: [
        "shortcut": shortcutDisplay,
        "hotkeyIDs": conflict.hotkeyIDs.map(String.init).joined(separator: ","),
      ]
    )

    if manager.canTakeOver {
      showToast(
        L10n.SystemShortcuts.conflictBlockedToast(shortcutDisplay),
        .warning,
        10.0,
        L10n.SystemShortcuts.takeOverAction
      ) { [weak self] in
        guard let self else { return }
        if self.manager.takeOverSystemHotkeys(conflict.hotkeyIDs) {
          self.showToast(
            L10n.SystemShortcuts.takeOverSuccessToast(shortcutDisplay),
            .success,
            3.0,
            nil,
            nil
          )
        } else {
          self.openSettings()
        }
      }
    } else {
      showToast(
        L10n.SystemShortcuts.conflictOpenSettingsToast(shortcutDisplay),
        .warning,
        10.0,
        L10n.SystemShortcuts.openSettingsAction
      ) { [weak self] in
        self?.openSettings()
      }
    }

    return true
  }

  /// 应用启动完成且跳过引导后延迟检查一次系统截图冲突，避免每次启动重复弹窗。
  func scheduleStartupCheckIfNeeded(isOnboardingCompleted: Bool, launchedByCLI: Bool) {
    guard isOnboardingCompleted, !launchedByCLI, !hasScheduledStartupCheck else { return }
    hasScheduledStartupCheck = true
    let delay = startupDelayNanoseconds
    startupCheckTask = Task { @MainActor [weak self] in
      if delay > 0 {
        try? await Task.sleep(nanoseconds: delay)
      }
      guard !Task.isCancelled, let self else { return }
      await self.performStartupCheck()
    }
  }

  /// 同步执行一次启动冲突检查（供单测在无延迟下确定性验证启动逻辑）。
  func runStartupCheckNow(isOnboardingCompleted: Bool, launchedByCLI: Bool) async {
    guard isOnboardingCompleted, !launchedByCLI, !hasScheduledStartupCheck else { return }
    hasScheduledStartupCheck = true
    await performStartupCheck()
  }

  private func performStartupCheck() async {
    guard await manager.checkHasConflictingSystemShortcuts() else { return }

    DiagnosticLogger.shared.log(
      .warning,
      .action,
      "Detected macOS system screenshot hotkey conflict on startup"
    )

    if manager.canTakeOver {
      showToast(
        L10n.SystemShortcuts.startupConflictToast,
        .warning,
        8.0,
        L10n.SystemShortcuts.takeOverAction
      ) { [weak self] in
        guard let self else { return }
        if self.manager.takeOverConflictingSystemShortcuts() {
          self.showToast(
            L10n.SystemShortcuts.takeOverAllSuccessToast,
            .success,
            3.0,
            nil,
            nil
          )
        } else {
          self.openSettings()
        }
      }
    } else {
      showToast(
        L10n.SystemShortcuts.startupConflictToast,
        .warning,
        8.0,
        L10n.SystemShortcuts.openSettingsAction
      ) { [weak self] in
        self?.openSettings()
      }
    }
  }
}
