//
//  ClipboardPanelChromeViews.swift
//  Rockshot
//
//  [INPUT]: ClipDaySection / ClipFacet；ClipboardPanelViewModel；ClipboardLibraryPreferences；
//           ClipThumbnailCache；ClipPressStyle；L10n.ClipboardLibrary；
//           AppKit 的 NSView / NSEvent（窗口拖动与双击复位）
//  [OUTPUT]: ClipSectionHeader、ClipToolbarIconButton、ClipLayoutSegmentButton、ClipFilterChip、
//            ClipSidebarRowButton、ClipPanelSidebarContainerView、ClipPanelSidebarView、
//            ClipHotkeyCyclingBar、ClipConfirmDialog、ClipboardPanelDragArea、
//            ClipPanelSourceMenuView、ClipPanelGearMenuView
//  [POS]: 从 ClipboardPanelView.swift 拆出的面板外壳与辅助控件（固定高度零抖动置顶日期头、顶栏工具按钮、Equatable 隔离菜单、
//         侧栏分类行（行间隙与底部空白兼作窗口拖动区）、快捷键循环提示胶囊、自定义高浮层确认弹窗、
//         顶栏/底栏/侧栏空白共用的 AppKit 窗口拖动区）。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

struct ClipSectionHeader: View, Equatable {
  let title: String
  let itemCount: Int
  let isSelectionActive: Bool
  let isFullySelected: Bool
  let onToggleSelectDay: () -> Void
  @State private var isHovering = false

  static func == (lhs: ClipSectionHeader, rhs: ClipSectionHeader) -> Bool {
    lhs.title == rhs.title
      && lhs.itemCount == rhs.itemCount
      && lhs.isSelectionActive == rhs.isSelectionActive
      && lhs.isFullySelected == rhs.isFullySelected
  }

  var body: some View {
    let showsSelectButton = isSelectionActive || isHovering

    // 固定高度 + 按钮常驻占位只切 opacity：彻底消除悬停「今天/昨天」时因高度变化引发的置顶标题抖动。
    HStack(spacing: 7) {
      Text(title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.primary.opacity(0.78))
      Text("\(itemCount)")
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
      Spacer(minLength: 0)
      Button(action: onToggleSelectDay) {
        Text(isFullySelected ? L10n.ClipboardLibrary.deselectDay : L10n.ClipboardLibrary.selectDay)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(isFullySelected ? Color.accentColor : Color.secondary)
          .padding(.horizontal, 8)
          .frame(height: 20)
          .background(
            Capsule(style: .continuous)
              .fill(isFullySelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.07))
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
  @State private var tooltipToken = UUID()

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
  let rowKey: String
  let icon: String
  let tint: Color
  let title: String
  let count: Int
  let isOn: Bool
  let isHovered: Bool
  let indent: Bool
  var pointerTracker: ClipPanelPointerTracker? = nil
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: icon)
          .font(.system(size: indent ? 11.5 : 12.5, weight: .semibold))
          .foregroundStyle(isOn ? tint : tint.opacity(isHovered ? 0.95 : 0.85))
          .frame(width: 16)
        Text(title)
          .font(.system(size: indent ? 12.5 : 13, weight: isOn ? .semibold : .regular))
          .foregroundStyle(isOn ? Color.primary : Color.primary.opacity(isHovered ? 0.95 : 0.82))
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
          .opacity(count > 0 || isOn ? 1 : 0)
      }
      .padding(.leading, indent ? 22 : 10)
      .padding(.trailing, 8)
      .frame(height: indent ? 28 : 30)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(
            isOn
              ? Color.accentColor.opacity(0.16)
              : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
          )
      )
      .background {
        if let pointerTracker {
          GeometryReader { proxy in
            let _ = pointerTracker.recordSidebarRow(
              key: rowKey,
              panelTopLeftRect: proxy.frame(in: .named(ClipPanelCoordinateSpace.panelRoot))
            )
            Color.clear
              .onDisappear { pointerTracker.removeSidebarRow(key: rowKey) }
          }
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.985))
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
  var onDoubleClick: (() -> Void)? = nil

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

// ============================================================
// MARK: - Isolated Header Menus (Zero Focus Re-Diffing)
// ============================================================

struct ClipPanelSourceMenuView: View, Equatable {
  let appFilter: String?
  let appFacets: [ClipFacet]
  let onSelectApp: (String?) -> Void

