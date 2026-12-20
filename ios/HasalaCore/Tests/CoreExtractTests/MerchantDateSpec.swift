import HasalaSpec
import Testing

@testable import CoreExtract

/// A date or time after a merchant is never part of the merchant, stated over generated names and
/// generated dates in every layout a bank writes one (English and Arabic months, weekdays with an
/// introducer, ordinals, two-digit years in day-month-year, 12- and 24-hour times, slashes and
/// dashes, Arabic-Indic digits, bidi marks):
/// - `MerchantWhen.trim` and `RuleReader.validMerchant` give back exactly the name;
/// - the rule reader reads exactly the name from a sentence mail and from a labelled mail;
/// - the date on its own is never a merchant;
/// - over a thread from one sender, the combined reader names each mail's merchant without its
///   date, and the learned reader never keeps a date after a name.
@Suite("Merchant date spec")
struct MerchantDateSpec {
  struct Mismatch: Error, CustomStringConvertible { let description: String }

  static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
  static let arMonths = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]
  static let levantine = ["كانون الثاني", "شباط", "اذار", "نيسان", "ايار", "حزيران", "تموز", "آب", "ايلول", "تشرين الاول", "تشرين الثاني", "كانون الاول"]
  static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
  static let arWeekdays = ["الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت", "الأحد"]

  struct When: CustomStringConvertible {
    var y: Int, m: Int, d: Int, h: Int, min: Int, wd: Int
    var description: String { "\(y)-\(m)-\(d) \(h):\(min)" }
  }

  nonisolated(unsafe) static let when: Gen<When> = Gen { d in
    let m = Int(d.draw(11)) + 1
    let days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
    return When(y: 2000 + Int(d.draw(99)), m: m, d: Int(d.draw(UInt64(days - 1))) + 1, h: Int(d.draw(23)), min: Int(d.draw(59)), wd: Int(d.draw(6)))
  }

  static func p2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
  static func ordinal(_ n: Int) -> String {
    let s = (n % 100 >= 11 && n % 100 <= 13) ? "th" : ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]
    return "\(n)\(s)"
  }
  static func indic(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.map { c in ("0"..."9").contains(c) ? Unicode.Scalar(c.value - 48 + 0x0660)! : c }))
  }
  static func time(_ w: When, _ style: Int) -> String {
    let h12 = w.h % 12 == 0 ? 12 : w.h % 12
    return switch style % 4 {
    case 0: "\(p2(w.h)):\(p2(w.min))"
    case 1: "\(h12):\(p2(w.min)) \(w.h < 12 ? "am" : "pm")"
    case 2: "\(h12):\(p2(w.min)) \(w.h < 12 ? "a.m." : "p.m.")"
    default: "\(h12):\(p2(w.min)) \(w.h < 12 ? "AM" : "PM")"
    }
  }

  /// One English date layout, rendered from a date. Each is a whole date: a year, a time, or a
  /// weekday behind an introducer, so no layout reads as part of a name.
  static let english: [@Sendable (When, Int) -> String] = [
    { w, _ in "\(months[w.m - 1].prefix(3)) \(w.d), \(w.y)" },
    { w, _ in "\(w.d) \(months[w.m - 1].prefix(3)) \(w.y)" },
    { w, _ in "\(months[w.m - 1]) \(ordinal(w.d)), \(w.y)" },
    { w, _ in "on \(w.d) \(months[w.m - 1]) \(w.y)" },
    { w, _ in "on \(months[w.m - 1].prefix(3)) \(w.d), \(w.y)" },
    { w, t in "on \(months[w.m - 1].prefix(3)) \(w.d), \(w.y) at \(time(w, t))" },
    { w, _ in "\(p2(w.d))-\(months[w.m - 1].prefix(3).uppercased())-\(p2(w.y % 100))" },
    { w, _ in "\(w.d)-\(months[w.m - 1].prefix(3))-\(w.y)" },
    { w, _ in "\(p2(w.d))/\(p2(w.m))/\(w.y)" },
    { w, _ in "\(w.y)-\(p2(w.m))-\(p2(w.d))" },
    { w, _ in "on \(weekdays[w.wd])" },
    { w, _ in "on \(weekdays[w.wd].prefix(3)), \(w.d) \(months[w.m - 1].prefix(3)) \(w.y)" },
    { w, t in "\(w.d) \(months[w.m - 1].prefix(3)) \(w.y) \(time(w, t))" },
    { w, t in time(w, t) },
  ]

  static let arabic: [@Sendable (When, Int) -> String] = [
    { w, _ in "يوم \(w.d) \(arMonths[w.m - 1]) \(w.y)" },
    { w, _ in "\(w.d) \(arMonths[w.m - 1]) \(w.y)" },
    { w, _ in indic("\(w.d)") + " \(arMonths[w.m - 1]) " + indic("\(w.y)") },
    { w, _ in "\(w.d) \(levantine[w.m - 1]) \(w.y)" },
    { w, _ in "يوم \(arWeekdays[w.wd])" },
    { w, _ in "بتاريخ \(p2(w.d))-\(p2(w.m))-\(w.y)" },
    { w, _ in "تاريخ \(w.d) \(arMonths[w.m - 1]) \(w.y) الساعة \(p2(w.h % 12 == 0 ? 12 : w.h % 12)):\(p2(w.min)) \(w.h < 12 ? "ص" : "م")" },
  ]

  /// Made-up merchant words with no date word in them, and Arabic shop words.
  static let latinWords = ["QOR", "ZENTA", "VALO", "MIRO", "TAKA", "BRIX", "LUNO", "OKAR", "PELL", "RUSK"]
  static let arabicWords = ["متجر", "زهرة", "واحة", "نجمة", "مخبز"]

  struct Case: CustomStringConvertible {
    var name: String
    var date: String
    var arabic: Bool
    var description: String { "\(name) | \(date)" }
  }

  nonisolated(unsafe) static let cases: Gen<Case> = Gen { d in
    let arabic = d.draw(2) == 0
    let words = (0...Int(d.draw(2))).map { _ in
      arabic && d.draw(1) == 0 ? arabicWords[Int(d.draw(UInt64(arabicWords.count - 1)))] : latinWords[Int(d.draw(UInt64(latinWords.count - 1)))]
    }
    let w = when.run(&d)
    let layouts = arabic ? Self.arabic : english
    return Case(name: words.joined(separator: " "), date: layouts[Int(d.draw(UInt64(layouts.count - 1)))](w, Int(d.draw(3))), arabic: arabic)
  }

  static func sentence(_ c: Case) -> ExtractInput {
    c.arabic
      ? Mails.input(subject: "إشعار", ["عزيزي المتعامل،", "تم خصم مبلغ 42.00 درهم من بطاقتك المنتهية ب 4821 لدى \(c.name) \(c.date).", "شكرا لكم"])
      : Mails.input(subject: "Card alert", ["Dear Customer,", "Your card ending 4821 was used for AED 42.00 at \(c.name) \(c.date).", "Thank you."])
  }

  static func labelled(_ c: Case, sender: String = "alerts.example", amount: Int = 42, at: Int64 = 1_800_000_000_000) -> ExtractInput {
    Mails.input(
      sender, subject: "Card transaction alert",
      ["Dear Customer,", "Your card ending 4821 was used for a purchase.", "Amount: AED \(amount).00", "Merchant: \(c.name) \(c.date)", "Thank you."],
      at: at)
  }

  @Test("a date after a merchant is trimmed in every path: trim, validMerchant, a sentence, a label; a date alone is no merchant")
  func trimmed() throws {
    try forAll(Self.cases, count: 2_000) { c in
      let v = c.name + " " + c.date
      if MerchantWhen.trim(v) != c.name { throw Mismatch(description: "trim gave \(MerchantWhen.trim(v))") }
      if RuleReader.validMerchant(v, banks: []) != c.name { throw Mismatch(description: "validMerchant gave \(String(describing: RuleReader.validMerchant(v, banks: [])))") }
      if RuleReader.validMerchant(c.date, banks: []) != nil { throw Mismatch(description: "the date alone was a merchant") }
      let s = CombinedReader.readRules(Self.sentence(c)).merchant
      if s != c.name { throw Mismatch(description: "sentence read \(String(describing: s))") }
      let l = CombinedReader.readRules(Self.labelled(c)).merchant
      if l != c.name { throw Mismatch(description: "label read \(String(describing: l))") }
      return true
    }
  }

  @Test("over a thread from one sender every mail names its merchant without the date, and the learned reader keeps no date")
  func learnedThread() throws {
    // A sender writes its dates in one layout; the merchant and the date move from mail to mail.
    let thread = Gen { d -> [Case] in
      let arabic = d.draw(2) == 0
      let layouts = arabic ? Self.arabic : Self.english
      let layout = layouts[Int(d.draw(UInt64(layouts.count - 1)))]
      let style = Int(d.draw(3))
      // The merchant keeps its word count within a thread, as for the learned reader elsewhere
      // (a merchant that changes length can be cut to its last words: see ReadSpec).
      let words = Int(d.draw(2)) + 1
      let pool = arabic ? Self.arabicWords + Self.latinWords : Self.latinWords
      // Every word of the merchant moves: a word that stays put is layout to the learned reader.
      var used = Array(repeating: Set<String>(), count: words)
      return (0..<6).map { _ in
        var c = Self.cases.run(&d)
        c.name = (0..<words).map { j in
          let left = pool.filter { !used[j].contains($0) }
          let w = left[Int(d.draw(UInt64(left.count - 1)))]
          used[j].insert(w)
          return w
        }.joined(separator: " ")
        c.arabic = arabic
        c.date = layout(Self.when.run(&d), style)
        return c
      }
    }
    try forAll(thread, count: 60) { cs in
      var mem = LearnedLayouts()
      for (i, c) in cs.enumerated() {
        let m = Self.labelled(c, sender: "bank-k.example", amount: 20 + i, at: 1_900_000_000_000 + Int64(i) * 86_400_000)
        let (learned, _) = CombinedReader.readLearned(m, mem)
        let (r, next) = CombinedReader.read(m, mem)
        mem = next
        if r.merchant != c.name { throw Mismatch(description: "mail \(i) named \(String(describing: r.merchant))") }
        // The learned reader alone may land on another word of the mail (the rule reader then
        // names the merchant, as checked above); it never keeps the date after the name.
        if let got = learned.merchant, got.hasPrefix(c.name + " ") || got.contains(c.date) {
          throw Mismatch(description: "mail \(i) learned \(got)")
        }
      }
      return true
    }
  }
}
