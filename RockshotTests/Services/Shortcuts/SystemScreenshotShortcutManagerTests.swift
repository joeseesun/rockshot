//
//  SystemScreenshotShortcutManagerTests.swift
//  RockshotTests
//
//  Behavioral tests for macOS system screenshot shortcut conflict detection,
//  one-click takeover, fallback behavior, and restoration without mutating host settings.
//

import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Rockshot

@MainActor
final class SystemScreenshotShortcutManagerTests: XCTestCase {

  private final class FakeSystemHotkeyStore: @unchecked Sendable {
    var available: Bool = true
    var liveEnabled: [Int: Bool]? = [28: true, 29: true, 30: true, 31: true, 184: true]
    var plistEntries: [Int: SystemScreenshotShortcutManager.RawPlistEntry]? = [:]
    var setEnabledResults: Bool = true
    var setEnabledCalls: [(enabled: Bool, ids: [Int])] = []

    func makeBackend() -> SystemScreenshotShortcutManager.Backend {
      SystemScreenshotShortcutManager.Backend(
        isAvailable: { self.available },
        isLiveEnabled: { id in self.liveEnabled?[id] },
        setEnabled: { enabled, ids in
          self.setEnabledCalls.append((enabled, ids))
          guard self.setEnabledResults else { return false }
          if var current = self.liveEnabled {
            for id in ids {
              current[id] = enabled
            }
            self.liveEnabled = current
          }
          if var entries = self.plistEntries {
            for id in ids {
              let existing = entries[id]
              entries[id] = .init(
                enabled: enabled,
                keyCode: existing?.keyCode,
                systemFlags: existing?.systemFlags
              )
            }
            self.plistEntries = entries
          }
          return true
        },
        readPlistEntries: { self.plistEntries }
      )
    }
  }

  private var defaultsSuiteName: String!
  private var defaults: UserDefaults!

