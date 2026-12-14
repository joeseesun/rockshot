//
//  VisionOCRWorker.swift
//  Rockshot
//
//  Off-main execution for the CPU-heavy parts of OCR: bitmap normalization,
//  Core Image filtering, and synchronous Vision requests.
//

import CoreGraphics
import CoreImage
import Darwin
import Foundation
import Vision

/// Dedicated GCD queue for blocking image/Vision work.
///
/// `VNImageRequestHandler.perform` is synchronous and can take hundreds of
/// milliseconds per pass (accurate recognition, several fallback profiles). Running it on
/// the main actor froze the UI; running it inside a Swift Task would pin a
/// cooperative-pool thread. A separate queue keeps both free.
nonisolated enum OCRWorkQueue {
  private static let queue = DispatchQueue(
    label: "com.rockshot.ocr.work",
    qos: .userInitiated,
    attributes: .concurrent
  )

  static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        let result: Result<T, Error> = autoreleasepool {
          Result { try work() }
        }
        continuation.resume(with: result)
      }
    }
  }

  static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
      queue.async {
        let value: T = autoreleasepool {
          work()
        }
        continuation.resume(returning: value)
      }
    }
  }
}

/// Sendable snapshot of a `VisionOCRProfile`'s request settings.
nonisolated struct VisionRecognitionConfiguration: Sendable {
  let usesLanguageCorrection: Bool
  let recognitionLanguages: [String]
  let customWords: [String]
  let minimumTextHeight: Float?
  let automaticallyDetectsLanguage: Bool

  func configure(_ request: VNRecognizeTextRequest) {
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = usesLanguageCorrection
    if !recognitionLanguages.isEmpty {
      request.recognitionLanguages = recognitionLanguages
    }
    if !customWords.isEmpty {
      request.customWords = customWords
    }
    if let minimumTextHeight {
      request.minimumTextHeight = minimumTextHeight
    }
    if #available(macOS 13.0, *) {
      request.automaticallyDetectsLanguage = automaticallyDetectsLanguage
    }
  }
}

/// One recognized text candidate, detached from Vision's observation objects.
nonisolated struct VisionTextCandidate: Sendable {
  let string: String
  let confidence: Float
}

/// One recognized line with its top candidates (best first).
nonisolated struct VisionTextObservation: Sendable {
  let candidates: [VisionTextCandidate]
  let boundingBox: CGRect
}

nonisolated enum VisionOCRWorker {
  /// Runs text recognition in the embedded short-lived `rockshot` helper process when available,
  /// keeping Vision/Espresso's ~135 MB neural network weights out of the resident menu-bar app
  /// and returning 100% of those dirty pages to macOS once idle. Falls back in-process seamlessly.
  static func recognizeText(
    in image: CGImage,
    configuration: VisionRecognitionConfiguration
  ) async throws -> [VisionTextObservation] {
    try await OCRWorkQueue.run {
      if let remote = VisionOCRHelperClient.shared.recognizeIfAvailable(in: image, configuration: configuration) {
        return remote
      }
      return try recognizeInProcess(in: image, configuration: configuration)
    }
  }

  static func terminateIdleHelper() {
    VisionOCRHelperClient.shared.terminateIfIdle()
  }

  /// Spawns the OCR daemon and loads Vision/Espresso weights while the user drags a selection,
  /// removing cold-start latency from mouse-up OCR / Translate recognition.
  static func prewarmHelper() {
    VisionOCRHelperClient.shared.prewarm()
  }

  private static func recognizeInProcess(
    in image: CGImage,
    configuration: VisionRecognitionConfiguration
  ) throws -> [VisionTextObservation] {
    try autoreleasepool {
      let request = VNRecognizeTextRequest()
      configuration.configure(request)
      let handler = VNImageRequestHandler(cgImage: image, options: [:])
      try handler.perform([request])
      return (request.results ?? []).map { observation in
        VisionTextObservation(
          candidates: observation.topCandidates(5).map {
            VisionTextCandidate(string: $0.string, confidence: $0.confidence)
          },
          boundingBox: observation.boundingBox
        )
      }
    }
  }

  /// Draw the image into a standard sRGB bitmap so Vision can read it.
  /// Fixes `TextRecognition.CRImageReaderError` on IOSurface-backed images from
  /// `SCScreenshotManager`. Returns nil when normalization is not possible.
  static func normalizedImageForVision(_ image: CGImage) -> CGImage? {
    let width = image.width
    let height = image.height
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? image.colorSpace ?? CGColorSpaceCreateDeviceRGB()

    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
      return nil
    }

    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }

  static func makeContrastEnhancedImage(from image: CGImage) -> CGImage? {
    autoreleasepool {
      let ciImage = CIImage(cgImage: image)

      guard
        let colorControls = CIFilter(name: "CIColorControls"),
        let sharpen = CIFilter(name: "CISharpenLuminance")
      else {
        return nil
      }

      colorControls.setValue(ciImage, forKey: kCIInputImageKey)
      colorControls.setValue(0, forKey: kCIInputSaturationKey)
      colorControls.setValue(1.32, forKey: kCIInputContrastKey)
      colorControls.setValue(0.02, forKey: kCIInputBrightnessKey)

      guard let normalizedImage = colorControls.outputImage?.cropped(to: ciImage.extent) else {
        return nil
      }

      sharpen.setValue(normalizedImage, forKey: kCIInputImageKey)
      sharpen.setValue(0.45, forKey: kCIInputSharpnessKey)

      guard let outputImage = sharpen.outputImage?.cropped(to: ciImage.extent) else {
        return nil
      }

      // Ephemeral software CIContext avoids pinning a 50+ MB Metal command/texture heap at idle.
      let context = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: true,
      ])
      return context.createCGImage(outputImage, from: ciImage.extent)
    }
  }
}

