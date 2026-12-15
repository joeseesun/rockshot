/**
 * [INPUT]: 依赖 QuickAccessPinShelfModels、DropShelfIngestor、QuickAccessPinShelfView、NativeFileDragSourceView、
 *          AnnotateManager、VideoEditorManager、ComposerWindowController、AnnotateExporter、ClipboardHelper 与 TempCaptureManager。
 * [OUTPUT]: 提供 QuickAccessPinShelfController.shared（右侧统一临时中转架窗口控制器，支持可注入独立实例供单元测试）。
 * [POS]: 右侧磁吸临时中转架窗口总管。透明 NSPanel 保持固定包络画布，支持外部文件/网页图/文本直接拖入、右缘拖拽唤醒接收器、
 *        原生多文件拖出与未锁定项自动消耗清理、Stack 合并拆分、一键 ZIP 打包及 WebP/HEIC 转 PNG。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import SwiftUI

@MainActor
final class QuickAccessPinShelfWindow: NSPanel {
  private static let shelfLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 3)

  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    isFloatingPanel = true
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isReleasedWhenClosed = false
    level = Self.shelfLevel
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isMovableByWindowBackground = false
    becomesKeyOnlyIfNeeded = true
    acceptsMouseMovedEvents = true
    CaptureChromeWindowRegistry.configureAppWindow(self)
  }

  var onEscapePressed: (() -> Void)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) {
    onEscapePressed?()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      onEscapePressed?()
      return
    }
    super.keyDown(with: event)
  }
}

/// 透明包络容器宿主视图：首击响应、透明留白区鼠标/拖拽透传，并承载外部拖入落点。
private final class QuickAccessPinShelfHostingView<Content: View>: NSHostingView<Content> {
  /// 返回窗口坐标系（左下角原点，与 NSThemeFrame / sender.draggingLocation 一致）中的可见中转架热区。
  var visibleWindowHitRect: (() -> CGRect)?
  var canAcceptExternalDrop: ((NSPasteboard) -> Bool)?
  var onDropHoverChanged: ((Bool) -> Void)?
  var onPerformDrop: ((NSPasteboard, Bool) -> Bool)?

  private var cachedDropChangeCount: Int?
  private var cachedCanAcceptDrop = false

  required init(rootView: Content) {
    super.init(rootView: rootView)
    registerForDraggedTypes(DropShelfIngestor.registeredDraggedTypes)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

  override func wantsPeriodicDraggingUpdates() -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    if let rect = visibleWindowHitRect?(), !rect.contains(point) { return nil }
    return super.hitTest(point)
  }

  private func isWindowPointInDropZone(_ windowPoint: NSPoint) -> Bool {
    guard let rect = visibleWindowHitRect?() else { return bounds.contains(convert(windowPoint, from: nil)) }
    return rect.insetBy(dx: -20, dy: -20).contains(windowPoint)
  }

  private func isPasteboardAcceptable(_ pasteboard: NSPasteboard) -> Bool {
    if cachedDropChangeCount == pasteboard.changeCount {
      return cachedCanAcceptDrop
    }
    let accepted = canAcceptExternalDrop?(pasteboard) == true
    cachedDropChangeCount = pasteboard.changeCount
    cachedCanAcceptDrop = accepted
    return accepted
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    cachedDropChangeCount = nil
    return evaluateDragHover(sender)
  }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { evaluateDragHover(sender) }
  override func draggingExited(_: NSDraggingInfo?) { onDropHoverChanged?(false) }
  override func draggingEnded(_: NSDraggingInfo) {
    cachedDropChangeCount = nil
    onDropHoverChanged?(false)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    cachedDropChangeCount = nil
    onDropHoverChanged?(false)
    guard isWindowPointInDropZone(sender.draggingLocation),
          canAcceptExternalDrop?(sender.draggingPasteboard) == true else { return false }
    return onPerformDrop?(sender.draggingPasteboard, NSEvent.modifierFlags.contains(.shift)) ?? false
  }

  private func evaluateDragHover(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard isWindowPointInDropZone(sender.draggingLocation),
          isPasteboardAcceptable(sender.draggingPasteboard) else {
      onDropHoverChanged?(false)
      return []
    }
    onDropHoverChanged?(true)
    return .copy
  }
}

@MainActor
final class QuickAccessPinShelfController {
  static let shared = QuickAccessPinShelfController()

  let store: QuickAccessPinShelfStore
  let ingestor: DropShelfIngestor
  private let managesWindow: Bool

  private struct Callbacks {
    let onRestore: () -> Void
    let onClose: () -> Void
  }

  private var callbacksByID: [UUID: Callbacks] = [:]
  private var panel: QuickAccessPinShelfWindow?
  private var anchorScreen: NSScreen?
  private var anchorY: CGFloat?
  private var localHoverMonitor: Any?
  private var globalHoverMonitor: Any?
  private var expandIntentTimer: Timer?
  private var collapseTimer: Timer?
  private var peekCollapseTimer: Timer?
  private var emptyTeardownWorkItem: DispatchWorkItem?
  private var cancellables: Set<AnyCancellable> = []

  init(
    store: QuickAccessPinShelfStore? = nil,
    ingestor: DropShelfIngestor? = nil,
    managesWindow: Bool = !DatabaseManager.isRunningUnderXCTest
  ) {
    let resolvedStore = store ?? QuickAccessPinShelfStore()
    let resolvedIngestor = ingestor ?? DropShelfIngestor()
    self.store = resolvedStore
    self.ingestor = resolvedIngestor
    self.managesWindow = managesWindow
    if !DatabaseManager.isRunningUnderXCTest && ingestor == nil {
      resolvedIngestor.cleanupOrphanedDirectories(keeping: [])
    }
    resolvedStore.$items
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in self?.syncEnvelopeGeometry() }
      .store(in: &cancellables)
  }

  // MARK: - 钉图收纳与还原

  func tuck(
    item: QuickAccessPinShelfItem, on screen: NSScreen, anchorY: CGFloat?,
    onRestore: @escaping () -> Void, onClose: @escaping () -> Void
  ) {
    anchorScreen = screen
    if self.anchorY == nil { self.anchorY = anchorY ?? screen.visibleFrame.midY }
    callbacksByID[item.id] = Callbacks(onRestore: onRestore, onClose: onClose)
    store.upsert(item)
    if managesWindow {
      ensurePanelVisible()
      syncEnvelopeGeometry()
      installHoverMonitors()
    }
  }

  func updateItem(_ item: QuickAccessPinShelfItem) {
    guard callbacksByID[item.id] != nil else { return }
    store.upsert(item)
  }

  func remove(id: UUID) {
    callbacksByID.removeValue(forKey: id)
    if let removed = store.remove(id: id) { ingestor.removeMaterializedDirectory(removed.ownsMaterializedDirectory) }
    refreshOrTeardownAfterMutation()
  }

  func restoreItem(id: UUID) {
    let callbacks = callbacksByID.removeValue(forKey: id)
    if let removed = store.remove(id: id) { ingestor.removeMaterializedDirectory(removed.ownsMaterializedDirectory) }
    refreshOrTeardownAfterMutation()
    callbacks?.onRestore()
  }

  func restoreAll() {
    let tuckedIDs = store.items.filter(\.isTuckedPin).map(\.id)
    let callbacksList = tuckedIDs.compactMap { id -> Callbacks? in
      _ = store.remove(id: id)
      return callbacksByID.removeValue(forKey: id)
    }
    refreshOrTeardownAfterMutation()
    for cb in callbacksList { cb.onRestore() }
  }

  func closeItem(id: UUID) {
    let callbacks = callbacksByID.removeValue(forKey: id)
    if let removed = store.remove(id: id) { ingestor.removeMaterializedDirectory(removed.ownsMaterializedDirectory) }
    refreshOrTeardownAfterMutation()
    callbacks?.onClose()
  }

  // MARK: - 外部拖入寄存、剪贴板入架与边缘唤醒

  @discardableResult
  func stashFromPasteboard(_ pasteboard: NSPasteboard, groupAsStack: Bool = false) -> Int {
    commitStashedItems(ingestor.ingest(from: pasteboard, groupAsStack: groupAsStack, isLocked: store.defaultLockNewItems))
  }

  /// 由原地浮岛收录：写入统一 store 单一事实源，返回刚入架条目而不立即弹出右侧抽屉。
  func stashFromPasteboardForFloatingIsland(
    _ pasteboard: NSPasteboard,
    groupAsStack: Bool = false
  ) -> [QuickAccessPinShelfItem] {
    let newItems = ingestor.ingest(from: pasteboard, groupAsStack: groupAsStack, isLocked: store.defaultLockNewItems)
    guard !newItems.isEmpty else { return [] }
    store.isDropTargetHighlighted = false
    store.isEdgeWakePreviewing = false
    store.appendStashedItems(newItems, autoSelectBatch: false)
    if managesWindow && panel != nil {
      syncEnvelopeGeometry()
    }
    return newItems
  }

  /// 由 Dropzone「打包 ZIP」等动作直接将文件列表打包并入架（可选同时通知浮岛或右缘预览）。
  @discardableResult
  func stashPackedZipFromPasteboard(_ pasteboard: NSPasteboard) -> QuickAccessPinShelfItem? {
    let staged = ingestor.ingest(from: pasteboard, groupAsStack: false, isLocked: store.defaultLockNewItems)
    let urls = staged.flatMap(\.urls)
    guard !urls.isEmpty,
          let zipItem = ingestor.createZipItem(from: urls, isLocked: store.defaultLockNewItems) else {
      for item in staged { ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
      return nil
    }
    for item in staged { ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
    _ = commitStashedItems([zipItem])
    return zipItem
  }

  /// 将原地浮岛中的条目直接以「最小右缘胶囊」态静默收边停靠，不先展开大抽屉打扰用户。
  func dockFromFloatingIsland(preferredScreen: NSScreen? = nil, anchorY: CGFloat? = nil) {
    guard !store.isEmpty else { return }
    cancelExpandIntentTimer()
    cancelCollapseTimer()
    cancelPeekCollapseTimer()
    store.isPinnedOpen = false
    store.isExpanded = false
    if managesWindow {
      let screen = preferredScreen ?? ScreenUtility.activeScreen()
      anchorScreen = screen
      self.anchorY = anchorY ?? screen.visibleFrame.midY
      ensurePanelVisible()
      syncEnvelopeGeometry()
      installHoverMonitors()
    }
  }

  @discardableResult
  func stashFileURLs(_ urls: [URL], groupAsStack: Bool = false) -> Int {
    commitStashedItems(ingestor.ingestFileURLs(urls, groupAsStack: groupAsStack, isLocked: store.defaultLockNewItems))
  }

  @discardableResult
  func stashText(_ text: String, suggestedTitle: String? = nil) -> Bool {
    commitStashedItems(ingestor.ingestText(text, suggestedTitle: suggestedTitle, isLocked: store.defaultLockNewItems)) > 0
  }

  @discardableResult
  func commitStashedItems(_ newItems: [QuickAccessPinShelfItem]) -> Int {
    guard !newItems.isEmpty else { endEdgeDragReceptorIfEmpty(); return 0 }
    store.isDropTargetHighlighted = false
    store.isEdgeWakePreviewing = false
    if managesWindow {
      let active = ScreenUtility.activeScreen()
      if anchorScreen == nil || !NSScreen.screens.contains(where: { $0 === anchorScreen }) { anchorScreen = active }
      if anchorY == nil { anchorY = (anchorScreen ?? active).visibleFrame.midY }
    }
    store.appendStashedItems(newItems, autoSelectBatch: newItems.count > 1)
    if managesWindow {
      ensurePanelVisible()
      syncEnvelopeGeometry()
      installHoverMonitors()
      peekAfterDrop()
    }
    return newItems.count
  }

  func peekAfterDrop() {
    guard !store.isEmpty else { return }
    cancelExpandIntentTimer()
    cancelCollapseTimer()
    cancelPeekCollapseTimer()
    store.isExpanded = true
    panel?.orderFrontRegardless()
    guard managesWindow, !store.isPinnedOpen else { return }
    let timer = Timer(timeInterval: 2.2, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.peekCollapseTimer = nil
        if !self.store.isPinnedOpen, !self.store.isDraggingOut, !self.isPointerInsideExpandedZone(NSEvent.mouseLocation) {
          self.collapseDrawer()
        }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    peekCollapseTimer = timer
  }

  func expandAndPinOpenFromMenu() {
    guard !store.isEmpty else { return }
    store.isPinnedOpen = true
    if managesWindow {
      ensurePanelVisible()
      syncEnvelopeGeometry()
      installHoverMonitors()
    }
    expandDrawer()
  }

  func activateEdgeDragReceptor(
    at mouseLocation: NSPoint,
    playHaptic: Bool = true,
    expandExistingDrawer: Bool = true
  ) {
    guard !store.isDraggingOut else { return }
    cancelEmptyTeardown()
    let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? ScreenUtility.activeScreen()
    if store.isEmpty {
      anchorScreen = targetScreen
      anchorY = mouseLocation.y
      let wasPreviewing = store.isEdgeWakePreviewing
      if !wasPreviewing {
        store.isEdgeWakePreviewing = true
        if playHaptic {
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        }
      }
      if managesWindow { ensurePanelVisible(); syncEnvelopeGeometry() }
    } else if managesWindow {
      ensurePanelVisible()
      if expandExistingDrawer && !store.isExpanded { expandDrawer() }
    }
  }

  /// 40Hz 外部拖拽期间同步右侧中转栏悬停高亮，避免透明包络边缘拖入时视觉反馈滞后。
  func updateExternalDragPointer(at mouseLocation: NSPoint) {
    guard managesWindow, panel != nil, !store.isDraggingOut else { return }
    guard store.isEdgeWakePreviewing || !store.isEmpty else { return }
    let hitRect = visibleShelfRect(isExpanded: store.isExpanded).insetBy(dx: -12, dy: -12)
    let inside = hitRect.contains(mouseLocation)
    if store.isDropTargetHighlighted != inside {
      store.isDropTargetHighlighted = inside
      if inside {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
      }
    }
    if inside && !store.isEmpty && !store.isExpanded {
      expandDrawer()
    }
  }

  func endEdgeDragReceptorIfEmpty() {
    store.isDropTargetHighlighted = false
    if store.isEdgeWakePreviewing { store.isEdgeWakePreviewing = false }
    if store.isEmpty { teardownPanel() }
  }

  func expandDrawer() {
    guard !store.isEmpty else { return }
    cancelExpandIntentTimer()
    cancelCollapseTimer()
    guard !store.isExpanded else { return }
    store.isExpanded = true
    panel?.orderFrontRegardless()
  }

  func collapseDrawer() {
    cancelExpandIntentTimer()
    cancelCollapseTimer()
    cancelPeekCollapseTimer()
    guard store.isExpanded, !store.isPinnedOpen, !store.isDraggingOut else { return }
    store.isExpanded = false
  }

  // MARK: - 原生拖出、锁定管理与文件工具操作

  func prepareNativeDragPayload(for items: [QuickAccessPinShelfItem]) -> NativeDragPayload {
    var entries: [NativeDragFileItem] = []
    for item in items {
      switch item.payload {
      case .tuckedPin:
        for url in writeTemporaryFiles(for: [item], useCleanImage: false) {
          entries.append(NativeDragFileItem(url: url, thumbnail: item.thumbnail))
        }
      case .stashedFiles(let urls, _):
        for (idx, url) in urls.enumerated() where FileManager.default.fileExists(atPath: url.path) {
          entries.append(NativeDragFileItem(url: url, thumbnail: (idx == 0 && item.isVisualPreview) ? item.thumbnail : nil))
        }
      }
    }
    return .files(entries)
  }

  func prepareDragURLs(for items: [QuickAccessPinShelfItem]) -> [URL] {
    if case .files(let entries) = prepareNativeDragPayload(for: items) { return entries.map(\.url) }
    return []
  }

  func handleDragOutCompleted(items: [QuickAccessPinShelfItem], succeeded: Bool) {
    store.isDraggingOut = false
    guard succeeded else { return }
    let consumed = store.consumeUnlockedAfterSuccessfulDrag(ids: items.map(\.id))
    for removed in consumed {
      ingestor.removeMaterializedDirectory(removed.ownsMaterializedDirectory)
      callbacksByID.removeValue(forKey: removed.id)?.onClose()
    }
    if store.isEmpty {
      if managesWindow {
        scheduleEmptyTeardownAfterDrag()
      } else {
        teardownPanel()
      }
    } else if managesWindow {
      syncEnvelopeGeometry()
      if !store.isPinnedOpen && !isPointerInsideExpandedZone(NSEvent.mouseLocation) {
        scheduleCollapseIfNeeded()
      }
    }
  }

  func toggleLock(id: UUID, applyToAll: Bool = false) { store.toggleLock(id: id, applyToAll: applyToAll) }

  func clearUnlocked() {
    for item in store.removeUnlockedItems() {
      ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory)
      callbacksByID.removeValue(forKey: item.id)?.onClose()
    }
    refreshOrTeardownAfterMutation()
  }

  func revealInFinder(item: QuickAccessPinShelfItem) { revealItemsInFinder([item]) }

  func revealItemsInFinder(_ items: [QuickAccessPinShelfItem]) {
    var urls: [URL] = []
    for item in items {
      switch item.payload {
      case .tuckedPin(let url, _, _, _):
        urls.append(contentsOf: FileManager.default.fileExists(atPath: url.path) ? [url] : writeTemporaryFiles(for: [item], useCleanImage: false))
      case .stashedFiles(let stashedURLs, _):
        urls.append(contentsOf: stashedURLs.filter { FileManager.default.fileExists(atPath: $0.path) })
      }
    }
    if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
  }

  func copyToClipboard(item: QuickAccessPinShelfItem) {
    switch item.payload {
    case .tuckedPin:
      if let tempURL = writeTemporaryFiles(for: [item], useCleanImage: false).first { ClipboardHelper.copyImage(from: tempURL) }
    case .stashedFiles(let urls, _):
      let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
      guard !existing.isEmpty else { return }
      if existing.count == 1 && item.isSingleImageFile {
        ClipboardHelper.copyImage(from: existing[0])
      } else {
        ClipboardHelper.copyFileURLs(existing)
      }
    }
  }

  func mergeSelectedIntoStack() {
    let candidateIDs = store.selectedIDs.count >= 2
      ? store.actionTargetItems.map(\.id)
      : store.items.filter { !$0.isTuckedPin }.map(\.id)
    _ = store.mergeIntoStack(ids: candidateIDs) { [ingestor] urls, locked in
      ingestor.makeMergedStackItem(urls: urls, isLocked: locked)
    }
    syncEnvelopeGeometry()
  }

  func splitStack(id: UUID) {
    if store.splitStack(id: id, makeSingleItem: { [ingestor] url, locked in
      ingestor.makeSplitSingleItem(url: url, isLocked: locked)
    }) { syncEnvelopeGeometry() }
  }

  func packItemsAsZip(items: [QuickAccessPinShelfItem]) {
    var urls: [URL] = []
    for item in items {
      switch item.payload {
      case .tuckedPin:
        urls.append(contentsOf: writeTemporaryFiles(for: [item], useCleanImage: false))
      case .stashedFiles(let stashedURLs, _):
        urls.append(contentsOf: stashedURLs.filter { FileManager.default.fileExists(atPath: $0.path) })
      }
    }
    guard !urls.isEmpty else { return }
    let locked = store.defaultLockNewItems
    if DatabaseManager.isRunningUnderXCTest {
      guard let zipItem = ingestor.createZipItem(from: urls, isLocked: locked) else { return }
      store.appendStashedItems([zipItem], autoSelectBatch: false)
      syncEnvelopeGeometry()
      return
    }
    Task { @MainActor [weak self] in
      guard let self, let zipItem = await self.ingestor.createZipItemAsync(from: urls, isLocked: locked) else { return }
      self.store.appendStashedItems([zipItem], autoSelectBatch: false)
      self.syncEnvelopeGeometry()
    }
  }

  func convertItemToPNG(id: UUID) {
    guard let item = store.items.first(where: { $0.id == id }), item.canConvertWebImageToPNG else { return }
    if DatabaseManager.isRunningUnderXCTest {
      guard let pngItem = ingestor.convertImageToPNGItem(from: item.primaryURL, isLocked: item.isLocked) else { return }
      if let old = store.replaceItem(id: id, with: pngItem) {
        ingestor.removeMaterializedDirectory(old.ownsMaterializedDirectory)
      }
      return
    }
    let sourceURL = item.primaryURL
    let locked = item.isLocked
    Task { @MainActor [weak self] in
      guard let self, let pngItem = await self.ingestor.convertImageToPNGItemAsync(from: sourceURL, isLocked: locked) else {
        return
      }
      if let old = self.store.replaceItem(id: id, with: pngItem) {
        self.ingestor.removeMaterializedDirectory(old.ownsMaterializedDirectory)
      }
    }
  }

  func openItemInEditor(item: QuickAccessPinShelfItem) {
    if item.isTuckedPin {
      openInCanvas(items: [item])
    } else if item.isSingleImageFile {
      AnnotateManager.shared.openAnnotation(url: item.primaryURL)
    } else if item.isSingleVideoFile {
      VideoEditorManager.shared.openEditor(for: item.primaryURL)
    } else if FileManager.default.fileExists(atPath: item.primaryURL.path) {
      NSWorkspace.shared.open(item.primaryURL)
    }
  }

  func openInCanvas(items: [QuickAccessPinShelfItem]) {
    guard !items.isEmpty else { return }
    if items.count == 1 {
      let single = items[0]
      if !single.isTuckedPin && !single.isSingleImageFile { openItemInEditor(item: single); return }
      if let url = resolveImageURLs(for: items, useCleanImage: false).first { AnnotateManager.shared.openAnnotation(url: url) }
      return
    }
    let urls = resolveImageURLs(for: items, useCleanImage: true)
    if urls.count >= 2 { AnnotateManager.shared.openCombineImages(urls: urls) }
  }

  func openInBento(items: [QuickAccessPinShelfItem]) {
    let urls = resolveImageURLs(for: items, useCleanImage: true)
    if CombineImagesLayout.composerImageCountRange.contains(urls.count) {
      ComposerWindowController.shared.openBento(imageURLs: urls)
    }
  }

  private func resolveImageURLs(for items: [QuickAccessPinShelfItem], useCleanImage: Bool) -> [URL] {
    var urls: [URL] = []
    for item in items {
      switch item.payload {
      case .tuckedPin:
        urls.append(contentsOf: writeTemporaryFiles(for: [item], useCleanImage: useCleanImage))
      case .stashedFiles(let stashed, _):
        urls.append(contentsOf: stashed.filter { QuickAccessPinShelfItem.isImageURL($0) && FileManager.default.fileExists(atPath: $0.path) })
      }
    }
    return urls
  }

  private func writeTemporaryFiles(for items: [QuickAccessPinShelfItem], useCleanImage: Bool) -> [URL] {
    let directory = TempCaptureManager.shared.tempCaptureDirectory.appendingPathComponent("PinShelfExports", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var result: [URL] = []
    for item in items {
      guard case .tuckedPin(let pinURL, let displayImage, let cleanImage, let isBeautified) = item.payload else { continue }
      let image = useCleanImage ? cleanImage : displayImage
      let ext = pinURL.pathExtension.isEmpty ? "png" : pinURL.pathExtension.lowercased()
      let baseName = pinURL.deletingPathExtension().lastPathComponent
      let suffix = useCleanImage ? "-clean" : (isBeautified ? "-beautified" : "-pin")
      let targetURL = CaptureOutputNaming.makeUniqueFileURL(in: directory, baseName: "\(baseName)\(suffix)", fileExtension: ext)
      guard let data = AnnotateExporter.imageData(from: image, for: ext) else { continue }
      do {
        try data.write(to: targetURL, options: .atomic)
        result.append(targetURL)
      } catch {
        DiagnosticLogger.shared.logError(.fileAccess, error, "Pin shelf export write failed", context: ["fileName": pinURL.lastPathComponent])
      }
    }
    return result
  }

  // MARK: - 固定包络透明浮窗与悬停调度

  private func currentScreen() -> NSScreen {
    if let anchorScreen, NSScreen.screens.contains(where: { $0 === anchorScreen }) { return anchorScreen }
    return ScreenUtility.activeScreen()
  }

  private func makeShelfActions() -> QuickAccessPinShelfActions {
    QuickAccessPinShelfActions(
      onExpandDrawer: { [weak self] in self?.expandDrawer() },
      onRestoreItem: { [weak self] id in self?.restoreItem(id: id) },
      onRestoreAll: { [weak self] in self?.restoreAll() },
      onCloseItem: { [weak self] id in self?.closeItem(id: id) },
      onToggleLock: { [weak self] id, all in self?.toggleLock(id: id, applyToAll: all) },
      onClearUnlocked: { [weak self] in self?.clearUnlocked() },
      onRevealInFinder: { [weak self] item in self?.revealInFinder(item: item) },
      onRevealItemsInFinder: { [weak self] items in self?.revealItemsInFinder(items) },
      onCopyToClipboard: { [weak self] item in self?.copyToClipboard(item: item) },
      onOpenItemInEditor: { [weak self] item in self?.openItemInEditor(item: item) },
      onMergeSelectedIntoStack: { [weak self] in self?.mergeSelectedIntoStack() },
      onSplitStack: { [weak self] id in self?.splitStack(id: id) },
      onPackItemsAsZip: { [weak self] items in self?.packItemsAsZip(items: items) },
      onConvertItemToPNG: { [weak self] id in self?.convertItemToPNG(id: id) },
      onOpenInCanvas: { [weak self] items in self?.openInCanvas(items: items) },
      onOpenInBento: { [weak self] items in self?.openInBento(items: items) },
      onPrepareDragPayload: { [weak self] items in self?.prepareNativeDragPayload(for: items) ?? .files([]) },
      onDragOutCompleted: { [weak self] items, succeeded in self?.handleDragOutCompleted(items: items, succeeded: succeeded) }
    )
  }

  var isPanelVisible: Bool { panel != nil }

  /// 仅收起右缘停靠窗口但保留 store 数据（当切换为圆角浮岛展示时调用，严格保证屏幕最多只存在一个中转窗）。
  func hidePanelKeepingItems() {
    cancelEmptyTeardown()
    cancelExpandIntentTimer()
    cancelCollapseTimer()
    cancelPeekCollapseTimer()
    removeHoverMonitors()
    store.isExpanded = false
    store.isPinnedOpen = false
    store.isDropTargetHighlighted = false
    store.isEdgeWakePreviewing = false
    panel?.close()
    panel = nil
  }

  private func ensurePanelVisible() {
    guard managesWindow else { return }
    cancelEmptyTeardown()
    // 严格互斥：打开右缘停靠架前先关闭圆角浮岛，绝不同屏叠加两个中转窗。
    if DropShelfFloatingIslandController.shared.isVisible {
      DropShelfFloatingIslandController.shared.dismiss(removeItemsFromShelf: false)
    }
    guard panel == nil else { panel?.orderFrontRegardless(); return }
    let screen = currentScreen()
    let frame = updateLayoutMetrics(for: screen)
    let window = QuickAccessPinShelfWindow(contentRect: frame)
    window.onEscapePressed = { [weak self] in
      guard let self else { return }
      if self.store.isEmpty {
        self.endEdgeDragReceptorIfEmpty()
      } else if self.store.isExpanded {
        self.store.isPinnedOpen = false
        self.collapseDrawer()
      }
    }
    let hosting = QuickAccessPinShelfHostingView(rootView: QuickAccessPinShelfView(store: store, actions: makeShelfActions()))
    hosting.visibleWindowHitRect = { [weak self, weak window] in
      guard let self, let window else { return .zero }
      let screenRect = self.visibleShelfRect(isExpanded: self.store.isExpanded)
      return CGRect(
        origin: CGPoint(x: screenRect.minX - window.frame.minX, y: screenRect.minY - window.frame.minY),
        size: screenRect.size
      )
    }
    hosting.canAcceptExternalDrop = { [weak self] pb in
      guard let self, !self.store.isDraggingOut else { return false }
      return DropShelfIngestor.canAccept(pasteboard: pb)
    }
    hosting.onDropHoverChanged = { [weak self] hovering in
      guard let self else { return }
      if self.store.isDropTargetHighlighted != hovering { self.store.isDropTargetHighlighted = hovering }
      if hovering && !self.store.isEmpty && !self.store.isExpanded { self.expandDrawer() }
    }
    hosting.onPerformDrop = { [weak self] pb, stack in (self?.stashFromPasteboard(pb, groupAsStack: stack) ?? 0) > 0 }
    hosting.sizingOptions = []
    hosting.frame = NSRect(origin: .zero, size: frame.size)
    hosting.autoresizingMask = [.width, .height]
    window.contentView = hosting
    window.orderFrontRegardless()
    panel = window
  }

  private func refreshOrTeardownAfterMutation() {
    if store.isEmpty && !store.isEdgeWakePreviewing { teardownPanel() } else if managesWindow { syncEnvelopeGeometry() }
  }

  private func syncEnvelopeGeometry() {
    guard managesWindow, let panel, (!store.isEmpty || store.isEdgeWakePreviewing) else { return }
    let nextFrame = updateLayoutMetrics(for: currentScreen())
    if panel.frame != nextFrame { panel.setFrame(nextFrame, display: true) }
  }

  private func updateLayoutMetrics(for screen: NSScreen) -> CGRect {
    let collapsed = QuickAccessPinShelfLayout.panelFrame(
      itemCount: store.count, isExpanded: false, anchorY: anchorY, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
    )
    let expanded = QuickAccessPinShelfLayout.panelFrame(
      itemCount: max(store.count, 1), isExpanded: true, anchorY: anchorY, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
    )
    let envelope = QuickAccessPinShelfLayout.envelopeFrame(
      itemCount: store.count, anchorY: anchorY, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
    )
    store.expandedHeight = expanded.height
    store.collapsedOffsetY = QuickAccessPinShelfLayout.swiftUIVerticalOffset(for: collapsed, in: envelope)
    store.expandedOffsetY = QuickAccessPinShelfLayout.swiftUIVerticalOffset(for: expanded, in: envelope)
    return envelope
  }

  private func visibleShelfRect(isExpanded: Bool) -> CGRect {
    let screen = currentScreen()
    return QuickAccessPinShelfLayout.panelFrame(
      itemCount: store.count, isExpanded: isExpanded, anchorY: anchorY, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
    )
  }

  private func isPointerInsideExpandedZone(_ mouseLocation: NSPoint) -> Bool {
    let stayRect = visibleShelfRect(isExpanded: true).insetBy(
      dx: -QuickAccessPinShelfLayout.hoverExitHysteresis, dy: -QuickAccessPinShelfLayout.hoverExitHysteresis
    )
    let screenMaxX = currentScreen().frame.maxX
    let expandedZone = CGRect(
      x: stayRect.minX, y: stayRect.minY, width: max(stayRect.width, screenMaxX - stayRect.minX + 4), height: stayRect.height
    )
    return expandedZone.contains(mouseLocation)
  }

  private func handlePointerMove(at mouseLocation: NSPoint) {
    guard panel != nil, !store.isEmpty else { return }
    if store.isDraggingOut || store.isPinnedOpen || store.isDropTargetHighlighted {
      cancelCollapseTimer()
      return
    }
    if store.isExpanded {
      if isPointerInsideExpandedZone(mouseLocation) {
        cancelPeekCollapseTimer()
        cancelCollapseTimer()
      } else if peekCollapseTimer == nil {
        scheduleCollapseIfNeeded()
      }
    } else if visibleShelfRect(isExpanded: false).insetBy(dx: -4, dy: -4).contains(mouseLocation) {
      scheduleExpandIntentIfNeeded()
    } else {
      cancelExpandIntentTimer()
    }
  }

  private func scheduleExpandIntentIfNeeded() {
    guard expandIntentTimer == nil else { return }
    let timer = Timer(timeInterval: 0.08, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.expandIntentTimer = nil; self?.expandDrawer() }
    }
    RunLoop.main.add(timer, forMode: .common)
    expandIntentTimer = timer
  }

  private func cancelExpandIntentTimer() { expandIntentTimer?.invalidate(); expandIntentTimer = nil }

  private func scheduleCollapseIfNeeded() {
    guard collapseTimer == nil else { return }
    let timer = Timer(timeInterval: 0.36, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.collapseTimer = nil; self?.collapseDrawer() }
    }
    RunLoop.main.add(timer, forMode: .common)
    collapseTimer = timer
  }

  private func cancelCollapseTimer() { collapseTimer?.invalidate(); collapseTimer = nil }
  private func cancelPeekCollapseTimer() { peekCollapseTimer?.invalidate(); peekCollapseTimer = nil }

  private func scheduleEmptyTeardownAfterDrag() {
    cancelEmptyTeardown()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.emptyTeardownWorkItem = nil
        if self.store.isEmpty && !self.store.isEdgeWakePreviewing {
          self.teardownPanel()
        }
      }
    }
    emptyTeardownWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
  }

  private func cancelEmptyTeardown() {
    emptyTeardownWorkItem?.cancel()
    emptyTeardownWorkItem = nil
  }

  private func installHoverMonitors() {
    guard managesWindow, localHoverMonitor == nil else { return }
    localHoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
      MainActor.assumeIsolated { self?.handlePointerMove(at: NSEvent.mouseLocation) }
      return event
    }
    globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
      Task { @MainActor in self?.handlePointerMove(at: NSEvent.mouseLocation) }
    }
  }

  private func removeHoverMonitors() {
    if let localHoverMonitor { NSEvent.removeMonitor(localHoverMonitor); self.localHoverMonitor = nil }
    if let globalHoverMonitor { NSEvent.removeMonitor(globalHoverMonitor); self.globalHoverMonitor = nil }
  }

  private func teardownPanel() {
    cancelEmptyTeardown()
    cancelExpandIntentTimer()
    cancelCollapseTimer()
    cancelPeekCollapseTimer()
    removeHoverMonitors()
    store.isDropTargetHighlighted = false
    store.isEdgeWakePreviewing = false
    panel?.close()
    panel = nil
    anchorY = nil
  }
}
