import CoreJSON
import CoreWire
import Foundation
import Testing

@testable import CoreReplay

enum Copy {
  static let mid = "0123456789abcdef0123456789abcdef"
  static let pass = #","gates":{"ar":"pass","sender":"trusted","template":"enbd-card@1","card":"known","forwarded":false}"#
  static let fail = #","gates":{"ar":"fail","sender":"untrusted","template":"enbd-card@1","card":"known","forwarded":false}"#

  static func alert(
    _ n: Int, id: String, grant: String, merchant: String = "STARBUCKS DIFC", amount: String = "2700",
    at: String = "2026-10-03T08:00:00.000Z", mid: String? = nil, gates: String = Copy.fail
  ) -> String {
    let dedupe = mid.map { #","dedupe":{"message_id":"\#($0)"}"# } ?? ""
    return op(
      "txn_ingested",
      #"{"amount_minor":"\#(amount)","currency":"AED","direction":"debit","posted_at":"\#(at)","posted_precision":"time","merchant_raw":"\#(merchant)","last4":"4412","needs_review":false,"category":null,"tier":"template","entry_method":"mailbox","bank":"enbd","provenance":{"provider":"gmail","grant_id":"\#(grant)","message_id":"m\#(n)"}\#(gates)\#(dedupe)}"#,
      id: 1000 + n, entity: ("txn", id), ingest: Ids.ingest(n))
  }

  static func resolve(_ id: String, other: String, _ decision: String?, parent: Int, op opID: Int) -> String {
    op(
      "txn_copy_resolved", #"{"other_txn_id":"\#(other)","decision":\#(decision.map { "\"\($0)\"" } ?? "null")}"#, id: opID,
      entity: ("txn", id), parent: parent)
  }
}

@Suite("CoreReplay duplicate copies")
struct DuplicateCopyTests {
  @Test("a possible-duplicate notice that names a row merged away moves to the row it merged into, with its answer, at a certain or a person's merge, and Keep both brings it back")
  func noticeFollowsItsMergedRow() throws {
    var certain = Log()
    try certain.blob(Copy.alert(1, id: Ids.t1, grant: Mbx.a, mid: Copy.mid, gates: Copy.fail))
    try certain.blob(ingest(3, id: Ids.t3, amount: "2700", merchant: "STARBUCKS DIFC", extra: #","entry_method":"manual""#))
    try certain.blob(
      op(
        "txn_duplicate_disposition", #"{"other_txn_id":"\#(Ids.t1)","disposition":"same"}"#, id: 40, entity: ("txn", Ids.t3),
        parent: 1))
    #expect(certain.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1 && certain.state.txns[Ids.t3]?.duplicateDisposition == "same")
    try certain.blob(Copy.alert(2, id: Ids.t2, grant: Mbx.b, at: "2026-10-04T08:00:00.000Z", mid: Copy.mid, gates: Copy.pass))
    #expect(certain.state.txns[Ids.t1]?.mergedInto == Ids.t2)
    #expect(certain.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t2 && certain.state.txns[Ids.t3]?.duplicateDisposition == "same")
    #expect(certain.state.txns[Ids.t3]?.possibleDuplicateMovedFrom == [Ids.t1])
    #expect(certain.state.txns[Ids.t2]?.possibleDuplicateOf == nil)
    #expect(certain.kinds == ["possible_duplicate"])

    var person = Log()
    try person.blob(Copy.alert(1, id: Ids.t1, grant: Mbx.a, at: "2026-10-03T23:58:00.000Z"))
    try person.blob(Copy.alert(2, id: Ids.t2, grant: Mbx.b, at: "2026-10-04T00:03:00.000Z"))
    try person.blob(Copy.alert(3, id: Ids.t3, grant: Mbx.a, at: "2026-10-04T08:00:00.000Z"))
    #expect(person.state.txns[Ids.t2]?.copyOf == Ids.t1 && person.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t2)
    try person.blob(Copy.resolve(Ids.t2, other: Ids.t1, "merge", parent: 1, op: 50))
    #expect(person.state.txns[Ids.t2]?.mergedInto == Ids.t1)
    #expect(person.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1 && person.state.txns[Ids.t3]?.duplicateDisposition == nil)
    #expect(person.state.txns[Ids.t3]?.isLive == true)
    try person.blob(Copy.resolve(Ids.t2, other: Ids.t1, "keep_both", parent: 2, op: 51))
    #expect(person.state.txns[Ids.t2]?.isLive == true && person.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t2)
    #expect(person.state.txns[Ids.t3]?.possibleDuplicateMovedFrom.isEmpty == true)
    #expect(person.kinds == ["possible_duplicate"])
  }

  static func mergedNotice() throws -> Log {
    var log = Log()
    try log.blob(Copy.alert(1, id: Ids.t1, grant: Mbx.a, at: "2026-10-03T23:58:00.000Z"))
    try log.blob(Copy.alert(2, id: Ids.t2, grant: Mbx.b, at: "2026-10-04T00:03:00.000Z"))
    try log.blob(Copy.alert(3, id: Ids.t3, grant: Mbx.a, at: "2026-10-04T08:00:00.000Z"))
    try log.blob(
      op("txn_duplicate_disposition", #"{"other_txn_id":"\#(Ids.t2)","disposition":"same"}"#, id: 40, entity: ("txn", Ids.t3), parent: 1))
    try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, "merge", parent: 1, op: 50))
    return log
  }

  @Test("Undo of a person's merge puts the notice back on the row that returns, with its answer")
  func undoReturnsTheNotice() throws {
    var log = try Self.mergedNotice()
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1 && log.state.txns[Ids.t3]?.duplicateDisposition == "same")
    try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, nil, parent: 2, op: 51))
    let s = log.state
    #expect(s.txns[Ids.t2]?.isHeldCopy == true)
    #expect(s.txns[Ids.t3]?.possibleDuplicateOf == Ids.t2 && s.txns[Ids.t3]?.duplicateDisposition == "same")
    #expect(s.txns[Ids.t3]?.possibleDuplicateMovedFrom.isEmpty == true)
    #expect(log.kinds == ["possible_duplicate"])
  }

