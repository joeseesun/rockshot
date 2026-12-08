//
//  PreferencesSearchCatalogTests.swift
//  RockshotTests
//

@testable import Rockshot
import XCTest

@MainActor
final class PreferencesSearchCatalogTests: XCTestCase {
  func testSearchFindsDropShelfAndFoldedSettingsInChineseAndEnglish() {
    let dragHits = PreferencesSearchCatalog.search("拖拽 自动弹出")
    XCTAssertEqual(dragHits.first?.tab, .dropShelf)
    XCTAssertEqual(dragHits.first?.settingTitle, L10n.SuperPin.dropShelfAutoShowOnDragTitle)

    let shakeHits = PreferencesSearchCatalog.search("晃")
    XCTAssertTrue(shakeHits.contains { $0.tab == .dropShelf && $0.settingTitle == L10n.SuperPin.dropShelfShakeSettingTitle })

    let shelfEnHits = PreferencesSearchCatalog.search("drop shelf")
    XCTAssertEqual(shelfEnHits.first?.tab, .dropShelf)

    let codexHits = PreferencesSearchCatalog.search("codex")
    XCTAssertTrue(codexHits.contains { $0.tab == .ai && $0.pane == "models" })

    let s3Hits = PreferencesSearchCatalog.search("r2")
    XCTAssertTrue(s3Hits.contains { $0.tab == .cloud })

    let retentionHits = PreferencesSearchCatalog.search("保留")
    XCTAssertTrue(retentionHits.contains { $0.tab == .clipboard })

    let shortcutHits = PreferencesSearchCatalog.search("快捷键")
    XCTAssertEqual(shortcutHits.first?.tab, .shortcuts)

    XCTAssertTrue(PreferencesSearchCatalog.search("   ").isEmpty)
  }

  func testNavigationStateExposesDedicatedDropShelfSectionAndAutoExpandsFoldedTargets() {
    let nav = PreferencesNavigationState(initialSection: .general)
    XCTAssertTrue(PreferencesSection.allCases.contains(.dropShelf))
    XCTAssertEqual(PreferencesTab.dropShelf.section, .dropShelf)
    XCTAssertTrue(PreferencesTab.dropShelf.isPrimary)

    nav.reveal(tab: .dropShelf, setting: L10n.SuperPin.dropShelfAutoShowOnDragTitle)
    XCTAssertEqual(nav.selectedSection, .dropShelf)
    XCTAssertEqual(nav.revealRequest?.setting, L10n.SuperPin.dropShelfAutoShowOnDragTitle)

    nav.reveal(tab: .cloud)
    XCTAssertEqual(nav.selectedSection, .advanced)
    XCTAssertTrue(nav.isExpanded(.cloud))
  }
}
