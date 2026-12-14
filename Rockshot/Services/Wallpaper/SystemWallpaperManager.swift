//
//  SystemWallpaperManager.swift
//  Rockshot
//
//  Service to load bundled default wallpapers and cache wallpaper previews
//

import AppKit
import Combine
import CryptoKit
import Foundation

class SystemWallpaperManager: ObservableObject {
  static let shared = SystemWallpaperManager()

  /// 哨兵 URL：代表「当前 macOS 桌面壁纸」，每次渲染按当前主屏壁纸实时解析。
  nonisolated static let currentDesktopWallpaperURL = URL(string: "rockshot-wallpaper://current-desktop")!

  @Published var defaultWallpapers: [WallpaperItem] = []
  @Published var customWallpapers: [WallpaperItem] = []
  @Published var isLoading = false
  @Published var accessDenied = false

  // MARK: - Thumbnail Cache (Performance Optimization)

  private let thumbnailCache = NSCache<NSURL, NSImage>()
  private let thumbnailSize: CGFloat = 96  // 48pt grid item @2x retina
  private var loadingURLs = Set<URL>()
  private var pendingThumbnailCompletions: [URL: [(NSImage?) -> Void]] = [:]
  private let cacheQueue = DispatchQueue(label: "wallpaper.thumbnail.cache", qos: .userInitiated)

  // MARK: - Preview Cache (Canvas Display Optimization)

  private let previewCache = NSCache<NSURL, NSImage>()

  /// Preview size from config (default 2048px for retina 1024pt)
  private var previewSize: CGFloat { WallpaperQualityConfig.maxResolution }

  private let bundledWallpaperSubdirectories = [
    "Wallpapers",
    "Resources/Wallpapers",
  ]
  private let customWallpaperBookmarkKey = PreferencesKeys.customWallpaperBookmarks
  private var customWallpaperBookmarkEntries: [CustomWallpaperBookmarkEntry] = []

  private let bundledDefaultWallpapers: [BundledWallpaperResource] = [
    BundledWallpaperResource(fileName: "default-abstract-blue.jpg", displayName: "Abstract Blue"),
    BundledWallpaperResource(fileName: "default-abstract-amber.jpg", displayName: "Abstract Amber"),
    BundledWallpaperResource(fileName: "default-abstract-cyan.jpg", displayName: "Abstract Cyan"),
    BundledWallpaperResource(fileName: "default-abstract-magenta.jpg", displayName: "Abstract Magenta"),
    BundledWallpaperResource(fileName: "default-abstract-violet.jpg", displayName: "Abstract Violet"),
    BundledWallpaperResource(fileName: "default-helios-dark.jpg", displayName: "Helios Dark"),
    BundledWallpaperResource(fileName: "default-macbook-pro-blue.jpg", displayName: "MacBook Pro Blue"),
    BundledWallpaperResource(fileName: "default-macbook-pro-m3.jpg", displayName: "MacBook Pro M3"),
    BundledWallpaperResource(fileName: "default-macintosh-dark.jpg", displayName: "Macintosh Dark"),
    BundledWallpaperResource(fileName: "default-macintosh-light.jpg", displayName: "Macintosh Light"),
    BundledWallpaperResource(fileName: "default-tahoe-dark.jpg", displayName: "Tahoe Dark"),
    BundledWallpaperResource(fileName: "default-tahoe-light.jpg", displayName: "Tahoe Light"),
  ]

  private struct BundledWallpaperResource {
    let fileName: String
    let displayName: String

    var resourceName: String {
      (fileName as NSString).deletingPathExtension
    }

    var fileExtension: String {
      (fileName as NSString).pathExtension
    }
  }

  private struct CustomWallpaperBookmarkEntry: Codable, Equatable {
    let bookmarkData: Data
  }

  struct WallpaperItem: Identifiable, Hashable {
    var id: URL { fullImageURL }
    let fullImageURL: URL
    let thumbnailURL: URL?
    let name: String

    func hash(into hasher: inout Hasher) {
      hasher.combine(fullImageURL)
    }

