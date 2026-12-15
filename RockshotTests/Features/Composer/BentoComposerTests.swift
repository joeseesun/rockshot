//
//  BentoComposerTests.swift
//  RockshotTests
//
/**
 * [INPUT]: 依赖 Rockshot 的 BentoComposerEngine、BentoModels 与 ComposerDrawing。
 * [OUTPUT]: 验证六种 Bento / 前后对比 / 步骤流版式的矩形布局、角标显隐与离屏渲染结果。
 * [POS]: RockshotTests/Features/Composer 的拼图单元测试，独立于界面运行。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import XCTest
@testable import Rockshot

@MainActor
final class BentoComposerTests: XCTestCase {
  private let style = BentoStyle.default

  private func sizes(_ count: Int, size: CGSize = CGSize(width: 1200, height: 800)) -> [CGSize] {
    Array(repeating: size, count: count)
  }

  private func solidImage(width: Int, height: Int, gray: CGFloat = 0.5) -> CGImage {
    let context = ComposerDrawing.makeContext(width: width, height: height)!
    context.setFillColor(CGColor(gray: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
  }

  private func contentRect(of plan: BentoLayoutPlan, style: BentoStyle) -> CGRect {
    let padding = (plan.canvasSize.width * style.paddingFraction).rounded()
    return CGRect(origin: .zero, size: plan.canvasSize).insetBy(dx: padding, dy: padding)
  }

  // MARK: - Catalog

  func testSupportedCountsAndRecommendedKinds() {
    XCTAssertEqual(BentoLayoutKind.recommended(forImageCount: 2), .beforeAfterSideBySide)
    XCTAssertEqual(BentoLayoutKind.recommended(forImageCount: 3), .bentoHeroStack)
    XCTAssertEqual(BentoLayoutKind.recommended(forImageCount: 4), .bentoGrid)
    XCTAssertEqual(BentoLayoutKind.recommended(forImageCount: 5), .justifiedMasonry)
    XCTAssertEqual(BentoLayoutKind.recommended(forImageCount: 12), .justifiedMasonry)
    XCTAssertEqual(
      Set(BentoLayoutKind.kinds(forImageCount: 2)),
      [.verticalStrip, .horizontalStrip, .verticalStepFlow, .stepFlow, .autoGrid, .justifiedMasonry, .bentoDuo, .beforeAfterSideBySide, .beforeAfterSplit]
    )
    XCTAssertEqual(
      Set(BentoLayoutKind.kinds(forImageCount: 3)),
      [.verticalStrip, .horizontalStrip, .verticalStepFlow, .stepFlow, .autoGrid, .justifiedMasonry, .bentoHeroStack, .topHeroBottomStack]
    )
    XCTAssertEqual(
      Set(BentoLayoutKind.kinds(forImageCount: 4)),
      [.verticalStrip, .horizontalStrip, .verticalStepFlow, .stepFlow, .autoGrid, .justifiedMasonry, .topHeroBottomStack, .bentoGrid]
    )
    XCTAssertEqual(
      Set(BentoLayoutKind.kinds(forImageCount: 5)),
      [.verticalStrip, .horizontalStrip, .verticalStepFlow, .stepFlow, .autoGrid, .justifiedMasonry]
    )
    XCTAssertEqual(
      Set(BentoLayoutKind.kinds(forImageCount: 12)),
      [.verticalStrip, .horizontalStrip, .verticalStepFlow, .autoGrid, .justifiedMasonry]
    )
    XCTAssertTrue(BentoLayoutKind.kinds(forImageCount: 1).isEmpty)
  }

  func testLayoutRejectsUnsupportedImageCounts() {
    XCTAssertNil(BentoComposerEngine.layout(kind: .bentoGrid, imageSizes: sizes(3), style: style))
    XCTAssertNil(BentoComposerEngine.layout(kind: .beforeAfterSideBySide, imageSizes: sizes(1), style: style))
    XCTAssertNil(BentoComposerEngine.layout(kind: .stepFlow, imageSizes: sizes(9), style: style))
    XCTAssertNil(BentoComposerEngine.layout(kind: .verticalStrip, imageSizes: sizes(13), style: style))
  }

  // MARK: - Rect invariants

  func testEveryKindKeepsCellsInsideContentWithoutOverlap() {
    for kind in BentoLayoutKind.allCases {
      let count = kind.supportedCounts.upperBound
      let plan = BentoComposerEngine.layout(kind: kind, imageSizes: sizes(count), style: style)
      XCTAssertNotNil(plan, kind.rawValue)
      guard let plan else { continue }
      let content = contentRect(of: plan, style: style).insetBy(dx: -1, dy: -1)
      XCTAssertEqual(plan.cells.count, count, kind.rawValue)
      XCTAssertEqual(plan.cells.map(\.imageIndex), Array(0 ..< count), kind.rawValue)
      for cell in plan.cells {
        XCTAssertTrue(content.contains(cell.clipRect), "\(kind.rawValue) cell \(cell.clipRect) leaves padding")
        XCTAssertGreaterThan(cell.clipRect.width, 20, kind.rawValue)
        XCTAssertGreaterThan(cell.clipRect.height, 20, kind.rawValue)
      }
      guard kind != .beforeAfterSplit else { continue } // split halves touch by design
      for (index, lhs) in plan.cells.enumerated() {
        for rhs in plan.cells[(index + 1)...] {
          XCTAssertFalse(lhs.clipRect.intersects(rhs.clipRect), "\(kind.rawValue) cells overlap")
        }
      }
    }
  }

  func testSideBySideCellsAreSymmetricWithGutter() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .beforeAfterSideBySide, imageSizes: sizes(2), style: style))
    let left = plan.cells[0].clipRect
    let right = plan.cells[1].clipRect
    XCTAssertEqual(left.width, right.width, accuracy: 1)
    XCTAssertEqual(left.minY, right.minY)
    let gutter = (plan.canvasSize.width * style.gutterFraction).rounded()
    XCTAssertEqual(right.minX - left.maxX, gutter, accuracy: 2)
    // Auto canvas height follows the first image aspect (3:2) so nothing is cropped.
    XCTAssertEqual(left.width / left.height, 1.5, accuracy: 0.02)
  }

  func testSplitCompareHalvesFillOneFrame() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .beforeAfterSplit, imageSizes: sizes(2), style: style))
    let frame = try XCTUnwrap(plan.splitFrame)
    let left = plan.cells[0].clipRect
    let right = plan.cells[1].clipRect
    XCTAssertEqual(left.maxX, right.minX)
    XCTAssertEqual(left.minX, frame.minX)
    XCTAssertEqual(right.maxX, frame.maxX)
    XCTAssertEqual(left.height, frame.height)
  }

  func testHeroStackIsAsymmetricAndStackedHalvesShareHeroHeight() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .bentoHeroStack, imageSizes: sizes(3), style: style))
    let hero = plan.cells[0].clipRect
    let top = plan.cells[1].clipRect
    let bottom = plan.cells[2].clipRect
    XCTAssertGreaterThan(hero.width, top.width)
    XCTAssertEqual(top.width, bottom.width)
    XCTAssertNotEqual(top.height, bottom.height, "asymmetric stack")
    XCTAssertEqual(bottom.maxY, hero.maxY, accuracy: 1)
    XCTAssertEqual(top.minY, hero.minY, accuracy: 1)
  }

  func testBentoGridRowsAreStaggered() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .bentoGrid, imageSizes: sizes(4), style: style))
    let widths = plan.cells.map(\.clipRect.width)
    XCTAssertGreaterThan(widths[0], widths[1], "top row: wide then narrow")
    XCTAssertLessThan(widths[2], widths[3], "bottom row: narrow then wide")
    XCTAssertEqual(plan.cells[0].clipRect.height, plan.cells[1].clipRect.height)
    XCTAssertEqual(plan.cells[2].clipRect.height, plan.cells[3].clipRect.height)
  }

  func testStepFlowNumbersEveryCellAndConnectsNeighbours() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .stepFlow, imageSizes: sizes(3), style: style))
    XCTAssertEqual(plan.cells.map(\.badge), [.number(1), .number(2), .number(3)])
    XCTAssertEqual(plan.connectors.count, 2)
    for (index, connector) in plan.connectors.enumerated() {
      XCTAssertEqual(connector.minX, plan.cells[index].clipRect.maxX, accuracy: 1)
      XCTAssertEqual(connector.maxX, plan.cells[index + 1].clipRect.minX, accuracy: 1)
    }
    let widths = plan.cells.map(\.clipRect.width)
    XCTAssertEqual(widths.max()! - widths.min()!, 0, accuracy: 1)
  }

  // MARK: - Badges

  func testBeforeAfterBadgesUseEditableLabelsAndCanBeHidden() throws {
    var custom = style
    custom.labels = BentoBadgeLabels(before: "旧版", after: "新版")
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .beforeAfterSideBySide, imageSizes: sizes(2), style: custom))
    XCTAssertEqual(plan.cells.map(\.badge), [.text("旧版"), .text("新版")])

    custom.showsBadges = false
    let hidden = try XCTUnwrap(BentoComposerEngine.layout(kind: .beforeAfterSplit, imageSizes: sizes(2), style: custom))
    XCTAssertEqual(hidden.cells.map(\.badge), [nil, nil])

    XCTAssertEqual(BentoBadgeLabels.english, BentoBadgeLabels(before: "BEFORE", after: "AFTER"))
    XCTAssertEqual(BentoBadgeLabels.chinese, BentoBadgeLabels(before: "改版前", after: "改版后"))
  }

  func testStepFlowBadgesCanBeHidden() throws {
    var hiddenStyle = style
    hiddenStyle.showsBadges = false
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .stepFlow, imageSizes: sizes(3), style: hiddenStyle))
    XCTAssertEqual(plan.cells.map(\.badge), [nil, nil, nil])
    XCTAssertEqual(plan.connectors.count, 2)
  }

  func testBentoKindsCarryNoBadges() throws {
    for kind in [BentoLayoutKind.bentoDuo, .bentoHeroStack, .bentoGrid] {
      let plan = try XCTUnwrap(BentoComposerEngine.layout(
        kind: kind, imageSizes: sizes(kind.supportedCounts.upperBound), style: style
      ))
      XCTAssertTrue(plan.cells.allSatisfy { $0.badge == nil }, kind.rawValue)
    }
  }

  // MARK: - Canvas

  func testExplicitCanvasAspectDrivesHeight() throws {
    var square = style
    square.aspect = .square
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .bentoGrid, imageSizes: sizes(4), style: square))
    XCTAssertEqual(plan.canvasSize.width, plan.canvasSize.height)

    var portrait = style
    portrait.aspect = .portrait3x4
    let tall = try XCTUnwrap(BentoComposerEngine.layout(kind: .bentoDuo, imageSizes: sizes(2), style: portrait))
    XCTAssertEqual(tall.canvasSize.height / tall.canvasSize.width, 4.0 / 3.0, accuracy: 0.01)
  }

  func testExtremeImageAspectIsClamped() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(
      kind: .beforeAfterSideBySide, imageSizes: sizes(2, size: CGSize(width: 100, height: 8000)), style: style
    ))
    let ratio = plan.canvasSize.height / plan.canvasSize.width
    XCTAssertLessThanOrEqual(ratio, BentoComposerEngine.maxHeightRatio + 0.001)
    XCTAssertGreaterThanOrEqual(ratio, BentoComposerEngine.minHeightRatio - 0.001)
  }

  // MARK: - Render

  func testRenderProducesCanvasSizedBitmapForEveryKind() {
    var small = style
    small.canvasWidth = 640
    for kind in BentoLayoutKind.allCases {
      let count = kind.supportedCounts.upperBound
      let images = (0 ..< count).map { solidImage(width: 400, height: 300, gray: 0.2 + CGFloat($0) * 0.15) }
      let image = BentoComposerEngine.render(kind: kind, images: images, style: small)
      XCTAssertNotNil(image, kind.rawValue)
      XCTAssertEqual(image?.width, 640, kind.rawValue)
      let plan = BentoComposerEngine.layout(
        kind: kind, imageSizes: images.map { CGSize(width: $0.width, height: $0.height) }, style: small
      )
      XCTAssertEqual(CGFloat(image?.height ?? 0), plan?.canvasSize.height, kind.rawValue)
    }
  }

  func testRenderDrawsImagesIntoCellsNotBackdropOnly() throws {
    var small = style
    small.canvasWidth = 640
    small.showsBadges = false
    let images = [solidImage(width: 400, height: 300, gray: 0), solidImage(width: 400, height: 300, gray: 1)]
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .beforeAfterSideBySide, imageSizes: images.map { CGSize(width: $0.width, height: $0.height) }, style: small))
    let canvas = try XCTUnwrap(BentoComposerEngine.render(plan: plan, images: images, style: small))
    let leftCenter = plan.cells[0].clipRect
    let rightCenter = plan.cells[1].clipRect
    XCTAssertLessThan(luminance(of: canvas, x: Int(leftCenter.midX), y: Int(leftCenter.midY)), 0.1)
    XCTAssertGreaterThan(luminance(of: canvas, x: Int(rightCenter.midX), y: Int(rightCenter.midY)), 0.9)
  }

  /// Top-down pixel coordinates; returns 0...1 average of RGB.
  private func luminance(of image: CGImage, x: Int, y: Int) -> CGFloat {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
      data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return (CGFloat(pixel[0]) + CGFloat(pixel[1]) + CGFloat(pixel[2])) / (3 * 255)
  }

  // MARK: - Super Collage Studio 2.0

  func testVerticalStepFlowStacksVerticallyWithDownwardConnectors() throws {
    let plan = try XCTUnwrap(BentoComposerEngine.layout(
      kind: .verticalStepFlow,
      imageSizes: sizes(3, size: CGSize(width: 1000, height: 800)),
      style: style
    ))
    XCTAssertEqual(plan.connectorDirection, .vertical)
    XCTAssertEqual(plan.connectors.count, 2)
    XCTAssertEqual(plan.cells.map(\.badge), [.number(1), .number(2), .number(3)])
    XCTAssertLessThan(plan.cells[0].clipRect.maxY, plan.cells[1].clipRect.minY)
    XCTAssertLessThan(plan.cells[1].clipRect.maxY, plan.cells[2].clipRect.minY)
    XCTAssertEqual(plan.connectors[0].minY, plan.cells[0].clipRect.maxY, accuracy: 1)
    XCTAssertEqual(plan.connectors[0].maxY, plan.cells[1].clipRect.minY, accuracy: 1)
  }

  func testJustifiedMasonryHandlesMixedOrientationsWithoutOverlap() throws {
    let mixed: [CGSize] = [
      CGSize(width: 1600, height: 900),
      CGSize(width: 800, height: 1400),
      CGSize(width: 1200, height: 1200),
      CGSize(width: 1500, height: 1000),
      CGSize(width: 900, height: 1200),
    ]
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .justifiedMasonry, imageSizes: mixed, style: style))
    XCTAssertEqual(plan.cells.count, 5)
    for (idx, lhs) in plan.cells.enumerated() {
      for rhs in plan.cells[(idx + 1)...] {
        XCTAssertFalse(lhs.clipRect.intersects(rhs.clipRect))
      }
    }
  }

  func testCustomPrimaryRatioDrivesBSPSplitAndDividerHandle() throws {
    var custom = style
    custom.customPrimaryRatio = 0.72
    let plan = try XCTUnwrap(BentoComposerEngine.layout(kind: .beforeAfterSplit, imageSizes: sizes(2), style: custom))
    XCTAssertEqual(plan.splitRatio, 0.72, accuracy: 0.001)
    XCTAssertEqual(plan.dividerHandles.count, 1)
    XCTAssertGreaterThan(plan.cells[0].clipRect.width, plan.cells[1].clipRect.width * 2)
  }

  func testSlotCropFitAndCaptionRenderCleanly() throws {
    var small = style
    small.canvasWidth = 800
    small.showsBadges = false
    let leftImg = solidImage(width: 400, height: 400, gray: 0.2)
    let rightImg = solidImage(width: 400, height: 200, gray: 0.85)
    var adj0 = BentoSlotAdjustment.default
    adj0.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
    adj0.caption = "步骤说明"
    var adj1 = BentoSlotAdjustment.default
    adj1.contentMode = .fit
    let rendered = BentoComposerEngine.render(
      kind: .beforeAfterSideBySide,
      images: [leftImg, rightImg],
      style: small,
      adjustments: [adj0, adj1]
    )
    XCTAssertNotNil(rendered)
    XCTAssertEqual(rendered?.width, 800)
  }
}
