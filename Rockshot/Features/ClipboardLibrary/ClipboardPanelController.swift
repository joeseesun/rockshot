//
//  ClipboardPanelController.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（含 ClipPanelPointerTracker）；ClipboardPanelView；ClipboardPanelGeometry；KeyboardShortcutManager；
//           RockshotMotionPreferences；AppKit 的 NSPanel / NSHostingView / NSAnimationContext
//  [OUTPUT]: ClipboardPanelController（show / hide / toggle / handleShortcutTrigger / beginExternalDrag / endExternalDrag / reclaimIdleResourcesIfHidden）、
//           ClipboardPanel（键盘与滚轮/指针悬停路由）、ClipboardHotkeyCycleState、Notification.Name.clipboardPanelWillShow / clipboardPanelDidShow
//  [POS]: 剪贴板面板的窗口层。窗口层级设为最高可用浮层（.popUpMenu - 2 / 置顶 -1），始终盖住截图标注编辑窗、
//         钉图窗与各类状态浮窗，并在唤出时通知选区行内标注让出 .screenSaver 层级，同时保持右键菜单与工具提示在最上层。
//         整窗由单一 ClipPanelTrackingContainerView + sendEvent 驱动 ClipPanelPointerTracker，滚轮期间冻结悬停重绘并在隐藏时清空悬停。
//         外部拖拽期间通过 beginExternalDrag 将面板淡出并设为鼠标穿透（不 orderOut 销毁拖拽源视图），彻底避让微信/访达等落点窗口。
//         支持类 Maccy 的按住/连按/方向键循环选定并松开修饰键即复制；每次 show() 触发 enforceRetentionDays 与 reconcileDeletedFiles 清理过期与磁盘已删条目。
//         键盘路由分三态：确认框（Esc 取消 / 回车确认 / 其余吞掉）、灯箱（左右换图）、主视图（多选态下 Esc 退出多选、空搜索词时单按 Delete 删除）；
//         ⌘ 组合键在 performKeyEquivalent 里先过路由，否则 ⌘A 被主菜单的「全选」吃掉；⌘R 在访达中显示；
//         ⌘V 支持将图片/文件（或在搜索框外将文本）粘贴入库，⌘⇧V 任意位置强制粘贴入库。
//         粘贴栈、中转架与 AI 复制快捷键：⌘⇧S 入栈、⌘⇧E 放入中转架、⌘⇧L 连续收集、⌘⇧C AI 优化图、⌘⇧M Markdown。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Carbon.HIToolbox
import Combine
import QuartzCore
import SwiftUI

extension Notification.Name {
  /// 面板即将显示前发出：选区行内标注等 .screenSaver 浮窗据此临时让出层级。
  static let clipboardPanelWillShow = Notification.Name("clipboardPanelWillShow")
  /// 面板每次显示后发出：SwiftUI 视图据此把焦点放回搜索框。
  static let clipboardPanelDidShow = Notification.Name("clipboardPanelDidShow")
}

// ============================================================
// MARK: - Hotkey Cycle State Machine
// ============================================================

nonisolated enum ClipboardHotkeyTriggerAction: Equatable {
  case openAndArm
  case cycleNext
  case toggleClose
}

nonisolated enum ClipboardHotkeyReleaseAction: Equatable {
  case none
  case copyAndClose
  case keepOpen
}

nonisolated struct ClipboardHotkeyCycleState: Equatable {
  let requiredModifiers: NSEvent.ModifierFlags
  let keyCode: UInt32
  var hasCycled: Bool = false

  private static let trackedModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

  func modifiersStillHeld(_ flags: NSEvent.ModifierFlags) -> Bool {
    !requiredModifiers.isEmpty && flags.intersection(Self.trackedModifiers).isSuperset(of: requiredModifiers)
  }

  static func actionForTrigger(
    isVisible: Bool,
    session: ClipboardHotkeyCycleState?,
    currentModifiers: NSEvent.ModifierFlags
  ) -> ClipboardHotkeyTriggerAction {
    guard isVisible else { return .openAndArm }
    if let session, session.modifiersStillHeld(currentModifiers) {
      return .cycleNext
    }
    return .toggleClose
  }

  static func actionForModifierRelease(session: ClipboardHotkeyCycleState?) -> ClipboardHotkeyReleaseAction {
    guard let session else { return .none }
    return session.hasCycled ? .copyAndClose : .keepOpen
  }
}

