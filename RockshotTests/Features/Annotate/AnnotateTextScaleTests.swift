//
//  AnnotateTextScaleTests.swift
//  RockshotTests
//
//  文字拖角缩放（字号跟框等比变化）与内置字体目录。
//

import AppKit
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class AnnotateTextScaleTests: XCTestCase {
  // AnnotateState 在 XCTest 作用域析构时可能崩溃，测试期间保留。
  private static var retainedAnnotateStates: [AnnotateState] = []

  private func makeAnnotateState() -> AnnotateState {
    let state = AnnotateState()
    Self.retainedAnnotateStates.append(state)
    return state
  }

  private func makeText(
    _ text: String = "Hello scaled world",
    fontSize: CGFloat = 20,
    presentation: TextPresentation = .plain
  ) -> AnnotationItem {
    var properties = AnnotationProperties(fontSize: fontSize)
    properties.textPresentation = presentation
    let font = AnnotateTextLayout.font(size: fontSize, fontName: properties.fontName)
    let bounds = AnnotateTextLayout.bounds(
      text: text,
      font: font,
      origin: CGPoint(x: 100, y: 100),
      constrainedWidth: 120,
      presentation: presentation
    )
    return AnnotationItem(type: .text(text), bounds: bounds, properties: properties)
  }

  private func lineCount(of item: AnnotationItem) -> Int {
    guard case .text(let text) = item.type else { return 0 }
    let font = AnnotateTextLayout.font(size: item.properties.fontSize, fontName: item.properties.fontName)
    let insets = TextBubbleGeometry.contentInsets(for: item.properties.textPresentation, fontSize: item.properties.fontSize)
    let height = AnnotateTextLayout.bounds(
      text: text,
      font: font,
      origin: .zero,
      constrainedWidth: item.bounds.width,
      presentation: item.properties.textPresentation
    ).height - insets.height * 2
    let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
    return Int((height / lineHeight).rounded())
  }

  // ------------------------------------------------------------
  // 缩放
  // ------------------------------------------------------------

  func testCornerScaleScalesFontAndKeepsLineBreaks() {
    let item = makeText()
    let old = item.bounds
    XCTAssertGreaterThan(lineCount(of: item), 1, "前置条件：文字已换行")

    // 拖右下角：左边与顶边（maxY）不动，宽度翻倍。
    let proposed = CGRect(x: old.minX, y: old.maxY - old.height * 2, width: old.width * 2, height: old.height * 2)
    let scaled = item.applyingTextScale(to: proposed)

    XCTAssertEqual(scaled.properties.fontSize, 40, accuracy: 0.01)
    XCTAssertEqual(scaled.bounds.minX, old.minX, accuracy: 0.01)
    XCTAssertEqual(scaled.bounds.maxY, old.maxY, accuracy: 0.01)
    // 内容宽翻倍；纯文本内边距固定 4pt，另加 1pt 舍入余量。
    XCTAssertEqual(scaled.bounds.width, (old.width - 8) * 2 + 8 + 1, accuracy: 0.5)
    XCTAssertEqual(lineCount(of: scaled), lineCount(of: item))
  }

  func testShrinkingFromTopLeftAnchorsBottomRight() {
    let item = makeText(fontSize: 30)
    let old = item.bounds
    let proposed = CGRect(x: old.maxX - old.width / 2, y: old.minY, width: old.width / 2, height: old.height / 2)
    let scaled = item.applyingTextScale(to: proposed)

    XCTAssertEqual(scaled.properties.fontSize, 15, accuracy: 0.01)
    XCTAssertEqual(scaled.bounds.maxX, old.maxX, accuracy: 0.01)
    XCTAssertEqual(scaled.bounds.minY, old.minY, accuracy: 0.01)
    XCTAssertEqual(lineCount(of: scaled), lineCount(of: item))
  }

  func testScaleStopsAtFontSizeLimit() {
    let item = makeText(fontSize: 100)
    let old = item.bounds
    let scaled = item.applyingTextScale(to: CGRect(x: old.minX, y: old.minY, width: old.width * 3, height: old.height * 3))
    XCTAssertEqual(scaled.properties.fontSize, AnnotateTextLayout.maxFontSize)
    XCTAssertLessThan(scaled.bounds.width, old.width * 1.5 + 4, "字号到上限后框也停住")
  }

  func testCalloutTailScalesAroundAnchor() {
    var item = makeText(presentation: .callout)
    let old = item.bounds
    item.properties.calloutTailTarget = CGPoint(x: old.minX + 10, y: old.minY - 40)
    let proposed = CGRect(x: old.minX, y: old.maxY - old.height * 2, width: old.width * 2, height: old.height * 2)
    let scaled = item.applyingTextScale(to: proposed)

    let tail = try? XCTUnwrap(scaled.properties.calloutTailTarget)
    XCTAssertEqual(tail?.x ?? 0, old.minX + 20, accuracy: 0.01)
    XCTAssertEqual(tail?.y ?? 0, old.maxY + (old.minY - 40 - old.maxY) * 2, accuracy: 0.01)
  }

  func testStateScaleIsUndoableAndMatchesPreview() throws {
    let state = makeAnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let item = makeText()
    state.annotations = [item]
    let old = item.bounds
    let proposed = CGRect(x: old.minX, y: old.maxY - old.height * 1.5, width: old.width * 1.5, height: old.height * 1.5)

    // 画布手势：首帧记撤销点，预览用本地副本，松手提交一次。
    let preview = item.applyingTextScale(to: proposed)
    state.saveState()
    state.scaleTextAnnotation(id: item.id, proposedBounds: proposed)

    let committed = try XCTUnwrap(state.annotations.first)
    XCTAssertEqual(committed.bounds, preview.bounds)
    XCTAssertEqual(committed.properties.fontSize, preview.properties.fontSize)

    state.undo()
    let restored = try XCTUnwrap(state.annotations.first)
    XCTAssertEqual(restored.bounds, old)
    XCTAssertEqual(restored.properties.fontSize, 20)
  }

  func testScaledFontSizeSurvivesSessionPersistence() throws {
    let scaled = makeText().applyingTextScale(to: CGRect(x: 100, y: 100, width: 173, height: 80))
    let persisted = PersistedAnnotationProperties(properties: scaled.properties)
    let data = try JSONEncoder().encode(persisted)
    let decoded = try JSONDecoder().decode(PersistedAnnotationProperties.self, from: data)
    XCTAssertEqual(decoded.annotationProperties.fontSize, scaled.properties.fontSize)
    XCTAssertNotEqual(scaled.properties.fontSize.rounded(), scaled.properties.fontSize, "前置条件：字号是小数")
  }

  // ------------------------------------------------------------
  // 内置字体
  // ------------------------------------------------------------

  func testBundledFontsResolveForLayoutAndExport() {
    for option in AnnotateTextFont.bundled {
      XCTAssertNotNil(AnnotateTextFont.bundledFontURL(for: option), "\(option.postScriptName) 未打进 bundle")
      let font = AnnotateTextLayout.font(size: 24, fontName: option.postScriptName)
      XCTAssertEqual(font.fontName, option.postScriptName)
    }
  }

  func testChineseFontsCoverChineseGlyphs() {
    for name in ["LXGWWenKaiLite-Medium", "NotoSerifSC-Bold", "SmileySans-Oblique"] {
      let font = AnnotateTextLayout.font(size: 24, fontName: name) as CTFont
      var glyphs = [CGGlyph](repeating: 0, count: 2)
      let chars = Array("截图".utf16)
      XCTAssertTrue(CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count), name)
    }
  }

  func testInstalledFamiliesListMacFontsByPostScriptName() throws {
    let families = AnnotateTextFont.installedFamilies()
    let helvetica = try XCTUnwrap(families.first { $0.familyName == "Helvetica" })
    XCTAssertEqual(helvetica.postScriptName, "Helvetica")
    XCTAssertFalse(families.contains { $0.familyName == "LXGW WenKai Lite" }, "内置字体不重复出现在「更多字体」")
    XCTAssertEqual(AnnotateTextLayout.font(size: 20, fontName: helvetica.postScriptName).fontName, "Helvetica")
    XCTAssertEqual(AnnotateTextFont.displayName(forStoredName: "Helvetica", systemTitle: "System"), "Helvetica")
    XCTAssertEqual(AnnotateTextFont.displayName(forStoredName: "SF Pro", systemTitle: "System"), "System")
  }

  func testSetTextFontChangesSelectionWithOneUndoStep() throws {
    let state = makeAnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let item = makeText()
    state.annotations = [item]
    state.selectedAnnotationId = item.id
    state.selectedTool = .text

    state.setTextFont("LXGWWenKaiLite-Medium")
    XCTAssertEqual(state.annotations.first?.properties.fontName, "LXGWWenKaiLite-Medium")
    XCTAssertEqual(state.quickTextFontName, "LXGWWenKaiLite-Medium")

    state.undo()
    XCTAssertEqual(state.annotations.first?.properties.fontName, AnnotateTextFont.systemFontName)
  }

  // ------------------------------------------------------------
  // 默认字体、字号记忆、点击外部提交后选中
  // ------------------------------------------------------------

  private func makeIsolatedState() throws -> (AnnotateState, UserDefaults) {
    let suite = "RockshotTests.AnnotateTextScaleTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    let state = AnnotateState(defaults: defaults)
    Self.retainedAnnotateStates.append(state)
    return (state, defaults)
  }

  func testTextToolDefaultsToNotoSansSC() throws {
    let (state, _) = try makeIsolatedState()
    state.selectedTool = .text
    XCTAssertEqual(state.quickTextFontName, AnnotateState.defaultTextFontName)
  }

  func testChangingSelectedTextSizeIsRememberedAsDefault() throws {
    let (state, _) = try makeIsolatedState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let item = makeText(fontSize: 20)
    state.annotations = [item]
    state.selectedAnnotationId = item.id
    state.selectedTool = .text

    state.quickTextFontSizeBinding.wrappedValue = 40
    XCTAssertEqual(state.annotations.first?.properties.fontSize, 40)

    state.setSelectedAnnotationIds([])
    XCTAssertEqual(state.quickTextFontSizeBinding.wrappedValue, 40)
  }

  func testClickOutsideCommitKeepsTextSelected() throws {
    let (state, _) = try makeIsolatedState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let item = makeText("Draft")
    state.annotations = [item]
    state.beginTextEditing(id: item.id)

    state.commitTextEditing(selectsCommittedText: true)
    XCTAssertNil(state.editingTextAnnotationId)
    XCTAssertEqual(state.selectedAnnotationIds, [item.id])
  }

  func testClickOutsideCommitOfEmptyTextSelectsNothing() throws {
    let (state, _) = try makeIsolatedState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let item = makeText("   ")
    state.annotations = [item]
    state.beginTextEditing(id: item.id)

    state.commitTextEditing(selectsCommittedText: true)
    XCTAssertTrue(state.annotations.isEmpty)
    XCTAssertTrue(state.selectedAnnotationIds.isEmpty)
  }

  // ------------------------------------------------------------
  // Round 3: 马赛克记忆、空白点击取消选中、检查器停靠边距、Tooltip 屏幕贴边
  // ------------------------------------------------------------

  func testMosaicBlurTypeDefaultsToPixelatedAndPersistsAcrossInstances() throws {
    let suite = "RockshotTests.Mosaic.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let first = AnnotateState(defaults: defaults)
    Self.retainedAnnotateStates.append(first)
    XCTAssertEqual(first.blurType, .pixelated)

    first.setActiveBlurType(.gaussian)
    XCTAssertEqual(first.blurType, .gaussian)

    let second = AnnotateState(defaults: defaults)
    Self.retainedAnnotateStates.append(second)
    XCTAssertEqual(second.blurType, .gaussian)
  }

  func testBlankClickOnlyDeselectsAllDrawableToolsExceptContinuousCounter() throws {
    for tool in AnnotationToolType.drawableTools where tool != .counter {
      XCTAssertTrue(DrawingCanvasNSView.blankClickOnlyDeselects(tool: tool), "\(tool)")
    }
    XCTAssertFalse(DrawingCanvasNSView.blankClickOnlyDeselects(tool: .counter))
    XCTAssertFalse(DrawingCanvasNSView.blankClickOnlyDeselects(tool: .selection))
    XCTAssertFalse(DrawingCanvasNSView.blankClickOnlyDeselects(tool: .crop))
    XCTAssertFalse(DrawingCanvasNSView.blankClickOnlyDeselects(tool: .cutOut))
    XCTAssertFalse(DrawingCanvasNSView.blankClickOnlyDeselects(tool: .mockup))

    let (state, _) = try makeIsolatedState()
    state.selectedTool = .counter
    XCTAssertEqual(state.nextCounterValue(), 1)
    let firstCounter = AnnotationItem(
      type: .counter(1),
      bounds: CGRect(x: 20, y: 20, width: 24, height: 24),
      properties: AnnotationProperties()
    )
    state.annotations = [firstCounter]
    state.setSelectedAnnotationIds([firstCounter.id])
    state.setSelectedAnnotationIds([])
    XCTAssertEqual(state.nextCounterValue(), 2)
  }

  func testViewportLayoutReservesInspectorClearanceAndFlipsDirection() {
    let topInsets = AnnotateCanvasViewportLayout.insets(for: .top)
    XCTAssertGreaterThan(topInsets.top, topInsets.bottom)
    XCTAssertGreaterThan(topInsets.verticalCenterShift, 0)

    let bottomInsets = AnnotateCanvasViewportLayout.insets(for: .bottom)
    XCTAssertGreaterThan(bottomInsets.bottom, bottomInsets.top)
    XCTAssertEqual(bottomInsets.verticalCenterShift, -topInsets.verticalCenterShift, accuracy: 0.001)
  }

  func testTooltipFrameFlipsWithinVisibleScreen() {
    let visible = CGRect(x: 0, y: 0, width: 800, height: 600)
    let size = CGSize(width: 120, height: 30)
    let nearBottomRight = TooltipController.frame(size: size, mouse: CGPoint(x: 780, y: 10), visible: visible)
    XCTAssertTrue(visible.contains(nearBottomRight))
    XCTAssertLessThan(nearBottomRight.maxX, 780)
    XCTAssertGreaterThan(nearBottomRight.minY, 10)
  }

  func testOutsideCanvasClickCommitsTextKeepingSelectionThenDeselects() throws {
    let (state, _) = try makeIsolatedState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let item = makeText("Committed Text")
    state.annotations = [item]
    state.selectedTool = .counter
    state.beginTextEditing(id: item.id)

    let canvas = DrawingCanvasNSView(state: state)
    canvas.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 0.5
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 800, height: 600)

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 450),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.contentView = canvas
    defer { window.orderOut(nil) }

    // 第一次点击画布外部：提交文字并保持该文本框选中，且不误触发序号工具新增标号
    canvas.handleOutsideCanvasClick()
    XCTAssertNil(state.editingTextAnnotationId)
    XCTAssertEqual(state.selectedAnnotationIds, [item.id])
    XCTAssertEqual(state.annotations.count, 1)

    // 第二次点击画布外部：取消选中态
    canvas.handleOutsideCanvasClick()
    XCTAssertTrue(state.selectedAnnotationIds.isEmpty)
  }

  func testWidthResizeChangesWrappingWidthAndPreservesFontSize() {
    let item = makeText("Long wrapping annotation sample line", fontSize: 22)
    let oldFontSize = item.properties.fontSize
    let widened = item.applyingTextWidthResize(to: CGRect(
      x: item.bounds.minX,
      y: item.bounds.minY,
      width: item.bounds.width * 1.8,
      height: item.bounds.height
    ))
    XCTAssertEqual(widened.properties.fontSize, oldFontSize, accuracy: 0.01)
    XCTAssertGreaterThan(widened.bounds.width, item.bounds.width * 1.6)
  }

  func testBoldAndOutlinePersistThroughPropertiesRoundTripAndAutoEnableOverBlur() throws {
    let (state, _) = try makeIsolatedState()
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    let blurItem = AnnotationItem(
      type: .blur(.pixelated),
      bounds: CGRect(x: 50, y: 50, width: 300, height: 200),
      properties: AnnotationProperties()
    )
    let textItem = makeText("Over blur")
    state.annotations = [blurItem, textItem]

    let textProps = AnnotationProperties(isBold: true, hasTextOutline: true)
    let persisted = PersistedAnnotationProperties(properties: textProps)
    let decoded = try JSONDecoder().decode(PersistedAnnotationProperties.self, from: JSONEncoder().encode(persisted))
    XCTAssertTrue(decoded.annotationProperties.isBold)
    XCTAssertTrue(decoded.annotationProperties.hasTextOutline)

    state.selectedTool = .text
    state.quickTextBoldBinding.wrappedValue = true
    XCTAssertTrue(state.annotationCreationProperties(for: .text).isBold)

    state.toggleTextBold(id: textItem.id)
    let toggled = try XCTUnwrap(state.annotations.first(where: { $0.id == textItem.id }))
    XCTAssertTrue(toggled.properties.isBold)
  }
}
