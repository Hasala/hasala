import CoreExtract
import CoreTemplate
import Foundation
import HasalaSpec
import Testing

@testable import CoreMailbox

/// How the two readers take the wording of a text no template reads.
///
/// The table below is data: each synthetic wording names the rules it must keep. Every
/// wording is read as a stream of eight texts with no sender (so the learned reader can
/// come to agree with the rules reader), with generated amounts, and the rules are
/// checked on every text of the stream:
/// - direction: every reading with fields has this direction;
/// - neverFiles: every text is kept for Review and none files by itself, however many
///   came before; files: once the readers agree, the stream files (so the holds are not
///   vacuous);
/// - ambiguous / notAmbiguous: the readers flag (some text) / never flag the direction as
///   resting only on transfer, sent or a move between your own accounts;
/// - pending, holds, transferNotice: the hold the wording carries; paymentShape: a first
/// such text from any sender is kept for Review, never dropped.
@Suite("spec: reader wording")
struct TextWordingSpec {
  enum Check: Sendable {
    case direction(String)
    case notCredit
    case neverFiles
    case files
    case ambiguous
    case ambiguousOnEvery
    case notAmbiguous
    case combinedDebit
    case pending
    case holds
    case bothReadersCredit
    case transferNotice
    case paymentShape
  }

  struct Wording: Sendable {
    let make: @Sendable (_ amount: String, _ n: Int) -> String
    let checks: [Check]
  }

  static let table: [Wording] = [
    Wording(
      make: { a, _ in "AED \(a) has been withdrawn from your account XXX4321. Any remaining instalments will be processed as scheduled." },
      checks: [.pending, .direction("debit"), .neverFiles]),
    Wording(
      make: { a, _ in "AED \(a) has been debited from your account XXX4321 at SAMPLE SHOP on 05-06-2026." },
      checks: [.direction("debit"), .files]),
    Wording(
      make: { a, _ in "AED \(a) has been transferred to your account XXX4321. The available balance is AED 9,876.00." },
      checks: [.direction("credit"), .notAmbiguous]),
    Wording(
      make: { a, _ in "AED \(a) has been credited to your account XXX4321. Available balance AED 9,876.00." },
      checks: [.direction("credit"), .notAmbiguous]),
    Wording(
      make: { a, _ in "AED \(a) has been deposited into your savings account XXX4321 on 05-06-2026." },
      checks: [.direction("credit"), .notAmbiguous]),
    Wording(
      make: { a, n in "AED \(a) transferred to SAMPLE PERSON on 05-06-2026 10:15. Ref SYN\(3000 + n)." },
      checks: [.ambiguous, .neverFiles]),
    Wording(make: { a, n in "You sent AED \(a) to SAMPLE PERSON on 05-06-2026. Ref SYN\(3100 + n)." }, checks: [.ambiguous, .neverFiles]),
    Wording(
      make: { a, n in "Transfer of AED \(a) to SAMPLE PERSON on 05-06-2026 done. Ref SYN\(3200 + n)." }, checks: [.ambiguous, .neverFiles]),
    Wording(
      make: { a, _ in
        "Purchase of AED \(a) at SAMPLE SHOP with card XXX4321 on 05-06-2026. Cashback of AED 1.20 will be credited to your account."
      },
      checks: [.direction("debit"), .combinedDebit]),
    Wording(
      make: { a, _ in "AED \(a) was debited with card XXX4321 for transfers to SAMPLE WALLET on 05-06-2026." },
      checks: [.direction("debit"), .notAmbiguous, .files]),
    Wording(
      make: { a, _ in "AED \(a) transferred from your account XXX4321 to SAMPLE PERSON on 05-06-2026." },
      checks: [.direction("debit"), .notAmbiguous]),
    Wording(
      make: { a, _ in "AED \(a) transferred from your debit card XXX4321 to SAMPLE PERSON on 05-06-2026." },
      checks: [.direction("debit"), .notAmbiguous]),
    Wording(
      make: { a, _ in "AED \(a) transferred from your credit card XXX4321 to SAMPLE PERSON on 05-06-2026." },
      checks: [.direction("debit"), .notAmbiguous]),
    Wording(
      make: { a, _ in "AED \(a) has been credited to your loan account XXX2222 from your account XXX1111 on 05-06-2026." },
      checks: [.ambiguous, .neverFiles]),
    Wording(
      make: { a, _ in "AED \(a) has been transferred to your savings account XXX2222 from your current account XXX1111." },
      checks: [.ambiguous, .neverFiles]),
    Wording(make: { a, _ in "Transferred AED \(a) to your account XXX4321 on 05-06-2026." }, checks: [.bothReadersCredit, .direction("credit"), .notAmbiguous]),
    Wording(make: { a, _ in "Credited \(a) AED to your account XXX4321 on 05-06-2026." }, checks: [.bothReadersCredit, .direction("credit"), .notAmbiguous]),
    Wording(
      make: { a, _ in "AED \(a) transferred from your account XXX1111 to your card XXX2222 on 05-06-2026." },
      checks: [.ambiguousOnEvery, .neverFiles]),
    Wording(
      make: { a, _ in "AED \(a) has been transferred to your beneficiary account XXX2222 on 05-06-2026." },
      checks: [.notCredit, .direction("debit"), .neverFiles]),
    Wording(
      make: { a, _ in "Standing instruction of AED \(a) has been debited from your account XXX4321 to SAMPLE PERSON." },
      checks: [.holds, .neverFiles]),
    Wording(
      make: { a, _ in "AED \(a) has been deposited to your account XXX4321, to be confirmed after clearing." }, checks: [.holds, .neverFiles]),
    Wording(
      make: { a, _ in "AED \(a) has been withdrawn from your account XXX4321 to your Global Equities trading account." },
      checks: [.holds, .neverFiles]),
    Wording(
      make: { a, _ in "Bill Pymt for SAMPLE TELECOM of AED \(a) has been made using Credit Card XXX1234 on 05-06-2026." },
      checks: [.paymentShape, .direction("debit")]),
    Wording(
      make: { a, _ in "AED \(a) has been deducted from your account XXX1234 for issuance of SAMPLE CERTIFICATE." },
      checks: [.paymentShape, .direction("debit")]),
    Wording(make: { a, _ in "Payment for SAMPLE UTILITY of AED \(a) made using card XXX1234." }, checks: [.paymentShape, .direction("debit")]),
    Wording(
      make: { a, n in
        "Fund transfer of AED \(a) to \(["SYNTHETIC PAYEE", "SAMPLE LANDLORD", "EXAMPLE TRADING"][n % 3]) from your account ending 4321 on 05-06-2026 was completed. Ref SYN\(2000 + n)."
      },
      checks: [.transferNotice, .neverFiles]),
  ]

