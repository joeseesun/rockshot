//
//  CaptureModeAndFreezeTests.swift
//  RockshotTests
//
//  Tests for WYSIWYG retained-popover compositing, Space/F capture-mode keys,
//  bottom-center mode pill hit-testing/interactions, and freeze_area default.
//

import AppKit
import Carbon.HIToolbox
import CoreGraphics
@testable import Rockshot
import XCTest

final class CaptureModeAndFreezeTests: XCTestCase {
  override func tearDown() {
    AreaSelectionController.shared.cancelSelection()
    super.tearDown()
  }

  // MARK: - Live-mode retained menu-bar popover compositing

  func testCompositingRetainedPopovers_paintsDisappearedPopoverIntoExactRetinaRect() throws {
    let displayID: CGDirectDisplayID = 77
    let screenFrame = CGRect(x: 0, y: 0, width: 200, height: 100)
    // 2x Retina backing: 400 x 200 pixels, filled with solid blue (0, 0, 255).
    let baseImage = makeSolidImage(width: 400, height: 200, r: 0, g: 0, b: 255)
    let snapshot = FrozenDisplaySnapshot(
      displayID: displayID,
      screenFrame: screenFrame,
      scaleFactor: 2,
      colorSpaceName: nil,
      image: baseImage
    )

    // Popover sits at top-right in AppKit coordinates: x=[120, 180], y=[40, 90] (height 50).
    let popoverFrame = CGRect(x: 120, y: 40, width: 60, height: 50)
    let popoverImage = makeSolidImage(width: 120, height: 100, r: 255, g: 0, b: 0)
    let popover = ImmediateMenuBarPopoverCapture(
      target: WindowCaptureTarget(
        windowID: 9001,
        frame: popoverFrame,
        displayID: displayID,
        title: "Calendar",
        bundleIdentifier: "com.example.calendar",
        ownerPID: 101,
        kind: .menuBarPopover
      ),
      image: popoverImage,
      scaleFactor: 2
    )

    let composited = FrozenAreaCaptureSession.compositingRetainedPopovers(
      into: [snapshot],
      popovers: [popover],
      visibleWindowIDs: [] // Popover closed before mouse-up.
    )

    let output = try XCTUnwrap(composited.first?.image)
    XCTAssertEqual(output.width, 400)
    XCTAssertEqual(output.height, 200)

    // Inside popover: AppKit x=150 -> pixel x=300; AppKit y=65 (from bottom) -> top-down y=(100-65)*2=70.
    let inside = rgba(in: output, x: 300, y: 70)
    XCTAssertGreaterThan(inside.r, 240)
    XCTAssertLessThan(inside.b, 15)

    // Outside popover: AppKit x=20 -> pixel x=40; top-down y=160.
    let outside = rgba(in: output, x: 40, y: 160)
    XCTAssertLessThan(outside.r, 15)
    XCTAssertGreaterThan(outside.b, 240)
  }

  func testCompositingRetainedPopovers_skipsPopoversStillOnScreen() throws {
    let displayID: CGDirectDisplayID = 77
    let snapshot = FrozenDisplaySnapshot(
      displayID: displayID,
      screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
      scaleFactor: 1,
      colorSpaceName: nil,
      image: makeSolidImage(width: 100, height: 100, r: 0, g: 0, b: 255)
    )
    let popover = ImmediateMenuBarPopoverCapture(
      target: WindowCaptureTarget(
        windowID: 9002,
        frame: CGRect(x: 10, y: 10, width: 40, height: 40),
        displayID: displayID,
        title: nil,
        bundleIdentifier: "com.example.calendar",
        ownerPID: 101,
        kind: .menuBarPopover
      ),
      image: makeSolidImage(width: 40, height: 40, r: 255, g: 0, b: 0),
      scaleFactor: 1
    )

    let composited = FrozenAreaCaptureSession.compositingRetainedPopovers(
      into: [snapshot],
      popovers: [popover],
      visibleWindowIDs: [9002]
    )

    let output = try XCTUnwrap(composited.first?.image)
    let pixel = rgba(in: output, x: 25, y: 75)
    XCTAssertGreaterThan(pixel.b, 240)
    XCTAssertLessThan(pixel.r, 15)
  }

