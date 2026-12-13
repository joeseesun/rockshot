//
//  TranslationOverlay.swift
//  Rockshot
//
//  A reusable local Vision layout. The image never goes to a translator.
//  Each language/engine gets a stable subset of the blocks in reading order.
//

import AppKit
import CoreGraphics
import Foundation

nonisolated struct TranslationOverlay: Sendable {
  /// Pixel coordinates with a bottom-left origin, the same as the drawing context.
  /// Keep the individual rows to avoid erasing the spaces around ragged paragraphs.
  struct Region: Sendable {
    let text: String
    let rows: [CGRect]
    let bounds: CGRect
    let rowHeight: CGFloat
    let alignment: TranslationTextAlignment

    @MainActor
    func needsTranslation(to target: TranslationLanguage) -> Bool {
      // Short Chinese labels seldom reach the language detector's confidence threshold.
      if target.identifier.hasPrefix("zh") {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if !letters.isEmpty, letters.allSatisfy({ $0.properties.isIdeographic }) {
          let transform = StringTransform(target.identifier == "zh-Hant" ? "Simplified-Traditional" : "Traditional-Simplified")
          if text.applyingTransform(transform, reverse: false) == text { return false }
        }
      }
      return AnnotateAutoTranslateLayout.shouldTranslate(text, targetLanguage: target)
    }
  }

  // Resolve NLP/link filtering once per target. Reusing the same indices also
  // avoids any chance of reranking labels between the request and its response.
  @MainActor private final class Selection {
    var indices: [String: [Int]] = [:]
  }

  private let selection: Selection
  let image: CGImage
  let size: CGSize
  let regions: [Region]

  var sourceText: String { regions.map(\.text).joined(separator: "\n") }

  @MainActor
  static func detect(in image: NSImage, languageIdentifier: String?) async throws -> TranslationOverlay {
    guard let bitmap = AnnotateExporter.bestCGImage(from: image) else {
      throw AnnotateAutoTranslateError.imageUnavailable
    }
    // Vision expresses minimum text height relative to the image. Feeding a
    // 20,000 px screenshot in one request loses normal-sized UI text. Use
    // overlapping full-width strips, sequentially to bound peak bitmap memory.
    var lines: [OCRTextLine] = []
    for strip in strips(height: bitmap.height) {
      try Task.checkCancellation()
      let crop = CGRect(x: 0, y: strip.lowerBound, width: bitmap.width, height: strip.count)
      guard let page = strip.count == bitmap.height ? bitmap : bitmap.cropping(to: crop) else {
        throw AnnotateAutoTranslateError.imageUnavailable
      }
      do {
        let result = try await OCRService.shared.recognizeLayout(
          OCRRequest(image: page, preferredLanguageIdentifier: languageIdentifier)
        )
        append(result.lines, from: strip, height: bitmap.height, to: &lines)
      } catch OCRError.noTextFound {
        continue // An empty strip does not invalidate the rest of a long screenshot.
      }
    }
    try Task.checkCancellation()
    let layout = TranslationOverlay(image: bitmap, size: image.size, lines: lines)
    guard !layout.regions.isEmpty else { throw AnnotateAutoTranslateError.noText }
    return layout
  }

  static func strips(height: Int) -> [Range<Int>] {
    guard height > 2400 else { return [0..<height] }
    let count = (height + 1799) / 1800
    return (0..<count).map { index in
      let top = max(0, height * index / count - 96)
      let bottom = min(height, height * (index + 1) / count + 96)
      return top..<bottom
    }
  }

  /// Crop rectangles are top-down; Vision boxes are bottom-up. Prefer complete
  /// lines from the overlapping neighbor over glyphs truncated by a crop edge.
  @MainActor
  static func append(_ lines: [OCRTextLine], from strip: Range<Int>, height: Int, to page: inout [OCRTextLine]) {
    if strip.count == height {
      page = lines
      return
    }
    let scale = CGFloat(strip.count) / CGFloat(height)
    let base = CGFloat(height - strip.upperBound) / CGFloat(height)
    let prior = page.filter { $0.boundingBox.minY < base + scale }
    for line in lines {
      var box = line.boundingBox
      if strip.lowerBound > 0, (1 - box.maxY) * CGFloat(strip.count) < 4 { continue }
      if strip.upperBound < height, box.minY * CGFloat(strip.count) < 4 { continue }
      box.origin.y = base + box.minY * scale
      box.size.height *= scale
      let duplicate = prior.contains { previous in
        let old = previous.boundingBox
        let overlap = old.intersection(box)
        return overlap.height > min(old.height, box.height) * 0.6
          && overlap.width > min(old.width, box.width) * 0.6
      }
      if !duplicate {
        page.append(OCRTextLine(text: line.text, confidence: line.confidence, boundingBox: box))
      }
    }
  }

  @MainActor
  init(image: CGImage, size: CGSize, lines: [OCRTextLine]) {
    self.selection = Selection()
    self.image = image
    let pixels = CGSize(width: image.width, height: image.height)
    self.size = size.width > 0 && size.height > 0 ? size : pixels
    let canvas = CGRect(origin: .zero, size: pixels)
    // Let the formatter infer CJK per paragraph. The user's UI language need not
    // match the screen text (e.g. English prose in a Chinese browser).
    let formatter = OCRTextLayoutFormatter(imageSize: pixels, prefersCJK: false)
    let blocks = Self.runs(lines, aspect: formatter.aspectRatio).flatMap { formatter.blocks($0) }
    regions = blocks.compactMap { block in
      let rows = block.rowBoxes.map {
        VisionImageGeometry.annotateRect(fromVisionBoundingBox: $0, imageSize: pixels).intersection(canvas)
      }.filter { $0.width >= 1 && $0.height >= 1 }
      let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty, !rows.isEmpty else { return nil }
      let height = rows.map(\.height).reduce(0, +) / CGFloat(rows.count)
      return Region(
        text: text, rows: rows, bounds: rows.reduce(CGRect.null) { $0.union($1) }, rowHeight: height,
        alignment: AnnotateAutoTranslateLayout.alignment(of: rows, rowHeight: height)
      )
    }
  }

  /// A short heading followed by body text and five consecutive sidebar controls
  /// can both look like paragraphs to a plain OCR reflow algorithm. Partition by
  /// column and by whether the previous line is long enough to wrap first.
  @MainActor
  private static func runs(_ lines: [OCRTextLine], aspect: CGFloat) -> [[OCRTextLine]] {
    var groups: [[OCRTextLine]] = []
    for line in lines {
      let box = line.boundingBox
      guard box.width > 0, box.height > 0 else { continue }
      let index = groups.lastIndex { group in
        guard let previous = group.last else { return false }
        let upper = previous.boundingBox
        let height = max(upper.height, box.height)
        let gap = upper.minY - box.maxY
        let sameRow = abs(box.midY - upper.midY) <= height * 0.5
        if sameRow {
          let spacing = (box.minX - upper.maxX) * aspect
          guard spacing >= 0, spacing <= height * 0.55 else { return false }
        } else {
          guard gap >= -height * 0.28, gap <= height * 0.55,
                min(upper.height, box.height) >= height * 0.76,
                upper.width * aspect >= upper.height * 7,
                abs(upper.minX - box.minX) * aspect <= height * 1.2,
                !OCRTextLayoutFormatter.startsWithListMarker(line.text) else { return false }
        }
        // Avoid merging a URL, a timestamp or a Chinese label into other text.
        guard let first = line.text.unicodeScalars.first(where: { $0.properties.isAlphabetic }),
              let last = previous.text.unicodeScalars.first(where: { $0.properties.isAlphabetic }),
              !line.text.contains("://"), !previous.text.contains("://") else { return false }
        return first.properties.isIdeographic == last.properties.isIdeographic
      }
      if let index {
        groups[index].append(line)
      } else {
        groups.append([line])
      }
    }
    // A control can sit inside the ragged edge of a paragraph. Never let
    // reflow across those lines paint over an independent control.
    return groups.flatMap { group -> [[OCRTextLine]] in
      guard group.count > 1 else { return [group] }
      let union = group.reduce(CGRect.null) { $0.union($1.boundingBox) }
      if lines.contains(where: { line in
        let box = line.boundingBox
        return union.contains(CGPoint(x: box.midX, y: box.midY)) && !group.contains { $0.boundingBox == box }
      }) {
        return group.map { [$0] }
      }
      return [group]
    }
  }

  @MainActor
  private func indices(for target: TranslationLanguage) -> [Int] {
    if let cached = selection.indices[target.identifier] { return cached }
    let selected = regions.indices.filter { regions[$0].needsTranslation(to: target) }
    selection.indices[target.identifier] = selected
    return selected
  }

  @MainActor
  func texts(for target: TranslationLanguage) -> [String] {
    indices(for: target).map { regions[$0].text }
  }

  /// Nil, missing and unchanged translations leave the source pixels intact.
  /// The renderer always starts from the original when switching languages.
  @MainActor
  func render(_ translations: [String?], target: TranslationLanguage) async throws -> NSImage {
    try Task.checkCancellation()
    let indices = indices(for: target)
    let rtl = target.identifier == "ar"
    let worker = Task.detached(priority: .userInitiated) {
      try TranslationOverlayRenderer.draw(self, indices: indices, translations: translations, rtl: rtl)
    }
    let result = try await withTaskCancellationHandler {
      try await worker.value
    } onCancel: {
      worker.cancel()
    }
    try Task.checkCancellation()
    return NSImage(cgImage: result, size: size)
  }
}
