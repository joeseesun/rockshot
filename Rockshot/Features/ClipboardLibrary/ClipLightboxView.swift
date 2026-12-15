//
//  ClipLightboxView.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（lightboxItem、lightboxImages、复制/粘贴/定位）；
//           ClipLibraryStore.payloads（剪贴原图）；CaptureHistoryRecord.fileURL（截图原图）；ClipVisualStyle
//  [OUTPUT]: ClipLightboxView
//  [POS]: 剪贴板面板的图片灯箱，盖住整个面板。空格或卡片放大按钮打开，Esc、空格或点暗处关闭。
//         ← → 在当前筛选结果的图片间切换（键盘由 ClipboardPanel 路由）。双击图片或工具栏按钮在适合窗口与实际大小间切换。
//         原图在后台线程解码，切换时先显示缩略图，不卡主线程。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

struct ClipLightboxView: View {
  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel

  @State private var fullImage: NSImage?
  @State private var actualSize = false

  var body: some View {
    let images = viewModel.lightboxImages
    let index = images.firstIndex { $0.id == item.id }

    ZStack {
      Color.black.opacity(0.82)
        .contentShape(Rectangle())
        .onTapGesture { viewModel.lightboxItem = nil }

      VStack(spacing: 0) {
        toolbar(index: index, total: images.count)
        imageArea
          .padding(.horizontal, 56)
          .padding(.bottom, 20)
      }

      if let index {
        HStack {
          stepButton("chevron.left", enabled: index > 0) { viewModel.stepLightbox(by: -1) }
          Spacer()
          stepButton("chevron.right", enabled: index < images.count - 1) { viewModel.stepLightbox(by: 1) }
        }
        .padding(.horizontal, 12)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .task(id: "\(item.id.uuidString)-\(actualSize)") {
      fullImage = await Self.loadFullImage(for: item, actualSize: actualSize)
    }
    .onChange(of: item.id) { _ in
      actualSize = false
      fullImage = nil
    }
  }

  // ------------------------------------------------------------
  // 工具栏：标题、尺寸、序号与动作
  // ------------------------------------------------------------

  private func toolbar(index: Int?, total: Int) -> some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.system(size: 14, weight: .semibold))
          .lineLimit(1)
        Text([ClipVisualStyle.imageCaption(of: item), index.map { "\($0 + 1) / \(total)" }]
          .compactMap { $0 }
          .filter { !$0.isEmpty }
          .joined(separator: "  ·  "))
          .font(.system(size: 12).monospacedDigit())
          .foregroundStyle(.white.opacity(0.6))
      }
      Spacer(minLength: 12)
      toolbarButton(actualSize ? "arrow.down.right.and.arrow.up.left" : "1.magnifyingglass",
                    help: actualSize ? L10n.ClipboardLibrary.zoomFit : L10n.ClipboardLibrary.zoomActual) {
        actualSize.toggle()
      }
      toolbarButton("folder", help: L10n.ClipboardLibrary.revealInFinder) { viewModel.reveal(item) }
      toolbarButton("doc.on.doc", help: L10n.ClipboardLibrary.copy) { viewModel.copy(item) }
      Button(L10n.ClipboardLibrary.paste) { viewModel.activate(item) }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
      toolbarButton("xmark", help: L10n.ClipboardLibrary.close) { viewModel.lightboxItem = nil }
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 16)
    .frame(height: 56)
  }

  private func toolbarButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 13, weight: .semibold))
        .frame(width: 30, height: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.12)))
        .contentShape(Rectangle())
    }
    .buttonStyle(ClipPressStyle())
    .tip(help)
    .accessibilityLabel(help)
  }

  private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 36, height: 36)
        .background(Circle().fill(Color.white.opacity(0.14)))
        .contentShape(Circle())
    }
    .buttonStyle(ClipPressStyle())
    .opacity(enabled ? 1 : 0)
    .allowsHitTesting(enabled)
  }

  // ------------------------------------------------------------
  // 图片：适合窗口或实际大小（可滚动）
  // ------------------------------------------------------------

  @ViewBuilder
  private var imageArea: some View {
    if let gifURL = ClipAnimatedGIFView.gifURL(for: item) {
      ClipAnimatedGIFView(url: gifURL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
    } else if let image = fullImage ?? ClipThumbnailCache.shared.thumbnail(for: item) {
      if actualSize, let pixels = Self.pointSize(of: image) {
        ScrollView([.horizontal, .vertical]) {
          Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: pixels.width, height: pixels.height)
            .onTapGesture(count: 2) { actualSize = false }
        }
      } else {
        Image(nsImage: image)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fit)
          .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
          .onTapGesture(count: 2) { actualSize = true }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    } else {
      ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// 实际大小按 Retina 屏折算：像素 ÷ 屏幕缩放。
  private static func pointSize(of image: NSImage) -> CGSize? {
    guard let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    return CGSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
  }

  private static func loadFullImage(for item: ClipFeedItem, actualSize: Bool) async -> NSImage? {
    let maxEdge: Int? = actualSize ? nil : 2880
    switch item {
    case .capture(let record, _, _, _):
      let url = record.fileURL
      return await Task.detached(priority: .userInitiated) {
        ClipThumbnailCache.decodeImage(at: url, maxPixelSize: maxEdge)
      }.value
    case .clip(let record):
      let payloads = ClipLibraryStore.shared.payloads
      let id = record.id, fallback = record.fileURLs.first
      let repURLs = payloads.imageRepresentationURLs(id: id)
      return await Task.detached(priority: .userInitiated) {
        if let fallback, let img = ClipThumbnailCache.decodeImage(at: fallback, maxPixelSize: maxEdge) {
          return img
        }
        for url in repURLs {
          if let img = ClipThumbnailCache.decodeImage(at: url, maxPixelSize: maxEdge) {
            return img
          }
        }
        return payloads.loadImage(id: id, fallbackFileURL: fallback)
      }.value
    }
  }
}
