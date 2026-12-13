//
//  AnnotateToolbarView.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotateState（只读快照 + 动作）；依赖 AnnotateToolbarLayout（用户钉住的槽位）、
//           AnnotateToolFamilyButton、AnnotateImageToolbarMenuButton、ToolbarButton、
//           AnnotateToolbarCustomizeSheet
//  [OUTPUT]: 提供 AnnotateToolbarView、AnnotateToolbarSnapshot、AnnotateToolbarCollapseLayout，
//            以及 AnnotateToolbarCollapsibleItem 的「添加图片」通知扩展
//  [POS]: 标注窗口顶栏。左：裁剪 / 背景 / 图像菜单；中：选择 + 钉住的槽位 + 更多；右：撤销重做与完成。
//         宽度不够时钉住的槽位从末尾折进「更多」；「更多」末尾与右键菜单打开自定义面板
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

private enum AnnotateToolbarActionRegistration: Equatable {
  case annotateDefault
  case crop
  case cutOut
}

/// Everything the toolbar displays, captured as plain values.
///
/// `AnnotateState` publishes far more often than the toolbar changes — during a live window
/// resize the canvas updates `fitScale`/`baseCanvasDisplaySize` every frame. Rendering from this
/// snapshot through `.equatable()` turns each of those publishes into one cheap comparison
/// instead of re-evaluating ~15 glass buttons.
nonisolated struct AnnotateToolbarSnapshot: Equatable {
  var selectedTool: AnnotationToolType
  var editorMode: AnnotateState.EditorMode
  var showSidebar: Bool
  var canUndo: Bool
  var canRedo: Bool
  var isCombineMode: Bool
  var isCropActive: Bool
  var isCutOutActive: Bool
  var cutOutMode: CutOutMode
  var hasCutOutPreview: Bool

  @MainActor
  init(_ state: AnnotateState) {
    selectedTool = state.selectedTool
    editorMode = state.editorMode
    showSidebar = state.showSidebar
    canUndo = state.canUndo
    canRedo = state.canRedo
    isCombineMode = state.isCombineMode
    isCropActive = state.isCropActive
    isCutOutActive = state.isCutOutActive
    cutOutMode = state.cutOutMode
    hasCutOutPreview = state.cutOutPreviewStrip != nil
  }
}

/// Top toolbar containing all annotation tools
struct AnnotateToolbarView: View {
  @ObservedObject var state: AnnotateState
  @AppStorage(PreferencesKeys.annotateToolbarPinnedSlots) private var layout = AnnotateToolbarLayout.default
  @State private var isCustomizing = false

  var body: some View {
    AnnotateToolbarContent(
      state: state,
      snapshot: AnnotateToolbarSnapshot(state),
      layout: layout,
      onCustomize: { [binding = $isCustomizing] in binding.wrappedValue = true }
    )
    .equatable()
    .sheet(isPresented: $isCustomizing) {
      AnnotateToolbarCustomizeSheet()
    }
    .alert(
      L10n.AnnotateUI.backgroundCutoutTitle,
      isPresented: Binding(
        get: { state.cutoutErrorMessage != nil },
        set: { if !$0 { state.cutoutErrorMessage = nil } }
      )
    ) {
      Button(L10n.Common.ok, role: .cancel) {}
    } message: {
      Text(state.cutoutErrorMessage ?? L10n.AnnotateUI.unableToRemoveBackground)
    }
  }
}

