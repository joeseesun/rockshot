//
//  ClipLibraryStore.swift
//  Rockshot
//
//  [INPUT]: DatabaseManager 的 dbPool（clipRecord / clipRecordFTS / captureTextIndex / captureFavorite 表）；
//           ClipPayloadStore；ClipClassifier；ClipboardLibraryPreferences；DiagnosticLogger
//  [OUTPUT]: ClipLibraryStore（@Published records 内存正文截断至 4096 标量 / captureTexts / favoriteCaptureIDs，fullPlainText(for:) 与 matchingLongClipIDs(containingAllWords:) 按需查 SQLite、fetchRecords() 全文、同步/异步入库、SQL 先判历史合并 compactSemanticTextDuplicates、FTS5 检索、复用计数、收藏、标签、删除、仅清图片、enforceRetentionDays、按 id 投影 sweep 及条数/磁盘配额策略）
//  [POS]: ClipboardLibrary 服务的唯一写入口。ClipboardMonitor 调 ingest / ingestAsync，
//         面板经由它改收藏/标签/删除/清理，ClipOCRIndexer 经由它回写识别文字。
//         内存状态随本类每次写事务 O(1) 原地同步，避免每次微改触发全表重查与解码；外部直写数据库时经 refreshRecords 对账同步。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Combine
import Foundation
import GRDB
import os.log

private let logger = Logger(subsystem: "Rockshot", category: "ClipLibraryStore")

extension Notification.Name {
  /// 新剪贴入库后发出，object 为 ClipRecord 的 id。OCR 索引器监听它。
  static let clipLibraryDidIngest = Notification.Name("clipLibraryDidIngest")
}

/// 线程安全的在途入库 UUID 登记表，防止后台 `payloads.save` 与 `record.insert` 之间被 `sweep()` 误当孤儿目录清理。
private final class InFlightClipIngestRegistry: @unchecked Sendable {
  private let lock = NSLock()
  private var ids: Set<UUID> = []

  nonisolated func insert(_ id: UUID) {
    lock.lock()
    ids.insert(id)
    lock.unlock()
  }

  nonisolated func remove(_ id: UUID) {
    lock.lock()
    ids.remove(id)
    lock.unlock()
  }

  nonisolated func snapshot() -> Set<UUID> {
    lock.lock()
    let copy = ids
    lock.unlock()
    return copy
  }
}

@MainActor
final class ClipLibraryStore: ObservableObject {
  static let shared = ClipLibraryStore()

  private static let ingestIOQueue = DispatchQueue(
    label: "ai.qiaomu.rockshot.clip.ingest",
    qos: .userInitiated
  )

  /// 单条记录的使用计数变更，供订阅方按需 O(1) 感知，无需复制并重发整张 @Published records 数组。
  let recordUsageDidUpdate = PassthroughSubject<(id: UUID, lastUsedAt: Date), Never>()

  @Published private(set) var records: [ClipRecord] = []
  /// 截图 id → 识别文字。
  @Published private(set) var captureTexts: [UUID: String] = [:]
  /// 已收藏的截图 id 集合。
  @Published private(set) var favoriteCaptureIDs: Set<UUID> = []
  /// 截图 id → 规范化标签存储串（与 ClipRecord.tagsStorage 同构）。
  @Published private(set) var captureTags: [UUID: String] = [:]

  let payloads: ClipPayloadStore
  private let inFlightIngests = InFlightClipIngestRegistry()
  private let defaults: UserDefaults
  private var dbPool: DatabasePool?
  /// 单写连接上的最近同步 totalChangesCount，用于零开销判断是否有外部直写事务。
  private var syncedWriterChangesCount: Int?

  init(dbPool: DatabasePool? = nil, payloads: ClipPayloadStore? = nil, defaults: UserDefaults = .standard) {
    self.payloads = payloads ?? .shared
    self.defaults = defaults
    if let dbPool {
      self.dbPool = dbPool
    } else {
      do {
        self.dbPool = try DatabaseManager.shared().dbPool
      } catch {
        logger.error("Clipboard library disabled; database unavailable: \(error.localizedDescription)")
        DiagnosticLogger.shared.logError(.clipboard, error, "Clipboard library database unavailable")
      }
    }
    loadInitialState()
  }

  // ============================================================
  // MARK: - State Loading & Reconciliation
  // ============================================================

