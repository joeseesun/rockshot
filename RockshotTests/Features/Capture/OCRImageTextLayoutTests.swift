//
//  OCRImageTextLayoutTests.swift
//  RockshotTests
//

import AppKit
import XCTest
@testable import Rockshot

@MainActor
final class OCRImageTextLayoutTests: XCTestCase {
  private let image = CGRect(x: 10, y: 20, width: 500, height: 250)

  /// Specify boxes in 1000 × 500 image pixels measured from the top left.
  private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> OCRTextLine {
    OCRTextLine(
      text: text, confidence: 1,
      boundingBox: CGRect(x: x / 1000, y: 1 - (y + 40) / 500, width: width / 1000, height: 40 / 500)
    )
  }

  func testIndependentColumnsKeepSidebarOutOfParagraphSelection() throws {
    let doc = OCRAnalysisTranscript(lines: [
      line("菜单", 10, 10, 80), line("第一行", 300, 10, 420),
      line("收件箱", 10, 80, 100), line("第二行", 300, 115, 420),
      line("设置", 10, 150, 80), line("第三行", 300, 215, 420)
    ], aspectRatio: 2)
    XCTAssertTrue(doc.hasSeparateColumns)
    XCTAssertEqual(doc.lines.map(\.text), ["菜单", "收件箱", "设置", "第一行", "第二行", "第三行"])
    let layout = OCRImageTextLayout(lines: doc.lines, text: doc.text)
    let start = try XCTUnwrap(layout.hit(at: CGPoint(x: 160, y: 35), in: image))
    let end = try XCTUnwrap(layout.hit(at: CGPoint(x: 370, y: 137), in: image))
    let selected = try XCTUnwrap(start.selection(to: end))
    XCTAssertEqual((doc.text as NSString).substring(with: selected), "第一行\n\n第二行\n\n第三行")
    XCTAssertEqual(layout.highlights(for: selected, in: image).count, 3)
  }

  func testAlignedTableStaysInRowOrderWithCellSeparators() {
    let doc = OCRAnalysisTranscript(lines: [
      line("姓名", 10, 20, 80), line("编号", 300, 20, 100),
      line("小李", 10, 80, 80), line("01", 300, 81, 100),
      line("小张", 10, 140, 80), line("02", 300, 143, 100)
    ], aspectRatio: 2)
    XCTAssertFalse(doc.hasSeparateColumns)
    XCTAssertEqual(doc.text, "姓名\t编号\n小李\t01\n小张\t02")
  }

  func testRetinaCharacterDragInBothDirectionsAcrossRows() throws {
    let text = "甲乙丙丁\n\n戊己庚辛"
    let layout = OCRImageTextLayout(lines: [
      line("甲乙丙丁", 100, 40, 400), line("戊己庚辛", 100, 140, 400)
    ], text: text)
    let start = try XCTUnwrap(layout.hit(at: CGPoint(x: 110, y: 50), in: image))
    let end = try XCTUnwrap(layout.hit(at: CGPoint(x: 210, y: 100), in: image))
    let range = (text as NSString).range(of: "乙丙丁\n\n戊己庚")
    XCTAssertEqual(start.selection(to: end), range)
    XCTAssertEqual(end.selection(to: start), range)
    let marks = layout.highlights(for: range, in: image)
    XCTAssertEqual(marks.count, 2)
    XCTAssertEqual(marks[0].minX, 110, accuracy: 0.01)
    XCTAssertEqual(marks[0].minY, 40, accuracy: 0.01)
    XCTAssertEqual(marks[0].width, 150, accuracy: 0.01)
    XCTAssertEqual(marks[1].maxX, 210, accuracy: 0.01)
    XCTAssertEqual(marks[1].minY, 90, accuracy: 0.01)
    XCTAssertTrue(layout.highlights(for: NSRange(location: 4, length: 2), in: image).isEmpty)
  }

  func testTableWithRepeatedCellsAndWhitespaceKeepsDocumentOffsets() throws {
    let text = "商品\t单价\n茶  12\n茶  12"
    let layout = OCRImageTextLayout(lines: [
      line("商品", 100, 40, 120), line("单价", 640, 42, 120),
      line(" 茶 ", 100, 140, 60), line("12", 640, 142, 120),
      line("茶", 100, 240, 60), line("12", 640, 242, 120)
    ], text: text)
    let start = try XCTUnwrap(layout.hit(at: CGPoint(x: 60, y: 100), in: image))
    let end = try XCTUnwrap(layout.hit(at: CGPoint(x: 390, y: 150), in: image))
    let range = (text as NSString).range(of: "茶  12\n茶  12")
    XCTAssertEqual(start.selection(to: end), range)
    XCTAssertEqual(end.line, (text as NSString).range(of: "12", options: .backwards))
    XCTAssertEqual(layout.highlights(for: range, in: image).count, 4)
    XCTAssertNil(layout.hit(at: CGPoint(x: 210, y: 100), in: image))
    let outside = try XCTUnwrap(layout.hit(at: CGPoint(x: 660, y: 100), in: image, dragging: true))
    XCTAssertEqual(outside.line, (text as NSString).range(of: "12"))
  }

