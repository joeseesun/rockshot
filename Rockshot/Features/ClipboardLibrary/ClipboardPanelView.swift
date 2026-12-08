//
//  ClipboardPanelView.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（含 +PasteStack、+CaptureGuard、pointerTracker、actionSink、scrollRequests）；
//           ClipCardView / ClipRowView / ClipPreviewView / ClipLightboxView / ClipTagEditorView / ClipItemContextMenu / ClipSmartTokenBar / ClipboardPanelChromeViews；
//           PasteQueueManager（连续收集开关态）；ClipboardLibraryPreferences；AppToastManager；
//           PreferencesWindowController（打开设置）；ClipboardMonitor.readAccess + ClipboardAccess（授权横幅）
//  [OUTPUT]: ClipboardPanelView（面板根视图）、ClipPanelSidebarView（隔离重绘侧栏）、ClipPanelFeedListView（真视口虚拟化列表/网格）
//  [POS]: 剪贴板面板的布局层：顶栏、Equatable 隔离侧栏、按天分组的真 O(视口) 虚拟化列表/网格、底部多选操作栏与快捷键提示、
//         预览 / 灯箱 / 标签编辑 / 自定义确认弹窗浮层。
//         列表模式直接在 Section 下展开 ForEach（无外层非惰性 VStack），仅挂载视口内 ~15 行；
//         ClipPanelFeedListView 独立订阅 pointerTracker，鼠标滑动绝不重算顶栏与侧栏；仅键盘导航 scrollRequests 驱动无动画即时滚动。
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
        ClipPanelSidebarContainerView(
          visibleCategories: viewModel.visibleCategories,
          categoryCounts: viewModel.categoryCounts,
          selectedCategory: viewModel.category,
          tagFacets: Array(viewModel.tagFacets.prefix(30)),
          tagFilter: viewModel.tagFilter,
          sidebarHover: viewModel.pointerTracker.sidebarHover,
          pointerTracker: viewModel.pointerTracker,
          onSelectCategory: { viewModel.category = $0 },
          onToggleTag: { tag in
            viewModel.tagFilter = viewModel.tagFilter == tag ? nil : tag
          }
        )

        Rectangle()
          .fill(Color.primary.opacity(0.08))
          .frame(width: 0.5)

        content
          .background(Color(nsColor: .windowBackgroundColor).opacity(0.18))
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
    .coordinateSpace(name: ClipPanelCoordinateSpace.panelRoot)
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
      ClipPanelSourceMenuView(
        appFilter: viewModel.appFilter,
        appFacets: Array(viewModel.appFacets.prefix(30)),
        onSelectApp: { viewModel.appFilter = $0 }
      )
      .equatable()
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
      ClipPanelGearMenuView(
        isPaused: viewModel.isPaused,
        retentionDays: retentionDays,
        onSelectRetentionTier: { selectRetentionTier($0) },
        onToggleOrPause30m: {
          if viewModel.isPaused { viewModel.togglePause() } else { viewModel.pauseFor30Minutes() }
        },
        onIgnoreNext: { viewModel.ignoreNextCopy() },
        onOpenSettings: {
          viewModel.closeRequests.send()
          PreferencesWindowController.shared.show(tab: .clipboard)
        },
        onClearImages: { viewModel.requestClearImages() },
        onClearHistory: { viewModel.requestClearHistory() }
      )
      .equatable()
    }
    .padding(.horizontal, 14)
    .frame(height: 54)
    .background(ClipboardPanelDragArea(onDoubleClick: { ClipboardPanelController.shared.resetFrame() }))
  }

  private func toolbarButton(_ symbol: String, help: String, isOn: Bool, action: @escaping () -> Void) -> some View {
    ClipToolbarIconButton(symbol: symbol, help: help, isOn: isOn, action: action)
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
  // MARK: - Content
  // ============================================================

  @ViewBuilder
  private var content: some View {
    if viewModel.flatItems.isEmpty {
      emptyState
    } else {
      ClipPanelFeedListView(viewModel: viewModel)
    }
  }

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
  // MARK: - Search & Source Menu
  // ============================================================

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
      ClipPanelBottomShortcutBar(viewModel: viewModel, focusState: viewModel.pointerTracker.focusState)
    }
  }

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

// ============================================================
// MARK: - Isolated Sidebar (Zero Focus/Hover Re-Evaluation)
// ============================================================

private struct ClipPanelSidebarContainerView: View {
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

// ============================================================
// MARK: - Virtualized Feed List / Grid (Zero Per-Cell NSViews)
// ============================================================

private struct ClipPanelBottomShortcutBar: View {
  let viewModel: ClipboardPanelViewModel
  @ObservedObject var focusState: ClipPanelFocusState

