import CoreCategorize
import CoreReplay
import CoreWire
import GRDB
import Testing

@testable import CoreProjection

@Suite("projection of a mailbox retire")
struct MailboxRetireProjectionTests {
  static let a = "u1/mbx-0000000000000000000000000000000a"
  static let b = "u1/mbx-0000000000000000000000000000000b"
  static let dictionary = try! MerchantDictionary.bundled().get()

  static func ulid(_ n: Int) -> String { "01JC" + String(repeating: "0", count: 22 - String(n).count) + String(n) }
  static func ingestID(_ n: Int) -> String { String(repeating: "0", count: 62) + (n < 10 ? "0\(n)" : "\(n)") }

  static func ingest(_ n: Int, grant: String?, provider: String = "gmail", type: String = "txn_ingested") -> String {
    let prov =
      grant.map { #","entry_method":"mailbox","provenance":{"provider":"\#(provider)","grant_id":"\#($0)","message_id":"m\#(n)"}"# }
      ?? #","entry_method":"manual""#
    return #"{"v":4,"type":"\#(type)","op_id":"op-\#(n)-\#(type)","authored_at":"2026-10-01T08:00:00.000Z","entity":{"kind":"txn","id":"\#(ulid(type == "txn_ingested" ? n : n + 50))"},"parent_version":null,"ingest_id":"\#(ingestID(n))","payload":{"amount_minor":"\#(1000 + n)","currency":"AED","direction":"debit","posted_at":"2026-10-03T08:00:00.000Z","merchant_raw":"SHOP \#(n)","last4":"4412","needs_review":false,"category":null\#(prov)}}"#
  }

  static func fold(_ blobs: [String]) throws -> State {
    var s = State()
    for (i, ops) in blobs.enumerated() {
      let body = Array(#"{"v":4,"kind":"ops","ops":[\#(ops)]}"#.utf8)
      try Replay.foldBlob(PositionedBlob(writerID: "ios-w", writerCounter: Int64(i + 1), seq: Int64(i + 1), body: body), into: &s)
    }
    return s
  }

  static func reader(_ s: State, pending: [[Op]] = []) throws -> LedgerReader {
    let db = try Projector.open(path: nil)
    try Projector.project(s, pending: pending, writerID: "ios-w", dictionary: dictionary, projectedAtMs: 0, into: db)
    return LedgerReader(db)
  }

  static let edit = #"{"v":4,"type":"txn_categorized","op_id":"op-edit","authored_at":"2026-10-01T08:00:00.000Z","entity":{"kind":"txn","id":"\#(ulid(2))"},"parent_version":1,"payload":{"category":"groceries","needs_review":false,"source":{"kind":"user"}}}"#

}
