//
//  ClipOCRIndexer.swift
//  Rockshot
//
//  [INPUT]: OCRService.recognizeWithVision（只走本机 Vision）；ClipLibraryStore；CaptureHistoryStore；
//           ClipboardLibraryPreferences.recognizeImageText
//  [OUTPUT]: ClipOCRIndexer（start；串行为图片剪贴和截图补齐识别文字）
//  [POS]: 让“图片里的字”能被面板搜到。剪贴入库通知和截图历史变化都会排队，一次只跑一张。
//         刻意不用用户配置的自定义 OCR 端点：剪贴板内容不得离开本机。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import AVFoundation
import Combine
import ImageIO

@MainActor
final class ClipOCRIndexer {
  static let shared = ClipOCRIndexer()

  nonisolated deinit {}

  private enum Job: Hashable {
    case clip(UUID)
    case capture(UUID)
  }

  private var queue: [Job] = []
  private var queued: Set<Job> = []
  private var isRunning = false
  private var cancellables: Set<AnyCancellable> = []

  private let store: ClipLibraryStore
  private let captures: CaptureHistoryStore

  init(store: ClipLibraryStore? = nil, captures: CaptureHistoryStore? = nil) {
    self.store = store ?? .shared
    self.captures = captures ?? .shared
  }

  func start() {
    guard cancellables.isEmpty else { return }

    NotificationCenter.default.publisher(for: .clipLibraryDidIngest)
      .compactMap { $0.object as? UUID }
      .sink { [weak self] id in self?.enqueue(.clip(id)) }
      .store(in: &cancellables)

    // 截图被原地标注/打码保存后，立即清空旧识别文本并重新识别，杜绝已打码敏感词残留在索引中。
    NotificationCenter.default.publisher(for: .captureHistoryFileDidChange)
      .compactMap { $0.userInfo?["recordIDs"] as? [UUID] }
      .sink { [weak self] ids in
        guard let self else { return }
        for id in ids {
          self.store.clearCaptureText(for: id)
          self.enqueue(.capture(id))
        }
      }
      .store(in: &cancellables)

    // 截图历史变化（含启动后首次发布）时，补齐尚未识别的截图。
    captures.$records
      .debounce(for: .seconds(1.5), scheduler: RunLoop.main)
      .sink { [weak self] _ in self?.enqueueMissingCaptures() }
      .store(in: &cancellables)

    store.$records
      .first(where: { !$0.isEmpty })
      .sink { [weak self] records in
        for record in records where record.kind == .image && record.ocrText == nil {
          self?.enqueue(.clip(record.id))
        }
      }
      .store(in: &cancellables)
  }

  private func enqueueMissingCaptures() {
    let indexed = store.captureTexts
    let includeVideos = ClipboardLibraryPreferences.indexVideoText()
    for record in captures.records where indexed[record.id] == nil {
      if record.captureType == .screenshot || (includeVideos && record.captureType == .video) {
        enqueue(.capture(record.id))
      }
    }
  }

  private func enqueue(_ job: Job) {
    guard ClipboardLibraryPreferences.recognizeImageText(), !queued.contains(job) else { return }
    queued.insert(job)
    queue.append(job)
    drain()
  }

  private func drain() {
    guard !isRunning, !queue.isEmpty else { return }
    isRunning = true
    let job = queue.removeFirst()
    Task { @MainActor in
      defer { self.queued.remove(job) }
      await self.run(job)
      self.isRunning = false
      self.drain()
    }
  }

  // ============================================================
  // MARK: - Recognition
  // ============================================================

  /// Maximum long edge fed into background clipboard/history OCR indexing.
  /// Caps transient bitmap memory to ~14 MB instead of decoding raw 5K/8K images on main actor.
  nonisolated private static let maxIndexingPixelSize = 2400

  private func run(_ job: Job) async {
    switch job {
    case .clip(let id):
      guard let record = store.records.first(where: { $0.id == id }) ?? (try? store.fetchRecords())?.first(where: { $0.id == id }),
            record.kind == .image
      else { return }
      let payloads = store.payloads
      let fallbackURL = record.fileURLs.first
      let candidateURLs = payloads.imageRepresentationURLs(id: id)
      guard let image = await OCRWorkQueue.run({
        Self.decodeDownsampledCGImage(fallbackFileURL: fallbackURL, representationURLs: candidateURLs)
      }) else { return }
      store.setOCRText(await recognize(image), for: id)

    case .capture(let id):
      guard let record = captures.records.first(where: { $0.id == id }), record.fileExists else { return }
      let fileURL = record.fileURL
      if record.captureType == .video {
        guard ClipboardLibraryPreferences.indexVideoText() else { return }
        let indexedText = await recognizeVideoText(at: fileURL)
        store.setCaptureText(indexedText, for: id)
      } else {
        guard let image = await OCRWorkQueue.run({
          Self.decodeDownsampledCGImage(from: fileURL)
        }) else { return }
        store.setCaptureText(await recognize(image), for: id)
      }
    }
  }

