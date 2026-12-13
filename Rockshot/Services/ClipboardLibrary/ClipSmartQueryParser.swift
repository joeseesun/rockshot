//
//  ClipSmartQueryParser.swift
//  Rockshot
//
//  [INPUT]: 用户在面板搜索框输入的原始字符串；ClipSearchQuery（全文 / #标签 / type: / from: / is:fav）；
//           ClipFeedCategory.memberships（分类归属）；ClipFeedItem（日期、来源、像素尺寸）
//  [OUTPUT]: ClipSmartQuery（base + filters，含 matches）、ClipSmartFilter、ClipSmartQueryParser（parse / 斜杠建议）
//  [POS]: 面板搜索的智能令牌层，套在 ClipSearchQuery 之上，不替换它。纯函数，可单测。
//         斜杠令牌：/shot /img /code /link /color /file /fav /today /yesterday /wide /tall 等（唯一前缀亦可）。
//         键值令牌：app:Safari、app:"Visual Studio Code"；尺寸令牌：>1000、<=500（按长边像素）。
//         裸词 wide / tall 同样生效。其余令牌原样交给 ClipSearchQuery，与全文 + OCR 文字同时命中。
//         含第二个斜杠的词（如 /Users/joe）视为路径，按全文处理。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

// ============================================================
// MARK: - Filter
// ============================================================

enum ClipSmartComparison: Equatable {
  case greater
  case greaterOrEqual
  case less
  case lessOrEqual

  func holds(_ value: Int, _ limit: Int) -> Bool {
    switch self {
    case .greater: return value > limit
    case .greaterOrEqual: return value >= limit
    case .less: return value < limit
    case .lessOrEqual: return value <= limit
    }
  }
}

enum ClipSmartDay: Equatable {
  case today
  case yesterday
}

enum ClipSmartShape: Equatable {
  /// 横图：宽 / 高 ≥ shapeRatio。
  case wide
  /// 竖图：高 / 宽 ≥ shapeRatio。
  case tall
}

enum ClipSmartFilter: Equatable {
  case category(ClipFeedCategory)
  case favorite
  case day(ClipSmartDay)
  case app(String)
  /// 图片长边像素。没有尺寸记录的条目一律不命中。
  case longSide(ClipSmartComparison, Int)
  case shape(ClipSmartShape)

  /// 横竖图判定阈值：长边至少是短边的 1.25 倍，近似方图两边都不算。
  static let shapeRatio = 1.25

  func matches(
    _ item: ClipFeedItem,
    categories cachedCategories: Set<ClipFeedCategory>? = nil,
    now: Date,
    yesterday: Date?,
    calendar: Calendar
  ) -> Bool {
    switch self {
    case .category(let category):
      return (cachedCategories ?? ClipFeedCategory.memberships(of: item)).contains(category)
    case .favorite:
      return item.isFavorite
    case .day(let day):
      switch day {
      case .today:
        return calendar.isDate(item.date, inSameDayAs: now)
      case .yesterday:
        guard let yesterday else { return false }
        return calendar.isDate(item.date, inSameDayAs: yesterday)
      }
    case .app(let needle):
      let needleBytes = Array(needle.utf8)
      if let name = item.sourceAppName, ClipSearchQuery.utf8ExactContains(ClipSearchQuery.fold(name), needle: needleBytes) {
        return true
      }
      let bundle = (item.sourceAppBundleID ?? "").lowercased()
      return bundle.contains(needle)
    case .longSide(let comparison, let limit):
      guard let size = item.pixelDimensions else { return false }
      return comparison.holds(max(size.width, size.height), limit)
    case .shape(let shape):
      guard let size = item.pixelDimensions, size.width > 0, size.height > 0 else { return false }
      let ratio = Double(size.width) / Double(size.height)
      switch shape {
      case .wide: return ratio >= Self.shapeRatio
      case .tall: return 1 / ratio >= Self.shapeRatio
      }
    }
  }
}

extension ClipFeedItem {
  /// 图片、截图、视频的像素尺寸；文本、文件等为 nil。
  var pixelDimensions: (width: Int, height: Int)? {
    switch self {
    case .clip(let r):
      guard let w = r.imageWidth, let h = r.imageHeight else { return nil }
      return (w, h)
    case .capture(let r, _, _, _):
      guard let w = r.width, let h = r.height else { return nil }
      return (w, h)
    }
  }
}

// ============================================================
// MARK: - Query
// ============================================================

struct ClipSmartQuery: Equatable {
  /// 全文、#标签、type:、from:、is:fav 交给原有解析。
  var base: ClipSearchQuery
  var filters: [ClipSmartFilter]

  var isEmpty: Bool { base.isEmpty && filters.isEmpty }

  init(base: ClipSearchQuery = ClipSearchQuery(tokens: []), filters: [ClipSmartFilter] = []) {
    self.base = base
    self.filters = filters
  }

  init(_ raw: String) {
    self = ClipSmartQueryParser.parse(raw)
  }

