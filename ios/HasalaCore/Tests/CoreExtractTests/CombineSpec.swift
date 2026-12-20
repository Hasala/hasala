import HasalaSpec
import Testing

@testable import CoreExtract

/// How the two readers' answers combine, and when a reading may file on its own, stated as a
/// model and checked over generated readings:
/// - two readings agree only on the same amount and currency, directions that match or one of
///   them guessed, a currency one of them stated, and a learned layout: then the answer takes
///   the higher confidence plus five (at most 95) and the stated direction; the same amount
///   otherwise caps at 60 (50 on a direction conflict); different amounts cap at 50; a lone
///   reader caps at 60;
/// - the readers agree only on the same amount, currency and stated direction;
/// - a reading files only when it clears the agreement bar, both readers reach 80 on their own
///   and agree, its direction is not ambiguous, no AED override was used and no pending wording
///   is held; it is usable only with an amount in range, an ISO-shaped currency and a direction;
/// - a template hit is held when its AED amount is not confirmed by readers that read it
///   themselves, when confident readers contradict it, when its currency is not ISO, and when
///   pending wording is present; a pending transfer status sets it aside.
@Suite("Combine spec")
struct CombineSpec {
  struct Mismatch: Error, CustomStringConvertible { let description: String }

  nonisolated(unsafe) static let reading: Gen<Reading> = Gen { d in
    var r = Reading()
    r.isTransaction = d.draw(5) != 0
    r.amountMinor = [nil, 100, 100, 200][Int(d.draw(3))]
    r.currency = [nil, "AED", "AED", "USD"][Int(d.draw(3))]
    r.currencyExplicit = d.draw(3) != 0
    r.merchant = [nil, "X", "Y"][Int(d.draw(2))]
    r.direction = [nil, "debit", "debit", "credit"][Int(d.draw(3))]
    r.directionGuessed = d.draw(3) == 0
    r.fromLayout = d.draw(3) != 0
    r.confidence = [0, 40, 70, 79, 80, 85, 90, 93, 95][Int(d.draw(8))]
    return r
  }

  @Test("two readings combine as the model says: agreement, confidence, direction, amount")
  func combine() throws {
    try forAll(zip(Self.reading, Self.reading), count: 3_000) { l, r in
      let (out, agreed) = CombinedReader.combine(learned: l, rules: r)
      let same = l.amountMinor == r.amountMinor && l.currency == r.currency
      let dirsAgree = l.direction == r.direction || l.directionGuessed || r.directionGuessed
      let wantAgreed = l.isTransaction && r.isTransaction && same && dirsAgree && (l.currencyExplicit || r.currencyExplicit) && l.fromLayout
      if agreed != wantAgreed { throw Mismatch(description: "agreed \(agreed)") }
      let wantConfidence: Int
      let base: Reading
      switch (l.isTransaction, r.isTransaction) {
      case (true, true) where wantAgreed:
        base = l.confidence >= r.confidence ? l : r
        wantConfidence = min(95, max(l.confidence, r.confidence) + 5)
        let stated = l.directionGuessed && !r.directionGuessed ? r.direction : r.directionGuessed && !l.directionGuessed ? l.direction : base.direction
        if out.direction != stated { throw Mismatch(description: "direction \(String(describing: out.direction))") }
        if !out.currencyExplicit { throw Mismatch(description: "an agreed currency is stated") }
      case (true, true) where same:
        base = r
        wantConfidence = min(r.confidence, dirsAgree ? 60 : 50)
        if out.merchant != (r.merchant ?? l.merchant) { throw Mismatch(description: "merchant") }
      case (true, true):
        base = l.confidence >= r.confidence ? l : r
        wantConfidence = min(base.confidence, 50)
      case (true, false):
        base = l
        wantConfidence = min(l.confidence, 60)
      case (false, true):
        base = r
        wantConfidence = min(r.confidence, 60)
      default:
        if out.isTransaction || out.amountMinor != nil { throw Mismatch(description: "no reader, yet a transaction") }
        return true
      }
      if out.confidence != wantConfidence { throw Mismatch(description: "confidence \(out.confidence), want \(wantConfidence)") }
      if out.amountMinor != base.amountMinor || out.currency != base.currency || !out.isTransaction {
        throw Mismatch(description: "took \(String(describing: out.amountMinor)) \(String(describing: out.currency))")
      }
      let agreeWant = l.isTransaction && r.isTransaction && l.amountMinor != nil && l.amountMinor == r.amountMinor && l.currency != nil
        && l.currency == r.currency && l.direction != nil && l.direction == r.direction && !l.directionGuessed && !r.directionGuessed
      return CombinedReader.readersAgree(l, r) == agreeWant
    }
  }

