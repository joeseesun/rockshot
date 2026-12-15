//
//  AnnotateToolbarLayoutTests.swift
//  RockshotTests
//
//  [INPUT]: 依赖 Rockshot 的 AnnotateToolbarLayout、AnnotateToolbarCollapsibleItem、
//           InlineAreaControlGeometry 与 InlineAreaLayout
//  [OUTPUT]: 验证工具栏布局的默认值、ID 解析、全覆盖与往返，以及截图并标注工具条的偏好侧回退
//  [POS]: 可定制工具栏与工具条位置偏好的单元测试
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import XCTest
@testable import Rockshot

@MainActor
final class AnnotateToolbarLayoutTests: XCTestCase {
  // MARK: - Toolbar layout

  func testDefaultPinsFamiliesAndOverflowsAdvancedTools() {
    let layout = AnnotateToolbarLayout.default
    XCTAssertEqual(layout.pinned, AnnotateToolFamily.toolbarFamilies.map(AnnotateToolbarCollapsibleItem.family))
    XCTAssertEqual(layout.overflow, AnnotationToolType.advancedTools.map(AnnotateToolbarCollapsibleItem.tool))
    XCTAssertEqual(layout.pinned, AnnotateToolbarCollapsibleItem.combineItems)
  }

  func testUnknownAndDuplicateIDsAreDropped() {
    let layout = AnnotateToolbarLayout(rawIDs: ["tool.stamp", "family.gone", "family.shape", "tool.stamp", "tool.selection"])
    XCTAssertEqual(layout.pinned, [.tool(.stamp), .family(.shape)])
  }

  func testEmptyOrAllUnknownInputFallsBackToDefault() {
    XCTAssertEqual(AnnotateToolbarLayout(rawIDs: []), .default)
    XCTAssertEqual(AnnotateToolbarLayout(rawIDs: ["nope"]), .default)
    XCTAssertEqual(AnnotateToolbarLayout(rawValue: ""), .default)
  }

  func testPinnedAndOverflowCoverEverySlotExactlyOnce() {
    let layouts = [
      AnnotateToolbarLayout.default,
      AnnotateToolbarLayout(rawIDs: ["tool.watermark", "family.draw"]),
      AnnotateToolbarLayout(rawIDs: AnnotateToolbarCollapsibleItem.allItems.reversed().map(\.rawValue)),
    ]
    for layout in layouts {
      let all = layout.pinned + layout.overflow
      XCTAssertEqual(all.count, AnnotateToolbarCollapsibleItem.allItems.count)
      XCTAssertEqual(Set(all), Set(AnnotateToolbarCollapsibleItem.allItems))
    }
  }

  func testOverflowKeepsCanonicalOrder() {
    let layout = AnnotateToolbarLayout(rawIDs: ["family.line", "tool.measure"])
    let expected = AnnotateToolbarCollapsibleItem.allItems.filter { $0 != .family(.line) && $0 != .tool(.measure) }
    XCTAssertEqual(layout.overflow, expected)
  }

  func testRoundTripThroughRawIDsAndRawValue() {
    let layout = AnnotateToolbarLayout(rawIDs: ["tool.magnifier", "family.text", "family.shape"])
    XCTAssertEqual(AnnotateToolbarLayout(rawIDs: layout.rawIDs), layout)
    XCTAssertEqual(AnnotateToolbarLayout(rawValue: layout.rawValue), layout)
    XCTAssertEqual(layout.rawValue, "tool.magnifier,family.text,family.shape")
  }

  func testSlotIDsAreStableAndUnique() {
    let ids = AnnotateToolbarCollapsibleItem.allItems.map(\.rawValue)
    XCTAssertEqual(ids.count, Set(ids).count)
    XCTAssertEqual(AnnotateToolbarCollapsibleItem.family(.shape).rawValue, "family.shape")
    XCTAssertEqual(AnnotateToolbarCollapsibleItem.tool(.stamp).rawValue, "tool.stamp")
  }

