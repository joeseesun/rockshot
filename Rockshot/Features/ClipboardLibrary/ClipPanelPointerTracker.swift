//
//  ClipPanelPointerTracker.swift
//  Rockshot
//
//  [INPUT]: AppKit（NSView / NSWindow / NSScrollView / NSEvent / NSTrackingArea / NSHashTable）、
//           NativeFileDragSourceNSView、TooltipController、ClipItemContextMenu、ClipboardPanelViewModel
//  [OUTPUT]: ClipPanelFocusState、ClipSidebarHoverState（隔离焦点与侧栏悬停发布，方向键切焦点零列表/侧栏 SwiftUI 重算）、
//            ClipPanelPointerTracker（单窗口级单选悬停、稀疏锚点列表几何插值、滚轮抑制与直驱 NSScrollView 焦点滚动）、
//            ClipFeedInteractionOverlayView（Equatable 全表唯一拖拽/点击/右键菜单及 CALayer 列表焦点框 NSView）
//  [POS]: Features/ClipboardLibrary 的指针、滚动与交互协调层。
//         整张列表/网格只挂载 1 个窗口级追踪容器 + 1 个列表交互覆盖 NSView（每行 0 个 NSView、0 个 NSTrackingArea），
//         从数据结构上保证同一时刻最多 1 行处于悬停态，滚轮期间立即冻结悬停重绘，键盘切焦点直驱 NSScrollView 零动画开销。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import QuartzCore
import SwiftUI

enum ClipPanelCoordinateSpace {
  static let panelRoot = "clipPanelRoot"
  static let feedDocument = "clipFeedDocument"
}

// ============================================================
// MARK: - Isolated Focus Publisher
// ============================================================

@MainActor
final class ClipPanelFocusState: ObservableObject {
  @Published var focusedID: UUID?
}

@MainActor
final class ClipSidebarHoverState: ObservableObject {
  @Published fileprivate(set) var hoveredSidebarKey: String?
}

@MainActor
final class ClipInspectorSyncState: ObservableObject {
  @Published var lastCopiedID: UUID?
  @Published var revision: UInt64 = 0
}

// ============================================================
// MARK: - Window-Level Single-Hover & Scroll Coordinator
// ============================================================

@MainActor
final class ClipPanelPointerTracker: ObservableObject {
  static let scrollSettleDelay: TimeInterval = 0.10

  struct MountedCellInfo: Equatable {
    let id: UUID
    let isVisualMedia: Bool
    var docRect: CGRect
  }

  struct CellHitResult {
    let id: UUID
    let localPoint: CGPoint
    let cellSize: CGSize
    let isVisualMedia: Bool
  }

  private struct ListSectionGeometry {
    let entryIDs: [UUID]
    let yOffsets: [CGFloat]
    let heights: [CGFloat]
    let isVisualMedia: [Bool]
    let anchorIndices: [Int]
    let totalEntriesHeight: CGFloat
  }

  /// 焦点与侧栏悬停均拆入独立发布者：方向键移动焦点时 ClipPanelFeedListView（列表模式）与侧栏均 0 次 SwiftUI 重算。
  let focusState = ClipPanelFocusState()
  var focusedID: UUID? {
    get { focusState.focusedID }
    set {
      if focusState.focusedID != newValue {
        focusState.focusedID = newValue
      }
    }
  }
  @Published private(set) var hoveredID: UUID?
  let sidebarHover = ClipSidebarHoverState()
  var hoveredSidebarKey: String? { sidebarHover.hoveredSidebarKey }
  private(set) var isScrolling = false
  /// 模态浮层盖住列表时暂停底层行悬停。
  var isSuppressed = false {
    didSet {
      if isSuppressed {
        if hoveredID != nil { hoveredID = nil }
        if sidebarHover.hoveredSidebarKey != nil { sidebarHover.hoveredSidebarKey = nil }
      }
    }
  }

  weak var feedScrollView: NSScrollView?
  private(set) var mountedCells: [UUID: MountedCellInfo] = [:]
  private(set) var validFeedIDs: Set<UUID> = []
  private var isListLayoutActive = false
  private var listSections: [ListSectionGeometry] = []
  private var listIndexByID: [UUID: (sectionIndex: Int, rowIndex: Int)] = [:]
  private var sidebarRects: [String: CGRect] = [:]
  private let registeredViews = NSHashTable<NativeFileDragSourceNSView>.weakObjects()
  private var scrollSettleWorkItem: DispatchWorkItem?

