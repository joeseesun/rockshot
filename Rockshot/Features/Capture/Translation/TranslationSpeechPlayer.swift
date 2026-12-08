//
//  TranslationSpeechPlayer.swift
//  Rockshot
//
/**
 * [INPUT]: depends on AVFoundation (AVAudioPlayer, AVSpeechSynthesizer), NaturalLanguage, Combine, URLSessionProtocol, FreeWebTranslator, and TranslationLanguage
 * [OUTPUT]: provides TranslationSpeechPlayer and TranslationVoiceCandidate (Google Neural TTS streaming chunk player with prefetch and Enhanced/Premium offline AVSpeechSynthesizer fallback)
 * [POS]: natural neural TTS controller for Features/Capture/Translation; reads translation results (or expanded original text) aloud and stops cleanly on dismiss or re-toggle
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AVFoundation
import Combine
import Foundation
import NaturalLanguage

nonisolated struct TranslationVoiceCandidate: Equatable, Sendable {
  let identifier: String
  let language: String
  let qualityRawValue: Int
}

@MainActor
final class TranslationSpeechPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
  nonisolated static let neuralTTSEndpoint = "https://translate.googleapis.com/translate_tts"
  nonisolated static let maxChunkCharacters = 180

  @Published private(set) var speakingID: String?

  private let session: URLSessionProtocol
  private let synthesizer = AVSpeechSynthesizer()
  private var audioPlayer: AVAudioPlayer?
  private var audioContinuation: CheckedContinuation<Bool, Never>?
  private var streamTask: Task<Void, Never>?
  private var playbackGeneration: Int = 0

  init(session: URLSessionProtocol = URLSession.shared) {
    self.session = session
    super.init()
    synthesizer.delegate = self
  }

  func toggleSpeak(id: String, text: String, languageIdentifier: String?) {
    if speakingID == id {
      stop()
      return
    }
    speak(id: id, text: text, languageIdentifier: languageIdentifier)
  }

  func speak(id: String, text: String, languageIdentifier: String?) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    stopActivePlaybackOnly()
    playbackGeneration += 1
    let generation = playbackGeneration
    speakingID = id

    let resolvedLang = Self.resolveLanguageIdentifier(languageIdentifier, fallbackText: trimmed)
    let googleLang = Self.normalizedGoogleTTSLanguageCode(for: resolvedLang)
    let chunks = Self.splitTTSChunks(trimmed, maxCharacters: Self.maxChunkCharacters)
    guard !chunks.isEmpty else {
      speakingID = nil
      return
    }

    let currentSession = session
    streamTask = Task { @MainActor [weak self] in
      guard let self else { return }
      var nextPrefetch: Task<Data?, Never>? = Task.detached {
        await Self.fetchNeuralTTSAudio(chunk: chunks[0], googleLang: googleLang, session: currentSession)
      }

      for index in chunks.indices {
        guard !Task.isCancelled, self.playbackGeneration == generation else {
          nextPrefetch?.cancel()
          return
        }

        let currentTask = nextPrefetch
        if index + 1 < chunks.count {
          let upcomingChunk = chunks[index + 1]
          nextPrefetch = Task.detached {
            await Self.fetchNeuralTTSAudio(chunk: upcomingChunk, googleLang: googleLang, session: currentSession)
          }
        } else {
          nextPrefetch = nil
        }

        let audioData = await currentTask?.value
        guard !Task.isCancelled, self.playbackGeneration == generation else {
          nextPrefetch?.cancel()
          return
        }

        if let audioData,
           let player = try? AVAudioPlayer(data: audioData) {
          let finishedCleanly = await self.playAudioChunk(player, generation: generation)
          if !finishedCleanly {
            nextPrefetch?.cancel()
            return
          }
        } else {
          nextPrefetch?.cancel()
          let remainingText = chunks[index...].joined(separator: " ")
          self.speakWithOfflineSynthesizer(
            text: remainingText,
            languageIdentifier: resolvedLang,
            generation: generation
          )
          return
        }
      }

      if self.playbackGeneration == generation {
        self.speakingID = nil
      }
    }
  }

  func stop() {
    playbackGeneration += 1
    stopActivePlaybackOnly()
    speakingID = nil
  }

  private func stopActivePlaybackOnly() {
    streamTask?.cancel()
    streamTask = nil

    if let player = audioPlayer {
      player.delegate = nil
      player.stop()
      audioPlayer = nil
    }
    if let continuation = audioContinuation {
      audioContinuation = nil
      continuation.resume(returning: false)
    }
    if synthesizer.isSpeaking || synthesizer.isPaused {
      synthesizer.stopSpeaking(at: .immediate)
    }
  }

  private func playAudioChunk(_ player: AVAudioPlayer, generation: Int) async -> Bool {
    guard playbackGeneration == generation else { return false }
    player.delegate = self
    player.prepareToPlay()
    audioPlayer = player

    return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      self.audioContinuation = continuation
      if !player.play() {
        self.audioPlayer = nil
        self.audioContinuation = nil
        continuation.resume(returning: false)
      }
    }
  }

  private func speakWithOfflineSynthesizer(
    text: String,
    languageIdentifier: String?,
    generation: Int
  ) {
    guard playbackGeneration == generation else { return }
    let utterance = AVSpeechUtterance(string: text)
    if let voice = Self.bestVoice(for: languageIdentifier) {
      utterance.voice = voice
    }
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate
    synthesizer.speak(utterance)
  }

  // MARK: - Delegates

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor [weak self] in
      guard let self, self.audioPlayer === player else { return }
      self.audioPlayer = nil
      if let continuation = self.audioContinuation {
        self.audioContinuation = nil
        continuation.resume(returning: flag)
      }
    }
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
    Task { @MainActor [weak self] in
      guard let self, self.audioPlayer === player else { return }
      self.audioPlayer = nil
      if let continuation = self.audioContinuation {
        self.audioContinuation = nil
        continuation.resume(returning: false)
      }
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in
      self?.speakingID = nil
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in
      guard let self, self.streamTask == nil, self.audioPlayer == nil else { return }
      self.speakingID = nil
    }
  }

  // MARK: - Google Neural TTS Fetch & Chunking

  nonisolated static func fetchNeuralTTSAudio(
    chunk: String,
    googleLang: String,
    session: URLSessionProtocol
  ) async -> Data? {
    guard let url = neuralTTSURL(chunk: chunk, googleLang: googleLang) else { return nil }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = 8
    request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

    do {
      let (data, response) = try await session.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200,
            data.count >= 32 else {
        return nil
      }
      return data
    } catch {
      return nil
    }
  }

  nonisolated static func neuralTTSURL(chunk: String, googleLang: String) -> URL? {
    var comps = URLComponents(string: neuralTTSEndpoint)
    comps?.queryItems = [
      URLQueryItem(name: "ie", value: "UTF-8"),
      URLQueryItem(name: "client", value: "tw-ob"),
      URLQueryItem(name: "tl", value: googleLang),
      URLQueryItem(name: "q", value: chunk),
    ]
    return comps?.url
  }

  nonisolated static func splitTTSChunks(_ text: String, maxCharacters: Int = maxChunkCharacters) -> [String] {
    let cleaned = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty else { return [] }
    let rawChunks = FreeWebTranslator.chunkTextPreservingNewlines(cleaned, maxCharacters: max(16, maxCharacters))
    return rawChunks
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  nonisolated private static func resolveLanguageIdentifier(_ explicit: String?, fallbackText: String) -> String {
    if let explicit = explicit?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
      return explicit
    }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(fallbackText)
    if let dominant = recognizer.dominantLanguage, dominant != .undetermined {
      return dominant.rawValue
    }
    return "en"
  }

  nonisolated static func normalizedGoogleTTSLanguageCode(for identifier: String) -> String {
    let lower = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") { return "zh-TW" }
    if lower.hasPrefix("zh-hk") { return "yue" }
    if lower.hasPrefix("zh") { return "zh-CN" }
    return TranslationLanguage.languageCode(for: identifier)
  }

  // MARK: - Enhanced / Premium Offline Voice Selection

  nonisolated static func bestVoice(
    for identifier: String?,
    voices: [AVSpeechSynthesisVoice] = AVSpeechSynthesisVoice.speechVoices()
  ) -> AVSpeechSynthesisVoice? {
    let candidates = voices.map {
      TranslationVoiceCandidate(
        identifier: $0.identifier,
        language: $0.language,
        qualityRawValue: $0.quality.rawValue
      )
    }
    guard let best = bestVoiceCandidate(for: identifier, candidates: candidates) else {
      guard let raw = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return nil
      }
      return AVSpeechSynthesisVoice(language: normalizedBCP47VoiceTag(for: raw))
    }
    return voices.first { $0.identifier == best.identifier }
      ?? AVSpeechSynthesisVoice(identifier: best.identifier)
  }

  nonisolated static func bestVoiceCandidate(
    for identifier: String?,
    candidates: [TranslationVoiceCandidate]
  ) -> TranslationVoiceCandidate? {
    guard let raw = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    let preferredTag = normalizedBCP47VoiceTag(for: raw)
    let preferredLower = preferredTag.lowercased()
    let targetLangCode = TranslationLanguage.languageCode(for: preferredTag)

    let matching = candidates.filter { candidate in
      let candLower = candidate.language.lowercased()
      if targetLangCode == "zh" {
        if preferredLower == "zh-hk" { return candLower == "zh-hk" || candLower.hasPrefix("yue") }
        if preferredLower == "zh-tw" { return candLower == "zh-tw" || candLower.hasPrefix("zh-hant") }
        return candLower == "zh-cn" || candLower.hasPrefix("zh-hans")
      }
      return TranslationLanguage.languageCode(for: candidate.language) == targetLangCode
    }

    let pool = matching.isEmpty
      ? candidates.filter { TranslationLanguage.languageCode(for: $0.language) == targetLangCode }
      : matching

    return pool.max { lhs, rhs in
      if lhs.qualityRawValue != rhs.qualityRawValue {
        return lhs.qualityRawValue < rhs.qualityRawValue
      }
      let lhsExact = lhs.language.caseInsensitiveCompare(preferredTag) == .orderedSame
      let rhsExact = rhs.language.caseInsensitiveCompare(preferredTag) == .orderedSame
      if lhsExact != rhsExact {
        return !lhsExact && rhsExact
      }
      return lhs.identifier > rhs.identifier
    }
  }

  nonisolated static func normalizedBCP47VoiceTag(for identifier: String) -> String {
    let lower = identifier.lowercased()
    if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") { return "zh-TW" }
    if lower.hasPrefix("zh-hk") { return "zh-HK" }
    if lower.hasPrefix("zh") { return "zh-CN" }
    switch lower {
    case "en": return "en-US"
    case "ja": return "ja-JP"
    case "ko": return "ko-KR"
    case "fr": return "fr-FR"
    case "de": return "de-DE"
    case "es": return "es-ES"
    case "it": return "it-IT"
    case "pt": return "pt-BR"
    case "ru": return "ru-RU"
    case "vi": return "vi-VN"
    case "ar": return "ar-001"
    case "hi": return "hi-IN"
    case "id": return "id-ID"
    case "nl": return "nl-NL"
    case "pl": return "pl-PL"
    case "th": return "th-TH"
    case "tr": return "tr-TR"
    case "uk": return "uk-UA"
    default: return identifier
    }
  }
}
