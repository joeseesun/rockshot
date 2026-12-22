//
//  SearchablePDFExporter.swift
//  Rockshot
//
//  Multi-page PDF exporter with an optional invisible searchable text layer.
//  Any text line intersecting a redacted pixel region is strictly stripped from
//  the PDF text stream so redacted content cannot be copied or searched later.
//

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum SearchablePDFPageSize: String, CaseIterable, Identifiable, Sendable {
  case picture
  case a4
  case letter

  var id: String { rawValue }

  var paperPoints: CGSize? {
    switch self {
    case .picture: return nil
    case .a4: return CGSize(width: 595.28, height: 841.89)
    case .letter: return CGSize(width: 612.0, height: 792.0)
    }
  }

  @MainActor var displayTitle: String {
    let zh = AreaSelectionStyleOption.prefersChinese
    switch self {
    case .picture: return zh ? "匹配图片尺寸" : "Match image size"
    case .a4: return "A4"
    case .letter: return "US Letter"
    }
  }
}

/// Text line in upright image pixel coordinates (top-left origin).
nonisolated struct SearchablePDFTextLine: Equatable, Sendable {
  let text: String
  let pixelBounds: CGRect

  init(text: String, pixelBounds: CGRect) {
    self.text = text
    self.pixelBounds = pixelBounds
  }
}

nonisolated struct SearchablePDFPageInput: Sendable {
  let image: CGImage
  let textLines: [SearchablePDFTextLine]
  /// Redacted regions in upright image pixel coordinates (top-left origin).
  let redactedPixelRects: [CGRect]

  init(
    image: CGImage,
    textLines: [SearchablePDFTextLine] = [],
    redactedPixelRects: [CGRect] = []
  ) {
    self.image = image
    self.textLines = textLines
    self.redactedPixelRects = redactedPixelRects
  }
}

struct SearchablePDFExportSourceItem: Identifiable, Sendable {
  let id: UUID
  let url: URL
  let title: String
  let redactedPixelRects: [CGRect]

  init(id: UUID = UUID(), url: URL, title: String, redactedPixelRects: [CGRect] = []) {
    self.id = id
    self.url = url
    self.title = title
    self.redactedPixelRects = redactedPixelRects
  }
}

