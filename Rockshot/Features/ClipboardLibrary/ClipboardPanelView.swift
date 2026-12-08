//
//  ClipboardPanelView.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（含 +PasteStack 与 +CaptureGuard）；ClipCardView / ClipRowView / ClipPreviewView / ClipLightboxView / ClipTagEditorView / ClipItemContextMenu / ClipSmartTokenBar / ClipboardPanelChromeViews；
//           PasteQueueManager（连续收集开关态）；ClipboardLibraryPreferences；AppToastManager；
//           PreferencesWindowController（打开设置）；ClipboardMonitor.readAccess + ClipboardAccess（授权横幅）
//  [OUTPUT]: ClipboardPanelView（面板根视图）
//  [POS]: 剪贴板面板的布局层：顶栏（搜索框 + 来源筛选 + 多选开关 + 连续收集开关 + 工具按钮 + 含收录模式与保留时长的齿轮菜单）、左侧分组分类与标签、
//         按天分组（含全选当天）的网格或列表、底部多选操作栏（含加入粘贴栈与放入中转架）与快捷键循环提示、
//         预览 / 灯箱 / 标签编辑 / 自定义确认弹窗浮层。外壳辅助组件拆在 ClipboardPanelChromeViews.swift。
//         收藏、标签、来源靠点选筛选；搜索框占位符给出智能令牌示例，敲 `/` 时顶栏下方出现令牌补全条。
//         键盘事件不在这里处理，由 ClipboardPanel 统一转发给视图模型。
//         卡片/行的主单击与拖拽在各自内部兄弟层处理，不在容器外包 onTapGesture / onDrag。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import SwiftUI

