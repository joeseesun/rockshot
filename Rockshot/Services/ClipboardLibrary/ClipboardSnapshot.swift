//
//  ClipboardSnapshot.swift
//  Rockshot
//
//  [INPUT]: AppKit 的 NSPasteboard / NSWorkspace；ImageIO；CryptoKit 的 SHA256
//  [OUTPUT]: ClipboardSnapshot（一次剪贴的全部表示与跨应用语义文本 contentHash）与 ClipboardSnapshotReader
//  [POS]: ClipboardLibrary 服务的读取层。ClipboardMonitor 在 changeCount 变化后调用 reader，
//         在同项已有压缩图或指向本机可读图片文件时跳过未压缩 TIFF 与 Finder 文件图标，对纯文本/富文本统一按语义纯文本计算 SHA-256，
//         再交给 ClipboardCapturePolicy 与 ClipLibraryStore。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// ============================================================
// MARK: - Snapshot
// ============================================================

/// 一种表示：pasteboard 类型标识 + 原始字节。
nonisolated struct ClipRepresentation: Equatable, Sendable {
  let type: String
  let data: Data
}

/// 一次剪贴的完整内容。`items` 对应 NSPasteboard 的多个 item（例如多选文件）。
struct ClipboardSnapshot {
  var items: [[ClipRepresentation]]
  var plainText: String?
  var fileURLs: [URL]
  var hasImageData: Bool
  var hasRichText: Bool
  var imageSize: CGSize?
  var sourceAppBundleID: String?
  var sourceAppName: String?

  var totalBytes: Int64 {
    Int64(items.reduce(0) { $0 + $1.reduce(0) { $0 + $1.data.count } })
  }

  private nonisolated static let hexDigits = Array("0123456789abcdef".utf8)

  nonisolated static func semanticTextHash(for plainText: String) -> String {
    var hasher = SHA256()
    hasher.update(data: Data("semantic-text:\n".utf8))
    hasher.update(data: Data(plainText.utf8))
    return hexEncode(hasher.finalize())
  }

  private nonisolated static func hexEncode(_ digest: SHA256.Digest) -> String {
    var out = [UInt8]()
    out.reserveCapacity(64)
    for byte in digest {
      out.append(hexDigits[Int(byte >> 4)])
      out.append(hexDigits[Int(byte & 0x0F)])
    }
    return String(decoding: out, as: UTF8.self)
  }

  /// 纯文本/富文本按语义纯文本做 SHA-256（不同 App 动态 HTML/RTF 元数据不再拆成多条重复记录）；图片与文件对有效表示求值。
  var contentHash: String {
    if fileURLs.isEmpty, !hasImageData, let plainText, !plainText.isEmpty {
      return Self.semanticTextHash(for: plainText)
    }
    var hasher = SHA256()
    for item in items {
      let hasPNG = item.contains { $0.type == NSPasteboard.PasteboardType.png.rawValue }
      for rep in item.sorted(by: { $0.type < $1.type }) where ClipboardSnapshotReader.hashRelevant(rep.type) {
        if hasPNG && rep.type == NSPasteboard.PasteboardType.tiff.rawValue { continue }
        hasher.update(data: Data(rep.type.utf8))
        hasher.update(data: rep.data)
      }
    }
    return Self.hexEncode(hasher.finalize())
  }
}

// ============================================================
// MARK: - Reader
// ============================================================

@MainActor
enum ClipboardSnapshotReader {
  /// 单个表示超过此大小就丢弃（但文字、文件 URL 永远保留）。
  static let maxRepresentationBytes = 32 * 1024 * 1024
  /// 一次剪贴的总上限；超出时只保留核心表示。
  static let maxSnapshotBytes = 64 * 1024 * 1024

  nonisolated static let imageTypes: Set<String> = [
    NSPasteboard.PasteboardType.png.rawValue,
    NSPasteboard.PasteboardType.tiff.rawValue,
    UTType.jpeg.identifier, UTType.heic.identifier, UTType.webP.identifier, UTType.gif.identifier,
  ]

  static let richTextTypes: Set<String> = [
    NSPasteboard.PasteboardType.rtf.rawValue,
    NSPasteboard.PasteboardType.rtfd.rawValue,
    NSPasteboard.PasteboardType.html.rawValue,
  ]

  /// 保留优先级最高的类型：超限时只剩它们。
  static let essentialTypes: Set<String> = [
    NSPasteboard.PasteboardType.string.rawValue,
    NSPasteboard.PasteboardType.fileURL.rawValue,
    NSPasteboard.PasteboardType.png.rawValue,
    NSPasteboard.PasteboardType.URL.rawValue,
  ]

  /// 已压缩图像表示：同 item 已含任意一种时，未压缩的 TIFF 纯属几十 MB 冗余副本，采集阶段直接略过。
  private static let compressedImageTypes: Set<String> = [
    NSPasteboard.PasteboardType.png.rawValue,
    UTType.jpeg.identifier, UTType.heic.identifier, UTType.webP.identifier, UTType.gif.identifier,
  ]

  /// 读不得的类型：文件承诺会阻塞读取方，动态类型无法回写，Finder 文件图标（icns）纯属冗余载荷。
  nonisolated static func isSkippable(_ type: String) -> Bool {
    type.hasPrefix("dyn.")
      || type.hasPrefix("com.apple.pasteboard.promised")
      || type == "com.apple.NSFilePromiseItemMetaData"
      || type == "NSPromiseContentsPboardType"
      || type == "com.apple.icns"
      || type == "com.apple.is-remote-clipboard"
      || type == "org.nspasteboard.RemoteClipboard"
  }

