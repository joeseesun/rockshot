//
//  InlineAreaAnnotateSessionTests.swift
//  RockshotTests
//
//  Unit tests for InlineAreaAnnotateSession coordinate conversion helpers.
//

import AppKit
import CoreGraphics
import XCTest
@testable import Rockshot

final class InlineAreaAnnotateSessionTests: XCTestCase {

  // MARK: - desktopFrame

  func testDesktopFrame_unionsScreenFrames() {
    let frames = [
      CGRect(x: 0, y: 0, width: 1000, height: 600),
      CGRect(x: 1000, y: 100, width: 800, height: 500)
    ]
    let desktop = InlineAreaAnnotateSession.desktopFrame(for: frames)
    XCTAssertEqual(desktop.minX, 0)
    XCTAssertEqual(desktop.maxX, 1800)
    XCTAssertEqual(desktop.minY, 0)
    XCTAssertEqual(desktop.maxY, 600)
  }

  // MARK: - localFrame / screenRect / localRect

  func testLocalFrame_convertsScreenToLocal() {
    let desktop = CGRect(x: 0, y: 0, width: 2000, height: 1200)
    let screen = CGRect(x: 1000, y: 100, width: 800, height: 500)
    let local = InlineAreaAnnotateSession.localFrame(for: screen, in: desktop)
    XCTAssertEqual(local.minX, 1000)
    XCTAssertEqual(local.minY, 600) // desktop.maxY - screen.maxY = 1200 - 600
    XCTAssertEqual(local.width, 800)
    XCTAssertEqual(local.height, 500)
  }

  func testScreenRect_convertsLocalToScreen() {
    let desktop = CGRect(x: 0, y: 0, width: 2000, height: 1200)
    let local = CGRect(x: 1000, y: 600, width: 800, height: 500)
    let screen = InlineAreaAnnotateSession.screenRect(for: local, in: desktop)
    XCTAssertEqual(screen.minX, 1000)
    XCTAssertEqual(screen.minY, 100) // desktop.maxY - local.maxY = 1200 - 1100
    XCTAssertEqual(screen.width, 800)
    XCTAssertEqual(screen.height, 500)
  }

  func testLocalRect_roundTrips() {
    let desktop = CGRect(x: 0, y: 0, width: 2000, height: 1200)
    let screen = CGRect(x: 500, y: 200, width: 400, height: 300)
    let local = InlineAreaAnnotateSession.localFrame(for: screen, in: desktop)
    let back = InlineAreaAnnotateSession.screenRect(for: local, in: desktop)
    XCTAssertEqual(back.minX, screen.minX, accuracy: 0.001)
    XCTAssertEqual(back.minY, screen.minY, accuracy: 0.001)
    XCTAssertEqual(back.width, screen.width, accuracy: 0.001)
    XCTAssertEqual(back.height, screen.height, accuracy: 0.001)
  }

  // MARK: - text editor display

  func testDisplayIDContaining_picksDisplayUnderTextAcrossTwoScreens() {
    // Selection spans two side-by-side displays; image is 1000x400, selection is 1000x400 at x=500.
    let frames: [(CGDirectDisplayID, CGRect)] = [
      (1, CGRect(x: 0, y: 0, width: 1000, height: 1000)),
      (2, CGRect(x: 1000, y: 0, width: 1000, height: 1000)),
    ]
    let selection = CGRect(x: 500, y: 100, width: 1000, height: 400)
    let size = CGSize(width: 1000, height: 400)
    let leftText = CGRect(x: 100, y: 300, width: 80, height: 40)   // maps to x ≈ 640
    let rightText = CGRect(x: 800, y: 20, width: 80, height: 40)   // maps to x ≈ 1340
    XCTAssertEqual(InlineAreaAnnotateSession.displayID(
      containing: leftText, imageSize: size, selectionRect: selection, displayFrames: frames), 1)
    XCTAssertEqual(InlineAreaAnnotateSession.displayID(
      containing: rightText, imageSize: size, selectionRect: selection, displayFrames: frames), 2)
  }

  func testDisplayIDContaining_flipsImageYIntoTopLeftDesktopSpace() {
    // Stacked displays: 1 on top, 2 below. Image y is bottom-left, desktop-local y is top-left.
    let frames: [(CGDirectDisplayID, CGRect)] = [
      (1, CGRect(x: 0, y: 0, width: 1000, height: 500)),
      (2, CGRect(x: 0, y: 500, width: 1000, height: 500)),
    ]
    let selection = CGRect(x: 0, y: 300, width: 1000, height: 400)
    let size = CGSize(width: 1000, height: 400)
    let nearImageTop = CGRect(x: 400, y: 350, width: 40, height: 20)   // high image y = top on screen
    let nearImageBottom = CGRect(x: 400, y: 10, width: 40, height: 20)
    XCTAssertEqual(InlineAreaAnnotateSession.displayID(
      containing: nearImageTop, imageSize: size, selectionRect: selection, displayFrames: frames), 1)
    XCTAssertEqual(InlineAreaAnnotateSession.displayID(
      containing: nearImageBottom, imageSize: size, selectionRect: selection, displayFrames: frames), 2)
  }

  // MARK: - displayIDsIntersecting

  func testDisplayIDsIntersecting_findsIntersecting() {
    let frames: [CGDirectDisplayID: CGRect] = [
      1: CGRect(x: 0, y: 0, width: 1000, height: 600),
      2: CGRect(x: 1000, y: 0, width: 800, height: 600)
    ]
    let rect = CGRect(x: 1100, y: 100, width: 200, height: 200)
    let ids = InlineAreaAnnotateSession.displayIDsIntersecting(rect, screenFramesByDisplayID: frames)
    XCTAssertEqual(ids.count, 1)
    XCTAssertTrue(ids.contains(2))
  }

  func testDisplayIDsIntersecting_emptyWhenNoOverlap() {
    let frames: [CGDirectDisplayID: CGRect] = [
      1: CGRect(x: 0, y: 0, width: 100, height: 100)
    ]
    let rect = CGRect(x: 200, y: 200, width: 50, height: 50)
    let ids = InlineAreaAnnotateSession.displayIDsIntersecting(rect, screenFramesByDisplayID: frames)
    XCTAssertTrue(ids.isEmpty)
  }

  // MARK: - primaryDisplayID