  private static let inMemorySnapshotSelectSQL = """
    SELECT id, kind, title,
           CASE WHEN length(plainText) > \(ClipRecord.inMemoryPlainTextMaxScalars)
                THEN substr(plainText, 1, \(ClipRecord.inMemoryPlainTextMaxScalars))
                ELSE plainText END AS plainText,
           ocrText, contentHash, sourceAppBundleID, sourceAppName, createdAt, lastUsedAt,
           useCount, isFavorite, tagsStorage, byteSize, imageWidth, imageHeight, filePaths
    FROM clipRecord
    ORDER BY createdAt DESC
    """

  private static func readFullSnapshot(
    from dbPool: DatabasePool
  ) throws -> ([ClipRecord], [UUID: String], Set<UUID>, [UUID: String]) {
    try dbPool.read { db in
      let fetchedRecords = try ClipRecord.fetchAll(db, sql: inMemorySnapshotSelectSQL)
      var textMap: [UUID: String] = [:]
      for row in try Row.fetchAll(db, sql: "SELECT captureID, text FROM captureTextIndex") {
        if let id: UUID = row["captureID"] { textMap[id] = row["text"] }
      }
      var favIDs: Set<UUID> = []
      for row in try Row.fetchAll(db, sql: "SELECT captureID FROM captureFavorite") {
        if let id: UUID = row["captureID"] { favIDs.insert(id) }
      }
      var tagMap: [UUID: String] = [:]
      if try db.tableExists("captureTag") {
        for row in try Row.fetchAll(db, sql: "SELECT captureID, tagsStorage FROM captureTag") {
          if let id: UUID = row["captureID"], let storage: String = row["tagsStorage"], !storage.isEmpty {
            tagMap[id] = storage
          }
        }
      }
      return (fetchedRecords, textMap, favIDs, tagMap)
    }
  }

  /// 读取完整未截断的正文：短文本 O(1) 直出内存副本，超长文本按主键从 SQLite 按需读回。
  func fullPlainText(for id: UUID) -> String? {
    let cached = records.first { $0.id == id }?.plainText
    if let cached, cached.unicodeScalars.count < ClipRecord.inMemoryPlainTextMaxScalars {
      return cached
    }
    guard let dbPool else { return cached }
    if let full = try? dbPool.read({ db in
      try String.fetchOne(db, sql: "SELECT plainText FROM clipRecord WHERE id = ?", arguments: [id])
    }) {
      return full
    }
    return cached
  }

  /// 对内存截断的超长文本（>4096 标量）执行库内全词匹配，确保搜索不漏掉超长文本尾部命中。
  func matchingLongClipIDs(containingAllWords words: [String]) -> Set<UUID> {
    guard let dbPool, !words.isEmpty else { return [] }
    return Self.queryMatchingLongClipIDs(in: dbPool, words: words)
  }

  /// 后台异步查询超长文本尾部匹配 ID，避免按键搜索期间在主线程同步扫描多 MB 文本列。
  func matchingLongClipIDsAsync(containingAllWords words: [String]) async -> Set<UUID> {
    guard let dbPool, !words.isEmpty else { return [] }
    return await Task.detached(priority: .userInitiated) {
      Self.queryMatchingLongClipIDs(in: dbPool, words: words)
    }.value
  }

  private nonisolated static func queryMatchingLongClipIDs(
    in dbPool: DatabasePool,
    words: [String]
  ) -> Set<UUID> {
    let predicates = Array(repeating: "instr(lower(plainText), lower(?)) > 0", count: words.count)
      .joined(separator: " AND ")
    let sql = """
      SELECT id FROM clipRecord
      WHERE plainText IS NOT NULL
        AND length(plainText) > ?
        AND \(predicates)
      """
    var args: [DatabaseValueConvertible] = [ClipRecord.inMemoryPlainTextMaxScalars]
    args.append(contentsOf: words)
    let ids = try? dbPool.read { db in
      try UUID.fetchAll(db, sql: sql, arguments: StatementArguments(args))
    }
    return Set(ids ?? [])
  }

  private func loadInitialState() {
    guard let dbPool else { return }
    do {
      let snapshot = try Self.readFullSnapshot(from: dbPool)
      records = snapshot.0
      captureTexts = snapshot.1
      favoriteCaptureIDs = snapshot.2
      captureTags = snapshot.3
      syncedWriterChangesCount = currentWriterChangesCount()
      compactSemanticTextDuplicates()
    } catch {
      logger.error("Initial clip state load failed: \(error.localizedDescription)")
    }
  }

