//
//  ClipCardView.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem、ClipDisplayMeta、ClipPanelPointerTracker、ClipItemActionSink；
//           ClipVisualStyle 与 ClipThumbnailCache（纯内存读取与后台解码）；
//           NativeFileDragSourceView（AppKit 原生文件/文本拖拽桥与行热区注册）；TooltipController；ClipboardPanelController
//  [OUTPUT]: ClipCardView（Equatable 网格卡片）、ClipKindBadge、
//            ClipContentPreview、ClipImageThumbnail、ClipSecretWarningBadge、ClipSelectionCheckbox、
//            ClipHoverButton、ClipShortcutHint、ClipReuseCountBadge、ClipCopiedBadge、ClipPressStyle
//  [POS]: 剪贴板面板网格卡片与共享视觉零件；样式缓存拆在 ClipVisualStyle.swift，列表行拆在 ClipRowView.swift。
//         悬停态由窗口级 ClipPanelPointerTracker 单一驱动，未悬停卡片不挂载任何隐藏按钮与 NSTrackingArea，
//         固定高度表面上按需叠放复选框与动作按钮（放入中转架/复制/收藏/删除），实现 100% 零悬停抖动。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

// ============================================================
// MARK: - Shared parts
// ============================================================

struct ClipKindBadge: View {
  let item: ClipFeedItem
  var iconName: String? = nil
  var precomputedTint: Color? = nil
  var precomputedNSTint: NSColor? = nil
  var size: CGFloat = 20

  var body: some View {
    let icon = iconName ?? ClipVisualStyle.icon(for: item)
    let nsTint = precomputedNSTint ?? NSColor(precomputedTint ?? ClipVisualStyle.tint(for: item))
    Image(nsImage: ClipThumbnailCache.shared.kindBadge(iconName: icon, nsTint: nsTint, size: size))
      .frame(width: size, height: size)
  }
}

struct ClipTagChips: View {
  let tags: [String]
  var limit = 2

  var body: some View {
    if !tags.isEmpty {
      HStack(spacing: 4) {
        ForEach(tags.prefix(limit), id: \.self) { tag in
          Text("#\(tag)")
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.22), in: Capsule())
            .foregroundStyle(Color.accentColor)
        }
        if tags.count > limit {
          Text("+\(tags.count - limit)")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
        }
      }
    }
  }
}

struct ClipAppIcon: View {
  let bundleID: String?
  var size: CGFloat = 14

  var body: some View {
    if let icon = (size <= 16 ? ClipThumbnailCache.shared.smallAppIcon(bundleID: bundleID) : ClipThumbnailCache.shared.appIcon(bundleID: bundleID)) {
      Image(nsImage: icon)
        .resizable()
        .frame(width: size, height: size)
    }
  }
}

struct ClipSecretWarningBadge: View {
  let isRowHovered: Bool
  private static let helpText = "检测到敏感凭证，右键或按 ⌘⇧D 可脱敏复制"

  var body: some View {
    if isRowHovered {
      icon.tip(Self.helpText)
    } else {
      icon.accessibilityHint(Self.helpText)
    }
  }

  private var icon: some View {
    Group {
      if let cached = ClipThumbnailCache.shared.cachedSecretWarningIcon() {
        Image(nsImage: cached)
      } else {
        Image(systemName: "eye.slash.fill")
          .font(.system(size: 10))
          .foregroundStyle(.orange)
      }
    }
  }
}

/// 条目主体：按类别画预解析色块、纯内存缩略图、代码、文件图标或文字。
struct ClipContentPreview: View {
  let item: ClipFeedItem
  let meta: ClipDisplayMeta
  var lineLimit = 4

  var body: some View {
    switch item {
    case .clip(let record):
      clipBody(record)
    case .capture:
      ClipImageThumbnail(item: item, isVideoFlag: meta.isVideo, fallbackIconName: meta.iconName)
    }
  }