struct ClipboardPanelView: View {
  @ObservedObject var viewModel: ClipboardPanelViewModel
  @FocusState private var searchFocused: Bool
  @ObservedObject private var monitor = ClipboardMonitor.shared
  @ObservedObject private var stack = PasteQueueManager.shared
  @AppStorage(PreferencesKeys.clipboardLibraryRetentionDays)
  private var retentionDays = ClipboardLibraryPreferences.defaultRetentionDays

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider().opacity(0.4)
      smartTokenBar
      if let calc = viewModel.quickCalculation {
        ClipQuickMathBanner(calculation: calc) {
          _ = viewModel.activateQuickCalculation()
        }
        Divider().opacity(0.4)
      }
      if !monitor.readAccess.canCapture {
        accessBanner
        Divider().opacity(0.4)
      }
      HStack(spacing: 0) {
        sidebar
        Rectangle()
          .fill(Color.primary.opacity(0.08))
          .frame(width: 0.5)
        content
          .overlay(alignment: .bottom) { bottomOverlayBar }
          .animation(.easeOut(duration: 0.16), value: viewModel.isSelectionActive)
          .animation(.easeOut(duration: 0.14), value: viewModel.isHotkeyCycling)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.ultraThinMaterial)
    .background(Color(nsColor: .windowBackgroundColor).opacity(0.48))
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.11), lineWidth: 1)
    )
    .overlay { overlays }
    .environment(\.usesNonActivatingHoverTracking, true)
    .onAppear { searchFocused = true }
    .onReceive(NotificationCenter.default.publisher(for: .clipboardPanelDidShow)) { _ in
      searchFocused = true
      monitor.refreshReadAccess()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      monitor.refreshReadAccess()
    }
  }

  // ============================================================
  // MARK: - Access banner
  // ============================================================

  /// 未获「始终允许」时，监视器不读剪贴板；这里给出唯一的修复入口。
  private var accessBanner: some View {
    HStack(spacing: 10) {
      Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
      Text(L10n.RockshotSetup.bannerNeedsAccess)
        .font(.system(size: 13.5))
        .lineLimit(1)
      Spacer(minLength: 8)
      Button(L10n.RockshotSetup.bannerAction) { ClipboardAccess.requestOrOpenSettings() }
        .controlSize(.small)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(Color.orange.opacity(0.10))
  }

  // ============================================================
  // MARK: - Smart token bar
  // ============================================================

  /// 搜索词末尾是未敲完的 `/令牌` 时，在顶栏下方列出可补全的令牌；点一下补全并回到搜索框。
  @ViewBuilder
  private var smartTokenBar: some View {
    let suggestions = ClipSmartQueryParser.slashSuggestions(for: viewModel.queryText)
    if !suggestions.isEmpty {
      ClipSmartTokenBar(suggestions: suggestions) { token in
        viewModel.queryText = ClipSmartQueryParser.applying(suggestion: token, to: viewModel.queryText)
        searchFocused = true
      }
      Divider().opacity(0.4)
    }
  }

  // ============================================================
  // MARK: - Header
  // ============================================================

  private var header: some View {
    HStack(spacing: 10) {
      searchField
      sourceMenu
      if viewModel.isPaused {
        Text(monitor.remainingPauseMinutes.map(L10n.ClipboardLibrary.guardPausedMinutes) ?? L10n.ClipboardLibrary.paused)
          .font(.system(size: 11.5, weight: .semibold))
          .padding(.horizontal, 7)
          .padding(.vertical, 2)
          .background(Color.orange.opacity(0.2), in: Capsule())
          .foregroundStyle(.orange)
      }
      toolbarButton(
        "checklist",
        help: viewModel.isSelectionActive ? L10n.ClipboardLibrary.exitMultiSelect : L10n.ClipboardLibrary.multiSelect,
        isOn: viewModel.isSelectionActive
      ) { viewModel.toggleSelectionMode() }
      toolbarButton("square.stack.3d.up.fill", help: L10n.ClipboardLibrary.stackCollect, isOn: stack.isCollecting) {
        viewModel.toggleLiveCollect()
      }
      toolbarButton(
        viewModel.isPaused ? "play.fill" : "pause.fill",
        help: viewModel.isPaused ? L10n.ClipboardLibrary.resume : L10n.ClipboardLibrary.pause,
        isOn: viewModel.isPaused
      ) { viewModel.togglePause() }
      toolbarButton("pin.fill", help: L10n.ClipboardLibrary.pin, isOn: viewModel.isPinned) {
        viewModel.isPinned.toggle()
      }
      HStack(spacing: 2) {
        ClipLayoutSegmentButton(symbol: "square.grid.2x2.fill", help: L10n.ClipboardLibrary.layoutGrid, isOn: viewModel.layout == .grid) {
          viewModel.layout = .grid
        }
        ClipLayoutSegmentButton(symbol: "list.bullet", help: L10n.ClipboardLibrary.layoutList, isOn: viewModel.layout == .list) {
          viewModel.layout = .list
        }
      }
      .padding(2)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.primary.opacity(0.06))
      )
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
        retentionMenu
        Button(viewModel.isPaused ? L10n.ClipboardLibrary.resume : L10n.ClipboardLibrary.guardPause30m) {
          if viewModel.isPaused {
            viewModel.togglePause()
          } else {
            viewModel.pauseFor30Minutes()
          }
        }
        Button(L10n.ClipboardLibrary.guardIgnoreNext) {
          viewModel.ignoreNextCopy()
        }
        Divider()
        Button(L10n.ClipboardLibrary.settings) {
          viewModel.closeRequests.send()
          PreferencesWindowController.shared.show(tab: .clipboard)
        }
        Divider()
        Button(L10n.ClipboardLibrary.guardClearImages, role: .destructive) { viewModel.requestClearImages() }
        Button(L10n.ClipboardLibrary.clearHistory, role: .destructive) { viewModel.requestClearHistory() }
      } label: {
        Image(systemName: "gearshape.fill").font(.system(size: 13.5))
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .tip(L10n.ClipboardLibrary.settings)
    }
    .padding(.horizontal, 14)
    .frame(height: 54)
    // 按钮叠在拖动区上面，照常响应点击；空白处拖动移窗，双击复位。
    .background(ClipboardPanelDragArea(onDoubleClick: { ClipboardPanelController.shared.resetFrame() }))
  }

  private func toolbarButton(_ symbol: String, help: String, isOn: Bool, action: @escaping () -> Void) -> some View {
    ClipToolbarIconButton(symbol: symbol, help: help, isOn: isOn, action: action)
  }

  private var retentionMenu: some View {
    Menu(L10n.ClipboardLibrary.retentionMenuTitle) {
      ForEach(ClipboardRetentionTier.allCases) { tier in
        Button {
          selectRetentionTier(tier)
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
  }

  private func selectRetentionTier(_ tier: ClipboardRetentionTier) {
    ClipboardLibraryPreferences.setRetentionDays(tier.rawValue)
    viewModel.store.enforceRetentionDays()
    AppToastManager.shared.show(
      message: L10n.ClipboardLibrary.retentionUpdatedToast(for: tier),
      style: .info,
      duration: 1.8,
      variant: .compact
    )
  }

  // ============================================================
  // MARK: - Sidebar
  // ============================================================

  /// 侧栏：资料库（全部、收藏、截图）、内容、媒体、文件（子类缩进、为 0 隐藏）、标签。
  private var sidebar: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 2) {
        let visible = viewModel.visibleCategories
        ForEach(ClipFeedCategory.Group.allCases, id: \.self) { group in
          if let title = ClipVisualStyle.title(for: group) {
            sidebarHeader(title)
          }
          ForEach(visible.filter { $0.group == group }) { category in
            sidebarRow(
              icon: category.systemIconName,
              tint: ClipVisualStyle.tint(for: category),
              title: ClipVisualStyle.title(for: category),
              count: viewModel.categoryCounts[category] ?? 0,
              isOn: viewModel.category == category,
              indent: category.isFileSubcategory
            ) { viewModel.category = category }
          }
        }
        if !viewModel.tagFacets.isEmpty {
          sidebarHeader(L10n.ClipboardLibrary.groupTags)
          ForEach(viewModel.tagFacets.prefix(30)) { facet in
            sidebarRow(
              icon: "number", tint: .accentColor, title: facet.value, count: facet.count,
              isOn: viewModel.tagFilter == facet.value, indent: false
            ) {
              viewModel.tagFilter = viewModel.tagFilter == facet.value ? nil : facet.value
            }
          }
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 10)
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

  private func sidebarRow(
    icon: String, tint: Color, title: String, count: Int, isOn: Bool, indent: Bool,
    action: @escaping () -> Void
  ) -> some View {
    ClipSidebarRowButton(
      icon: icon,
      tint: tint,
      title: title,
      count: count,
      isOn: isOn,
      indent: indent,
      action: action
    )
  }

  // ============================================================
  // MARK: - Content
  // ============================================================

  @ViewBuilder
  private var content: some View {
    if viewModel.flatItems.isEmpty {
      emptyState
    } else {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
            ForEach(viewModel.sections) { section in
              Section {
                sectionBody(section)
              } header: {
                ClipSectionHeader(section: section, viewModel: viewModel)
              }
            }
          }
          .padding(12)
          // 多选栏、循环提示或轻量上下文捷径条浮在底部，留出底部间距避免遮挡末行。
          .padding(.bottom, (viewModel.isSelectionActive || viewModel.isHotkeyCycling) ? 56 : 34)
        }
        .onChange(of: viewModel.focusedID) { id in
          guard let id else { return }
          withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
        }
      }
      .background(
        GeometryReader { geometry in
          Color.clear
            .onAppear { updateColumns(for: geometry.size.width) }
            .onChange(of: geometry.size.width) { updateColumns(for: $0) }
        }
      )
    }
  }

  /// 内容区宽度减去左右内边距 24，按卡片最小宽度切列。
  private func updateColumns(for width: CGFloat) {
    let columns = ClipboardPanelGeometry.columns(forContentWidth: width - 24)
    if columns != viewModel.gridColumns { viewModel.gridColumns = columns }
  }

  @ViewBuilder
  private func sectionBody(_ section: ClipDaySection) -> some View {
    let highlightWords = viewModel.activeSearchHighlightWords
    switch viewModel.layout {
    case .grid:
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: viewModel.gridColumns),
        spacing: 10
      ) {
        ForEach(section.items) { item in
          ClipCardView(
            item: item,
            isFocused: viewModel.focusedID == item.id,
            isSelected: viewModel.selectedIDs.contains(item.id),
            isSelectionActive: viewModel.isSelectionActive,
            isJustCopied: viewModel.lastCopiedID == item.id,
            shortcutIndex: shortcutIndex(of: item),
            highlightWords: highlightWords,
            actions: itemActions(for: item)
          )
          .id(item.id)
          .contextMenu { ClipItemContextMenu(item: item, viewModel: viewModel) }
        }
      }
    case .list:
      VStack(spacing: 2) {
        ForEach(section.items) { item in
          ClipRowView(
            item: item,
            isFocused: viewModel.focusedID == item.id,
            isSelected: viewModel.selectedIDs.contains(item.id),
            isSelectionActive: viewModel.isSelectionActive,
            isJustCopied: viewModel.lastCopiedID == item.id,
            shortcutIndex: shortcutIndex(of: item),
            actions: itemActions(for: item)
          )
          .id(item.id)
          .contextMenu { ClipItemContextMenu(item: item, viewModel: viewModel) }
        }
      }
    }
  }

  private func itemActions(for item: ClipFeedItem) -> ClipCardActions {
    ClipCardActions(
      primaryTap: { modifiers, clickCount in
        if clickCount == 2, modifiers.isEmpty, !viewModel.isSelectionActive {
          viewModel.activate(item)
        } else {
          viewModel.click(item, modifiers: modifiers)
        }
      },
      toggleSelect: { extend in
        viewModel.toggleSelection(item, extend: extend)
      },
      copy: { viewModel.copy(item) },
      favorite: { viewModel.toggleFavorite(item) },
      delete: { viewModel.requestDelete(item) },
      enlarge: {
        if ClipVisualStyle.isVideo(item) {
          viewModel.focusedID = item.id
          viewModel.previewItem = (viewModel.previewItem?.id == item.id) ? nil : item
        } else {
          viewModel.openLightbox(item)
        }
      },
      dragPayload: { viewModel.dragPayload(startingFrom: item) }
    )
  }

  private func shortcutIndex(of item: ClipFeedItem) -> Int? {
    guard let index = viewModel.flatItems.prefix(9).firstIndex(where: { $0.id == item.id }) else { return nil }
    return index + 1
  }

  /// 整个库为空才显示欢迎文案；否则是筛选或搜索没有命中。
  private var emptyState: some View {
    let libraryIsEmpty = (viewModel.categoryCounts[.all] ?? 0) == 0
    return VStack(spacing: 8) {
      Image(systemName: libraryIsEmpty ? "doc.on.clipboard" : "magnifyingglass")
        .font(.system(size: 30, weight: .light))
        .foregroundStyle(.secondary)
      Text(libraryIsEmpty ? L10n.ClipboardLibrary.emptyTitle : L10n.ClipboardLibrary.noMatches)
        .font(.system(size: 14.5, weight: .semibold))
      if libraryIsEmpty {
        Text(L10n.ClipboardLibrary.emptyMessage)
          .font(.system(size: 12.5))
          .foregroundStyle(.secondary)
      } else if viewModel.hasActiveFilter {
        Button(L10n.ClipboardLibrary.clearFilters) { viewModel.clearFilters() }
          .controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // ============================================================
  // MARK: - Search
  // ============================================================

  /// 顶栏搜索框。标签筛选以胶囊显示在框内，点 × 取消；右侧是结果数与清除按钮。
  private var searchField: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
      if let tag = viewModel.tagFilter {
        ClipFilterChip(title: "#" + tag) { viewModel.tagFilter = nil }
      }
      TextField(L10n.ClipboardLibrary.searchPlaceholderSmart, text: $viewModel.queryText)
        .textFieldStyle(.plain)
        .font(.system(size: 14))
        .focused($searchFocused)
      if viewModel.hasActiveFilter {
        Text("\(viewModel.flatItems.count)")
          .font(.system(size: 11.5, weight: .medium).monospacedDigit())
          .foregroundStyle(.tertiary)
        Button { viewModel.clearFilters() } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 13))
            .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .tip(L10n.ClipboardLibrary.clearFilters)
      }
    }
    .padding(.horizontal, 11)
    .frame(height: 32)
    .frame(minWidth: 220, maxWidth: .infinity)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(searchFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.09), lineWidth: 1)
    )
  }

  /// 来源 App 筛选。选中后按钮显示该 App 图标与名字。
  private var sourceMenu: some View {
    Menu {
      Button(L10n.ClipboardLibrary.filterAllApps) { viewModel.appFilter = nil }
      Divider()
      ForEach(viewModel.appFacets.prefix(30)) { facet in
        Button {
          viewModel.appFilter = facet.value
        } label: {
          if let icon = ClipThumbnailCache.shared.appIcon(bundleID: facet.value) {
            Image(nsImage: Self.menuIcon(icon))
          }
          Text("\(facet.title)  \(facet.count)")
        }
      }
    } label: {
      HStack(spacing: 5) {
        if let key = viewModel.appFilter, let icon = ClipThumbnailCache.shared.appIcon(bundleID: key) {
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
          .fill(viewModel.appFilter == nil ? Color.primary.opacity(0.06) : Color.accentColor.opacity(0.18))
      )
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .tip(L10n.ClipboardLibrary.filterSource)
  }

  private var selectedAppTitle: String {
    guard let key = viewModel.appFilter else { return L10n.ClipboardLibrary.filterSource }
    return viewModel.appFacets.first { $0.value == key }?.title ?? key
  }

  /// 菜单项图标须是 16pt 的 NSImage，SwiftUI 的 resizable 在 NSMenu 里不生效。
  private static func menuIcon(_ icon: NSImage) -> NSImage {
    let small = icon.copy() as? NSImage ?? icon
    small.size = NSSize(width: 16, height: 16)
    return small
  }

  // ============================================================
  // MARK: - Selection bar
  // ============================================================

  @ViewBuilder
  private var bottomOverlayBar: some View {
    if viewModel.isSelectionActive {
      selectionBar
    } else if viewModel.isHotkeyCycling {
      ClipHotkeyCyclingBar()
    } else if !viewModel.flatItems.isEmpty {
      ClipContextualShortcutHUD(hints: viewModel.contextualShortcutsSummary)
    }
  }

  /// 多选时浮在内容区底部：引导或数量、全选/取消全选、收藏、删除、完成。
  private var selectionBar: some View {
    let allSelected = !viewModel.flatItems.isEmpty && viewModel.selectedIDs.count == viewModel.flatItems.count
    let count = viewModel.selectedIDs.count
    return HStack(spacing: 8) {
      if count == 0 {
        Label(L10n.ClipboardLibrary.selectionHint, systemImage: "checklist")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(.secondary)
          .padding(.leading, 4)
      } else {
        Text(L10n.ClipboardLibrary.selectionCount(count))
          .font(.system(size: 13, weight: .semibold).monospacedDigit())
          .padding(.leading, 4)
      }
      Spacer(minLength: 12)
      Button(allSelected ? L10n.ClipboardLibrary.deselectAll : L10n.ClipboardLibrary.selectAll) {
        viewModel.toggleSelectAll()
      }
      .disabled(viewModel.flatItems.isEmpty)
      Button { viewModel.toggleFavoriteSelection() } label: {
        Label(L10n.ClipboardLibrary.favorite, systemImage: "star")
      }
      .disabled(count == 0)
      Button { viewModel.addToPasteStack() } label: {
        Label(L10n.ClipboardLibrary.stackAdd, systemImage: "square.stack.3d.up")
      }
      .disabled(count == 0)
      Button { viewModel.addToDropShelf() } label: {
        Label(L10n.ClipboardLibrary.dropShelfShort, systemImage: "tray.and.arrow.down")
      }
      .disabled(count == 0)
      if viewModel.canOpenSelectionInBento {
        Button { _ = viewModel.openSelectionInBento() } label: {
          Label("拼图对比", systemImage: "rectangle.grid.2x2")
        }
      } else if viewModel.bentoCandidateItems.count == 1, let singleImage = viewModel.bentoCandidateItems.first {
        Button { _ = viewModel.openInSlicer(singleImage) } label: {
          Label("智能切图", systemImage: "scissors")
        }
      }
      Button(role: .destructive) { viewModel.requestDelete() } label: {
        Label(
          count == 0 ? L10n.ClipboardLibrary.delete : L10n.ClipboardLibrary.deleteCount(count),
          systemImage: "trash"
        )
      }
      .tint(.red)
      .disabled(count == 0)
      Button(L10n.ClipboardLibrary.done) { viewModel.clearSelection() }
        .buttonStyle(.borderedProminent)
    }
    .controlSize(.small)
    .padding(.horizontal, 10)
    .frame(height: 40)
    .background(.regularMaterial, in: Radius.rect(Radius.card))
    .overlay(Radius.rect(Radius.card).stroke(Color.primary.opacity(0.1)))
    .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    .padding(10)
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }

  // ============================================================
  // MARK: - Overlays
  // ============================================================

  @ViewBuilder
  private var overlays: some View {
    if let preview = viewModel.previewItem {
      ClipPreviewView(item: preview, viewModel: viewModel)
        .padding(EdgeInsets(top: 60, leading: 196, bottom: 12, trailing: 12))
        .transition(.opacity)
    }
    if let image = viewModel.lightboxItem {
      ClipLightboxView(item: image, viewModel: viewModel)
        .transition(.opacity)
    }
    if let item = viewModel.tagEditorItem {
      ZStack {
        Color.black.opacity(0.2)
        ClipTagEditorView(item: item, viewModel: viewModel)
      }
    }
    if let targets = viewModel.pendingDeletion {
      ClipConfirmDialog(
        title: L10n.ClipboardLibrary.deleteSelectionTitle(targets.count),
        message: L10n.ClipboardLibrary.deleteSelectionMessage,
        confirmTitle: L10n.ClipboardLibrary.delete,
        onConfirm: { viewModel.confirmPendingDeletion() },
        onCancel: { viewModel.pendingDeletion = nil }
      )
    } else if viewModel.isConfirmingClearImages {
      ClipConfirmDialog(
        title: L10n.ClipboardLibrary.guardClearImagesTitle,
        message: L10n.ClipboardLibrary.guardClearImagesMessage,
        confirmTitle: L10n.ClipboardLibrary.guardClearImagesConfirm,
        onConfirm: { viewModel.clearCopiedImages() },
        onCancel: { viewModel.isConfirmingClearImages = false }
      )
    } else if viewModel.isConfirmingClear {
      ClipConfirmDialog(
        title: L10n.ClipboardLibrary.clearConfirmTitle,
        message: L10n.ClipboardLibrary.clearConfirmMessage,
        confirmTitle: L10n.ClipboardLibrary.clearConfirm,
        onConfirm: { viewModel.clearHistory() },
        onCancel: { viewModel.isConfirmingClear = false }
      )
    }
  }
}