    static func == (lhs: WallpaperItem, rhs: WallpaperItem) -> Bool {
      lhs.fullImageURL == rhs.fullImageURL
    }
  }

  private init() {
    // Configure cache limits
    thumbnailCache.countLimit = 100
    thumbnailCache.totalCostLimit = 50 * 1024 * 1024  // 50MB max

    // Preview cache: fewer items but larger (2048px images ~4MB each)
    previewCache.countLimit = 20
    previewCache.totalCostLimit = 100 * 1024 * 1024  // 100MB max

    loadCustomWallpapers()
  }

  // MARK: - Current Desktop Wallpaper & Managed Storage

  /// 托管上传壁纸目录：`~/Library/Application Support/Rockshot/CustomWallpapers`
  var managedCustomWallpapersDirectory: URL {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
    return appSupport
      .appendingPathComponent("Rockshot", isDirectory: true)
      .appendingPathComponent("CustomWallpapers", isDirectory: true)
  }

  /// 将哨兵 URL 解析为实际可读的文件 URL（非哨兵原样返回）。
  func resolveDisplayURL(for url: URL) -> URL? {
    guard url == Self.currentDesktopWallpaperURL else { return url }
    return activeDesktopImageFileURL()
  }

  /// 获取当前主屏正在使用的桌面壁纸文件路径（跳过目录或不可读路径）。
  func activeDesktopImageFileURL() -> URL? {
    let screens = [NSScreen.main].compactMap { $0 } + NSScreen.screens
    for screen in screens {
      guard let url = NSWorkspace.shared.desktopImageURL(for: screen), url.isFileURL else { continue }
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
        return url
      }
    }
    return nil
  }

  // MARK: - Custom Wallpaper Persistence

  @discardableResult
  func addCustomWallpaper(_ url: URL) -> WallpaperItem? {
    let normalizedURL = url.standardizedFileURL

    if let existing = customWallpapers.first(where: { $0.fullImageURL.standardizedFileURL == normalizedURL }) {
      return existing
    }

    let didStartAccessing = url.startAccessingSecurityScopedResource()
    defer {
      if didStartAccessing {
        url.stopAccessingSecurityScopedResource()
      }
    }

    guard FileManager.default.fileExists(atPath: normalizedURL.path) else {
      return nil
    }

    // 拷贝到 App 托管目录，防止原文件被移动或删除后自定义壁纸失效。
    let targetURL = copyToManagedWallpapersDirectoryIfNeeded(from: normalizedURL) ?? normalizedURL
    if let existing = customWallpapers.first(where: { $0.fullImageURL.standardizedFileURL == targetURL.standardizedFileURL }) {
      return existing
    }

    do {
      let bookmarkData = try targetURL.bookmarkData(
        options: .withSecurityScope,
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      var isStale = false
      let scopedURL = (try? URL(
        resolvingBookmarkData: bookmarkData,
        options: [.withSecurityScope],
        relativeTo: nil,
        bookmarkDataIsStale: &isStale
      ).standardizedFileURL) ?? targetURL
      let item = WallpaperItem(
        fullImageURL: scopedURL,
        thumbnailURL: nil,
        name: wallpaperName(for: scopedURL)
      )

      customWallpaperBookmarkEntries.append(CustomWallpaperBookmarkEntry(bookmarkData: bookmarkData))
      customWallpapers.append(item)
      saveCustomWallpaperBookmarks()
      preloadThumbnails(for: [item])
      return item
    } catch {
      return nil
    }
  }

  /// 直接从剪贴板图片（或内存中的 NSImage）导入为托管自定义壁纸。
  @discardableResult
  func addCustomWallpaper(image: NSImage, preferredName: String = "Wallpaper") -> WallpaperItem? {
    guard let tiffData = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiffData) else { return nil }
    let hasAlpha = rep.hasAlpha
    let encoded: Data?
    let ext: String
    if hasAlpha {
      encoded = rep.representation(using: .png, properties: [:])
      ext = "png"
    } else {
      encoded = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
      ext = "jpg"
    }
    guard let data = encoded else { return nil }

    let dir = managedCustomWallpapersDirectory
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let digest = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
      let safeName = sanitizedWallpaperFileStem(preferredName)
      let fileURL = dir.appendingPathComponent("\(safeName)-\(digest).\(ext)")
      if !FileManager.default.fileExists(atPath: fileURL.path) {
        try data.write(to: fileURL, options: .atomic)
      }
      return addCustomWallpaper(fileURL)
    } catch {
      return nil
    }
  }

  /// 从系统剪贴板导入图片作为自定义壁纸（支持文件 URL 与位图图片）。
  @discardableResult
  func addCustomWallpaperFromPasteboard(_ pasteboard: NSPasteboard = .general) -> WallpaperItem? {
    if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
      for url in urls where isSupportedImageURL(url) {
        if let item = addCustomWallpaper(url) {
          return item
        }
      }
    }
    if let image = NSImage(pasteboard: pasteboard), image.size.width > 0, image.size.height > 0 {
      return addCustomWallpaper(image: image, preferredName: "Pasted")
    }
    return nil
  }

  private func copyToManagedWallpapersDirectoryIfNeeded(from sourceURL: URL) -> URL? {
    let dir = managedCustomWallpapersDirectory.standardizedFileURL
    if sourceURL.standardizedFileURL.path.hasPrefix(dir.path + "/") {
      return sourceURL.standardizedFileURL
    }
    guard let data = try? Data(contentsOf: sourceURL, options: .mappedIfSafe) else {
      return nil
    }
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let digest = SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
      let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
      let stem = sanitizedWallpaperFileStem(sourceURL.deletingPathExtension().lastPathComponent)
      let destination = dir.appendingPathComponent("\(stem)-\(digest).\(ext)")
      if !FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.copyItem(at: sourceURL, to: destination)
      }
      return destination.standardizedFileURL
    } catch {
      return nil
    }
  }

  private func sanitizedWallpaperFileStem(_ raw: String) -> String {
    let filtered = raw.unicodeScalars.map { scalar -> Character in
      CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" ? Character(scalar) : "-"
    }
    let trimmed = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
    return trimmed.isEmpty ? "wallpaper" : String(trimmed.prefix(36))
  }

  private func isSupportedImageURL(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    return ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "bmp", "avif"].contains(ext)
  }

  func removeCustomWallpaper(_ item: WallpaperItem) {
    guard let index = customWallpapers.firstIndex(of: item) else {
      return
    }

    let url = item.fullImageURL
    customWallpapers.remove(at: index)
    if customWallpaperBookmarkEntries.indices.contains(index) {
      customWallpaperBookmarkEntries.remove(at: index)
    }

    thumbnailCache.removeObject(forKey: url as NSURL)
    previewCache.removeObject(forKey: url as NSURL)
    let managedDirPath = managedCustomWallpapersDirectory.standardizedFileURL.path + "/"
    if url.standardizedFileURL.path.hasPrefix(managedDirPath) {
      try? FileManager.default.removeItem(at: url)
    }
    saveCustomWallpaperBookmarks()
  }

  private func loadCustomWallpapers() {
    guard let data = UserDefaults.standard.data(forKey: customWallpaperBookmarkKey),
          let decodedEntries = try? JSONDecoder().decode([CustomWallpaperBookmarkEntry].self, from: data) else {
      return
    }

    var resolvedEntries: [CustomWallpaperBookmarkEntry] = []
    var resolvedWallpapers: [WallpaperItem] = []
    var seenURLs = Set<URL>()

    for entry in decodedEntries {
      var isStale = false

      guard let resolvedURL = try? URL(
        resolvingBookmarkData: entry.bookmarkData,
        options: [.withSecurityScope],
        relativeTo: nil,
        bookmarkDataIsStale: &isStale
      ).standardizedFileURL else {
        continue
      }

      guard seenURLs.insert(resolvedURL).inserted else {
        continue
      }

      let fileExists = withSecurityScopedAccess(to: resolvedURL) {
        FileManager.default.fileExists(atPath: resolvedURL.path)
      }

      guard fileExists else {
        continue
      }

      var bookmarkEntry = entry
      if isStale,
         let refreshedBookmarkData = try? withSecurityScopedAccess(to: resolvedURL, {
           try resolvedURL.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
           )
         }) {
        bookmarkEntry = CustomWallpaperBookmarkEntry(bookmarkData: refreshedBookmarkData)
      }

      resolvedEntries.append(bookmarkEntry)
      resolvedWallpapers.append(
        WallpaperItem(
          fullImageURL: resolvedURL,
          thumbnailURL: nil,
          name: wallpaperName(for: resolvedURL)
        )
      )
    }

    customWallpaperBookmarkEntries = resolvedEntries
    customWallpapers = resolvedWallpapers

    if resolvedEntries != decodedEntries {
      saveCustomWallpaperBookmarks()
    }

    preloadThumbnails(for: resolvedWallpapers)
  }

  private func saveCustomWallpaperBookmarks() {
    guard !customWallpaperBookmarkEntries.isEmpty else {
      UserDefaults.standard.removeObject(forKey: customWallpaperBookmarkKey)
      return
    }

    if let data = try? JSONEncoder().encode(customWallpaperBookmarkEntries) {
      UserDefaults.standard.set(data, forKey: customWallpaperBookmarkKey)
    }
  }

  private func wallpaperName(for url: URL) -> String {
    url.deletingPathExtension().lastPathComponent
  }

  private func withSecurityScopedAccess<T>(to url: URL, _ operation: () throws -> T) rethrows -> T {
    let didStartAccessing = url.startAccessingSecurityScopedResource()
    defer {
      if didStartAccessing {
        url.stopAccessingSecurityScopedResource()
      }
    }
    return try operation()
  }

  // MARK: - Cached Thumbnail Access

  /// Get cached thumbnail or nil if not yet loaded
  func cachedThumbnail(for url: URL) -> NSImage? {
    thumbnailCache.object(forKey: url as NSURL)
  }

  /// Load and cache thumbnail with downsampling (async, non-blocking)
  func loadThumbnail(for item: WallpaperItem, completion: @escaping (NSImage?) -> Void) {
    let url = item.thumbnailURL ?? item.fullImageURL

    // Check cache first
    if let cached = thumbnailCache.object(forKey: url as NSURL) {
      completion(cached)
      return
    }

    // Prevent duplicate loads while preserving every caller's callback.
    var shouldStartLoad = false
    cacheQueue.sync {
      if loadingURLs.contains(url) {
        pendingThumbnailCompletions[url, default: []].append(completion)
      } else {
        loadingURLs.insert(url)
        pendingThumbnailCompletions[url] = [completion]
        shouldStartLoad = true
      }
    }

    guard shouldStartLoad else {
      return
    }

    // Load and downsample on background thread
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self else { return }

      let thumbnail = self.createDownsampledThumbnail(from: url)

      if let thumbnail = thumbnail {
        self.thumbnailCache.setObject(thumbnail, forKey: url as NSURL)
      }

      let completions: [(NSImage?) -> Void] = self.cacheQueue.sync {
        let completions = self.pendingThumbnailCompletions.removeValue(forKey: url) ?? []
        _ = self.loadingURLs.remove(url)
        return completions
      }

      DispatchQueue.main.async {
        completions.forEach { $0(thumbnail) }
      }
    }
  }

  /// Create downsampled thumbnail using ImageIO (memory efficient)
  private func createDownsampledThumbnail(from url: URL) -> NSImage? {
    createDownsampledImage(from: url, maxSize: thumbnailSize)
  }

  /// Create downsampled image using ImageIO (memory efficient)
  /// - Parameters:
  ///   - url: Source image URL
  ///   - maxSize: Maximum pixel dimension for the output
  private func createDownsampledImage(from url: URL, maxSize: CGFloat) -> NSImage? {
    let actualURL = resolveDisplayURL(for: url) ?? url
    return withSecurityScopedAccess(to: actualURL) {
      let options: [CFString: Any] = [
        kCGImageSourceShouldCache: false
      ]

      guard let imageSource = CGImageSourceCreateWithURL(actualURL as CFURL, options as CFDictionary) else {
        return nil
      }

      // Get source image dimensions to avoid requesting thumbnail larger than source
      // This prevents "kCGImageSourceThumbnailMaxPixelSize is larger than image-dimension" warnings
      var effectiveMaxSize = maxSize
      if let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
         let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
         let height = properties[kCGImagePropertyPixelHeight] as? CGFloat {
        let sourceMaxDimension = max(width, height)
        effectiveMaxSize = min(maxSize, sourceMaxDimension)
      }

      let downsampleOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: effectiveMaxSize
      ]

      guard let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, downsampleOptions as CFDictionary) else {
        return nil
      }

      return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
  }

  // MARK: - Preview Image Loading (Canvas Display)

  /// Load preview-sized image for canvas display (2048px max dimension)
  /// Uses ImageIO downsampling for memory efficiency (~4MB vs 50MB+ full-res)
  func loadPreviewImage(for url: URL, completion: @escaping (NSImage?) -> Void) {
    // Check cache first
    if let cached = previewCache.object(forKey: url as NSURL) {
      completion(cached)
      return
    }

    // Load and downsample on background thread
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self else { return }

      let preview = self.createDownsampledImage(from: url, maxSize: self.previewSize)

      if let preview = preview {
        self.previewCache.setObject(preview, forKey: url as NSURL)
      }

      DispatchQueue.main.async {
        completion(preview)
      }
    }
  }

  /// Preload visible thumbnails (call when view appears)
  func preloadThumbnails(for items: [WallpaperItem]) {
    for item in items.prefix(12) {  // Keep preloading lightweight while covering bundled defaults
      loadThumbnail(for: item) { _ in }
    }
  }

  @MainActor
  func loadDefaultWallpapers() async {
    guard !isLoading else { return }
    guard defaultWallpapers.isEmpty else { return }  // Only load once
    isLoading = true
    accessDenied = false

    let wallpapers = enumerateBundledDefaultWallpapers()
    defaultWallpapers = wallpapers
    accessDenied = wallpapers.isEmpty
    isLoading = false

    // Preload first batch of thumbnails
    preloadThumbnails(for: wallpapers)
  }

  private func enumerateBundledDefaultWallpapers() -> [WallpaperItem] {
    bundledDefaultWallpapers.compactMap { resource in
      guard let url = resolveBundledWallpaperURL(resource) else {
        return nil
      }

      return WallpaperItem(
        fullImageURL: url,
        thumbnailURL: nil,
        name: resource.displayName
      )
    }
  }

  private func resolveBundledWallpaperURL(_ resource: BundledWallpaperResource) -> URL? {
    let fm = FileManager.default

    for subdirectory in bundledWallpaperSubdirectories {
      if let url = Bundle.main.url(
        forResource: resource.resourceName,
        withExtension: resource.fileExtension,
        subdirectory: subdirectory
      ) {
        return url
      }

      if let url = Bundle.main.resourceURL?
        .appendingPathComponent(subdirectory)
        .appendingPathComponent(resource.fileName),
        fm.fileExists(atPath: url.path) {
        return url
      }
    }

    if let url = Bundle.main.url(
      forResource: resource.resourceName,
      withExtension: resource.fileExtension
    ) {
      return url
    }

    if let url = Bundle.main.resourceURL?
      .appendingPathComponent(resource.fileName),
      fm.fileExists(atPath: url.path) {
      return url
    }

    return nil
  }

  /// Releases decoded wallpaper caches under memory pressure or idle reclaim.
  func clearMemoryCaches(aggressive: Bool) {
    previewCache.removeAllObjects()
    if aggressive {
      thumbnailCache.removeAllObjects()
    }
  }
}
