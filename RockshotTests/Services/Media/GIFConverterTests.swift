//
//  GIFConverterTests.swift
//  RockshotTests
//
//  Unit tests for GIF frame sequencing and video-to-GIF conversion.
//

import AVFoundation
import ImageIO
import XCTest
@testable import Rockshot

final class GIFFrameSequencerTests: XCTestCase {

  private typealias Sequencer = GIFFrameSequencer<Int>

  private func frames(_ outputs: [Sequencer.Output]) -> [Int] {
    outputs.map(\.frame)
  }

  private func delays(_ outputs: [Sequencer.Output]) -> [Double] {
    outputs.map(\.delay)
  }

  func testInOrderFrames_areEmittedOneBehind() {
    var sequencer = Sequencer(frameDelay: 0.1)
    XCTAssertTrue(sequencer.resolve(index: 0, frame: 0).isEmpty, "held until next result is known")
    XCTAssertEqual(frames(sequencer.resolve(index: 1, frame: 1)), [0])
    XCTAssertEqual(frames(sequencer.finish(frameCount: 2)), [1])
  }

  func testOutOfOrderFrames_areEmittedInOrder() {
    var sequencer = Sequencer(frameDelay: 0.1)
    XCTAssertTrue(sequencer.resolve(index: 2, frame: 2).isEmpty)
    XCTAssertTrue(sequencer.resolve(index: 1, frame: 1).isEmpty)
    var output = sequencer.resolve(index: 0, frame: 0)
    output += sequencer.finish(frameCount: 3)
    XCTAssertEqual(frames(output), [0, 1, 2])
    XCTAssertEqual(delays(output), [0.1, 0.1, 0.1])
  }

  func testFailedFrame_foldsItsTimeIntoPreviousFrame() {
    var sequencer = Sequencer(frameDelay: 0.1)
    var output = sequencer.resolve(index: 0, frame: 0)
    output += sequencer.resolve(index: 1, frame: nil)
    output += sequencer.resolve(index: 2, frame: nil)
    output += sequencer.resolve(index: 3, frame: 3)
    output += sequencer.finish(frameCount: 4)

    XCTAssertEqual(frames(output), [0, 3])
    XCTAssertEqual(delays(output)[0], 0.3, accuracy: 1e-9)
    XCTAssertEqual(delays(output)[1], 0.1, accuracy: 1e-9)
    XCTAssertEqual(delays(output).reduce(0, +), 0.4, accuracy: 1e-9, "total duration preserved")
  }

  func testLeadingFailures_stretchFirstFrame() {
    var sequencer = Sequencer(frameDelay: 0.1)
    var output = sequencer.resolve(index: 0, frame: nil)
    output += sequencer.resolve(index: 1, frame: 1)
    output += sequencer.finish(frameCount: 2)

    XCTAssertEqual(frames(output), [1])
    XCTAssertEqual(delays(output)[0], 0.2, accuracy: 1e-9)
  }

  func testFinish_treatsUnresolvedTrailingFramesAsMissing() {
    var sequencer = Sequencer(frameDelay: 0.1)
    var output = sequencer.resolve(index: 0, frame: 0)
    output += sequencer.finish(frameCount: 3)

    XCTAssertEqual(frames(output), [0])
    XCTAssertEqual(delays(output)[0], 0.3, accuracy: 1e-9)
  }

  func testDuplicateAndStaleIndices_areIgnored() {
    var sequencer = Sequencer(frameDelay: 0.1)
    var output = sequencer.resolve(index: 0, frame: 0)
    output += sequencer.resolve(index: 0, frame: 99)
    output += sequencer.resolve(index: 1, frame: 1)
    output += sequencer.resolve(index: 1, frame: 98)
    output += sequencer.finish(frameCount: 2)
    XCTAssertEqual(frames(output), [0, 1])
  }

  func testAllFramesFailed_emitsNothing() {
    var sequencer = Sequencer(frameDelay: 0.1)
    var output = sequencer.resolve(index: 0, frame: nil)
    output += sequencer.resolve(index: 1, frame: nil)
    output += sequencer.finish(frameCount: 2)
    XCTAssertTrue(output.isEmpty)
  }
}

@MainActor
final class GIFConverterTests: XCTestCase {

  private var directory: URL!

