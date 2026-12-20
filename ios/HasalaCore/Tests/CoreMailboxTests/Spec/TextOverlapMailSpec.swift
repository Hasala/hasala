import CoreMail
import CoreProjection
import CoreTestSupport
import Foundation
import HasalaSpec
import Testing

@testable import CoreMailbox

/// When a mailbox starts being read on an account that already has bank text rows (D10),
/// a mail the texts may already hold waits in Review instead of filing twice.
///
/// Rules, on Gmail and Outlook alike, over generated text rows and bank mail:
/// - Every listed mail is authored exactly once, none skipped.
/// - A mail waits in Review exactly when some live text row is its twin (the twin rule
///   is `TextRuleSpec.textTwinOfAMail`); every other mail files as it would with no texts.
/// - The text rows are read once for a cycle that authors mail, and not for one that does not. When they cannot be read,
///   no mail is authored and the cycle stops as offline; the next cycle authors it all.
/// - The same holds whether the mailbox is connected fresh, connected in place of another
///   (the switch from texts to email), or the texts and mail come after it is active.
@Suite("spec: mail beside bank texts")
struct TextOverlapMailSpec {
  static let minute: Int64 = 60_000
  static let day: Int64 = 86_400_000
  static let t0 = Rig.t0

  /// One mail lane, Gmail or Outlook, driven the same way.
  struct Lane {
    let ledger: FakeLedger
    let clock: ManualClock
    let add: (_ id: String, _ amount: String, _ dateMs: Int64) -> Void
    let connect: (_ replacing: Bool) async -> Void
    let run: (_ trigger: MailboxTrigger) async -> CycleReport
    let enqueued: () async -> [MailboxIngestDraft]

    static func gmail() -> Lane {
      let rig = Rig()
      return Lane(
        ledger: rig.ledger, clock: rig.clock, add: { rig.gmail.add(SyntheticMail.enbdAlert(id: $0, amount: $1, dateMs: $2)) },
        connect: { _ = await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90, replacing: $0) },
        run: { await rig.engine.runCycle(trigger: $0) }, enqueued: { await rig.enqueued() })
    }

