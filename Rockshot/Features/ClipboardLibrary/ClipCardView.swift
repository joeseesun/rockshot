//
//  ClipCardView.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem；ClipVisualStyle 与 ClipThumbnailCache（视觉样式与缩略图缓存）；
//           NativeFileDragSourceView（AppKit 原生文件/文本拖拽桥）；ClipboardPanelController（拖出避让）
//  [OUTPUT]: ClipCardView（网格卡片）、ClipCardActions、ClipKindBadge、ClipImageThumbnail、
//            ClipSelectionCheckbox（可点击多选框）、ClipHoverButton、ClipShortcutHint、ClipReuseCountBadge、
//            ClipCopiedBadge、ClipPressStyle
//  [POS]: 剪贴板面板网格卡片与共享视觉零件；样式缓存已拆至 ClipVisualStyle.swift，列表行已拆至 ClipRowView.swift。
//         卡片头部为来源 App + 类型 + 时间，悬停时时间让位给复制、收藏、删除。
//         卡片主体（NativeFileDragSourceView 单击/双击/原生拖出）与右上角动作按钮、左上角复选框、右下角放大按钮
//         通过 excludedHitRects 精确分离热区，零悬停抖动、不劫持子按钮悬停或点击。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

// ============================================================
// MARK: - Shared parts
// ============================================================

struct ClipKindBadge: View {
  let item: ClipFeedItem
  var size: CGFloat = 20

  var body: some View {
    let tint = ClipVisualStyle.tint(for: item)
    Image(systemName: ClipVisualStyle.icon(for: item))
      .font(.system(size: size * 0.5, weight: .semibold))
      .foregroundStyle(tint)
      .frame(width: size, height: size)
      .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
  }
}

struct ClipTagChips: View {
  let tags: [String]
  var limit = 2

  var body: some View {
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

struct ClipAppIcon: View {
  let bundleID: String?
  var size: CGFloat = 14

  var body: some View {
    if let icon = ClipThumbnailCache.shared.appIcon(bundleID: bundleID) {
      Image(nsImage: icon)
        .resizable()
        .frame(width: size, height: size)
    }
  }
}

/// 条目主体：按类别画色块、缩略图、代码、文件图标或文字。
struct ClipContentPreview: View {
  let item: ClipFeedItem
  var lineLimit = 4

  var body: some View {
    switch item {
    case .clip(let record):
      clipBody(record)
    case .capture:
      ClipImageThumbnail(item: item)
    }
  }

  @ViewBuilder
  private func clipBody(_ record: ClipRecord) -> some View {
    switch record.kind {
    case .color:
      HStack(spacing: 10) {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(Color(nsColor: ClipColorParser.parse(record.title) ?? .clear))
          .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.12)))
          .frame(width: 44, height: 44)
        Text(record.title)
          .font(.system(size: 14.5, weight: .semibold, design: .monospaced))
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .frame(maxHeight: .infinity, alignment: .top)
    case .image:
      ClipImageThumbnail(item: item)
    case .file:
      if ClipVisualStyle.isVideo(item) {
        ClipImageThumbnail(item: item)
      } else {
        HStack(alignment: .top, spacing: 8) {
          if let url = record.fileURLs.first {
            Image(nsImage: ClipThumbnailCache.shared.fileIcon(for: url))
              .resizable()
              .frame(width: 36, height: 36)
          }
          Text(record.title)
            .font(.system(size: 13.5, weight: .medium))
            .lineLimit(lineLimit)
          Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
      }
    case .code:
      Text(record.title)
        .font(.system(size: 12.5, design: .monospaced))
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    case .link:
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "globe")
          .font(.system(size: 18))
          .foregroundStyle(.secondary)
        Text(record.title)
          .font(.system(size: 13.5, weight: .medium))
          .lineLimit(lineLimit)
        Spacer(minLength: 0)
      }
      .frame(maxHeight: .infinity, alignment: .top)
    case .text, .richText:
      // 开头的空行会把正文挤出可见行数，卡片上去掉首尾空白。
      Text(record.title.trimmingCharacters(in: .whitespacesAndNewlines))
        .font(.system(size: 13.5))
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

}

// ============================================================
// MARK: - Image thumbnail
// ============================================================

/// 图片缩略图。同一张图缩到 20px 再放大铺满底层（ClipThumbnailCache.backdrop），原图浮在上面。
/// 比例接近卡片的图整张可见；比卡片窄很多的长图（竖屏截图、长文）
/// 改为宽度铺满、从顶部开始显示，否则会缩成看不清的细条。
struct ClipImageThumbnail: View {
  let item: ClipFeedItem
  var cornerRadius: CGFloat = 8
  /// 原图与卡片边的间距。列表行的小缩略图用 2。
  var inset: CGFloat = 6

