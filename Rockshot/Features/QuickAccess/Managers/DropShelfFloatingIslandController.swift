/**
 * [INPUT]: 依赖 AppKit（NSPanel / NSHostingView / NSDraggingDestination / NSHapticFeedbackManager）、Combine、
 *          PreferencesKeys、DropShelfIngestor、QuickAccessPinShelfController 与 DropShelfFloatingIslandView。
 * [OUTPUT]: 提供 DropShelfFloatingIslandLayout、DropShelfFloatingIslandStore 与 DropShelfFloatingIslandController.shared
 *           （Dropover 式光标原地接收浮岛：晃两下/空格唤起 → 原地松手收录 → 便携浮岛拖出或一键收边归位右缘）。
 * [POS]: Features/QuickAccess/Managers 的原地临时浮岛控制器。与 QuickAccessPinShelfController 共享同一套
 *        store 单一事实源，避免数据分叉；未锁定条目拖出后同步清理，点「收边」无缝归位右侧统一中转架。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - 浮岛纯几何布局

nonisolated enum DropShelfFloatingIslandLayout {
  /// 接收态尺寸与顶部 Dropzone 同源：上半区「松手放入中转」+ 下半区 4 格「标注 / 拼图 / 翻译 / 压缩」。
  static let receptorSize = CGSize(width: 288, height: 192)
  static let stashedWidth: CGFloat = 288
  static let screenMargin: CGFloat = 14
  /// 与光标之间的水平呼吸间隙：贴近手边方便顺势滑入，但不盖住手头文件与视线。
  static let cursorHorizontalGap: CGFloat = 28
  static let dismissOutwardDistance: CGFloat = 180

  static func receptorSlot(atWindowPoint windowPoint: CGPoint, in contentSize: CGSize) -> DropzoneActionSlot? {
    DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: windowPoint, in: contentSize)
  }

  private static let headerHeight: CGFloat = 38
  private static let footerHeight: CGFloat = 42
  private static let rowHeight: CGFloat = 56
  private static let rowSpacing: CGFloat = 6
  private static let verticalPadding: CGFloat = 14
  private static let maxStashedHeight: CGFloat = 344

  /// 贴近屏幕右侧留出干净边距弹出接收浮岛（拖动文件直出 / 右缘唤醒共用同一套浮岛样式）。
  static func rightSideReceptorFrame(anchorY: CGFloat, visibleFrame: CGRect) -> CGRect {
    rightSideFrame(anchorY: anchorY, size: receptorSize, visibleFrame: visibleFrame)
  }

  static func rightSideStashedFrame(anchorY: CGFloat, itemCount: Int, visibleFrame: CGRect) -> CGRect {
    rightSideFrame(anchorY: anchorY, size: stashedSize(itemCount: itemCount), visibleFrame: visibleFrame)
  }

  private static func rightSideFrame(anchorY: CGFloat, size: CGSize, visibleFrame: CGRect) -> CGRect {
    let x = max(visibleFrame.minX + screenMargin, visibleFrame.maxX - size.width - screenMargin)
    let minY = visibleFrame.minY + screenMargin
    let maxY = max(minY, visibleFrame.maxY - size.height - screenMargin)
    let y = min(max(anchorY - size.height / 2, minY), maxY)
    return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }

  /// 默认在光标右侧留出呼吸间隙弹出；若右侧贴边放不下，自动优雅翻至光标左侧。
  static func receptorFrame(beside point: CGPoint, visibleFrame: CGRect) -> CGRect {
    besideFrame(pointer: point, size: receptorSize, visibleFrame: visibleFrame)
  }

  /// 兼容旧接口：转发到侧旁避让定位。
  static func receptorFrame(centeredAt point: CGPoint, visibleFrame: CGRect) -> CGRect {
    receptorFrame(beside: point, visibleFrame: visibleFrame)
  }

  static func stashedSize(itemCount: Int) -> CGSize {
    let visibleCount = max(1, min(itemCount, 4))
    let listHeight = CGFloat(visibleCount) * rowHeight
      + CGFloat(max(visibleCount - 1, 0)) * rowSpacing
      + verticalPadding
    let height = min(max(headerHeight + listHeight + footerHeight, 176), maxStashedHeight)
    return CGSize(width: stashedWidth, height: height.rounded())
  }

  static func stashedFrame(centeredAt point: CGPoint, itemCount: Int, visibleFrame: CGRect) -> CGRect {
    clampedFrame(centeredAt: point, size: stashedSize(itemCount: itemCount), visibleFrame: visibleFrame)
  }

  static func stashedFrame(beside point: CGPoint, itemCount: Int, visibleFrame: CGRect) -> CGRect {
    besideFrame(pointer: point, size: stashedSize(itemCount: itemCount), visibleFrame: visibleFrame)
  }

  static func besideFrame(pointer: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGRect {
    let minX = visibleFrame.minX + screenMargin
    let maxX = max(minX, visibleFrame.maxX - size.width - screenMargin)
    let rightCandidate = pointer.x + cursorHorizontalGap
    let leftCandidate = pointer.x - cursorHorizontalGap - size.width
    let chosenX: CGFloat
    if rightCandidate <= maxX {
      chosenX = rightCandidate
    } else if leftCandidate >= minX {
      chosenX = leftCandidate
    } else {
      chosenX = min(max(rightCandidate, minX), maxX)
    }

    let minY = visibleFrame.minY + screenMargin
    let maxY = max(minY, visibleFrame.maxY - size.height - screenMargin)
    let y = min(max(pointer.y - size.height / 2, minY), maxY)
    return CGRect(x: chosenX.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }

  static func clampedFrame(centeredAt point: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGRect {
    let minX = visibleFrame.minX + screenMargin
    let maxX = max(minX, visibleFrame.maxX - size.width - screenMargin)
    let minY = visibleFrame.minY + screenMargin
    let maxY = max(minY, visibleFrame.maxY - size.height - screenMargin)
    let x = min(max(point.x - size.width / 2, minX), maxX)
    let y = min(max(point.y - size.height / 2, minY), maxY)
    return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }

  static func shouldDismissReceptor(mouseLocation: CGPoint, panelFrame: CGRect) -> Bool {
    !panelFrame.insetBy(dx: -dismissOutwardDistance, dy: -dismissOutwardDistance).contains(mouseLocation)
  }
}

// MARK: - 浮岛状态源

enum DropShelfFloatingIslandPhase: Equatable {
  case receptor
  case stashed
}

@MainActor
final class DropShelfFloatingIslandStore: ObservableObject {
  @Published var phase: DropShelfFloatingIslandPhase = .receptor
  @Published var itemIDs: [UUID] = []
  @Published var isDropHovering: Bool = false
  @Published var activeReceptorSlot: DropzoneActionSlot? = nil
  @Published var isShiftHeld: Bool = false
  @Published var isDraggingOut: Bool = false
}

// MARK: - 原生非激活浮岛窗口与拖放宿主

private final class DropShelfFloatingIslandPanel: NSPanel {
  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    isFloatingPanel = true
    level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 2)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isMovable = true
    isMovableByWindowBackground = true
    becomesKeyOnlyIfNeeded = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    ignoresMouseEvents = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    animationBehavior = .utilityWindow
    CaptureChromeWindowRegistry.configureAppWindow(self)
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

private final class DropShelfFloatingIslandHostingView<Content: View>: NSHostingView<Content> {
  var isReceptorPhase: (() -> Bool)?
  var canAcceptExternalDrop: ((NSPasteboard) -> Bool)?
  var onDropHoverChanged: ((Bool, DropzoneActionSlot?, Bool) -> Void)?
  var onPerformDrop: ((DropzoneActionSlot, NSPasteboard, NSEvent.ModifierFlags) -> Bool)?

  private var cachedChangeCount: Int?
  private var cachedAccepted = false

  required init(rootView: Content) {
    super.init(rootView: rootView)
    registerForDraggedTypes(DropShelfIngestor.registeredDraggedTypes)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
  override func wantsPeriodicDraggingUpdates() -> Bool { true }

  private func canAccept(_ pasteboard: NSPasteboard) -> Bool {
    if cachedChangeCount == pasteboard.changeCount { return cachedAccepted }
    let accepted = canAcceptExternalDrop?(pasteboard) == true
    cachedChangeCount = pasteboard.changeCount
    cachedAccepted = accepted
    return accepted
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    cachedChangeCount = nil
    return evaluateHover(sender)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    evaluateHover(sender)
  }

  override func draggingExited(_: NSDraggingInfo?) {
    onDropHoverChanged?(false, nil, false)
  }

  override func draggingEnded(_: NSDraggingInfo) {
    cachedChangeCount = nil
    onDropHoverChanged?(false, nil, false)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    cachedChangeCount = nil
    let slot: DropzoneActionSlot
    if isReceptorPhase?() == true {
      slot = DropShelfFloatingIslandLayout.receptorSlot(atWindowPoint: sender.draggingLocation, in: bounds.size) ?? .stash
    } else {
      slot = .stash
    }
    onDropHoverChanged?(false, nil, false)
    guard canAcceptExternalDrop?(sender.draggingPasteboard) == true else { return false }
    return onPerformDrop?(slot, sender.draggingPasteboard, NSEvent.modifierFlags) ?? false
  }

  private func evaluateHover(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard canAccept(sender.draggingPasteboard) else {
      onDropHoverChanged?(false, nil, false)
      return []
    }
    let slot: DropzoneActionSlot? = isReceptorPhase?() == true
      ? DropShelfFloatingIslandLayout.receptorSlot(atWindowPoint: sender.draggingLocation, in: bounds.size)
      : .stash
    onDropHoverChanged?(true, slot, NSEvent.modifierFlags.contains(.shift))
    return .copy
  }
}

// MARK: - 原地浮岛控制器

@MainActor
final class DropShelfFloatingIslandController {
  static let shared = DropShelfFloatingIslandController()

  let store = DropShelfFloatingIslandStore()

  private enum ReceptorAnchorMode {
    case besideCursor
    case rightEdge
  }

  private var panel: DropShelfFloatingIslandPanel?
  private var autoDockTimer: Timer?
  private var receptorPresentedAt: TimeInterval = 0
  private var receptorAnchorMode: ReceptorAnchorMode = .besideCursor
  private var cancellables: Set<AnyCancellable> = []

  private init() {
    QuickAccessPinShelfController.shared.store.$items
      .receive(on: RunLoop.main)
      .sink { [weak self] shelfItems in
        self?.reconcileWithShelfStore(shelfItems)
      }
      .store(in: &cancellables)
  }

  var isVisible: Bool { panel != nil }
  var isShowingReceptor: Bool { panel != nil && store.phase == .receptor }
  var isShowingBesideCursor: Bool { panel != nil && store.phase == .receptor && receptorAnchorMode == .besideCursor }

  /// 拖动文件即出 / 右缘唤醒：在屏幕右侧留边弹出与晃动完全一致的圆角浮岛；拖拽全程待命，松手未投入自动收起。
  func presentAtRightEdge(at mouseLocation: NSPoint, playHaptic: Bool = false) {
    cancelAutoDockTimer()
    let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? ScreenUtility.activeScreen()
    let visibleFrame = screen.visibleFrame

    // 严格互斥：唤起统一浮岛时自动接管并隐藏右缘停靠架，绝不同时弹出两个中转窗口。
    let shelf = QuickAccessPinShelfController.shared
    if shelf.isPanelVisible {
      shelf.hidePanelKeepingItems()
      syncAllShelfItemsIntoIsland(shelf.store.items)
    }

    // 浮岛里已有暂存文件时保持原位并置前，直接接受追加拖入，不打断用户已摆好的位置。
    if let panel, store.phase == .stashed, !store.itemIDs.isEmpty {
      panel.orderFrontRegardless()
      return
    }
    if !store.itemIDs.isEmpty {
      store.phase = .stashed
      let frame = DropShelfFloatingIslandLayout.rightSideStashedFrame(
        anchorY: mouseLocation.y,
        itemCount: store.itemIDs.count,
        visibleFrame: visibleFrame
      )
      ensurePanel(frame: frame)
      panel?.setFrame(frame, display: true)
      panel?.orderFrontRegardless()
      return
    }
    // 已处于光标旁接收态时，不强制拉回右缘。
    if isShowingBesideCursor { return }

    store.phase = .receptor
    store.isDropHovering = false
    receptorAnchorMode = .rightEdge
    receptorPresentedAt = ProcessInfo.processInfo.systemUptime
    let frame = DropShelfFloatingIslandLayout.rightSideReceptorFrame(
      anchorY: mouseLocation.y,
      visibleFrame: visibleFrame
    )
    ensurePanel(frame: frame)
    panel?.setFrame(frame, display: true)
    panel?.orderFrontRegardless()
    if playHaptic {
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
  }

  /// 外部渠道（如顶部 Dropzone「寄存框」「压缩」）收录新条目后，统一用同一套圆角浮岛呈现。
  func presentStashedFromExternal(_ added: [QuickAccessPinShelfItem], near anchorPoint: CGPoint? = nil) {
    guard !added.isEmpty else { return }
    cancelAutoDockTimer()
    let shelf = QuickAccessPinShelfController.shared
    if shelf.isPanelVisible {
      shelf.hidePanelKeepingItems()
    }
    syncAllShelfItemsIntoIsland(shelf.store.items)
    let existing = Set(store.itemIDs)
    let newIDs = added.map(\.id).filter { !existing.contains($0) }
    if !newIDs.isEmpty {
      store.itemIDs.insert(contentsOf: newIDs, at: 0)
    }
    store.phase = .stashed
    store.isDropHovering = false
    receptorAnchorMode = .rightEdge

    if let panel {
      resizePanelForStashedState()
      panel.orderFrontRegardless()
    } else {
      let refPoint = anchorPoint ?? NSEvent.mouseLocation
      let screen = NSScreen.screens.first(where: { $0.frame.contains(refPoint) }) ?? ScreenUtility.activeScreen()
      let anchorY = anchorPoint?.y ?? screen.visibleFrame.midY
      let frame = DropShelfFloatingIslandLayout.rightSideStashedFrame(
        anchorY: anchorY,
        itemCount: store.itemIDs.count,
        visibleFrame: screen.visibleFrame
      )
      ensurePanel(frame: frame)
      panel?.setFrame(frame, display: true)
      panel?.orderFrontRegardless()
    }
    scheduleAutoDockIfEnabled()
  }

  /// 晃两下、按空格或拖起文件直接弹出：将同一个圆角浮岛顺手呈现在光标右侧 28pt 处（靠右边缘自动翻左），不挡视线。
  func presentReceptor(at mouseLocation: NSPoint, playHaptic: Bool = true) {
    cancelAutoDockTimer()
    let shelf = QuickAccessPinShelfController.shared
    if shelf.isPanelVisible {
      shelf.hidePanelKeepingItems()
      syncAllShelfItemsIntoIsland(shelf.store.items)
    }
    let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? ScreenUtility.activeScreen()
    let visibleFrame = screen.visibleFrame

    if !store.itemIDs.isEmpty {
      store.phase = .stashed
      let target = DropShelfFloatingIslandLayout.stashedFrame(
        beside: mouseLocation,
        itemCount: store.itemIDs.count,
        visibleFrame: visibleFrame
      )
      let wasVisible = (panel != nil)
      ensurePanel(frame: target)
      panel?.setFrame(target, display: true, animate: wasVisible)
      panel?.orderFrontRegardless()
      if playHaptic {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
      }
      return
    }

    let wasAlreadyVisible = (panel != nil)
    store.phase = .receptor
    store.isDropHovering = false
    receptorAnchorMode = .besideCursor
    receptorPresentedAt = ProcessInfo.processInfo.systemUptime
    let frame = DropShelfFloatingIslandLayout.receptorFrame(beside: mouseLocation, visibleFrame: visibleFrame)
    ensurePanel(frame: frame)
    panel?.setFrame(frame, display: true, animate: wasAlreadyVisible)
    panel?.orderFrontRegardless()
    if playHaptic {
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
  }

  /// 拖拽进行中跟踪光标：实时同步 5 槽位高亮；仅光标旁唤起模式在宽限期过后明显拖离才自动收起。
  func updateDragPointer(at mouseLocation: NSPoint) {
    guard let panel, store.phase == .receptor else { return }
    let shiftHeld = NSEvent.modifierFlags.contains(.shift)
    if store.isShiftHeld != shiftHeld { store.isShiftHeld = shiftHeld }

    let inside = panel.frame.contains(mouseLocation)
    if store.isDropHovering != inside {
      store.isDropHovering = inside
    }
    if inside {
      let windowPoint = panel.convertPoint(fromScreen: mouseLocation)
      let hit = DropShelfFloatingIslandLayout.receptorSlot(atWindowPoint: windowPoint, in: panel.frame.size)
      if store.activeReceptorSlot != hit {
        store.activeReceptorSlot = hit
        if hit != nil {
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
      }
      return
    }
    if store.activeReceptorSlot != nil { store.activeReceptorSlot = nil }

    guard receptorAnchorMode == .besideCursor else { return }
    // 刚在光标右侧弹出时留 0.9s 宽限，方便用户顺势滑入
    guard ProcessInfo.processInfo.systemUptime - receptorPresentedAt >= 0.9 else { return }
    if DropShelfFloatingIslandLayout.shouldDismissReceptor(mouseLocation: mouseLocation, panelFrame: panel.frame) {
      dismiss()
    }
  }

  /// 外部拖拽松手收尾：若仍是空接收圈（未命中落点），立刻收起。
  func handleExternalDragEnded() {
    store.isDropHovering = false
    store.activeReceptorSlot = nil
    store.isShiftHeld = false
    if store.phase == .receptor && store.itemIDs.isEmpty {
      dismiss()
    }
  }

  /// 一键收边：将浮岛顺滑推向屏幕右侧并淡出，直接以最小胶囊态静默停靠在右缘（不再先弹出大抽屉）。
  func dockToRightShelf() {
    cancelAutoDockTimer()
    let currentPanel = panel
    let center = currentPanel.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) }
    let screen = center.flatMap { pt in NSScreen.screens.first(where: { $0.frame.contains(pt) }) }
      ?? ScreenUtility.activeScreen()
    let anchorY = center?.y ?? screen.visibleFrame.midY

    guard let animatingPanel = currentPanel else {
      dismiss(removeItemsFromShelf: false)
      QuickAccessPinShelfController.shared.dockFromFloatingIsland(preferredScreen: screen, anchorY: anchorY)
      return
    }

    let collapsedSize = QuickAccessPinShelfLayout.collapsedSize(itemCount: max(store.itemIDs.count, 1))
    let targetRect = CGRect(
      x: screen.frame.maxX - collapsedSize.width,
      y: min(
        max(anchorY - collapsedSize.height / 2, screen.visibleFrame.minY + 14),
        max(screen.visibleFrame.minY + 14, screen.visibleFrame.maxY - collapsedSize.height - 14)
      ),
      width: collapsedSize.width,
      height: collapsedSize.height
    )

    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = 0.16
      ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      animatingPanel.animator().setFrame(targetRect, display: true)
      animatingPanel.animator().alphaValue = 0
    }, completionHandler: { [weak self] in
      Task { @MainActor in
        animatingPanel.alphaValue = 1
        self?.dismiss(removeItemsFromShelf: false)
        QuickAccessPinShelfController.shared.dockFromFloatingIsland(preferredScreen: screen, anchorY: anchorY)
      }
    })
  }

  /// 关闭浮岛；可选同时清除岛内未锁定条目。
  func dismiss(removeItemsFromShelf: Bool = false) {
    cancelAutoDockTimer()
    let idsToClear = store.itemIDs
    store.itemIDs = []
    store.isDropHovering = false
    store.activeReceptorSlot = nil
    store.isShiftHeld = false
    store.isDraggingOut = false
    store.phase = .receptor
    panel?.close()
    panel = nil

    if removeItemsFromShelf && !idsToClear.isEmpty {
      let shelf = QuickAccessPinShelfController.shared
      for id in idsToClear {
        if let item = shelf.store.items.first(where: { $0.id == id }), !item.isLocked {
          shelf.closeItem(id: id)
        }
      }
    }
  }

  // MARK: - 内部数据与窗口协同

  private func handleDrop(
    slot: DropzoneActionSlot,
    pasteboard: NSPasteboard,
    modifiers: NSEvent.ModifierFlags
  ) -> Bool {
    if slot != .stash {
      let anchor = panel?.frame ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1))
      if store.phase == .receptor && store.itemIDs.isEmpty {
        dismiss(removeItemsFromShelf: false)
      }
      return DropShelfMenuBarDropzoneController.executeDropAction(
        slot: slot,
        pasteboard: pasteboard,
        modifiers: modifiers,
        anchorRect: anchor
      )
    }

    let shelf = QuickAccessPinShelfController.shared
    let added = shelf.stashFromPasteboardForFloatingIsland(pasteboard, groupAsStack: modifiers.contains(.shift))
    guard !added.isEmpty else { return false }

    let existing = Set(store.itemIDs)
    let newIDs = added.map(\.id).filter { !existing.contains($0) }
    if !newIDs.isEmpty {
      store.itemIDs.insert(contentsOf: newIDs, at: 0)
    }
    store.phase = .stashed
    store.isDropHovering = false
    store.activeReceptorSlot = nil

    resizePanelForStashedState()
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    scheduleAutoDockIfEnabled()
    return true
  }

  private func resizePanelForStashedState() {
    guard let panel else { return }
    let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
    let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? ScreenUtility.activeScreen()
    let target = DropShelfFloatingIslandLayout.stashedFrame(
      centeredAt: center,
      itemCount: store.itemIDs.count,
      visibleFrame: screen.visibleFrame
    )
    panel.setFrame(target, display: true, animate: true)
    panel.orderFrontRegardless()
  }

  private func reconcileWithShelfStore(_ shelfItems: [QuickAccessPinShelfItem]) {
    guard panel != nil, store.phase == .stashed else { return }
    let liveIDs = Set(shelfItems.map(\.id))
    let filtered = store.itemIDs.filter { liveIDs.contains($0) }
    if filtered != store.itemIDs {
      store.itemIDs = filtered
    }
    if filtered.isEmpty {
      dismiss()
    } else {
      resizePanelForStashedState()
    }
  }

  private func scheduleAutoDockIfEnabled() {
    cancelAutoDockTimer()
    let autoDock = UserDefaults.standard.bool(forKey: PreferencesKeys.dropShelfIslandAutoDockEnabled)
    guard autoDock else { return }
    let timer = Timer(timeInterval: 2.0, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, let panel = self.panel else { return }
        self.autoDockTimer = nil
        if self.store.isDraggingOut || self.store.isDropHovering { return }
        if panel.frame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation) {
          self.scheduleAutoDockIfEnabled()
          return
        }
        self.dockToRightShelf()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    autoDockTimer = timer
  }

  private func cancelAutoDockTimer() {
    autoDockTimer?.invalidate()
    autoDockTimer = nil
  }

  private func ensurePanel(frame: CGRect) {
    if QuickAccessPinShelfController.shared.isPanelVisible {
      QuickAccessPinShelfController.shared.hidePanelKeepingItems()
    }
    if panel != nil { return }
    let window = DropShelfFloatingIslandPanel(contentRect: frame)
    let view = DropShelfFloatingIslandView(
      islandStore: store,
      shelfStore: QuickAccessPinShelfController.shared.store,
      onDockToRight: { [weak self] in self?.dockToRightShelf() },
      onDismiss: { [weak self] in self?.dismiss(removeItemsFromShelf: true) },
      onToggleLockAll: { [weak self] in self?.toggleLockForIslandItems() },
      onQuickAction: { [weak self] slot in self?.runQuickActionOnIslandItems(slot) },
      onRemoveItem: { id in QuickAccessPinShelfController.shared.closeItem(id: id) },
      onOpenItem: { item in QuickAccessPinShelfController.shared.openItemInEditor(item: item) },
      onCopyItem: { item in QuickAccessPinShelfController.shared.copyToClipboard(item: item) },
      onRevealItem: { item in QuickAccessPinShelfController.shared.revealInFinder(item: item) },
      onPrepareDragPayload: { items in QuickAccessPinShelfController.shared.prepareNativeDragPayload(for: items) },
      onDragOutCompleted: { [weak self] items, succeeded in
        self?.store.isDraggingOut = false
        QuickAccessPinShelfController.shared.handleDragOutCompleted(items: items, succeeded: succeeded)
      }
    )
    let hosting = DropShelfFloatingIslandHostingView(rootView: view)
    hosting.isReceptorPhase = { [weak self] in self?.store.phase == .receptor }
    hosting.canAcceptExternalDrop = { [weak self] pb in
      guard let self, !self.store.isDraggingOut, !QuickAccessPinShelfController.shared.store.isDraggingOut else {
        return false
      }
      return DropShelfIngestor.canAccept(pasteboard: pb)
    }
    hosting.onDropHoverChanged = { [weak self] hovering, slot, shiftHeld in
      guard let self else { return }
      if self.store.isDropHovering != hovering { self.store.isDropHovering = hovering }
      if self.store.activeReceptorSlot != slot { self.store.activeReceptorSlot = slot }
      if self.store.isShiftHeld != shiftHeld { self.store.isShiftHeld = shiftHeld }
      if hovering { self.cancelAutoDockTimer() }
    }
    hosting.onPerformDrop = { [weak self] slot, pb, modifiers in
      self?.handleDrop(slot: slot, pasteboard: pb, modifiers: modifiers) ?? false
    }
    hosting.sizingOptions = []
    hosting.frame = NSRect(origin: .zero, size: frame.size)
    hosting.autoresizingMask = [.width, .height]
    window.contentView = hosting
    panel = window
  }

  private func syncAllShelfItemsIntoIsland(_ shelfItems: [QuickAccessPinShelfItem]) {
    let existing = Set(store.itemIDs)
    let missing = shelfItems.map(\.id).filter { !existing.contains($0) }
    if !missing.isEmpty {
      store.itemIDs.append(contentsOf: missing)
    }
  }

  private func islandItems() -> [QuickAccessPinShelfItem] {
    let byID = Dictionary(uniqueKeysWithValues: QuickAccessPinShelfController.shared.store.items.map { ($0.id, $0) })
    return store.itemIDs.compactMap { byID[$0] }
  }

  private func toggleLockForIslandItems() {
    let items = islandItems()
    guard !items.isEmpty else { return }
    let shouldLock = items.contains { !$0.isLocked }
    for item in items where item.isLocked != shouldLock {
      QuickAccessPinShelfController.shared.toggleLock(id: item.id, applyToAll: false)
    }
  }

  private func runQuickActionOnIslandItems(_ slot: DropzoneActionSlot) {
    let items = islandItems()
    guard !items.isEmpty else { return }
    let anchor = panel?.frame ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1))
    DropShelfMenuBarDropzoneController.executeQuickActionOnItems(
      slot: slot,
      items: items,
      anchorRect: anchor
    )
  }
}
