//
//  AnnotateBackdropView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Services/AnnotateBackdropRenderer.swift 的位图缓存；依赖 Models/AnnotateBackdrop.swift 的 BackdropSpec。
 * [OUTPUT]: 提供 AnnotateBackdropView（铺满所给尺寸的背景）与 BackdropSwatchButton（侧栏色块）。
 * [POS]: SwiftUI 侧的背景显示入口。画布预览、Mockup、视频背景面板都用它，
 *        所以界面上看到的背景与导出器画出的背景来自同一个渲染器。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

enum BackdropRenderMode: Equatable {
  /// 同步直出：用于 ImageRenderer 导出路径，确保首帧即完整像素。
  case synchronous
  /// 缓存优先 + 后台异步渲染：命中缓存 0ms 直出；未命中先显示代表色渐变占位，不阻塞开窗首帧。
  case asynchronous(priority: TaskPriority)
}

/// 用渲染器的缓存位图铺满自身。尺寸按 24pt 取整，拖动滑杆时不会逐帧重画。
struct AnnotateBackdropView: View {
  let spec: BackdropSpec
  var renderMode: BackdropRenderMode = .synchronous
  @Environment(\.displayScale) private var displayScale
  @State private var asyncRender: AsyncRenderResult?

  private struct RenderKey: Equatable {
    let spec: BackdropSpec
    let width: Int
    let height: Int
  }

  private struct AsyncRenderResult {
    let key: RenderKey
    let image: CGImage
  }

  var body: some View {
    GeometryReader { proxy in
      let pixelSize = AnnotateBackdropRenderer.previewPixelSize(
        for: proxy.size,
        scale: max(displayScale, 1)
      )
      let renderKey = RenderKey(
        spec: spec,
        width: max(1, Int(pixelSize.width.rounded())),
        height: max(1, Int(pixelSize.height.rounded()))
      )

      switch renderMode {
      case .synchronous:
        backdropContent(
          image: AnnotateBackdropRenderer.image(spec, pixelSize: pixelSize),
          size: proxy.size
        )

      case .asynchronous(let priority):
        let readyImage = AnnotateBackdropRenderer.cachedImage(spec, pixelSize: pixelSize)
          ?? (asyncRender?.key == renderKey ? asyncRender?.image : nil)

        backdropContent(image: readyImage, size: proxy.size)
          .task(id: renderKey) {
            guard AnnotateBackdropRenderer.cachedImage(spec, pixelSize: pixelSize) == nil else {
              return
            }
            let targetSpec = spec
            let targetSize = pixelSize
            let image = await Task.detached(priority: priority) {
              AnnotateBackdropRenderer.image(targetSpec, pixelSize: targetSize)
            }.value
            guard !Task.isCancelled, let image else { return }
            asyncRender = AsyncRenderResult(key: renderKey, image: image)
          }
      }
    }
  }

  @ViewBuilder
  private func backdropContent(image: CGImage?, size: CGSize) -> some View {
    if let image {
      Image(decorative: image, scale: 1)
        .resizable()
        .interpolation(.high)
        .frame(width: size.width, height: size.height)
    } else {
      LinearGradient(
        colors: spec.representativeColors.map(\.color),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    }
  }
}

/// 侧栏里的背景色块。悬停显示名称；「自动」带一枚闪光角标。
struct BackdropSwatchButton: View {
  let preset: GradientPreset
  let spec: BackdropSpec
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      AnnotateBackdropView(spec: spec, renderMode: .asynchronous(priority: .background))
        .overlay(alignment: .bottomTrailing) {
          if preset == .auto {
            Image(systemName: "sun.max")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.white)
              .padding(3)
              .background(Circle().fill(.black.opacity(0.35)))
              .padding(3)
          }
        }
        .sidebarItemStyle(isSelected: isSelected)
    }
    .buttonStyle(.plain)
    .tip(preset == .auto ? "\(preset.displayName) · \(L10n.AnnotateBackdrop.autoHelp)" : preset.displayName)
    .accessibilityLabel(preset.displayName)
  }
}