  /// 首载时直接在 SQLite 内分组查找重复纯文本，无重复时零 Swift 字符串分配；有重复时读出完整记录合并。
  @discardableResult
  func compactSemanticTextDuplicates() -> Int {
    guard let dbPool, records.count >= 2 else { return 0 }

    let duplicateGroups: [[ClipRecord]]
    do {
      duplicateGroups = try dbPool.read { db in
        let duplicateTexts = try String.fetchAll(
          db,
          sql: """
            SELECT plainText FROM clipRecord
            WHERE filePaths IS NULL
              AND kind NOT IN (?, ?)
              AND plainText IS NOT NULL
              AND plainText != ''
            GROUP BY plainText
            HAVING COUNT(*) >= 2
            """,
          arguments: [ClipKind.image.rawValue, ClipKind.file.rawValue]
        )
        guard !duplicateTexts.isEmpty else { return [] }
        return try duplicateTexts.map { plain in
          try ClipRecord
            .filter(
              Column("filePaths") == nil
                && Column("kind") != ClipKind.image.rawValue
                && Column("kind") != ClipKind.file.rawValue
                && Column("plainText") == plain
            )
            .order(Column("createdAt").desc)
            .fetchAll(db)
        }.filter { $0.count >= 2 }
      }
    } catch {
      logger.error("Semantic text duplicate query failed: \(error.localizedDescription)")
      return 0
    }

    guard !duplicateGroups.isEmpty else { return 0 }

    var updatedSurvivors: [ClipRecord] = []
    var duplicateIDsToDelete: [UUID] = []

    for group in duplicateGroups {
      var survivor = group[0]
      let duplicates = Array(group.dropFirst())
      survivor.useCount += duplicates.reduce(0) { $0 + $1.useCount + 1 }
      survivor.isFavorite = group.contains(where: \.isFavorite)
      survivor.tagsStorage = ClipRecord.encodeTags(group.flatMap(\.tags))
      if let plain = survivor.plainText {
        survivor.contentHash = ClipboardSnapshot.semanticTextHash(for: plain)
      }
      if let maxUsed = group.map(\.lastUsedAt).max(), maxUsed > survivor.lastUsedAt {
        survivor.lastUsedAt = maxUsed
      }
      if survivor.ocrText == nil {
        survivor.ocrText = group.compactMap(\.ocrText).first
      }
      updatedSurvivors.append(survivor)
      duplicateIDsToDelete.append(contentsOf: duplicates.map(\.id))
    }

    guard !duplicateIDsToDelete.isEmpty else { return 0 }

    do {
      var writerChanges = 0
      try dbPool.write { db in
        _ = try ClipRecord.deleteAll(db, ids: duplicateIDsToDelete)
        for survivor in updatedSurvivors {
          try survivor.update(db)
        }
        writerChanges = db.totalChangesCount
      }
      duplicateIDsToDelete.forEach(payloads.delete)

      let deletedSet = Set(duplicateIDsToDelete)
      let survivorByID = Dictionary(uniqueKeysWithValues: updatedSurvivors.map { ($0.id, $0.trimmedForInMemoryStore()) })
      records = records.compactMap { rec in
        if deletedSet.contains(rec.id) { return nil }
        return survivorByID[rec.id] ?? rec
      }
      syncedWriterChangesCount = writerChanges
      return duplicateIDsToDelete.count
    } catch {
      logger.error("Semantic text duplicate compaction failed: \(error.localizedDescription)")
      return 0
    }
  }

  private func currentWriterChangesCount() -> Int? {
    guard let dbPool else { return nil }
    return try? dbPool.writeWithoutTransaction { db in db.totalChangesCount }
  }

  func fetchRecords() throws -> [ClipRecord] {
    guard let dbPool else { return [] }
    return try dbPool.read { db in try ClipRecord.order(Column("createdAt").desc).fetchAll(db) }
  }

  func refreshRecords() {
    guard let dbPool else { return }
    if let synced = syncedWriterChangesCount,
       let current = currentWriterChangesCount(),
       synced == current {
      return
    }
    do {
      let snapshot = try Self.readFullSnapshot(from: dbPool)
      syncedWriterChangesCount = currentWriterChangesCount()
      if snapshot.0 != records { records = snapshot.0 }
      if snapshot.1 != captureTexts { captureTexts = snapshot.1 }
      if snapshot.2 != favoriteCaptureIDs { favoriteCaptureIDs = snapshot.2 }
      if snapshot.3 != captureTags { captureTags = snapshot.3 }
    } catch {
      logger.error("Clip state refresh failed: \(error.localizedDescription)")
    }
  }