  @ViewBuilder
  private func clipBody(_ record: ClipRecord) -> some View {
    switch record.kind {
    case .color:
      HStack(spacing: 10) {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(meta.parsedColor?.swiftUIColor ?? Color.clear)
          .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.12)))
          .frame(width: 44, height: 44)
        Text(meta.cardTitle)
          .font(.system(size: 14.5, weight: .semibold, design: .monospaced))
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .frame(maxHeight: .infinity, alignment: .top)
    case .image:
      ClipImageThumbnail(item: item, isVideoFlag: false, fallbackIconName: meta.iconName)
    case .file:
      if meta.isVideo {
        ClipImageThumbnail(item: item, isVideoFlag: true, fallbackIconName: meta.iconName)
      } else {
        HStack(alignment: .top, spacing: 8) {
          if let url = record.fileURLs.first {
            Image(nsImage: ClipThumbnailCache.shared.fileIcon(for: url))
              .resizable()
              .frame(width: 36, height: 36)
          }
          Text(meta.cardTitle)
            .font(.system(size: 13.5, weight: .medium))
            .lineLimit(lineLimit)
          Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
      }
    case .code:
      Text(meta.cardTitle)
        .font(.system(size: 12.5, design: meta.isWhitespaceOnly ? .default : .monospaced))
        .foregroundStyle(meta.isWhitespaceOnly ? .secondary : .primary)
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    case .link:
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "globe")
          .font(.system(size: 18))
          .foregroundStyle(.secondary)
        Text(meta.cardTitle)
          .font(.system(size: 13.5, weight: .medium))
          .lineLimit(lineLimit)
        Spacer(minLength: 0)
      }
      .frame(maxHeight: .infinity, alignment: .top)
    case .text, .richText:
      Text(meta.cardTitle)
        .font(.system(size: 13.5))
        .foregroundStyle(meta.isWhitespaceOnly ? .secondary : .primary)
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

// ============================================================
// MARK: - Image thumbnail
// ============================================================

/// 图片缩略图。渲染帧只查纯内存 NSCache（零主线程磁盘 I/O 与 CGContext），未命中时走 .task 后台解码并生成 20px 底图。
struct ClipImageThumbnail: View {
  let item: ClipFeedItem
  var cornerRadius: CGFloat = 8
  var inset: CGFloat = 6
  var isVideoFlag: Bool? = nil
  var fallbackIconName: String? = nil

  @State private var asyncThumbnail: NSImage?
  @State private var asyncBackdrop: NSImage?
  @State private var asyncDurationText: String?

  static let minimumFitWidthFraction: CGFloat = 0.55

  var body: some View {
    let isVid = isVideoFlag ?? ClipVisualStyle.isVideo(item)
    let currentThumb = ClipThumbnailCache.shared.cachedThumbnail(for: item.id) ?? asyncThumbnail
    let currentBackdrop = ClipThumbnailCache.shared.cachedBackdrop(for: item.id) ?? asyncBackdrop

    Color.clear
      .overlay {
        if let backdrop = currentBackdrop {
          Image(nsImage: backdrop)
            .resizable()
            .interpolation(.medium)
            .aspectRatio(contentMode: .fill)
            .saturation(1.2)
            .overlay(Color.black.opacity(0.08))
        } else {
          Color.primary.opacity(0.04)
        }
      }
      .overlay {
        if let image = currentThumb {
          GeometryReader { proxy in
            foreground(image, in: proxy.size)
          }
        } else {
          Image(systemName: fallbackIconName ?? ClipVisualStyle.icon(for: item))
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.secondary)
        }
      }
      .overlay(alignment: .bottomLeading) {
        if isVid, inset >= 4 {
          let durationText = ClipThumbnailCache.shared.videoDuration(for: item).map(ClipVisualStyle.formatDuration)
            ?? asyncDurationText
          HStack(spacing: 3) {
            Image(systemName: "play.fill")
              .font(.system(size: 8, weight: .bold))
            if let durationText {
              Text(durationText)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 2.5)
          .background(Capsule(style: .continuous).fill(Color.black.opacity(0.62)))
          .padding(6)
          .allowsHitTesting(false)
        }
      }
      .task(id: item.id) {
        guard currentThumb == nil
          || currentBackdrop == nil
          || (isVid && ClipThumbnailCache.shared.videoDuration(for: item) == nil)
        else { return }
        let loaded = await ClipThumbnailCache.shared.loadThumbnailIfNeeded(for: item)
        asyncThumbnail = loaded.thumbnail
        asyncBackdrop = loaded.backdrop
        if isVid {
          asyncDurationText = ClipThumbnailCache.shared.videoDuration(for: item).map(ClipVisualStyle.formatDuration)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
      )
  }

  @ViewBuilder
  private func foreground(_ image: NSImage, in size: CGSize) -> some View {
    let box = CGSize(width: max(size.width - inset * 2, 1), height: max(size.height - inset * 2, 1))
    if Self.fitsWhole(image: image.size, in: box) {
      Image(nsImage: image)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .frame(width: box.width, height: box.height)
        .position(x: size.width / 2, y: size.height / 2)
    } else {
      Image(nsImage: image)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: box.width, height: size.height - inset, alignment: .top)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous))
        .position(x: size.width / 2, y: inset + (size.height - inset) / 2)
    }
  }

  nonisolated static func fitsWhole(image: CGSize, in box: CGSize) -> Bool {
    guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return true }
    let fittedWidth = min(box.width, box.height * image.width / image.height)
    return fittedWidth / box.width >= minimumFitWidthFraction
  }
}