/// Toolbar body. Reads only from `snapshot`; `state` is used for actions and is deliberately not
/// observed, so this view re-renders only when the snapshot changes.
private struct AnnotateToolbarContent: View, Equatable {
  let state: AnnotateState
  let snapshot: AnnotateToolbarSnapshot
  let layout: AnnotateToolbarLayout
  /// Not compared: it only flips the sheet binding owned by `AnnotateToolbarView`.
  let onCustomize: () -> Void

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.state === rhs.state && lhs.snapshot == rhs.snapshot && lhs.layout == rhs.layout
  }

  var body: some View {
    HStack(spacing: WindowSpacingConfiguration.default.toolbarItemSpacing) {
      // Crop / sidebar / cut out / transform stay pinned on the left and the actions on the
      // right. Drawing tools that do not fit collapse, from the end, into a "More" menu.
      captureToolsGroup
        .fixedSize()
        .layoutPriority(1)

      ToolbarDivider()

      // Width tracking lives inside the row: resizing re-renders only the row, and only when
      // the number of visible tools actually changes.
      AnnotateToolbarCollapsibleRow(
        state: state,
        items: collapsibleItems,
        overflowItems: activeLayout.overflow,
        selectedTool: snapshot.selectedTool,
        onCustomize: onCustomize,
        leading: { annotationToolButton(for: .selection) },
        item: { collapsibleItemButton($0) },
        trailing: { undoRedoGroup }
      )

      registeredActionButtons
        .fixedSize()
        .layoutPriority(1)
    }
    .liquidGlassGroup(spacing: Spacing.xs)
    .contextMenu {
      Button(L10n.AnnotateUI.customizeToolbarEllipsis, action: onCustomize)
    }
    .windowTrafficLightsInset()
    .windowToolbarPadding()
    .animation(.easeInOut(duration: 0.16), value: activeActionRegistration)
  }

  // MARK: - Tool Groups

  /// 整图操作：裁剪与背景高频，常驻；其余（添加图片、剪切、旋转翻转、移除背景）收进「图像」菜单。
  private var captureToolsGroup: some View {
    HStack(spacing: 4) {
      ToolbarButton(
        icon: AnnotationToolType.crop.icon,
        isSelected: snapshot.selectedTool == .crop,
        activeGlassTint: nil
      ) {
        state.beginCropInteraction()
      }
      .tip(AnnotateToolbarHelp.text(L10n.AnnotateUI.crop, tool: .crop))
      .accessibilityLabel(L10n.AnnotateUI.crop)

      ToolbarButton(
        // 相框图标：外框是背景，里面是图。一眼看出「给图加画框或背景」。
        icon: "lucide.image-framed",
        isSelected: snapshot.showSidebar,
        activeGlassTint: nil
      ) {
        state.toggleSidebarVisibility()
      }
      .tip(L10n.AnnotateBackdrop.backgroundTool)
      .accessibilityLabel(L10n.AnnotateBackdrop.backgroundTool)

      AnnotateImageToolbarMenuButton(state: state, isCutOutSelected: snapshot.selectedTool == .cutOut)
        .tip(L10n.AnnotateUI.imageMenu)
        .accessibilityLabel(L10n.AnnotateUI.imageMenu)
    }
  }

  /// 拼图模式不读用户布局：combineItems 与默认布局的 pinned 相同。
  private var activeLayout: AnnotateToolbarLayout {
    snapshot.isCombineMode ? .default : layout
  }

  /// Tools after Selection, in the order they collapse from (last item first).
  private var collapsibleItems: [AnnotateToolbarCollapsibleItem] {
    snapshot.isCombineMode ? AnnotateToolbarCollapsibleItem.combineItems : layout.pinned
  }

  @ViewBuilder
  private func collapsibleItemButton(_ item: AnnotateToolbarCollapsibleItem) -> some View {
    switch item {
    case .family(let family):
      AnnotateToolFamilyButton(
        state: state,
        family: family,
        selectedTool: snapshot.selectedTool,
        isEnabled: snapshot.editorMode != .mockup
      )
    case .tool(let tool):
      annotationToolButton(for: tool)
    }
  }

  @ViewBuilder
  private func annotationToolButton(for tool: AnnotationToolType) -> some View {
    ToolbarButton(
      icon: tool.icon,
      isSelected: snapshot.selectedTool == tool,
      activeGlassTint: nil
    ) {
      state.activateTool(tool)
    }
    .tip(AnnotateToolbarHelp.text(tool.displayName, tool: tool))
    .accessibilityLabel(tool.displayName)
    .disabled(snapshot.editorMode == .mockup && tool != .selection)
    .opacity(snapshot.editorMode == .mockup && tool != .selection ? 0.4 : 1)
  }

  private var undoRedoGroup: some View {
    HStack(spacing: 4) {
      ToolbarButton(icon: "lucide.undo-2", isSelected: false) {
        state.undo()
      }
      .tip("\(L10n.Common.undo)  ⌘Z")
      .accessibilityLabel(L10n.Common.undo)
      .disabled(!snapshot.canUndo)

      ToolbarButton(icon: "lucide.redo-2", isSelected: false) {
        state.redo()
      }
      .tip("\(L10n.Common.redo)  ⇧⌘Z")
      .accessibilityLabel(L10n.Common.redo)
      .disabled(!snapshot.canRedo)
    }
  }

  private var activeActionRegistration: AnnotateToolbarActionRegistration {
    if snapshot.selectedTool == .crop && snapshot.isCropActive {
      return .crop
    }
    if snapshot.selectedTool == .cutOut && snapshot.isCutOutActive {
      return .cutOut
    }

    return .annotateDefault
  }

  @ViewBuilder
  private var registeredActionButtons: some View {
    switch activeActionRegistration {
    case .annotateDefault:
      annotateActionButtons
        .transition(.move(edge: .trailing))
    case .crop:
      cropActionButtons
        .transition(.move(edge: .trailing))
    case .cutOut:
      cutOutActionButtons
        .transition(.move(edge: .trailing))
    }
  }

  private var annotateActionButtons: some View {
    HStack(spacing: 8) {
      Button(L10n.Common.saveAs) {
        saveAs()
      }
      .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))

      Button(L10n.Common.copy) {
        copyAndClose()
      }
      .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))
      .tip("\(L10n.AnnotateUI.copyToClipboard) (↩ / ⌘↩)")

      Button(L10n.Common.done) {
        done()
      }
      .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))
      .tip("\(L10n.Common.done) (⌘S)")
    }
  }

  private var cropActionButtons: some View {
    HStack(spacing: 8) {
      Button("\(L10n.Common.restore) \(L10n.Common.original)") {
        state.revertCropToOriginalBounds()
      }
      .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))
      .tip("\(L10n.Common.restore) \(L10n.Common.original)")

      Button(L10n.Common.cancel) {
        state.cancelCrop()
      }
      .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))

      Button(L10n.Common.apply) {
        state.confirmCropInteraction()
      }
      .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))
    }
  }

  private var cutOutActionButtons: some View {
    HStack(spacing: 8) {
      Button(L10n.Common.cancel) {
        state.cancelCutOut()
      }
      .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))

      Button(snapshot.cutOutMode == .remove ? L10n.AnnotateUI.cutOut : L10n.AnnotateUI.cutOutInsert) {
        state.commitCutOut()
      }
      .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))
      .disabled(!snapshot.hasCutOutPreview)
      .opacity(!snapshot.hasCutOutPreview ? 0.4 : 1)
    }
  }

  // MARK: - Actions

  private func saveAs() {
    if snapshot.isCombineMode {
      guard let window = NSApp.keyWindow else { return }
      NotificationCenter.default.post(name: .annotateSave, object: window)
    } else {
      AnnotateExporter.saveAs(state: state, closeWindow: true)
    }
  }

  private func copyAndClose() {
    guard let window = NSApp.keyWindow else { return }
    NotificationCenter.default.post(name: .annotateCopyAndClose, object: window)
  }

  private func done() {
    // Post save notification — controller handles silent save + cache + QA refresh + close
    guard let window = NSApp.keyWindow else { return }
    NotificationCenter.default.post(name: .annotateSave, object: window)
  }
}

