//
//  ScrollingCapturePreviewView.swift
//  Rockshot
//
//  SwiftUI content for the scrolling capture preview rail.
//  Uses the shared Liquid Glass surface so the rail matches the capture HUD and
//  the rest of the app's floating panels.
//

import SwiftUI

enum ScrollingCapturePreviewLayout {
  static let panelWidth: CGFloat = 244
  static let previewWidth: CGFloat = 220
  static let minPreviewHeight: CGFloat = 160
  static let maxPreviewHeight: CGFloat = 420
  // Keep the tail legible after the complete document no longer fits at
  // reading scale. This caps the backing bitmap, not the on-screen panel.
  static let maxRenderHeight: CGFloat = maxPreviewHeight * 4

  static func previewHeight(for image: CGImage?) -> CGFloat {
    guard let image, image.width > 0, image.height > 0 else {
      return minPreviewHeight
    }

    let scaledHeight = previewWidth * CGFloat(image.height) / CGFloat(image.width)
    return min(maxPreviewHeight, max(minPreviewHeight, scaledHeight.rounded(.up)))
  }
}

struct ScrollingCapturePreviewView: View {
  @ObservedObject var model: ScrollingCaptureSessionModel

  private var badgeColor: Color {
    switch model.previewTruthState {
    case .committedOnly:
      return .secondary.opacity(0.9)
    case .liveSynced:
      return .green.opacity(0.9)
    case .liveAhead:
      return .orange.opacity(0.95)
    case .pausedRecovery:
      return .yellow.opacity(0.9)
    case .finalizing, .saving:
      return .blue.opacity(0.9)
    case .ready:
      return .clear
    }
  }

  var body: some View {
    let previewHeight = ScrollingCapturePreviewLayout.previewHeight(for: model.activePreviewImage)

    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text(L10n.Common.preview)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(LiquidGlassTokens.inkPrimary)

        Text(model.previewTruthState.badgeLabel ?? "")
          .lineLimit(1)
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            Capsule(style: .continuous)
              .fill(badgeColor)
          )
          .opacity(model.previewTruthState.badgeLabel != nil ? 1 : 0)
      }

      Group {
        if let previewImage = model.activePreviewImage {
          ScrollingCapturePreviewRenderer(image: previewImage)
        } else {
          VStack(spacing: 8) {
            if model.phase == .ready {
              Image(systemName: "photo")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(LiquidGlassTokens.inkMuted)
              Text(L10n.ScrollingCapture.captionStartCaptureToLockFirstFrame)
                .font(.system(size: 11))
                .foregroundStyle(LiquidGlassTokens.inkMuted)
                .multilineTextAlignment(.center)
            } else {
              ProgressView()
                .controlSize(.small)
              Text(L10n.ScrollingCaptureStatus.capturingFirstFrame)
                .font(.system(size: 11))
                .foregroundStyle(LiquidGlassTokens.inkMuted)
                .multilineTextAlignment(.center)
            }
          }
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .frame(width: ScrollingCapturePreviewLayout.previewWidth, height: previewHeight)
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(Color.black.opacity(0.18))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(Color.white.opacity(0.10), lineWidth: LiquidGlassTokens.specularLineWidth)
      )

      // The empty state already carries this message; only show a caption once a frame exists.
      if model.activePreviewImage != nil {
        Text(model.previewCaption)
          .font(.system(size: 11))
          .foregroundStyle(LiquidGlassTokens.inkBody)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minHeight: 30, alignment: .topLeading)
      }
    }
    .padding(12)
    .frame(width: ScrollingCapturePreviewLayout.panelWidth)
    .liquidGlassSurface(
      shape: Radius.rect(Radius.card),
      substrate: LiquidGlassTokens.baseDarkness,
      tint: 0.04,
      highlight: .none,
      withRimLighting: true
    )
    .shadow(color: Color.black.opacity(0.20), radius: 10, y: 4)
  }
}
