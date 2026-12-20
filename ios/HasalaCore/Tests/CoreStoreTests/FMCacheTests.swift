import Foundation
import GRDB
import Testing

import CoreCategorize

@testable import CoreStore

@Suite("CoreStore: fm_cache")
struct FMCacheTests {
  static let taxonomy = String(repeating: "ab", count: 32)

  @Test("the fm_cache migration creates the table, and no subject is stored in plaintext")
  func migration() throws {
    let s = try LedgerStore.inMemory()
    let columns = try s.db.read { db in try Row.fetchAll(db, sql: "PRAGMA table_info(fm_cache)").map { $0["name"] as String } }
    #expect(columns == ["key", "expires_at_ms", "category", "auto_file"])
    let migrations = try s.db.read { db in try LedgerSchema.migrator.appliedMigrations(db) }
    #expect(
      migrations == [
        "v1", "fm_cache", "mailbox_sender_address", "mailbox_parsing", "mailbox_pending_import", "mailbox_unparsed_sender",
        "fm_cache_answers", "backlog_run", "sort_memory", "fm_kept", "mailbox_reader", "mailbox_reader_shapes", "mailbox_read_from",
        "mailbox_message_strike", "mailbox_retire_plan", "acknowledged_ops",
        "mailbox_provider", "outbox_latch_build", "mailbox_retire_held",
      ])
    let cache = FMCache(s)
    try cache.recordUnknown([(subject: "cafe example jbr", modelTag: "apple-fm/26.1")], taxonomyHash: Self.taxonomy, now: 0)
    let keys = try s.db.read { db in try String.fetchAll(db, sql: "SELECT key FROM fm_cache") }
    #expect(keys.count == 1 && keys[0].utf8.count == 64 && !keys[0].contains("cafe"))
  }

  @Test("an unknown cached before the answer columns existed still reads as unknown")
  func oldRows() throws {
    let queue = try DatabaseQueue()
    let key = ModelTier.cacheKey(subject: "cafe example jbr", taxonomyHash: Self.taxonomy, modelTag: "cf-clef/1")
    try LedgerSchema.migrator.migrate(queue, upTo: "mailbox_unparsed_sender")
    try queue.write { db in
      try db.execute(sql: "INSERT INTO fm_cache (key, expires_at_ms) VALUES (?, ?)", arguments: [key, 5_000])
    }
    try LedgerSchema.migrator.migrate(queue)
    let row = try queue.read { db in try Row.fetchOne(db, sql: "SELECT category, auto_file FROM fm_cache WHERE key = ?", arguments: [key]) }
    #expect(row?["category"] as String? == nil && row?["auto_file"] as Int64? == 0)
  }

  @Test("the backlog run record is one row, replaced on save")
  func backlogRun() throws {
    let store = BacklogRunStore(try LedgerStore.inMemory())
    #expect(try store.load() == nil)
    try store.save(Data("{\"a\":1}".utf8))
    try store.save(Data("{\"a\":2}".utf8))
    #expect(try store.load() == Data("{\"a\":2}".utf8))
    try store.clear()
    #expect(try store.load() == nil)
  }

  @Test("the sort memory is one row, replaced on save, and erased with the store")
  func sortMemory() throws {
    let store = SortMemoryStore(try LedgerStore.inMemory())
    #expect(try store.load() == nil)
    try store.save(Data("{\"r\":1}".utf8))
    try store.save(Data("{\"r\":2}".utf8))
    #expect(try store.load() == Data("{\"r\":2}".utf8))
    try store.clear()
    #expect(try store.load() == nil)
  }
}
