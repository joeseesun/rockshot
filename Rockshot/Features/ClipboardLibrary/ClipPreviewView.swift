//
//  ClipPreviewView.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem；ClipPayloadStore（原图）；ClipColorParser；ClipboardPanelViewModel（复制/粘贴/访达显示）；
//           NativeFileDragSourceView（预览文件列表单条原生拖出）；ClipboardPanelController
//  [OUTPUT]: ClipPreviewView（⌘Y / 空格打开的大预览）、ClipTagEditorView（标签编辑）
//  [POS]: 剪贴板面板的二级视图，覆盖在内容区上方。展示元数据（含去重累计复用次数）、底栏一键在访达中显示及多文件预览逐条定位与原生拖出。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import AVFoundation
import AVKit
import SwiftUI

// ============================================================
// MARK: - Preview
// ============================================================

struct ClipPreviewView: View {
  /// Cap rendered CoreText preview length so multi-MB plain-text clips never stall `@MainActor`;
  /// Copy and Paste always deliver 100% of the stored full text from SQLite.
  static let maxPreviewTextScalars = 32_768

  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      Divider().opacity(0.5)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ClipSmartInsightView(item: item, viewModel: viewModel)
          content
          if let text = recognizedText, !text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
              Text(L10n.ClipboardLibrary.recognizedText.uppercased())
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
              Text(text)
                .font(.system(size: 13.5))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      footer
    }
    .padding(16)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08)))
    .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
  }

  private var header: some View {
    HStack(spacing: 10) {
      ClipKindBadge(item: item, size: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
          .font(.system(size: 14.5, weight: .semibold))
          .lineLimit(1)
        HStack(spacing: 6) {
          ClipAppIcon(bundleID: item.sourceAppBundleID, size: 12)
          Text([item.sourceAppName, item.date.formatted(date: .abbreviated, time: .shortened), sizeLabel, reuseCountLabel]
            .compactMap { $0 }
            .joined(separator: " · "))
            .font(.system(size: 12.5).monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
      Spacer()
      ClipTagChips(tags: item.tags, limit: 4)
      Button {
        viewModel.previewItem = nil
      } label: {
        Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
    }
  }

  private var sizeLabel: String? {
    switch item {
    case .clip(let r):
      if let size = ClipVisualStyle.pixelSize(of: item) { return size }
      if let raw = r.plainText {
        if raw.unicodeScalars.count < ClipRecord.inMemoryPlainTextMaxScalars {
          return L10n.ClipboardLibrary.charCount(raw.count)
        }
        return ByteCountFormatter.string(fromByteCount: max(r.byteSize, Int64(raw.utf8.count)), countStyle: .file)
      }
      return ByteCountFormatter.string(fromByteCount: r.byteSize, countStyle: .file)
    case .capture(let r, _, _, _):
      return ClipVisualStyle.pixelSize(of: item) ?? r.formattedFileSize
    }
  }

  private var reuseCountLabel: String? {
    guard case .clip(let r) = item, r.useCount > 0 else { return nil }
    return L10n.ClipboardLibrary.cumulativeUseCount(r.useCount + 1)
  }

  private var recognizedText: String? {
    switch item {
    case .clip(let r): return r.ocrText
    case .capture(_, let text, _, _): return text
    }
  }

  @ViewBuilder
  private var content: some View {
    if let gifURL = ClipAnimatedGIFView.gifURL(for: item) {
      ClipAnimatedGIFView(url: gifURL)
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 320)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    } else if let videoURL = ClipVisualStyle.videoURL(of: item) {
      ClipInlineVideoPreview(url: videoURL)
    } else {
      switch item {
      case .capture(let record, _, _, _):
        if let image = ClipThumbnailCache.decodeImage(at: record.fileURL, maxPixelSize: 1600) {
          fittedImage(image)
        }
      case .clip(let record):
        switch record.kind {
        case .image:
          if let repURL = ClipLibraryStore.shared.payloads.imageRepresentationURLs(id: record.id).first,
             let image = ClipThumbnailCache.decodeImage(at: repURL, maxPixelSize: 1600) {
            fittedImage(image)
          } else if let image = ClipLibraryStore.shared.payloads.loadImage(id: record.id, fallbackFileURL: record.fileURLs.first) {
            fittedImage(image)
          }
        case .color:
          ClipColorFormatStudio(rawColorString: record.title, item: item, viewModel: viewModel)
        case .file:
          LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(record.fileURLs, id: \.self) { url in
              ClipPreviewFileRow(url: url) {
                viewModel.revealFileURLs([url])
              }
            }
          }
        case .code, .text, .richText, .link:
          let previewPayload = resolvedPreviewText(for: record)
          VStack(alignment: .leading, spacing: 8) {
            Text(previewPayload.displayText)
              .font(.system(size: 13.5, design: record.kind == .code ? .monospaced : .default))
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(12)
              .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            if let notice = previewPayload.truncationNotice {
              Text(notice)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }
          }
        }
      }
    }
  }

  static func makePreviewPayload(
    fullText: String,
    byteSize: Int64,
    prefersChinese: Bool = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
  ) -> (displayText: String, truncationNotice: String?) {
    let scalars = fullText.unicodeScalars
    guard scalars.count > maxPreviewTextScalars else {
      return (fullText, nil)
    }
    let endIdx = scalars.index(scalars.startIndex, offsetBy: maxPreviewTextScalars)
    let prefixText = String(scalars[..<endIdx])
    let totalBytes = max(byteSize, Int64(fullText.utf8.count))
    let formattedSize = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    let notice = prefersChinese
      ? "预览仅展示前 32,768 个字符（完整文本共 \(formattedSize)，复制或粘贴仍保持 100% 完整内容）"
      : "Showing first 32,768 characters (\(formattedSize) total; Copy and Paste preserve 100% full text)"
    return (prefixText, notice)
  }

  private func resolvedPreviewText(for record: ClipRecord) -> (displayText: String, truncationNotice: String?) {
    let full = resolvedFullText(for: record) ?? record.title
    return Self.makePreviewPayload(fullText: full, byteSize: record.byteSize)
  }

  private func resolvedFullText(for record: ClipRecord) -> String? {
    guard let raw = record.plainText else { return nil }
    if raw.unicodeScalars.count < ClipRecord.inMemoryPlainTextMaxScalars {
      return raw
    }
    return ClipLibraryStore.shared.fullPlainText(for: record.id) ?? raw
  }

  private func fittedImage(_ image: NSImage) -> some View {
    Image(nsImage: image)
      .resizable()
      .aspectRatio(contentMode: .fit)
      .frame(maxWidth: .infinity, maxHeight: 320)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Text(L10n.ClipboardLibrary.hintBar)
        .font(.system(size: 11.5))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
      Spacer()
      if viewModel.canRevealInFinder(item) {
        Button(L10n.ClipboardLibrary.revealInFinder) { viewModel.reveal(item) }
      }
      if viewModel.canOpenInEditor(item) {
        Button(L10n.ClipboardLibrary.openInEditor) { viewModel.openInEditor(item) }
      }
      Button(L10n.ClipboardLibrary.copy) { viewModel.copy(item) }
      Button(L10n.ClipboardLibrary.paste) { viewModel.activate(item) }
        .keyboardShortcut(.defaultAction)
    }
    .controlSize(.small)
  }
}

