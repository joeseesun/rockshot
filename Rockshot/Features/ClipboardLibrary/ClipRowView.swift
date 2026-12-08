//
//  ClipRowView.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem、ClipDisplayMeta、ClipPanelPointerTracker、ClipItemActionSink；
//           ClipCardView 的共享零件（ClipCardActions、ClipCellActionTarget、ClipSelectionCheckbox、ClipHoverButton、
//           ClipKindBadge、ClipTagChips、ClipAppIcon、ClipImageThumbnail、ClipShortcutHint、ClipReuseCountBadge、ClipSecretWarningBadge）；
//           NativeFileDragSourceView；ClipboardPanelController
//  [OUTPUT]: ClipRowView（Equatable 剪贴板列表行视图）、ClipCellGeometryTracker、ClipItemActionSink、ClipCardActions、ClipCellActionTarget
//  [POS]: 剪贴板列表行展示层。锁死行高（文本/颜色/文件 36pt，视觉媒体 44pt），常规行采用单叶子节点 Canvas 零子视图布局直绘，
//         由窗口级 ClipPanelPointerTracker 与列表级 ClipFeedInteractionOverlayView 统一协调悬停、点击、拖拽与按需右键菜单；
//         未悬停行零隐藏按钮子树、零 NSView、零 NSTrackingArea，仅在当前悬停行按需叠放复选框与动作按钮（放入中转架/复制/收藏/删除），
//         实现 100% 零悬停几何抖动与零滚动双白条残留。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

struct ClipRowView: View, Equatable {
  private static let bodyFont = Font.system(size: 13.5)
  private static let monoFont = Font.system(size: 13.5, design: .monospaced)
  private static let timeFont = Font.system(size: 11.5).monospacedDigit()
  private static let copiedFont = Font.system(size: 11.5, weight: .semibold)

  let item: ClipFeedItem
  let meta: ClipDisplayMeta
  let isFocused: Bool
  let isHovered: Bool
  let isSelected: Bool
  let isSelectionActive: Bool
  let isJustCopied: Bool
  let shortcutIndex: Int?
  let tracksGeometry: Bool
  let actionSink: ClipItemActionSink
  weak var pointerTracker: ClipPanelPointerTracker?

  static func == (lhs: ClipRowView, rhs: ClipRowView) -> Bool {
    lhs.item == rhs.item
      && lhs.meta == rhs.meta
      && lhs.isFocused == rhs.isFocused
      && lhs.isHovered == rhs.isHovered
      && lhs.isSelected == rhs.isSelected
      && lhs.isSelectionActive == rhs.isSelectionActive
      && lhs.isJustCopied == rhs.isJustCopied
      && lhs.shortcutIndex == rhs.shortcutIndex
      && lhs.tracksGeometry == rhs.tracksGeometry
  }

  private var rowHeight: CGFloat {
    meta.isVisualMedia ? 44 : 36
  }

  private var showsCheckbox: Bool {
    isSelected || isSelectionActive || isHovered
  }

  private var showsActionButtons: Bool {
    isHovered && !isSelectionActive
  }

  var body: some View {
    ZStack(alignment: .leading) {
      rowSurface
        .background {
          if tracksGeometry {
            ClipCellGeometryTracker(id: item.id, isVisualMedia: meta.isVisualMedia, tracker: pointerTracker)
          }
        }

      if showsCheckbox {
        ClipSelectionCheckbox(isSelected: isSelected) { extend in
          actionSink.toggleSelect(item: item, extend: extend)
        }
        .padding(.leading, 10)
      }

      if showsActionButtons {
        HStack(spacing: 0) {
          Spacer(minLength: 0)
          actionButtons
        }
        .padding(.trailing, 10)
      }
    }
    .frame(height: rowHeight)
  }

  private var isHighlighted: Bool {
    isSelected || isFocused || isHovered
  }

  private var canUseCanvasSurface: Bool {
    !meta.isVisualMedia && item.tags.isEmpty && !(isHovered && meta.hasHighRiskSecret)
  }

  @ViewBuilder
  private var rowSurface: some View {
    if canUseCanvasSurface {
      fastCanvasRowSurface
    } else {
      richRowSurface
    }
  }