  func testCompositingRetainedPopovers_preservesFrontToBackZOrder() throws {
    let displayID: CGDirectDisplayID = 77
    let snapshot = FrozenDisplaySnapshot(
      displayID: displayID,
      screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
      scaleFactor: 1,
      colorSpaceName: nil,
      image: makeSolidImage(width: 100, height: 100, r: 0, g: 0, b: 0)
    )
    let frame = CGRect(x: 20, y: 20, width: 40, height: 40)
    let frontGreen = ImmediateMenuBarPopoverCapture(
      target: WindowCaptureTarget(
        windowID: 10, frame: frame, displayID: displayID,
        title: nil, bundleIdentifier: "com.example.front", ownerPID: 1, kind: .menuBarPopover
      ),
      image: makeSolidImage(width: 40, height: 40, r: 0, g: 255, b: 0),
      scaleFactor: 1
    )
    let backRed = ImmediateMenuBarPopoverCapture(
      target: WindowCaptureTarget(
        windowID: 11, frame: frame, displayID: displayID,
        title: nil, bundleIdentifier: "com.example.back", ownerPID: 2, kind: .menuBarPopover
      ),
      image: makeSolidImage(width: 40, height: 40, r: 255, g: 0, b: 0),
      scaleFactor: 1
    )

    let composited = FrozenAreaCaptureSession.compositingRetainedPopovers(
      into: [snapshot],
      popovers: [frontGreen, backRed],
      visibleWindowIDs: []
    )
    let output = try XCTUnwrap(composited.first?.image)
    let center = rgba(in: output, x: 40, y: 60)
    XCTAssertGreaterThan(center.g, 240)
    XCTAssertLessThan(center.r, 15)
  }

  // MARK: - Mode pill shortcut badge & hit-testing

  func testModePillShortcutDisplay_resolvesSingleKeyAndFallsBackToSpace() {
    let defaultA = CaptureOverlayShortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: 0)
    XCTAssertEqual(CaptureModePillShortcutDisplay.windowBadge(for: defaultA), "A")

    let customW = CaptureOverlayShortcut(keyCode: UInt32(kVK_ANSI_W), modifiers: 0)
    XCTAssertEqual(CaptureModePillShortcutDisplay.windowBadge(for: customW), "W")

