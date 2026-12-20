//
//  DatabaseManager.swift
//  Rockshot
//
//  Singleton managing the SQLite database connection and schema migrations via GRDB
//

import Foundation
import GRDB
import os.log

private let logger = Logger(subsystem: "Rockshot", category: "DatabaseManager")

struct DatabaseRecoveryArchive {
  let archiveDirectoryURL: URL?
  let archivedFileURLs: [URL]

  var isEmpty: Bool {
    archivedFileURLs.isEmpty
  }
}

enum DatabaseInitializationError: LocalizedError {
  case directoryCreationFailed(directoryURL: URL, underlyingError: Error)
  case openOrMigrationFailed(databaseURL: URL, underlyingError: Error)

  var errorDescription: String? {
    switch self {
    case let .directoryCreationFailed(directoryURL, underlyingError):
      return "Could not create database directory at \(directoryURL.path): \(underlyingError.localizedDescription)"
    case let .openOrMigrationFailed(databaseURL, underlyingError):
      return "Could not open or migrate database at \(databaseURL.path): \(underlyingError.localizedDescription)"
    }
  }

  var recoverySuggestion: String? {
    "Try repairing the database, reset it after backing up the existing files, or quit Rockshot."
  }

  var databaseURL: URL {
    switch self {
    case let .directoryCreationFailed(directoryURL, _):
      return directoryURL.appendingPathComponent("rockshot.db")
    case let .openOrMigrationFailed(databaseURL, _):
      return databaseURL
    }
  }
}

/// Manages the SQLite database connection and schema migrations
final class DatabaseManager: @unchecked Sendable {

  private static let stateLock = NSLock()
  private static var sharedInstance: DatabaseManager?
  private static var sharedFailure: DatabaseInitializationError?
  private static let databaseFileNames = ["rockshot.db", "rockshot.db-wal", "rockshot.db-shm"]

  let dbPool: DatabasePool
  let databaseURL: URL

  private init(databaseURL: URL = DatabaseManager.defaultDatabaseURL) throws {
    let dir = databaseURL.deletingLastPathComponent()
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    } catch {
      throw DatabaseInitializationError.directoryCreationFailed(
        directoryURL: dir,
        underlyingError: error
      )
    }