  @State private var asyncThumbnail: NSImage?
  @State private var asyncBackdrop: NSImage?
  @State private var asyncDurationText: String?

  /// 整图显示时宽度至少占框宽的比例，低于它就改为顶部铺满。
  static let minimumFitWidthFraction: CGFloat = 0.55

  var body: some View {
    let currentThumb = ClipThumbnailCache.shared.thumbnail(for: item) ?? asyncThumbnail
    let currentBackdrop = ClipThumbnailCache.shared.backdrop(for: item) ?? asyncBackdrop
    // 每层各挂一个 overlay：overlay 只按 Color.clear 的尺寸提议，
    // fill 的底图再大也撑不破外框，也不会把上层的 fit 图一起拉大（ZStack 会）。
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
          Image(systemName: ClipVisualStyle.icon(for: item))
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.secondary)
        }
      }
      .overlay(alignment: .bottomLeading) {
        if ClipVisualStyle.isVideo(item), inset >= 4 {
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
        guard currentThumb == nil || (ClipVisualStyle.isVideo(item) && ClipThumbnailCache.shared.videoDuration(for: item) == nil) else {
          return
        }
        let loaded = await ClipThumbnailCache.shared.loadThumbnailIfNeeded(for: item)
        asyncThumbnail = loaded.thumbnail
        asyncBackdrop = loaded.backdrop
        asyncDurationText = ClipThumbnailCache.shared.videoDuration(for: item).map(ClipVisualStyle.formatDuration)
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
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        .frame(width: box.width, height: box.height)
        .position(x: size.width / 2, y: size.height / 2)
    } else {
      // 顶部铺满：底边贴着卡片边被裁掉，像一页纸从模糊底座里露出来。
      Image(nsImage: image)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: box.width, height: size.height - inset, alignment: .top)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        .position(x: size.width / 2, y: inset + (size.height - inset) / 2)
    }
  }

  /// 等比放进 `box` 后宽度占比够大，才整图显示。
  nonisolated static func fitsWhole(image: CGSize, in box: CGSize) -> Bool {
    guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return true }
    let fittedWidth = min(box.width, box.height * image.width / image.height)
    return fittedWidth / box.width >= minimumFitWidthFraction
  }
}

// ============================================================
// MARK: - Grid card
// ============================================================

/// 卡片与列表行共用的动作回调。主单击/拖拽与按钮点击通过 excludedHitRects 分离在兄弟层中。
struct ClipCardActions {
  let primaryTap: (_ modifiers: NSEvent.ModifierFlags, _ clickCount: Int) -> Void
  let toggleSelect: (_ extend: Bool) -> Void
  let copy: () -> Void
  let favorite: () -> Void
  let delete: () -> Void
  /// 图片/视频专有：打开灯箱大图或视频内联预览。
  let enlarge: () -> Void
  var dragPayload: () -> NativeDragPayload = { .text("", previewTitle: "") }
}

struct ClipCardView: View {
  let item: ClipFeedItem
  let isFocused: Bool
  /// 在多选集合里：左上角打勾，底色加深。
  let isSelected: Bool
  /// 处于多选模式（显式开启或已有条目被选中）。
  let isSelectionActive: Bool
  /// 刚被复制：内容上方浮一枚「已复制」，边框转绿。
  let isJustCopied: Bool
  /// 前 9 条显示 ⌘1…⌘9，按下即粘贴。
  let shortcutIndex: Int?
  /// 当前搜索关键词，用于展示 OCR 命中片段与高亮提示。
  var highlightWords: [String] = []
  let actions: ClipCardActions

  @State private var isHovering: Bool

  init(
    item: ClipFeedItem,
    isFocused: Bool,
    isSelected: Bool,
    isSelectionActive: Bool,
    isJustCopied: Bool,
    shortcutIndex: Int?,
    highlightWords: [String] = [],
    actions: ClipCardActions,
    initialHoveringForTesting: Bool = false
  ) {
    self.item = item
    self.isFocused = isFocused
    self.isSelected = isSelected
    self.isSelectionActive = isSelectionActive
    self.isJustCopied = isJustCopied
    self.shortcutIndex = shortcutIndex
    self.highlightWords = highlightWords
    self.actions = actions
    _isHovering = State(initialValue: initialHoveringForTesting)
  }

  private var showsCheckbox: Bool {
    isSelected || isSelectionActive || isHovering
  }