  func testPrimaryDisplayID_returnsLargestOverlap() {
    let frames: [CGDirectDisplayID: CGRect] = [
      1: CGRect(x: 0, y: 0, width: 1000, height: 600),
      2: CGRect(x: 1000, y: 0, width: 800, height: 600)
    ]
    let rect = CGRect(x: 1050, y: 100, width: 400, height: 400)
    let id = InlineAreaAnnotateSession.primaryDisplayID(
      for: rect,
      screenFramesByDisplayID: frames,
      fallback: 99
    )
    XCTAssertEqual(id, 2)
  }

  func testPrimaryDisplayID_usesFallbackWhenNoOverlap() {
    let frames: [CGDirectDisplayID: CGRect] = [
      1: CGRect(x: 0, y: 0, width: 100, height: 100)
    ]
    let rect = CGRect(x: 200, y: 200, width: 50, height: 50)
    let id = InlineAreaAnnotateSession.primaryDisplayID(
      for: rect,
      screenFramesByDisplayID: frames,
      fallback: 99
    )
    XCTAssertEqual(id, 99)
  }

  // MARK: - Shortcut matching

  func testInlineShortcutMatchersRecognizeCommandSaveAndCopy() throws {
    let save = try makeKeyEvent(keyCode: 1, characters: "s", flags: .command)
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)

