/**
 * [INPUT]: 依赖 QuickAccessPinWindow 与 QuickAccessPinWindowState；依赖 QuickAccessSuperPinModels 的命令；
 *          依赖 QuickAccessPinShelfController / QuickAccessPinShelfLayout 承载右侧统一堆叠收纳栈；
 *          依赖 QuickAccessPinTextRecognizer 与 ClipboardHelper 完成即时 OCR。
 * [OUTPUT]: 提供 QuickAccessSuperPinController：统一调度单个钉图的穿透切换、边框美化转发、透明度步进、
 *           拖拽右缘收纳进右侧栈 / 从收纳栈恢复，以及 Vision 即时文字识别。
 * [POS]: 超级钉图的协调层。由 QuickAccessPinWindowController 一对一持有，把窗口事件翻译成状态迁移与右侧收纳栈动作。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit

@MainActor
final class QuickAccessSuperPinController {
  /// 拖拽位移超过这个距离才算真正移动过窗口，避免贴边单击误触发收纳。
  private static let minimumDragDistanceForSnap: CGFloat = 6

  private weak var window: QuickAccessPinWindow?
  private weak var state: QuickAccessPinWindowState?
  private let onBeforeGeometryChange: () -> Void
  private let onToggleBeautify: () -> Void
  private let cleanImageProvider: () -> NSImage
  private let onShelfCloseRequested: () -> Void

  private var collapsedPinFrame: NSRect?
  private var dragInitialOrigin: NSPoint?
  private var dragWatchTimer: Timer?
  private var ocrTask: Task<Void, Never>?

  init(
    window: QuickAccessPinWindow,
    state: QuickAccessPinWindowState,
    onBeforeGeometryChange: @escaping () -> Void,
    onToggleBeautify: @escaping () -> Void = {},
    cleanImageProvider: @escaping () -> NSImage,
    onShelfCloseRequested: @escaping () -> Void = {}
  ) {
    self.window = window
    self.state = state
    self.onBeforeGeometryChange = onBeforeGeometryChange
    self.onToggleBeautify = onToggleBeautify
    self.cleanImageProvider = cleanImageProvider
    self.onShelfCloseRequested = onShelfCloseRequested
  }

  nonisolated deinit {}

  // ==========================================================================
  // MARK: - 命令分发
  // ==========================================================================

  @discardableResult
  func perform(_ command: QuickAccessPinKeyCommand) -> Bool {
    guard let state, let window else { return false }
    switch command {
    case .toggleBeautify:
      onToggleBeautify()
      return true
    case .opacityDown:
      state.adjustOpacity(by: -QuickAccessPinOpacity.step)
      return true
    case .opacityUp:
      state.adjustOpacity(by: QuickAccessPinOpacity.step)
      return true
    case .collapse:
      tuckToRightShelf()
      return true
    case .recognizeText:
      recognizeAndCopyText()
      return true
    case .translateText:
      recognizeAndTranslateText()
      return true
    case .toggleLiveText:
      let prefEnabled = UserDefaults.standard.object(forKey: PreferencesKeys.quickAccessPinLiveTextEnabled) as? Bool ?? true
      if !prefEnabled {
        recognizeAndCopyText()
        return true
      }
      state.isQuickAnnotating = false
      state.isLiveTextActive.toggle()
      window.isMovableByWindowBackground = !state.isLiveTextInteractive && !state.isQuickAnnotating
      if state.isLiveTextActive {
        state.flashHUD(.liveTextActive)
      }
      return true
    case .toggleQuickAnnotate:
      state.isLiveTextActive = false
      state.isQuickAnnotating.toggle()
      window.isMovableByWindowBackground = !state.isLiveTextInteractive && !state.isQuickAnnotating
      return true
    }
  }

  // ==========================================================================
  // MARK: - 拖拽贴右缘收纳检测
  // ==========================================================================

  /// WindowServer 接管系统拖拽后不会再把最终的 leftMouseUp 发回应用，
  /// 所以拖拽期间用一个短周期定时器观察鼠标左键松开时刻，松手即停，平时零开销。
  func beginTrackingBackgroundDrag() {
    guard let window, let state, !state.isCollapsed, !state.isLocked, !window.isInFlight else { return }
    stopDragWatch()
    dragInitialOrigin = window.frame.origin
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.pollDragReleaseIfNeeded()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    dragWatchTimer = timer
  }

  private func pollDragReleaseIfNeeded() {
    guard NSEvent.pressedMouseButtons & 0x1 == 0 else { return }
    let startOrigin = dragInitialOrigin
    stopDragWatch()
    guard let startOrigin, let window, let state, !state.isCollapsed else { return }

    let currentFrame = window.frame
    let moved = hypot(currentFrame.origin.x - startOrigin.x, currentFrame.origin.y - startOrigin.y)
    guard moved >= Self.minimumDragDistanceForSnap else { return }

    let screen = ScreenUtility.screen(containing: currentFrame) ?? window.screen ?? ScreenUtility.activeScreen()
    let otherScreens = NSScreen.screens.filter { $0 !== screen }.map(\.frame)
    guard QuickAccessPinShelfLayout.shouldSnapToRightShelf(
      windowFrame: currentFrame,
      screenFrame: screen.frame,
      visibleFrame: screen.visibleFrame,
      otherScreenFrames: otherScreens
    ) else { return }

    tuckToRightShelf(on: screen)
  }

  private func stopDragWatch() {
    dragWatchTimer?.invalidate()
    dragWatchTimer = nil
    dragInitialOrigin = nil
  }

  // ==========================================================================
  // MARK: - 右侧统一收纳栈（收纳与展开）
  // ==========================================================================

  func tuckToRightShelf(on preferredScreen: NSScreen? = nil) {
    guard let window, let state, !state.isCollapsed else { return }
    onBeforeGeometryChange()
    stopDragWatch()

    collapsedPinFrame = window.frame
    state.isCollapsed = true
    state.isMouseInside = false

    let screen = preferredScreen
      ?? ScreenUtility.screen(containing: window.frame)
      ?? window.screen
      ?? ScreenUtility.activeScreen()

    let shelfItem = makeShelfItem(from: state)
    QuickAccessPinShelfController.shared.tuck(
      item: shelfItem,
      on: screen,
      anchorY: window.frame.midY,
      onRestore: { [weak self] in
        self?.expand()
      },
      onClose: { [weak self] in
        self?.onShelfCloseRequested()
      }
    )

    window.ignoresMouseEvents = true
    if RockshotMotionPreferences.shared.reduceMotion {
      window.alphaValue = 0
      window.orderOut(nil)
    } else {
      NSAnimationContext.runAnimationGroup({ context in
        context.duration = 0.14
        context.timingFunction = CAMediaTimingFunction(name: .easeIn)
        window.animator().alphaValue = 0
      }, completionHandler: { [weak self] in
        MainActor.assumeIsolated {
          guard let self, self.state?.isCollapsed == true else { return }
          self.window?.orderOut(nil)
        }
      })
    }
  }

  func syncShelfItemIfCollapsed() {
    guard let state, state.isCollapsed else { return }
    QuickAccessPinShelfController.shared.updateItem(makeShelfItem(from: state))
  }

  func expand() {
    guard let window, let state, state.isCollapsed else { return }
    QuickAccessPinShelfController.shared.remove(id: state.id)

    let referenceFrame = collapsedPinFrame ?? window.frame
    let screen = ScreenUtility.screen(containing: referenceFrame) ?? window.screen ?? ScreenUtility.activeScreen()
    let restored = QuickAccessPinEdgeLayout.restoredFrame(
      referenceFrame,
      from: .right,
      visibleFrame: screen.visibleFrame
    )
    collapsedPinFrame = nil
    state.isCollapsed = false

    window.setFrame(restored, display: true)
    if RockshotMotionPreferences.shared.reduceMotion {
      window.alphaValue = 1
      window.orderFrontRegardless()
      window.updateMousePassthrough()
    } else {
      window.alphaValue = 0
      window.orderFrontRegardless()
      window.updateMousePassthrough()
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.16
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        window.animator().alphaValue = 1
      }
    }
  }

  private func makeShelfItem(from state: QuickAccessPinWindowState) -> QuickAccessPinShelfItem {
    QuickAccessPinShelfItem(
      id: state.id,
      url: state.url,
      displayImage: state.image,
      cleanImage: cleanImageProvider(),
      thumbnail: state.thumbnail,
      isBeautifyEnabled: state.isBeautifyEnabled,
      tuckedAt: Date()
    )
  }

  // ==========================================================================
  // MARK: - 即时 OCR
  // ==========================================================================

  private func recognizeAndCopyText() {
    guard let state else { return }
    ocrTask?.cancel()
    let image = state.image
    state.flashHUD(.recognizing)
    ocrTask = Task { @MainActor [weak self] in
      let result = await QuickAccessPinTextRecognizer.recognize(image: image)
      guard !Task.isCancelled, let state = self?.state else { return }
      if result.isEmpty {
        state.flashHUD(.noText)
      } else {
        ClipboardHelper.copyText(result.text)
        state.flashHUD(.copiedText(lineCount: result.lineCount))
      }
    }
  }

  private func recognizeAndTranslateText() {
    guard let state, let window else { return }
    ocrTask?.cancel()
    let image = state.image
    let anchorFrame = window.frame
    state.flashHUD(.recognizing)
    ocrTask = Task { @MainActor [weak self] in
      let result = await QuickAccessPinTextRecognizer.recognize(image: image)
      guard !Task.isCancelled, let self, let state = self.state else { return }
      let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        state.flashHUD(.noText)
      } else {
        state.hud = nil
        let rect = self.window?.frame ?? anchorFrame
        TranslationCardManager.shared.present(sourceText: trimmed, anchorRect: rect)
      }
    }
  }

  // ==========================================================================
  // MARK: - 清理
  // ==========================================================================

  func teardown() {
    ocrTask?.cancel()
    ocrTask = nil
    stopDragWatch()
    if let id = state?.id {
      QuickAccessPinShelfController.shared.remove(id: id)
    }
  }
}
