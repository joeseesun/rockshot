/**
 * [INPUT]: 本机 Vision 的行框与图像宽高比
 * [OUTPUT]: OCRAnalysisTranscript 将原图选字和右侧正文排成同一阅读顺序
 * [POS]: 只用于分析窗，保留分行并隔开并排控件，自动复制仍走原有排版
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

nonisolated struct OCRAnalysisTranscript {
  let text: String
  let lines: [OCRTextLine]
  let hasSeparateColumns: Bool

  init(lines: [OCRTextLine], aspectRatio: CGFloat) {
    let columns = Self.columns(lines, aspect: aspectRatio)
    self.lines = columns.flatMap { $0 }
    hasSeparateColumns = columns.count > 1
    text = columns.map { column in
      var output = ""
      var previous: CGRect?
      for line in column {
        let value = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { continue }
        let box = line.boundingBox
        if let previous {
          let height = max(previous.height, box.height)
          if abs(previous.midY - box.midY) <= height * 0.5 {
            output += (box.minX - previous.maxX) * aspectRatio > height ? "\t" : " "
          } else {
            output += previous.minY - box.maxY > height ? "\n\n" : "\n"
          }
        }
        output += value
        previous = box
      }
      return output
    }.joined(separator: "\n\n")
  }

  /// A continuous vertical gutter is useful only when the two sides have
  /// independent rows. Keep aligned label/value pairs and tables row-major.
  private static func columns(_ lines: [OCRTextLine], aspect: CGFloat) -> [[OCRTextLine]] {
    guard lines.count >= 6, aspect > 0 else { return [lines] }
    let boxes = lines.map(\.boundingBox).sorted { $0.minX < $1.minX }
    let medianHeight = boxes.map(\.height).sorted()[boxes.count / 2]
    var edge = boxes[0].maxX
    var widest = max(0.035, 1.5 * medianHeight / aspect)
    var cut: CGFloat?
    for i in 1..<boxes.count {
      let gap = boxes[i].minX - edge
      if gap > widest, i >= 3, boxes.count - i >= 3 {
        widest = gap
        cut = edge + gap / 2
      }
      edge = max(edge, boxes[i].maxX)
    }
    guard let cut else { return [lines] }
    let left = lines.filter { $0.boundingBox.midX < cut }
    let right = lines.filter { $0.boundingBox.midX >= cut }
    // The input is already in Vision reading order. Match each baseline
    // at most once, advancing both cursors monotonically on a match.
    var i = 0, j = 0, aligned = 0
    while i < left.count, j < right.count {
      let a = left[i].boundingBox, b = right[j].boundingBox
      if abs(a.midY - b.midY) <= max(a.height, b.height) * 0.35 {
        aligned += 1
        i += 1
        j += 1
      } else if a.midY > b.midY {
        i += 1
      } else {
        j += 1
      }
    }
    guard aligned * 4 < min(left.count, right.count) * 3 else { return [lines] }
    return [left, right]
  }
}
