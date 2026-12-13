//
//  OCRResultCardTests.swift
//  RockshotTests
//
/**
 * [INPUT]: 依赖 XCTest 与 @testable import Rockshot（OCRDeliveryPolicy、OCRAfterAction、OCRResultCardModel、RockshotConfigurationExporter/Importer/DefaultDocument）
 * [OUTPUT]: 导出 OCRResultCardTests，覆盖 OCR 交付策略全组合、可编辑结果窗状态机（未保存编辑保护/选区感知/合并换行/还原原文）与 config.toml 往返校验
 * [POS]: Features/Capture 的可编辑 OCR 结果窗口单元测试套件
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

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
}
