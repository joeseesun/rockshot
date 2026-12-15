//
//  AnnotateWheelHudView.swift
//  Rockshot
//
//  [INPUT]: depends on SwiftUI, AnnotateWheelHudState, and LiquidGlass surface tokens
//  [OUTPUT]: provides AnnotateWheelHudView (compact non-interactive floating capsule showing live scroll-wheel parameter readouts)
//  [POS]: Shared HUD overlay for AnnotateMainView and InlineAreaAnnotateWindow, fading out cleanly without layout jitter
//  [PROTOCOL]: Update this header on change, then check CLAUDE.md
//

import SwiftUI

struct AnnotateWheelHudView: View {
  let hud: AnnotateWheelHudState?

  var body: some View {
    Group {
      if let hud {
        HStack(spacing: 8) {
          if let diameter = hud.dotPreviewDiameter {
            Circle()
              .fill(Color.primary.opacity(0.9))
              .frame(width: diameter, height: diameter)
              .frame(width: 18, height: 18)
          }

          Text(hud.label)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)

          Text(hud.valueText)
            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlassSurface(
          shape: Capsule(style: .continuous),
          substrate: LiquidGlassTokens.baseDarkness,
          tint: 0.06,
          highlight: .none,
          layer: .backdrop,
          withRimLighting: true
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
      }
    }
    .animation(.easeOut(duration: 0.14), value: hud)
    .allowsHitTesting(false)
  }
}