  // ============================================================
  // MARK: - Ingest
  // ============================================================

  /// 入库一次剪贴。内容相同的旧记录会被“顶到最前”，而不是新增一条。
  @discardableResult
  func ingest(_ snapshot: ClipboardSnapshot, now: Date = Date()) -> ClipRecord? {
    guard let dbPool else { return nil }
    let hash = snapshot.contentHash

    do {
      if let existing = try promoteExistingIfMatched(hash: hash, snapshot: snapshot, now: now, in: dbPool) {
        enforceRetentionDays(now: now)
        return existing
      }

      let id = UUID()
      let kind = ClipClassifier.classify(snapshot)
      inFlightIngests.insert(id)
      defer { inFlightIngests.remove(id) }
      let persistedBytes = try payloads.save(snapshot, id: id)

      let record = Self.buildRecord(
        id: id,
        kind: kind,
        hash: hash,
        snapshot: snapshot,
        persistedBytes: persistedBytes,
        now: now
      )
      var writerChanges = 0
      try dbPool.write { db in
        try record.insert(db)
        writerChanges = db.totalChangesCount
      }
      insertMaintainingCreatedAtOrder(record)
      syncedWriterChangesCount = writerChanges
      enforceRetentionDays(now: now)
      enforceMaxCount()
      enforceStorageQuota()
      NotificationCenter.default.post(name: .clipLibraryDidIngest, object: id)
      DiagnosticLogger.shared.log(
        .debug, .clipboard, "Clip ingested",
        context: ["kind": kind.rawValue, "bytes": "\(persistedBytes)"]
      )
      return record
    } catch {
      logger.error("Clip ingest failed: \(error.localizedDescription)")
      DiagnosticLogger.shared.logError(.clipboard, error, "Clip ingest failed")
      return nil
    }
  }

  /// 大载荷异步入库：哈希计算、载荷写盘与缩略图生成移至后台队列，主线程阻塞低于 1ms。
  func ingestAsync(_ snapshot: ClipboardSnapshot, now: Date = Date()) {
    guard let dbPool else { return }
    let payloads = self.payloads
    let inFlight = self.inFlightIngests
    Self.ingestIOQueue.async { [weak self] in
      let hash = snapshot.contentHash
      let existingHit: Bool = (try? dbPool.read { db in
        try Self.findMatchingExistingRecord(hash: hash, snapshot: snapshot, in: db) != nil
      }) ?? false

      if existingHit {
        Task { @MainActor [weak self] in
          guard let self, let pool = self.dbPool else { return }
          _ = try? self.promoteExistingIfMatched(hash: hash, snapshot: snapshot, now: now, in: pool)
          self.enforceRetentionDays(now: now)
        }
        return
      }

      let id = UUID()
      let kind = ClipClassifier.classify(snapshot)
      inFlight.insert(id)
      defer { inFlight.remove(id) }
      do {
        let persistedBytes = try payloads.save(snapshot, id: id)
        let record = Self.buildRecord(
          id: id,
          kind: kind,
          hash: hash,
          snapshot: snapshot,
          persistedBytes: persistedBytes,
          now: now
        )
        var preChanges = 0
        var postChanges = 0
        try dbPool.write { db in
          preChanges = db.totalChangesCount
          try record.insert(db)
          postChanges = db.totalChangesCount
        }
        Task { @MainActor [weak self] in
          guard let self else { return }
          if self.syncedWriterChangesCount == preChanges {
            self.insertMaintainingCreatedAtOrder(record)
            self.syncedWriterChangesCount = postChanges
          } else {
            self.syncedWriterChangesCount = nil
            self.refreshRecords()
          }
          self.enforceRetentionDays(now: now)
          self.enforceMaxCount()
          self.enforceStorageQuota()
          NotificationCenter.default.post(name: .clipLibraryDidIngest, object: id)
          DiagnosticLogger.shared.log(
            .debug, .clipboard, "Clip ingested (async)",
            context: ["kind": kind.rawValue, "bytes": "\(persistedBytes)"]
          )
        }
      } catch {
        payloads.delete(id: id)
        DiagnosticLogger.shared.logError(.clipboard, error, "Async clip ingest failed")
      }
    }
  }

