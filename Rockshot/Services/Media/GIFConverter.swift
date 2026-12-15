//
//  GIFConverter.swift
//  Rockshot
//
//  [INPUT]: AVFoundation, CoreGraphics, ImageIO, UniformTypeIdentifiers; GIFFrameOptimizer, GIFQualityPreset, SandboxFileAccessManager, DiagnosticLogger
//  [OUTPUT]: GIFConverter（Options / convert）、GIFFrameSequencer、GIFConversionError
//  [POS]: 将录屏视频转换为高质量、体积受控的动态 GIF（纯 Apple 框架 + 可选 gifsicle 后压缩），
//         支持实时静止帧合并、低动态冗余抽帧、帧数上限控制与渐进压缩阶梯。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Converts a video file to an animated GIF using content-aware frame reduction and adaptive compression.
@MainActor
final class GIFConverter {

  /// GIF generation parameters
  nonisolated struct Options {
    /// Target extraction frame rate before static/redundant frame reduction.
    var fps: Int = 15

    /// Max output width in pixels (source width used if smaller).
    var maxWidth: CGFloat = 960

    /// Infinite loop by default.
    var loopCount: Int = 0

    /// Optional hard cap on output frames (uniformly decimated while preserving timing).
    var maxFrames: Int? = nil

    /// Optional byte budget triggering adaptive color/lossy/scale post-encode ladder.
    var targetMaxBytes: Int? = nil

    /// Fraction of changed 80×80 grayscale pixels below which consecutive frames are merged.
    var staticMergeRatio: Double = 0.001

    /// Mean grayscale delta below which every second near-static frame is folded.
    var redundantDropMean: Double? = nil

    /// Local FPS floor respected when folding low-motion redundant frames.
    var minFPS: Double? = nil

    /// Progressive compression stages (mildest first) evaluated when `gifsicle` is available.
    var encodeLadder: [GIFEncodeLadderStage] = [GIFEncodeLadderStage(colors: 256, lossy: 0, scale: 1.0)]

    /// Balanced defaults: 15fps @ up to 960px wide with lossless static-frame merging.
    nonisolated static let `default` = Options()

    /// Builds `Options` matching a user-selected `GIFQualityPreset`.
    nonisolated static func preset(_ preset: GIFQualityPreset) -> Options {
      preset.converterOptions
    }
  }

  /// Convert a video file to animated GIF.
  static func convert(
    videoURL: URL,
    options: Options = .default,
    onProgress: @escaping (Double) -> Void
  ) async throws -> URL {
    let sourceAccess = SandboxFileAccessManager.shared.beginAccessingURL(videoURL)
    let outputDirectoryAccess = SandboxFileAccessManager.shared.beginAccessingURL(
      videoURL.deletingLastPathComponent())
    defer {
      sourceAccess.stop()
      outputDirectoryAccess.stop()
    }
    DiagnosticLogger.shared.log(.info, .recording, "GIF conversion pipeline started", context: [
      "file": videoURL.lastPathComponent,
      "fps": "\(options.fps)",
      "maxWidth": "\(Int(options.maxWidth))",
      "maxFrames": options.maxFrames.map(String.init) ?? "none",
      "targetMaxKB": options.targetMaxBytes.map { "\($0 / 1024)" } ?? "none",
    ])

    let asset = AVURLAsset(url: videoURL)
    let duration = try await asset.load(.duration)
    let durationSeconds = CMTimeGetSeconds(duration)

    guard durationSeconds > 0, durationSeconds.isFinite else {
      DiagnosticLogger.shared.log(.error, .recording, "GIF conversion invalid video duration", context: [
        "file": videoURL.lastPathComponent,
        "durationSeconds": "\(durationSeconds)",
      ])
      throw GIFConversionError.invalidVideo
    }

    let videoTrack = try? await asset.loadTracks(withMediaType: .video).first
    let naturalSize: CGSize
    if let track = videoTrack {
      naturalSize = (try? await track.load(.naturalSize)) ?? CGSize(width: 640, height: 480)
    } else {
      DiagnosticLogger.shared.log(.warning, .recording, "GIF conversion found no video track; using fallback size", context: [
        "file": videoURL.lastPathComponent
      ])
      naturalSize = CGSize(width: 640, height: 480)
    }

    // Scale only if source exceeds maxWidth — never upscale.
    let scale = min(1.0, options.maxWidth / max(1, naturalSize.width))
    let outputWidth = max(2, Int((naturalSize.width * scale).rounded()))
    let outputHeight = max(2, Int((naturalSize.height * scale).rounded()))

    let totalFrames = Int(ceil(durationSeconds * Double(options.fps)))
    guard totalFrames > 0 else {
      DiagnosticLogger.shared.log(.error, .recording, "GIF conversion has no frame times", context: [
        "durationSeconds": String(format: "%.3f", durationSeconds),
        "fps": "\(options.fps)",
      ])
      throw GIFConversionError.noFrames
    }

    var frameTimes: [NSValue] = []
    frameTimes.reserveCapacity(totalFrames)
    for i in 0..<totalFrames {
      let time = CMTime(seconds: Double(i) / Double(options.fps), preferredTimescale: 9600)
      frameTimes.append(NSValue(time: time))
    }

    let generator = AVAssetImageGenerator(asset: asset)
    generator.maximumSize = CGSize(width: outputWidth, height: outputHeight)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.02, preferredTimescale: 9600)
    generator.requestedTimeToleranceAfter = CMTime(seconds: 0.02, preferredTimescale: 9600)

