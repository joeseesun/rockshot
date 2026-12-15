//
//  AnnotateBeautifyStyleTests.swift
//  RockshotTests
//
//  Beautify style memory and scaling, concentric backdrop corners, legacy preset
//  decoding, JPEG corner fill, and the Quick Access Beautify defaults.
//

import AppKit
import SwiftUI
import XCTest
@testable import Rockshot

@MainActor
final class AnnotateBeautifyStyleTests: XCTestCase {
  private static var retainedStates: [AnnotateState] = []
  private var defaults: UserDefaults!
  private var suiteName: String!

  override func setUp() {
    super.setUp()
    suiteName = "AnnotateBeautifyStyleTests.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: suiteName)
    defaults = nil
    super.tearDown()
  }

  // MARK: - Outer corner

  func testOuterCornerAutoIsConcentricWithHalfPadding() {
    XCTAssertEqual(AnnotateOuterCorner.resolved(manual: nil, innerRadius: 12, padding: 60), 42)
  }

  func testOuterCornerAutoIsSquareWithoutPadding() {
    XCTAssertEqual(AnnotateOuterCorner.resolved(manual: nil, innerRadius: 12, padding: 0), 0)
  }

  func testOuterCornerManualWinsAndIsClamped() {
    XCTAssertEqual(AnnotateOuterCorner.resolved(manual: 10, innerRadius: 12, padding: 60), 10)
    XCTAssertEqual(AnnotateOuterCorner.resolved(manual: 500, innerRadius: 0, padding: 0), AnnotateOuterCorner.maximum)
    XCTAssertEqual(AnnotateOuterCorner.resolved(manual: nil, innerRadius: 40, padding: 300), AnnotateOuterCorner.maximum)
  }

  // MARK: - Beautify style

  func testDefaultPayloadWhenNothingRemembered() {
    let payload = AnnotateBeautifyStyle.payload(for: CGSize(width: 1000, height: 600), defaults: defaults)
    XCTAssertEqual(payload.backgroundStyle, CodableBackgroundStyle(from: .gradient(.auto)))
    XCTAssertEqual(payload.padding, 60)
    XCTAssertEqual(payload.cornerRadius, 10)
    XCTAssertEqual(payload.shadowIntensity, AnnotateBeautifyStyle.defaultShadow)
    XCTAssertTrue(payload.autoBalance)
    XCTAssertNil(payload.outerCornerRadius)
  }

  func testRememberedStyleScalesWithImageSize() {
    let payload = AnnotateCanvasPresetPayload(
      backgroundStyle: CodableBackgroundStyle(from: .solidColor(.white))!,
      padding: 80,
      shadowIntensity: 0.5,
      cornerRadius: 16,
      outerCornerRadius: 40
    )
    AnnotateBeautifyStyle.remember(payload, imageSize: CGSize(width: 2000, height: 1000), defaults: defaults)

    let scaled = AnnotateBeautifyStyle.payload(for: CGSize(width: 1000, height: 500), defaults: defaults)
    XCTAssertEqual(scaled.backgroundStyle, payload.backgroundStyle)
    XCTAssertEqual(scaled.padding, 40)
    XCTAssertEqual(scaled.cornerRadius, 8)
    XCTAssertEqual(scaled.outerCornerRadius, 20)
    XCTAssertEqual(scaled.shadowIntensity, 0.5)
  }

  func testRememberIgnoresNoBackdrop() {
    let none = AnnotateCanvasPresetPayload(
      backgroundStyle: CodableBackgroundStyle(from: .none)!,
      padding: 0,
      shadowIntensity: 0,
      cornerRadius: 0
    )
    AnnotateBeautifyStyle.remember(none, imageSize: CGSize(width: 100, height: 100), defaults: defaults)
    XCTAssertNil(AnnotateBeautifyStyle.remembered(defaults: defaults))
  }

  // MARK: - Preset compatibility

