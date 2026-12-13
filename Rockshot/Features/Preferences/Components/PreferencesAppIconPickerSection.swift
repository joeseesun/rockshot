//
//  PreferencesAppIconPickerSection.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppIconManager、AppIconStyle、AppIconUnlockProgress、AppIconStatsCardSheet、
 *           PrefSection、SettingRow、Radius
 * [OUTPUT]: 对外提供 PreferencesAppIconPickerSection（设置 ▸ 通用 中的应用图标选择、三阶解锁进度与战绩卡入口）
 * [POS]: Features/Preferences/Components 成员，挂在 GeneralSettingsView 外观分区下方；
 *        遵守零悬停抖动、无左竖线、就近反馈与 PrefSection 性能规范。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct PreferencesAppIconPickerSection: View {
  @ObservedObject private var iconManager = AppIconManager.shared
  @State private var inspectedStyle: AppIconStyle?
  @State private var statusBannerText: String?
  @State private var showStatsCardSheet = false

  private var visibleIcons: [AppIconStyle] {
    iconManager.visibleCatalog
  }

  private var columns: [GridItem] {
    Array(
      repeating: GridItem(.flexible(), spacing: 10),
      count: min(visibleIcons.count, 4)
    )
  }

  var body: some View {
    PrefSection {
      VStack(alignment: .leading, spacing: 12) {
        headerRow

        LazyVGrid(columns: columns, spacing: 10) {
          ForEach(visibleIcons) { style in
            AppIconOptionCard(
              style: style,
              image: iconManager.previewImage(for: style),
              progress: iconManager.unlockProgress(for: style),
              isSelected: iconManager.selectedIcon == style,
              isInspected: inspectedStyle == style,
              onSelect: { handleCardTap(style) }
            )
          }
        }

        if let target = inspectedStyle {
          unlockDetailPanel(for: target)
        }

        if let banner = statusBannerText {
          HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(.green)
              .font(.system(size: 12))
            Text(banner)
              .font(.system(size: 12))
              .foregroundStyle(.secondary)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Radius.rect(Radius.controlS).fill(Color.primary.opacity(0.035)))
          .overlay(Radius.rect(Radius.controlS).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
        }
      }
      .padding(.vertical, 4)

      SettingRow(
        title: "菜单栏图标跟随应用图标",
        description: "切换应用图标时，自动同步为对应风格的菜单栏图标（菜单栏默认风格生效）。"
      ) {
        Toggle("", isOn: Binding(
          get: { iconManager.syncMenuBarIcon },
          set: { iconManager.setSyncMenuBarIcon($0) }
        ))
        .labelsHidden()
      }

      SettingRow(
        title: "个人战绩卡",
        description: "生成带实时截图与复用数据的 Rockshot 战绩海报，分享后立即解锁「工程蓝图」图标。"
      ) {
        Button("生成战绩卡") {
          showStatsCardSheet = true
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
      }
    } header: {
      Text("应用图标")
    }
    .sheet(isPresented: $showStatsCardSheet) {
      AppIconStatsCardSheet()
    }
  }

  private var headerRow: some View {
    HStack(alignment: .firstTextBaseline) {
      Text("点击已解锁图标立即热切，无需重启；点击未解锁图标查看解锁条件。")
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
      Spacer(minLength: 8)
      Text("已解锁 \(iconManager.unlockedCount) / \(visibleIcons.count)")
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
    }
  }

  private func handleCardTap(_ style: AppIconStyle) {
    if iconManager.isUnlocked(style) {
      let switched = iconManager.selectIcon(style)
      inspectedStyle = style == .rockDark ? nil : style
      if switched {
        statusBannerText = "已切换为「\(style.displayName)」图标"
      }
    } else {
      inspectedStyle = (inspectedStyle == style) ? nil : style
      statusBannerText = nil
    }
  }

  @ViewBuilder
  private func unlockDetailPanel(for style: AppIconStyle) -> some View {
    let info = iconManager.unlockProgress(for: style)

    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 10) {
        Image(nsImage: iconManager.previewImage(for: style))
          .resizable()
          .interpolation(.high)
          .antialiased(true)
          .scaledToFit()
          .frame(width: 36, height: 36)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(style.displayName)
              .font(.system(size: 13, weight: .semibold))
            Text(info.isUnlocked ? "已解锁" : style.tierTag)
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(info.isUnlocked ? Color.green : Color.secondary)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(
                Capsule().fill(
                  info.isUnlocked
                    ? Color.green.opacity(0.12)
                    : Color.primary.opacity(0.06)
                )
              )
          }
          Text(style.unlockRuleDescription)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        Spacer(minLength: 8)

        if info.supportsStatsCardFastTrack && !info.isUnlocked {
          Button("生成战绩卡 · 秒解锁") {
            showStatsCardSheet = true
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
        } else if info.isUnlocked && iconManager.selectedIcon != style {
          Button("立即换上") {
            if iconManager.selectIcon(style) {
              statusBannerText = "已切换为「\(style.displayName)」图标"
            }
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
        }
      }

      if !info.isUnlocked {
        VStack(alignment: .leading, spacing: 6) {
          ProgressView(value: info.fraction)
            .progressViewStyle(.linear)
            .tint(Color.accentColor)
          Text(info.summary)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }

      if !info.checklist.isEmpty {
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
          alignment: .leading,
          spacing: 6
        ) {
          ForEach(info.checklist) { item in
            HStack(spacing: 6) {
              Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(item.completed ? Color.green : Color.secondary.opacity(0.6))
              Text(item.title)
                .font(.system(size: 11.5))
                .foregroundStyle(item.completed ? .primary : .secondary)
                .lineLimit(1)
            }
          }
        }
        .padding(.top, 2)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Radius.rect(Radius.controlM).fill(Color.primary.opacity(0.03)))
    .overlay(Radius.rect(Radius.controlM).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
  }
}

// ============================================================
// MARK: - 单个图标卡片（零悬停抖动）
// ============================================================

private struct AppIconOptionCard: View {
  let style: AppIconStyle
  let image: NSImage
  let progress: AppIconUnlockProgress
  let isSelected: Bool
  let isInspected: Bool
  let onSelect: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: onSelect) {
      VStack(spacing: 7) {
        ZStack(alignment: .topTrailing) {
          Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
            .frame(width: 56, height: 56)

          if !progress.isUnlocked {
            Image(systemName: "lock.fill")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.white)
              .frame(width: 18, height: 18)
              .background(Circle().fill(Color.black.opacity(0.65)))
              .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75))
              .offset(x: 2, y: -2)
          } else if isSelected {
            Image(systemName: "checkmark")
              .font(.system(size: 9, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 18, height: 18)
              .background(Circle().fill(Color.accentColor))
              .offset(x: 2, y: -2)
          }
        }

        VStack(spacing: 2) {
          Text(style.displayName)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)

          Text(statusLabel)
            .font(.system(size: 10.5))
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            .lineLimit(1)
        }

        // 固定高度进度条槽位：无论解锁与否，卡片高度完全一致，杜绝布局跳动。
        Group {
          if !progress.isUnlocked {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                  .fill(Color.accentColor.opacity(0.85))
                  .frame(width: max(4, geo.size.width * progress.fraction))
              }
            }
            .frame(height: 3.5)
          } else {
            Color.clear.frame(height: 3.5)
          }
        }
        .padding(.horizontal, 8)
      }
      .padding(.vertical, 10)
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity)
      .background(
        Radius.rect(Radius.controlM).fill(cardFillColor)
      )
      .overlay(
        Radius.rect(Radius.controlM).strokeBorder(cardBorderColor, lineWidth: isSelected ? 1.5 : 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(AppIconCardPressStyle())
    .onHover { hovering in
      isHovering = hovering
      if hovering {
        NSCursor.pointingHand.push()
      } else {
        NSCursor.pop()
      }
    }
    .tip(style.unlockRuleDescription)
  }

  private var statusLabel: String {
    if isSelected { return "当前使用" }
    if progress.isUnlocked { return "点击切换" }
    return "\(Int((progress.fraction * 100).rounded()))% · \(style.tierTag)"
  }

  private var cardFillColor: Color {
    if isSelected {
      return Color.accentColor.opacity(0.09)
    }
    if isInspected || isHovering {
      return Color.primary.opacity(0.05)
    }
    return Color.primary.opacity(0.025)
  }

  private var cardBorderColor: Color {
    if isSelected {
      return Color.accentColor.opacity(0.75)
    }
    if isInspected {
      return Color.accentColor.opacity(0.45)
    }
    if isHovering {
      return Color.primary.opacity(0.18)
    }
    return Color.primary.opacity(0.08)
  }
}

private struct AppIconCardPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.78 : 1.0)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}
