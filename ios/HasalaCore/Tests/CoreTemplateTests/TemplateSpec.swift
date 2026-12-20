import Foundation
import HasalaSpec
import Testing

@testable import CoreTemplate

/// The template executor, stated once and checked over messages built from the bundled
/// templates themselves:
/// - every value-reading pattern of every bundled template reads back exactly the amount,
///   currency, date, merchant or last4 a message was built with (and its on_match direction);
///   every const or flag pattern sets its value;
/// - a message cut short reads no amount or the same amount, never a different one; an amount
///   written without its decimal point is never read;
/// - the conversions follow their rules for any input: amounts are digits with commas
///   anywhere and exactly two decimals, within Int64, in a two-decimal currency; dates are one
///   of the four fixed layouts (upper-case AM/PM, ASCII month names in any case), retried on
///   the first token; last4 is the last four ASCII digits;
/// - a text template's sender gate is exact up to ASCII case and the executor's cutset.
@Suite("Template spec")
struct TemplateSpec {
  struct Mismatch: Error, CustomStringConvertible { let description: String }

  static let templates = BundledTemplates.load(channel: .mail).templates + BundledTemplates.load(channel: .sms).templates

  /// Every extract entry that has patterns: (template, entry index, pattern index).
  static let patterns: [(CompiledTemplate, Int, Int)] = templates.flatMap { t in
    t.definition.extract.enumerated().flatMap { i, x in x.patterns.indices.map { (t, i, $0) } }
  }

  static let monthsShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  static let merchants = ["SAMPLE SHOP", "NORTHWIND CAFE", "OAK BOOKS 24", "متجر مثال", "مطعم الشرق 7", "CAFÉ DEL MAR", "X"]
  static let masked = ["XXXX1234", "1234", "**5678", "XX12", "4321XX", "12-34-56", "9"]
  static let codes = ["AED", "USD", "EUR", "SAR", "GBP", "QAR"]

  static func daysIn(_ m: Int, _ y: Int) -> Int {
    m == 2 ? ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31
  }

  static func amountText(_ minor: Int64, commas: Bool) -> String {
    var whole = String(minor / 100)
    if commas {
      var grouped = ""
      for (i, c) in whole.reversed().enumerated() {
        if i > 0 && i % 3 == 0 { grouped.append(",") }
        grouped.append(c)
      }
      whole = String(grouped.reversed())
    }
    return whole + "." + String(format: "%02d", minor % 100)
  }

  struct DateCase {
    var text: String
    var iso: String
  }

  /// A date written in `layout`, and the RFC 3339 time it must read as.
  static func date(_ d: inout Draws, layout: String) -> DateCase {
    let y = 1990 + Int(d.draw(110))
    let mo = 1 + Int(d.draw(11))
    let day = 1 + Int(d.draw(UInt64(daysIn(mo, y) - 1)))
    let h = Int(d.draw(23)), mi = Int(d.draw(59))
    let dmy = String(format: "%02d-%02d-%04d", day, mo, y)
    var mon = monthsShort[mo - 1]
    switch d.draw(2) {
    case 1: mon = mon.uppercased()
    case 2: mon = mon.lowercased()
    default: break
    }
    let dMonY = String(format: "%02d/", day) + mon + String(format: "/%04d", y)
    switch layout {
    case "DD-MM-YYYY":
      return DateCase(text: dmy, iso: String(format: "%04d-%02d-%02dT00:00:00Z", y, mo, day))
    case "DD-MM-YYYY HH:mm":
      let hh = h < 10 && d.draw(1) == 1 ? String(h) : String(format: "%02d", h)
      return DateCase(text: dmy + " " + hh + String(format: ":%02d", mi), iso: String(format: "%04d-%02d-%02dT%02d:%02d:00Z", y, mo, day, h, mi))
    case "DD/Mon/YYYY hh:mm A":
      let h12 = h % 12 == 0 ? 12 : h % 12
      return DateCase(
        text: dMonY + String(format: " %02d:%02d ", h12, mi) + (h < 12 ? "AM" : "PM"),
        iso: String(format: "%04d-%02d-%02dT%02d:%02d:00Z", y, mo, day, h, mi))
    default:
      return DateCase(text: dMonY, iso: String(format: "%04d-%02d-%02dT00:00:00Z", y, mo, day))
    }
  }