  var registeredViewCount: Int {
    !mountedCells.isEmpty ? mountedCells.count : registeredViews.allObjects.count
  }

  func recordMountedCell(id: UUID, isVisualMedia: Bool, docRect: CGRect) -> Bool {
    guard docRect.width > 0, docRect.height > 0 else { return true }
    guard validFeedIDs.isEmpty || validFeedIDs.contains(id) else {
      mountedCells.removeValue(forKey: id)
      return true
    }
    mountedCells[id] = MountedCellInfo(id: id, isVisualMedia: isVisualMedia, docRect: docRect)
    return true
  }

  func recordSidebarRow(key: String, panelTopLeftRect: CGRect) -> Bool {
    if panelTopLeftRect.width > 0, panelTopLeftRect.height > 0 {
      sidebarRects[key] = panelTopLeftRect
    }
    return true
  }

  func removeSidebarRow(key: String) {
    sidebarRects.removeValue(forKey: key)
    if sidebarHover.hoveredSidebarKey == key {
      sidebarHover.hoveredSidebarKey = nil
    }
  }

  func updateListLayout(sections: [ClipDaySection], isListLayout: Bool) {
    isListLayoutActive = isListLayout
    guard isListLayout else {
      listSections.removeAll(keepingCapacity: true)
      listIndexByID.removeAll(keepingCapacity: true)
      return
    }
    var builtSections: [ListSectionGeometry] = []
    builtSections.reserveCapacity(sections.count)
    var lookup: [UUID: (sectionIndex: Int, rowIndex: Int)] = [:]
    for (sIdx, section) in sections.enumerated() {
      var ids: [UUID] = []
      var yOffs: [CGFloat] = []
      var hs: [CGFloat] = []
      var medias: [Bool] = []
      var anchors: [Int] = []
      ids.reserveCapacity(section.entries.count)
      yOffs.reserveCapacity(section.entries.count)
      hs.reserveCapacity(section.entries.count)
      medias.reserveCapacity(section.entries.count)
      for (rIdx, entry) in section.entries.enumerated() {
        ids.append(entry.id)
        yOffs.append(entry.listYOffset)
        hs.append(entry.displayMeta.isVisualMedia ? 44 : 36)
        medias.append(entry.displayMeta.isVisualMedia)
        if entry.isListGeometryAnchor {
          anchors.append(rIdx)
        }
        lookup[entry.id] = (sIdx, rIdx)
      }
      builtSections.append(
        ListSectionGeometry(
          entryIDs: ids,
          yOffsets: yOffs,
          heights: hs,
          isVisualMedia: medias,
          anchorIndices: anchors,
          totalEntriesHeight: section.totalEntriesHeight
        )
      )
    }
    listSections = builtSections
    listIndexByID = lookup
  }

  private func nearestMountedAnchor(in sec: ListSectionGeometry, near targetRow: Int) -> (anchorRow: Int, cell: MountedCellInfo)? {
    var best: (anchorRow: Int, cell: MountedCellInfo)?
    var bestDist = Int.max
    for aIdx in sec.anchorIndices {
      if let cell = mountedCells[sec.entryIDs[aIdx]] {
        let dist = abs(aIdx - targetRow)
        if dist < bestDist {
          bestDist = dist
          best = (aIdx, cell)
          if dist == 0 { break }
        }
      }
    }
    return best
  }

  private func resolvedCellInfo(for id: UUID) -> MountedCellInfo? {
    if let direct = mountedCells[id] {
      return direct
    }
    guard isListLayoutActive,
          let loc = listIndexByID[id],
          listSections.indices.contains(loc.sectionIndex)
    else { return nil }
    let sec = listSections[loc.sectionIndex]
    guard let (anchorIdx, anchorCell) = nearestMountedAnchor(in: sec, near: loc.rowIndex) else {
      return nil
    }
    let minY = anchorCell.docRect.minY + (sec.yOffsets[loc.rowIndex] - sec.yOffsets[anchorIdx])
    let rect = CGRect(
      x: anchorCell.docRect.minX,
      y: minY,
      width: anchorCell.docRect.width,
      height: sec.heights[loc.rowIndex]
    )
    return MountedCellInfo(id: id, isVisualMedia: sec.isVisualMedia[loc.rowIndex], docRect: rect)
  }

