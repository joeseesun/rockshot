//
//  ClipPayloadStore.swift
//  Rockshot
//
//  [INPUT]: ClipboardSnapshot 的原始表示；ImageIO 生成缩略图与解码；ImageEncoderSupport 无损编码 PNG；RockshotPasteboardWrites 标记自写
//  [OUTPUT]: ClipPayloadStore（存盘、读回、图片表示文件清单 imageRepresentationURLs、微信朋友圈兼容且无重名冲突的图片物化
//            materializeShareableImageURL / materializeShareableImageURLs / materializeEditorImageURL、写回剪贴板、缩略图、
//            缺图自愈 ensureThumbnail、删除、占用统计）
//  [POS]: ClipboardLibrary 服务的磁盘层。数据库只存索引字段，原始字节都在这里。
//         ClipLibraryStore 入库/删除时调用它；ClipPasteService 复制时调用 write(to:)；
//         ClipThumbnailCache 发现缺缩略图时在后台调用 ensureThumbnail。
//         缩略图来源按 thumbnailCandidates 逐个试：图片文件 → 剪贴板图像表示（非 TIFF 优先、跨全部 item）。
//         原因：微信等 Qt 应用同时给临时文件 URL 和 TIFF，文件常读不出（他人容器的 App 数据保护、临时文件被清），
//         只试文件会让卡片永远没有预览。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import ImageIO
import UniformTypeIdentifiers
import os.log

private nonisolated let logger = Logger(subsystem: "Rockshot", category: "ClipPayloadStore")

/// 每条剪贴一个目录：
/// ```
/// ClipboardLibrary/<uuid>/manifest.json   [[{"type":…,"file":…}]]
/// ClipboardLibrary/<uuid>/0-0.bin …        各表示的原始字节
/// ClipboardLibrary/<uuid>/thumb.png | thumb.jpg   图片类的缩略图（含透明像素用 PNG）
/// ```
final class ClipPayloadStore: @unchecked Sendable {
  static let shared = ClipPayloadStore()

  nonisolated static let thumbnailMaxPixel = 480
  nonisolated static let shareableImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif"]
  private nonisolated static let materializedPrefix = "Rockshot_Clip_"

  private nonisolated struct ManifestEntry: Codable {
    let type: String
    let file: String
  }

  nonisolated let rootURL: URL
  private nonisolated var fileManager: FileManager { .default }

  init(rootURL: URL? = nil) {
    if let rootURL {
      self.rootURL = rootURL
    } else {
      let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
      self.rootURL = appSupport
        .appendingPathComponent("Rockshot", isDirectory: true)
        .appendingPathComponent("ClipboardLibrary", isDirectory: true)
    }
  }

  nonisolated func directory(for id: UUID) -> URL {
    rootURL.appendingPathComponent(id.uuidString, isDirectory: true)
  }

  nonisolated func thumbnailURL(for id: UUID) -> URL? {
    let dir = directory(for: id)
    let pngURL = dir.appendingPathComponent("thumb.png")
    if fileManager.fileExists(atPath: pngURL.path) { return pngURL }
    let jpgURL = dir.appendingPathComponent("thumb.jpg")
    return fileManager.fileExists(atPath: jpgURL.path) ? jpgURL : nil
  }

  // ============================================================
  // MARK: - Save
  // ============================================================

  @discardableResult
  func save(_ snapshot: ClipboardSnapshot, id: UUID) throws -> Int64 {
    let dir = directory(for: id)
    try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

    let pngType = NSPasteboard.PasteboardType.png.rawValue
    let tiffType = NSPasteboard.PasteboardType.tiff.rawValue
    var compactedItems: [[ClipRepresentation]] = []
    var manifest: [[ManifestEntry]] = []
    var persistedBytes: Int64 = 0
    for (itemIndex, item) in snapshot.items.enumerated() {
      let hasPNG = item.contains { $0.type == pngType }
      var entries: [ManifestEntry] = []
      var storedReps: [ClipRepresentation] = []
      var writtenIndex = 0
      for rep in item {
        if hasPNG && rep.type == tiffType { continue }
        var effectiveType = rep.type
        var effectiveData = rep.data
        // Compact standalone uncompressed TIFFs (>64 KB, e.g. WeChat/Qt) into lossless PNG on disk.
        if !hasPNG, rep.type == tiffType, rep.data.count > 65_536,
           let compactedPNG = Self.compactTIFFToLosslessPNG(rep.data),
           compactedPNG.count < rep.data.count {
          effectiveType = pngType
          effectiveData = compactedPNG
        }
        let name = "\(itemIndex)-\(writtenIndex).bin"
        writtenIndex += 1
        try effectiveData.write(to: dir.appendingPathComponent(name), options: .atomic)
        persistedBytes += Int64(effectiveData.count)
        entries.append(ManifestEntry(type: effectiveType, file: name))
        storedReps.append(ClipRepresentation(type: effectiveType, data: effectiveData))
      }
      manifest.append(entries)
      compactedItems.append(storedReps)
    }
    let manifestData = try JSONEncoder().encode(manifest)
    try manifestData.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
    persistedBytes += Int64(manifestData.count)

    writeThumbnail(fileURLs: snapshot.fileURLs, items: compactedItems, in: dir)
    if let thumbURL = thumbnailURL(for: id),
       let thumbSize = (try? thumbURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
      persistedBytes += Int64(thumbSize)
    }
    return persistedBytes
  }