  /// 判断文件 URL 是否为本机可读的图片文件（跳过 `/Volumes/` 网络挂载以免离线 SMB 卡死主线程，
  /// 并排除其它 App 沙盒容器内读不到的临时路径）。
  private static func isReadableLocalImageFile(_ url: URL) -> Bool {
    let path = url.path
    guard !path.hasPrefix("/Volumes/"),
          UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else {
      return false
    }
    if path.contains("/Library/Containers/") && !path.contains("/Library/Containers/ai.qiaomu.rockshot/") {
      guard FileManager.default.isReadableFile(atPath: path),
            let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
      else { return false }
      return CGImageSourceGetCount(source) > 0
    }
    return FileManager.default.isReadableFile(atPath: path)
  }

  /// 不参与去重哈希的类型：来源标记每次都不同。
  static func hashRelevant(_ type: String) -> Bool {
    !type.hasPrefix("com.apple.") || type == NSPasteboard.PasteboardType.fileURL.rawValue
      || imageTypes.contains(type)
  }

  static func read(
    from pasteboard: NSPasteboard,
    sourceApp: NSRunningApplication?
  ) -> ClipboardSnapshot? {
    if let topTypes = pasteboard.types, AutomationClipboardWatcher.containsRemoteClipboard(topTypes) {
      return nil
    }
    guard let pasteboardItems = pasteboard.pasteboardItems, !pasteboardItems.isEmpty else { return nil }
    if pasteboardItems.contains(where: { AutomationClipboardWatcher.containsRemoteClipboard($0.types) }) {
      return nil
    }

    let fileURLs: [URL]
    if pasteboardItems.contains(where: { $0.types.contains(.fileURL) }) {
      fileURLs = (pasteboard.readObjects(
        forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]
      ) as? [URL]) ?? []
    } else {
      fileURLs = []
    }
    let hasReadableLocalImageFiles = !fileURLs.isEmpty
      && fileURLs.count <= 32
      && fileURLs.allSatisfy(isReadableLocalImageFile)
    let tiffRaw = NSPasteboard.PasteboardType.tiff.rawValue

    var items: [[ClipRepresentation]] = []
    var total = 0
    for pbItem in pasteboardItems {
      let rawTypes = Set(pbItem.types.map(\.rawValue))
      let hasCompressedImage = !rawTypes.isDisjoint(with: compressedImageTypes)
      var reps: [ClipRepresentation] = []
      for type in pbItem.types where !isSkippable(type.rawValue) {
        // 同条已有压缩图像（PNG/JPEG/HEIC/WebP/GIF），或已是可读本地图片文件（Finder 会塞 512×512 文件图标 TIFF）时跳过未压缩 TIFF。
        if type.rawValue == tiffRaw, hasCompressedImage || hasReadableLocalImageFiles {
          continue
        }
        let essential = essentialTypes.contains(type.rawValue)
        if !essential, total >= maxSnapshotBytes {
          continue
        }
        guard let data = pbItem.data(forType: type) else { continue }
        if !essential, data.count > maxRepresentationBytes { continue }
        reps.append(ClipRepresentation(type: type.rawValue, data: data))
        total += data.count
      }
      if !reps.isEmpty { items.append(reps) }
    }
    guard !items.isEmpty else { return nil }

    if total > maxSnapshotBytes {
      items = items.map { $0.filter { essentialTypes.contains($0.type) } }.filter { !$0.isEmpty }
      guard !items.isEmpty else { return nil }
    }

    let allTypes = Set(items.flatMap { $0.map(\.type) })
    let stringType = NSPasteboard.PasteboardType.string.rawValue
    let plainText = items.first?.first(where: { $0.type == stringType }).flatMap { String(data: $0.data, encoding: .utf8) }
      ?? (allTypes.contains(stringType) ? pasteboard.string(forType: .string) : nil)
    let hasImageData = !allTypes.isDisjoint(with: imageTypes)

    var imageSize: CGSize?
    if let firstFile = fileURLs.first,
       !firstFile.path.hasPrefix("/Volumes/"),
       UTType(filenameExtension: firstFile.pathExtension)?.conforms(to: .image) == true,
       let source = CGImageSourceCreateWithURL(firstFile as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
       let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
       let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
       let height = props[kCGImagePropertyPixelHeight] as? CGFloat {
      imageSize = CGSize(width: width, height: height)
    } else if hasImageData,
       let rep = items.first?.first(where: { imageTypes.contains($0.type) }) {
      if let source = CGImageSourceCreateWithData(rep.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
         let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
         let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
         let height = props[kCGImagePropertyPixelHeight] as? CGFloat {
        imageSize = CGSize(width: width, height: height)
      } else if let image = NSBitmapImageRep(data: rep.data) {
        imageSize = CGSize(width: image.pixelsWide, height: image.pixelsHigh)
      }
    }

    return ClipboardSnapshot(
      items: items,
      plainText: plainText,
      fileURLs: fileURLs,
      hasImageData: hasImageData,
      hasRichText: !allTypes.isDisjoint(with: richTextTypes),
      imageSize: imageSize,
      sourceAppBundleID: sourceApp?.bundleIdentifier,
      sourceAppName: sourceApp?.localizedName
    )
  }
}