// ============================================================
// MARK: - Out-of-Process Idle-Exiting Vision Helper Client
// ============================================================

private nonisolated final class VisionOCRHelperClient: @unchecked Sendable {
  static let shared = VisionOCRHelperClient()

  private struct WireRequest: Codable {
    let rawPath: String
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let usesLanguageCorrection: Bool
    let recognitionLanguages: [String]
    let customWords: [String]
    let minimumTextHeight: Float?
    let automaticallyDetectsLanguage: Bool
  }

  private struct WireCandidate: Codable {
    let string: String
    let confidence: Float
  }

  private struct WireObservation: Codable {
    let candidates: [WireCandidate]
    let x: Double
    let y: Double
    let w: Double
    let h: Double
  }

  private struct WireResponse: Codable {
    let observations: [WireObservation]?
    let error: String?
  }

  private let ipcQueue = DispatchQueue(label: "com.rockshot.ocr.helper.ipc", qos: .userInitiated)
  private var process: Process?
  private var stdinHandle: FileHandle?
  private var stdoutHandle: FileHandle?

  private var helperExecutableURL: URL? {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
      return nil
    }
    let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/rockshot")
    return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
  }

  func recognizeIfAvailable(
    in image: CGImage,
    configuration: VisionRecognitionConfiguration
  ) -> [VisionTextObservation]? {
    guard let helperURL = helperExecutableURL else { return nil }
    let width = image.width
    let height = image.height
    guard width > 0, height > 0 else { return nil }

    let bytesPerRow = width * 4
    let byteCount = height * bytesPerRow
    var rawData = Data(count: byteCount)
    let rendered: Bool = rawData.withUnsafeMutableBytes { ptr in
      guard let base = ptr.baseAddress else { return false }
      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
      guard let ctx = CGContext(
        data: base,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return false }
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard rendered else { return nil }

    let tempURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("rockshot-ocr-\(UUID().uuidString).raw")
    do {
      try rawData.write(to: tempURL)
      _ = chmod(tempURL.path, 0o600)
    } catch {
      return nil
    }
    rawData = Data() // Free local buffer immediately before IPC wait
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let req = WireRequest(
      rawPath: tempURL.path,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow,
      usesLanguageCorrection: configuration.usesLanguageCorrection,
      recognitionLanguages: configuration.recognitionLanguages,
      customWords: configuration.customWords,
      minimumTextHeight: configuration.minimumTextHeight,
      automaticallyDetectsLanguage: configuration.automaticallyDetectsLanguage
    )

    return ipcQueue.sync {
      if let result = sendOnce(req, helperURL: helperURL) {
        return result
      }
      teardownLocked()
      return sendOnce(req, helperURL: helperURL)
    }
  }

  func terminateIfIdle() {
    ipcQueue.async { [weak self] in
      self?.teardownLocked()
    }
  }

  func prewarm() {
    ipcQueue.async { [weak self] in
      guard let self,
            let helperURL = self.helperExecutableURL else { return }
      if let proc = self.process, proc.isRunning {
        return
      }
      let width = 16
      let height = 16
      let bytesPerRow = width * 4
      let rawData = Data(repeating: 0xFF, count: bytesPerRow * height)
      let tempURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("rockshot-ocr-prewarm-\(UUID().uuidString).raw")
      do {
        try rawData.write(to: tempURL)
        _ = chmod(tempURL.path, 0o600)
      } catch {
        return
      }
      defer { try? FileManager.default.removeItem(at: tempURL) }

      let req = WireRequest(
        rawPath: tempURL.path,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        usesLanguageCorrection: false,
        recognitionLanguages: ["en-US"],
        customWords: [],
        minimumTextHeight: nil,
        automaticallyDetectsLanguage: false
      )
      _ = self.sendOnce(req, helperURL: helperURL)
    }
  }

  private func sendOnce(_ req: WireRequest, helperURL: URL) -> [VisionTextObservation]? {
    guard ensureProcessLocked(helperURL: helperURL),
          let stdinHandle,
          let stdoutHandle,
          var payload = try? JSONEncoder().encode(req)
    else { return nil }

    payload.append(0x0A)
    do {
      try stdinHandle.write(contentsOf: payload)
      guard let lineData = try readLineLocked(from: stdoutHandle) else {
        return nil
      }
      let decoded = try JSONDecoder().decode(WireResponse.self, from: lineData)
      guard let obs = decoded.observations else { return nil }
      return obs.map { item in
        VisionTextObservation(
          candidates: item.candidates.map { VisionTextCandidate(string: $0.string, confidence: $0.confidence) },
          boundingBox: CGRect(x: item.x, y: item.y, width: item.w, height: item.h)
        )
      }
    } catch {
      return nil
    }
  }

  private func ensureProcessLocked(helperURL: URL) -> Bool {
    if let proc = process, proc.isRunning {
      return true
    }
    teardownLocked()

    let inPipe = Pipe()
    let outPipe = Pipe()
    _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

    let proc = Process()
    proc.executableURL = helperURL
    proc.arguments = ["--internal-vision-ocr-daemon"]
    proc.standardInput = inPipe
    proc.standardOutput = outPipe
    proc.standardError = FileHandle.nullDevice
    proc.qualityOfService = .userInitiated

    do {
      try proc.run()
      process = proc
      stdinHandle = inPipe.fileHandleForWriting
      stdoutHandle = outPipe.fileHandleForReading
      return true
    } catch {
      return false
    }
  }

  private func readLineLocked(from handle: FileHandle) throws -> Data? {
    let fd = handle.fileDescriptor
    var accumulated = Data()
    var chunk = [UInt8](repeating: 0, count: 32_768)
    while true {
      var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      let ready = Darwin.poll(&pfd, 1, 15_000)
      if ready <= 0 {
        // Timeout (0) or error (<0): caller tears down hung helper and falls back in-process.
        return nil
      }
      let bytesRead = Darwin.read(fd, &chunk, chunk.count)
      if bytesRead < 0 {
        if errno == EINTR { continue }
        return nil
      }
      if bytesRead == 0 {
        return accumulated.isEmpty ? nil : accumulated
      }
      if let newlineIdx = chunk[0..<bytesRead].firstIndex(of: 0x0A) {
        accumulated.append(contentsOf: chunk[0..<newlineIdx])
        return accumulated
      }
      accumulated.append(contentsOf: chunk[0..<bytesRead])
      if accumulated.count > 16 * 1024 * 1024 {
        return nil
      }
    }
  }

  private func teardownLocked() {
    try? stdinHandle?.close()
    try? stdoutHandle?.close()
    if let proc = process, proc.isRunning {
      proc.terminate()
      kill(proc.processIdentifier, SIGKILL)
    }
    stdinHandle = nil
    stdoutHandle = nil
    process = nil
  }
}