nonisolated enum SearchablePDFExporter {
  static let pageMargin: CGFloat = 36
  static let redactionSafetyPadding: CGFloat = 2

  /// Filters out any line that overlaps a redacted region (expanded by 2px safety margin).
  static func visibleTextLines(
    from lines: [SearchablePDFTextLine],
    excluding redactedPixelRects: [CGRect]
  ) -> [SearchablePDFTextLine] {
    guard !redactedPixelRects.isEmpty else {
      return lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    let expanded = redactedPixelRects.map {
      $0.standardized.insetBy(dx: -redactionSafetyPadding, dy: -redactionSafetyPadding)
    }
    return lines.filter { line in
      let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return false }
      let box = line.pixelBounds.standardized
      return !expanded.contains(where: { $0.intersects(box) })
    }
  }

  /// Computes page media box and bottom-left-origin image draw rect for a given page size.
  static func layout(
    for pixelSize: CGSize,
    pageSize: SearchablePDFPageSize
  ) -> (mediaBox: CGRect, drawRect: CGRect) {
    let safeW = max(1, pixelSize.width)
    let safeH = max(1, pixelSize.height)

    guard let uprightPaper = pageSize.paperPoints else {
      let box = CGRect(x: 0, y: 0, width: safeW, height: safeH)
      return (box, box)
    }

    let isLandscape = safeW > safeH
    let paper = isLandscape
      ? CGSize(width: max(uprightPaper.width, uprightPaper.height), height: min(uprightPaper.width, uprightPaper.height))
      : CGSize(width: min(uprightPaper.width, uprightPaper.height), height: max(uprightPaper.width, uprightPaper.height))
    let mediaBox = CGRect(origin: .zero, size: paper)
    let maxW = max(1, paper.width - pageMargin * 2)
    let maxH = max(1, paper.height - pageMargin * 2)
    let scale = min(maxW / safeW, maxH / safeH)
    let drawW = safeW * scale
    let drawH = safeH * scale
    let drawRect = CGRect(
      x: (paper.width - drawW) * 0.5,
      y: (paper.height - drawH) * 0.5,
      width: drawW,
      height: drawH
    )
    return (mediaBox, drawRect)
  }

  static func export(
    pages: [SearchablePDFPageInput],
    to outputURL: URL,
    pageSize: SearchablePDFPageSize,
    searchableText: Bool
  ) throws {
    guard !pages.isEmpty else {
      throw NSError(
        domain: "RockshotPDFExport",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "No pages to export"]
      )
    }

    var initialBox = layout(
      for: CGSize(width: pages[0].image.width, height: pages[0].image.height),
      pageSize: pageSize
    ).mediaBox

    guard let consumer = CGDataConsumer(url: outputURL as CFURL),
          let context = CGContext(consumer: consumer, mediaBox: &initialBox, nil) else {
      throw NSError(
        domain: "RockshotPDFExport",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "Could not create PDF context"]
      )
    }

    for page in pages {
      let pixelSize = CGSize(width: page.image.width, height: page.image.height)
      let pageLayout = layout(for: pixelSize, pageSize: pageSize)
      var mediaBox = pageLayout.mediaBox
      let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
      context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)

      context.interpolationQuality = .high
      context.draw(page.image, in: pageLayout.drawRect)

      if searchableText {
        let safeLines = visibleTextLines(from: page.textLines, excluding: page.redactedPixelRects)
        drawInvisibleTextLayer(
          safeLines,
          pixelSize: pixelSize,
          drawRect: pageLayout.drawRect,
          in: context
        )
      }

      context.endPDFPage()
    }

    context.closePDF()
  }

  private static func drawInvisibleTextLayer(
    _ lines: [SearchablePDFTextLine],
    pixelSize: CGSize,
    drawRect: CGRect,
    in context: CGContext
  ) {
    guard pixelSize.width > 0, pixelSize.height > 0, !lines.isEmpty else { return }
    let scaleX = drawRect.width / pixelSize.width
    let scaleY = drawRect.height / pixelSize.height

    context.saveGState()
    context.setTextDrawingMode(.invisible)
    context.textMatrix = .identity

    for line in lines {
      let box = line.pixelBounds.standardized
      guard box.width > 0, box.height > 0 else { continue }
      let pdfRect = CGRect(
        x: drawRect.minX + box.minX * scaleX,
        y: drawRect.maxY - box.maxY * scaleY,
        width: box.width * scaleX,
        height: box.height * scaleY
      )
      let fontSize = max(4, pdfRect.height * 0.85)
      let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
      let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font
      ]
      let attrString = NSAttributedString(string: line.text, attributes: attributes)
      let ctLine = CTLineCreateWithAttributedString(attrString)
      let naturalWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
      let horizScale = (naturalWidth > 0 && pdfRect.width > 0) ? (pdfRect.width / naturalWidth) : 1.0

      context.saveGState()
      context.textMatrix = CGAffineTransform(
        a: horizScale,
        b: 0,
        c: 0,
        d: 1,
        tx: pdfRect.minX,
        ty: pdfRect.minY + pdfRect.height * 0.15
      )
      CTLineDraw(ctLine, context)
      context.restoreGState()
    }

    context.restoreGState()
  }

  /// Converts Vision normalized bottom-left boxes into upright image pixel rects (top-left origin).
  static func textLines(from ocrResult: OCRResult, imageWidth: Int, imageHeight: Int) -> [SearchablePDFTextLine] {
    let w = CGFloat(imageWidth)
    let h = CGFloat(imageHeight)
    return ocrResult.lines.compactMap { line in
      let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      let box = line.boundingBox
      let pixelRect = CGRect(
        x: box.minX * w,
        y: (1.0 - box.maxY) * h,
        width: box.width * w,
        height: box.height * h
      )
      return SearchablePDFTextLine(text: trimmed, pixelBounds: pixelRect)
    }
  }
}

@MainActor
final class SearchablePDFExportSheetController: NSObject, NSWindowDelegate {
  static let shared = SearchablePDFExportSheetController()

  private var window: NSWindow?

  override private init() {
    super.init()
  }

  func present(items: [SearchablePDFExportSourceItem], defaultFileName: String) {
    guard !items.isEmpty else { return }
    let root = SearchablePDFExportView(
      items: items,
      defaultFileName: defaultFileName,
      onClose: { [weak self] in
        self?.window?.performClose(nil)
      }
    )

    let win = self.window ?? NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    win.isReleasedWhenClosed = false
    win.delegate = self
    win.title = AreaSelectionStyleOption.prefersChinese ? "导出 PDF" : "Export PDF"
    win.contentView = NSHostingView(rootView: root)
    win.center()
    self.window = win
    NSApp.activate(ignoringOtherApps: true)
    win.makeKeyAndOrderFront(nil)
  }

