//
//  ClipboardPanelView.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（含 +PasteStack、+CaptureGuard、+SmartActions、pointerTracker、actionSink、scrollRequests）；
//           ClipCardView / ClipRowView / ClipInspectorPaneContainerView / ClipPreviewView / ClipLightboxView /
//           ClipTagEditorView / ClipItemContextMenu / ClipSmartTokenBar / ClipboardPanelChromeViews；
//           PasteQueueManager（连续收集开关态）；ClipboardLibraryPreferences；AppToastManager；
//           PreferencesWindowController（打开设置）；ClipboardMonitor.readAccess + ClipboardAccess（授权横幅）
//  [OUTPUT]: ClipboardPanelView（双层材质对比度面板根视图）、ClipPanelFeedListView（真视口虚拟化列表/网格，卡片间隙与留白兼作窗口拖动区）
//  [POS]: 剪贴板面板的布局层：双层表面架构（外框顶栏与左侧栏保持通透毛玻璃，右侧主内容井采用高可读对比底衬）、
//         光学分组顶栏（搜索框限宽 420，中间柔性拖动区把按钮组顶到右侧）、Equatable 隔离侧栏、列表模式可折叠 Raycast 式分栏预览（≥ 520pt 自动展开）、
//         常驻 28pt 底部状态与自适应键帽栏（焦点隔离订阅，同时兼作窗口拖动区）、底部多选/快捷键循环浮层及预览/灯箱/标签编辑/确认弹窗。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import SwiftUI

struct ClipboardPanelView: View {
  private static let splitInspectorMinContentWidth: CGFloat = 520

  @ObservedObject var viewModel: ClipboardPanelViewModel
  @FocusState private var searchFocused: Bool
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var monitor = ClipboardMonitor.shared
  @ObservedObject private var stack = PasteQueueManager.shared
  @AppStorage(PreferencesKeys.clipboardLibraryCaptureMode)
  private var captureModeRaw = ClipboardCaptureMode.all.rawValue
  @AppStorage(PreferencesKeys.clipboardLibraryRetentionDays)
  private var retentionDays = ClipboardLibraryPreferences.defaultRetentionDays
  @AppStorage(PreferencesKeys.clipboardLibraryShowListInspector)
  private var showListInspector = true

