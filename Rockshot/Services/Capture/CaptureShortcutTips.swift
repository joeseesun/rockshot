//
//  CaptureShortcutTips.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation、SwiftUI、AppKit、PreferencesKeys、LiquidGlassTokens 与 L10n.overrideLocaleIdentifier。
 * [OUTPUT]: 提供 CaptureShortcutTipPhase、CaptureShortcutTip、CaptureShortcutTipsStore（会话轮换与偏好读写）与 CaptureShortcutTipsPillView（Liquid Glass 单行轻胶囊）。
 * [POS]: Services/Capture 的截屏快捷键微提示组件；由 AreaSelectionWindow（普通截屏）与 InlineAreaAnnotateWindow（截图并标注）共用，偏好开关在 PreferencesCaptureSettingsView。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

nonisolated enum CaptureShortcutTipPhase: Equatable, Sendable {
  case selecting
  case annotating
}

nonisolated struct CaptureShortcutTip: Equatable, Identifiable, Sendable {
  let id: String
  let keys: [String]
  let label: String
}

enum CaptureShortcutTipsL10n {
  nonisolated private static var prefersChinese: Bool {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    return raw.hasPrefix("zh")
  }

  nonisolated private static var prefersTraditionalChinese: Bool {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    return raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") || raw.hasPrefix("zh-mo")
  }

  nonisolated static func localized(zhHans: String, zhHant: String? = nil, en: String) -> String {
    if prefersTraditionalChinese { return zhHant ?? zhHans }
    if prefersChinese { return zhHans }
    return en
  }

  nonisolated static var preferenceTitle: String {
    localized(
      zhHans: "截屏时显示快捷键提示",
      zhHant: "截圖時顯示快捷鍵提示",
      en: "Show shortcut tips while capturing"
    )
  }

  nonisolated static var preferenceDescription: String {
    localized(
      zhHans: "在截屏与选区标注左下角轻提示 1–2 条常用快捷键，拖拽或标注时自动隐身",
      zhHant: "在截圖與選區標註左下角輕提示 1–2 條常用快捷鍵，拖曳或標註時自動隱身",
      en: "Show 1–2 contextual shortcut tips in the bottom-left corner while capturing; hides automatically while dragging or drawing"
    )
  }

  nonisolated static var dismissTooltip: String {
    localized(
      zhHans: "关闭快捷键提示（可在 设置 ▸ 截图 中重新开启）",
      zhHant: "關閉快捷鍵提示（可在 設定 ▸ 截圖 中重新開啟）",
      en: "Hide shortcut tips (re-enable in Settings ▸ Capture)"
    )
  }
}

enum CaptureShortcutTipsStore {
  @MainActor private static var selectingCursor = 0
  @MainActor private static var annotatingCursor = 0

