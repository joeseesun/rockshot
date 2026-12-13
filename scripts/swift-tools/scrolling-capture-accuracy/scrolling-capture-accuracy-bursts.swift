//
//  Deterministic replay of the manual capture pipeline. One invocation of
//  appendBurst represents one commit, *not* one frame from ScreenCaptureKit.
//

import CoreGraphics
import Foundation

enum ScrollBurstChecks {
  static func run() -> Bool {
    let cases = [
      ("accelerating-flick", [0, 28, 122, 430, 860, 1_312, 1_876, 2_223], 0, 0),
      ("short-overlap-32px", [0, 568, 1_136, 1_704], 0, 0),
      ("sticky-flick", [0, 184, 464, 864, 1_292, 1_570, 1_921], 54, 42),
      ("duplicate-and-tail", [0, 232, 232, 405, 762, 1_122, 1_128], 0, 0),
      ("coalesced-18-frames", (0...18).map { $0 * 257 }, 0, 0)
    ]
    var passed = true
    for (name, offsets, top, bottom) in cases {
      let spec = ScrollAccuracyBenchmarkCase(
        name: name, width: 384, viewportHeight: 600, contentHeight: 6_000,
        headerHeight: top, footerHeight: bottom, offsets: offsets, minimumOverallAccuracy: 1
      )
      let frames = offsets.compactMap { ScrollAccuracyFixture.frame(for: spec, offset: $0) }
      guard frames.count == offsets.count, let truth = ScrollAccuracyFixture.expectedImage(for: spec) else {
        return false
      }
      let stitcher = ScrollingCaptureStitcher()
      _ = stitcher.start(with: frames[0])
      let start = ProcessInfo.processInfo.systemUptime
      let result = stitcher.appendBurst(
        Array(frames.dropFirst()), maxOutputHeight: 32_768,
        expectedSignedDeltaPixels: -73, settled: true
      )
      let duration = (ProcessInfo.processInfo.systemUptime - start) * 1_000
      let pixels = stitcher.mergedImage().flatMap(ScrollAccuracyRGBA.init(cgImage:))
      let ok = result.acceptedIndex == frames.count - 2
        && pixels?.pixels == ScrollAccuracyRGBA(cgImage: truth)?.pixels
      print("\(name) \(ok ? "pass" : "FAIL") \(stitcher.outputHeight)/\(truth.height) px, \(frames.count) frames, \(Int(duration)) ms")
      passed = passed && ok
    }
    let spec = ScrollAccuracyBenchmarkCase(
      name: "recovery", width: 320, viewportHeight: 480, contentHeight: 3_200,
      headerHeight: 0, footerHeight: 0, offsets: [0, 320, 702], minimumOverallAccuracy: 1
    )
    let stitcher = ScrollingCaptureStitcher()
    func frame(_ offset: Int) -> CGImage {
      ScrollAccuracyFixture.frame(for: spec, offset: offset)!
    }
    _ = stitcher.start(with: frame(0))
    let gap = stitcher.appendBurst([frame(702)], maxOutputHeight: 5_000, expectedSignedDeltaPixels: -702)
    let refused = gap.acceptedIndex == nil && stitcher.outputHeight == 480
    _ = stitcher.appendBurst([frame(320), frame(702)], maxOutputHeight: 5_000, expectedSignedDeltaPixels: nil)
    let recovered = stitcher.mergedImage().flatMap(ScrollAccuracyRGBA.init(cgImage:))?.pixels
      == ScrollAccuracyFixture.expectedImage(for: spec).flatMap(ScrollAccuracyRGBA.init(cgImage:))?.pixels
    print("gap-then-backtrack \(refused && recovered ? "pass" : "FAIL")")
    let capped = stitcher.appendBurst([frame(1_000)], maxOutputHeight: 1_250, expectedSignedDeltaPixels: -298)
    let limitOK = capped.update?.outputHeight == 1_250 && stitcher.mergedImage()?.height == 1_250
    print("clipped-burst \(limitOK ? "pass" : "FAIL")")

    // A transient scratch on the new frame's first available row would
    // previously be cut right into the result. The seam must pass below it.
    let old = ScrollingCaptureLumaPlane(width: 96, height: 160, pixels: Array(repeating: 255, count: 96 * 160))
    var changed = Array(repeating: UInt8(255), count: 96 * 160)
    for i in 0..<(96 * 5) { changed[i] = 3 }
    let new = ScrollingCaptureLumaPlane(width: 96, height: 160, pixels: changed)
    let cut = ScrollingCaptureOverlap.seam(previous: old, current: new, delta: 110,
                                            lower: 110, upper: 148, columns: 0..<96)
    let seamOK = cut >= 117 && cut < 148
    print("transient-seam \(seamOK ? "pass" : "FAIL")")
    let ringOK = checkRing(image: frame(0))
    let speedOK = checkSpeed()
    let bottomOK = checkBottom()
    return passed && refused && recovered && limitOK && seamOK && ringOK && speedOK && bottomOK
  }