  private var captureMode: ClipboardCaptureMode {
    ClipboardCaptureMode(rawValue: captureModeRaw) ?? .all
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      panelHairlineDivider
      smartTokenBar
      if let calc = viewModel.quickCalculation {
        ClipQuickMathBanner(calculation: calc) {
          _ = viewModel.activateQuickCalculation()
        }
        panelHairlineDivider
      }
      if !monitor.readAccess.canCapture {
        accessBanner
        panelHairlineDivider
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
          .fill(Color.primary.opacity(0.09))
          .frame(width: 0.5)

        rightContentWell
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.ultraThinMaterial)
    .background(Color(nsColor: .windowBackgroundColor).opacity(0.46))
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

  private var panelHairlineDivider: some View {
    Rectangle()
      .fill(Color.primary.opacity(0.08))
      .frame(height: 0.5)
  }

  // ============================================================
  // MARK: - Elevated Right Content Well & Docked Footer
  // ============================================================

  private var rightContentWell: some View {
    GeometryReader { wellProxy in
      VStack(spacing: 0) {
        content(wellWidth: wellProxy.size.width)
          .frame(maxWidth: .infinity, maxHeight: .infinity)

        if !viewModel.isSelectionActive && !viewModel.isHotkeyCycling {
          dockedFooterBar
        }
      }
      .frame(width: wellProxy.size.width, height: wellProxy.size.height)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(
      Color(nsColor: .windowBackgroundColor)
        .opacity(colorScheme == .dark ? 0.62 : 0.80)
    )
    .overlay(alignment: .bottom) { floatingBottomBar }
    .animation(.easeOut(duration: 0.16), value: viewModel.isSelectionActive)
    .animation(.easeOut(duration: 0.14), value: viewModel.isHotkeyCycling)
  }

  private var dockedFooterBar: some View {
    VStack(spacing: 0) {
      Rectangle()
        .fill(Color.primary.opacity(0.08))
        .frame(height: 0.5)

      HStack(spacing: 10) {
        Text(statusSummaryText)
          .font(.system(size: 11).monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Spacer(minLength: 8)

        ClipDockedShortcutHintsView(
          viewModel: viewModel,
          focusState: viewModel.pointerTracker.focusState
        )
      }
      .padding(.horizontal, 12)
      .frame(height: 28)
      // 底部状态栏同时是窗口拖动区：整窗只有顶栏可拖时，大手触摸板很难一次够到。
      .background(ClipboardPanelDragArea())
    }
  }

  private var retentionShortLabel: String {
    if let tier = ClipboardLibraryPreferences.retentionTier(for: retentionDays) {
      return L10n.ClipboardLibrary.retentionSegmentLabel(for: tier)
    }
    return L10n.ClipboardLibrary.prefsDays(retentionDays)
  }

  private var statusSummaryText: String {
    let visibleCount = viewModel.flatItems.count
    if viewModel.hasActiveFilter {
      let totalInCategory = viewModel.categoryCounts[viewModel.category] ?? (viewModel.categoryCounts[.all] ?? visibleCount)
      return "\(visibleCount) / \(totalInCategory) 项 · \(retentionShortLabel)"
    }
    return "\(visibleCount) 项 · \(retentionShortLabel)"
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
      panelHairlineDivider
    }
  }

  // ============================================================
  // MARK: - Header (Optical Grouping: 4pt intra-group, 10pt inter-group)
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

      // Finder 工具栏式柔性拖动区：把右侧按钮组顶到右边，中间整段空白都可移窗。
      ClipboardPanelDragArea(onDoubleClick: { ClipboardPanelController.shared.resetFrame() })
        .frame(minWidth: 8, maxWidth: .infinity)

      HStack(spacing: 4) {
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
      }

      HStack(spacing: 4) {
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

        if viewModel.layout == .list {
          ClipToolbarIconButton(
            symbol: "sidebar.trailing",
            help: L10n.ClipboardLibrary.toggleInspector,
            isOn: showListInspector
          ) {
            showListInspector.toggle()
          }
        }
      }

      ClipPanelGearMenuView(
        isPaused: viewModel.isPaused,
        captureMode: captureMode,
        retentionDays: retentionDays,
        onSelectCaptureMode: { ClipboardLibraryPreferences.setCaptureMode($0) },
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
  // MARK: - Content & Split Inspector
  // ============================================================

  @ViewBuilder
  private func content(wellWidth: CGFloat) -> some View {
    if viewModel.flatItems.isEmpty {
      emptyState
    } else if viewModel.layout == .list && showListInspector && wellWidth >= Self.splitInspectorMinContentWidth {
      HStack(spacing: 0) {
        ClipPanelFeedListView(viewModel: viewModel)
          .frame(minWidth: 240, maxWidth: .infinity)

        Rectangle()
          .fill(Color.primary.opacity(0.08))
          .frame(width: 0.5)

        ClipInspectorPaneContainerView(
          viewModel: viewModel,
          focusState: viewModel.pointerTracker.focusState,
          inspectorSync: viewModel.inspectorSync
        )
        .frame(width: 276)
      }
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
    .background(ClipboardPanelDragArea())
  }

  // ============================================================
  // MARK: - Search Field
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
    // 限宽给顶栏腾出拖动区：搜索框占满整行时，窗口只剩按钮缝隙可拖。
    .frame(minWidth: 200, maxWidth: 420)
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
  // MARK: - Floating Selection / Hotkey Cycling Bar
  // ============================================================

  @ViewBuilder
  private var floatingBottomBar: some View {
    if viewModel.isSelectionActive {
      selectionBar
    } else if viewModel.isHotkeyCycling {
      ClipHotkeyCyclingBar()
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
      if viewModel.canCompareSelectedImages {
        Button { _ = viewModel.compareSelectedImages() } label: {
          Label("找茬对比", systemImage: "square.split.2x1")
        }
      }
      if viewModel.canOpenSelectionInBento {
        Button { _ = viewModel.batchOCRSelectedImages() } label: {
          Label("合并识字", systemImage: "doc.text.viewfinder")
        }
        Button { _ = viewModel.openSelectionInBento() } label: {
          Label("拼图对比", systemImage: "rectangle.grid.2x2")
        }
      } else if viewModel.bentoCandidateItems.count == 1, let singleImage = viewModel.bentoCandidateItems.first {
        Button { _ = viewModel.openInSlicer(singleImage) } label: {
          Label("智能切图", systemImage: "scissors")
        }
      }
      if !viewModel.bentoCandidateItems.isEmpty {
        Button { _ = viewModel.exportSelectedImagesAsPDF() } label: {
          Label("导出 PDF", systemImage: "doc.richtext")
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
// MARK: - Docked Footer Shortcut Hints & Virtualized Feed
// ============================================================

private struct ClipDockedShortcutHintsView: View {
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
      .padding(.top, 12)
      .padding(.horizontal, 12)
      .padding(.bottom, (isSelectionActive || viewModel.isHotkeyCycling) ? 56 : 12)
      // 卡片/行间隙与四周留白都是移窗把手；条目本身的点击与拖出走上层交互 overlay，互不冲突。
      .background(ClipboardPanelDragArea(onDoubleClick: { ClipboardPanelController.shared.resetFrame() }))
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