  @Test("a newer answer or notice written after the merge stays when the merge is undone")
  func newerAnswerStays() throws {
    var answered = try Self.mergedNotice()
    try answered.blob(
      op("txn_duplicate_disposition", #"{"other_txn_id":"\#(Ids.t1)","disposition":"different"}"#, id: 60, entity: ("txn", Ids.t3), parent: 2))
    #expect(answered.state.txns[Ids.t3]?.possibleDuplicateMovedFrom.isEmpty == true)
    try answered.blob(Copy.resolve(Ids.t2, other: Ids.t1, "keep_both", parent: 2, op: 61))
    #expect(answered.state.txns[Ids.t2]?.isLive == true)
    #expect(answered.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1 && answered.state.txns[Ids.t3]?.duplicateDisposition == "different")

    var cleared = try Self.mergedNotice()
    try cleared.blob(op("txn_edited", #"{"possible_duplicate_of":null}"#, id: 60, entity: ("txn", Ids.t3), parent: 2))
    try cleared.blob(Copy.resolve(Ids.t2, other: Ids.t1, nil, parent: 2, op: 61))
    #expect(cleared.state.txns[Ids.t2]?.isHeldCopy == true)
    #expect(cleared.state.txns[Ids.t3]?.possibleDuplicateOf == nil && cleared.state.txns[Ids.t3]?.duplicateDisposition == nil)
  }

  @Test("a notice moved by two merges goes back to the row it named when that row returns, by Undo or by a removal")
  func noticeAcrossTwoMerges() throws {
    func twice() throws -> Log {
      var log = Log()
      try log.blob(Copy.alert(1, id: Ids.t1, grant: Mbx.a, at: "2026-10-03T23:58:00.000Z", mid: Copy.mid))
      try log.blob(Copy.alert(2, id: Ids.t2, grant: Mbx.b, at: "2026-10-04T00:03:00.000Z"))
      try log.blob(Copy.alert(3, id: Ids.t3, grant: Mbx.a, at: "2026-10-04T08:00:00.000Z"))
      try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, "merge", parent: 1, op: 50))
      try log.blob(Copy.alert(4, id: Ids.ulid(7), grant: Mbx.b, at: "2026-10-03T23:58:00.000Z", mid: Copy.mid, gates: Copy.pass))
      return log
    }
    var log = try twice()
    #expect(log.state.txns[Ids.t1]?.mergedInto == Ids.ulid(7) && log.state.txns[Ids.t2]?.mergedInto == Ids.ulid(7))
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.ulid(7))
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateMovedFrom == [Ids.t2, Ids.t1])
    try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, nil, parent: 2, op: 51))
    #expect(log.state.txns[Ids.t2]?.isLive == true && log.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t2)
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateMovedFrom.isEmpty == true)

    var removed = try twice()
    try removed.blob(Mbx.retire(Mbx.b, id: 60))
    #expect(removed.state.txns[Ids.t1]?.isLive == true && removed.state.txns[Ids.t2]?.retiredBy == "op-60")
    #expect(removed.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1)
    #expect(removed.state.txns[Ids.t3]?.possibleDuplicateMovedFrom.isEmpty == true)
  }

  @Test("Keep apart of a transfer pair merged without the person puts the notice back on the alert")
  func keepApartReturnsTheNotice() throws {
    var log = Log()
    try log.blob(Notice.alert(1, id: Ids.t1, at: "2026-10-03T10:00:00.000Z"))
    try log.blob(
      Notice.row(
        3, id: Ids.t3, template: Notice.card, merchant: "MB FUND TRANSFER DEBIT", last4: "0606", at: "2026-10-03T15:00:00.000Z",
        grant: Mbx.b))
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1)
    try log.blob(Notice.row(2, id: Ids.t2, template: Notice.arabic, at: "2026-10-03T10:05:00.000Z"))
    #expect(log.state.txns[Ids.t1]?.mergedInto == Ids.t2 && log.state.txns[Ids.t1]?.mergeKind == "transfer")
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t2)
    try log.blob(Copy.resolve(Ids.t1, other: Ids.t2, "keep_both", parent: 1, op: 50))
    #expect(log.state.txns[Ids.t1]?.isLive == true)
    #expect(log.state.txns[Ids.t3]?.possibleDuplicateOf == Ids.t1 && log.state.txns[Ids.t3]?.duplicateDisposition == nil)
    #expect(log.kinds == ["possible_duplicate"])
  }

  static func winnerNamesItsCopy(answer: String?) throws -> Log {
    var log = Log()
    try log.blob(Copy.alert(1, id: Ids.t1, grant: Mbx.a))
    try log.blob(Copy.alert(2, id: Ids.t2, grant: Mbx.b, merchant: "starbucks difc", at: "2026-10-03T08:04:00.000Z"))
    try log.blob(op("txn_edited", #"{"merchant_raw":"starbucks difc"}"#, id: 40, entity: ("txn", Ids.t1), parent: 1))
    if let answer {
      try log.blob(
        op("txn_duplicate_disposition", #"{"other_txn_id":"\#(Ids.t2)","disposition":"\#(answer)"}"#, id: 41, entity: ("txn", Ids.t1), parent: 2))
    }
    #expect(log.state.txns[Ids.t2]?.isHeldCopy == true && log.state.txns[Ids.t1]?.possibleDuplicateOf == Ids.t2)
    try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, "merge", parent: 1, op: 50))
    #expect(log.state.txns[Ids.t2]?.mergedInto == Ids.t1)
    #expect(log.state.txns[Ids.t1]?.possibleDuplicateOf == nil && log.state.txns[Ids.t1]?.possibleDuplicateMovedFrom == [Ids.t2])
    return log
  }

  @Test("a merge takes away the notice the row that stays had on the merged row, and Undo or Keep both puts it back with its answer")
  func winnerNoticeComesBack() throws {
    var undone = try Self.winnerNamesItsCopy(answer: nil)
    try undone.blob(Copy.resolve(Ids.t2, other: Ids.t1, nil, parent: 2, op: 51))
    #expect(undone.state.txns[Ids.t2]?.isHeldCopy == true)
    #expect(undone.state.txns[Ids.t1]?.possibleDuplicateOf == Ids.t2 && undone.state.txns[Ids.t1]?.duplicateDisposition == nil)
    #expect(undone.state.txns[Ids.t1]?.possibleDuplicateMovedFrom.isEmpty == true)

    var kept = try Self.winnerNamesItsCopy(answer: "different")
    try kept.blob(Copy.resolve(Ids.t2, other: Ids.t1, "keep_both", parent: 2, op: 51))
    #expect(kept.state.txns[Ids.t2]?.isLive == true && kept.state.txns[Ids.t2]?.copyDecision == "keep_both")
    #expect(kept.state.txns[Ids.t1]?.possibleDuplicateOf == Ids.t2 && kept.state.txns[Ids.t1]?.duplicateDisposition == "different")
    #expect(kept.state.txns[Ids.t1]?.possibleDuplicateMovedFrom.isEmpty == true)
    #expect(kept.kinds == ["possible_duplicate"])
  }

  @Test("the notice a merge took from the row that stays clears when the merged row leaves with its mailbox")
  func winnerNoticeClearsWhenTheMergedRowLeaves() throws {
    var log = try Self.winnerNamesItsCopy(answer: "same")
    try log.blob(Mbx.retire(Mbx.b, id: 60))
    let s = log.state
    #expect(s.txns[Ids.t2]?.retiredBy == "op-60" && s.txns[Ids.t1]?.isLive == true)
    #expect(s.txns[Ids.t1]?.possibleDuplicateOf == nil && s.txns[Ids.t1]?.duplicateDisposition == nil)
    #expect(s.txns[Ids.t1]?.possibleDuplicateMovedFrom.isEmpty == true)
  }
}

enum Notice {
  static let arabic = "dib.transfer.v1@1"
  static let english = "dib.money-transfer.v1@1"
  static let account = "dib.account.v1@3"
  static let card = "dib.card.v1@2"

  static func row(
    _ n: Int, id: String, template: String, merchant: String = "DIB TRANSFER", last4: String = "0909",
    amount: String = "314159", at: String = "2026-10-03T10:00:00.000Z", direction: String = "debit",
    precision: String = "time", grant: String = Mbx.a, mid: String? = nil, verified: Bool = true, kind: String? = nil
  ) -> String {
    let dedupe = mid.map { #","dedupe":{"message_id":"\#($0)"}"# } ?? ""
    let marker = kind.map { #","kind":\#($0)"# } ?? ""
    let gates =
      verified
      ? #"{"ar":"pass","sender":"trusted","template":"\#(template)","card":"unknown","forwarded":false\#(marker)}"#
      : #"{"ar":"fail","sender":"untrusted","template":"\#(template)","card":"unknown","forwarded":false\#(marker)}"#
    return op(
      "txn_ingested",
      #"{"amount_minor":"\#(amount)","currency":"AED","direction":"\#(direction)","posted_at":"\#(at)","posted_precision":"\#(precision)","merchant_raw":"\#(merchant)","last4":"\#(last4)","needs_review":true,"category":null,"tier":"template","entry_method":"mailbox","bank":"dib","provenance":{"provider":"gmail","grant_id":"\#(grant)","message_id":"m\#(n)"},"gates":\#(gates)\#(dedupe)}"#,
      id: 1000 + n, entity: ("txn", id), ingest: Ids.ingest(n))
  }

  static func alert(
    _ n: Int, id: String, at: String, merchant: String = "MB FUND TRANSFER DEBIT", amount: String = "314159",
    direction: String = "debit", precision: String = "time", grant: String = Mbx.a
  ) -> String {
    row(
      n, id: id, template: account, merchant: merchant, last4: "0606", amount: amount, at: at, direction: direction,
      precision: precision, grant: grant)
  }
}

@Suite("CoreReplay transfer notice copies")
struct TransferCopyTests {
  @Test("an alert the person filed before its notice came carries its category to the notice")
  func alertFirstCarriesEdits() throws {
    var log = Log()
    try log.blob(Notice.alert(1, id: Ids.t1, at: "2026-10-03T10:00:00.000Z"))
    try log.blob(
      op(
        "txn_categorized", #"{"category":"dining","needs_review":false,"source":{"kind":"user"}}"#, id: 40, entity: ("txn", Ids.t1),
        parent: 1))
    try log.blob(Notice.row(2, id: Ids.t2, template: Notice.arabic, merchant: "SAMPLE PAYEE", at: "2026-10-03T10:04:00.000Z"))
    let s = log.state
    #expect(s.txns[Ids.t1]?.mergedInto == Ids.t2)
    #expect(s.txns[Ids.t2]?.category == "dining" && s.txns[Ids.t2]?.categorySource?.kind == .user)
    #expect(s.txns[Ids.t2]?.needsReview == false)
    #expect(log.kinds.isEmpty)
  }

  @Test("clearing keep both carries what the person set on the alert to the row that stays")
  func undoCarriesEdits() throws {
    var log = Log()
    try log.blob(Notice.row(1, id: Ids.t1, template: Notice.arabic))
    try log.blob(Notice.alert(2, id: Ids.t2, at: "2026-10-03T10:02:00.000Z"))
    try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, "keep_both", parent: 1, op: 50))
    try log.blob(
      op(
        "txn_categorized", #"{"category":"dining","needs_review":false,"source":{"kind":"user"}}"#, id: 51, entity: ("txn", Ids.t2),
        parent: 2))
    try log.blob(Copy.resolve(Ids.t2, other: Ids.t1, nil, parent: 3, op: 52))
    let s = log.state
    #expect(s.txns[Ids.t2]?.mergedInto == Ids.t1)
    #expect(s.txns[Ids.t1]?.category == "dining" && s.txns[Ids.t1]?.categorySource?.kind == .user)
  }
}
