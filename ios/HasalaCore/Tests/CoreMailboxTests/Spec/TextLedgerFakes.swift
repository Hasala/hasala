import CoreDomain
import CoreMailbox
import CorePrimitives
import CoreReplay
import CoreTestSupport
import Foundation

@testable import CoreMailbox

/// A bank text ledger with rows the test sets: no row is read through a window, so a
/// spec's own window checks are what count.
actor SpecTextLedger: BankTextLedger {
  nonisolated let textWrites = WriteSerial()
  var rows: [BankTextRow]
  var mail: [TextTwinMail]
  var unreadable: Bool
  var authored: [BankTextDraft] = []

  init(rows: [BankTextRow] = [], mail: [TextTwinMail] = [], unreadable: Bool = false) {
    self.rows = rows
    self.mail = mail
    self.unreadable = unreadable
  }

  func set(rows: [BankTextRow], mail: [TextTwinMail], unreadable: Bool) {
    self.rows = rows
    self.mail = mail
    self.unreadable = unreadable
  }

  func isIngested(_ ingestID: String) async -> Bool { authored.contains { $0.ingestID == ingestID } }
  func textRows(postedFromMs: Int64, toMs: Int64) async -> [BankTextRow]? { unreadable ? nil : rows }
  func mailRows(postedFromMs: Int64, toMs: Int64) async -> [TextTwinMail]? {
    unreadable ? nil : mail.filter { $0.postedMs >= postedFromMs && $0.postedMs <= toMs }
  }
  func authorText(_ draft: BankTextDraft, archiving: String?) async throws(MailboxLedgerError) -> String {
    authored.append(draft)
    return String(format: "01JC%022d", authored.count)
  }
}

/// A ledger that refuses its first drafts with the error given, recording every attempt.
actor RefusingSpecLedger: BankTextLedger {
  nonisolated let textWrites = WriteSerial()
  let refusals: Int
  let error: String
  var attempts: [(draft: BankTextDraft, archiving: String?)] = []

  init(refusing refusals: Int, with error: String = "invalid_op") {
    self.refusals = refusals
    self.error = error
  }

  func isIngested(_ ingestID: String) async -> Bool { false }
  func textRows(postedFromMs: Int64, toMs: Int64) async -> [BankTextRow]? { [] }
  func mailRows(postedFromMs: Int64, toMs: Int64) async -> [TextTwinMail]? { [] }
  func authorText(_ draft: BankTextDraft, archiving: String?) async throws(MailboxLedgerError) -> String {
    attempts.append((draft, archiving))
    if attempts.count <= refusals { throw MailboxLedgerError(error) }
    return "01JC0000000000000000000001"
  }
}

enum SpecTexts {
  /// A synthetic purchase no template reads; after eight of them with no sender the two
  /// readers agree and the next one files with no bank.
  static func novel(_ n: Int) -> TextCase {
    let amount = "\(10 + n * 7).\(String(format: "%02d", (n * 13) % 100))"
    let merchant = ["SYNTHETIC BAKERY", "SAMPLE PHARMACY", "EXAMPLE CINEMA", "SYNTHETIC GARAGE", "SAMPLE FLORIST"][n % 5]
    return TextCase(
      name: "novel-\(n)", sender: nil,
      text: "Purchase alert: AED \(amount) spent at \(merchant) using card ending 4321 on 05-06-2026. Ref SYN\(1000 + n).",
      receivedAtMs: TextRig.t0 + Int64(n) * 3_600_000)
  }

  /// Whether a draft, authored alone, folds into one row with no anomaly.
  static func folds(_ d: BankTextDraft) throws -> Bool {
    var a = OpAuthor(
      AuthorContext(writerID: TextRig.writer.string, nowMs: TextRig.t0, ownLastMs: nil, maxAuthored: [:], random: SeededRandom(seed: "spec")))
    try a.ingest(payload: d.payload, ingestID: d.ingestID)
    var s = State()
    try Replay.foldOps(try a.build().ops, seq: 1, writerID: TextRig.writer.string, into: &s)
    return s.anomalies.isEmpty && s.txns.count == 1
  }
}