  /// 单叶子节点 Canvas 列表行表面：消除每行 20+ 个 HStack/Text/Image/Spacer 布局节点，滚动实例化 O(1) 定高返回。
  private var fastCanvasRowSurface: some View {
    Canvas(rendersAsynchronously: false) { context, size in
      let midY = size.height * 0.5

      if isHighlighted {
        let rect = CGRect(origin: .zero, size: size)
        let bgPath = Path(roundedRect: rect, cornerRadius: 9, style: .continuous)
        context.fill(bgPath, with: .color(rowBackgroundColor))
        let lineW: CGFloat = (isFocused || isSelected) ? 1.25 : 0.5
        let borderPath = Path(roundedRect: rect.insetBy(dx: lineW * 0.5, dy: lineW * 0.5), cornerRadius: 9, style: .continuous)
        context.stroke(borderPath, with: .color(rowBorderColor), lineWidth: lineW)
      }

      if !showsCheckbox {
        let badge = ClipThumbnailCache.shared.kindBadge(iconName: meta.iconName, nsTint: meta.badgeNSTint, size: 22)
        context.draw(Image(nsImage: badge), in: CGRect(x: 10, y: midY - 11, width: 22, height: 22))
      }

      var rightX = size.width - (shortcutIndex == nil ? 48 : 10)
      if let shortcutIndex {
        if !showsActionButtons {
          let pillRect = CGRect(x: rightX - 28, y: midY - 9, width: 28, height: 18)
          context.fill(Path(roundedRect: pillRect, cornerRadius: 5, style: .continuous), with: .color(Color.primary.opacity(0.06)))
          let hint = context.resolve(
            Text("⌘\(shortcutIndex)")
              .font(.system(size: 10.5, weight: .medium, design: .rounded))
              .foregroundColor(.secondary)
          )
          context.draw(hint, at: CGPoint(x: pillRect.midX, y: midY), anchor: .center)
        }
        rightX -= 38
      }

      if isJustCopied {
        let copiedText = context.resolve(
          Text("✓ \(L10n.ClipboardLibrary.copied)")
            .font(Self.copiedFont)
            .foregroundColor(.green)
        )
        let copiedSize = copiedText.measure(in: CGSize(width: 96, height: 18))
        let pillW = copiedSize.width + 12
        let trailingAnchor = showsActionButtons ? (size.width - 114) : rightX
        let pillRect = CGRect(x: trailingAnchor - pillW, y: midY - 9, width: pillW, height: 18)
        context.fill(Path(roundedRect: pillRect, cornerRadius: 9, style: .continuous), with: .color(Color.green.opacity(0.14)))
        context.draw(copiedText, at: CGPoint(x: pillRect.midX, y: midY), anchor: .center)
        rightX = min(rightX, pillRect.minX - 8)
      } else if !showsActionButtons {
        let timeStr = meta.isOlderThanOneMinuteAtIndex
          ? meta.clockTimeText
          : ClipVisualStyle.fastTimeLabel(for: item.date, preformattedClock: meta.clockTimeText)
        let timeText = context.resolve(
          Text(timeStr)
            .font(Self.timeFont)
            .foregroundColor(.secondary)
        )
        context.draw(timeText, at: CGPoint(x: rightX, y: midY), anchor: .trailing)
        rightX -= 74
      } else {
        rightX = min(rightX, size.width - 114)
      }

      if let appIcon = ClipThumbnailCache.shared.smallAppIcon(bundleID: item.sourceAppBundleID) {
        context.draw(Image(nsImage: appIcon), in: CGRect(x: rightX - 14, y: midY - 7, width: 14, height: 14))
        rightX -= 24
      }

      if case .clip(let record) = item, record.useCount > 0 {
        let countResolved = context.resolve(
          Text("×\(record.useCount + 1)")
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundColor(.secondary)
        )
        let countSize = countResolved.measure(in: size)
        let pillW = countSize.width + 10
        let pillRect = CGRect(x: rightX - pillW, y: midY - 8, width: pillW, height: 16)
        context.fill(Path(roundedRect: pillRect, cornerRadius: 8, style: .continuous), with: .color(Color.primary.opacity(0.07)))
        context.draw(countResolved, at: CGPoint(x: pillRect.midX, y: midY), anchor: .center)
        rightX -= (pillW + 10)
      }

      if item.isFavorite {
        let star = context.resolve(
          Text(Image(systemName: "star.fill"))
            .font(.system(size: 11.5))
            .foregroundColor(.yellow)
        )
        context.draw(star, at: CGPoint(x: rightX - 6, y: midY), anchor: .center)
        rightX -= 22
      }

      if meta.hasHighRiskSecret, let secretIcon = ClipThumbnailCache.shared.cachedSecretWarningIcon() {
        let iconW = max(12, min(15, secretIcon.size.width))
        let iconH = max(10, min(13, secretIcon.size.height))
        context.draw(Image(nsImage: secretIcon), in: CGRect(x: rightX - iconW, y: midY - iconH * 0.5, width: iconW, height: iconH))
        rightX -= (iconW + 10)
      }

      var leftX: CGFloat = 42
      if case .clip(let record) = item, record.kind == .color {
        let swatchRect = CGRect(x: leftX, y: midY - 8, width: 16, height: 16)
        let swatchPath = Path(roundedRect: swatchRect, cornerRadius: 4, style: .continuous)
        context.fill(swatchPath, with: .color(meta.parsedColor?.swiftUIColor ?? .clear))
        context.stroke(swatchPath, with: .color(Color.primary.opacity(0.12)), lineWidth: 0.5)
        leftX += 24
      }

      let availWidth = rightX - leftX - 6
      if availWidth > 4 {
        var textCtx = context
        textCtx.clip(to: Path(CGRect(x: leftX, y: 0, width: availWidth, height: size.height)))
        let titleResolved = textCtx.resolve(
          Text(meta.singleLineTitle)
            .font(meta.isMonospacedText ? Self.monoFont : Self.bodyFont)
            .foregroundColor(meta.isWhitespaceOnly ? .secondary : .primary)
        )
        textCtx.draw(titleResolved, at: CGPoint(x: leftX, y: midY), anchor: .leading)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: rowHeight)
  }

  private var richRowSurface: some View {
    HStack(spacing: 10) {
      ClipKindBadge(
        item: item,
        iconName: meta.iconName,
        precomputedTint: meta.badgeTint,
        precomputedNSTint: meta.badgeNSTint,
        size: 22
      )
      .opacity(showsCheckbox ? 0 : 1)
      rowContent
      Spacer(minLength: 6)
      if !item.tags.isEmpty {
        ClipTagChips(tags: item.tags, limit: 3)
      }
      if meta.hasHighRiskSecret {
        ClipSecretWarningBadge(isRowHovered: isHovered)
      }
      if item.isFavorite {
        Image(systemName: "star.fill").font(.system(size: 11.5)).foregroundStyle(.yellow)
      }
      if case .clip(let record) = item, record.useCount > 0 {
        ClipReuseCountBadge(totalCount: record.useCount + 1)
      }
      if item.sourceAppBundleID != nil {
        ClipAppIcon(bundleID: item.sourceAppBundleID)
      }
      if isJustCopied {
        Label(L10n.ClipboardLibrary.copied, systemImage: "checkmark")
          .font(Self.copiedFont)
          .foregroundStyle(.green)
          .padding(.horizontal, 6)
          .frame(height: 18)
          .background(Capsule(style: .continuous).fill(Color.green.opacity(0.14)))
          .padding(.trailing, showsActionButtons ? 74 : 0)
      } else {
        Text(
          meta.isOlderThanOneMinuteAtIndex
            ? meta.clockTimeText
            : ClipVisualStyle.fastTimeLabel(for: item.date, preformattedClock: meta.clockTimeText)
        )
        .font(Self.timeFont)
        .foregroundStyle(.secondary)
        .frame(width: 64, alignment: .trailing)
        .opacity(showsActionButtons ? 0 : 1)
      }
      if let shortcutIndex {
        ClipShortcutHint(index: shortcutIndex)
          .frame(width: 28)
          .opacity(showsActionButtons ? 0 : 1)
      }
    }
    .padding(.leading, 10)
    .padding(.trailing, shortcutIndex == nil ? 48 : 10)
    .frame(maxWidth: .infinity)
    .frame(height: rowHeight)
    .background {
      if isHighlighted {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(rowBackgroundColor)
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(rowBorderColor, lineWidth: isFocused || isSelected ? 1.25 : 0.5)
          )
      }
    }
  }