  func windowWillClose(_ notification: Notification) {
    guard let closing = notification.object as? NSWindow, closing === window else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.window === closing, !closing.isVisible else { return }
      closing.contentView = nil
      closing.delegate = nil
      self.window = nil
      MemoryPressureCoordinator.shared.reclaimIdleMemory()
    }
  }
}

private struct SearchablePDFExportView: View {
  let items: [SearchablePDFExportSourceItem]
  let defaultFileName: String
  let onClose: () -> Void

  @State private var pageSize: SearchablePDFPageSize = .a4
  @State private var searchableText = true
  @State private var isExporting = false
  @State private var statusText: String = ""
  @State private var errorText: String?

  private var isChinese: Bool { AreaSelectionStyleOption.prefersChinese }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(
        isChinese
          ? "将 \(items.count) 张图片导出为一个 PDF 文件"
          : "Export \(items.count) image(s) into a single PDF"
      )
      .font(.system(size: 13, weight: .semibold))

      Picker(isChinese ? "纸张尺寸" : "Page Size", selection: $pageSize) {
        ForEach(SearchablePDFPageSize.allCases) { size in
          Text(size.displayTitle).tag(size)
        }
      }
      .pickerStyle(.segmented)

      Toggle(isOn: $searchableText) {
        VStack(alignment: .leading, spacing: 2) {
          Text(isChinese ? "嵌入可搜索文字（本地 OCR）" : "Embed searchable text (on-device OCR)")
            .font(.system(size: 12.5, weight: .medium))
          Text(
            isChinese
              ? "自动剔除被打码遮挡区域的文本，防止 PDF 底层文字泄露。"
              : "Automatically omits text overlapping redacted regions."
          )
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
        }
      }

      if let errorText {
        Text(errorText)
          .font(.system(size: 11.5))
          .foregroundStyle(.red)
      } else if !statusText.isEmpty {
        Text(statusText)
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
      }

      Spacer(minLength: 4)

      HStack {
        Spacer()
        Button(isChinese ? "取消" : "Cancel") {
          onClose()
        }
        .disabled(isExporting)

        Button {
          startExport()
        } label: {
          if isExporting {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(isChinese ? "导出中…" : "Exporting…")
            }
          } else {
            Text(isChinese ? "选择位置并导出…" : "Export…")
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(isExporting)
      }
    }
    .padding(20)
    .frame(width: 420)
  }

  private func startExport() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.pdf]
    panel.canCreateDirectories = true
    let cleanName = defaultFileName.isEmpty ? "Rockshot_Export" : defaultFileName
    panel.nameFieldStringValue = cleanName.hasSuffix(".pdf") ? cleanName : "\(cleanName).pdf"
    guard panel.runModal() == .OK, let outputURL = panel.url else { return }

    isExporting = true
    errorText = nil
    let selectedPageSize = pageSize
    let embedText = searchableText
    let sourceItems = items

    Task { @MainActor in
      var pages: [SearchablePDFPageInput] = []
      for (idx, item) in sourceItems.enumerated() {
        statusText = isChinese
          ? "正在处理 \(idx + 1)/\(sourceItems.count)…"
          : "Processing \(idx + 1)/\(sourceItems.count)…"
        guard let cgImage = await Task.detached(priority: .userInitiated, operation: {
          BatchOCRService.loadCGImage(at: item.url)
        }).value else {
          continue
        }
        var lines: [SearchablePDFTextLine] = []
        if embedText {
          let req = OCRRequest(
            image: cgImage,
            preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
            contentType: .denseDocument
          )
          if let result = try? await OCRService.shared.recognizeLayout(req) {
            lines = SearchablePDFExporter.textLines(
              from: result,
              imageWidth: cgImage.width,
              imageHeight: cgImage.height
            )
          }
        }
        pages.append(
          SearchablePDFPageInput(
            image: cgImage,
            textLines: lines,
            redactedPixelRects: item.redactedPixelRects
          )
        )
      }

      do {
        try await Task.detached(priority: .userInitiated) {
          try SearchablePDFExporter.export(
            pages: pages,
            to: outputURL,
            pageSize: selectedPageSize,
            searchableText: embedText
          )
        }.value
        isExporting = false
        statusText = ""
        AppToastManager.shared.show(
          message: isChinese ? "已导出 PDF" : "PDF exported",
          style: .success,
          duration: 1.8,
          variant: .compact
        )
        NSWorkspace.shared.activateFileViewerSelecting([outputURL])
        onClose()
      } catch {
        isExporting = false
        errorText = error.localizedDescription
      }
    }
  }
}
