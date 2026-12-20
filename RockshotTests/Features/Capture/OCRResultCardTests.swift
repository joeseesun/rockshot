//
//  OCRResultCardTests.swift
//  RockshotTests
//
/**
 * [INPUT]: 依赖 XCTest 与 @testable import Rockshot（OCRDeliveryPolicy、OCRAfterAction、OCRResultCardModel、RockshotConfigurationExporter/Importer/DefaultDocument）
 * [OUTPUT]: 导出 OCRResultCardTests，覆盖 OCR 交付策略全组合、双栏分析窗（图文联动/屏幕适配/未保存编辑保护/选区感知/合并换行/还原原文）与 config.toml 往返校验
 * [POS]: Features/Capture 的可编辑 OCR 结果窗口单元测试套件
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class OCRResultCardTests: XCTestCase {

  // MARK: - OCRDeliveryPolicy

  func testDeliveryPolicy_allDefaultAndOptionCombinations() {
    // Default copy mode without Option -> fast copy, no window
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .copy, windowAutoCopy: false, optionModifierHeld: false),
      OCRDeliveryPlan(openWindow: false, autoCopy: true)
    )
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .copy, windowAutoCopy: true, optionModifierHeld: false),
      OCRDeliveryPlan(openWindow: false, autoCopy: true)
    )

    // Copy mode + Option -> flips to window, NEVER auto-copies so clipboard is not polluted
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .copy, windowAutoCopy: false, optionModifierHeld: true),
      OCRDeliveryPlan(openWindow: true, autoCopy: false)
    )
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .copy, windowAutoCopy: true, optionModifierHeld: true),
      OCRDeliveryPlan(openWindow: true, autoCopy: false)
    )

    // Window mode without Option -> opens window, respects windowAutoCopy
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .window, windowAutoCopy: false, optionModifierHeld: false),
      OCRDeliveryPlan(openWindow: true, autoCopy: false)
    )
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .window, windowAutoCopy: true, optionModifierHeld: false),
      OCRDeliveryPlan(openWindow: true, autoCopy: true)
    )

    // Window mode + Option -> flips to fast copy
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .window, windowAutoCopy: false, optionModifierHeld: true),
      OCRDeliveryPlan(openWindow: false, autoCopy: true)
    )
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .window, windowAutoCopy: true, optionModifierHeld: true),
      OCRDeliveryPlan(openWindow: false, autoCopy: true)
    )
  }

  func testDeliveryPolicy_forceWindowForResnip() {
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .copy, windowAutoCopy: true, optionModifierHeld: false, forceWindow: true),
      OCRDeliveryPlan(openWindow: true, autoCopy: false)
    )
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .window, windowAutoCopy: true, optionModifierHeld: false, forceWindow: true),
      OCRDeliveryPlan(openWindow: true, autoCopy: true)
    )
    XCTAssertEqual(
      OCRDeliveryPolicy.resolve(afterAction: .window, windowAutoCopy: false, optionModifierHeld: true, forceWindow: true),
      OCRDeliveryPlan(openWindow: true, autoCopy: false)
    )
  }

  func testAfterActionPreferenceDefaultsAndValidation() {
    let defaults = UserDefaultsFactory.make()
    XCTAssertEqual(OCRAfterAction.current(defaults: defaults), .copy)
    XCTAssertFalse(OCRAfterAction.windowAutoCopy(defaults: defaults))

    defaults.set("invalid_mode", forKey: PreferencesKeys.ocrAfterAction)
    XCTAssertEqual(OCRAfterAction.current(defaults: defaults), .copy)

    defaults.set("window", forKey: PreferencesKeys.ocrAfterAction)
    defaults.set(true, forKey: PreferencesKeys.ocrWindowAutoCopy)
    XCTAssertEqual(OCRAfterAction.current(defaults: defaults), .window)
    XCTAssertTrue(OCRAfterAction.windowAutoCopy(defaults: defaults))
  }

  // MARK: - OCRResultCardModel State Machine

  func testModelLifecycle_recognizingToReadyAndFailed() {
    let model = OCRResultCardModel(phase: .recognizing, isPinned: false, sourceAppName: "Safari")
    XCTAssertEqual(model.phase, .recognizing)
    XCTAssertTrue(model.shouldDismissOnOutsideClick)

    let entity = OCRActionableEntity(
      kind: .link,
      rawValue: "https://blog.qiaomu.ai",
      displayValue: "blog.qiaomu.ai",
      actionURL: URL(string: "https://blog.qiaomu.ai")
    )
    model.completeRecognition(
      text: "Visit https://blog.qiaomu.ai",
      autoCopied: true,
      structuredContent: nil,
      entities: [entity]
    )

    XCTAssertEqual(model.phase, .ready)
    XCTAssertEqual(model.originalText, "Visit https://blog.qiaomu.ai")
    XCTAssertEqual(model.currentText, "Visit https://blog.qiaomu.ai")
    XCTAssertTrue(model.autoCopiedOnArrival)
    XCTAssertTrue(model.hasCopiedCurrentEdit)
    XCTAssertFalse(model.isDirty)
    XCTAssertFalse(model.hasUnsavedEdits)
    XCTAssertTrue(model.shouldDismissOnOutsideClick)
    XCTAssertEqual(model.entities, [entity])

    model.failRecognition(message: "No text found")
    XCTAssertEqual(model.phase, .failed("No text found"))
    XCTAssertEqual(model.currentText, "")
    XCTAssertTrue(model.entities.isEmpty)
    XCTAssertFalse(model.autoCopiedOnArrival)
  }

  func testModelUnsavedEditsProtectAgainstOutsideClickDismissal() {
    let model = OCRResultCardModel(phase: .ready, originalText: "Hello world", isPinned: false)
    XCTAssertFalse(model.isDirty)
    XCTAssertFalse(model.hasUnsavedEdits)
    XCTAssertTrue(model.shouldDismissOnOutsideClick)

    // Editing marks dirty + unsaved -> protects from outside click
    model.updateText("Hello Rockshot")
    XCTAssertTrue(model.isDirty)
    XCTAssertTrue(model.hasUnsavedEdits)
    XCTAssertFalse(model.shouldDismissOnOutsideClick)

    // Copying clears unsaved guard and increments feedback token when requested
    model.markCopiedCurrentEdit(emitFeedback: true)
    XCTAssertTrue(model.isDirty)
    XCTAssertFalse(model.hasUnsavedEdits)
    XCTAssertTrue(model.shouldDismissOnOutsideClick)
    XCTAssertEqual(model.copyFeedbackGeneration, 1)

    // Subsequent edit re-enables protection
    model.updateText("Hello Rockshot!")
    XCTAssertTrue(model.hasUnsavedEdits)
    XCTAssertFalse(model.shouldDismissOnOutsideClick)

    // Restoring original clears dirty and unsaved protection
    model.restoreOriginal()
    XCTAssertEqual(model.currentText, "Hello world")
    XCTAssertFalse(model.isDirty)
    XCTAssertFalse(model.hasUnsavedEdits)
    XCTAssertTrue(model.shouldDismissOnOutsideClick)

    // Pinned never dismisses on outside click even when clean
    model.isPinned = true
    XCTAssertFalse(model.shouldDismissOnOutsideClick)
  }

  func testModelSelectionAwareEffectiveText() {
    let model = OCRResultCardModel(phase: .ready, originalText: "Alpha Beta   Gamma")
    XCTAssertFalse(model.isSelectionActive)
    XCTAssertEqual(model.effectiveText, "Alpha Beta   Gamma")

    // Select "Beta"
    model.updateSelection(NSRange(location: 6, length: 4))
    XCTAssertTrue(model.isSelectionActive)
    XCTAssertEqual(model.selectedText, "Beta")
    XCTAssertEqual(model.effectiveText, "Beta")

    // Whitespace-only selection does not count as active selection
    model.updateSelection(NSRange(location: 10, length: 3))
    XCTAssertFalse(model.isSelectionActive)
    XCTAssertNil(model.selectedText)
    XCTAssertEqual(model.effectiveText, "Alpha Beta   Gamma")

    // Out-of-bounds range is clamped safely
    model.updateSelection(NSRange(location: 13, length: 500))
    XCTAssertTrue(model.isSelectionActive)
    XCTAssertEqual(model.effectiveText, "Gamma")

    // Editing shrinks text -> selection is safely cleared/clamped
    model.updateText("Short")
    XCTAssertFalse(model.isSelectionActive)
    XCTAssertEqual(model.effectiveText, "Short")
  }

  func testImageAndEditorShareSelectionIncludingComposedCharacters() throws {
    let model = OCRResultCardModel()
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 200, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    let image = try XCTUnwrap(context.makeImage())
    model.attachImage(image)
    XCTAssertTrue(model.image === image)
    let text = "截图👩‍💻文字"
    let line = OCRTextLine(text: text, confidence: 1, boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1))
    model.selectInImage(NSRange(location: 0, length: 1))
    XCTAssertNil(model.imageSelection)
    model.completeRecognition(text: text, lines: [line])
    XCTAssertEqual(model.lines.first?.text, text)
    model.selectInImage(NSRange(location: 3, length: 1))
    XCTAssertEqual(model.selectedRange, (text as NSString).range(of: "👩‍💻"))
    XCTAssertEqual(model.effectiveText, "👩‍💻")
    let word = (text as NSString).range(of: "文字")
    model.updateSelection(word)
    XCTAssertEqual(model.imageSelection, word)
    XCTAssertEqual(model.effectiveText, "文字")
    model.selectInImage(nil)
    XCTAssertNil(model.selectedRange)
    XCTAssertEqual(model.effectiveText, text)
  }

  func testImageSelectionAfterEditDoesNotUseStaleOffsetsOrDiscardEdits() {
    let model = OCRResultCardModel(phase: .ready, originalText: "原始截图文字")
    model.updateText("改写")
    model.updateSelection(NSRange(location: 0, length: 1))
    XCTAssertNil(model.imageSelection)
    model.selectInImage(NSRange(location: 2, length: 2))
    XCTAssertNil(model.selectedRange)
    XCTAssertEqual(model.effectiveText, "截图")
    model.markCopiedCurrentEdit(emitFeedback: true)
    XCTAssertTrue(model.hasUnsavedEdits)
    XCTAssertFalse(model.shouldDismissOnOutsideClick)
    model.updateSelection(nil)
    XCTAssertNil(model.imageOnlyRange)
    XCTAssertEqual(model.effectiveText, "改写")
    model.restoreOriginal()
    model.selectInImage(NSRange(location: 2, length: 2))
    XCTAssertEqual(model.selectedRange, model.imageSelection)
    XCTAssertEqual(model.effectiveText, "截图")
  }

  func testCopyingPartOfAnEditPreservesItUntilFullCopy() {
    let model = OCRResultCardModel(phase: .ready, originalText: "abc")
    model.updateText("部分改动")
    model.updateSelection(NSRange(location: 0, length: 2))
    model.markCopiedCurrentEdit()
    XCTAssertTrue(model.hasUnsavedEdits)
    model.updateSelection(NSRange(location: 0, length: 4))
    model.markCopiedCurrentEdit()
    XCTAssertFalse(model.hasUnsavedEdits)
  }

  func testAnalysisWindowFitsSmallSecondaryDisplayAndLongCaptures() {
    let anchor = CGRect(x: -610, y: 50, width: 300, height: 5000)
    for screen in [CGRect(x: -700, y: -80, width: 700, height: 430),
                   CGRect(x: -1920, y: 0, width: 1920, height: 1080)] {
      let frame = OCRResultCardManager.initialFrame(for: anchor, visible: screen)
      XCTAssertTrue(screen.contains(frame))
      XCTAssertEqual(frame.midX, screen.midX, accuracy: 0.5)
      XCTAssertEqual(frame.midY, screen.midY, accuracy: 0.5)
      XCTAssertLessThanOrEqual(frame.height, 780)
    }
  }

  func testModelMergeLineBreaksReusesNormalizerAndTracksDirty() {
    let raw = "这是一段被硬换行\n打断的中文句子。\n\nHello\nworld"
    let model = OCRResultCardModel(phase: .ready, originalText: raw)

    let merged = model.mergeLineBreaks()
    XCTAssertEqual(merged, "这是一段被硬换行打断的中文句子。\n\nHello world")
    XCTAssertEqual(model.currentText, merged)
    XCTAssertTrue(model.isDirty)
    XCTAssertTrue(model.hasUnsavedEdits)

    model.restoreOriginal()
    XCTAssertEqual(model.currentText, raw)
    XCTAssertFalse(model.isDirty)
  }

  // MARK: - Configuration Export / Import Round-Trip

  func testConfigurationExportImportRoundTripForOCRAfterAction() {
    let sourceDefaults = UserDefaultsFactory.make()
    sourceDefaults.set(OCRAfterAction.window.rawValue, forKey: PreferencesKeys.ocrAfterAction)
    sourceDefaults.set(true, forKey: PreferencesKeys.ocrWindowAutoCopy)

    let exported = RockshotConfigurationExporter.exportTOML(defaults: sourceDefaults)
    XCTAssertTrue(exported.contains("after_action = \"window\""))
    XCTAssertTrue(exported.contains("window_auto_copy = true"))

    let targetDefaults = UserDefaultsFactory.make()
    let importResult = RockshotConfigurationImporter.importTOML(exported, defaults: targetDefaults)
    XCTAssertFalse(importResult.hasErrors, "Import issues: \(importResult.issues)")
    XCTAssertEqual(OCRAfterAction.current(defaults: targetDefaults), .window)
    XCTAssertTrue(OCRAfterAction.windowAutoCopy(defaults: targetDefaults))
  }

  func testConfigurationImporterRejectsInvalidOCRAfterAction() {
    let defaults = UserDefaultsFactory.make()
    let toml = """
    schema_version = 1

    [capture.ocr]
    after_action = "popup"
    window_auto_copy = true
    """

    let result = RockshotConfigurationImporter.importTOML(toml, defaults: defaults)
    XCTAssertTrue(result.hasErrors)
    XCTAssertNil(defaults.string(forKey: PreferencesKeys.ocrAfterAction))
  }

  func testDefaultDocumentIncludesOCRDeliveryDefaults() {
    let defaults = UserDefaultsFactory.make()
    defaults.set(OCRAfterAction.window.rawValue, forKey: PreferencesKeys.ocrAfterAction)
    defaults.set(true, forKey: PreferencesKeys.ocrWindowAutoCopy)

    let defaultTOML = RockshotConfigurationDefaultDocument.toml()
    XCTAssertTrue(defaultTOML.contains("after_action = \"copy\""))
    XCTAssertTrue(defaultTOML.contains("window_auto_copy = false"))

    let result = RockshotConfigurationImporter.importTOML(defaultTOML, defaults: defaults)
    XCTAssertFalse(result.hasErrors)
    XCTAssertEqual(OCRAfterAction.current(defaults: defaults), .copy)
    XCTAssertFalse(OCRAfterAction.windowAutoCopy(defaults: defaults))
  }

  func testFrozenOCRCaptureDisablesLiveAccessibilityDirectRead() {
    XCTAssertFalse(OCRDeliveryPolicy.shouldUseAccessibilityDirectRead(capturedFromFrozenFrame: true))
    XCTAssertTrue(OCRDeliveryPolicy.shouldUseAccessibilityDirectRead(capturedFromFrozenFrame: false))
  }

  func testComparisonWindowCollapsedFrameUsesCompactWidthAndPersistsPreference() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let anchor = CGRect(x: 120, y: 120, width: 795, height: 155)
    let sampleText = "Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6"

    let expanded = OCRResultCardManager.initialFrame(for: anchor, visible: screen, showsImagePane: true)
    let compact = OCRResultCardManager.initialFrame(
      for: anchor,
      visible: screen,
      showsImagePane: false,
      recognizedText: sampleText
    )

    XCTAssertGreaterThanOrEqual(expanded.width, 740)
    XCTAssertLessThanOrEqual(expanded.width, 980)
    XCTAssertGreaterThanOrEqual(expanded.height, 380)
    XCTAssertLessThanOrEqual(expanded.height, 640)
    XCTAssertEqual(compact.width, TranslationCardManager.cardWidth, accuracy: 0.5)
    XCTAssertLessThan(compact.height, 380)
    XCTAssertTrue(screen.contains(compact))

    let defaults = UserDefaultsFactory.make()
    XCTAssertFalse(OCRResultCardManager.storedShowsImagePane(defaults: defaults))
    defaults.set(true, forKey: PreferencesKeys.comparisonWindowShowsImagePane)
    XCTAssertTrue(OCRResultCardManager.storedShowsImagePane(defaults: defaults))
  }

  func testComparisonWindowRememberedSizesRoundTripPerModeAndClampToScreen() {
    let defaults = UserDefaultsFactory.make()
    XCTAssertNil(OCRResultCardManager.storedSize(showsImagePane: false, defaults: defaults))
    XCTAssertNil(OCRResultCardManager.storedSize(showsImagePane: true, defaults: defaults))

    OCRResultCardManager.storeSize(CGSize(width: 480, height: 310), showsImagePane: false, defaults: defaults)
    OCRResultCardManager.storeSize(CGSize(width: 860, height: 500), showsImagePane: true, defaults: defaults)

    XCTAssertEqual(OCRResultCardManager.storedSize(showsImagePane: false, defaults: defaults), CGSize(width: 480, height: 310))
    XCTAssertEqual(OCRResultCardManager.storedSize(showsImagePane: true, defaults: defaults), CGSize(width: 860, height: 500))

    let smallScreen = CGRect(x: 0, y: 0, width: 720, height: 420)
    let anchor = CGRect(x: 50, y: 50, width: 300, height: 200)
    let restoredCompact = OCRResultCardManager.initialFrame(
      for: anchor,
      visible: smallScreen,
      showsImagePane: false,
      preferredSize: OCRResultCardManager.storedSize(showsImagePane: false, defaults: defaults)
    )
    XCTAssertEqual(restoredCompact.width, 480, accuracy: 0.5)
    XCTAssertEqual(restoredCompact.height, 310, accuracy: 0.5)

    let clampedExpanded = OCRResultCardManager.initialFrame(
      for: anchor,
      visible: smallScreen,
      showsImagePane: true,
      preferredSize: OCRResultCardManager.storedSize(showsImagePane: true, defaults: defaults)
    )
    XCTAssertTrue(smallScreen.contains(clampedExpanded))
    XCTAssertEqual(clampedExpanded.width, 720 - 28, accuracy: 0.5)
    XCTAssertEqual(clampedExpanded.height, 420 - 28, accuracy: 0.5)
  }

  func testFooterHintOmitsImageSelectionPromptWhenLeftImagePaneIsClosed() {
    let collapsed = OCRResultCardView.resolvedFooterHint(
      isPinned: false,
      hasUnsavedEdits: false,
      showsImagePane: false,
      hasImage: true,
      hasLines: true
    )
    XCTAssertNotEqual(collapsed.text, L10n.OCRResult.imageSelectionHint)
    XCTAssertEqual(collapsed.text, L10n.Translate.footerEphemeralHint)

    let expanded = OCRResultCardView.resolvedFooterHint(
      isPinned: false,
      hasUnsavedEdits: false,
      showsImagePane: true,
      hasImage: true,
      hasLines: true
    )
    XCTAssertEqual(expanded.text, L10n.OCRResult.imageSelectionHint)
  }

  @MainActor
  func testTranslationComparisonWindowAutoAdaptsHeightToContentAndRemembersWidth() {
    let defaults = UserDefaultsFactory.make()
    let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let anchor = CGRect(x: 300, y: 400, width: 320, height: 90)

    // Remember a custom compact width (520pt) without trapping height at a tiny initial value.
    defaults.set(520.0, forKey: PreferencesKeys.translationComparisonCompactWidth)
    let initial = TranslationCardManager.initialComparisonFrame(
      for: anchor,
      visible: visible,
      showsImagePane: false,
      sourceText: nil,
      imageSize: CGSize(width: 320, height: 90),
      defaults: defaults
    )
    XCTAssertEqual(initial.width, 520, accuracy: 0.5)
    XCTAssertEqual(initial.height, 280, accuracy: 0.5)

    // Medium translation (460pt) expands downward while keeping top edge pinned at initial.maxY (590pt).
    let mediumContent = TranslationCardManager.clampedComparisonFrame(
      currentFrame: initial,
      desiredContentHeight: 460,
      visibleFrame: visible,
      showsImagePane: false,
      imageAspectSize: nil
    )
    XCTAssertEqual(mediumContent.height, 460, accuracy: 0.5)
    XCTAssertEqual(mediumContent.maxY, initial.maxY, accuracy: 1.0)

    // Multi-paragraph translation (580pt) expands and nudges origin.y up to stay strictly within visible area.
    let area = visible.insetBy(dx: 14, dy: 14)
    let expandedForContent = TranslationCardManager.clampedComparisonFrame(
      currentFrame: initial,
      desiredContentHeight: 580,
      visibleFrame: visible,
      showsImagePane: false,
      imageAspectSize: nil
    )
    XCTAssertEqual(expandedForContent.width, 520, accuracy: 0.5)
    XCTAssertEqual(expandedForContent.height, 580, accuracy: 0.5)
    XCTAssertTrue(area.contains(expandedForContent))

    // Extremely long translation clamps to <= 86% of visible area height and shifts inside screen bounds.
    let huge = TranslationCardManager.clampedComparisonFrame(
      currentFrame: initial,
      desiredContentHeight: 2400,
      visibleFrame: visible,
      showsImagePane: false,
      imageAspectSize: nil
    )
    XCTAssertEqual(huge.height, floor(area.height * 0.86), accuracy: 0.5)
    XCTAssertTrue(area.contains(huge))
  }

  func testCompactMinimumWidthFitsOCRResultCardFooterAndTableActions() {
    XCTAssertGreaterThanOrEqual(OCRResultCardManager.compactMinimumSize.width, 400)

    let table = OCRTable(rows: [["Col A", "Col B"], ["1", "2"], ["3", "4"]], hasHeader: true, numericColumns: [0, 1])
    let model = OCRResultCardModel(
      phase: .ready,
      originalText: "Col A\tCol B\n1\t2\n3\t4",
      structuredContent: .table(table)
    )
    model.updateSelection(NSRange(location: 0, length: 5))

    let view = OCRResultCardView(
      model: model,
      showsImagePane: .constant(false),
      onToggleImagePane: {},
      onClose: {},
      onTogglePin: {},
      onResnip: {},
      onCopyPrimary: {},
      onTranslate: {},
      onOpenSettings: {}
    )
    let controller = NSHostingController(rootView: view)
    let constrained = controller.sizeThatFits(in: OCRResultCardManager.compactMinimumSize)

    XCTAssertLessThanOrEqual(
      constrained.width,
      OCRResultCardManager.compactMinimumSize.width + 1,
      "OCRResultCardView should fit within compactMinimumSize without clipping footer or structured action buttons"
    )
    XCTAssertLessThanOrEqual(
      constrained.height,
      OCRResultCardManager.compactMinimumSize.height + 1,
      "OCRResultCardView should fit vertically within compactMinimumSize without clipping footerBar"
    )

    let shortModel = OCRResultCardModel(phase: .ready, originalText: "| Link", autoCopiedOnArrival: true)
    let shortHeight = OCRResultCardManager.preferredCompactHeight(for: 40, text: "| Link", maxHeight: 800)
    let shortView = OCRResultCardView(
      model: shortModel,
      showsImagePane: .constant(false),
      onToggleImagePane: {},
      onClose: {},
      onTogglePin: {},
      onResnip: {},
      onCopyPrimary: {},
      onTranslate: {},
      onOpenSettings: {}
    )
    let shortSize = NSHostingController(rootView: shortView).sizeThatFits(
      in: CGSize(width: TranslationCardManager.cardWidth, height: shortHeight)
    )
    XCTAssertLessThanOrEqual(
      shortSize.height,
      shortHeight + 1,
      "Short OCR result should never overflow preferredCompactHeight and clip footer buttons"
    )
  }
}