  func testDragAcrossDividerPinsAndUnpinsSlots() {
    let initial = AnnotateToolbarLayout.default
    let dividerIndex = initial.pinned.count
    let measureIndex = dividerIndex + 1 + (initial.overflow.firstIndex(of: .tool(.measure)) ?? 0)
    let afterPin = AnnotateToolbarCustomizeSheet.layoutAfterMoving(
      current: initial,
      from: IndexSet(integer: measureIndex),
      to: 2
    )
    XCTAssertEqual(afterPin.pinned.count, initial.pinned.count + 1)
    XCTAssertEqual(afterPin.pinned[2], .tool(.measure))
    XCTAssertFalse(afterPin.overflow.contains(.tool(.measure)))

    let afterUnpin = AnnotateToolbarCustomizeSheet.layoutAfterMoving(
      current: afterPin,
      from: IndexSet(integer: 2),
      to: afterPin.pinned.count + 1
    )
    XCTAssertEqual(afterUnpin, initial)
  }

  func testDraggingLastPinnedSlotBelowDividerIsIgnored() {
    let single = AnnotateToolbarLayout(pinned: [.family(.text)])
    let result = AnnotateToolbarCustomizeSheet.layoutAfterMoving(
      current: single,
      from: IndexSet(integer: 0),
      to: 2
    )
    XCTAssertEqual(result, single)
  }

  func testSlotCapacitySupportsAddingPinnedToolsWhenWidthAllows() {
    let wideWidth: CGFloat = 650
    let capacity = AnnotateToolbarCollapseLayout.slotCapacity(availableWidth: wideWidth)
    XCTAssertGreaterThanOrEqual(capacity, AnnotateToolbarCollapsibleItem.allItems.count)

    let eightItems = AnnotateToolbarLayout.default.pinned + [.tool(.measure)]
    XCTAssertEqual(
      AnnotateToolbarCollapseLayout.visibleCount(items: eightItems, availableWidth: wideWidth),
      eightItems.count
    )
    XCTAssertEqual(
      AnnotateToolbarCollapseLayout.visibleCount(items: eightItems, availableWidth: 10),
      0
    )
  }

  // MARK: - Capture Markup toolbar side

  private let containerSize = CGSize(width: 1512, height: 982)

  private func toolbarTop(for rect: CGRect, preferredSide: InlineAreaVerticalSide) -> CGFloat {
    let placement = InlineAreaControlGeometry.placement(
      for: rect,
      containerSize: containerSize,
      showsProperties: false,
      propertiesContentWidth: 0,
      controlInsets: .zero,
      preferredSide: preferredSide
    )
    return placement.toolbarCenter.y - InlineAreaLayout.toolbarHeight / 2
  }

  func testPreferredBelowPlacesToolbarBelowWhenThereIsRoom() {
    let rect = CGRect(x: 120, y: 200, width: 900, height: 300)
    XCTAssertEqual(toolbarTop(for: rect, preferredSide: .below), rect.maxY + InlineAreaLayout.selectionGap, accuracy: 0.0001)
  }

  func testPreferredBelowFallsBackAboveWhenNoRoomBelow() {
    let rect = CGRect(x: 120, y: 400, width: 900, height: containerSize.height - 400 - 4)
    let top = toolbarTop(for: rect, preferredSide: .below)
    XCTAssertEqual(top + InlineAreaLayout.toolbarHeight, rect.minY - InlineAreaLayout.selectionGap, accuracy: 0.0001)
  }

  func testPreferredAboveFallsBackBelowWhenNoRoomAbove() {
    let rect = CGRect(x: 120, y: 4, width: 900, height: 300)
    XCTAssertEqual(toolbarTop(for: rect, preferredSide: .above), rect.maxY + InlineAreaLayout.selectionGap, accuracy: 0.0001)
  }

  // MARK: - Capture Markup inline toolbar layout (Scheme A)

