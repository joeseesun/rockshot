//
//  AnnotateChatRedactionService.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、CoreGraphics、Vision、AnnotateExporter、VisionImageGeometry、VisionOCRProfile
 *          与 Services/AnnotateChatAvatarDetector.swift。
 * [OUTPUT]: 提供 AnnotateChatRedactionService、AnnotateChatRedactionKind、
 *           AnnotateChatRedactionRegion 与 AnnotateChatRedactionResult
 *           （协调 Vision 识别、左右聊天边距头像色块检测与锚定头像顶部的发送者昵称/群标题识别）。
 * [POS]: 一键聊天隐私脱敏核心编排服务层。严格排除居中时间戳与聊天气泡正文，输出单步可撤销脱敏区域。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import Foundation
import NaturalLanguage
import Vision

nonisolated enum AnnotateChatRedactionKind: String, Sendable, Equatable {
  case avatar
  case nickname
  case chatTitle
}

nonisolated struct AnnotateChatRedactionRegion: Sendable, Equatable {
  let kind: AnnotateChatRedactionKind
  /// Region in annotate canvas coordinates (bottom-left origin).
  let bounds: CGRect
  let confidence: Float
}

nonisolated struct AnnotateChatRedactionResult: Sendable, Equatable {
  let regions: [AnnotateChatRedactionRegion]

  var count: Int { regions.count }

  var avatarRegions: [AnnotateChatRedactionRegion] {
    regions.filter { $0.kind == .avatar }
  }

  var nameRegions: [AnnotateChatRedactionRegion] {
    regions.filter { $0.kind == .nickname || $0.kind == .chatTitle }
  }
}

