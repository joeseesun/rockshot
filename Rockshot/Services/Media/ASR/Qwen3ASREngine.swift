//
//  Qwen3ASREngine.swift
//  Rockshot
//
/**
 * [INPUT]: depends on LocalASRModelManager, TranscriptAudioReader, TranscriptEngine, and VideoEditorTranscriptTypes
 * [OUTPUT]: provides LocalAudioChunker (silence-midpoint PCM chunking + 16-bit WAV writer + proportional CJK/Latin word timing) and Qwen3ASREngine (TranscriptEngine running Qwen3-ASR 0.6B + Forced Aligner or Whisper via CrispASR / llama-server)
 * [POS]: local on-device GGUF/GGML speech recognition engine inside Services/Media/ASR; invoked by VideoEditorTranscriptService when Qwen3-ASR or a local Whisper model is selected or auto-detected
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AVFoundation
import Foundation

nonisolated enum LocalAudioChunker {
  struct AudioChunk: Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval
    let sampleRange: Range<Int>
  }

  static let sampleRate: Int = 16_000

  /// Reads all audio tracks mixed down to 16 kHz mono Float32 samples.
  static func loadMono16kSamples(asset: AVAsset, tracks: [AVAssetTrack]) async throws -> [Float] {
    guard let format = TranscriptAudioReader.speechFormat() else {
      throw VideoEditorTranscriptError.failed("16 kHz audio format unavailable")
    }
    var samples: [Float] = []
    samples.reserveCapacity(16_000 * 60)
    try await TranscriptAudioReader.read(asset: asset, tracks: tracks, format: format) { buffer, _ in
      guard let channel = buffer.floatChannelData?[0] else { return }
      let count = Int(buffer.frameLength)
      samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
    }
    return samples
  }

  /// Splits 16 kHz mono samples into chunks near low-energy silence pauses between `targetSeconds` and `maxSeconds`.
  static func splitAtSilence(
    samples: [Float],
    sampleRate: Int = 16_000,
    targetSeconds: Double = 28.0,
    maxSeconds: Double = 45.0
  ) -> [AudioChunk] {
    guard !samples.isEmpty else { return [] }
    let targetFrames = max(sampleRate * 5, Int(targetSeconds * Double(sampleRate)))
    let maxFrames = max(targetFrames + sampleRate, Int(maxSeconds * Double(sampleRate)))
    let windowFrames = max(1, sampleRate / 10) // 100 ms energy window

    var chunks: [AudioChunk] = []
    var cursor = 0
    while cursor < samples.count {
      let remaining = samples.count - cursor
      if remaining <= maxFrames {
        chunks.append(AudioChunk(
          start: Double(cursor) / Double(sampleRate),
          end: Double(samples.count) / Double(sampleRate),
          sampleRange: cursor ..< samples.count
        ))
        break
      }

      let searchStart = cursor + targetFrames
      let searchEnd = min(samples.count - windowFrames, cursor + maxFrames)
      var bestSplit = searchEnd
      var lowestRMS = Float.greatestFiniteMagnitude

      var probe = searchStart
      while probe < searchEnd {
        var sumSquares: Float = 0
        let end = min(samples.count, probe + windowFrames)
        for index in probe ..< end {
          let v = samples[index]
          sumSquares += v * v
        }
        let rms = (sumSquares / Float(max(1, end - probe))).squareRoot()
        if rms < lowestRMS {
          lowestRMS = rms
          bestSplit = probe + (end - probe) / 2
          if rms < 0.004 { break }
        }
        probe += windowFrames
      }

      let endFrame = max(cursor + sampleRate, bestSplit)
      chunks.append(AudioChunk(
        start: Double(cursor) / Double(sampleRate),
        end: Double(endFrame) / Double(sampleRate),
        sampleRange: cursor ..< endFrame
      ))
      cursor = endFrame
    }
    return chunks
  }

  /// Writes 16 kHz mono 16-bit little-endian PCM WAV data.
  static func encodeWAV16kMono(samples: ArraySlice<Float>) -> Data {
    let frameCount = samples.count
    let dataBytes = UInt32(frameCount * 2)
    let riffSize = UInt32(36) + dataBytes
    var data = Data(capacity: 44 + Int(dataBytes))

    func appendASCII(_ text: String) { data.append(contentsOf: text.utf8) }
    func appendU32(_ value: UInt32) {
      var le = value.littleEndian
      withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    func appendU16(_ value: UInt16) {
      var le = value.littleEndian
      withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    appendASCII("RIFF")
    appendU32(riffSize)
    appendASCII("WAVE")
    appendASCII("fmt ")
    appendU32(16)
    appendU16(1) // PCM
    appendU16(1) // mono
    appendU32(16_000)
    appendU32(32_000) // byte rate
    appendU16(2) // block align
    appendU16(16) // bits per sample
    appendASCII("data")
    appendU32(dataBytes)

    for sample in samples {
      let clamped = max(-1.0, min(1.0, sample))
      let pcm = Int16((clamped * 32_767.0).rounded()).littleEndian
      withUnsafeBytes(of: pcm) { data.append(contentsOf: $0) }
    }
    return data
  }

  /// Strips SenseVoice/Qwen special tags like `<|zh|>`, `<|HAPPY|>`, `<|Speech|>` and normalizes whitespace.
  static func stripASRControlTags(_ raw: String) -> String {
    guard raw.contains("<|") else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    let cleaned = raw.replacingOccurrences(
      of: #"<\|[^|>]+\|>"#,
      with: "",
      options: .regularExpression
    )
    return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Tokenizes CJK characters and Latin words with attached punctuation into proportional word timings.
  static func distributeWords(text: String, start: TimeInterval, end: TimeInterval) -> [VideoEditorTranscriptWord] {
    let cleaned = stripASRControlTags(text)
    guard !cleaned.isEmpty else { return [] }
    let tokens = tokenizeForCaptions(cleaned)
    guard !tokens.isEmpty else { return [] }

    let span = max(0.08, end - start)
    let weights = tokens.map { max(0.5, Double($0.count)) }
    let totalWeight = max(0.5, weights.reduce(0, +))
    var cursor = start
    var words: [VideoEditorTranscriptWord] = []
    words.reserveCapacity(tokens.count)

    for (token, weight) in zip(tokens, weights) {
      let duration = span * (weight / totalWeight)
      words.append(VideoEditorTranscriptWord(start: cursor, duration: duration, text: token))
      cursor += duration
    }
    return words
  }

  static func tokenizeForCaptions(_ text: String) -> [String] {
    let punctuation: Set<Character> = [",", ".", "?", "!", ";", ":", "，", "。", "？", "！", "、", "；", "：", "…", "”", "’", ")", "）", "】"]
    var tokens: [String] = []
    var currentLatin = ""

    func flushLatin() {
      guard !currentLatin.isEmpty else { return }
      tokens.append(currentLatin)
      currentLatin = ""
    }

    for char in text {
      if char.isWhitespace {
        flushLatin()
      } else if punctuation.contains(char) {
        if !currentLatin.isEmpty {
          currentLatin.append(char)
          flushLatin()
        } else if !tokens.isEmpty {
          tokens[tokens.count - 1].append(char)
        }
      } else if VideoEditorCaptionSegmenter.isCJK(char) {
        flushLatin()
        tokens.append(String(char))
      } else {
        currentLatin.append(char)
      }
    }
    flushLatin()
    return tokens
  }
}

nonisolated final class Qwen3ASREngine: TranscriptEngine, @unchecked Sendable {
  let id: TranscriptEngineID = .localASR
  let modelID: String
  let storageRoot: URL
  private let cancelFlag = TranscriptCancelFlag()
  private let processLock = NSLock()
  private var activeProcess: Process?

  init(modelID: String = "qwen3-asr", storageRoot: URL = LocalASRModelManager.defaultStorageRoot()) {
    self.modelID = modelID
    self.storageRoot = storageRoot
  }

  func availability(for locale: Locale) async -> TranscriptEngineAvailability {
    guard let resolved = LocalASRModelManager.resolveModel(id: modelID, storageRoot: storageRoot) else {
      return LocalASRModelSpec.spec(for: modelID) != nil ? .needsModelDownload : .unsupported
    }
    if resolved.mmprojURL != nil {
      return LocalASRModelManager.findLlamaServer() != nil ? .available : .unsupported
    }
    if LocalASRModelManager.findCrispASR(storageRoot: storageRoot) != nil {
      return .available
    }
    if resolved.engine == .whisper, LocalASRModelManager.findWhisperCLI() != nil {
      return .available
    }
    return .needsModelDownload
  }

  func transcribe(
    asset: AVAsset,
    tracks: [AVAssetTrack],
    locale: Locale,
    contextualStrings: [String],
    progress: (@Sendable (TranscriptProgress) -> Void)?
  ) async throws -> TranscriptResult {
    cancelFlag.reset()
    guard let resolved = LocalASRModelManager.resolveModel(id: modelID, storageRoot: storageRoot) else {
      throw VideoEditorTranscriptError.failed("Local speech model \(modelID) is not installed")
    }

    let samples = try await LocalAudioChunker.loadMono16kSamples(asset: asset, tracks: tracks)
    try cancelFlag.check()
    guard !samples.isEmpty else { return TranscriptResult(words: []) }

    if let mmprojURL = resolved.mmprojURL {
      return try await transcribeWithCapwiseLlamaServer(
        modelURL: resolved.modelURL,
        mmprojURL: mmprojURL,
        samples: samples,
        contextualStrings: contextualStrings,
        progress: progress
      )
    }

    let runnerURL: URL
    if let crisp = LocalASRModelManager.findCrispASR(storageRoot: storageRoot) {
      runnerURL = crisp
    } else if resolved.engine == .whisper, let whisperCLI = LocalASRModelManager.findWhisperCLI() {
      runnerURL = whisperCLI
    } else {
      progress?(.downloadingModel(fraction: 0.05))
      runnerURL = try await LocalASRModelManager.installCrispASR(storageRoot: storageRoot) { frac in
        progress?(.downloadingModel(fraction: frac))
      }
    }

    try cancelFlag.check()
    let alignerURL = resolved.engine == .qwen3
      ? LocalASRModelManager.resolveAlignerURL(storageRoot: storageRoot)
      : nil
    let chunks = LocalAudioChunker.splitAtSilence(samples: samples, targetSeconds: 28.0, maxSeconds: 45.0)
    guard !chunks.isEmpty else { return TranscriptResult(words: []) }

    let languageArg = Self.crispLanguageCode(for: locale)
    let workDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-asr-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: workDir) }

    var allWords: [VideoEditorTranscriptWord] = []
    for (index, chunk) in chunks.enumerated() {
      try cancelFlag.check()
      let wavURL = workDir.appendingPathComponent("chunk-\(index).wav")
      let outPrefix = workDir.appendingPathComponent("chunk-\(index)")
      let wavData = LocalAudioChunker.encodeWAV16kMono(samples: samples[chunk.sampleRange])
      try wavData.write(to: wavURL, options: .atomic)
      defer { try? FileManager.default.removeItem(at: wavURL) }

      let jsonRoot: [String: Any]
      if let alignerURL {
        do {
          jsonRoot = try await runCrispProcess(
            runnerURL: runnerURL,
            modelURL: resolved.modelURL,
            engine: resolved.engine,
            wavURL: wavURL,
            outPrefix: outPrefix,
            language: languageArg,
            hotwords: contextualStrings,
            alignerURL: alignerURL
          )
        } catch {
          try cancelFlag.check()
          jsonRoot = try await runCrispProcess(
            runnerURL: runnerURL,
            modelURL: resolved.modelURL,
            engine: resolved.engine,
            wavURL: wavURL,
            outPrefix: outPrefix,
            language: languageArg,
            hotwords: contextualStrings,
            alignerURL: nil
          )
        }
      } else {
        jsonRoot = try await runCrispProcess(
          runnerURL: runnerURL,
          modelURL: resolved.modelURL,
          engine: resolved.engine,
          wavURL: wavURL,
          outPrefix: outPrefix,
          language: languageArg,
          hotwords: contextualStrings,
          alignerURL: nil
        )
      }

      let chunkWords = Self.parseCrispJSON(jsonRoot, chunkOffset: chunk.start, chunkEnd: chunk.end)
      allWords.append(contentsOf: chunkWords)
      progress?(.transcribing(fraction: Double(index + 1) / Double(chunks.count)))
    }

    return TranscriptResult(words: allWords)
  }

  func cancel() {
    cancelFlag.cancel()
    processLock.lock()
    let running = activeProcess
    processLock.unlock()
    if let running, running.isRunning {
      running.terminate()
    }
  }

  // ============================================================
  // MARK: - CrispASR Subprocess & JSON Parsing
  // ============================================================

  private func runCrispProcess(
    runnerURL: URL,
    modelURL: URL,
    engine: LocalASREngineKind,
    wavURL: URL,
    outPrefix: URL,
    language: String,
    hotwords: [String],
    alignerURL: URL?
  ) async throws -> [String: Any] {
    let isWhisperCLI = runnerURL.lastPathComponent == "whisper-cli"
    let threads = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
    var args: [String] = [
      "-m", modelURL.path,
      "-f", wavURL.path,
      (alignerURL != nil || engine == .whisper) ? "-ojf" : "-oj",
      "-np",
      "-of", outPrefix.path,
      "-t", "\(threads)",
    ]
    if engine == .whisper {
      args.append("-sow")
    }
    if let alignerURL {
      args += ["-am", alignerURL.path]
    }
    if language == "auto" {
      args += isWhisperCLI ? ["-l", "auto"] : ["-l", "auto", "--lid-backend", "off"]
    } else {
      args += ["-l", language]
    }
    let cleanHotwords = hotwords
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && !$0.contains(",") }
      .prefix(40)
    if !cleanHotwords.isEmpty && !isWhisperCLI {
      args += ["--hotwords", cleanHotwords.joined(separator: ",")]
    }

    let jsonURL = outPrefix.appendingPathExtension("json")
    defer { try? FileManager.default.removeItem(at: jsonURL) }

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let process = Process()
      process.executableURL = runnerURL
      process.currentDirectoryURL = runnerURL.deletingLastPathComponent()
      process.arguments = args
      let errPipe = Pipe()
      process.standardOutput = FileHandle.nullDevice
      process.standardError = errPipe

      // Drain stderr concurrently while the child runs so >64KB of GGML/Whisper tensor logs
      // never fill the macOS pipe buffer and deadlock termination.
      let errReadGroup = DispatchGroup()
      let errDataLock = NSLock()
      var drainedErrData = Data()
      errReadGroup.enter()
      DispatchQueue.global(qos: .utility).async {
        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
        errDataLock.withLock { drainedErrData = data }
        errReadGroup.leave()
      }

      processLock.lock()
      activeProcess = process
      processLock.unlock()

      process.terminationHandler = { [weak self] proc in
        self?.processLock.lock()
        if self?.activeProcess === proc { self?.activeProcess = nil }
        self?.processLock.unlock()

        if self?.cancelFlag.isCancelled == true {
          continuation.resume(throwing: CancellationError())
          return
        }
        errReadGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
          let errData = errDataLock.withLock { drainedErrData }
          if proc.terminationStatus == 0 {
            continuation.resume()
          } else {
            let detail = String(data: errData, encoding: .utf8)?
              .split(separator: "\n")
              .last
              .map(String.init) ?? "exit \(proc.terminationStatus)"
            continuation.resume(throwing: VideoEditorTranscriptError.failed(detail))
          }
        }
      }

      do {
        try process.run()
      } catch {
        try? errPipe.fileHandleForWriting.close()
        processLock.lock()
        activeProcess = nil
        processLock.unlock()
        continuation.resume(throwing: error)
      }
    }

    try cancelFlag.check()
    let data = try Data(contentsOf: jsonURL)
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw VideoEditorTranscriptError.failed("Invalid CrispASR JSON output")
    }
    return root
  }

  static func parseCrispJSON(
    _ root: [String: Any],
    chunkOffset: TimeInterval,
    chunkEnd: TimeInterval
  ) -> [VideoEditorTranscriptWord] {
    guard let items = root["transcription"] as? [[String: Any]] else { return [] }
    var output: [VideoEditorTranscriptWord] = []

    for item in items {
      let rawText = (item["text"] as? String) ?? ""
      let cleanText = LocalAudioChunker.stripASRControlTags(rawText)
      guard !cleanText.isEmpty else { continue }

      let offsets = item["offsets"] as? [String: Any]
      let itemFromSec = ((offsets?["from"] as? NSNumber)?.doubleValue ?? 0.0) / 1000.0
      let itemToSec = ((offsets?["to"] as? NSNumber)?.doubleValue ?? max(itemFromSec + 0.2, chunkEnd - chunkOffset)) / 1000.0
      let absStart = chunkOffset + max(0, itemFromSec)
      let absEnd = max(absStart + 0.08, chunkOffset + itemToSec)

      // 1. Prefer Qwen3-Forced-Aligner word-level array when present and plausible.
      if let rawWords = item["words"] as? [[String: Any]], !rawWords.isEmpty {
        let aligned = rawWords.compactMap { wordObj -> VideoEditorTranscriptWord? in
          guard let wText = (wordObj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !wText.isEmpty,
                let wOffsets = wordObj["offsets"] as? [String: Any],
                let fromMS = (wOffsets["from"] as? NSNumber)?.doubleValue
          else { return nil }
          let toMS = (wOffsets["to"] as? NSNumber)?.doubleValue ?? fromMS + 80
          let s = chunkOffset + fromMS / 1000.0
          let e = max(s + 0.04, chunkOffset + toMS / 1000.0)
          return VideoEditorTranscriptWord(start: s, duration: e - s, text: wText)
        }
        if aligned.count >= 2, let first = aligned.first, let last = aligned.last, last.end > first.start {
          output.append(contentsOf: mergeSourcePunctuation(into: aligned, sourceText: cleanText))
          continue
        } else if aligned.count == 1 {
          output.append(contentsOf: aligned)
          continue
        }
      }

      // 2. Whisper `-sow -ojf` emits word-split `tokens` or short per-word `transcription` items.
      output.append(contentsOf: LocalAudioChunker.distributeWords(text: cleanText, start: absStart, end: absEnd))
    }
    return output
  }

  /// Re-attaches sentence punctuation from `sourceText` onto forced-aligner words when the aligner omits punctuation.
  private static func mergeSourcePunctuation(
    into aligned: [VideoEditorTranscriptWord],
    sourceText: String
  ) -> [VideoEditorTranscriptWord] {
    let tokens = LocalAudioChunker.tokenizeForCaptions(sourceText)
    guard tokens.count == aligned.count else { return aligned }
    return zip(aligned, tokens).map { word, punctuated in
      VideoEditorTranscriptWord(start: word.start, duration: word.duration, text: punctuated)
    }
  }

  static func crispLanguageCode(for locale: Locale) -> String {
    let id = locale.identifier.lowercased()
    if id.hasPrefix("zh") { return "zh" }
    if id.hasPrefix("en") { return "en" }
    if id.hasPrefix("ja") { return "ja" }
    if id.hasPrefix("ko") { return "ko" }
    if id.hasPrefix("fr") { return "fr" }
    if id.hasPrefix("de") { return "de" }
    if id.hasPrefix("es") { return "es" }
    if id.hasPrefix("ru") { return "ru" }
    if let code = locale.language.languageCode?.identifier, !code.isEmpty {
      return code.lowercased()
    }
    return "auto"
  }

  // ============================================================
  // MARK: - Capwise Split-GGUF llama-server Fallback
  // ============================================================

  private func transcribeWithCapwiseLlamaServer(
    modelURL: URL,
    mmprojURL: URL,
    samples: [Float],
    contextualStrings: [String],
    progress: (@Sendable (TranscriptProgress) -> Void)?
  ) async throws -> TranscriptResult {
    guard let serverBin = LocalASRModelManager.findLlamaServer() else {
      throw VideoEditorTranscriptError.failed("llama-server not found")
    }
    let port = Int.random(in: 28_100 ... 28_900)
    let server = Process()
    server.executableURL = serverBin
    server.currentDirectoryURL = serverBin.deletingLastPathComponent()
    server.arguments = [
      "-m", modelURL.path,
      "--mmproj", mmprojURL.path,
      "--host", "127.0.0.1",
      "--port", "\(port)",
      "-ngl", "99",
      "-c", "4096",
    ]
    server.standardOutput = FileHandle.nullDevice
    server.standardError = FileHandle.nullDevice
    try server.run()
    defer { if server.isRunning { server.terminate() } }

    let healthURL = URL(string: "http://127.0.0.1:\(port)/health")!
    var ready = false
    for _ in 0 ..< 60 {
      try cancelFlag.check()
      if let (_, resp) = try? await URLSession.shared.data(from: healthURL),
         (resp as? HTTPURLResponse)?.statusCode == 200 {
        ready = true
        break
      }
      try await Task.sleep(nanoseconds: 250_000_000)
    }
    guard ready else {
      throw VideoEditorTranscriptError.failed("llama-server did not become ready")
    }

    let chunks = LocalAudioChunker.splitAtSilence(samples: samples, targetSeconds: 20.0, maxSeconds: 30.0)
    let chatURL = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!
    var words: [VideoEditorTranscriptWord] = []

    for (idx, chunk) in chunks.enumerated() {
      try cancelFlag.check()
      let wavBase64 = LocalAudioChunker.encodeWAV16kMono(samples: samples[chunk.sampleRange]).base64EncodedString()
      var messages: [[String: Any]] = []
      if !contextualStrings.isEmpty {
        messages.append(["role": "system", "content": contextualStrings.joined(separator: ", ")])
      }
      messages.append([
        "role": "user",
        "content": [["type": "input_audio", "input_audio": ["data": wavBase64, "format": "wav"]]],
      ])
      let body: [String: Any] = [
        "model": "qwen3-asr",
        "messages": messages,
        "temperature": 0,
        "max_tokens": 1024,
        "stream": false,
      ]
      var req = URLRequest(url: chatURL)
      req.httpMethod = "POST"
      req.timeoutInterval = 90
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
      let (data, resp) = try await URLSession.shared.data(for: req)
      guard (resp as? HTTPURLResponse)?.statusCode == 200,
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
      else { continue }
      words.append(contentsOf: LocalAudioChunker.distributeWords(text: content, start: chunk.start, end: chunk.end))
      progress?(.transcribing(fraction: Double(idx + 1) / Double(chunks.count)))
    }
    return TranscriptResult(words: words)
  }
}
