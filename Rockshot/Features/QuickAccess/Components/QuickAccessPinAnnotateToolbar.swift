//
//  QuickAccessPinAnnotateToolbar.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AppKit、AnnotateState、InlineAreaToolGroup / AnnotateToolFamilyButton / InlineAreaIconButton /
 *          InlineAreaDivider / InlineAreaPropertiesBar 与 QuickAccessPinAnnotateToolbarLayout。
 * [OUTPUT]: 提供 QuickAccessPinAnnotateTools（钉图原地标注高频工具集）、QuickAccessPinAnnotateToolbarView（与选区悬浮条同源的
 *           LiquidGlass 主工具条 + 上下文属性条）与 QuickAccessPinAnnotateToolbarController（非激活子面板跟随定位）。
 * [POS]: Features/QuickAccess/Components 的钉图外挂标注工具条。挂在钉图窗口外侧（下方优先、贴底自动翻上），不挤占图内空间。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import SwiftUI

nonisolated enum QuickAccessPinAnnotateTools {
  /// 钉图原地标注开放的高频矢量工具（与主标注编辑器、选区悬浮条同一套定义与快捷键）。
  static let supportedTools: Set<AnnotationToolType> = [
    .selection,
    .rectangle, .filledRectangle, .oval,
    .arrow, .line,
    .text,
    .pencil, .highlighter,
    .blur, .spotlight,
    .counter,
  ]

  static let families: [AnnotateToolFamily] = AnnotateToolFamily.toolbarFamilies

  static func sanitizedInitialTool(_ tool: AnnotationToolType) -> AnnotationToolType {
    supportedTools.contains(tool) ? tool : .arrow
  }
}

private final class QuickAccessPinAnnotateToolbarModel: ObservableObject {
  @Published var placement: QuickAccessPinAnnotateToolbarLayout.Placement = .below
  @Published var propertiesContentWidth: CGFloat = 380
  @Published var maxBarWidth: CGFloat = 760
}

private struct QuickAccessPinAnnotateToolbarView: View {
  @ObservedObject var state: AnnotateState
  @ObservedObject var model: QuickAccessPinAnnotateToolbarModel
  let onOpenFullEditor: () -> Void
  let onCopy: () -> Void
  let onCancel: () -> Void
  let onCommit: () -> Void
  let onSizeChange: () -> Void

  var body: some View {
    let showsProperties = state.showsQuickPropertiesBar
    let popoverEdge: Edge = model.placement == .below ? .bottom : .top
    let propertiesWidth = min(max(model.propertiesContentWidth, 240), model.maxBarWidth)

    VStack(spacing: InlineAreaLayout.controlStackSpacing) {
      if model.placement == .above, showsProperties {
        InlineAreaPropertiesBar(
          state: state,
          maxWidth: propertiesWidth,
          popoverEdge: .top,
          onContentWidthChange: updatePropertiesWidth
        )
      }

      mainBar(popoverEdge: popoverEdge)

      if model.placement == .below, showsProperties {
        InlineAreaPropertiesBar(
          state: state,
          maxWidth: propertiesWidth,
          popoverEdge: .bottom,
          onContentWidthChange: updatePropertiesWidth
        )
      }
    }
    .fixedSize()
    .padding(2)
    .onChange(of: state.showsQuickPropertiesBar) { _ in
      DispatchQueue.main.async { onSizeChange() }
    }
    .onChange(of: state.selectedTool) { _ in
      DispatchQueue.main.async { onSizeChange() }
    }
    .onChange(of: state.selectedAnnotationIds) { _ in
      DispatchQueue.main.async { onSizeChange() }
    }
  }

  private func updatePropertiesWidth(_ width: CGFloat) {
    let rounded = ceil(width)
    guard abs(model.propertiesContentWidth - rounded) > 0.5 else { return }
    model.propertiesContentWidth = rounded
    DispatchQueue.main.async { onSizeChange() }
  }

