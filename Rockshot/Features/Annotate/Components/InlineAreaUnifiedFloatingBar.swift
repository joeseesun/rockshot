//
//  InlineAreaUnifiedFloatingBar.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AnnotateState、InlineAreaAnnotateSession、InlineAreaAnnotateSession+Handoffs 与 RecordingOutputMode，复用 InlineAreaToolbarMetrics 等基础胶囊组件。
 * [OUTPUT]: 提供 InlineAreaUnifiedFloatingBar（选区单行统一悬浮胶囊工具条：拖动柄 + 按家族合并的标注工具 + 「更多」 + 撤销重做 + 贴图/美化 + 取消/复制/完成；录视频、录 GIF、长截图、识别文字、翻译收进「更多」）。
 * [POS]: QQ/PixPin 风格选区轻量悬浮控制条，替换原先分散的顶/底横条与侧边竖条。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

/// Non-tool items of the bar below, for `InlineAreaLayout.toolbarPreferredWidth`.
/// Change together with the body when adding or removing a fixed button.
enum InlineAreaUnifiedFloatingBarLayout {
  /// Move grip, More, Undo, Redo, Pin, Beautify, Cancel, Copy, Done.
  static let fixedButtonCount = 9
  /// After the grip, before Undo, before Pin, before Cancel.
  static let fixedDividerCount = 4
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

        InlineAreaDivider()

        // 常用出口常驻；录屏、长截图、识别文字、翻译在「更多」里（各有全局快捷键）。
        InlineAreaIconButton(
          icon: "lucide.pin",
          tooltip: L10n.Common.withShortcut(L10n.PreferencesQuickAccess.pinToScreenAction, "⌘T"),
          isEnabled: !session.isIntelligenceBusy
        ) {
          Task { await session.finishAndPin() }
        }

        InlineAreaIconButton(
          // 与标注编辑器「背景」、悬浮卡片「美化」同一枚相框图标：外框是背景，里面是图。
          icon: "lucide.image-framed",
          tooltip: isChinese ? "美化：加背景与边框（在编辑器中打开）" : "Beautify: add background & frame (opens editor)",
          isEnabled: !session.isIntelligenceBusy
        ) {
          Task { await session.openInStudioEditor() }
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