  /// 对录屏按约 4 秒间隔抽最多 8 帧做本机 Vision OCR 去重，并合并同名 SRT/VTT 字幕全文，
  /// 让剪贴板/历史面板可直接按画面文字与语音内容检索历史录屏。
  private func recognizeVideoText(at videoURL: URL) async -> String {
    var uniqueLines: [String] = []
    var seen = Set<String>()

    func appendText(_ raw: String) {
      for line in raw.components(separatedBy: .newlines) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { continue }
        let key = trimmed.lowercased()
        if seen.insert(key).inserted {
          uniqueLines.append(trimmed)
        }
      }
    }

    // 1. 优先吸收已存在的同名 SRT / VTT 字幕文本（零额外算力）
    for ext in ["srt", "vtt"] {
      let sidecar = videoURL.deletingPathExtension().appendingPathExtension(ext)
      if let content = try? String(contentsOf: sidecar, encoding: .utf8) {
        appendText(Self.stripSubtitleMarkup(content))
      }
    }

    // 2. 低功耗抽帧 OCR（最多 8 帧，长边限制 1600px）
    let frames = await Self.sampleVideoKeyframes(at: videoURL, maxFrames: 8, intervalSeconds: 4.0)
    for frame in frames {
      let text = await recognize(frame)
      if !text.isEmpty {
        appendText(text)
      }
    }

    return uniqueLines.joined(separator: "\n")
  }

  nonisolated static func stripSubtitleMarkup(_ raw: String) -> String {
    raw.components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { line in
        guard !line.isEmpty else { return false }
        if line == "WEBVTT" || line.contains("-->") { return false }
        if line.allSatisfy(\.isNumber) { return false }
        return true
      }
      .joined(separator: "\n")
  }

  nonisolated private static func sampleVideoKeyframes(
    at url: URL,
    maxFrames: Int,
    intervalSeconds: Double
  ) async -> [CGImage] {
    let asset = AVURLAsset(url: url)
    guard let duration = try? await asset.load(.duration) else { return [] }
    let totalSeconds = duration.seconds
    guard totalSeconds.isFinite, totalSeconds > 0.1 else { return [] }

    let sampleCount = min(maxFrames, max(1, Int(ceil(totalSeconds / intervalSeconds))))
    let step = totalSeconds / Double(sampleCount)
    let times: [CMTime] = (0..<sampleCount).map { index in
      let sec = min(totalSeconds * 0.95, Double(index) * step + min(0.5, totalSeconds * 0.1))
      return CMTime(seconds: sec, preferredTimescale: 600)
    }

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1600, height: 1600)
    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.8, preferredTimescale: 600)
    generator.requestedTimeToleranceAfter = CMTime(seconds: 0.8, preferredTimescale: 600)

    var images: [CGImage] = []
    for time in times {
      if let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) {
        images.append(cgImage)
      }
    }
    return images
  }

  nonisolated private static func decodeDownsampledCGImage(
    fallbackFileURL: URL?,
    representationURLs: [URL]
  ) -> CGImage? {
    if let fallbackFileURL, let img = decodeDownsampledCGImage(from: fallbackFileURL) {
      return img
    }
    for url in representationURLs {
      if let img = decodeDownsampledCGImage(from: url) {
        return img
      }
    }
    return nil
  }

  nonisolated private static func decodeDownsampledCGImage(from url: URL) -> CGImage? {
    autoreleasepool {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
        return nil
      }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxIndexingPixelSize,
      ]
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        ?? CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
  }

  /// Fast `<1ms` grayscale gradient pre-filter for silent background indexing.
  /// Skips cold-starting the ~135 MB Vision OCR helper daemon on solid colors, smooth gradients,
  /// or blank wallpapers that have virtually zero sharp stroke transitions.
  nonisolated static func likelyContainsText(_ image: CGImage) -> Bool {
    guard image.width > 8, image.height > 8 else { return false }
    let maxSide = 128
    let scale = min(1.0, Double(maxSide) / Double(max(image.width, image.height)))
    let width = max(8, Int((Double(image.width) * scale).rounded()))
    let height = max(8, Int((Double(image.height) * scale).rounded()))
    var gray = [UInt8](repeating: 0, count: width * height)
    guard let context = CGContext(
      data: &gray,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width,
      space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) else {
      return true
    }
    context.interpolationQuality = .low
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

    let threshold = 26
    var sharpEdges = 0
    for y in 0 ..< (height - 1) {
      let rowOffset = y * width
      let nextRowOffset = (y + 1) * width
      for x in 0 ..< (width - 1) {
        let p = Int(gray[rowOffset + x])
        let dx = abs(Int(gray[rowOffset + x + 1]) - p)
        let dy = abs(Int(gray[nextRowOffset + x]) - p)
        if dx >= threshold || dy >= threshold {
          sharpEdges += 1
        }
      }
    }
    let total = max(1, (width - 1) * (height - 1))
    // Conservative 0.35% threshold keeps even a single short line of text on a large canvas.
    return Double(sharpEdges) / Double(total) >= 0.0035
  }

  /// 识别失败或无文字时返回空串：同一张图不再重试。
  private func recognize(_ image: CGImage) async -> String {
    let shouldRunVision = await OCRWorkQueue.run { Self.likelyContainsText(image) }
    guard shouldRunVision else { return "" }
    do {
      let result = try await OCRService.shared.recognizeForBackgroundIndexing(OCRRequest(image: image))
      return result.text
    } catch {
      return ""
    }
  }
}