  private var showsActionButtons: Bool {
    isHovering && !isSelectionActive
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      cardSurface
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
          NativeFileDragSourceView(
            payloadProvider: actions.dragPayload,
            excludedHitRects: { bounds in
              Self.excludedInteractiveRects(
                in: bounds,
                showsCheckbox: showsCheckbox,
                showsActionButtons: showsActionButtons,
                hasMediaButton: ClipVisualStyle.isVisualMedia(item)
              )
            },
            onTap: actions.primaryTap,
            onDragWillBegin: { ClipboardPanelController.shared.beginExternalDrag() },
            onDragDidEnd: { succeeded, _ in
              ClipboardPanelController.shared.endExternalDrag(succeeded: succeeded)
            }
          )
        }

      // 兄弟层：按钮不在 onTapGesture / onDrag 子树内，点击不会误触发外层复制。
      ClipSelectionCheckbox(isSelected: isSelected) { extend in
        actions.toggleSelect(extend)
      }
      .padding(.top, 9)
      .padding(.leading, 8)
      .opacity(showsCheckbox ? 1 : 0)
      .allowsHitTesting(showsCheckbox)

      HStack(spacing: 0) {
        Spacer(minLength: 0)
        actionButtons
      }
      .padding(.top, 10)
      .padding(.trailing, 10)
      .opacity(showsActionButtons ? 1 : 0)
      .allowsHitTesting(showsActionButtons)

      if ClipVisualStyle.isVisualMedia(item) {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          HStack(spacing: 0) {
            Spacer(minLength: 0)
            mediaActionButton
          }
        }
        .padding(.bottom, 45)
        .padding(.trailing, 20)
        .opacity(showsActionButtons ? 1 : 0)
        .allowsHitTesting(showsActionButtons)
      }
    }
    .alwaysHover { hovering in
      withAnimation(.easeOut(duration: 0.14)) { isHovering = hovering }
    }
  }

  private var cardSurface: some View {
    VStack(alignment: .leading, spacing: 7) {
      header

      // 所有类型同高：网格一行的卡片必须齐平。
      ClipContentPreview(item: item)
        .frame(height: 106)
        .overlay(alignment: .bottomLeading) {
          if let ocrSnippet = ClipSmartIntentEngine.ocrMatchSnippet(for: item, highlightWords: highlightWords) {
            ClipOCRMatchBadge(snippet: ocrSnippet)
          }
        }
        .overlay { ClipCopiedBadge(isVisible: isJustCopied) }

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
    .shadow(color: .black.opacity(isSelected || isFocused ? 0.12 : 0.05), radius: 4, y: 1)
    .animation(.easeOut(duration: 0.16), value: isJustCopied)
  }

  private var backgroundColor: Color {
    if isSelected { return Color.accentColor.opacity(0.18) }
    if isFocused { return Color.accentColor.opacity(0.11) }
    return Color(nsColor: .controlBackgroundColor).opacity(isHovering ? 0.86 : 0.62)
  }

  private var borderColor: Color {
    if isJustCopied { return Color.green.opacity(0.85) }
    if isFocused || isSelected { return Color.accentColor.opacity(0.88) }
    return Color.primary.opacity(isHovering ? 0.16 : 0.08)
  }

  private var mediaActionButton: some View {
    let isVideo = ClipVisualStyle.isVideo(item)
    return Button(action: actions.enlarge) {
      Image(systemName: isVideo ? "play.fill" : "arrow.up.left.and.arrow.down.right")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 26, height: 26)
        .background(Circle().fill(Color.black.opacity(0.62)))
        .contentShape(Circle())
    }
    .buttonStyle(ClipPressStyle())
    .tip(isVideo ? L10n.ClipboardLibrary.preview : L10n.ClipboardLibrary.viewLarge)
    .accessibilityLabel(isVideo ? L10n.ClipboardLibrary.preview : L10n.ClipboardLibrary.viewLarge)
  }

  /// 左：来源 App（悬停或多选时让位给左上角复选框）+ 类型名。右：时间（悬停时让位给右上角按钮）。
  private var header: some View {
    HStack(spacing: 5) {
      Group {
        if item.sourceAppBundleID != nil {
          ClipAppIcon(bundleID: item.sourceAppBundleID, size: 14)
        } else {
          Image(systemName: ClipVisualStyle.icon(for: item))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(ClipVisualStyle.tint(for: item))
            .frame(width: 14, height: 14)
        }
      }
      .frame(width: 18, height: 18)
      .opacity(showsCheckbox ? 0 : 1)

      Text(ClipVisualStyle.typeTitle(for: item))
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
      if ClipSmartIntentEngine.hasHighRiskSecret(item) {
        Image(systemName: "eye.slash.fill")
          .font(.system(size: 10))
          .foregroundStyle(.orange)
          .tip("检测到敏感凭证，右键或按 ⌘⇧D 可脱敏复制")
      }
      Spacer(minLength: 4)
      if let shortcutIndex {
        ClipShortcutHint(index: shortcutIndex)
          .opacity(showsActionButtons ? 0 : 1)
      }
      Text(ClipVisualStyle.timeLabel(for: item.date))
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(.secondary)
        .opacity(showsActionButtons ? 0 : 1)
    }
    .frame(height: 22)
  }

  private var actionButtons: some View {
    HStack(spacing: 2) {
      ClipHoverButton(symbol: "doc.on.doc", help: L10n.ClipboardLibrary.copy, action: actions.copy)
      ClipHoverButton(
        symbol: item.isFavorite ? "star.fill" : "star",
        help: item.isFavorite ? L10n.ClipboardLibrary.unfavorite : L10n.ClipboardLibrary.favorite,
        tint: item.isFavorite ? .yellow : nil,
        hoverTint: .yellow,
        action: actions.favorite
      )
      ClipHoverButton(
        symbol: "trash",
        help: L10n.ClipboardLibrary.delete,
        hoverTint: .red,
        action: actions.delete
      )
    }
  }

  /// 图片与视频显示时长/尺寸与大小；其他类型显示标签。
  private var footer: some View {
    HStack(spacing: 6) {
      if ClipVisualStyle.isVisualMedia(item) {
        Text(ClipVisualStyle.mediaCaption(of: item))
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
      rects.append(CGRect(x: max(0, bounds.width - 84), y: 6, width: 78, height: 30))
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

/// 可点击多选复选框。网格卡片左上角与列表行首共用。
struct ClipSelectionCheckbox: View {
  let isSelected: Bool
  let action: (_ extend: Bool) -> Void

  @State private var isHovering = false

  var body: some View {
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
    .alwaysHover { isHovering = $0 }
    .tip(isSelected ? L10n.ClipboardLibrary.deselect : L10n.ClipboardLibrary.select)
    .accessibilityLabel(isSelected ? L10n.ClipboardLibrary.deselect : L10n.ClipboardLibrary.select)
  }
}

/// ⌘1…⌘9 键帽提示。网格与列表共用。
struct ClipShortcutHint: View {
  let index: Int

  var body: some View {
    Text("⌘\(index)")
      .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
      .foregroundStyle(.tertiary)
      .padding(.horizontal, 4)
      .frame(height: 15)
      .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06)))
  }
}

