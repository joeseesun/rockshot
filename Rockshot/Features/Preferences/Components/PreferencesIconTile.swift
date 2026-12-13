//
//  PreferencesIconTile.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 PreferencesTab 的 symbol；依赖 Shared/Styles 的 Radius
 * [OUTPUT]: 对外提供 PreferencesIconTint、PreferencesTab.iconTint、PreferencesSidebarIcon、
 *           PreferencesSymbolTile、PreferencesIconTile、PreferencesAppIconImage
 * [POS]: 设置模块的图标块。侧栏不用它（侧栏是单色 SF Symbol）；
 *        快捷键、云上传、自动化的卡片标题和自动化画布用它。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

// MARK: - Icon

/// Glyph tint for a settings tile: one hue in a pastel band that sits light on the near-black
/// tile, washed toward white at the top and settling into the full color at the bottom
/// (Droppy / App Store dark-icon look). Every tint shares that band, so pages each get their
/// own color while the sidebar still reads as one family.
struct PreferencesIconTint: Equatable {
  /// Hue in degrees on the color wheel.
  var hue: Double
  var saturation: Double = 0.6

  static let blue = PreferencesIconTint(hue: 214)
  static let periwinkle = PreferencesIconTint(hue: 238)
  static let graphite = PreferencesIconTint(hue: 225, saturation: 0.07)