  override func setUp() {
    super.setUp()
    defaultsSuiteName = "ai.qiaomu.rockshot.tests.system-shortcuts.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: defaultsSuiteName)!
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: defaultsSuiteName)
    defaults = nil
    defaultsSuiteName = nil
    super.tearDown()
  }

  private func makeManager(
    store: FakeSystemHotkeyStore,
    shortcuts: [GlobalShortcutKind: ShortcutConfig] = [
      .fullscreen: .defaultFullscreen,
      .area: .defaultArea,
      .recording: .defaultRecording,
    ],
    disabledKinds: Set<GlobalShortcutKind> = []
  ) -> SystemScreenshotShortcutManager {
    SystemScreenshotShortcutManager(
      backend: store.makeBackend(),
      userDefaults: defaults,
      shortcutProvider: { shortcuts[$0] },
      shortcutEnabledProvider: { !disabledKinds.contains($0) }
    )
  }

  // MARK: - Missing Plist Entries & Live WindowServer Truth

  func testFreshMacMissingPlistEntriesStillDetectsAndTakesOverConflictsInOneBatch() async {
    let store = FakeSystemHotkeyStore()
    // Simulate a fresh macOS account where AppleSymbolicHotKeys has never been written for 28/30/184.
    store.plistEntries = [:]
    store.liveEnabled = [28: true, 29: true, 30: true, 31: true, 184: true]

    let manager = makeManager(store: store)

    XCTAssertTrue(manager.hasConflictingSystemShortcuts())
    let asyncConflict = await manager.checkHasConflictingSystemShortcuts()
    XCTAssertTrue(asyncConflict)
    XCTAssertEqual(
      manager.currentConflicts(),
      .init(fullscreen: true, area: true, recording: true)
    )

    let resolved = manager.takeOverConflictingSystemShortcuts()
    XCTAssertTrue(resolved)
    XCTAssertEqual(store.setEnabledCalls.count, 1, "Takeover must disable all conflicting IDs in one batch")
    XCTAssertEqual(store.setEnabledCalls.first?.enabled, false)
    XCTAssertEqual(store.setEnabledCalls.first?.ids, [28, 30, 184])
    XCTAssertFalse(manager.hasConflictingSystemShortcuts())
    XCTAssertEqual(
      manager.currentConflicts(),
      .init(fullscreen: false, area: false, recording: false)
    )
    XCTAssertTrue(manager.hasTakenOver)
  }

  func testNilPlistStillDetectsAndTakesOverWhenLiveCGSIsAvailable() {
    let store = FakeSystemHotkeyStore()
    store.plistEntries = nil
    store.liveEnabled = [28: false, 29: false, 30: true, 31: false, 184: false]

    let manager = makeManager(store: store)

    XCTAssertEqual(
      manager.currentConflicts(),
      .init(fullscreen: false, area: true, recording: false)
    )
    XCTAssertTrue(manager.takeOverConflictingSystemShortcuts())
    XCTAssertEqual(store.setEnabledCalls.count, 1)
    XCTAssertEqual(store.setEnabledCalls.first?.ids, [30])
    XCTAssertFalse(manager.hasConflictingSystemShortcuts())
  }

  func testLiveWindowServerDisabledOverridesStalePlistEnabled() {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: false, 29: false, 30: false, 31: false, 184: false]
    store.plistEntries = [
      28: .init(enabled: true),
      30: .init(enabled: true),
      184: .init(enabled: true),
    ]

    let manager = makeManager(store: store)

    XCTAssertFalse(manager.hasConflictingSystemShortcuts())
    XCTAssertEqual(
      manager.currentConflicts(),
      .init(fullscreen: false, area: false, recording: false)
    )
  }

  func testCustomSystemKeyBindingUsesPlistBindingWithLiveEnabledState() {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: false, 29: false, 30: true, 31: false, 184: false]
    let optionCommand4Flags = UInt64(NSEvent.ModifierFlags.option.rawValue | NSEvent.ModifierFlags.command.rawValue)
    store.plistEntries = [
      30: .init(enabled: true, keyCode: kVK_ANSI_4, systemFlags: optionCommand4Flags),
    ]

    let defaultManager = makeManager(store: store)
    XCTAssertFalse(
      defaultManager.hasConflictingSystemShortcuts(),
      "Rebound system ⌥⌘4 must not collide with Rockshot's default ⇧⌘4"
    )

    let collidingShortcut = ShortcutConfig(
      keyCode: UInt32(kVK_ANSI_4),
      modifiers: UInt32(optionKey | cmdKey)
    )
    let collidingManager = makeManager(store: store, shortcuts: [.area: collidingShortcut])
    XCTAssertTrue(collidingManager.hasConflictingSystemShortcuts())
    XCTAssertTrue(collidingManager.takeOverConflictingSystemShortcuts())
    XCTAssertEqual(store.setEnabledCalls.first?.ids, [30])
  }

  // MARK: - Fallback & Failure Handling

  func testFallbackToPlistWhenLiveCGSUnavailable() {
    let store = FakeSystemHotkeyStore()
    store.available = false
    store.liveEnabled = nil
    // Missing 30 defaults to enabled on macOS 13+; explicit enabled=false on 28 and 184 stays disabled.
    store.plistEntries = [
      28: .init(enabled: false),
      29: .init(enabled: false),
      31: .init(enabled: false),
      184: .init(enabled: false),
    ]

    let manager = makeManager(store: store)
    XCTAssertFalse(manager.canTakeOver)
    XCTAssertEqual(
      manager.currentConflicts(),
      .init(fullscreen: false, area: true, recording: false)
    )
  }

  func testBothLiveCGSAndPlistUnavailableAssumesNoConflict() {
    let store = FakeSystemHotkeyStore()
    store.available = false
    store.liveEnabled = nil
    store.plistEntries = nil

    let manager = makeManager(store: store)
    XCTAssertFalse(manager.hasConflictingSystemShortcuts())
    XCTAssertEqual(
      manager.currentConflicts(),
      .init(fullscreen: false, area: false, recording: false)
    )
  }

  func testFailedTakeoverReturnsFalseAndDoesNotRecordTakenOverIDs() {
    let store = FakeSystemHotkeyStore()
    store.setEnabledResults = false
    let manager = makeManager(store: store)

    XCTAssertFalse(manager.takeOverConflictingSystemShortcuts())
    XCTAssertFalse(manager.hasTakenOver)
    XCTAssertTrue(manager.hasConflictingSystemShortcuts())
  }

  func testRestoreSystemShortcutsReEnablesOnlyTakenOverIDs() {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: true, 29: false, 30: true, 31: false, 184: false]
    let manager = makeManager(store: store)

    XCTAssertTrue(manager.takeOverConflictingSystemShortcuts())
    XCTAssertEqual(store.setEnabledCalls.last?.ids, [28, 30])
    XCTAssertTrue(manager.hasTakenOver)

    manager.restoreSystemShortcuts()
    XCTAssertEqual(store.setEnabledCalls.count, 2)
    XCTAssertEqual(store.setEnabledCalls.last?.enabled, true)
    XCTAssertEqual(store.setEnabledCalls.last?.ids, [28, 30])
    XCTAssertFalse(manager.hasTakenOver)
    XCTAssertEqual(store.liveEnabled?[28], true)
    XCTAssertEqual(store.liveEnabled?[30], true)
    XCTAssertEqual(store.liveEnabled?[184], false)
  }
}
