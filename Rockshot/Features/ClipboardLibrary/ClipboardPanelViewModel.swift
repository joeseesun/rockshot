//
//  ClipboardPanelViewModel.swift
//  Rockshot
//
//  [INPUT]: ClipLibraryStore（剪贴 + 截图文字 + 截图收藏）、CaptureHistoryStore（截图）、ClipboardMonitor（暂停）、
//           ClipSmartQuery（斜杠 / app: / 尺寸令牌，内含 ClipSearchQuery）、ClipFeedCategory.memberships、
//           ClipboardLibraryPreferences、ClipPasteService、FileRevealer
//  [OUTPUT]: ClipboardPanelViewModel、ClipDaySection、ClipFacet
//  [POS]: 剪贴板面板的状态中心。把两张表合成一条 Feed（过滤已删除或磁盘失效文件，提供 reconcileDeletedFiles 同步清理），
//         按分类、标签、来源与搜索过滤、按天分组，
//         持有焦点、多选模式（isSelectionMode / selectedIDs）、快捷键循环状态（isHotkeyCycling）、
//         面板内确认弹框（pendingDeletion / isConfirmingClear）、预览与大图状态；
//         原生拖出与访达显示扩展在 ClipboardPanelViewModel+DragAndReveal.swift，粘贴栈与 AI 复制动作在 +PasteStack.swift。
//         数据变化时为每个条目建一次索引（分类集合 + 折叠后的全文），每次按键只做集合查找与子串匹配。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import SwiftUI

struct ClipDaySection: Identifiable {
  let id: Date
  let title: String
  let items: [ClipFeedItem]
}

/// 侧栏标签或来源菜单的一项：值 + 命中数量。
struct ClipFacet: Identifiable, Equatable {
  let value: String
  let title: String
  let count: Int
  var id: String { value }
}

@MainActor
final class ClipboardPanelViewModel: ObservableObject {
  // ------------------------------------------------------------
  // 输入状态
  // ------------------------------------------------------------

  @Published var category: ClipFeedCategory = .all
  @Published var queryText = ""
  /// 侧栏点选的标签。与 category、appFilter、搜索词同时生效。
  @Published var tagFilter: String?
  /// 来源 App 筛选，值为 bundle ID（没有时为 App 名）。
  @Published var appFilter: String?
  @Published var layout: ClipPanelLayout
  @Published var focusedID: UUID?
  @Published var previewItem: ClipFeedItem?
  /// 图片大图（灯箱）。打开时左右键在当前结果的图片间切换。
  @Published var lightboxItem: ClipFeedItem?
  @Published var tagEditorItem: ClipFeedItem?
  @Published var isPinned = false
  /// 网格当前列数。视图按内容区宽度写入（ClipboardPanelGeometry.columns），上下键按它跳行。
  @Published var gridColumns = 3
  /// 多选集合。⌘ 点击切换、⇧ 点击连选、⌘A 全选、多选模式下普通单击切换；非空或开启多选模式时底部出现操作栏。
  @Published var selectedIDs: Set<UUID> = []
  /// 显式多选模式（顶栏切换或已选条目）。开启时单击卡片直接勾选而不触发复制。
  @Published var isSelectionMode = false
  /// 等待确认的批量删除。非 nil 时视图弹面板内确认框。
  @Published var pendingDeletion: [ClipFeedItem]?
  /// 等待确认的清空历史。为 true 时视图弹面板内确认框。
  @Published var isConfirmingClear = false
  /// 等待确认的仅清理外部图片。为 true 时视图弹面板内确认框。
  @Published var isConfirmingClearImages = false
  /// 快捷键按住/连按循环选中态（松开修饰键即复制并关闭，Esc 取消）。
  @Published var isHotkeyCycling = false

  var isSelectionActive: Bool {
    isSelectionMode || !selectedIDs.isEmpty
  }

