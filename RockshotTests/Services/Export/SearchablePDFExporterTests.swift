//
//  SearchablePDFExporterTests.swift
//  RockshotTests
//

import CoreGraphics
import PDFKit
import XCTest
@testable import Rockshot

final class SearchablePDFExporterTests: XCTestCase {
  private func makeSolidImage(width: Int, height: Int) -> CGImage {
    let bytes = [UInt8](repeating: 255, count: width * height * 4)
    let data = Data(bytes)
    let provider = CGDataProvider(data: data as CFData)!
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: false,
      intent: .defaultIntent
    )!
  }

  func testVisibleTextLinesStrictlyExcludeRedactedRegions() {
    let lines = [
      SearchablePDFTextLine(text: "PUBLIC_HEADER", pixelBounds: CGRect(x: 20, y: 20, width: 200, height: 24)),
      SearchablePDFTextLine(text: "SECRET_TOKEN_XYZ", pixelBounds: CGRect(x: 20, y: 80, width: 220, height: 24)),
      SearchablePDFTextLine(text: "SAFE_FOOTER", pixelBounds: CGRect(x: 20, y: 150, width: 180, height: 24)),
    ]
    let redacted = [CGRect(x: 100, y: 78, width: 100, height: 28)]

    let safe = SearchablePDFExporter.visibleTextLines(from: lines, excluding: redacted)
    XCTAssertEqual(safe.map(\.text), ["PUBLIC_HEADER", "SAFE_FOOTER"])
  }

  func testExportedPDFEmbedsVisibleTextAndDropsRedactedText() throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-searchable-\(UUID().uuidString).pdf")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let page1 = SearchablePDFPageInput(
      image: makeSolidImage(width: 800, height: 600),
      textLines: [
        SearchablePDFTextLine(text: "Alpha Visible", pixelBounds: CGRect(x: 40, y: 40, width: 240, height: 30)),
        SearchablePDFTextLine(text: "Secret Password 1234", pixelBounds: CGRect(x: 40, y: 120, width: 320, height: 30)),
      ],
      redactedPixelRects: [CGRect(x: 35, y: 115, width: 330, height: 40)]
    )
    let page2 = SearchablePDFPageInput(
      image: makeSolidImage(width: 400, height: 800),
      textLines: [
        SearchablePDFTextLine(text: "Second Page Line", pixelBounds: CGRect(x: 30, y: 50, width: 200, height: 26)),
      ],
      redactedPixelRects: []
    )

    try SearchablePDFExporter.export(
      pages: [page1, page2],
      to: tempURL,
      pageSize: .a4,
      searchableText: true
    )

    let doc = try XCTUnwrap(PDFDocument(url: tempURL))
    XCTAssertEqual(doc.pageCount, 2)

    let p1Bounds = try XCTUnwrap(doc.page(at: 0)?.bounds(for: .mediaBox))
    XCTAssertGreaterThan(p1Bounds.width, p1Bounds.height, "Landscape image should produce landscape A4 page")

    let p2Bounds = try XCTUnwrap(doc.page(at: 1)?.bounds(for: .mediaBox))
    XCTAssertGreaterThan(p2Bounds.height, p2Bounds.width, "Portrait image should produce portrait A4 page")

    let fullText = doc.string ?? ""
    XCTAssertTrue(fullText.contains("Alpha Visible"))
    XCTAssertTrue(fullText.contains("Second Page Line"))
    XCTAssertFalse(fullText.contains("Secret Password 1234"), "Redacted text must never appear in PDF text layer")
  }
}
