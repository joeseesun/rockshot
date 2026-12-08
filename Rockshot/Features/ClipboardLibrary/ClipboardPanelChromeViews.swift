//
//  ClipboardPanelChromeViews.swift
//  Rockshot
//
//  [INPUT]: ClipDaySection；ClipboardPanelViewModel；ClipPressStyle；L10n.ClipboardLibrary；
//           AppKit 的 NSView / NSEvent（顶栏拖动与双击复位）
//  [OUTPUT]: ClipSectionHeader、ClipToolbarIconButton、ClipLayoutSegmentButton、ClipFilterChip、
//            ClipSidebarRowButton、ClipHotkeyCyclingBar、ClipConfirmDialog、ClipboardPanelDragArea
//  [POS]: 从 ClipboardPanelView.swift 拆出的面板外壳与辅助控件（固定高度零抖动置顶日期头、顶栏工具按钮、
//         侧栏分类行、快捷键循环提示胶囊、自定义高浮层确认弹窗、顶栏 AppKit 窗口拖动区）。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

struct ClipSectionHeader: View {
  let section: ClipDaySection
  @ObservedObject var viewModel: ClipboardPanelViewModel
  @State private var isHovering = false

  var body: some View {
    let allSelected = viewModel.isSectionFullySelected(section)
    let showsSelectButton = viewModel.isSelectionActive || isHovering

    // 固定高度 + 按钮常驻占位只切 opacity：彻底消除悬停「今天/昨天」时因高度变化引发的置顶标题抖动。
    HStack(spacing: 7) {
      Text(section.title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.primary.opacity(0.78))
      Text("\(section.items.count)")
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
      Spacer(minLength: 0)
      Button {
        viewModel.toggleSectionSelection(section)
      } label: {
        Text(allSelected ? L10n.ClipboardLibrary.deselectDay : L10n.ClipboardLibrary.selectDay)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(allSelected ? Color.accentColor : Color.secondary)
          .padding(.horizontal, 8)
          .frame(height: 20)
          .background(
            Capsule(style: .continuous)
              .fill(allSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.07))
          )
      }
      .buttonStyle(ClipPressStyle(pressedScale: 0.96))
      .opacity(showsSelectButton ? 1 : 0)
      .allowsHitTesting(showsSelectButton)
      .animation(.easeOut(duration: 0.12), value: showsSelectButton)
    }
    .padding(.horizontal, 8)
    .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(.ultraThinMaterial)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .alwaysHover { isHovering = $0 }
  }
}

struct ClipToolbarIconButton: View {
  let symbol: String
  let help: String
  let isOn: Bool
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12, weight: .semibold))
        .frame(width: 30, height: 28)
        .foregroundStyle(isOn ? Color.white : (isHovering ? Color.primary : Color.secondary))
        .background(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(
              isOn
                ? Color.accentColor
                : (isHovering ? Color.primary.opacity(0.10) : Color.primary.opacity(0.05))
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.96))
    .alwaysHover { isHovering = $0 }
    .tip(help)
  }
}

struct ClipLayoutSegmentButton: View {
  let symbol: String
  let help: String
  let isOn: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 11.5, weight: .semibold))
        .frame(width: 26, height: 24)
        .foregroundStyle(isOn ? Color.white : Color.secondary)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isOn ? Color.accentColor : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.96))
    .tip(help)
  }
}

struct ClipFilterChip: View {
  let title: String
  let onRemove: () -> Void

  var body: some View {
    HStack(spacing: 3) {
      Text(title).lineLimit(1)
      Button(action: onRemove) {
        Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
      }
      .buttonStyle(.plain)
    }
    .font(.system(size: 12, weight: .semibold))
    .foregroundStyle(Color.accentColor)
    .padding(.horizontal, 7)
    .frame(height: 20)
    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
  }
}

struct ClipSidebarRowButton: View {
  let icon: String
  let tint: Color
  let title: String
  let count: Int
  let isOn: Bool
  let indent: Bool
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: icon)
          .font(.system(size: indent ? 11.5 : 12.5, weight: .semibold))
          .foregroundStyle(isOn ? tint : tint.opacity(isHovering ? 0.95 : 0.85))
          .frame(width: 16)
        Text(title)
          .font(.system(size: indent ? 12.5 : 13, weight: isOn ? .semibold : .regular))
          .foregroundStyle(isOn ? Color.primary : Color.primary.opacity(isHovering ? 0.95 : 0.82))
          .lineLimit(1)
        Spacer(minLength: 4)
        Text("\(count)")
          .font(.system(size: 11, weight: .medium).monospacedDigit())
          .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
          .padding(.horizontal, 5)
          .frame(height: 17)
          .background(
            Capsule(style: .continuous)
              .fill(isOn ? Color.accentColor.opacity(0.14) : Color.clear)
          )
      }
      .padding(.leading, indent ? 22 : 10)
      .padding(.trailing, 8)
      .frame(height: indent ? 28 : 30)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(
            isOn
              ? Color.accentColor.opacity(0.16)
              : (isHovering ? Color.primary.opacity(0.05) : Color.clear)
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.985))
    .alwaysHover { isHovering = $0 }
  }
}

struct ClipHotkeyCyclingBar: View {
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "keyboard")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color.accentColor)
      Text(L10n.ClipboardLibrary.hotkeyCyclingHint)
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(.regularMaterial, in: Capsule(style: .continuous))
    .overlay(Capsule(style: .continuous).stroke(Color.primary.opacity(0.12)))
    .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    .padding(12)
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }
}

/// 面板内自定义确认弹窗，替代原生 `.alert`，确保高窗口层级浮层内交互一致。
struct ClipConfirmDialog: View {
  let title: String
  let message: String
  let confirmTitle: String
  let onConfirm: () -> Void
  let onCancel: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.28)
        .contentShape(Rectangle())
        .onTapGesture(perform: onCancel)

      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "trash.circle.fill")
            .font(.system(size: 20))
            .foregroundStyle(.red)
          Text(title)
            .font(.system(size: 14.5, weight: .semibold))
        }
        Text(message)
          .font(.system(size: 12.5))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          Spacer()
          Button(L10n.ClipboardLibrary.cancel, action: onCancel)
          Button(confirmTitle, role: .destructive, action: onConfirm)
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .controlSize(.small)
      }
      .padding(16)
      .frame(width: 320)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.12)))
      .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
    }
    .transition(.opacity)
  }
}

/// 顶栏背后的 AppKit 拖动区。面板关掉了整窗背景拖动，只有这里能移窗。
struct ClipboardPanelDragArea: NSViewRepresentable {
  let onDoubleClick: () -> Void

  func makeNSView(context: Context) -> DragView {
    let view = DragView()
    view.onDoubleClick = onDoubleClick
    return view
  }

  func updateNSView(_ view: DragView, context: Context) {
    view.onDoubleClick = onDoubleClick
  }

  final class DragView: NSView {
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
      if event.clickCount == 2 {
        onDoubleClick?()
      } else {
        window?.performDrag(with: event)
      }
    }
  }
}