  private var rowBackgroundColor: Color {
    if isSelected { return Color.accentColor.opacity(0.18) }
    if isFocused { return Color.accentColor.opacity(0.11) }
    return isHovered ? Color(nsColor: .controlBackgroundColor).opacity(0.84) : Color.clear
  }

  private var rowBorderColor: Color {
    if isSelected || isFocused { return Color.accentColor.opacity(0.78) }
    return isHovered ? Color.primary.opacity(0.11) : Color.clear
  }

  private var actionButtons: some View {
    HStack(spacing: 2) {
      ClipHoverButton(symbol: "tray.and.arrow.down", help: L10n.ClipboardLibrary.dropShelfAdd) {
        actionSink.stashToShelf(item: item)
      }
      ClipHoverButton(symbol: "doc.on.doc", help: L10n.ClipboardLibrary.copy) {
        actionSink.copy(item: item)
      }
      ClipHoverButton(
        symbol: item.isFavorite ? "star.fill" : "star",
        help: item.isFavorite ? L10n.ClipboardLibrary.unfavorite : L10n.ClipboardLibrary.favorite,
        tint: item.isFavorite ? .yellow : nil,
        hoverTint: .yellow
      ) {
        actionSink.favorite(item: item)
      }
      ClipHoverButton(
        symbol: "trash",
        help: L10n.ClipboardLibrary.delete,
        hoverTint: .red
      ) {
        actionSink.delete(item: item)
      }
    }
  }