/// 去重/再次使用的累计次数微徽章（如 ×2）。常驻固定尺寸，悬停不改宽高，零抖动。
struct ClipReuseCountBadge: View {
  let totalCount: Int

  var body: some View {
    Text(L10n.ClipboardLibrary.compactUseCount(totalCount))
      .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
      .foregroundStyle(.tertiary)
      .padding(.horizontal, 4.5)
      .frame(height: 15)
      .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.055)))
      .fixedSize()
  }
}

/// 复制成功的就地反馈。常驻、只换透明度与缩放。
struct ClipCopiedBadge: View {
  let isVisible: Bool

  var body: some View {
    Label(L10n.ClipboardLibrary.copied, systemImage: "checkmark")
      .font(.system(size: 12.5, weight: .semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 10)
      .frame(height: 24)
      .background(Capsule().fill(Color.green.opacity(0.92)))
      .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
      .scaleEffect(isVisible ? 1 : 0.9)
      .opacity(isVisible ? 1 : 0)
      .allowsHitTesting(false)
  }
}

/// 剪贴板面板所有按钮的按压反馈：按下缩到 0.9、压暗，80ms 回弹。
/// 没有按压态的按钮，点了像没点上。快捷访问的 QuickAccessPressStyle 同一思路。
struct ClipPressStyle: ButtonStyle {
  var pressedScale: CGFloat = 0.9

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? pressedScale : 1)
      .brightness(configuration.isPressed ? -0.1 : 0)
      .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
  }
}

/// 卡片与列表头部的 20pt 小按钮。悬停只给平涂底色，支持独立悬停前景色。
struct ClipHoverButton: View {
  let symbol: String
  let help: String
  var tint: Color? = nil
  var hoverTint: Color? = nil
  let action: () -> Void

  @State private var isHovering = false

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
    .alwaysHover { isHovering = $0 }
    .tip(help)
    .accessibilityLabel(help)
  }
}
