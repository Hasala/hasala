import CoreAuth
import CoreDomain
import CoreJSON
import CoreReplay
import CoreTestSupport
import Foundation
import Synchronization
import Testing

@testable import CoreProjection
@testable import CoreSync

@Suite("CoreSync: LedgerPageObserver")
struct LedgerPageObserverTests {
  static let user = UserID("6f1c2b9e-4d3a-4f5b-8c7d-0e1f2a3b4c5d")!
  static let me = WriterID("ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d")!
  static let peer = WriterID("ios-1a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d")!
  static let now: Int64 = 1_791_625_200_000

  struct Unreachable: Transport {
    func send(_ request: APIRequest) async throws(TransportError) -> APIResponse { throw .offline(.notConnectedToInternet) }
  }

  struct Rig {
    let store: LedgerStore
    let context: SyncContext
    let projection: ProjectionStore
    let observer: LedgerPageObserver

    init(store: LedgerStore? = nil, projection: ProjectionStore? = nil) throws {
      let s: LedgerStore
      if let store {
        s = store
      } else {
        s = try LedgerStore.inMemory()
        try s.create(StoreMeta(userID: LedgerPageObserverTests.user, writerID: LedgerPageObserverTests.me, apiBase: "b", keyEpoch: 1, createdAt: 1))
      }
      self.store = s
      context = SyncContext(
        userID: LedgerPageObserverTests.user, writerID: LedgerPageObserverTests.me, store: s,
        secrets: Secrets(store: MemorySecretStore(), apiHost: "api.hasala.app"), client: AuthClient(transport: Unreachable()),
        clock: FakeClock(ms: LedgerPageObserverTests.now), random: SeededRandom())
      self.projection = try projection ?? ProjectionStore.inMemory()
      observer = LedgerPageObserver(context: context, projection: self.projection, dictionary: .empty)
    }

    func decided(_ blobs: [(seq: Int64, ops: [Op])], counterBase: Int64) throws -> ([PulledRow], [WireRowRecord], [WriterID: Chain.Head]) {
      var rows: [PulledRow] = []
      var records: [WireRowRecord] = []
      var head = try store.chainHeads()[peer] ?? .genesis
      for (i, b) in blobs.enumerated() {
        let c = counterBase + Int64(i)
        rows.append(PulledRow(seq: b.seq, writerID: peer, counter: c, outcome: .opened(plaintext: Data(), ops: b.ops)))
        let blob = Data(repeating: UInt8(truncatingIfNeeded: b.seq), count: 1024)
        let hash = Chain.hash(prev: head.hash, frame: blob)
        records.append(
          WireRowRecord(
            seq: b.seq, writerID: peer, counter: c, sizeBucket: 1024, blobHash: hash, prevHash: head.hash,
            createdAt: "t", blob: blob, headSig: nil, disposition: .folded))
        head = Chain.Head(counter: c, hash: hash)
      }
      return (rows, records, [peer: head])
    }

    func page(_ blobs: [(seq: Int64, ops: [Op])], counterBase: Int64) async throws {
      let (rows, records, heads) = try decided(blobs, counterBase: counterBase)
      let change = try await observer.fold(rows)
      try store.persistPage(rows: records, heads: heads, cursor: blobs.last!.seq, at: 1, snapshot: change)
      await observer.pageCommitted()
      await observer.pullEnded()
    }
  }

  static func ingest(_ merchant: String, _ amount: Int64, at ms: Int64 = now, writer: WriterID = peer) throws -> [Op] {
    var a = OpAuthor(AuthorContext(writerID: writer.string, nowMs: ms, ownLastMs: nil, maxAuthored: [:], random: SeededRandom(seed: merchant)))
    try a.ingest(
      payload: JSONObject([
        ("amount_minor", .string(String(amount))), ("currency", .string("AED")), ("direction", .string("debit")),
        ("posted_at", .string(Instant.iso(ms)!)), ("merchant_raw", .string(merchant)), ("last4", .string("4412")),
        ("needs_review", .bool(true)), ("entry_method", .string("manual")),
      ]), ingestID: Hex.encode(sha256(Data(merchant.utf8))))
    return try a.build().ops
  }