  nonisolated(unsafe) static let extractReading: Gen<ExtractReading> = Gen { d in
    var x = ExtractReading(
      outcome: ExtractOutcome.allCases[Int(d.draw(3))], amountMinor: [nil, 0, 1_000, ExtractReading.maxAmountMinor, ExtractReading.maxAmountMinor + 1][Int(d.draw(4))],
      currency: [nil, "AED", "aed", "SAR", "AEDX"][Int(d.draw(4))], direction: [nil, .debit, .credit][Int(d.draw(2))],
      confidencePercent: [70, 79, 80, 90][Int(d.draw(3))], agreed: d.draw(3) != 0,
      rulesConfidencePercent: [0, 79, 80, 85][Int(d.draw(3))], learnedConfidencePercent: [0, 79, 80, 85][Int(d.draw(3))],
      readersAgree: d.draw(3) != 0, aedFromOverride: d.draw(3) == 0)
    x.directionAmbiguous = d.draw(4) == 0
    x.aedOverrideUsed = d.draw(4) == 0
    x.pendingWordingHeld = d.draw(4) == 0
    return x
  }

  @Test("a reading files only when every gate is open, and is usable only with an amount in range, a currency and a direction")
  func filingGate() throws {
    try forAll(Self.extractReading, count: 2_000) { x in
      let tx = x.outcome == .transaction && x.agreed && x.amountMinor != nil && x.currency != nil
      let bar = tx && x.confidencePercent >= 80
      let confirm = tx && x.readersAgree && x.direction != nil && x.rulesConfidencePercent >= 80 && x.learnedConfidencePercent >= 80
      let files = bar && confirm && !x.directionAmbiguous && !x.aedOverrideUsed && !x.pendingWordingHeld
      let usable = x.direction != nil && (x.amountMinor ?? 0) > 0 && (x.amountMinor ?? 0) <= ExtractReading.maxAmountMinor
        && x.currency.map { $0.count == 3 && $0.allSatisfy { $0.isASCII && $0.isUppercase } } == true
      if x.meetsAgreementBar != bar { throw Mismatch(description: "agreement bar") }
      if x.readersConfirm != confirm { throw Mismatch(description: "readers confirm") }
      if x.meetsFilingBar != files { throw Mismatch(description: "filing bar") }
      return x.isUsable == usable
    }
  }

  static let mails: [(name: String, input: ExtractInput, signal: ExtractPending, aside: Bool)] = [
    ("card", Mails.cardPurchaseEN(amount: "10.00", merchant: "SAMPLE SHOP"), .none, false),
    (
      "foreign", Mails.input("bank-c.example", subject: "Transaction advice", ["USD12.50 has been debited from your account 012XXX34XXX56. AED 45.91 debited in local currency."]),
      .none, false
    ),
    (
      "phrase", Mails.input("bank-c.example", subject: "Transaction advice", ["AED120.00 has been withdrawn from your account 012XXX34XXX56. Any remaining instalments will be processed as scheduled."]),
      .phrase, false
    ),
    ("two statuses", Mails.input("bank-c.example", subject: "Money Transfer", ["Transfer Amount: AED 250.00", "Status: Pending", "Transaction Status: Completed"]), .status, false),
    ("pending transfer", Mails.input("bank-c.example", subject: "Money Transfer", ["Transfer Amount: AED 250.00", "Status: Pending"]), .status, true),
  ]

  @Test("a template hit is held, kept or set aside exactly as the model says, whatever the readers read")
  func templateVerdict() throws {
    let gen = zip(
      Gen.int(0...(Self.mails.count - 1)),
      zip(Gen.element(of: [1_250, 1_000, 100, 4_591] as [Int64]), Gen.element(of: ["AED", "DHS", "USD", "XYZ", "SAR"]), Gen.element(of: [ExtractDirection.debit, .credit])),
      Self.extractReading.optional())
    try forAll(gen, count: 2_000) { m, hit, reading in
      let mail = Self.mails[m]
      var called = false
      let got = CombinedReader.templateVerdict(mail.input, amountMinor: hit.0, currency: hit.1, direction: hit.2) {
        called = true
        return reading
      }
      if mail.aside {
        if got != nil || called { throw Mismatch(description: "a pending transfer is set aside before the readers run") }
        return true
      }
      var want = ExtractTemplateVerdict(amountMinor: hit.0, currency: hit.1)
      if let iso = ExtractCurrency.iso(hit.1) {
        want.currency = iso
        if let aed = CombinedReader.aedAmount(mail.input, foreign: hit.0, currency: iso), aed <= ExtractReading.maxAmountMinor {
          (want.amountMinor, want.currency, want.aedOver) = (aed, "AED", iso)
          let confirmed = reading.map { $0.outcome == .transaction && $0.agreed && !$0.aedFromOverride && $0.amountMinor == aed && $0.currency == "AED" } ?? false
          if !confirmed { want.holds.append(.aedNotConfirmed) }
        }
        if let reading, reading.readersConfirm,
          reading.amountMinor != want.amountMinor || reading.currency != want.currency || reading.direction != hit.2
        {
          want.holds.append(.readersDisagree)
        }
      } else {
        want.holds.append(.currencyNotISO)
      }
      if mail.signal == .phrase { want.holds.append(.pendingPhrase) }
      if mail.signal == .status { want.holds.append(.pendingStatus) }
      if got != want { throw Mismatch(description: "\(mail.name): got \(String(describing: got)), want \(want)") }
      return true
    }
    // The foreign mail's AED figure is found: the model above is not vacuous.
    #expect(CombinedReader.aedAmount(Self.mails[1].input, foreign: 1_250, currency: "USD") == 4_591)
  }
}