  @ViewBuilder
  private var rowContent: some View {
    if meta.isVisualMedia {
      imageRowContent
    } else if case .clip(let record) = item, record.kind == .color {
      HStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 4)
          .fill(meta.parsedColor?.swiftUIColor ?? Color.clear)
          .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
          .frame(width: 16, height: 16)
        Text(meta.singleLineTitle)
          .font(Self.monoFont)
          .lineLimit(1)
      }
    } else {
      Text(meta.singleLineTitle)
        .font(meta.isMonospacedText ? Self.monoFont : Self.bodyFont)
        .foregroundStyle(meta.isWhitespaceOnly ? .secondary : .primary)
        .lineLimit(1)
    }
  }

  private var imageRowContent: some View {
    HStack(spacing: 8) {
      ClipImageThumbnail(item: item, cornerRadius: 5, inset: 2, isVideoFlag: meta.isVideo, fallbackIconName: meta.iconName)
        .frame(width: 52, height: 32)
      VStack(alignment: .leading, spacing: 1) {
        Text(meta.singleLineTitle).font(Self.bodyFont).lineLimit(1)
        Text(ClipVisualStyle.mediaCaption(of: item, isVideoFlag: meta.isVideo, precomputedImageCaption: meta.staticMediaCaption))
          .font(Self.timeFont)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
  }

  static func excludedInteractiveRects(
    in bounds: CGRect,
    showsCheckbox: Bool,
    showsActionButtons: Bool
  ) -> [CGRect] {
    var rects: [CGRect] = []
    if showsCheckbox {
      rects.append(CGRect(x: 4, y: 0, width: 32, height: bounds.height))
    }
    if showsActionButtons {
      rects.append(CGRect(x: max(0, bounds.width - 116), y: 0, width: 112, height: bounds.height))
    }
    return rects
  }
}

// ============================================================
// MARK: - Zero-NSView Cell Geometry Reporter
// ============================================================

struct ClipCellGeometryTracker: View {
  let id: UUID
  let isVisualMedia: Bool
  let tracker: ClipPanelPointerTracker?

  var body: some View {
    if let tracker {
      if #available(macOS 15.0, *) {
        Color.clear
          .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(ClipPanelCoordinateSpace.feedDocument))
          } action: { rect in
            _ = tracker.recordMountedCell(id: id, isVisualMedia: isVisualMedia, docRect: rect)
          }
          .onDisappear { tracker.unregisterMountedCell(id: id) }
      } else {
        GeometryReader { proxy in
          let rect = proxy.frame(in: .named(ClipPanelCoordinateSpace.feedDocument))
          let _ = tracker.recordMountedCell(id: id, isVisualMedia: isVisualMedia, docRect: rect)
          Color.clear
            .onChange(of: rect) { next in
              _ = tracker.recordMountedCell(id: id, isVisualMedia: isVisualMedia, docRect: next)
            }
            .onDisappear { tracker.unregisterMountedCell(id: id) }
        }
      }
    }
  }
}

// ============================================================
// MARK: - Shared Reference Action Sink (Zero Closure Churn)
// ============================================================

