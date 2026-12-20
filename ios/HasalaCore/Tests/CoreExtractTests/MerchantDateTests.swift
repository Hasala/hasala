import Foundation
import Testing

@testable import CoreExtract

/// Edge tables for merchant names beside dates. That a whole date after a name is trimmed, in
/// every path, is MerchantDateSpec; these rows are the names that must stay (date words in a
/// name, a weekday or month with no introducer, numbers that are no date) and the shapes the
/// spec does not generate.
@Suite struct MerchantDateTests {
  static func en(_ tail: String) -> ExtractInput {
    Mails.input(subject: "Card alert", ["Dear Customer,", "Your card ending 4821 was used for AED 42.00 at \(tail)", "Thank you."])
  }

  static func ar(_ tail: String) -> ExtractInput {
    Mails.input(subject: "إشعار", ["عزيزي المتعامل،", "تم خصم مبلغ 42.00 درهم من بطاقتك المنتهية ب 4821 لدى \(tail)", "شكرا لكم"])
  }

  static func label(_ value: String) -> ExtractInput {
    Mails.input(
      subject: "Card transaction alert",
      ["Dear Customer,", "Your card ending 4821 was used for a purchase.", "Amount: AED 42.00", "Merchant: \(value)", "Thank you."])
  }

  enum Path: Sendable { case en, ar, label }