  private nonisolated static func findMatchingExistingRecord(
    hash: String,
    snapshot: ClipboardSnapshot,
    in db: Database
  ) throws -> ClipRecord? {
    if let byHash = try ClipRecord.filter(Column("contentHash") == hash).order(Column("createdAt").desc).fetchOne(db) {
      return byHash
    }
    if snapshot.fileURLs.isEmpty,
       !snapshot.hasImageData,
       let plain = snapshot.plainText,
       !plain.isEmpty {
      return try ClipRecord
        .filter(
          Column("filePaths") == nil
            && Column("kind") != ClipKind.image.rawValue
            && Column("kind") != ClipKind.file.rawValue
            && Column("plainText") == plain
        )
        .order(Column("createdAt").desc)
        .fetchOne(db)
    }
    return nil
  }

  private func promoteExistingIfMatched(
    hash: String,
    snapshot: ClipboardSnapshot,
    now: Date,
    in dbPool: DatabasePool
  ) throws -> ClipRecord? {
    guard var existing = try dbPool.read({ db in
      try Self.findMatchingExistingRecord(hash: hash, snapshot: snapshot, in: db)
    }) else {
      return nil
    }
    existing.createdAt = now
    existing.lastUsedAt = now
    existing.useCount += 1
    existing.contentHash = hash
    existing.sourceAppBundleID = snapshot.sourceAppBundleID ?? existing.sourceAppBundleID
    existing.sourceAppName = snapshot.sourceAppName ?? existing.sourceAppName
    if snapshot.hasRichText {
      if let persistedBytes = try? payloads.save(snapshot, id: existing.id) {
        existing.byteSize = persistedBytes
      }
      existing.kind = ClipClassifier.classify(snapshot)
    }
    var writerChanges = 0
    try dbPool.write { db in
      try existing.update(db)
      writerChanges = db.totalChangesCount
    }
    if let index = records.firstIndex(where: { $0.id == existing.id }) {
      records.remove(at: index)
    }
    insertMaintainingCreatedAtOrder(existing)
    syncedWriterChangesCount = writerChanges
    return existing
  }

  private func insertMaintainingCreatedAtOrder(_ record: ClipRecord) {
    let trimmed = record.trimmedForInMemoryStore()
    if let first = records.first, trimmed.createdAt < first.createdAt {
      let index = records.firstIndex { $0.createdAt <= trimmed.createdAt } ?? records.endIndex
      records.insert(trimmed, at: index)
    } else {
      records.insert(trimmed, at: 0)
    }
  }

  private nonisolated static func buildRecord(
    id: UUID,
    kind: ClipKind,
    hash: String,
    snapshot: ClipboardSnapshot,
    persistedBytes: Int64? = nil,
    now: Date
  ) -> ClipRecord {
    ClipRecord(
      id: id,
      kind: kind,
      title: ClipTitleBuilder.title(for: snapshot, kind: kind),
      plainText: snapshot.fileURLs.isEmpty ? snapshot.plainText : nil,
      ocrText: nil,
      contentHash: hash,
      sourceAppBundleID: snapshot.sourceAppBundleID,
      sourceAppName: snapshot.sourceAppName,
      createdAt: now,
      lastUsedAt: now,
      useCount: 0,
      isFavorite: false,
      tagsStorage: "",
      byteSize: persistedBytes ?? snapshot.totalBytes,
      imageWidth: snapshot.imageSize.map { Int($0.width) },
      imageHeight: snapshot.imageSize.map { Int($0.height) },
      filePaths: snapshot.fileURLs.isEmpty ? nil : snapshot.fileURLs.map(\.path).joined(separator: "\n")
    )
  }

  // ============================================================
  // MARK: - Mutations
  // ============================================================

  func markUsed(id: UUID, now: Date = Date()) {
    guard let dbPool else { return }
    do {
      var writerChanges = 0
      try dbPool.write { db in
        try db.execute(
          sql: "UPDATE clipRecord SET lastUsedAt = ?, useCount = useCount + 1 WHERE id = ?",
          arguments: [now, id]
        )
        writerChanges = db.totalChangesCount
      }
      syncedWriterChangesCount = writerChanges
      if let index = records.firstIndex(where: { $0.id == id }) {
        var updated = records[index]
        updated.lastUsedAt = now
        updated.useCount += 1
        records[index] = updated
      }
      recordUsageDidUpdate.send((id: id, lastUsedAt: now))
      AppIconManager.shared.recordClipReuse(date: now)
    } catch {
      logger.error("Clip markUsed failed: \(error.localizedDescription)")
    }
  }

  func toggleFavorite(id: UUID) {
    update(id: id) { $0.isFavorite.toggle() }
  }

  func toggleCaptureFavorite(id: UUID, now: Date = Date()) {
    setCaptureFavorite(!favoriteCaptureIDs.contains(id), id: id, now: now)
  }