// ============================================================
// MARK: - Controller
// ============================================================

@MainActor
final class ClipboardPanelController {
  static let shared = ClipboardPanelController()

  nonisolated deinit {}

  private static let holdRepeatInitialDelayNs: UInt64 = 360_000_000
  private static let holdRepeatIntervalNs: UInt64 = 220_000_000

  private var viewModelStorage: ClipboardPanelViewModel?
  var viewModel: ClipboardPanelViewModel {
    if let existing = viewModelStorage { return existing }
    let created = ClipboardPanelViewModel()
    viewModelStorage = created
    return created
  }
  private(set) var isExternalDragActive = false
  private var panel: ClipboardPanel?
  private var cancellables: Set<AnyCancellable> = []
  private var hotkeySession: ClipboardHotkeyCycleState?
  private var hotkeyRepeatTask: Task<Void, Never>?
  private var idleReclaimTask: Task<Void, Never>?
  private var hotkeyLocalMonitor: Any?
  private var hotkeyGlobalMonitor: Any?


  private init() {}

  var isVisible: Bool { panel?.isVisible == true }

  func toggle() {
    isVisible ? hide() : show()
  }

  /// 打开剪贴板并定位到指定分类（如 `⇧⌘H` 直达「截图」分类）；若已处于该分类则收起。
  func toggle(category: ClipFeedCategory) {
    if isVisible && viewModel.category == category {
      hide()
    } else {
      show(category: category)
    }
  }

  /// Entry point for the global clipboard shortcut: opens & arms hold/repeat cycling when hidden,
  /// steps to the next item if triggered while modifiers remain held, or closes otherwise.
  func handleShortcutTrigger() {
    let config = KeyboardShortcutManager.shared.shortcut(for: .clipboard) ?? .defaultClipboard
    let requiredModifiers = config.menuModifierFlags.intersection([.command, .shift, .option, .control])
    guard !requiredModifiers.isEmpty else {
      toggle()
      return
    }

    switch ClipboardHotkeyCycleState.actionForTrigger(
      isVisible: isVisible,
      session: hotkeySession,
      currentModifiers: NSEvent.modifierFlags
    ) {
    case .openAndArm:
      show()
      let candidate = ClipboardHotkeyCycleState(
        requiredModifiers: requiredModifiers,
        keyCode: config.keyCode
      )
      if candidate.modifiersStillHeld(NSEvent.modifierFlags) {
        hotkeySession = candidate
        installHotkeyMonitors()
        restartHotkeyRepeatTimer()
      }
    case .cycleNext:
      advanceHotkeyCycle()
      restartHotkeyRepeatTimer()
    case .toggleClose:
      hide(reason: "shortcutToggle")
    }
  }

  func show(category: ClipFeedCategory = .all) {
    idleReclaimTask?.cancel()
    idleReclaimTask = nil
    if category == .captures, !ClipboardLibraryPreferences.includeCaptures() {
      UserDefaults.standard.set(true, forKey: PreferencesKeys.clipboardLibraryIncludeCaptures)
    }
    NotificationCenter.default.post(name: .clipboardPanelWillShow, object: nil)
    let panel = panel ?? makePanel()
    isExternalDragActive = false
    panel.ignoresMouseEvents = false
    panel.alphaValue = 1.0
    panel.updateWindowLevel(isPinned: viewModel.isPinned)
    // 每次唤出都切到目标分类（默认“全部”）和空搜索；先把窗口零延迟弹出，再异步对账外删文件。
    viewModel.category = category
    viewModel.clearFilters()
    viewModel.clearSelection()
    panel.setFrame(ClipboardPanelGeometry.frame(saved: savedFrame, visible: mouseScreenVisibleFrame), display: true)
    panel.orderFrontRegardless()
    panel.makeKeyAndOrderFront(nil)
    AppIconManager.shared.recordSuperpower(.recordOrClipboardSearch)
    NotificationCenter.default.post(name: .clipboardPanelDidShow, object: panel)
    Task { @MainActor [weak self, weak panel] in
      self?.viewModel.pointerTracker.updateHover(in: panel)
      self?.viewModel.store.enforceRetentionDays()
      self?.viewModel.reconcileDeletedFiles()
    }
    DiagnosticLogger.shared.log(.debug, .clipboard, "Clipboard panel shown")
  }