  private func mainBar(popoverEdge _: Edge) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: InlineAreaToolbarMetrics.itemSpacing) {
        InlineAreaToolGroup(tools: [.selection], selectedTool: state.selectedTool) { tool in
          state.activateTool(tool)
        }

        InlineAreaDivider()

        HStack(spacing: InlineAreaToolbarMetrics.groupSpacing) {
          ForEach(QuickAccessPinAnnotateTools.families) { family in
            AnnotateToolFamilyButton(
              state: state,
              family: family,
              selectedTool: state.selectedTool,
              isEnabled: true
            )
            .frame(width: InlineAreaChrome.controlSize, height: InlineAreaChrome.controlSize)
          }
        }

        InlineAreaDivider()

        InlineAreaIconButton(
          icon: "lucide.undo-2",
          tooltip: L10n.Common.withShortcut(L10n.Common.undo, "⌘Z"),
          isEnabled: state.canUndo
        ) {
          state.undo()
        }

        InlineAreaIconButton(
          icon: "lucide.redo-2",
          tooltip: L10n.Common.withShortcut(L10n.Common.redo, "⇧⌘Z"),
          isEnabled: state.canRedo
        ) {
          state.redo()
        }

        InlineAreaDivider()

        InlineAreaIconButton(
          icon: "lucide.maximize-2",
          tooltip: L10n.Common.withShortcut(L10n.SuperPin.openInAnnotate, "⌘E"),
          action: onOpenFullEditor
        )

        InlineAreaIconButton(
          icon: "lucide.copy",
          tooltip: L10n.Common.withShortcut(L10n.SuperPin.copyImage, "⌘C"),
          action: onCopy
        )

        InlineAreaIconButton(
          icon: "xmark",
          tooltip: L10n.Common.withShortcut(L10n.Common.cancel, "esc"),
          action: onCancel
        )

        InlineAreaIconButton(
          icon: "checkmark",
          tooltip: L10n.Common.withShortcut(L10n.Common.done, "↩"),
          isProminent: true,
          action: onCommit
        )
      }
      .fixedSize(horizontal: true, vertical: false)
      .liquidGlassGroup(spacing: Spacing.xs)
    }
    .frame(maxWidth: max(0, model.maxBarWidth - InlineAreaToolbarMetrics.horizontalPadding * 2))
    .padding(.horizontal, InlineAreaToolbarMetrics.horizontalPadding)
    .padding(.vertical, InlineAreaToolbarMetrics.verticalPadding)
    .inlineAreaPanelChrome(cornerRadius: InlineAreaLayout.toolbarHeight / 2)
  }
}

private final class QuickAccessPinAnnotateToolbarPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickAccessPinAnnotateToolbarController {
  private weak var pinWindow: NSWindow?
  private let panel: QuickAccessPinAnnotateToolbarPanel
  private let hostingView: NSHostingView<QuickAccessPinAnnotateToolbarView>
  private let model = QuickAccessPinAnnotateToolbarModel()
  private var observers: [NSObjectProtocol] = []
  private var isClosed = false

  init(
    pinWindow: NSWindow,
    annotateState: AnnotateState,
    onOpenFullEditor: @escaping () -> Void,
    onCopy: @escaping () -> Void,
    onCancel: @escaping () -> Void,
    onCommit: @escaping () -> Void
  ) {
    self.pinWindow = pinWindow
    let panel = QuickAccessPinAnnotateToolbarPanel(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: InlineAreaLayout.toolbarHeight + 4),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = pinWindow.level
    panel.collectionBehavior = pinWindow.collectionBehavior
    panel.becomesKeyOnlyIfNeeded = true
    self.panel = panel

    let model = self.model
    var repositionBlock: (() -> Void)?
    let rootView = QuickAccessPinAnnotateToolbarView(
      state: annotateState,
      model: model,
      onOpenFullEditor: onOpenFullEditor,
      onCopy: onCopy,
      onCancel: onCancel,
      onCommit: onCommit,
      onSizeChange: { repositionBlock?() }
    )
    let hosting = NSHostingView(rootView: rootView)
    hosting.sizingOptions = [.preferredContentSize]
    panel.contentView = hosting
    self.hostingView = hosting

    repositionBlock = { [weak self] in
      self?.reposition()
    }

    installObservers(for: pinWindow)
    pinWindow.addChildWindow(panel, ordered: .above)
    reposition()
    panel.orderFront(nil)
  }

  func reposition() {
    guard !isClosed, let pinWindow else { return }
    let screen = ScreenUtility.screen(containing: pinWindow.frame) ?? pinWindow.screen ?? ScreenUtility.activeScreen()
    let visibleFrame = screen.visibleFrame
    model.maxBarWidth = max(280, visibleFrame.width - 24)

    hostingView.layoutSubtreeIfNeeded()
    let fitting = hostingView.fittingSize
    let toolbarSize = CGSize(
      width: min(max(ceil(fitting.width), 320), model.maxBarWidth),
      height: max(ceil(fitting.height), InlineAreaLayout.toolbarHeight + 4)
    )
    let resolved = QuickAccessPinAnnotateToolbarLayout.frame(
      forPinFrame: pinWindow.frame,
      toolbarSize: toolbarSize,
      visibleFrame: visibleFrame
    )
    if model.placement != resolved.placement {
      model.placement = resolved.placement
      hostingView.layoutSubtreeIfNeeded()
    }
    panel.setFrame(resolved.frame, display: true)
  }

  func close() {
    guard !isClosed else { return }
    isClosed = true
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
    observers.removeAll()
    if let pinWindow {
      pinWindow.removeChildWindow(panel)
    }
    panel.orderOut(nil)
    panel.close()
  }

  private func installObservers(for pinWindow: NSWindow) {
    let center = NotificationCenter.default
    let moveObs = center.addObserver(
      forName: NSWindow.didMoveNotification,
      object: pinWindow,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.reposition() }
    }
    let resizeObs = center.addObserver(
      forName: NSWindow.didResizeNotification,
      object: pinWindow,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.reposition() }
    }
    let screenObs = center.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.reposition() }
    }
    observers = [moveObs, resizeObs, screenObs]
  }
}