  func unregisterMountedCell(id: UUID) {
    mountedCells.removeValue(forKey: id)
    if hoveredID == id {
      hoveredID = nil
    }
  }

  func syncValidFeedIDs(_ ids: Set<UUID>, resetGeometry: Bool) {
    validFeedIDs = ids
    if resetGeometry {
      mountedCells.removeAll(keepingCapacity: true)
    } else {
      mountedCells = mountedCells.filter { ids.contains($0.key) }
    }
    if let hoveredID, !ids.contains(hoveredID) {
      self.hoveredID = nil
    }
  }

  func resetMountedCells() {
    mountedCells.removeAll(keepingCapacity: true)
    if hoveredID != nil {
      hoveredID = nil
    }
  }

  func scheduleHoverRefresh() {
    DispatchQueue.main.async { [weak self] in
      guard let self, let window = self.feedScrollView?.window, window.isVisible else { return }
      self.updateHover(in: window)
    }
  }

  func register(_ view: NativeFileDragSourceNSView) {
    guard view.itemID != nil else { return }
    registeredViews.add(view)
  }

  func unregister(_ view: NativeFileDragSourceNSView) {
    registeredViews.remove(view)
    if let id = view.itemID, hoveredID == id {
      hoveredID = nil
    }
  }

  func windowRect(for id: UUID, in window: NSWindow?) -> CGRect? {
    if let cell = resolvedCellInfo(for: id),
       let sv = feedScrollView,
       sv.window === window,
       let docView = sv.documentView {
      let docRect = docView.isFlipped
        ? cell.docRect
        : CGRect(
            x: cell.docRect.minX,
            y: docView.bounds.maxY - cell.docRect.maxY,
            width: cell.docRect.width,
            height: cell.docRect.height
          )
      return docView.convert(docRect, to: nil)
    }
    for view in registeredViews.allObjects where view.window === window && view.itemID == id {
      let clipped = view.bounds.intersection(view.visibleRect)
      guard !clipped.isEmpty else { return nil }
      return view.convert(clipped, to: nil)
    }
    return nil
  }

  func cellHit(atWindowPoint pt: NSPoint, in window: NSWindow?) -> CellHitResult? {
    guard let window,
          let sv = feedScrollView,
          sv.window === window,
          !sv.isHiddenOrHasHiddenAncestor,
          let docView = sv.documentView
    else { return nil }

    let clipView = sv.contentView
    let clipPt = clipView.convert(pt, from: nil)
    let clipBounds = clipView.bounds
    guard clipBounds.contains(clipPt) else { return nil }

    // 向下滚动后置顶日期栏（28pt 高）悬在视口顶端，避开它以免点穿或悬停到底下行。
    let scrolledPastTop: Bool = clipView.isFlipped
      ? (clipBounds.minY > 4)
      : (docView.bounds.maxY - clipBounds.maxY > 4)
    if scrolledPastTop {
      let distanceFromTop = clipView.isFlipped ? (clipPt.y - clipBounds.minY) : (clipBounds.maxY - clipPt.y)
      if distanceFromTop < 32 {
        return nil
      }
    }

    let rawDocPt = docView.convert(pt, from: nil)
    let docPt = docView.isFlipped
      ? rawDocPt
      : CGPoint(x: rawDocPt.x, y: docView.bounds.maxY - rawDocPt.y)
    let checkValid = !validFeedIDs.isEmpty
    for info in mountedCells.values where (!checkValid || validFeedIDs.contains(info.id)) && info.docRect.contains(docPt) {
      return CellHitResult(
        id: info.id,
        localPoint: CGPoint(x: docPt.x - info.docRect.minX, y: docPt.y - info.docRect.minY),
        cellSize: info.docRect.size,
        isVisualMedia: info.isVisualMedia
      )
    }

    if isListLayoutActive {
      for sec in listSections {
        var firstMountedAnchor: (idx: Int, cell: MountedCellInfo)?
        for aIdx in sec.anchorIndices {
          if let c = mountedCells[sec.entryIDs[aIdx]] {
            firstMountedAnchor = (aIdx, c)
            break
          }
        }
        guard let (aIdx, aCell) = firstMountedAnchor else { continue }
        guard docPt.x >= aCell.docRect.minX && docPt.x <= aCell.docRect.maxX else { continue }
        let secStartY = aCell.docRect.minY - sec.yOffsets[aIdx]
        let relY = docPt.y - secStartY
        guard relY >= 0 && relY <= sec.totalEntriesHeight else { continue }

        var lo = 0
        var hi = sec.yOffsets.count - 1
        var candidate = 0
        while lo <= hi {
          let mid = (lo + hi) >> 1
          if sec.yOffsets[mid] <= relY {
            candidate = mid
            lo = mid + 1
          } else {
            hi = mid - 1
          }
        }
        let rowStartY = secStartY + sec.yOffsets[candidate]
        let rowHeight = sec.heights[candidate]
        if docPt.y >= rowStartY && docPt.y <= rowStartY + rowHeight {
          return CellHitResult(
            id: sec.entryIDs[candidate],
            localPoint: CGPoint(x: docPt.x - aCell.docRect.minX, y: docPt.y - rowStartY),
            cellSize: CGSize(width: aCell.docRect.width, height: rowHeight),
            isVisualMedia: sec.isVisualMedia[candidate]
          )
        }
      }
    }
    return nil
  }

