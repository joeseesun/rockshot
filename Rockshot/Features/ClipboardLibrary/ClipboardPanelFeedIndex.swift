//
//  ClipboardPanelFeedIndex.swift
//  Rockshot
//
//  [INPUT]: ClipFeedItem、ClipRecord、CaptureHistoryRecord、ClipFeedCategory、ClipSearchQuery、
//           ClipVisualStyle、ClipSmartIntentEngine、ClipColorParser、L10n.ClipboardLibrary
//  [OUTPUT]: ClipDisplayMeta（预计算单行标题、空白占位、钟点字符串、类型/图标、高危凭证标记与解析色值）、
//            ClipDaySection、ClipFacet、ClipFeedIndexedEntry、ClipFeedIndexCache（O(1) 增量索引复用、文件可用性短期缓存、原地元数据快路径）
//  [POS]: Features/ClipboardLibrary 的增量检索索引与渲染元数据预计算层，供 ClipboardPanelViewModel 与卡片/行视图调用。
//         将单条新增/收藏/计数变更从 O(N) 全量 ICU 变音折叠与同步磁盘 stat 降为 O(1) 增量更新，
//         并彻底消除滚动与方向键移动期间的 DateFormatter ICU 锁、正则凭证扫描、颜色解析与磁盘 stat。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Foundation
import SwiftUI

// ============================================================
// MARK: - Precomputed Display Metadata
// ============================================================

struct ClipDisplayMeta: Equatable {
  struct RGBAColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    var swiftUIColor: Color {
      Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    var pickerColor: ColorPickerColor {
      ColorPickerColor(
        red: UInt8(min(max((red * 255).rounded(), 0), 255)),
        green: UInt8(min(max((green * 255).rounded(), 0), 255)),
        blue: UInt8(min(max((blue * 255).rounded(), 0), 255))
      )
    }

    var rgbCaption: String {
      let c = pickerColor
      return "rgb(\(c.red), \(c.green), \(c.blue))"
    }
  }

  let singleLineTitle: String
  let cardTitle: String
  let isWhitespaceOnly: Bool
  let clockTimeText: String
  let isOlderThanOneMinuteAtIndex: Bool
  let typeTitle: String
  let iconName: String
  let badgeTint: Color
  let badgeNSTint: NSColor
  let isImage: Bool
  let isVideo: Bool
  let isVisualMedia: Bool
  let isMonospacedText: Bool
  let hasHighRiskSecret: Bool
  let staticMediaCaption: String
  let parsedColor: RGBAColor?

