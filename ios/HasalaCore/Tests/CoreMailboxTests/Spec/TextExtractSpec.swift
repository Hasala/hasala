import CoreTime
import Foundation
import HasalaSpec
import Testing

@testable import CoreMailbox

/// Bank texts read back exactly what they say.
///
/// Rule: a text in the wording of a bundled SMS template, with any amount, card, merchant
/// and time, is read by that template to exactly its fields: the amount in fils, the
/// currency, the direction, the merchant (or the template's fixed label), the card's last
/// four digits and the posted time. It files by itself. The sender changes only whether
/// the sender gate says trusted: the bank's own sender id is trusted, anything else
/// (no sender, a phone number, an unknown id, another bank's id) is not, and the fields
/// are the same.
///
/// The wordings are synthetic copies of the shapes in conformance/sms-extract; every
/// bundled SMS template has one, so a new template without a wording here fails.
@Suite("spec: bank texts read back their fields")
struct TextExtractSpec {
  struct Shape: Sendable {
    let template: String
    let bank: String
    /// Writes the text from the amount, card digits, merchant and local time "HH:MM".
    let text: @Sendable (_ amount: String, _ last4: String, _ merchant: String, _ time: String) -> String
    let currency: String
    let direction: String
    /// The merchant read, when the template names a fixed one instead of the text's.
    let fixedMerchant: String?
    let hasCard: Bool
    /// The text carries its own time; otherwise the posted time is the arrival minute.
    let hasTime: Bool
    let isTransfer: Bool
  }