    static func outlook() -> Lane {
      let rig = OutlookRig()
      return Lane(
        ledger: rig.ledger, clock: rig.clock,
        add: { rig.graph.add(SyntheticOutlookMail.enbdAlert(id: "AAkALgAA-\($0)", amount: $1, dateMs: $2)) },
        connect: { _ = await rig.engine.connect(presenter: OutlookPresenter(graph: rig.graph), backfillDays: 90, replacing: $0) },
        run: { await rig.engine.runCycle(trigger: $0) },
        enqueued: {
          rig.enqueued().map {
            MailboxIngestDraft(
              messageID: String($0.messageID.dropFirst("AAkALgAA-".count)), ingestID: $0.ingestID, internalDateMs: $0.internalDateMs,
              payload: $0.payload, needsReview: $0.needsReview)
          }
        })
    }
  }

  enum Path: CaseIterable { case fresh, inPlace, afterActive }

  struct Mail: CustomStringConvertible {
    var id: String
    var amount: String
    var dateMs: Int64
    var description: String { "\(id) \(amount) at \((dateMs - TextOverlapMailSpec.t0) / 60_000)m" }
  }

  struct Case: CustomStringConvertible {
    var outlook: Bool
    var path: Path
    var textsFail: Bool
    var mails: [Mail]
    var rows: [BankTextRow]
    var description: String { "\(outlook ? "outlook" : "gmail") \(path) fail \(textsFail) mails \(mails) rows \(rows)" }
  }

  /// When the cycle that meets mail that came after activation runs.
  static let afterActiveRun = t0 + 2 * 3_600_000

  static let amounts = ["12.34": Int64(1234), "99.99": 9999, "50.00": 5000]

  static var cases: Gen<Case> {
    Gen { d in
      let path = Gen<Path>.element(of: Path.allCases).run(&d)
      // Mail that comes after the mailbox is active is dated after it went active.
      let mails = (0...Gen<Int>.int(0...3).run(&d)).map { i in
        Mail(
          id: "m\(i)", amount: Gen<String>.element(of: ["12.34", "99.99", "50.00"]).run(&d),
          dateMs: path == .afterActive
            ? afterActiveRun - Gen<Int64>.int(1...90).run(&d) * minute
            : t0 - Gen<Int64>.int(1...20).run(&d) * day + Gen<Int64>.int(-600...600).run(&d) * minute)
      }
      let gap = Gen<Int64>.element(of: [0, 5, -5, 23 * 60, -23 * 60, 25 * 60, -25 * 60, 3 * 1440].map { $0 * minute })
      let rows = (0..<Gen<Int>.int(0...4).run(&d)).map { i in
        let anchor = mails[Gen<Int>.int(0...(mails.count - 1)).run(&d)]
        let unparsed = Gen<Int>.int(0...5).run(&d) == 0
        return BankTextRow(
          id: "t\(i)", bank: Gen<String?>.element(of: ["enbd", "enbd", nil, "dib"]).run(&d),
          amountMinor: unparsed ? 0 : Gen<Int64>.element(of: [1234, 9999, 5000] + Array(repeating: amounts[anchor.amount]!, count: 3)).run(&d),
          currency: unparsed ? "" : "AED", direction: unparsed ? "" : Gen<String>.element(of: ["debit", "debit", "credit"]).run(&d),
          last4: Gen<String>.element(of: ["", "", "8642", "1111"]).run(&d), postedMs: anchor.dateMs + gap.run(&d), templateRef: nil,
          unparsed: unparsed)
      }
      return Case(
        outlook: Gen.bool.run(&d), path: path, textsFail: Gen<Int>.int(0...4).run(&d) == 0,
        mails: mails, rows: rows)
    }
  }

  static func overlap(_ rows: [BankTextRow]) -> TextOverlap? {
    guard let oldest = rows.map(\.postedMs).min(), let newest = rows.map(\.postedMs).max() else { return nil }
    return TextOverlap(span: TextRowSpan(oldestPostedMs: oldest, newestPostedMs: newest, count: rows.count), rows: rows)
  }

  @Test("each mail is authored once, and waits in Review exactly when a text row is its twin")
  func mailBesideTexts() async throws {
    var held = 0
    try await forAll(Self.cases, count: 25) { c in
      let lane = c.outlook ? Lane.outlook() : Lane.gmail()
      let texts = Self.overlap(c.rows)
      await lane.ledger.setTextFails(c.textsFail)
      switch c.path {
      case .fresh, .inPlace:
        await lane.ledger.setTexts(texts)
        for m in c.mails { lane.add(m.id, m.amount, m.dateMs) }
        await lane.connect(c.path == .inPlace)
      case .afterActive:
        await lane.ledger.setTextFails(false)
        await lane.connect(false)
        _ = await lane.run(.launch)
        lane.clock.advance(Self.minute)
        _ = await lane.run(.refresh)
        try holds(await lane.ledger.textReads == 0, "a cycle that authored nothing read the texts")
        await lane.ledger.setTexts(texts)
        await lane.ledger.setTextFails(c.textsFail)
        for m in c.mails { lane.add(m.id, m.amount, m.dateMs) }
        lane.clock.advance(Self.afterActiveRun - lane.clock.nowMs())
      }
      let before = await lane.ledger.textReads
      let first = await lane.run(c.path == .afterActive ? .refresh : .launch)
      if c.textsFail {
        try holds(first.haltedOn == .offline && first.ops == 0, "unreadable texts: \(first)")
        try holds(await lane.enqueued().isEmpty, "authored with unreadable texts")
        await lane.ledger.setTextFails(false)
        lane.clock.advance(Self.day)
        _ = await lane.run(.launch)
      }
      let reads = await lane.ledger.textReads
      try holds(reads - before == (c.textsFail ? 2 : 1), "\(reads - before) reads of the texts for \(c.textsFail ? 2 : 1) authoring cycles")
      let drafts = await lane.enqueued()
      try holds(drafts.map(\.messageID).sorted() == c.mails.map(\.id).sorted(), "authored \(drafts.map(\.messageID))")
      for m in c.mails {
        let mail = TextTwinMail(bank: "enbd", last4: "8642", amountMinor: Self.amounts[m.amount]!, currency: "AED", direction: "debit", postedMs: m.dateMs)
        let twin = c.rows.contains { BankTextTwin.matches($0, mail) }
        let d = drafts.first { $0.messageID == m.id }!
        try holds(d.needsReview == twin && d.payload["needs_review"] == .bool(twin), "\(m): review \(d.needsReview), twin \(twin)")
        if twin { held += 1 }
      }
      lane.clock.advance(Self.minute)
      _ = await lane.run(.refresh)
      try holds(await lane.ledger.textReads == reads, "a cycle that authored nothing read the texts")
      try holds(await lane.enqueued().count == drafts.count, "a later cycle authored again")
      return true
    }
    #expect(held >= 4, "only \(held) mails had a twin")
  }
}
