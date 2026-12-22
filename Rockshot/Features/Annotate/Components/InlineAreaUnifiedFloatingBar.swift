//
//  InlineAreaUnifiedFloatingBar.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AnnotateState、InlineAreaAnnotateSession、InlineAreaAnnotateSession+Handoffs 与 RecordingOutputMode，复用 InlineAreaToolbarMetrics 等基础胶囊组件。
 * [OUTPUT]: 提供 InlineAreaUnifiedFloatingBar（选区单行统一悬浮胶囊工具条：拖动柄 + 按家族合并的标注工具 + 「更多」 + 撤销重做 + 用户钉住的动作（默认贴图/美化） + 取消/复制/完成），以及 InlineAreaAnnotateSession 的 InlineAnnotateAction 分派（isEnabled / tooltip / perform）。
 * [POS]: QQ/PixPin 风格选区轻量悬浮控制条，替换原先分散的顶/底横条与侧边竖条。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

/// Non-tool items of the bar below, for `InlineAreaLayout.toolbarPreferredWidth`.
/// Change together with the body when adding or removing a fixed button.
enum InlineAreaUnifiedFloatingBarLayout {
  /// Move grip, More, Undo, Redo, Cancel, Copy, Done (pinned actions come on top).
  static let fixedButtonCount = 7
  /// After the grip, before Undo, before Cancel (one more before pinned actions).
  static let fixedDividerCount = 3

  static func buttonCount(for layout: InlineAnnotateToolbarLayout) -> Int {
    fixedButtonCount + layout.pinnedActions.count
  }

  static func dividerCount(for layout: InlineAnnotateToolbarLayout) -> Int {
    fixedDividerCount + (layout.pinnedActions.isEmpty ? 0 : 1)
  }
}

extension InlineAreaAnnotateSession {
  func isEnabled(_ action: InlineAnnotateAction) -> Bool {
    switch action {
    case .recordVideo, .recordGIF: return canStartRecording
    case .scrollingCapture: return canStartScrollingCapture
    case .recognizeText, .translate, .pin, .beautify, .copyWithoutHistory: return !isIntelligenceBusy
    }
  }

  func tooltip(for action: InlineAnnotateAction) -> String {
    let zh = AreaSelectionStyleOption.prefersChinese
    switch action {
    case .recordVideo, .recordGIF:
      return action.title + (zh ? "（按住 ⌥ 点击可先打开录前设置）" : " (⌥-Click for Setup)")
    case .scrollingCapture:
      return state.annotations.isEmpty ? action.title : L10n.AnnotateUI.scrollingCaptureDisabledAfterAnnotating
    case .pin:
      return L10n.Common.withShortcut(action.title, "⌘T")
    case .copyWithoutHistory:
      return L10n.Common.withShortcut(action.title, "⌥⇧⌘C")
    case .recognizeText, .translate, .beautify:
      return action.title
    }
  }

  func perform(_ action: InlineAnnotateAction) {
    let autoStart = !NSEvent.modifierFlags.contains(.option)
    switch action {
    case .recordVideo: startRecording(outputMode: .video, autoStart: autoStart)
    case .recordGIF: startRecording(outputMode: .gif, autoStart: autoStart)
    case .scrollingCapture: startScrollingCapture()
    case .recognizeText: recognizeTextAndCopy()
    case .translate: recognizeTextAndTranslate()
    case .pin: Task { await finishAndPin() }
    case .beautify: Task { await openInStudioEditor() }
    case .copyWithoutHistory: copyCurrentImageWithoutHistory()
    }
  }
}

struct InlineAreaUnifiedFloatingBar<MoveGesture: Gesture>: View {
  @ObservedObject var session: InlineAreaAnnotateSession
  @Binding var toolbarLayout: InlineAnnotateToolbarLayout
  let popoverEdge: Edge
  let maxWidth: CGFloat
  let moveGesture: MoveGesture

  @State private var showsOverflowPopover = false
  @State private var isCustomizingToolbar = false