  /// `foldedText` 为预先折叠好的全文（含 OCR 文字）；不给时现算。
  func matches(
    _ item: ClipFeedItem,
    foldedText: String? = nil,
    categories: Set<ClipFeedCategory>? = nil,
    typeNames: Set<String>? = nil,
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> Bool {
    if !filters.isEmpty {
      let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
      for filter in filters where !filter.matches(
        item,
        categories: categories,
        now: now,
        yesterday: yesterday,
        calendar: calendar
      ) {
        return false
      }
    }
    return base.matches(item, foldedText: foldedText, cachedTypeNames: typeNames)
  }
}

// ============================================================
// MARK: - Parser
// ============================================================

enum ClipSmartQueryParser {
  /// 斜杠令牌别名表。第一项是规范名，建议条与前缀匹配都以它为准。
  private static let slashTable: [(names: [String], filter: ClipSmartFilter)] = [
    (["shot", "shots", "screenshot", "capture"], .category(.captures)),
    (["img", "image", "pic", "photo"], .category(.image)),
    (["code"], .category(.code)),
    (["link", "url"], .category(.link)),
    (["color", "colour"], .category(.color)),
    (["file", "files"], .category(.file)),
    (["text", "txt"], .category(.text)),
    (["video"], .category(.video)),
    (["fav", "favorite", "star"], .favorite),
    (["today"], .day(.today)),
    (["yesterday"], .day(.yesterday)),
    (["wide"], .shape(.wide)),
    (["tall"], .shape(.tall)),
  ]

  /// 搜索框下方建议条展示的规范令牌，顺序即展示顺序。
  static let canonicalSlashTokens: [String] = slashTable.compactMap { $0.names.first.map { "/" + $0 } }

  static func parse(_ raw: String) -> ClipSmartQuery {
    var baseTokens: [ClipSearchToken] = []
    var filters: [ClipSmartFilter] = []
    for word in split(raw) {
      if let filter = smartFilter(for: word) {
        filters.append(filter)
      } else if isIncomplete(word) {
        continue
      } else if let token = ClipSearchQuery.parseToken(unquote(word)) {
        baseTokens.append(token)
      }
    }
    return ClipSmartQuery(base: ClipSearchQuery(tokens: baseTokens), filters: filters)
  }

  /// 把一个词解析成智能过滤器；不是智能令牌时返回 nil。
  static func smartFilter(for word: String) -> ClipSmartFilter? {
    let lower = word.lowercased()
    if lower.hasPrefix("/") { return slashFilter(String(lower.dropFirst())) }
    if lower.hasPrefix("app:") {
      let value = ClipSearchQuery.fold(unquote(String(word.dropFirst(4))))
      return value.isEmpty ? nil : .app(value)
    }
    if lower == "wide" { return .shape(.wide) }
    if lower == "tall" { return .shape(.tall) }
    return sizeFilter(lower)
  }

  /// 光标所在词（最后一个词）以 `/` 开头时，返回规范名以其为前缀的建议令牌。
  static func slashSuggestions(for raw: String) -> [String] {
    guard !raw.hasSuffix(" "), let last = raw.split(whereSeparator: \.isWhitespace).last,
          last.hasPrefix("/"), !last.dropFirst().contains("/")
    else { return [] }
    let prefix = last.dropFirst().lowercased()
    return canonicalSlashTokens.filter { prefix.isEmpty || $0.dropFirst().hasPrefix(prefix) }
  }

  /// 用建议令牌替换最后一个词，并补一个空格，方便继续输入。
  static func applying(suggestion: String, to raw: String) -> String {
    guard let range = raw.range(of: "\\S+$", options: .regularExpression) else { return suggestion + " " }
    return raw.replacingCharacters(in: range, with: suggestion) + " "
  }

  // ------------------------------------------------------------
  // 内部
  // ------------------------------------------------------------

  /// 按空白切词，双引号内的空白保留（app:"Google Chrome"）。引号本身保留给 unquote 去除。
  static func split(_ raw: String) -> [String] {
    var words: [String] = []
    var current = ""
    var inQuotes = false
    for character in raw {
      if character == "\"" {
        inQuotes.toggle()
        current.append(character)
      } else if character.isWhitespace && !inQuotes {
        if !current.isEmpty { words.append(current); current = "" }
      } else {
        current.append(character)
      }
    }
    if !current.isEmpty { words.append(current) }
    return words
  }

  /// 还没敲完的令牌（`/`、`/c`、`app:`）：既不过滤也不当全文，列表保持原样，等建议条或后续输入补全。
  private static func isIncomplete(_ word: String) -> Bool {
    if word.lowercased().hasPrefix("app:") { return unquote(String(word.dropFirst(4))).isEmpty }
    guard word.hasPrefix("/") else { return false }
    let body = word.dropFirst().lowercased()
    guard !body.contains("/") else { return false }
    return body.isEmpty || slashTable.contains { $0.names.contains { $0.hasPrefix(body) } }
  }

  private static func unquote(_ value: String) -> String {
    value.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespaces)
  }

  /// 精确别名优先；否则要求规范名唯一前缀命中（至少 2 个字符）。含第二个斜杠视为路径。
  private static func slashFilter(_ body: String) -> ClipSmartFilter? {
    guard !body.isEmpty, !body.contains("/") else { return nil }
    if let hit = slashTable.first(where: { $0.names.contains(body) }) { return hit.filter }
    guard body.count >= 2 else { return nil }
    let candidates = slashTable.filter { $0.names.contains { $0.hasPrefix(body) } }
    return candidates.count == 1 ? candidates[0].filter : nil
  }

  /// `>1000`、`<=500`、`>1000px`。
  private static func sizeFilter(_ lower: String) -> ClipSmartFilter? {
    let comparison: ClipSmartComparison
    var rest = Substring(lower)
    if rest.hasPrefix(">=") { comparison = .greaterOrEqual; rest = rest.dropFirst(2) }
    else if rest.hasPrefix("<=") { comparison = .lessOrEqual; rest = rest.dropFirst(2) }
    else if rest.hasPrefix(">") { comparison = .greater; rest = rest.dropFirst() }
    else if rest.hasPrefix("<") { comparison = .less; rest = rest.dropFirst() }
    else { return nil }
    if rest.hasSuffix("px") { rest = rest.dropLast(2) }
    guard let value = Int(rest), value >= 0 else { return nil }
    return .longSide(comparison, value)
  }
}
