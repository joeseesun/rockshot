//
//  ClipFeedItem.swift
//  Rockshot
//
//  [INPUT]: ClipRecord（剪贴历史）、CaptureHistoryRecord（截图历史）、ClipFileFamily（文件细分）
//  [OUTPUT]: ClipFeedItem（统一条目，含截图收藏态）与 ClipFeedCategory（面板分类、分组、条目归属 memberships）
//  [POS]: “截图只是一种 Clip”的落点。两张表各自存储、各自保留策略，
//         在这里合并成一条按时间排序的流，供搜索和面板使用；截图同时归入图片或视频媒体分类。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

// ============================================================
// MARK: - Category
// ============================================================

/// 面板左侧的分类。`captures` 来自截图历史，其余来自剪贴历史。
/// 文件按 ClipFileFamily 细分；视频、音频归「媒体」，不再算进「文件」。
enum ClipFeedCategory: String, CaseIterable, Identifiable {
  case all
  case frequent
  case favorites
  case captures
  case text
  case link
  case code
  case color
  case image
  case video
  case audio
  case file
  case pdf
  case document
  case spreadsheet
  case presentation
  case webpage
  case archive

  var id: String { rawValue }

  /// 侧栏分组。组内顺序即 allCases 顺序。
  enum Group: CaseIterable {
    case library, content, media, files
  }

  var group: Group {
    switch self {
    case .all, .frequent, .favorites, .captures: return .library
    case .text, .link, .code, .color: return .content
    case .image, .video, .audio: return .media
    case .file, .pdf, .document, .spreadsheet, .presentation, .webpage, .archive: return .files
    }
  }

  /// 文件的子分类：侧栏缩进显示，数量为 0 时隐藏。
  var isFileSubcategory: Bool { group == .files && self != .file }

  var fileFamily: ClipFileFamily? {
    switch self {
    case .video: return .video
    case .audio: return .audio
    case .pdf: return .pdf
    case .document: return .document
    case .spreadsheet: return .spreadsheet
    case .presentation: return .presentation
    case .webpage: return .webpage
    case .archive: return .archive
    default: return nil
    }
  }

  var systemIconName: String {
    switch self {
    case .all: return "tray.full"
    case .frequent: return "flame"
    case .favorites: return "star"
    case .captures: return "camera.viewfinder"
    case .text: return ClipKind.text.systemIconName
    case .link: return ClipKind.link.systemIconName
    case .code: return ClipKind.code.systemIconName
    case .color: return ClipKind.color.systemIconName
    case .image: return ClipKind.image.systemIconName
    case .video: return "film"
    case .audio: return "waveform"
    case .file: return ClipKind.file.systemIconName
    case .pdf: return "doc.richtext"
    case .document: return "doc.text"
    case .spreadsheet: return "tablecells"
    case .presentation: return "rectangle.on.rectangle"
    case .webpage: return "globe"
    case .archive: return "archivebox"
    }
  }

  /// 条目所属的全部分类（含 all）。面板按条目缓存这个集合，计数与过滤只做集合查找。
  static func memberships(of item: ClipFeedItem) -> Set<ClipFeedCategory> {
    var result: Set<ClipFeedCategory> = [.all]
    if item.isFavorite { result.insert(.favorites) }
    switch item {
    case .capture(let r, _, _, _):
      result.insert(.captures)
      if r.captureType == .video {
        result.insert(.video)
      } else {
        result.insert(.image)
      }
    case .clip(let r):
      if r.useCount > 0 { result.insert(.frequent) }
      switch r.kind {
      case .text, .richText: result.insert(.text)
      case .link: result.insert(.link)
      case .code: result.insert(.code)
      case .color: result.insert(.color)
      case .image: result.insert(.image)
      case .file:
        let family = item.fileFamily ?? .other
        switch family {
        case .video: result.insert(.video)
        case .audio: result.insert(.audio)
        default:
          result.insert(.file)
          if let sub = allCases.first(where: { $0.isFileSubcategory && $0.fileFamily == family }) { result.insert(sub) }
        }
      }
    }
    return result
  }

  func contains(_ item: ClipFeedItem) -> Bool {
    Self.memberships(of: item).contains(self)
  }
}

// ============================================================
// MARK: - Item
// ============================================================

enum ClipFeedItem: Identifiable, Equatable {
  case clip(ClipRecord)
  /// 截图历史记录 + 已识别的文字（可能尚未识别）+ 是否已收藏 + 标签存储串。
  case capture(CaptureHistoryRecord, recognizedText: String?, isFavorite: Bool = false, tagsStorage: String = "")

  var id: UUID {
    switch self {
    case .clip(let r): return r.id
    case .capture(let r, _, _, _): return r.id
    }
  }

  var date: Date {
    switch self {
    case .clip(let r): return r.createdAt
    case .capture(let r, _, _, _): return r.capturedAt
    }
  }

  var isFavorite: Bool {
    switch self {
    case .clip(let r): return r.isFavorite
    case .capture(_, _, let isFavorite, _): return isFavorite
    }
  }

  var useCount: Int {
    if case .clip(let r) = self { return r.useCount }
    return 0
  }

  var lastUsedAt: Date {
    switch self {
    case .clip(let r): return r.lastUsedAt
    case .capture(let r, _, _, _): return r.capturedAt
    }
  }

  var tags: [String] {
    switch self {
    case .clip(let r): return r.tags
    case .capture(_, _, _, let tagsStorage): return ClipRecord.decodeTags(tagsStorage)
    }
  }

  var title: String {
    switch self {
    case .clip(let r): return r.title
    case .capture(let r, _, _, _): return r.fileName
    }
  }

  var sourceAppName: String? {
    switch self {
    case .clip(let r): return r.sourceAppName
    case .capture: return "Rockshot"
    }
  }

  var sourceAppBundleID: String? {
    switch self {
    case .clip(let r): return r.sourceAppBundleID
    case .capture: return Bundle.main.bundleIdentifier
    }
  }

  /// 文件类 Clip 的细分族；其他条目为 nil。
  var fileFamily: ClipFileFamily? {
    guard case .clip(let r) = self, r.kind == .file else { return nil }
    return ClipFileFamily.of(r.fileURLs)
  }

  /// `type:` 搜索使用的名字集合。
  var typeNames: Set<String> {
    switch self {
    case .clip(let r):
      var names = Set(r.kind.searchAliases)
      for url in r.fileURLs { names.insert(url.pathExtension.lowercased()) }
      if let family = fileFamily { names.formUnion(family.searchAliases) }
      return names
    case .capture(let r, _, _, _):
      var names: Set<String> = ["capture", "screenshot", r.captureType.rawValue]
      names.insert(URL(fileURLWithPath: r.filePath).pathExtension.lowercased())
      return names
    }
  }

  var searchableText: String {
    switch self {
    case .clip(let r): return [r.title, r.searchableText, r.sourceAppName ?? ""].joined(separator: "\n")
    case .capture(let r, let text, _, let tagsStorage):
      let tagText = ClipRecord.decodeTags(tagsStorage).joined(separator: " ")
      return [r.fileName, text ?? "", tagText].joined(separator: "\n")
    }
  }
}
