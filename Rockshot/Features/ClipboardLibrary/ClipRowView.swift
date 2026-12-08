//
//  ClipRowView.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem；ClipCardView 的共享零件（ClipCardActions、ClipSelectionCheckbox、
//           ClipHoverButton、ClipKindBadge、ClipTagChips、ClipAppIcon、ClipImageThumbnail、ClipShortcutHint、ClipReuseCountBadge）；
//           NativeFileDragSourceView；ClipboardPanelController
//  [OUTPUT]: ClipRowView（剪贴板列表行视图）
//  [POS]: 从 ClipCardView.swift 拆出的列表行展示层。行主体（NativeFileDragSourceView 单击/双击/原生拖出）
//         与左侧复选框、右侧悬停操作按钮通过 excludedHitRects 分离热区，避免手势劫持按钮点击。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

struct ClipRowView: View {
  let item: ClipFeedItem
  let isFocused: Bool
  let isSelected: Bool
  let isSelectionActive: Bool
  let isJustCopied: Bool
  let shortcutIndex: Int?
  let actions: ClipCardActions

  @State private var isHovering = false

  private var showsCheckbox: Bool {
    isSelected || isSelectionActive || isHovering
  }

  private var showsActionButtons: Bool {
    isHovering && !isSelectionActive
  }

  var body: some View {
    ZStack(alignment: .leading) {
      rowSurface
        .contentShape(Rectangle())
        .overlay {
          NativeFileDragSourceView(
            payloadProvider: actions.dragPayload,
            excludedHitRects: { bounds in
              var rects: [CGRect] = []
              if showsCheckbox {
                rects.append(CGRect(x: 6, y: 0, width: 30, height: bounds.height))
              }
              if showsActionButtons {
                rects.append(CGRect(x: max(0, bounds.width - 84), y: 0, width: 78, height: bounds.height))
              }
              return rects
            },
            onTap: actions.primaryTap,
            onDragWillBegin: { ClipboardPanelController.shared.beginExternalDrag() },
            onDragDidEnd: { succeeded, _ in
              ClipboardPanelController.shared.endExternalDrag(succeeded: succeeded)
            }
          )
        }

      ClipSelectionCheckbox(isSelected: isSelected) { extend in
        actions.toggleSelect(extend)
      }
      .padding(.leading, 10)
      .opacity(showsCheckbox ? 1 : 0)
      .allowsHitTesting(showsCheckbox)

      HStack(spacing: 0) {
        Spacer(minLength: 0)
        actionButtons
      }
      .padding(.trailing, 10)
      .opacity(showsActionButtons ? 1 : 0)
      .allowsHitTesting(showsActionButtons)
    }
    .alwaysHover { hovering in
      withAnimation(.easeOut(duration: 0.14)) { isHovering = hovering }
    }
  }

  private var rowSurface: some View {
    HStack(spacing: 10) {
      ClipKindBadge(item: item, size: 22)
        .opacity(showsCheckbox ? 0 : 1)
      rowContent
      Spacer(minLength: 6)
      ClipTagChips(tags: item.tags, limit: 3)
      if item.isFavorite {
        Image(systemName: "star.fill").font(.system(size: 11.5)).foregroundStyle(.yellow)
      }
      if case .clip(let record) = item, record.useCount > 0 {
        ClipReuseCountBadge(totalCount: record.useCount + 1)
      }
      ClipAppIcon(bundleID: item.sourceAppBundleID)
      ZStack(alignment: .trailing) {
        Text(ClipVisualStyle.timeLabel(for: item.date))
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
          .opacity(isJustCopied || showsActionButtons ? 0 : 1)
        Label(L10n.ClipboardLibrary.copied, systemImage: "checkmark")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(.green)
          .opacity(isJustCopied ? 1 : 0)
      }
      .frame(width: 64, alignment: .trailing)
      .animation(.easeOut(duration: 0.18), value: isJustCopied)
      ClipShortcutHint(index: shortcutIndex ?? 0)
        .opacity(shortcutIndex == nil || showsActionButtons ? 0 : 1)
        .frame(width: 28)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(rowBackgroundColor)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(rowBorderColor, lineWidth: isFocused || isSelected ? 1.25 : 0.5)
    )
  }

  private var rowBackgroundColor: Color {
    if isSelected { return Color.accentColor.opacity(0.18) }
    if isFocused { return Color.accentColor.opacity(0.11) }
    return isHovering ? Color(nsColor: .controlBackgroundColor).opacity(0.76) : Color.clear
  }

  private var rowBorderColor: Color {
    if isSelected || isFocused { return Color.accentColor.opacity(0.75) }
    return isHovering ? Color.primary.opacity(0.08) : Color.clear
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

  @ViewBuilder
  private var rowContent: some View {
    switch item {
    case .capture:
      imageRowContent
    case .clip(let record) where record.kind == .image || ClipVisualStyle.isVideo(item):
      imageRowContent
    case .clip(let r) where r.kind == .color:
      HStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 4)
          .fill(Color(nsColor: ClipColorParser.parse(r.title) ?? .clear))
          .frame(width: 16, height: 16)
        Text(r.title).font(.system(size: 13.5, design: .monospaced))
      }
    case .clip(let r):
      Text(r.title.replacingOccurrences(of: "\n", with: " ⏎ "))
        .font(.system(size: 13.5, design: r.kind == .code ? .monospaced : .default))
        .lineLimit(1)
    }
  }

  private var imageRowContent: some View {
    HStack(spacing: 8) {
      ClipImageThumbnail(item: item, cornerRadius: 5, inset: 2)
        .frame(width: 52, height: 32)
      VStack(alignment: .leading, spacing: 1) {
        Text(item.title).font(.system(size: 13.5)).lineLimit(1)
        Text(ClipVisualStyle.mediaCaption(of: item))
          .font(.system(size: 11.5).monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
  }
}