  static func files(_ k: BankTextKept?) -> Bool {
    k.map { BankTextPayload.filesItself($0, link: .notLinked, origin: .automation, transferPartner: false) } ?? false
  }

  /// One wording read as a stream of texts with no sender, in both readers.
  static func stream(_ w: Wording, _ amounts: [Int64], templates: [CompiledTemplate]) -> [(text: String, kept: BankTextKept?, reading: ExtractReading)] {
    var layouts = LearnedLayouts()
    return amounts.enumerated().map { n, fils in
      let at = TextRig.t0 + Int64(n) * 3_600_000
      let text = w.make(SpecGen.written(fils), n)
      let input = ExtractInput(sender: "sms:", subject: "", text: BankTextReader.normalized(text), receivedAtMs: at, listUnsubscribe: false)
      let (reading, _) = CombinedReader.read(input, layouts)
      let (r, next) = BankTextReader.read(BankTextArrival(text: text, sender: nil, receivedAtMs: at), templates: templates, layouts: layouts)
      layouts = next
      return (text, r.kept, reading)
    }
  }

  static func check(_ w: Wording, _ amounts: [Int64]) throws {
    let s = stream(w, amounts, templates: w.checks.contains { if case .transferNotice = $0 { true } else { false } } ? BankTextReader.templates : [])
    let first = s[0].text
    for c in w.checks {
      switch c {
      case .direction(let d):
        for x in s { if let f = x.kept?.fields { try holds(f.direction == d, "\(x.text): \(f.direction), want \(d)") } }
      case .notCredit:
        try holds(s.allSatisfy { $0.reading.direction != .credit }, "\(first): read as a credit")
      case .neverFiles:
        for x in s { try holds(x.kept != nil && !files(x.kept), "\(x.text): \(x.kept == nil ? "dropped" : "files")") }
      case .files:
        try holds(s.contains { files($0.kept) }, "\(first): never files, so its holds would prove nothing")
      case .ambiguous:
        try holds(s.contains { $0.reading.directionAmbiguous }, "\(first): never ambiguous")
        try holds(s.allSatisfy { !$0.reading.meetsFilingBar && $0.kept?.readerConfident != true }, "\(first): an ambiguous text met the bar")
      case .ambiguousOnEvery:
        try holds(s.allSatisfy { $0.reading.directionAmbiguous && !$0.reading.meetsFilingBar }, "\(first): not ambiguous on every text")
      case .notAmbiguous:
        try holds(s.allSatisfy { !$0.reading.directionAmbiguous }, "\(first): ambiguous")
      case .combinedDebit:
        try holds(s.allSatisfy { $0.reading.direction == .debit }, "\(first): the readers did not read a debit")
      case .pending:
        try holds(s.allSatisfy { $0.reading.pendingWordingHeld && !$0.reading.meetsFilingBar }, "\(first): pending wording not held")
      case .holds:
        try holds(TextGate.holdsFiling(first) && s.allSatisfy { $0.kept?.readerConfident == false }, "\(first): not held")
      case .bothReadersCredit:
        let input = ExtractInput(sender: "sms:", subject: "", text: first, receivedAtMs: TextRig.t0, listUnsubscribe: false)
        try holds(CombinedReader.readRules(input).direction == .credit, "\(first): the rules reader reads no credit")
        try holds(CombinedReader.readLearned(input, LearnedLayouts()).0.direction == .credit, "\(first): the learned reader reads no credit")
      case .transferNotice:
        try holds(s.allSatisfy { $0.kept?.template == nil && $0.kept?.readerConfident == false }, "\(first): a notice met the bar")
        try holds(s.contains { $0.reading.kind == .transferNotice && $0.reading.meetsFilingBar }, "\(first): the readers never agreed on a notice")
      case .paymentShape:
        try holds(TextGate.hasPaymentShape(first, lenient: true) && TextGate.hasPaymentShape(first, lenient: false), "\(first): no payment shape")
        for sender in [nil, "EmiratesNBD", "+971500000000"] as [String?] {
          let k = BankTextReader.read(BankTextArrival(text: first, sender: sender, receivedAtMs: TextRig.t0), templates: []).reading.kept
          try holds(k != nil && !files(k), "\(first) from \(sender ?? "none"): \(k == nil ? "dropped" : "files")")
          if let f = k?.fields { try holds(f.direction == "debit", "\(first): \(f.direction)") }
        }
      }
    }
  }

