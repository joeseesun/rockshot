//
//  ClipAIExport.swift
//  Rockshot
//
//  [INPUT]: ImageIO（缩略图解码，不放大）；ImageEncoderSupport.encodePNG；ClipPayloadStore.imageRepresentationURLs（剪贴图片文件）；
//           ClipFeedItem / ClipRecord / CaptureHistoryRecord；RockshotPasteboardWrites（自写标记）
//  [OUTPUT]: ClipAIImageDownscaler（长边 ≤ 1568px 的 PNG）、ClipMarkdownExporter（条目 → Markdown）、
//           ClipPasteService.copyAIOptimizedImage / copyMarkdown / canCopyAsAIImage
//  [POS]: 面板「复制为 AI 优化图」与「复制为 Markdown」的实现。
//         1568px 是 Claude 视觉输入的长边上限，超过会被服务端再缩，白白多传字节。
//         5K Retina 截图的解码与编码在后台线程完成，只有最后写剪贴板回主线程。
//         写入即登记为自写并跳过入库，ClipboardMonitor 与粘贴栈都不会把它当新复制。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import ImageIO
import UniformTypeIdentifiers

// ============================================================
// MARK: - Image downscaler
// ============================================================

/// 优化后的图片。`wasDownscaled` 为 false 表示原图长边已在上限内，只重新编码。
nonisolated struct ClipAIImage: Equatable, Sendable {
  let pngData: Data
  let width: Int
  let height: Int
  let wasDownscaled: Bool
}

nonisolated enum ClipAIImageDownscaler {
  static let maxPixel = 1568

  /// 等比缩到长边 ≤ maxPixel，绝不放大。
  static func targetSize(width: Int, height: Int, maxPixel: Int = maxPixel) -> (width: Int, height: Int) {
    let longSide = max(width, height)
    guard longSide > maxPixel, width > 0, height > 0, maxPixel > 0 else { return (width, height) }
    let scale = Double(maxPixel) / Double(longSide)
    return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
  }

  /// 按顺序尝试每个候选文件，返回第一个可解码的结果。
  static func optimized(fromFiles urls: [URL], maxPixel: Int = maxPixel) -> ClipAIImage? {
    for url in urls {
      if let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
         let result = optimized(from: imageSource, maxPixel: maxPixel)
      {
        return result
      }
    }
    return nil
  }

  static func optimized(from data: Data, maxPixel: Int = maxPixel) -> ClipAIImage? {
    guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return optimized(from: imageSource, maxPixel: maxPixel)
  }

  private static func optimized(from imageSource: CGImageSource, maxPixel: Int) -> ClipAIImage? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0
    else { return nil }
    let target = targetSize(width: width, height: height, maxPixel: maxPixel)
    let didShrink = target.width != width || target.height != height
    // 不缩时也走缩略图通道，保证 EXIF 方向被统一应用；上限取原长边，不会放大。
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: max(target.width, target.height),
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary),
          let png = ImageEncoderSupport.encodePNG(cgImage)
    else { return nil }
    return ClipAIImage(pngData: png, width: cgImage.width, height: cgImage.height, wasDownscaled: didShrink)
  }
}

// ============================================================
// MARK: - Markdown
// ============================================================

enum ClipMarkdownExporter {
  /// 附带的识别文字上限，避免整页文档把 Markdown 撑爆。
  static let maxRecognizedTextLength = 4000

  /// 条目转 Markdown。`imageURL` 为图片条目可引用的本地文件（截图用自己的文件，复制图片用物化后的 PNG）。
  /// 没有可写内容时返回 nil。
  static func markdown(for item: ClipFeedItem, imageURL: URL? = nil) -> String? {
    switch item {
    case .capture(let record, let recognizedText, _, _):
      let url = record.fileURL
      let name = escapeAlt(record.fileName)
      switch record.captureType {
      case .screenshot, .gif:
        return imageBlock(alt: name, url: imageURL ?? url, recognizedText: recognizedText)
      case .video:
        return "[\(name)](\(url.absoluteString))"
      }
    case .clip(let record):
      return markdown(for: record, imageURL: imageURL)
    }
  }

