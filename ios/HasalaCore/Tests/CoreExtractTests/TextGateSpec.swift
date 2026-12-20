import HasalaSpec
import Testing

@testable import CoreExtract

/// The bank-text gate's two rules, checked over every pairing of its marker wordings with
/// transaction clauses, in either order and with any separator:
/// - a one-time-code or declined marker drops a text as its kind when no transaction clause
///   is in it, and lets it on marked when one is; a lookalike (a warning, an authorisation or
///   promo code) is no marker and never drops a text;
/// - a merchant from a person's text is the label's value cut to its first four words and at
///   most 40 bytes, whole words where one fits, and nothing when no card-purchase label is
///   before it.
@Suite("TextGate spec")
struct TextGateSpec {
  struct Mismatch: Error, CustomStringConvertible { let description: String }

  /// Marker wordings, in English and Arabic word orders. Each is data: a wording a bank sends.
  static let codes = [
    "Your OTP is 482913", "482913 is your code", "OTP 482913 for your purchase", "OTP: 4829", "رمز التحقق 482913", "482913 هو OTP",
    "The One Time Password (OTP) for SAMPLE APP login is 482913, valid for 5 minutes", "The OTP for SAMPLE SHOP is \"482913\" valid for 5 minutes",
    "Your OTP for example.com purchase is 482913", "Passcode to sign in to SAMPLE APP: 482913", "482913 كلمة المرور الخاصة بك لمرة واحدة",
    "482913 كلمة السر لمرة واحدة", "إن كلمة السر لمرة واحدة الخاصة بك هي 482913", "رمز التحقق الخاص بك هو 482913", "482913 رمز التحقق الخاص بك",
    "Your code 123456", "Use code 123456 to log in", "Security code 123456", "PIN 1234 for your card", "Do not share OTP 482913.",
  ]
  static let declined = [
    "تم ادخال رقم سري خاطئ لبطاقتك المنتهية بالرقم XX1234", "تم إدخال رمز تحقق غير صحيح لبطاقتك XX1234", "الرقم السري غير صحيح للبطاقة XX1234",
    "Incorrect PIN entered on your card ending 1234", "Wrong CVV entered for your card ending 1234", "Your purchase of AED 20.00 at SHOP was declined.",
    "تم رفض عملية شراء بمبلغ 20.00",
  ]
  /// Text that looks like a marker and is not one: a warning with no code, an authorisation,
  /// reference or promo code, a short number.
  static let lookalikes = [
    "Never share your OTP with anyone", "Card ending 1234 code", "OTP 12 is short", "Do not share your OTP for any reason.",
    "Authorisation code 123456", "Authorization code: 123456", "Auth. code 123456", "AUTH CODE 123456", "Auth-code 123456",
    "Approval code 123456", "Appr. code: 123456", "Ref code 123456", "Ref. code 123456", "Reference code 123456", "Transaction code 123456",
    "Txn code 123456", "Trx code 123456", "Authorisation  code 123456", "Promo code 1234 for 10% off", "Promo code: 123456 for 10% off",
    "Voucher code 98765 for 10% off", "Coupon code 4321 for 10% off", "Discount code 5555 for 10% off",
  ]
  /// Transaction clauses: an amount that moved.
  static let clauses = [
    "AED 250.00 spent on card 1234", "AED 30.00 charged on your card", "250.00 AED charged to card 1234", "USD 20 paid at SAMPLE SHOP",
    "AED 15.00 was used at SAMPLE CAFE", "AED 1,000.00 received from SAMPLE PERSON", "AED 5 has been sent to SAMPLE PERSON",
    "AED 20.00 has been debited.", "تم خصم 20.00 من حسابك.", "تم خصم مبلغ 20.00 في 05-06-2026 SYNTHETIC SHOP رصيدك 100.00",
  ]
  static let joins = [" ", ". ", "\n", "\n\n", " - "]

  enum Kind { case code, declined, none }

  nonisolated(unsafe) static let text: Gen<(Kind, String, String?, String, Bool)> = Gen { d in
    let pick = d.draw(2)
    let (kind, marker): (Kind, String) =
      switch pick {
      case 0: (.code, codes[Int(d.draw(UInt64(codes.count - 1)))])
      case 1: (.declined, declined[Int(d.draw(UInt64(declined.count - 1)))])
      default: (.none, lookalikes[Int(d.draw(UInt64(lookalikes.count - 1)))])
      }
    let clause = d.draw(3) == 0 ? nil : clauses[Int(d.draw(UInt64(clauses.count - 1)))]
    return (kind, marker, clause, joins[Int(d.draw(UInt64(joins.count - 1)))], d.draw(1) == 0)
  }

  @Test("a marker drops a text as its kind unless a transaction clause is there, which lets it on marked; no marker, no mark")
  func markers() throws {
    try forAll(Self.text, count: 3_000) { kind, marker, clause, join, first in
      let body = clause.map { first ? $0 + join + marker : marker + join + $0 } ?? marker
      let got = TextGate.neverAPayment(body)
      let want: TextGateStep =
        switch (kind, clause) {
        case (.none, _): .pass(marked: false)
        case (_, .some): .pass(marked: true)
        case (.code, nil): .drop(.oneTimeCode)
        case (.declined, nil): .drop(.declined)
        }
      // A lookalike beside a clause may pick up the clause's number as its code ("card 1234 OTP
      // 12"): it may then go on marked, never dropped.
      if kind == .none, clause != nil, got == .pass(marked: true) { return true }
      if got != want { throw Mismatch(description: "\(body.debugDescription): \(got), want \(want)") }
      if clause != nil, kind == .none, !TextGate.hasPaymentShape(body, lenient: true) { throw Mismatch(description: "no payment shape") }
      return true
    }
  }

  static let words = ["SAMPLE", "BAKERY", "ONE", "TWO", "THREE", "متجر", "مثال", "X", String(repeating: "W", count: 45), "CAFÉ", "SHOP-1"]
  static let labels = ["Paid AED 20 at", "Merchant:", "Merchant name -", "شراء 20 درهم لدى", "التاجر:", "اسم التاجر"]
  static let notLabels = ["Sent AED 20 to", "Received AED 20 from", "Paid AED 20 by", "Chat"]

  @Test("a text's merchant is the label's value cut to four words and 40 bytes, and nothing without a card-purchase label")
  func merchant() throws {
    let gen = zip(Gen { d in (0...Int(d.draw(6))).map { _ in Self.words[Int(d.draw(UInt64(Self.words.count - 1)))] } }, Gen.bool, Gen.int(0...5))
    try forAll(gen, count: 2_000) { ws, labelled, l in
      let m = ws.joined(separator: " ")
      let lead = labelled ? Self.labels[l] : Self.notLabels[l % Self.notLabels.count]
      let got = TextGate.cardPurchaseMerchant(lead + " " + m, merchant: m)
      guard labelled else { return got.isEmpty }
      // The model: whole words, at most four, while they fit in 40 bytes; a first word too long
      // for the limit is cut at the last character that fits.
      var want = ""
      for w in ws.prefix(4) {
        let next = want.isEmpty ? w : want + " " + w
        if next.utf8.count <= 40 {
          want = next
        } else {
          if want.isEmpty {
            for ch in w {
              if (want + String(ch)).utf8.count > 40 { break }
              want.append(ch)
            }
          }
          break
        }
      }
      if got != want { throw Mismatch(description: "\(m): \(got), want \(want)") }
      return got.utf8.count <= 40 && got.split(separator: " ").count <= 4
    }
  }
}