  override func setUpWithError() throws {
    try super.setUpWithError()
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("GIFConverterTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
    directory = nil
    try super.tearDownWithError()
  }

  func testConvert_writesFramesInOrderWithFullDuration() async throws {
    let videoURL = try await makeVideo(duration: 1)

    var options = GIFConverter.Options()
    options.fps = 10
    let gifURL = try await GIFConverter.convert(videoURL: videoURL, options: options) { _ in }

    let source = try XCTUnwrap(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
    let frameCount = CGImageSourceGetCount(source)
    XCTAssertGreaterThan(frameCount, 0)

    var totalDelay = 0.0
    for index in 0 ..< frameCount {
      let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
      let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
      totalDelay += (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? 0
    }
    XCTAssertEqual(totalDelay, 1.0, accuracy: 0.05)
  }

  func testStreamingFrameReducer_mergesStaticFramesAndPreservesTiming() {
    let staticSig = GIFFrameSignature(width: 4, height: 4, luma: Array(repeating: 100, count: 16))
    let changedSig = GIFFrameSignature(width: 4, height: 4, luma: Array(repeating: 200, count: 16))

    var reducer = GIFStreamingFrameReducer<Int>(
      staticMergeRatio: 0.001,
      redundantDropMean: nil,
      minFPS: nil
    )

    var emitted: [GIFStreamingFrameReducer<Int>.Output] = []
    if let out = reducer.append(frame: 1, signature: staticSig, delay: 0.1) { emitted.append(out) }
    if let out = reducer.append(frame: 2, signature: staticSig, delay: 0.1) { emitted.append(out) }
    if let out = reducer.append(frame: 3, signature: staticSig, delay: 0.1) { emitted.append(out) }
    if let out = reducer.append(frame: 4, signature: changedSig, delay: 0.1) { emitted.append(out) }
    if let out = reducer.finish() { emitted.append(out) }

    XCTAssertEqual(emitted.map(\.frame), [1, 4])
    XCTAssertEqual(emitted.map(\.delay)[0], 0.3, accuracy: 1e-9)
    XCTAssertEqual(emitted.map(\.delay)[1], 0.1, accuracy: 1e-9)
    XCTAssertEqual(reducer.mergedStaticFrames, 2)
    XCTAssertEqual(emitted.map(\.delay).reduce(0, +), 0.4, accuracy: 1e-9)
  }

  func testStreamingFrameReducer_doesNotCollapseSlowContinuousDrift() {
    // Compare against the LAST KEPT frame, never the previous source frame,
    // so slow pans/drifts accumulate diff and emit periodic keyframes.
    var reducer = GIFStreamingFrameReducer<Int>(
      staticMergeRatio: 0.001,
      redundantDropMean: nil,
      minFPS: nil
    )
    var emitted: [GIFStreamingFrameReducer<Int>.Output] = []
    for step in 0..<10 {
      let luma = UInt8(min(255, step * 5))
      let sig = GIFFrameSignature(width: 4, height: 4, luma: Array(repeating: luma, count: 16))
      if let out = reducer.append(frame: step, signature: sig, delay: 0.1) {
        emitted.append(out)
      }
    }
    if let out = reducer.finish() { emitted.append(out) }

    XCTAssertGreaterThan(emitted.count, 1, "Slow cumulative drift must not be merged away into a single frame")
    XCTAssertEqual(emitted.map(\.delay).reduce(0, +), 1.0, accuracy: 1e-9)
  }

  func testStreamingFrameReducer_dropsRedundantLowMotionRespectingMinFPS() {
    let base = Array(repeating: UInt8(100), count: 100)
    var f1 = base; f1[0] = 125
    var f2 = base; f2[1] = 125
    var f3 = base; f3[1] = 125; f3[2] = 125
    let sigs = [
      GIFFrameSignature(width: 10, height: 10, luma: base),
      GIFFrameSignature(width: 10, height: 10, luma: f1),
      GIFFrameSignature(width: 10, height: 10, luma: f2),
      GIFFrameSignature(width: 10, height: 10, luma: f3),
    ]

    var reducer = GIFStreamingFrameReducer<Int>(
      staticMergeRatio: 0.001,
      redundantDropMean: 0.35,
      minFPS: 12.0 // max held delay = 1/12 = 0.0833s -> 0.04 + 0.04 = 0.08 <= 0.0833
    )

    var emitted: [GIFStreamingFrameReducer<Int>.Output] = []
    for (index, sig) in sigs.enumerated() {
      if let out = reducer.append(frame: index, signature: sig, delay: 0.04) {
        emitted.append(out)
      }
    }
    if let out = reducer.finish() { emitted.append(out) }

    XCTAssertEqual(reducer.mergedStaticFrames, 0)
    XCTAssertEqual(reducer.droppedRedundantFrames, 2)
    XCTAssertEqual(emitted.map(\.frame), [0, 2])
    XCTAssertEqual(emitted.map(\.delay).reduce(0, +), 0.16, accuracy: 1e-9)

    // With 0.05s frame delay and 12 FPS floor (max delay ~0.083s), 0.05 + 0.05 = 0.10 > 0.0833 -> no drop.
    var floorReducer = GIFStreamingFrameReducer<Int>(
      staticMergeRatio: 0.001,
      redundantDropMean: 0.35,
      minFPS: 12.0
    )
    var floorEmitted: [GIFStreamingFrameReducer<Int>.Output] = []
    for (index, sig) in sigs.enumerated() {
      if let out = floorReducer.append(frame: index, signature: sig, delay: 0.05) {
        floorEmitted.append(out)
      }
    }
    if let out = floorReducer.finish() { floorEmitted.append(out) }

    XCTAssertEqual(floorReducer.droppedRedundantFrames, 0)
    XCTAssertEqual(floorEmitted.map(\.frame), [0, 1, 2, 3])
  }

  func testFrameCapIndices_caps450To300PreservingFullRange() {
    let intervals = GIFFrameCapIndices.keptIntervals(frameCount: 450, maxFrames: 300)
    XCTAssertEqual(intervals.count, 300)
    XCTAssertEqual(intervals.first?.lowerBound, 0)
    XCTAssertEqual(intervals.last?.upperBound, 450)
    let totalCovered = intervals.reduce(0) { $0 + $1.count }
    XCTAssertEqual(totalCovered, 450)
  }

  func testWeChatPresetSpecAndEndToEndConversion() async throws {
    let preset = GIFQualityPreset.wechat
    XCTAssertEqual(preset.maxFrames, 300)
    XCTAssertEqual(preset.maxWidth, 640)
    XCTAssertEqual(preset.targetMaxBytes, 6 * 1024 * 1024)
    XCTAssertEqual(preset.fps, 15)
    XCTAssertEqual(preset.minFPS, 12)
    XCTAssertEqual(preset.staticMergeRatio, 0.001)
    XCTAssertEqual(preset.redundantDropMean, 0.35)

    // 2s video with identical frames collapses static runs via ImageIO + reducer without losing duration.
    let videoURL = try await makeVideo(duration: 2, solidValue: 42)
    let gifURL = try await GIFConverter.convert(
      videoURL: videoURL,
      options: .preset(.wechat)
    ) { _ in }

    let attrs = try FileManager.default.attributesOfItem(atPath: gifURL.path)
    let sizeBytes = try XCTUnwrap(attrs[.size] as? Int)
    XCTAssertLessThanOrEqual(sizeBytes, 6 * 1024 * 1024)

    let source = try XCTUnwrap(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
    let frameCount = CGImageSourceGetCount(source)
    XCTAssertGreaterThan(frameCount, 0)
    XCTAssertLessThanOrEqual(frameCount, 300)

    let firstFrame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertLessThanOrEqual(firstFrame.width, 640)

    var totalDelay = 0.0
    for index in 0 ..< frameCount {
      totalDelay += GIFFrameCapIndices.frameDelay(in: source, at: index)
    }
    XCTAssertEqual(totalDelay, 2.0, accuracy: 0.25)
  }

  func testPostEncodeOptimizer_binarySearchFindsMildestStageInLogarithmicProbes() {
    // 9-stage monotonically decreasing byte sizes (simulating a 22MB raw GIF targeting 6MB budget).
    let stageSizes = [18_000_000, 14_000_000, 11_500_000, 9_800_000, 8_200_000, 7_100_000, 6_400_000, 5_390_000, 3_600_000]
    let budget = 6 * 1024 * 1024
    var probes: [Int] = []

    let result = GIFPostEncodeOptimizer.searchBestBudgetStage(
      rawBytes: 22_000_000,
      targetMaxBytes: budget,
      ladderCount: stageSizes.count
    ) { index in
      probes.append(index)
      return stageSizes[index]
    }

    XCTAssertEqual(result.bestMeetingIndex, 7, "Should pick stage 7 (mildest stage <= 6MB)")
    XCTAssertEqual(result.bestMeetingBytes, 5_390_000)
    XCTAssertLessThanOrEqual(probes.count, 4, "Binary search must probe at most 4 stages instead of 8 linear runs (got \(probes))")
  }

  func testPostEncodeOptimizer_reportsSmoothProgressBeyond76Percent() async throws {
    let videoURL = try await makeVideo(duration: 1.5)
    var reported: [Double] = []

    _ = try await GIFConverter.convert(
      videoURL: videoURL,
      options: .preset(.wechat)
    ) { progress in
      reported.append(progress)
    }

    XCTAssertTrue(reported.contains(where: { $0 > 0.76 && $0 < 1.0 }), "Optimizer should report progress between 0.76 and 1.0: \(reported)")
    XCTAssertEqual(reported.last ?? 0, 1.0, accuracy: 0.001)
  }

  private func makeVideo(duration: TimeInterval, solidValue: UInt8? = nil) async throws -> URL {
    let url = directory.appendingPathComponent("source.mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: 64,
        AVVideoHeightKey: 64,
      ]
    )
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: 64,
        kCVPixelBufferHeightKey as String: 64,
      ]
    )
    writer.add(input)
    guard writer.startWriting() else {
      throw writer.error ?? NSError(domain: "GIFConverterTests", code: 1)
    }
    writer.startSession(atSourceTime: .zero)

    let frameRate: Int32 = 30
    let frameCount = Int(duration * Double(frameRate))
    for index in 0 ..< frameCount {
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 1_000_000)
      }
      var pixelBuffer: CVPixelBuffer?
      let status = CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
      guard status == kCVReturnSuccess, let pixelBuffer else {
        throw NSError(domain: "GIFConverterTests", code: 2)
      }
      CVPixelBufferLockBaseAddress(pixelBuffer, [])
      if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
        let byteValue = solidValue.map { Int32($0) } ?? Int32(index * 8 % 256)
        memset(base, byteValue, CVPixelBufferGetDataSize(pixelBuffer))
      }
      CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
      guard adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: frameRate)) else {
        throw writer.error ?? NSError(domain: "GIFConverterTests", code: 3)
      }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: frameRate))
    await writer.finishWriting()
    if let error = writer.error { throw error }
    return url
  }
}