  private var isChinese: Bool {
    AreaSelectionStyleOption.prefersChinese
  }

  var body: some View {
    let groups = toolbarLayout.displaySlotGroups

    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: InlineAreaToolbarMetrics.itemSpacing) {
        InlineAreaMoveHandle()
          .gesture(moveGesture)

        InlineAreaDivider()

        ForEach(Array(groups.enumerated()), id: \.offset) { index, slots in
          if index > 0 {
            InlineAreaDivider()
          }
          HStack(spacing: InlineAreaToolbarMetrics.groupSpacing) {
            ForEach(slots, id: \.self) { slot in
              slotButton(slot)
            }
          }
        }

        InlineAreaOverflowButton(
          session: session,
          toolbarLayout: $toolbarLayout,
          popoverEdge: popoverEdge,
          showsPopover: $showsOverflowPopover,
          isCustomizing: $isCustomizingToolbar
        )

        InlineAreaDivider()

        InlineAreaIconButton(
          icon: "lucide.undo-2",
          tooltip: L10n.Common.withShortcut(L10n.Common.undo, "⌘Z"),
          isEnabled: session.state.canUndo && !session.state.agent.isRunning
        ) {
          session.state.undo()
        }

        InlineAreaIconButton(
          icon: "lucide.redo-2",
          tooltip: L10n.Common.withShortcut(L10n.Common.redo, "⇧⌘Z"),
          isEnabled: session.state.canRedo && !session.state.agent.isRunning
        ) {
          session.state.redo()
        }

        if !toolbarLayout.pinnedActions.isEmpty {
          InlineAreaDivider()

          ForEach(toolbarLayout.pinnedActions) { action in
            InlineAreaIconButton(
              icon: action.icon,
              tooltip: session.tooltip(for: action),
              isEnabled: session.isEnabled(action)
            ) {
              session.perform(action)
            }
          }
        }

        InlineAreaDivider()

        InlineAreaIconButton(
          icon: "xmark",
          tooltip: L10n.Common.withShortcut(L10n.Common.cancel, "esc")
        ) {
          session.cancel()
        }

        InlineAreaIconButton(
          icon: "lucide.copy",
          tooltip: L10n.Common.withShortcut(L10n.AnnotateUI.copyToClipboard, "⌘C")
        ) {
          session.copyCurrentImage(keepOpen: NSEvent.modifierFlags.contains(.option))
        }

        InlineAreaIconButton(
          icon: "checkmark",
          tooltip: L10n.Common.withShortcut(L10n.Common.done, "⌘S"),
          isEnabled: !session.isIntelligenceBusy,
          isProminent: true
        ) {
          Task { await session.finish() }
        }
      }
      .fixedSize(horizontal: true, vertical: false)
      .liquidGlassGroup(spacing: Spacing.xs)
    }
    .frame(maxWidth: max(0, maxWidth - InlineAreaToolbarMetrics.horizontalPadding * 2))
    .padding(.horizontal, InlineAreaToolbarMetrics.horizontalPadding)
    .padding(.vertical, InlineAreaToolbarMetrics.verticalPadding)
    .inlineAreaPanelChrome(cornerRadius: InlineAreaLayout.toolbarHeight / 2)
    .contextMenu {
      Button(L10n.AnnotateUI.customizeToolbarEllipsis) {
        isCustomizingToolbar = true
        showsOverflowPopover = true
      }
    }
  }

  @ViewBuilder
  private func slotButton(_ slot: InlineAnnotateToolbarSlot) -> some View {
    switch slot {
    case .tool(let tool):
      InlineAreaToolGroup(tools: [tool], selectedTool: session.state.selectedTool) { tool in
        session.state.activateTool(tool)
      }
    case .family(let family):
      AnnotateToolFamilyButton(
        state: session.state,
        family: family,
        selectedTool: session.state.selectedTool,
        isEnabled: true
      )
      .frame(width: InlineAreaChrome.controlSize, height: InlineAreaChrome.controlSize)
    }
  }
}