// MARK: - Collapsible Tools

extension AnnotateToolbarCollapsibleItem {
  static func postAddImage() {
    guard let window = NSApp.keyWindow else { return }
    NotificationCenter.default.post(name: .annotateAddImage, object: window)
  }

  static func postAddImageFromClipboard() {
    guard let window = NSApp.keyWindow else { return }
    NotificationCenter.default.post(name: .annotateAddImageFromClipboard, object: window)
  }
}

/// Width math for the collapsible row. Toolbar buttons have fixed sizes, so the visible count is
/// computed arithmetically instead of measuring each button (no layout feedback, no flicker).
enum AnnotateToolbarCollapseLayout {
  static let itemSpacing: CGFloat = 4

  private static let button = ControlMetrics.toolbarButton
  /// `ToolbarButton` with `showsMenuIndicator`: glyph (button - 4) + leading 2 + chevron + trailing 4.
  private static let overflowButton = (button - 4) + 2 + ToolbarButton.menuIndicatorWidth + 4
  /// Toolbar item spacing + divider (1 + 2×4 padding) + spacing + undo/redo pair.
  private static let trailingGroups: CGFloat = {
    let spacing = WindowSpacingConfiguration.default.toolbarItemSpacing
    return spacing + 9 + spacing + (button * 2 + itemSpacing)
  }()

  static func slotCapacity(availableWidth: CGFloat) -> Int {
    let fixedWidth = button + trailingGroups + itemSpacing + overflowButton
    let stride = itemSpacing + button
    guard stride > 0, availableWidth + 0.001 >= fixedWidth else { return 0 }
    return max(0, Int(floor((availableWidth - fixedWidth + 0.001) / stride)))
  }

  static func visibleCount(items: [AnnotateToolbarCollapsibleItem], availableWidth: CGFloat) -> Int {
    min(items.count, slotCapacity(availableWidth: availableWidth))
  }
}