  /// Each batch starts at the *last accepted* frame of its predecessor. The
  /// anchor index is relative to this batch, excluding the initial frame at 0.
  private struct Batch {
    let offsets: [Int]
    let anchor: Int?
    var settled = true
    var gap = false
  }

  private static func checkBottom() -> Bool {
    var residuals = [Batch(offsets: [120], anchor: 0)]
    var offset = 120
    for step in 1...6 {
      offset += step
      residuals.append(Batch(offsets: [offset], anchor: 0))
    }
    let repeats = [
      Batch(offsets: [120, 240, 240, 240], anchor: 1),
      Batch(offsets: [240, 240], anchor: nil)
    ]
    let cases: [(String, [Batch], Bool)] = [
      ("bottom-rebound", [Batch(offsets: [120, 240, 236], anchor: 1), Batch(offsets: [240], anchor: nil)], false),
      ("bottom-duplicates", repeats, false),
      ("bottom-animated-duplicates", repeats, true),
      ("bottom-animation-only", [Batch(offsets: [0, 0, 0], anchor: nil)], true),
      ("bottom-small-unsettled", [
        Batch(offsets: [120, 126, 126], anchor: 0, settled: false), Batch(offsets: [126], anchor: 0)
      ], false),
      ("bottom-final-1-to-6", residuals, false),
      ("bottom-animated-1-to-6", residuals, true),
      ("animated-cross-screen", [Batch(offsets: [215, 430, 645, 860], anchor: 3)], true),
      ("partial-burst-gap", [Batch(offsets: [120, 240, 900], anchor: 1, gap: true)], false),
      ("no-overlap-no-hint", [Batch(offsets: [900], anchor: nil, gap: true)], false)
    ]
    var passed = true
    for (name, batches, animated) in cases {
      let spec = ScrollAccuracyBenchmarkCase(
        name: name, width: 384, viewportHeight: 480, contentHeight: 8_000,
        headerHeight: 0, footerHeight: 0, offsets: [0], minimumOverallAccuracy: 1
      )
      let viewport = CGRect(x: 0, y: 0, width: spec.width, height: spec.viewportHeight)
      // A fixed player changes all its pixels on every refresh, even at the
      // same scroll position. Its 96 x 192 area is 10% of this viewport.
      let player = CGRect(x: 244, y: 144, width: 96, height: 192)
      var tick = 0
      var coveredRows = Set<Int>()
      func frame(_ offset: Int) -> CGImage? {
        guard let image = ScrollAccuracyFixture.frame(for: spec, offset: offset) else { return nil }
        guard animated else { return image }
        tick += 1
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
          data: nil, width: spec.width, height: spec.viewportHeight, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags
        ), let content = ScrollAccuracyFixture.frame(for: spec, offset: 2_000 + tick * 533) else { return nil }
        context.draw(image, in: viewport)
        context.clip(to: player)
        context.draw(content, in: viewport)
        let top = offset + spec.viewportHeight - Int(player.maxY)
        coveredRows.formUnion(top..<(top + Int(player.height)))
        return context.makeImage()
      }

      let stitcher = ScrollingCaptureStitcher()
      guard let first = frame(0), stitcher.start(with: first) != nil else { return false }
      var anchor = 0
      for batch in batches {
        let images = batch.offsets.compactMap(frame)
        guard images.count == batch.offsets.count else { return false }
        let result = stitcher.appendBurst(
          images, maxOutputHeight: 32_768, expectedSignedDeltaPixels: nil, settled: batch.settled
        )
        let previous = anchor
        if let index = batch.anchor { anchor = batch.offsets[index] }
        guard let update = result.update,
              let actual = stitcher.mergedImage().flatMap(ScrollAccuracyRGBA.init(cgImage:)),
              let expected = ScrollAccuracyFixture.expectedImage(for: spec, finalOffset: anchor)
                .flatMap(ScrollAccuracyRGBA.init(cgImage:)) else {
          print("\(name) FAIL missing update or image")
          return false
        }
        let outcomeOK: Bool
        switch update.outcome {
        case .appended(let delta): outcomeOK = delta == anchor - previous && delta > 0
        case .ignoredNoMovement: outcomeOK = batch.anchor == nil && !batch.gap
        case .ignoredAlignmentFailed: outcomeOK = batch.anchor == nil && batch.gap
        default: outcomeOK = false
        }
        // Compare every document pixel except the union of possible player
        // positions. Both sides of the player must still agree on every row.
        let pixelsOK = actual.width == expected.width && actual.height == expected.height
          && (0..<actual.height).allSatisfy { y in
            let start = y * actual.bytesPerRow, end = start + actual.bytesPerRow
            func same(_ range: Range<Int>) -> Bool {
              actual.pixels[range].elementsEqual(expected.pixels[range])
            }
            guard coveredRows.contains(y) else { return same(start..<end) }
            return same(start..<(start + 4 * Int(player.minX))) && same((start + 4 * Int(player.maxX))..<end)
          }
        let ok = outcomeOK && result.acceptedIndex == batch.anchor && update.hasUnalignedTail == batch.gap
          && update.outputHeight == expected.height && pixelsOK
        print("\(name) \(ok ? "pass" : "FAIL") \(batch.offsets) \(actual.height)/\(expected.height) px"
          + " anchor=\(result.acceptedIndex ?? -1)/\(batch.anchor ?? -1) gap=\(update.hasUnalignedTail)/\(batch.gap)"
          + " outcome=\(update.outcome) pixels=\(pixelsOK)")
        passed = passed && ok
      }
    }
    return passed
  }

  private static func checkRing(image: CGImage) -> Bool {
    let ring = ScrollingCaptureFrameRing(capacity: 18)
    func frame(_ sequence: Int) -> ScrollingCaptureFrame {
      ScrollingCaptureFrame(
        sequenceNumber: sequence, image: image, capturedAt: Double(sequence) / 64, motionScore: nil
      )
    }
    for i in 1...18 { ring.append(frame(i)) }
    let intact = ring.frames.map(\.sequenceNumber) == Array(1...18)
    for i in 19...36 { ring.append(frame(i)) }
    let ids = ring.frames.map(\.sequenceNumber)
    let bridged = intact && ids.count == 18 && ids.first == 1 && ids.last == 36
      && zip(ids, ids.dropFirst()).allSatisfy { (1...3).contains($1 - $0) }
    print("ring-18-bridges \(bridged ? "pass" : "FAIL") \(ids)")

    // A stream commit supplies its own final frame. A fallback still has no
    // sequence number, so the newest buffered frame remains a usable bridge.
    let inspected = ring.inspect(through: 36).map(\.sequenceNumber)
    let once = inspected == Array(ids.dropLast()) && ring.inspect(through: 36).isEmpty
      && ring.lastInspectedSequenceNumber == 36 && ring.lastCommittedSequenceNumber == nil
    let anchor = inspected.last ?? 0
    ring.markCommitted(sequenceNumber: anchor)
    ring.markCommitted(sequenceNumber: 1)
    ring.markCommitted(sequenceNumber: nil)
    ring.append(frame(37))
    ring.append(frame(38))
    let fallback = ring.inspect(through: nil).map(\.sequenceNumber)
    let independent = once && fallback == [37, 38] && ring.inspect(through: 36).isEmpty
      && ring.lastInspectedSequenceNumber == 38 && ring.lastCommittedSequenceNumber == anchor
    ring.reset()
    let clean = ring.frames.isEmpty && ring.lastInspectedSequenceNumber == nil && ring.lastCommittedSequenceNumber == nil
    print("ring-inspect-commit \(independent && clean ? "pass" : "FAIL")")

    let small = ScrollingCaptureFrameRing(capacity: 18, byteBudget: 3 * image.bytesPerRow * image.height)
    for i in 1...9 { small.append(frame(i)) }
    let bounded = small.frames.count == 3 && small.frames.first?.sequenceNumber == 1 && small.latest?.sequenceNumber == 9
    print("ring-byte-limit \(bounded ? "pass" : "FAIL")")
    return bridged && independent && clean && bounded
  }

  // Simulated timestamps only. No event taps or Accessibility permission.
  private static func checkSpeed() -> Bool {
    var live = ScrollingCaptureTravelBudget()
    live.observedFrame(at: 1)
    let normal = [18.0, -36, 0, 42].allSatisfy { live.allowed($0, viewport: 1000, now: 1) == $0 }
    print("speed-normal \(normal ? "pass" : "FAIL")")

    live.observedFrame(at: 2)
    let clipped = live.allowed(-3000, viewport: 1000, now: 2)
    let spent = live.allowed(-3000, viewport: 1000, now: 2)
    live.observedFrame(at: 2) // Re-reading a frame must not replenish the budget.
    let stale = live.allowed(-3000, viewport: 1000, now: 2)
    live.observedFrame(at: 2.015625)
    let replenished = live.allowed(3000, viewport: 1000, now: 2.015625)
    let limited = clipped == -300 && spent == 0 && stale == 0 && replenished == 300
    print("speed-overshoot \(limited ? "pass" : "FAIL") \(clipped), \(spent), \(stale), \(replenished)")

    var idle = ScrollingCaptureTravelBudget()
    let initial = idle.allowed(3000, viewport: 1000, now: 1)
    let slow = idle.allowed(3000, viewport: 1000, now: 1.015625)
    let resumed = idle.allowed(3000, viewport: 1000, now: 1.25)
    let fallback = initial == 300 && slow > 0 && slow < initial / 2 && resumed == 300
    print("speed-without-frames \(fallback ? "pass" : "FAIL") \(initial), \(slow), \(resumed)")
    return normal && limited && fallback
  }
}