  static let shapes: [Shape] = [
    Shape(
      template: "dib.sms.purchase.v1", bank: "dib",
      text: { a, l, m, t in "مشتريات بمبلغ \(a) من بطاقة XX\(l) في 05-06-2026 \(t) من \(m). الحد الائتماني المتاح 1,234.56" },
      currency: "AED", direction: "debit", fixedMerchant: nil, hasCard: true, hasTime: true, isTransfer: false),
    Shape(
      template: "dib.sms.purchase.v1", bank: "dib",
      text: { a, _, m, t in "مشتريات بمبلغ \(a) في 05-06-2026 \(t) من \(m) رصيدك الحالي 2,345.67" },
      currency: "AED", direction: "debit", fixedMerchant: nil, hasCard: false, hasTime: true, isTransfer: false),
    Shape(
      template: "dib.sms.card-payment.v1", bank: "dib",
      text: { a, l, _, t in "تم سداد مبلغ \(a) لبطاقتك المنتهية بــ \(l) في .05-06-2026 \(t) الحد الائتماني المتاح 5,432.10" },
      currency: "AED", direction: "credit", fixedMerchant: "DIB CARD PAYMENT", hasCard: true, hasTime: true, isTransfer: true),
    Shape(
      template: "dib.sms.credit.v1", bank: "dib",
      text: { a, _, _, _ in "ايداع \(a) في 05-06-2026 INWARD UAE FUNDS TRANSFER رصيدك 2,121.21" },
      currency: "AED", direction: "credit", fixedMerchant: "INWARD UAE FUNDS TRANSFER", hasCard: false, hasTime: false,
      isTransfer: true),
    Shape(
      template: "dib.sms.debit.v1", bank: "dib",
      text: { a, _, _, _ in "خصم بمبلغ \(a) في 05-06-2026 OUTGOING DOMESTIC FUND TR رصيدك الحالى4,444.44" },
      currency: "AED", direction: "debit", fixedMerchant: "OUTGOING DOMESTIC FUND TR", hasCard: false, hasTime: false,
      isTransfer: false),
    Shape(
      template: "dib.sms.own-transfer.v1", bank: "dib",
      text: { a, _, _, _ in
        "تحويل بين حساباتك بمبلغ AED \(a) من حساب 001-000-123XXXX-01 الي حساب 001-000-456XXXX-01 في 05-06-2026 MB Fund Transfer رصيد حساب الخصم هو AED 9,876.54 وحساب الايداع هو AED 8,765.43"
      },
      currency: "AED", direction: "debit", fixedMerchant: "DIB OWN ACCOUNT TRANSFER", hasCard: false, hasTime: false,
      isTransfer: true),
    Shape(
      template: "dib.sms.refund.v1", bank: "dib",
      text: { a, l, _, _ in "تم إرجاع مبلغ \(a) درهم على بطاقة بنك دبي الإسلامي الخاصة بك والمنتهية بالرقم XX\(l)." },
      currency: "AED", direction: "credit", fixedMerchant: "DIB CARD REFUND", hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "dib.sms.reversal.v1", bank: "dib",
      text: { a, l, m, _ in "A transaction to the value of AED \(a) made at \(m) on your DIB card ending with XX\(l) has been reversed." },
      currency: "AED", direction: "credit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "dib.sms.salary.v1", bank: "dib", text: { a, _, _, _ in "إيداع راتب 05-06-2026 - مبلغ \(a) رصيدك 8,181.81" },
      currency: "AED", direction: "credit", fixedMerchant: "SALARY", hasCard: false, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.card-purchase.v1", bank: "enbd",
      text: { a, l, m, _ in "Purchase of AED \(a) with Debit Card ending \(l) at \(m), DUBAI. Avl Balance is AED 1,234.56." },
      currency: "AED", direction: "debit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.card-purchase.v1", bank: "enbd",
      text: { a, l, m, _ in
        "Purchase of USD \(a) with Debit Card ending \(l) at \(m), +12345678. Avl Balance is AED 3,456.78. Pls refer stmt for exact amt."
      },
      currency: "USD", direction: "debit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.credit-card-purchase.v1", bank: "enbd",
      text: { a, l, m, _ in "You made a purchase of AED \(a) at \(m), DUBAI with your Credit Card ending \(l)." },
      currency: "AED", direction: "debit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.bill-payment.v1", bank: "enbd",
      text: { a, l, m, _ in "Bill Pymt for \(m) of AED \(a) has been made using Credit Card \(l).Refer stmt for exact amount." },
      currency: "AED", direction: "debit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.cash-withdrawal.v1", bank: "enbd",
      text: { a, l, _, _ in "Cash Withdrawal of AED \(a) with Debit Card ending \(l) at SAMPLE MALL, DUBAI. Avl Bal is AED 6,789.01." },
      currency: "AED", direction: "debit", fixedMerchant: "ENBD CASH WITHDRAWAL", hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.debit.v1", bank: "enbd",
      text: { a, _, _, _ in
        "AED \(a) has been deducted from your account 101XXX23XXX01 for issuance of Telegraphic Transfer. The available balance is AED 1,013.27."
      },
      currency: "AED", direction: "debit", fixedMerchant: "ENBD TELEGRAPHIC TRANSFER", hasCard: false, hasTime: false,
      isTransfer: false),
    Shape(
      template: "enbd.sms.credit.v1", bank: "enbd",
      text: { a, _, _, _ in
        "Dear Customer, AED \(a) has been credited to your account 101XXX23XXX01 towards instant transfer. The available balance is AED 3,000.00."
      },
      currency: "AED", direction: "credit", fixedMerchant: "ENBD INSTANT TRANSFER", hasCard: false, hasTime: false,
      isTransfer: false),
    Shape(
      template: "enbd.sms.transfer-in.v1", bank: "enbd", text: { a, _, _, _ in "AED \(a) has been transferred to your account 101XXX23XXX01" },
      currency: "AED", direction: "credit", fixedMerchant: "ENBD TRANSFER", hasCard: false, hasTime: false, isTransfer: true),
    Shape(
      template: "enbd.sms.funds-transfer.v1", bank: "enbd",
      text: { a, l, m, _ in
        "Funds Transfer of AED \(a) has been made using your Debit Card ending \(l) at \(m). Your current balance is AED 1,216.43."
      },
      currency: "AED", direction: "debit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: true),
    Shape(
      template: "enbd.sms.refund.v1", bank: "enbd",
      text: { a, l, m, _ in
        "Purchase amount of AED \(a) at \(m) on your Debit Card ending \(l) has been refunded to your card account. Avl Bal is AED 1,234.56."
      },
      currency: "AED", direction: "credit", fixedMerchant: nil, hasCard: true, hasTime: false, isTransfer: false),
    Shape(
      template: "enbd.sms.cheque-deposit.v1", bank: "enbd",
      text: { a, _, _, _ in
        "Dear Customer, the cheque number 000123 for AED \(a) has been deposited to account 101-XXX23XXX-01 on 05-06-2026 10:11:12 AM.Available Balance AED 9,876.54"
      },
      currency: "AED", direction: "credit", fixedMerchant: "ENBD CHEQUE DEPOSIT", hasCard: false, hasTime: false, isTransfer: false),
  ]

  static let bankSender = ["dib": "DIB-SMS", "enbd": "EmiratesNBD"]

  /// Senders the bank's template must read the same: none, a phone number, an unknown
  /// id, another bank's id. The bank's own id is the first.
  static let otherSenders: [String?] = [nil, "+971500000000", "SAMPLEINFO", "ADCBAlert"]

  /// Local midnight of 5 June 2026 (UTC+4), the day every wording is dated.
  static let dayStart = TextRig.t0 - 12 * 3_600_000

  struct Case: CustomStringConvertible {
    var shape: Int
    var fils: Int64
    var last4: String
    var merchant: String
    var minute: Int
    var arrivalAfterMinutes: Int64
    var sender: Int
    var description: String {
      "\(TextExtractSpec.shapes[shape].template)#\(shape) \(SpecGen.written(fils)) card \(last4) \(merchant) at minute \(minute) +\(arrivalAfterMinutes) sender \(sender)"
    }
  }

  nonisolated(unsafe) static let cases: Gen<Case> = Gen { d in
    Case(
      shape: Gen<Int>.int(0...(shapes.count - 1)).run(&d), fils: SpecGen.fils.run(&d), last4: SpecGen.last4.run(&d),
      merchant: SpecGen.merchant.run(&d), minute: Gen<Int>.int(0...(12 * 60 - 1)).run(&d),
      arrivalAfterMinutes: Gen<Int64>.int(0...(11 * 60)).run(&d), sender: Gen<Int>.int(0...otherSenders.count).run(&d))
  }

  @Test("every bundled SMS template has a wording here")
  func everyTemplateHasAShape() {
    let bundled = Set(BankTextReader.templates.map(\.definition.id))
    #expect(Set(Self.shapes.map(\.template)) == bundled)
  }

  @Test("a text in a template's wording reads back exactly its fields, from any sender")
  func readsBackItsFields() throws {
    try forAll(Self.cases, count: 400) { c in
      let shape = Self.shapes[c.shape]
      let time = String(format: "%02d:%02d", c.minute / 60, c.minute % 60)
      let text = shape.text(SpecGen.written(c.fils), c.last4, c.merchant, time)
      let own = Self.bankSender[shape.bank]
      let sender = c.sender == 0 ? own : Self.otherSenders[c.sender - 1]
      let textMs = Self.dayStart + Int64(c.minute) * 60_000
      let arrival = textMs + c.arrivalAfterMinutes * 60_000 + 17_000
      let a = BankTextArrival(text: text, sender: sender, receivedAtMs: arrival)
      guard let k = BankTextReader.read(a).reading.kept else { throw SpecBreak("not kept: \(BankTextReader.read(a).reading)") }
      try holds(k.template?.ref == "\(shape.template)@1", "read by \(k.template?.ref ?? "no template")")
      try holds(k.template?.senderMatches == (sender == own), "sender gate \(k.template?.senderMatches ?? false) for \(sender ?? "none")")
      try holds(k.bank == shape.bank, "bank \(k.bank ?? "nil")")
      guard let f = k.fields else { throw SpecBreak("no fields") }
      try holds(f.amountMinor == c.fils, "amount \(f.amountMinor)")
      try holds(f.currency == shape.currency && f.direction == shape.direction, "\(f.currency) \(f.direction)")
      try holds(f.merchant == (shape.fixedMerchant ?? c.merchant), "merchant \(f.merchant)")
      try holds(f.last4 == (shape.hasCard ? c.last4 : ""), "last4 \(f.last4)")
      try holds(f.isTransfer == shape.isTransfer, "is_transfer \(f.isTransfer)")
      let timed = k.timed(arrivalMinuteMs: a.arrivalMinuteMs)
      let posted = shape.hasTime ? textMs : a.arrivalMinuteMs
      try holds(timed.fields?.postedAt == Instant.iso(posted) && timed.fields?.precision == "time", "posted \(timed.fields?.postedAt ?? "")")
      try holds(!k.marked && !k.held && k.countsAsPayment, "marked \(k.marked) held \(k.held)")
      try holds(
        BankTextPayload.filesItself(k, link: .notLinked, origin: .automation, transferPartner: false), "a template hit did not file")
      return true
    }
  }
}
