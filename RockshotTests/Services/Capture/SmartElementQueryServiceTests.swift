//
//  SmartElementQueryServiceTests.swift
//  RockshotTests
//
//  Unit tests for the public service surface: permission gate, dedup,
//  cancel, and the Combine debounce. Tests use FakeAXSnapshotProvider so
//  they never hit the real Accessibility API.
//

import AppKit
import Combine
import XCTest
@testable import Rockshot

final class SmartElementQueryServiceTests: XCTestCase {

  private var cancellables = Set<AnyCancellable>()

  override func tearDown() {
    cancellables.removeAll()
    super.tearDown()
  }

  // MARK: - Permission gate

  func testQueryElement_permissionDenied_emitsNil_logsOnce() {
    let service = SmartElementQueryService(
      snapshotProvider: FakeAXSnapshotProvider(snapshotForCall: [nil]),
      permissionChecker: { false }
    )
    var received: [CGRect?] = []
    service.elementDetectedPublisher.sink { received.append($0) }.store(in: &cancellables)

    service.queryElement(at: .zero, pid: nil)
    service.queryElement(at: CGPoint(x: 10, y: 10), pid: nil)
    service.queryElement(at: CGPoint(x: 20, y: 20), pid: nil)

    XCTAssertEqual(received.count, 1, "Subsequent nil emissions are deduped.")
    XCTAssertNil(received.first ?? .zero)
    XCTAssertEqual(service.permissionDeniedLogCount, 1, "Warning must be logged exactly once.")
  }

  // MARK: - Dedup

  func testQueryElement_dedupesIdenticalRect() throws {
    guard NSScreen.screens.first != nil else {
      throw XCTSkip("Needs at least one NSScreen.")
    }
    let button = AXElementSnapshot(
      role: "AXButton",
      position: CGPoint(x: 50, y: 50),
      size: CGSize(width: 40, height: 20)
    )
    let service = SmartElementQueryService(
      snapshotProvider: FakeAXSnapshotProvider(snapshotForCall: [button, button]),
      permissionChecker: { true }
    )
    var received: [CGRect?] = []
    service.elementDetectedPublisher.sink { received.append($0) }.store(in: &cancellables)

    service.queryElement(at: .zero, pid: 1)
    service.queryElement(at: .zero, pid: 1)

    XCTAssertEqual(received.count, 1, "Identical rect must emit only once.")
  }

  // MARK: - Cancel

  func testCancelPendingQueries_emitsNil_andResetsDedup() throws {
    guard NSScreen.screens.first != nil else {
      throw XCTSkip("Needs at least one NSScreen.")
    }
    let button = AXElementSnapshot(
      role: "AXButton",
      position: CGPoint(x: 50, y: 50),
      size: CGSize(width: 40, height: 20)
    )
    let service = SmartElementQueryService(
      snapshotProvider: FakeAXSnapshotProvider(snapshotForCall: [button, button]),
      permissionChecker: { true }
    )
    var received: [CGRect?] = []
    service.elementDetectedPublisher.sink { received.append($0) }.store(in: &cancellables)

    service.queryElement(at: .zero, pid: 1)
    service.cancelPendingQueries()
    service.queryElement(at: .zero, pid: 1)

    XCTAssertEqual(received.count, 3, "Expected: rect, nil (cancel), rect again (dedup reset).")
    XCTAssertNotNil(received[0])
    XCTAssertNil(received[1])
    XCTAssertNotNil(received[2])
  }

  // MARK: - Debounce

  func testDebounce_collapsesRapidUpdatesIntoOneQuery() throws {
    guard NSScreen.screens.first != nil else {
      throw XCTSkip("Needs at least one NSScreen.")
    }
    let provider = CountingAXSnapshotProvider(
      snapshot: AXElementSnapshot(
        role: "AXButton",
        position: CGPoint(x: 10, y: 10),
        size: CGSize(width: 30, height: 30)
      )
    )
    let service = SmartElementQueryService(
      snapshotProvider: provider,
      permissionChecker: { true },
      debounceMilliseconds: 25
    )

    let expectation = expectation(description: "Debounced emission")
    var received: [CGRect?] = []
    service.elementDetectedPublisher
      .sink { rect in
        received.append(rect)
        expectation.fulfill()
      }
      .store(in: &cancellables)

    for offset in 0..<5 {
      service.pushInputForTesting(
        point: CGPoint(x: 100 + Double(offset), y: 100),
        pid: 1
      )
    }

    wait(for: [expectation], timeout: 0.5)
    XCTAssertEqual(received.count, 1, "Debounce must collapse rapid inputs to one.")
    XCTAssertEqual(provider.callCount, 1, "Underlying AX query fires once after debounce window.")
  }