  func hide(reason: String = "request") {
    cancelHotkeySession()
    viewModel.pointerTracker.clearHover()
    isExternalDragActive = false
    panel?.ignoresMouseEvents = false
    panel?.alphaValue = 1.0
    if isVisible { DiagnosticLogger.shared.log(.debug, .clipboard, "Clipboard panel hidden", context: ["reason": reason]) }
    viewModel.previewItem = nil
    viewModel.lightboxItem = nil
    viewModel.tagEditorItem = nil
    viewModel.pendingDeletion = nil
    viewModel.isConfirmingClear = false
    viewModel.isConfirmingClearImages = false
    viewModel.clearSelection()
    panel?.orderOut(nil)
    scheduleIdleResourceReclaim()
  }

  /// 面板隐藏后回收宿主的 SwiftUI 视图树与毛玻璃图层显存；常规 20s 闲置保留轻量预折叠索引热缓存以避免重复冷启动，内存压力下才彻底释放 ViewModel。
  func reclaimIdleResourcesIfHidden(aggressive: Bool) {
    guard panel != nil || (aggressive && viewModelStorage != nil) else {
      ClipThumbnailCache.shared.trimMemory(aggressive: aggressive)
      return
    }
    guard !isVisible, !isExternalDragActive, viewModelStorage?.isPinned != true else { return }
    idleReclaimTask?.cancel()
    idleReclaimTask = nil
    cancellables.removeAll()
    panel?.contentView = nil
    panel?.close()
    panel = nil
    if aggressive {
      viewModelStorage = nil
    }
    ClipThumbnailCache.shared.trimMemory(aggressive: aggressive)
  }

