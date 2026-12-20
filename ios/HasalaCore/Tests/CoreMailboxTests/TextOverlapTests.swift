import CoreDomain
import CoreJSON
import CoreMail
import CoreProjection
import CoreReplay
import CoreStore
import CoreTestSupport
import CoreTime
import CoreWire
import Foundation
import Testing

@testable import CoreMailbox

enum Twins {
  static let minute: Int64 = 60_000

  static func text(
    _ id: String, bank: String? = "enbd", amount: Int64 = 1234, currency: String = "AED", direction: String = "debit",
    last4: String = "", at ms: Int64, unparsed: Bool = false
  ) -> BankTextRow {
    BankTextRow(
      id: id, bank: bank, amountMinor: unparsed ? 0 : amount, currency: unparsed ? "" : currency,
      direction: unparsed ? "" : direction, last4: last4, postedMs: ms, templateRef: nil, unparsed: unparsed)
  }

  static func overlap(_ rows: [BankTextRow]) -> TextOverlap {
    let posted = rows.map(\.postedMs)
    return TextOverlap(
      span: TextRowSpan(oldestPostedMs: posted.min() ?? 0, newestPostedMs: posted.max() ?? 0, count: rows.count), rows: rows)
  }
}

@Suite("bank texts: the overlap check on a mailbox connect (D10)")
struct TextOverlapEngineTests {
  static let amount = "12.34"

  static func byID(_ rig: Rig) async -> [String: MailboxIngestDraft] {
    Dictionary(await rig.enqueued().map { ($0.messageID, $0) }, uniquingKeysWith: { a, _ in a })
  }

  @Test("Add a mailbox after a disconnect, with texts added in between, holds the twin of a text from that gap")
  func reconnectAfterDisconnect() async throws {
    let rig = Rig()
    rig.gmail.add(SyntheticMail.enbdAlert(id: "first", dateMs: Rig.t0 - 4 * day))
    await rig.connectAndActivate()
    #expect(await Self.byID(rig)["first"]?.needsReview == false)
    await rig.ledger.setIngested(Set(await rig.enqueued().map(\.ingestID)))
    #expect(await rig.engine.disconnect())
    rig.clock.advance(3 * day)
    await rig.ledger.setTexts(Twins.overlap([Twins.text("gap", at: Rig.t0 + day)]))
    rig.gmail.add(SyntheticMail.enbdAlert(id: "gap-mail", dateMs: Rig.t0 + day + 2 * Twins.minute))
    _ = await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90)
    _ = await rig.engine.runCycle(trigger: .launch)
    let d = await Self.byID(rig)
    #expect(d["gap-mail"]?.needsReview == true)
    #expect(await rig.accounted("first") == .dup)
  }

  @Test("a takeover (Read them here instead) holds the twin of a text added while another iPhone read the mailbox")
  func takeover() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.clock.advance(11 * Twins.minute)
    await rig.server.setLink(.holder(isThisDevice: false, watchExpiresAtMs: nil))
    #expect(await rig.engine.runCycle(trigger: .launch).phase == .otherDevice)
    rig.clock.advance(day)
    await rig.ledger.setTexts(Twins.overlap([Twins.text("while-away", at: Rig.t0 + day - 30 * Twins.minute)]))
    rig.gmail.add(SyntheticMail.enbdAlert(id: "away-twin", dateMs: Rig.t0 + day - 20 * Twins.minute))
    rig.gmail.add(SyntheticMail.enbdAlert(id: "away-lone", amount: "7.00", dateMs: Rig.t0 + day - 10 * Twins.minute))
    await rig.server.setLink(.holder(isThisDevice: true, watchExpiresAtMs: nil))
    _ = await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90)
    let r = await rig.engine.runCycle(trigger: .launch)
    #expect(r.phase == .active)
    let d = await Self.byID(rig)
    #expect(d["away-twin"]?.needsReview == true && d["away-lone"]?.needsReview == false)
  }

  @Test("Add a sender pulls to head first: a text row another iPhone added holds its twin mail")
  func addASenderPullsFirst() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    let syncs = await rig.ledger.syncs
    await rig.ledger.setTextsOnPull(Twins.overlap([Twins.text("peer", at: Rig.t0 - 2 * day)]))
    rig.gmail.add(SyntheticMail.enbdAlert(id: "imp-twin", dateMs: Rig.t0 - 2 * day + 4 * Twins.minute))
    rig.gmail.add(SyntheticMail.enbdAlert(id: "imp-lone", amount: "61.00", dateMs: Rig.t0 - 2 * day))
    let r = try await rig.engine.importSender("emiratesnbd.com").get()
    #expect(r.haltedOn == nil && r.ops == 2)
    #expect(await rig.ledger.syncs == syncs + 1)
    let d = await Self.byID(rig)
    #expect(d["imp-twin"]?.needsReview == true && d["imp-lone"]?.needsReview == false)
  }

  @Test("Add a sender that cannot pull stops as offline and authors nothing")
  func addASenderOffline() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.ledger.setSyncFails(true)
    rig.gmail.add(SyntheticMail.enbdAlert(id: "imp", dateMs: Rig.t0 - 2 * day))
    let r = try await rig.engine.importSender("emiratesnbd.com").get()
    #expect(r.haltedOn == .offline && r.ops == 0)
    #expect(await Self.byID(rig)["imp"] == nil)
  }

}

@Suite("bank texts: the overlap from the synced ledger")
struct RuntimeTextOverlapTests {
  @Test("no text row: no overlap")
  func none() async throws {
    let rig = try TextRig()
    #expect(try await rig.ledger.textOverlap() == nil)
  }

  @Test("the span is the oldest and newest text row, archived included; the twins are the live text rows, unparsed included")
  func spanAndRows() async throws {
    let rig = try TextRig()
    let read = try #require(await rig.add(try TextCase.named("dib-purchase-credit-card")).added)
    let unparsed = try #require(await rig.add(try TextCase.named("dib-arabic-no-amount")).added)
    let o = try #require(try await rig.ledger.textOverlap())
    let posted = try parseInstantMs("2026-06-05T06:11:00.000Z")
    #expect(o.fromMs == posted - BankTextTwin.windowMs && o.toMs == TextRig.t0 + BankTextTwin.windowMs)
    #expect(Set(o.rows.map(\.id)) == [read.txnID, unparsed.txnID])
    #expect(o.rows.first { $0.id == unparsed.txnID }?.unparsed == true)
    try await rig.ledger.author { a throws(AuthorError) in a.annotate(txnID: read.txnID, set: [("archived", "user")]) }
    let after = try #require(try await rig.ledger.textOverlap())
    #expect(after.fromMs == o.fromMs && after.rows.map(\.id) == [unparsed.txnID])
  }
}

@Test("the bank name table names known banks and upper-cases others")
func bankNames() {
  #expect(RuntimeMailboxLedger.bankName("dib") == "DIB")
  #expect(RuntimeMailboxLedger.bankName("ei") == "Emirates Islamic")
  #expect(RuntimeMailboxLedger.bankName("zz") == "ZZ")
}
