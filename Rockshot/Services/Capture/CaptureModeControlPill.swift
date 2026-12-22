//
//  CaptureModeControlPill.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、SwiftUI、Combine、AreaSelectionInteractionMode、CaptureOverlayShortcutSettings 与 CaptureShortcutTipsL10n。
 * [OUTPUT]: 提供 CaptureModePillAction、CaptureModePillL10n、CaptureModePillState、CaptureModeControlPillView 与 CaptureModeControlPillHostingView。
 * [POS]: Services/Capture 的截屏底部居中模式切换胶囊；由 AreaSelectionOverlayView 托管并统一路由 Frozen 与 Live-Passthrough 的悬停/点击事件，拖拽时自动隐身。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import SwiftUI

nonisolated enum CaptureModePillAction: Hashable, Sendable {
  case region
  case window
  case toggleFreeze
  case toggleMultiSelect
  case finishMultiSelect
}

enum CaptureModePillL10n {
  nonisolated static var regionLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "区域", zhHant: "區域", en: "Area")
  }

  nonisolated static var windowLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "窗口", zhHant: "視窗", en: "Window")
  }

  nonisolated static var frozenLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "已冻结", zhHant: "已凍結", en: "Frozen")
  }

  nonisolated static var liveLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "实时", zhHant: "即時", en: "Live")
  }

  nonisolated static var multiSelectLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "连选", zhHant: "連選", en: "Multi-select")
  }

  nonisolated static func finishMultiSelectLabel(count: Int) -> String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "完成 (\(count))",
      zhHant: "完成 (\(count))",
      en: "Done (\(count))"
    )
  }
}

/// Resolves the compact keycap label shown next to the Window segment in the bottom-center pill.
/// Uses the user's configured single-key shortcut (default `A`), falling back to `Space` when the
/// shortcut is cleared or bound as an independent global chord.
enum CaptureModePillShortcutDisplay {
  static func windowBadge(for shortcut: CaptureOverlayShortcut?) -> String {
    if let shortcut, !shortcut.isIndependent {
      let display = shortcut.displayString.trimmingCharacters(in: .whitespacesAndNewlines)
      if !display.isEmpty {
        return display
      }
    }
    return "Space"
  }
}

private struct CaptureModePillSegmentFramePreferenceKey: PreferenceKey {
  nonisolated(unsafe) static var defaultValue: [CaptureModePillAction: CGRect] = [:]

  static func reduce(
    value: inout [CaptureModePillAction: CGRect],
    nextValue: () -> [CaptureModePillAction: CGRect]
  ) {
    value.merge(nextValue(), uniquingKeysWith: { _, new in new })
  }
}

@MainActor
final class CaptureModePillState: ObservableObject {
  @Published var interactionMode: AreaSelectionInteractionMode = .manualRegion
  @Published var allowsWindowMode: Bool = false
  @Published var windowShortcutBadge: String = "A"
  @Published var showsFreezeToggle: Bool = false
  @Published var isFrozen: Bool = true
  @Published var allowsMultiSelect: Bool = false
  @Published var isMultiSelectActive: Bool = false
  @Published var multiSelectCount: Int = 0
  @Published var hoveredAction: CaptureModePillAction?
  @Published var pressedAction: CaptureModePillAction?

  var segmentFrames: [CaptureModePillAction: CGRect] = [:]

  var hasVisibleControls: Bool {
    allowsWindowMode || showsFreezeToggle || allowsMultiSelect
  }

  var visibleActions: [CaptureModePillAction] {
    var actions: [CaptureModePillAction] = []
    if allowsWindowMode {
      actions.append(.region)
      actions.append(.window)
    }
    if showsFreezeToggle {
      actions.append(.toggleFreeze)
    }
    if allowsMultiSelect {
      actions.append(.toggleMultiSelect)
      if multiSelectCount > 0 {
        actions.append(.finishMultiSelect)
      }
    }
    return actions
  }

  /// Pure geometric hit-test from AppKit bottom-left overlay coordinates into the pill's
  /// SwiftUI top-left segment rects. Falls back to proportional bands if SwiftUI has not yet
  /// flushed its first `PreferenceKey` geometry pass.
  func action(atLocalPoint localPoint: CGPoint, pillFrame: CGRect) -> CaptureModePillAction? {
    guard hasVisibleControls, pillFrame.contains(localPoint), pillFrame.width > 0, pillFrame.height > 0 else {
      return nil
    }
    let pointInPill = CGPoint(
      x: localPoint.x - pillFrame.minX,
      y: pillFrame.maxY - localPoint.y
    )
    let visible = visibleActions
    if !segmentFrames.isEmpty {
      for action in visible {
        if let frame = segmentFrames[action], frame.insetBy(dx: -2, dy: -4).contains(pointInPill) {
          return action
        }
      }
    }
    // Proportional fallback when geometry preference hasn't reported yet.
    let count = visible.count
    guard count > 0 else { return nil }
    let normalizedX = min(max(pointInPill.x / pillFrame.width, 0), 0.9999)
    let index = min(Int(normalizedX * CGFloat(count)), count - 1)
    return visible[index]
  }
}

/// Bottom-center translucent control pill surfacing Region/Window (`A`/`Space`) and Freeze/Live (`F`).
/// Zero hover jitter: every segment preserves fixed geometry across default, hover, pressed, and active states.
struct CaptureModeControlPillView: View {
  @ObservedObject var state: CaptureModePillState

  private static let coordinateSpaceName = "CaptureModeControlPillSpace"

