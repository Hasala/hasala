import Foundation
import HasalaSpec
import Testing

@testable import CoreExtract

/// What the readers read from a bank mail, stated once over mails generated from synthetic
/// bank layouts (labelled and sentence, English and Arabic, purchases, refunds, reversals,
/// transfers and account debits):
/// - the rule reader reads exactly the amount (in fils, whatever the grouping, Latin or
///   Arabic-Indic digits), currency, direction, merchant, last4 and kind the mail was built with;
/// - a layout is learned from its mails: the learned reader reads the amount and merchant of a
///   new mail from the third mail on, the first mail of an unlearned layout never files, and
///   from the sixth mail on every mail files with exactly its values;
/// - reading is a pure function of the memory and the mail, and a memory saved and loaded
///   reads exactly as the live one;
/// - a learned layout holds no mail text: no merchant, name, reference or amount it saw.
@Suite("Read spec")
struct ReadSpec {
  struct Mismatch: Error, CustomStringConvertible { let description: String }

  // MARK: synthetic layouts

  struct Values: CustomStringConvertible, Sendable {
    var minor: Int64
    var amount: String
    var currency: String
    var merchant: String
    var last4: String
    var marker: String
    var description: String { "\(amount) \(currency) \(merchant) \(last4)" }
  }

  struct Layout: Sendable {
    var name: String
    var sender: String
    /// Which currencies the layout can state; the first is what an unmarked amount reads as.
    var currencies: [String]
    var kind: ExtractMailKind
    var direction: ExtractDirection
    var hasMerchant: Bool
    var hasLast4: Bool
    var build: @Sendable (Values) -> (subject: String, lines: [String])
  }

  static let layouts: [Layout] = [
    Layout(name: "labelled EN card", sender: "bank-b.example", currencies: ["AED", "USD", "SAR", "EUR"], kind: .cardPurchase, direction: .debit,
      hasMerchant: true, hasLast4: true) { v in
      ("Card transaction alert", [
        "Dear Customer,", "Your card ending with \(v.last4) was used for a purchase.", "Amount", "\(v.currency) \(v.amount)", "Merchant",
        v.merchant, "Reference \(v.marker)", "Available limit", "AED 12,000.00", "Regards,", "Bank B",
      ])
    },
    Layout(name: "labelled AR card", sender: "bank-a.example", currencies: ["AED", "USD"], kind: .cardPurchase, direction: .debit,
      hasMerchant: true, hasLast4: true) { v in
      ("Bank A Notification", [
        "معاملة بطاقة ائتمان", "عزيزي المتعامل,", "إشعار مشتريات بتاريخ 01-02-2030 10:15 بالتفاصيل التالية.", "المبلغ",
        "\(v.currency) \(v.amount)", "رقم البطاقة", "XXXX\(v.last4)", "الدفع الى", v.merchant, "المرجع \(v.marker)",
        "إجمالي الرصيد المتوفر", "AED 9,876.00", "مع اطيب التحيات،", "بنك أ",
      ])
    },
    Layout(name: "sentence EN card", sender: "bank-s.example", currencies: ["AED", "USD", "SAR"], kind: .cardPurchase, direction: .debit,
      hasMerchant: true, hasLast4: true) { v in
      ("Card alert", ["Dear Customer,", "Your card ending \(v.last4) was used for a purchase of \(v.currency) \(v.amount) at \(v.merchant).", "Ref \(v.marker)", "Thank you."])
    },
    Layout(name: "sentence AR refund", sender: "bank-r.example", currencies: ["AED"], kind: .cardRefund, direction: .credit,
      hasMerchant: false, hasLast4: true) { v in
      ("إشعار", ["عزيزي المتعامل،", "تم إرجاع مبلغ \(v.amount) درهم على بطاقة الائتمان المنتهية ب \(v.last4).", "المرجع \(v.marker)", "مع اطيب التحيات"])
    },
    Layout(name: "sentence EN reversal", sender: "bank-v.example", currencies: ["AED", "USD"], kind: .cardRefund, direction: .credit,
      hasMerchant: true, hasLast4: true) { v in
      ("Transaction reversed", [
        "A transaction to the value of \(v.currency) \(v.amount) made at \(v.merchant) on your card ending with XX\(v.last4) has been reversed.",
        "Ref \(v.marker)",
      ])
    },
    Layout(name: "labelled AR account debit", sender: "bank-d.example", currencies: ["AED"], kind: .accountDebitAlert, direction: .debit,
      hasMerchant: false, hasLast4: false) { v in
      ("Bank A Notification", [
        "إشعار خصم", "عزيزي المتعامل,", "خصم من الحساب بتاريخ 03-02-2030 09:01", "المبلغ", "\(v.currency) \(v.amount)", "من حساب",
        "001-222-333XXXX44", "المعاملة", "FUND TRANSFER OUT", "المرجع \(v.marker)", "الحالة", "تمت بنجاح", "مع اطيب التحيات،", "بنك أ",
      ])
    },
  ]