  private func scheduleIdleResourceReclaim() {
    guard !DatabaseManager.isRunningUnderXCTest else { return }
    idleReclaimTask?.cancel()
    idleReclaimTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 20_000_000_000)
      guard let self, !Task.isCancelled else { return }
      self.reclaimIdleResourcesIfHidden(aggressive: false)
    }
  }

  // MARK: - External Drag Unocclude

  func beginExternalDrag() {
    cancelHotkeySession()
    viewModel.pointerTracker.clearHover()
    isExternalDragActive = true
    idleReclaimTask?.cancel()
    idleReclaimTask = nil
    guard let panel else { return }
    panel.ignoresMouseEvents = true
    if RockshotMotionPreferences.shared.reduceMotion {
      panel.alphaValue = 0.0
    } else {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.12
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        panel.animator().alphaValue = 0.0
      }
    }
  }

  func endExternalDrag(succeeded: Bool) {
    isExternalDragActive = false
    if let panel {
      panel.ignoresMouseEvents = false
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0
        panel.animator().alphaValue = 1.0
      }
      panel.alphaValue = 1.0
    }
    if succeeded && !viewModel.isPinned {
      hide(reason: "externalDragCompleted")
    } else if let panel, panel.isVisible {
      panel.makeKeyAndOrderFront(nil)
    }
  }

  // MARK: - Hold/Repeat Hotkey Cycling

  private func advanceHotkeyCycle() {
    guard isVisible, hotkeySession != nil else { return }
    hotkeySession?.hasCycled = true
    viewModel.isHotkeyCycling = true
    viewModel.stepFocusLinear(by: 1, wrap: true)
  }

  private func handleHotkeyArrowCycle(_ direction: ClipboardPanelViewModel.Direction) {
    guard isVisible, hotkeySession != nil else { return }
    stopHotkeyRepeatTimer()
    hotkeySession?.hasCycled = true
    viewModel.isHotkeyCycling = true
    viewModel.moveFocus(direction, extend: false)
  }

  private func restartHotkeyRepeatTimer() {
    stopHotkeyRepeatTimer()
    guard let session = hotkeySession else { return }
    hotkeyRepeatTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: Self.holdRepeatInitialDelayNs)
      while !Task.isCancelled {
        guard let self, let activeSession = self.hotkeySession, self.isVisible else { return }
        if !activeSession.modifiersStillHeld(NSEvent.modifierFlags) {
          self.handleHotkeyModifiersReleased()
          return
        }
        guard CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(session.keyCode)) else {
          self.stopHotkeyRepeatTimer()
          return
        }
        self.advanceHotkeyCycle()
        try? await Task.sleep(nanoseconds: Self.holdRepeatIntervalNs)
      }
    }
  }

  private func stopHotkeyRepeatTimer() {
    hotkeyRepeatTask?.cancel()
    hotkeyRepeatTask = nil
  }

  private func installHotkeyMonitors() {
    removeHotkeyMonitors()
    hotkeyLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyUp]) { [weak self] event in
      MainActor.assumeIsolated {
        self?.handleHotkeyMonitorEvent(event)
      }
      return event
    }
    hotkeyGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyUp]) { [weak self] event in
      Task { @MainActor [weak self] in
        self?.handleHotkeyMonitorEvent(event)
      }
    }
  }

  private func removeHotkeyMonitors() {
    if let hotkeyLocalMonitor {
      NSEvent.removeMonitor(hotkeyLocalMonitor)
      self.hotkeyLocalMonitor = nil
    }
    if let hotkeyGlobalMonitor {
      NSEvent.removeMonitor(hotkeyGlobalMonitor)
      self.hotkeyGlobalMonitor = nil
    }
  }

  private func handleHotkeyMonitorEvent(_ event: NSEvent) {
    guard let session = hotkeySession else { return }
    if event.type == .keyUp, UInt32(event.keyCode) == session.keyCode {
      stopHotkeyRepeatTimer()
      return
    }
    if event.type == .flagsChanged, !session.modifiersStillHeld(event.modifierFlags) {
      handleHotkeyModifiersReleased()
    }
  }

  private func handleHotkeyModifiersReleased() {
    let releasedSession = hotkeySession
    cancelHotkeySession()
    switch ClipboardHotkeyCycleState.actionForModifierRelease(session: releasedSession) {
    case .copyAndClose:
      if viewModel.copy() {
        AppToastManager.shared.show(
          message: L10n.ClipboardLibrary.copied,
          style: .success,
          duration: 1.4,
          variant: .compact
        )
      }
      hide(reason: "hotkeyCycleCopy")
    case .keepOpen, .none:
      break
    }
  }

  func cancelHotkeySession() {
    stopHotkeyRepeatTimer()
    removeHotkeyMonitors()
    hotkeySession = nil
    viewModel.isHotkeyCycling = false
  }

  private func makePanel() -> ClipboardPanel {
    let panel = ClipboardPanel(
      contentRect: NSRect(origin: .zero, size: ClipboardPanelGeometry.defaultSize),
      viewModel: viewModel
    )
    let host = NSHostingView(rootView: ClipboardPanelView(viewModel: viewModel))
    host.frame = NSRect(origin: .zero, size: ClipboardPanelGeometry.defaultSize)
    // 窗口尺寸由用户拖边决定，SwiftUI 只跟随，不反向约束窗口。
    host.sizingOptions = []
    panel.contentView = ClipboardPanelResizeHandles.container(wrapping: host, pointerTracker: viewModel.pointerTracker)
    panel.onFrameChangedByUser = { [weak self] frame in self?.savedFrame = frame }
    panel.onUserInteraction = { [weak self] in self?.cancelHotkeySession() }
    panel.isHotkeySessionActive = { [weak self] in
      guard let session = self?.hotkeySession else { return false }
      return session.modifiersStillHeld(NSEvent.modifierFlags)
    }
    panel.onHotkeyArrowCycle = { [weak self] direction in self?.handleHotkeyArrowCycle(direction) }
    panel.onDidResignKey = { [weak self] in
      // 确认框是独立窗口，弹出时面板会失去 key，不能借此关面板；外部拖拽期间面板透明穿透亦保持存活，以免销毁 NSDraggingSource。
      guard let self, !self.isExternalDragActive, self.isVisible, !self.viewModel.isPinned,
            self.viewModel.tagEditorItem == nil, self.viewModel.pendingDeletion == nil,
            !self.viewModel.isConfirmingClear, !self.viewModel.isConfirmingClearImages else { return }
      if self.isActivationSideEffect() {
        self.panel?.makeKeyAndOrderFront(nil)
        return
      }
      self.hide(reason: "resignKey")
    }

    viewModel.closeRequests
      .sink { [weak self] in self?.hide(reason: "viewModel") }
      .store(in: &cancellables)
    viewModel.$isPinned
      .sink { [weak panel] pinned in panel?.updateWindowLevel(isPinned: pinned) }
      .store(in: &cancellables)
    viewModel.$queryText
      .dropFirst()
      .sink { [weak self] _ in self?.cancelHotkeySession() }
      .store(in: &cancellables)

    self.panel = panel
    return panel
  }

  /// deep link 与菜单会激活整个 app，引导页等自家窗口随之抢走 key。
  /// 没有点击、且 key 落在自家窗口上：这是激活的副作用，不是用户离开。
  private func isActivationSideEffect() -> Bool {
    guard let key = NSApp.keyWindow, key !== panel else { return false }
    let mouseTypes: Set<NSEvent.EventType> = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    return !mouseTypes.contains(NSApp.currentEvent?.type ?? .applicationDefined)
  }

  /// 双击顶栏：回到默认大小与默认位置，并忘掉记住的窗口。
  func resetFrame() {
    savedFrame = nil
    panel?.setFrame(ClipboardPanelGeometry.frame(saved: nil, visible: mouseScreenVisibleFrame), display: true, animate: true)
  }

  private var mouseScreenVisibleFrame: CGRect {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    return screen?.visibleFrame ?? CGRect(origin: .zero, size: ClipboardPanelGeometry.defaultSize)
  }

  private var savedFrame: CGRect? {
    get {
      UserDefaults.standard.string(forKey: PreferencesKeys.clipboardLibraryPanelFrame)
        .map(NSRectFromString)
        .flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
    }
    set {
      if let newValue {
        UserDefaults.standard.set(NSStringFromRect(newValue), forKey: PreferencesKeys.clipboardLibraryPanelFrame)
      } else {
        UserDefaults.standard.removeObject(forKey: PreferencesKeys.clipboardLibraryPanelFrame)
      }
    }
  }
}