  func handleScrollWheel(in window: NSWindow?) {
    isScrolling = true
    TooltipController.shared.hide()
    if hoveredID != nil {
      hoveredID = nil
    }
    scrollSettleWorkItem?.cancel()
    let work = DispatchWorkItem { [weak self, weak window] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.isScrolling = false
        self.updateHover(in: window)
      }
    }
    scrollSettleWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.scrollSettleDelay, execute: work)
  }

  func updateHover(at windowPoint: NSPoint? = nil, in window: NSWindow?) {
    guard !isScrolling, !isSuppressed, let window, window.isVisible else {
      if hoveredID != nil { hoveredID = nil }
      if sidebarHover.hoveredSidebarKey != nil { sidebarHover.hoveredSidebarKey = nil }
      return
    }
    let pt = windowPoint ?? window.mouseLocationOutsideOfEventStream
    var panelTopLeftPt: CGPoint?
    if let contentView = window.contentView {
      let contentPoint = contentView.convert(pt, from: nil)
      guard contentView.bounds.contains(contentPoint) else {
        if hoveredID != nil { hoveredID = nil }
        if sidebarHover.hoveredSidebarKey != nil { sidebarHover.hoveredSidebarKey = nil }
        return
      }
      let topY = contentView.isFlipped ? contentPoint.y : (contentView.bounds.height - contentPoint.y)
      panelTopLeftPt = CGPoint(x: contentPoint.x, y: topY)
    }

    var matchedSidebar: String?
    if let pPt = panelTopLeftPt, pPt.x < 190, !sidebarRects.isEmpty {
      for (key, rect) in sidebarRects where rect.contains(pPt) {
        matchedSidebar = key
        break
      }
    }
    if sidebarHover.hoveredSidebarKey != matchedSidebar {
      sidebarHover.hoveredSidebarKey = matchedSidebar
    }

    var matchedID: UUID?
    if matchedSidebar == nil {
      if !mountedCells.isEmpty, feedScrollView?.window === window {
        matchedID = cellHit(atWindowPoint: pt, in: window)?.id
      } else {
        for view in registeredViews.allObjects {
          guard view.window === window,
                !view.isHiddenOrHasHiddenAncestor,
                let itemID = view.itemID
          else { continue }
          let clipped = view.bounds.intersection(view.visibleRect)
          guard !clipped.isEmpty else { continue }
          let local = view.convert(pt, from: nil)
          if clipped.contains(local) {
            matchedID = itemID
            break
          }
        }
      }
    }

    if hoveredID != matchedID {
      hoveredID = matchedID
    }
  }

  func clearHover() {
    scrollSettleWorkItem?.cancel()
    scrollSettleWorkItem = nil
    isScrolling = false
    if hoveredID != nil {
      hoveredID = nil
    }
    if sidebarHover.hoveredSidebarKey != nil {
      sidebarHover.hoveredSidebarKey = nil
    }
  }

  /// 键盘方向键/快捷键循环切焦点时直接按需滚动底层 NSScrollView：已在视口内时 0 开销直接返回。
  func scrollItemIntoView(id: UUID, index: Int?, totalCount: Int) {
    guard let sv = feedScrollView, let docView = sv.documentView else { return }
    let clipView = sv.contentView
    let clipBounds = clipView.bounds
    let docHeight = docView.frame.height
    guard docHeight > clipBounds.height, clipBounds.height > 100 else { return }

    let topMargin: CGFloat = 42
    let bottomMargin: CGFloat = 42
    let maxScrollY = max(0, docHeight - clipBounds.height)

    if let mounted = resolvedCellInfo(for: id) {
      let rect = mounted.docRect
      let visibleTop = clipBounds.minY + topMargin
      let visibleBottom = clipBounds.maxY - bottomMargin
      if rect.minY >= visibleTop && rect.maxY <= visibleBottom {
        return
      }
      var nextY = clipBounds.minY
      if rect.minY < visibleTop {
        nextY = max(0, rect.minY - topMargin)
      } else if rect.maxY > visibleBottom {
        nextY = min(maxScrollY, rect.maxY - (clipBounds.height - bottomMargin))
      }
      if abs(nextY - clipBounds.minY) > 0.5 {
        clipView.scroll(to: NSPoint(x: 0, y: nextY))
        sv.reflectScrolledClipView(clipView)
      }
      return
    }

    guard let index, totalCount > 0 else { return }
    let targetY: CGFloat
    if index == 0 {
      targetY = 0
    } else if index >= totalCount - 1 {
      targetY = maxScrollY
    } else {
      let estimatedRowY = topMargin + (CGFloat(index) / CGFloat(totalCount)) * max(1, docHeight - topMargin - bottomMargin)
      if estimatedRowY >= clipBounds.minY + topMargin && estimatedRowY + 38 <= clipBounds.maxY - bottomMargin {
        return
      }
      if estimatedRowY < clipBounds.minY + topMargin {
        targetY = max(0, estimatedRowY - topMargin)
      } else {
        targetY = min(maxScrollY, estimatedRowY + 44 - (clipBounds.height - bottomMargin))
      }
    }
    if abs(targetY - clipBounds.minY) > 0.5 {
      clipView.scroll(to: NSPoint(x: 0, y: targetY))
      sv.reflectScrolledClipView(clipView)
    }
  }
}

