//
//  TextCaptureContinuousSessionTests.swift
//  RockshotTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Rockshot

struct TextCaptureContinuousSessionTests {
  @Test func unpinnedCapturesRecallWithinWindowWithoutAutoExpanding() {
    var state = TextCaptureStreamState(maxEntries: 20, unpinnedRecallWindow: 300)
    let base = Date(timeIntervalSince1970: 1_000)

    let first = TextCaptureStreamEntry(
      capturedAt: base,
      captureRect: CGRect(x: 10, y: 20, width: 100, height: 40),
      sourceText: "First"
    )
    let second = TextCaptureStreamEntry(
      capturedAt: base.addingTimeInterval(60),
      captureRect: CGRect(x: 30, y: 40, width: 120, height: 50),
      sourceText: "Second"
    )

    state.record(first, isPinned: false, now: base)
    state.record(second, isPinned: false, now: base.addingTimeInterval(60))

    #expect(state.entries.count == 2)
    #expect(state.activeIndex == 1)
    #expect(state.isStreamExpanded == false)
    #expect(state.lastCaptureRect == second.captureRect)
  }

  @Test func unpinnedCapturePrunesEntriesOlderThanWindow() {
    var state = TextCaptureStreamState(maxEntries: 20, unpinnedRecallWindow: 300)
    let base = Date(timeIntervalSince1970: 1_000)

    state.record(
      TextCaptureStreamEntry(capturedAt: base, sourceText: "Expired"),
      isPinned: false,
      now: base
    )
    state.record(
      TextCaptureStreamEntry(capturedAt: base.addingTimeInterval(301), sourceText: "Fresh"),
      isPinned: false,
      now: base.addingTimeInterval(301)
    )

    #expect(state.entries.count == 1)
    #expect(state.activeEntry?.sourceText == "Fresh")
    #expect(state.activeIndex == 0)
  }

  @Test func pinnedSecondCaptureAutoExpandsStreamAndKeepsOlderEntries() {
    var state = TextCaptureStreamState(maxEntries: 20, unpinnedRecallWindow: 300)
    let base = Date(timeIntervalSince1970: 1_000)

    state.record(
      TextCaptureStreamEntry(capturedAt: base, sourceText: "Old"),
      isPinned: true,
      now: base
    )
    state.record(
      TextCaptureStreamEntry(capturedAt: base.addingTimeInterval(900), sourceText: "New"),
      isPinned: true,
      now: base.addingTimeInterval(900)
    )

    #expect(state.entries.count == 2)
    #expect(state.isStreamExpanded == true)
    #expect(state.combinedSourceText() == "Old\n\nNew")
  }

  @Test func navigationClampsAtBoundsAndMergeExpands() {
    var state = TextCaptureStreamState()
    state.record(TextCaptureStreamEntry(sourceText: "One"), isPinned: false)
    state.record(TextCaptureStreamEntry(sourceText: "Two"), isPinned: false)
    state.record(TextCaptureStreamEntry(sourceText: "Three"), isPinned: false)

    #expect(state.navigateNext()?.sourceText == "Three")
    #expect(state.navigatePrevious()?.sourceText == "Two")
    #expect(state.navigatePrevious()?.sourceText == "One")
    #expect(state.navigatePrevious()?.sourceText == "One")

    state.expandMergedStream()
    #expect(state.isStreamExpanded == true)
  }

  @Test func removeMiddleEntryAdjustsActiveIndexAndCollapsesWhenSingle() {
    var state = TextCaptureStreamState()
    let e1 = TextCaptureStreamEntry(sourceText: "1")
    let e2 = TextCaptureStreamEntry(sourceText: "2")
    let e3 = TextCaptureStreamEntry(sourceText: "3")
    state.record(e1, isPinned: true)
    state.record(e2, isPinned: true)
    state.record(e3, isPinned: true)

    #expect(state.activeIndex == 2)
    let afterRemovingMiddle = state.removeEntry(id: e2.id)
    #expect(afterRemovingMiddle?.sourceText == "3")
    #expect(state.activeIndex == 1)
    #expect(state.isStreamExpanded == true)

    _ = state.removeEntry(id: e1.id)
    #expect(state.entries.count == 1)
    #expect(state.activeIndex == 0)
    #expect(state.isStreamExpanded == false)
  }

  @Test func clearRemovesEntriesWhilePreservingLastCaptureRect() {
    var state = TextCaptureStreamState()
    let rect = CGRect(x: 100, y: 200, width: 320, height: 180)
    state.record(
      TextCaptureStreamEntry(captureRect: rect, sourceText: "Keep rect"),
      isPinned: true
    )
    state.clear()

    #expect(state.entries.isEmpty)
    #expect(state.activeIndex == 0)
    #expect(state.isStreamExpanded == false)
    #expect(state.lastCaptureRect == rect)
  }

  @Test func batchPreservesOrderAndCombinesTranslatedText() {
    var state = TextCaptureStreamState()
    let firstRect = CGRect(x: 10, y: 10, width: 80, height: 40)
    let lastRect = CGRect(x: 200, y: 10, width: 80, height: 40)

    state.recordBatch([
      TextCaptureStreamEntry(captureRect: firstRect, sourceText: "A", translatedText: "甲"),
      TextCaptureStreamEntry(captureRect: lastRect, sourceText: "B", translatedText: "乙"),
      TextCaptureStreamEntry(captureRect: nil, sourceText: "C", translatedText: nil),
    ])

    #expect(state.entries.count == 3)
    #expect(state.isStreamExpanded == true)
    #expect(state.lastCaptureRect == lastRect)
    #expect(state.combinedSourceText() == "A\n\nB\n\nC")
    #expect(state.combinedTranslatedText() == "甲\n\n乙")
  }
}
