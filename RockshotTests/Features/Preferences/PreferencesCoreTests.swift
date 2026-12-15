//
//  PreferencesCoreTests.swift
//  RockshotTests
//
/**
 * [INPUT]: depends on SwiftUI, XCTest, and @testable import Rockshot
 * [OUTPUT]: provides PreferencesCoreTests verifying preferences models, navigation contracts, AISettingsPane segmented routing, and window sizing
 * [POS]: unit test suite for Features/Preferences in RockshotTests/Features/Preferences
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import SwiftUI
@testable import Rockshot
import XCTest

@MainActor
final class PreferencesCoreTests: XCTestCase {
  /// Keep MainActor ObservableObjects alive for the test process; XCTest scope
  /// cleanup can crash while deinitializing them on the macOS 15 back-deployed
  /// Swift concurrency runtime.
  private static var retainedNavigationStates: [PreferencesNavigationState] = []

  private func makeNavigationState(initialSection: PreferencesSection = .general) -> PreferencesNavigationState {
    let navigation = PreferencesNavigationState(initialSection: initialSection)
    Self.retainedNavigationStates.append(navigation)
    return navigation
  }

  func testCloudUploadFloatingPositionStored_readsValidValueAndFallsBackToDefault() throws {
    let defaults = try makeDefaults()
    XCTAssertEqual(CloudUploadFloatingPosition.stored(userDefaults: defaults), .center)

    defaults.set(CloudUploadFloatingPosition.top.rawValue, forKey: PreferencesKeys.cloudUploadsFloatingPosition)
    XCTAssertEqual(CloudUploadFloatingPosition.stored(userDefaults: defaults), .top)

    defaults.set("invalid", forKey: PreferencesKeys.cloudUploadsFloatingPosition)
    XCTAssertEqual(CloudUploadFloatingPosition.stored(userDefaults: defaults), .center)
  }

  func testCloudShareLinkStyleStored_readsValidValueAndFallsBackToDescriptive() throws {
    let defaults = try makeDefaults()
    XCTAssertEqual(CloudShareLinkStyle.stored(userDefaults: defaults), .descriptive)

    defaults.set(CloudShareLinkStyle.short.rawValue, forKey: PreferencesKeys.cloudShareLinkStyle)
    XCTAssertEqual(CloudShareLinkStyle.stored(userDefaults: defaults), .short)

    defaults.set("invalid", forKey: PreferencesKeys.cloudShareLinkStyle)
    XCTAssertEqual(CloudShareLinkStyle.stored(userDefaults: defaults), .descriptive)
  }

  func testHistoryBackgroundStyleStored_readsValidValueAndFallsBackToDefault() throws {
    let defaults = try makeDefaults()
    XCTAssertEqual(HistoryBackgroundStyle.currentStoredStyle(userDefaults: defaults), .hud)

    defaults.set(HistoryBackgroundStyle.solid.rawValue, forKey: PreferencesKeys.historyBackgroundStyle)
    XCTAssertEqual(HistoryBackgroundStyle.currentStoredStyle(userDefaults: defaults), .solid)

    defaults.set("invalid", forKey: PreferencesKeys.historyBackgroundStyle)
    XCTAssertEqual(HistoryBackgroundStyle.currentStoredStyle(userDefaults: defaults), .hud)
  }

  func testAnnotateClipboardImageBehaviorStored_readsValidValueAndFallsBackToAsk() throws {
    let defaults = try makeDefaults()
    XCTAssertEqual(AnnotateClipboardImageBehavior.stored(userDefaults: defaults), .ask)

    defaults.set(
      AnnotateClipboardImageBehavior.loadAutomatically.rawValue,
      forKey: PreferencesKeys.annotateClipboardImageOpenBehavior
    )
    XCTAssertEqual(AnnotateClipboardImageBehavior.stored(userDefaults: defaults), .loadAutomatically)

    defaults.set("invalid", forKey: PreferencesKeys.annotateClipboardImageOpenBehavior)
    XCTAssertEqual(AnnotateClipboardImageBehavior.stored(userDefaults: defaults), .ask)
  }

  func testAnnotateQuickPropertiesSyncPreference_defaultsToEnabled() throws {
    let defaults = try makeDefaults()
    XCTAssertTrue(AnnotateQuickPropertiesSyncPreference.isEnabled(userDefaults: defaults))

    defaults.set(false, forKey: PreferencesKeys.annotateQuickPropertiesSyncEnabled)
    XCTAssertFalse(AnnotateQuickPropertiesSyncPreference.isEnabled(userDefaults: defaults))

    defaults.set(true, forKey: PreferencesKeys.annotateQuickPropertiesSyncEnabled)
    XCTAssertTrue(AnnotateQuickPropertiesSyncPreference.isEnabled(userDefaults: defaults))
  }

  func testAnnotateToolPreference_usesDefaultAndRemembersDrawingTools() throws {
    let defaults = try makeDefaults()
    XCTAssertFalse(AnnotateToolPreference.remembersLastTool(userDefaults: defaults))
    XCTAssertEqual(AnnotateToolPreference.defaultTool(userDefaults: defaults), .selection)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .selection)

    // When remembering is off, explicit fallback default tool takes precedence.
    defaults.set(false, forKey: PreferencesKeys.annotateRememberLastTool)
    defaults.set(AnnotationToolType.arrow.rawValue, forKey: PreferencesKeys.annotateDefaultTool)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .arrow)

    defaults.set(true, forKey: PreferencesKeys.annotateRememberLastTool)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .arrow)

    AnnotateToolPreference.remember(.text, userDefaults: defaults)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .text)

    // Switching briefly to Selection must not overwrite the remembered drawing tool.
    AnnotateToolPreference.remember(.selection, userDefaults: defaults)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .text)
  }

  func testRecommendedDefaultsBootstrap_setsIdealDefaultsOnFreshUserDefaults() throws {
    let defaults = try makeDefaults()

    let didMigrate = RockshotRecommendedDefaults.bootstrap(userDefaults: defaults)
    XCTAssertFalse(didMigrate)
    XCTAssertEqual(
      defaults.integer(forKey: PreferencesKeys.recommendedDefaultsProfileVersion),
      RockshotRecommendedDefaults.currentProfileVersion
    )
    XCTAssertFalse(AnnotateToolPreference.remembersLastTool(userDefaults: defaults))
    XCTAssertEqual(AnnotateToolPreference.defaultTool(userDefaults: defaults), .selection)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .selection)
    XCTAssertEqual(
      defaults.string(forKey: PreferencesKeys.recordingGIFQuality),
      GIFQualityPreset.wechat.rawValue
    )
    XCTAssertTrue(defaults.bool(forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor))
    XCTAssertTrue(defaults.bool(forKey: PreferencesKeys.screenshotFreezeArea))
  }

  func testRecommendedDefaultsBootstrap_preservesSelectionDefaultAndRemembersWhenOptedIn() throws {
    let defaults = try makeDefaults()
    defaults.set(false, forKey: PreferencesKeys.annotateRememberLastTool)
    defaults.set(AnnotationToolType.selection.rawValue, forKey: PreferencesKeys.annotateDefaultTool)

    _ = RockshotRecommendedDefaults.bootstrap(userDefaults: defaults)
    XCTAssertFalse(AnnotateToolPreference.remembersLastTool(userDefaults: defaults))
    XCTAssertEqual(AnnotateToolPreference.defaultTool(userDefaults: defaults), .selection)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .selection)

    // When opted in, tool use persists even after briefly returning to Selection.
    defaults.set(true, forKey: PreferencesKeys.annotateRememberLastTool)
    AnnotateToolPreference.remember(.arrow, userDefaults: defaults)
    AnnotateToolPreference.remember(.selection, userDefaults: defaults)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .arrow)

    // Re-running bootstrap after user customization is idempotent and respects user changes.
    defaults.set(false, forKey: PreferencesKeys.annotateRememberLastTool)
    defaults.set(AnnotationToolType.selection.rawValue, forKey: PreferencesKeys.annotateDefaultTool)
    XCTAssertFalse(RockshotRecommendedDefaults.bootstrap(userDefaults: defaults))
    XCTAssertFalse(AnnotateToolPreference.remembersLastTool(userDefaults: defaults))
    XCTAssertEqual(AnnotateToolPreference.defaultTool(userDefaults: defaults), .selection)
  }

  func testRecommendedDefaultsBootstrap_preservesExplicitCustomDefaultTool() throws {
    let defaults = try makeDefaults()
    defaults.set(false, forKey: PreferencesKeys.annotateRememberLastTool)
    defaults.set(AnnotationToolType.arrow.rawValue, forKey: PreferencesKeys.annotateDefaultTool)

    let didMigrate = RockshotRecommendedDefaults.bootstrap(userDefaults: defaults)
    XCTAssertFalse(didMigrate)
    XCTAssertFalse(AnnotateToolPreference.remembersLastTool(userDefaults: defaults))
    XCTAssertEqual(AnnotateToolPreference.defaultTool(userDefaults: defaults), .arrow)
  }

  func testRecommendedDefaultsBootstrap_migratesLegacyPinZoomModeOnceAndRespectsPostMigrationChoice() throws {
    let defaults = try makeDefaults()
    defaults.set(3, forKey: PreferencesKeys.recommendedDefaultsProfileVersion)
    defaults.set(QuickAccessPinZoomMode.fixedViewport.rawValue, forKey: PreferencesKeys.quickAccessPinZoomMode)

    let didMigrate = RockshotRecommendedDefaults.bootstrap(userDefaults: defaults)
    XCTAssertTrue(didMigrate)
    XCTAssertEqual(
      defaults.string(forKey: PreferencesKeys.quickAccessPinZoomMode),
      QuickAccessPinZoomMode.windowFollowsImage.rawValue
    )

    // Explicit user switch back to fixedViewport after v4 migration must survive subsequent launches.
    defaults.set(QuickAccessPinZoomMode.fixedViewport.rawValue, forKey: PreferencesKeys.quickAccessPinZoomMode)
    XCTAssertFalse(RockshotRecommendedDefaults.bootstrap(userDefaults: defaults))
    XCTAssertEqual(
      defaults.string(forKey: PreferencesKeys.quickAccessPinZoomMode),
      QuickAccessPinZoomMode.fixedViewport.rawValue
    )
  }

  func testRecommendedDefaultsBootstrap_migratesLegacyFreezeAreaOnceAndRespectsPostMigrationChoice() throws {
    let defaults = try makeDefaults()
    defaults.set(4, forKey: PreferencesKeys.recommendedDefaultsProfileVersion)
    defaults.set(false, forKey: PreferencesKeys.screenshotFreezeArea)

    let didMigrate = RockshotRecommendedDefaults.bootstrap(userDefaults: defaults)
    XCTAssertTrue(didMigrate)
    XCTAssertTrue(defaults.bool(forKey: PreferencesKeys.screenshotFreezeArea))
    XCTAssertEqual(
      defaults.integer(forKey: PreferencesKeys.recommendedDefaultsProfileVersion),
      RockshotRecommendedDefaults.currentProfileVersion
    )

    // Explicit user switch back to live mode after v5 migration must survive subsequent launches.
    defaults.set(false, forKey: PreferencesKeys.screenshotFreezeArea)
    XCTAssertFalse(RockshotRecommendedDefaults.bootstrap(userDefaults: defaults))
    XCTAssertFalse(defaults.bool(forKey: PreferencesKeys.screenshotFreezeArea))
  }

  func testAnnotateToolPreference_rejectsUnsupportedAndInvalidValues() throws {
    let defaults = try makeDefaults()
    defaults.set(AnnotationToolType.crop.rawValue, forKey: PreferencesKeys.annotateDefaultTool)
    XCTAssertEqual(AnnotateToolPreference.defaultTool(userDefaults: defaults), .selection)

    defaults.set(AnnotationToolType.arrow.rawValue, forKey: PreferencesKeys.annotateDefaultTool)
    defaults.set(true, forKey: PreferencesKeys.annotateRememberLastTool)
    defaults.set("invalid", forKey: PreferencesKeys.annotateLastUsedTool)
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .arrow)

    AnnotateToolPreference.remember(.crop, userDefaults: defaults)
    XCTAssertEqual(defaults.string(forKey: PreferencesKeys.annotateLastUsedTool), "invalid")
  }

  func testCombineSaveAsEditPreference_defaultsToEnabled() throws {
    let defaults = try makeDefaults()
    XCTAssertTrue(CombineSaveAsEditPreference.isEnabled(userDefaults: defaults))

    defaults.set(false, forKey: PreferencesKeys.annotateCombineSaveAsEdit)
    XCTAssertFalse(CombineSaveAsEditPreference.isEnabled(userDefaults: defaults))

    defaults.set(true, forKey: PreferencesKeys.annotateCombineSaveAsEdit)
    XCTAssertTrue(CombineSaveAsEditPreference.isEnabled(userDefaults: defaults))
  }

  func testPreferencesTabsRemainUniqueAndHashable() {
    let tabs: Set<PreferencesTab> = [
      .general,
      .menuBar,
      .capture,
      .annotate,
      .ai,
      .translate,
      .quickAccess,
      .history,
      .clipboard,
      .shortcuts,
      .automations,
      .permissions,
      .commandLine,
      .cloud,
      .advanced,
      .dropShelf,
      .about,
    ]

    XCTAssertEqual(tabs.count, 17)
    XCTAssertEqual(PreferencesTab.allCases.count, 17)
  }

  func testPreferencesSections_coverAllTabsExactlyOnce() {
    let orderedTabs = PreferencesSection.allCases.flatMap(\.tabs)
    let visibleTabs = PreferencesTab.allCases.filter { $0 != .history }
    XCTAssertEqual(orderedTabs.count, visibleTabs.count)
    XCTAssertEqual(Set(orderedTabs).count, visibleTabs.count)
    XCTAssertEqual(PreferencesSection.allCases.count, 8)
    XCTAssertEqual(PreferencesSection.allCases.last, .about)
    XCTAssertEqual(PreferencesTab.history.section, .clipboard)
    XCTAssertFalse(PreferencesSection.clipboard.tabs.contains(.history))

    for tab in visibleTabs {
      XCTAssertTrue(tab.section.tabs.contains(tab))
      XCTAssertEqual(tab.isPrimary, tab.section.tabs.first == tab)
    }
  }

  func testPreferencesTab_symbolsAndTitlesAreNonEmpty() {
    for tab in PreferencesTab.allCases {
      XCTAssertFalse(tab.title.isEmpty, "Expected title for tab \(tab)")
      XCTAssertFalse(tab.symbol.isEmpty, "Expected symbol for tab \(tab)")
      XCTAssertEqual(tab.id, tab.rawValue)
    }
  }

  func testPreferencesNavigationState_sectionSelectionRevealAndToggle() throws {
    let previousSection = UserDefaults.standard.object(forKey: PreferencesSection.storageKey)
    defer {
      if let previousSection {
        UserDefaults.standard.set(previousSection, forKey: PreferencesSection.storageKey)
      } else {
        UserDefaults.standard.removeObject(forKey: PreferencesSection.storageKey)
      }
    }

    let navigation = makeNavigationState(initialSection: .general)
    XCTAssertEqual(navigation.selectedSection, .general)
    XCTAssertTrue(navigation.isExpanded(.general))
    XCTAssertFalse(navigation.isExpanded(.menuBar))
    XCTAssertNil(navigation.revealRequest)

    // Selecting a non-primary tab opens its section, expands it, and requests a scroll
    navigation.select(.annotate)
    XCTAssertEqual(navigation.selectedSection, .capture)
    XCTAssertTrue(navigation.isExpanded(.annotate))
    XCTAssertEqual(navigation.revealRequest?.tab, .annotate)

    // Selecting a section clears pending reveal requests
    navigation.select(section: .shortcuts)
    XCTAssertEqual(navigation.selectedSection, .shortcuts)
    XCTAssertNil(navigation.revealRequest)

    // Non-primary tabs toggle open and closed; primary tabs stay open
    navigation.toggle(.menuBar)
    XCTAssertTrue(navigation.isExpanded(.menuBar))
    navigation.toggle(.menuBar)
    XCTAssertFalse(navigation.isExpanded(.menuBar))
    navigation.toggle(.general)
    XCTAssertTrue(navigation.isExpanded(.general))

    // Revealing a specific pane and setting highlights it once scrolled
    navigation.reveal(tab: .capture, pane: "ocr", setting: "Language")
    XCTAssertEqual(navigation.selectedSection, .capture)
    let request = try XCTUnwrap(navigation.revealRequest)
    XCTAssertEqual(request.tab, .capture)
    XCTAssertEqual(request.pane, "ocr")
    XCTAssertEqual(request.setting, "Language")

    navigation.didReveal(request)
    XCTAssertNil(navigation.revealRequest)
    XCTAssertEqual(navigation.highlightedSetting, "Language")
  }

  func testAboutContributor_propertiesAndCollections() {
    XCTAssertFalse(AboutContributor.featured.isEmpty)
    XCTAssertFalse(AboutContributor.all.isEmpty)
    XCTAssertGreaterThan(AboutContributor.all.count, AboutContributor.featured.count)

    let allUsernames = Set(AboutContributor.all.map(\.username))
    XCTAssertEqual(
      allUsernames.count,
      AboutContributor.all.count,
      "Usernames must be unique in all-time contributors list"
    )

    for contributor in AboutContributor.all {
      XCTAssertFalse(contributor.name.isEmpty)
      XCTAssertFalse(contributor.username.isEmpty)
      XCTAssertEqual(contributor.id, contributor.username)
      XCTAssertEqual(contributor.profileURL.absoluteString, "https://github.com/\(contributor.username)")
    }

    for featured in AboutContributor.featured {
      XCTAssertTrue(
        allUsernames.contains(featured.username),
        "Featured contributor \(featured.username) should be in all contributors list"
      )
    }

    XCTAssertFalse(L10n.PreferencesAbout.seeMore.isEmpty)
    XCTAssertFalse(L10n.PreferencesAbout.seeLess.isEmpty)
    XCTAssertNotEqual(L10n.PreferencesAbout.seeMore, L10n.PreferencesAbout.seeLess)
  }

  func testPreferencesWindowSupportsResizeFullScreenAndExplicitSizing() {
    let window = PreferencesWindowController.makeBaseWindow()
    XCTAssertTrue(window.styleMask.contains(.resizable))
    XCTAssertTrue(window.collectionBehavior.contains(.fullScreenPrimary))
    XCTAssertFalse(window.collectionBehavior.contains(.fullScreenAuxiliary))
    XCTAssertEqual(window.contentMinSize, PreferencesWindowController.minimumContentSize)
    XCTAssertEqual(window.minSize, PreferencesWindowController.minimumContentSize)

    let host = PreferencesWindowController.makeHostingView(rootView: EmptyView())
    XCTAssertTrue(host.sizingOptions.isEmpty)
  }

  func testPreferencesAISection_keepsNavigationContractAndRoutesAISettingsPanes() throws {
    let previousSection = UserDefaults.standard.object(forKey: PreferencesSection.storageKey)
    defer {
      if let previousSection {
        UserDefaults.standard.set(previousSection, forKey: PreferencesSection.storageKey)
      } else {
        UserDefaults.standard.removeObject(forKey: PreferencesSection.storageKey)
      }
    }

    XCTAssertEqual(PreferencesSection.ai.tabs, [.ai, .translate])
    XCTAssertTrue(PreferencesTab.ai.isPrimary)
    XCTAssertFalse(PreferencesTab.translate.isPrimary)
    XCTAssertEqual(PreferencesTab.translate.section, .ai)

    XCTAssertEqual(AISettingsPane.allCases, [.translate, .models, .speech])
    XCTAssertEqual(AISettingsPane.allCases.map(\.rawValue), ["translate", "models", "speech"])
    for pane in AISettingsPane.allCases {
      XCTAssertFalse(pane.title.isEmpty)
      XCTAssertEqual(pane.id, pane.rawValue)
    }

    let navigation = makeNavigationState(initialSection: .general)
    navigation.select(.translate)
    XCTAssertEqual(navigation.selectedSection, .ai)
    XCTAssertEqual(AISettingsPane.pane(for: navigation.revealRequest), .translate)

    navigation.reveal(tab: .ai, pane: "models")
    XCTAssertEqual(navigation.selectedSection, .ai)
    XCTAssertEqual(AISettingsPane.pane(for: navigation.revealRequest), .models)

    navigation.reveal(tab: .ai, pane: "speech")
    XCTAssertEqual(AISettingsPane.pane(for: navigation.revealRequest), .speech)

    navigation.reveal(tab: .ai, pane: "translate")
    XCTAssertEqual(AISettingsPane.pane(for: navigation.revealRequest), .translate)

    navigation.reveal(tab: .capture, pane: "ocr")
    XCTAssertNil(AISettingsPane.pane(for: navigation.revealRequest))
  }

  func testRecommendedDefaultsBootstrap_profileV8OpensBeautifySidebarByDefaultAndSyncsRecordingOwnApp() throws {
    let freshDefaults = try makeDefaults()
    XCTAssertFalse(RockshotRecommendedDefaults.bootstrap(userDefaults: freshDefaults))
    XCTAssertTrue(freshDefaults.bool(forKey: PreferencesKeys.annotateShowsSidebarOnOpen))

    // Simulate an existing Profile v7 user who had v6 sidebar=false and screenshot.includeOwnApp=true.
    let upgradedDefaults = try makeDefaults()
    upgradedDefaults.set(7, forKey: PreferencesKeys.recommendedDefaultsProfileVersion)
    upgradedDefaults.set(false, forKey: PreferencesKeys.annotateShowsSidebarOnOpen)
    upgradedDefaults.set(true, forKey: PreferencesKeys.screenshotIncludeOwnApp)
    upgradedDefaults.set(false, forKey: PreferencesKeys.recordingIncludeOwnApp)

    let didMigrate = RockshotRecommendedDefaults.bootstrap(userDefaults: upgradedDefaults)
    XCTAssertTrue(didMigrate)
    XCTAssertTrue(upgradedDefaults.bool(forKey: PreferencesKeys.annotateShowsSidebarOnOpen))
    XCTAssertTrue(upgradedDefaults.bool(forKey: PreferencesKeys.recordingIncludeOwnApp))
    XCTAssertEqual(
      upgradedDefaults.integer(forKey: PreferencesKeys.recommendedDefaultsProfileVersion),
      RockshotRecommendedDefaults.currentProfileVersion
    )

    // Subsequent user opt-out after Profile v8 migration is preserved idempotently.
    upgradedDefaults.set(false, forKey: PreferencesKeys.annotateShowsSidebarOnOpen)
    XCTAssertFalse(RockshotRecommendedDefaults.bootstrap(userDefaults: upgradedDefaults))
    XCTAssertFalse(upgradedDefaults.bool(forKey: PreferencesKeys.annotateShowsSidebarOnOpen))
  }

  private func makeDefaults(
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws -> UserDefaults {
    let suiteName = "RockshotTests.PreferencesCoreTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName), file: file, line: line)
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
  }
}
