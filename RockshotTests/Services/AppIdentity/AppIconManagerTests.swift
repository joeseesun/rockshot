//
//  AppIconManagerTests.swift
//  RockshotTests
//

import XCTest
@testable import Rockshot

@MainActor
final class AppIconManagerTests: XCTestCase {
  private var suiteName: String!
  private var defaults: UserDefaults!

  override func setUp() {
    super.setUp()
    suiteName = "AppIconManagerTests.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)!
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: suiteName)
    defaults = nil
    suiteName = nil
    super.tearDown()
  }

  private func makeManager() -> AppIconManager {
    AppIconManager(defaults: defaults, isProductionSingleton: false)
  }

  func testDefaultState_unlocksRockDarkAndHidesSecretEasterEgg() {
    let manager = makeManager()

    XCTAssertEqual(manager.selectedIcon, .rockDark)
    XCTAssertTrue(manager.syncMenuBarIcon)
    XCTAssertTrue(manager.isUnlocked(.rockDark))
    XCTAssertFalse(manager.isUnlocked(.minimalBlue))
    XCTAssertFalse(manager.isUnlocked(.blueprintR))
    XCTAssertFalse(manager.isUnlocked(.peelSticker))
    XCTAssertFalse(manager.isUnlocked(.classicPixelR))
    XCTAssertEqual(manager.visibleCatalog, [.rockDark, .minimalBlue, .blueprintR, .peelSticker])
    XCTAssertFalse(manager.selectIcon(.minimalBlue), "Locked icon must reject selection")
  }

  func testTier1_minimalBlueUnlocksAfterThreeDistinctSuperpowers() {
    let manager = makeManager()

    manager.recordSuperpower(.annotate)
    manager.recordSuperpower(.annotate) // duplicate must not double-count
    manager.recordSuperpower(.pinOrShelf)
    XCTAssertFalse(manager.isUnlocked(.minimalBlue))
    XCTAssertEqual(manager.unlockProgress(for: .minimalBlue).fraction, 2.0 / 3.0, accuracy: 0.001)

    manager.recordSuperpower(.ocrOrTranslate)
    XCTAssertTrue(manager.isUnlocked(.minimalBlue))
    XCTAssertTrue(manager.selectIcon(.minimalBlue))
    XCTAssertEqual(manager.selectedIcon, .minimalBlue)
    XCTAssertEqual(manager.effectiveMenuBarAssetName, "MenubarIconMinimalBlue")

    let reloaded = makeManager()
    XCTAssertEqual(reloaded.selectedIcon, .minimalBlue)
    XCTAssertTrue(reloaded.isUnlocked(.minimalBlue))
  }

  func testTier2_blueprintRUnlocksViaStatsCardFastTrack() {
    let manager = makeManager()
    XCTAssertFalse(manager.isUnlocked(.blueprintR))

    manager.recordStatsCardShared()
    XCTAssertTrue(manager.isUnlocked(.blueprintR))
    XCTAssertTrue(manager.selectIcon(.blueprintR))
    XCTAssertEqual(manager.effectiveMenuBarAssetName, "MenubarIconBlueprintR")
  }

  func testTier2_blueprintRUnlocksViaSevenActiveDaysOr200CombinedActions() {
    let managerByDays = makeManager()
    let base = Date(timeIntervalSince1970: 1_760_000_000)
    for offset in 0..<6 {
      managerByDays.recordCapture(date: base.addingTimeInterval(TimeInterval(offset * 86_400)))
    }
    XCTAssertFalse(managerByDays.isUnlocked(.blueprintR))
    managerByDays.recordCapture(date: base.addingTimeInterval(TimeInterval(6 * 86_400)))
    XCTAssertTrue(managerByDays.isUnlocked(.blueprintR))

    let secondSuite = "AppIconManagerTests.\(UUID().uuidString)"
    let secondDefaults = UserDefaults(suiteName: secondSuite)!
    defer { secondDefaults.removePersistentDomain(forName: secondSuite) }
    let managerByActions = AppIconManager(defaults: secondDefaults, isProductionSingleton: false)
    managerByActions.backfillFromExistingHistory(
      captureDates: Array(repeating: base, count: 120),
      hasVideoCapture: false,
      clipReuseTotal: 80,
      clipDates: [base],
      announce: false
    )
    XCTAssertTrue(managerByActions.isUnlocked(.blueprintR))
  }

  func testTier3_peelStickerUnlocksViaBackfillCapturesOrClipReuses() {
    let manager = makeManager()
    let now = Date(timeIntervalSince1970: 1_760_000_000)

    manager.backfillFromExistingHistory(
      captureDates: Array(repeating: now, count: 500),
      hasVideoCapture: true,
      clipReuseTotal: 10,
      clipDates: [],
      announce: false
    )

    XCTAssertTrue(manager.isUnlocked(.peelSticker))
    XCTAssertTrue(manager.progress.triedSuperpowers.contains(.recordOrClipboardSearch))
    XCTAssertTrue(manager.selectIcon(.peelSticker))
    XCTAssertEqual(manager.effectiveMenuBarAssetName, "MenubarIconPeelSticker")
  }

  func testEasterEgg_unlocksClassicPixelRAndBecomesVisible() {
    let manager = makeManager()
    XCTAssertFalse(manager.visibleCatalog.contains(.classicPixelR))

    XCTAssertTrue(manager.unlockEasterEgg())
    XCTAssertFalse(manager.unlockEasterEgg(), "Second trigger should report already unlocked")
    XCTAssertTrue(manager.isUnlocked(.classicPixelR))
    XCTAssertTrue(manager.visibleCatalog.contains(.classicPixelR))
    XCTAssertTrue(manager.selectIcon(.classicPixelR))
    XCTAssertEqual(manager.effectiveMenuBarAssetName, "MenubarIconClassicPixelR")
  }

  func testSyncMenuBarToggle_overridesPairedAssetWhenDisabled() {
    let manager = makeManager()
    manager.recordStatsCardShared()
    XCTAssertTrue(manager.selectIcon(.blueprintR))
    XCTAssertEqual(manager.effectiveMenuBarAssetName, "MenubarIconBlueprintR")

    manager.setSyncMenuBarIcon(false)
    XCTAssertEqual(manager.effectiveMenuBarAssetName, "MenubarIcon")
  }

  func testStatsCardRenderer_produces1200x630PNGAndShareURL() {
    var snapshot = AppIconProgressSnapshot()
    snapshot.totalCaptures = 321
    snapshot.totalClipReuses = 654
    snapshot.activeDayKeys = ["2026-12-01", "2026-12-02", "2026-12-03"]
    snapshot.unlockedIcons = [.rockDark, .minimalBlue, .blueprintR]

    let image = RockshotStatsCardRenderer.renderImage(
      snapshot: snapshot,
      activeIcon: .rockDark,
      iconImageProvider: { _ in NSImage(size: NSSize(width: 64, height: 64)) }
    )
    XCTAssertEqual(image.size, RockshotStatsCardRenderer.cardPixelSize)
    let png = RockshotStatsCardRenderer.pngData(for: image)
    XCTAssertNotNil(png)
    XCTAssertGreaterThan(png?.count ?? 0, 5_000)

    let shareURL = RockshotStatsCardRenderer.xShareURL(for: snapshot)
    XCTAssertNotNil(shareURL)
    XCTAssertEqual(shareURL?.host, "x.com")
    XCTAssertTrue(RockshotStatsCardRenderer.recommendationCopy(for: snapshot).contains("321"))
  }
}
