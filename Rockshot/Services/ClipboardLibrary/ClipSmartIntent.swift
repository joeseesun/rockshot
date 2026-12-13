//
//  ClipSmartIntent.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem、AnnotateSensitiveDataDetector、ClipColorParser、ColorPickerFormat、ClipSearchQuery
//  [OUTPUT]: ClipSmartInsight、ClipQuickCalculation、ClipSmartIntentEngine（零网络纯本地意图识别、追踪链接净化、凭证脱敏、时间戳/JWT 透视、OCR 命中摘要、安全算式求值）
//  [POS]: Services/ClipboardLibrary 的灵动意图层。纯计算、无副作用、微秒级响应，供面板卡片、预览窗、搜索栏与右键菜单共用。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Foundation

nonisolated struct ClipSmartInsight: Equatable, Sendable {
  nonisolated struct CleanedURL: Equatable, Sendable {
    let url: String
    let strippedCount: Int
  }

  nonisolated struct MaskedSecrets: Equatable, Sendable {
    let maskedText: String
    let secretCount: Int
  }

  nonisolated struct DecodedTimestamp: Equatable, Sendable {
    let localDisplay: String
    let iso8601: String
  }

  nonisolated struct FormattedJSON: Equatable, Sendable {
    let output: String
    let isMinifying: Bool
  }

  /// 净化后的无追踪参数 URL（及剥离的参数个数）。
  var cleanedURL: CleanedURL?
  /// 检测到高置信敏感凭证时提供脱敏文本与敏感项数量。
  var maskedSecrets: MaskedSecrets?
  /// Unix 秒/毫秒时间戳对应的人类可读本地时间与 ISO8601。
  var decodedTimestamp: DecodedTimestamp?
  /// 离线解码的 JWT 载荷 JSON。
  var decodedJWTPayload: String?
  /// JSON 格式化或单行压缩结果。
  var formattedJSON: FormattedJSON?
  /// 是否为适合长图切片的竖长图（高宽比 ≥ 1.6 且高 ≥ 900px）。
  var isTallSlicableImage: Bool = false

  var hasAnyInsight: Bool {
    cleanedURL != nil
      || maskedSecrets != nil
      || decodedTimestamp != nil
      || decodedJWTPayload != nil
      || formattedJSON != nil
      || isTallSlicableImage
  }
}

nonisolated struct ClipQuickCalculation: Equatable, Sendable {
  let expression: String
  let formattedResult: String
  let secondaryHint: String?
}

