import CoreCategorize
import CoreReplay
import CoreTime
import CoreWire
import GRDB
import Testing

@testable import CoreProjection

@Suite struct MerchantGroupProjectionTests {
  static func id(_ n: Int) -> String { "01JC" + String(repeating: "0", count: 21 - "\(n)".count) + "\(n)0" }

  static func txn(
    _ n: Int, _ merchant: String, posted: String, direction: String = "debit", at: String = "2026-10-01T08:00:00.000Z", extra: String = #","needs_review":true"#
  ) -> String {
    let ingest = String(repeating: "0", count: 64 - "\(n)".count) + "\(n)"
    return #"{"v":4,"type":"txn_ingested","op_id":"t\#(n)","authored_at":"\#(at)","entity":{"kind":"txn","id":"\#(id(n))"},"parent_version":null,"ingest_id":"\#(ingest)","payload":{"amount_minor":"\#(1000 + n)","currency":"AED","direction":"\#(direction)","posted_at":"\#(posted)","merchant_raw":"\#(merchant)","last4":"4412"\#(extra)}}"#
  }

  static func categorize(_ n: Int, op: String, parent: Int, at: String, category: String = "subscriptions") -> String {
    #"{"v":4,"type":"txn_categorized","op_id":"\#(op)","authored_at":"\#(at)","entity":{"kind":"txn","id":"\#(id(n))"},"parent_version":\#(parent),"payload":{"category":"\#(category)","needs_review":false,"source":{"kind":"user"}}}"#
  }

  static func split(_ n: Int, op: String, parent: Int, at: String) -> String {
    #"{"v":4,"type":"txn_split","op_id":"\#(op)","authored_at":"\#(at)","entity":{"kind":"txn","id":"\#(id(n))"},"parent_version":\#(parent),"payload":{"parts":[{"category":"dining","amount_minor":"500"},{"category":"groceries","amount_minor":"\#(1000 + n - 500)"}]}}"#
  }

  static func blob(_ seq: Int64, _ ops: [String], writer: String = "ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", into s: inout State) throws {
    let body = Array(#"{"v":4,"kind":"ops","ops":[\#(ops.joined(separator: ","))]}"#.utf8)
    try Replay.foldBlob(PositionedBlob(writerID: writer, writerCounter: seq, seq: seq, body: body), into: &s)
  }

  static func project(_ s: State, pending: [[Op]] = []) throws -> (DatabaseQueue, LedgerReader) {
    let db = try Projector.open(path: nil)
    try Projector.project(
      s, pending: pending, writerID: "ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", dictionary: try MerchantDictionary.bundled().get(),
      projectedAtMs: 0, into: db)
    return (db, LedgerReader(db))
  }

  static func ms(_ instant: String) -> Int64 { (try? parseInstantMs(instant)) ?? -1 }

  @Test func theGroupColumnIsIndexedAndTheSchemaIsBumped() throws {
    #expect(ProjectionSchema.version == 14)
    let (db, r) = try Self.project(State())
    let indexes = try db.read { db in
      try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'txn' AND sql LIKE '%merchant_group%'")
    }
    #expect(indexes == ["txn_merchant_group"])
    let statements: [(String, StatementArguments)] = [
      (LedgerReader.groupSQL, ["n:x"]), (LedgerReader.groupSQL + " LIMIT ?", ["n:x", 2]),
    ]
    for (sql, arguments) in statements {
      let plan = try db.read { db in
        try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: arguments).map { $0["detail"] as String }
      }
      #expect(plan.contains { $0.contains("txn_merchant_group") }, "\(sql): \(plan)")
      #expect(!plan.contains { $0.contains("TEMP B-TREE") }, "\(sql): \(plan)")
    }
    #expect(try r.isUsable())
  }

  @Test func aGroupIsNotCutWithoutALimit() throws {
    var s = State()
    for chunk in 0..<6 {
      try Self.blob(Int64(chunk + 1), (1...200).map { Self.txn(chunk * 200 + $0, "TAILSCALE INC", posted: "2026-08-03T08:00:00.000Z") }, into: &s)
    }
    #expect(s.anomalies.isEmpty)
    let (_, r) = try Self.project(s)
    #expect(try r.group("n:tailscale").count == 1_200)
    #expect(try r.group("n:tailscale", limit: 1_000).count == 1_000)
    #expect(try r.sweepRows(group: "n:tailscale").count == 1_200)
  }