// ============================================================
// MARK: - Panel
// ============================================================

/// 键盘优先：搜索框始终持有焦点，导航、粘贴、收藏、多选、灯箱等按键在这里拦截后转给视图模型。
final class ClipboardPanel: NSPanel {
  var onDidResignKey: (() -> Void)?
  var onUserInteraction: (() -> Void)?
  var isHotkeySessionActive: (() -> Bool)?
  var onHotkeyArrowCycle: ((ClipboardPanelViewModel.Direction) -> Void)?
  /// 用户拖动或缩放结束后的窗口位置。程序调用 setFrame 不触发。
  /// ClipboardPanelResizeHandles 松手时也直接调用它。
  var onFrameChangedByUser: ((CGRect) -> Void)?
  private weak var viewModel: ClipboardPanelViewModel?

  // Strictly above AnnotateWindow / VideoEditorWindow (.floating + 1), QuickAccessPinWindow (.floating + 2),
  // modal alerts (.modalPanel), and statusBar HUDs (.statusBar), while remaining strictly below NSMenu
  // context menus / SwiftUI Menu popups (.popUpMenu) and TooltipController.
  static let defaultLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 2)
  static let pinnedLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)

  init(contentRect: NSRect, viewModel: ClipboardPanelViewModel) {
    self.viewModel = viewModel
    super.init(
      contentRect: contentRect,
      // 无边框：macOS 26 的透明标题栏会盖住顶栏。缩放由 ClipboardPanelResizeHandles 自己做，
      // 系统给无边框窗口的热区只有内侧几个像素，透明圆角处还会点穿。
      styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView, .resizable],
      backing: .buffered,
      defer: false
    )
    level = Self.defaultLevel
    isFloatingPanel = true
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    acceptsMouseMovedEvents = true
    // 系统级整窗背景拖动会让卡片拖出、滚动都变成移窗，所以关掉；
    // 改为在各非交互区（顶栏柔性空白、底栏、侧栏与列表空白）铺 ClipboardPanelDragArea 精确移窗。
    isMovableByWindowBackground = false
    minSize = ClipboardPanelGeometry.minimumSize
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    for name in [NSWindow.didEndLiveResizeNotification, NSWindow.didMoveNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(frameDidSettle), name: name, object: self)
    }
  }

  /// didMove 在 setFrame 时也会发出；只在窗口可见且鼠标正按着（拖动中）或刚结束缩放时记下。
  @objc private func frameDidSettle(_ note: Notification) {
    guard isVisible else { return }
    if note.name == NSWindow.didMoveNotification, NSEvent.pressedMouseButtons == 0 { return }
    onFrameChangedByUser?(frame)
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  func updateWindowLevel(isPinned: Bool) {
    level = isPinned ? Self.pinnedLevel : Self.defaultLevel
  }

  override func resignKey() {
    super.resignKey()
    DispatchQueue.main.async { [weak self] in self?.onDidResignKey?() }
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown || event.type == .rightMouseDown {
      onUserInteraction?()
    }
    if event.type == .scrollWheel {
      viewModel?.pointerTracker.handleScrollWheel(in: self)
    }
    if event.type == .keyDown, handleKey(event) { return }
    super.sendEvent(event)
    if event.type == .mouseMoved || event.type == .leftMouseUp {
      viewModel?.pointerTracker.updateHover(at: event.locationInWindow, in: self)
    }
  }

  /// ⌘ 组合键先走主菜单的快捷键（⌘A 会变成输入框的「全选」），到不了 sendEvent。
  /// 在这里先过一遍面板路由；没处理的再交给菜单。
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.type == .keyDown {
      if let shortcut = KeyboardShortcutManager.shared.shortcut(for: .clipboard),
         shortcut.matches(event: event) {
        // Consume auto-repeats of the global hotkey so they don't beep in the search field;
        // the controller's hold-repeat timer drives the steady cycling cadence.
        return true
      }
      if handleKey(event) { return true }
    }
    return super.performKeyEquivalent(with: event)
  }

  // ------------------------------------------------------------
  // 键盘路由
  // ------------------------------------------------------------

  private var fieldEditor: NSTextView? {
    firstResponder as? NSTextView
  }

  private var fieldHasSelection: Bool {
    (fieldEditor?.selectedRange().length ?? 0) > 0
  }

  private var fieldHasAllSelected: Bool {
    guard let editor = fieldEditor else { return false }
    let length = (editor.string as NSString).length
    return length > 0 && editor.selectedRange().length == length
  }

  private var fieldHasMarkedText: Bool {
    fieldEditor?.hasMarkedText() == true
  }

  private static let digitKeyCodes: [UInt16] = [
    UInt16(kVK_ANSI_1), UInt16(kVK_ANSI_2), UInt16(kVK_ANSI_3), UInt16(kVK_ANSI_4), UInt16(kVK_ANSI_5),
    UInt16(kVK_ANSI_6), UInt16(kVK_ANSI_7), UInt16(kVK_ANSI_8), UInt16(kVK_ANSI_9),
  ]

  /// 返回 true 表示按键已被面板消费。
  @MainActor
  private func handleKey(_ event: NSEvent) -> Bool {
    guard let vm = viewModel else { return false }
    // 标签编辑器打开时，按键全部交给它自己的输入框与按钮。
    if vm.tagEditorItem != nil { return false }

    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let queryEmpty = vm.queryText.isEmpty
    // 自定义确认框打开时：Esc 取消，回车确认，吞掉其余按键。
    if vm.pendingDeletion != nil || vm.isConfirmingClear || vm.isConfirmingClearImages {
      switch Int(event.keyCode) {
      case kVK_Escape:
        vm.pendingDeletion = nil
        vm.isConfirmingClear = false
        vm.isConfirmingClearImages = false
      case kVK_Return, kVK_ANSI_KeypadEnter:
        if vm.pendingDeletion != nil {
          vm.confirmPendingDeletion()
        } else if vm.isConfirmingClearImages {
          vm.clearCopiedImages()
        } else if vm.isConfirmingClear {
          vm.clearHistory()
        }
      default:
        break
      }
      return true
    }
    if vm.lightboxItem != nil { return handleLightboxKey(event, flags: flags, vm: vm) }

    // 浮窗级 ⌘Q / ⌘W / ⌘, 优先拦截：绝不因误按 ⌘Q 退出整个驻留应用，支持直接开设置。
    if flags == .command {
      switch Int(event.keyCode) {
      case kVK_ANSI_Q, kVK_ANSI_W:
        vm.closeRequests.send()
        return true
      case kVK_ANSI_Comma:
        vm.closeRequests.send()
        AppStatusBarController.shared.openPreferencesWindow()
        return true
      default:
        break
      }
    }

    // 中文输入法等组字态（hasMarkedText）下，回车选英文、方向键选词、Esc 取消拼音、Tab 切音调一律交给输入法。
    if fieldHasMarkedText { return false }

    if vm.isHotkeyCycling || (isHotkeySessionActive?() == true) {
      switch Int(event.keyCode) {
      case kVK_UpArrow:
        onHotkeyArrowCycle?(.up); return true
      case kVK_DownArrow:
        onHotkeyArrowCycle?(.down); return true
      case kVK_LeftArrow:
        onHotkeyArrowCycle?(.left); return true
      case kVK_RightArrow:
        onHotkeyArrowCycle?(.right); return true
      default:
        break
      }
    }

    switch Int(event.keyCode) {
    case kVK_UpArrow where flags.isEmpty || flags == .shift:
      vm.moveFocus(.up, extend: flags == .shift); return true
    case kVK_DownArrow where flags.isEmpty || flags == .shift:
      vm.moveFocus(.down, extend: flags == .shift); return true
    case kVK_LeftArrow where queryEmpty && (flags.isEmpty || flags == .shift):
      vm.moveFocus(.left, extend: flags == .shift); return true
    case kVK_RightArrow where queryEmpty && (flags.isEmpty || flags == .shift):
      vm.moveFocus(.right, extend: flags == .shift); return true

    case kVK_Return, kVK_ANSI_KeypadEnter:
      if flags == .command, viewModel?.quickCalculation != nil {
        _ = vm.activateQuickCalculation()
        return true
      }
      if vm.flatItems.isEmpty, vm.quickCalculation != nil {
        _ = vm.activateQuickCalculation()
        return true
      }
      vm.activate(vm.previewItem, plainText: flags.contains(.option)); return true

    case kVK_Escape:
      onUserInteraction?()
      if vm.previewItem != nil {
        vm.previewItem = nil
      } else if vm.isSelectionActive {
        vm.clearSelection()
      } else if vm.hasActiveFilter {
        vm.clearFilters()
      } else {
        vm.closeRequests.send()
      }
      return true

    case kVK_Tab:
      vm.cycleCategory(backward: flags.contains(.shift)); return true

    case kVK_Space where flags.isEmpty && queryEmpty:
      vm.togglePreview(); return true

    case kVK_ANSI_Y where flags == .command:
      vm.togglePreview(); return true

    // 搜索框有文字且未处于卡片多选态时，第一次 ⌘A 先全选搜索词；搜索词已全选或处于多选态时全选卡片。
    case kVK_ANSI_A where flags == .command:
      if !queryEmpty, !vm.isSelectionActive, fieldEditor != nil, !fieldHasAllSelected {
        return false
      }
      if !queryEmpty, vm.selectedIDs.count == vm.flatItems.count { return false }
      vm.selectAll(); return true

    case kVK_ANSI_E where flags == .command:
      if let item = vm.focusedItem, vm.canOpenInEditor(item) {
        vm.openInEditor(item)
        return true
      }
      return false

    case kVK_ANSI_R where flags == .command:
      if let item = vm.focusedItem, vm.canRevealInFinder(item) {
        vm.reveal(item)
        return true
      }
      return false

    case kVK_ANSI_C where flags == .command && !fieldHasSelection:
      vm.copy(); return true

    case kVK_ANSI_V where flags == [.command, .shift]:
      return vm.pasteFromSystemClipboard()

    case kVK_ANSI_V where flags == .command:
      if fieldEditor == nil || ClipboardMonitor.pasteboardHasNonTextPayload() {
        return vm.pasteFromSystemClipboard()
      }
      return false

    case kVK_ANSI_D where flags == .command:
      vm.toggleFavorite(); return true

    case kVK_ANSI_T where flags == .command:
      if let item = vm.focusedItem, case .clip = item { vm.tagEditorItem = item }
      return true

    case kVK_ANSI_L where flags == .command:
      vm.layout = vm.layout == .grid ? .list : .grid; return true

    // 粘贴栈、中转架与 AI 复制：⌘⇧S 入栈（多选或焦点）、⌘⇧E 放入中转架、⌘⇧L 连续收集、⌘⇧C AI 优化图、⌘⇧M Markdown。
    case kVK_ANSI_S where flags == [.command, .shift]:
      vm.addToPasteStack(); return true

    case kVK_ANSI_E where flags == [.command, .shift]:
      return vm.addToDropShelf() > 0

    case kVK_ANSI_L where flags == [.command, .shift]:
      vm.toggleLiveCollect(); return true

    case kVK_ANSI_C where flags == [.command, .shift]:
      guard let item = vm.focusedItem, vm.canCopyAIImage(item) else { return false }
      vm.copyAIOptimizedImage(item); return true

    case kVK_ANSI_M where flags == [.command, .shift]:
      guard let item = vm.focusedItem, ClipItemContextMenu.offersMarkdown(item) else { return false }
      vm.copyMarkdown(item); return true

    case kVK_ANSI_O where flags == [.command, .shift]:
      guard let item = vm.focusedItem, ClipVisualStyle.isImage(item) else { return false }
      vm.extractAndCopyImageText(item); return true

    case kVK_ANSI_U where flags == [.command, .shift]:
      return vm.copyCleanURL()

    case kVK_ANSI_D where flags == [.command, .shift]:
      return vm.copyMaskedSecrets()

    case kVK_ANSI_J where flags == [.command, .shift]:
      return vm.copyFormattedJSON()

    case kVK_ANSI_K where flags == [.command, .shift]:
      return vm.openInSlicer()

    case kVK_ANSI_B where flags == .command:
      return vm.openSelectionInBento()

    case kVK_Delete where flags == .command, kVK_ForwardDelete where flags == .command:
      vm.requestDelete(); return true

    case kVK_Delete where flags.isEmpty && queryEmpty && (vm.isSelectionActive ? !vm.selectedIDs.isEmpty : vm.focusedItem != nil),
         kVK_ForwardDelete where flags.isEmpty && queryEmpty && (vm.isSelectionActive ? !vm.selectedIDs.isEmpty : vm.focusedItem != nil):
      vm.requestDelete(); return true

    default:
      if flags == .command, let index = Self.digitKeyCodes.firstIndex(of: event.keyCode) {
        vm.activate(index: index)
        return true
      }
      return false
    }
  }

  /// 灯箱打开时：← → 换图，Esc / 空格关闭，回车粘贴，⌘C 复制。其余按键吞掉，避免误改搜索词。
  @MainActor
  private func handleLightboxKey(_ event: NSEvent, flags: NSEvent.ModifierFlags, vm: ClipboardPanelViewModel) -> Bool {
    switch Int(event.keyCode) {
    case kVK_LeftArrow, kVK_UpArrow: vm.stepLightbox(by: -1)
    case kVK_RightArrow, kVK_DownArrow: vm.stepLightbox(by: 1)
    case kVK_Escape, kVK_Space: vm.lightboxItem = nil
    case kVK_Return, kVK_ANSI_KeypadEnter: vm.activate(vm.lightboxItem)
    case kVK_ANSI_C where flags == .command: vm.copy(vm.lightboxItem)
    case kVK_ANSI_R where flags == .command:
      if let item = vm.lightboxItem, vm.canRevealInFinder(item) { vm.reveal(item) }
    case kVK_ANSI_W where flags == .command, kVK_ANSI_Q where flags == .command: vm.lightboxItem = nil
    default: return flags.contains(.command) ? false : true
    }
    return true
  }
}