nonisolated enum ClipSmartIntentEngine {
  private static let trackingQueryParams: Set<String> = [
    "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
    "spm", "scm", "fbclid", "gclid", "dclid", "msclkid", "twclid", "ttclid", "igsh", "igshid",
    "mc_cid", "mc_eid", "mkt_tok", "_hsenc", "_hsmi", "vero_id", "yclid",
    "chksm", "mpshare", "scene", "subscene", "clicktime", "enterid",
    "share_token", "share_from", "vd_source", "spm_id_from",
  ]

  private static let sensitiveDetector = AnnotateSensitiveDataDetector()
  private static let clipboardSecretPolicy = AnnotateRedactionPolicy(
    detectCredentials: true,
    detectPhone: false,
    detectEmail: false,
    detectCardAndID: true,
    detectPersonName: false,
    detectURLAndIP: false
  )

  private static let localDateFormatter: DateFormatter = {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return fmt
  }()

  private static let isoFormatter: ISO8601DateFormatter = {
    let fmt = ISO8601DateFormatter()
    fmt.formatOptions = [.withInternetDateTime]
    return fmt
  }()

  // ============================================================
  // MARK: - Item Analysis
  // ============================================================

  static func analyze(_ item: ClipFeedItem) -> ClipSmartInsight {
    var insight = ClipSmartInsight()

    if let dims = item.pixelDimensions, dims.width > 0, dims.height >= 900 {
      if Double(dims.height) / Double(dims.width) >= 1.6 {
        insight.isTallSlicableImage = true
      }
    }

    let rawText: String?
    switch item {
    case .clip(let record):
      rawText = record.plainText
    case .capture(_, let recognizedText, _, _):
      rawText = recognizedText
    }

    guard let text = rawText?.trimmingCharacters(in: .whitespacesAndNewlines),
          !text.isEmpty,
          text.utf8.count <= 131_072
    else {
      return insight
    }

    if let cleaned = cleanTrackingURL(text) {
      insight.cleanedURL = cleaned
    }
    if let ts = decodeUnixTimestamp(text) {
      insight.decodedTimestamp = ts
    }
    if let jwt = decodeJWTPayload(text) {
      insight.decodedJWTPayload = jwt
    }
    if let json = toggleJSONFormatting(text) {
      insight.formattedJSON = json
    }
    if let masked = maskSensitiveCredentials(in: text) {
      insight.maskedSecrets = masked
    }

    return insight
  }

  /// 快速检测单条文本是否包含高危 API Key / Token / 身份证 / 银行卡（用于卡片角标轻提示，控制在微秒级）。
  static func hasHighRiskSecret(_ item: ClipFeedItem) -> Bool {
    guard case .clip(let record) = item,
          record.kind == .text || record.kind == .code || record.kind == .richText,
          let text = record.plainText,
          text.utf8.count >= 12,
          text.utf8.count <= 16_384
    else { return false }

    // Fast prefix/keyword gate before invoking regexes so 99% of ordinary prose costs <1us.
    let prefixes = ["sk-", "AKIA", "ASIA", "ghp_", "gho_", "github_pat_", "xoxb-", "xoxp-", "AIza", "Bearer ", "eyJ", "api_key", "apiKey", "secret", "token"]
    guard prefixes.contains(where: { text.contains($0) }) else { return false }
    return sensitiveDetector.detect(in: text, policy: clipboardSecretPolicy).contains {
      ($0.kind == .accessToken || $0.kind == .credential || $0.kind == .creditCard) && $0.confidence >= 0.9
    }
  }

  // ============================================================
  // MARK: - Clean Tracking URL
  // ============================================================

  static func cleanTrackingURL(_ raw: String) -> ClipSmartInsight.CleanedURL? {
    guard !raw.contains(where: \.isWhitespace), raw.count <= 4096 else { return nil }
    guard var components = URLComponents(string: raw),
          let scheme = components.scheme?.lowercased(),
          (scheme == "http" || scheme == "https"),
          let queryItems = components.queryItems,
          !queryItems.isEmpty
    else { return nil }

    let kept = queryItems.filter { item in
      let key = item.name.lowercased()
      return !trackingQueryParams.contains(key) && !key.hasPrefix("utm_")
    }
    let stripped = queryItems.count - kept.count
    guard stripped > 0 else { return nil }
    components.queryItems = kept.isEmpty ? nil : kept
    guard let cleaned = components.string, cleaned != raw else { return nil }
    return ClipSmartInsight.CleanedURL(url: cleaned, strippedCount: stripped)
  }

  // ============================================================
  // MARK: - Mask Secrets
  // ============================================================

  static func maskSensitiveCredentials(in text: String) -> ClipSmartInsight.MaskedSecrets? {
    let matches = sensitiveDetector.detect(in: text, policy: clipboardSecretPolicy).filter { match in
      switch match.kind {
      case .accessToken, .credential, .creditCard:
        return match.confidence >= 0.9
      case .person, .phoneNumber, .email, .url, .paymentCardExpiration, .paymentCardholderName, .personName, .customTerm, .face:
        return match.subtype == .nationalID
      }
    }
    guard !matches.isEmpty else { return nil }

    let nsText = text as NSString
    let sorted = matches
      .map(\.range)
      .filter { $0.location != NSNotFound && $0.length >= 6 && NSMaxRange($0) <= nsText.length }
      .sorted { $0.location > $1.location }

    guard !sorted.isEmpty else { return nil }
    let mutable = NSMutableString(string: text)
    var applied = 0
    var lastStart = Int.max
    for range in sorted where NSMaxRange(range) <= lastStart {
      let token = nsText.substring(with: range)
      let prefixCount = min(3, max(2, token.count / 5))
      let suffixCount = min(4, max(2, token.count / 6))
      let masked: String
      if token.count > prefixCount + suffixCount + 2 {
        masked = "\(token.prefix(prefixCount))••••\(token.suffix(suffixCount))"
      } else {
        masked = String(repeating: "•", count: token.count)
      }
      mutable.replaceCharacters(in: range, with: masked)
      lastStart = range.location
      applied += 1
    }
    guard applied > 0 else { return nil }
    return ClipSmartInsight.MaskedSecrets(maskedText: mutable as String, secretCount: applied)
  }

  // ============================================================
  // MARK: - Unix Timestamp & JWT & JSON
  // ============================================================

  static func decodeUnixTimestamp(_ raw: String) -> ClipSmartInsight.DecodedTimestamp? {
    guard raw.count == 10 || raw.count == 13, raw.allSatisfy(\.isNumber), let value = Double(raw) else {
      return nil
    }
    let seconds = raw.count == 13 ? value / 1000.0 : value
    // Valid range: 2001-09-09 (1_000_000_000) ... 2100-01-01 (4_102_444_800)
    guard seconds >= 1_000_000_000 && seconds <= 4_102_444_800 else { return nil }
    let date = Date(timeIntervalSince1970: seconds)
    return ClipSmartInsight.DecodedTimestamp(
      localDisplay: localDateFormatter.string(from: date),
      iso8601: isoFormatter.string(from: date)
    )
  }

  static func decodeJWTPayload(_ raw: String) -> String? {
    guard raw.hasPrefix("eyJ"), !raw.contains(where: \.isWhitespace) else { return nil }
    let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    var base64 = parts[1]
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let rem = base64.count % 4
    if rem > 0 { base64 += String(repeating: "=", count: 4 - rem) }
    guard let data = Data(base64Encoded: base64),
          let obj = try? JSONSerialization.jsonObject(with: data),
          let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let decoded = String(data: pretty, encoding: .utf8)
    else { return nil }
    return decoded
  }

  static func toggleJSONFormatting(_ raw: String) -> ClipSmartInsight.FormattedJSON? {
    let first = raw.first
    guard first == "{" || first == "[", raw.utf8.count >= 2, raw.utf8.count <= 131_072 else { return nil }
    guard let data = raw.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data)
    else { return nil }
    let isMultiLine = raw.contains("\n")
    if isMultiLine {
      guard let compact = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]),
            let str = String(data: compact, encoding: .utf8),
            str != raw
      else { return nil }
      return ClipSmartInsight.FormattedJSON(output: str, isMinifying: true)
    } else {
      guard let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
            let str = String(data: pretty, encoding: .utf8),
            str != raw
      else { return nil }
      return ClipSmartInsight.FormattedJSON(output: str, isMinifying: false)
    }
  }

  // ============================================================
  // MARK: - OCR Match Snippet
  // ============================================================

  /// 当搜索词命中在图片/截图的 OCR 识别文本中时，提取带上下文的紧凑摘要片段。
  static func ocrMatchSnippet(for item: ClipFeedItem, highlightWords: [String]) -> String? {
    guard !highlightWords.isEmpty else { return nil }
    let ocr: String?
    switch item {
    case .clip(let record) where record.kind == .image:
      ocr = record.ocrText
    case .capture(_, let recognizedText, _, _):
      ocr = recognizedText
    default:
      return nil
    }
    guard let ocr, !ocr.isEmpty else { return nil }

    let singleLine = ocr.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    for word in highlightWords {
      if let range = singleLine.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
        let lowerBound = singleLine.index(range.lowerBound, offsetBy: -12, limitedBy: singleLine.startIndex) ?? singleLine.startIndex
        let upperBound = singleLine.index(range.upperBound, offsetBy: 20, limitedBy: singleLine.endIndex) ?? singleLine.endIndex
        let prefix = lowerBound > singleLine.startIndex ? "…" : ""
        let suffix = upperBound < singleLine.endIndex ? "…" : ""
        let slice = singleLine[lowerBound..<upperBound].trimmingCharacters(in: .whitespaces)
        return prefix + slice + suffix
      }
    }
    return nil
  }

  // ============================================================
  // MARK: - Search Bar Safe Math & Hex Evaluator
  // ============================================================

  /// 在搜索框输入 `= 160 / 5`、`(1920*1080*4)/1048576` 或 `0xFF00` 时即时给出计算结果。
  /// 使用纯递归下降算术解析器（绝不调用 NSExpression，避免非法表达式抛 Objective-C NSException 闪退！）。
  static func evaluateQuickQuery(_ raw: String) -> ClipQuickCalculation? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 120 else { return nil }

    // Hex literal inspection: `0x1A2B`
    if trimmed.lowercased().hasPrefix("0x"), trimmed.count > 2 {
      let hexDigits = String(trimmed.dropFirst(2)).replacingOccurrences(of: "_", with: "")
      if let val = UInt64(hexDigits, radix: 16) {
        return ClipQuickCalculation(
          expression: trimmed,
          formattedResult: "\(val)",
          secondaryHint: "HEX 0x\(String(val, radix: 16, uppercase: true)) · BIN 0b\(String(val, radix: 2))"
        )
      }
    }

    let hasLeadingEquals = trimmed.hasPrefix("=")
    let candidate = hasLeadingEquals
      ? trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
      : trimmed
    guard !candidate.isEmpty else { return nil }

    // Without `=`, require at least one binary operator (+, -, *, /, %) AND only math characters,
    // and avoid matching plain dates like `2026-12-06` or尺寸 filters like `>1000`.
    let allowedChars = CharacterSet(charactersIn: "0123456789.+-*/%() ")
    guard candidate.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else { return nil }
    let hasOperator = candidate.contains(where: { "+-*/%".contains($0) })
    guard hasLeadingEquals || hasOperator else { return nil }
    // Skip pure YYYY-MM-DD dates when no `=` prefix was typed
    if !hasLeadingEquals, candidate.split(separator: "-").count == 3,
       candidate.allSatisfy({ $0.isNumber || $0 == "-" }), candidate.count == 10 {
      return nil
    }

    var parser = SafeMathParser(candidate)
    guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else { return nil }
    // Avoid echoing a bare number like `= 42` unless `=` was explicitly typed
    if !hasLeadingEquals && Double(candidate) != nil { return nil }

    let formatted = formatNumber(value)
    var secondary: String?
    if value >= 0, value <= Double(UInt32.max), value.rounded() == value {
      let intVal = UInt64(value)
      if intVal >= 16 {
        secondary = "0x\(String(intVal, radix: 16, uppercase: true))"
      }
    }
    return ClipQuickCalculation(expression: candidate, formattedResult: formatted, secondaryHint: secondary)
  }

  private static func formatNumber(_ value: Double) -> String {
    if abs(value.rounded() - value) < 1e-9, abs(value) < 1e15 {
      return String(format: "%.0f", value)
    }
    var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    while text.contains(".") && text.hasSuffix("0") { text.removeLast() }
    if text.hasSuffix(".") { text.removeLast() }
    return text
  }
}