  func testLegacyPresetDecodesAsAutomaticOuterCorner() throws {
    let modern = AnnotateCanvasPresetPayload(
      backgroundStyle: CodableBackgroundStyle(from: .gradient(.auto))!,
      padding: 40,
      shadowIntensity: 0.3,
      cornerRadius: 12
    )
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(modern)) as? [String: Any])
    XCTAssertNil(json["outerCornerRadius"])
    json.removeValue(forKey: "outerCornerRadius")
    let decoded = try JSONDecoder().decode(
      AnnotateCanvasPresetPayload.self,
      from: JSONSerialization.data(withJSONObject: json)
    )
    XCTAssertNil(decoded.outerCornerRadius)

    var manual = modern
    manual.outerCornerRadius = 24
    let roundTrip = try JSONDecoder().decode(AnnotateCanvasPresetPayload.self, from: JSONEncoder().encode(manual))
    XCTAssertEqual(roundTrip.outerCornerRadius, 24)
    XCTAssertFalse(manual.approximatelyEquals(modern))
  }

  // MARK: - Rendering

  func testRenderedBackdropHasTransparentCornersAndJPEGFillsThemWhite() throws {
    let source = NSImage(size: NSSize(width: 200, height: 120), flipped: false) { rect in
      NSColor.systemBlue.setFill()
      rect.fill()
      return true
    }
    let effects = AnnotationCanvasEffects(
      backgroundStyle: .solidColor(.black),
      padding: 40,
      autoBalance: false,
      shadowIntensity: 0,
      cornerRadius: 8
    )
    let rendered = try XCTUnwrap(AnnotateExporter.renderCanvasEffects(sourceImage: source, effects: effects))
    let pngData = try XCTUnwrap(AnnotateExporter.imageData(from: rendered, for: "png"))
    let png = try XCTUnwrap(NSBitmapImageRep(data: pngData))
    XCTAssertEqual(png.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0, accuracy: 0.01)
    let center = try XCTUnwrap(png.colorAt(x: png.pixelsWide / 2, y: 8))
    XCTAssertEqual(center.alphaComponent, 1, accuracy: 0.01)

    // Straight RGBA bytes at (0, 0) must stay transparent (alpha == 0) without forcing a white bKGD chunk.
    let sourceRef = try XCTUnwrap(CGImageSourceCreateWithData(pngData as CFData, nil))
    let decodedCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(sourceRef, 0, nil))
    let rawBytes = try XCTUnwrap(decodedCG.dataProvider?.data as Data?)
    XCTAssertEqual(Array(rawBytes.prefix(4)), [255, 255, 255, 0])
    XCTAssertNil(pngData.range(of: Data("bKGD".utf8)))

    let jpeg = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(AnnotateExporter.imageData(from: rendered, for: "jpg"))))
    let corner = try XCTUnwrap(jpeg.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
    XCTAssertGreaterThan(corner.redComponent, 0.9)
    XCTAssertGreaterThan(corner.greenComponent, 0.9)
  }

  // MARK: - Quick Access

  func testBeautifyHasADefaultShortcutAndCornerPlacement() {
    XCTAssertNotNil(QuickAccessActionShortcutStore.defaultShortcuts[.beautify])
    XCTAssertEqual(QuickAccessActionKind.beautify.displayStyle, .corner)
    XCTAssertEqual(QuickAccessActionSlot.defaultAssignments[.bottomTrailing], .beautify)
  }

  // MARK: - Sidebar Style Strip & Presets

  func testSidebarStyleStateHelpers() {
    let suite = "AnnotateBeautifyStyleTests.Sidebar.\(UUID().uuidString)"
    let isolatedDefaults = UserDefaults(suiteName: suite)!
    defer { isolatedDefaults.removePersistentDomain(forName: suite) }

    let presetStore = AnnotateCanvasPresetStore(defaults: isolatedDefaults)
    let state = AnnotateState(
      defaults: isolatedDefaults,
      canvasPresetStore: presetStore,
      appliesDefaultCanvasPresetOnNewImages: false
    )
    Self.retainedStates.append(state)
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    XCTAssertFalse(state.showsSavePresetHint)

    state.selectBackground(.solidColor(.blue))
    XCTAssertTrue(state.showsSavePresetHint)

    XCTAssertEqual(state.saveCurrentCanvasAsPreset(name: "Blue Card"), .success)
    XCTAssertEqual(state.canvasPresets.count, 1)
    XCTAssertFalse(state.showsSavePresetHint)

    let presetId = state.canvasPresets[0].id
    XCTAssertTrue(state.renameCanvasPreset(id: presetId, name: "Ocean Card"))
    XCTAssertEqual(state.canvasPresets[0].name, "Ocean Card")

    state.padding = 90
    XCTAssertTrue(state.showsSavePresetHint)
  }

  // MARK: - Backdrop memory from padding slider & solid/inset memory

  func testPaddingSliderFromNoneUsesRememberedBackdropInsteadOfWhite() {
    let customBlue = Color(nsColor: NSColor(srgbRed: 0.14, green: 0.32, blue: 0.58, alpha: 1))
    let remembered = AnnotateCanvasPresetPayload(
      backgroundStyle: CodableBackgroundStyle(from: .solidColor(customBlue))!,
      padding: 48,
      shadowIntensity: 0.45,
      cornerRadius: 14
    )
    AnnotateBeautifyStyle.remember(remembered, imageSize: CGSize(width: 800, height: 600), defaults: defaults)

    let state = AnnotateState(
      defaults: defaults,
      canvasPresetStore: AnnotateCanvasPresetStore(defaults: defaults),
      appliesDefaultCanvasPresetOnNewImages: false
    )
    Self.retainedStates.append(state)
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))
    XCTAssertEqual(state.backgroundStyle, .none)

    state.activateBackdropFromPaddingSlider(72)

    XCTAssertEqual(state.padding, 72)
    XCTAssertEqual(state.backgroundStyle, CodableBackgroundStyle(from: .solidColor(customBlue))!.toBackgroundStyle())
  }

  func testPaddingSliderWithNoHistoryFallsBackToAutoGradientNotWhite() {
    let state = AnnotateState(
      defaults: defaults,
      canvasPresetStore: AnnotateCanvasPresetStore(defaults: defaults),
      appliesDefaultCanvasPresetOnNewImages: false
    )
    Self.retainedStates.append(state)
    state.sourceImage = NSImage(size: CGSize(width: 800, height: 600))

    state.activateBackdropFromPaddingSlider(56)

    XCTAssertEqual(state.padding, 56)
    XCTAssertEqual(state.backgroundStyle, .gradient(.auto))
  }

  func testSolidColorAndInsetColorPersistAcrossSessions() {
    let customTeal = Color(nsColor: NSColor(srgbRed: 0.08, green: 0.48, blue: 0.52, alpha: 1))
    let customInset = RGBAColor(red: 0.15, green: 0.2, blue: 0.28, alpha: 1)

    let first = AnnotateState(
      defaults: defaults,
      canvasPresetStore: AnnotateCanvasPresetStore(defaults: defaults),
      appliesDefaultCanvasPresetOnNewImages: false
    )
    Self.retainedStates.append(first)
    first.sourceImage = NSImage(size: CGSize(width: 600, height: 400))
    first.selectBackground(.solidColor(customTeal))
    first.insetColor = customInset

    let loadedSolid = AnnotateBeautifyStyle.rememberedSolidColor(defaults: defaults)
    XCTAssertEqual(loadedSolid.flatMap(RGBAColor.init(color:)), RGBAColor(color: customTeal))
    XCTAssertEqual(AnnotateBeautifyStyle.rememberedInsetColor(defaults: defaults), customInset)
  }
}