  func testInlineDefaultPinsPrimaryToolsAndOverflowsAdvancedTools() {
    let layout = InlineAnnotateToolbarLayout.default
    XCTAssertEqual(layout.pinned, InlineAnnotateToolbarLayout.defaultTools)
    XCTAssertEqual(layout.overflow, [.spotlight] + AnnotationToolType.advancedTools)
    XCTAssertEqual(layout.displayGroups.count, 3)
    XCTAssertEqual(layout.displayGroups[0], [.selection])
  }

  func testInlineLayoutDropsUnknownNonDrawableAndDuplicateIDs() {
    let layout = InlineAnnotateToolbarLayout(rawIDs: [
      "selection",
      "crop",
      "magnifier",
      "gone",
      "rectangle",
      "magnifier"
    ])
    XCTAssertEqual(layout.pinned, [.magnifier, .rectangle])
    XCTAssertEqual(layout.displayGroups, [[.selection], [.magnifier, .rectangle]])
  }

  func testInlineLayoutEmptyOrInvalidInputFallsBackToDefault() {
    XCTAssertEqual(InlineAnnotateToolbarLayout(rawIDs: []), .default)
    XCTAssertEqual(InlineAnnotateToolbarLayout(rawIDs: ["selection", "unknown"]), .default)
    XCTAssertEqual(InlineAnnotateToolbarLayout(rawValue: ""), .default)
  }

  func testInlineLayoutPinnedAndOverflowPartitionDrawableTools() {
    let layouts = [
      InlineAnnotateToolbarLayout.default,
      InlineAnnotateToolbarLayout(pinned: [.watermark, .arrow, .blur]),
      InlineAnnotateToolbarLayout(pinned: AnnotationToolType.drawableTools.reversed())
    ]
    for layout in layouts {
      let combined = layout.pinned + layout.overflow
      XCTAssertEqual(combined.count, AnnotationToolType.drawableTools.count)
      XCTAssertEqual(Set(combined), Set(AnnotationToolType.drawableTools))
    }
  }

  func testInlineLayoutRoundTripsRawValueAndMovesAcrossDivider() {
    let custom = InlineAnnotateToolbarLayout(pinned: [.rectangle, .arrow, .magnifier])
    XCTAssertEqual(InlineAnnotateToolbarLayout(rawValue: custom.rawValue), custom)
    XCTAssertEqual(custom.rawValue, "rectangle,arrow,magnifier|actions:pin,ocr,record_video,beautify")

    let initial = InlineAnnotateToolbarLayout.default
    let dividerIndex = initial.pinned.count
    let watermarkIndex = dividerIndex + 1 + (initial.overflow.firstIndex(of: .watermark) ?? 0)
    let afterPin = InlineAnnotateToolbarCustomizeSheet.layoutAfterMoving(
      current: initial,
      from: IndexSet(integer: watermarkIndex),
      to: 0
    )
    XCTAssertEqual(afterPin.pinned.first, .watermark)
    XCTAssertFalse(afterPin.overflow.contains(.watermark))

    let single = InlineAnnotateToolbarLayout(pinned: [.arrow])
    let unchanged = InlineAnnotateToolbarCustomizeSheet.layoutAfterMoving(
      current: single,
      from: IndexSet(integer: 0),
      to: 2
    )
    XCTAssertEqual(unchanged, single)
  }

  func testInlinePlacementWidthShrinksWhenFewerToolsArePinned() {
    let rect = CGRect(x: 200, y: 200, width: 600, height: 300)
    let compactLayout = InlineAnnotateToolbarLayout(pinned: [.rectangle, .arrow, .text])
    let defaultPlacement = InlineAreaControlGeometry.placement(
      for: rect,
      containerSize: containerSize,
      showsProperties: false,
      propertiesContentWidth: 0,
      controlInsets: .zero,
      toolbarLayout: .default
    )
    let compactPlacement = InlineAreaControlGeometry.placement(
      for: rect,
      containerSize: containerSize,
      showsProperties: false,
      propertiesContentWidth: 0,
      controlInsets: .zero,
      toolbarLayout: compactLayout
    )
    XCTAssertLessThan(compactPlacement.toolbarWidth, defaultPlacement.toolbarWidth)
  }