  func setCaptureFavorite(_ isFavorite: Bool, id: UUID, now: Date = Date()) {
    guard let dbPool else { return }
    do {
      var writerChanges = 0
      try dbPool.write { db in
        if isFavorite {
          try db.execute(
            sql: "INSERT OR REPLACE INTO captureFavorite (captureID, createdAt) VALUES (?, ?)",
            arguments: [id, now]
          )
        } else {
          try db.execute(
            sql: "DELETE FROM captureFavorite WHERE captureID = ?",
            arguments: [id]
          )
        }
        writerChanges = db.totalChangesCount
      }
      syncedWriterChangesCount = writerChanges
      if isFavorite {
        favoriteCaptureIDs.insert(id)
      } else {
        favoriteCaptureIDs.remove(id)
      }
    } catch {
      logger.error("Capture favorite update failed: \(error.localizedDescription)")
      DiagnosticLogger.shared.logError(.clipboard, error, "Capture favorite update failed")
    }
  }

  func setTags(_ tags: [String], for id: UUID) {
    update(id: id) { $0.tagsStorage = ClipRecord.encodeTags(tags) }
  }

  func setCaptureTags(_ tags: [String], for id: UUID, now: Date = Date()) {
    guard let dbPool else { return }
    let encoded = ClipRecord.encodeTags(tags)
    do {
      var writerChanges = 0
      try dbPool.write { db in
        if encoded.isEmpty {
          try db.execute(
            sql: "DELETE FROM captureTag WHERE captureID = ?",
            arguments: [id]
          )
        } else {
          try db.execute(
            sql: "INSERT OR REPLACE INTO captureTag (captureID, tagsStorage, updatedAt) VALUES (?, ?, ?)",
            arguments: [id, encoded, now]
          )
        }
        writerChanges = db.totalChangesCount
      }
      syncedWriterChangesCount = writerChanges
      if encoded.isEmpty {
        captureTags.removeValue(forKey: id)
      } else {
        captureTags[id] = encoded
      }
    } catch {
      logger.error("Capture tags update failed: \(error.localizedDescription)")
      DiagnosticLogger.shared.logError(.clipboard, error, "Capture tags update failed")
    }
  }

  func setOCRText(_ text: String, for id: UUID) {
    update(id: id) { $0.ocrText = text }
  }

  func setCaptureText(_ text: String, for captureID: UUID, now: Date = Date()) {
    guard let dbPool else { return }
    do {
      var writerChanges = 0
      try dbPool.write { db in
        try db.execute(
          sql: "INSERT OR REPLACE INTO captureTextIndex (captureID, text, indexedAt) VALUES (?, ?, ?)",
          arguments: [captureID, text, now]
        )
        writerChanges = db.totalChangesCount
      }
      syncedWriterChangesCount = writerChanges
      captureTexts[captureID] = text
    } catch {
      logger.error("Capture text write failed: \(error.localizedDescription)")
    }
  }

  func clearCaptureText(for captureID: UUID) {
    captureTexts.removeValue(forKey: captureID)
    guard let dbPool else { return }
    do {
      var writerChanges = 0
      try dbPool.write { db in
        try db.execute(
          sql: "DELETE FROM captureTextIndex WHERE captureID = ?",
          arguments: [captureID]
        )
        writerChanges = db.totalChangesCount
      }
      syncedWriterChangesCount = writerChanges
    } catch {
      logger.error("Capture text clear failed: \(error.localizedDescription)")
    }
  }

  private func update(id: UUID, _ mutate: (inout ClipRecord) -> Void) {
    guard let dbPool else { return }
    do {
      var updatedRecord: ClipRecord?
      var writerChanges = 0
      try dbPool.write { db in
        guard var record = try ClipRecord.fetchOne(db, id: id) else { return }
        mutate(&record)
        try record.update(db)
        updatedRecord = record
        writerChanges = db.totalChangesCount
      }
      if let updatedRecord {
        if let index = records.firstIndex(where: { $0.id == id }) {
          records[index] = updatedRecord.trimmedForInMemoryStore()
        } else {
          records = try dbPool.read { db in
            try ClipRecord.fetchAll(db, sql: Self.inMemorySnapshotSelectSQL)
          }
        }
        syncedWriterChangesCount = writerChanges
      }
    } catch {
      logger.error("Clip update failed: \(error.localizedDescription)")
      DiagnosticLogger.shared.logError(.clipboard, error, "Clip update failed")
    }
  }