  static func build(for item: ClipFeedItem) -> ClipDisplayMeta {
    let isImg = ClipVisualStyle.isImage(item)
    let isVid = ClipVisualStyle.isVideo(item)
    let isMedia = isImg || isVid
    let typeLabel = ClipVisualStyle.typeTitle(for: item)
    let icon = ClipVisualStyle.icon(for: item)
    let tint = ClipVisualStyle.tint(for: item)
    let nsTint = NSColor(tint)
    let clock = ClipVisualStyle.clockTimeString(for: item.date)
    let olderThan1m = Date().timeIntervalSince(item.date) >= 60
    let secret = ClipSmartIntentEngine.hasHighRiskSecret(item)
    let staticCaption = isMedia ? ClipVisualStyle.imageCaption(of: item) : ""

    switch item {
    case .capture(let record, _, _, _):
      let title = record.fileName.isEmpty ? typeLabel : record.fileName
      return ClipDisplayMeta(
        singleLineTitle: title,
        cardTitle: title,
        isWhitespaceOnly: false,
        clockTimeText: clock,
        isOlderThanOneMinuteAtIndex: olderThan1m,
        typeTitle: typeLabel,
        iconName: icon,
        badgeTint: tint,
        badgeNSTint: nsTint,
        isImage: isImg,
        isVideo: isVid,
        isVisualMedia: isMedia,
        isMonospacedText: false,
        hasHighRiskSecret: false,
        staticMediaCaption: staticCaption,
        parsedColor: nil
      )

    case .clip(let record):
      if record.kind == .image || record.kind == .file {
        let title = record.title.isEmpty ? typeLabel : record.title
        return ClipDisplayMeta(
          singleLineTitle: title,
          cardTitle: title,
          isWhitespaceOnly: false,
          clockTimeText: clock,
          isOlderThanOneMinuteAtIndex: olderThan1m,
          typeTitle: typeLabel,
          iconName: icon,
          badgeTint: tint,
          badgeNSTint: nsTint,
          isImage: isImg,
          isVideo: isVid,
          isVisualMedia: isMedia,
          isMonospacedText: false,
          hasHighRiskSecret: false,
          staticMediaCaption: staticCaption,
          parsedColor: nil
        )
      }

      let rawTitle = record.title
      let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      let rawPlain = record.plainText ?? ""
      let trimmedPlain = rawPlain.trimmingCharacters(in: .whitespacesAndNewlines)

      if trimmedTitle.isEmpty && trimmedPlain.isEmpty {
        let placeholder = L10n.ClipboardLibrary.whitespacePlaceholder(rawPlain.count)
        return ClipDisplayMeta(
          singleLineTitle: placeholder,
          cardTitle: placeholder,
          isWhitespaceOnly: true,
          clockTimeText: clock,
          isOlderThanOneMinuteAtIndex: olderThan1m,
          typeTitle: typeLabel,
          iconName: icon,
          badgeTint: tint,
          badgeNSTint: nsTint,
          isImage: false,
          isVideo: false,
          isVisualMedia: false,
          isMonospacedText: false,
          hasHighRiskSecret: false,
          staticMediaCaption: "",
          parsedColor: nil
        )
      }

      let sourceForSingleLine = trimmedTitle.isEmpty ? String(trimmedPlain.prefix(ClipTitleBuilder.maxLength)) : rawTitle
      let singleLine = Self.collapseToSingleLine(sourceForSingleLine)
      let cardText: String
      switch record.kind {
      case .text, .richText:
        cardText = trimmedTitle.isEmpty ? String(trimmedPlain.prefix(ClipTitleBuilder.maxLength)) : trimmedTitle
      default:
        cardText = trimmedTitle.isEmpty ? String(trimmedPlain.prefix(ClipTitleBuilder.maxLength)) : rawTitle
      }

      var colorValue: RGBAColor?
      if record.kind == .color,
         let srgb = ClipColorParser.parse(cardText)?.usingColorSpace(.sRGB) {
        colorValue = RGBAColor(
          red: Double(srgb.redComponent),
          green: Double(srgb.greenComponent),
          blue: Double(srgb.blueComponent),
          alpha: Double(srgb.alphaComponent)
        )
      }

      return ClipDisplayMeta(
        singleLineTitle: singleLine,
        cardTitle: cardText,
        isWhitespaceOnly: false,
        clockTimeText: clock,
        isOlderThanOneMinuteAtIndex: olderThan1m,
        typeTitle: typeLabel,
        iconName: icon,
        badgeTint: tint,
        badgeNSTint: nsTint,
        isImage: false,
        isVideo: false,
        isVisualMedia: false,
        isMonospacedText: record.kind == .code || record.kind == .color,
        hasHighRiskSecret: secret,
        staticMediaCaption: "",
        parsedColor: colorValue
      )
    }
  }

  nonisolated static func collapseToSingleLine(_ text: String, maxChars: Int = 140) -> String {
    var out = ""
    out.reserveCapacity(min(text.utf8.count, maxChars * 3) + 8)
    var count = 0
    var lastWasTab = false
    var index = text.startIndex
    while index < text.endIndex {
      if count >= maxChars {
        out.append("…")
        break
      }
      let ch = text[index]
      if ch == "\r\n" || ch == "\n" || ch == "\r" {
        out.append(" ⏎ ")
        count += 3
        lastWasTab = false
      } else if ch == "\t" {
        if !lastWasTab {
          out.append(" ")
          count += 1
          lastWasTab = true
        }
      } else {
        out.append(ch)
        count += 1
        lastWasTab = false
      }
      index = text.index(after: index)
    }
    return out
  }
}

