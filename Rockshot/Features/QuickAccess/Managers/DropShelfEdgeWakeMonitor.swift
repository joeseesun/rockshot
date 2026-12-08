/**
 * [INPUT]: 依赖 AppKit（NSEvent / NSPasteboard / NSScreen）、PreferencesKeys、DropShelfIngestor、
 *          QuickAccessPinShelfController、DropShelfFloatingIslandController 与 DropShelfMenuBarDropzoneController。
 * [OUTPUT]: 提供 DragShakeDetector（纯函数晃动检测状态机）与 DropShelfEdgeWakeMonitor.shared
 *           （抗 CoreDrag 吞事件的系统级拖拽嗅探层：驱动晃两下原地浮岛、空格瞬唤、菜单栏 Dropzone 与右缘磁吸）。
 * [POS]: Features/QuickAccess/Managers 的统一外部拖拽唤醒协调器。空闲态仅做位运算与 changeCount 比较（零剪贴板 IPC），
 *        检测到真实外部拖拽后切入 40Hz 光标采样，彻底规避 CoreDrag 拦截全局 leftMouseDragged 的问题。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Foundation

// MARK: - 纯函数拖拽晃动检测器（Dropover 模式）

nonisolated struct DragShakeDetector: Equatable, Sendable {
  struct Config: Equatable, Sendable {
    var windowDuration: TimeInterval = 0.55
    var minLegDistance: CGFloat = 22
    var minTotalDistance: CGFloat = 120
    var requiredReversals: Int = 3
    var cooldownDuration: TimeInterval = 1.0
  }

  private struct ReversalEvent: Equatable, Sendable {
    let timestamp: TimeInterval
    let distance: CGFloat
  }

  let config: Config
  private var lastPoint: CGPoint?
  private var xDirection: Int = 0
  private var xAccumulated: CGFloat = 0
  private var yDirection: Int = 0
  private var yAccumulated: CGFloat = 0
  private var xReversals: [ReversalEvent] = []
  private var yReversals: [ReversalEvent] = []
  private var lastTriggerTimestamp: TimeInterval?

  init(config: Config = Config()) {
    self.config = config
  }

  mutating func reset() {
    lastPoint = nil
    xDirection = 0
    xAccumulated = 0
    yDirection = 0
    yAccumulated = 0
    xReversals.removeAll(keepingCapacity: true)
    yReversals.removeAll(keepingCapacity: true)
  }

  /// 喂入一次拖拽光标样本；在滑动时间窗内检测到足够多次有效方向折返时返回 true。
  mutating func record(point: CGPoint, timestamp: TimeInterval) -> Bool {
    if let lastTriggerTimestamp, timestamp - lastTriggerTimestamp < config.cooldownDuration {
      lastPoint = point
      return false
    }

    guard let prev = lastPoint else {
      lastPoint = point
      return false
    }
    lastPoint = point

    let dx = point.x - prev.x
    let dy = point.y - prev.y

    processAxis(
      delta: dx,
      timestamp: timestamp,
      direction: &xDirection,
      accumulated: &xAccumulated,
      reversals: &xReversals
    )
    processAxis(
      delta: dy,
      timestamp: timestamp,
      direction: &yDirection,
      accumulated: &yAccumulated,
      reversals: &yReversals
    )

    let cutoff = timestamp - config.windowDuration
    xReversals.removeAll { $0.timestamp < cutoff }
    yReversals.removeAll { $0.timestamp < cutoff }

    let xTotal = xReversals.reduce(CGFloat(0)) { $0 + $1.distance } + abs(xAccumulated)
    let yTotal = yReversals.reduce(CGFloat(0)) { $0 + $1.distance } + abs(yAccumulated)

    let xTriggered = xReversals.count >= config.requiredReversals && xTotal >= config.minTotalDistance
    let yTriggered = yReversals.count >= config.requiredReversals && yTotal >= config.minTotalDistance
    let circleTriggered = (xReversals.count + yReversals.count) >= (config.requiredReversals + 1)
      && (xTotal + yTotal) >= config.minTotalDistance

    if xTriggered || yTriggered || circleTriggered {
      lastTriggerTimestamp = timestamp
      reset()
      return true
    }
    return false
  }

  private func processAxis(
    delta: CGFloat,
    timestamp: TimeInterval,
    direction: inout Int,
    accumulated: inout CGFloat,
    reversals: inout [ReversalEvent]
  ) {
    guard abs(delta) >= 1.5 else { return }
    let stepDir = delta > 0 ? 1 : -1

    if direction == 0 {
      direction = stepDir
      accumulated = delta
      return
    }

    if stepDir == direction {
      accumulated += delta
    } else {
      if abs(accumulated) >= config.minLegDistance {
        reversals.append(ReversalEvent(timestamp: timestamp, distance: abs(accumulated)))
        direction = stepDir
        accumulated = delta
      } else {
        // 小幅反向抖动先抵消，防止微颤误计为一次折返
        accumulated += delta
        if accumulated == 0 {
          direction = 0
        } else if (accumulated > 0 ? 1 : -1) != direction {
          direction = stepDir
        }
      }
    }
  }
}

// MARK: - 抗 CoreDrag 吞事件的全局外部拖拽嗅探器

@MainActor
final class DropShelfEdgeWakeMonitor {
  static let shared = DropShelfEdgeWakeMonitor()

  nonisolated static let rightEdgeWakeDistance: CGFloat = 44
  nonisolated static let rightEdgeExpandDistance: CGFloat = 84
  nonisolated static let rightEdgeRetractDistance: CGFloat = 320
  /// 提前感应区：水平向图标两侧各扩 110pt、纵向从屏幕顶边向下延展 96pt（刘海菜单栏下方约 58pt），
  /// 拖动接近菜单栏下方即提前滑出面板，无需顶到屏幕上沿从而避免误触 macOS 多桌面/调度中心。
  nonisolated static let menuBarHorizontalPadding: CGFloat = 110
  nonisolated static let menuBarVerticalBand: CGFloat = 96
  private static let idlePollInterval: TimeInterval = 0.16
  private static let activePollInterval: TimeInterval = 0.025
  private static let spaceKeyCode: UInt16 = 49

  /// 由 AppStatusBarController 注入，返回当前菜单栏图标在屏幕坐标中的外框。
  var statusItemScreenFrameProvider: (() -> CGRect?)?

  private var localMouseMonitor: Any?
  private var globalMouseMonitor: Any?
  private var localKeyMonitor: Any?
  private var globalKeyMonitor: Any?
  private var idlePollTimer: Timer?
  private var activePollTimer: Timer?
  private var pendingRetractWorkItem: DispatchWorkItem?

  private var idleDragChangeCount: Int = 0
  private var checkedDragChangeCount: Int?
  private var cachedCanAcceptDrag = false
  private var isTrackingExternalDrag = false
  private var shakeDetector = DragShakeDetector()

  private init() {}

  func start() {
    guard !DatabaseManager.isRunningUnderXCTest, localMouseMonitor == nil else { return }
    idleDragChangeCount = NSPasteboard(name: .drag).changeCount

    let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
    localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      MainActor.assumeIsolated {
        self?.handleMouseEvent(type: event.type)
      }
      return event
    }
    globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
      let eventType = event.type
      Task { @MainActor in
        self?.handleMouseEvent(type: eventType)
      }
    }

    startIdlePollTimer()
  }

  func stop() {
    stopActiveDragSession(retractUI: false)
    idlePollTimer?.invalidate()
    idlePollTimer = nil
    if let localMouseMonitor {
      NSEvent.removeMonitor(localMouseMonitor)
      self.localMouseMonitor = nil
    }
    if let globalMouseMonitor {
      NSEvent.removeMonitor(globalMouseMonitor)
      self.globalMouseMonitor = nil
    }
  }

  /// 纯几何判定：光标位于当前屏幕右缘唤醒带宽内，且该 Y 高度右侧没有紧邻副屏。
  nonisolated static func isNearExposedRightEdge(
    mouseLocation: CGPoint,
    screenFrame: CGRect,
    otherScreenFrames: [CGRect],
    wakeDistance: CGFloat = rightEdgeWakeDistance
  ) -> Bool {
    guard screenFrame.contains(mouseLocation),
          mouseLocation.x >= screenFrame.maxX - wakeDistance
    else { return false }
    let hasRightNeighbor = otherScreenFrames.contains { other in
      abs(other.minX - screenFrame.maxX) <= 2
        && mouseLocation.y >= other.minY
        && mouseLocation.y <= other.maxY
    }
    return !hasRightNeighbor
  }

  /// 纯几何判定：拖拽光标靠近顶部菜单栏图标热区（比 22px 图标宽得多，接近 Dropzone 体验）。
  nonisolated static func isNearMenuBarDropzone(
    mouseLocation: CGPoint,
    statusItemFrame: CGRect?,
    screenFrame: CGRect,
    horizontalPadding: CGFloat = menuBarHorizontalPadding,
    verticalBand: CGFloat = menuBarVerticalBand
  ) -> Bool {
    guard screenFrame.contains(mouseLocation),
          mouseLocation.y >= screenFrame.maxY - verticalBand
    else { return false }
    guard let statusItemFrame, !statusItemFrame.isEmpty else { return false }
    let expanded = CGRect(
      x: statusItemFrame.minX - horizontalPadding,
      y: screenFrame.maxY - verticalBand,
      width: statusItemFrame.width + horizontalPadding * 2,
      height: verticalBand + 6
    )
    return expanded.contains(mouseLocation)
  }

  // MARK: - 事件与轮询驱动

  private func handleMouseEvent(type: NSEvent.EventType) {
    switch type {
    case .leftMouseDown:
      // 每次新按下左键时刷新拖拽剪贴板基线，彻底隔离普通拖窗/划词与真实文件拖拽。
      idleDragChangeCount = NSPasteboard(name: .drag).changeCount
      checkedDragChangeCount = nil
      cachedCanAcceptDrag = false
      shakeDetector.reset()
    case .leftMouseUp:
      stopActiveDragSession(retractUI: true)
    case .leftMouseDragged:
      pollForDragStartOrUpdate()
    default:
      break
    }
  }

  private func startIdlePollTimer() {
    guard idlePollTimer == nil else { return }
    let timer = Timer(timeInterval: Self.idlePollInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.idlePollTick()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    idlePollTimer = timer
  }

  private func idlePollTick() {
    let leftPressed = (NSEvent.pressedMouseButtons & 1) != 0
    if !leftPressed {
      if isTrackingExternalDrag {
        stopActiveDragSession(retractUI: true)
      } else {
        let current = NSPasteboard(name: .drag).changeCount
        if current != idleDragChangeCount {
          idleDragChangeCount = current
          checkedDragChangeCount = nil
          cachedCanAcceptDrag = false
        }
      }
      return
    }
    guard !isTrackingExternalDrag else { return }
    pollForDragStartOrUpdate()
  }

  private func pollForDragStartOrUpdate() {
    let shelf = QuickAccessPinShelfController.shared
    let island = DropShelfFloatingIslandController.shared
    guard !shelf.store.isDraggingOut, !island.store.isDraggingOut else {
      idleDragChangeCount = NSPasteboard(name: .drag).changeCount
      return
    }

    let anyWakeEnabled = isAutoShowOnDragEnabled
      || isShakeWakeEnabled
      || isSpaceWakeEnabled
      || isEdgeWakeEnabled
      || isMenuBarDropzoneEnabled
    guard anyWakeEnabled else { return }

    let dragBoard = NSPasteboard(name: .drag)
    let currentChangeCount = dragBoard.changeCount
    guard currentChangeCount != idleDragChangeCount else { return }

    if checkedDragChangeCount != currentChangeCount {
      checkedDragChangeCount = currentChangeCount
      cachedCanAcceptDrag = DropShelfIngestor.canAccept(pasteboard: dragBoard)
    }
    guard cachedCanAcceptDrag else { return }

    if !isTrackingExternalDrag {
      beginActiveDragSession()
    }
    activePollTick()
  }

  private func beginActiveDragSession() {
    pendingRetractWorkItem?.cancel()
    pendingRetractWorkItem = nil
    isTrackingExternalDrag = true
    shakeDetector.reset()
    installSpaceWakeMonitorsIfNeeded()

    // Yoink 模式：拖起文件/图片/文本即静默滑出右缘中转接收位，随时可投入；
    // 同时不影响原地左右晃两下/按空格唤起便携浮岛，或靠近顶部图标触发 Dropzone。
    if isAutoShowOnDragEnabled {
      QuickAccessPinShelfController.shared.activateEdgeDragReceptor(
        at: NSEvent.mouseLocation,
        playHaptic: false,
        expandExistingDrawer: false
      )
    }

    guard activePollTimer == nil else { return }
    let timer = Timer(timeInterval: Self.activePollInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.activePollTick()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    activePollTimer = timer
  }

  private func activePollTick() {
    guard isTrackingExternalDrag else { return }
    let leftPressed = (NSEvent.pressedMouseButtons & 1) != 0
    if !leftPressed {
      stopActiveDragSession(retractUI: true)
      return
    }

    let shelf = QuickAccessPinShelfController.shared
    let island = DropShelfFloatingIslandController.shared
    if shelf.store.isDraggingOut || island.store.isDraggingOut {
      stopActiveDragSession(retractUI: false)
      return
    }

    let mouseLocation = NSEvent.mouseLocation
    let now = ProcessInfo.processInfo.systemUptime

    // 1. 晃两下原地浮岛（Dropover）
    if isShakeWakeEnabled {
      let island = DropShelfFloatingIslandController.shared
      if !island.isShowingReceptor {
        if shakeDetector.record(point: mouseLocation, timestamp: now) {
          island.presentReceptor(at: mouseLocation)
        }
      } else {
        island.updateDragPointer(at: mouseLocation)
      }
    }

    let screens = NSScreen.screens
    guard let activeScreen = screens.first(where: { $0.frame.contains(mouseLocation) }) else { return }

    // 2. 顶部菜单栏图标 Dropzone 面板（每次采样同步指针坐标，确保悬停高亮按指针实时切换）
    if isMenuBarDropzoneEnabled {
      let statusFrame = statusItemScreenFrameProvider?()
      let dropzone = DropShelfMenuBarDropzoneController.shared
      if Self.isNearMenuBarDropzone(
        mouseLocation: mouseLocation,
        statusItemFrame: statusFrame,
        screenFrame: activeScreen.frame
      ) {
        dropzone.presentForExternalDrag(anchorRect: statusFrame)
      }
      if dropzone.isVisible {
        dropzone.updateExternalDragPointer(at: mouseLocation)
      }
    }

    // 3. 右侧边缘中转架：开启「拖动即出」时全程静默待命（松手未投入自动收回）；
    //    若已存有文件，指针靠近右缘 84pt 自动展开抽屉方便追加投入。
    let otherFrames = screens.filter { $0 !== activeScreen }.map(\.frame)
    if isAutoShowOnDragEnabled {
      if shelf.store.isEmpty, !shelf.store.isEdgeWakePreviewing {
        shelf.activateEdgeDragReceptor(
          at: mouseLocation,
          playHaptic: false,
          expandExistingDrawer: false
        )
      } else if !shelf.store.isEmpty,
                Self.isNearExposedRightEdge(
                  mouseLocation: mouseLocation,
                  screenFrame: activeScreen.frame,
                  otherScreenFrames: otherFrames,
                  wakeDistance: Self.rightEdgeExpandDistance
                ) {
        shelf.activateEdgeDragReceptor(at: mouseLocation, playHaptic: false, expandExistingDrawer: true)
      }
      shelf.updateExternalDragPointer(at: mouseLocation)
    } else if isEdgeWakeEnabled {
      if Self.isNearExposedRightEdge(
        mouseLocation: mouseLocation,
        screenFrame: activeScreen.frame,
        otherScreenFrames: otherFrames
      ) {
        shelf.activateEdgeDragReceptor(at: mouseLocation)
      } else if shelf.store.isEdgeWakePreviewing,
                !shelf.store.isDropTargetHighlighted,
                mouseLocation.x < activeScreen.frame.maxX - Self.rightEdgeRetractDistance {
        shelf.endEdgeDragReceptorIfEmpty()
      }
      shelf.updateExternalDragPointer(at: mouseLocation)
    }
  }

  private func stopActiveDragSession(retractUI: Bool) {
    let wasTracking = isTrackingExternalDrag
    isTrackingExternalDrag = false
    activePollTimer?.invalidate()
    activePollTimer = nil
    removeSpaceWakeMonitors()
    shakeDetector.reset()
    idleDragChangeCount = NSPasteboard(name: .drag).changeCount
    checkedDragChangeCount = nil
    cachedCanAcceptDrag = false

    guard retractUI || wasTracking else { return }
    // 关键：必须给 AppKit/CoreDrag 留足 250ms 宽限，等待 performDragOperation 先完成落点收录；
    // 若在 leftMouseUp 同步调用 endEdgeDragReceptorIfEmpty() 会直接 close 窗口导致右侧中转栏放不进任何文件。
    pendingRetractWorkItem?.cancel()
    let retractWork = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        self?.pendingRetractWorkItem = nil
        guard self?.isTrackingExternalDrag != true else { return }
        QuickAccessPinShelfController.shared.endEdgeDragReceptorIfEmpty()
        DropShelfFloatingIslandController.shared.handleExternalDragEnded()
        DropShelfMenuBarDropzoneController.shared.handleExternalDragEnded()
      }
    }
    pendingRetractWorkItem = retractWork
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: retractWork)
  }

  // MARK: - 拖动时按空格瞬唤

  private func installSpaceWakeMonitorsIfNeeded() {
    guard isSpaceWakeEnabled, localKeyMonitor == nil else { return }
    localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
      MainActor.assumeIsolated {
        if self?.handleSpaceWakeKey(event) == true {
          return
        }
      }
      return event
    }
    globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
      let keyCode = event.keyCode
      let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      Task { @MainActor in
        self?.handleSpaceWakeKeyCode(keyCode, modifiers: modifiers)
      }
    }
  }

  private func removeSpaceWakeMonitors() {
    if let localKeyMonitor {
      NSEvent.removeMonitor(localKeyMonitor)
      self.localKeyMonitor = nil
    }
    if let globalKeyMonitor {
      NSEvent.removeMonitor(globalKeyMonitor)
      self.globalKeyMonitor = nil
    }
  }

  @discardableResult
  private func handleSpaceWakeKey(_ event: NSEvent) -> Bool {
    handleSpaceWakeKeyCode(event.keyCode, modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
  }

  @discardableResult
  private func handleSpaceWakeKeyCode(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
    guard isTrackingExternalDrag, isSpaceWakeEnabled, keyCode == Self.spaceKeyCode else { return false }
    let disallowed: NSEvent.ModifierFlags = [.command, .control, .option]
    guard modifiers.isDisjoint(with: disallowed) else { return false }
    DropShelfFloatingIslandController.shared.presentReceptor(at: NSEvent.mouseLocation)
    return true
  }

  // MARK: - 偏好读取

  private var isAutoShowOnDragEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfAutoShowOnDragEnabled) as? Bool ?? true
  }

  private var isEdgeWakeEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfEdgeWakeEnabled) as? Bool ?? true
  }

  private var isShakeWakeEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfShakeToWakeEnabled) as? Bool ?? true
  }

  private var isSpaceWakeEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfSpaceToWakeEnabled) as? Bool ?? true
  }

  private var isMenuBarDropzoneEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfMenuBarDropzoneEnabled) as? Bool ?? true
  }
}