  // ------------------------------------------------------------
  // 派生状态
  // ------------------------------------------------------------

  @Published private(set) var sections: [ClipDaySection] = []
  @Published private(set) var flatItems: [ClipFeedItem] = []
  @Published private(set) var categoryCounts: [ClipFeedCategory: Int] = [:]
  @Published private(set) var tagFacets: [ClipFacet] = []
  @Published private(set) var appFacets: [ClipFacet] = []
  @Published private(set) var isPaused = false
  /// 刚复制的条目。卡片据此闪一下「已复制」，1.2 秒后清空。
  @Published private(set) var lastCopiedID: UUID?

  /// 面板请求关闭（粘贴后、Esc）。由 ClipboardPanelController 订阅。
  let closeRequests = PassthroughSubject<Void, Never>()

  let store: ClipLibraryStore
  private let captures: CaptureHistoryStore
  let monitor: ClipboardMonitor
  var fileRevealer: ([URL]) -> Void
  private let indexCache = ClipFeedIndexCache()
  private var entries: [ClipFeedIndexedEntry] = []
  /// ⇧ 连选的起点：最近一次普通点击或 ⌘ 点击的条目。
  private var selectionAnchorID: UUID?
  private var cancellables: Set<AnyCancellable> = []
  private var copiedResetTask: Task<Void, Never>?
  private var lastIncludeCaptures = ClipboardLibraryPreferences.includeCaptures()

  init(
    store: ClipLibraryStore? = nil,
    captures: CaptureHistoryStore? = nil,
    monitor: ClipboardMonitor? = nil,
    fileRevealer: @escaping ([URL]) -> Void = FileRevealer.reveal
  ) {
    self.store = store ?? .shared
    self.captures = captures ?? .shared
    self.monitor = monitor ?? .shared
    self.fileRevealer = fileRevealer
    let rawLayout = UserDefaults.standard.string(forKey: PreferencesKeys.clipboardLibraryPanelLayout)
    layout = rawLayout.flatMap(ClipPanelLayout.init(rawValue:)) ?? .grid
    bind()
  }

  private func bind() {
    Publishers.CombineLatest4(store.$records, captures.$records, store.$captureTexts, store.$favoriteCaptureIDs)
      .sink { [weak self] clips, captureRecords, texts, favoriteCaptureIDs in
        self?.rebuildFeed(
          clips: clips,
          captureRecords: captureRecords,
          texts: texts,
          favoriteCaptureIDs: favoriteCaptureIDs
        )
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
      .sink { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self else { return }
          let includeCaptures = ClipboardLibraryPreferences.includeCaptures()
          guard includeCaptures != self.lastIncludeCaptures else { return }
          self.lastIncludeCaptures = includeCaptures
          self.rebuildFeed(
            clips: self.store.records,
            captureRecords: self.captures.records,
            texts: self.store.captureTexts,
            favoriteCaptureIDs: self.store.favoriteCaptureIDs
          )
        }
      }
      .store(in: &cancellables)

    Publishers.CombineLatest4($category, $queryText.removeDuplicates(), $tagFilter, $appFilter)
      .dropFirst()
      .sink { [weak self] _, _, _, _ in
        // @Published 在 willSet 时发出：推迟一拍读取新值。
        DispatchQueue.main.async { self?.applyFilter(resetFocus: true) }
      }
      .store(in: &cancellables)

    $layout.dropFirst().sink { layout in
      UserDefaults.standard.set(layout.rawValue, forKey: PreferencesKeys.clipboardLibraryPanelLayout)
    }
    .store(in: &cancellables)

    monitor.$isPaused.assign(to: &$isPaused)
  }

  // ============================================================
  // MARK: - Feed
  // ============================================================

  static func isAvailableClip(_ record: ClipRecord) -> Bool {
    guard record.kind == .file else { return true }
    let urls = record.fileURLs
    guard !urls.isEmpty else { return true }
    if urls.contains(where: { $0.path.hasPrefix("/Volumes/") }) {
      return true
    }
    return urls.contains { FileManager.default.fileExists(atPath: $0.path) }
  }

