/**
 * [INPUT]: 依赖 QuickAccessItem、QuickAccessPinWindowState、QuickAccessPinWindow、QuickAccessPinWindowView；
 *          依赖 QuickAccessSuperPinController 协调穿透、贴边折叠与即时 OCR；依赖 QuickAccessPinWindowSizing 计算飞行与停靠几何。
 * [OUTPUT]: 提供 QuickAccessPinWindowManager（全局钉图生命周期入口）。
 * [POS]: 钉图模块的实例总管。外界只调它的 show / update / close，每个钉图窗口的飞行动画与超级钉图控制器封装在内部控制器中。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class QuickAccessPinWindowManager {
  static let shared = QuickAccessPinWindowManager()

  private var controllers: [UUID: QuickAccessPinWindowController] = [:]
  private var controllerOrder: [UUID] = []

  private init() {}

  var activePinCount: Int { controllers.count }

  /// 把所有当前活跃的钉图（含已收纳进右侧栈的）以干净原图合入同一个多图自由画布中编辑。
  func combineAllPinsToCanvas() {
    let items: [QuickAccessPinShelfItem] = controllerOrder.compactMap { id in
      controllers[id]?.makeShelfSnapshot()
    }
    guard items.count >= 2 else { return }
    QuickAccessPinShelfController.shared.openInCanvas(items: items)
  }

  /// - Parameter entranceFrom: The region the pinned image should grow out of — the Quick Access
  ///   card it was pinned from, when the gesture came from a card. Falls back to the captured
  ///   region, and to a plain fade when neither is known.
  @discardableResult
  func show(
    item: QuickAccessItem,
    entranceFrom: NSRect? = nil,
    onUserClose: @escaping (UUID) -> Void
  ) -> Bool {
    guard !item.isVideo else { return false }

    if let controller = controllers[item.id] {
      controller.update(item: item)
      controller.orderFront()
      return true
    }

    let controller = QuickAccessPinWindowController(item: item, entranceFrom: entranceFrom)
    controller.onUserClose = { [weak self] id in
      self?.controllers[id] = nil
      self?.controllerOrder.removeAll { $0 == id }
      onUserClose(id)
    }
    controllers[item.id] = controller
    controllerOrder.append(item.id)
    controller.show()
    AppIconManager.shared.recordSuperpower(.pinOrShelf)
    return true
  }

  func update(item: QuickAccessItem, imageOverride: NSImage? = nil) {
    controllers[item.id]?.update(item: item, imageOverride: imageOverride)
  }

  func setPinZoomMode(_ mode: QuickAccessPinZoomMode) {
    for controller in controllers.values { controller.setZoomMode(mode) }
  }

  /// 全局美化样式变更后，实时刷新所有已开启边框美化的钉图。
  func refreshBeautifiedPins(enablingFor id: UUID? = nil) {
    for (controllerID, controller) in controllers {
      if controllerID == id {
        controller.setBeautifyEnabled(true, forceReRender: true)
      } else {
        controller.refreshBeautifyIfEnabled()
      }
    }
  }

  func close(id: UUID) {
    controllerOrder.removeAll { $0 == id }
    controllers.removeValue(forKey: id)?.close()
  }

  func closeAll() {
    for controller in controllers.values {
      controller.close()
    }
    controllers.removeAll()
    controllerOrder.removeAll()
  }

  func suspendAllMouseMonitors() {
    for controller in controllers.values {
      controller.suspendMouseMonitors()
    }
  }

  func resumeAllMouseMonitors() {
    for controller in controllers.values {
      controller.resumeMouseMonitors()
    }
  }
}

@MainActor
private final class QuickAccessPinWindowController {
  /// Both directions of the flight share one key, so a pin re-shown while its first flight is still
  /// running replaces the animation instead of stacking on it.
  private static let flightMotionKey = "quickAccess.pin.flight"

  /// One flight, precomputed: see `makeFlight()`.
  private struct Flight {
    let flightFrame: NSRect
    let restingFrame: NSRect
    let containerFrame: NSRect
    let transform: CATransform3D
  }

  var onUserClose: ((UUID) -> Void)?

  private let id: UUID
  private let state: QuickAccessPinWindowState
  private let window: QuickAccessPinWindow
  private var superPin: QuickAccessSuperPinController?
  private var resolvedImages: QuickAccessPinBeautifyResolver.ResolvedImages
  private var originalCleanImage: NSImage
  private var cachedBeautifiedImage: NSImage?
  private var preAnnotateAnnotationsSnapshot: [AnnotationItem] = []
  private var preAnnotateEmbeddedAssetsSnapshot: [UUID: Data] = [:]
  private var annotateToolbarController: QuickAccessPinAnnotateToolbarController?
  private var savedFixedViewportState: (zoom: CGFloat, pan: CGPoint)?
  /// Fills the window, so the frame change AppKit performs on every `setFrame` lands here instead of
  /// on the view that holds the laid-out content.
  private let contentHost = NSView(frame: .zero)
  /// Host for the SwiftUI content, sized by the sizing policy once at its resting frame and moved by
  /// nothing else but this controller. The flight scales this view's layer, so the content is never
  /// re-flowed mid-travel.
  private let contentContainer = NSView(frame: .zero)
  /// The flight currently in progress, cleared when it completes. Its frames are the only truth about
  /// where the window is allowed to be while a spring runs.
  private var activeFlight: Flight?
  /// Where the flight is going: a leaving pin closes its window instead of landing in place.
  private var isLeaving = false
  /// Backup completion, in case the spring's completion block never reaches the main thread.
  private var flightLanding: Timer?
  /// A flight outlives the manager's reference to this controller — closing a pin drops it from the
  /// dictionary immediately — so the flight holds the controller itself until it completes.
  private var flightLease: QuickAccessPinWindowController?
  /// The region the flight grows out of and returns to. The card the gesture came from wins over the
  /// captured region: a pin whose resting size matches its capture has nowhere to travel, while the
  /// card sits in a corner and always gives the flight somewhere to come from.
  private let entranceOrigin: CGRect?

  init(item: QuickAccessItem, entranceFrom: NSRect? = nil) {
    id = item.id

    let resolved = QuickAccessPinBeautifyResolver.resolveImages(item: item)
    resolvedImages = resolved
    originalCleanImage = resolved.cleanImage
    let beautifyEnabled = QuickAccessPinBeautifyStore.shared.isEnabled
    let image = QuickAccessPinBeautifyResolver.render(from: resolved, beautifyEnabled: beautifyEnabled)
    if beautifyEnabled { cachedBeautifiedImage = image }
    let thumbnail = QuickAccessPinBeautifyResolver.makeThumbnail(from: image)

    let origin = CaptureOriginStore.shared.origin(for: item.url)
    entranceOrigin = entranceFrom ?? origin
    // The display the capture came from, not the one the pointer happens to be on: after a
    // capture on monitor 2 the pointer usually drifts back to monitor 1.
    let screen = origin.flatMap(ScreenUtility.screen(containing:)) ?? ScreenUtility.activeScreen()
    let mode = QuickAccessPinZoomModeStore.shared.mode
    let baseSize = QuickAccessPinWindowSizing.size(for: image.size, visibleSize: screen.visibleFrame.size, mode: mode)
    state = QuickAccessPinWindowState(
      id: item.id,
      url: item.url,
      image: image,
      thumbnail: thumbnail,
      baseSize: baseSize,
      zoomMode: mode,
      isBeautifyEnabled: beautifyEnabled
    )

    let restingSize = state.displaySize
    let restingFrame = origin.map {
      QuickAccessPinWindowSizing.frame(
        size: restingSize,
        centeredAt: CGPoint(x: $0.midX, y: $0.midY)
      )
    } ?? QuickAccessPinWindowSizing.centeredFrame(size: restingSize, on: screen)
    let frame = QuickAccessPinWindowSizing.constrainedFrame(restingFrame, on: screen)
    window = QuickAccessPinWindow(contentRect: frame, state: state)
    state.onWindowResize = { [weak self] size, anchorFraction in
      self?.resize(to: size, preservingAnchorFraction: anchorFraction, animated: false)
    }
    state.onQuickAnnotateCommit = { [weak self] in
      self?.commitQuickAnnotate(copyToClipboard: false)
    }
    state.onQuickAnnotateCancel = { [weak self] in
      self?.cancelQuickAnnotate()
    }
    state.onQuickAnnotateCopy = { [weak self] in
      self?.commitQuickAnnotate(copyToClipboard: true)
    }
    let superPin = QuickAccessSuperPinController(
      window: window,
      state: state,
      onBeforeGeometryChange: { [weak self] in self?.completeFlight() },
      onToggleBeautify: { [weak self] in self?.toggleBeautify() },
      onToggleQuickAnnotate: { [weak self] in self?.toggleQuickAnnotate() },
      onBeforeCollapse: { [weak self] in
        if self?.state.isQuickAnnotating == true {
          self?.commitQuickAnnotate(copyToClipboard: false)
        }
      },
      cleanImageProvider: { [weak self] in self?.resolvedImages.cleanImage ?? image },
      onShelfCloseRequested: { [weak self] in self?.handleUserClose() }
    )
    self.superPin = superPin
    installContent()
    window.onEscapeRequested = { [weak self] in
      self?.handleUserClose()
    }
    window.onSuperPinCommand = { [weak superPin] command in
      superPin?.perform(command) ?? false
    }
    window.onCopyImage = { [weak self] in
      self?.copyImage()
    }
    window.onSaveImage = { [weak self] in
      self?.saveImageAs()
    }
    window.onOpenInAnnotate = { [weak self] in
      self?.openInAnnotate()
    }
    window.onBackgroundDragBegan = { [weak superPin] in
      superPin?.beginTrackingBackgroundDrag()
    }
    window.onManualResize = { [weak self] targetFrame in
      self?.applyManualResize(to: targetFrame)
    }
  }

  func show() {
    guard let flight = makeFlight() else {
      window.alphaValue = 0
      orderFront()
      fadeIn()
      return
    }
    runFlight(flight, leaving: false)
  }

  func orderFront() {
    if state.isCollapsed {
      superPin?.expand()
      return
    }
    window.orderFrontRegardless()
    window.updateMousePassthrough()
  }

  /// Everything a flight needs, decided from where the window sits right now: the wide frame it
  /// travels inside, where the content sits in it, and the transform that puts the content on its
  /// source region. `nil` when there is nothing to fly to or from, or the path cannot be shown.
  private func makeFlight() -> Flight? {
    guard !RockshotMotionPreferences.shared.reduceMotion, let entranceOrigin,
          let layer = contentContainer.layer
    else { return nil }

    let restingFrame = window.frame
    let screen = ScreenUtility.screen(containing: restingFrame) ?? window.screen ?? ScreenUtility.activeScreen()
    guard let flightFrame = QuickAccessPinWindowSizing.flightRect(
      resting: restingFrame,
      start: entranceOrigin,
      shadowMargin: QuickAccessPinWindowSizing.entranceShadowMargin,
      screenFrame: screen.frame
    ) else { return nil }

    let containerFrame = restingFrame.offsetBy(
      dx: -flightFrame.minX,
      dy: -flightFrame.minY
    )
    let startInFlight = entranceOrigin.offsetBy(
      dx: -flightFrame.minX,
      dy: -flightFrame.minY
    )
    let transform = QuickAccessPinWindowSizing.entranceTransform(
      targetRect: startInFlight,
      layerRect: containerFrame,
      anchorPoint: layer.anchorPoint,
      geometryFlipped: layer.isGeometryFlipped
    )
    guard transform.m11 != 1 || transform.m22 != 1 || transform.m41 != 0 || transform.m42 != 0 else {
      return nil
    }

    return Flight(
      flightFrame: flightFrame,
      restingFrame: restingFrame,
      containerFrame: containerFrame,
      transform: transform
    )
  }

  /// The content is laid out once, at its resting size, and the compositor scales it along the path;
  /// the window only changes frame at the ends of the travel, which moves the content by nothing at
  /// all. Entering, the pin starts scaled onto its source region and relaxes to identity; leaving runs
  /// the same spring backwards and closes when it settles. One path, one mechanism, both directions.
  private func runFlight(_ flight: Flight, leaving: Bool) {
    isLeaving = leaving
    activeFlight = flight
    // The manager drops a closing pin from its dictionary right away, so a flight has to keep its own
    // controller alive or the window it is still drawing would be deallocated.
    flightLease = self
    window.setFrame(flight.flightFrame, display: false)
    contentContainer.frame = flight.containerFrame
    window.isInFlight = true
    // Applied now rather than on the next pointer move: until then the wide transparent flight window
    // would take the clicks and scrolls aimed at the card it is flying out of.
    window.updateMousePassthrough()
    // The flight window is far larger than the pin, and its native shadow is drawn from the window
    // frame — which would put a soft rectangle around the whole path. The content carries its own
    // shadow inside the margin, so the window goes without one until the flight is over.
    window.hasShadow = false
    window.alphaValue = leaving ? 1 : 0
    window.orderFrontRegardless()

    guard let layer = contentContainer.layer else {
      completeFlight()
      if !leaving { fadeIn() }
      return
    }

    layer.removeAnimation(forKey: Self.flightMotionKey)
    let spring = CASpringAnimation(keyPath: "transform")
    spring.mass = 1
    // The repo's motion vocabulary: springs open at 340/32 and close at the shorter, harder 420/42.
    spring.stiffness = leaving ? 420 : 340
    spring.damping = leaving ? 42 : 32
    let destination = leaving ? flight.transform : CATransform3DIdentity
    spring.fromValue = NSValue(caTransform3D: leaving ? CATransform3DIdentity : flight.transform)
    spring.toValue = NSValue(caTransform3D: destination)
    spring.duration = spring.settlingDuration

    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in
      MainActor.assumeIsolated { self?.completeFlight() }
    }
    // A settled spring is taken off the layer, which hands the drawing back to the layer's own
    // transform. Leaving that at identity made an exit spend its last frames redrawing the pin full
    // size again before the window closed.
    layer.transform = destination
    layer.add(spring, forKey: Self.flightMotionKey)
    CATransaction.commit()
    scheduleLanding(after: spring.settlingDuration)

    if leaving {
      // A pin that fades the whole way dissolves instead of leaving, so opacity only drops once the
      // travel is nearly done and the picture is small inside the region it disappears into.
      let hold = max(0, spring.settlingDuration - 0.14)
      DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
        MainActor.assumeIsolated {
          guard self?.isLeaving == true else { return }
          self?.fadeOut()
        }
      }
    } else {
      fadeIn()
    }
  }

  /// A timer registered in the common run-loop modes still fires while a menu is tracking, so a pin
  /// gestured from the Quick Access menu cannot be left stranded in its flight frame if the
  /// compositor's completion block is dropped.
  private func scheduleLanding(after seconds: TimeInterval) {
    let timer = Timer(timeInterval: seconds + 0.35, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.completeFlight() }
    }
    RunLoop.main.add(timer, forMode: .common)
    flightLanding = timer
  }

  /// Resolve a flight: a leaving pin closes, an arriving one lands back at its resting frame with the
  /// content filling it. Anything that measures the window — a resize, a zoom-mode change — has to do
  /// this first, because mid-flight the window is a wide transparent frame rather than the pin.
  func completeFlight() {
    guard let flight = activeFlight else { return }
    let wasLeaving = isLeaving
    activeFlight = nil
    isLeaving = false
    flightLanding?.invalidate()
    flightLanding = nil
    contentContainer.layer?.removeAnimation(forKey: Self.flightMotionKey)
    window.isInFlight = false
    if wasLeaving {
      window.close()
    } else {
      window.hasShadow = true
      window.setFrame(flight.restingFrame, display: true)
      contentContainer.frame = NSRect(origin: .zero, size: flight.restingFrame.size)
      window.updateMousePassthrough()
    }
    flightLease = nil
  }

  func update(item: QuickAccessItem, imageOverride: NSImage? = nil) {
    if state.isQuickAnnotating {
      cancelQuickAnnotate()
    }
    let resolved = QuickAccessPinBeautifyResolver.resolveImages(item: item, imageOverride: imageOverride)
    resolvedImages = resolved
    originalCleanImage = resolved.cleanImage
    state.annotateState = nil
    cachedBeautifiedImage = nil
    let image = displayImage(forBeautifyEnabled: state.isBeautifyEnabled)
    let thumbnail = QuickAccessPinBeautifyResolver.makeThumbnail(from: image)
    let screen = window.screen ?? ScreenUtility.activeScreen()
    let baseSize = QuickAccessPinWindowSizing.size(for: image.size, visibleSize: screen.visibleFrame.size, mode: state.zoomMode)
    let newSize = state.update(
      url: item.url,
      image: image,
      thumbnail: thumbnail,
      baseSize: baseSize
    )
    resize(to: newSize, animated: false)
    superPin?.syncShelfItemIfCollapsed()
  }

  func toggleBeautify() {
    guard !state.isQuickAnnotating else { return }
    setBeautifyEnabled(!state.isBeautifyEnabled, forceReRender: false)
  }

  func setBeautifyEnabled(_ enabled: Bool, forceReRender: Bool) {
    QuickAccessPinBeautifyStore.shared.setEnabled(enabled)
    let didChangeToggle = state.isBeautifyEnabled != enabled
    state.isBeautifyEnabled = enabled
    if forceReRender { cachedBeautifiedImage = nil }
    let image = displayImage(forBeautifyEnabled: enabled)
    let thumbnail = QuickAccessPinBeautifyResolver.makeThumbnail(from: image)
    let screen = window.screen ?? ScreenUtility.activeScreen()
    let baseSize = QuickAccessPinWindowSizing.size(for: image.size, visibleSize: screen.visibleFrame.size, mode: state.zoomMode)
    let newSize = state.update(
      url: state.url,
      image: image,
      thumbnail: thumbnail,
      baseSize: baseSize
    )
    resize(to: newSize, animated: false)
    superPin?.syncShelfItemIfCollapsed()
    if didChangeToggle {
      state.flashHUD(.beautify(enabled: enabled))
    }
  }

  func refreshBeautifyIfEnabled() {
    guard state.isBeautifyEnabled else { return }
    setBeautifyEnabled(true, forceReRender: true)
  }

  func toggleQuickAnnotate() {
    if state.isQuickAnnotating {
      commitQuickAnnotate(copyToClipboard: false)
    } else {
      beginQuickAnnotate()
    }
  }

  private func makeOrReuseAnnotateState() -> AnnotateState {
    if let existing = state.annotateState {
      return existing
    }
    let existingSession = AnnotateManager.shared.getSessionData(for: id)
      ?? AnnotationSessionStore.shared.load(for: state.url)
    let baseImage: NSImage
    if let existingSession,
       existingSession.canvasEffects.backgroundStyle == .none,
       existingSession.cropRect == nil,
       let decoded = existingSession.predecodedSourceImage ?? NSImage(data: existingSession.originalImageData) {
      if let logicalSize = existingSession.sourceLogicalSize {
        decoded.size = logicalSize
      }
      baseImage = decoded
      originalCleanImage = decoded
    } else {
      baseImage = originalCleanImage
    }

    let annotateState = AnnotateState(
      image: baseImage,
      url: state.url,
      quickAccessItemId: id,
      appliesDefaultCanvasPresetOnNewImages: false
    )
    if let existingSession,
       existingSession.canvasEffects.backgroundStyle == .none,
       existingSession.cropRect == nil {
      annotateState.restoreEmbeddedImageAssets(from: existingSession.embeddedImageAssetsData)
      annotateState.annotations = existingSession.annotations
      annotateState.restoreCropBaselineFootprints(existingSession.cropBaselineFootprints)
      annotateState.imageAdjustments = existingSession.imageAdjustments
    }
    annotateState.backgroundStyle = .none
    annotateState.padding = 0
    annotateState.selectedTool = QuickAccessPinAnnotateTools.sanitizedInitialTool(annotateState.selectedTool)
    state.annotateState = annotateState
    return annotateState
  }

  private func beginQuickAnnotate() {
    guard !state.isLocked, !state.isCollapsed, !state.isQuickAnnotating else { return }
    completeFlight()
    state.isLiveTextActive = false
    state.isCommandHeldForLiveText = false

    let annotateState = makeOrReuseAnnotateState()
    preAnnotateAnnotationsSnapshot = annotateState.annotations
    preAnnotateEmbeddedAssetsSnapshot = annotateState.embeddedImageAssetsSnapshotData()

    // 编辑期暂时切回未套边框美化的干净原图，确保画布与原图像素 1:1 对齐且不会把美化边距烤死进底图。
    let cleanSize = QuickAccessPinWindowSizing.size(
      for: originalCleanImage.size,
      visibleSize: (window.screen ?? ScreenUtility.activeScreen()).visibleFrame.size,
      mode: state.zoomMode
    )
    if state.zoomMode == .fixedViewport {
      savedFixedViewportState = (zoom: state.zoomFactor, pan: state.panOffset)
      state.resetZoom()
    } else {
      savedFixedViewportState = nil
    }
    if state.isBeautifyEnabled {
      let thumb = QuickAccessPinBeautifyResolver.makeThumbnail(from: originalCleanImage)
      let newSize = state.update(url: state.url, image: originalCleanImage, thumbnail: thumb, baseSize: cleanSize)
      resize(to: newSize, animated: false)
    }

    state.isQuickAnnotating = true
    window.isMovableByWindowBackground = false
    window.makeKeyAndOrderFront(nil)

    annotateToolbarController?.close()
    annotateToolbarController = QuickAccessPinAnnotateToolbarController(
      pinWindow: window,
      annotateState: annotateState,
      onOpenFullEditor: { [weak self] in
        self?.openInAnnotate()
      },
      onCopy: { [weak self] in
        self?.commitQuickAnnotate(copyToClipboard: true)
      },
      onCancel: { [weak self] in
        self?.cancelQuickAnnotate()
      },
      onCommit: { [weak self] in
        self?.commitQuickAnnotate(copyToClipboard: false)
      }
    )
  }

  private func commitQuickAnnotate(copyToClipboard: Bool) {
    guard state.isQuickAnnotating, let annotateState = state.annotateState else { return }
    annotateState.flushPendingWheelTransaction()
    annotateState.commitTextEditing()
    annotateState.deselectAnnotation()

    let renderedClean = AnnotateExporter.renderFinalImage(state: annotateState) ?? originalCleanImage
    let sessionData = makeAnnotationSessionData(from: annotateState, baseImage: originalCleanImage)

    detachAnnotateToolbar()
    state.isQuickAnnotating = false
    window.isMovableByWindowBackground = !state.isLiveTextInteractive

    resolvedImages = QuickAccessPinBeautifyResolver.ResolvedImages(
      cleanImage: renderedClean,
      loadedImage: renderedClean,
      canApplyBeautify: true
    )
    cachedBeautifiedImage = nil

    if let saved = savedFixedViewportState {
      savedFixedViewportState = nil
      state.updateViewport(magnification: saved.zoom, panOffset: saved.pan)
    }
    let display = displayImage(forBeautifyEnabled: state.isBeautifyEnabled)
    let thumbnail = QuickAccessPinBeautifyResolver.makeThumbnail(from: display)
    let screen = window.screen ?? ScreenUtility.activeScreen()
    let baseSize = QuickAccessPinWindowSizing.size(for: display.size, visibleSize: screen.visibleFrame.size, mode: state.zoomMode)
    let newSize = state.update(url: state.url, image: display, thumbnail: thumbnail, baseSize: baseSize)
    resize(to: newSize, animated: false)

    let ext = state.url.pathExtension.isEmpty ? "png" : state.url.pathExtension
    if let data = AnnotateExporter.imageData(from: display, for: ext) {
      try? data.write(to: state.url, options: .atomic)
    }
    if let sessionData {
      AnnotateManager.shared.saveSessionData(sessionData, for: id)
      let targetURL = state.url
      if AnnotationSessionStore.shared.shouldPersist(for: targetURL) {
        var persistedCopy = sessionData
        persistedCopy.predecodedSourceImage = nil
        Task.detached(priority: .utility) {
          _ = await AnnotationSessionStore.shared.persistOffMain(persistedCopy, for: targetURL)
        }
      }
    }

    superPin?.syncShelfItemIfCollapsed()
    QuickAccessManager.shared.updateItemThumbnail(id: id, image: display)
    if copyToClipboard {
      copyImage()
    } else {
      state.flashHUD(.annotated)
    }
  }

  private func cancelQuickAnnotate() {
    guard state.isQuickAnnotating else { return }
    if let annotateState = state.annotateState {
      annotateState.flushPendingWheelTransaction()
      annotateState.commitTextEditing()
      annotateState.deselectAnnotation()
      annotateState.restoreEmbeddedImageAssets(from: preAnnotateEmbeddedAssetsSnapshot)
      annotateState.annotations = preAnnotateAnnotationsSnapshot
    }
    detachAnnotateToolbar()
    state.isQuickAnnotating = false
    window.isMovableByWindowBackground = !state.isLiveTextInteractive

    if let saved = savedFixedViewportState {
      savedFixedViewportState = nil
      state.updateViewport(magnification: saved.zoom, panOffset: saved.pan)
    }
    if state.isBeautifyEnabled {
      let display = displayImage(forBeautifyEnabled: true)
      let thumbnail = QuickAccessPinBeautifyResolver.makeThumbnail(from: display)
      let screen = window.screen ?? ScreenUtility.activeScreen()
      let baseSize = QuickAccessPinWindowSizing.size(for: display.size, visibleSize: screen.visibleFrame.size, mode: state.zoomMode)
      let newSize = state.update(url: state.url, image: display, thumbnail: thumbnail, baseSize: baseSize)
      resize(to: newSize, animated: false)
    }
  }

  private func detachAnnotateToolbar() {
    annotateToolbarController?.close()
    annotateToolbarController = nil
  }

  private func makeAnnotationSessionData(from annotateState: AnnotateState, baseImage: NSImage) -> AnnotationSessionData? {
    guard let originalImageData = AnnotateExporter.imageData(from: baseImage, for: "png") else {
      return nil
    }
    return AnnotationSessionData(
      originalImageData: originalImageData,
      annotations: annotateState.annotations,
      canvasEffects: annotateState.canvasEffectsSnapshot,
      selectedCanvasPresetId: annotateState.selectedCanvasPresetId,
      isSelectedCanvasPresetDirty: annotateState.isSelectedCanvasPresetDirty,
      cropRect: annotateState.cropRect,
      isCutoutApplied: annotateState.isCutoutApplied,
      embeddedImageAssetsData: annotateState.embeddedImageAssetsSnapshotData(),
      sourceLogicalSize: baseImage.size,
      excludesTranslationsFromExport: !annotateState.includesTranslationsInExport,
      cropBaselineFootprints: annotateState.cropBaselineFootprints,
      imageAdjustments: annotateState.imageAdjustments,
      predecodedSourceImage: baseImage
    )
  }

  func copyImage() {
    ClipboardHelper.copyImage(state.image)
    SoundManager.playCopy()
    state.flashHUD(.copiedImage)
  }

  func saveImageAs() {
    let ext = state.url.pathExtension.isEmpty ? "png" : state.url.pathExtension.lowercased()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .png, .png, .jpeg, .webP, .heic]
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = state.url.lastPathComponent
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let targetURL = panel.url else { return }
    let targetExt = targetURL.pathExtension.isEmpty ? ext : targetURL.pathExtension
    guard let data = AnnotateExporter.imageData(from: state.image, for: targetExt) else { return }
    do {
      try data.write(to: targetURL, options: .atomic)
      state.flashHUD(.savedImage)
    } catch {
      DiagnosticLogger.shared.logError(.fileAccess, error, "Pin Save As failed")
    }
  }

  func openInAnnotate() {
    if state.isQuickAnnotating {
      commitQuickAnnotate(copyToClipboard: false)
    }
    if let annotateState = state.annotateState,
       !annotateState.annotations.isEmpty,
       var sessionData = makeAnnotationSessionData(from: annotateState, baseImage: originalCleanImage) {
      if state.isBeautifyEnabled {
        let payload = AnnotateBeautifyStyle.payload(for: originalCleanImage.size)
        sessionData.canvasEffects = payload.canvasEffects
      }
      AnnotateManager.shared.openAnnotation(url: state.url, sessionData: sessionData)
      return
    }
    let targetURL: URL
    if state.isBeautifyEnabled || !FileManager.default.fileExists(atPath: state.url.path) {
      let dir = TempCaptureManager.shared.tempCaptureDirectory
        .appendingPathComponent("PinAnnotateExports", isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let ext = state.url.pathExtension.isEmpty ? "png" : state.url.pathExtension
      let base = state.url.deletingPathExtension().lastPathComponent
      let tempURL = CaptureOutputNaming.makeUniqueFileURL(in: dir, baseName: "\(base)-pin", fileExtension: ext)
      guard let data = AnnotateExporter.imageData(from: state.image, for: ext),
            (try? data.write(to: tempURL, options: .atomic)) != nil else { return }
      targetURL = tempURL
    } else {
      targetURL = state.url
    }
    AnnotateManager.shared.openAnnotation(url: targetURL)
  }

  func makeShelfSnapshot() -> QuickAccessPinShelfItem {
    QuickAccessPinShelfItem(
      id: state.id,
      url: state.url,
      displayImage: state.image,
      cleanImage: resolvedImages.cleanImage,
      thumbnail: state.thumbnail,
      isBeautifyEnabled: state.isBeautifyEnabled,
      tuckedAt: Date()
    )
  }

  private func displayImage(forBeautifyEnabled enabled: Bool) -> NSImage {
    guard enabled else { return resolvedImages.cleanImage }
    if let cachedBeautifiedImage { return cachedBeautifiedImage }
    let rendered = QuickAccessPinBeautifyResolver.render(from: resolvedImages, beautifyEnabled: true)
    cachedBeautifiedImage = rendered
    return rendered
  }

  private func applyManualResize(to targetFrame: NSRect) {
    completeFlight()
    guard window.frame != targetFrame else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    window.setFrame(targetFrame, display: false)
    contentContainer.frame = NSRect(origin: .zero, size: targetFrame.size)
    CATransaction.commit()
    state.applyManualResize(displaySize: targetFrame.size)
  }

  /// Dismiss the pin along the path it came from. A close that arrives mid-entrance lands the pin
  /// first, so the exit always starts from the resting frame rather than from somewhere inside the
  /// travel.
  func close() {
    // A second close while a pin is already on its way out would land it and send it off again, which
    // is exactly the flicker a mashed Esc or a double click on the close button would show.
    guard !isLeaving else { return }
    detachAnnotateToolbar()
    let wasCollapsed = state.isCollapsed
    superPin?.teardown()
    if wasCollapsed {
      state.isCollapsed = false
      window.close()
      return
    }
    completeFlight()
    flightLease = self
    guard let flight = makeFlight() else {
      fadeOutAndClose()
      return
    }
    runFlight(flight, leaving: true)
  }

  /// The fallback for a pin with nowhere to fly back to, which includes Reduce Motion: fade in place
  /// on the real frame, then close.
  private func fadeOutAndClose() {
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = RockshotMotionPreferences.shared.reduceMotion ? 0.18 : 0.14
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      window.animator().alphaValue = 0
    }, completionHandler: { [weak self] in
      guard let self else { return }
      self.window.close()
      self.flightLease = nil
    })
  }

  func suspendMouseMonitors() {
    window.suspendMouseMonitors()
  }

  func resumeMouseMonitors() {
    window.resumeMouseMonitors()
    // The monitors were down while another surface owned the pointer, so `isMouseInside` still
    // describes where the cursor was when they went away. Without this the hover-revealed chrome
    // stays lit over a pin the pointer has long since left.
    window.updateMousePassthrough()
  }

  private func installContent() {
    let restingBounds = NSRect(origin: .zero, size: state.displaySize)
    contentHost.frame = restingBounds
    contentHost.wantsLayer = true
    // Layer-backed so a flight can scale this view's own layer instead of resizing the window.
    contentContainer.frame = restingBounds
    contentContainer.wantsLayer = true
    // The window resizes its content view on every frame change; the container has to keep its
    // resting size through the flight, so only this controller moves it.
    contentContainer.autoresizingMask = []
    let hosting = hostingView(size: state.displaySize)
    hosting.autoresizingMask = [.width, .height]
    contentContainer.addSubview(hosting)
    contentHost.addSubview(contentContainer)
    window.contentView = contentHost
  }

  /// Alpha runs alongside the flight instead of inside it: the fade is short, so the window is
  /// opaque for most of the travel and the motion reads as one object moving rather than appearing.
  private func fadeIn() {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = RockshotMotionPreferences.shared.reduceMotion ? 0.18 : 0.14
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      window.animator().alphaValue = 1
    }
  }

  /// The tail of a leaving flight, started once the pin has nearly reached the region it vanishes
  /// into. Fading the whole way would read as a dissolve instead of the pin going home.
  private func fadeOut() {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.14
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      window.animator().alphaValue = 0
    }
  }

  private func hostingView(size: CGSize) -> NSHostingView<QuickAccessPinWindowView> {
    let view = QuickAccessPinWindowView(
      state: state,
      onClose: { [weak self] in
        self?.handleUserClose()
      },
      onLockChanged: { [weak self] in
        self?.window.updateMousePassthrough()
      },
      onSuperPinCommand: { [weak self] command in
        _ = self?.superPin?.perform(command)
      },
      onCopyImage: { [weak self] in
        self?.copyImage()
      },
      onSaveImage: { [weak self] in
        self?.saveImageAs()
      },
      onOpenInAnnotate: { [weak self] in
        self?.openInAnnotate()
      }
    )
    let hostingView = QuickAccessEdgePeekHostingView(rootView: view)
    // This controller owns every frame the pin takes, so the host has no size to report to the
    // window. Left on, its constraint pass re-measures the root on every update and, while a flight
    // moves the container inside a larger window, keeps invalidating its own transform until AppKit
    // throws for exceeding the window's Update Constraints pass limit.
    hostingView.sizingOptions = []
    hostingView.frame = NSRect(origin: .zero, size: size)
    return hostingView
  }

  private func handleUserClose() {
    QuickAccessManager.shared.setWindowOpen(id: id, isOpen: false)
    self.close()
    self.onUserClose?(self.id)
  }

  private func resize(to size: CGSize, animated: Bool) {
    completeFlight()
    let currentFrame = window.frame
    let center = CGPoint(x: currentFrame.midX, y: currentFrame.midY)
    let proposedFrame = NSRect(
      x: center.x - size.width / 2,
      y: center.y - size.height / 2,
      width: size.width,
      height: size.height
    )
    let screen = window.screen ?? ScreenUtility.activeScreen()
    let targetFrame = QuickAccessPinWindowSizing.constrainedFrame(proposedFrame, on: screen)
    window.setFrame(targetFrame, display: true, animate: animated)
    contentContainer.frame = NSRect(origin: .zero, size: targetFrame.size)
    window.updateMousePassthrough()
  }

  func setZoomMode(_ mode: QuickAccessPinZoomMode) {
    completeFlight()
    let screen = window.screen ?? ScreenUtility.activeScreen()
    let size = QuickAccessPinWindowSizing.size(for: state.image.size, visibleSize: screen.visibleFrame.size, mode: mode)
    guard state.setZoomMode(mode, baseSize: size) else { return }
    let frame = QuickAccessPinWindowSizing.resizedFrame(
      window.frame,
      to: size,
      within: screen.visibleFrame
    )
    window.setFrame(frame, display: true, animate: false)
    contentContainer.frame = NSRect(origin: .zero, size: size)
    window.updateMousePassthrough()
  }

  private func resize(to size: CGSize, preservingAnchorFraction fraction: CGPoint, animated: Bool) {
    completeFlight()
    let oldFrame = window.frame
    let frame = QuickAccessPinWindowSizing.resizedFrame(
      oldFrame,
      to: size,
      preservingAnchorFraction: fraction
    )
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    window.setFrame(frame, display: true, animate: animated)
    contentContainer.frame = NSRect(origin: .zero, size: size)
    CATransaction.commit()
    window.invalidateShadow()
    window.updateMousePassthrough()
  }
}