// MARK: - Exception-Free Recursive Descent Arithmetic Parser

private nonisolated struct SafeMathParser {
  private let chars: [Character]
  private var pos: Int = 0

  init(_ input: String) {
    self.chars = Array(input)
  }

  var isAtEnd: Bool {
    var copy = self
    copy.skipSpaces()
    return copy.pos >= copy.chars.count
  }

  mutating func parseExpression() -> Double? {
    guard var lhs = parseTerm() else { return nil }
    while true {
      skipSpaces()
      guard pos < chars.count else { break }
      let op = chars[pos]
      guard op == "+" || op == "-" else { break }
      pos += 1
      guard let rhs = parseTerm() else { return nil }
      lhs = (op == "+") ? (lhs + rhs) : (lhs - rhs)
    }
    return lhs
  }

  private mutating func parseTerm() -> Double? {
    guard var lhs = parseFactor() else { return nil }
    while true {
      skipSpaces()
      guard pos < chars.count else { break }
      let op = chars[pos]
      guard op == "*" || op == "/" || op == "%" else { break }
      pos += 1
      guard let rhs = parseFactor() else { return nil }
      if op == "*" {
        lhs *= rhs
      } else if op == "/" {
        guard rhs != 0 else { return nil }
        lhs /= rhs
      } else {
        guard rhs != 0 else { return nil }
        lhs = lhs.truncatingRemainder(dividingBy: rhs)
      }
    }
    return lhs
  }

  private mutating func parseFactor() -> Double? {
    skipSpaces()
    guard pos < chars.count else { return nil }
    if chars[pos] == "+" {
      pos += 1
      return parseFactor()
    }
    if chars[pos] == "-" {
      pos += 1
      guard let val = parseFactor() else { return nil }
      return -val
    }
    if chars[pos] == "(" {
      pos += 1
      guard let inner = parseExpression() else { return nil }
      skipSpaces()
      guard pos < chars.count, chars[pos] == ")" else { return nil }
      pos += 1
      return inner
    }
    return parseNumber()
  }

  private mutating func parseNumber() -> Double? {
    skipSpaces()
    let start = pos
    var seenDot = false
    while pos < chars.count {
      let c = chars[pos]
      if c.isNumber {
        pos += 1
      } else if c == "." && !seenDot {
        seenDot = true
        pos += 1
      } else {
        break
      }
    }
    guard pos > start else { return nil }
    return Double(String(chars[start..<pos]))
  }

  private mutating func skipSpaces() {
    while pos < chars.count && chars[pos].isWhitespace {
      pos += 1
    }
  }
}