  func reconcileDeletedFiles() {
    indexCache.invalidateFileAvailability()
    let missingCaptureIDs = captures.records
      .filter { !$0.isDeleted && !$0.fileExists }
      .map(\.id)
    if !missingCaptureIDs.isEmpty {
      captures.remove(ids: missingCaptureIDs)
      for id in missingCaptureIDs {
        store.setCaptureFavorite(false, id: id)
        store.clearCaptureText(for: id)
      }
    }

    let missingClipIDs = store.records
      .filter { !Self.isAvailableClip($0) }
      .map(\.id)
    if !missingClipIDs.isEmpty {
      store.delete(ids: missingClipIDs)
    }

    guard !missingCaptureIDs.isEmpty || !missingClipIDs.isEmpty else { return }
    rebuildFeed(
      clips: store.records,
      captureRecords: captures.records,
      texts: store.captureTexts,
      favoriteCaptureIDs: store.favoriteCaptureIDs
    )
  }

  private func rebuildFeed(
    clips: [ClipRecord],
    captureRecords: [CaptureHistoryRecord],
    texts: [UUID: String],
    favoriteCaptureIDs: Set<UUID>
  ) {
    let includeCaptures = ClipboardLibraryPreferences.includeCaptures()
    if indexCache.tryUpdateInPlaceIfOrderAndIndexUnchanged(
      current: &entries,
      clips: clips,
      captureRecords: captureRecords,
      includeCaptures: includeCaptures,
      texts: texts,
      favoriteCaptureIDs: favoriteCaptureIDs
    ) {
      refreshVisibleItemsInPlace()
      return
    }

    entries = indexCache.buildEntries(
      clips: clips,
      captureRecords: captureRecords,
      includeCaptures: includeCaptures,
      texts: texts,
      favoriteCaptureIDs: favoriteCaptureIDs
    )

    var counts: [ClipFeedCategory: Int] = [:]
    var tags: [String: Int] = [:]
    var apps: [String: (title: String, count: Int)] = [:]
    for entry in entries {
      for category in entry.categories { counts[category, default: 0] += 1 }
      for tag in entry.item.tags { tags[tag, default: 0] += 1 }
      if let key = entry.appKey {
        apps[key, default: (entry.item.sourceAppName ?? key, 0)].count += 1
      }
    }
    categoryCounts = counts
    tagFacets = tags
      .map { ClipFacet(value: $0.key, title: "#" + $0.key, count: $0.value) }
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.value < $1.value }
    appFacets = apps
      .map { ClipFacet(value: $0.key, title: $0.value.title, count: $0.value.count) }
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
    if let tag = tagFilter, tags[tag] == nil { tagFilter = nil }
    applyFilter(resetFocus: false)
  }

  private func refreshVisibleItemsInPlace() {
    guard !flatItems.isEmpty else { return }
    var freshByID: [UUID: ClipFeedItem] = [:]
    freshByID.reserveCapacity(entries.count)
    for entry in entries {
      freshByID[entry.item.id] = entry.item
    }
    var didMutate = false
    var nextFlat = flatItems
    for i in nextFlat.indices {
      if let updated = freshByID[nextFlat[i].id], updated != nextFlat[i] {
        nextFlat[i] = updated
        didMutate = true
      }
    }
    guard didMutate else { return }
    flatItems = nextFlat
    var nextSections = sections
    for sIdx in nextSections.indices {
      var bucket = nextSections[sIdx].items
      var bucketMutated = false
      for iIdx in bucket.indices {
        if let updated = freshByID[bucket[iIdx].id], updated != bucket[iIdx] {
          bucket[iIdx] = updated
          bucketMutated = true
        }
      }
      if bucketMutated {
        nextSections[sIdx] = ClipDaySection(id: nextSections[sIdx].id, title: nextSections[sIdx].title, items: bucket)
      }
    }
    sections = nextSections
    if let preview = previewItem, let fresh = freshByID[preview.id] {
      previewItem = fresh
    }
  }

  private static func appKey(of item: ClipFeedItem) -> String? {
    item.sourceAppBundleID ?? item.sourceAppName
  }

  /// 侧栏要显示的分类：文件子类只在有内容时出现。
  var visibleCategories: [ClipFeedCategory] {
    ClipFeedCategory.allCases.filter { !$0.isFileSubcategory || (categoryCounts[$0] ?? 0) > 0 }
  }

  private func applyFilter(resetFocus: Bool) {
    let query = ClipSmartQuery(queryText)
    let now = Date()
    let filtered = entries.lazy
      .filter { [category, tagFilter, appFilter] entry in
        entry.categories.contains(category)
          && (tagFilter.map { entry.item.tags.contains($0) } ?? true)
          && (appFilter.map { $0 == entry.appKey } ?? true)
          && (query.isEmpty || query.matches(
            entry.item,
            foldedText: entry.foldedText,
            categories: entry.categories,
            typeNames: entry.typeNames,
            now: now
          ))
      }
      .map(\.item)
    let items = Array(filtered)
    flatItems = items
    sections = Self.groupByDay(items)

    let visible = Set(items.map(\.id))
    if resetFocus || focusedID.map({ !visible.contains($0) }) ?? true {
      focusedID = items.first?.id
    }
    // 筛选变了，看不见的条目不能留在多选里，否则批量删除会删到看不见的东西。
    if !selectedIDs.isSubset(of: visible) { selectedIDs.formIntersection(visible) }
    if let preview = previewItem, let fresh = items.first(where: { $0.id == preview.id }) {
      previewItem = fresh
    }
    if let lightbox = lightboxItem, !visible.contains(lightbox.id) { lightboxItem = nil }
  }

  static func groupByDay(_ items: [ClipFeedItem], calendar: Calendar = .current, now: Date = Date()) -> [ClipDaySection] {
    var sections: [ClipDaySection] = []
    var bucket: [ClipFeedItem] = []
    var bucketDay: Date?
    var bucketNextDay: Date?

    func flush() {
      guard let day = bucketDay, !bucket.isEmpty else { return }
      sections.append(ClipDaySection(id: day, title: dayTitle(day, calendar: calendar, now: now), items: bucket))
    }

    for item in items {
      let itemDate = item.date
      if let start = bucketDay, let end = bucketNextDay, itemDate >= start && itemDate < end {
        bucket.append(item)
        continue
      }
      let day = calendar.startOfDay(for: itemDate)
      if day != bucketDay {
        flush()
        bucket = []
        bucketDay = day
        bucketNextDay = calendar.date(byAdding: .day, value: 1, to: day)
      }
      bucket.append(item)
    }
    flush()
    return sections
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

  /// 搜索框、标签、来源任一生效。
  var hasActiveFilter: Bool {
    !queryText.isEmpty || tagFilter != nil || appFilter != nil
  }

  func clearFilters() {
    queryText = ""
    tagFilter = nil
    appFilter = nil
  }

  // ============================================================
  // MARK: - Focus & navigation
  // ============================================================

  var focusedItem: ClipFeedItem? {
    guard let focusedID else { return flatItems.first }
    return flatItems.first { $0.id == focusedID }
  }

  enum Direction { case up, down, left, right }

  /// `extend` 为 true（⇧ + 方向键）时，把经过的条目加入多选。
  func moveFocus(_ direction: Direction, extend: Bool = false) {
    guard !flatItems.isEmpty else { return }
    let index = flatItems.firstIndex { $0.id == focusedID } ?? 0
    let step: Int
    switch (direction, layout) {
    case (.left, .grid): step = -1
    case (.right, .grid): step = 1
    case (.up, .grid): step = -gridColumns
    case (.down, .grid): step = gridColumns
    case (.up, .list), (.left, .list): step = -1
    case (.down, .list), (.right, .list): step = 1
    }
    let target = min(max(index + step, 0), flatItems.count - 1)
    if extend {
      if selectionAnchorID == nil { selectionAnchorID = flatItems[index].id }
      selectRange(to: target)
    }
    focusedID = flatItems[target].id
    if previewItem != nil { previewItem = flatItems[target] }
  }

  /// Moves focus linearly across `flatItems` (used by hold/repeat shortcut cycling); wraps around when `wrap` is true.
  func stepFocusLinear(by delta: Int, wrap: Bool = true) {
    guard !flatItems.isEmpty else { return }
    let current = flatItems.firstIndex { $0.id == focusedID } ?? 0
    let count = flatItems.count
    let next = wrap
      ? ((current + delta) % count + count) % count
      : min(max(current + delta, 0), count - 1)
    focusedID = flatItems[next].id
    if previewItem != nil { previewItem = flatItems[next] }
  }

  func cycleCategory(backward: Bool) {
    let all = visibleCategories
    guard let index = all.firstIndex(of: category) else { category = .all; return }
    category = all[(index + (backward ? all.count - 1 : 1)) % all.count]
  }

  /// 空格：图片开大图，其他开预览卡。
  func togglePreview() {
    if lightboxItem != nil || previewItem != nil {
      lightboxItem = nil
      previewItem = nil
      return
    }
    guard let item = focusedItem else { return }
    if ClipVisualStyle.isImage(item) {
      lightboxItem = item
    } else {
      previewItem = item
    }
  }

  // ============================================================
  // MARK: - Lightbox
  // ============================================================

  /// 当前结果里的全部图片，灯箱在其中左右切换。
  var lightboxImages: [ClipFeedItem] {
    flatItems.filter(ClipVisualStyle.isImage)
  }

  func openLightbox(_ item: ClipFeedItem) {
    focusedID = item.id
    previewItem = nil
    lightboxItem = item
  }

  func stepLightbox(by offset: Int) {
    let images = lightboxImages
    guard let current = lightboxItem, let index = images.firstIndex(where: { $0.id == current.id }) else { return }
    let target = min(max(index + offset, 0), images.count - 1)
    lightboxItem = images[target]
    focusedID = images[target].id
  }

  // ============================================================
  // MARK: - Selection
  // ============================================================

  /// 卡片点击。⇧ 区间连选，⌘ 切换选中；处于多选模式时普通单击也直接切换选中，否则选中并复制。
  func click(_ item: ClipFeedItem, modifiers: NSEvent.ModifierFlags) {
    if modifiers.contains(.shift) {
      if selectionAnchorID == nil { selectionAnchorID = focusedID ?? item.id }
      if let target = flatItems.firstIndex(where: { $0.id == item.id }) { selectRange(to: target) }
      focusedID = item.id
    } else if modifiers.contains(.command) || isSelectionActive {
      toggleSelection(item, extend: false)
    } else {
      selectedIDs.removeAll()
      selectionAnchorID = item.id
      focusedID = item.id
      copy(item)
    }
  }

  /// 直接点击卡片/行复选框时调用，绝不触发复制。
  func toggleSelection(_ item: ClipFeedItem, extend: Bool = false) {
    if extend {
      if selectionAnchorID == nil { selectionAnchorID = focusedID ?? item.id }
      if let target = flatItems.firstIndex(where: { $0.id == item.id }) { selectRange(to: target) }
      focusedID = item.id
      return
    }
    if selectedIDs.contains(item.id) {
      selectedIDs.remove(item.id)
    } else {
      selectedIDs.insert(item.id)
    }
    selectionAnchorID = item.id
    focusedID = item.id
  }

  func toggleSelectionMode() {
    if isSelectionMode {
      clearSelection()
    } else {
      isSelectionMode = true
    }
  }

  func toggleSectionSelection(_ section: ClipDaySection) {
    let ids = section.items.map(\.id)
    guard !ids.isEmpty else { return }
    let allSelected = ids.allSatisfy { selectedIDs.contains($0) }
    if allSelected {
      selectedIDs.subtract(ids)
    } else {
      isSelectionMode = true
      selectedIDs.formUnion(ids)
      selectionAnchorID = ids.first
    }
  }

  func isSectionFullySelected(_ section: ClipDaySection) -> Bool {
    !section.items.isEmpty && section.items.allSatisfy { selectedIDs.contains($0.id) }
  }

  func toggleSelectAll() {
    if !flatItems.isEmpty, selectedIDs.count == flatItems.count {
      selectedIDs.removeAll()
      selectionAnchorID = nil
    } else {
      selectAll()
    }
  }

  private func selectRange(to target: Int) {
    guard let anchor = flatItems.firstIndex(where: { $0.id == selectionAnchorID }) else { return }
    let range = min(anchor, target)...max(anchor, target)
    selectedIDs = Set(flatItems[range].map(\.id))
  }

  func selectAll() {
    selectedIDs = Set(flatItems.map(\.id))
    selectionAnchorID = flatItems.first?.id
  }

  func clearSelection() {
    selectedIDs.removeAll()
    selectionAnchorID = nil
    isSelectionMode = false
  }

  var selectedItems: [ClipFeedItem] {
    flatItems.filter { selectedIDs.contains($0.id) }
  }

  /// 批量收藏：只要有一条没收藏，就全部收藏；否则全部取消。支持剪贴与截图条目。
  func toggleFavoriteSelection() {
    let targets = selectedItems
    guard !targets.isEmpty else { return }
    let targetState = targets.contains { !$0.isFavorite }
    for item in targets where item.isFavorite != targetState {
      switch item {
      case .clip(let record):
        store.toggleFavorite(id: record.id)
      case .capture(let record, _, _):
        store.setCaptureFavorite(targetState, id: record.id)
      }
    }
  }

  // ============================================================
  // MARK: - Actions
  // ============================================================

  /// 回车：按偏好粘贴到前台 App，或只复制。
  func activate(_ item: ClipFeedItem? = nil, plainText: Bool = false) {
    guard let item = item ?? focusedItem else { return }
    closeRequests.send()
    if ClipboardLibraryPreferences.pasteOnSelect() {
      ClipPasteService.paste(item, plainText: plainText)
    } else {
      copy(item, plainText: plainText)
    }
  }

  /// ⌘1…⌘9：粘贴当前列表第 n 项。
  func activate(index: Int) {
    guard flatItems.indices.contains(index) else { return }
    activate(flatItems[index])
  }

  @discardableResult
  func copy(_ item: ClipFeedItem? = nil, plainText: Bool = false) -> Bool {
    guard let item = item ?? focusedItem else { return false }
    let ok = plainText ? ClipPasteService.copyPlainText(item) : ClipPasteService.copy(item)
    if ok { markCopied(item) }
    return ok
  }

  func copy(_ item: ClipFeedItem, transform: ClipTextTransform) {
    if ClipPasteService.copyTransformed(item, transform: transform) { markCopied(item) }
  }

  func toggleFavorite(_ item: ClipFeedItem? = nil) {
    if item == nil, !selectedIDs.isEmpty { toggleFavoriteSelection(); return }
    guard let target = item ?? focusedItem else { return }
    switch target {
    case .clip(let record):
      store.toggleFavorite(id: record.id)
    case .capture(let record, _, _):
      store.toggleCaptureFavorite(id: record.id)
    }
  }

  func setTags(_ tags: [String], for item: ClipFeedItem) {
    guard case .clip(let record) = item else { return }
    store.setTags(tags, for: record.id)
  }

  /// 删除请求。不给条目时删多选，没有多选删焦点。一条直接删，多条先确认。
  func requestDelete(_ item: ClipFeedItem? = nil) {
    let targets: [ClipFeedItem]
    if let item {
      targets = selectedIDs.contains(item.id) ? selectedItems : [item]
    } else if !selectedIDs.isEmpty {
      targets = selectedItems
    } else {
      targets = focusedItem.map { [$0] } ?? []
    }
    if targets.count > 1 {
      pendingDeletion = targets
    } else {
      delete(targets)
    }
  }

  func confirmPendingDeletion() {
    if let targets = pendingDeletion { delete(targets) }
    pendingDeletion = nil
  }

  private func delete(_ targets: [ClipFeedItem]) {
    guard !targets.isEmpty else { return }
    let ids = Set(targets.map(\.id))
    // 焦点落到被删区域之后的第一条，没有就往前找。
    if let first = flatItems.firstIndex(where: { ids.contains($0.id) }) {
      let after = flatItems[first...].first { !ids.contains($0.id) }
      let before = flatItems[..<first].last
      focusedID = (after ?? before)?.id
    }
    var clipIDs: [UUID] = []
    var captureIDs: [UUID] = []
    for item in targets {
      switch item {
      case .clip(let record): clipIDs.append(record.id)
      case .capture(let record, _, _): captureIDs.append(record.id)
      }
    }
    if !clipIDs.isEmpty { store.delete(ids: clipIDs) }
    if !captureIDs.isEmpty {
      captures.remove(ids: captureIDs)
      captureIDs.forEach { store.setCaptureFavorite(false, id: $0) }
    }
    selectedIDs.subtract(ids)
    if let preview = previewItem, ids.contains(preview.id) { previewItem = nil }
    if let lightbox = lightboxItem, ids.contains(lightbox.id) { lightboxItem = nil }
  }

  func canOpenInEditor(_ item: ClipFeedItem) -> Bool {
    switch item {
    case .capture:
      return true
    case .clip(let record):
      return record.kind == .image || ClipVisualStyle.isVideo(item)
    }
  }

  func openInEditor(_ item: ClipFeedItem) {
    switch item {
    case .capture(let record, _, _):
      closeRequests.send()
      HistoryWindowController.shared.openItem(record)
    case .clip(let record) where record.kind == .image:
      guard let url = store.payloads.materializeShareableImageURL(
        id: record.id,
        createdAt: record.createdAt,
        fallbackFileURL: record.fileURLs.first
      ) else { return }
      closeRequests.send()
      AnnotateManager.shared.openAnnotation(url: url)
    case .clip:
      guard let videoURL = ClipVisualStyle.videoURL(of: item) else { return }
      closeRequests.send()
      VideoEditorManager.shared.openEditor(for: videoURL)
    }
  }

  func openLink(_ item: ClipFeedItem) {
    guard case .clip(let record) = item, record.kind == .link,
          let text = record.plainText?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
    let normalized = text.lowercased().hasPrefix("www.") ? "https://" + text : text
    if let url = URL(string: normalized) {
      closeRequests.send()
      NSWorkspace.shared.open(url)
    }
  }

  func togglePause() {
    monitor.isPaused.toggle()
  }

  func clearHistory() {
    store.clearAll(keepFavorites: true)
    isConfirmingClear = false
  }

  func requestClearHistory() {
    isConfirmingClear = true
  }

  /// 反馈画在被复制的卡片上，不弹全局 Toast：视线本来就在那张卡片上。
  func markCopied(_ item: ClipFeedItem) {
    SoundManager.playCopy()
    lastCopiedID = item.id
    copiedResetTask?.cancel()
    copiedResetTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 1_200_000_000)
      guard !Task.isCancelled else { return }
      self?.lastCopiedID = nil
    }
  }
}
