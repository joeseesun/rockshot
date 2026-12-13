/**
 * [INPUT]: OCRTextLine 的 Vision 归一化坐标、排版后的原文、Core Text 字距
 * [OUTPUT]: OCRImageTextLayout 将原图上的拖选位置与原文的 UTF-16 选区双向映射
 * [POS]: OCRImageSelectionView 的布局和命中测试，和窗口缩放及 Retina 倍率无关
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreText
import Foundation

/// Geometry is normalized to the *top* left. Convert to document points only
/// at the view boundary so zooming never requires re-shaping the text.
nonisolated struct OCRImageTextLayout {
  struct Hit {
    let insertion: Int
    let character: NSRange
    let line: NSRange

    func selection(to other: Hit) -> NSRange? {
      let length = abs(insertion - other.insertion)
      if length > 0 { return NSRange(location: min(insertion, other.insertion), length: length) }
      return character == other.character ? character : nil
    }
  }

  private struct Caret {
    let index: Int
    let x: CGFloat
  }

  private struct Fragment {
    let box: CGRect
    let range: NSRange
    let carets: [Caret]

    func rect(in image: CGRect) -> CGRect {
      CGRect(x: image.minX + box.minX * image.width, y: image.minY + box.minY * image.height,
             width: box.width * image.width, height: box.height * image.height)
    }

    func hit(at fraction: CGFloat) -> Hit {
      let index = carets.indices.min { abs(carets[$0].x - fraction) < abs(carets[$1].x - fraction) } ?? 0
      let caret = carets[index]
      let forwards = carets[0].x < carets[carets.count - 1].x
      let before = (fraction < caret.x) == forwards
      let start = min(carets.count - 2, max(0, before ? index - 1 : index))
      let character = NSRange(location: carets[start].index, length: carets[start + 1].index - carets[start].index)
      return Hit(insertion: caret.index, character: character, line: range)
    }
  }

  private let fragments: [Fragment]
  private let text: NSString

  init(lines: [OCRTextLine], text: String) {
    self.text = text as NSString
    var search = Source(text)
    var result = [Fragment]()
    // OCRService supplies the same reading order it passed to the formatter.
    // Re-sorting the boxes breaks table cells with slightly uneven baselines.
    for line in lines {
      let box = line.boundingBox
      // The formatter discards single clipped glyphs at the right edge.
      // Otherwise they can steal the initial letter of the following row.
      if box.minX >= 0.95, line.text.trimmingCharacters(in: .whitespacesAndNewlines).count == 1,
         let previous = result.last?.box, previous.maxX < box.minX,
         abs((1 - box.midY) - previous.midY) <= max(previous.height, box.height) * 0.6 { continue }
      guard let range = search.consume(line.text) else { continue }
      guard box.minX.isFinite, box.minY.isFinite, box.width.isFinite, box.height.isFinite,
            box.width > 0, box.height > 0 else { continue }
      let visible = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
      guard !visible.isEmpty else { continue }
      let substring = self.text.substring(with: range)
      result.append(Fragment(box: visible, range: range, carets: Self.carets(in: substring, offset: range.location)))
    }
    fragments = result
  }

  /// Vision exposes line boxes. Use actual glyph advances for mixed CJK and
  /// Latin text, keeping one selectable unit per extended grapheme cluster.
  private static func carets(in string: String, offset: Int) -> [Caret] {
    let font = CTFontCreateUIFontForLanguage(.system, 16, nil) ?? CTFontCreateWithName("Helvetica" as CFString, 16, nil)
    let attributed = NSAttributedString(string: string, attributes: [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTLigatureAttributeName as String): 0
    ])
    let line = CTLineCreateWithAttributedString(attributed)
    let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    var positions = [Caret]()
    var index = 0
    for character in string {
      let x = CTLineGetOffsetForStringIndex(line, index, nil)
      positions.append(Caret(index: offset + index, x: width > 0 ? x / width : 0))
      index += character.utf16.count
    }
    let end = width > 0 ? CTLineGetOffsetForStringIndex(line, index, nil) / width : 1
    positions.append(Caret(index: offset + index, x: end))
    return positions
  }

  func textRects(in image: CGRect) -> [CGRect] {
    fragments.map { $0.rect(in: image) }
  }

  /// Start a selection over visible text. Once dragging, snap to the nearest
  /// row even when the pointer crosses whitespace or moves past the image.
  func hit(at point: CGPoint, in image: CGRect, dragging: Bool = false) -> Hit? {
    guard !image.isEmpty else { return nil }
    var best: Fragment?
    var shortest = CGFloat.infinity
    for fragment in fragments {
      let rect = fragment.rect(in: image)
      let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
      let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
      if !dragging && (dx > 5 || dy > min(5, rect.height * 0.4)) { continue }
      // Vertical distance dominates outside a row. Horizontal distance
      // distinguishes adjacent cells without pulling the drag to a longer row.
      let distance = dy * 4 + min(dx, rect.height) + dx * 0.01 + abs(point.y - rect.midY) * 0.05
      if distance < shortest {
        shortest = distance
        best = fragment
      }
    }
    guard let best else { return nil }
    let rect = best.rect(in: image)
    return best.hit(at: (point.x - rect.minX) / rect.width)
  }

  func word(at hit: Hit) -> NSRange {
    var word = hit.line
    text.enumerateSubstrings(in: hit.line, options: [.byWords, .substringNotRequired]) { _, range, _, stop in
      if NSLocationInRange(hit.character.location, range) {
        word = NSIntersectionRange(hit.line, range)
        stop.pointee = true
      }
    }
    return word
  }

  func highlights(for selection: NSRange?, in image: CGRect) -> [CGRect] {
    guard let selection, selection.location >= 0, selection.location < text.length, selection.length > 0 else { return [] }
    let end = selection.location + min(selection.length, text.length - selection.location)
    var result = [CGRect]()
    for fragment in fragments {
      if fragment.range.location >= end { break }
      guard NSMaxRange(fragment.range) > selection.location,
            let first = fragment.carets.last(where: { $0.index <= max(selection.location, fragment.range.location) }),
            let last = fragment.carets.first(where: { $0.index >= min(end, NSMaxRange(fragment.range)) }) else { continue }
      let rect = fragment.rect(in: image)
      result.append(CGRect(x: rect.minX + min(first.x, last.x) * rect.width, y: rect.minY,
                           width: abs(last.x - first.x) * rect.width, height: rect.height))
    }
    return result
  }

  /// OCRTextLayoutFormatter may join rows, add spaces, normalize bullets or
  /// drop a wrapping hyphen. Match in order and retain the original offsets,
  /// including any spaces, newlines or TSV separators between endpoints.
  private struct Source {
    let tokens: [(character: Character, range: NSRange)]
    var cursor = 0

    init(_ text: String) {
      var index = 0
      tokens = text.compactMap { character in
        let range = NSRange(location: index, length: character.utf16.count)
        index += range.length
        return character.isWhitespace ? nil : (character, range)
      }
    }

    mutating func consume(_ line: String) -> NSRange? {
      let letters = Array(line.filter { !$0.isWhitespace })
      guard !letters.isEmpty, cursor < tokens.count else { return nil }
      // A bounded lookahead permits structural separators but prevents an
      // orphan observation from consuming a distant occurrence of the same text.
      for start in cursor..<min(tokens.count, cursor + 8) {
        var count = 0
        for character in letters {
          guard start + count < tokens.count else { break }
          let original = tokens[start + count].character
          guard character == original ||
            (count == 0 && original == "-" && "•·▪▫◦‣●○■□➢➤►▶✓✔☐☑–—*+".contains(character)) else { break }
          count += 1
        }
        guard count > 0, count == letters.count || (letters.last == "-" && count == letters.count - 1) else { continue }
        cursor = start + count
        let location = tokens[start].range.location
        return NSRange(location: location, length: NSMaxRange(tokens[cursor - 1].range) - location)
      }
      return nil
    }
  }
}