nonisolated enum AnnotateChatRedactionService {
  struct OCRLine: Sendable, Equatable {
    let text: String
    /// Bounds in top-left image coordinates (y grows downward).
    let topLeftBounds: CGRect
    let confidence: Float
  }

  // MARK: - Async Vision Entry Point

  static func detectChatElements(
    in image: NSImage,
    preferredLanguageIdentifier: String? = nil
  ) async throws -> AnnotateChatRedactionResult {
    guard let cgImage = await MainActor.run(body: { AnnotateExporter.bestCGImage(from: image) }) else {
      throw AnnotateSensitiveRedactionError.imageUnavailable
    }
    let imageSize = image.size.width > 0 && image.size.height > 0
      ? image.size
      : CGSize(width: cgImage.width, height: cgImage.height)

    let (recognitionLanguages, autoDetect): ([String], Bool) = await MainActor.run {
      let profile = VisionOCRProfile.resolve(
        for: OCRRequest(image: cgImage, preferredLanguageIdentifier: preferredLanguageIdentifier)
      )
      let langs = profile.recognitionLanguages.isEmpty
        ? ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
        : profile.recognitionLanguages
      return (langs, profile.automaticallyDetectsLanguage)
    }

    return try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let faceRequest = VNDetectFaceRectanglesRequest()
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.minimumTextHeight = 0.008
        textRequest.recognitionLanguages = recognitionLanguages
        if #available(macOS 13.0, *) {
          textRequest.automaticallyDetectsLanguage = autoDetect
        }

        do {
          try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([faceRequest, textRequest])
        } catch {
          continuation.resume(throwing: error)
          return
        }

        let faceObs = (faceRequest.results as? [VNDetectedObjectObservation]) ?? []
        let faceBoxes = faceObs.map { ($0.boundingBox, $0.confidence) }

        let textObs = (textRequest.results as? [VNRecognizedTextObservation]) ?? []
        var ocrLines: [OCRLine] = []
        var candidatesByIndex: [Int: VNRecognizedText] = [:]
        ocrLines.reserveCapacity(textObs.count)
        for obs in textObs {
          guard let top = obs.topCandidates(1).first else { continue }
          let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { continue }
          let rect = VisionImageGeometry.topLeftRect(fromVisionBoundingBox: obs.boundingBox, imageSize: imageSize)
          guard rect.width >= 2, rect.height >= 3 else { continue }
          let idx = ocrLines.count
          ocrLines.append(OCRLine(text: trimmed, topLeftBounds: rect, confidence: obs.confidence))
          candidatesByIndex[idx] = top
        }

        let result = analyzeChatLayout(
          cgImage: cgImage,
          imageSize: imageSize,
          visionFaceBoxes: faceBoxes,
          ocrLines: ocrLines,
          recognizedCandidates: candidatesByIndex
        )
        continuation.resume(returning: result)
      }
    }
  }

  // MARK: - Deterministic Core Layout & Gutter Tile Analyzer

  static func analyzeChatLayout(
    cgImage: CGImage,
    imageSize: CGSize,
    visionFaceBoxes: [(boundingBox: CGRect, confidence: Float)],
    ocrLines: [OCRLine],
    recognizedCandidates: [Int: VNRecognizedText] = [:]
  ) -> AnnotateChatRedactionResult {
    guard imageSize.width >= 80, imageSize.height >= 80,
          let raster = AnnotateChatAvatarDetector.buildWorkingRaster(cgImage: cgImage, imageSize: imageSize) else {
      return AnnotateChatRedactionResult(regions: [])
    }

    let imageBounds = CGRect(origin: .zero, size: imageSize)
    let chatPane = AnnotateChatAvatarDetector.detectChatPaneBounds(raster: raster, imageSize: imageSize)
    let leftBg = AnnotateChatAvatarDetector.estimateMarginBackground(
      raster: raster,
      pointRect: CGRect(x: chatPane.minX + 2, y: chatPane.height * 0.10, width: chatPane.width * 0.25, height: chatPane.height * 0.80)
    )
    let rightBg = AnnotateChatAvatarDetector.estimateMarginBackground(
      raster: raster,
      pointRect: CGRect(x: chatPane.maxX - chatPane.width * 0.25 - 2, y: chatPane.height * 0.10, width: chatPane.width * 0.25, height: chatPane.height * 0.80)
    )

    let avatars = AnnotateChatAvatarDetector.detectAvatars(
      raster: raster,
      imageSize: imageSize,
      chatPane: chatPane,
      leftBg: leftBg,
      rightBg: rightBg,
      visionFaceBoxes: visionFaceBoxes,
      ocrLines: ocrLines
    )

    let headerAndSenderDetection = detectNicknamesAndChatTitle(
      raster: raster,
      imageSize: imageSize,
      chatPane: chatPane,
      leftBg: leftBg,
      rightBg: rightBg,
      avatars: avatars,
      ocrLines: ocrLines
    )

    let inlineNameRegionsTopLeft = detectInlineConversationNames(
      ocrLines: ocrLines,
      claimedLineIndices: headerAndSenderDetection.claimedLineIndices,
      knownNicknames: headerAndSenderDetection.discoveredNicknames,
      recognizedCandidates: recognizedCandidates,
      chatPane: chatPane,
      imageSize: imageSize
    )

    let nameRegionsTopLeft = deduplicateTopLeftNameRegions(
      headerAndSenderDetection.regions + inlineNameRegionsTopLeft
    )

    var finalRegions: [AnnotateChatRedactionRegion] = []
    finalRegions.reserveCapacity(avatars.count + nameRegionsTopLeft.count)

    for avatar in avatars {
      let padded = avatar.topLeftRect
        .insetBy(dx: -2, dy: -2)
        .intersection(imageBounds)
        .standardized
      guard !padded.isNull, padded.width >= 12, padded.height >= 12 else { continue }
      finalRegions.append(
        AnnotateChatRedactionRegion(
          kind: .avatar,
          bounds: VisionImageGeometry.flippedVertically(padded, imageHeight: imageSize.height),
          confidence: avatar.confidence
        )
      )
    }

    for item in nameRegionsTopLeft {
      let padded = item.rect
        .insetBy(dx: -4, dy: -2.5)
        .intersection(imageBounds)
        .standardized
      guard !padded.isNull, padded.width >= 6, padded.height >= 5 else { continue }
      finalRegions.append(
        AnnotateChatRedactionRegion(
          kind: item.kind,
          bounds: VisionImageGeometry.flippedVertically(padded, imageHeight: imageSize.height),
          confidence: item.confidence
        )
      )
    }

    finalRegions.sort {
      if abs($0.bounds.maxY - $1.bounds.maxY) > 2 {
        return $0.bounds.maxY > $1.bounds.maxY
      }
      return $0.bounds.minX < $1.bounds.minX
    }

    return AnnotateChatRedactionResult(regions: finalRegions)
  }

  // MARK: - Sender Nickname & Optional Group Header Title Detection

  private struct HeaderAndSenderDetection {
    let regions: [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)]
    let claimedLineIndices: Set<Int>
    let discoveredNicknames: [String]
  }

  private static func detectNicknamesAndChatTitle(
    raster: AnnotateChatAvatarDetector.RasterBuffer,
    imageSize: CGSize,
    chatPane: CGRect,
    leftBg: AnnotateChatAvatarDetector.RGBColor,
    rightBg: AnnotateChatAvatarDetector.RGBColor,
    avatars: [AnnotateChatAvatarDetector.AvatarCandidate],
    ocrLines: [OCRLine]
  ) -> HeaderAndSenderDetection {
    var results: [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)] = []
    var claimedLineIndices = Set<Int>()
    var discoveredNicknames: [String] = []

    for avatar in avatars {
      let aRect = avatar.topLeftRect
      let refBg = avatar.isLeftColumn ? leftBg : rightBg

      var bestIdx: Int?
      var bestVerticalDist: CGFloat = .greatestFiniteMagnitude

      for (idx, line) in ocrLines.enumerated() where !claimedLineIndices.contains(idx) {
        let lRect = line.topLeftBounds

        let overlap = lRect.intersection(aRect)
        if !overlap.isNull, (overlap.width * overlap.height) / max(lRect.width * lRect.height, 1) > 0.35 {
          continue
        }

        if isTimestampOrSystemNotice(line: line, chatPane: chatPane, imageHeight: imageSize.height) {
          continue
        }

        let maxHorizGap = max(32, aRect.width * 0.90)
        let horizAnchored: Bool
        if avatar.isLeftColumn {
          horizAnchored = lRect.minX >= aRect.maxX - 3 && (lRect.minX - aRect.maxX) <= maxHorizGap
        } else {
          horizAnchored = lRect.maxX <= aRect.minX + 3 && (aRect.minX - lRect.maxX) <= maxHorizGap
        }
        guard horizAnchored else { continue }

        let maxAbove = max(10, aRect.height * 0.28)
        guard lRect.minY >= aRect.minY - maxAbove,
              lRect.midY <= aRect.minY + aRect.height * 0.50 else {
          continue
        }

        guard lRect.height <= max(24, aRect.height * 0.58),
              lRect.width <= chatPane.width * 0.58,
              line.text.count <= 30 else {
          continue
        }

        let textSample = AnnotateChatAvatarDetector.sampleLineBackgroundAndInk(
          raster: raster,
          lineRect: lRect,
          refBg: refBg
        )
        guard textSample.backgroundDistanceToChatBg < 0.048 else {
          continue
        }

        let hasBubbleBelow = AnnotateChatAvatarDetector.hasContrastingBubbleBelow(
          raster: raster,
          lineRect: lRect,
          avatarRect: aRect,
          isLeftColumn: avatar.isLeftColumn,
          refBg: refBg
        )
        let hasBodyTextBelow = ocrLines.contains { other in
          let oRect = other.topLeftBounds
          guard oRect != lRect else { return false }
          let verticallyBelow = oRect.minY >= lRect.maxY - 2 && oRect.minY <= aRect.maxY + max(24, aRect.height * 0.6)
          let sameSide = avatar.isLeftColumn
            ? (oRect.minX >= aRect.maxX - 4 && oRect.minX <= lRect.minX + 48)
            : (oRect.maxX <= aRect.minX + 4 && oRect.maxX >= lRect.maxX - 48)
          return verticallyBelow && sameSide && lRect.height <= oRect.height * 1.08
        }

        guard hasBubbleBelow || hasBodyTextBelow || textSample.isMutedHeaderInk else {
          continue
        }

        let vDist = abs(lRect.minY - aRect.minY)
        if vDist < bestVerticalDist {
          bestVerticalDist = vDist
          bestIdx = idx
        }
      }

      if let chosenIdx = bestIdx {
        claimedLineIndices.insert(chosenIdx)
        let chosenLine = ocrLines[chosenIdx]
        let trimmedRect = trimTrailingInlineTimestampIfNeeded(from: chosenLine, chatPane: chatPane)
        results.append((kind: .nickname, rect: trimmedRect, confidence: max(0.85, chosenLine.confidence)))
        let cleanNick = stripTrailingInlineTimestamp(from: chosenLine.text)
        if cleanNick.count >= 2 {
          discoveredNicknames.append(cleanNick)
        }
      }
    }

    let topAvatarMinY = avatars.map(\.topLeftRect.minY).min() ?? (imageSize.height * 0.25)
    let headerMaxY = min(min(72, imageSize.height * 0.13), topAvatarMinY - 6)
    if headerMaxY > 14 {
      for (idx, line) in ocrLines.enumerated() where !claimedLineIndices.contains(idx) {
        let lRect = line.topLeftBounds
        guard lRect.maxY <= headerMaxY else { continue }
        guard !isTimestampOrSystemNotice(line: line, chatPane: chatPane, imageHeight: imageSize.height) else {
          continue
        }
        if looksLikeGroupChatHeaderTitle(line.text) || (!avatars.isEmpty && looksLikeDirectChatHeaderName(line.text)) {
          claimedLineIndices.insert(idx)
          results.append((kind: .chatTitle, rect: lRect, confidence: max(0.84, line.confidence)))
          if !looksLikeGroupChatHeaderTitle(line.text) {
            let trimmedTitle = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedTitle.count >= 2 {
              discoveredNicknames.append(trimmedTitle)
            }
          }
        }
      }
    }

    return HeaderAndSenderDetection(
      regions: results,
      claimedLineIndices: claimedLineIndices,
      discoveredNicknames: discoveredNicknames
    )
  }

  // MARK: - Inline Conversation Mentions, Quotes, System Notices & Person Names

  private static let inlineQuoteLabelStopwords: Set<String> = [
    "注", "提示", "注意", "原因", "结论", "时间", "地点", "地址", "链接", "价格",
    "总计", "备注", "说明", "步骤", "问题", "回复", "翻译", "原文", "译文", "电话",
    "邮箱", "编号", "订单", "金额", "密码", "账号", "http", "https", "note", "tip",
    "time", "date", "link", "url", "error", "warning", "info", "todo", "summary",
  ]

  private static let chatHeaderUIStopwords: Set<String> = [
    "微信", "企业微信", "飞书", "钉钉", "返回", "聊天信息", "搜索", "更多",
    "取消", "完成", "发送", "通讯录", "发现", "我", "消息", "wechat", "lark",
    "slack", "back", "search", "more", "cancel", "done", "chats", "messages",
  ]

  private static let systemNoticePronouns: Set<String> = [
    "你", "我", "自己", "对方", "他", "她", "ta", "you", "me", "i",
  ]

  /// Detects person names and nicknames appearing inside chat messages, `@mentions`,
  /// quoted replies (`昵称：内容`), WeChat system notices (`撤回`/`拍了拍`/`邀请`),
  /// and recurrences of already-detected sender nicknames.
  static func detectInlineConversationNames(
    ocrLines: [OCRLine],
    claimedLineIndices: Set<Int>,
    knownNicknames: [String],
    recognizedCandidates: [Int: VNRecognizedText] = [:],
    chatPane: CGRect,
    imageSize: CGSize
  ) -> [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)] {
    let searchableNicknames = expandedSearchNicknames(from: knownNicknames)
    var results: [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)] = []

    for (idx, line) in ocrLines.enumerated() where !claimedLineIndices.contains(idx) {
      let text = line.text
      let candidate = recognizedCandidates[idx]

      // 1. System notice names (`张三撤回了一条消息`, `"张三"拍了拍"李四"`, `"张三"邀请"李四"加入了群聊`).
      let systemRanges = extractSystemNoticeNameRanges(in: text)
      for range in systemRanges {
        if let rect = resolveSubRect(for: range, in: line, candidate: candidate, imageSize: imageSize) {
          results.append((kind: .nickname, rect: rect, confidence: max(0.86, line.confidence)))
        }
      }

      // Skip pure timestamps & generic centered notices after checking named system notices above.
      if isPureTimestamp(text) || (!systemRanges.isEmpty && isNamedSystemNotice(text)) {
        continue
      }

      var lineRanges: [(NSRange, Float)] = []

      // 2. `@mention` tokens inside chat bubbles (excludes email addresses like `user@example.com`).
      for range in extractAtMentionRanges(in: text) {
        lineRanges.append((range, max(0.88, line.confidence)))
      }

      // 3. Quoted reply prefix (`张三：昨天那个方案...` or `Mako: sounds good`).
      if let quoteRange = extractQuotedReplyNameRange(in: text, knownNicknames: searchableNicknames) {
        lineRanges.append((quoteRange, max(0.84, line.confidence)))
      }

      // 4. Recurrences of already-identified sender nicknames inside conversation body.
      for range in extractKnownNicknameRanges(in: text, knownNicknames: searchableNicknames) {
        lineRanges.append((range, max(0.86, line.confidence)))
      }

      // 5. NaturalLanguage person names mentioned inside chat dialogue (e.g. `你问下王明和张伟`).
      if !isTimestampOrSystemNotice(line: line, chatPane: chatPane, imageHeight: imageSize.height) {
        for range in extractDialoguePersonNameRanges(in: text) {
          lineRanges.append((range, min(line.confidence, 0.80)))
        }
      }

      let mergedRanges = mergeOverlappingNSRanges(lineRanges)
      for (range, confidence) in mergedRanges {
        if let rect = resolveSubRect(for: range, in: line, candidate: candidate, imageSize: imageSize) {
          results.append((kind: .nickname, rect: rect, confidence: confidence))
        }
      }
    }

    return results
  }

  private static func expandedSearchNicknames(from rawNicknames: [String]) -> [String] {
    var set: [String] = []
    var seen = Set<String>()
    func insert(_ value: String) {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = trimmed.lowercased()
      guard trimmed.count >= 2, !seen.contains(key), !systemNoticePronouns.contains(key) else { return }
      seen.insert(key)
      set.append(trimmed)
    }
    for raw in rawNicknames {
      insert(raw)
      // Also index leading CJK person-name prefix when nickname has a role suffix like "刘聪 NLP" or "张三-产品".
      let parts = raw.split(whereSeparator: { " -_|/·()（）".contains($0) }).map(String.init)
      if let first = parts.first, first != raw, AnnotateSensitiveDataDetector.isPlausiblePersonName(first) {
        insert(first)
      }
    }
    // Match longest nicknames first so sub-tokens don't split a fuller match.
    return set.sorted { $0.count > $1.count }
  }

  private static func extractAtMentionRanges(in text: String) -> [NSRange] {
    let pattern = #"(?<![A-Za-z0-9._%+-])@([\p{Han}A-Za-z0-9_.\-]{1,24})"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let nsText = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
    return matches.compactMap { match in
      guard match.numberOfRanges >= 2 else { return nil }
      let name = nsText.substring(with: match.range(at: 1))
      // Require at least one letter or CJK character so `@123` is ignored.
      guard name.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return nil }
      // Exclude obvious email domains if the preceding char check missed a weird punctuation combo.
      guard !name.lowercased().hasSuffix(".com"), !name.lowercased().hasSuffix(".cn") else { return nil }
      return match.range(at: 0)
    }
  }

  private static func extractQuotedReplyNameRange(in text: String, knownNicknames: [String]) -> NSRange? {
    let pattern = #"^([^\s:：@]{1,20})\s*[:：]\s*\S"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let nsText = text as NSString
    guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
          match.numberOfRanges >= 2 else {
      return nil
    }
    let nameRange = match.range(at: 1)
    let rawName = nsText.substring(with: nameRange).trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = rawName.lowercased()
    guard rawName.count >= 2,
          !inlineQuoteLabelStopwords.contains(lower),
          !rawName.allSatisfy({ $0.isNumber }) else {
      return nil
    }
    let matchesKnown = knownNicknames.contains { $0.caseInsensitiveCompare(rawName) == .orderedSame }
    if matchesKnown || AnnotateSensitiveDataDetector.isPlausiblePersonName(rawName) {
      return nameRange
    }
    // Short quoted CJK/ASCII handle (`小王：好的`, `Alice_PM: ok`) with underscore or mixed script.
    if rawName.count <= 12,
       rawName.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }),
       !rawName.contains(where: { "0123456789".contains($0) && rawName.count <= 3 }) {
      return nameRange
    }
    return nil
  }

  private static func extractSystemNoticeNameRanges(in text: String) -> [NSRange] {
    let nsText = text as NSString
    let full = NSRange(location: 0, length: nsText.length)
    var ranges: [NSRange] = []

    func appendValid(_ range: NSRange) {
      guard range.location != NSNotFound, range.length > 0 else { return }
      let raw = nsText.substring(with: range).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'‘’"))
      guard raw.count >= 2, !systemNoticePronouns.contains(raw.lowercased()) else { return }
      // If multiple invitees are separated by `、` or `,`, redact the whole invitee span cleanly.
      ranges.append(range)
    }

    let patterns: [(String, [Int])] = [
      (#"^["“]?(.{1,20}?)["”]?\s*撤回了一条消息"#, [1]),
      (#"^["“]?(.{1,20}?)["”]?\s*拍了拍\s*["“]?(.{1,20}?)["”]?(?:的.+)?$"#, [1, 2]),
      (#"^["“]?(.{1,20}?)["”]?\s*邀请\s*["“]?(.{1,40}?)["”]?\s*加入了群聊"#, [1, 2]),
      (#"^["“]?(.{1,20}?)["”]?\s*修改群名为"#, [1]),
    ]

    for (pattern, groups) in patterns {
      guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: text, range: full) else { continue }
      for g in groups where g < match.numberOfRanges {
        appendValid(match.range(at: g))
      }
      if !ranges.isEmpty { break }
    }
    return ranges
  }

  private static func isNamedSystemNotice(_ text: String) -> Bool {
    text.range(
      of: #"(?:撤回了一条消息|拍了拍|加入了群聊|修改群名为)"#,
      options: .regularExpression
    ) != nil
  }

  private static func extractKnownNicknameRanges(in text: String, knownNicknames: [String]) -> [NSRange] {
    guard !knownNicknames.isEmpty else { return [] }
    let nsText = text as NSString
    let totalLength = nsText.length
    var ranges: [NSRange] = []

    for nickname in knownNicknames {
      let isASCIIWord = nickname.unicodeScalars.allSatisfy { $0.isASCII }
      var searchLocation = 0
      while searchLocation < totalLength {
        let remaining = NSRange(location: searchLocation, length: totalLength - searchLocation)
        let found = nsText.range(of: nickname, options: [.caseInsensitive], range: remaining)
        guard found.location != NSNotFound, found.length > 0 else { break }

        var validBoundary = true
        if isASCIIWord {
          if found.location > 0 {
            let prev = nsText.character(at: found.location - 1)
            if let scalar = UnicodeScalar(prev), CharacterSet.alphanumerics.contains(scalar) {
              validBoundary = false
            }
          }
          let end = found.location + found.length
          if end < totalLength {
            let next = nsText.character(at: end)
            if let scalar = UnicodeScalar(next), CharacterSet.alphanumerics.contains(scalar) {
              validBoundary = false
            }
          }
        }
        if validBoundary {
          ranges.append(found)
        }
        searchLocation = found.location + found.length
      }
    }
    return ranges
  }

  private static func extractDialoguePersonNameRanges(in text: String) -> [NSRange] {
    let tagger = NLTagger(tagSchemes: [.nameType])
    tagger.string = text
    let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
    var ranges: [NSRange] = []
    tagger.enumerateTags(
      in: text.startIndex..<text.endIndex,
      unit: .word,
      scheme: .nameType,
      options: options
    ) { tag, tokenRange in
      guard tag == .personalName else { return true }
      let candidate = String(text[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard AnnotateSensitiveDataDetector.isPlausiblePersonName(candidate) else { return true }
      let nsRange = NSRange(tokenRange, in: text)
      if nsRange.length > 0 {
        ranges.append(nsRange)
      }
      return true
    }
    return ranges
  }

  private static func mergeOverlappingNSRanges(_ items: [(NSRange, Float)]) -> [(NSRange, Float)] {
    guard items.count > 1 else { return items }
    let sorted = items.sorted {
      if $0.0.location != $1.0.location { return $0.0.location < $1.0.location }
      return $0.0.length > $1.0.length
    }
    var merged: [(NSRange, Float)] = []
    for (range, confidence) in sorted {
      if let last = merged.last,
         range.location <= last.0.location + last.0.length {
        let unionEnd = max(last.0.location + last.0.length, range.location + range.length)
        let unionRange = NSRange(location: last.0.location, length: unionEnd - last.0.location)
        merged[merged.count - 1] = (unionRange, max(last.1, confidence))
      } else {
        merged.append((range, confidence))
      }
    }
    return merged
  }

  private static func resolveSubRect(
    for nsRange: NSRange,
    in line: OCRLine,
    candidate: VNRecognizedText?,
    imageSize: CGSize
  ) -> CGRect? {
    let text = line.text
    guard let swiftRange = Range(nsRange, in: text) else { return nil }

    if let candidate {
      let raw = candidate.string
      let substring = String(text[swiftRange])
      let mappedRange: Range<String.Index>?
      if raw == text {
        mappedRange = swiftRange
      } else if let found = raw.range(of: substring) {
        mappedRange = found
      } else {
        mappedRange = nil
      }
      if let mappedRange,
         let box = try? candidate.boundingBox(for: mappedRange) {
        let rect = VisionImageGeometry.topLeftRect(fromVisionBoundingBox: box.boundingBox, imageSize: imageSize)
        if rect.width >= 4, rect.height >= 4 {
          return rect
        }
      }
    }

    // Fallback proportional interpolation across `line.topLeftBounds` (used in synthetic tests or when Vision box fails).
    let totalCount = max(text.count, 1)
    let startChars = text.distance(from: text.startIndex, to: swiftRange.lowerBound)
    let spanChars = max(text.distance(from: swiftRange.lowerBound, to: swiftRange.upperBound), 1)
    let xRatio = CGFloat(startChars) / CGFloat(totalCount)
    let wRatio = CGFloat(spanChars) / CGFloat(totalCount)
    return CGRect(
      x: line.topLeftBounds.minX + line.topLeftBounds.width * xRatio,
      y: line.topLeftBounds.minY,
      width: max(8, line.topLeftBounds.width * wRatio),
      height: line.topLeftBounds.height
    )
  }

  private static func deduplicateTopLeftNameRegions(
    _ items: [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)]
  ) -> [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)] {
    var accepted: [(kind: AnnotateChatRedactionKind, rect: CGRect, confidence: Float)] = []
    for item in items {
      let itemArea = max(item.rect.width * item.rect.height, 1)
      let duplicatesExisting = accepted.contains { existing in
        let inter = existing.rect.intersection(item.rect)
        guard !inter.isNull else { return false }
        let interArea = inter.width * inter.height
        let existingArea = max(existing.rect.width * existing.rect.height, 1)
        return interArea / min(itemArea, existingArea) > 0.65
      }
      if !duplicatesExisting {
        accepted.append(item)
      }
    }
    return accepted
  }

  private static func isPureTimestamp(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return true }
    let compactCount = trimmed.filter { !$0.isWhitespace }.count
    if compactCount <= 20,
       trimmed.range(of: #"(?:^|\D)(?:[01]?\d|2[0-3])[:：][0-5]\d(?:\D|$)"#, options: .regularExpression) != nil {
      return true
    }
    let pattern = #"^(?:刚刚|昨天|前天|今天|星期[一二三四五六日天]|周[一二三四五六日天]|Yesterday|Today|\d{1,2}月\d{1,2}日|\d{4}[/-]\d{1,2}[/-]\d{1,2}|以下为新消息|以上是打招呼的内容)$"#
    return trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
  }

  private static func looksLikeDirectChatHeaderName(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 1, trimmed.count <= 24 else { return false }
    guard !chatHeaderUIStopwords.contains(trimmed.lowercased()) else { return false }
    guard !trimmed.allSatisfy({ $0.isNumber || ":：.-/".contains($0) }) else { return false }
    return trimmed.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) })
  }

  private static func stripTrailingInlineTimestamp(from text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let match = trimmed.range(of: #"\s+(?:[01]?\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) else {
      return trimmed
    }
    return String(trimmed[..<match.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Strictly identifies centered chat timestamps (`星期四 23:43`, `昨天 00:07`, `12:30`, `Yesterday 10:24`)
  /// and system divider notices so they are NEVER redacted.
  static func isTimestampOrSystemNotice(
    line: OCRLine,
    chatPane: CGRect,
    imageHeight: CGFloat
  ) -> Bool {
    let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return true }

    let compactCount = text.filter { !$0.isWhitespace }.count
    if compactCount <= 20,
       text.range(of: #"(?:^|\D)(?:[01]?\d|2[0-3])[:：][0-5]\d(?:\D|$)"#, options: .regularExpression) != nil {
      return true
    }

    let systemPattern = #"^(?:刚刚|昨天|前天|今天|星期[一二三四五六日天]|周[一二三四五六日天]|Yesterday|Today|\d{1,2}月\d{1,2}日|\d{4}[/-]\d{1,2}[/-]\d{1,2}|以下为新消息|以上是打招呼的内容|.*撤回了一条消息.*)$"#
    if text.range(of: systemPattern, options: [.regularExpression, .caseInsensitive]) != nil {
      return true
    }

    let lRect = line.topLeftBounds
    let headerCutoff = min(68, imageHeight * 0.12)
    if lRect.minY > headerCutoff,
       abs(lRect.midX - chatPane.midX) <= chatPane.width * 0.12,
       lRect.minX > chatPane.minX + chatPane.width * 0.25,
       lRect.maxX < chatPane.maxX - chatPane.width * 0.25 {
      return true
    }

    return false
  }

  private static func looksLikeGroupChatHeaderTitle(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.range(of: #".+[\(（]\d{1,4}[\)）]$"#, options: .regularExpression) != nil
  }

  private static func trimTrailingInlineTimestampIfNeeded(from line: OCRLine, chatPane: CGRect) -> CGRect {
    let text = line.text
    guard let match = text.range(of: #"\s+(?:[01]?\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) else {
      return line.topLeftBounds
    }
    let prefixChars = text[..<match.lowerBound].count
    let totalChars = max(text.count, 1)
    guard prefixChars >= 1 else { return line.topLeftBounds }
    let ratio = min(max(CGFloat(prefixChars) / CGFloat(totalChars) + 0.04, 0.25), 1.0)
    return CGRect(
      x: line.topLeftBounds.minX,
      y: line.topLeftBounds.minY,
      width: max(12, line.topLeftBounds.width * ratio),
      height: line.topLeftBounds.height
    ).intersection(chatPane)
  }
}
