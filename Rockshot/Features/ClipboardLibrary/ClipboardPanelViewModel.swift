//
//  ClipboardPanelViewModel.swift
//  Rockshot
//
//  [INPUT]: ClipLibraryStore（剪贴 + 截图文字 + 截图收藏）、CaptureHistoryStore（截图）、ClipboardMonitor（暂停）、
//           ClipSmartQuery（斜杠 / app: / 尺寸令牌，内含 ClipSearchQuery）、ClipFeedCategory.memberships、
//           ClipPanelPointerTracker / ClipItemActionSink、ClipboardLibraryPreferences、ClipPasteService、FileRevealer
//  [OUTPUT]: ClipboardPanelViewModel
//  [POS]: 剪贴板面板的状态中心。把两张表合成一条 Feed（过滤已删除或磁盘失效文件，提供 reconcileDeletedFiles 后台磁盘扫描清理），
//         按分类、标签、来源与搜索过滤、按天分组，预计算 O(1) 渲染元数据（displayMetaByID / shortcutIndices）与焦点索引，
//         持有单窗口级悬停协调器（pointerTracker）、共享动作汇点（actionSink）、仅键盘触发的滚动流（scrollRequests）、
//         多选模式（isSelectionMode / selectedIDs）、快捷键循环状态（isHotkeyCycling）、确认弹框与预览/大图状态；
//         原生拖出与访达显示扩展在 ClipboardPanelViewModel+DragAndReveal.swift，粘贴栈与 AI 复制动作在 +PasteStack.swift。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ClipboardPanelViewModel: ObservableObject {
  // ------------------------------------------------------------
  // 输入状态
  // ------------------------------------------------------------

  @Published var category: ClipFeedCategory = .all {
    didSet {
      if oldValue != category, !isBatchUpdatingFilters {
        applyFilter(resetFocus: true)
      }
    }
  }
  @Published var queryText = "" {
    didSet {
      if oldValue != queryText, !isBatchUpdatingFilters {
        applyFilter(resetFocus: true)
      }
    }
  }
  /// 侧栏点选的标签。与 category、appFilter、搜索词同时生效。
  @Published var tagFilter: String? {
    didSet {
      if oldValue != tagFilter, !isBatchUpdatingFilters {
        applyFilter(resetFocus: true)
      }
    }
  }
  /// 来源 App 筛选，值为 bundle ID（没有时为 App 名）。
  @Published var appFilter: String? {
    didSet {
      if oldValue != appFilter, !isBatchUpdatingFilters {
        applyFilter(resetFocus: true)
      }
    }
  }
  @Published var layout: ClipPanelLayout {
    didSet {
      if oldValue != layout {
        pointerTracker.resetMountedCells()
        pointerTracker.updateListLayout(sections: sections, isListLayout: layout == .list)
      }
    }
  }
  /// 焦点 ID 存储在独立 pointerTracker 中：上下键移动焦点时零顶栏、零侧栏、零全表 ForEach 重算。
  var focusedID: UUID? {
    get { pointerTracker.focusedID }
    set {
      if pointerTracker.focusedID != newValue {
        pointerTracker.focusedID = newValue
      }
    }
  }
  @Published var previewItem: ClipFeedItem? {
    didSet { syncPointerSuppression() }
  }
  /// 图片大图（灯箱）。打开时左右键在当前结果的图片间切换。
  @Published var lightboxItem: ClipFeedItem? {
    didSet { syncPointerSuppression() }
  }
  @Published var tagEditorItem: ClipFeedItem? {
    didSet { syncPointerSuppression() }
  }
  @Published var isPinned = false
  /// 网格当前列数。视图按内容区宽度写入（ClipboardPanelGeometry.columns），上下键按它跳行。
  @Published var gridColumns = 3
  /// 多选集合。⌘ 点击切换、⇧ 点击连选、⌘A 全选、多选模式下普通单击切换；非空或开启多选模式时底部出现操作栏。
  @Published var selectedIDs: Set<UUID> = []
  /// 显式多选模式（顶栏切换或已选条目）。开启时单击卡片直接勾选而不触发复制。
  @Published var isSelectionMode = false
  /// 等待确认的批量删除。非 nil 时视图弹面板内确认框。
  @Published var pendingDeletion: [ClipFeedItem]? {
    didSet { syncPointerSuppression() }
  }
  /// 等待确认的清空历史。为 true 时视图弹面板内确认框。
  @Published var isConfirmingClear = false {
    didSet { syncPointerSuppression() }
  }
  /// 等待确认的仅清理外部图片。为 true 时视图弹面板内确认框。
  @Published var isConfirmingClearImages = false {
    didSet { syncPointerSuppression() }
  }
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
  @Published private(set) var lastCopiedID: UUID? {
    didSet {
      if inspectorSync.lastCopiedID != lastCopiedID {
        inspectorSync.lastCopiedID = lastCopiedID
      }
    }
  }

  /// 预计算的前 9 项快捷键序号（1...9）与渲染元数据，随 sections 同拍就绪，O(1) 读取。
  private(set) var shortcutIndices: [UUID: Int] = [:]
  private(set) var displayMetaByID: [UUID: ClipDisplayMeta] = [:]

  /// 单窗口级指针悬停与滚轮抑制器，避免视图树挂载数千个 NSTrackingArea。
  let pointerTracker = ClipPanelPointerTracker()
  /// 分栏检视器独立同步源：仅在复制/收藏/标签/条目刷新时触发检视栏重绘，方向键切焦点零列表开销。
  let inspectorSync = ClipInspectorSyncState()
  /// 全表共享引用动作汇点，零逐行闭包分配。
  private(set) lazy var actionSink = ClipItemActionSink(viewModel: self)

  /// 面板请求关闭（粘贴后、Esc）。由 ClipboardPanelController 订阅。
  let closeRequests = PassthroughSubject<Void, Never>()
  /// 仅键盘方向键导航与快捷键循环时发出的编程式滚动请求（鼠标点击条目绝不触发视口跳动）。
  let scrollRequests = PassthroughSubject<UUID, Never>()

  let store: ClipLibraryStore
  private let captures: CaptureHistoryStore
  let monitor: ClipboardMonitor
  var fileRevealer: ([URL]) -> Void
  private let indexCache = ClipFeedIndexCache()
  private var entries: [ClipFeedIndexedEntry] = []
  private var flatIndexByID: [UUID: Int] = [:]
  var cachedContextualHintsKey: UUID?
  var cachedContextualHintsEmpty: Bool?
  var cachedContextualHintsTitle: String?
  var cachedContextualHints: [(key: String, label: String)] = []
  /// ⇧ 连选的起点：最近一次普通点击或 ⌘ 点击的条目。
  private var selectionAnchorID: UUID?
  private var cancellables: Set<AnyCancellable> = []
  private var copiedResetTask: Task<Void, Never>?
  private var longClipSearchTask: Task<Void, Never>?
  private var longClipMatchesCache: (words: [String], ids: Set<UUID>) = ([], [])
  private var lastIncludeCaptures = ClipboardLibraryPreferences.includeCaptures()
  private var isBatchUpdatingFilters = false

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
      .combineLatest(store.$captureTags)
      .sink { [weak self] combined, captureTags in
        let (clips, captureRecords, texts, favoriteCaptureIDs) = combined
        self?.rebuildFeed(
          clips: clips,
          captureRecords: captureRecords,
          texts: texts,
          favoriteCaptureIDs: favoriteCaptureIDs,
          captureTags: captureTags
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
            favoriteCaptureIDs: self.store.favoriteCaptureIDs,
            captureTags: self.store.captureTags
          )
        }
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

  /// 磁盘存在性扫描放到后台：全表 stat 在主线程上会让 ⌘⇧V 随历史变长而越来越慢。
  /// 只有真扫到缺失才回主线程删条目并重建 feed；一切正常时零磁盘 I/O、不清可用性缓存。
  func reconcileDeletedFiles() {
    let captureSnapshots: [(id: UUID, path: String)] = captures.records
      .filter { !$0.isDeleted }
      .map { (id: $0.id, path: $0.filePath) }
    let clipSnapshots: [(id: UUID, paths: [String])] = store.records.compactMap { record in
      guard record.kind == .file else { return nil }
      let paths = record.fileURLs.map(\.path)
      guard !paths.isEmpty, !paths.contains(where: { $0.hasPrefix("/Volumes/") }) else { return nil }
      return (id: record.id, paths: paths)
    }
    Task.detached(priority: .utility) { [weak self] in
      let missingCaptureIDs = captureSnapshots
        .filter { !FileManager.default.fileExists(atPath: $0.path) }
        .map(\.id)
      let missingClipIDs = clipSnapshots
        .filter { !$0.paths.contains(where: { FileManager.default.fileExists(atPath: $0) }) }
        .map(\.id)
      guard !missingCaptureIDs.isEmpty || !missingClipIDs.isEmpty else { return }
      await MainActor.run {
        self?.applyReconciledDeletions(captureIDs: Set(missingCaptureIDs), clipIDs: Set(missingClipIDs))
      }
    }
  }

  private func applyReconciledDeletions(captureIDs: Set<UUID>, clipIDs: Set<UUID>) {
    // 后台扫描期间文件可能已恢复，落删除前只对疑似缺失的小集合复核。
    let missingCaptureIDs = captures.records
      .filter { captureIDs.contains($0.id) && !$0.isDeleted && !$0.fileExists }
      .map(\.id)
    let missingClipIDs = store.records
      .filter { clipIDs.contains($0.id) && !Self.isAvailableClip($0) }
      .map(\.id)
    guard !missingCaptureIDs.isEmpty || !missingClipIDs.isEmpty else { return }

    indexCache.invalidateFileAvailability()
    if !missingCaptureIDs.isEmpty {
      captures.remove(ids: missingCaptureIDs)
      for id in missingCaptureIDs {
        store.setCaptureFavorite(false, id: id)
        store.clearCaptureText(for: id)
      }
    }
    if !missingClipIDs.isEmpty {
      store.delete(ids: missingClipIDs)
    }
    rebuildFeed(
      clips: store.records,
      captureRecords: captures.records,
      texts: store.captureTexts,
      favoriteCaptureIDs: store.favoriteCaptureIDs,
      captureTags: store.captureTags
    )
  }

  private func rebuildFeed(
    clips: [ClipRecord],
    captureRecords: [CaptureHistoryRecord],
    texts: [UUID: String],
    favoriteCaptureIDs: Set<UUID>,
    captureTags: [UUID: String]
  ) {
    let includeCaptures = ClipboardLibraryPreferences.includeCaptures()
    if indexCache.tryUpdateInPlaceIfOrderAndIndexUnchanged(
      current: &entries,
      clips: clips,
      captureRecords: captureRecords,
      includeCaptures: includeCaptures,
      texts: texts,
      favoriteCaptureIDs: favoriteCaptureIDs,
      captureTags: captureTags
    ) {
      refreshVisibleItemsInPlace()
      return
    }

    entries = indexCache.buildEntries(
      clips: clips,
      captureRecords: captureRecords,
      includeCaptures: includeCaptures,
      texts: texts,
      favoriteCaptureIDs: favoriteCaptureIDs,
      captureTags: captureTags
    )

    var counts: [ClipFeedCategory: Int] = [:]
    var tags: [String: Int] = [:]
    var apps: [String: (title: String, count: Int)] = [:]
    var metaMap: [UUID: ClipDisplayMeta] = [:]
    metaMap.reserveCapacity(entries.count)
    for entry in entries {
      metaMap[entry.item.id] = entry.displayMeta
      for category in entry.categories { counts[category, default: 0] += 1 }
      for tag in entry.item.tags { tags[tag, default: 0] += 1 }
      if let key = entry.appKey {
        apps[key, default: (entry.item.sourceAppName ?? key, 0)].count += 1
      }
    }
    displayMetaByID = metaMap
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
    var freshByID: [UUID: ClipFeedIndexedEntry] = [:]
    freshByID.reserveCapacity(entries.count)
    for entry in entries {
      freshByID[entry.item.id] = entry
      displayMetaByID[entry.item.id] = entry.displayMeta
    }
    var didMutate = false
    var nextFlat = flatItems
    for i in nextFlat.indices {
      if let updated = freshByID[nextFlat[i].id]?.item, updated != nextFlat[i] {
        nextFlat[i] = updated
        didMutate = true
      }
    }
    guard didMutate else { return }
    flatItems = nextFlat
    var nextSections = sections
    for sIdx in nextSections.indices {
      var bucket = nextSections[sIdx].entries
      var bucketMutated = false
      for iIdx in bucket.indices {
        if let updated = freshByID[bucket[iIdx].id], updated != bucket[iIdx] {
          bucket[iIdx] = updated
          bucketMutated = true
        }
      }
      if bucketMutated {
        nextSections[sIdx] = ClipDaySection(id: nextSections[sIdx].id, title: nextSections[sIdx].title, entries: bucket)
      }
    }
    sections = nextSections
    pointerTracker.updateListLayout(sections: nextSections, isListLayout: layout == .list)
    inspectorSync.revision &+= 1
    if let preview = previewItem, let fresh = freshByID[preview.id]?.item {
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

  func displayMeta(for item: ClipFeedItem) -> ClipDisplayMeta {
    displayMetaByID[item.id] ?? ClipDisplayMeta.build(for: item)
  }

  func item(for id: UUID) -> ClipFeedItem? {
    guard let idx = flatIndexByID[id], flatItems.indices.contains(idx) else { return nil }
    return flatItems[idx]
  }

  func indexOfItem(id: UUID) -> Int? {
    flatIndexByID[id]
  }

  private func syncPointerSuppression() {
    pointerTracker.isSuppressed = previewItem != nil
      || lightboxItem != nil
      || tagEditorItem != nil
      || pendingDeletion != nil
      || isConfirmingClear
      || isConfirmingClearImages
  }

  private func scheduleAsyncLongClipSearch(words: [String]) {
    longClipSearchTask?.cancel()
    longClipSearchTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(120))
      guard let self, !Task.isCancelled else { return }
      guard ClipSmartQuery(self.queryText).base.highlightWords == words else { return }
      let matchedIDs = await self.store.matchingLongClipIDsAsync(containingAllWords: words)
      guard !Task.isCancelled, ClipSmartQuery(self.queryText).base.highlightWords == words else { return }
      let previousIDs = self.longClipMatchesCache.words == words ? self.longClipMatchesCache.ids : []
      self.longClipMatchesCache = (words, matchedIDs)
      if matchedIDs != previousIDs {
        self.applyFilter(resetFocus: false)
      }
    }
  }

  private func applyFilter(resetFocus: Bool) {
    let query = ClipSmartQuery(queryText)
    let wordStrings = query.base.highlightWords
    let hasTruncatedLongClips = !wordStrings.isEmpty && entries.contains { entry in
      if case .clip(let record) = entry.item,
         let plain = record.plainText,
         plain.unicodeScalars.count >= ClipRecord.inMemoryPlainTextMaxScalars {
        return true
      }
      return false
    }
    let longClipTextMatches: Set<UUID>
    if !hasTruncatedLongClips {
      longClipSearchTask?.cancel()
      longClipSearchTask = nil
      longClipMatchesCache = ([], [])
      longClipTextMatches = []
    } else if longClipMatchesCache.words == wordStrings {
      longClipTextMatches = longClipMatchesCache.ids
    } else {
      longClipTextMatches = []
      scheduleAsyncLongClipSearch(words: wordStrings)
    }

    let now = Date()
    var filteredEntries = entries.filter { [category, tagFilter, appFilter] entry in
      guard entry.categories.contains(category),
            (tagFilter.map { entry.item.tags.contains($0) } ?? true),
            (appFilter.map { $0 == entry.appKey } ?? true) else {
        return false
      }
      if query.isEmpty {
        return true
      }
      if query.matches(
        entry.item,
        foldedText: entry.foldedText,
        categories: entry.categories,
        typeNames: entry.typeNames,
        now: now
      ) {
        return true
      }
      // 内存仅保留长文本前 4096 标量；后台防抖查询命中超长文本尾部后异步合并补回，主线程按键 0ms DB 阻塞。
      if hasTruncatedLongClips,
         case .clip(let record) = entry.item,
         (record.plainText?.unicodeScalars.count ?? 0) >= ClipRecord.inMemoryPlainTextMaxScalars,
         longClipTextMatches.contains(record.id) {
        let nonWordQuery = ClipSmartQuery(
          base: ClipSearchQuery(tokens: query.base.tokens.filter {
            if case .word = $0 { return false }
            return true
          }),
          filters: query.filters
        )
        return nonWordQuery.matches(
          entry.item,
          foldedText: entry.foldedText,
          categories: entry.categories,
          typeNames: entry.typeNames,
          now: now
        )
      }
      return false
    }
    if category == .frequent {
      filteredEntries.sort { lhs, rhs in
        if lhs.item.useCount != rhs.item.useCount {
          return lhs.item.useCount > rhs.item.useCount
        }
        if lhs.item.lastUsedAt != rhs.item.lastUsedAt {
          return lhs.item.lastUsedAt > rhs.item.lastUsedAt
        }
        return lhs.item.date > rhs.item.date
      }
    }

    var items: [ClipFeedItem] = []
    items.reserveCapacity(filteredEntries.count)
    var indexByID: [UUID: Int] = [:]
    indexByID.reserveCapacity(filteredEntries.count)
    var shortcuts: [UUID: Int] = [:]
    shortcuts.reserveCapacity(min(9, filteredEntries.count))

    for (idx, entry) in filteredEntries.enumerated() {
      items.append(entry.item)
      indexByID[entry.id] = idx
      if idx < 9 {
        shortcuts[entry.id] = idx + 1
      }
    }

    flatIndexByID = indexByID
    shortcutIndices = shortcuts
    flatItems = items
    let grouped = category == .frequent
      ? ClipDaySection.frequentGroup(filteredEntries, title: L10n.ClipboardLibrary.categoryFrequentSectionTitle)
      : ClipDaySection.group(filteredEntries)
    sections = grouped
    pointerTracker.syncValidFeedIDs(Set(indexByID.keys), resetGeometry: false)
    pointerTracker.updateListLayout(sections: grouped, isListLayout: layout == .list)
    pointerTracker.scheduleHoverRefresh()
    inspectorSync.revision &+= 1

    if resetFocus || focusedID.map({ indexByID[$0] == nil }) ?? true {
      focusedID = items.first?.id
    }
    if !selectedIDs.isEmpty {
      selectedIDs = selectedIDs.filter { indexByID[$0] != nil }
    }
    if let preview = previewItem, let pIdx = indexByID[preview.id] {
      previewItem = items[pIdx]
    }
    if let lightbox = lightboxItem, indexByID[lightbox.id] == nil { lightboxItem = nil }
  }

  static func groupByDay(_ items: [ClipFeedItem], calendar: Calendar = .current, now: Date = Date()) -> [ClipDaySection] {
    ClipDaySection.group(items.map(ClipFeedIndexedEntry.makeFallback(for:)), calendar: calendar, now: now)
  }

  static func dayTitle(_ day: Date, calendar: Calendar, now: Date) -> String {
    ClipDaySection.dayTitle(day, calendar: calendar, now: now)
  }

  /// 搜索框、标签、来源任一生效。
  var hasActiveFilter: Bool {
    !queryText.isEmpty || tagFilter != nil || appFilter != nil
  }

  func clearFilters() {
    guard hasActiveFilter else { return }
    isBatchUpdatingFilters = true
    queryText = ""
    tagFilter = nil
    appFilter = nil
    isBatchUpdatingFilters = false
    applyFilter(resetFocus: true)
  }

  // ============================================================
  // MARK: - Focus & navigation
  // ============================================================

  var focusedItem: ClipFeedItem? {
    guard let focusedID else { return flatItems.first }
    if let idx = flatIndexByID[focusedID], flatItems.indices.contains(idx) {
      return flatItems[idx]
    }
    return flatItems.first { $0.id == focusedID }
  }

  enum Direction { case up, down, left, right }

  /// `extend` 为 true（⇧ + 方向键）时，把经过的条目加入多选。
  func moveFocus(_ direction: Direction, extend: Bool = false) {
    guard !flatItems.isEmpty else { return }
    let index = focusedID.flatMap { flatIndexByID[$0] } ?? 0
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
    let targetID = flatItems[target].id
    focusedID = targetID
    if previewItem != nil { previewItem = flatItems[target] }
    scrollRequests.send(targetID)
  }

  /// Moves focus linearly across `flatItems` (used by hold/repeat shortcut cycling); wraps around when `wrap` is true.
  func stepFocusLinear(by delta: Int, wrap: Bool = true) {
    guard !flatItems.isEmpty else { return }
    let current = focusedID.flatMap { flatIndexByID[$0] } ?? 0
    let count = flatItems.count
    let next = wrap
      ? ((current + delta) % count + count) % count
      : min(max(current + delta, 0), count - 1)
    let targetID = flatItems[next].id
    focusedID = targetID
    if previewItem != nil { previewItem = flatItems[next] }
    scrollRequests.send(targetID)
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
    let ids = section.entries.map(\.id)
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
    guard !selectedIDs.isEmpty, !section.entries.isEmpty, selectedIDs.count >= section.entries.count else {
      return false
    }
    return section.entries.allSatisfy { selectedIDs.contains($0.id) }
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
      case .capture(let record, _, _, _):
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
    if ok {
      markCopied(item)
    } else if !DatabaseManager.isRunningUnderXCTest {
      AppToastManager.shared.show(
        message: "原内容已失效，无法复制",
        style: .warning,
        duration: 1.6,
        variant: .compact
      )
    }
    return ok
  }

  func copy(_ item: ClipFeedItem, transform: ClipTextTransform) {
    if ClipPasteService.copyTransformed(item, transform: transform) { markCopied(item) }
  }

  /// 将当前系统剪贴板内容显式粘贴入库（⌘V / ⌘⇧V）。
  /// 绕过暂停采集、启动前旧内容与应用过滤，但仍拒绝密码管理器 ConcealedType 与远程剪贴板。
  @discardableResult
  func pasteFromSystemClipboard(pasteboard: NSPasteboard = .general) -> Bool {
    let types = Set(pasteboard.types ?? [])
    let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    guard !types.isEmpty,
          !types.contains(concealedType),
          types.isDisjoint(with: AutomationClipboardWatcher.remoteClipboardTypes)
    else { return false }

    guard let snapshot = ClipboardSnapshotReader.read(from: pasteboard, sourceApp: nil) else {
      return false
    }
    let trimmedText = snapshot.plainText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !snapshot.fileURLs.isEmpty || snapshot.hasImageData || !trimmedText.isEmpty else {
      return false
    }

    let existingIDs = Set(store.records.map(\.id))
    guard let record = store.ingest(snapshot) else { return false }
    let wasPromoted = existingIDs.contains(record.id)

    monitor.syncChangeCount(from: pasteboard)
    rebuildFeed(
      clips: store.records,
      captureRecords: captures.records,
      texts: store.captureTexts,
      favoriteCaptureIDs: store.favoriteCaptureIDs,
      captureTags: store.captureTags
    )
    if flatIndexByID[record.id] == nil {
      if category != .all { category = .all }
      if hasActiveFilter { clearFilters() }
      applyFilter(resetFocus: false)
    }
    focusedID = record.id
    scrollRequests.send(record.id)

    if !DatabaseManager.isRunningUnderXCTest {
      AppToastManager.shared.show(
        message: wasPromoted
          ? L10n.ClipboardLibrary.pastedPromotedToast
          : L10n.ClipboardLibrary.pastedIntoLibraryToast,
        style: .info,
        duration: 1.6,
        variant: .compact
      )
    }
    return true
  }

  func toggleFavorite(_ item: ClipFeedItem? = nil) {
    if item == nil, !selectedIDs.isEmpty { toggleFavoriteSelection(); return }
    guard let target = item ?? focusedItem else { return }
    switch target {
    case .clip(let record):
      store.toggleFavorite(id: record.id)
    case .capture(let record, _, _, _):
      store.toggleCaptureFavorite(id: record.id)
    }
  }

  func setTags(_ tags: [String], for item: ClipFeedItem) {
    switch item {
    case .clip(let record):
      store.setTags(tags, for: record.id)
    case .capture(let record, _, _, _):
      store.setCaptureTags(tags, for: record.id)
    }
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
      case .capture(let record, _, _, _): captureIDs.append(record.id)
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
    case .capture(let record, _, _, _):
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
          let text = ClipPasteService.plainText(of: item)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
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