  static func amountText(_ minor: Int64, commas: Bool, indic: Bool) -> String {
    var whole = String(minor / 100)
    if commas {
      var g = ""
      for (i, c) in whole.reversed().enumerated() {
        if i > 0 && i % 3 == 0 { g.append(",") }
        g.append(c)
      }
      whole = String(g.reversed())
    }
    let latin = whole + "." + String(format: "%02d", minor % 100)
    guard indic else { return latin }
    return String(String.UnicodeScalarView(latin.unicodeScalars.map { c in
      switch c {
      case "0"..."9": Unicode.Scalar(c.value - 48 + 0x0660)!
      case ".": "\u{066B}"
      case ",": "\u{066C}"
      default: c
      }
    }))
  }

  /// Synthetic merchant words: made-up letters, so no shipped word, no date word, no real name.
  static let syllables = ["QOR", "ZEN", "VAL", "MIRO", "TAK", "BRIX", "LUN", "OKA"]
  static let arabicWords = ["متجر", "زهرة", "واحة", "نجمة"]

  nonisolated(unsafe) static let values: Gen<Values> = Gen { d in
    let minor = Int64(d.draw(3) == 0 ? d.draw(9_999) + 1 : d.draw(9_999_999) + 1)
    let words = (0...Int(d.draw(2))).map { _ in
      syllables[Int(d.draw(UInt64(syllables.count - 1)))] + syllables[Int(d.draw(UInt64(syllables.count - 1)))].lowercased()
    }
    let merchant = d.draw(4) == 0 ? arabicWords[Int(d.draw(3))] + " " + words[0] : words.joined(separator: " ")
    let last4 = String(format: "%04d", Int(d.draw(9_999)))
    let marker = "SYN" + String((0..<6).map { _ in Character(Unicode.Scalar(UInt8(65 + d.draw(25)))) })
    return Values(
      minor: minor, amount: amountText(minor, commas: d.draw(1) == 1, indic: d.draw(5) == 0), currency: "AED", merchant: merchant,
      last4: last4, marker: marker)
  }

  static func mail(_ l: Layout, _ v: Values, at: Int64 = 1_800_000_000_000) -> ExtractInput {
    let (subject, lines) = l.build(v)
    return Mails.input(l.sender, subject: subject, lines, at: at)
  }

  static func check(_ r: ExtractReading, _ l: Layout, _ v: Values, merchant: Bool = true) throws {
    var problems: [String] = []
    if r.outcome != .transaction { problems.append("outcome \(r.outcome)") }
    if r.amountMinor != v.minor { problems.append("amount \(String(describing: r.amountMinor))") }
    if r.currency != v.currency { problems.append("currency \(String(describing: r.currency))") }
    if r.direction != l.direction { problems.append("direction \(String(describing: r.direction))") }
    if merchant, l.hasMerchant, r.merchant != v.merchant { problems.append("merchant \(String(describing: r.merchant))") }
    if r.last4 != (l.hasLast4 ? v.last4 : nil) { problems.append("last4 \(String(describing: r.last4))") }
    if r.kind != l.kind { problems.append("kind \(r.kind)") }
    if !problems.isEmpty { throw Mismatch(description: "\(l.name): " + problems.joined(separator: ", ")) }
  }