    XCTAssertTrue(InlineAreaAnnotateSession.matchesCommandSaveShortcut(save))
    XCTAssertTrue(InlineAreaAnnotateSession.matchesCommandCopyShortcut(copy))
  }

  func testInlineCopyShortcutRequiresPlainCommandModifier() throws {
    let shiftCopy = try makeKeyEvent(keyCode: 8, characters: "C", flags: [.command, .shift])
    let optionCopy = try makeKeyEvent(keyCode: 8, characters: "c", flags: [.command, .option])
    let capsLockCopy = try makeKeyEvent(keyCode: 8, characters: "c", flags: [.command, .capsLock])

    XCTAssertFalse(InlineAreaAnnotateSession.matchesCommandCopyShortcut(shiftCopy))
    XCTAssertFalse(InlineAreaAnnotateSession.matchesCommandCopyShortcut(optionCopy))
    XCTAssertTrue(InlineAreaAnnotateSession.matchesCommandCopyShortcut(capsLockCopy))
  }

  func testInlineCopyShortcutRequiresLocalEventOrKeyWindow() throws {
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)

    XCTAssertTrue(InlineAreaAnnotateSession.shouldHandleCommandCopyShortcut(
      copy,
      isLocalEvent: true,
      hasTextResponder: false,
      hasKeyWindow: false
    ))
    XCTAssertTrue(InlineAreaAnnotateSession.shouldHandleCommandCopyShortcut(
      copy,
      isLocalEvent: false,
      hasTextResponder: false,
      hasKeyWindow: true
    ))
    XCTAssertFalse(InlineAreaAnnotateSession.shouldHandleCommandCopyShortcut(
      copy,
      isLocalEvent: false,
      hasTextResponder: false,
      hasKeyWindow: false
    ))
    XCTAssertFalse(InlineAreaAnnotateSession.shouldHandleCommandCopyShortcut(
      copy,
      isLocalEvent: true,
      hasTextResponder: true,
      hasKeyWindow: true
    ))
  }

  func testInlineKeyActionKeepsTextCopyNative() throws {
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: copy,
        source: .local,
        phase: .annotating,
        hasTextResponder: true,
        hasKeyWindow: true
      ),
      .passThrough
    )
  }

  func testAnnotateObjectShortcutsRouteOnlyPlainCommandKeyDown() throws {
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)
    let layoutAwareCopy = try makeKeyEvent(keyCode: 99, characters: "c", flags: .command)
    let keyCodeFallbackCopy = try makeKeyEvent(keyCode: 8, characters: "", flags: .command)
    let mismatchedKeyCode = try makeKeyEvent(keyCode: 8, characters: "x", flags: .command)
    let paste = try makeKeyEvent(keyCode: 9, characters: "v", flags: .command)
    let duplicate = try makeKeyEvent(keyCode: 2, characters: "d", flags: .command)
    let shiftCopy = try makeKeyEvent(keyCode: 8, characters: "C", flags: [.command, .shift])
    let keyUp = try makeKeyEvent(type: .keyUp, keyCode: 8, characters: "c", flags: .command)

    XCTAssertEqual(AnnotateWindow.annotationObjectShortcut(for: copy, isTextInputActive: false), .copy)
    XCTAssertEqual(AnnotateWindow.annotationObjectShortcut(for: layoutAwareCopy, isTextInputActive: false), .copy)
    XCTAssertEqual(AnnotateWindow.annotationObjectShortcut(for: keyCodeFallbackCopy, isTextInputActive: false), .copy)
    XCTAssertNil(AnnotateWindow.annotationObjectShortcut(for: mismatchedKeyCode, isTextInputActive: false))
    XCTAssertEqual(AnnotateWindow.annotationObjectShortcut(for: paste, isTextInputActive: false), .paste)
    XCTAssertEqual(AnnotateWindow.annotationObjectShortcut(for: duplicate, isTextInputActive: false), .duplicate)
    XCTAssertNil(AnnotateWindow.annotationObjectShortcut(for: shiftCopy, isTextInputActive: false))
    XCTAssertNil(AnnotateWindow.annotationObjectShortcut(for: keyUp, isTextInputActive: false))
  }

  func testAnnotateObjectShortcutsKeepTextAndInputFieldCommandsNative() throws {
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)
    let paste = try makeKeyEvent(keyCode: 9, characters: "v", flags: .command)
    let duplicate = try makeKeyEvent(keyCode: 2, characters: "d", flags: .command)

    XCTAssertNil(AnnotateWindow.annotationObjectShortcut(for: copy, isTextInputActive: true))
    XCTAssertNil(AnnotateWindow.annotationObjectShortcut(for: paste, isTextInputActive: true))
    XCTAssertNil(AnnotateWindow.annotationObjectShortcut(for: duplicate, isTextInputActive: true))
  }

  @MainActor
  func testAnnotateWindowConsumesCopyAndDuplicateWhenNothingIsSelected() throws {
    try skipIfRunningInCI(
      "Exercises NSWindow key-equivalent routing, which is unreliable on headless CI runners"
    )
    let state = AnnotateState()
    let window = AnnotateWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600))
    window.interactionState = state
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)
    let duplicate = try makeKeyEvent(keyCode: 2, characters: "d", flags: .command)

    XCTAssertTrue(window.performKeyEquivalent(with: copy))
    XCTAssertTrue(window.performKeyEquivalent(with: duplicate))
    XCTAssertFalse(state.canUndo)
  }

  func testInlineKeyActionGatesGlobalCopyByKeyWindow() throws {
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: copy,
        source: .global,
        phase: .annotating,
        hasTextResponder: false,
        hasKeyWindow: false
      ),
      .passThrough
    )
    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: copy,
        source: .global,
        phase: .annotating,
        hasTextResponder: false,
        hasKeyWindow: true
      ),
      .copyCurrentImage
    )
  }

  func testInlineKeyAction_plainCDuringSelecting_returnsCopyMagnifierColor() throws {
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: [])

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: copy,
        source: .local,
        phase: .selecting,
        hasTextResponder: false,
        hasKeyWindow: true
      ),
      .copyMagnifierColor
    )
  }

  func testInlineKeyAction_modifiedCDuringSelecting_passesThrough() throws {
    let commandC = try makeKeyEvent(keyCode: 8, characters: "c", flags: .command)

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: commandC,
        source: .local,
        phase: .selecting,
        hasTextResponder: false,
        hasKeyWindow: true
      ),
      .passThrough
    )
  }

  func testInlineKeyAction_plainCDuringAnnotating_isUnaffected() throws {
    // The magnifier only exists during `.selecting`; once annotating, plain "C" must not be
    // swallowed (it still falls through to `.passThrough` as before this feature existed).
    let copy = try makeKeyEvent(keyCode: 8, characters: "c", flags: [])

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: copy,
        source: .local,
        phase: .annotating,
        hasTextResponder: false,
        hasKeyWindow: true
      ),
      .passThrough
    )
  }

  func testInlineKeyActionKeepsSaveWhileTextEditing() throws {
    let save = try makeKeyEvent(keyCode: 1, characters: "s", flags: .command)

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: save,
        source: .local,
        phase: .annotating,
        hasTextResponder: true,
        hasKeyWindow: true
      ),
      .finish
    )
  }

  func testInlineKeyActionResetsMoveModifierWhileTextEditing() throws {
    let spaceUp = try makeKeyEvent(type: .keyUp, keyCode: 49, characters: " ", flags: [])

    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: spaceUp,
        source: .local,
        phase: .annotating,
        hasTextResponder: true,
        hasKeyWindow: true
      ),
      .resetMoveModifierAndPassThrough
    )
  }

  func testInlineShortcutMatchersIgnoreKeyUpEvents() throws {
    let saveKeyUp = try makeKeyEvent(type: .keyUp, keyCode: 1, characters: "s", flags: .command)
    let copyKeyUp = try makeKeyEvent(type: .keyUp, keyCode: 8, characters: "c", flags: .command)

    XCTAssertFalse(InlineAreaAnnotateSession.matchesCommandSaveShortcut(saveKeyUp))
    XCTAssertFalse(InlineAreaAnnotateSession.matchesCommandCopyShortcut(copyKeyUp))
  }

  func testInlineShortcutMatchersPreserveFinishCancelAndMoveKeys() throws {
    let returnKey = try makeKeyEvent(keyCode: 36, characters: "\r", flags: [])
    let escapeKey = try makeKeyEvent(keyCode: 53, characters: "\u{1b}", flags: [])
    let spaceDown = try makeKeyEvent(keyCode: 49, characters: " ", flags: [])
    let spaceUp = try makeKeyEvent(type: .keyUp, keyCode: 49, characters: " ", flags: [])

    XCTAssertTrue(InlineAreaAnnotateSession.matchesFinishShortcut(returnKey))
    XCTAssertTrue(InlineAreaAnnotateSession.matchesCancelShortcut(escapeKey))
    XCTAssertTrue(InlineAreaAnnotateSession.matchesMoveModifierKey(spaceDown))
    XCTAssertTrue(InlineAreaAnnotateSession.matchesMoveModifierKey(spaceUp))
  }

  func testGlobalEscapeCancelsEvenWhenOrphanedTextResponderRemainsAfterFocusLoss() throws {
    let escapeKey = try makeKeyEvent(keyCode: 53, characters: "\u{1b}", flags: [])

    // Local Escape while key window is editing text passes through to NSTextView.
    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: escapeKey,
        source: .local,
        phase: .annotating,
        hasTextResponder: true,
        hasKeyWindow: true
      ),
      .passThrough
    )

    // Global Escape (another app stole focus) or non-key panel must cancel the .screenSaver overlay.
    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: escapeKey,
        source: .global,
        phase: .annotating,
        hasTextResponder: true,
        hasKeyWindow: true
      ),
      .cancel
    )
    XCTAssertEqual(
      InlineAreaAnnotateSession.keyAction(
        for: escapeKey,
        source: .local,
        phase: .annotating,
        hasTextResponder: true,
        hasKeyWindow: false
      ),
      .cancel
    )
  }

  private func makeKeyEvent(
    type: NSEvent.EventType = .keyDown,
    keyCode: UInt16,
    characters: String,
    flags: NSEvent.ModifierFlags
  ) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(
      with: type,
      location: .zero,
      modifierFlags: flags,
      timestamp: 0,
      windowNumber: 0,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters.lowercased(),
      isARepeat: false,
      keyCode: keyCode
    ))
  }

  // MARK: - Selection pointer location

  /// Regression: during a drag, the session's local monitor consumes `.leftMouseDragged`
  /// before SwiftUI's gesture sees it, so mid-drag pointer updates arrive ONLY through
  /// these session calls. Pointer-positioned chrome (drawn crosshair, magnifier) reads
  /// `selectionPointerLocation` — it must track every `updateSelection` call or the
  /// crosshair freezes at the drag-start point (⌘⇧7 stuck-crosshair bug).
  @MainActor
  func testUpdateSelectionPublishesPointerLocation() throws {
    let session = try makeSelectionSession()
    session.beginSelection(at: CGPoint(x: 100, y: 100))
    XCTAssertEqual(session.selectionPointerLocation, CGPoint(x: 100, y: 100))

    for point in [CGPoint(x: 150, y: 180), CGPoint(x: 400, y: 500), CGPoint(x: 60, y: 40)] {
      session.updateSelection(to: point)
      XCTAssertEqual(session.selectionPointerLocation, point)
    }

    // Tears down the drag local monitor installed by `beginSelection`.
    session.cancel()
  }

  @MainActor
  func testEndSelectionClearsPointerLocation() throws {
    let session = try makeSelectionSession()
    session.beginSelection(at: CGPoint(x: 100, y: 100))
    // Below the 5×5 minimum: the selection is discarded and the session stays `.selecting`.
    session.endSelection(at: CGPoint(x: 102, y: 102))
    XCTAssertNil(session.selectionPointerLocation)
    XCTAssertNil(session.selectionRect)
    XCTAssertEqual(session.phase, .selecting)
  }

  /// Regression (macOS 27): hover events stopped after the seeded first position, freezing
  /// crosshair/bubble/magnifier at the trigger point. The polling tick must publish the real
  /// pointer position without any hover event.
  @MainActor
  func testPointerTrackingTickPublishesPointerWithoutHoverEvents() throws {
    let session = try makeSelectionSession()
    // desktopFrame is (0, 0, 800, 600): screen (200, 100) → local (200, 500).
    session.handlePointerTrackingTick(screenPoint: CGPoint(x: 200, y: 100))
    XCTAssertEqual(session.selectionPointerLocation, CGPoint(x: 200, y: 500))

    session.handlePointerTrackingTick(screenPoint: CGPoint(x: 650, y: 420))
    XCTAssertEqual(session.selectionPointerLocation, CGPoint(x: 650, y: 180))

    // A hover `.ended` clears it; the next tick restores it even without movement.
    session.selectionPointerLocation = nil
    session.handlePointerTrackingTick(screenPoint: CGPoint(x: 650, y: 420))
    XCTAssertEqual(session.selectionPointerLocation, CGPoint(x: 650, y: 180))
    session.cancel()
  }

  @MainActor
  func testPointerTrackingTickFillsInStalledDrag() throws {
    let session = try makeSelectionSession()
    session.beginSelection(at: CGPoint(x: 100, y: 100))
    session.handlePointerTrackingTick(screenPoint: CGPoint(x: 300, y: 300)) // local (300, 300)
    XCTAssertEqual(session.selectionPointerLocation, CGPoint(x: 300, y: 300))
    XCTAssertEqual(session.selectionRect, CGRect(x: 100, y: 100, width: 200, height: 200))
    session.cancel()
  }

  @MainActor
  func testPointerTrackingTickIsInertAfterSelectingPhase() throws {
    let session = try makeSelectionSession()
    session.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    XCTAssertEqual(session.phase, .annotating)
    session.handlePointerTrackingTick(screenPoint: CGPoint(x: 200, y: 100))
    XCTAssertNil(session.selectionPointerLocation)
    session.cancel()
  }

  func testClosesAfterCopyDefaultsToTrueAndRespectsPreference() {
    let suite = "InlineAreaAnnotateSessionTests.closesAfterCopy.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    XCTAssertTrue(InlineAreaAnnotateSession.closesAfterCopy(defaults: defaults))
    defaults.set(false, forKey: PreferencesKeys.annotateCloseAfterInlineCopy)
    XCTAssertFalse(InlineAreaAnnotateSession.closesAfterCopy(defaults: defaults))
    defaults.set(true, forKey: PreferencesKeys.annotateCloseAfterInlineCopy)
    XCTAssertTrue(InlineAreaAnnotateSession.closesAfterCopy(defaults: defaults))
  }

  @MainActor
  func testCopyCurrentImageExitsSessionByDefaultAndRespectsDisabledOrKeepOpen() throws {
    let suite = "InlineAreaAnnotateSessionTests.copyExit.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    var completions: [CaptureResult] = []
    let defaultSession = try makeSelectionSession(defaults: defaults) { completions.append($0) }
    defaultSession.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    defaultSession.copyCurrentImage()
    XCTAssertEqual(completions.count, 1)
    if case .failure(.cancelled) = completions.first {
      // Expected silent exit without saving a file or triggering QuickAccess.
    } else {
      XCTFail("Expected .failure(.cancelled), got \(String(describing: completions.first))")
    }

    var keepOpenCompletions: [CaptureResult] = []
    let keepOpenSession = try makeSelectionSession(defaults: defaults) { keepOpenCompletions.append($0) }
    keepOpenSession.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    keepOpenSession.copyCurrentImage(keepOpen: true)
    XCTAssertTrue(keepOpenCompletions.isEmpty, "Holding Option (keepOpen: true) should keep the overlay open")
    keepOpenSession.cancel()

    defaults.set(false, forKey: PreferencesKeys.annotateCloseAfterInlineCopy)
    var disabledCompletions: [CaptureResult] = []
    let disabledSession = try makeSelectionSession(defaults: defaults) { disabledCompletions.append($0) }
    disabledSession.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    disabledSession.copyCurrentImage()
    XCTAssertTrue(disabledCompletions.isEmpty, "When preference is disabled, Copy should keep the overlay open")
    disabledSession.cancel()
  }

  @MainActor
  func testInlineInitialToolDefaultsToSelectionAndRespectsRememberPreference() throws {
    let suite = "InlineAreaAnnotateSessionTests.inlineTool.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    defaults.set(AnnotationToolType.arrow.rawValue, forKey: PreferencesKeys.annotateLastUsedTool)

    // Default behavior: unified startup tool starts in Selection mode (`rememberLastTool == false`).
    XCTAssertEqual(AnnotateToolPreference.initialTool(userDefaults: defaults), .selection)

    let defaultSession = try makeSelectionSession(defaults: defaults)
    defaultSession.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    XCTAssertEqual(defaultSession.state.selectedTool, .selection)
    defaultSession.cancel()

    // Opt-in: turning on the unified "Remember last tool" switch restores the last drawing tool.
    defaults.set(true, forKey: PreferencesKeys.annotateRememberLastTool)
    let rememberSession = try makeSelectionSession(defaults: defaults)
    rememberSession.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    XCTAssertEqual(rememberSession.state.selectedTool, .arrow)
    rememberSession.state.onToolActivated?(.blur)
    XCTAssertEqual(defaults.string(forKey: PreferencesKeys.annotateLastUsedTool), AnnotationToolType.blur.rawValue)
    rememberSession.cancel()
  }

  @MainActor
  func testSelectionCanvasDoubleClickCopiesAndExitsEvenWhenCloseAfterCopyIsDisabled() throws {
    let suite = "InlineAreaAnnotateSessionTests.doubleClick.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    defaults.set(false, forKey: PreferencesKeys.annotateCloseAfterInlineCopy)
    var completions: [CaptureResult] = []
    let session = try makeSelectionSession(defaults: defaults) { completions.append($0) }
    session.beginAnnotating(with: CGRect(x: 10, y: 10, width: 200, height: 100))
    XCTAssertEqual(session.state.selectedTool, .selection)

    session.state.onSelectionCanvasDoubleClick?()
    XCTAssertEqual(completions.count, 1)
    if case .failure(.cancelled) = completions.first {
      // Expected clean exit after copying.
    } else {
      XCTFail("Expected .failure(.cancelled), got \(String(describing: completions.first))")
    }
  }

  @MainActor
  func testApplyWindowSelectionSnapshot_immediatelyHighlightsWindowUnderStationaryCursor() throws {
    let suite = "InlineAreaAnnotateSessionTests.snapshotArrival.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor)

    let session = try makeSelectionSession(defaults: defaults)
    defer { session.cancel() }

    let target = WindowCaptureTarget(
      windowID: 42,
      frame: CGRect(x: 100, y: 100, width: 300, height: 200),
      displayID: 999_999_999,
      title: "Sample",
      bundleIdentifier: "com.example.sample",
      ownerPID: 1234
    )
    let snapshot = WindowSelectionSnapshot(
      orderedCandidates: [WindowSelectionCandidate(target: target, ownerName: "Sample", windowLayer: 0)]
    )

    session.applyWindowSelectionSnapshot(snapshot, screenPoint: CGPoint(x: 200, y: 200))
    XCTAssertEqual(session.hoveredWindowCandidate?.target, target)
  }

  @MainActor
  func testHandleHoverEnded_preservesHoverWhilePointerRemainsOnAnyDisplay() throws {
    let suite = "InlineAreaAnnotateSessionTests.hoverEnded.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor)

    let session = try makeSelectionSession(defaults: defaults)
    defer { session.cancel() }

    let target = WindowCaptureTarget(
      windowID: 43,
      frame: CGRect(x: 100, y: 100, width: 300, height: 200),
      displayID: 999_999_999,
      title: "Sample",
      bundleIdentifier: "com.example.sample",
      ownerPID: 1234
    )
    let snapshot = WindowSelectionSnapshot(
      orderedCandidates: [WindowSelectionCandidate(target: target, ownerName: "Sample", windowLayer: 0)]
    )
    session.applyWindowSelectionSnapshot(snapshot, screenPoint: CGPoint(x: 200, y: 200))
    XCTAssertEqual(session.hoveredWindowCandidate?.target, target)

    // Pointer is still inside the display frame — stray/cross-display `.ended` must not clear it.
    session.handleHoverEnded(onDisplay: 999_999_999, currentMouseLocation: CGPoint(x: 200, y: 200))
    XCTAssertEqual(session.hoveredWindowCandidate?.target, target)

    // Pointer moved outside every display frame — hover state clears.
    session.handleHoverEnded(onDisplay: 999_999_999, currentMouseLocation: CGPoint(x: 2000, y: 2000))
    XCTAssertNil(session.hoveredWindowCandidate)
  }

  @MainActor
  func testPointerTrackingTick_recoversDroppedWindowHoverWithoutMovement() throws {
    let suite = "InlineAreaAnnotateSessionTests.tickRecovery.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor)

    let session = try makeSelectionSession(defaults: defaults)
    defer { session.cancel() }

    let target = WindowCaptureTarget(
      windowID: 44,
      frame: CGRect(x: 100, y: 100, width: 300, height: 200),
      displayID: 999_999_999,
      title: "Sample",
      bundleIdentifier: "com.example.sample",
      ownerPID: 1234
    )
    let snapshot = WindowSelectionSnapshot(
      orderedCandidates: [WindowSelectionCandidate(target: target, ownerName: "Sample", windowLayer: 0)]
    )
    let point = CGPoint(x: 200, y: 200)
    session.handlePointerTrackingTick(screenPoint: point)
    session.applyWindowSelectionSnapshot(snapshot, screenPoint: point)
    session.hoveredWindowCandidate = nil

    // Same stationary point: tick must recover the cleared candidate.
    session.handlePointerTrackingTick(screenPoint: point)
    XCTAssertEqual(session.hoveredWindowCandidate?.target, target)
  }

  func testCaptureShortcutTipsStore_defaultsEnabledAndRotatesTwoTipsPerPhase() throws {
    let suite = "InlineAreaAnnotateSessionTests.shortcutTips.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    XCTAssertTrue(CaptureShortcutTipsStore.isEnabled(defaults: defaults))
    CaptureShortcutTipsStore.setEnabled(false, defaults: defaults)
    XCTAssertFalse(CaptureShortcutTipsStore.isEnabled(defaults: defaults))
    CaptureShortcutTipsStore.setEnabled(true, defaults: defaults)
    XCTAssertTrue(CaptureShortcutTipsStore.isEnabled(defaults: defaults))

    let selectingPair0 = CaptureShortcutTipsStore.tips(for: .selecting, pairIndex: 0)
    let selectingPair1 = CaptureShortcutTipsStore.tips(for: .selecting, pairIndex: 1)
    XCTAssertEqual(selectingPair0.count, 2)
    XCTAssertEqual(selectingPair1.count, 2)
    XCTAssertNotEqual(selectingPair0.map(\.id), selectingPair1.map(\.id))

    let annotatingPair0 = CaptureShortcutTipsStore.tips(for: .annotating, pairIndex: 0)
    let annotatingPair1 = CaptureShortcutTipsStore.tips(for: .annotating, pairIndex: 1)
    XCTAssertEqual(annotatingPair0.count, 2)
    XCTAssertEqual(annotatingPair1.count, 2)
    XCTAssertNotEqual(annotatingPair0.map(\.id), annotatingPair1.map(\.id))
  }

  @MainActor
  func testDrawingCanvasInlineDoubleClickConfirmsWithActiveDragTool() throws {
    let state = AnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 400, height: 300))
    state.selectedTool = .arrow
    var confirmCount = 0
    state.onSelectionCanvasDoubleClick = { confirmCount += 1 }

    let canvas = DrawingCanvasNSView(state: state, acceptsFirstMouse: true)
    canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 1
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    let point = CGPoint(x: 180, y: 150)
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 1, timestamp: 10.0))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 1, timestamp: 10.04))
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 2, timestamp: 10.12))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 2, timestamp: 10.16))

    XCTAssertEqual(confirmCount, 1)
    XCTAssertTrue(state.annotations.isEmpty)
  }

  @MainActor
  func testDrawingCanvasInlineDoubleClickWithCounterRollsBackTransientClickAndConfirms() throws {
    let state = AnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 400, height: 300))
    state.selectedTool = .counter
    var confirmCount = 0
    state.onSelectionCanvasDoubleClick = { confirmCount += 1 }

    let canvas = DrawingCanvasNSView(state: state, acceptsFirstMouse: true)
    canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 1
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    let point = CGPoint(x: 180, y: 150)
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 1, timestamp: 20.0))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 1, timestamp: 20.04))
    XCTAssertEqual(state.annotations.count, 1)

    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 2, timestamp: 20.12))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 2, timestamp: 20.16))

    XCTAssertEqual(confirmCount, 1)
    XCTAssertTrue(state.annotations.isEmpty)
  }

  @MainActor
  func testDrawingCanvasInlineRapidClicksAtDifferentPointsWithCounterDoNotConfirm() throws {
    let state = AnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 400, height: 300))
    state.selectedTool = .counter
    var confirmCount = 0
    state.onSelectionCanvasDoubleClick = { confirmCount += 1 }

    let canvas = DrawingCanvasNSView(state: state, acceptsFirstMouse: true)
    canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 1
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    let p1 = CGPoint(x: 100, y: 100)
    let p2 = CGPoint(x: 240, y: 190)
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: p1, clickCount: 1, timestamp: 30.0))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: p1, clickCount: 1, timestamp: 30.03))
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: p2, clickCount: 2, timestamp: 30.12))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: p2, clickCount: 2, timestamp: 30.15))

    XCTAssertEqual(confirmCount, 0)
    XCTAssertEqual(state.annotations.count, 2)
  }

  @MainActor
  func testDrawingCanvasInlineDoubleClickWithTextToolRollsBackEmptyTextAndConfirms() async throws {
    let state = AnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 400, height: 300))
    state.selectedTool = .text
    var confirmCount = 0
    state.onSelectionCanvasDoubleClick = { confirmCount += 1 }

    let canvas = DrawingCanvasNSView(state: state, acceptsFirstMouse: true)
    canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 1
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    let point = CGPoint(x: 160, y: 140)
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 1, timestamp: 40.0))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 1, timestamp: 40.03))
    await Task.yield()
    await Task.yield()
    XCTAssertNotNil(state.editingTextAnnotationId)

    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 2, timestamp: 40.12))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 2, timestamp: 40.16))

    XCTAssertEqual(confirmCount, 1)
    XCTAssertNil(state.editingTextAnnotationId)
    XCTAssertTrue(state.annotations.isEmpty)
  }

  @MainActor
  func testDrawingCanvasInlineDoubleClickOnExistingTextWithArrowToolEditsInsteadOfConfirming() async throws {
    let state = AnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 400, height: 300))
    let existingText = AnnotationItem(
      type: .text("Hello"),
      bounds: CGRect(x: 120, y: 120, width: 100, height: 36),
      properties: AnnotationProperties()
    )
    state.annotations = [existingText]
    state.selectedTool = .arrow
    var confirmCount = 0
    state.onSelectionCanvasDoubleClick = { confirmCount += 1 }

    let canvas = DrawingCanvasNSView(state: state, acceptsFirstMouse: true)
    canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 1
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    let hitPoint = CGPoint(x: 160, y: 138)
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: hitPoint, clickCount: 2, timestamp: 50.12))
    await Task.yield()
    await Task.yield()

    XCTAssertEqual(confirmCount, 0)
    XCTAssertEqual(state.editingTextAnnotationId, existingText.id)
  }

  @MainActor
  func testDrawingCanvasInlineTripleClickAfterWindowSelectStillConfirms() throws {
    let state = AnnotateState()
    state.sourceImage = NSImage(size: CGSize(width: 400, height: 300))
    state.selectedTool = .arrow
    var confirmCount = 0
    state.onSelectionCanvasDoubleClick = { confirmCount += 1 }

    let canvas = DrawingCanvasNSView(state: state, acceptsFirstMouse: true)
    canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    canvas.displayScale = 1
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    let point = CGPoint(x: 180, y: 150)
    canvas.mouseDown(with: try makeMouseEvent(type: .leftMouseDown, location: point, clickCount: 3, timestamp: 60.2))
    canvas.mouseUp(with: try makeMouseEvent(type: .leftMouseUp, location: point, clickCount: 3, timestamp: 60.24))

    XCTAssertEqual(confirmCount, 1)
    XCTAssertTrue(state.annotations.isEmpty)
  }

  private func makeMouseEvent(
    type: NSEvent.EventType,
    location: CGPoint,
    clickCount: Int,
    timestamp: TimeInterval
  ) throws -> NSEvent {
    try XCTUnwrap(
      NSEvent.mouseEvent(
        with: type,
        location: location,
        modifierFlags: [],
        timestamp: timestamp,
        windowNumber: 0,
        context: nil,
        eventNumber: 0,
        clickCount: clickCount,
        pressure: type == .leftMouseDown ? 1.0 : 0.0
      )
    )
  }

  @MainActor
  func testStartScrollingCaptureHandsOffScreenRectAndDisablesAfterAnnotating() throws {
    var handedOffRect: CGRect?
    var completed = false
    let session = try makeSelectionSession(
      onStartScrollingCapture: { rect in
        handedOffRect = rect
      },
      onComplete: { _ in
        completed = true
      }
    )

    // Still selecting: no selection rect yet.
    XCTAssertFalse(session.canStartScrollingCapture)

    // Commit a local selection rect (top-left origin in 800x600 desktop frame).
    session.beginSelection(at: CGPoint(x: 100, y: 80))
    session.endSelection(at: CGPoint(x: 500, y: 380))
    XCTAssertTrue(session.canStartScrollingCapture)

    // Adding an annotation disables scrolling-capture handoff on the static canvas.
    session.state.annotations.append(
      AnnotationItem(
        type: .rectangle,
        bounds: CGRect(x: 10, y: 10, width: 50, height: 50),
        properties: AnnotationProperties()
      )
    )
    XCTAssertFalse(session.canStartScrollingCapture)
    session.startScrollingCapture()
    XCTAssertNil(handedOffRect)

    // Removing the annotation re-enables handoff and converts to AppKit bottom-left screen coordinates.
    session.state.annotations.removeAll()
    XCTAssertTrue(session.canStartScrollingCapture)
    session.startScrollingCapture()

    let expectedScreenRect = CGRect(x: 100, y: 600 - (80 + 300), width: 400, height: 300)
    XCTAssertEqual(handedOffRect, expectedScreenRect)
    XCTAssertFalse(completed)
  }

  @MainActor
  func testShowsEffectiveSourceImageOverlayOnlyWhenPixelsDivergeFromBackdrop() throws {
    let session = try makeSelectionSession()
    session.beginSelection(at: CGPoint(x: 100, y: 80))
    session.endSelection(at: CGPoint(x: 420, y: 320))

    XCTAssertFalse(session.showsEffectiveSourceImageOverlay)

    session.moveSelection(to: CGRect(x: 120, y: 100, width: 320, height: 240), refreshImage: true)
    XCTAssertFalse(session.showsEffectiveSourceImageOverlay)

    session.resizeSelection(
      to: CGRect(x: 120, y: 100, width: 360, height: 260),
      previousRect: CGRect(x: 120, y: 100, width: 320, height: 240)
    )
    XCTAssertFalse(session.showsEffectiveSourceImageOverlay)

    session.state.imageAdjustments = ImageAdjustments(exposure: 15)
    XCTAssertTrue(session.showsEffectiveSourceImageOverlay)

    session.state.imageAdjustments = .identity
    XCTAssertFalse(session.showsEffectiveSourceImageOverlay)

    let replacementCG = try XCTUnwrap(TestImageFactory.solidColor(
      width: 360, height: 260, red: 10, green: 20, blue: 30
    ))
    session.state.sourceImage = NSImage(cgImage: replacementCG, size: CGSize(width: 360, height: 260))
    XCTAssertTrue(session.showsEffectiveSourceImageOverlay)
  }

  func testDisplayIntersectionGatingForSurfaceAndResizeHandles() {
    let displayOne = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let displayTwo = CGRect(x: 1728, y: 0, width: 2560, height: 1440)
    let selectionOnDisplayOne = CGRect(x: 200, y: 150, width: 600, height: 400)

    XCTAssertTrue(InlineAreaAnnotateSession.shouldRenderAnnotateSurface(
      displayLocalFrame: displayOne,
      selectionDesktopRect: selectionOnDisplayOne
    ))
    XCTAssertFalse(InlineAreaAnnotateSession.shouldRenderAnnotateSurface(
      displayLocalFrame: displayTwo,
      selectionDesktopRect: selectionOnDisplayOne
    ))

    let crossDisplaySelection = CGRect(x: 1500, y: 100, width: 500, height: 400)
    XCTAssertTrue(InlineAreaAnnotateSession.shouldRenderAnnotateSurface(
      displayLocalFrame: displayOne,
      selectionDesktopRect: crossDisplaySelection
    ))
    XCTAssertTrue(InlineAreaAnnotateSession.shouldRenderAnnotateSurface(
      displayLocalFrame: displayTwo,
      selectionDesktopRect: crossDisplaySelection
    ))

    // Touching the shared edge within handleMargin still shows resize handles on the adjacent display.
    let edgeSelection = CGRect(x: 1428, y: 200, width: 300, height: 300)
    XCTAssertFalse(InlineAreaAnnotateSession.shouldRenderAnnotateSurface(
      displayLocalFrame: displayTwo,
      selectionDesktopRect: edgeSelection
    ))
    XCTAssertTrue(InlineAreaAnnotateSession.shouldRenderResizeHandles(
      displayLocalFrame: displayTwo,
      selectionDesktopRect: edgeSelection
    ))
    XCTAssertFalse(InlineAreaAnnotateSession.shouldRenderResizeHandles(
      displayLocalFrame: displayTwo,
      selectionDesktopRect: selectionOnDisplayOne
    ))
  }

  @MainActor
  func testInlineAreaAnnotatePanelReuseRestoresLevelAndClearsBackdropOnPooledClose() throws {
    try skipIfRunningInCI(
      "Exercises NSPanel lifecycle, which is unreliable on headless CI runners"
    )
    let firstSession = try makeSelectionSession()
    let secondSession = try makeSelectionSession()
    let display = try XCTUnwrap(firstSession.displays.first)

    let panel = InlineAreaAnnotatePanel(display: display, session: firstSession, pooled: true)
    defer { panel.closeForTeardown() }
    XCTAssertTrue(panel.hasBackdropContents)
    XCTAssertEqual(panel.level, .screenSaver)

    panel.level = .normal
    panel.close()
    XCTAssertFalse(panel.isVisible)
    XCTAssertFalse(panel.hasBackdropContents)

    let secondDisplay = try XCTUnwrap(secondSession.displays.first)
    panel.configure(display: secondDisplay, session: secondSession)
    XCTAssertTrue(panel.hasBackdropContents)
    XCTAssertEqual(panel.level, .screenSaver)
  }

  @MainActor
  func testApplyWindowSelectionSnapshotPreservesMissingSecondaryDisplayCandidates() throws {
    let session = try makeSelectionSession()
    let display1: CGDirectDisplayID = 1
    let display2: CGDirectDisplayID = 2
    let win1Old = WindowSelectionCandidate(
      target: WindowCaptureTarget(
        windowID: 101,
        frame: CGRect(x: 100, y: 100, width: 400, height: 300),
        displayID: display1,
        title: "Old Main",
        bundleIdentifier: "com.example.main",
        ownerPID: 10
      ),
      ownerName: "Main",
      windowLayer: 0
    )
    let win2 = WindowSelectionCandidate(
      target: WindowCaptureTarget(
        windowID: 202,
        frame: CGRect(x: 1600, y: 100, width: 500, height: 400),
        displayID: display2,
        title: "Secondary",
        bundleIdentifier: "com.example.secondary",
        ownerPID: 20
      ),
      ownerName: "Secondary",
      windowLayer: 0
    )
    let win1New = WindowSelectionCandidate(
      target: WindowCaptureTarget(
        windowID: 103,
        frame: CGRect(x: 120, y: 120, width: 400, height: 300),
        displayID: display1,
        title: "New Main",
        bundleIdentifier: "com.example.main",
        ownerPID: 10
      ),
      ownerName: "Main",
      windowLayer: 0
    )

    session.applyWindowSelectionSnapshot(
      WindowSelectionSnapshot(orderedCandidates: [win1Old, win2]),
      screenPoint: CGPoint(x: 200, y: 200)
    )
    session.updateHoveredWindow(atScreenPoint: CGPoint(x: 1700, y: 200))
    XCTAssertEqual(session.hoveredWindowCandidate?.target.windowID, 202)

    // Pass-2 snapshot only has display 1 — display 2 must be preserved while display 1 updates.
    session.applyWindowSelectionSnapshot(
      WindowSelectionSnapshot(orderedCandidates: [win1New]),
      screenPoint: CGPoint(x: 200, y: 200)
    )
    XCTAssertEqual(session.hoveredWindowCandidate?.target.windowID, 103)

    session.updateHoveredWindow(atScreenPoint: CGPoint(x: 1700, y: 200))
    XCTAssertEqual(session.hoveredWindowCandidate?.target.windowID, 202)
  }

  @MainActor
  func testUpdateHoveredWindowClearsSmartElementAcrossDifferentWindowsOfSamePID() throws {
    let suite = "InlineAreaAnnotateSessionTests.samePID.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor)
    defaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectElementUnderCursor)

    let session = try makeSelectionSession(defaults: defaults)
    let win1 = WindowSelectionCandidate(
      target: WindowCaptureTarget(
        windowID: 10,
        frame: CGRect(x: 100, y: 100, width: 400, height: 300),
        displayID: 1,
        title: "Chrome 1",
        bundleIdentifier: "com.google.Chrome",
        ownerPID: 749
      ),
      ownerName: "Google Chrome",
      windowLayer: 0
    )
    let win2 = WindowSelectionCandidate(
      target: WindowCaptureTarget(
        windowID: 20,
        frame: CGRect(x: 600, y: 100, width: 400, height: 300),
        displayID: 2,
        title: "Chrome 2",
        bundleIdentifier: "com.google.Chrome",
        ownerPID: 749
      ),
      ownerName: "Google Chrome",
      windowLayer: 0
    )
    session.applyWindowSelectionSnapshot(
      WindowSelectionSnapshot(orderedCandidates: [win1, win2]),
      screenPoint: CGPoint(x: 200, y: 200)
    )
    XCTAssertEqual(session.hoveredWindowCandidate?.target.windowID, 10)

    session.hoveredSmartElementRect = CGRect(x: 150, y: 150, width: 100, height: 40)
    session.updateHoveredWindow(atScreenPoint: CGPoint(x: 700, y: 200))

    XCTAssertEqual(session.hoveredWindowCandidate?.target.windowID, 20)
    XCTAssertNil(session.hoveredSmartElementRect)
  }

  @MainActor
  func testPanelClickSelectThenImmediateDoubleClickConfirmsWithSelectionTool() throws {
    try runPanelImmediateDoubleClickTest(tool: .selection, runLoopBetweenClicks: true)
    try runPanelImmediateDoubleClickTest(tool: .selection, runLoopBetweenClicks: false)
  }

  @MainActor
  func testPanelClickSelectThenImmediateDoubleClickConfirmsWithDrawingTool() throws {
    try runPanelImmediateDoubleClickTest(tool: .arrow, runLoopBetweenClicks: true)
    try runPanelImmediateDoubleClickTest(tool: .arrow, runLoopBetweenClicks: false)
  }

  @MainActor
  private func runPanelImmediateDoubleClickTest(
    tool: AnnotationToolType,
    runLoopBetweenClicks: Bool
  ) throws {
    try skipIfRunningInCI(
      "Exercises NSPanel event dispatch, which is unreliable on headless CI runners"
    )
    let suite = "InlineAreaAnnotateSessionTests.panelDoubleClick.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor)
    defaults.set(false, forKey: PreferencesKeys.screenshotAutoDetectElementUnderCursor)
    defaults.set(true, forKey: PreferencesKeys.annotateRememberLastTool)
    defaults.set(tool.rawValue, forKey: PreferencesKeys.annotateLastUsedTool)

    var completeCount = 0
    let session = try makeSelectionSession(defaults: defaults) { _ in
      completeCount += 1
    }
    let display = try XCTUnwrap(session.displays.first)
    let candidate = WindowSelectionCandidate(
      target: WindowCaptureTarget(
        windowID: 55,
        frame: CGRect(x: 100, y: 100, width: 400, height: 300),
        displayID: display.displayID,
        title: "Target",
        bundleIdentifier: "com.example.target",
        ownerPID: 123
      ),
      ownerName: "Target",
      windowLayer: 0
    )
    session.applyWindowSelectionSnapshot(
      WindowSelectionSnapshot(orderedCandidates: [candidate]),
      screenPoint: CGPoint(x: 250, y: 250)
    )

    let panel = InlineAreaAnnotatePanel(display: display, session: session, pooled: true)
    defer { panel.closeForTeardown() }
    session.attach(window: panel)
    panel.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))

    let clickPoint = CGPoint(x: 250, y: 250)
    let sendClick: (Int, TimeInterval) throws -> Void = { clickCount, timestamp in
      let down = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: clickPoint,
        modifierFlags: [],
        timestamp: timestamp,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: clickCount,
        pressure: 1.0
      ))
      let up = try XCTUnwrap(NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: clickPoint,
        modifierFlags: [],
        timestamp: timestamp + 0.02,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: clickCount,
        pressure: 0.0
      ))
      panel.sendEvent(down)
      panel.sendEvent(up)
      if runLoopBetweenClicks {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      }
    }

    try sendClick(1, 100.0)
    XCTAssertEqual(session.phase, .annotating, "Click #1 must select the hovered window into annotating mode")
    XCTAssertEqual(completeCount, 0)

    try sendClick(2, 100.15)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertEqual(
      completeCount,
      1,
      "Immediate double-click after selecting (tool=\(tool.rawValue), runLoop=\(runLoopBetweenClicks)) must confirm immediately"
    )
  }

  @MainActor
  private func makeSelectionSession(
    defaults: UserDefaults? = nil,
    onStartScrollingCapture: ((CGRect) -> Void)? = nil,
    onComplete: @escaping (CaptureResult) -> Void = { _ in }
  ) throws -> InlineAreaAnnotateSession {
    // Fake display ID: the session hides the cursor per display at init — a nonexistent
    // display keeps that a harmless no-op instead of hiding the test runner's cursor.
    let displayID: CGDirectDisplayID = 999_999_999
    let screenFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
    let image = try XCTUnwrap(TestImageFactory.solidColor(
      width: 1600, height: 1200, red: 100, green: 150, blue: 200
    ))
    let display = InlineAreaAnnotateDisplay(
      displayID: displayID,
      screenFrame: screenFrame,
      localFrame: screenFrame,
      controlInsets: .zero,
      backdropCGImage: image,
      backdropScaleFactor: 2.0
    )
    let resolvedDefaults = try defaults ?? XCTUnwrap(UserDefaults(suiteName: "InlineAreaAnnotateSessionTests.pointer"))
    return InlineAreaAnnotateSession(
      primaryDisplayID: displayID,
      desktopFrame: screenFrame,
      displays: [display],
      frozenSession: FrozenAreaCaptureSession.fromSnapshot(FrozenDisplaySnapshot(
        displayID: displayID,
        screenFrame: screenFrame,
        scaleFactor: 2.0,
        colorSpaceName: nil,
        image: image
      )),
      saveDirectory: FileManager.default.temporaryDirectory,
      outputFormat: .png,
      defaults: resolvedDefaults,
      onStartScrollingCapture: onStartScrollingCapture,
      onComplete: onComplete
    )
  }
}
