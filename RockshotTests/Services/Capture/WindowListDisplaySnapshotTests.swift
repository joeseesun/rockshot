//
//  WindowListDisplaySnapshotTests.swift
//  RockshotTests
//
//  [INPUT]: WindowListDisplaySnapshot（OnScreenWindow、compositedWindowIDs、systemCursorWindowLevel）
//  [OUTPUT]: WindowListDisplaySnapshotTests（叠加层与软件光标窗口过滤回归测试）
//  [POS]: Services/Capture 的快照窗口合成规则单测，守住叠加层与放大软件光标均不入图的契约
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import XCTest
@testable import Rockshot

final class WindowListDisplaySnapshotTests: XCTestCase {
  private typealias Window = WindowListDisplaySnapshot.OnScreenWindow
  private let cursorLevel = 2_147_483_630

  private func composited(_ windows: [Window], excluding excluded: Set<CGWindowID>) -> [CGWindowID]? {
    WindowListDisplaySnapshot.compositedWindowIDs(
      onScreenWindows: windows,
      excluding: excluded,
      cursorWindowLevel: cursorLevel
    )
  }

  func testCompositedWindowIDs_dropsExcludedAndKeepsOrder() {
    let windows = [40, 12, 7, 99].map { Window(id: $0, level: 0) }

    XCTAssertEqual(composited(windows, excluding: [12, 99]), [40, 7])
  }

  func testCompositedWindowIDs_keepsAllWindowsInOrderWhenNoExcludedWindowIsOnScreen() {
    let windows = [1, 2, 3].map { Window(id: $0, level: 0) }

    XCTAssertEqual(composited(windows, excluding: [42]), [1, 2, 3])
  }

  func testCompositedWindowIDs_keepsAllWindowsInOrderForEmptyExclusion() {
    let windows = [1, 2, 3].map { Window(id: $0, level: 0) }

    XCTAssertEqual(composited(windows, excluding: []), [1, 2, 3])
  }

  func testCompositedWindowIDs_returnsNilForEmptyWindowList() {
    XCTAssertNil(composited([], excluding: []))
    XCTAssertNil(composited([], excluding: [42]))
  }

  func testCompositedWindowIDs_returnsEmptyArrayWhenAllRelevantWindowsExcluded() {
    let windows = [Window(id: 500, level: 1000)]

    XCTAssertEqual(composited(windows, excluding: [500]), [])
  }

  /// Mouse-up snapshot with a software cursor: the overlay (level 1000) and the cursor
  /// window (cursor level) are both on screen. Neither may reach the image.
  func testCompositedWindowIDs_dropsSoftwareCursorWindowWithOverlay() {
    let windows = [
      Window(id: 900, level: cursorLevel),
      Window(id: 500, level: 1000),
      Window(id: 30, level: 24),
      Window(id: 8, level: 0),
    ]

    XCTAssertEqual(composited(windows, excluding: [500]), [30, 8])
  }

  /// A software cursor alone must still force the composite path, because
  /// `CGDisplayCreateImage` reads it from the framebuffer.
  func testCompositedWindowIDs_forcesCompositeWhenOnlyCursorWindowIsOnScreen() {
    let windows = [
      Window(id: 900, level: cursorLevel),
      Window(id: 8, level: 0),
    ]

    XCTAssertEqual(composited(windows, excluding: []), [8])
  }

  func testCompositedWindowIDs_keepsHighButBelowCursorLevels() {
    let windows = [
      Window(id: 3, level: cursorLevel - 1),
      Window(id: 500, level: 1000),
    ]

    XCTAssertEqual(composited(windows, excluding: [500]), [3])
  }

  func testSystemCursorWindowLevelMatchesCoreGraphics() {
    XCTAssertEqual(
      WindowListDisplaySnapshot.systemCursorWindowLevel,
      Int(CGWindowLevelForKey(.cursorWindow))
    )
  }
}
