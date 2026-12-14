//
//  ClipRecord.swift
//  Rockshot
//
//  [INPUT]: GRDB 的 FetchableRecord / PersistableRecord
//  [OUTPUT]: ClipKind 枚举与 ClipRecord 持久化模型（含内存截断上限 inMemoryPlainTextMaxScalars 及 trimmedForInMemoryStore）
//  [POS]: ClipboardLibrary 服务的数据核心。ClipLibraryStore 读写它，
//         ClipPayloadStore 按 id 存放它的原始剪贴板表示，UI 只读它。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation
import GRDB

// ============================================================
// MARK: - Kind
// ============================================================

/// 一条剪贴内容的类别。分类面板、搜索 `type:` 和卡片图标都只认这一个枚举。
enum ClipKind: String, Codable, CaseIterable, Equatable {
  case text
  case richText
  case link
  case code
  case color
  case image
  case file

  var systemIconName: String {
    switch self {
    case .text: return "text.alignleft"
    case .richText: return "doc.richtext"
    case .link: return "link"
    case .code: return "chevron.left.forwardslash.chevron.right"
    case .color: return "paintpalette"
    case .image: return "photo"
    case .file: return "doc"
    }
  }

  /// `type:` 搜索接受的别名。第一个是规范名。
  var searchAliases: [String] {
    switch self {
    case .text: return ["text", "txt"]
    case .richText: return ["rich", "richtext", "rtf", "html"]
    case .link: return ["link", "url"]
    case .code: return ["code"]
    case .color: return ["color", "colour"]
    case .image: return ["image", "img", "png", "jpg", "jpeg"]
    case .file: return ["file", "pdf", "doc"]
    }
  }
}

// ============================================================
// MARK: - Record
// ============================================================

/// 剪贴板历史中的一条记录。
/// 原始数据不进数据库：它们按表示类型存放在 `ClipPayloadStore` 的目录里，
/// 数据库只存检索和展示需要的字段。
struct ClipRecord: Identifiable, Codable, Equatable, FetchableRecord, PersistableRecord {
  let id: UUID
  var kind: ClipKind
  /// 卡片上展示的单行摘要（已截断）。
  var title: String
  /// 完整纯文本。图片和文件为 nil；图片的识别文字放在 `ocrText`。
  var plainText: String?
  /// 识别出的图片文字，供搜索使用。
  var ocrText: String?
  /// 全部表示的 SHA-256，用于去重。
  var contentHash: String
  var sourceAppBundleID: String?
  var sourceAppName: String?
  var createdAt: Date
  var lastUsedAt: Date
  var useCount: Int
  var isFavorite: Bool
  /// 规范化标签，存为 `,design,code,`，便于 LIKE 精确匹配。
  var tagsStorage: String
  var byteSize: Int64
  var imageWidth: Int?
  var imageHeight: Int?
  /// 文件类剪贴的原始路径（换行分隔）。
  var filePaths: String?

  static let databaseTableName = "clipRecord"
  nonisolated static let inMemoryPlainTextMaxScalars = 4_096

  /// 返回内存镜像使用的轻量副本：超长正文（例如 3MB Base64/日志）截断至前 4096 个标量，
  /// 完整文本保留在 SQLite 中，通过 `ClipLibraryStore.fullPlainText(for:)` 按需读取。
  nonisolated func trimmedForInMemoryStore() -> ClipRecord {
    guard let plain = plainText,
          plain.unicodeScalars.count > Self.inMemoryPlainTextMaxScalars else {
      return self
    }
    var copy = self
    copy.plainText = String(plain.unicodeScalars.prefix(Self.inMemoryPlainTextMaxScalars))
    return copy
  }

  // ------------------------------------------------------------
  // 派生属性
  // ------------------------------------------------------------

  var tags: [String] {
    Self.decodeTags(tagsStorage)
  }

  static func decodeTags(_ storage: String) -> [String] {
    storage.split(separator: ",").map(String.init)
  }

  var fileURLs: [URL] {
    (filePaths ?? "")
      .split(separator: "\n")
      .map { URL(fileURLWithPath: String($0)) }
  }

  /// 搜索与预览使用的全部文字。
  var searchableText: String {
    [plainText, ocrText, filePaths].compactMap { $0 }.joined(separator: "\n")
  }

  static func encodeTags(_ tags: [String]) -> String {
    let normalized = tags
      .map(ClipTagNormalizer.normalize)
      .filter { !$0.isEmpty }
    let unique = NSOrderedSet(array: normalized).array as? [String] ?? normalized
    return unique.isEmpty ? "" : "," + unique.joined(separator: ",") + ","
  }
}

// ============================================================
// MARK: - Tag normalization
// ============================================================

nonisolated enum ClipTagNormalizer {
  /// 小写、去掉 `#` 和空白、逗号换成连字符。
  static func normalize(_ raw: String) -> String {
    raw
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
      .lowercased()
      .replacingOccurrences(of: ",", with: "-")
      .replacingOccurrences(of: " ", with: "-")
  }
}