  nonisolated static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: PreferencesKeys.screenshotShowShortcutTips) as? Bool ?? true
  }

  nonisolated static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
    defaults.set(enabled, forKey: PreferencesKeys.screenshotShowShortcutTips)
  }

  @MainActor
  static func nextTips(
    for phase: CaptureShortcutTipPhase,
    autoDetectWindow: Bool = true,
    includesDirectPin: Bool = false
  ) -> [CaptureShortcutTip] {
    let index: Int
    switch phase {
    case .selecting:
      index = selectingCursor
      selectingCursor &+= 1
    case .annotating:
      index = annotatingCursor
      annotatingCursor &+= 1
    }
    return tips(
      for: phase,
      pairIndex: index,
      autoDetectWindow: autoDetectWindow,
      includesDirectPin: includesDirectPin
    )
  }

  nonisolated static func tips(
    for phase: CaptureShortcutTipPhase,
    pairIndex: Int,
    autoDetectWindow: Bool = true,
    includesDirectPin: Bool = false
  ) -> [CaptureShortcutTip] {
    let pairs = tipPairs(
      for: phase,
      autoDetectWindow: autoDetectWindow,
      includesDirectPin: includesDirectPin
    )
    guard !pairs.isEmpty else { return [] }
    let normalized = ((pairIndex % pairs.count) + pairs.count) % pairs.count
    return pairs[normalized]
  }

  nonisolated static func tipPairs(
    for phase: CaptureShortcutTipPhase,
    autoDetectWindow: Bool = true,
    includesDirectPin: Bool = false
  ) -> [[CaptureShortcutTip]] {
    let l = CaptureShortcutTipsL10n.localized
    switch phase {
    case .selecting:
      let snapTip = autoDetectWindow
        ? CaptureShortcutTip(
          id: "selecting.snapWindow",
          keys: [l("单击", "單擊", "Click")],
          label: l("直接吸附窗口", "直接吸附視窗", "Snap hovered window")
        )
        : CaptureShortcutTip(
          id: "selecting.drag",
          keys: [l("拖拽", "拖曳", "Drag")],
          label: l("自由框选区域", "自由框選區域", "Select area")
        )
      let thirdPrimary = includesDirectPin
        ? CaptureShortcutTip(
          id: "selecting.directPin",
          keys: ["⌘", "T"],
          label: l("选区直接钉桌面", "選區直接釘桌面", "Pin selection to screen")
        )
        : CaptureShortcutTip(
          id: "selecting.dragHint",
          keys: [l("拖拽", "拖曳", "Drag")],
          label: l("自由框选并标注", "自由框選並標註", "Drag to annotate")
        )

      return [
        [
          CaptureShortcutTip(
            id: "selecting.copyColor",
            keys: ["C"],
            label: l("复制当前色值", "複製目前色值", "Copy color")
          ),
          CaptureShortcutTip(
            id: "selecting.toggleColorFormat",
            keys: ["X"],
            label: l("切换 HEX / RGB", "切換 HEX / RGB", "Toggle HEX / RGB")
          ),
        ],
        [
          CaptureShortcutTip(
            id: "selecting.magnifierZoom",
            keys: ["⌘", l("滚轮", "滾輪", "Scroll")],
            label: l("缩放放大镜", "縮放放大鏡", "Zoom loupe")
          ),
          snapTip,
        ],
        [
          thirdPrimary,
          CaptureShortcutTip(
            id: "selecting.cancel",
            keys: ["Esc"],
            label: l("取消截图", "取消截圖", "Cancel")
          ),
        ],
      ]

    case .annotating:
      return [
        [
          CaptureShortcutTip(
            id: "annotating.dragAnnotation",
            keys: [l("手型时拖动", "手型時拖曳", "Drag on hand")],
            label: l("移动标注", "移動標註", "Move annotation")
          ),
          CaptureShortcutTip(
            id: "annotating.commandSelect",
            keys: ["⌘", l("点击", "點擊", "Click")],
            label: l("选中任意标注", "選取任意標註", "Select any annotation")
          ),
        ],
        [
          CaptureShortcutTip(
            id: "annotating.moveSelection",
            keys: ["Space"],
            label: l("按住拖动选区", "按住拖曳選區", "Hold to move selection")
          ),
          CaptureShortcutTip(
            id: "annotating.doubleClickCopy",
            keys: [l("双击画布", "雙擊畫布", "Double-click")],
            label: l("复制并退出", "複製並退出", "Copy & close")
          ),
        ],
        [
          CaptureShortcutTip(
            id: "annotating.pin",
            keys: ["⌘", "T"],
            label: l("钉到桌面", "釘到桌面", "Pin to screen")
          ),
          CaptureShortcutTip(
            id: "annotating.keepOpenCopy",
            keys: ["⌥", l("复制", "複製", "Copy")],
            label: l("复制不关窗", "複製不關窗", "Copy & keep open")
          ),
        ],
        [
          CaptureShortcutTip(
            id: "annotating.save",
            keys: ["⌘", "S"],
            label: l("保存完成", "儲存完成", "Save & finish")
          ),
          CaptureShortcutTip(
            id: "annotating.copy",
            keys: ["⌘", "C"],
            label: l("复制到剪贴板", "複製到剪貼簿", "Copy image")
          ),
        ],
        [
          CaptureShortcutTip(
            id: "annotating.undo",
            keys: ["⌘", "Z"],
            label: l("撤销标注", "還原標註", "Undo")
          ),
          CaptureShortcutTip(
            id: "annotating.cancel",
            keys: ["Esc"],
            label: l("取消退出", "取消退出", "Cancel")
          ),
        ],
      ]
    }
  }
}

/// Compact Liquid Glass shortcut hint capsule docked in the bottom-left safe area.
struct CaptureShortcutTipsPillView: View {
  let tips: [CaptureShortcutTip]
  var onDismiss: (() -> Void)? = nil

  @State private var isHoveringDismiss = false

  var body: some View {
    HStack(spacing: 10) {
      ForEach(Array(tips.enumerated()), id: \.element.id) { index, tip in
        if index > 0 {
          Circle()
            .fill(Color.white.opacity(0.28))
            .frame(width: 3, height: 3)
        }
        HStack(spacing: 5) {
          HStack(spacing: 3) {
            ForEach(Array(tip.keys.enumerated()), id: \.offset) { _, key in
              Text(key)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.95))
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(
                  RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                )
            }
          }
          Text(tip.label)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.84))
            .lineLimit(1)
        }
      }

      if let onDismiss {
        Rectangle()
          .fill(Color.white.opacity(0.16))
          .frame(width: 0.5, height: 12)

        Button(action: onDismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color.white.opacity(isHoveringDismiss ? 0.95 : 0.62))
            .frame(width: 18, height: 18)
            .background(
              Circle()
                .fill(Color.white.opacity(isHoveringDismiss ? 0.16 : 0))
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .tip(CaptureShortcutTipsL10n.dismissTooltip)
        .accessibilityLabel(CaptureShortcutTipsL10n.dismissTooltip)
        .alwaysHover { hovering in
          withAnimation(.easeOut(duration: 0.12)) {
            isHoveringDismiss = hovering
          }
        }
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .background(
      Capsule(style: .continuous)
        .fill(Color.black.opacity(0.62))
    )
    .overlay(
      Capsule(style: .continuous)
        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
    )
    .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 4)
    .fixedSize()
  }
}

/// Non-interactive AppKit host for `CaptureShortcutTipsPillView` inside `AreaSelectionOverlayView`,
/// so drags starting near the bottom-left corner pass straight through without interruption.
final class NonInteractiveShortcutTipsHostingView: NSHostingView<CaptureShortcutTipsPillView> {
  convenience init(tips: [CaptureShortcutTip]) {
    self.init(rootView: CaptureShortcutTipsPillView(tips: tips))
  }

  func update(tips: [CaptureShortcutTip]) {
    rootView = CaptureShortcutTipsPillView(tips: tips)
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }
}
