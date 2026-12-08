//
//  ClipboardCapturePolicy.swift
//  Rockshot
//
//  [INPUT]: ClipboardSnapshot；ClipClassifier；ClipboardSnapshotReader.imageTypes
//  [OUTPUT]: ClipboardCaptureMode、ClipboardAppFilterMode、ClipboardCaptureRules、ClipboardCapturePolicy
//  [POS]: ClipboardLibrary 服务的准入与瘦身裁决层。纯函数，无副作用，可独立单测。
//         ClipboardMonitor 在读取剪贴板前后调用它：先按来源应用快速放行/拦截，拦截纯空白/纯换行噪音复制，
//         再剥离富文本伴生位图，最后按收录模式、内容类型、单条体积、最小像素与应用级图片黑名单裁决。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

enum ClipboardCaptureMode: String, CaseIterable, Sendable {
  /// 按下方内容开关收录全部允许类型。
  case all
  /// 轻量模式：仅收录文本/链接/代码/颜色与 Rockshot 自身截图，跳过外部复制的图片与文件。
  case light
  /// 按需收集：平时后台静默不收录外部剪贴板，仅在开启「连续收集」或本进程主动截图/复制时入库。
  case collectOnly
}

enum ClipboardAppFilterMode: String, CaseIterable, Sendable {
  case exclude
  case include
}

struct ClipboardCaptureRules: Equatable, Sendable {
  var mode: ClipboardCaptureMode = .all
  var captureText: Bool = true
  var captureImages: Bool = true
  var captureFiles: Bool = true
  var maxItemMB: Int = ClipboardLibraryPreferences.defaultMaxItemMB
  var maxStorageMB: Int = ClipboardLibraryPreferences.defaultMaxStorageMB
  var ignoreSmallImages: Bool = false
  var stripCompanionImages: Bool = true
  var appFilterMode: ClipboardAppFilterMode = .exclude
  var excludedBundleIDs: Set<String> = Set(ClipboardLibraryPreferences.defaultExcludedBundleIDs)
  var allowedBundleIDs: Set<String> = []
  var imageExcludedBundleIDs: Set<String> = []
}

@MainActor
enum ClipboardCapturePolicy {
  nonisolated static let minImageDimension = 32

  /// 读取剪贴板数据前的来源进程快速判定。Rockshot 主动复制始终放行；密码管理器黑名单始终拦截。
  nonisolated static func shouldPollSourceApp(
    bundleID: String?,
    isRockshotWrite: Bool,
    rules: ClipboardCaptureRules
  ) -> Bool {
    if isRockshotWrite { return true }
    switch rules.appFilterMode {
    case .exclude:
      guard let bundleID else { return true }
      return !rules.excludedBundleIDs.contains(bundleID)
    case .include:
      guard let bundleID else { return false }
      return rules.allowedBundleIDs.contains(bundleID) && !rules.excludedBundleIDs.contains(bundleID)
    }
  }

  /// 对已读出的快照做伴生位图剥离与准入裁决。返回 nil 表示不入库。
  static func apply(
    _ snapshot: ClipboardSnapshot,
    isRockshotWrite: Bool,
    isLiveCollecting: Bool,
    rules: ClipboardCaptureRules
  ) -> ClipboardSnapshot? {
    if isRockshotWrite { return snapshot }
    if rules.mode == .collectOnly, !isLiveCollecting { return nil }

    var current = snapshot
    let trimmedText = current.plainText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if current.fileURLs.isEmpty, !current.hasImageData, trimmedText.isEmpty {
      return nil
    }
    let isAppImageExcluded = current.sourceAppBundleID.map { rules.imageExcludedBundleIDs.contains($0) } ?? false

    // 表格（Excel/WPS）与演示文稿复制文字时常附带单元格截图位图；剥离位图仅留文本与 HTML/RTF，根治隐形图片膨胀。
    if !trimmedText.isEmpty,
       current.fileURLs.isEmpty,
       current.hasImageData,
       rules.stripCompanionImages || isAppImageExcluded {
      current = strippingImageRepresentations(from: current)
      if current.items.isEmpty { return nil }
    }

    let kind = ClipClassifier.classify(current)
    let isImage = (kind == .image)
    let isFile = (kind == .file)
    let isTextLike = !isImage && !isFile

    let allowText = rules.captureText
    let allowImages = (rules.mode == .light) ? false : rules.captureImages
    let allowFiles = (rules.mode == .light) ? false : rules.captureFiles

    if isTextLike, !allowText { return nil }
    if isImage, !allowImages { return nil }
    if isFile, !allowFiles { return nil }

    if isImage, isAppImageExcluded { return nil }

    if isImage,
       rules.ignoreSmallImages,
       let size = current.imageSize,
       Int(size.width) < minImageDimension || Int(size.height) < minImageDimension {
      return nil
    }

    if rules.maxItemMB > 0 {
      let maxBytes = Int64(rules.maxItemMB) * 1024 * 1024
      if current.totalBytes > maxBytes { return nil }
    }

    return current
  }

  private static func strippingImageRepresentations(from snapshot: ClipboardSnapshot) -> ClipboardSnapshot {
    var copy = snapshot
    copy.items = snapshot.items
      .map { $0.filter { !ClipboardSnapshotReader.imageTypes.contains($0.type) } }
      .filter { !$0.isEmpty }
    copy.hasImageData = false
    copy.imageSize = nil
    return copy
  }
}
