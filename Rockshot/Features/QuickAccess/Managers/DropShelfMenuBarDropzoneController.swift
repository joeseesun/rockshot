/**
 * [INPUT]: 依赖 AppKit（NSPanel / NSHostingView / NSDraggingDestination / NSHapticFeedbackManager）、SwiftUI、
 *          DropShelfIngestor、QuickAccessPinShelfController、DropShelfFloatingIslandController、AnnotateManager、
 *          VideoEditorManager、ComposerWindowController、QuickAccessPinTextRecognizer、TranslationCardManager、
 *          AppToastManager 与 L10n.SuperPin。
 * [OUTPUT]: 提供 DropzoneActionSlot、DropShelfMenuBarDropzoneLayout 与 DropShelfMenuBarDropzoneController.shared
 *           （Dropzone 风格菜单栏下拉投放面板：上半区主寄存框 + 下半区 4 大核心动作：标注 / 拼图 / 翻译 / 压缩）。
 * [POS]: Features/QuickAccess/Managers 的顶部菜单栏 Dropzone 控制器。外部拖拽接近菜单栏图标下方即提前滑出，
 *        通过 NSWindow 左下角坐标分槽实现零延迟悬停高亮，寄存与压缩统一汇入圆角浮岛。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - 投放槽枚举与纯几何布局

nonisolated enum DropzoneActionSlot: String, CaseIterable, Identifiable, Equatable, Sendable {
  case stash
  case annotate
  case collage
  case translate
  case compress

  var id: String { rawValue }

  static let quickActions: [DropzoneActionSlot] = [
    .annotate, .collage, .translate, .compress,
  ]

  var symbolName: String {
    switch self {
    case .stash: return "tray.and.arrow.down.fill"
    case .annotate: return "pencil.and.outline"
    case .collage: return "square.grid.2x2"
    case .translate: return "character.book.closed"
    case .compress: return "archivebox"
    }
  }

  @MainActor
  var localizedTitle: String {
    switch self {
    case .stash:
      return L10n.SuperPin.dropzoneMainTitle
    case .annotate:
      return L10n.SuperPin.dropzoneActionAnnotate
    case .collage:
      return L10n.string(
        "quick-access.drop-shelf.dropzone-action-collage",
        defaultValue: "Collage",
        comment: "Menu bar Dropzone action tile for Bento collage / image composer"
      )
    case .translate:
      return L10n.string(
        "quick-access.drop-shelf.dropzone-action-translate",
        defaultValue: "Translate",
        comment: "Menu bar Dropzone action tile for translating dropped images or text"
      )
    case .compress:
      return L10n.string(
        "quick-access.drop-shelf.dropzone-action-compress",
        defaultValue: "Compress",
        comment: "Menu bar Dropzone action tile for packing dropped files into a ZIP archive"
      )
    }
  }
}

nonisolated enum DropShelfMenuBarDropzoneLayout {
  static let panelSize = CGSize(width: 348, height: 196)
  static let topGap: CGFloat = 6
  static let screenMargin: CGFloat = 10
  static let horizontalPadding: CGFloat = 12
  static let topPadding: CGFloat = 12
  static let bottomPadding: CGFloat = 12
  static let mainZoneHeight: CGFloat = 94
  static let sectionSpacing: CGFloat = 10
  static let actionGridSpacing: CGFloat = 6
  static let dismissOutwardMargin: CGFloat = 88

  /// 定位在状态栏图标正下方，自动钳制在屏幕可视区内。
  static func panelFrame(anchorRect: CGRect?, screenFrame: CGRect, visibleFrame: CGRect) -> CGRect {
    let centerX = anchorRect?.midX ?? visibleFrame.midX
    let minX = visibleFrame.minX + screenMargin
    let maxX = max(minX, visibleFrame.maxX - panelSize.width - screenMargin)
    let x = min(max(centerX - panelSize.width / 2, minX), maxX)
    let topY = anchorRect.map { min($0.minY, visibleFrame.maxY) } ?? visibleFrame.maxY
    let y = max(visibleFrame.minY + screenMargin, topY - topGap - panelSize.height)
    return CGRect(x: x.rounded(), y: y.rounded(), width: panelSize.width, height: panelSize.height)
  }

  /// NSWindow 内容坐标（永远左下原点，不受 NSHostingView.isFlipped 影响）→ 命中的 Dropzone 槽位。
  static func slot(atWindowPoint windowPoint: CGPoint, in contentSize: CGSize) -> DropzoneActionSlot? {
    let bounds = CGRect(origin: .zero, size: contentSize)
    guard bounds.contains(windowPoint) else { return nil }
    let innerMinX = horizontalPadding
    let innerMaxX = contentSize.width - horizontalPadding
    guard windowPoint.x >= innerMinX, windowPoint.x <= innerMaxX else { return nil }

    // NSWindow 左下原点：底部是 4 格核心动作（标注/拼图/翻译/压缩），顶部是主寄存框
    let actionZoneMinY = bottomPadding
    let actionZoneMaxY = contentSize.height - topPadding - mainZoneHeight - sectionSpacing
    let mainZoneMinY = contentSize.height - topPadding - mainZoneHeight
    let mainZoneMaxY = contentSize.height - topPadding

    if windowPoint.y >= mainZoneMinY && windowPoint.y <= mainZoneMaxY {
      return .stash
    }
    if windowPoint.y >= actionZoneMinY && windowPoint.y <= actionZoneMaxY {
      let actions = DropzoneActionSlot.quickActions
      let innerWidth = innerMaxX - innerMinX
      let cellWidth = (innerWidth - actionGridSpacing * CGFloat(actions.count - 1)) / CGFloat(actions.count)
      let relX = windowPoint.x - innerMinX
      let index = Int(relX / (cellWidth + actionGridSpacing))
      if index >= 0 && index < actions.count {
        return actions[index]
      }
    }
    return nil
  }

  static func shouldDismiss(mouseLocation: CGPoint, panelFrame: CGRect, anchorRect: CGRect?) -> Bool {
    if panelFrame.insetBy(dx: -dismissOutwardMargin, dy: -dismissOutwardMargin).contains(mouseLocation) {
      return false
    }
    if let anchorRect, anchorRect.insetBy(dx: -76, dy: -46).contains(mouseLocation) {
      return false
    }
    return true
  }
}

// MARK: - Dropzone 面板状态源

@MainActor
final class DropShelfMenuBarDropzoneStore: ObservableObject {
  @Published var activeSlot: DropzoneActionSlot? = nil
  @Published var isShiftHeld: Bool = false
}

// MARK: - Dropzone 非激活面板与拖放宿主

private final class DropShelfMenuBarDropzonePanel: NSPanel {
  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    ignoresMouseEvents = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    animationBehavior = .utilityWindow
    CaptureChromeWindowRegistry.configureAppWindow(self)
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

private final class DropShelfMenuBarDropzoneHostingView<Content: View>: NSHostingView<Content> {
  var canAcceptExternalDrop: ((NSPasteboard) -> Bool)?
  var onHoverSlotChanged: ((DropzoneActionSlot?, Bool) -> Void)?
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

  private func canAccept(_ pasteboard: NSPasteboard) -> Bool {
    if cachedChangeCount == pasteboard.changeCount { return cachedAccepted }
    let accepted = canAcceptExternalDrop?(pasteboard) == true
    cachedChangeCount = pasteboard.changeCount
    cachedAccepted = accepted
    return accepted
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    cachedChangeCount = nil
    return updateHover(sender)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    updateHover(sender)
  }

  override func draggingExited(_: NSDraggingInfo?) {
    onHoverSlotChanged?(nil, false)
  }

  override func draggingEnded(_: NSDraggingInfo) {
    cachedChangeCount = nil
    onHoverSlotChanged?(nil, false)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    cachedChangeCount = nil
    let windowPoint = sender.draggingLocation
    let slot = DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: windowPoint, in: bounds.size) ?? .stash
    onHoverSlotChanged?(nil, false)
    guard canAcceptExternalDrop?(sender.draggingPasteboard) == true else { return false }
    return onPerformDrop?(slot, sender.draggingPasteboard, NSEvent.modifierFlags) ?? false
  }

  private func updateHover(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard canAccept(sender.draggingPasteboard) else {
      onHoverSlotChanged?(nil, false)
      return []
    }
    let windowPoint = sender.draggingLocation
    let slot = DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: windowPoint, in: bounds.size)
    onHoverSlotChanged?(slot, NSEvent.modifierFlags.contains(.shift))
    return .copy
  }
}

// MARK: - 顶部菜单栏 Dropzone 控制器

@MainActor
final class DropShelfMenuBarDropzoneController {
  static let shared = DropShelfMenuBarDropzoneController()

  let store = DropShelfMenuBarDropzoneStore()

  private var panel: DropShelfMenuBarDropzonePanel?
  private var lastAnchorRect: CGRect?

  private init() {}

  var isVisible: Bool { panel != nil }

  func presentForExternalDrag(anchorRect: CGRect?) {
    guard !QuickAccessPinShelfController.shared.store.isDraggingOut else { return }
    let referencePoint = anchorRect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
    let screen = NSScreen.screens.first(where: { $0.frame.contains(referencePoint) }) ?? ScreenUtility.activeScreen()
    lastAnchorRect = anchorRect
    let frame = DropShelfMenuBarDropzoneLayout.panelFrame(
      anchorRect: anchorRect,
      screenFrame: screen.frame,
      visibleFrame: screen.visibleFrame
    )

    if let panel {
      if panel.frame != frame { panel.setFrame(frame, display: true) }
      panel.orderFrontRegardless()
      return
    }

    let window = DropShelfMenuBarDropzonePanel(contentRect: frame)
    let view = DropShelfMenuBarDropzoneView(
      dropzoneStore: store,
      shelfStore: QuickAccessPinShelfController.shared.store
    )
    let hosting = DropShelfMenuBarDropzoneHostingView(rootView: view)
    hosting.canAcceptExternalDrop = { pb in
      !QuickAccessPinShelfController.shared.store.isDraggingOut && DropShelfIngestor.canAccept(pasteboard: pb)
    }
    hosting.onHoverSlotChanged = { [weak self] slot, shiftHeld in
      guard let self else { return }
      if self.store.activeSlot != slot { self.store.activeSlot = slot }
      if self.store.isShiftHeld != shiftHeld { self.store.isShiftHeld = shiftHeld }
    }
    hosting.onPerformDrop = { [weak self] slot, pb, modifiers in
      self?.executeDrop(slot: slot, pasteboard: pb, modifiers: modifiers) ?? false
    }
    hosting.sizingOptions = []
    hosting.frame = NSRect(origin: .zero, size: frame.size)
    hosting.autoresizingMask = [.width, .height]
    window.contentView = hosting
    window.orderFrontRegardless()
    panel = window
    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
  }

  func updateExternalDragPointer(at mouseLocation: CGPoint) {
    guard let panel else { return }
    let shiftHeld = NSEvent.modifierFlags.contains(.shift)
    if store.isShiftHeld != shiftHeld { store.isShiftHeld = shiftHeld }

    if panel.frame.contains(mouseLocation) {
      let windowPoint = panel.convertPoint(fromScreen: mouseLocation)
      let hit = DropShelfMenuBarDropzoneLayout.slot(atWindowPoint: windowPoint, in: panel.frame.size)
      if store.activeSlot != hit {
        store.activeSlot = hit
        if hit != nil {
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
      }
      return
    }

    if store.activeSlot != nil { store.activeSlot = nil }
    if DropShelfMenuBarDropzoneLayout.shouldDismiss(
      mouseLocation: mouseLocation,
      panelFrame: panel.frame,
      anchorRect: lastAnchorRect
    ) {
      dismiss()
    }
  }

  func handleExternalDragEnded() {
    dismiss()
  }

  func dismiss() {
    store.activeSlot = nil
    store.isShiftHeld = false
    panel?.close()
    panel = nil
  }

  // MARK: - 动作槽执行（顶部 Dropzone 与浮岛共用单一事实源）

  private func executeDrop(slot: DropzoneActionSlot, pasteboard: NSPasteboard, modifiers: NSEvent.ModifierFlags) -> Bool {
    let dropAnchor = panel?.frame ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1))
    defer { dismiss() }
    return Self.executeDropAction(
      slot: slot,
      pasteboard: pasteboard,
      modifiers: modifiers,
      anchorRect: dropAnchor
    )
  }

  /// 统一执行「寄存 / 标注 / 拼图 / 翻译 / 压缩」拖放动作（顶部 Dropzone 与悬浮中转盒完全一致）。
  @discardableResult
  static func executeDropAction(
    slot: DropzoneActionSlot,
    pasteboard: NSPasteboard,
    modifiers: NSEvent.ModifierFlags,
    anchorRect: CGRect
  ) -> Bool {
    let shelf = QuickAccessPinShelfController.shared
    let island = DropShelfFloatingIslandController.shared
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)

    switch slot {
    case .stash:
      let added = shelf.stashFromPasteboardForFloatingIsland(
        pasteboard,
        groupAsStack: modifiers.contains(.shift)
      )
      guard !added.isEmpty else { return false }
      island.presentStashedFromExternal(added, near: CGPoint(x: anchorRect.midX, y: anchorRect.midY))
      return true

    case .annotate:
      let ingested = shelf.ingestor.ingest(from: pasteboard, groupAsStack: false, isLocked: false)
      let allURLs = ingested.flatMap(\.urls).filter { FileManager.default.fileExists(atPath: $0.path) }
      let imageURLs = allURLs.filter { QuickAccessPinShelfItem.isImageURL($0) }
      if !imageURLs.isEmpty {
        if imageURLs.count == 1 {
          AnnotateManager.shared.openAnnotation(url: imageURLs[0])
        } else {
          AnnotateManager.shared.openCombineImages(urls: imageURLs)
        }
        return true
      }
      if allURLs.count == 1, QuickAccessPinShelfItem.isVideoURL(allURLs[0]) {
        VideoEditorManager.shared.openEditor(for: allURLs[0])
        return true
      }
      guard !ingested.isEmpty else { return false }
      shelf.store.appendStashedItems(ingested, autoSelectBatch: false)
      island.presentStashedFromExternal(ingested, near: CGPoint(x: anchorRect.midX, y: anchorRect.midY))
      AppToastManager.shared.show(message: L10n.SuperPin.dropzoneNeedImagesStashed, style: .info)
      return true

    case .collage:
      let imageURLs = extractImageURLs(from: pasteboard)
      guard !imageURLs.isEmpty else {
        let added = shelf.stashFromPasteboardForFloatingIsland(pasteboard, groupAsStack: modifiers.contains(.shift))
        if !added.isEmpty {
          island.presentStashedFromExternal(added, near: CGPoint(x: anchorRect.midX, y: anchorRect.midY))
        }
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneNeedImagesStashed, style: .info)
        return true
      }
      if imageURLs.count == 1 {
        ComposerWindowController.shared.openSlicer(imageURL: imageURLs[0])
      } else {
        ComposerWindowController.shared.openBento(imageURLs: imageURLs)
      }
      return true

    case .translate:
      return handleTranslateDrop(pasteboard: pasteboard, anchorRect: anchorRect)

    case .compress:
      let staged = shelf.ingestor.ingest(from: pasteboard, groupAsStack: false, isLocked: shelf.store.defaultLockNewItems)
      let urls = staged.flatMap(\.urls)
      guard !urls.isEmpty else {
        for item in staged { shelf.ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneZipFailed, style: .warning)
        return false
      }
      let locked = shelf.store.defaultLockNewItems
      Task { @MainActor in
        let zipItem = await shelf.ingestor.createZipItemAsync(from: urls, isLocked: locked)
        for item in staged { shelf.ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
        guard let zipItem else {
          AppToastManager.shared.show(message: L10n.SuperPin.dropzoneZipFailed, style: .warning)
          return
        }
        shelf.store.appendStashedItems([zipItem], autoSelectBatch: false)
        island.presentStashedFromExternal([zipItem], near: CGPoint(x: anchorRect.midX, y: anchorRect.midY))
        ClipboardHelper.copyFileURLs([zipItem.primaryURL])
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneZipReady(zipItem.title), style: .info)
      }
      return true
    }
  }

  /// 对浮岛内已暂存的条目一键执行「标注 / 拼图 / 翻译 / 压缩」。
  static func executeQuickActionOnItems(
    slot: DropzoneActionSlot,
    items: [QuickAccessPinShelfItem],
    anchorRect: CGRect
  ) {
    guard !items.isEmpty else { return }
    let shelf = QuickAccessPinShelfController.shared
    let urls = items.flatMap(\.urls).filter { FileManager.default.fileExists(atPath: $0.path) }
    let imageURLs = urls.filter { QuickAccessPinShelfItem.isImageURL($0) }

    switch slot {
    case .stash:
      break

    case .annotate:
      if !imageURLs.isEmpty {
        if imageURLs.count == 1 {
          AnnotateManager.shared.openAnnotation(url: imageURLs[0])
        } else {
          AnnotateManager.shared.openCombineImages(urls: imageURLs)
        }
      } else if urls.count == 1, QuickAccessPinShelfItem.isVideoURL(urls[0]) {
        VideoEditorManager.shared.openEditor(for: urls[0])
      } else {
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneNeedImagesStashed, style: .info)
      }

    case .collage:
      guard !imageURLs.isEmpty else {
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneNeedImagesStashed, style: .info)
        return
      }
      if imageURLs.count == 1 {
        ComposerWindowController.shared.openSlicer(imageURL: imageURLs[0])
      } else {
        ComposerWindowController.shared.openBento(imageURLs: imageURLs)
      }

    case .translate:
      if !imageURLs.isEmpty {
        Task { @MainActor in
          if imageURLs.count == 1, let url = imageURLs.first, let image = NSImage(contentsOf: url) {
            TranslationCardManager.shared.presentImage(image, anchorRect: anchorRect)
            return
          }
          var chunks: [String] = []
          for url in imageURLs {
            guard let image = NSImage(contentsOf: url) else { continue }
            let recognized = await QuickAccessPinTextRecognizer.recognize(image: image)
            let text = recognized.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { chunks.append(text) }
          }
          let merged = chunks.joined(separator: "\n\n")
          guard !merged.isEmpty else {
            AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning, duration: 2.2, variant: .compact)
            return
          }
          TranslationCardManager.shared.present(sourceText: merged, anchorRect: anchorRect)
        }
        return
      }
      let textURLs = urls.filter { translatableTextExtensions.contains($0.pathExtension.lowercased()) }
      let texts = textURLs.compactMap { url -> String? in
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(12_000))
      }
      guard !texts.isEmpty else {
        AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning, duration: 2.2, variant: .compact)
        return
      }
      TranslationCardManager.shared.present(sourceText: texts.joined(separator: "\n\n"), anchorRect: anchorRect)

    case .compress:
      guard !urls.isEmpty else {
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneZipFailed, style: .warning)
        return
      }
      let locked = shelf.store.defaultLockNewItems
      Task { @MainActor in
        guard let zipItem = await shelf.ingestor.createZipItemAsync(from: urls, isLocked: locked) else {
          AppToastManager.shared.show(message: L10n.SuperPin.dropzoneZipFailed, style: .warning)
          return
        }
        shelf.store.appendStashedItems([zipItem], autoSelectBatch: false)
        DropShelfFloatingIslandController.shared.presentStashedFromExternal([zipItem], near: CGPoint(x: anchorRect.midX, y: anchorRect.midY))
        ClipboardHelper.copyFileURLs([zipItem.primaryURL])
        AppToastManager.shared.show(message: L10n.SuperPin.dropzoneZipReady(zipItem.title), style: .info)
      }
    }
  }

  private static let translatableTextExtensions: Set<String> = [
    "txt", "md", "markdown", "json", "yaml", "yml", "xml", "csv", "log", "srt", "vtt",
    "swift", "py", "js", "ts", "tsx", "jsx", "html", "css", "sh", "toml", "ini",
  ]

  private static func handleTranslateDrop(pasteboard: NSPasteboard, anchorRect: CGRect) -> Bool {
    let shelf = QuickAccessPinShelfController.shared
    let island = DropShelfFloatingIslandController.shared
    let ingested = shelf.ingestor.ingest(from: pasteboard, groupAsStack: false, isLocked: false)
    let urls = ingested.flatMap(\.urls).filter { FileManager.default.fileExists(atPath: $0.path) }

    // 1. 单张图片原位翻译。多张图片保留 Finder 顺序合并到文字翻译卡片。
    let imageURLs = urls.filter { QuickAccessPinShelfItem.isImageURL($0) }
    if !imageURLs.isEmpty {
      let ownedDirs = ingested.compactMap(\.ownsMaterializedDirectory)
      Task { @MainActor in
        defer {
          for dir in ownedDirs { shelf.ingestor.removeMaterializedDirectory(dir) }
        }
        if imageURLs.count == 1, let url = imageURLs.first, let image = NSImage(contentsOf: url) {
          TranslationCardManager.shared.presentImage(image, anchorRect: anchorRect)
          return
        }
        var chunks: [String] = []
        for url in imageURLs {
          guard let image = NSImage(contentsOf: url) else { continue }
          let recognized = await QuickAccessPinTextRecognizer.recognize(image: image)
          let text = recognized.text.trimmingCharacters(in: .whitespacesAndNewlines)
          if !text.isEmpty { chunks.append(text) }
        }
        let merged = chunks.joined(separator: "\n\n")
        guard !merged.isEmpty else {
          AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning, duration: 2.2, variant: .compact)
          return
        }
        TranslationCardManager.shared.present(sourceText: merged, anchorRect: anchorRect)
      }
      return true
    }

    // 2. 纯文本文件或拖拽文字片段：直接弹出翻译卡片
    let textURLs = urls.filter { translatableTextExtensions.contains($0.pathExtension.lowercased()) }
    if !textURLs.isEmpty {
      let texts = textURLs.compactMap { url -> String? in
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(12_000))
      }
      for item in ingested { shelf.ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
      if !texts.isEmpty {
        TranslationCardManager.shared.present(sourceText: texts.joined(separator: "\n\n"), anchorRect: anchorRect)
        return true
      }
    }

    if let rawText = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
       !rawText.isEmpty,
       urls.isEmpty {
      for item in ingested { shelf.ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
      TranslationCardManager.shared.present(sourceText: String(rawText.prefix(12_000)), anchorRect: anchorRect)
      return true
    }

    // 3. 其他非图片/文本文件：兜底收入统一浮岛，不丢文件
    guard !ingested.isEmpty else { return false }
    shelf.store.appendStashedItems(ingested, autoSelectBatch: false)
    island.presentStashedFromExternal(ingested, near: CGPoint(x: anchorRect.midX, y: anchorRect.midY))
    AppToastManager.shared.show(message: L10n.SuperPin.dropzoneNeedImagesStashed, style: .info)
    return true
  }

  private static func extractImageURLs(from pasteboard: NSPasteboard) -> [URL] {
    let shelf = QuickAccessPinShelfController.shared
    let ingested = shelf.ingestor.ingest(from: pasteboard, groupAsStack: false, isLocked: false)
    let imageURLs = ingested.flatMap(\.urls).filter {
      QuickAccessPinShelfItem.isImageURL($0) && FileManager.default.fileExists(atPath: $0.path)
    }
    if imageURLs.isEmpty {
      for item in ingested { shelf.ingestor.removeMaterializedDirectory(item.ownsMaterializedDirectory) }
    }
    return imageURLs
  }
}

// MARK: - Dropzone 面板视图（克制、零悬停抖动）

private struct DropShelfMenuBarDropzoneView: View {
  @ObservedObject var dropzoneStore: DropShelfMenuBarDropzoneStore
  @ObservedObject var shelfStore: QuickAccessPinShelfStore

  var body: some View {
    let containerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    VStack(spacing: DropShelfMenuBarDropzoneLayout.sectionSpacing) {
      mainStashZone
      quickActionsRow
    }
    .padding(.horizontal, DropShelfMenuBarDropzoneLayout.horizontalPadding)
    .padding(.top, DropShelfMenuBarDropzoneLayout.topPadding)
    .padding(.bottom, DropShelfMenuBarDropzoneLayout.bottomPadding)
    .frame(
      width: DropShelfMenuBarDropzoneLayout.panelSize.width,
      height: DropShelfMenuBarDropzoneLayout.panelSize.height
    )
    .background(.ultraThinMaterial, in: containerShape)
    .overlay(
      containerShape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
    )
  }

  private var mainStashZone: some View {
    let highlighted = dropzoneStore.activeSlot == .stash
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

    return VStack(spacing: 5) {
      HStack(spacing: 6) {
        Image(systemName: "tray.and.arrow.down.fill")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(highlighted ? Color.accentColor : Color.primary)
        Text(dropzoneStore.isShiftHeld ? L10n.SuperPin.dropzoneMainStackTitle : L10n.SuperPin.dropzoneMainTitle)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(Color.primary)
        if !shelfStore.isEmpty {
          Text("\(shelfStore.count)")
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
        }
      }

      Text(L10n.SuperPin.dropzoneMainSubtitle)
        .font(.system(size: 11))
        .foregroundStyle(Color.secondary)
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity)
    .frame(height: DropShelfMenuBarDropzoneLayout.mainZoneHeight)
    .background(
      shape.fill(highlighted ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
    )
    .overlay(
      shape.strokeBorder(
        highlighted ? Color.accentColor.opacity(0.88) : Color.primary.opacity(0.18),
        style: StrokeStyle(lineWidth: highlighted ? 1.8 : 1.2, dash: highlighted ? [] : [5, 4])
      )
    )
  }

  private var quickActionsRow: some View {
    HStack(spacing: DropShelfMenuBarDropzoneLayout.actionGridSpacing) {
      ForEach(DropzoneActionSlot.quickActions) { slot in
        let highlighted = dropzoneStore.activeSlot == slot
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        VStack(spacing: 5) {
          Image(systemName: slot.symbolName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(highlighted ? Color.accentColor : Color.primary)
          Text(slot.localizedTitle)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
          shape.fill(highlighted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
        )
        .overlay(
          shape.strokeBorder(
            highlighted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.10),
            lineWidth: highlighted ? 1.5 : 1
          )
        )
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