  /// A message built from one pattern of one bundled entry, and what the entry must read.
  struct Instance: CustomStringConvertible {
    var template: CompiledTemplate
    var entry: Int
    var text: String
    var want: Extraction
    var amountWritten: String?
    var description: String { "\(template.definition.id) extract[\(entry)]: \(text.debugDescription)" }
  }

  nonisolated(unsafe) static let instance: Gen<Instance> = Gen { d in
    let (t, e, p) = patterns[Int(d.draw(UInt64(patterns.count - 1)))]
    let x = t.definition.extract[e]
    let shape = PatternInstance(x.patterns[p])
    let ci = x.flags.contains("i")
    var fill: [String: String] = [:]
    var want = Extraction()
    var amountWritten: String?
    let minor = Int64(d.draw(3) == 0 ? d.draw(999) + 1 : d.draw(99_999_999_999) + 1)
    let code = codes[Int(d.draw(UInt64(codes.count - 1)))]
    var swap = ["ccy": ci && d.draw(1) == 1 ? code.lowercased() : code]
    switch x.type {
    case "amount":
      let a = amountText(minor, commas: d.draw(1) == 1)
      fill["amt"] = a
      amountWritten = a
      want.amountMinor = minor
    case "date":
      let dc = date(&d, layout: x.layouts[Int(d.draw(UInt64(x.layouts.count - 1)))])
      fill["d"] = dc.text
      want.postedAt = dc.iso
    case "text":
      let name = merchants[Int(d.draw(UInt64(merchants.count - 1)))]
      let pad = d.draw(3) == 0 ? " " : ""
      fill["v"] = pad + name + pad
      want.merchant = name
    case "last4":
      let v: String
      if let run = shape.digitRun("v") {
        let n = run.lowerBound + Int(d.draw(UInt64(run.upperBound - run.lowerBound)))
        v = String((0..<n).map { _ in Character(String(d.draw(9))) })
      } else {
        v = masked[Int(d.draw(UInt64(masked.count - 1)))]
      }
      fill["v"] = v
      want.last4 = String(v.filter(\.isASCII).filter(\.isNumber).suffix(4))
    default:
      swap = [:]
    }
    let (text, groups) = shape.write(&d, caseFold: ci, fill: fill, swap: swap)
    if x.type == "amount" {
      let c = (groups["ccy"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
      want.currency = c.isEmpty ? t.definition.defaultCurrency : c
    }
    switch x.field {
    case "direction": want.direction = x.value ?? ""
    case "merchant" where x.type == "const": want.merchant = x.value ?? ""
    case "last4" where x.type == "const": want.last4 = x.value ?? ""
    case "is_transfer": want.isTransfer = x.value == "true"
    default: break
    }
    for (k, v) in x.onMatch where k == "direction" { want.direction = v }
    return Instance(template: t, entry: e, text: text, want: want, amountWritten: amountWritten)
  }

  /// The bundled entry alone: same patterns, flags, layouts and currency, with the gate and
  /// the other entries taken away, so a message built for it is read by it alone.
  static func alone(_ t: CompiledTemplate, _ e: Int) throws -> CompiledTemplate {
    var d = t.definition
    let x = d.extract[e]
    d.extract = [x]
    d.required = []
    d.match.subjectContains = []
    d.match.bodyContains = []
    d.match.bodyNotContains = []
    if !d.isSMS { d.dateFrom = x.field == "date" ? "body" : "email" }
    return try CompiledTemplate(d)
  }

  static func run(_ i: Instance, text: String) throws -> Extraction {
    let t = try alone(i.template, i.entry)
    let subject = t.definition.extract[0].source == "subject"
    var got = try t.execute(subject: subject ? text : "", normalizedBody: subject ? "" : text)
    got.emptyGroups = []
    return got
  }

  @Test("every pattern of every bundled template reads back the values a message was built with")
  func bundledPatternsReadBack() throws {
    var seen = Set<String>()
    try forAll(Self.instance, count: 1_500) { i in
      var want = i.want
      want.matched = true
      let got = try Self.run(i, text: i.text)
      if got != want { throw Mismatch(description: "read \(got), built \(want)") }
      seen.insert("\(i.template.definition.id)#\(i.entry)")
      return true
    }
    let all = Set(Self.patterns.map { "\($0.0.definition.id)#\($0.1)" })
    #expect(seen == all, "entries never drawn: \(all.subtracting(seen).sorted())")
  }

  @Test("a message cut short reads no amount or the same one; an amount with no decimal point is never read")
  func garbageNeverReadsAWrongValue() throws {
    try forAll(zip(Self.instance, Gen.int(0...10_000)), count: 1_000) { i, cut in
      let scalars = Array(i.text.unicodeScalars)
      // Free text and dates may legitimately read a shorter value from a shorter message (a
      // merchant runs to the end of its line; a date retries its first token). Money may not.
      guard i.amountWritten != nil, scalars.count > 1 else { return true }
      let short = String(String.UnicodeScalarView(scalars.prefix(cut % scalars.count)))
      var got = try Self.run(i, text: short)
      got.matched = false
      got.error = .none
      if got != Extraction(), got != i.want { throw Mismatch(description: "\(short.debugDescription) read \(got)") }
      if let a = i.amountWritten, let r = i.text.range(of: a) {
        let noPoint = i.text.replacingCharacters(in: r, with: a.replacingOccurrences(of: ".", with: ""))
        let bad = try Self.run(i, text: noPoint)
        if !bad.currency.isEmpty { throw Mismatch(description: "\(noPoint.debugDescription) read \(bad)") }
      }
      return true
    }
  }

  // MARK: conversions

  static let twoDecimal = ["AED", "USD", "SAR", "EUR"]

  @Test("an amount is digits with commas anywhere and exactly two decimals, within Int64, in a two-decimal currency")
  func amounts() throws {
    let currency = Gen.element(of: [nil, "usd ", " SAR", "aed", "KWD", "JPY", "BHD", "ß", "US", "USDX"] as [String?])
    let minor = Gen<Int64>.oneOf([.int(0...1_000_000), .int(0...Int64.max), .always(Int64.max)])
    let gen = zip(minor, Gen.int(0...20).array(max: 3), zip(currency, Gen.int(0...6), Gen.element(of: ["", " ", "\t", "\u{0B}"])))
    try forAll(gen, count: 2_000) { minor, commaSpots, style in
      var s = Self.amountText(minor, commas: false)
      for c in commaSpots where c < s.count - 3 { s.insert(",", at: s.index(s.startIndex, offsetBy: c)) }
      let ccyOK: String?
      switch style.0?.trimmingCharacters(in: .whitespaces).uppercased() {
      case nil: ccyOK = "AED"
      case let c? where Self.twoDecimal.contains(c): ccyOK = c
      default: ccyOK = nil
      }
      var want: (Int64, String)? = ccyOK.map { (minor, $0) }
      switch style.1 {
      case 1: s = String(s.dropLast()); want = nil  // one decimal
      case 2: s += "0"; want = nil  // three decimals
      case 3: s = "-" + s; want = nil
      case 4: s = s.replacingOccurrences(of: ".", with: ""); want = nil
      case 5: s += "\u{A0}"; want = nil  // not in the cutset
      default: break
      }
      s = style.2 + s + style.2
      let got = CompiledTemplate.convertAmount(s, style.0, "AED")
      if got?.minor != want?.0 || got?.currency != want?.1 {
        throw Mismatch(description: "\(s.debugDescription) \(style.0 ?? "nil") → \(String(describing: got)), want \(String(describing: want))")
      }
      return true
    }
    #expect(CompiledTemplate.convertAmount("92233720368547758.08", nil, "AED") == nil)
    #expect(CompiledTemplate.convertAmount("1", nil, "AED") == nil)
  }

  @Test("a date reads in its fixed layout as RFC 3339; an impossible day, lower-case am/pm or another layout does not; the first token is retried")
  func dates() throws {
    let layouts = ["DD-MM-YYYY", "DD-MM-YYYY HH:mm", "DD/Mon/YYYY hh:mm A", "DD/Mon/YYYY"]
    let gen = Gen<(String, DateCase)> { d in
      let l = layouts[Int(d.draw(3))]
      return (l, Self.date(&d, layout: l))
    }
    try forAll(gen, count: 1_000) { layout, dc in
      if CompiledTemplate.convertDate(dc.text, [layout]) != dc.iso { throw Mismatch(description: "\(dc.text) in \(layout)") }
      if CompiledTemplate.convertDate(" " + dc.text + "\n", [layout]) != dc.iso { throw Mismatch(description: "padded") }
      let others = layouts.filter { $0 != layout && !(layout.hasPrefix($0) && !$0.contains(" ")) }
      if let g = CompiledTemplate.convertDate(dc.text, others) { throw Mismatch(description: "\(dc.text) read by \(others) as \(g)") }
      let day = String(dc.text.prefix(2))
      let impossible = "32" + dc.text.dropFirst(2)
      if CompiledTemplate.convertDate(impossible, [layout]) != nil { throw Mismatch(description: "read day 32 (from \(day))") }
      if layout.hasSuffix(" A"), CompiledTemplate.convertDate(dc.text.lowercased(), [layout]) != nil {
        throw Mismatch(description: "read lower-case am/pm")
      }
      if layout.contains(" "), let dateOnly = layouts.first(where: { layout.hasPrefix($0) && !$0.contains(" ") }) {
        let first = String(dc.text.prefix { $0 != " " })
        let iso = String(dc.iso.prefix(10)) + "T00:00:00Z"
        if CompiledTemplate.convertDate(first + " garbage", [layout, dateOnly]) != iso { throw Mismatch(description: "first-token retry") }
      }
      return true
    }
    #expect(CompiledTemplate.convertDate("05-06-26", ["DD-MM-YYYY"]) == nil)
    #expect(CompiledTemplate.convertDate("5/Jun/2026", ["DD/Mon/YYYY"]) == nil)
    #expect(CompiledTemplate.convertDate("05-06-2026  14:30", ["DD-MM-YYYY HH:mm"]) == nil)
    #expect(CompiledTemplate.convertDate("05-06-2026T14:30", ["DD-MM-YYYY HH:mm"]) == nil)
    #expect(CompiledTemplate.convertDate("05-06-2026 123:45", ["DD-MM-YYYY HH:mm"]) == nil)
    #expect(CompiledTemplate.convertDate("05-06-2026 12:5", ["DD-MM-YYYY HH:mm"]) == nil)
    #expect(CompiledTemplate.convertDate("15/Mar/2026 13:25 PM", ["DD/Mon/YYYY hh:mm A"]) == nil)
  }

  @Test("last4 is the last four ASCII digits of the capture, nothing when it has none")
  func last4() throws {
    try forAll(Gen.string("X*-0123456789٢٣ ", max: 14)) { s in
      let digits = s.unicodeScalars.filter { $0.value >= 0x30 && $0.value <= 0x39 }
      let want = digits.isEmpty ? nil : String(String.UnicodeScalarView(digits.suffix(4)))
      return CompiledTemplate.convertLast4(s) == want
    }
  }

  @Test("a text template's sender gate is exact up to ASCII case and the executor's cutset; a mail template has none")
  func senderGate() throws {
    var d = try TemplateDefinition(json: TextChannelTests.sms())
    let cutset = Gen.string(" \t\u{0B}\u{0C}\r\n", max: 3)
    let edit = Gen.element(of: ["", "", "2", "\u{A0}", "\u{85}", " X"])
    try forAll(zip(Gen.element(of: d.match.smsSender), zip(cutset, cutset), zip(Gen.int(0...1_000), edit))) { name, pad, change in
      var cased = ""
      for (i, c) in name.enumerated() { cased += change.0 >> (i % 10) & 1 == 1 ? c.lowercased() : c.uppercased() }
      let sender = pad.0 + cased + change.1 + pad.1
      return d.matchesSMSSender(sender) == change.1.isEmpty
    }
    #expect(!d.matchesSMSSender("") && !d.matchesSMSSender("   ") && !d.matchesSMSSender("BANK"))
    d.channel = ""
    #expect(!d.matchesSMSSender("BANK-SMS"))
  }
}