  @Test func filedAtIsTheAuthoredTimeOfTheCategorizeAtTheHead() throws {
    var s = State()
    try Self.blob(
      1,
      [
        Self.txn(1, "TAILSCALE INC", posted: "2026-08-03T08:00:00.000Z"),
        Self.txn(2, "TAILSCALE INC", posted: "2026-08-04T08:00:00.000Z"),
        Self.txn(3, "TAILSCALE INC", posted: "2026-08-05T08:00:00.000Z"),
      ], into: &s)
    try Self.blob(
      2,
      [
        Self.categorize(1, op: "c1", parent: 1, at: "2026-10-20T09:00:00.000Z"),
        Self.categorize(2, op: "c2", parent: 1, at: "2026-10-20T09:00:00.000Z"),
        Self.categorize(2, op: "c2b", parent: 2, at: "2026-10-21T10:30:00.000Z"),
        Self.categorize(3, op: "c3", parent: 1, at: "2026-10-20T09:00:00.000Z"),
        Self.split(3, op: "s3", parent: 2, at: "2026-10-22T09:00:00.000Z"),
      ], into: &s)
    #expect(s.anomalies.isEmpty)
    let (_, r) = try Self.project(s)
    #expect(try r.txn(Self.id(1))?.categorizedMs == Self.ms("2026-10-20T09:00:00.000Z"))
    #expect(try r.txn(Self.id(2))?.categorizedMs == Self.ms("2026-10-21T10:30:00.000Z"))
    #expect(try r.txn(Self.id(3))?.categorizedMs == nil)
    let sweep = try r.sweepRows()
    #expect(sweep.first { $0.id == Self.id(2) }?.categorizedMs == Self.ms("2026-10-21T10:30:00.000Z"))
  }

  @Test func aRuleFilingOnIngestIsFiledAtTheIngest() throws {
    var s = State()
    let rule = #","category":"subscriptions","category_source":{"kind":"rule","rule_id":"01JC0000000000000000000R10"},"needs_review":false"#
    let dictionary = #","category":"subscriptions","category_source":{"kind":"dictionary","bundle":"2026.10.21-1","entry":"contains:netflix"},"needs_review":false"#
    try Self.blob(
      1,
      [
        Self.txn(1, "TAILSCALE INC", posted: "2026-10-03T08:00:00.000Z", at: "2026-10-03T09:15:00.000Z", extra: rule),
        Self.txn(2, "NETFLIX.COM", posted: "2026-10-03T08:00:00.000Z", at: "2026-10-03T09:15:00.000Z", extra: dictionary),
        Self.txn(3, "TAILSCALE INC", posted: "2026-10-04T08:00:00.000Z", at: "2026-10-04T09:15:00.000Z", extra: rule),
      ], into: &s)
    try Self.blob(2, [Self.split(3, op: "s3", parent: 1, at: "2026-10-05T09:00:00.000Z")], into: &s)
    #expect(s.anomalies.isEmpty)
    let (_, r) = try Self.project(s)
    #expect(try r.txn(Self.id(1))?.categorySource == "rule")
    #expect(try r.txn(Self.id(1))?.categorizedMs == Self.ms("2026-10-03T09:15:00.000Z"))
    #expect(try r.txn(Self.id(2))?.categorySource == "dictionary")
    #expect(try r.txn(Self.id(2))?.categorizedMs == nil)
    #expect(try r.txn(Self.id(3))?.categorizedMs == nil)
  }

  static func uncategorize(_ n: Int, op: String, parent: Int, at: String) -> String {
    #"{"v":4,"type":"txn_categorized","op_id":"\#(op)","authored_at":"\#(at)","entity":{"kind":"txn","id":"\#(id(n))"},"parent_version":\#(parent),"payload":{"category":null,"needs_review":true,"source":{"kind":"none"}}}"#
  }

  static func editHome(_ n: Int, op: String, parent: Int, at: String) -> String {
    #"{"v":4,"type":"txn_edited","op_id":"\#(op)","authored_at":"\#(at)","entity":{"kind":"txn","id":"\#(id(n))"},"parent_version":\#(parent),"payload":{"amount_home_minor":"9200"}}"#
  }