// ============================================================
// MARK: - Day Section & Facet Models
// ============================================================

struct ClipDaySection: Identifiable, Equatable {
  static let geometryAnchorStride = 8
  let id: Date
  let title: String
  let entries: [ClipFeedIndexedEntry]
  let totalEntriesHeight: CGFloat

  var items: [ClipFeedItem] { entries.map(\.item) }

  init(id: Date, title: String, entries: [ClipFeedIndexedEntry]) {
    self.id = id
    self.title = title
    var annotated = entries
    var runningY: CGFloat = 0
    let lastIndex = annotated.count - 1
    for idx in annotated.indices {
      let h: CGFloat = annotated[idx].displayMeta.isVisualMedia ? 44 : 36
      annotated[idx].isListGeometryAnchor = (idx == 0) || (idx % Self.geometryAnchorStride == 0) || (idx == lastIndex)
      annotated[idx].listYOffset = runningY
      runningY += h + (idx < lastIndex ? 2 : 0)
    }
    self.entries = annotated
    self.totalEntriesHeight = runningY
  }

  init(id: Date, title: String, items: [ClipFeedItem]) {
    self.init(id: id, title: title, entries: items.map(ClipFeedIndexedEntry.makeFallback(for:)))
  }

  static func == (lhs: ClipDaySection, rhs: ClipDaySection) -> Bool {
    lhs.id == rhs.id && lhs.title == rhs.title && lhs.entries == rhs.entries
  }

  private static let dayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
    return formatter
  }()

  static func dayTitle(_ day: Date, calendar: Calendar, now: Date) -> String {
    if calendar.isDate(day, inSameDayAs: now) { return L10n.ClipboardLibrary.today }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
      return L10n.ClipboardLibrary.yesterday
    }
    return dayFormatter.string(from: day)
  }

  static func group(
    _ entries: [ClipFeedIndexedEntry],
    calendar: Calendar = .current,
    now: Date = Date()
  ) -> [ClipDaySection] {
    var sections: [ClipDaySection] = []
    var bucket: [ClipFeedIndexedEntry] = []
    var bucketDay: Date?
    var bucketNextDay: Date?

    func flush() {
      guard let day = bucketDay, !bucket.isEmpty else { return }
      sections.append(ClipDaySection(id: day, title: dayTitle(day, calendar: calendar, now: now), entries: bucket))
    }

    for entry in entries {
      let itemDate = entry.item.date
      if let start = bucketDay, let end = bucketNextDay, itemDate >= start && itemDate < end {
        bucket.append(entry)
        continue
      }
      let day = calendar.startOfDay(for: itemDate)
      if day != bucketDay {
        flush()
        bucket = []
        bucketDay = day
        bucketNextDay = calendar.date(byAdding: .day, value: 1, to: day)
      }
      bucket.append(entry)
    }
    flush()
    return sections
  }

  static func frequentGroup(
    _ entries: [ClipFeedIndexedEntry],
    title: String
  ) -> [ClipDaySection] {
    guard !entries.isEmpty else { return [] }
    return [ClipDaySection(id: Date(timeIntervalSince1970: 0), title: title, entries: entries)]
  }
}

/// 侧栏标签或来源菜单的一项：值 + 命中数量。
struct ClipFacet: Identifiable, Equatable {
  let value: String
  let title: String
  let count: Int
  var id: String { value }
}

// ============================================================
// MARK: - Indexed Feed Entry & Cache
// ============================================================

struct ClipFeedIndexedEntry: Identifiable, Equatable {
  var item: ClipFeedItem
  let categories: Set<ClipFeedCategory>
  let typeNames: Set<String>
  let appKey: String?
  let foldedText: String
  var displayMeta: ClipDisplayMeta
  var isListGeometryAnchor = true
  var listYOffset: CGFloat = 0

  var id: UUID { item.id }

  static func makeFallback(for item: ClipFeedItem) -> ClipFeedIndexedEntry {
    ClipFeedIndexedEntry(
      item: item,
      categories: ClipFeedCategory.memberships(of: item),
      typeNames: item.typeNames,
      appKey: item.sourceAppBundleID ?? item.sourceAppName,
      foldedText: ClipSearchQuery.fold(item.searchableText),
      displayMeta: ClipDisplayMeta.build(for: item)
    )
  }
}

