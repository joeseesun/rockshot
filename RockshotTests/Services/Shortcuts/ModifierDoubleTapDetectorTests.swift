//
//  ModifierDoubleTapDetectorTests.swift
//  RockshotTests
//

import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Rockshot

final class ModifierDoubleTapDetectorTests: XCTestCase {
  func testAllFourModifiersTriggerOnCleanDoubleTap() {
    let cases: [(NSEvent.ModifierFlags, UInt32, String)] = [
      (.command, UInt32(cmdKey), "⌘⌘"),
      (.option, UInt32(optionKey), "⌥⌥"),
      (.control, UInt32(controlKey), "⌃⌃"),
      (.shift, UInt32(shiftKey), "⇧⇧"),
    ]

    for (flag, carbon, expectedDisplay) in cases {
      var detector = ModifierDoubleTapDetector(maxTapDuration: 0.25, maxIntervalBetweenTaps: 0.35)
      XCTAssertNil(detector.process(.flagsChanged(flag, timestamp: 1.0)))
      XCTAssertNil(detector.process(.flagsChanged([], timestamp: 1.1)))
      XCTAssertNil(detector.process(.flagsChanged(flag, timestamp: 1.25)))
      XCTAssertEqual(detector.process(.flagsChanged([], timestamp: 1.35)), flag)

      let config = ShortcutConfig.modifierDoubleTap(carbon)
      XCTAssertTrue(config.isModifierDoubleTap)
      XCTAssertEqual(config.displayString, expectedDisplay)
      XCTAssertEqual(config.displayParts.count, 2)
    }
  }

  func testOtherInputBetweenTapsCancelsTrigger() {
    var detector = ModifierDoubleTapDetector()
    _ = detector.process(.flagsChanged(.command, timestamp: 1.0))
    _ = detector.process(.flagsChanged([], timestamp: 1.08))
    _ = detector.process(.otherInput(timestamp: 1.15))
    _ = detector.process(.flagsChanged(.command, timestamp: 1.20))
    XCTAssertNil(detector.process(.flagsChanged([], timestamp: 1.28)))
  }

  func testLongHoldAndTimeoutDoNotTrigger() {
    var longHold = ModifierDoubleTapDetector(maxTapDuration: 0.25, maxIntervalBetweenTaps: 0.35)
    _ = longHold.process(.flagsChanged(.option, timestamp: 1.0))
    _ = longHold.process(.flagsChanged([], timestamp: 1.40))
    _ = longHold.process(.flagsChanged(.option, timestamp: 1.50))
    XCTAssertNil(longHold.process(.flagsChanged([], timestamp: 1.58)))

    var slowGap = ModifierDoubleTapDetector(maxTapDuration: 0.25, maxIntervalBetweenTaps: 0.35)
    _ = slowGap.process(.flagsChanged(.option, timestamp: 1.0))
    _ = slowGap.process(.flagsChanged([], timestamp: 1.10))
    _ = slowGap.process(.flagsChanged(.option, timestamp: 1.60))
    XCTAssertNil(slowGap.process(.flagsChanged([], timestamp: 1.70)))
  }

  func testCombinedModifiersDoNotTrigger() {
    var detector = ModifierDoubleTapDetector()
    _ = detector.process(.flagsChanged([.command, .shift], timestamp: 1.0))
    _ = detector.process(.flagsChanged([], timestamp: 1.1))
    _ = detector.process(.flagsChanged([.command, .shift], timestamp: 1.2))
    XCTAssertNil(detector.process(.flagsChanged([], timestamp: 1.3)))
  }

  func testShortcutConfigCodableAndTOMLCodecRoundTrip() throws {
    let original = ShortcutConfig.modifierDoubleTap(UInt32(optionKey))
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(ShortcutConfig.self, from: data)
    XCTAssertEqual(decoded, original)
    XCTAssertTrue(decoded.isModifierDoubleTap)

    let key = RockshotConfigurationShortcutCodec.exportKey(original)
    let modifiers = RockshotConfigurationShortcutCodec.exportModifiers(original)
    XCTAssertEqual(key, "DOUBLE_TAP")
    XCTAssertEqual(modifiers, ["option"])

    let fromTOML = RockshotConfigurationShortcutCodec.shortcut(key: key, modifiers: modifiers, requireModifier: true)
    XCTAssertEqual(fromTOML, original)
  }
}