  @Test func anEditAfterAFilingKeepsTheFiledAt() throws {
    var s = State()
    let rule = #","category":"subscriptions","category_source":{"kind":"rule","rule_id":"01JC0000000000000000000R10"},"needs_review":false"#
    let usd = { (raw: String) in raw.replacingOccurrences(of: #""currency":"AED""#, with: #""currency":"USD""#) }
    try Self.blob(
      1,
      [
        usd(Self.txn(1, "TAILSCALE INC", posted: "2026-10-03T08:00:00.000Z", at: "2026-10-03T09:15:00.000Z", extra: rule)),
        usd(Self.txn(2, "TAILSCALE INC", posted: "2026-10-04T08:00:00.000Z")),
      ], into: &s)
    try Self.blob(
      2,
      [
        Self.editHome(1, op: "e1", parent: 1, at: "2026-10-05T09:00:00.000Z"),
        Self.categorize(2, op: "c2", parent: 1, at: "2026-10-06T09:00:00.000Z"),
        Self.editHome(2, op: "e2", parent: 2, at: "2026-10-07T09:00:00.000Z"),
      ], into: &s)
    #expect(s.anomalies.isEmpty)
    let (_, r) = try Self.project(s)
    let one = try #require(try r.txn(Self.id(1)))
    #expect(one.amountHomeMinor == 9200 && one.categorySource == "rule")
    #expect(one.categorizedMs == Self.ms("2026-10-03T09:15:00.000Z"))
    #expect(try r.txn(Self.id(2))?.categorizedMs == Self.ms("2026-10-06T09:00:00.000Z"))
  }

  @Test func theFiledAtComesFromTheHead() throws {
    var s = State()
    try Self.blob(1, [Self.txn(1, "TAILSCALE INC", posted: "2026-08-03T08:00:00.000Z")], into: &s)
    try Self.blob(2, [Self.categorize(1, op: "c1", parent: 1, at: "2026-10-20T09:00:00.000Z")], into: &s)
    let key = State.entityKey("txn", Self.id(1))
    #expect(s.heads[key]?.categorizedAtMs == Self.ms("2026-10-20T09:00:00.000Z"))
    s.heads[key]?.categorizedAtMs = nil
    let (_, r) = try Self.project(s)
    #expect(try r.txn(Self.id(1))?.categorizedMs == nil)
  }

  @Test func aForkKeepsTheWinnersFiledAt() throws {
    var s = State()
    try Self.blob(1, [Self.txn(1, "TAILSCALE INC", posted: "2026-08-03T08:00:00.000Z")], into: &s)
    try Self.blob(2, [Self.categorize(1, op: "late", parent: 1, at: "2026-10-21T09:00:00.000Z")], into: &s)
    try Self.blob(
      3, [Self.categorize(1, op: "early", parent: 1, at: "2026-10-20T09:00:00.000Z", category: "shopping")],
      writer: "ios-1a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", into: &s)
    try Self.blob(
      4, [Self.categorize(1, op: "later", parent: 1, at: "2026-10-22T09:00:00.000Z", category: "groceries")],
      writer: "ios-2a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", into: &s)
    #expect(s.forks.count == 2)
    let (_, r) = try Self.project(s)
    let row = try #require(try r.txn(Self.id(1)))
    #expect(row.category == "groceries")
    #expect(row.categorizedMs == Self.ms("2026-10-22T09:00:00.000Z"))
  }

  @Test func aPendingCategorizeSetsFiledAt() throws {
    var s = State()
    try Self.blob(1, [Self.txn(1, "TAILSCALE INC", posted: "2026-08-03T08:00:00.000Z")], into: &s)
    let ops = try OpCodec.decodeBlobOps(
      Array(#"{"v":4,"kind":"ops","ops":[\#(Self.categorize(1, op: "p1", parent: 1, at: "2026-10-22T07:00:00.000Z"))]}"#.utf8))
    let (_, r) = try Self.project(s, pending: [ops])
    let row = try #require(try r.txn(Self.id(1)))
    #expect(row.pending)
    #expect(row.categorizedMs == Self.ms("2026-10-22T07:00:00.000Z"))
  }
}