  var body: some View {
    let _ = focusState.focusedID
    ClipContextualShortcutHUD(hints: viewModel.contextualShortcutsSummary)
      .equatable()
  }
}

private struct ClipGridSectionBodyView: View {
  let entries: [ClipFeedIndexedEntry]
  let gridColumns: Int
  let hoveredID: UUID?
  let selectedIDs: Set<UUID>
  let isSelectionActive: Bool
  let lastCopiedID: UUID?
  let shortcuts: [UUID: Int]
  let highlightWords: [String]
  let actionSink: ClipItemActionSink
  @ObservedObject var focusState: ClipPanelFocusState
  let pointerTracker: ClipPanelPointerTracker

  var body: some View {
    let focusedID = focusState.focusedID
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: gridColumns),
      spacing: 10
    ) {
      ForEach(entries) { entry in
        ClipCardView(
          item: entry.item,
          meta: entry.displayMeta,
          isFocused: focusedID == entry.id,
          isHovered: hoveredID == entry.id,
          isSelected: selectedIDs.contains(entry.id),
          isSelectionActive: isSelectionActive,
          isJustCopied: lastCopiedID == entry.id,
          shortcutIndex: shortcuts[entry.id],
          highlightWords: highlightWords,
          actionSink: actionSink,
          pointerTracker: pointerTracker
        )
        .equatable()
      }
    }
  }
}

struct ClipPanelFeedListView: View {
  @ObservedObject var viewModel: ClipboardPanelViewModel
  @ObservedObject var pointerTracker: ClipPanelPointerTracker

  init(viewModel: ClipboardPanelViewModel) {
    self.viewModel = viewModel
    self.pointerTracker = viewModel.pointerTracker
  }

  var body: some View {
    let isList = (viewModel.layout == .list)
    let hoveredID = pointerTracker.hoveredID
    let highlightWords = isList ? [] : viewModel.activeSearchHighlightWords
    let shortcuts = viewModel.shortcutIndices
    let selectedIDs = viewModel.selectedIDs
    let isSelectionActive = viewModel.isSelectionActive
    let lastCopiedID = viewModel.lastCopiedID
    let actionSink = viewModel.actionSink

    ScrollView {
      LazyVStack(
        alignment: .leading,
        spacing: isList ? 2 : 10,
        pinnedViews: [.sectionHeaders]
      ) {
        ForEach(viewModel.sections) { section in
          Section {
            switch viewModel.layout {
            case .grid:
              ClipGridSectionBodyView(
                entries: section.entries,
                gridColumns: viewModel.gridColumns,
                hoveredID: hoveredID,
                selectedIDs: selectedIDs,
                isSelectionActive: isSelectionActive,
                lastCopiedID: lastCopiedID,
                shortcuts: shortcuts,
                highlightWords: highlightWords,
                actionSink: actionSink,
                focusState: pointerTracker.focusState,
                pointerTracker: pointerTracker
              )
            case .list:
              ForEach(section.entries) { entry in
                ClipRowView(
                  item: entry.item,
                  meta: entry.displayMeta,
                  isFocused: false,
                  isHovered: hoveredID == entry.id,
                  isSelected: selectedIDs.contains(entry.id),
                  isSelectionActive: isSelectionActive,
                  isJustCopied: lastCopiedID == entry.id,
                  shortcutIndex: shortcuts[entry.id],
                  tracksGeometry: entry.isListGeometryAnchor,
                  actionSink: actionSink,
                  pointerTracker: pointerTracker
                )
                .equatable()
              }
            }
          } header: {
            ClipSectionHeader(
              title: section.title,
              itemCount: section.entries.count,
              isSelectionActive: isSelectionActive,
              isFullySelected: isSelectionActive ? viewModel.isSectionFullySelected(section) : false,
              onToggleSelectDay: { viewModel.toggleSectionSelection(section) }
            )
            .equatable()
          }
        }
      }
      .padding(12)
      .padding(.bottom, (isSelectionActive || viewModel.isHotkeyCycling) ? 56 : 34)
      .coordinateSpace(name: ClipPanelCoordinateSpace.feedDocument)
    }
    .overlay {
      ClipFeedInteractionOverlayView(viewModel: viewModel, pointerTracker: pointerTracker)
        .equatable()
    }
    .onReceive(viewModel.scrollRequests) { id in
      pointerTracker.scrollItemIntoView(
        id: id,
        index: viewModel.indexOfItem(id: id),
        totalCount: viewModel.flatItems.count
      )
    }
    .background(
      GeometryReader { geometry in
        Color.clear
          .onAppear { updateColumns(for: geometry.size.width) }
          .onChange(of: geometry.size.width) { updateColumns(for: $0) }
      }
    )
  }

  private func updateColumns(for width: CGFloat) {
    let columns = ClipboardPanelGeometry.columns(forContentWidth: width - 24)
    if columns != viewModel.gridColumns { viewModel.gridColumns = columns }
  }
}
