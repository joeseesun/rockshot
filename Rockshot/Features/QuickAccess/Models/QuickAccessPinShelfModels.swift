/**
 * [INPUT]: 依赖 Foundation、CoreGraphics、UniformTypeIdentifiers、AppKit 的 NSImage/CGRect 与 PreferencesKeys；不依赖窗口或视图。
 * [OUTPUT]: 提供 QuickAccessPinShelfPayload、QuickAccessPinShelfItem、QuickAccessPinShelfLayout 与 QuickAccessPinShelfStore。
 * [POS]: 右侧边统一临时中转架（Unified Drop Shelf）的纯规则与状态源。以判别联合统一承载收纳桌面钉图与全格式寄存文件。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

// MARK: - 中转架载荷与条目

enum QuickAccessPinShelfPayload {
  case tuckedPin(url: URL, displayImage: NSImage, cleanImage: NSImage, isBeautifyEnabled: Bool)
  case stashedFiles(urls: [URL], ownsMaterializedDirectory: URL?)
}

struct QuickAccessPinShelfItem: Identifiable {
  private static let convertibleToPNGExtensions: Set<String> = ["webp", "heic", "heif", "avif", "tiff", "tif"]
  private static let knownImageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp",
  ]

  let id: UUID
  var payload: QuickAccessPinShelfPayload
  var title: String
  var subtitle: String
  var thumbnail: NSImage
  var isVisualPreview: Bool
  var isLocked: Bool
  let tuckedAt: Date

  init(
    id: UUID = UUID(), payload: QuickAccessPinShelfPayload, title: String, subtitle: String,
    thumbnail: NSImage, isVisualPreview: Bool, isLocked: Bool, tuckedAt: Date = Date()
  ) {
    self.id = id
    self.payload = payload
    self.title = title
    self.subtitle = subtitle
    self.thumbnail = thumbnail
    self.isVisualPreview = isVisualPreview
    self.isLocked = isLocked
    self.tuckedAt = tuckedAt
  }

  init(
    id: UUID, url: URL, displayImage: NSImage, cleanImage: NSImage,
    thumbnail: NSImage, isBeautifyEnabled: Bool, tuckedAt: Date
  ) {
    self.init(
      id: id,
      payload: .tuckedPin(url: url, displayImage: displayImage, cleanImage: cleanImage, isBeautifyEnabled: isBeautifyEnabled),
      title: url.lastPathComponent,
      subtitle: Self.pixelDimensionsString(of: displayImage),
      thumbnail: thumbnail,
      isVisualPreview: true,
      isLocked: true,
      tuckedAt: tuckedAt
    )
  }

  var urls: [URL] {
    switch payload {
    case .tuckedPin(let url, _, _, _): return [url]
    case .stashedFiles(let urls, _): return urls
    }
  }

  var primaryURL: URL { urls.first ?? URL(fileURLWithPath: "/") }
  var url: URL { primaryURL }
  var fileCount: Int { urls.count }

  var isTuckedPin: Bool {
    if case .tuckedPin = payload { return true }
    return false
  }

  var isBeautifyEnabled: Bool {
    if case .tuckedPin(_, _, _, let enabled) = payload { return enabled }
    return false
  }

  var pixelDimensionsText: String {
    switch payload {
    case .tuckedPin(_, let displayImage, _, _): return Self.pixelDimensionsString(of: displayImage)
    case .stashedFiles: return (isVisualPreview && !isFileStack) ? subtitle : ""
    }
  }

  var isFileStack: Bool {
    if case .stashedFiles(let urls, _) = payload { return urls.count > 1 }
    return false
  }

  var ownsMaterializedDirectory: URL? {
    if case .stashedFiles(_, let directory) = payload { return directory }
    return nil
  }

  var isSingleImageFile: Bool {
    switch payload {
    case .tuckedPin: return true
    case .stashedFiles(let urls, _): return urls.count == 1 && Self.isImageURL(urls[0])
    }
  }

  var isSingleVideoFile: Bool {
    if case .stashedFiles(let urls, _) = payload { return urls.count == 1 && Self.isVideoURL(urls[0]) }
    return false
  }

  var canConvertWebImageToPNG: Bool {
    guard case .stashedFiles(let urls, _) = payload, urls.count == 1 else { return false }
    return Self.convertibleToPNGExtensions.contains(urls[0].pathExtension.lowercased())
  }

  nonisolated static func isImageURL(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    return !ext.isEmpty && (knownImageExtensions.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .image) == true)
  }

  nonisolated static func isVideoURL(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    guard !ext.isEmpty, let utType = UTType(filenameExtension: ext) else { return false }
    return utType.conforms(to: .movie) || utType.conforms(to: .video)
  }

  private static func pixelDimensionsString(of image: NSImage) -> String {
    let rep = image.representations.first
    let width = rep?.pixelsWide ?? Int(image.size.width.rounded())
    let height = rep?.pixelsHigh ?? Int(image.size.height.rounded())
    return (width > 0 && height > 0) ? "\(width)×\(height)" : ""
  }
}

// MARK: - 右侧中转架几何布局

nonisolated enum QuickAccessPinShelfLayout {
  static let collapsedWidth: CGFloat = 54
  static let expandedWidth: CGFloat = 272
  static let expandedRightInset: CGFloat = 12
  static let edgeWakeReceptorSize = CGSize(width: 76, height: 152)
  static let shadowLeadingMargin: CGFloat = 14
  static let shadowVerticalMargin: CGFloat = 12
  static let screenVerticalMargin: CGFloat = 14
  static let rightSnapTolerance: CGFloat = 12
  static let hoverExitHysteresis: CGFloat = 24

  private static let headerHeight: CGFloat = 42
  private static let footerHeight: CGFloat = 48
  private static let cardRowHeight: CGFloat = 106
  private static let cardRowSpacing: CGFloat = 10
  private static let listVerticalPadding: CGFloat = 18
  private static let maxExpandedHeight: CGFloat = 580

  static func collapsedSize(itemCount: Int) -> CGSize {
    guard itemCount > 0 else { return edgeWakeReceptorSize }
    return CGSize(width: collapsedWidth, height: 96 + CGFloat(min(itemCount - 1, 2)) * 8)
  }

  static func expandedSize(itemCount: Int, visibleHeight: CGFloat) -> CGSize {
    let count = max(itemCount, 1)
    let listHeight = CGFloat(count) * cardRowHeight + CGFloat(max(count - 1, 0)) * cardRowSpacing + listVerticalPadding
    let desired = headerHeight + listHeight + footerHeight
    let maxAllowed = max(240, min(maxExpandedHeight, visibleHeight - screenVerticalMargin * 2))
    return CGSize(width: expandedWidth, height: min(max(desired, 224), maxAllowed).rounded())
  }

  static func panelFrame(
    itemCount: Int, isExpanded: Bool, anchorY: CGFloat?, screenFrame: CGRect, visibleFrame: CGRect
  ) -> CGRect {
    let effectiveExpanded = isExpanded && itemCount > 0
    let size = effectiveExpanded
      ? expandedSize(itemCount: itemCount, visibleHeight: visibleFrame.height)
      : collapsedSize(itemCount: itemCount)
    let centerY = anchorY ?? visibleFrame.midY
    let minY = visibleFrame.minY + screenVerticalMargin
    let maxY = max(minY, visibleFrame.maxY - size.height - screenVerticalMargin)
    let y = min(max(centerY - size.height / 2, minY), maxY)
    let x = effectiveExpanded ? screenFrame.maxX - size.width - expandedRightInset : screenFrame.maxX - size.width
    return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }

  static func envelopeFrame(
    itemCount: Int, anchorY: CGFloat?, screenFrame: CGRect, visibleFrame: CGRect
  ) -> CGRect {
    let expanded = panelFrame(
      itemCount: max(itemCount, 1), isExpanded: true, anchorY: anchorY,
      screenFrame: screenFrame, visibleFrame: visibleFrame
    )
    let width = expandedWidth + expandedRightInset + shadowLeadingMargin
    let clampedMinY = max(visibleFrame.minY, expanded.minY - shadowVerticalMargin)
    let clampedMaxY = min(visibleFrame.maxY, expanded.maxY + shadowVerticalMargin)
    let height = max(expanded.height, clampedMaxY - clampedMinY)
    return CGRect(x: (screenFrame.maxX - width).rounded(), y: clampedMinY.rounded(), width: width.rounded(), height: height.rounded())
  }

  static func swiftUIVerticalOffset(for rect: CGRect, in envelope: CGRect) -> CGFloat {
    envelope.midY - rect.midY
  }

  static func shouldSnapToRightShelf(
    windowFrame: CGRect, screenFrame: CGRect, visibleFrame: CGRect, otherScreenFrames: [CGRect] = []
  ) -> Bool {
    guard windowFrame.width < visibleFrame.width * 0.9 else { return false }
    let hasRightNeighbor = otherScreenFrames.contains { other in
      abs(other.minX - screenFrame.maxX) <= 1 && other.maxY > windowFrame.minY && other.minY < windowFrame.maxY
    }
    return !hasRightNeighbor && windowFrame.maxX >= screenFrame.maxX - rightSnapTolerance
  }
}

// MARK: - 中转架状态源

@MainActor
final class QuickAccessPinShelfStore: ObservableObject {
  @Published private(set) var items: [QuickAccessPinShelfItem] = []
  @Published private(set) var selectedIDs: Set<UUID> = []
  @Published private(set) var selectedOrder: [UUID] = []
  @Published var isExpanded = false
  @Published var isPinnedOpen = false
  @Published var isDraggingOut = false
  @Published var isDropTargetHighlighted = false
  @Published var isEdgeWakePreviewing = false
  @Published var expandedHeight: CGFloat = 224
  @Published var collapsedOffsetY: CGFloat = 0
  @Published var expandedOffsetY: CGFloat = 0
  @Published var defaultLockNewItems: Bool {
    didSet { defaults.set(defaultLockNewItems, forKey: PreferencesKeys.dropShelfDefaultLocked) }
  }

  private let defaults: UserDefaults
  private var lastSelectionAnchorID: UUID?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.defaultLockNewItems = defaults.object(forKey: PreferencesKeys.dropShelfDefaultLocked) as? Bool ?? false
  }

  var isEmpty: Bool { items.isEmpty }
  var count: Int { items.count }
  var hasUnlockedItems: Bool { items.contains { !$0.isLocked } }
  var hasTuckedPins: Bool { items.contains(where: \.isTuckedPin) }
  var areAllSelected: Bool { !items.isEmpty && selectedIDs.count == items.count }

  var actionTargetItems: [QuickAccessPinShelfItem] {
    guard !selectedIDs.isEmpty else { return items }
    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    let ordered = selectedOrder.compactMap { byID[$0] }
    if !ordered.isEmpty { return ordered }
    let selected = items.filter { selectedIDs.contains($0.id) }
    return selected.isEmpty ? items : selected
  }

  func selectionNumber(for id: UUID) -> Int? {
    selectedIDs.contains(id) ? selectedOrder.firstIndex(of: id).map { $0 + 1 } : nil
  }

  func upsert(_ item: QuickAccessPinShelfItem) {
    isEdgeWakePreviewing = false
    if let idx = items.firstIndex(where: { $0.id == item.id }) { items[idx] = item } else { items.insert(item, at: 0) }
  }

  func appendStashedItems(_ newItems: [QuickAccessPinShelfItem], autoSelectBatch: Bool = false) {
    guard !newItems.isEmpty else { return }
    isEdgeWakePreviewing = false
    items.insert(contentsOf: newItems, at: 0)
    if autoSelectBatch && newItems.count > 1 {
      selectedOrder = newItems.map(\.id)
      selectedIDs = Set(selectedOrder)
      lastSelectionAnchorID = selectedOrder.last
    }
  }

  @discardableResult
  func replaceItem(id: UUID, with replacement: QuickAccessPinShelfItem) -> QuickAccessPinShelfItem? {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
    let old = items[index]
    items[index] = replacement
    if selectedIDs.remove(id) != nil {
      selectedIDs.insert(replacement.id)
      if let orderIndex = selectedOrder.firstIndex(of: id) { selectedOrder[orderIndex] = replacement.id }
    }
    if lastSelectionAnchorID == id { lastSelectionAnchorID = replacement.id }
    return old
  }

  @discardableResult
  func remove(id: UUID) -> QuickAccessPinShelfItem? {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
    let removed = items.remove(at: index)
    purgeSelection(for: [id])
    collapseIfEmpty()
    return removed
  }

  func removeAll() {
    items.removeAll()
    selectedIDs.removeAll()
    selectedOrder.removeAll()
    lastSelectionAnchorID = nil
    isExpanded = false
    isPinnedOpen = false
  }

  func toggleLock(id: UUID, applyToAll: Bool = false) {
    if applyToAll {
      guard !items.isEmpty else { return }
      let targetLocked = items.contains { !$0.isLocked }
      for idx in items.indices { items[idx].isLocked = targetLocked }
    } else if let idx = items.firstIndex(where: { $0.id == id }) {
      items[idx].isLocked.toggle()
    }
  }

  @discardableResult
  func consumeUnlockedAfterSuccessfulDrag(ids: [UUID]) -> [QuickAccessPinShelfItem] {
    let targetIDs = Set(ids)
    return removeWhere { targetIDs.contains($0.id) && !$0.isLocked }
  }

  @discardableResult
  func removeUnlockedItems() -> [QuickAccessPinShelfItem] {
    removeWhere { !$0.isLocked && !$0.isTuckedPin }
  }

  func mergeIntoStack(ids: [UUID], makeStackItem: ([URL], Bool) -> QuickAccessPinShelfItem?) -> QuickAccessPinShelfItem? {
    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    var seen = Set<UUID>()
    let mergedItems: [QuickAccessPinShelfItem] = ids.compactMap { id in
      guard seen.insert(id).inserted, let item = byID[id], case .stashedFiles = item.payload else { return nil }
      return item
    }
    guard mergedItems.count >= 2 else { return nil }
    let mergedIDSet = Set(mergedItems.map(\.id))
    let insertIndex = items.firstIndex(where: { mergedIDSet.contains($0.id) }) ?? 0
    guard let stackItem = makeStackItem(mergedItems.flatMap(\.urls), mergedItems.contains(where: \.isLocked)) else {
      return nil
    }
    cleanupUnreferencedDirectories(mergedItems.compactMap(\.ownsMaterializedDirectory), activeURLs: stackItem.urls)
    items.removeAll { mergedIDSet.contains($0.id) }
    items.insert(stackItem, at: min(insertIndex, items.count))
    purgeSelection(for: Array(mergedIDSet))
    return stackItem
  }

  @discardableResult
  func splitStack(id: UUID, makeSingleItem: (URL, Bool) -> QuickAccessPinShelfItem) -> Bool {
    guard let index = items.firstIndex(where: { $0.id == id }),
          case .stashedFiles(let urls, let ownedDir) = items[index].payload,
          urls.count > 1
    else { return false }
    let splitItems = urls.map { makeSingleItem($0, items[index].isLocked) }
    if let ownedDir { cleanupUnreferencedDirectories([ownedDir], activeURLs: splitItems.flatMap(\.urls)) }
    items.remove(at: index)
    items.insert(contentsOf: splitItems, at: index)
    purgeSelection(for: [id])
    return true
  }

  func handleSelection(id: UUID, shift: Bool = false) {
    guard items.contains(where: { $0.id == id }) else { return }
    if shift, let anchor = lastSelectionAnchorID,
       let aIdx = items.firstIndex(where: { $0.id == anchor }),
       let tIdx = items.firstIndex(where: { $0.id == id }) {
      for idx in min(aIdx, tIdx)...max(aIdx, tIdx) {
        if selectedIDs.insert(items[idx].id).inserted { selectedOrder.append(items[idx].id) }
      }
      return
    }
    if selectedIDs.remove(id) != nil { selectedOrder.removeAll { $0 == id } } else {
      selectedIDs.insert(id)
      selectedOrder.append(id)
    }
    lastSelectionAnchorID = id
  }

  func toggleSelectAll() {
    if areAllSelected {
      selectedIDs.removeAll()
      selectedOrder.removeAll()
    } else {
      selectedOrder = items.map(\.id)
      selectedIDs = Set(selectedOrder)
    }
  }

  func dragItems(startingFrom id: UUID) -> [QuickAccessPinShelfItem] {
    (selectedIDs.contains(id) && selectedIDs.count > 1) ? actionTargetItems : (items.first(where: { $0.id == id }).map { [$0] } ?? [])
  }

  private func removeWhere(_ predicate: (QuickAccessPinShelfItem) -> Bool) -> [QuickAccessPinShelfItem] {
    var removed: [QuickAccessPinShelfItem] = []
    items.removeAll { item in
      guard predicate(item) else { return false }
      removed.append(item)
      return true
    }
    if !removed.isEmpty {
      purgeSelection(for: removed.map(\.id))
      collapseIfEmpty()
    }
    return removed
  }

  private func cleanupUnreferencedDirectories(_ candidates: [URL], activeURLs: [URL]) {
    let activePaths = activeURLs.map { $0.standardizedFileURL.path }
    for oldDir in candidates {
      let oldPrefix = oldDir.standardizedFileURL.path
      if !activePaths.contains(where: { $0 == oldPrefix || $0.hasPrefix(oldPrefix + "/") }) {
        try? FileManager.default.removeItem(at: oldDir)
      }
    }
  }

  private func purgeSelection(for removedIDs: [UUID]) {
    let removedSet = Set(removedIDs)
    selectedIDs.subtract(removedSet)
    selectedOrder.removeAll { removedSet.contains($0) }
    if let anchor = lastSelectionAnchorID, removedSet.contains(anchor) { lastSelectionAnchorID = nil }
  }

  private func collapseIfEmpty() {
    if items.isEmpty { isExpanded = false; isPinnedOpen = false }
  }
}