  static func == (lhs: ClipPanelSourceMenuView, rhs: ClipPanelSourceMenuView) -> Bool {
    lhs.appFilter == rhs.appFilter && lhs.appFacets == rhs.appFacets
  }

  private var selectedAppTitle: String {
    guard let key = appFilter else { return L10n.ClipboardLibrary.filterSource }
    return appFacets.first { $0.value == key }?.title ?? key
  }

  var body: some View {
    Menu {
      Button(L10n.ClipboardLibrary.filterAllApps) { onSelectApp(nil) }
      Divider()
      ForEach(appFacets) { facet in
        Button {
          onSelectApp(facet.value)
        } label: {
          if let icon = ClipThumbnailCache.shared.menuAppIcon(bundleID: facet.value) {
            Image(nsImage: icon)
          }
          Text("\(facet.title)  \(facet.count)")
        }
      }
    } label: {
      HStack(spacing: 5) {
        if let key = appFilter, let icon = ClipThumbnailCache.shared.appIcon(bundleID: key) {
          Image(nsImage: icon).resizable().frame(width: 15, height: 15)
        } else {
          Image(systemName: "app.dashed").font(.system(size: 12.5, weight: .medium))
        }
        Text(selectedAppTitle).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
      }
      .padding(.horizontal, 9)
      .frame(height: 30)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(appFilter == nil ? Color.primary.opacity(0.06) : Color.accentColor.opacity(0.18))
      )
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .tip(L10n.ClipboardLibrary.filterSource)
  }
}

struct ClipPanelGearMenuView: View, Equatable {
  let isPaused: Bool
  let retentionDays: Int
  let onSelectRetentionTier: (ClipboardRetentionTier) -> Void
  let onToggleOrPause30m: () -> Void
  let onIgnoreNext: () -> Void
  let onOpenSettings: () -> Void
  let onClearImages: () -> Void
  let onClearHistory: () -> Void

  static func == (lhs: ClipPanelGearMenuView, rhs: ClipPanelGearMenuView) -> Bool {
    lhs.isPaused == rhs.isPaused && lhs.retentionDays == rhs.retentionDays
  }

  var body: some View {
    Menu {
      Menu(L10n.ClipboardLibrary.guardModeTitle) {
        let currentMode = ClipboardLibraryPreferences.captureMode()
        Button {
          ClipboardLibraryPreferences.setCaptureMode(.all)
        } label: {
          if currentMode == .all {
            Label(L10n.ClipboardLibrary.guardModeAll, systemImage: "checkmark")
          } else {
            Text(L10n.ClipboardLibrary.guardModeAll)
          }
        }
        Button {
          ClipboardLibraryPreferences.setCaptureMode(.light)
        } label: {
          if currentMode == .light {
            Label(L10n.ClipboardLibrary.guardModeLight, systemImage: "checkmark")
          } else {
            Text(L10n.ClipboardLibrary.guardModeLight)
          }
        }
        Button {
          ClipboardLibraryPreferences.setCaptureMode(.collectOnly)
        } label: {
          if currentMode == .collectOnly {
            Label(L10n.ClipboardLibrary.guardModeCollectOnly, systemImage: "checkmark")
          } else {
            Text(L10n.ClipboardLibrary.guardModeCollectOnly)
          }
        }
      }
      Menu(L10n.ClipboardLibrary.retentionMenuTitle) {
        ForEach(ClipboardRetentionTier.allCases) { tier in
          Button {
            onSelectRetentionTier(tier)
          } label: {
            if retentionDays == tier.rawValue {
              Label(L10n.ClipboardLibrary.retentionMenuLabel(for: tier), systemImage: "checkmark")
            } else {
              Text(L10n.ClipboardLibrary.retentionMenuLabel(for: tier))
            }
          }
        }
        if ClipboardLibraryPreferences.retentionTier(for: retentionDays) == nil, retentionDays > 0 {
          Divider()
          Button {} label: {
            Label(L10n.ClipboardLibrary.prefsDays(retentionDays), systemImage: "checkmark")
          }
        }
      }
      Button(isPaused ? L10n.ClipboardLibrary.resume : L10n.ClipboardLibrary.guardPause30m, action: onToggleOrPause30m)
      Button(L10n.ClipboardLibrary.guardIgnoreNext, action: onIgnoreNext)
      Divider()
      Button(L10n.ClipboardLibrary.settings, action: onOpenSettings)
      Divider()
      Button(L10n.ClipboardLibrary.guardClearImages, role: .destructive, action: onClearImages)
      Button(L10n.ClipboardLibrary.clearHistory, role: .destructive, action: onClearHistory)
    } label: {
      Image(systemName: "gearshape.fill")
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(width: 30, height: 28)
        .background(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color.primary.opacity(0.05))
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .tip(L10n.ClipboardLibrary.settings)
  }
}

// ============================================================
// MARK: - Isolated Sidebar (Zero Focus/Hover Re-Evaluation)
// ============================================================

struct ClipPanelSidebarContainerView: View {
  let visibleCategories: [ClipFeedCategory]
  let categoryCounts: [ClipFeedCategory: Int]
  let selectedCategory: ClipFeedCategory
  let tagFacets: [ClipFacet]
  let tagFilter: String?
  @ObservedObject var sidebarHover: ClipSidebarHoverState
  let pointerTracker: ClipPanelPointerTracker
  let onSelectCategory: (ClipFeedCategory) -> Void
  let onToggleTag: (String) -> Void