  @Test("each wording keeps its rules over generated amounts, read as a stream of texts")
  func wordings() throws {
    let amounts = Gen<[Int64]> { d in (0..<8).map { _ in Gen<Int64>.int(1_00...99_999_99).run(&d) } }
    try forAll(zip(Gen<Int>.int(0...(Self.table.count - 1)), amounts), count: 40) { (i, amounts) in
      try Self.check(Self.table[i], amounts)
      return true
    }
    // And every wording at least once, with the amounts of the old example streams.
    let plain: [Int64] = (0..<8).map { (n: Int) -> Int64 in Int64(4_000 + n * 1_100 + (n * 17) % 100) }
    for w in Self.table { try Self.check(w, plain) }
  }

  /// A template hit that names a standing instruction or a clearing is held for Review.
  @Test("a template hit naming a standing instruction or a clearing is held", arguments: ["", " Standing instruction.", " Subject to clearing."])
  func templateHitNotSettled(_ tail: String) throws {
    let c = try TextCase.named("dib-purchase-credit-card")
    let k = try #require(BankTextReader.read(BankTextArrival(text: c.text + tail, sender: c.sender, receivedAtMs: c.receivedAtMs)).reading.kept)
    #expect(k.template != nil && k.held == !tail.isEmpty)
    #expect(Self.files(k) == tail.isEmpty)
  }

  @Test("a text with an amount too large to hold is read without stopping and does not file")
  func oversizedAmount() {
    for text in ["AED 92233720368547758.08 paid at SHOP.", "BHD 9223372036854775.808 paid at SHOP."] {
      #expect(!Self.files(BankTextReader.read(BankTextArrival(text: text, sender: nil, receivedAtMs: TextRig.t0), templates: []).reading.kept))
    }
  }

  @Test("an ambiguous direction keeps the readers' check on a template's amount")
  func ambiguousDirectionStillChecksTemplates() throws {
    let input = ExtractInput(
      sender: "sms:", subject: "", text: BankTextReader.normalized("AED 1,000.00 transferred to SAMPLE PERSON on 05-06-2026."),
      receivedAtMs: TextRig.t0, listUnsubscribe: false)
    var reading = ExtractReading(
      outcome: .transaction, amountMinor: 100_000, currency: "AED", direction: .debit, confidencePercent: 90, agreed: true,
      rulesConfidencePercent: 90, learnedConfidencePercent: 90, readersAgree: true)
    reading.directionAmbiguous = true
    #expect(reading.readersConfirm && !reading.meetsFilingBar)
    let verdict = try #require(CombinedReader.templateVerdict(input, amountMinor: 10_000, currency: "AED", direction: .debit) { reading })
    #expect(verdict.holds.contains(.readersDisagree))
  }
}
