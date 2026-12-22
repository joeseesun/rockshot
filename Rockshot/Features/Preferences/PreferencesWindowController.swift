//
//  PreferencesWindowController.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 PreferencesNavigationState（跳转、窗口标题）、ThemeManager（外观）
 * [OUTPUT]: 对外提供 PreferencesWindowController.shared.show(tab:) / close()
 * [POS]: 设置窗口的唯一入口。管理 NSWindow 生命周期与激活策略（.regular ↔ .accessory）；支持自由缩放、全屏与尺寸记忆；
 *        NSHostingView 关闭反向尺寸同步（sizingOptions = []）以避免缩放与切换时卡顿；关窗即拆掉层级。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import SwiftUI

@MainActor
final class PreferencesWindowController: NSObject, NSWindowDelegate {
  static let shared = PreferencesWindowController()

  private(set) var window: NSWindow?
  private var themeObserver: AnyCancellable?
  private var titleObserver: AnyCancellable?

  var isVisible: Bool { window?.isVisible ?? false }

  /// 侧栏 188 + 内容 640 + 两侧留白。
  static let defaultContentSize = CGSize(width: 880, height: 640)

  /// 小于此尺寸时行标题会被截断。
  static let minimumContentSize = CGSize(width: 720, height: 480)
  static let frameAutosaveName = "RockshotPreferencesWindow"

  private var didElevateActivationPolicy = false

  override private init() {
    super.init()
  }

  func show(tab: PreferencesTab? = nil, pane: String? = nil) {
    if let tab {
      PreferencesNavigationState.shared.reveal(tab: tab, pane: pane)
    }

    if !didElevateActivationPolicy || NSApp.activationPolicy() != .regular {
      NSApp.setActivationPolicy(.regular)
      didElevateActivationPolicy = true
      DiagnosticLogger.shared.log(.debug, .ui, "Activation policy elevated for preferences window")
    }

    NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    NSApp.activate(ignoringOtherApps: true)

    let window = self.window ?? makeWindow()
    self.window = window

    let autosaveKey = "NSWindow Frame \(Self.frameAutosaveName)"
    if !window.isVisible {
      let pointer = NSEvent.mouseLocation
      if let cursorScreen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }),
         window.screen != cursorScreen || UserDefaults.standard.string(forKey: autosaveKey) == nil {
        let visible = cursorScreen.visibleFrame
        let size = window.frame.size
        let origin = CGPoint(
          x: round(visible.midX - size.width / 2),
          y: round(visible.midY - size.height / 2)
        )
        window.setFrameOrigin(origin)
      }
    }
    window.orderFrontRegardless()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(nil)

    DispatchQueue.main.async { [weak self, weak window] in
      guard let self, let window, self.window === window else { return }
      NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
      NSApp.activate(ignoringOtherApps: true)
      window.orderFrontRegardless()
      window.makeKeyAndOrderFront(nil)
    }
  }

  /// Closes the Preferences window.
  func close() {
    window?.performClose(nil)
  }

  private func makeWindow() -> NSWindow {
    let created = Self.makeBaseWindow()
    created.title = Self.windowTitle(for: PreferencesNavigationState.shared.selectedSection)
    created.delegate = self

    // Sync appearance and background with current theme
    created.appearance = ThemeManager.shared.nsAppearance
    created.backgroundColor = WindowSurfacePalette.backgroundColor(for: ThemeManager.shared.preferredAppearance)

    let host = Self.makeHostingView(rootView: PreferencesView())
    created.contentView = host
    created.setFrameAutosaveName(Self.frameAutosaveName)

    setupThemeObserver(for: created)
    titleObserver = PreferencesNavigationState.shared.$selectedSection
      .receive(on: RunLoop.main)
      .sink { [weak created] section in
        created?.title = Self.windowTitle(for: section)
      }

    return created
  }

  static func makeBaseWindow() -> NSWindow {
    let created = NSWindow(
      contentRect: NSRect(origin: .zero, size: defaultContentSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    created.isReleasedWhenClosed = false
    created.level = .normal
    created.collectionBehavior = [.managed, .participatesInCycle, .fullScreenPrimary]
    created.contentMinSize = minimumContentSize
    created.minSize = minimumContentSize
    created.contentMaxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude
    )

    // Let the sidebar material run the full height under the titlebar behind the traffic lights
    created.titlebarAppearsTransparent = true
    // 页面自己有大标题；标题栏文字只留给窗口菜单和 Dock。
    created.titleVisibility = .hidden
    return created
  }

  static func makeHostingView<Content: View>(rootView: Content) -> NSHostingView<Content> {
    let host = NSHostingView(rootView: rootView)
    // 由 NSWindow 主导尺寸，不让 SwiftUI 反向推约束，避免拖动缩放卡顿。
    host.sizingOptions = []
    return host
  }

  /// 「Rockshot · 通用」：标题跟随分区，Dock 和窗口菜单里也能分清。
  private static func windowTitle(for section: PreferencesSection) -> String {
    "Rockshot · \(section.title)"
  }

  private func setupThemeObserver(for window: NSWindow) {
    themeObserver = ThemeManager.shared.objectWillChange
      .receive(on: RunLoop.main)
      .sink { [weak window] _ in
        guard let window else { return }
        window.appearance = ThemeManager.shared.nsAppearance
        window.backgroundColor = WindowSurfacePalette.backgroundColor(for: ThemeManager.shared.preferredAppearance)
      }
  }

  // MARK: - NSWindowDelegate

  func windowWillClose(_ notification: Notification) {
    NSApp.revertActivationPolicyToAccessoryIfNeeded(excluding: self.window)
    if NSApp.activationPolicy() == .accessory {
      didElevateActivationPolicy = false
      DiagnosticLogger.shared.log(.debug, .ui, "Activation policy restored to accessory after preferences closed")
    }

    // 隐藏的窗口仍保留 NSHostingView，SwiftUI 不会触发 onDisappear 或取消 .task。
    // 关窗即拆掉层级，show() 时重建。
    guard let closingWindow = notification.object as? NSWindow, closingWindow === window else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.window === closingWindow, !closingWindow.isVisible else { return }
      closingWindow.contentView = nil
      closingWindow.delegate = nil
      self.themeObserver = nil
      self.titleObserver = nil
      self.window = nil
      MemoryPressureCoordinator.shared.reclaimIdleMemory()
    }
  }
}