  func delete(ids: [UUID]) {
    guard let dbPool, !ids.isEmpty else { return }
    let idSet = Set(ids)
    do {
      var writerChanges = 0
      try dbPool.write { db in
        _ = try ClipRecord.deleteAll(db, ids: ids)
        writerChanges = db.totalChangesCount
      }
      ids.forEach(payloads.delete)
      records.removeAll { idSet.contains($0.id) }
      syncedWriterChangesCount = writerChanges
    } catch {
      logger.error("Clip delete failed: \(error.localizedDescription)")
      DiagnosticLogger.shared.logError(.clipboard, error, "Clip delete failed")
    }
  }

  /// 清空历史。收藏默认保留。
  func clearAll(keepFavorites: Bool = true) {
    guard let dbPool else { return }
    do {
      var writerChanges = 0
      let removed: [UUID] = try dbPool.write { db in
        let request = keepFavorites ? ClipRecord.filter(Column("isFavorite") == false) : ClipRecord.all()
        let ids = try UUID.fetchAll(db, request.select(Column("id")))
        _ = try request.deleteAll(db)
        writerChanges = db.totalChangesCount
        return ids
      }
      removed.forEach(payloads.delete)
      if keepFavorites {
        records.removeAll { !$0.isFavorite }
      } else {
        records.removeAll()
      }
      syncedWriterChangesCount = writerChanges
    } catch {
      logger.error("Clip clear failed: \(error.localizedDescription)")
    }
  }

  /// 仅清理外部复制的图片记录及载荷，保留全部文本、链接、代码、收藏以及截图历史。
  @discardableResult
  func clearImageClips(keepFavorites: Bool = true) -> Int {
    guard let dbPool else { return 0 }
    do {
      var writerChanges = 0
      let removed: [UUID] = try dbPool.write { db in
        var request = ClipRecord.filter(Column("kind") == ClipKind.image.rawValue)
        if keepFavorites {
          request = request.filter(Column("isFavorite") == false)
        }
        let ids = try request.fetchAll(db).map(\.id)
        try request.deleteAll(db)
        writerChanges = db.totalChangesCount
        return ids
      }
      let removedSet = Set(removed)
      removed.forEach(payloads.delete)
      records.removeAll { removedSet.contains($0.id) }
      syncedWriterChangesCount = writerChanges
      return removed.count
    } catch {
      logger.error("Clip image clear failed: \(error.localizedDescription)")
      return 0
    }
  }

  // ============================================================
  // MARK: - Retention
  // ============================================================

  /// 删除超过保留天数的非收藏项；无可删项时从尾部首个非收藏项 O(1) 短路返回，零 SQLite 查询。
  @discardableResult
  func enforceRetentionDays(now: Date = Date()) -> Int {
    let days = ClipboardLibraryPreferences.retentionDays(defaults)
    guard let dbPool, days > 0 else { return 0 }
    let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
    refreshRecords()
    guard hasExpiredNonFavoriteInMemory(cutoff: cutoff) else { return 0 }
    do {
      let expired: [UUID] = try dbPool.read { db in
        try ClipRecord
          .filter(Column("isFavorite") == false && Column("createdAt") < cutoff)
          .fetchAll(db)
          .map(\.id)
      }
      guard !expired.isEmpty else { return 0 }
      delete(ids: expired)
      return expired.count
    } catch {
      logger.error("Clip retention-days sweep failed: \(error.localizedDescription)")
      return 0
    }
  }

  private func hasExpiredNonFavoriteInMemory(cutoff: Date) -> Bool {
    for record in records.reversed() where !record.isFavorite {
      return record.createdAt < cutoff
    }
    return false
  }

  /// 超出条数上限时删最旧的非收藏项。未达上限时 O(1) 直接返回，零 SQLite 查询。
  func enforceMaxCount() {
    let limit = ClipboardLibraryPreferences.maxCount(defaults)
    guard let dbPool, limit > 0 else { return }
    // Ensure our in-memory mirror reflects any external DB writes before short-circuiting.
    refreshRecords()
    let nonFavoriteCount = records.reduce(0) { $0 + ($1.isFavorite ? 0 : 1) }
    guard nonFavoriteCount > limit else { return }
    do {
      let overflow: [UUID] = try dbPool.read { db in
        try ClipRecord
          .filter(Column("isFavorite") == false)
          .order(Column("createdAt").desc)
          .limit(Int.max, offset: limit)
          .fetchAll(db)
          .map(\.id)
      }
      delete(ids: overflow)
    } catch {
      logger.error("Clip max-count sweep failed: \(error.localizedDescription)")
    }
  }