  private nonisolated static func compactTIFFToLosslessPNG(_ tiffData: Data) -> Data? {
    autoreleasepool {
      guard let source = CGImageSourceCreateWithData(tiffData as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
      else { return nil }
      return ImageEncoderSupport.encodePNG(cgImage)
    }
  }

  // ============================================================
  // MARK: - Thumbnail
  // ============================================================

  /// 缩略图来源，按优先级：
  /// 1. 单个图片文件（避免把 Finder 写入剪贴板的 512×512 文件图标当成原图）；
  /// 2. 剪贴板图像表示，非 TIFF 在前（TIFF 常是冗余大副本），遍历全部 item。
  /// 前一个解不出缩略图时继续试下一个。
  nonisolated static func thumbnailCandidates(
    fileURLs: [URL],
    items: [[ClipRepresentation]]
  ) -> [() -> CGImageSource?] {
    var candidates: [() -> CGImageSource?] = []
    if let url = fileURLs.first, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
      candidates.append { CGImageSourceCreateWithURL(url as CFURL, nil) }
    }
    let tiff = NSPasteboard.PasteboardType.tiff.rawValue
    let reps = items.flatMap { $0 }.filter { ClipboardSnapshotReader.imageTypes.contains($0.type) && !$0.data.isEmpty }
    for rep in reps.filter({ $0.type != tiff }) + reps.filter({ $0.type == tiff }) {
      candidates.append { CGImageSourceCreateWithData(rep.data as CFData, nil) }
    }
    return candidates
  }

