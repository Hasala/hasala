import CoreCategorize
import CoreReplay
import CoreWire
import Testing

@testable import CoreProjection

@Suite struct HomeSourceProjectionTests {
  static func blob(_ seq: Int64, _ ops: String, into s: inout State) throws {
    let body = Array(#"{"v":4,"kind":"ops","ops":[\#(ops)]}"#.utf8)
    try Replay.foldBlob(
      PositionedBlob(writerID: "ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", writerCounter: seq, seq: seq, body: body), into: &s)
  }

  static func txn(_ n: Int, _ ccy: String) -> String {
    let id = "01JC00000000000000000000\(n)0"
    let ingest = String(repeating: "0", count: 63) + "\(n)"
    return #"{"v":4,"type":"txn_ingested","op_id":"t\#(n)","authored_at":"2026-10-01T08:00:00.000Z","entity":{"kind":"txn","id":"\#(id)"},"parent_version":null,"ingest_id":"\#(ingest)","payload":{"amount_minor":"2500","currency":"\#(ccy)","direction":"debit","posted_at":"2026-10-03T08:00:00.000Z","merchant_raw":"SHOP \#(n)","last4":"4412","needs_review":true}}"#
  }

}