  static let reads: [(Path, String, String)] = [
    (.en, "MONDAY CAFE on Mar 3, 2030.", "MONDAY CAFE"),
    (.en, "MAR MIKHAEL BISTRO on 3 Mar 2030.", "MAR MIKHAEL BISTRO"),
    (.en, "MAR MIKHAEL.", "MAR MIKHAEL"),
    (.en, "SUN AND SAND SPORTS.", "SUN AND SAND SPORTS"),
    (.en, "CAFE ON MAIN.", "CAFE ON MAIN"),
    (.en, "MAY FLOWERS on May 5.", "MAY FLOWERS"),
    (.en, "DUBAI MARINA MALL on Sat.", "DUBAI MARINA MALL"),
    (.en, "DUBAI MARINA MALL on Saturday.", "DUBAI MARINA MALL"),
    (.en, "DUBAI MARINA MALL on Sat, 3 Mar.", "DUBAI MARINA MALL"),
    (.en, "CAFE 24 MARCH.", "CAFE 24 MARCH"),
    (.en, "MAY 21.", "MAY 21"),
    (.en, "CAFE SAT.", "CAFE SAT"),
    (.en, "RISING SUN 14:05.", "RISING SUN"),
    (.en, "CAFE DEL MAR 14:05.", "CAFE DEL MAR"),
    (.en, "RISING SUN on 3 Mar 2030.", "RISING SUN"),
    (.en, "CAFE on MAY 5TH STREET.", "CAFE on MAY 5TH STREET"),
    (.en, "CAFE on Sun, 3 Mar.", "CAFE"),
    (.en, "TALABAT on Sat.", "TALABAT"),
    (.en, "TALABAT Mon, 3 Mar 2030.", "TALABAT"),
    (.en, "TALABAT Mon., 3 Mar 2030.", "TALABAT"),
    (.en, "TALABAT Monday 3 Mar 2030.", "TALABAT"),
    (.en, "TALABAT Monday, Mar 3, 2030.", "TALABAT"),
    (.en, "TALABAT 3 Mar.", "TALABAT"),
    (.en, "TALABAT Mar 3 14:05.", "TALABAT"),
    (.en, "TALABAT 3 Mar 14:05.", "TALABAT"),
    (.en, "TALABAT Mar 3, at 2:05 pm.", "TALABAT"),
    (.en, "TALABAT 3rd March 14:05", "TALABAT"),
    (.en, "TALABAT 3 Mar", "TALABAT"),
    (.en, "RISING SUN 3 Mar 2030.", "RISING SUN"),
    (.en, "CAFE 3.14.15.", "CAFE 3.14.15"),
    (.en, "GATE 3 MAR 25 LOUNGE.", "GATE 3 MAR 25 LOUNGE"),
    (.en, "CAFE 24 MARCH.", "CAFE 24 MARCH"),
    (.en, "TALABAT 03-MAR-30.", "TALABAT"),
    (.en, "TALABAT on Sat", "TALABAT"),
    (.en, "TALABAT on Sat; thank you", "TALABAT"),
    (.en, "SUNSET CAFE on Sunrise Road.", "SUNSET CAFE on Sunrise Road"),
    (.label, "TALABAT يوم الاثنين", "TALABAT"),
    (.label, "TALABAT الاثنين، 3 فبراير 2030", "TALABAT الاثنين"),
    (.label, "TALABAT، الاثنين، 3 فبراير 2030", "TALABAT"),
    (.label, "TALABAT بتاريخ 03-02-2030 الساعة 10:15 م", "TALABAT"),
    (.label, "CARREFOUR Feb 2, 2030", "CARREFOUR"),
    (.label, "CARREFOUR 2030-02-02 10:15", "CARREFOUR"),
    (.label, "CARREFOUR 03-MAR-30", "CARREFOUR"),
    (.label, "CARREFOUR 3 Mar 2030 2:05 p.m.", "CARREFOUR"),
    (.label, "ENOC STATION 1023/12/345", "ENOC STATION 1023/12/345"),
    (.label, "ENOC STATION 45/13/2030", "ENOC STATION 45/13/2030"),
    (.label, "ENOC STATION 12/40/1880", "ENOC STATION 12/40/1880"),
    (.label, "CAFE 24 MARCH", "CAFE 24 MARCH"),
    (.label, "CAFE ON SUN", "CAFE ON SUN"),
    (.label, "CARREFOUR Mar 3 14:05", "CARREFOUR"),
    (.label, "CARREFOUR 3 Mar 14:05", "CARREFOUR"),
    (.label, "CARREFOUR Mar 3", "CARREFOUR Mar 3"),
    (.label, "TALABAT 14:05 م", "TALABAT"),
    (.label, "TALABAT 2:05 م", "TALABAT"),
    (.label, "TALABAT 9:30 ص", "TALABAT"),
    (.label, "TALABAT 2:05 PM", "TALABAT"),
    (.label, "TALABAT 3 فبراير 10:15 م", "TALABAT"),
    (.label, "CAFE \u{202C} DEL 3 Mar 2030", "CAFE DEL"),
    (.label, "\u{202B}TALABAT\u{202C} 3 Mar 2030", "TALABAT"),
    (.label, "TALABAT \u{061C}3 Mar 2030", "TALABAT"),
    (.label, "RISING SUN 3 Mar 2030", "RISING SUN"),
    (.ar, "مطعم اليوم الجميل" + ".", "مطعم اليوم الجميل"),
    (.ar, "مخبز كل يوم" + ".", "مخبز كل يوم"),
    (.ar, "مخبز كل يوم جديد" + ".", "مخبز كل يوم جديد"),
    (.ar, "متجر تاريخ العرب" + ".", "متجر تاريخ العرب"),
    (.ar, "مخبز كل يوم 24 ساعة.", "مخبز كل يوم 24 ساعة"),
    (.ar, "مخبز كل يوم 7 أيام.", "مخبز كل يوم 7 أيام"),
  ]

  @Test("the rule reader names the merchant of a sentence or labelled mail as each row says", arguments: reads)
  func read(_ path: Path, _ tail: String, _ want: String) {
    let m = switch path {
    case .en: Self.en(tail)
    case .ar: Self.ar(tail)
    case .label: Self.label(tail)
    }
    #expect(CombinedReader.readRules(m).merchant == want)
  }