    let workDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-gifconv-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: workDir) }

    let rawGIFURL = workDir.appendingPathComponent("raw.gif")
    guard let destination = CGImageDestinationCreateWithURL(
      rawGIFURL as CFURL,
      UTType.gif.identifier as CFString,
      totalFrames,
      nil
    ) else {
      throw GIFConversionError.destinationCreationFailed
    }

    let gifProperties: [String: Any] = [
      kCGImagePropertyGIFDictionary as String: [
        kCGImagePropertyGIFLoopCount as String: options.loopCount,
        kCGImagePropertyGIFHasGlobalColorMap as String: true,
      ]
    ]
    CGImageDestinationSetProperties(destination, gifProperties as CFDictionary)

    let reducer = GIFStreamingFrameReducer<CGImage>(
      staticMergeRatio: options.staticMergeRatio,
      redundantDropMean: options.redundantDropMean,
      minFPS: options.minFPS
    )
    let writer = GIFFrameWriter(
      destination: destination,
      sequencer: GIFFrameSequencer(frameDelay: 1.0 / Double(options.fps)),
      reducer: reducer
    )
    let expectedCount = frameTimes.count

    let progressStride = max(1, expectedCount / 36)
    try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<Void, Error>) in
      generator.generateCGImagesAsynchronously(forTimes: frameTimes) {
        requestedTime, image, _, result, _ in
        let requestedSeconds = CMTimeGetSeconds(requestedTime)
        let frameIndex = Int(round(requestedSeconds * Double(options.fps)))
        let completedCount = writer.resolve(index: frameIndex, image: result == .succeeded ? image : nil)

        if completedCount == expectedCount || completedCount % progressStride == 0 {
          let progress = Double(completedCount) / Double(expectedCount)
          Task { @MainActor in
            onProgress(progress * 0.72)
          }
        }

        if completedCount == expectedCount {
          writer.finish(frameCount: expectedCount)
          continuation.resume()
        }
      }
    }

    let stats = writer.stats
    guard stats.writtenFrames > 0 else {
      DiagnosticLogger.shared.log(.error, .recording, "GIF conversion produced no valid frames", context: [
        "file": videoURL.lastPathComponent,
        "expectedFrames": "\(expectedCount)",
        "writtenFrames": "\(stats.writtenFrames)",
      ])
      throw GIFConversionError.noFrames
    }

    let didFinalize = await Task.detached(priority: .userInitiated) {
      CGImageDestinationFinalize(destination)
    }.value
    guard didFinalize else {
      DiagnosticLogger.shared.log(.error, .recording, "GIF destination finalization failed", context: [
        "file": videoURL.lastPathComponent,
        "expectedFrames": "\(expectedCount)",
        "writtenFrames": "\(stats.writtenFrames)",
      ])
      throw GIFConversionError.finalizationFailed
    }

    onProgress(0.76)

    // Stage 3 & 4 run off-MainActor so UI/progress stays fluid.
    let gifURL = videoURL.deletingPathExtension().appendingPathExtension("gif")
    let finalStats = try await Task.detached(priority: .userInitiated) {
      var workingURL = rawGIFURL
      var finalFrames = stats.writtenFrames
      var cappedFramesDropped = 0

      if let maxFrames = options.maxFrames, stats.writtenFrames > maxFrames {
        let cappedURL = workDir.appendingPathComponent("capped.gif")
        finalFrames = try GIFFrameCapIndices.capGIFFile(
          at: workingURL,
          to: cappedURL,
          maxFrames: maxFrames,
          loopCount: options.loopCount
        )
        cappedFramesDropped = max(0, stats.writtenFrames - finalFrames)
        workingURL = cappedURL
      }

      let optimizedURL = workDir.appendingPathComponent("optimized.gif")
      let optimizeResult = GIFPostEncodeOptimizer.optimize(
        inputURL: workingURL,
        outputURL: optimizedURL,
        targetMaxBytes: options.targetMaxBytes,
        ladder: options.encodeLadder,
        loopCount: options.loopCount,
        onProgress: { fraction in
          let mapped = 0.76 + min(1.0, max(0.0, fraction)) * 0.22
          Task { @MainActor in
            onProgress(mapped)
          }
        }
      )

      try? FileManager.default.removeItem(at: gifURL)
      try FileManager.default.moveItem(at: optimizedURL, to: gifURL)

      return (
        finalFrames: finalFrames,
        cappedFramesDropped: cappedFramesDropped,
        optimizeResult: optimizeResult
      )
    }.value

    onProgress(1.0)

    let fileSizeMB = String(format: "%.2f", Double(finalStats.optimizeResult.outputBytes) / 1_048_576.0)
    let stageLabel = finalStats.optimizeResult.chosenStage.map {
      "c\($0.colors)-l\($0.lossy)-s\(String(format: "%.2f", $0.scale))"
    } ?? "raw"
    DiagnosticLogger.shared.log(.info, .recording, "GIF conversion completed", context: [
      "file": gifURL.lastPathComponent,
      "sourceFrames": "\(totalFrames)",
      "mergedStatic": "\(stats.mergedStaticFrames)",
      "droppedRedundant": "\(stats.droppedRedundantFrames)",
      "cappedDropped": "\(finalStats.cappedFramesDropped)",
      "finalFrames": "\(finalStats.finalFrames)",
      "fileSizeMB": fileSizeMB,
      "stage": stageLabel,
      "gifsicle": "\(finalStats.optimizeResult.usedGifsicle)",
      "metBudget": "\(finalStats.optimizeResult.metBudget)",
    ])

    return gifURL
  }
}

