import AppKit
import XCTest
@testable import Rockshot

@MainActor
final class ScreenshotTranslationTests: XCTestCase {
  func testRepeatedLabelsAndMissingResultsStayAtTheirOwnCoordinates() {
    let batch = ScreenshotTranslationBatch(["Save", "Open", "Cancel", "Save", "Open"])
    XCTAssertEqual(batch.requests, ["Save", "Open", "Cancel"])
    XCTAssertEqual(
      batch.resolved([" 保存 ", nil, "取消"]),
      ["保存", nil, "取消", "保存", nil]
    )
    XCTAssertEqual(
      batch.resolved(["保存", "  "]),
      ["保存", nil, nil, "保存", nil]
    )
  }

  func testRemoteMarkersKeepTheirOwnRegionWhenTheProviderReordersResults() {
    XCTAssertEqual(
      FreeWebTranslator.parseAnchored("［２］取消\n[0] 保存 【 1 】 打开", expectedCount: 3),
      ["保存", "打开", "取消"]
    )
    XCTAssertNil(FreeWebTranslator.parseAnchored("[0] 保存 [0] 打开 [1] 取消", expectedCount: 2))
    XCTAssertNil(FreeWebTranslator.parseAnchored("[1] 打开 [2] 取消", expectedCount: 3))
    XCTAssertEqual(
      RemoteBlockTranslator.parse(#"[{"id":2,"text":"取消"},{"id":0,"text":"保存"},{"id":0,"text":"打开"}]"#, count: 3),
      [nil, nil, "取消"]
    )
  }

  func testRetryOnlySendsUntranslatedBlocks() {
    let batch = ScreenshotTranslationBatch(
      ["Save", "Open", "Cancel", "Save", "Open"],
      cached: ["Save": "保存", "Cancel": "取消"]
    )
    XCTAssertEqual(batch.requests, ["Open"])
    XCTAssertEqual(batch.resolved(["打开"]), ["保存", "打开", "取消", "保存", "打开"])
  }

  func testSnipCoversTheSelectionOnASecondRetinaDisplay() {
    let screen = CGRect(x: -1680, y: -80, width: 1680, height: 960)
    let selection = CGRect(x: -1490, y: 250, width: 600, height: 242)
    let layout = ScreenshotTranslationGeometry(
      image: CGSize(width: 1200, height: 484), anchor: selection, visible: screen, atSelection: true
    )
    XCTAssertEqual(layout.displaySize, selection.size)
    XCTAssertEqual(layout.frame.insetBy(dx: 0, dy: ScreenshotTranslationGeometry.barHeight), selection)
  }

  func testSmallAndTallSnipsStayOnscreenWithoutShrinkingTallTextToFit() {
    let screen = CGRect(x: 0, y: 22, width: 1512, height: 900)
    let edge = CGRect(x: 1420, y: 890, width: 80, height: 20)
    let tiny = ScreenshotTranslationGeometry(image: edge.size, anchor: edge, visible: screen, atSelection: true)
    XCTAssertTrue(screen.contains(tiny.frame))
    XCTAssertEqual(tiny.displaySize, edge.size)
    XCTAssertEqual(tiny.frame.midX + tiny.horizontalOffset, edge.midX)
    let tall = ScreenshotTranslationGeometry(
      image: CGSize(width: 800, height: 18_000), anchor: edge, visible: screen, atSelection: false
    )
    XCTAssertTrue(screen.contains(tall.frame))
    XCTAssertEqual(tall.displaySize.width, 800)
    XCTAssertGreaterThan(tall.displaySize.height, tall.frame.height)
  }

  func testTranslateCapturePresentationDefaultsToTextCardAndFlipsWithOption() {
    let defaults = UserDefaultsFactory.make()
    XCTAssertEqual(TranslateCapturePresentation.current(defaults: defaults), .textCard)
    XCTAssertEqual(
      TranslateCapturePolicy.resolve(presentation: .textCard, optionModifierHeld: false),
      .textCard
    )
    XCTAssertEqual(
      TranslateCapturePolicy.resolve(presentation: .textCard, optionModifierHeld: true),
      .inPlaceImage
    )
    XCTAssertEqual(
      TranslateCapturePolicy.resolve(presentation: .inPlaceImage, optionModifierHeld: false),
      .inPlaceImage
    )
    XCTAssertEqual(
      TranslateCapturePolicy.resolve(presentation: .inPlaceImage, optionModifierHeld: true),
      .textCard
    )
  }

  func testTranslatePresentationTOMLExportImportRoundTrip() {
    let source = UserDefaultsFactory.make()
    source.set(TranslateCapturePresentation.inPlaceImage.rawValue, forKey: PreferencesKeys.translateCapturePresentation)
    let toml = RockshotConfigurationExporter.exportTOML(defaults: source)
    XCTAssertTrue(toml.contains("presentation = \"inPlaceImage\""))

    let target = UserDefaultsFactory.make()
    let imported = RockshotConfigurationImporter.importTOML(toml, defaults: target)
    XCTAssertFalse(imported.hasErrors, "Issues: \(imported.issues)")
    XCTAssertEqual(TranslateCapturePresentation.current(defaults: target), .inPlaceImage)
  }

  func testAnnotateReturnCopyAndCloseGuard() {
    XCTAssertTrue(
      AnnotateWindow.shouldCopyAndCloseOnReturn(
        flags: [],
        isTextInputActive: false,
        isEditingTextAnnotation: false,
        isCropActive: false,
        isCutOutActive: false,
        isAIPromptPresented: false,
        isInPlaceTextSelecting: false,
        hasAttachedSheet: false
      )
    )
    XCTAssertFalse(
      AnnotateWindow.shouldCopyAndCloseOnReturn(
        flags: [.shift],
        isTextInputActive: false,
        isEditingTextAnnotation: false,
        isCropActive: false,
        isCutOutActive: false,
        isAIPromptPresented: false,
        isInPlaceTextSelecting: false,
        hasAttachedSheet: false
      )
    )
    XCTAssertFalse(
      AnnotateWindow.shouldCopyAndCloseOnReturn(
        flags: [],
        isTextInputActive: false,
        isEditingTextAnnotation: true,
        isCropActive: false,
        isCutOutActive: false,
        isAIPromptPresented: false,
        isInPlaceTextSelecting: false,
        hasAttachedSheet: false
      )
    )
    XCTAssertFalse(
      AnnotateWindow.shouldCopyAndCloseOnReturn(
        flags: [],
        isTextInputActive: false,
        isEditingTextAnnotation: false,
        isCropActive: false,
        isCutOutActive: false,
        isAIPromptPresented: true,
        isInPlaceTextSelecting: false,
        hasAttachedSheet: false
      )
    )
  }
}
