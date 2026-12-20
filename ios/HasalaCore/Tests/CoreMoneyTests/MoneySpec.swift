import HasalaSpec
import Testing

@testable import CoreMoney

/// The money rules, each stated once and checked over generated amounts.
///
/// - Wire grammar (03c §1.3): a v4 amount is `0` or a digit string with no leading zero, optionally
///   `-` for signed amounts, at most 19 digits (more is a grammar error), and must fit Int64 (else
///   `exceedsInt64`). `Minor` is ≥ 0, `PositiveMinor` > 0, `SignedMinor` never Int64.min. v3 fields
///   allow leading zeros. `wire` writes the value back exactly.
/// - Checked arithmetic answers nil on overflow and the exact result otherwise, never a trap.
/// - `apportion` splits a home total by cumulative floor: the shares always sum to the total, and
///   each share is within one unit of its exact proportion.
/// - Display and entry: `formatMinor` is `minorToDraft` grouped by three with U+2212 for minus;
///   `parseMinorDraft` reads back every draft exactly, with or without trailing fraction zeros and
///   outer space, and refuses a negative or an over-precise draft rather than rewriting it.
@Suite("money spec")
struct MoneySpec {
  // MARK: wire grammar

  /// The v4 grammar, written from the words above.
  static func modelV4(_ s: String, allowNegative: Bool) -> Result<Int64, MoneyError> {
    var u = Array(s.utf8)[...]
    let negative = allowNegative && u.first == UInt8(ascii: "-")
    if negative { u = u.dropFirst() }
    guard !u.isEmpty, u.allSatisfy({ (0x30...0x39).contains($0) }) else { return .failure(.grammar) }
    if u.first == 0x30 { return u.count == 1 && !negative ? .success(0) : .failure(.grammar) }
    guard u.count <= 19 else { return .failure(.grammar) }
    let magnitude = u.reduce(Int128(0)) { $0 * 10 + Int128($1 - 0x30) }
    guard let v = Int64(exactly: negative ? -magnitude : magnitude) else { return .failure(.exceedsInt64) }
    return .success(v)
  }

  static func modelV3(_ s: String) -> Result<Int64, MoneyError> {
    let u = Array(s.utf8)
    guard !u.isEmpty, u.allSatisfy({ (0x30...0x39).contains($0) }) else { return .failure(.grammar) }
    let digits = u.drop(while: { $0 == 0x30 })
    guard digits.count <= 19 else { return .failure(.exceedsInt64) }
    guard let v = Int64(exactly: digits.reduce(Int128(0)) { $0 * 10 + Int128($1 - 0x30) }) else {
      return .failure(.exceedsInt64)
    }
    return .success(v)
  }

  /// Amount-like strings: real values, near-misses around them, and junk from the characters that matter.
  nonisolated(unsafe) static let wireText: Gen<String> = Gen.oneOf([
    Gen.int(Int64.min...Int64.max).map { String($0) },
    Gen.int(Int64.min...Int64.max).map { "0" + String($0) },
    Gen.int(Int64.min...Int64.max).map { String($0) + "0" },
    Gen.int(Int64(0)...Int64.max).map { "-" + String($0) },
    Gen.element(of: [
      "", "0", "00", "-0", "-", "007", "9223372036854775807", "9223372036854775808", "-9223372036854775808",
      "-9223372036854775809", "92233720368547758070", "0009223372036854775807", "90071992547409930000",
      "1.0", " 1", "1 ", "+1", "1e3", "١", "1\n", "0x1", "--1", "-01",
    ]),
    Gen.string("0123456789-", max: 22),
    Gen.string("019-+. e", max: 6),
  ])