// ============================================================
// MARK: - Single Feed-Level Interaction & Drag Overlay NSView
// ============================================================

struct ClipFeedInteractionOverlayView: NSViewRepresentable, Equatable {
  let viewModel: ClipboardPanelViewModel
  let pointerTracker: ClipPanelPointerTracker

  static func == (lhs: ClipFeedInteractionOverlayView, rhs: ClipFeedInteractionOverlayView) -> Bool {
    lhs.viewModel === rhs.viewModel && lhs.pointerTracker === rhs.pointerTracker
  }

  func makeNSView(context _: Context) -> ClipFeedInteractionOverlayNSView {
    let view = ClipFeedInteractionOverlayNSView()
    view.configure(viewModel: viewModel, pointerTracker: pointerTracker)
    return view
  }

  func updateNSView(_ nsView: ClipFeedInteractionOverlayNSView, context _: Context) {
    nsView.configure(viewModel: viewModel, pointerTracker: pointerTracker)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView _: ClipFeedInteractionOverlayNSView, context _: Context) -> CGSize? {
    CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
  }
}

final class ClipFeedInteractionOverlayNSView: NativeFileDragSourceNSView {
  private weak var viewModel: ClipboardPanelViewModel?
  private var activeHitID: UUID?
  private var overlayCancellables: Set<AnyCancellable> = []
  private weak var observedClipView: NSClipView?
  private var clipBoundsObserver: NSObjectProtocol?
  private let focusClipLayer = CALayer()
  private let focusRingLayer = CALayer()

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setupFocusLayers()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) { fatalError() }

  deinit {
    if let clipBoundsObserver {
      NotificationCenter.default.removeObserver(clipBoundsObserver)
    }
  }

  private func setupFocusLayers() {
    wantsLayer = true
    focusClipLayer.masksToBounds = true
    focusRingLayer.cornerRadius = 9
    focusRingLayer.cornerCurve = .continuous
    focusRingLayer.borderWidth = 1.25
    focusRingLayer.isHidden = true
    focusClipLayer.addSublayer(focusRingLayer)
    layer?.addSublayer(focusClipLayer)
  }

  func configure(viewModel: ClipboardPanelViewModel, pointerTracker: ClipPanelPointerTracker) {
    let needsBind = (self.viewModel !== viewModel) || (self.pointerTracker !== pointerTracker)
    self.viewModel = viewModel
    self.pointerTracker = pointerTracker
    self.onDragWillBegin = { ClipboardPanelController.shared.beginExternalDrag() }
    self.onDragDidEnd = { succeeded, _ in
      ClipboardPanelController.shared.endExternalDrag(succeeded: succeeded)
    }
    if needsBind {
      overlayCancellables.removeAll()
      pointerTracker.focusState.$focusedID
        .sink { [weak self] _ in
          DispatchQueue.main.async { self?.syncFocusHighlightLayer() }
        }
        .store(in: &overlayCancellables)
      viewModel.$layout
        .sink { [weak self] _ in
          DispatchQueue.main.async { self?.syncFocusHighlightLayer() }
        }
        .store(in: &overlayCancellables)
      viewModel.$selectedIDs
        .sink { [weak self] _ in
          DispatchQueue.main.async { self?.syncFocusHighlightLayer() }
        }
        .store(in: &overlayCancellables)
    }
    resolveScrollViewIfNeeded()
    syncFocusHighlightLayer()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    syncFocusHighlightLayer()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      resolveScrollViewIfNeeded()
      syncFocusHighlightLayer()
      DispatchQueue.main.async { [weak self] in
        _ = self?.resolveScrollViewIfNeeded()
        self?.syncFocusHighlightLayer()
      }
    }
  }

  override func layout() {
    super.layout()
    _ = resolveScrollViewIfNeeded()
    syncFocusHighlightLayer()
  }

  private func attachClipBoundsObserver(to clipView: NSClipView) {
    guard observedClipView !== clipView else { return }
    if let clipBoundsObserver {
      NotificationCenter.default.removeObserver(clipBoundsObserver)
    }
    observedClipView = clipView
    clipView.postsBoundsChangedNotifications = true
    clipBoundsObserver = NotificationCenter.default.addObserver(
      forName: NSView.boundsDidChangeNotification,
      object: clipView,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.syncFocusHighlightLayer()
      }
    }
  }

  func syncFocusHighlightLayer() {
    if layer != nil, focusClipLayer.superlayer == nil {
      layer?.addSublayer(focusClipLayer)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }

    guard let window,
          let vm = viewModel,
          vm.layout == .list,
          let tracker = pointerTracker,
          let focusedID = tracker.focusedID,
          !vm.selectedIDs.contains(focusedID),
          let sv = tracker.feedScrollView,
          let winRect = tracker.windowRect(for: focusedID, in: window)
    else {
      focusRingLayer.isHidden = true
      return
    }

    let topClip: CGFloat = sv.contentView.bounds.minY > 4 ? 40 : 0
    focusClipLayer.frame = CGRect(
      x: 0,
      y: topClip,
      width: bounds.width,
      height: max(0, bounds.height - topClip)
    )

    let localRect = convert(winRect, from: nil)
    let shiftedRect = CGRect(
      x: localRect.minX,
      y: localRect.minY - topClip,
      width: localRect.width,
      height: localRect.height
    )
    guard shiftedRect.maxY > 0 && shiftedRect.minY < focusClipLayer.bounds.height else {
      focusRingLayer.isHidden = true
      return
    }

    effectiveAppearance.performAsCurrentDrawingAppearance {
      focusRingLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.11).cgColor
      focusRingLayer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.78).cgColor
    }
    focusRingLayer.frame = shiftedRect
    focusRingLayer.isHidden = false
  }

  @discardableResult
  private func resolveScrollViewIfNeeded() -> NSScrollView? {
    let myWinRect = bounds.isEmpty ? .zero : convert(bounds, to: nil)
    let myMidPoint = CGPoint(x: myWinRect.midX, y: myWinRect.midY)
    if let existing = pointerTracker?.feedScrollView,
       existing.window === window,
       existing.window != nil,
       existing.frame.width > 220,
       myWinRect.isEmpty || existing.convert(existing.bounds, to: nil).contains(myMidPoint) {
      attachClipBoundsObserver(to: existing.contentView)
      return existing
    }
    guard let searchRoot = window?.contentView ?? superview?.superview ?? superview else { return nil }
    var candidates: [NSScrollView] = []
    Self.collectScrollViews(in: searchRoot, into: &candidates)
    let matched: NSScrollView?
    if !myWinRect.isEmpty {
      matched = candidates
        .filter { $0.convert($0.bounds, to: nil).contains(myMidPoint) }
        .max(by: { $0.frame.width < $1.frame.width })
        ?? candidates
          .filter { $0.convert($0.bounds, to: nil).intersects(myWinRect) }
          .max(by: { $0.frame.width < $1.frame.width })
        ?? candidates.max(by: { $0.frame.width < $1.frame.width })
    } else {
      matched = candidates.max(by: { $0.frame.width < $1.frame.width })
    }
    if let matched {
      pointerTracker?.feedScrollView = matched
      attachClipBoundsObserver(to: matched.contentView)
    }
    return matched
  }

  private static func collectScrollViews(in root: NSView, into out: inout [NSScrollView]) {
    if let sv = root as? NSScrollView {
      out.append(sv)
    }
    for sub in root.subviews {
      collectScrollViews(in: sub, into: &out)
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let window, let viewModel, let pointerTracker else { return nil }
    _ = resolveScrollViewIfNeeded()
    let local = convert(point, from: superview)
    guard bounds.contains(local) else { return nil }
    let winPt = convert(local, to: nil)

    // 留出可见垂直滚动条轨道给 NSScrollView，确保用户可拖拽滚动条滑块。
    if let sv = pointerTracker.feedScrollView,
       let scroller = sv.verticalScroller,
       !scroller.isHidden,
       scroller.alphaValue > 0.01 {
      let scrollerLocal = scroller.convert(winPt, from: nil)
      if scroller.bounds.contains(scrollerLocal), sv.scrollerStyle == .legacy || scroller.knobProportion > 0 {
        if scroller.testPart(winPt) != .noPart {
          return nil
        }
      }
    }

    guard let hit = pointerTracker.cellHit(atWindowPoint: winPt, in: window),
          viewModel.item(for: hit.id) != nil
    else { return nil }

    if let event = NSApp.currentEvent,
       event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
      return self
    }

      if let event = NSApp.currentEvent,
         event.type == .leftMouseDown,
         !pointerTracker.isScrolling,
         !pointerTracker.isSuppressed,
         pointerTracker.hoveredID != hit.id {
        pointerTracker.updateHover(at: winPt, in: window)
      }

      let isHovered = (pointerTracker.hoveredID == hit.id)
    let isSelected = viewModel.selectedIDs.contains(hit.id)
    let isSelectionActive = viewModel.isSelectionActive
    let showsCheckbox = isSelected || isSelectionActive || isHovered
    let showsActionButtons = isHovered && !isSelectionActive
    let cellBounds = CGRect(origin: .zero, size: hit.cellSize)

    let excluded: [CGRect]
    switch viewModel.layout {
    case .list:
      excluded = ClipRowView.excludedInteractiveRects(
        in: cellBounds,
        showsCheckbox: showsCheckbox,
        showsActionButtons: showsActionButtons
      )
    case .grid:
      excluded = ClipCardView.excludedInteractiveRects(
        in: cellBounds,
        showsCheckbox: showsCheckbox,
        showsActionButtons: showsActionButtons,
        hasMediaButton: hit.isVisualMedia
      )
    }

    if excluded.contains(where: { $0.contains(hit.localPoint) }) {
      return nil
    }
    return self
  }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) {
      super.mouseDown(with: event)
      return
    }
    _ = resolveScrollViewIfNeeded()
    let hitID = pointerTracker?.cellHit(atWindowPoint: event.locationInWindow, in: window)?.id
    activeHitID = hitID
    payloadProvider = { [weak self] in
      guard let self,
            let vm = self.viewModel,
            let id = self.activeHitID,
            let item = vm.item(for: id)
      else { return .text("", previewTitle: "") }
      return vm.actionSink.dragPayload(item: item)
    }
    onTap = { [weak self] modifiers, clickCount in
      guard let self,
            let vm = self.viewModel,
            let id = self.activeHitID,
            let item = vm.item(for: id)
      else { return }
      vm.actionSink.primaryTap(item: item, modifiers: modifiers, clickCount: clickCount)
    }
    super.mouseDown(with: event)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    _ = resolveScrollViewIfNeeded()
    if let vm = viewModel,
       let hit = pointerTracker?.cellHit(atWindowPoint: event.locationInWindow, in: window),
       let item = vm.item(for: hit.id) {
      return ClipItemContextMenu.makeMenu(for: item, viewModel: vm)
    }
    return super.menu(for: event)
  }

  override func scrollWheel(with event: NSEvent) {
    if let sv = resolveScrollViewIfNeeded() {
      sv.scrollWheel(with: event)
    } else {
      super.scrollWheel(with: event)
    }
  }
}