    do {
      var config = Configuration()
      config.maximumReaderCount = 2
      config.prepareDatabase { db in
        try db.execute(sql: "PRAGMA synchronous = NORMAL")
        try db.execute(sql: "PRAGMA temp_store = MEMORY")
      }
      dbPool = try DatabasePool(path: databaseURL.path, configuration: config)
      try Self.migrator.migrate(dbPool)
      self.databaseURL = databaseURL
      logger.info("Database initialized at \(databaseURL.path)")
    } catch {
      throw DatabaseInitializationError.openOrMigrationFailed(
        databaseURL: databaseURL,
        underlyingError: error
      )
    }
  }

  @discardableResult
  static func prepare() -> Result<DatabaseManager, DatabaseInitializationError> {
    stateLock.lock()
    defer { stateLock.unlock() }

    if let sharedInstance {
      return .success(sharedInstance)
    }
    if let sharedFailure {
      return .failure(sharedFailure)
    }

    do {
      let manager = try DatabaseManager()
      sharedInstance = manager
      return .success(manager)
    } catch let error as DatabaseInitializationError {
      sharedFailure = error
      logger.error("Database initialization failed: \(error.localizedDescription)")
      return .failure(error)
    } catch {
      let wrappedError = DatabaseInitializationError.openOrMigrationFailed(
        databaseURL: defaultDatabaseURL,
        underlyingError: error
      )
      sharedFailure = wrappedError
      logger.error("Database initialization failed: \(wrappedError.localizedDescription)")
      return .failure(wrappedError)
    }
  }

  static func shared() throws -> DatabaseManager {
    switch prepare() {
    case let .success(manager):
      return manager
    case let .failure(error):
      throw error
    }
  }

  static func openDatabase(at databaseURL: URL) throws -> DatabaseManager {
    try DatabaseManager(databaseURL: databaseURL)
  }

  static func retryInitialization() -> Result<DatabaseManager, DatabaseInitializationError> {
    clearCachedFailure()
    return prepare()
  }

  static func attemptRepair() throws {
    switch retryInitialization() {
    case .success:
      return
    case let .failure(error):
      throw error
    }
  }

  static func resetDatabaseFiles() throws -> DatabaseRecoveryArchive {
    clearCachedState()
    return try archiveDatabaseFiles(named: databaseFileNames)
  }

  static var defaultDatabaseURL: URL {
    databaseDirectory().appendingPathComponent("rockshot.db")
  }

  private static func databaseDirectory() -> URL {
    #if DEBUG
      if isRunningUnderXCTest {
        let processID = ProcessInfo.processInfo.processIdentifier
        return FileManager.default.temporaryDirectory
          .appendingPathComponent("RockshotTests", isDirectory: true)
          .appendingPathComponent("Databases", isDirectory: true)
          .appendingPathComponent("runner-\(processID)", isDirectory: true)
      }
    #endif

    let appSupport = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first!
    return appSupport.appendingPathComponent("Rockshot", isDirectory: true)
  }

  static var isRunningUnderXCTest: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
  }

  // MARK: - Migrations

  private static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()

    #if DEBUG
      // Speed up development by nuking the database when migrations change
      migrator.eraseDatabaseOnSchemaChange = true
    #endif

    migrator.registerMigration("v1_createCloudUploadRecords") { db in
      try db.create(table: "cloudUploadRecord") { t in
        t.column("id", .text).primaryKey()
        t.column("fileName", .text).notNull()
        t.column("publicURL", .text).notNull()
        t.column("key", .text).notNull()
        t.column("fileSize", .integer).notNull()
        t.column("uploadedAt", .datetime).notNull()
        t.column("providerType", .text).notNull()
        t.column("expireTime", .text).notNull()
        t.column("contentType", .text)
      }
      try db.create(
        index: "idx_cloudUploadRecord_uploadedAt",
        on: "cloudUploadRecord",
        columns: ["uploadedAt"]
      )
      try db.create(
        index: "idx_cloudUploadRecord_key",
        on: "cloudUploadRecord",
        columns: ["key"]
      )
    }

    migrator.registerMigration("v2_createCaptureHistoryRecords") { db in
      try db.create(table: "captureHistoryRecord") { t in
        t.column("id", .text).primaryKey()
        t.column("filePath", .text).notNull()
        t.column("fileName", .text).notNull()
        t.column("captureType", .text).notNull()
        t.column("fileSize", .integer).notNull()
        t.column("capturedAt", .datetime).notNull()
        t.column("width", .integer)
        t.column("height", .integer)
        t.column("duration", .double)
        t.column("thumbnailPath", .text)
        t.column("isDeleted", .boolean).notNull().defaults(to: false)
      }
      try db.create(
        index: "idx_captureHistory_type",
        on: "captureHistoryRecord",
        columns: ["captureType"]
      )
      try db.create(
        index: "idx_captureHistory_capturedAt",
        on: "captureHistoryRecord",
        columns: ["capturedAt"]
      )
      try db.create(
        index: "idx_captureHistory_deleted",
        on: "captureHistoryRecord",
        columns: ["isDeleted"]
      )
    }

    migrator.registerMigration("v3_addCloudUploadDeleteURL") { db in
      try db.alter(table: "cloudUploadRecord") { t in
        t.add(column: "deleteURL", .text)
      }
    }

    // 剪贴板历史：原始字节存在 ClipPayloadStore，表里只放索引与展示字段。
    migrator.registerMigration("v4_createClipboardLibrary") { db in
      try db.create(table: "clipRecord") { t in
        t.column("id", .text).primaryKey()
        t.column("kind", .text).notNull()
        t.column("title", .text).notNull()
        t.column("plainText", .text)
        t.column("ocrText", .text)
        t.column("contentHash", .text).notNull()
        t.column("sourceAppBundleID", .text)
        t.column("sourceAppName", .text)
        t.column("createdAt", .datetime).notNull()
        t.column("lastUsedAt", .datetime).notNull()
        t.column("useCount", .integer).notNull().defaults(to: 0)
        t.column("isFavorite", .boolean).notNull().defaults(to: false)
        t.column("tagsStorage", .text).notNull().defaults(to: "")
        t.column("byteSize", .integer).notNull().defaults(to: 0)
        t.column("imageWidth", .integer)
        t.column("imageHeight", .integer)
        t.column("filePaths", .text)
      }
      try db.create(index: "idx_clipRecord_createdAt", on: "clipRecord", columns: ["createdAt"])
      try db.create(index: "idx_clipRecord_contentHash", on: "clipRecord", columns: ["contentHash"])
      try db.create(index: "idx_clipRecord_kind", on: "clipRecord", columns: ["kind"])

      // 截图的识别文字：让截图也能被剪贴板面板的搜索命中。
      try db.create(table: "captureTextIndex") { t in
        t.column("captureID", .text).primaryKey()
        t.column("text", .text).notNull()
        t.column("indexedAt", .datetime).notNull()
      }
    }

    // 截图收藏状态：与 captureTextIndex 同构，不破坏 captureHistoryRecord 表结构。
    migrator.registerMigration("v5_createCaptureFavorites") { db in
      try db.create(table: "captureFavorite") { t in
        t.column("captureID", .text).primaryKey()
        t.column("createdAt", .datetime).notNull()
      }
    }

    // FTS5 全文检索索引与高频筛选复合索引：支撑万级剪贴与 OCR 毫秒内检索。
    migrator.registerMigration("v6_createClipSearchFTS5AndCompositeIndexes") { db in
      try db.create(
        index: "idx_clipRecord_fav_createdAt",
        on: "clipRecord",
        columns: ["isFavorite", "createdAt"],
        ifNotExists: true
      )
      try db.create(
        index: "idx_clipRecord_app_createdAt",
        on: "clipRecord",
        columns: ["sourceAppBundleID", "createdAt"],
        ifNotExists: true
      )
    }

    migrator.registerMigration("v7_dropUnusedClipRecordFTSTriggers") { db in
      try db.execute(sql: """
        DROP TRIGGER IF EXISTS clipRecord_ai;
        DROP TRIGGER IF EXISTS clipRecord_ad;
        DROP TRIGGER IF EXISTS clipRecord_au;
        DROP TABLE IF EXISTS clipRecordFTS;
        """)
    }

    // 截图标签：与 captureFavorite 同构，不破坏 captureHistoryRecord 表结构。
    migrator.registerMigration("v8_createCaptureTags") { db in
      try db.create(table: "captureTag") { t in
        t.column("captureID", .text).primaryKey()
        t.column("tagsStorage", .text).notNull()
        t.column("updatedAt", .datetime).notNull()
      }
    }

    migrator.registerMigration("v9_addUploadDestination") { db in
      try db.alter(table: "cloudUploadRecord") { t in
        t.add(column: "destinationID", .text)
      }
    }

    return migrator
  }

  private static func clearCachedFailure() {
    stateLock.lock()
    if sharedInstance == nil {
      sharedFailure = nil
    }
    stateLock.unlock()
  }

  private static func clearCachedState() {
    stateLock.lock()
    let existing = sharedInstance
    sharedInstance = nil
    sharedFailure = nil
    stateLock.unlock()
    // Close SQLite file descriptors before unlinking/moving database files to prevent libsqlite3 vnode integrity errors.
    try? existing?.dbPool.close()
  }

  private static func archiveDatabaseFiles(named fileNames: [String]) throws -> DatabaseRecoveryArchive {
    try archiveDatabaseFiles(
      in: databaseDirectory(),
      fileNames: fileNames,
      timestamp: recoveryTimestamp()
    )
  }

  private static func archiveDatabaseFiles(
    in directoryURL: URL,
    fileNames: [String],
    timestamp: String
  ) throws -> DatabaseRecoveryArchive {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

    let existingFileURLs = fileNames
      .map { directoryURL.appendingPathComponent($0) }
      .filter { fileManager.fileExists(atPath: $0.path) }

    guard !existingFileURLs.isEmpty else {
      return DatabaseRecoveryArchive(archiveDirectoryURL: nil, archivedFileURLs: [])
    }

    let archiveDirectoryURL = uniqueArchiveDirectoryURL(
      in: directoryURL,
      timestamp: timestamp,
      fileManager: fileManager
    )
    try fileManager.createDirectory(at: archiveDirectoryURL, withIntermediateDirectories: true)

    var archivedFileURLs: [URL] = []
    for fileURL in existingFileURLs {
      let destinationURL = archiveDirectoryURL.appendingPathComponent(fileURL.lastPathComponent)
      try fileManager.moveItem(at: fileURL, to: destinationURL)
      archivedFileURLs.append(destinationURL)
    }

    logger.warning("Archived database files in \(archiveDirectoryURL.path)")
    return DatabaseRecoveryArchive(
      archiveDirectoryURL: archiveDirectoryURL,
      archivedFileURLs: archivedFileURLs
    )
  }

  private static func recoveryTimestamp() -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return formatter.string(from: Date())
  }

  private static func uniqueArchiveDirectoryURL(
    in directoryURL: URL,
    timestamp: String,
    fileManager: FileManager
  ) -> URL {
    let baseName = "DatabaseRecovery-\(timestamp)"
    var candidateURL = directoryURL.appendingPathComponent(baseName, isDirectory: true)
    var suffix = 2

    while fileManager.fileExists(atPath: candidateURL.path) {
      candidateURL = directoryURL.appendingPathComponent("\(baseName)-\(suffix)", isDirectory: true)
      suffix += 1
    }

    return candidateURL
  }

  #if DEBUG
    static func archiveDatabaseFilesForTesting(
      in directoryURL: URL,
      fileNames: [String],
      timestamp: String = "20260605-000000"
    ) throws -> DatabaseRecoveryArchive {
      try archiveDatabaseFiles(in: directoryURL, fileNames: fileNames, timestamp: timestamp)
    }
  #endif
}