@MainActor
final class ClipItemActionSink {
  private weak var viewModel: ClipboardPanelViewModel?

  init(viewModel: ClipboardPanelViewModel) {
    self.viewModel = viewModel
  }

  func primaryTap(item: ClipFeedItem, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
    guard let viewModel else { return }
    if clickCount == 2, modifiers.isEmpty, !viewModel.isSelectionActive {
      viewModel.activate(item)
    } else {
      viewModel.click(item, modifiers: modifiers)
    }
  }

  func toggleSelect(item: ClipFeedItem, extend: Bool) {
    viewModel?.toggleSelection(item, extend: extend)
  }

  func stashToShelf(item: ClipFeedItem) {
    _ = viewModel?.addToDropShelf(item)
  }

  func copy(item: ClipFeedItem) {
    viewModel?.copy(item)
  }

  func favorite(item: ClipFeedItem) {
    viewModel?.toggleFavorite(item)
  }

  func delete(item: ClipFeedItem) {
    viewModel?.requestDelete(item)
  }

  func enlarge(item: ClipFeedItem) {
    guard let viewModel else { return }
    if ClipVisualStyle.isVideo(item) {
      viewModel.focusedID = item.id
      viewModel.previewItem = (viewModel.previewItem?.id == item.id) ? nil : item
    } else {
      viewModel.openLightbox(item)
    }
  }

  func dragPayload(item: ClipFeedItem) -> NativeDragPayload {
    viewModel?.dragPayload(startingFrom: item) ?? .text("", previewTitle: "")
  }

  func contextMenu(item: ClipFeedItem) -> NSMenu? {
    guard let viewModel else { return nil }
    return ClipItemContextMenu.makeMenu(for: item, viewModel: viewModel)
  }
}

/// 卡片与列表行共用的自定义动作结构体（保留给单测直接注入回调）。
struct ClipCardActions {
  let primaryTap: (_ modifiers: NSEvent.ModifierFlags, _ clickCount: Int) -> Void
  let toggleSelect: (_ extend: Bool) -> Void
  var stashToShelf: () -> Void = {}
  let copy: () -> Void
  let favorite: () -> Void
  let delete: () -> Void
  let enlarge: () -> Void
  var dragPayload: () -> NativeDragPayload = { .text("", previewTitle: "") }
}

@MainActor
enum ClipCellActionTarget {
  case sink(ClipItemActionSink)
  case custom(ClipCardActions)

  var usesSharedFeedOverlay: Bool {
    if case .sink = self { return true }
    return false
  }

  func primaryTap(item: ClipFeedItem, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
    switch self {
    case .sink(let sink): sink.primaryTap(item: item, modifiers: modifiers, clickCount: clickCount)
    case .custom(let actions): actions.primaryTap(modifiers, clickCount)
    }
  }

  func toggleSelect(item: ClipFeedItem, extend: Bool) {
    switch self {
    case .sink(let sink): sink.toggleSelect(item: item, extend: extend)
    case .custom(let actions): actions.toggleSelect(extend)
    }
  }

  func stashToShelf(item: ClipFeedItem) {
    switch self {
    case .sink(let sink): sink.stashToShelf(item: item)
    case .custom(let actions): actions.stashToShelf()
    }
  }

  func copy(item: ClipFeedItem) {
    switch self {
    case .sink(let sink): sink.copy(item: item)
    case .custom(let actions): actions.copy()
    }
  }

  func favorite(item: ClipFeedItem) {
    switch self {
    case .sink(let sink): sink.favorite(item: item)
    case .custom(let actions): actions.favorite()
    }
  }

  func delete(item: ClipFeedItem) {
    switch self {
    case .sink(let sink): sink.delete(item: item)
    case .custom(let actions): actions.delete()
    }
  }

  func enlarge(item: ClipFeedItem) {
    switch self {
    case .sink(let sink): sink.enlarge(item: item)
    case .custom(let actions): actions.enlarge()
    }
  }

  func dragPayload(item: ClipFeedItem) -> NativeDragPayload {
    switch self {
    case .sink(let sink): return sink.dragPayload(item: item)
    case .custom(let actions): return actions.dragPayload()
    }
  }

  func contextMenu(item: ClipFeedItem) -> NSMenu? {
    switch self {
    case .sink(let sink): return sink.contextMenu(item: item)
    case .custom: return nil
    }
  }
}
