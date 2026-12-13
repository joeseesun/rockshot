//
//  TranslationOverlayRenderer.swift
//  Rockshot
//
//  Draws translated paragraphs on the original pixel grid. All expensive sampling,
//  typesetting and compositing runs off the main actor.
//

import AppKit
import CoreGraphics
import CoreText
import Foundation

nonisolated enum TranslationOverlayRenderer {
  typealias Region = TranslationOverlay.Region

  static func draw(
    _ overlay: TranslationOverlay, indices: [Int], translations: [String?], rtl: Bool
  ) throws -> CGImage {
    let image = overlay.image
    let replacements = zip(indices, translations).compactMap { index, value -> (Int, String)? in
      guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty, text != overlay.regions[index].text else { return nil }
      return (index, text)
    }
    guard !replacements.isEmpty else { return image }
    let canvas = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { throw AnnotateAutoTranslateError.imageUnavailable }
    context.interpolationQuality = .none
    context.draw(image, in: canvas)
    for (index, text) in replacements {
      try Task.checkCancellation()
      let region = overlay.regions[index]
      let area = availableArea(for: index, regions: overlay.regions, canvas: canvas)
      guard area.width >= 2, area.height >= 2 else { continue }
      let height = region.rowHeight
      // A representative run at native scale avoids washing thin glyphs
      // into the background when sampling very wide lines.
      var sample = region.rows[0]
      sample.size.width = min(sample.width, 144)
      let style = AnnotateTranslationStyleSampler.sample(
        cgImage: image, imageSize: canvas.size, textBounds: sample, rowHeight: height
      )
      let padding = max(1, (height * 0.12).rounded())
      let cover = region.bounds.insetBy(dx: -padding, dy: -padding).integral.intersection(area)
      guard cover.width >= 2, cover.height >= 2 else { continue }
      var alignment: TranslationTextAlignment = rtl ? .trailing : region.alignment
      let base = height * 0.82
      let ink = readableColor(style)
      let typeset = { (size: CGFloat, width: CGFloat) in
        Layout(text: text, fontSize: size, width: width, bold: style.isBold, ink: ink)
      }
      let offset = min(cover.width * 0.1, padding)
      var box = cover.insetBy(dx: offset, dy: 0)
      // Buttons commonly have a compact strip of their own color on both sides.
      // Keep their labels centered even when translating to a shorter script.
      if region.rows.count == 1, box.width <= height * 7 {
        let blank = extend(cover, within: area, alignment: .center, background: style.background, context: context)
        let left = cover.minX - blank.minX, right = blank.maxX - cover.maxX
        if min(left, right) > height * 0.14, max(left, right) < height * 1.5,
           abs(left - right) < height * 0.4, blank.minX > area.minX, blank.maxX < area.maxX {
          alignment = .center
          box = blank.insetBy(dx: offset, dy: 0)
        }
      }
      var layout = typeset(base, box.width)
      // Expand into blank space only when the translation would otherwise
      // shrink. Stop at the first icon, rule, color change or adjoining label.
      if !layout.fits(box) {
        let extended = extend(cover, within: area, alignment: alignment, background: style.background, context: context)
        box = extended.insetBy(dx: offset, dy: 0)
        layout = typeset(base, box.width)
      }
      if !layout.fits(box) {
        var low = min(base, max(3, base * 0.35))
        var high = base
        layout = typeset(low, box.width)
        if layout.fits(box) {
          for _ in 0..<9 where high - low > 0.2 {
            let middle = (low + high) / 2
            let tested = typeset(middle, box.width)
            if tested.fits(box) {
              low = middle
              layout = tested
            } else {
              high = middle
            }
          }
        }
      }
      for row in region.rows {
        let patch = row.insetBy(dx: -padding, dy: -padding).integral.intersection(cover)
        if !patch.isEmpty { erase(patch, style: style, context: context) }
      }
      layout.draw(in: box, alignment: alignment, context: context)
    }
    guard let output = context.makeImage() else { throw AnnotateAutoTranslateError.imageUnavailable }
    return output
  }

  /// Split the gap between every pair of neighboring blocks. This includes
  /// skipped links/numbers, failed translations and labels already in the target.
  static func availableArea(for index: Int, regions: [Region], canvas: CGRect) -> CGRect {
    let block = regions[index]
    let bounds = block.bounds
    let height = block.rowHeight
    let limit = bounds.insetBy(dx: -max(5 * height, bounds.width / 2), dy: -max(2, height * 0.15))
      .integral.intersection(canvas)
    var left = limit.minX, right = limit.maxX, bottom = limit.minY, top = limit.maxY
    for (otherIndex, other) in regions.enumerated() where otherIndex != index {
      let obstacle = other.bounds
      let margin = max(2, other.rowHeight * 0.15)
      guard obstacle.maxY + margin >= limit.minY, obstacle.minY - margin <= limit.maxY else { continue }
      let gapX = max(obstacle.minX - bounds.maxX, bounds.minX - obstacle.maxX)
      let gapY = max(obstacle.minY - bounds.maxY, bounds.minY - obstacle.maxY)
      if gapX > gapY {
        if obstacle.midX > bounds.midX {
          right = min(right, floor(min(obstacle.minX, (bounds.maxX + obstacle.minX) / 2)))
        } else {
          left = max(left, ceil(max(obstacle.maxX, (bounds.minX + obstacle.maxX) / 2)))
        }
      } else if obstacle.midY > bounds.midY {
        top = min(top, floor(min(obstacle.minY, (bounds.maxY + obstacle.minY) / 2)))
      } else {
        bottom = max(bottom, ceil(max(obstacle.maxY, (bounds.minY + obstacle.maxY) / 2)))
      }
    }
    guard right > left, top > bottom else { return .null }
    return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
  }

  private static func readableColor(_ style: AnnotateTranslationStyle) -> CGColor {
    var color = style.text
    if color.contrastRatio(with: style.background) < 4.5 {
      color = style.background.luminance > 0.18 ? .black : .white
    }
    return CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
  }

  // MARK: - Background

  /// Only the private RGBA context created above is accessed here. Its first
  /// byte row is the top of the image, unlike the drawing coordinates.
  private static func pixel(_ x: Int, _ y: Int, in context: CGContext) -> AnnotateSampledColor? {
    guard x >= 0, x < context.width, y >= 0, y < context.height, let data = context.data else { return nil }
    let offset = (context.height - 1 - y) * context.bytesPerRow + 4 * x
    let p = data.assumingMemoryBound(to: UInt8.self) + offset
    guard p[3] >= 250 else { return nil }
    return AnnotateSampledColor(red: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255)
  }

  private static func extend(
    _ box: CGRect, within area: CGRect, alignment: TranslationTextAlignment,
    background: AnnotateSampledColor, context: CGContext
  ) -> CGRect {
    func isBlank(_ x: Int) -> Bool {
      for y in Int(box.minY)..<Int(box.maxY) {
        guard let sample = pixel(x, y, in: context), sample.distance(to: background) < 0.065 else { return false }
      }
      return true
    }
    var left = Int(box.minX), right = Int(box.maxX)
    if alignment != .trailing {
      while right < Int(area.maxX), isBlank(right) { right += 1 }
    }
    if alignment != .leading {
      while left > Int(area.minX), isBlank(left - 1) { left -= 1 }
    }
    return CGRect(x: CGFloat(left), y: box.minY, width: CGFloat(right - left), height: box.height)
  }

  /// Sample the clear strips above and below each row. A gradient preserves
  /// background shading without smearing the source glyphs into the new text.
  private static func erase(_ box: CGRect, style: AnnotateTranslationStyle, context: CGContext) {
    let x0 = Int(box.minX), x1 = Int(box.maxX)
    let y0 = Int(box.minY), y1 = Int(box.maxY)
    let background = style.background
    func median(_ colors: [AnnotateSampledColor]) -> AnnotateSampledColor {
      guard !colors.isEmpty else { return background }
      let mid = colors.count / 2
      let color = AnnotateSampledColor(
        red: colors.map(\.red).sorted()[mid],
        green: colors.map(\.green).sorted()[mid],
        blue: colors.map(\.blue).sorted()[mid]
      )
      return color.distance(to: background) <= 0.25 ? color : background
    }
    func sample(_ start: Int, _ end: Int) -> AnnotateSampledColor {
      let colors = stride(from: start, to: end, by: max(1, (end - start) / 32)).flatMap { x in
        [pixel(x, y0 - 1, in: context), pixel(x, y1, in: context)].compactMap { $0 }
      }
      return median(colors)
    }
    let edge = max(1, (x1 - x0) / 6)
    let left = sample(x0, x0 + edge), right = sample(x1 - edge, x1)
    let xs = stride(from: x0, to: x1, by: max(1, (x1 - x0) / 48))
    let lower = median(xs.compactMap { pixel($0, y0 - 1, in: context) })
    let upper = median(xs.compactMap { pixel($0, y1, in: context) })
    let horizontal = left.distance(to: right) > lower.distance(to: upper)
    let start = horizontal ? left : lower, end = horizontal ? right : upper
    context.saveGState()
    context.clip(to: box)
    if start.distance(to: end) > 0.01,
       let gradient = CGGradient(
         colorsSpace: context.colorSpace, colors: [start.nsColor.cgColor, end.nsColor.cgColor] as CFArray,
         locations: nil
       ) {
      context.drawLinearGradient(
        gradient, start: box.origin,
        end: horizontal ? CGPoint(x: box.maxX, y: box.minY) : CGPoint(x: box.minX, y: box.maxY), options: []
      )
    } else {
      context.setFillColor(background.nsColor.cgColor)
      context.fill(box)
    }
    context.restoreGState()
  }

  // MARK: - Word and glyph fitting

  /// Measure the same Core Text lines that are eventually drawn, including
  /// fallback CJK/emoji metrics. No AppKit global graphics state is mutated.
  private struct Layout {
    struct Line {
      let text: CTLine
      let width: CGFloat
      let baseline: CGFloat
    }

    var lines: [Line] = []
    var width: CGFloat = 0
    var height: CGFloat = 0

    init(text: String, fontSize: CGFloat, width: CGFloat, bold: Bool, ink: CGColor) {
      let content = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: fontSize, weight: bold ? .semibold : .regular),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
      ])
      let typesetter = CTTypesetterCreateWithAttributedString(content)
      var offset = 0
      while offset < content.length {
        let count = CTTypesetterSuggestLineBreak(typesetter, offset, width)
        guard count > 0 else { break }
        let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let advance = CTLineGetTypographicBounds(line, &ascent, &descent, nil) - CTLineGetTrailingWhitespaceWidth(line)
        if !lines.isEmpty { height += fontSize * 0.08 }
        lines.append(Line(text: line, width: advance, baseline: height + ascent))
        height += ascent + descent
        self.width = max(self.width, advance)
        offset += count
      }
    }

    func fits(_ box: CGRect) -> Bool { width <= box.width && height <= box.height }

    func draw(in box: CGRect, alignment: TranslationTextAlignment, context: CGContext) {
      // Last resort for very narrow labels: scale the *whole* layout instead of
      // silently discarding the last part of a long translation.
      let scale = min(1, box.width / max(width, 1), box.height / max(height, 1))
      context.saveGState()
      context.clip(to: box)
      context.textMatrix = .identity
      context.translateBy(x: box.minX, y: box.midY + height * scale / 2)
      context.scaleBy(x: scale, y: scale)
      for line in lines {
        let space = box.width / scale - line.width
        let x: CGFloat = alignment == .leading ? 0 : (alignment == .center ? space / 2 : space)
        context.textPosition = CGPoint(x: x, y: -line.baseline)
        CTLineDraw(line.text, context)
      }
      context.restoreGState()
    }
  }
}