@MainActor
final class ClipFeedIndexCache {
  private struct EntrySignature: Equatable {
    let date: Date
    let isFavorite: Bool
    let useCount: Int
    let title: String
    let tagsStorage: String
    let plainTextLength: Int
    let ocrTextHash: Int
    let appKey: String?
    let fileSignature: String?
  }

  private struct CachedRecord {
    let signature: EntrySignature
    var entry: ClipFeedIndexedEntry
  }

  private struct AvailabilityStamp {
    let exists: Bool
    let checkedAtUptime: TimeInterval
  }

  /// 文件存在性缓存有效期（秒）；reconcileDeletedFiles 后台扫描真发现缺失并删除条目时才显式清空强制重验。
  private static let availabilityTTL: TimeInterval = 6.0

  private var cache: [UUID: CachedRecord] = [:]
  private var availabilityCache: [String: AvailabilityStamp] = [:]

  func invalidateFileAvailability() {
    availabilityCache.removeAll()
  }

  func updateItemMetadataOnly(_ item: ClipFeedItem) {
    if var hit = cache[item.id] {
      hit.entry.item = item
      cache[item.id] = hit
    }
  }

  func trimColdEntries(keeping liveIDs: Set<UUID>) {
    if cache.count > liveIDs.count + 64 {
      cache = cache.filter { liveIDs.contains($0.key) }
    }
  }

  func isAvailableClip(_ record: ClipRecord) -> Bool {
    guard record.kind == .file else { return true }
    guard let rawPaths = record.filePaths, !rawPaths.isEmpty else { return true }
    if rawPaths.contains("/Volumes/") { return true }

    let now = ProcessInfo.processInfo.systemUptime
    if let cached = availabilityCache[rawPaths], now - cached.checkedAtUptime < Self.availabilityTTL {
      return cached.exists
    }
    let exists = record.fileURLs.contains { FileManager.default.fileExists(atPath: $0.path) }
    availabilityCache[rawPaths] = AvailabilityStamp(exists: exists, checkedAtUptime: now)
    return exists
  }

  func isAvailableCapture(_ record: CaptureHistoryRecord) -> Bool {
    guard !record.isDeleted else { return false }
    let path = record.filePath
    if path.hasPrefix("/Volumes/") { return true }
    let now = ProcessInfo.processInfo.systemUptime
    if let cached = availabilityCache[path], now - cached.checkedAtUptime < Self.availabilityTTL {
      return cached.exists
    }
    let exists = record.fileExists
    availabilityCache[path] = AvailabilityStamp(exists: exists, checkedAtUptime: now)
    return exists
  }

  /// 判断是否只是非索引字段（如 useCount / lastUsedAt）的原地微改；若是则 O(N) 原地刷新 item，跳过重排、折叠与分组。
  func tryUpdateInPlaceIfOrderAndIndexUnchanged(
    current: inout [ClipFeedIndexedEntry],
    clips: [ClipRecord],
    captureRecords: [CaptureHistoryRecord],
    includeCaptures: Bool,
    texts: [UUID: String],
    favoriteCaptureIDs: Set<UUID>,
    captureTags: [UUID: String]
  ) -> Bool {
    guard !current.isEmpty else { return false }
    let expectedTotal = clips.count + (includeCaptures ? captureRecords.count : 0)
    guard expectedTotal == current.count else { return false }

    if !includeCaptures {
      for (index, record) in clips.enumerated() {
        let existing = current[index]
        guard existing.item.id == record.id else { return false }
        let item = ClipFeedItem.clip(record)
        let sig = signature(for: item)
        guard cache[record.id]?.signature == sig else { return false }
      }
      for (index, record) in clips.enumerated() {
        let updatedItem = ClipFeedItem.clip(record)
        current[index].item = updatedItem
        if var cached = cache[record.id] {
          cached.entry.item = updatedItem
          cache[record.id] = cached
        }
      }
      return true
    }

    var byID: [UUID: ClipFeedItem] = [:]
    byID.reserveCapacity(expectedTotal)
    for clip in clips {
      byID[clip.id] = .clip(clip)
    }
    for cap in captureRecords where !cap.isDeleted {
      byID[cap.id] = .capture(
        cap,
        recognizedText: texts[cap.id],
        isFavorite: favoriteCaptureIDs.contains(cap.id),
        tagsStorage: captureTags[cap.id] ?? ""
      )
    }
    guard byID.count == current.count else { return false }

    var prevDate = Date.distantFuture
    for existing in current {
      guard let fresh = byID[existing.item.id] else { return false }
      if fresh.date > prevDate { return false }
      prevDate = fresh.date
      let sig = signature(for: fresh)
      guard cache[fresh.id]?.signature == sig else { return false }
    }

    for i in current.indices {
      if let fresh = byID[current[i].item.id] {
        current[i].item = fresh
        if var cached = cache[fresh.id] {
          cached.entry.item = fresh
          cache[fresh.id] = cached
        }
      }
    }
    return true
  }