  static let trims: [(String, String)] = [
    ("RISING SUN Mar 3, 2030", "RISING SUN"),
    ("RISING SUN 3 Mar 2030", "RISING SUN"),
    ("RISING SUN on Sun, 3 Mar 2030", "RISING SUN"),
    ("CAFE ON SUN", "CAFE ON SUN"),
    ("CAFE ON MONDAY", "CAFE"),
    ("SHOP Monday", "SHOP Monday"),
    ("SHOP Mar", "SHOP Mar"),
    ("SHOP يوم", "SHOP يوم"),
    ("مخبز كل يوم", "مخبز كل يوم"),
    ("CAFE DEL MAR", "CAFE DEL MAR"),
    ("GATE 24:30", "GATE 24:30"),
    ("GATE 24:00", "GATE 24:00"),
    ("GATE 23:59", "GATE"),
    ("GATE 13:05 pm", "GATE 13:05 pm"),
    ("GATE 1:05 pm", "GATE"),
    ("SHOP 45/13/2030 14:05", "SHOP 45/13/2030"),
    ("SHOP 1023/12/345", "SHOP 1023/12/345"),
    ("SHOP 2030-02-30", "SHOP"),
    ("SHOP 3-Mar-2030", "SHOP"),
    ("TALABAT 3 ايار 2030", "TALABAT"),
    ("TALABAT 3 أيار 2030", "TALABAT"),
    ("TALABAT 3 اذار 2030", "TALABAT"),
    ("TALABAT 3 ايلول 2030", "TALABAT"),
    ("TALABAT 3 تشرين الاول 2030", "TALABAT"),
    ("TALABAT 3 تشرين الأول 2030", "TALABAT"),
    ("TALABAT يوم الأثنين", "TALABAT"),
    ("TALABAT يوم الاثنين", "TALABAT"),
    ("TALABAT ٣ فبراير ٢٠٣٠", "TALABAT"),
    ("Mar 3, 2030", "Mar 3, 2030"),
    ("MAY 21", "MAY 21"),
    ("RISING SUN 3 Mar 2030", "RISING SUN"),
    ("SHOP SUNDAY 3 Mar 2030", "SHOP SUNDAY"),
    ("SUN 3 Mar 2030", "SUN"),
    ("مطعم السبت 3 مارس 2030", "مطعم السبت"),
    ("مطعم يوم السبت", "مطعم"),
    ("TALABAT, Mon 3 Mar 2030", "TALABAT"),
    ("TALABAT on Sunday 3 Mar", "TALABAT"),
    ("TALABAT dated Mar 3", "TALABAT"),
    ("CAFE DEL MAR 14:05", "CAFE DEL MAR"),
    ("RISING SUN 14:05", "RISING SUN"),
    ("GATE 25:30", "GATE 25:30"),
    ("GATE 12:75", "GATE 12:75"),
    ("GATE 12:30", "GATE"),
    ("CAFE 3.14.15", "CAFE 3.14.15"),
    ("CAFE 03/03/30", "CAFE 03/03/30"),
    ("CAFE 3 Mar 30", "CAFE 3 Mar 30"),
    ("CAFE 03-MAR-30", "CAFE"),
    ("CAFE 03/03/2030", "CAFE"),
    ("\u{202B} \u{202C}", "\u{202B} \u{202C}"),
    ("CAFE \u{202C} DEL 3 Mar 2030", "CAFE DEL"),
    ("\u{200F}\u{200E} 14:05 \u{2066}", "\u{200F}\u{200E} 14:05 \u{2066}"),
  ]

  @Test("MerchantWhen.trim keeps or cuts each value as its row says", arguments: trims)
  func trim(_ v: String, _ want: String) {
    #expect(MerchantWhen.trim(v) == want)
  }

  static let valid: [(String, String?)] = [
    ("TALABAT on Mar 3", "TALABAT"),
    ("TALABAT 3 Mar 2030, 14:05", "TALABAT"),
    ("TALABAT يوم 3 فبراير 2030", "TALABAT"),
    ("MONDAY CAFE", "MONDAY CAFE"),
    ("CAFE SAT", "CAFE SAT"),
    ("CAFE 24 MARCH", "CAFE 24 MARCH"),
    ("MAY 21", "MAY 21"),
    ("CAFE 24 MARCH 2030", "CAFE"),
    ("CAFE on 24 MARCH", "CAFE"),
  ]