// ============================================================
// MARK: - Grid Card
// ============================================================

struct ClipCardView: View, Equatable {
  let item: ClipFeedItem
  let meta: ClipDisplayMeta
  let isFocused: Bool
  let isHovered: Bool
  let isSelected: Bool
  let isSelectionActive: Bool
  let isJustCopied: Bool
  let shortcutIndex: Int?
  var highlightWords: [String]
  let actionTarget: ClipCellActionTarget
  weak var pointerTracker: ClipPanelPointerTracker?
  let initialHoveringForTesting: Bool

  init(
    item: ClipFeedItem,
    meta: ClipDisplayMeta,
    isFocused: Bool,
    isHovered: Bool,
    isSelected: Bool,
    isSelectionActive: Bool,
    isJustCopied: Bool,
    shortcutIndex: Int?,
    highlightWords: [String] = [],
    actionSink: ClipItemActionSink,
    pointerTracker: ClipPanelPointerTracker?
  ) {
    self.item = item
    self.meta = meta
    self.isFocused = isFocused
    self.isHovered = isHovered
    self.isSelected = isSelected
    self.isSelectionActive = isSelectionActive
    self.isJustCopied = isJustCopied
    self.shortcutIndex = shortcutIndex
    self.highlightWords = highlightWords
    self.actionTarget = .sink(actionSink)
    self.pointerTracker = pointerTracker
    self.initialHoveringForTesting = false
  }

  init(
    item: ClipFeedItem,
    isFocused: Bool,
    isHovered: Bool = false,
    isSelected: Bool,
    isSelectionActive: Bool,
    isJustCopied: Bool,
    shortcutIndex: Int?,
    highlightWords: [String] = [],
    actions: ClipCardActions,
    pointerTracker: ClipPanelPointerTracker? = nil,
    initialHoveringForTesting: Bool = false
  ) {
    self.item = item
    self.meta = ClipDisplayMeta.build(for: item)
    self.isFocused = isFocused
    self.isHovered = isHovered
    self.isSelected = isSelected
    self.isSelectionActive = isSelectionActive
    self.isJustCopied = isJustCopied
    self.shortcutIndex = shortcutIndex
    self.highlightWords = highlightWords
    self.actionTarget = .custom(actions)
    self.pointerTracker = pointerTracker
    self.initialHoveringForTesting = initialHoveringForTesting
  }

  static func == (lhs: ClipCardView, rhs: ClipCardView) -> Bool {
    lhs.item == rhs.item
      && lhs.meta == rhs.meta
      && lhs.isFocused == rhs.isFocused
      && lhs.isHovered == rhs.isHovered
      && lhs.isSelected == rhs.isSelected
      && lhs.isSelectionActive == rhs.isSelectionActive
      && lhs.isJustCopied == rhs.isJustCopied
      && lhs.shortcutIndex == rhs.shortcutIndex
      && lhs.highlightWords == rhs.highlightWords
      && lhs.initialHoveringForTesting == rhs.initialHoveringForTesting
  }

