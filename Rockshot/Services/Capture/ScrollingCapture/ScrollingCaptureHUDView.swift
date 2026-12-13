//
//  ScrollingCaptureHUDView.swift
//  Rockshot
//
/**
 * [INPUT]: depends on SwiftUI, ScrollingCaptureSessionModel, LiquidGlassTokens, and L10n
 * [OUTPUT]: provides ScrollingCaptureHUDView (high-contrast floating dark capsule control bar with live height readout, unmistakable solid blue Auto Scroll / orange Stop button, Annotate, Done, and Cancel)
 * [POS]: Services/Capture/ScrollingCapture HUD view hosted by ScrollingCaptureHUDWindow; designed to stay legible over bright white web pages and dark IDEs alike with zero hover jitter
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import SwiftUI

struct ScrollingCaptureHUDView: View {
  @ObservedObject var model: ScrollingCaptureSessionModel
  let onStart: () -> Void
  let onDone: () -> Void
  var onDoneAndAnnotate: () -> Void = {}
  let onCancel: () -> Void
  let onToggleAutoScroll: () -> Void

  private var isZh: Bool {
    (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("zh")
  }

  private var annotateButtonTitle: String {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    if raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") || raw.hasPrefix("zh-mo") {
      return "完成並標註"
    }
    if raw.hasPrefix("zh") {
      return "完成并标注"
    }
    return "Finish & Annotate"
  }

  private var annotateButtonTip: String {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    if raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") || raw.hasPrefix("zh-mo") {
      return "結束滾動截圖並進入標註編輯器"
    }
    if raw.hasPrefix("zh") {
      return "结束滚动截图并进入标注编辑器"
    }
    return "Finish scrolling capture and open in Annotate"
  }

  private var liveStatusText: String {
    let height = model.stitchedPixelHeight
    if model.isAutoScrolling {
      return isZh
        ? (height > 0 ? "自动滚动中 · \(height)px" : "自动滚动中…")
        : (height > 0 ? "Auto-scrolling · \(height)px" : "Auto-scrolling…")
    }
    if height > 0 {
      return isZh ? "向下滚动 · \(height)px" : "Scroll down · \(height)px"
    }
    return isZh ? "向下滚动，或点自动滚动" : "Scroll down or click Auto Scroll"
  }

  var body: some View {
    HStack(spacing: 8) {
      statusBadge
      actionButtons
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(
      Capsule(style: .continuous)
        .fill(Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.92))
    )
    .overlay(
      Capsule(style: .continuous)
        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
    )
    .clipShape(Capsule(style: .continuous))
    .fixedSize(horizontal: true, vertical: false)
  }

  private var statusBadge: some View {
    HStack(spacing: 6) {
      Circle()
        .fill(model.isAutoScrolling ? Color.orange : Color.green)
        .frame(width: 7, height: 7)
      Text(liveStatusText)
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .foregroundStyle(Color.white.opacity(0.92))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.leading, 4)
    .padding(.trailing, 2)
  }

  private var groupDivider: some View {
    Rectangle()
      .fill(Color.white.opacity(0.18))
      .frame(width: 1, height: 16)
  }

  // MARK: - Actions

  @ViewBuilder
  private var actionButtons: some View {
    switch model.phase {
    case .ready:
      HStack(spacing: 6) {
        groupDivider

        HUDActionPillButton(
          title: L10n.Common.cancel,
          style: .secondary,
          action: onCancel
        )

        HUDActionPillButton(
          title: L10n.ScrollingCapture.startCapture,
          systemImage: "play.fill",
          style: .accentBlue,
          isDisabled: !model.canStartCapture,
          action: onStart
        )
      }

    case .capturing, .finalizing, .saving:
      HStack(spacing: 6) {
        HUDActionPillButton(
          title: model.isAutoScrolling ? L10n.ScrollingCapture.stopAutoScroll : L10n.ScrollingCapture.autoScroll,
          systemImage: model.isAutoScrolling ? "stop.fill" : "play.fill",
          style: model.isAutoScrolling ? .activeOrange : .accentBlue,
          isDisabled: !model.canToggleAutoScroll,
          action: onToggleAutoScroll
        )

        groupDivider
          .padding(.horizontal, 2)

        HUDActionPillButton(
          title: L10n.Common.cancel,
          style: .secondary,
          isDisabled: !model.canCancelSession,
          action: onCancel
        )

        HUDActionPillButton(
          title: annotateButtonTitle,
          systemImage: "pencil.line",
          style: .secondary,
          isDisabled: !model.canFinishCapture,
          tipText: annotateButtonTip,
          action: onDoneAndAnnotate
        )

        HUDActionPillButton(
          title: L10n.Common.done,
          systemImage: "checkmark",
          style: .primaryWhite,
          isDisabled: !model.canFinishCapture,
          action: onDone
        )
      }
    }
  }
}

private struct HUDActionPillButton: View {
  enum Style {
    case secondary
    case accentBlue
    case activeOrange
    case primaryWhite
  }

  let title: String
  var systemImage: String?
  let style: Style
  var isDisabled: Bool = false
  var tipText: String? = nil
  let action: () -> Void

  @State private var isHovered = false
  @State private var isCursorPushed = false

  private var fillColor: Color {
    switch style {
    case .secondary:
      return Color.white.opacity(isHovered ? 0.20 : 0.12)
    case .accentBlue:
      return Color(red: 0.16, green: 0.49, blue: 0.98).opacity(isHovered ? 1.0 : 0.92)
    case .activeOrange:
      return Color.orange.opacity(isHovered ? 1.0 : 0.92)
    case .primaryWhite:
      return Color.white.opacity(isHovered ? 1.0 : 0.94)
    }
  }

  private var foregroundColor: Color {
    switch style {
    case .primaryWhite:
      return Color(red: 0.08, green: 0.09, blue: 0.11)
    case .secondary, .accentBlue, .activeOrange:
      return Color.white
    }
  }

  var body: some View {
    let baseButton = Button(action: action) {
      HStack(spacing: 4) {
        if let systemImage {
          Image(systemName: systemImage)
            .font(.system(size: 10.5, weight: .semibold))
        }
        Text(title)
          .font(.system(size: 12, weight: .semibold))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .foregroundStyle(foregroundColor)
      .padding(.horizontal, 11)
      .frame(height: 28)
      .background(Capsule(style: .continuous).fill(fillColor))
      .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(HUDPressableButtonStyle())
    .disabled(isDisabled)
    .opacity(isDisabled ? 0.42 : 1)
    .onHover { hovering in
      isHovered = hovering
      updateCursor(hovering && !isDisabled)
    }
    .onChange(of: isDisabled) { disabled in
      if disabled { updateCursor(false) }
    }
    .onDisappear {
      updateCursor(false)
    }
    .animation(.easeOut(duration: 0.12), value: isHovered)

    if let tipText {
      baseButton.tip(tipText)
    } else {
      baseButton
    }
  }

  private func updateCursor(_ wantsPointingHand: Bool) {
    guard wantsPointingHand != isCursorPushed else { return }
    if wantsPointingHand {
      NSCursor.pointingHand.push()
    } else {
      NSCursor.pop()
    }
    isCursorPushed = wantsPointingHand
  }
}

private struct HUDPressableButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.72 : 1.0)
  }
}
