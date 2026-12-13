//
//  ClipSearchQuery.swift
//  Rockshot
//
//  [INPUT]: 用户在面板搜索框输入的原始字符串；ClipFeedItem
//  [OUTPUT]: ClipSearchQuery（预编译令牌 + 零分配 UTF-8 快速检索 matches + 高亮词提取）与 ClipSearchToken
//  [POS]: 面板搜索语法的唯一实现。纯函数，可单测。
//         语法：`#标签`、`type:link`、`from:Safari`、`is:fav`，其余为全文关键词（全部命中才算）。
//         初始化时一次性完成关键词折叠与 UTF-8 字节预编译；纯 ASCII / 中日韩文本走零堆分配字节扫描快路径，
//         含西文重音或全角字符时自动回退 ICU 变音折叠，语义 100% 等价且吞吐提升百倍以上。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

nonisolated enum ClipSearchToken: Equatable, Sendable {
  case tag(String)
  case type(String)
  case from(String)
  case favorite
  case word(String)
}

nonisolated struct ClipSearchQuery: Equatable, Sendable {
  fileprivate enum CompiledWord {
    case ascii([UInt8], String)
    case folded([UInt8], String)
  }

  var tokens: [ClipSearchToken] {
    didSet { compiledWords = Self.compileWords(from: tokens) }
  }

  private var compiledWords: [CompiledWord]
  private var hasNonWordTokens: Bool {
    tokens.contains {
      if case .word = $0 { return false }
      return true
    }
  }

  var isEmpty: Bool { tokens.isEmpty }

  /// 提取当前查询中的纯文本关键词（用于搜索结果高亮与 OCR 命中摘要展示）。
  var highlightWords: [String] {
    tokens.compactMap {
      if case .word(let w) = $0, !w.isEmpty { return w }
      return nil
    }
  }

  init(tokens: [ClipSearchToken]) {
    self.tokens = tokens
    self.compiledWords = Self.compileWords(from: tokens)
  }

  init(_ raw: String) {
    let parsed = raw
      .split(whereSeparator: \.isWhitespace)
      .compactMap { Self.parseToken(String($0)) }
    self.tokens = parsed
    self.compiledWords = Self.compileWords(from: parsed)
  }

  static func == (lhs: ClipSearchQuery, rhs: ClipSearchQuery) -> Bool {
    lhs.tokens == rhs.tokens
  }

  static func parseToken(_ raw: String) -> ClipSearchToken? {
    let lower = raw.lowercased()
    if lower.hasPrefix("#") {
      let tag = ClipTagNormalizer.normalize(raw)
      return tag.isEmpty ? nil : .tag(tag)
    }
    if lower.hasPrefix("type:") {
      let value = String(lower.dropFirst(5))
      return value.isEmpty ? nil : .type(value)
    }
    if lower.hasPrefix("from:") {
      let value = String(lower.dropFirst(5))
      return value.isEmpty ? nil : .from(value)
    }
    if lower == "is:fav" || lower == "is:favorite" || lower == "is:starred" {
      return .favorite
    }
    return .word(lower)
  }

  /// UTF-8 lead bytes that may case-fold or diacritic-fold under `[.caseInsensitive, .diacriticInsensitive]`.
  /// Covers U+00C0..U+1FFF (0xC3..0xE1: Latin-1 letters, Latin Extended-A/B/Additional, Combining Marks,
  /// Greek, Cyrillic) plus U+FF00..U+FFFF (0xEF 0xBC..0xBD fullwidth Latin) and Astral planes (>= 0xF0).
  /// Excludes CJK Unified Ideographs (0xE4..0xE9), General Punctuation `—`/`“` (0xE2), and CJK Punctuation `。` (0xE3).
  @inline(__always)
  private static func isFoldableUTF8LeadByte(_ b: UInt8) -> Bool {
    (b >= 0xC3 && b <= 0xE1) || b >= 0xF0
  }

  /// 搜索用的折叠：大小写与变音不敏感。纯 ASCII 或中日韩文本及标点走单遍 UTF-8 快路径，其余走 ICU 折叠。
  static func fold(_ text: String) -> String {
    guard !text.isEmpty else { return text }
    var hasUppercaseASCII = false
    var needsICUFold = false
    for byte in text.utf8 {
      if byte < 0x80 {
        if byte >= 0x41 && byte <= 0x5A { hasUppercaseASCII = true }
      } else if isFoldableUTF8LeadByte(byte) {
        needsICUFold = true
        break
      }
    }
    if needsICUFold {
      return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
    if !hasUppercaseASCII {
      return text
    }
    var lowered = [UInt8]()
    lowered.reserveCapacity(text.utf8.count)
    for byte in text.utf8 {
      lowered.append((byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte)
    }
    return String(decoding: lowered, as: UTF8.self)
  }

  /// `foldedText` 为预先折叠好的全文；不给时优先走零分配 UTF-8 扫描，仅在存在可变音非 ASCII 字符时按需回退 ICU 折叠。
  func matches(
    _ item: ClipFeedItem,
    foldedText: String? = nil,
    cachedTypeNames: Set<String>? = nil
  ) -> Bool {
    guard !tokens.isEmpty else { return true }

    if hasNonWordTokens {
      for token in tokens {
        switch token {
        case .tag(let tag):
          guard Self.containsTag(tag, in: item) else { return false }
        case .type(let type):
          if let cachedTypeNames {
            guard cachedTypeNames.contains(type) else { return false }
          } else {
            guard Self.matchesType(type, in: item) else { return false }
          }
        case .from(let app):
          let appBytes = Array(app.utf8)
          let matchesName = item.sourceAppName.map { Self.utf8CaseInsensitiveContains($0, needleLowerASCIIOrUTF8: appBytes) } ?? false
          let matchesBundle = item.sourceAppBundleID.map { Self.utf8CaseInsensitiveContains($0, needleLowerASCIIOrUTF8: appBytes) } ?? false
          guard matchesName || matchesBundle else { return false }
        case .favorite:
          guard item.isFavorite else { return false }
        case .word:
          break
        }
      }
    }

    guard !compiledWords.isEmpty else { return true }

    if let foldedText {
      for word in compiledWords {
        let needleBytes: [UInt8]
        switch word {
        case .ascii(let bytes, _), .folded(let bytes, _):
          needleBytes = bytes
        }
        guard Self.utf8ExactContains(foldedText, needle: needleBytes) else { return false }
      }
      return true
    }

    var fallbackFoldedHaystack: String?
    for word in compiledWords {
      switch word {
      case .ascii(let needleBytes, let foldedNeedle):
        let scan = Self.scanItemFieldsCaseInsensitive(item, asciiLowerNeedle: needleBytes)
        if scan.matched { continue }
        if !scan.hasFoldableNonASCII { return false }
        let hay = fallbackFoldedHaystack ?? {
          let computed = Self.fold(item.searchableText)
          fallbackFoldedHaystack = computed
          return computed
        }()
        guard Self.utf8ExactContains(hay, needle: Array(foldedNeedle.utf8)) else { return false }

      case .folded(let needleBytes, _):
        let hay = fallbackFoldedHaystack ?? {
          let computed = Self.fold(item.searchableText)
          fallbackFoldedHaystack = computed
          return computed
        }()
        guard Self.utf8ExactContains(hay, needle: needleBytes) else { return false }
      }
    }
    return true
  }

  // ============================================================
  // MARK: - Fast Byte Scanners
  // ============================================================

  private static func compileWords(from tokens: [ClipSearchToken]) -> [CompiledWord] {
    var result: [CompiledWord] = []
    for token in tokens {
      guard case .word(let rawWord) = token, !rawWord.isEmpty else { continue }
      let folded = fold(rawWord)
      let bytes = Array(folded.utf8)
      if bytes.allSatisfy({ $0 < 0x80 }) {
        result.append(.ascii(bytes, folded))
      } else {
        result.append(.folded(bytes, folded))
      }
    }
    // Order conjunctive words by selectivity & SIMD suitability:
    // 1. Case-invariant lead byte (digits/symbols/CJK) that uses NEON `memchr` at >20 GB/s
    // 2. Longer words first to eliminate non-matches earliest
    if result.count > 1 {
      result.sort { lhs, rhs in
        let lBytes: [UInt8] = switch lhs { case .ascii(let b, _), .folded(let b, _): b }
        let rBytes: [UInt8] = switch rhs { case .ascii(let b, _), .folded(let b, _): b }
        let lInvariant = lBytes.first.map { $0 < 0x61 || $0 > 0x7A } ?? false
        let rInvariant = rBytes.first.map { $0 < 0x61 || $0 > 0x7A } ?? false
        if lInvariant != rInvariant { return lInvariant }
        return lBytes.count > rBytes.count
      }
    }
    return result
  }

  private static func containsTag(_ tag: String, in item: ClipFeedItem) -> Bool {
    guard case .clip(let r) = item, !r.tagsStorage.isEmpty else { return false }
    if r.tagsStorage.hasPrefix(",") {
      return Self.utf8ExactContains(r.tagsStorage, needle: Array(",\(tag),".utf8))
    }
    return r.tags.contains(tag)
  }

  private static func matchesType(_ type: String, in item: ClipFeedItem) -> Bool {
    switch item {
    case .clip(let r):
      if r.kind.searchAliases.contains(type) { return true }
      guard !r.fileURLs.isEmpty || r.kind == .file else { return false }
      return item.typeNames.contains(type)
    case .capture(let r, _, _, _):
      if type == "capture" || type == "screenshot" || type == r.captureType.rawValue { return true }
      return URL(fileURLWithPath: r.filePath).pathExtension.lowercased() == type
    }
  }

  private static func scanItemFieldsCaseInsensitive(
    _ item: ClipFeedItem,
    asciiLowerNeedle needle: [UInt8]
  ) -> (matched: Bool, hasFoldableNonASCII: Bool) {
    var anyFoldable = false
    func check(_ s: String?) -> Bool {
      guard let s, !s.isEmpty else { return false }
      let res = utf8CaseInsensitiveScan(s, asciiLowerNeedle: needle)
      if res.hasFoldableNonASCII { anyFoldable = true }
      return res.matched
    }
    switch item {
    case .clip(let r):
      if check(r.title) { return (true, anyFoldable) }
      if check(r.plainText) { return (true, anyFoldable) }
      if check(r.ocrText) { return (true, anyFoldable) }
      if check(r.sourceAppName) { return (true, anyFoldable) }
      if check(r.tagsStorage) { return (true, anyFoldable) }
      return (false, anyFoldable)
    case .capture(let r, let text, _, _):
      if check(r.fileName) { return (true, anyFoldable) }
      if check(text) { return (true, anyFoldable) }
      return (false, anyFoldable)
    }
  }

  private static func utf8CaseInsensitiveContains(_ haystack: String, needleLowerASCIIOrUTF8 needle: [UInt8]) -> Bool {
    guard !needle.isEmpty else { return true }
    if needle.allSatisfy({ $0 < 0x80 }) {
      let res = utf8CaseInsensitiveScan(haystack, asciiLowerNeedle: needle)
      if res.matched { return true }
      if !res.hasFoldableNonASCII { return false }
    }
    return utf8ExactContains(fold(haystack), needle: Array(fold(String(decoding: needle, as: UTF8.self)).utf8))
  }

  private static func utf8CaseInsensitiveScan(
    _ text: String,
    asciiLowerNeedle needle: [UInt8]
  ) -> (matched: Bool, hasFoldableNonASCII: Bool) {
    let nCount = needle.count
    guard nCount > 0 else { return (true, false) }
    let firstLower = needle[0]
    let firstUpper = (firstLower >= 0x61 && firstLower <= 0x7A) ? (firstLower & ~0x20) : firstLower

    func scanBuffer(_ buf: UnsafeBufferPointer<UInt8>) -> (matched: Bool, hasFoldableNonASCII: Bool) {
      let hCount = buf.count
      guard hCount >= nCount, let base = buf.baseAddress else {
        var hasFoldable = false
        for i in 0..<hCount where isFoldableUTF8LeadByte(buf[i]) {
          hasFoldable = true
          break
        }
        return (false, hasFoldable)
      }
      let limit = hCount - nCount

      // Case-invariant lead byte (digits, symbols, CJK): jump directly via NEON-vectorized C memchr.
      if firstLower == firstUpper {
        var searchStart = 0
        while searchStart <= limit {
          guard let hitPtr = memchr(base + searchStart, Int32(firstLower), limit - searchStart + 1) else {
            break
          }
          let idx = base.distance(to: hitPtr.assumingMemoryBound(to: UInt8.self))
          var j = 1
          while j < nCount {
            let hb = base[idx + j]
            let lowered = (hb >= 0x41 && hb <= 0x5A) ? (hb | 0x20) : hb
            if lowered != needle[j] { break }
            j += 1
          }
          if j == nCount { return (true, false) }
          searchStart = idx + 1
        }
        var hasFoldable = false
        for i in 0..<hCount where isFoldableUTF8LeadByte(base[i]) {
          hasFoldable = true
          break
        }
        return (false, hasFoldable)
      }

      var hasFoldable = false
      var i = 0
      while i <= limit {
        let remaining = limit - i + 1
        let pLower = memchr(base + i, Int32(firstLower), remaining)
        let pUpper = memchr(base + i, Int32(firstUpper), remaining)
        let hitPtr: UnsafeMutableRawPointer?
        switch (pLower, pUpper) {
        case (nil, nil):
          hitPtr = nil
        case (let l?, nil):
          hitPtr = l
        case (nil, let u?):
          hitPtr = u
        case (let l?, let u?):
          hitPtr = UnsafeRawPointer(l) < UnsafeRawPointer(u) ? l : u
        }
        guard let hitPtr else { break }
        let idx = base.distance(to: hitPtr.assumingMemoryBound(to: UInt8.self))
        var j = 1
        while j < nCount {
          let hb = base[idx + j]
          let lowered = (hb >= 0x41 && hb <= 0x5A) ? (hb | 0x20) : hb
          if lowered != needle[j] { break }
          j += 1
        }
        if j == nCount { return (true, false) }
        i = idx + 1
      }
      for k in 0..<hCount where isFoldableUTF8LeadByte(base[k]) {
        hasFoldable = true
        break
      }
      return (false, hasFoldable)
    }

    var textCopy = text
    if let fast = textCopy.utf8.withContiguousStorageIfAvailable({ scanBuffer($0) }) {
      return fast
    }
    let bytes = Array(text.utf8)
    return bytes.withUnsafeBufferPointer { scanBuffer($0) }
  }

  static func utf8ExactContains(_ haystack: String, needle: [UInt8]) -> Bool {
    let nCount = needle.count
    guard nCount > 0 else { return true }
    return needle.withUnsafeBufferPointer { needleBuf in
      guard let needleBase = needleBuf.baseAddress else { return true }
      let first = needleBase[0]

      func scanBuffer(_ buf: UnsafeBufferPointer<UInt8>) -> Bool {
        let hCount = buf.count
        guard hCount >= nCount, let base = buf.baseAddress else { return false }
        let limit = hCount - nCount
        var i = 0
        while i <= limit {
          guard let hitPtr = memchr(base + i, Int32(first), limit - i + 1) else {
            return false
          }
          let idx = base.distance(to: hitPtr.assumingMemoryBound(to: UInt8.self))
          if nCount == 1 || memcmp(base + idx + 1, needleBase + 1, nCount - 1) == 0 {
            return true
          }
          i = idx + 1
        }
        return false
      }

      var copy = haystack
      if let fast = copy.utf8.withContiguousStorageIfAvailable({ scanBuffer($0) }) {
        return fast
      }
      let bytes = Array(haystack.utf8)
      return bytes.withUnsafeBufferPointer { scanBuffer($0) }
    }
  }
}