  func testAnnotateWindowPreferredSizeAdaptsToSmallMediumLargeImagesAndSidebar() {
    let screenSize = CGSize(width: 1440, height: 900)

    let smallNoSidebar = AnnotateWindowController.preferredWindowSize(
      for: CGSize(width: 240, height: 140),
      visibleScreenSize: screenSize,
      showsSidebar: false
    )
    XCTAssertEqual(smallNoSidebar.width, 640)
    XCTAssertEqual(smallNoSidebar.height, 420)

    let mediumNoSidebar = AnnotateWindowController.preferredWindowSize(
      for: CGSize(width: 700, height: 420),
      visibleScreenSize: screenSize,
      showsSidebar: false
    )
    XCTAssertEqual(mediumNoSidebar.width, 796)
    XCTAssertEqual(mediumNoSidebar.height, 556)

    let mediumWithSidebar = AnnotateWindowController.preferredWindowSize(
      for: CGSize(width: 700, height: 420),
      visibleScreenSize: screenSize,
      showsSidebar: true
    )
    XCTAssertEqual(mediumWithSidebar.width, 1076)
    XCTAssertEqual(mediumWithSidebar.height, 556)

    let largeClamped = AnnotateWindowController.preferredWindowSize(
      for: CGSize(width: 3840, height: 2160),
      visibleScreenSize: screenSize,
      showsSidebar: true
    )
    XCTAssertLessThanOrEqual(largeClamped.width, 1240)
    XCTAssertLessThanOrEqual(largeClamped.height, 820)
    XCTAssertLessThanOrEqual(largeClamped.width, floor(screenSize.width * 0.86))
    XCTAssertLessThanOrEqual(largeClamped.height, floor(screenSize.height * 0.86))
  }

  func testInlineDefaultToolbarFoldsVariantsIntoFamilySlotsLikeAnnotateWindow() {
    let slots = InlineAnnotateToolbarLayout.default.displaySlotGroups.flatMap { $0 }
    XCTAssertEqual(slots, [
      .tool(.selection),
      .family(.shape), .family(.line),
      .tool(.text), .tool(.blur), .tool(.counter), .family(.draw),
    ])
  }

  func testInlineLayoutCustomizesActionsAndKeepsOldSavesOnDefaults() {
    XCTAssertEqual(InlineAnnotateToolbarLayout.default.pinnedActions, [.pin, .recognizeText, .recordVideo, .beautify])
    XCTAssertTrue(InlineAnnotateToolbarLayout.default.overflow.contains(.spotlight))
    XCTAssertEqual(
      Set(InlineAnnotateToolbarLayout.default.overflowActions),
      [.recordGIF, .scrollingCapture, .translate]
    )
    // A string saved before actions existed keeps its tools and gets the default actions.
    let legacy = InlineAnnotateToolbarLayout(rawValue: "arrow,text")
    XCTAssertEqual(legacy?.pinned, [.arrow, .text])
    XCTAssertEqual(legacy?.pinnedActions, InlineAnnotateAction.defaultPinned)
    // Pinning video and unpinning everything else round-trips, including an empty action list.
    let custom = InlineAnnotateToolbarLayout.default.withPinnedActions([.recordVideo, .translate])
    XCTAssertEqual(InlineAnnotateToolbarLayout(rawValue: custom.rawValue), custom)
    let none = InlineAnnotateToolbarLayout.default.withPinnedActions([])
    XCTAssertEqual(InlineAnnotateToolbarLayout(rawValue: none.rawValue)?.pinnedActions, [])
    // Changing tools keeps the actions.
    XCTAssertEqual(custom.withPinned([.blur]).pinnedActions, [.recordVideo, .translate])
  }
}