  @Test("Minor, PositiveMinor, SignedMinor and v3 fields follow the grammar exactly")
  func grammar() throws {
    func outcome<T>(_ f: () throws(MoneyError) -> T, _ value: (T) -> Int64) -> Result<Int64, MoneyError> {
      do { return .success(value(try f())) } catch { return .failure(error) }
    }
    try forAll(Self.wireText, count: 600) { s in
      let unsigned = Self.modelV4(s, allowNegative: false)
      let signed = Self.modelV4(s, allowNegative: true).flatMap { $0 == .min ? .failure(.outOfRange) : .success($0) }
      let positive = unsigned.flatMap { $0 == 0 ? .failure(.outOfRange) : .success($0) }
      let checks: [(String, Result<Int64, MoneyError>, Result<Int64, MoneyError>)] = [
        ("Minor", outcome({ () throws(MoneyError) in try Minor(wire: s) }, \.value), unsigned),
        ("PositiveMinor", outcome({ () throws(MoneyError) in try PositiveMinor(wire: s) }, \.value), positive),
        ("SignedMinor", outcome({ () throws(MoneyError) in try SignedMinor(wire: s) }, \.value), signed),
        ("v3", outcome({ () throws(MoneyError) in try MoneyGrammar.parseV3(s) }, { $0 }), Self.modelV3(s)),
      ]
      for (name, got, want) in checks where got != want {
        throw SpecFailure("\(name)(wire: \(s.debugDescription)) is \(got), want \(want)")
      }
      if case .success(let v) = unsigned, (try? Minor(wire: s))?.wire != s || Minor(v)?.wire != s {
        throw SpecFailure("Minor does not write \(s) back")
      }
      return true
    }
    try forAll(Gen.int(Int64.min...Int64.max)) { n in
      Minor(n).map(\.value) == (n >= 0 ? n : nil) && PositiveMinor(n).map(\.value) == (n > 0 ? n : nil)
        && SignedMinor(n).map(\.value) == (n != .min ? n : nil)
        && (n == .min || (try? SignedMinor(wire: String(n)))?.value == n)
    }
  }

  // MARK: arithmetic

  nonisolated(unsafe) static let amounts = Gen<Int64>.int(Int64.min...Int64.max)
  nonisolated(unsafe) static let nearEdges = Gen.oneOf([
    amounts, Gen<Int64>.int(-1000...1000), Gen<Int64>.int(-1000...1000).map { Int64.max &- $0 },
    Gen<Int64>.int(-1000...1000).map { Int64.min &+ $0 },
  ])

  @Test("checked arithmetic is the exact result when it fits Int64 and nil when it does not")
  func arithmetic() throws {
    try forAll(zip(Self.nearEdges, Self.nearEdges, Self.nearEdges.array(max: 6)), count: 500) { a, b, list in
      let wide = (Int128(a), Int128(b))
      guard MoneyMath.add(a, b) == Int64(exactly: wide.0 + wide.1),
        MoneyMath.subtract(a, b) == Int64(exactly: wide.0 - wide.1),
        MoneyMath.multiply(a, b) == Int64(exactly: wide.0 * wide.1)
      else { throw SpecFailure("add/subtract/multiply of \(a), \(b)") }
      let exact = list.reduce(Int128(0)) { $0 + Int128($1) }
      return MoneyMath.wideSum(list) == exact && MoneyMath.sum(list) == Int64(exactly: exact)
    }
  }

  @Test("apportion: shares sum to the home total and each is within one unit of its proportion")
  func apportion() throws {
    let part = Gen.oneOf([Gen<Int64>.int(0...50_000), Gen<Int64>.int(0...Int64.max), Gen.always(Int64(0))])
    let home = Gen.oneOf([Gen<Int64>.int(-100_000...100_000), Self.amounts])
    let edges: [(Int64, [Int64])] = [
      (34215, [29700, 4515]), (34215, [10000, 2000]), (100, [1, 1, 1]), (5, []), (5, [0, 0]), (.max, [.max, 1]),
      (.max, [.max, .max, .max]), (.min, [.max, .max, .max]),
    ]
    #expect(MoneyMath.apportion(home: nil, parts: [1]) == nil)
    #expect(MoneyMath.apportion(home: 100, parts: [1, 1, 1]) == [33, 33, 34])
    let cases = Gen.oneOf([Gen.element(of: edges), zip(home, part.array(max: 5))])
    try forAll(cases, count: 400) { home, parts in
      let total = parts.reduce(Int128(0)) { $0 + Int128($1) }
      let got = MoneyMath.apportion(home: home, parts: parts)
      // The products stay inside Int128 when |home| · total < 2^126; then an answer is owed.
      let fits = total > 0 && Int128(home.magnitude).multipliedReportingOverflow(by: total * 2).overflow == false
      guard let shares = got else {
        if fits && total > 0 { throw SpecFailure("nil for a total that fits") }
        return true
      }
      guard total > 0, shares.count == parts.count else { throw SpecFailure("\(shares) for total \(total)") }
      guard shares.reduce(Int128(0), { $0 + Int128($1) }) == Int128(home) else { throw SpecFailure("sum \(shares)") }
      for (s, p) in zip(shares, parts) {
        let (scaled, o1) = Int128(s).multipliedReportingOverflow(by: total)
        let (exact, o2) = Int128(home).multipliedReportingOverflow(by: Int128(p))
        if !o1, !o2, (scaled - exact).magnitude >= total.magnitude { throw SpecFailure("share \(s) of part \(p)") }
      }
      return true
    }
  }