  /// Near-white silver for the primary layer of a duotone glyph, so the tint reads as an accent.
  static var silver: LinearGradient {
    LinearGradient(
      colors: [Color(white: 0.98), Color(white: 0.76)],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  var gradient: LinearGradient {
    LinearGradient(
      colors: [
        Color(hue: wrapped(hue - 3), saturation: saturation * 0.55, brightness: 1),
        Color(hue: wrapped(hue + 3), saturation: saturation, brightness: 0.86),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  private func wrapped(_ degrees: Double) -> Double {
    (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
  }
}

extension PreferencesTab {
  /// Each page's glyph color, picked to match what the glyph depicts; neighbours within a
  /// sidebar group never share a hue family.
  var iconTint: PreferencesIconTint {
    switch self {
    case .general: return .graphite
    case .capture: return .blue
    case .quickAccess: return PreferencesIconTint(hue: 262)
    case .shortcuts: return .periwinkle
    case .automations: return PreferencesIconTint(hue: 52, saturation: 0.8)
    case .annotate: return PreferencesIconTint(hue: 350)
    case .ai: return PreferencesIconTint(hue: 282, saturation: 0.55)
    case .translate: return PreferencesIconTint(hue: 150, saturation: 0.6)
    case .history: return PreferencesIconTint(hue: 40, saturation: 0.66)
    case .clipboard: return PreferencesIconTint(hue: 300, saturation: 0.55)
    case .dropShelf: return PreferencesIconTint(hue: 205, saturation: 0.65)
    case .menuBar: return PreferencesIconTint(hue: 174)
    case .cloud: return PreferencesIconTint(hue: 198)
    case .permissions: return PreferencesIconTint(hue: 18, saturation: 0.64)
    case .commandLine: return PreferencesIconTint(hue: 305, saturation: 0.5)
    case .advanced: return .graphite
    case .about: return .blue
    }
  }
}

/// System Settings-style squircle: one near-black tile for every page, each glyph tinted in
/// its page's color. About uses the menu bar brand mark on the same tile. `duotone` (page
/// heroes) draws the glyph silver with the page color as its accent layer.
struct PreferencesSidebarIcon: View {
  let tab: PreferencesTab
  var size: CGFloat = 22
  var duotone = false

  var body: some View {
    if tab == .shortcuts && duotone {
      PreferencesIconTile(size: size, tint: tab.iconTint, duotone: true) {
        // ⌘ is a single-layer symbol; tinted fills behind its loops and centre give it the
        // accent layer, so the silver outline reads like a keycap legend.
        ZStack {
          ForEach(0..<4, id: \.self) { corner in
            Circle()
              .fill(.secondary)
              .frame(width: size * 0.11, height: size * 0.11)
              .offset(
                x: size * (corner % 2 == 0 ? -0.15 : 0.15),
                y: size * (corner < 2 ? -0.15 : 0.15)
              )
          }
          Radius.rect(size * 0.02)
            .fill(.secondary)
            .frame(width: size * 0.2, height: size * 0.2)
          Image(systemName: tab.symbol)
            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            .foregroundStyle(.primary)
        }
      }
    } else if tab == .commandLine && duotone {
      PreferencesIconTile(size: size, tint: tab.iconTint, duotone: true) {
        // The prompt is cut out of a single-layer symbol, too thin to carry an accent. Keep the
        // window silver like the ⌘ tile, so the cut-out prompt shows the dark tile through it.
        Image(systemName: tab.symbol)
          .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
          .foregroundStyle(.primary)
      }
    } else if tab == .about {
      PreferencesIconTile(size: size, tint: tab.iconTint) {
        // MenubarIcon's visible mark fills ~75% of its canvas; scale so it matches symbol weight.
        Image("MenubarIcon")
          .renderingMode(.template)
          .resizable()
          .scaledToFit()
          .frame(width: size * 0.78, height: size * 0.78)
      }
    } else {
      PreferencesSymbolTile(symbol: tab.symbol, size: size, tint: tab.iconTint, duotone: duotone)
    }
  }
}

/// A bold rounded SF Symbol on the near-black settings tile. Duotone renders the symbol's
/// layers as a palette: silver body, tinted accent.
struct PreferencesSymbolTile: View {
  let symbol: String
  var size: CGFloat = 22
  var tint: PreferencesIconTint = .blue
  var duotone = false

  var body: some View {
    PreferencesIconTile(size: size, tint: tint, duotone: duotone) {
      Image(systemName: symbol)
        .symbolRenderingMode(duotone ? .palette : .monochrome)
        .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
    }
  }
}

/// Near-black glossy tile (Droppy-style): deep falloff toward the bottom, with a rim that
/// catches light at the top edge and fades out, so it reads like a tiny app icon.
/// Corner scales with `size`, so the same tile works from sidebar rows up to page heroes.
/// No drop shadow at any size; large tiles take an Icon Composer-style specular rim.
struct PreferencesIconTile<Glyph: View>: View {
  var size: CGFloat
  var tint: PreferencesIconTint = .blue
  var duotone = false
  @ViewBuilder let glyph: () -> Glyph

  private var isLarge: Bool { size > 36 }

  var body: some View {
    let shape = isLarge ? Radius.rect(size * 0.24) : Radius.controlRect(forHeight: size)
    styledGlyph
      .frame(width: size, height: size)
      .background {
        shape.fill(LinearGradient(
          colors: [Color(white: 0.18), Color(white: 0.05)],
          startPoint: .top,
          endPoint: .bottom
        ))
      }
      .overlay {
        if isLarge {
          specularRim(shape)
        } else {
          shape.strokeBorder(
            LinearGradient(
              colors: [Color.white.opacity(0.24), Color.white.opacity(0.04)],
              startPoint: .top,
              endPoint: .bottom
            ),
            lineWidth: 0.5
          )
        }
      }
  }

  @ViewBuilder
  private var styledGlyph: some View {
    if duotone {
      glyph().foregroundStyle(PreferencesIconTint.silver, tint.gradient)
    } else {
      glyph().foregroundStyle(tint.gradient)
    }
  }

  /// Light hits the top-left edge and glints again at the bottom-right, like the glass edge
  /// Icon Composer renders on macOS 26 icons; a dark inner hairline keeps the rim off the fill.
  private func specularRim(_ shape: RoundedRectangle) -> some View {
    let rimWidth = size * 0.022
    return ZStack {
      shape.strokeBorder(
        LinearGradient(
          stops: [
            .init(color: Color.white.opacity(0.55), location: 0),
            .init(color: Color.white.opacity(0.16), location: 0.3),
            .init(color: Color.white.opacity(0.05), location: 0.55),
            .init(color: Color.white.opacity(0.32), location: 1),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        ),
        lineWidth: rimWidth
      )
      shape
        .inset(by: rimWidth)
        .strokeBorder(Color.black.opacity(0.55), lineWidth: 0.75)
    }
  }
}

struct PreferencesAppIconImage: View {
  @ObservedObject private var appIconManager = AppIconManager.shared
  var size: CGFloat

  var body: some View {
    Image(nsImage: appIconManager.currentIconImage)
      .resizable()
      .interpolation(.high)
      .antialiased(true)
      .scaledToFit()
      .frame(width: size, height: size)
  }
}
