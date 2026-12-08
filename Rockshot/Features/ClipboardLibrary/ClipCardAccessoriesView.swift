//
//  ClipCardAccessoriesView.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem；ClipVisualStyle 与 ClipThumbnailCache（预光栅化类型角标、应用小图标与凭证图标缓存）；
//           TooltipController；L10n.ClipboardLibrary；AppKit（NSApp.currentEvent / NSColor / NSImage）
//  [OUTPUT]: ClipKindBadge、ClipTagChips、ClipAppIcon、ClipSecretWarningBadge、
//            ClipSelectionCheckbox、ClipShortcutHint、ClipReuseCountBadge、ClipCopiedBadge、
//            ClipPressStyle、ClipHoverButton
//  [POS]: 从 ClipCardView.swift 拆出的网格卡片、列表行、分栏预览与大预览共享视觉徽章及微交互按钮零件。
//         所有常驻徽章均固定尺寸且零 NSTrackingArea，悬停微按钮仅在当前激活单行按需挂载，确保 100% 零悬停抖动。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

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