  // MARK: display and entry

  nonisolated(unsafe) static let exponents = Gen.oneOf([Gen.element(of: [2, 0, 3]), Gen<Int>.int(0...18)])

  @Test("formatMinor is the draft grouped by three, with U+2212 for minus")
  func format() throws {
    try forAll(zip(Self.nearEdges, Self.exponents), count: 400) { n, e in
      let draft = MoneyFormat.minorToDraft(n, exponent: e)
      let shown = MoneyFormat.formatMinor(n, exponent: e)
      let ungrouped = shown.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "\u{2212}", with: "-")
      guard ungrouped == draft else { throw SpecFailure("\(shown) is not \(draft) grouped") }
      let whole = shown.split(separator: ".", omittingEmptySubsequences: false)[0].drop { $0 == "\u{2212}" }
      let groups = whole.split(separator: ",", omittingEmptySubsequences: false)
      guard groups.first.map({ (1...3).contains($0.count) }) == true, groups.dropFirst().allSatisfy({ $0.count == 3 })
      else { throw SpecFailure("\(shown) is not grouped by three") }
      let fraction = draft.split(separator: ".").dropFirst().first
      return (fraction?.count ?? 0) == e && MoneyFormat.minorToDraft(nil, exponent: e) == ""
    }
  }

  @Test("parseMinorDraft reads every draft back exactly and refuses rather than rewrites")
  func draftRoundTrip() throws {
    let space = Gen.element(of: ["", " ", "\u{3000}", "\u{FEFF}", "\t"])
    try forAll(zip(Self.nearEdges, Self.exponents, zip(space, space, Gen.bool)), count: 500) { n, e, pad in
      let (lead, trail, trimZeros) = pad
      var draft = MoneyFormat.minorToDraft(n, exponent: e)
      if n < 0 {
        return MoneyFormat.parseMinorDraft(lead + draft + trail, exponent: e) == .refused(.negative)
          && MoneyFormat.parseMinorDraft(MoneyFormat.formatMinor(n, exponent: e), exponent: e) == .refused(.negative)
      }
      let overPrecise = draft + (e == 0 ? ".1" : "1")
      if trimZeros, draft.contains(".") {
        while draft.hasSuffix("0") { draft.removeLast() }
      }
      let got = MoneyFormat.parseMinorDraft(lead + draft + trail, exponent: e)
      guard got == .amount(n) else { throw SpecFailure("\(draft.debugDescription) reads as \(got)") }
      return MoneyFormat.parseMinorDraft(overPrecise, exponent: e) == .refused(.tooPrecise)
    }
    // Past Int64, in whole units or in minor units, is too large; outer space alone is empty.
    for (text, want) in [
      ("92233720368547758.08", MoneyFormat.Draft.refused(.tooLarge)), ("99999999999999999999999", .refused(.tooLarge)),
      ("", .empty), ("   ", .empty), ("\u{FEFF}\u{3000}", .empty), ("\u{2212}100", .refused(.negative)),
    ] {
      #expect(MoneyFormat.parseMinorDraft(text) == want, "\(text)")
    }
    #expect(MoneyFormat.parseMinorDraft("9.223372036854775808", exponent: 18) == .refused(.tooLarge))
    for text in ["12,000", "1e6", "abc", "12.3.4", "AED 12", "0x10", ".", ".5", "+5", "١٢", "12 000"] {
      #expect(MoneyFormat.parseMinorDraft(text) == .refused(.notAnAmount), "\(text)")
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