  /// 第一个能解出缩略图的来源给出的缩略图。
  nonisolated static func makeThumbnail(fileURLs: [URL], items: [[ClipRepresentation]]) -> CGImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixel,
    ]
    for candidate in thumbnailCandidates(fileURLs: fileURLs, items: items) {
      guard let source = candidate(),
            let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
      return thumb
    }
    return nil
  }

  /// 已存条目缺缩略图时，用磁盘上的表示补一张（旧版只试文件、失败即放弃留下的空卡片）。
  /// 读整条表示，调用方须在后台线程执行。返回缩略图 URL；仍做不出时返回 nil。
  @discardableResult
  nonisolated func ensureThumbnail(id: UUID, fileURLs: [URL]) -> URL? {
    if let existing = thumbnailURL(for: id) { return existing }
    let dir = directory(for: id)
    guard fileManager.fileExists(atPath: dir.path) else { return nil }
    writeThumbnail(fileURLs: fileURLs, items: load(id: id), in: dir)
    return thumbnailURL(for: id)
  }

  private nonisolated func writeThumbnail(fileURLs: [URL], items: [[ClipRepresentation]], in dir: URL) {
    guard let thumb = Self.makeThumbnail(fileURLs: fileURLs, items: items) else {
      logger.debug("No decodable thumbnail source in \(dir.lastPathComponent)")
      return
    }
    writeThumbnail(thumb, in: dir)
  }

  private nonisolated func writeThumbnail(_ thumb: CGImage, in dir: URL) {
    let hasTransparency = ImageEncoderSupport.hasTransparentPixels(thumb)
    let targetURL = dir.appendingPathComponent(hasTransparency ? "thumb.png" : "thumb.jpg")
    let staleURL = dir.appendingPathComponent(hasTransparency ? "thumb.jpg" : "thumb.png")
    if hasTransparency {
      guard let pngData = ImageEncoderSupport.encodePNG(thumb) else { return }
      do {
        try pngData.write(to: targetURL, options: .atomic)
      } catch {
        return
      }
    } else {
      guard let dest = CGImageDestinationCreateWithURL(targetURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        return
      }
      CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
      guard CGImageDestinationFinalize(dest) else { return }
    }
    try? fileManager.removeItem(at: staleURL)
  }

  // ============================================================
  // MARK: - Load
  // ============================================================

  /// 读回全部表示。目录缺失时返回空数组。
  nonisolated func load(id: UUID) -> [[ClipRepresentation]] {
    let dir = directory(for: id)
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
          let manifest = try? JSONDecoder().decode([[ManifestEntry]].self, from: data)
    else { return [] }
    return manifest.map { entries in
      entries.compactMap { entry in
        guard let bytes = try? Data(contentsOf: dir.appendingPathComponent(entry.file)) else { return nil }
        return ClipRepresentation(type: entry.type, data: bytes)
      }
    }
  }

  /// 图片类表示所在的文件，非 TIFF 排前（TIFF 体积大且常为冗余副本）。只读 manifest，不读图片字节。
  func imageRepresentationURLs(id: UUID) -> [URL] {
    let dir = directory(for: id)
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
          let manifest = try? JSONDecoder().decode([[ManifestEntry]].self, from: data)
    else { return [] }
    let tiff = NSPasteboard.PasteboardType.tiff.rawValue
    let images = manifest.flatMap { $0 }.filter { UTType($0.type)?.conforms(to: .image) == true }
    return (images.filter { $0.type != tiff } + images.filter { $0.type == tiff })
      .map { dir.appendingPathComponent($0.file) }
  }

  /// 第一张可解码的图片（预览、OCR 用）。若是图片文件剪贴，优先读取真实文件而非 Finder 图标。
  func loadImage(id: UUID, fallbackFileURL: URL? = nil) -> NSImage? {
    if let fallbackFileURL,
       UTType(filenameExtension: fallbackFileURL.pathExtension)?.conforms(to: .image) == true,
       let fileImage = NSImage(contentsOf: fallbackFileURL) {
      return fileImage
    }
    for item in load(id: id) {
      for rep in item where ClipboardSnapshotReader.imageTypes.contains(rep.type) {
        if let image = NSImage(data: rep.data) { return image }
      }
    }
    if let fallbackFileURL { return NSImage(contentsOf: fallbackFileURL) }
    return nil
  }

  /// 判断本地图片文件是否可直接对外分享/拖入沙盒应用（如微信 4.1 聊天与朋友圈）：
  /// 1. 本机可读；2. 不在外部应用沙盒容器 `~/Library/Containers/<foreign>/` 下；
  /// 3. 扩展名为通用 `png/jpg/jpeg/gif`；4. ImageIO 确认包含有效图像帧。
  nonisolated func isDirectlyShareableImageFile(_ url: URL) -> Bool {
    let standardizedPath = url.standardizedFileURL.path
    let ownRootPath = rootURL.standardizedFileURL.path
    let isOwnStorage = standardizedPath.hasPrefix(ownRootPath)
      || standardizedPath.contains("/Application Support/Rockshot/")
    guard !standardizedPath.contains("/Library/Containers/") || isOwnStorage else {
      return false
    }
    guard Self.shareableImageExtensions.contains(url.pathExtension.lowercased()),
          fileManager.isReadableFile(atPath: standardizedPath),
          let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          CGImageSourceGetCount(source) > 0
    else {
      return false
    }
    return true
  }

  /// 为剪贴图片物化无重名冲突且兼容微信朋友圈/沙盒外部应用的本地文件 URL。
  /// - 符合 `isDirectlyShareableImageFile` 的本地图片直接复用原路径；
  /// - 外部容器临时路径、纯内存剪贴位图或 WebP/HEIC/TIFF 格式自动在条目目录内物化为
  ///   `Rockshot_Clip_<yyyy-MM-dd_HH-mm-ss>_<shortID>.<png|jpg|gif>`（已有标准 PNG/JPEG/GIF 字节零重编码直写，其余转无损 PNG）。
  func materializeShareableImageURL(
    id: UUID,
    createdAt: Date = Date(),
    fallbackFileURL: URL? = nil
  ) -> URL? {
    if let fallbackFileURL, isDirectlyShareableImageFile(fallbackFileURL) {
      return fallbackFileURL
    }

    let dir = directory(for: id)
    let shortID = Self.shortClipID(id)
    if let existing = existingMaterializedImageURL(in: dir, stemSuffix: "_\(shortID)") {
      return existing
    }

    let stem = "\(Self.materializedPrefix)\(Self.formattedClipTimestamp(createdAt))_\(shortID)"
    let allReps = load(id: id).flatMap { $0 }.filter { !$0.data.isEmpty }
    return materializeSingleImage(
      in: dir,
      stem: stem,
      representations: allReps,
      fallbackFileURL: fallbackFileURL,
      id: id
    )
  }

  /// 批量解析图片类剪贴的全部可分享本地图片 URL（保序支持多图拖入微信九宫格与访达定位）。
  func materializeShareableImageURLs(
    id: UUID,
    createdAt: Date = Date(),
    fileURLs: [URL]
  ) -> [URL] {
    if fileURLs.count <= 1 {
      return materializeShareableImageURL(
        id: id,
        createdAt: createdAt,
        fallbackFileURL: fileURLs.first
      ).map { [$0] } ?? []
    }

    let dir = directory(for: id)
    let shortID = Self.shortClipID(id)
    let timestamp = Self.formattedClipTimestamp(createdAt)
    var storedItems: [[ClipRepresentation]]?
    var resolved: [URL] = []
    resolved.reserveCapacity(fileURLs.count)

    for (index, url) in fileURLs.enumerated() {
      if isDirectlyShareableImageFile(url) {
        resolved.append(url)
        continue
      }
      let indexedSuffix = "_\(shortID)_\(index + 1)"
      if let existing = existingMaterializedImageURL(in: dir, stemSuffix: indexedSuffix) {
        resolved.append(existing)
        continue
      }
      if storedItems == nil {
        storedItems = load(id: id)
      }
      let itemReps = (storedItems?.indices.contains(index) == true) ? storedItems![index] : []
      let stem = "\(Self.materializedPrefix)\(timestamp)\(indexedSuffix)"
      if let materialized = materializeSingleImage(
        in: dir,
        stem: stem,
        representations: itemReps,
        fallbackFileURL: url,
        id: nil
      ) {
        resolved.append(materialized)
      }
    }

    if !resolved.isEmpty {
      return resolved
    }
    return materializeShareableImageURL(
      id: id,
      createdAt: createdAt,
      fallbackFileURL: fileURLs.first
    ).map { [$0] } ?? []
  }

  /// 为剪贴图片物化可供标注编辑器打开的本地文件 URL（统一委托 `materializeShareableImageURL`）。
  func materializeEditorImageURL(id: UUID, fallbackFileURL: URL? = nil) -> URL? {
    materializeShareableImageURL(id: id, fallbackFileURL: fallbackFileURL)
  }

  // ------------------------------------------------------------
  // Materialization helpers
  // ------------------------------------------------------------

  private nonisolated static func shortClipID(_ id: UUID) -> String {
    String(id.uuidString.prefix(6)).lowercased()
  }

  private nonisolated static func formattedClipTimestamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
    return formatter.string(from: date)
  }

  private nonisolated static func hasDecodableImageData(_ data: Data) -> Bool {
    guard !data.isEmpty,
          let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return false }
    return CGImageSourceGetCount(source) > 0
  }

  private nonisolated static func decodeCGImage(from data: Data) -> CGImage? {
    guard !data.isEmpty,
          let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
  }

  private nonisolated static func decodeCGImage(at url: URL) -> CGImage? {
    guard FileManager.default.isReadableFile(atPath: url.path),
          let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
  }

  private nonisolated func existingMaterializedImageURL(in dir: URL, stemSuffix: String) -> URL? {
    guard let children = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
      return nil
    }
    guard let match = children.first(where: { url in
      let filename = url.lastPathComponent
      guard filename.hasPrefix(Self.materializedPrefix),
            Self.shareableImageExtensions.contains(url.pathExtension.lowercased())
      else { return false }
      let stem = url.deletingPathExtension().lastPathComponent
      return stem.hasSuffix(stemSuffix) && fileManager.isReadableFile(atPath: url.path)
    }) else {
      return nil
    }
    return dir.appendingPathComponent(match.lastPathComponent)
  }

  private func materializeSingleImage(
    in dir: URL,
    stem: String,
    representations: [ClipRepresentation],
    fallbackFileURL: URL?,
    id: UUID?
  ) -> URL? {
    // 1. When fallbackFileURL is a readable image on disk (e.g. foreign-container JPG/PNG/GIF or local WebP/HEIC/TIFF),
    //    prefer its full-resolution pixels over any Finder icon representation on the pasteboard.
    if let fallbackFileURL, fileManager.isReadableFile(atPath: fallbackFileURL.path) {
      let ext = fallbackFileURL.pathExtension.lowercased()
      if Self.shareableImageExtensions.contains(ext),
         let rawData = try? Data(contentsOf: fallbackFileURL),
         Self.hasDecodableImageData(rawData) {
        let normalizedExt = ext == "jpeg" ? "jpg" : ext
        return writeMaterializedBytes(rawData, in: dir, filename: "\(stem).\(normalizedExt)")
      }
      if UTType(filenameExtension: ext)?.conforms(to: .image) == true,
         let cgImage = Self.decodeCGImage(at: fallbackFileURL),
         let pngData = ImageEncoderSupport.encodePNG(cgImage) {
        return writeMaterializedBytes(pngData, in: dir, filename: "\(stem).png")
      }
    }

    // 2. Zero-reencode fast path from stored PNG / JPEG / GIF representations
    let pngType = NSPasteboard.PasteboardType.png.rawValue
    let jpegType = UTType.jpeg.identifier
    let gifType = UTType.gif.identifier
    if let pngRep = representations.first(where: { $0.type == pngType && Self.hasDecodableImageData($0.data) }) {
      return writeMaterializedBytes(pngRep.data, in: dir, filename: "\(stem).png")
    }
    if let jpegRep = representations.first(where: { $0.type == jpegType && Self.hasDecodableImageData($0.data) }) {
      return writeMaterializedBytes(jpegRep.data, in: dir, filename: "\(stem).jpg")
    }
    if let gifRep = representations.first(where: { $0.type == gifType && Self.hasDecodableImageData($0.data) }) {
      return writeMaterializedBytes(gifRep.data, in: dir, filename: "\(stem).gif")
    }

    // 3. Transcode stored WebP / HEIC / TIFF representations to lossless PNG
    var cgImage: CGImage?
    let tiffType = NSPasteboard.PasteboardType.tiff.rawValue
    let imageReps = representations.filter {
      ClipboardSnapshotReader.imageTypes.contains($0.type) || UTType($0.type)?.conforms(to: .image) == true
    }
    for rep in imageReps.filter({ $0.type != tiffType }) + imageReps.filter({ $0.type == tiffType }) {
      if let decoded = Self.decodeCGImage(from: rep.data) {
        cgImage = decoded
        break
      }
    }
    if cgImage == nil, let id,
       let nsImage = loadImage(id: id, fallbackFileURL: fallbackFileURL) {
      cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    guard let cgImage, let pngData = ImageEncoderSupport.encodePNG(cgImage) else {
      return nil
    }
    return writeMaterializedBytes(pngData, in: dir, filename: "\(stem).png")
  }

  private nonisolated func writeMaterializedBytes(_ data: Data, in dir: URL, filename: String) -> URL? {
    let targetURL = dir.appendingPathComponent(filename)
    do {
      try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
      try data.write(to: targetURL, options: .atomic)
      return targetURL
    } catch {
      return nil
    }
  }

  // ============================================================
  // MARK: - Pasteboard write
  // ============================================================

  /// 把保存的全部表示原样写回剪贴板，并登记为 Rockshot 自写，监听器会跳过它。
  @MainActor
  @discardableResult
  func write(id: UUID, to pasteboard: NSPasteboard = .general) -> Bool {
    let items = load(id: id)
    guard !items.isEmpty else { return false }
    pasteboard.clearContents()
    let pbItems: [NSPasteboardItem] = items.map { reps in
      let item = NSPasteboardItem()
      let hasPNG = reps.contains { $0.type == NSPasteboard.PasteboardType.png.rawValue }
      for rep in reps {
        if hasPNG && rep.type == NSPasteboard.PasteboardType.tiff.rawValue {
          continue
        }
        item.setData(rep.data, forType: NSPasteboard.PasteboardType(rep.type))
      }
      return item
    }
    let ok = pasteboard.writeObjects(pbItems)
    RockshotPasteboardWrites.record(pasteboard, skipClipboardLibrary: true)
    return ok
  }

  // ============================================================
  // MARK: - Delete & usage
  // ============================================================

  func delete(id: UUID) {
    try? fileManager.removeItem(at: directory(for: id))
  }

  func deleteAll() {
    try? fileManager.removeItem(at: rootURL)
  }

  /// 删除不在 `keep` 里的目录（数据库与磁盘对账）。
  func removeOrphans(keeping keep: Set<UUID>) {
    guard let children = try? fileManager.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil) else {
      return
    }
    for child in children {
      guard let id = UUID(uuidString: child.lastPathComponent), !keep.contains(id) else { continue }
      try? fileManager.removeItem(at: child)
      logger.debug("Removed orphan clip payload \(id.uuidString)")
    }
  }

  func diskUsageBytes() -> Int64 {
    guard let enumerator = fileManager.enumerator(
      at: rootURL,
      includingPropertiesForKeys: [.totalFileAllocatedSizeKey]
    ) else { return 0 }
    var total: Int64 = 0
    for case let url as URL in enumerator {
      let size = (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
      total += Int64(size)
    }
    return total
  }
}
