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

    for query in ["保存位置", "保存路径", "保存目录", "自动保存目录", "save location", "save folder"] {
      let saveHits = PreferencesSearchCatalog.search(query)
      XCTAssertEqual(saveHits.first?.tab, .general, "Query '\(query)' should route to General settings")
      XCTAssertEqual(
        saveHits.first?.settingTitle,
        L10n.PreferencesGeneral.saveLocationTitle,
        "Query '\(query)' should highlight Save Location"
      )
    }

    for query in ["复制后退出", "close after copy"] {
      let copyHits = PreferencesSearchCatalog.search(query)
      XCTAssertEqual(copyHits.first?.tab, .annotate, "Query '\(query)' should route to Annotate settings")
      XCTAssertEqual(
        copyHits.first?.settingTitle,
        L10n.PreferencesAnnotate.closeAfterInlineCopyTitle,
        "Query '\(query)' should highlight Close Capture Markup after copy"
      )
    }

    for query in ["选择模式", "双击复制", "selection mode"] {
      let inlineToolHits = PreferencesSearchCatalog.search(query)
      XCTAssertEqual(inlineToolHits.first?.tab, .annotate, "Query '\(query)' should route to Annotate settings")
      XCTAssertEqual(
        inlineToolHits.first?.settingTitle,
        L10n.PreferencesAnnotate.rememberLastToolTitle,
        "Query '\(query)' should highlight Remember last tool"
      )
    }

    for query in ["截自己", "自动隐藏", "截不到", "include own app"] {
      let ownHits = PreferencesSearchCatalog.search(query)
      XCTAssertEqual(ownHits.first?.tab, .capture, "Query '\(query)' should route to Capture settings")
      XCTAssertEqual(ownHits.first?.pane, "screenshot")
      XCTAssertEqual(
        ownHits.first?.settingTitle,
        L10n.PreferencesCapture.includeInScreenshotsTitle,
        "Query '\(query)' should highlight Include Rockshot in Screenshots"
      )
    }

    XCTAssertTrue(PreferencesSearchCatalog.search("   ").isEmpty)
  }

  func testIsTrashedURLDetectsLocalICloudAndVolumeTrash() {
    XCTAssertTrue(SandboxFileAccessManager.isTrashedURL(URL(fileURLWithPath: "/Users/demo/.Trash/Rockshot", isDirectory: true)))
    XCTAssertTrue(SandboxFileAccessManager.isTrashedURL(URL(fileURLWithPath: "/Users/demo/Library/Mobile Documents/.Trash/Rockshot", isDirectory: true)))
    XCTAssertTrue(SandboxFileAccessManager.isTrashedURL(URL(fileURLWithPath: "/Volumes/Work/.Trashes/501/Rockshot", isDirectory: true)))
    XCTAssertFalse(SandboxFileAccessManager.isTrashedURL(URL(fileURLWithPath: "/Users/demo/Desktop/Rockshot", isDirectory: true)))
    XCTAssertFalse(SandboxFileAccessManager.isTrashedURL(URL(fileURLWithPath: "/Users/demo/Pictures/Rockshot", isDirectory: true)))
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