  func testComposedCharactersAndWordsSurviveUTF16RoundTrip() throws {
    let text = "你好 👩🏽‍💻 cafe\u{301} Rockshot"
    let layout = OCRImageTextLayout(lines: [line(text, 0, 60, 1000)], text: text)
    for substring in ["好", "👩🏽‍💻", "e\u{301}", "Rockshot"] {
      let range = (text as NSString).range(of: substring)
      let mark = try XCTUnwrap(layout.highlights(for: range, in: image).first)
      let hit = try XCTUnwrap(layout.hit(at: CGPoint(x: mark.midX, y: mark.midY), in: image))
      if substring == "Rockshot" {
        XCTAssertEqual(layout.word(at: hit), range)
      } else {
        XCTAssertEqual(hit.character, range)
      }
    }
    let emoji = (text as NSString).range(of: "👩🏽‍💻")
    let interior = NSRange(location: emoji.location + 2, length: 1)
    XCTAssertEqual(layout.highlights(for: interior, in: image), layout.highlights(for: emoji, in: image))
  }

  func testReflowAndDroppedEdgeGlyphsDoNotShiftLaterRanges() throws {
    let text = "- first item\n\ndocument with  gaps\n尾行尾行"
    let layout = OCRImageTextLayout(lines: [
      line("•first item", 100, 0, 500), line("d", 960, 0, 40), line("docu-", 100, 80, 200),
      line("ment with gaps", 100, 160, 400), line("尾行", 100, 240, 200),
      line("尾行", 100, 320, 200)
    ], text: text)
    let document = (text as NSString).range(of: "document")
    XCTAssertEqual(layout.highlights(for: document, in: image).count, 2)
    let first = try XCTUnwrap(layout.hit(at: CGPoint(x: 61, y: 30), in: image))
    XCTAssertEqual(first.line, (text as NSString).range(of: "- first item"))
    let last = try XCTUnwrap(layout.hit(at: CGPoint(x: 61, y: 190), in: image))
    XCTAssertEqual(last.line, (text as NSString).range(of: "尾行", options: .backwards))
  }

  func testInvalidSelectionAndMissingGeometryDoNotSelectUnrelatedText() throws {
    let layout = OCRImageTextLayout(lines: [
      line("same", 10, 0, 0), line("absent", 0, 60, 100), line("same", 0, 120, 100)
    ], text: "same\nsame")
    let point = CGPoint(x: 11, y: 90)
    XCTAssertEqual(layout.hit(at: point, in: image)?.line, NSRange(location: 5, length: 4))
    for selection in [nil, NSRange(location: NSNotFound, length: 3), NSRange(location: 2, length: 0)] {
      XCTAssertTrue(layout.highlights(for: selection, in: image).isEmpty)
    }
    let empty = OCRImageTextLayout(lines: [], text: "remote OCR")
    XCTAssertNil(empty.hit(at: point, in: image, dragging: true))
    XCTAssertTrue(empty.highlights(for: NSRange(location: 0, length: 10), in: image).isEmpty)
  }

  func testLongImageStartsAtReadableWidthAndCanFitOrZoomToNative() {
    func viewport(_ zoom: OCRImageViewport.Zoom) -> OCRImageViewport {
      OCRImageViewport(pixels: CGSize(width: 1600, height: 16000), canvas: CGSize(width: 416, height: 516),
                       displayScale: 2, zoom: zoom)
    }
    let initial = viewport(.automatic)
    XCTAssertEqual(initial.image.width, 400)
    XCTAssertEqual(initial.document.height, 4016)
    XCTAssertEqual(initial.image.minY, 8)
    let fit = viewport(.fit)
    XCTAssertEqual(fit.image.height, 500)
    XCTAssertEqual(fit.image.midX, 208)
    XCTAssertEqual(viewport(.manual(1)).image.width, 800)
    XCTAssertEqual(viewport(.manual(100)).scale, 8)
    let classic = OCRImageViewport(pixels: CGSize(width: 1600, height: 16000), canvas: CGSize(width: 416, height: 516),
                                   displayScale: 2, zoom: .automatic, scroller: 17)
    XCTAssertEqual(classic.image.width, 383)
    XCTAssertTrue(classic.vertical && !classic.horizontal)
  }
}