/// The collapsible middle section of the toolbar. It owns the width tracking: geometry changes
/// on every resize frame, but state is written only when the visible-tool count crosses a
/// threshold, so the parent toolbar never re-renders during a resize and this row re-renders
/// only a handful of times across the whole drag.
private struct AnnotateToolbarCollapsibleRow<Leading: View, Item: View, Trailing: View>: View {
  let state: AnnotateState
  let items: [AnnotateToolbarCollapsibleItem]
  /// 用户没钉住的槽位，排在因宽度折叠的槽位之后。
  let overflowItems: [AnnotateToolbarCollapsibleItem]
  let selectedTool: AnnotationToolType
  let onCustomize: () -> Void
  @ViewBuilder let leading: () -> Leading
  @ViewBuilder let item: (AnnotateToolbarCollapsibleItem) -> Item
  @ViewBuilder let trailing: () -> Trailing

  /// `nil` until first measured: everything is shown. Depends only on width so pinning/unpinning
  /// tools updates immediately without waiting on an `onChange(of: items)` pass.
  @State private var slotCapacity: Int?

  var body: some View {
    let count = min(slotCapacity ?? items.count, items.count)
    let visible = items.prefix(count)
    let collapsed = Array(items.dropFirst(count))
    let overflow = collapsed + overflowItems

    Color.clear
      .frame(maxWidth: .infinity)
      .frame(height: ControlMetrics.toolbarButton)
      .background(
        GeometryReader { proxy in
          Color.clear
            .onAppear { widthDidChange(proxy.size.width) }
            .onChange(of: proxy.size.width) { widthDidChange($0) }
        }
      )
      // Overlay so the row's content never feeds back into the measured width.
      .overlay(alignment: .leading) {
        HStack(spacing: WindowSpacingConfiguration.default.toolbarItemSpacing) {
          HStack(spacing: AnnotateToolbarCollapseLayout.itemSpacing) {
            leading()

            ForEach(visible) { entry in
              item(entry)
            }

            AnnotateToolbarOverflowButton(
              state: state,
              items: overflow,
              collapsedCount: collapsed.count,
              selectedTool: selectedTool,
              onCustomize: onCustomize
            )
            .tip(L10n.Common.more)
            .accessibilityLabel(L10n.Common.more)
          }

          ToolbarDivider()

          trailing()
        }
        .fixedSize()
      }
  }

  private func widthDidChange(_ width: CGFloat) {
    let newCapacity = AnnotateToolbarCollapseLayout.slotCapacity(availableWidth: width)
    guard newCapacity != slotCapacity else { return }
    // Snap rather than animate: an animated change would run glass morphing mid-resize.
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      slotCapacity = newCapacity
    }
  }
}

/// "More" pull-down holding collapsed tools. When the active tool lives in the menu, the button
/// takes that tool's glyph and selected state so the current tool stays visible.
private struct AnnotateToolbarOverflowButton: View {
  /// Not observed: the glyph depends only on `selectedTool`, and the menu reads live state when
  /// it opens.
  let state: AnnotateState
  let items: [AnnotateToolbarCollapsibleItem]
  /// 前 collapsedCount 项是因宽度折叠的槽位，其后是用户没钉住的槽位；两段之间画分隔线。
  let collapsedCount: Int
  let selectedTool: AnnotationToolType
  let onCustomize: () -> Void

  @State private var anchor = MenuAnchor()
  @State private var isMenuOpen = false

  private var collapsedSelectedTool: AnnotationToolType? {
    items.contains { $0.tools.contains(selectedTool) } ? selectedTool : nil
  }

  var body: some View {
    ToolbarButton(
      icon: collapsedSelectedTool?.icon ?? "lucide.ellipsis",
      isSelected: collapsedSelectedTool != nil || isMenuOpen,
      activeGlassTint: nil,
      showsMenuIndicator: true
    ) {
      presentMenu()
    }
    .background(MenuAnchorView(anchor: anchor))
  }

  private func presentMenu() {
    guard let view = anchor.view else { return }
    let menu = NSMenu()
    menu.autoenablesItems = false

    for (index, item) in items.enumerated() {
      // 每个折叠的槽位自成一段；未钉住的槽位前再隔一道。
      let startsSection = index > 0 && index <= collapsedCount
      if startsSection {
        menu.addItem(.separator())
      }
      for tool in item.tools {
        menu.addItem(AnnotateToolbarHelp.menuItem(
          for: tool,
          state: state,
          isEnabled: !(state.editorMode == .mockup && tool != .selection)
        ))
      }
    }

    if !items.isEmpty {
      menu.addItem(.separator())
    }
    menu.addItem(ClosureMenuItem(title: L10n.AnnotateUI.customizeToolbarEllipsis, keyEquivalent: "", handler: onCustomize))

    isMenuOpen = true
    let origin = NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4)
    menu.popUp(positioning: nil, at: origin, in: view)
    isMenuOpen = false
  }
}