  func buildEntries(
    clips: [ClipRecord],
    captureRecords: [CaptureHistoryRecord],
    includeCaptures: Bool,
    texts: [UUID: String],
    favoriteCaptureIDs: Set<UUID>,
    captureTags: [UUID: String]
  ) -> [ClipFeedIndexedEntry] {
    var items: [ClipFeedItem] = []
    items.reserveCapacity(clips.count + (includeCaptures ? captureRecords.count : 0))

    for record in clips where isAvailableClip(record) {
      items.append(.clip(record))
    }
    if includeCaptures {
      for record in captureRecords where isAvailableCapture(record) {
        items.append(.capture(
          record,
          recognizedText: texts[record.id],
          isFavorite: favoriteCaptureIDs.contains(record.id),
          tagsStorage: captureTags[record.id] ?? ""
        ))
      }
    }

    var isMonotonic = true
    if items.count > 1 {
      for i in 1..<items.count where items[i].date > items[i - 1].date {
        isMonotonic = false
        break
      }
    }
    if !isMonotonic {
      items.sort { $0.date > $1.date }
    }

    var liveIDs = Set<UUID>()
    liveIDs.reserveCapacity(items.count)
    let built: [ClipFeedIndexedEntry] = items.map { item in
      liveIDs.insert(item.id)
      let sig = signature(for: item)
      if var hit = cache[item.id], hit.signature == sig {
        hit.entry.item = item
        cache[item.id] = hit
        return hit.entry
      }
      let fresh = ClipFeedIndexedEntry(
        item: item,
        categories: ClipFeedCategory.memberships(of: item),
        typeNames: item.typeNames,
        appKey: item.sourceAppBundleID ?? item.sourceAppName,
        foldedText: ClipSearchQuery.fold(item.searchableText),
        displayMeta: ClipDisplayMeta.build(for: item)
      )
      cache[item.id] = CachedRecord(signature: sig, entry: fresh)
      return fresh
    }

    trimColdEntries(keeping: liveIDs)
    return built
  }

  private func signature(for item: ClipFeedItem) -> EntrySignature {
    switch item {
    case .clip(let r):
      return EntrySignature(
        date: r.createdAt,
        isFavorite: r.isFavorite,
        useCount: r.useCount,
        title: r.title,
        tagsStorage: r.tagsStorage,
        plainTextLength: r.plainText?.utf8.count ?? 0,
        ocrTextHash: r.ocrText?.hashValue ?? 0,
        appKey: r.sourceAppBundleID ?? r.sourceAppName,
        fileSignature: r.filePaths
      )
    case .capture(let r, let text, let fav, let tagsStorage):
      return EntrySignature(
        date: r.capturedAt,
        isFavorite: fav,
        useCount: 0,
        title: r.fileName,
        tagsStorage: tagsStorage,
        plainTextLength: 0,
        ocrTextHash: text?.hashValue ?? 0,
        appKey: item.sourceAppBundleID,
        fileSignature: r.filePath
      )
    }
  }
}