  @Test("validMerchant trims a trailing date and keeps a name with date words", arguments: valid)
  func validMerchant(_ v: String, _ want: String?) {
    #expect(RuleReader.validMerchant(v, banks: []) == want)
  }

  struct Reconcile: Sendable, CustomStringConvertible {
    var learned: String?
    var rules: String?
    var text: String = ""
    var want: String
    init(learned: String?, rules: String?, text: String = "", want: String) {
      (self.learned, self.rules, self.text, self.want) = (learned, rules, text, want)
    }
    var description: String { "\(learned ?? "nil") / \(rules ?? "nil") / \(text)" }
  }

  static let reconciles: [Reconcile] = [
    Reconcile(learned: "SPINNEYS Mar", rules: "SPINNEYS", text: "Merchant: SPINNEYS Mar 14, 2030", want: "SPINNEYS"),
    Reconcile(learned: "Apr", rules: "CARREFOUR", text: "Merchant: CARREFOUR Apr 1, 2030", want: "CARREFOUR"),
    Reconcile(learned: "SPINNEYS MARINA", rules: "SPINNEYS", text: "SPINNEYS MARINA 3", want: "SPINNEYS MARINA"),
    Reconcile(learned: MerchantWhen.trim("TALABAT 3 Mar 2030"), rules: nil, want: "TALABAT"),
    Reconcile(learned: nil, rules: "TALABAT", want: "TALABAT"),
    Reconcile(learned: "PHARMACY Mar", rules: "SAMPLE PHARMACY", text: "Merchant: SAMPLE PHARMACY Mar 14, 2030", want: "PHARMACY"),
    Reconcile(learned: "MAY FLOWERS May", rules: "MAY FLOWERS", text: "at MAY FLOWERS May 5, 2030", want: "MAY FLOWERS"),
    Reconcile(learned: "CAFE MAY", rules: "CAFE MAY", text: "at CAFE MAY.", want: "CAFE MAY"),
    Reconcile(learned: "CAFE 24", rules: "CAFE", text: "at CAFE 24 on 3 Mar", want: "CAFE 24"),
    Reconcile(learned: "CAFE DEL MAR", rules: "CAFE DEL", text: "at CAFE DEL MAR.", want: "CAFE DEL MAR"),
    Reconcile(learned: "CAFE DEL MAR", rules: "CAFE DEL MAR", text: "at CAFE DEL MAR on 3 Mar", want: "CAFE DEL MAR"),
    Reconcile(learned: "مخبز كل يوم", rules: "مخبز كل", text: "لدى مخبز كل يوم.", want: "مخبز كل يوم"),
    Reconcile(learned: "RISING SUN", rules: "RISING SUN", text: "Merchant: RISING SUN 3 Mar 2030", want: "RISING SUN"),
    Reconcile(learned: "RISING SUN", rules: nil, text: "at RISING SUN 14:05.", want: "RISING SUN"),
    Reconcile(learned: "CAFE DEL MAR", rules: nil, text: "at CAFE DEL MAR 14:05.", want: "CAFE DEL MAR"),
    Reconcile(learned: "CAFE DEL MAR", rules: nil, text: "at CAFE DEL MAR 3 Mar 2030", want: "CAFE DEL MAR"),
    Reconcile(learned: "SHOP on Mon", rules: nil, text: "at SHOP on Mon 3 Mar", want: "SHOP"),
  ]

  @Test("reconcile picks the learned or the rule merchant as each row says", arguments: reconciles)
  func reconcile(_ c: Reconcile) {
    #expect(MerchantWhen.reconcile(learned: c.learned, rules: c.rules, text: c.text) == c.want)
  }

