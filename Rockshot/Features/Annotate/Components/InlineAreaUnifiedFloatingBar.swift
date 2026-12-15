//
//  InlineAreaUnifiedFloatingBar.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AnnotateState、InlineAreaAnnotateSession、InlineAreaAnnotateSession+Handoffs 与 RecordingOutputMode，复用 InlineAreaToolbarMetrics 等基础胶囊组件。
 * [OUTPUT]: 提供 InlineAreaUnifiedFloatingBar（选区单行统一悬浮胶囊工具条：拖动柄 + 标注工具 + 撤销重做 + 录视频/录GIF/长截图/OCR/翻译/贴图/美化编辑器 + 取消/复制/完成）。
 * [POS]: QQ/PixPin 风格选区轻量悬浮控制条，替换原先分散的顶/底横条与侧边竖条。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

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
    let groups = toolbarLayout.displayGroups

    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: InlineAreaToolbarMetrics.itemSpacing) {
        InlineAreaMoveHandle()
          .gesture(moveGesture)

        InlineAreaDivider()

        ForEach(Array(groups.enumerated()), id: \.offset) { index, tools in
          if index > 0 {
            InlineAreaDivider()
          }
          InlineAreaToolGroup(tools: tools, selectedTool: session.state.selectedTool) { tool in
            session.state.activateTool(tool)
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
          icon: "arrow.uturn.backward",
          tooltip: L10n.Common.withShortcut(L10n.Common.undo, "⌘Z"),
          isEnabled: session.state.canUndo && !session.state.agent.isRunning
        ) {
          session.state.undo()
        }

        InlineAreaIconButton(
          icon: "arrow.uturn.forward",
          tooltip: L10n.Common.withShortcut(L10n.Common.redo, "⇧⌘Z"),
          isEnabled: session.state.canRedo && !session.state.agent.isRunning
        ) {
          session.state.redo()
        }

        InlineAreaDivider()

        // Cross-mode capture & beautify handoffs (PixPin-style unified bar).
        InlineAreaIconButton(
          icon: "video",
          tooltip: isChinese ? "直接录制当前选区视频（按住 ⌥ 点击可先打开录前设置）" : "Record Selected Region as Video Immediately (⌥-Click for Setup)",
          isEnabled: session.canStartRecording
        ) {
          session.startRecording(outputMode: .video, autoStart: !NSEvent.modifierFlags.contains(.option))
        }

        InlineAreaIconButton(
          icon: "record.circle",
          tooltip: isChinese ? "直接录制当前选区动图 GIF（按住 ⌥ 点击可先打开录前设置）" : "Record Selected Region as GIF Immediately (⌥-Click for Setup)",
          isEnabled: session.canStartRecording
        ) {
          session.startRecording(outputMode: .gif, autoStart: !NSEvent.modifierFlags.contains(.option))
        }

        InlineAreaIconButton(
          icon: "arrow.up.and.down",
          tooltip: session.state.annotations.isEmpty
            ? L10n.Actions.scrollingCapture
            : L10n.AnnotateUI.scrollingCaptureDisabledAfterAnnotating,
          isEnabled: session.canStartScrollingCapture
        ) {
          session.startScrollingCapture()
        }

        InlineAreaIconButton(
          icon: "text.viewfinder",
          tooltip: L10n.Actions.captureTextOCR,
          isEnabled: !session.isIntelligenceBusy
        ) {
          session.recognizeTextAndCopy()
        }

        InlineAreaIconButton(
          icon: "translate",
          tooltip: L10n.Translate.bobWindowTitle,
          isEnabled: !session.isIntelligenceBusy
        ) {
          session.recognizeTextAndTranslate()
        }

        InlineAreaIconButton(
          icon: "pin",
          tooltip: L10n.Common.withShortcut(L10n.PreferencesQuickAccess.pinToScreenAction, "⌘T"),
          isEnabled: !session.isIntelligenceBusy
        ) {
          Task { await session.finishAndPin() }
        }

        InlineAreaIconButton(
          icon: "paintbrush",
          tooltip: isChinese ? "在美化编辑器中展开背景与完整功能" : "Open Beautify & Background Studio",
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
          icon: "doc.on.doc",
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
}