  private static func markdown(for record: ClipRecord, imageURL: URL?) -> String? {
    let text = record.plainText?.trimmingCharacters(in: .whitespacesAndNewlines)
    switch record.kind {
    case .text, .richText:
      return text.flatMap { $0.isEmpty ? nil : $0 }
    case .link:
      guard let text, !text.isEmpty else { return nil }
      let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
      return title.isEmpty || title == text ? "<\(text)>" : "[\(escapeAlt(title))](\(text))"
    case .code:
      guard let text, !text.isEmpty else { return nil }
      let fence = text.contains("```") ? "~~~~" : "```"
      return "\(fence)\n\(text)\n\(fence)"
    case .color:
      guard let text, !text.isEmpty else { return nil }
      return "`\(text)`"
    case .image:
      guard let url = imageURL ?? record.fileURLs.first else {
        return record.ocrText.flatMap { quote($0) }
      }
      return imageBlock(alt: escapeAlt(record.title), url: url, recognizedText: record.ocrText)
    case .file:
      let urls = record.fileURLs
      guard !urls.isEmpty else { return nil }
      return urls
        .map { "- [\(escapeAlt($0.lastPathComponent))](\($0.absoluteString))" }
        .joined(separator: "\n")
    }
  }

  private static func imageBlock(alt: String, url: URL, recognizedText: String?) -> String {
    var block = "![\(alt)](\(url.absoluteString))"
    if let recognizedText, let quoted = quote(recognizedText) { block += "\n\n" + quoted }
    return block
  }

  /// 识别文字做成引用块，每行加 `> `。空文本返回 nil。
  private static func quote(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let clipped = trimmed.count > maxRecognizedTextLength ? String(trimmed.prefix(maxRecognizedTextLength)) + "…" : trimmed
    return clipped
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { "> " + $0 }
      .joined(separator: "\n")
  }

  private static func escapeAlt(_ text: String) -> String {
    text
      .replacingOccurrences(of: "[", with: "(")
      .replacingOccurrences(of: "]", with: ")")
      .replacingOccurrences(of: "\n", with: " ")
  }
}

// ============================================================
// MARK: - Paste service additions
// ============================================================

extension ClipPasteService {
  /// 只有图片剪贴与截图（不含视频、GIF）提供 AI 优化图。
  static func canCopyAsAIImage(_ item: ClipFeedItem) -> Bool {
    switch item {
    case .clip(let record): return record.kind == .image
    case .capture(let record, _, _, _): return record.captureType == .screenshot
    }
  }

  /// 复制长边 ≤ 1568px 的 PNG。解码与编码在后台线程，返回优化结果；失败返回 nil。
  @discardableResult
  static func copyAIOptimizedImage(_ item: ClipFeedItem) async -> ClipAIImage? {
    let candidates = aiImageCandidates(for: item)
    guard !candidates.isEmpty else { return nil }
    let result = await Task.detached(priority: .userInitiated) {
      ClipAIImageDownscaler.optimized(fromFiles: candidates)
    }.value
    guard let result else { return nil }
    writeAIImage(result)
    if case .clip(let record) = item { ClipLibraryStore.shared.markUsed(id: record.id) }
    return result
  }

  /// 复制 Markdown 文本。没有可写内容时返回 false。
  @discardableResult
  static func copyMarkdown(_ item: ClipFeedItem) -> Bool {
    guard let markdown = ClipMarkdownExporter.markdown(for: item, imageURL: markdownImageURL(for: item)),
          !markdown.isEmpty
    else { return false }
    ClipboardHelper.copyText(markdown, skipClipboardLibrary: true)
    if case .clip(let record) = item { ClipLibraryStore.shared.markUsed(id: record.id) }
    return true
  }

  /// 主线程只收集候选文件路径；读盘、解码、编码都留给后台线程。
  private static func aiImageCandidates(for item: ClipFeedItem) -> [URL] {
    guard canCopyAsAIImage(item) else { return [] }
    switch item {
    case .capture(let record, _, _, _):
      return record.fileExists ? [record.fileURL] : []
    case .clip(let record):
      let files = record.fileURLs.filter {
        UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
          && FileManager.default.fileExists(atPath: $0.path)
      }
      return files + ClipLibraryStore.shared.payloads.imageRepresentationURLs(id: record.id)
    }
  }

  /// 复制图片没有磁盘文件时，物化成 PNG 再引用；截图直接引用自己的文件。
  private static func markdownImageURL(for item: ClipFeedItem) -> URL? {
    guard case .clip(let record) = item, record.kind == .image else { return nil }
    return ClipLibraryStore.shared.payloads.materializeEditorImageURL(id: record.id, fallbackFileURL: record.fileURLs.first)
  }

  private static func writeAIImage(_ image: ClipAIImage) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    let entry = NSPasteboardItem()
    entry.setData(image.pngData, forType: .png)
    // 部分应用只认 TIFF（NSImage 通道），补一份同尺寸的。
    if let tiff = NSBitmapImageRep(data: image.pngData)?.tiffRepresentation {
      entry.setData(tiff, forType: .tiff)
    }
    pasteboard.writeObjects([entry])
    RockshotPasteboardWrites.record(pasteboard, skipClipboardLibrary: true)
  }
}