  @Test func learnedSenderWithOneMerchant() {
    var mem = LearnedLayouts()
    let dates = ["Feb 2, 2030", "Feb 9, 2030", "Mar 14, 2030", "Apr 1, 2030", "Apr 20, 2030"]
    for i in dates.indices {
      let m = Mails.input(
        "bank-k.example", subject: "Card transaction alert",
        [
          "Dear Customer,", "Your card ending 4821 was used for a purchase.", "Amount: AED \(20 + i).00",
          "Merchant: CARREFOUR \(dates[i])", "Thank you.",
        ], at: 1_900_000_000_000 + Int64(i) * 86_400_000)
      let (r, next) = CombinedReader.read(m, mem)
      mem = next
      #expect(r.merchant == "CARREFOUR", "mail \(i)")
    }
  }

  @Test func fuzzNeverTrapsOrEmpties() {
    let pieces = [
      "CAFE", "DEL", "SUN", "3", "31", "45/13/2030", "2030", "Mar", "March", "14:05", "2:05", "pm", "p.m.", "on", "dated", "Sun,",
      "يوم", "تاريخ", "الاثنين", "فبراير", "م", "ص", "٣", "٢٠٣٠", "\u{202B}", "\u{202C}", "\u{200E}", "\u{200F}", "\u{061C}",
      "\u{2066}", "\u{2069}", "\u{200D}", ",", ".", "،", "03-MAR-30", "2030-02-02",
    ]
    let seps = [" ", "  ", "\t", "", "\u{00A0}", "\u{202F}"]
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    func next(_ n: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((state >> 33) % UInt64(n))
    }
    for _ in 0..<3000 {
      var v = ""
      for _ in 0..<(1 + next(9)) { v += pieces[next(pieces.count)] + seps[next(seps.count)] }
      let t = MerchantWhen.trim(v)
      if !v.trimmingCharacters(in: .whitespaces).isEmpty { #expect(!t.isEmpty, "\(v.unicodeScalars.map { String($0.value, radix: 16) })") }
      _ = MerchantWhen.isDateOnly(v)
      _ = MerchantWhen.reconcile(learned: v, rules: "CAFE", text: "at " + v + " 3 Mar 2030")
      _ = RuleReader.validMerchant(v, banks: [])
    }
  }

  @Test func learnedRisingSunSender() {
    var mem = LearnedLayouts()
    let dates = ["3 Mar 2030", "9 Mar 2030", "14 Apr 2030", "1 May 2030", "20 May 2030"]
    for i in dates.indices {
      let m = Mails.input(
        "bank-r.example", subject: "Card transaction alert",
        [
          "Dear Customer,", "Your card ending 4821 was used for a purchase.", "Amount: AED \(20 + i).00",
          "Merchant: RISING SUN \(dates[i])", "Thank you.",
        ], at: 1_900_000_000_000 + Int64(i) * 86_400_000)
      let (r, next) = CombinedReader.read(m, mem)
      mem = next
      #expect(r.merchant == "RISING SUN", "mail \(i)")
      let (l, _) = CombinedReader.readLearned(m, mem)
      if let got = l.merchant { #expect(got == "RISING SUN", "learned mail \(i)") }
    }
  }

  @Test func trimIsLinear() {
    let digits = String(String(repeating: "1 22 333 4 ", count: 20).prefix(200))
    let mixed = String(String(repeating: "12 3 Mar 2030 14:05 ", count: 12).prefix(200))
    let start = Date()
    for v in [digits, mixed, "SHOP " + digits, String(repeating: "1", count: 200)] {
      _ = MerchantWhen.trim(v)
      _ = MerchantWhen.isDateOnly(v)
      _ = MerchantWhen.reconcile(learned: v, rules: "SHOP", text: v + " " + v)
      _ = RuleReader.validMerchant(v, banks: [])
    }
    #expect(Date().timeIntervalSince(start) < 2)
  }
}
