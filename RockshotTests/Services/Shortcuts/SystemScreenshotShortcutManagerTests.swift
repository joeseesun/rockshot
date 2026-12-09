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
    var readPlistCalls: Int = 0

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
        readPlistEntries: {
          self.readPlistCalls += 1
          return self.plistEntries
        }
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

  // MARK: - Live Conflict Fast Path & Action Mapping

  func testActiveConflictFastPathSkipsPlistReadWhenAllSystemHotkeysDisabled() {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: false, 29: false, 30: false, 31: false, 184: false]
    let manager = makeManager(store: store)

    XCTAssertNil(manager.activeConflict(for: .captureArea))
    XCTAssertEqual(
      store.readPlistCalls,
      0,
      "All-disabled fast path must skip cfprefsd plist reads"
    )

    store.liveEnabled?[30] = true
    let conflict = manager.activeConflict(for: .captureArea)
    XCTAssertEqual(conflict?.shortcut, .defaultArea)
    XCTAssertEqual(conflict?.hotkeyIDs, [30])
    XCTAssertEqual(store.readPlistCalls, 1)
  }

  func testActiveConflictForActionDetectsAreaAndCustomBoundActions() {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: false, 29: false, 30: true, 31: false, 184: false]

    let manager = makeManager(
      store: store,
      shortcuts: [
        .fullscreen: .defaultFullscreen,
        .area: .defaultArea,
        .ocr: .defaultArea,
        .recording: .defaultRecording,
      ]
    )

    let areaConflict = manager.activeConflict(for: .captureArea)
    XCTAssertEqual(areaConflict?.shortcut, .defaultArea)
    XCTAssertEqual(areaConflict?.hotkeyIDs, [30])
    XCTAssertEqual(areaConflict?.displayNames, [L10n.SystemShortcuts.macOSCaptureArea])

    let customOCRConflict = manager.activeConflict(for: .captureOCR)
    XCTAssertEqual(customOCRConflict?.shortcut, .defaultArea)
    XCTAssertEqual(customOCRConflict?.hotkeyIDs, [30])

    XCTAssertNil(manager.activeConflict(for: .captureFullscreen))
    XCTAssertNil(manager.activeConflict(for: .recordVideo))
    XCTAssertNil(manager.activeConflict(for: .runAutomation(UUID())))

    let disabledAreaManager = makeManager(
      store: store,
      shortcuts: [.area: .defaultArea],
      disabledKinds: [.area]
    )
    XCTAssertNil(disabledAreaManager.activeConflict(for: .captureArea))
  }

  // MARK: - Runtime Conflict Guard & Startup Check

  private struct RecordedToast {
    let message: String
    let style: AppToastStyle
    let duration: TimeInterval
    let actionTitle: String?
    let action: (@MainActor () -> Void)?
  }

  func testConflictGuardBlocksAndOneClickTakeOverDisablesAllConflictsInOneBatch() {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: true, 29: false, 30: true, 31: false, 184: true]
    let manager = makeManager(
      store: store,
      shortcuts: [
        .fullscreen: .defaultFullscreen,
        .ocr: .defaultArea,
        .recording: .defaultRecording,
      ]
    )

    var toasts: [RecordedToast] = []
    var openSettingsCalls = 0
    let guardService = SystemScreenshotConflictGuard(
      manager: manager,
      showToast: { message, style, duration, actionTitle, action in
        toasts.append(RecordedToast(
          message: message,
          style: style,
          duration: duration,
          actionTitle: actionTitle,
          action: action
        ))
      },
      openSettings: { openSettingsCalls += 1 },
      startupDelayNanoseconds: 0
    )

    XCTAssertTrue(guardService.blockIfConflicting(action: .captureOCR))
    XCTAssertEqual(toasts.count, 1)
    XCTAssertEqual(toasts[0].style, .warning)
    XCTAssertEqual(toasts[0].duration, 10.0)
    XCTAssertEqual(toasts[0].actionTitle, L10n.SystemShortcuts.takeOverAction)
    XCTAssertTrue(toasts[0].message.contains(ShortcutConfig.defaultArea.displayString))

    toasts[0].action?()

    XCTAssertEqual(store.setEnabledCalls.count, 1)
    XCTAssertEqual(store.setEnabledCalls.first?.enabled, false)
    XCTAssertEqual(store.setEnabledCalls.first?.ids, [28, 30, 184])
    XCTAssertEqual(openSettingsCalls, 0)
    XCTAssertEqual(toasts.count, 2)
    XCTAssertEqual(toasts[1].style, .success)
    XCTAssertEqual(toasts[1].duration, 3.0)
    XCTAssertNil(toasts[1].actionTitle)
    XCTAssertTrue(toasts[1].message.contains(ShortcutConfig.defaultArea.displayString))
    XCTAssertFalse(guardService.blockIfConflicting(action: .captureOCR))
  }

  func testConflictGuardFallsBackToOpenSettingsWhenTakeOverUnavailable() {
    let store = FakeSystemHotkeyStore()
    store.available = false
    store.liveEnabled = nil
    store.plistEntries = [
      28: .init(enabled: false),
      29: .init(enabled: false),
      30: .init(enabled: true),
      31: .init(enabled: false),
      184: .init(enabled: false),
    ]
    let manager = makeManager(store: store)

    var toasts: [RecordedToast] = []
    var openSettingsCalls = 0
    let guardService = SystemScreenshotConflictGuard(
      manager: manager,
      showToast: { message, style, duration, actionTitle, action in
        toasts.append(RecordedToast(
          message: message,
          style: style,
          duration: duration,
          actionTitle: actionTitle,
          action: action
        ))
      },
      openSettings: { openSettingsCalls += 1 },
      startupDelayNanoseconds: 0
    )

    XCTAssertTrue(guardService.blockIfConflicting(action: .captureArea))
    XCTAssertEqual(toasts.count, 1)
    XCTAssertEqual(toasts[0].style, .warning)
    XCTAssertEqual(toasts[0].actionTitle, L10n.SystemShortcuts.openSettingsAction)

    toasts[0].action?()
    XCTAssertEqual(openSettingsCalls, 1)
    XCTAssertTrue(store.setEnabledCalls.isEmpty)
  }

  func testStartupCheckGatesOnboardingCLIAndRunsAtMostOncePerLaunch() async {
    let store = FakeSystemHotkeyStore()
    store.liveEnabled = [28: false, 29: false, 30: true, 31: false, 184: false]
    let manager = makeManager(store: store)

    var toasts: [RecordedToast] = []
    var openSettingsCalls = 0
    let guardService = SystemScreenshotConflictGuard(
      manager: manager,
      showToast: { message, style, duration, actionTitle, action in
        toasts.append(RecordedToast(
          message: message,
          style: style,
          duration: duration,
          actionTitle: actionTitle,
          action: action
        ))
      },
      openSettings: { openSettingsCalls += 1 },
      startupDelayNanoseconds: 0
    )

    await guardService.runStartupCheckNow(isOnboardingCompleted: false, launchedByCLI: false)
    await guardService.runStartupCheckNow(isOnboardingCompleted: true, launchedByCLI: true)
    XCTAssertTrue(toasts.isEmpty, "Startup check must skip during onboarding and CLI launches")

    await guardService.runStartupCheckNow(isOnboardingCompleted: true, launchedByCLI: false)
    XCTAssertEqual(toasts.count, 1)
    XCTAssertEqual(toasts[0].style, .warning)
    XCTAssertEqual(toasts[0].duration, 8.0)
    XCTAssertEqual(toasts[0].actionTitle, L10n.SystemShortcuts.takeOverAction)

    await guardService.runStartupCheckNow(isOnboardingCompleted: true, launchedByCLI: false)
    XCTAssertEqual(toasts.count, 1, "Startup check must not prompt twice in the same launch")

    toasts[0].action?()
    XCTAssertEqual(store.setEnabledCalls.count, 1)
    XCTAssertEqual(store.setEnabledCalls.first?.ids, [30])
    XCTAssertEqual(openSettingsCalls, 0)
    XCTAssertEqual(toasts.count, 2)
    XCTAssertEqual(toasts[1].style, .success)
    XCTAssertEqual(toasts[1].message, L10n.SystemShortcuts.takeOverAllSuccessToast)

    let cleanStore = FakeSystemHotkeyStore()
    cleanStore.liveEnabled = [28: false, 29: false, 30: false, 31: false, 184: false]
    let cleanManager = makeManager(store: cleanStore)
    var cleanToasts: [RecordedToast] = []
    let cleanGuard = SystemScreenshotConflictGuard(
      manager: cleanManager,
      showToast: { message, style, duration, actionTitle, action in
        cleanToasts.append(RecordedToast(
          message: message,
          style: style,
          duration: duration,
          actionTitle: actionTitle,
          action: action
        ))
      },
      openSettings: {},
      startupDelayNanoseconds: 0
    )
    await cleanGuard.runStartupCheckNow(isOnboardingCompleted: true, launchedByCLI: false)
    XCTAssertTrue(cleanToasts.isEmpty, "Startup check must stay silent when no conflicts exist")
  }
}