  var body: some View {
    ClipPanelSidebarView(
      visibleCategories: visibleCategories,
      categoryCounts: categoryCounts,
      selectedCategory: selectedCategory,
      tagFacets: tagFacets,
      tagFilter: tagFilter,
      hoveredSidebarKey: sidebarHover.hoveredSidebarKey,
      pointerTracker: pointerTracker,
      onSelectCategory: onSelectCategory,
      onToggleTag: onToggleTag
    )
    .equatable()
  }
}

struct ClipPanelSidebarView: View, Equatable {
  let visibleCategories: [ClipFeedCategory]
  let categoryCounts: [ClipFeedCategory: Int]
  let selectedCategory: ClipFeedCategory
  let tagFacets: [ClipFacet]
  let tagFilter: String?
  let hoveredSidebarKey: String?
  let pointerTracker: ClipPanelPointerTracker
  let onSelectCategory: (ClipFeedCategory) -> Void
  let onToggleTag: (String) -> Void

  static func == (lhs: ClipPanelSidebarView, rhs: ClipPanelSidebarView) -> Bool {
    lhs.visibleCategories == rhs.visibleCategories
      && lhs.categoryCounts == rhs.categoryCounts
      && lhs.selectedCategory == rhs.selectedCategory
      && lhs.tagFacets == rhs.tagFacets
      && lhs.tagFilter == rhs.tagFilter
      && lhs.hoveredSidebarKey == rhs.hoveredSidebarKey
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(ClipFeedCategory.Group.allCases, id: \.self) { group in
          if let title = ClipVisualStyle.title(for: group) {
            sidebarHeader(title)
          }
          ForEach(visibleCategories.filter { $0.group == group }) { category in
            let key = "cat:" + category.rawValue
            ClipSidebarRowButton(
              rowKey: key,
              icon: category.systemIconName,
              tint: ClipVisualStyle.tint(for: category),
              title: ClipVisualStyle.title(for: category),
              count: categoryCounts[category] ?? 0,
              isOn: selectedCategory == category,
              isHovered: hoveredSidebarKey == key,
              indent: category.isFileSubcategory,
              pointerTracker: pointerTracker
            ) {
              onSelectCategory(category)
            }
          }
        }
        if !tagFacets.isEmpty {
          sidebarHeader(L10n.ClipboardLibrary.groupTags)
          ForEach(tagFacets) { facet in
            let key = "tag:" + facet.value
            ClipSidebarRowButton(
              rowKey: key,
              icon: "number",
              tint: .accentColor,
              title: facet.value,
              count: facet.count,
              isOn: tagFilter == facet.value,
              isHovered: hoveredSidebarKey == key,
              indent: false,
              pointerTracker: pointerTracker
            ) {
              onToggleTag(facet.value)
            }
          }
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      // 行间隙与底部空白处可拖动窗口；行按钮在上层仍先命中。
      .background(ClipboardPanelDragArea())
    }
    .frame(width: 188)
    .background(Color.primary.opacity(0.02))
  }

  private func sidebarHeader(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(.tertiary)
      .padding(.horizontal, 10)
      .padding(.top, 12)
      .padding(.bottom, 3)
  }
}