  private var hovered: Bool {
    isHovered || initialHoveringForTesting
  }

  private var showsCheckbox: Bool {
    isSelected || isSelectionActive || hovered
  }

  private var showsActionButtons: Bool {
    hovered && !isSelectionActive
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      cardSurface
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background {
          if actionTarget.usesSharedFeedOverlay {
            ClipCellGeometryTracker(id: item.id, isVisualMedia: meta.isVisualMedia, tracker: pointerTracker)
          }
        }
        .overlay {
          if !actionTarget.usesSharedFeedOverlay {
            NativeFileDragSourceView(
              payloadProvider: { actionTarget.dragPayload(item: item) },
              itemID: item.id,
              pointerTracker: pointerTracker,
              excludedHitRects: { bounds in
                Self.excludedInteractiveRects(
                  in: bounds,
                  showsCheckbox: showsCheckbox,
                  showsActionButtons: showsActionButtons,
                  hasMediaButton: meta.isVisualMedia
                )
              },
              contextMenuProvider: { actionTarget.contextMenu(item: item) },
              onTap: { modifiers, clickCount in
                actionTarget.primaryTap(item: item, modifiers: modifiers, clickCount: clickCount)
              },
              onDragWillBegin: { ClipboardPanelController.shared.beginExternalDrag() },
              onDragDidEnd: { succeeded, _ in
                ClipboardPanelController.shared.endExternalDrag(succeeded: succeeded)
              }
            )
          }
        }

      if showsCheckbox {
        ClipSelectionCheckbox(isSelected: isSelected) { extend in
          actionTarget.toggleSelect(item: item, extend: extend)
        }
        .padding(.top, 9)
        .padding(.leading, 8)
      }

      if showsActionButtons {
        HStack(spacing: 0) {
          Spacer(minLength: 0)
          actionButtons
        }
        .padding(.top, 10)
        .padding(.trailing, 10)

        if meta.isVisualMedia {
          VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 0) {
              Spacer(minLength: 0)
              mediaActionButton
            }
          }
          .padding(.bottom, 45)
          .padding(.trailing, 20)
        }
      }
    }
  }

  private var cardSurface: some View {
    VStack(alignment: .leading, spacing: 7) {
      header

      ClipContentPreview(item: item, meta: meta)
        .frame(height: 106)
        .overlay(alignment: .bottomLeading) {
          if !highlightWords.isEmpty,
             let ocrSnippet = ClipSmartIntentEngine.ocrMatchSnippet(for: item, highlightWords: highlightWords) {
            ClipOCRMatchBadge(snippet: ocrSnippet)
          }
        }
        .overlay {
          if isJustCopied {
            ClipCopiedBadge(isVisible: true)
          }
        }

      footer
    }
    .padding(10)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(backgroundColor)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(borderColor, lineWidth: isFocused || isSelected || isJustCopied ? 1.5 : 0.75)
    )
  }

  private var backgroundColor: Color {
    if isSelected { return Color.accentColor.opacity(0.18) }
    if isFocused { return Color.accentColor.opacity(0.11) }
    return Color(nsColor: .controlBackgroundColor).opacity(hovered ? 0.88 : 0.64)
  }

  private var borderColor: Color {
    if isJustCopied { return Color.green.opacity(0.85) }
    if isFocused || isSelected { return Color.accentColor.opacity(0.88) }
    return Color.primary.opacity(hovered ? 0.17 : 0.085)
  }

  private var mediaActionButton: some View {
    let isVid = meta.isVideo
    return Button { actionTarget.enlarge(item: item) } label: {
      Image(systemName: isVid ? "play.fill" : "arrow.up.left.and.arrow.down.right")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 26, height: 26)
        .background(Circle().fill(Color.black.opacity(0.62)))
        .contentShape(Circle())
    }
    .buttonStyle(ClipPressStyle())
    .tip(isVid ? L10n.ClipboardLibrary.preview : L10n.ClipboardLibrary.viewLarge)
    .accessibilityLabel(isVid ? L10n.ClipboardLibrary.preview : L10n.ClipboardLibrary.viewLarge)
  }

  private var header: some View {
    HStack(spacing: 5) {
      Group {
        if item.sourceAppBundleID != nil {
          ClipAppIcon(bundleID: item.sourceAppBundleID, size: 14)
        } else {
          Image(systemName: meta.iconName)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(ClipVisualStyle.tint(for: item))
            .frame(width: 14, height: 14)
        }
      }
      .frame(width: 18, height: 18)
      .opacity(showsCheckbox ? 0 : 1)

      Text(meta.typeTitle)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      if item.isFavorite {
        Image(systemName: "star.fill")
          .font(.system(size: 10.5))
          .foregroundStyle(.yellow)
      }
      if case .clip(let record) = item, record.useCount > 0 {
        ClipReuseCountBadge(totalCount: record.useCount + 1)
      }
      if meta.hasHighRiskSecret {
        ClipSecretWarningBadge(isRowHovered: hovered)
      }
      Spacer(minLength: 4)
      if let shortcutIndex {
        ClipShortcutHint(index: shortcutIndex)
          .opacity(showsActionButtons ? 0 : 1)
      }
      Text(
        meta.isOlderThanOneMinuteAtIndex
          ? meta.clockTimeText
          : ClipVisualStyle.fastTimeLabel(for: item.date, preformattedClock: meta.clockTimeText)
      )
      .font(.system(size: 11.5).monospacedDigit())
      .foregroundStyle(.secondary)
      .opacity(showsActionButtons ? 0 : 1)
    }
    .frame(height: 22)
  }

  private var actionButtons: some View {
    HStack(spacing: 2) {
      ClipHoverButton(symbol: "tray.and.arrow.down", help: L10n.ClipboardLibrary.dropShelfAdd) {
        actionTarget.stashToShelf(item: item)
      }
      ClipHoverButton(symbol: "doc.on.doc", help: L10n.ClipboardLibrary.copy) {
        actionTarget.copy(item: item)
      }
      ClipHoverButton(
        symbol: item.isFavorite ? "star.fill" : "star",
        help: item.isFavorite ? L10n.ClipboardLibrary.unfavorite : L10n.ClipboardLibrary.favorite,
        tint: item.isFavorite ? .yellow : nil,
        hoverTint: .yellow
      ) {
        actionTarget.favorite(item: item)
      }
      ClipHoverButton(
        symbol: "trash",
        help: L10n.ClipboardLibrary.delete,
        hoverTint: .red
      ) {
        actionTarget.delete(item: item)
      }
    }
  }

  private var footer: some View {
    HStack(spacing: 6) {
      if meta.isVisualMedia {
        Text(ClipVisualStyle.mediaCaption(of: item, isVideoFlag: meta.isVideo, precomputedImageCaption: meta.staticMediaCaption))
          .font(.system(size: 11.5).monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      ClipTagChips(tags: item.tags)
      Spacer(minLength: 0)
    }
    .frame(height: 18)
  }

  /// 在左上原点（isFlipped == true）坐标系下，返回需让给兄弟 SwiftUI 按钮的热区矩形。
  static func excludedInteractiveRects(
    in bounds: CGRect,
    showsCheckbox: Bool,
    showsActionButtons: Bool,
    hasMediaButton: Bool
  ) -> [CGRect] {
    var rects: [CGRect] = []
    if showsCheckbox {
      rects.append(CGRect(x: 4, y: 5, width: 30, height: 30))
    }
    if showsActionButtons {
      rects.append(CGRect(x: max(0, bounds.width - 112), y: 6, width: 106, height: 30))
      if hasMediaButton {
        rects.append(CGRect(
          x: max(0, bounds.width - 49),
          y: max(0, bounds.height - 74),
          width: 32,
          height: 32
        ))
      }
    }
    return rects
  }
}

/// 可点击多选复选框。仅在悬停或已选中/多选态下按需挂载，单一追踪区兼顾高亮与 Tooltip。
struct ClipSelectionCheckbox: View {
  let isSelected: Bool
  let action: (_ extend: Bool) -> Void

  @State private var isHovering = false
  @State private var tooltipToken = UUID()

  var body: some View {
    let helpText = isSelected ? L10n.ClipboardLibrary.deselect : L10n.ClipboardLibrary.select
    Button {
      let extend = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
      action(extend)
    } label: {
      ZStack {
        if isSelected {
          Circle()
            .fill(Color.accentColor)
            .frame(width: 18, height: 18)
          Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
        } else {
          Circle()
            .fill(Color(nsColor: .windowBackgroundColor).opacity(isHovering ? 0.92 : 0.72))
            .frame(width: 18, height: 18)
          Circle()
            .strokeBorder(isHovering ? Color.accentColor : Color.secondary.opacity(0.65), lineWidth: 1.5)
            .frame(width: 18, height: 18)
        }
      }
      .frame(width: 22, height: 22)
      .contentShape(Rectangle())
    }
    .buttonStyle(ClipPressStyle())
    .alwaysHover { hovering in
      isHovering = hovering
      if hovering {
        TooltipController.shared.schedule(helpText, token: tooltipToken)
      } else {
        TooltipController.shared.cancel(token: tooltipToken)
      }
    }
    .onDisappear { TooltipController.shared.cancel(token: tooltipToken) }
    .accessibilityHint(helpText)
    .accessibilityLabel(helpText)
  }
}

/// ⌘1…⌘9 键帽提示。网格与列表共用。
struct ClipShortcutHint: View {
  private static let hintFont = Font.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit()
  let index: Int

  var body: some View {
    Text("⌘\(index)")
      .font(Self.hintFont)
      .foregroundStyle(.tertiary)
      .padding(.horizontal, 4)
      .frame(height: 15)
      .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06)))
  }
}