  var body: some View {
    HStack(spacing: 4) {
      if state.allowsWindowMode {
        segmentButton(
          action: .region,
          systemImage: "viewfinder",
          label: CaptureModePillL10n.regionLabel,
          keycap: nil,
          isActive: state.interactionMode == .manualRegion,
          activeTint: Color.white.opacity(0.18)
        )
        segmentButton(
          action: .window,
          systemImage: "macwindow",
          label: CaptureModePillL10n.windowLabel,
          keycap: state.windowShortcutBadge,
          isActive: state.interactionMode == .applicationWindow,
          activeTint: Color.white.opacity(0.18)
        )
      }

      if state.allowsWindowMode && state.showsFreezeToggle {
        Rectangle()
          .fill(Color.white.opacity(0.18))
          .frame(width: 0.5, height: 14)
          .padding(.horizontal, 2)
      }

      if state.showsFreezeToggle {
        segmentButton(
          action: .toggleFreeze,
          systemImage: state.isFrozen ? "snowflake" : "record.circle",
          label: state.isFrozen ? CaptureModePillL10n.frozenLabel : CaptureModePillL10n.liveLabel,
          keycap: "F",
          isActive: state.isFrozen,
          activeTint: Color(red: 0.36, green: 0.72, blue: 1.0).opacity(0.24)
        )
      }

      if (state.allowsWindowMode || state.showsFreezeToggle) && state.allowsMultiSelect {
        Rectangle()
          .fill(Color.white.opacity(0.18))
          .frame(width: 0.5, height: 14)
          .padding(.horizontal, 2)
      }

      if state.allowsMultiSelect {
        segmentButton(
          action: .toggleMultiSelect,
          systemImage: "square.stack",
          label: CaptureModePillL10n.multiSelectLabel,
          keycap: "⇧",
          isActive: state.isMultiSelectActive,
          activeTint: Color(red: 0.30, green: 0.65, blue: 1.0).opacity(0.28)
        )
        if state.multiSelectCount > 0 {
          segmentButton(
            action: .finishMultiSelect,
            systemImage: "checkmark",
            label: CaptureModePillL10n.finishMultiSelectLabel(count: state.multiSelectCount),
            keycap: "↩",
            isActive: true,
            activeTint: Color(red: 0.22, green: 0.60, blue: 1.0).opacity(0.86)
          )
        }
      }
    }
    .padding(.horizontal, 5)
    .padding(.vertical, 4)
    .background(
      Capsule(style: .continuous)
        .fill(Color.black.opacity(0.68))
    )
    .overlay(
      Capsule(style: .continuous)
        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
    )
    .shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 4)
    .fixedSize()
    .coordinateSpace(name: Self.coordinateSpaceName)
    .onPreferenceChange(CaptureModePillSegmentFramePreferenceKey.self) { frames in
      state.segmentFrames = frames
    }
  }

  private func segmentButton(
    action: CaptureModePillAction,
    systemImage: String,
    label: String,
    keycap: String?,
    isActive: Bool,
    activeTint: Color
  ) -> some View {
    let isHovered = state.hoveredAction == action
    let isPressed = state.pressedAction == action

    let fillColor: Color = if isPressed {
      Color.white.opacity(0.26)
    } else if isActive {
      activeTint
    } else if isHovered {
      Color.white.opacity(0.10)
    } else {
      Color.clear
    }

    let strokeOpacity: Double = isActive ? 0.24 : (isHovered ? 0.14 : 0)
    let foregroundOpacity: Double = (isActive || isHovered || isPressed) ? 0.96 : 0.74

    return HStack(spacing: 5) {
      Image(systemName: systemImage)
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(
          action == .toggleFreeze && isActive
            ? Color(red: 0.62, green: 0.86, blue: 1.0)
            : Color.white.opacity(foregroundOpacity)
        )

      Text(label)
        .font(.system(size: 11, weight: isActive ? .semibold : .medium))
        .foregroundStyle(Color.white.opacity(foregroundOpacity))
        .lineLimit(1)

      if let keycap, !keycap.isEmpty {
        Text(keycap)
          .font(.system(size: 10, weight: .semibold, design: .rounded))
          .foregroundStyle(Color.white.opacity(isActive ? 0.96 : 0.86))
          .padding(.horizontal, 4.5)
          .frame(minWidth: 16, minHeight: 16)
          .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .fill(Color.white.opacity(isActive ? 0.18 : 0.13))
          )
          .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .strokeBorder(Color.white.opacity(isActive ? 0.28 : 0.20), lineWidth: 0.5)
          )
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .background(
      Capsule(style: .continuous)
        .fill(fillColor)
    )
    .overlay(
      Capsule(style: .continuous)
        .strokeBorder(Color.white.opacity(strokeOpacity), lineWidth: 0.5)
    )
    .background(
      GeometryReader { proxy in
        Color.clear.preference(
          key: CaptureModePillSegmentFramePreferenceKey.self,
          value: [action: proxy.frame(in: .named(Self.coordinateSpaceName))]
        )
      }
    )
  }
}

/// Non-interactive AppKit host so all pointer events (hover, press, click) route uniformly
/// through `AreaSelectionOverlayView` in both Frozen (window events) and Live-Passthrough
/// (CGEventTap) sessions without stealing `firstResponder`.
final class CaptureModeControlPillHostingView: NSHostingView<CaptureModeControlPillView> {
  let pillState: CaptureModePillState

  init(state: CaptureModePillState) {
    pillState = state
    super.init(rootView: CaptureModeControlPillView(state: state))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @available(*, unavailable)
  required init(rootView _: CaptureModeControlPillView) {
    fatalError("init(rootView:) has not been implemented")
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }
}