  nonisolated(unsafe) static let layoutAndValues: Gen<(Layout, Values)> = zip(Gen.int(0...(layouts.count - 1)), values, Gen.int(0...3)).map { i, v, c in
    let l = layouts[i]
    var v = v
    v.currency = l.currencies[c % l.currencies.count]
    return (l, v)
  }

  @Test("the rule reader reads exactly the values a generated bank mail was built with")
  func ruleReaderReadsBack() throws {
    try forAll(Self.layoutAndValues, count: 600) { l, v in
      try Self.check(CombinedReader.readRules(Self.mail(l, v)), l, v)
      return true
    }
  }

  @Test("a layout is learned: whatever files is exact, the first mail never files; a plain layout reads back from the third mail and files from the sixth; saved memory reads the same and holds no mail text")
  func learning() throws {
    let thread = zip(Gen.int(0...(Self.layouts.count - 1)), Gen { d in (0..<24).map { _ in Self.values.run(&d) } }, Gen.int(0...3))
    try forAll(thread, count: 24) { i, raw, c in
      let l = Self.layouts[i]
      // A plain thread has Latin digits and Latin merchant words; the learned reader is only
      // promised to learn those (Arabic merchant words and Arabic-Indic digits may leave a
      // mail for Review, which is safe, and is checked by the safety rule below).
      let plain = c < 2
      // Within a thread amounts and merchants move, the merchant keeps its word count and the
      // reference stays put, as in the layouts the learned reader is built for.
      let shaped = raw.map { v -> Values in
        var v = v
        v.currency = l.currencies[c % l.currencies.count]
        v.marker = raw[0].marker
        if plain {
          v.amount = Self.amountText(v.minor, commas: v.minor % 2 == 0, indic: false)
          v.merchant = v.merchant.split(separator: " ").filter { $0.allSatisfy(\.isASCII) }.joined(separator: " ")
        }
        return v
      }
      let words = shaped[0].merchant.split(separator: " ").count
      var seenAmounts = Set<Int64>(), seenMerchants = Set<String>()
      let vs = Array(shaped.filter {
        $0.merchant.split(separator: " ").count == words && seenAmounts.insert($0.minor).inserted && seenMerchants.insert($0.merchant).inserted
      }.prefix(8))
      guard vs.count >= 7 else { return true }
      var live = LearnedLayouts()
      var saved = LearnedLayouts()
      for (k, v) in vs.enumerated() {
        let m = Self.mail(l, v, at: 1_800_000_000_000 + Int64(k) * 60_000)
        let (r, next) = CombinedReader.read(m, live)
        if CombinedReader.read(m, live) != (r, next) { throw Mismatch(description: "reading is not pure") }
        let (s, nextSaved) = CombinedReader.read(m, saved)
        if s != r { throw Mismatch(description: "mail \(k): saved memory reads \(s), live reads \(r)") }
        if k == 0, r.meetsFilingBar { throw Mismatch(description: "the first mail of an unlearned layout filed") }
        if r.meetsFilingBar { try Self.check(r, l, v) }
        if plain, k >= 2 {
          let (learned, _) = CombinedReader.readLearned(m, live)
          if learned.amountMinor != v.minor || (l.hasMerchant && learned.merchant != v.merchant) {
            throw Mismatch(description: "mail \(k) learned \(String(describing: learned.amountMinor)) \(String(describing: learned.merchant))")
          }
        }
        // Only a moving merchant lifts the learned reader past the bar: a layout where the
        // amount alone moves stays capped (a merchant that never changes is no evidence).
        if plain, l.hasMerchant, k >= 3, !r.meetsFilingBar { throw Mismatch(description: "mail \(k) of a learned layout did not file: \(r)") }
        live = next
        saved = try JSONDecoder().decode(LearnedLayouts.self, from: try JSONEncoder().encode(nextSaved))
        if saved != next { throw Mismatch(description: "memory changed in a save") }
        let json = String(decoding: try JSONEncoder().encode(next), as: UTF8.self).lowercased()
        for word in v.merchant.split(separator: " ") + [Substring(v.marker), Substring(v.amount)] where word.count >= 4 {
          if json.contains(word.lowercased()) { throw Mismatch(description: "the layout memory holds \(word)") }
        }
      }
      return true
    }
  }
}