// MARK: - Frame Sequencing

/// Orders frames that may arrive out of order and assigns GIF delays. A frame that fails to
/// decode does not shorten the animation: its time is folded into the previous frame's delay.
nonisolated struct GIFFrameSequencer<Frame> {
  struct Output {
    let frame: Frame
    let delay: Double
  }

  let frameDelay: Double
  private var nextIndex = 0
  private var pendingResults: [Int: Frame?] = [:]
  private var held: Output?
  private var leadingMissingDelay = 0.0

  init(frameDelay: Double) {
    self.frameDelay = frameDelay
  }

  /// Records the result for `index` (nil = failed) and returns frames now ready to encode.
  mutating func resolve(index: Int, frame: Frame?) -> [Output] {
    guard index >= nextIndex, pendingResults[index] == nil else { return [] }
    pendingResults[index] = .some(frame)

    var ready: [Output] = []
    while let result = pendingResults.removeValue(forKey: nextIndex) {
      nextIndex += 1
      guard let frame = result else {
        if let current = held {
          held = Output(frame: current.frame, delay: current.delay + frameDelay)
        } else {
          leadingMissingDelay += frameDelay
        }
        continue
      }
      if let current = held {
        ready.append(current)
      }
      held = Output(frame: frame, delay: frameDelay + leadingMissingDelay)
      leadingMissingDelay = 0
    }
    return ready
  }

  /// Flushes the last held frame. Indices below `frameCount` never resolved count as missing.
  mutating func finish(frameCount: Int) -> [Output] {
    var ready: [Output] = []
    while nextIndex < frameCount {
      ready += resolve(index: nextIndex, frame: nil)
    }
    pendingResults.removeAll()
    if let current = held {
      ready.append(current)
      held = nil
    }
    return ready
  }
}