    let independentChord = CaptureOverlayShortcut(
      keyCode: UInt32(kVK_ANSI_A),
      modifiers: UInt32(cmdKey | shiftKey)
    )
    XCTAssertEqual(CaptureModePillShortcutDisplay.windowBadge(for: independentChord), "Space")
    XCTAssertEqual(CaptureModePillShortcutDisplay.windowBadge(for: nil), "Space")
  }

  func testModePillState_hitTestsReportedSegmentsAndProportionalFallback() {
    let state = CaptureModePillState()
    state.allowsWindowMode = true
    state.showsFreezeToggle = true
    let pillFrame = CGRect(x: 100, y: 20, width: 240, height: 32)

    // Proportional fallback before SwiftUI reports segmentFrames.
    XCTAssertEqual(state.action(atLocalPoint: CGPoint(x: 120, y: 36), pillFrame: pillFrame), .region)
    XCTAssertEqual(state.action(atLocalPoint: CGPoint(x: 220, y: 36), pillFrame: pillFrame), .window)
    XCTAssertEqual(state.action(atLocalPoint: CGPoint(x: 310, y: 36), pillFrame: pillFrame), .toggleFreeze)
    XCTAssertNil(state.action(atLocalPoint: CGPoint(x: 50, y: 36), pillFrame: pillFrame))

    // Exact SwiftUI top-left segmentFrames.
    state.segmentFrames = [
      .region: CGRect(x: 4, y: 4, width: 64, height: 24),
      .window: CGRect(x: 72, y: 4, width: 78, height: 24),
      .toggleFreeze: CGRect(x: 160, y: 4, width: 76, height: 24),
    ]
    XCTAssertEqual(state.action(atLocalPoint: CGPoint(x: 130, y: 36), pillFrame: pillFrame), .region)
    XCTAssertEqual(state.action(atLocalPoint: CGPoint(x: 200, y: 36), pillFrame: pillFrame), .window)
    XCTAssertEqual(state.action(atLocalPoint: CGPoint(x: 290, y: 36), pillFrame: pillFrame), .toggleFreeze)
  }

  // MARK: - Keyboard Space / F / Mode Pill controller transitions

  func testSpaceAndFKeys_toggleWindowAndFreezeModesInScreenshotSession() throws {
    try skipIfRunningInCI(
      "Presents real overlay windows via the shared AreaSelectionController, which is flaky on headless CI runners"
    )
    guard !NSScreen.screens.isEmpty else {
      throw XCTSkip("no screens (headless host)")
    }

    var freezeToggleRequests: [Bool] = []
    let controller = AreaSelectionController.shared
    controller.startSelection(
      mode: .screenshot,
      backdrops: [:],
      applicationConfiguration: AreaSelectionApplicationConfiguration(
        prefetchedContentTask: nil,
        excludeOwnApplication: true
      ),
      initialInteractionMode: .manualRegion,
      isFrozen: true,
      onFreezeToggleRequested: { wantsFrozen in
        freezeToggleRequests.append(wantsFrozen)
        controller.setFrozenMode(wantsFrozen, backdrops: [:], refreshWindowSnapshot: false)
      }
    ) { _ in }

    XCTAssertEqual(controller.testInteractionMode, .manualRegion)
    XCTAssertTrue(controller.testIsSessionFrozen)

    // Pre-drag Space switches to window mode and back to manual region.
    let spaceEvent = try makeKeyEvent(keyCode: UInt16(kVK_Space), characters: " ")
    XCTAssertTrue(controller.testHandleSessionKeyEvent(spaceEvent))
    XCTAssertEqual(controller.testInteractionMode, .applicationWindow)
    XCTAssertTrue(controller.testHandleSessionKeyEvent(spaceEvent))
    XCTAssertEqual(controller.testInteractionMode, .manualRegion)

    // F toggles freeze -> live -> freeze.
    let fEvent = try makeKeyEvent(keyCode: UInt16(kVK_ANSI_F), characters: "f")
    XCTAssertTrue(controller.testHandleSessionKeyEvent(fEvent))
    XCTAssertEqual(freezeToggleRequests, [false])
    XCTAssertFalse(controller.testIsSessionFrozen)

    XCTAssertTrue(controller.testHandleSessionKeyEvent(fEvent))
    XCTAssertEqual(freezeToggleRequests, [false, true])
    XCTAssertTrue(controller.testIsSessionFrozen)

    // Pill actions switch mode and toggle freeze directly.
    controller.testHandleModePillAction(.window)
    XCTAssertEqual(controller.testInteractionMode, .applicationWindow)
    controller.testHandleModePillAction(.region)
    XCTAssertEqual(controller.testInteractionMode, .manualRegion)
    controller.testHandleModePillAction(.toggleFreeze)
    XCTAssertEqual(freezeToggleRequests, [false, true, false])
  }

  // MARK: - Default freeze_area preference

  func testConfigurationExporter_defaultsFreezeAreaToTrue() {
    let suiteName = "CaptureModeAndFreezeTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let toml = RockshotConfigurationExporter.exportTOML(defaults: defaults)
    XCTAssertTrue(toml.contains("freeze_area = true"), "Default freeze_area should export as true")
  }

  // MARK: - Helpers

  private func makeKeyEvent(
    keyCode: UInt16,
    characters: String,
    modifiers: NSEvent.ModifierFlags = []
  ) throws -> NSEvent {
    try XCTUnwrap(
      NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
      )
    )
  }

  private func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
  }

  private func rgba(in image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
      data: &pixel,
      width: 1,
      height: 1,
      bitsPerComponent: 8,
      bytesPerRow: 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    return (pixel[0], pixel[1], pixel[2], pixel[3])
  }
}