  /// 超出总磁盘配额（MB）时按时间从旧到新淘汰非收藏项，仅读取 (id, byteSize) 避免解码多 MB 正文。
  func enforceStorageQuota() {
    let limitMB = ClipboardLibraryPreferences.maxStorageMB(defaults)
    guard let dbPool, limitMB > 0 else { return }
    let limitBytes = Int64(limitMB) * 1024 * 1024
    do {
      let candidates: [(id: UUID, byteSize: Int64)] = try dbPool.read { db in
        try Row.fetchAll(
          db,
          sql: "SELECT id, byteSize FROM clipRecord WHERE isFavorite = 0 ORDER BY createdAt DESC"
        ).compactMap { row in
          guard let id: UUID = row["id"] else { return nil }
          let byteSize: Int64 = row["byteSize"] ?? 0
          return (id: id, byteSize: byteSize)
        }
      }
      var accumulated: Int64 = 0
      var overflow: [UUID] = []
      for (index, candidate) in candidates.enumerated() {
        let size = max(0, candidate.byteSize)
        if index == 0 {
          // Always exempt the newest record so a freshly copied large image is never immediately evicted.
          accumulated += size
          continue
        }
        if accumulated + size > limitBytes {
          overflow.append(candidate.id)
        } else {
          accumulated += size
        }
      }
      delete(ids: overflow)
    } catch {
      logger.error("Clip storage-quota sweep failed: \(error.localizedDescription)")
    }
  }

  private var retentionTimer: Timer?

  /// 启动时清理一次，之后每 24 小时一次。
  func startRetentionSchedule() {
    guard retentionTimer == nil else { return }
    sweep()
    let timer = Timer(timeInterval: 86_400, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.sweep() }
    }
    timer.tolerance = 3_600
    RunLoop.main.add(timer, forMode: .common)
    retentionTimer = timer
  }

  /// 删除超过保留天数的非收藏项，并清理孤儿目录与失效的截图文字。
  func sweep(now: Date = Date()) {
    guard let dbPool else { return }
    do {
      enforceRetentionDays(now: now)
      enforceMaxCount()
      enforceStorageQuota()

      let dbIDs = try dbPool.read { db in
        try UUID.fetchAll(db, sql: "SELECT id FROM clipRecord")
      }
      let liveIDs = Set(dbIDs).union(inFlightIngests.snapshot())
      payloads.removeOrphans(keeping: liveIDs)

      var writerChanges = 0
      try dbPool.write { db in
        try db.execute(sql: """
          DELETE FROM captureTextIndex
          WHERE captureID NOT IN (SELECT id FROM captureHistoryRecord)
          """)
        try db.execute(sql: """
          DELETE FROM captureFavorite
          WHERE captureID NOT IN (SELECT id FROM captureHistoryRecord)
          """)
        if try db.tableExists("captureTag") {
          try db.execute(sql: """
            DELETE FROM captureTag
            WHERE captureID NOT IN (SELECT id FROM captureHistoryRecord)
            """)
        }
        writerChanges = db.totalChangesCount
      }
      let (reloadedFavs, reloadedTags) = try dbPool.read { db -> (Set<UUID>, [UUID: String]) in
        var ids: Set<UUID> = []
        for row in try Row.fetchAll(db, sql: "SELECT captureID FROM captureFavorite") {
          if let id: UUID = row["captureID"] { ids.insert(id) }
        }
        var tags: [UUID: String] = [:]
        if try db.tableExists("captureTag") {
          for row in try Row.fetchAll(db, sql: "SELECT captureID, tagsStorage FROM captureTag") {
            if let id: UUID = row["captureID"], let storage: String = row["tagsStorage"], !storage.isEmpty {
              tags[id] = storage
            }
          }
        }
        return (ids, tags)
      }
      favoriteCaptureIDs = reloadedFavs
      captureTags = reloadedTags
      syncedWriterChangesCount = writerChanges
      // Passive WAL checkpoint keeps rockshot.db-wal compact without blocking readers.
      _ = try? dbPool.writeWithoutTransaction { db in
        try db.execute(sql: "PRAGMA wal_checkpoint(PASSIVE)")
      }
    } catch {
      logger.error("Clip retention sweep failed: \(error.localizedDescription)")
      DiagnosticLogger.shared.logError(.clipboard, error, "Clip retention sweep failed")
    }
  }
}
