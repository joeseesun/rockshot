//
//  VideoEditorCursorSettingsPanel.swift
//  Rockshot
//
//  Left sidebar panel for the Studio cursor layer. Recordings without captured cursor
//  data show why the controls are unavailable instead.
//

import SwiftUI

struct VideoEditorCursorSettingsPanel: View {
  @ObservedObject var state: VideoEditorState
  /// Settings before the current slider drag, committed as one undo step on release.
  @State private var dragStart: VideoEditorCursorSettings?

  var body: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: Spacing.md) {
        VideoSidebarSectionHeader(title: L10n.VideoEditor.cursorSection)
        if state.hasEditableCursor {
          controls
        } else {
          Text(L10n.VideoEditor.cursorBakedNotice)
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: Spacing.lg)
      }
      .padding(Spacing.md)
    }
    .frame(maxHeight: .infinity)
  }

  @ViewBuilder
  private var controls: some View {
    toggle(L10n.VideoEditor.cursorShow, \.isVisible)

    Group {
      slider(L10n.VideoEditor.cursorSize, \.scale, range: VideoEditorCursorSettings.scaleRange) {
        String(format: "%.1f×", $0)
      }
      slider(L10n.VideoEditor.cursorSmoothing, \.smoothing, range: 0 ... 1) {
        String(format: "%.0f%%", $0 * 100)
      }

      Divider()

      toggle(L10n.VideoEditor.cursorHideWhenIdle, \.hideWhenIdle)
      if state.cursorSettings.hideWhenIdle {
        slider(L10n.VideoEditor.cursorIdleDelay, \.idleDelay, range: VideoEditorCursorSettings.idleDelayRange) {
          String(format: "%.1fs", $0)
        }
      }
      toggle(L10n.VideoEditor.cursorAlwaysArrow, \.alwaysUseArrow)

      Divider()

      VStack(alignment: .leading, spacing: Spacing.xs) {
        Text(L10n.VideoEditor.cursorClickEffect)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
          ForEach(VideoEditorCursorClickEffect.allCases, id: \.self) { effect in
            clickEffectOptionButton(effect)
          }
        }
      }
      if state.cursorSettings.clickEffect != .none {
        slider(
          CaptureShortcutTipsL10n.localized(zhHans: "点击特效大小", en: "Click Effect Size"),
          \.clickSizeScale,
          range: VideoEditorCursorSettings.clickSizeScaleRange
        ) {
          String(format: "%.1f×", $0)
        }
        ColorPicker(L10n.VideoEditor.cursorClickColor, selection: clickColorBinding, supportsOpacity: true)
          .font(Typography.labelSmall)
        toggle(
          CaptureShortcutTipsL10n.localized(zhHans: "区分右键点击颜色", en: "Distinct Right-Click Color"),
          \.distinguishRightClick
        )
        if state.cursorSettings.distinguishRightClick {
          ColorPicker(
            CaptureShortcutTipsL10n.localized(zhHans: "右键点击颜色", en: "Right-Click Color"),
            selection: rightClickColorBinding,
            supportsOpacity: true
          )
          .font(Typography.labelSmall)
        }
      }
    }
    .disabled(!state.cursorSettings.isVisible)

    Divider()

    toggle(L10n.VideoEditor.cursorClickSound, \.clickSound)
    if state.cursorSettings.clickSound {
      slider(L10n.VideoEditor.cursorClickSoundVolume, \.clickSoundVolume, range: 0 ... 1) {
        String(format: "%.0f%%", $0 * 100)
      }
    }
  }

  // MARK: - Controls

  private func binding<Value>(_ keyPath: WritableKeyPath<VideoEditorCursorSettings, Value>) -> Binding<Value> {
    Binding(
      get: { state.cursorSettings[keyPath: keyPath] },
      set: { newValue in
        var settings = state.cursorSettings
        settings[keyPath: keyPath] = newValue
        state.setCursorSettings(settings, recordUndo: dragStart == nil)
      }
    )
  }

  private func toggle(_ title: String, _ keyPath: WritableKeyPath<VideoEditorCursorSettings, Bool>) -> some View {
    Toggle(title, isOn: binding(keyPath))
      .font(Typography.labelSmall)
      .toggleStyle(.switch)
      .controlSize(.small)
  }

  private func slider<Value: BinaryFloatingPoint>(
    _ title: String,
    _ keyPath: WritableKeyPath<VideoEditorCursorSettings, Value>,
    range: ClosedRange<Value>,
    format: @escaping (Double) -> String
  ) -> some View where Value.Stride: BinaryFloatingPoint {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(title)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)
        Spacer()
        Text(format(Double(state.cursorSettings[keyPath: keyPath])))
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)
          .monospacedDigit()
      }
      Slider(value: binding(keyPath), in: range) { editing in
        if editing {
          dragStart = state.cursorSettings
        } else if let start = dragStart {
          dragStart = nil
          state.commitCursorSettings(from: start)
        }
      }
      .controlSize(.small)
    }
  }

  private var clickColorBinding: Binding<Color> {
    Binding(
      get: {
        let c = state.cursorSettings.clickColor
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
      },
      set: { color in
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return }
        var settings = state.cursorSettings
        settings.clickColor = VideoEditorRGBAColor(
          red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent
        )
        state.setCursorSettings(settings)
      }
    )
  }

  private var rightClickColorBinding: Binding<Color> {
    Binding(
      get: {
        let c = state.cursorSettings.rightClickColor
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
      },
      set: { color in
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return }
        var settings = state.cursorSettings
        settings.rightClickColor = VideoEditorRGBAColor(
          red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent
        )
        state.setCursorSettings(settings)
      }
    )
  }

  private func clickEffectOptionButton(_ effect: VideoEditorCursorClickEffect) -> some View {
    let isSelected = state.cursorSettings.clickEffect == effect
    return Button {
      var settings = state.cursorSettings
      settings.clickEffect = effect
      state.setCursorSettings(settings, recordUndo: true)
    } label: {
      HStack(spacing: 5) {
        Image(systemName: clickEffectSymbol(effect))
          .font(.system(size: 11, weight: .medium))
          .frame(width: 14)
        Text(clickEffectLabel(effect))
          .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
      .padding(.horizontal, 8)
      .frame(height: 26)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private func clickEffectSymbol(_ effect: VideoEditorCursorClickEffect) -> String {
    switch effect {
    case .none: "nosign"
    case .ripple: "circle.circle"
    case .doubleRipple: "dot.radiowaves.left.and.right"
    case .bounce: "cursorarrow.click.2"
    case .spotlight: "sun.max"
    case .ring: "circle"
    }
  }

  private func clickEffectLabel(_ effect: VideoEditorCursorClickEffect) -> String {
    switch effect {
    case .none: L10n.Common.none
    case .ripple: L10n.VideoEditor.cursorClickRipple
    case .doubleRipple: CaptureShortcutTipsL10n.localized(zhHans: "双层波纹", en: "Double Pulse")
    case .bounce: CaptureShortcutTipsL10n.localized(zhHans: "按压回弹", en: "Press Bounce")
    case .spotlight: CaptureShortcutTipsL10n.localized(zhHans: "柔光点按", en: "Spotlight Tap")
    case .ring: L10n.VideoEditor.cursorClickRing
    }
  }
}
