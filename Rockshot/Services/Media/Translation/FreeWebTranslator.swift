//
//  FreeWebTranslator.swift
//  Rockshot
//
/**
 * [INPUT]: depends on URLSessionProtocol, TranslationLanguage, and Foundation
 * [OUTPUT]: provides FreeWebTranslator (lossless newline-preserving paragraph/sentence chunker with Google gtx + elon.qiaomu.ai relay fallback) and BilibiliIndexTranslator (free Index-Translate-35B-A3B endpoint)
 * [POS]: zero-configuration cloud translation runners inside Services/Media/Translation; used by RemoteTranslationProvider and RemoteBlockTranslator when Free Web Translate or Index-Translate 35B is selected
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

nonisolated enum FreeWebTranslator {
  static let directEndpoint = "https://translate.googleapis.com/translate_a/single"
  static let relayEndpoint = "https://elon.qiaomu.ai/api/tr"
  static let directChunkLimit = 3_200
  static let relayChunkLimit = 280

  static func translateSingle(
    _ text: String,
    targetLanguage: String,
    session: URLSessionProtocol = URLSession.shared
  ) async throws -> String {
    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
    guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return ""
    }

    let tl = normalizedGoogleLanguageCode(targetLanguage)
    let directChunks = chunkTextPreservingNewlines(normalized, maxCharacters: directChunkLimit)
    guard !directChunks.isEmpty else { return "" }

    var translatedPieces: [String] = []
    translatedPieces.reserveCapacity(directChunks.count)
    var preferRelay = false

    for chunk in directChunks {
      try Task.checkCancellation()
      if !preferRelay {
        do {
          let piece = try await translatePreservingBoundaryNewlines(
            chunk,
            tl: tl,
            useRelay: false,
            session: session
          )
          translatedPieces.append(piece)
          continue
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          preferRelay = true
        }
      }

      let relaySubChunks = chunkTextPreservingNewlines(chunk, maxCharacters: relayChunkLimit)
      for subChunk in relaySubChunks {
        try Task.checkCancellation()
        let piece = try await translatePreservingBoundaryNewlines(
          subChunk,
          tl: tl,
          useRelay: true,
          session: session
        )
        translatedPieces.append(piece)
      }
    }

    return joinTranslatedChunks(translatedPieces, originalChunks: directChunks, tl: tl)
  }

  /// Splits `text` into chunks of at most `maxCharacters` Characters without dropping a single
  /// character (`chunks.joined() == text`), preferring paragraph, line, and sentence boundaries.
  static func chunkTextPreservingNewlines(_ text: String, maxCharacters: Int) -> [String] {
    guard !text.isEmpty else { return [] }
    let limit = max(1, maxCharacters)
    if text.count <= limit {
      return [text]
    }

    let linePieces = splitKeepingTrailingNewlines(text)
    var atomicPieces: [String] = []
    atomicPieces.reserveCapacity(linePieces.count)
    for line in linePieces {
      if line.count <= limit {
        atomicPieces.append(line)
      } else {
        atomicPieces.append(contentsOf: splitLongSegmentLosslessly(line, maxCharacters: limit))
      }
    }

    var chunks: [String] = []
    var current = ""
    for piece in atomicPieces {
      if !current.isEmpty && current.count + piece.count > limit {
        chunks.append(current)
        current = piece
      } else {
        current.append(piece)
      }
    }
    if !current.isEmpty {
      chunks.append(current)
    }
    return chunks
  }

  private static func splitKeepingTrailingNewlines(_ text: String) -> [String] {
    var pieces: [String] = []
    var start = text.startIndex
    var index = start

    while index < text.endIndex {
      if text[index] == "\n" {
        var afterNewlines = text.index(after: index)
        while afterNewlines < text.endIndex && text[afterNewlines] == "\n" {
          afterNewlines = text.index(after: afterNewlines)
        }
        pieces.append(String(text[start ..< afterNewlines]))
        start = afterNewlines
        index = afterNewlines
      } else {
        index = text.index(after: index)
      }
    }
    if start < text.endIndex {
      pieces.append(String(text[start ..< text.endIndex]))
    }
    return pieces
  }

  private static func splitLongSegmentLosslessly(_ segment: String, maxCharacters: Int) -> [String] {
    var results: [String] = []
    var cursor = segment.startIndex

    while cursor < segment.endIndex {
      let remaining = segment.distance(from: cursor, to: segment.endIndex)
      if remaining <= maxCharacters {
        results.append(String(segment[cursor ..< segment.endIndex]))
        break
      }

      let windowEnd = segment.index(cursor, offsetBy: maxCharacters)
      let splitEnd = bestSplitBoundary(in: segment, from: cursor, upTo: windowEnd) ?? windowEnd
      results.append(String(segment[cursor ..< splitEnd]))
      cursor = splitEnd
    }
    return results
  }

  private static func bestSplitBoundary(
    in text: String,
    from start: String.Index,
    upTo limitEnd: String.Index
  ) -> String.Index? {
    let sentenceClosers: Set<Character> = ["。", "！", "？", "；", ".", "!", "?", ";"]
    let clauseBreaks: Set<Character> = ["，", "、", ",", ":", "："]

    var bestSentenceEnd: String.Index?
    var bestClauseEnd: String.Index?
    var bestSpaceEnd: String.Index?

    let minOffset = max(1, text.distance(from: start, to: limitEnd) / 3)
    let minIndex = text.index(start, offsetBy: minOffset)

    var idx = minIndex
    while idx < limitEnd {
      let ch = text[idx]
      var next = text.index(after: idx)
      if sentenceClosers.contains(ch) {
        while next < limitEnd && (text[next] == " " || text[next] == "\"" || text[next] == "”" || text[next] == "’") {
          next = text.index(after: next)
        }
        if ch == "." {
          let prevIsDigit = idx > start && text[text.index(before: idx)].isNumber
          let nextIsDigit = next < text.endIndex && text[next].isNumber
          if !(prevIsDigit && nextIsDigit) {
            bestSentenceEnd = next
          }
        } else {
          bestSentenceEnd = next
        }
      } else if clauseBreaks.contains(ch) {
        while next < limitEnd && text[next] == " " {
          next = text.index(after: next)
        }
        bestClauseEnd = next
      } else if ch == " " || ch == "\t" {
        while next < limitEnd && (text[next] == " " || text[next] == "\t") {
          next = text.index(after: next)
        }
        bestSpaceEnd = next
      }
      idx = text.index(after: idx)
    }

    return bestSentenceEnd ?? bestClauseEnd ?? bestSpaceEnd
  }

  private static func translatePreservingBoundaryNewlines(
    _ chunk: String,
    tl: String,
    useRelay: Bool,
    session: URLSessionProtocol
  ) async throws -> String {
    var leadingEnd = chunk.startIndex
    while leadingEnd < chunk.endIndex && chunk[leadingEnd] == "\n" {
      leadingEnd = chunk.index(after: leadingEnd)
    }
    if leadingEnd == chunk.endIndex {
      return chunk
    }

    var trailingStart = chunk.endIndex
    while trailingStart > leadingEnd {
      let prev = chunk.index(before: trailingStart)
      if chunk[prev] == "\n" {
        trailingStart = prev
      } else {
        break
      }
    }

    let leadingNewlines = String(chunk[chunk.startIndex ..< leadingEnd])
    let core = String(chunk[leadingEnd ..< trailingStart])
    let trailingNewlines = String(chunk[trailingStart ..< chunk.endIndex])

    if core.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return chunk
    }

    let rawTranslated = useRelay
      ? try await requestRelay(text: core, tl: tl, session: session)
      : try await requestDirect(text: core, tl: tl, session: session)
    let cleanedCore = rawTranslated.trimmingCharacters(in: CharacterSet.newlines)
    return leadingNewlines + cleanedCore + trailingNewlines
  }

  private static func joinTranslatedChunks(
    _ translatedPieces: [String],
    originalChunks: [String],
    tl: String
  ) -> String {
    guard var result = translatedPieces.first else { return "" }
    let isCJK = tl.hasPrefix("zh") || tl.hasPrefix("ja")

    for piece in translatedPieces.dropFirst() {
      guard !piece.isEmpty else { continue }
      if result.hasSuffix("\n") || piece.hasPrefix("\n") || result.hasSuffix(" ") || piece.hasPrefix(" ") || isCJK {
        result.append(piece)
      } else {
        result.append(" ")
        result.append(piece)
      }
    }
    let hadLeadingNewline = originalChunks.first?.hasPrefix("\n") == true
    let hadTrailingNewline = originalChunks.last?.hasSuffix("\n") == true
    if !hadLeadingNewline {
      while result.hasPrefix("\n") { result.removeFirst() }
    }
    if !hadTrailingNewline {
      while result.hasSuffix("\n") { result.removeLast() }
    }
    return result
  }

  /// Translates multiple lines preserving 1-to-1 line alignment using `[0] ... [1] ...` anchors,
  /// splitting overlong lines losslessly rather than truncating them.
  static func translateLines(
    _ lines: [String],
    targetLanguage: String,
    session: URLSessionProtocol = URLSession.shared
  ) async throws -> [String] {
    guard !lines.isEmpty else { return [] }
    let tl = normalizedGoogleLanguageCode(targetLanguage)
    let perLineDirectLimit = max(32, directChunkLimit - 8)

    var flattenedSlices: [String] = []
    var sliceCounts: [Int] = []
    sliceCounts.reserveCapacity(lines.count)

    for raw in lines {
      let singleLine = raw.replacingOccurrences(of: "\n", with: " ")
      if singleLine.isEmpty {
        flattenedSlices.append("")
        sliceCounts.append(1)
      } else {
        let slices = chunkTextPreservingNewlines(singleLine, maxCharacters: perLineDirectLimit)
        flattenedSlices.append(contentsOf: slices)
        sliceCounts.append(slices.count)
      }
    }

    let translatedSlices = try await translateFlattenedSlices(
      flattenedSlices,
      tl: tl,
      session: session
    )

    let joinSeparator = (tl.hasPrefix("zh") || tl.hasPrefix("ja")) ? "" : " "
    var output: [String] = []
    output.reserveCapacity(lines.count)
    var cursor = 0
    for count in sliceCounts {
      let end = min(cursor + count, translatedSlices.count)
      let joined = translatedSlices[cursor ..< end]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: joinSeparator)
      output.append(joined)
      cursor = end
    }
    return output
  }

  private static func translateFlattenedSlices(
    _ slices: [String],
    tl: String,
    session: URLSessionProtocol
  ) async throws -> [String] {
    let groups = chunkLines(slices, maxCharacters: directChunkLimit)
    guard let first = groups.first else { return [] }

    var output: [String] = []
    output.reserveCapacity(slices.count)
    var useRelay = false

    do {
      output.append(contentsOf: try await translateGroup(first, tl: tl, useRelay: false, session: session))
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      useRelay = true
      output.append(contentsOf: try await translateLinesViaRelayLosslessly(first, tl: tl, session: session))
    }

    guard groups.count > 1 else { return output }

    if !useRelay {
      for group in groups.dropFirst() {
        try Task.checkCancellation()
        if let direct = try? await translateGroup(group, tl: tl, useRelay: false, session: session) {
          output.append(contentsOf: direct)
        } else {
          output.append(contentsOf: try await translateLinesViaRelayLosslessly(group, tl: tl, session: session))
        }
      }
    } else {
      let remaining = Array(groups.dropFirst().joined())
      output.append(contentsOf: try await translateLinesViaRelayLosslessly(remaining, tl: tl, session: session))
    }

    return output
  }

  private static func translateLinesViaRelayLosslessly(
    _ lines: [String],
    tl: String,
    session: URLSessionProtocol
  ) async throws -> [String] {
    let perSliceLimit = max(16, relayChunkLimit - 8)
    var subSlices: [String] = []
    var counts: [Int] = []
    for line in lines {
      if line.isEmpty {
        subSlices.append("")
        counts.append(1)
      } else {
        let parts = chunkTextPreservingNewlines(line, maxCharacters: perSliceLimit)
        subSlices.append(contentsOf: parts)
        counts.append(parts.count)
      }
    }

    var translatedSubs: [String] = []
    translatedSubs.reserveCapacity(subSlices.count)
    for smallGroup in chunkLines(subSlices, maxCharacters: relayChunkLimit) {
      try Task.checkCancellation()
      translatedSubs.append(contentsOf: try await translateGroup(smallGroup, tl: tl, useRelay: true, session: session))
    }

    let joinSep = (tl.hasPrefix("zh") || tl.hasPrefix("ja")) ? "" : " "
    var rebuilt: [String] = []
    rebuilt.reserveCapacity(lines.count)
    var cursor = 0
    for count in counts {
      let end = min(cursor + count, translatedSubs.count)
      let merged = translatedSubs[cursor ..< end]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: joinSep)
      rebuilt.append(merged)
      cursor = end
    }
    return rebuilt
  }

  static func chunkLines(_ lines: [String], maxCharacters: Int) -> [[String]] {
    let limit = max(8, maxCharacters)
    let singleItemMax = max(1, limit - 6)
    var groups: [[String]] = []
    var current: [String] = []
    var currentLen = 0

    for raw in lines {
      let normalized = raw.replacingOccurrences(of: "\n", with: " ")
      let pieces = normalized.isEmpty
        ? [""]
        : chunkTextPreservingNewlines(normalized, maxCharacters: singleItemMax)
      for single in pieces {
        let cost = single.count + 6
        if !current.isEmpty && currentLen + cost > limit {
          groups.append(current)
          current = []
          currentLen = 0
        }
        current.append(single)
        currentLen += cost
      }
    }
    if !current.isEmpty { groups.append(current) }
    return groups
  }

  private static func translateGroup(
    _ lines: [String],
    tl: String,
    useRelay: Bool,
    session: URLSessionProtocol
  ) async throws -> [String] {
    if lines.count == 1 {
      if lines[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return [""]
      }
      let raw = useRelay
        ? try await requestRelay(text: lines[0], tl: tl, session: session)
        : try await requestDirect(text: lines[0], tl: tl, session: session)
      return [raw.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    let joined = lines.enumerated().map { "[\($0.offset)] \($0.element)" }.joined(separator: "\n")
    let response = useRelay
      ? try await requestRelay(text: joined, tl: tl, session: session)
      : try await requestDirect(text: joined, tl: tl, session: session)

    if let anchored = parseAnchored(response, expectedCount: lines.count) {
      return anchored
    }

    let split = response.components(separatedBy: "\n").map { line -> String in
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if let (_, endIndex) = parseMarker(in: trimmed, at: trimmed.startIndex) {
        return String(trimmed[endIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
      }
      return trimmed
    }
    if split.count == lines.count {
      return split
    }

    var fallback: [String] = []
    fallback.reserveCapacity(lines.count)
    for line in lines {
      try Task.checkCancellation()
      if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        fallback.append("")
        continue
      }
      let item = useRelay
        ? try await requestRelay(text: line, tl: tl, session: session)
        : try await requestDirect(text: line, tl: tl, session: session)
      fallback.append(item.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return fallback
  }

  static func parseAnchored(_ text: String, expectedCount: Int) -> [String]? {
    guard expectedCount > 1 else { return nil }
    var hits: [(index: Int, markerStart: String.Index, contentStart: String.Index)] = []
    var expected = 0
    var cursor = text.startIndex

    while cursor < text.endIndex && expected < expectedCount {
      if let (idx, afterMarker) = parseMarker(in: text, at: cursor), idx == expected {
        hits.append((idx, cursor, afterMarker))
        expected += 1
        cursor = afterMarker
        continue
      }
      cursor = text.index(after: cursor)
    }

    guard hits.count == expectedCount else { return nil }
    var results: [String] = []
    results.reserveCapacity(expectedCount)
    for pos in 0 ..< hits.count {
      let start = hits[pos].contentStart
      let end = (pos + 1 < hits.count) ? hits[pos + 1].markerStart : text.endIndex
      let slice = text[start ..< end]
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
      results.append(slice)
    }
    return results
  }

  private static func parseMarker(in text: String, at start: String.Index) -> (Int, String.Index)? {
    guard start < text.endIndex else { return nil }
    let ch = text[start]
    let fullWidth: Bool
    if ch == "[" {
      fullWidth = false
    } else if ch == "【" {
      fullWidth = true
    } else {
      return nil
    }

    var cursor = text.index(after: start)
    while cursor < text.endIndex && text[cursor] == " " {
      cursor = text.index(after: cursor)
    }
    let digitStart = cursor
    while cursor < text.endIndex, let ascii = text[cursor].asciiValue, (48 ... 57).contains(ascii) {
      cursor = text.index(after: cursor)
    }
    guard cursor > digitStart, let number = Int(text[digitStart ..< cursor]) else { return nil }
    while cursor < text.endIndex && text[cursor] == " " {
      cursor = text.index(after: cursor)
    }
    guard cursor < text.endIndex else { return nil }
    let expectedClose: Character = fullWidth ? "】" : "]"
    guard text[cursor] == expectedClose else { return nil }
    return (number, text.index(after: cursor))
  }

  private static func requestDirect(
    text: String,
    tl: String,
    session: URLSessionProtocol
  ) async throws -> String {
    var comps = URLComponents(string: directEndpoint)!
    comps.queryItems = [
      URLQueryItem(name: "client", value: "gtx"),
      URLQueryItem(name: "sl", value: "auto"),
      URLQueryItem(name: "dt", value: "t"),
      URLQueryItem(name: "tl", value: tl),
    ]
    var request = URLRequest(url: comps.url!)
    request.httpMethod = "POST"
    request.timeoutInterval = 12
    request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
    var bodyComps = URLComponents()
    bodyComps.queryItems = [URLQueryItem(name: "q", value: text)]
    request.httpBody = Data((bodyComps.percentEncodedQuery ?? "").utf8)

    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let parsed = parseGoogleGTXJSON(data)
    else {
      throw URLError(.badServerResponse)
    }
    return parsed
  }

  private static func requestRelay(
    text: String,
    tl: String,
    session: URLSessionProtocol
  ) async throws -> String {
    var comps = URLComponents(string: relayEndpoint)!
    comps.queryItems = [
      URLQueryItem(name: "tl", value: tl),
      URLQueryItem(name: "q", value: text),
    ]
    var request = URLRequest(url: comps.url!)
    request.httpMethod = "GET"
    request.timeoutInterval = 10
    let (data, response) = try await session.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let parsed = parseGoogleGTXJSON(data)
    else {
      throw URLError(.badServerResponse)
    }
    return parsed
  }

  static func parseGoogleGTXJSON(_ data: Data) -> String? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
          let parts = root.first as? [Any]
    else { return nil }
    let pieces = parts.compactMap { entry -> String? in
      (entry as? [Any])?.first as? String
    }
    let joined = pieces.joined()
    return joined.isEmpty ? nil : joined
  }

  static func normalizedGoogleLanguageCode(_ identifier: String) -> String {
    let lower = identifier.lowercased()
    if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") {
      return "zh-TW"
    }
    if lower.hasPrefix("zh") {
      return "zh-CN"
    }
    return identifier
  }
}

nonisolated enum BilibiliIndexTranslator {
  static let freeModel = CustomOCRModel(
    id: UUID(uuidString: "B111B111-0000-4000-8000-000000000035")!,
    name: "Index-Translate 35B",
    baseURL: "https://index-translate.bilibili.com/v1",
    modelIdentifier: "Index-Translate-35B-A3B",
    hasAPIKey: false
  )
}