  func testCancelPendingQueries_dropsStaleGenerationResult() throws {
    guard NSScreen.screens.first != nil else {
      throw XCTSkip("Needs at least one NSScreen.")
    }
    let button = AXElementSnapshot(
      role: "AXButton",
      position: CGPoint(x: 50, y: 50),
      size: CGSize(width: 40, height: 20)
    )
    let service = SmartElementQueryService(
      snapshotProvider: FakeAXSnapshotProvider(snapshotForCall: [button]),
      permissionChecker: { true }
    )
    var received: [CGRect?] = []
    service.elementDetectedPublisher.sink { received.append($0) }.store(in: &cancellables)

    // Cancel bumps generation from 0 → 1; an older generation (0) must be discarded.
    service.cancelPendingQueries()
    service.queryElement(at: .zero, pid: 1, expectedGeneration: 0)

    XCTAssertEqual(received.count, 1, "Only the nil emission from cancelPendingQueries should arrive.")
    XCTAssertNil(received[0])
  }

  func testRapidUpdatesDoNotStarveInFlightQuery() throws {
    guard NSScreen.screens.first != nil else {
      throw XCTSkip("Needs at least one NSScreen.")
    }
    let button = AXElementSnapshot(
      role: "AXButton",
      position: CGPoint(x: 50, y: 50),
      size: CGSize(width: 40, height: 20)
    )
    let enteredSnapshot = expectation(description: "Entered AX snapshot")
    let allowSnapshotFinish = DispatchSemaphore(value: 0)
    let receivedRect = expectation(description: "In-flight query still emits rect")
    let provider = BlockingAXSnapshotProvider(
      snapshot: button,
      onEnter: { enteredSnapshot.fulfill() },
      gate: allowSnapshotFinish
    )
    let service = SmartElementQueryService(
      snapshotProvider: provider,
      permissionChecker: { true },
      debounceMilliseconds: 10
    )

    var received: [CGRect?] = []
    service.elementDetectedPublisher
      .sink { rect in
        received.append(rect)
        if rect != nil {
          receivedRect.fulfill()
        }
      }
      .store(in: &cancellables)

    let queue = DispatchQueue(label: "test.smart-element.inflight")
    queue.async {
      service.queryElement(at: CGPoint(x: 60, y: 60), pid: 1, expectedGeneration: 0, expectedRequestGeneration: 1)
    }
    wait(for: [enteredSnapshot], timeout: 1.0)

    // Move cursor (bumps requestGeneration, not cancelGeneration) while the first query is in flight.
    service.pushInputForTesting(point: CGPoint(x: 65, y: 65), pid: 1)
    allowSnapshotFinish.signal()

    wait(for: [receivedRect], timeout: 1.0)
    XCTAssertNotNil(received.first ?? nil)
  }

  func testResetForWindowChangeDropsStaleResultWithoutEmittingNil() throws {
    guard NSScreen.screens.first != nil else {
      throw XCTSkip("Needs at least one NSScreen.")
    }
    let button = AXElementSnapshot(
      role: "AXButton",
      position: CGPoint(x: 50, y: 50),
      size: CGSize(width: 40, height: 20)
    )
    let service = SmartElementQueryService(
      snapshotProvider: FakeAXSnapshotProvider(snapshotForCall: [button]),
      permissionChecker: { true }
    )
    var received: [CGRect?] = []
    service.elementDetectedPublisher.sink { received.append($0) }.store(in: &cancellables)

    // resetForWindowChange bumps cancelGeneration from 0 -> 1 without emitting nil.
    service.resetForWindowChange()
    service.queryElement(at: .zero, pid: 1, expectedGeneration: 0)

    XCTAssertTrue(received.isEmpty, "resetForWindowChange must drop stale query results without emitting nil.")
  }
}

private final class BlockingAXSnapshotProvider: AXSnapshotProviding {
  private let snapshot: AXElementSnapshot?
  private let onEnter: () -> Void
  private let gate: DispatchSemaphore
  private let lock = NSLock()
  private var didBlock = false

  init(snapshot: AXElementSnapshot?, onEnter: @escaping () -> Void, gate: DispatchSemaphore) {
    self.snapshot = snapshot
    self.onEnter = onEnter
    self.gate = gate
  }

  func snapshot(at _: CGPoint, pid _: Int32?) -> AXElementSnapshot? {
    lock.lock()
    let shouldBlock = !didBlock
    didBlock = true
    lock.unlock()
    if shouldBlock {
      onEnter()
      gate.wait()
    }
    return snapshot
  }
}