  static func setup() throws -> [Op] {
    var a = OpAuthor(AuthorContext(writerID: peer.string, nowMs: now - 1000, ownLastMs: nil, maxAuthored: [:], random: SeededRandom()))
    a.setHomeCurrency("AED")
    return try a.build().ops
  }

  static func canonical(_ op: Op) throws -> Data {
    let doc = try JSONParser.parse(try OpCodec.encodeBlobOps([op]))
    return Data(JSONWriter().bytes(doc["ops"]!.arrayValue![0]))
  }

  @Test("an on-disk projection is excluded from backup once written")
  func fileHygiene() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hasala-observer-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileHygiene.prepareDirectory(dir)
    let projection = try ProjectionStore.open(directory: dir)
    let r = try Rig(projection: projection)
    try await r.observer.open()
    let url = try #require(projection.url)
    #expect(url.lastPathComponent == "projection.sqlite" && FileHygiene.isExcluded(url))
  }

  static func blockProjection(_ r: Rig) async throws {
    try await r.projection.queue.write { db in
      try db.execute(sql: "CREATE TRIGGER no_projection BEFORE UPDATE ON projection_meta BEGIN SELECT RAISE(ABORT, 'no projection'); END")
    }
  }

  static func allowProjection(_ r: Rig) async throws {
    try await r.projection.queue.write { db in try db.execute(sql: "DROP TRIGGER no_projection") }
  }

  @Test("a rejected snapshot cold-folds the stored rows; rows that no longer open halt, never guess")
  func coldFoldRefusesUnopenableRows() async throws {
    let r = try Rig()
    try await r.page([(1, try Self.setup())], counterBase: 1)
    try await r.store.db.write { db in try db.execute(sql: "UPDATE fold_snapshot SET fold_print = 'older semantics'") }
    let again = try Rig(store: r.store)
    await #expect(throws: SyncStop.halted(.inconsistent("cold_fold_open"))) { try await again.observer.open() }
    #expect(try r.store.foldEvents().map(\.detail).contains("fold_print"))
  }

  @Test("the cold fold checks the stored chain first: changed bytes, a broken link or a moved head raise the alarm and halt")
  func coldFoldChecksTheChain() async throws {
    func rig(_ damage: (LedgerStore) throws -> Void) async throws -> (Rig, SyncStop?) {
      let r = try Rig()
      try await r.page([(1, try Self.setup()), (2, try Self.ingest("CARREFOUR", 34_215))], counterBase: 1)
      try await r.store.db.write { db in try db.execute(sql: "UPDATE fold_snapshot SET fold_print = 'older semantics'") }
      try damage(r.store)
      do {
        try await Rig(store: r.store).observer.open()
        return (r, nil)
      } catch {
        return (r, error as? SyncStop)
      }
    }
    let cases: [(String, (LedgerStore) throws -> Void)] = [
      ("cold_fold_chain", { s in try s.db.writeWithoutTransaction { db in try db.execute(sql: "UPDATE wire_rows SET blob = zeroblob(1024) WHERE seq = 2") } }),
      ("cold_fold_chain", { s in try s.db.writeWithoutTransaction { db in try db.execute(sql: "UPDATE wire_rows SET prev_hash = zeroblob(32) WHERE seq = 2") } }),
      ("cold_fold_heads", { s in try s.db.writeWithoutTransaction { db in try db.execute(sql: "UPDATE chain_heads SET hash = zeroblob(32)") } }),
    ]
    for (want, damage) in cases {
      let (r, stop) = try await rig(damage)
      #expect(stop == .halted(.inconsistent(want)), "\(want)")
      #expect(try r.store.foldEvents().contains { $0.kind == "integrity_alarm" && $0.detail == want })
      #expect(try r.store.foldSnapshot() == nil)
    }
  }

  @Test("a stored disposition is the Puller's reading of its outcome")
  func dispositions() {
    #expect(WireRowRecord.Disposition(.opened(plaintext: Data(), ops: [])) == .folded)
    #expect(WireRowRecord.Disposition(.setAside(.aeadFailed, alarm: true)) == .alarm)
    #expect(WireRowRecord.Disposition(.setAside(.payloadInvalid, alarm: false)) == .setAside)
  }

  @Test("a page committed but not yet reported is the state: no cold fold in between, even with no snapshot")
  func committedPageBeforeItsReport() async throws {
    let r = try Rig()
    try await r.page([(1, try Self.setup())], counterBase: 1)
    let (rows, records, heads) = try r.decided([(2, try Self.ingest("CARREFOUR", 34_215))], counterBase: 2)
    _ = try await r.observer.fold(rows)
    try r.store.persistPage(rows: records, heads: heads, cursor: 2, at: 1, snapshot: .delete)
    try await r.observer.reproject()
    #expect(try r.projection.reader.activity().map(\.merchantRaw) == ["CARREFOUR"])
    #expect(try !r.store.foldEvents().contains { $0.kind == "cold_fold" || $0.kind == "snapshot_rejected" })
    await r.observer.pageCommitted()
    #expect(try await r.observer.currentState().cursors.hot == 2)
  }

  @Test("the author context: own last stamp from the fold, the pending ops and noted blobs")
  func authorContext() async throws {
    let r = try Rig()
    try await r.page([(1, try Self.setup())], counterBase: 1)
    var ctx = try await r.observer.authorContext()
    #expect(ctx.ownLastMs == nil && ctx.maxAuthored[Self.peer.string] != nil && ctx.writerID == Self.me.string)
    let mine = try Self.ingest("VOX CINEMAS", 9_500, at: Self.now + 60_000, writer: Self.me)
    try r.store.enqueue(
      try mine.map { PendingOp(opID: $0.opID, opJSON: try Self.canonical($0), opType: $0.type.rawValue, entityKind: nil, entityID: nil, enqueuedAt: 1) })
    ctx = try await r.observer.authorContext()
    #expect(ctx.ownLastMs == (try parseInstantMs(mine[0].authoredAt)))
    var a = OpAuthor(ctx)
    a.setHomeCurrency("AED")
    let blob = try a.build()
    await r.observer.noteAuthored(blob)
    ctx = try await r.observer.authorContext()
    #expect(ctx.ownLastMs == blob.lastAuthoredMs && ctx.baseMs > blob.lastAuthoredMs)
    #expect(r.observer.stamps.lastMs == blob.lastAuthoredMs)
    let c1 = try await r.observer.authorContext()
    let c2 = try await r.observer.authorContext()
    let b1 = try #require(try r.observer.stamps.build(c1) { a in a.setHomeCurrency("AED") })
    let b2 = try #require(try r.observer.stamps.build(c2) { a in a.setHomeCurrency("AED") })
    #expect(try parseInstantMs(b2.ops[0].authoredAt) > b1.lastAuthoredMs)
    #expect(try await r.observer.authorContext().ownLastMs == b2.lastAuthoredMs)
  }

  static func account(review: Bool?, user: UserID = user) -> AccountInfo {
    AccountInfo(user_id: user.string, review_account: review)
  }

  static func refusal(_ r: Rig) async -> SampleSeedRefusal? {
    do {
      _ = try await r.observer.sampleBatches(account: account(review: true))
      return nil
    } catch {
      guard case .seed(.refused(let why)) = error else { return nil }
      return why
    }
  }

  @Test("a sample load that could not be saved can be tried again, and is one-shot after that")
  func sampleRetryAfterAFailedSave() async throws {
    let r = try Rig()
    _ = try await r.observer.sampleBatches(account: Self.account(review: true))
    #expect(await Self.refusal(r) == .alreadyLoaded)

    await r.observer.sampleNotSaved()

    let again = try await r.observer.sampleBatches(account: Self.account(review: true))
    #expect(again.count > 0)
    #expect(await Self.refusal(r) == .alreadyLoaded)
  }

  @Test("a sample load that reached the outbox stays refused whatever the app reports")
  func sampleSavedStaysRefused() async throws {
    let r = try Rig()
    let blobs = try await r.observer.sampleBatches(account: Self.account(review: true))
    let ops = blobs.flatMap(\.ops)
    try r.store.enqueue(
      try ops.map { PendingOp(opID: $0.opID, opJSON: try Self.canonical($0), opType: $0.type.rawValue, entityKind: $0.entity?.kind, entityID: $0.entity?.id, enqueuedAt: 1) })

    await r.observer.sampleNotSaved()

    #expect(await Self.refusal(r) == .alreadyLoaded)
  }

  @Test("sample batches: only this review account, only an empty ledger, only once")
  func sampleGate() async throws {
    func refusal(_ r: Rig, _ account: AccountInfo) async -> SampleSeedRefusal? {
      do {
        _ = try await r.observer.sampleBatches(account: account)
        return nil
      } catch {
        guard case .seed(.refused(let why)) = error else { return nil }
        return why
      }
    }
    let r = try Rig()
    #expect(await refusal(r, Self.account(review: false)) == .notReviewAccount)
    #expect(await refusal(r, Self.account(review: nil)) == .notReviewAccount)
    #expect(await refusal(r, Self.account(review: true, user: UserID("00000000-0000-4000-8000-000000000000")!)) == .notReviewAccount)
    #expect(try r.store.pendingCount() == 0 && r.observer.stamps.lastMs == nil)
    let blobs = try await r.observer.sampleBatches(account: Self.account(review: true))
    #expect(blobs.count > 0 && blobs.allSatisfy { $0.ops.count <= SampleSeed.maxOpsPerBatch })
    #expect(r.observer.stamps.lastMs == blobs.last?.lastAuthoredMs)
    #expect(await refusal(r, Self.account(review: true)) == .alreadyLoaded)

    let folded = try Rig()
    try await folded.page([(1, try Self.setup()), (2, try Self.ingest("CARREFOUR", 34_215))], counterBase: 1)
    #expect(await refusal(folded, Self.account(review: true)) == .hasTransactions)
    let pending = try Rig()
    let mine = try Self.ingest("STARBUCKS DIFC", 2_700, writer: Self.me)
    try pending.store.enqueue(
      try mine.map { PendingOp(opID: $0.opID, opJSON: try Self.canonical($0), opType: $0.type.rawValue, entityKind: "txn", entityID: $0.entity?.id, enqueuedAt: 1) })
    #expect(await refusal(pending, Self.account(review: true)) == .hasTransactions)
    #expect(try pending.store.pendingCount() == 1)
  }

  static func threeSamples() throws -> Data {
    let data = try SampleSeed.bundled()
    var doc = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let ops = try #require(doc["ops"] as? [Any])
    doc["ops"] = ops + ops + ops
    return try JSONSerialization.data(withJSONObject: doc)
  }

  @Test("a sample load is one save: a failed save stores nothing and can be tried again, a saved one is not issued twice")
  func sampleSavesOnce() async throws {
    let r = try Rig()
    let account = Self.account(review: true)
    let store = r.store
    let data = try Self.threeSamples()
    let saves = Mutex<[Int]>([])
    let seen = Mutex(0)
    let seed: @Sendable () throws(SampleSeedError) -> Data = { data }
    await #expect(throws: SampleLoadError.notSaved) {
      try await r.observer.loadSample(account: account, seed: seed) { ops in
        saves.withLock { $0.append(ops.count) }
        let total = seen.withLock {
          $0 += ops.count
          return $0
        }
        if total > SampleSeed.maxOpsPerBatch { throw StoreError.notCreated }
        try store.enqueue(try Self.pending(ops))
      }
    }
    #expect(try store.pendingCount() == 0)
    #expect(saves.withLock { $0.count } == 1)
    try await r.observer.loadSample(account: account, seed: seed) { ops in
      saves.withLock { $0.append(ops.count) }
      try store.enqueue(try Self.pending(ops))
    }
    let counts = saves.withLock { $0 }
    #expect(counts.count == 2 && counts[0] == counts[1] && counts[0] > SampleSeed.maxOpsPerBatch)
    #expect(try store.pendingCount() == counts[1])
    await #expect(throws: SampleLoadError.seed(.refused(.alreadyLoaded))) {
      try await r.observer.loadSample(account: account, seed: seed) { _ in }
    }
  }

  static func pending(_ ops: [Op]) throws -> [PendingOp] {
    try ops.map { PendingOp(opID: $0.opID, opJSON: try canonical($0), opType: $0.type.rawValue, entityKind: $0.entity?.kind, entityID: $0.entity?.id, enqueuedAt: 1) }
  }

  static func reached(_ stop: SyncStop? = nil) -> RunOutcome {
    var out = RunOutcome()
    out.stop = stop
    return out
  }

  @Test("opening ops wait for a sync that reached the server's head")
  func openingOpsNeedTheHead() async throws {
    let r = try Rig()
    try await r.observer.open()
    let stops: [SyncStop] = [
      .offline, .cancelled, .notNow, .frozen, .wipe, .needsSignIn, .needsRebind, .keysRequired, .suspended,
      .rateLimited(retryAfter: nil), .protocolError("x"), .halted(.updateRequired),
    ]
    for stop in stops { #expect(try await r.observer.openingOps(after: Self.reached(stop)) == nil, "\(stop)") }
    #expect(r.observer.stamps.lastMs == nil)
    let blob = try #require(try await r.observer.openingOps(after: Self.reached()))
    #expect(blob.ops.map(\.type) == [.homeCurrencySet, .rateSet])
    #expect(r.observer.stamps.lastMs == blob.lastAuthoredMs)
  }

  @Test("opening ops are not authored again while the outbox holds them, even when the projection never showed them")
  func openingOpsOnce() async throws {
    let r = try Rig()
    try await r.observer.open()
    let blob = try #require(try await r.observer.openingOps(after: Self.reached()))
    try r.store.enqueue(try Self.pending(blob.ops))
    #expect(try r.projection.reader.homeCurrency() == nil)
    #expect(try await r.observer.openingOps(after: Self.reached()) == nil)
    #expect(r.observer.stamps.lastMs == blob.lastAuthoredMs)
  }

  @Test("a ledger that already names a home currency gets no opening ops")
  func openingOpsOnAnOpenedLedger() async throws {
    let r = try Rig()
    try await r.page([(1, try Self.setup())], counterBase: 1)
    #expect(try await r.observer.openingOps(after: Self.reached()) == nil)
    #expect(r.observer.stamps.lastMs == nil)
  }

  @Test("ops: outbox ops are found; with no stored rows an unknown id is missing; a stored row that does not open makes it failed")
  func opsLookup() async throws {
    let r = try Rig()
    try await r.observer.open()
    let mine = try Self.ingest("STARBUCKS DIFC", 2_700, writer: Self.me)
    try r.store.enqueue(
      try mine.map { PendingOp(opID: $0.opID, opJSON: try Self.canonical($0), opType: $0.type.rawValue, entityKind: "txn", entityID: $0.entity?.id, enqueuedAt: 1) })
    let empty = await r.observer.ops([mine[0].opID, "op-nowhere"])
    #expect(empty.found.keys.sorted() == [mine[0].opID] && empty.missing == ["op-nowhere"] && empty.failed.isEmpty)
    #expect(await r.observer.ops([]) == OpLookup())
    try await r.page([(1, try Self.setup())], counterBase: 1)
    let sealed = await r.observer.ops([mine[0].opID, "op-nowhere"])
    #expect(sealed.found.keys.sorted() == [mine[0].opID] && sealed.missing.isEmpty && sealed.failed == ["op-nowhere"])
  }
}