/// Feeds generator callbacks through sequencer -> streaming content reducer -> GIF destination.
private nonisolated final class GIFFrameWriter: @unchecked Sendable {
  struct Stats: Sendable {
    let writtenFrames: Int
    let mergedStaticFrames: Int
    let droppedRedundantFrames: Int
  }

  private let lock = NSLock()
  private let destination: CGImageDestination
  private var sequencer: GIFFrameSequencer<CGImage>
  private var reducer: GIFStreamingFrameReducer<CGImage>
  private var completedCount = 0
  private var _writtenFrames = 0

  init(
    destination: CGImageDestination,
    sequencer: GIFFrameSequencer<CGImage>,
    reducer: GIFStreamingFrameReducer<CGImage>
  ) {
    self.destination = destination
    self.sequencer = sequencer
    self.reducer = reducer
  }

  var stats: Stats {
    lock.withLock {
      Stats(
        writtenFrames: _writtenFrames,
        mergedStaticFrames: reducer.mergedStaticFrames,
        droppedRedundantFrames: reducer.droppedRedundantFrames
      )
    }
  }

  /// Returns the number of generator results received so far.
  func resolve(index: Int, image: CGImage?) -> Int {
    let resolved = lock.withLock {
      completedCount += 1
      let ordered = sequencer.resolve(index: index, frame: image)
      return (count: completedCount, ordered: ordered)
    }
    processOrdered(resolved.ordered)
    return resolved.count
  }

  func finish(frameCount: Int) {
    let ordered = lock.withLock { sequencer.finish(frameCount: frameCount) }
    processOrdered(ordered)
    let trailing = lock.withLock { reducer.finish() }
    if let trailing {
      addFrameToDestination(trailing)
    }
  }

  private func processOrdered(_ outputs: [GIFFrameSequencer<CGImage>.Output]) {
    let needsSignature = reducer.staticMergeRatio > 0 || reducer.redundantDropMean != nil
    for item in outputs {
      let signature = needsSignature ? GIFFrameSignature.from(item.frame) : nil
      let ready = lock.withLock {
        reducer.append(frame: item.frame, signature: signature, delay: item.delay)
      }
      if let ready {
        addFrameToDestination(ready)
      }
    }
  }

  private func addFrameToDestination(_ output: GIFStreamingFrameReducer<CGImage>.Output) {
    let frameProperties: [String: Any] = [
      kCGImagePropertyGIFDictionary as String: [
        kCGImagePropertyGIFDelayTime as String: output.delay,
        kCGImagePropertyGIFUnclampedDelayTime as String: output.delay,
      ]
    ]
    lock.withLock {
      CGImageDestinationAddImage(destination, output.frame, frameProperties as CFDictionary)
      _writtenFrames += 1
    }
  }
}

// MARK: - Errors

enum GIFConversionError: Error, LocalizedError {
  case invalidVideo
  case noFrames
  case destinationCreationFailed
  case finalizationFailed

  var errorDescription: String? {
    switch self {
    case .invalidVideo: return L10n.GIF.invalidVideo
    case .noFrames: return L10n.GIF.noFramesFromVideo
    case .destinationCreationFailed: return L10n.GIF.cannotCreateOutputFile
    case .finalizationFailed: return L10n.GIF.finalizeFailed
    }
  }
}