private struct ClipPreviewFileRow: View {
  let url: URL
  let onReveal: () -> Void

  @State private var isHovering = false

  var body: some View {
    let exists = url.path.hasPrefix("/Volumes/") || FileManager.default.fileExists(atPath: url.path)
    let icon = ClipThumbnailCache.shared.fileIcon(for: url)

    ZStack(alignment: .trailing) {
      HStack(spacing: 10) {
        Image(nsImage: icon)
          .resizable()
          .frame(width: 32, height: 32)
        VStack(alignment: .leading, spacing: 2) {
          Text(url.lastPathComponent)
            .font(.system(size: 13.5, weight: .medium))
            .lineLimit(1)
          Text(url.deletingLastPathComponent().path)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 28)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.primary.opacity(isHovering ? 0.07 : 0.035))
      )
      .overlay {
        if exists {
          NativeFileDragSourceView(
            payloadProvider: {
              .files([NativeDragFileItem(url: url, thumbnail: icon)])
            },
            excludedHitRects: { bounds in
              [CGRect(x: max(0, bounds.width - 36), y: 0, width: 36, height: bounds.height)]
            },
            onDragWillBegin: { ClipboardPanelController.shared.beginExternalDrag() },
            onDragDidEnd: { succeeded, _ in
              ClipboardPanelController.shared.endExternalDrag(succeeded: succeeded)
            }
          )
        }
      }

      if exists {
        ClipHoverButton(
          symbol: "folder",
          help: L10n.ClipboardLibrary.revealInFinder,
          action: onReveal
        )
        .padding(.trailing, 8)
      }
    }
    .alwaysHover { isHovering = $0 }
  }
}