/// 去重/再次使用的累计次数微徽章（如 ×2）。常驻固定尺寸，悬停不改宽高，零抖动。
struct ClipReuseCountBadge: View {
  private static let badgeFont = Font.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit()
  let totalCount: Int

  var body: some View {
    Text(L10n.ClipboardLibrary.compactUseCount(totalCount))
      .font(Self.badgeFont)
      .foregroundStyle(.tertiary)
      .padding(.horizontal, 4.5)
      .frame(height: 15)
      .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.055)))
      .fixedSize()
  }
}

/// 复制成功的就地反馈。
struct ClipCopiedBadge: View {
  let isVisible: Bool

  var body: some View {
    Label(L10n.ClipboardLibrary.copied, systemImage: "checkmark")
      .font(.system(size: 12.5, weight: .semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 10)
      .frame(height: 24)
      .background(Capsule().fill(Color.green.opacity(0.92)))
      .scaleEffect(isVisible ? 1 : 0.9)
      .opacity(isVisible ? 1 : 0)
      .allowsHitTesting(false)
  }
}

/// 剪贴板面板所有按钮的按压反馈：按下缩到 0.9、压暗，80ms 回弹。
struct ClipPressStyle: ButtonStyle {
  var pressedScale: CGFloat = 0.9

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? pressedScale : 1)
      .brightness(configuration.isPressed ? -0.1 : 0)
      .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
  }
}

/// 卡片与列表头部的 22pt 小按钮。单一追踪区同时驱动悬停底色与 Tooltip，仅在当前悬停的那 1 行按需挂载。
struct ClipHoverButton: View {
  let symbol: String
  let help: String
  var tint: Color? = nil
  var hoverTint: Color? = nil
  let action: () -> Void

  @State private var isHovering = false
  @State private var tooltipToken = UUID()

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(isHovering ? (hoverTint ?? tint ?? Color.primary) : (tint ?? Color.secondary))
        .frame(width: 22, height: 22)
        .background(
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isHovering ? (hoverTint?.opacity(0.14) ?? Color.primary.opacity(0.1)) : Color.clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(ClipPressStyle())
    .alwaysHover { hovering in
      isHovering = hovering
      if hovering {
        TooltipController.shared.schedule(help, token: tooltipToken)
      } else {
        TooltipController.shared.cancel(token: tooltipToken)
      }
    }
    .onDisappear { TooltipController.shared.cancel(token: tooltipToken) }
    .accessibilityHint(help)
    .accessibilityLabel(help)
  }
}
