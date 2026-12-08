/**
 * [INPUT]: 依赖 AppKit（NSEvent / NSPasteboard / NSScreen）、PreferencesKeys、DropShelfIngestor 与 QuickAccessPinShelfController。
 * [OUTPUT]: 提供 DropShelfEdgeWakeMonitor.shared（Yoink 式右缘文件拖拽唤醒监听器与多屏贴边纯判定函数）。
 * [POS]: Features/QuickAccess/Managers 的系统级拖拽嗅探层。通过比较 `.drag` 剪贴板 changeCount 做到每次外部拖拽会话最多读取一次
 *        剪贴板载荷，普通窗口拖动与框选文字零 IPC 开销；并在 CoreDrag 吞掉 mouseUp 时由按压看门狗可靠收起空接收器。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Foundation

@MainActor
final class DropShelfEdgeWakeMonitor {
  static let shared = DropShelfEdgeWakeMonitor()

  nonisolated static let rightEdgeWakeDistance: CGFloat = 28
  nonisolated static let rightEdgeRetractDistance: CGFloat = 320

  private var localMonitor: Any?
  private var globalMonitor: Any?
  private var releaseWatchdogTimer: Timer?
  private var idleDragChangeCount: Int = 0
  private var checkedDragChangeCount: Int?
  private var cachedCanAcceptDrag = false

  private init() {}

  func start() {
    guard !DatabaseManager.isRunningUnderXCTest, localMonitor == nil else { return }
    idleDragChangeCount = NSPasteboard(name: .drag).changeCount

    let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      MainActor.assumeIsolated {
        self?.handleEvent(type: event.type)
      }
      return event
    }
    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
      let eventType = event.type
      Task { @MainActor in
        self?.handleEvent(type: eventType)
      }
    }
  }

  func stop() {
    stopReleaseWatchdog()
    if let localMonitor {
      NSEvent.removeMonitor(localMonitor)
      self.localMonitor = nil
    }
    if let globalMonitor {
      NSEvent.removeMonitor(globalMonitor)
      self.globalMonitor = nil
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

  private func handleEvent(type: NSEvent.EventType) {
    switch type {
    case .leftMouseDown:
      // 每次按下左键时刷新拖拽剪贴板基线序号，避免上一次 CoreDrag 吞掉 mouseUp 后遗留的旧 changeCount
      // 在后续普通框选文字、拖动右侧滚动条或移动窗口时误触发边缘唤醒。
      idleDragChangeCount = NSPasteboard(name: .drag).changeCount
      checkedDragChangeCount = nil
      cachedCanAcceptDrag = false
    case .leftMouseUp:
      endDragTracking()
    case .leftMouseDragged:
      handleMouseDragged()
    default:
      break
    }
  }

  private func handleMouseDragged() {
    let shelf = QuickAccessPinShelfController.shared
    guard !shelf.store.isDraggingOut else {
      idleDragChangeCount = NSPasteboard(name: .drag).changeCount
      return
    }
    let enabled = UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfEdgeWakeEnabled) as? Bool ?? true
    guard enabled else { return }

    let dragBoard = NSPasteboard(name: .drag)
    let currentChangeCount = dragBoard.changeCount
    guard currentChangeCount != idleDragChangeCount else { return }

    if checkedDragChangeCount != currentChangeCount {
      checkedDragChangeCount = currentChangeCount
      cachedCanAcceptDrag = DropShelfIngestor.canAccept(pasteboard: dragBoard)
      startReleaseWatchdogIfNeeded()
    }
    guard cachedCanAcceptDrag else { return }

    let mouseLocation = NSEvent.mouseLocation
    let screens = NSScreen.screens
    guard let activeScreen = screens.first(where: { $0.frame.contains(mouseLocation) }) else { return }
    let otherFrames = screens.filter { $0 !== activeScreen }.map(\.frame)

    if Self.isNearExposedRightEdge(
      mouseLocation: mouseLocation,
      screenFrame: activeScreen.frame,
      otherScreenFrames: otherFrames
    ) {
      shelf.activateEdgeDragReceptor(at: mouseLocation)
      startReleaseWatchdogIfNeeded()
    } else if shelf.store.isEdgeWakePreviewing,
              !shelf.store.isDropTargetHighlighted,
              mouseLocation.x < activeScreen.frame.maxX - Self.rightEdgeRetractDistance {
      shelf.endEdgeDragReceptorIfEmpty()
    }
  }

  private func endDragTracking() {
    stopReleaseWatchdog()
    idleDragChangeCount = NSPasteboard(name: .drag).changeCount
    checkedDragChangeCount = nil
    cachedCanAcceptDrag = false
    QuickAccessPinShelfController.shared.endEdgeDragReceptorIfEmpty()
  }

  private func startReleaseWatchdogIfNeeded() {
    guard releaseWatchdogTimer == nil else { return }
    let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        if (NSEvent.pressedMouseButtons & 1) == 0 {
          self.endDragTracking()
        }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    releaseWatchdogTimer = timer
  }

  private func stopReleaseWatchdog() {
    releaseWatchdogTimer?.invalidate()
    releaseWatchdogTimer = nil
  }
}