private struct ClipInlineVideoPreview: View {
  let url: URL
  @State private var player: AVPlayer?

  var body: some View {
    Group {
      if let player {
        VideoPlayer(player: player)
      } else {
        Color.black.opacity(0.18)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 280, maxHeight: 360)
    .clipShape(Radius.rect(Radius.card))
    .onAppear {
      loadAndPlay(url)
    }
    .onChange(of: url) { newURL in
      loadAndPlay(newURL)
    }
    .onDisappear {
      player?.pause()
      player = nil
    }
  }

  private func loadAndPlay(_ targetURL: URL) {
    player?.pause()
    let next = AVPlayer(url: targetURL)
    player = next
    next.play()
  }
}

struct ClipAnimatedGIFView: NSViewRepresentable {
  let url: URL

  static func gifURL(for item: ClipFeedItem) -> URL? {
    switch item {
    case .capture(let record, _, _, _):
      guard record.fileURL.pathExtension.lowercased() == "gif",
            FileManager.default.fileExists(atPath: record.fileURL.path) else { return nil }
      return record.fileURL
    case .clip(let record):
      if let repURL = ClipLibraryStore.shared.payloads.imageRepresentationURLs(id: record.id)
        .first(where: { $0.pathExtension.lowercased() == "gif" }),
         FileManager.default.fileExists(atPath: repURL.path) {
        return repURL
      }
      if let fileURL = record.fileURLs.first(where: { $0.pathExtension.lowercased() == "gif" }),
         FileManager.default.fileExists(atPath: fileURL.path) {
        return fileURL
      }
      return nil
    }
  }

  func makeNSView(context _: Context) -> NSImageView {
    let view = NSImageView()
    view.imageScaling = .scaleProportionallyDown
    view.animates = true
    view.canDrawSubviewsIntoLayer = true
    view.image = SandboxFileAccessManager.shared.withScopedAccess(to: url) {
      NSImage(contentsOf: url)
    }
    return view
  }

  func updateNSView(_ view: NSImageView, context _: Context) {
    view.animates = true
  }

  static func dismantleNSView(_ view: NSImageView, coordinator _: ()) {
    view.animates = false
    view.image = nil
  }
}

// ============================================================
// MARK: - Tag editor
// ============================================================

struct ClipTagEditorView: View {
  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel
  @State private var text: String
  @FocusState private var focused: Bool

  init(item: ClipFeedItem, viewModel: ClipboardPanelViewModel) {
    self.item = item
    self.viewModel = viewModel
    _text = State(initialValue: item.tags.map { "#\($0)" }.joined(separator: " "))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(L10n.ClipboardLibrary.tagsTitle).font(.system(size: 14.5, weight: .semibold))
      TextField("#design #invoice", text: $text)
        .textFieldStyle(.roundedBorder)
        .focused($focused)
        .onSubmit(save)
      Text(L10n.ClipboardLibrary.tagsPrompt).font(.system(size: 12.5)).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button(L10n.ClipboardLibrary.cancel) { viewModel.tagEditorItem = nil }
          .keyboardShortcut(.cancelAction)
        Button(L10n.ClipboardLibrary.save, action: save)
          .keyboardShortcut(.defaultAction)
      }
      .controlSize(.small)
    }
    .padding(16)
    .frame(width: 340)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.1)))
    .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    .onAppear { focused = true }
  }

  private func save() {
    let tags = text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
    viewModel.setTags(tags, for: item)
    viewModel.tagEditorItem = nil
  }
}
