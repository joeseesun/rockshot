/**
 * [INPUT]: 依赖 AppKit（NSPasteboard / NSImage / NSWorkspace）、AVFoundation（视频首帧缩略图）、ImageIO（大图降采样与无损 PNG 转码）、
 *          UniformTypeIdentifiers、ImageEncoderSupport、QuickAccessPinShelfModels 与 L10n.SuperPin。
 * [OUTPUT]: 提供 DropShelfIngestor（剪贴板/拖放载荷判定、本地文件零拷贝入架、异源沙盒容器隔离复制、网页位图与纯文本物化、
 *           Stack 合并拆分目录生命周期隔离、一键 ZIP 打包与 WebP/HEIC/TIFF 转 PNG）。
 * [POS]: Features/QuickAccess/Services 的中转架边界解析与文件服务层。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class DropShelfIngestor {
  static let webpPasteboardType = NSPasteboard.PasteboardType("org.webmproject.webp")
  static let publicWebpPasteboardType = NSPasteboard.PasteboardType("public.webp")
  static let jpegPasteboardType = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
  static let gifPasteboardType = NSPasteboard.PasteboardType(UTType.gif.identifier)
  static let heicPasteboardType = NSPasteboard.PasteboardType(UTType.heic.identifier)

  static let registeredDraggedTypes: [NSPasteboard.PasteboardType] = [
    .fileURL, .png, .tiff, .URL, .string, jpegPasteboardType, webpPasteboardType,
  ]
  private static let supportedImagePasteboardTypes: [NSPasteboard.PasteboardType] = [
    .png, jpegPasteboardType, gifPasteboardType, webpPasteboardType, publicWebpPasteboardType, heicPasteboardType, .tiff,
  ]

  let rootDirectory: URL

  init(rootURL: URL? = nil) {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    self.rootDirectory = rootURL ?? base.appendingPathComponent("Rockshot/DropShelf", isDirectory: true)
  }

  static func canAccept(pasteboard: NSPasteboard) -> Bool {
    guard let types = pasteboard.types,
          !types.isEmpty,
          !AutomationClipboardWatcher.containsRemoteClipboard(types) else {
      return false
    }
    let typeSet = Set(types)
    if typeSet.contains(.fileURL) || typeSet.contains(.URL) || typeSet.contains(.string) {
      return true
    }
    if !typeSet.isDisjoint(with: Set(supportedImagePasteboardTypes)) {
      return true
    }
    return types.contains { UTType($0.rawValue)?.conforms(to: .image) == true }
  }

  func cleanupOrphanedDirectories(keeping activeDirectories: Set<URL>) {
    let fm = FileManager.default
    guard fm.fileExists(atPath: rootDirectory.path),
          let children = try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else { return }
    let keptPaths = Set(activeDirectories.map { $0.standardizedFileURL.path })
    for child in children where !keptPaths.contains(child.standardizedFileURL.path) { try? fm.removeItem(at: child) }
  }

  func removeMaterializedDirectory(_ directory: URL?) {
    guard let directory, directory.standardizedFileURL.path.hasPrefix(rootDirectory.standardizedFileURL.path + "/") else { return }
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Pasteboard / File / Text 入架

  func ingest(from pasteboard: NSPasteboard, groupAsStack: Bool = false, isLocked: Bool) -> [QuickAccessPinShelfItem] {
    let rawFileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let validFileURLs = Self.sortFileURLsLikeFinder(deduplicatedExistingURLs(rawFileURLs))
    if !validFileURLs.isEmpty { return ingestFileURLs(validFileURLs, groupAsStack: groupAsStack, isLocked: isLocked) }
    if let imageItem = ingestRawImageFromPasteboard(pasteboard, isLocked: isLocked) { return [imageItem] }
    let textCandidate = pasteboard.string(forType: .string)
      ?? (pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?.first?.absoluteString
    if let text = textCandidate, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return ingestText(text, suggestedTitle: nil, isLocked: isLocked)
    }
    return []
  }

  func ingestFileURLs(_ urls: [URL], groupAsStack: Bool = false, isLocked: Bool) -> [QuickAccessPinShelfItem] {
    let validURLs = deduplicatedExistingURLs(urls)
    guard !validURLs.isEmpty else { return [] }
    let useStack = groupAsStack && validURLs.count > 1
    var sharedDir: URL?
    var entries: [(url: URL, ownedDir: URL?)] = []
    for url in validURLs {
      if isForeignContainerURL(url) {
        let dir = useStack ? (sharedDir ?? makeBatchDirectory()) : makeBatchDirectory()
        if useStack { sharedDir = dir }
        if let copied = materializeForeignFile(url, into: dir) {
          entries.append((copied, dir))
        } else if !useStack {
          removeMaterializedDirectory(dir)
        }
      } else {
        entries.append((url, nil))
      }
    }
    guard !entries.isEmpty else { removeMaterializedDirectory(sharedDir); return [] }
    if useStack {
      return [makeStashedItem(urls: entries.map(\.url), ownsMaterializedDirectory: sharedDir, isLocked: isLocked)]
    }
    return entries.map { makeStashedItem(urls: [$0.url], ownsMaterializedDirectory: $0.ownedDir, isLocked: isLocked) }
  }

  func ingestText(_ text: String, suggestedTitle: String? = nil, isLocked: Bool) -> [QuickAccessPinShelfItem] {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    let dir = makeBatchDirectory()
    let fileURL = dir.appendingPathComponent("Rockshot_Snippet_\(timestampString()).txt")
    guard (try? Data(text.utf8).write(to: fileURL, options: .atomic)) != nil else {
      removeMaterializedDirectory(dir)
      return []
    }
    var item = makeStashedItem(urls: [fileURL], ownsMaterializedDirectory: dir, isLocked: isLocked)
    if let trimmed = suggestedTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
      item.title = String(trimmed.prefix(48))
    }
    return [item]
  }

  // MARK: - Stack 生命周期构建 + ZIP + PNG 转码

  func makeMergedStackItem(urls: [URL], isLocked: Bool) -> QuickAccessPinShelfItem? {
    let valid = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard valid.count >= 2 else { return nil }
    var stackDir: URL?
    let resolved: [URL] = valid.map { url in
      guard isInsideRootDirectory(url) else { return url }
      let dir = stackDir ?? makeBatchDirectory()
      stackDir = dir
      let dest = uniqueFileURL(in: dir, preferredName: url.lastPathComponent)
      return (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : url
    }
    return makeStashedItem(urls: resolved, ownsMaterializedDirectory: stackDir, isLocked: isLocked)
  }

  func makeSplitSingleItem(url: URL, isLocked: Bool) -> QuickAccessPinShelfItem {
    if isInsideRootDirectory(url) {
      let dir = makeBatchDirectory()
      let dest = uniqueFileURL(in: dir, preferredName: url.lastPathComponent)
      if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
        return makeStashedItem(urls: [dest], ownsMaterializedDirectory: dir, isLocked: isLocked)
      }
      removeMaterializedDirectory(dir)
    }
    return makeStashedItem(urls: [url], ownsMaterializedDirectory: nil, isLocked: isLocked)
  }

  func createZipItem(from urls: [URL], isLocked: Bool) -> QuickAccessPinShelfItem? {
    let validURLs = deduplicatedExistingURLs(urls)
    guard !validURLs.isEmpty else { return nil }
    let outDir = makeBatchDirectory()
    let zipURL = outDir.appendingPathComponent("Rockshot_Archive_\(timestampString()).zip")
    guard Self.archiveURLsToZip(validURLs, destinationZip: zipURL) else {
      removeMaterializedDirectory(outDir)
      return nil
    }
    return makeStashedItem(urls: [zipURL], ownsMaterializedDirectory: outDir, isLocked: isLocked)
  }

  func createZipItemAsync(from urls: [URL], isLocked: Bool) async -> QuickAccessPinShelfItem? {
    let validURLs = deduplicatedExistingURLs(urls)
    guard !validURLs.isEmpty else { return nil }
    let outDir = makeBatchDirectory()
    let zipURL = outDir.appendingPathComponent("Rockshot_Archive_\(timestampString()).zip")
    let succeeded = await Task.detached(priority: .userInitiated) {
      Self.archiveURLsToZip(validURLs, destinationZip: zipURL)
    }.value
    guard succeeded else {
      removeMaterializedDirectory(outDir)
      return nil
    }
    return makeStashedItem(urls: [zipURL], ownsMaterializedDirectory: outDir, isLocked: isLocked)
  }

  nonisolated private static func archiveURLsToZip(_ validURLs: [URL], destinationZip: URL) -> Bool {
    let fm = FileManager.default
    var isSingleDir: ObjCBool = false
    if validURLs.count == 1, fm.fileExists(atPath: validURLs[0].path, isDirectory: &isSingleDir), isSingleDir.boolValue {
      return runDittoArchive(source: validURLs[0], destinationZip: destinationZip, keepParent: true)
    }

    let stageDir = fm.temporaryDirectory.appendingPathComponent("RockshotZipStage-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: stageDir) }
    guard (try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)) != nil else {
      return false
    }
    for src in validURLs {
      let staged = uniqueFileURL(in: stageDir, preferredName: src.lastPathComponent)
      var isDir: ObjCBool = false
      _ = fm.fileExists(atPath: src.path, isDirectory: &isDir)
      if !isDir.boolValue, (try? fm.linkItem(at: src, to: staged)) != nil { continue }
      guard (try? fm.copyItem(at: src, to: staged)) != nil else { return false }
    }
    return runDittoArchive(source: stageDir, destinationZip: destinationZip, keepParent: false)
  }

  func convertImageToPNGItem(from url: URL, isLocked: Bool) -> QuickAccessPinShelfItem? {
    let outDir = makeBatchDirectory()
    let rawBase = url.deletingPathExtension().lastPathComponent
    let baseName = sanitizeFileName(rawBase.isEmpty ? "Rockshot_Converted" : rawBase)
    let outURL = Self.uniqueFileURL(in: outDir, preferredName: "\(baseName).png")
    guard Self.transcodeImageToPNG(from: url, to: outURL) else {
      removeMaterializedDirectory(outDir)
      return nil
    }
    return makeStashedItem(urls: [outURL], ownsMaterializedDirectory: outDir, isLocked: isLocked)
  }

  func convertImageToPNGItemAsync(from url: URL, isLocked: Bool) async -> QuickAccessPinShelfItem? {
    let outDir = makeBatchDirectory()
    let rawBase = url.deletingPathExtension().lastPathComponent
    let baseName = sanitizeFileName(rawBase.isEmpty ? "Rockshot_Converted" : rawBase)
    let outURL = Self.uniqueFileURL(in: outDir, preferredName: "\(baseName).png")
    let succeeded = await Task.detached(priority: .userInitiated) {
      Self.transcodeImageToPNG(from: url, to: outURL)
    }.value
    guard succeeded else {
      removeMaterializedDirectory(outDir)
      return nil
    }
    return makeStashedItem(urls: [outURL], ownsMaterializedDirectory: outDir, isLocked: isLocked)
  }

  nonisolated private static func transcodeImageToPNG(from url: URL, to outURL: URL) -> Bool {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
          let pngData = ImageEncoderSupport.encodePNG(cgImage) else { return false }
    return (try? pngData.write(to: outURL, options: .atomic)) != nil
  }

  // MARK: - 缩略图与元数据构建

  func makeStashedItem(urls: [URL], ownsMaterializedDirectory: URL?, isLocked: Bool) -> QuickAccessPinShelfItem {
    if urls.count > 1 {
      let totalBytes = urls.reduce(Int64(0)) { $0 + Self.fileByteSize(of: $1) }
      let sizeText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
      let firstVisual = urls.lazy.map(Self.singlePreview(for:)).first(where: \.isVisualPreview)
      return QuickAccessPinShelfItem(
        payload: .stashedFiles(urls: urls, ownsMaterializedDirectory: ownsMaterializedDirectory),
        title: L10n.SuperPin.shelfStackTitle(urls.count, urls[0].lastPathComponent),
        subtitle: sizeText,
        thumbnail: firstVisual?.thumbnail ?? Self.singlePreview(for: urls[0]).thumbnail,
        isVisualPreview: firstVisual != nil,
        isLocked: isLocked
      )
    }
    let preview = Self.singlePreview(for: urls[0])
    return QuickAccessPinShelfItem(
      payload: .stashedFiles(urls: [urls[0]], ownsMaterializedDirectory: ownsMaterializedDirectory),
      title: urls[0].lastPathComponent,
      subtitle: preview.subtitle,
      thumbnail: preview.thumbnail,
      isVisualPreview: preview.isVisualPreview,
      isLocked: isLocked
    )
  }

  private static func singlePreview(for url: URL) -> (thumbnail: NSImage, subtitle: String, isVisualPreview: Bool) {
    let ext = url.pathExtension.lowercased()
    if url.path.hasPrefix("/Volumes/") {
      return (finderIcon(for: url), ext.uppercased(), false)
    }
    if QuickAccessPinShelfItem.isImageURL(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
      let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
      let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
      let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 420,
      ]
      if let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
        let subtitle = (w > 0 && h > 0) ? "\(w)×\(h)" : ByteCountFormatter.string(fromByteCount: fileByteSize(of: url), countStyle: .file)
        return (NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height)), subtitle, true)
      }
    }
    if QuickAccessPinShelfItem.isVideoURL(url) {
      let asset = AVURLAsset(url: url)
      let seconds = CMTimeGetSeconds(asset.duration)
      let durationPart = (seconds.isFinite && seconds >= 0)
        ? String(format: "%02d:%02d", Int(seconds.rounded()) / 60, Int(seconds.rounded()) % 60)
        : ByteCountFormatter.string(fromByteCount: fileByteSize(of: url), countStyle: .file)
      let subtitle = ext.isEmpty ? durationPart : "\(durationPart) · \(ext.uppercased())"
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 420, height: 420)
      generator.requestedTimeToleranceBefore = .positiveInfinity
      generator.requestedTimeToleranceAfter = .positiveInfinity
      if let cgFrame = try? generator.copyCGImage(at: .zero, actualTime: nil) {
        return (NSImage(cgImage: cgFrame, size: NSSize(width: cgFrame.width, height: cgFrame.height)), subtitle, true)
      }
      return (finderIcon(for: url), subtitle, false)
    }
    var isDir: ObjCBool = false
    _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
    if isDir.boolValue { return (finderIcon(for: url), L10n.SuperPin.shelfFolderSubtitle, false) }
    let sizeText = ByteCountFormatter.string(fromByteCount: fileByteSize(of: url), countStyle: .file)
    return (finderIcon(for: url), ext.isEmpty ? sizeText : "\(ext.uppercased()) · \(sizeText)", false)
  }

  private static func finderIcon(for url: URL) -> NSImage {
    let raw = NSWorkspace.shared.icon(forFile: url.path)
    let icon = (raw.copy() as? NSImage) ?? raw
    icon.size = NSSize(width: 96, height: 96)
    return icon
  }

  private static func fileByteSize(of url: URL) -> Int64 {
    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
    return Int64(values?.fileSize ?? values?.totalFileAllocatedSize ?? 0)
  }

  private func ingestRawImageFromPasteboard(_ pasteboard: NSPasteboard, isLocked: Bool) -> QuickAccessPinShelfItem? {
    for (type, ext) in [(.png, "png"), (Self.jpegPasteboardType, "jpg"), (Self.gifPasteboardType, "gif")] {
      if let data = pasteboard.data(forType: type), !data.isEmpty {
        return writeMaterializedImageData(data, ext: ext, isLocked: isLocked)
      }
    }
    for type in [Self.webpPasteboardType, Self.publicWebpPasteboardType, Self.heicPasteboardType, .tiff] {
      if let raw = pasteboard.data(forType: type),
         let src = CGImageSourceCreateWithData(raw as CFData, nil),
         let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil),
         let pngData = ImageEncoderSupport.encodePNG(cgImage) {
        return writeMaterializedImageData(pngData, ext: "png", isLocked: isLocked)
      }
    }
    if let nsImage = NSImage(pasteboard: pasteboard),
       let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
       let pngData = ImageEncoderSupport.encodePNG(cgImage) {
      return writeMaterializedImageData(pngData, ext: "png", isLocked: isLocked)
    }
    return nil
  }

  private func writeMaterializedImageData(_ data: Data, ext: String, isLocked: Bool) -> QuickAccessPinShelfItem? {
    let dir = makeBatchDirectory()
    let fileURL = dir.appendingPathComponent("Rockshot_Drop_\(timestampString()).\(ext)")
    guard (try? data.write(to: fileURL, options: .atomic)) != nil else { removeMaterializedDirectory(dir); return nil }
    return makeStashedItem(urls: [fileURL], ownsMaterializedDirectory: dir, isLocked: isLocked)
  }

  private func materializeForeignFile(_ url: URL, into directory: URL) -> URL? {
    let ext = url.pathExtension.lowercased()
    if QuickAccessPinShelfItem.isImageURL(url), !["png", "jpg", "jpeg", "gif"].contains(ext),
       let src = CGImageSourceCreateWithURL(url as CFURL, nil),
       let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil),
       let pngData = ImageEncoderSupport.encodePNG(cgImage) {
      let base = sanitizeFileName(url.deletingPathExtension().lastPathComponent)
      let dest = uniqueFileURL(in: directory, preferredName: "\(base.isEmpty ? "Rockshot_Drop" : base).png")
      if (try? pngData.write(to: dest, options: .atomic)) != nil { return dest }
    }
    let dest = uniqueFileURL(in: directory, preferredName: sanitizeFileName(url.lastPathComponent))
    return (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : nil
  }

  private func isForeignContainerURL(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    return path.contains("/Library/Containers/")
      && !path.contains("/Library/Containers/ai.qiaomu.rockshot/")
      && !isInsideRootDirectory(url)
  }

  private func isInsideRootDirectory(_ url: URL) -> Bool {
    url.standardizedFileURL.path.hasPrefix(rootDirectory.standardizedFileURL.path + "/")
  }

  private func makeBatchDirectory() -> URL {
    let dir = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// 按 macOS Finder 标准自然排序（`localizedStandardCompare`，如 `2.png` 在 `10.png` 之前），
  /// 抵消 Finder 拖拽剪贴板按抓起位置/选择顺序乱序写入的问题。
  nonisolated static func sortFileURLsLikeFinder(_ urls: [URL]) -> [URL] {
    guard urls.count > 1 else { return urls }
    return urls.sorted { lhs, rhs in
      let nameOrder = lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent)
      if nameOrder != .orderedSame {
        return nameOrder == .orderedAscending
      }
      return lhs.standardizedFileURL.path.localizedStandardCompare(rhs.standardizedFileURL.path) == .orderedAscending
    }
  }

  private func deduplicatedExistingURLs(_ urls: [URL]) -> [URL] {
    var seen = Set<String>()
    return urls.filter {
      $0.isFileURL
        && ($0.path.hasPrefix("/Volumes/") || FileManager.default.fileExists(atPath: $0.path))
        && seen.insert($0.standardizedFileURL.path).inserted
    }
  }

  private func uniqueFileURL(in directory: URL, preferredName: String) -> URL {
    Self.uniqueFileURL(in: directory, preferredName: preferredName)
  }

  nonisolated private static func uniqueFileURL(in directory: URL, preferredName: String) -> URL {
    let clean = preferredName.isEmpty ? "File" : preferredName
    var candidate = directory.appendingPathComponent(clean)
    guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
    let ext = (clean as NSString).pathExtension
    let stem = (clean as NSString).deletingPathExtension
    var counter = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
      candidate = directory.appendingPathComponent(ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)")
      counter += 1
    }
    return candidate
  }

  private func sanitizeFileName(_ name: String) -> String {
    let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\\0")).joined(separator: "_")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? "File" : cleaned
  }

  private func timestampString() -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
    return formatter.string(from: Date())
  }

  nonisolated private static func runDittoArchive(source: URL, destinationZip: URL, keepParent: Bool) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    process.arguments = (keepParent ? ["-c", "-k", "--sequesterRsrc", "--keepParent"] : ["-c", "-k", "--sequesterRsrc"])
      + [source.path, destinationZip.path]
    // Discard output rather than attaching unread Pipes so >64KB of ditto stderr never deadlocks waitUntilExit().
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: destinationZip.path)
  }
}
