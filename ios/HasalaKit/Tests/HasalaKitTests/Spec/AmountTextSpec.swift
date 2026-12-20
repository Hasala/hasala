import HasalaModels
import HasalaSpec
import Testing

@testable import HasalaDesign

/// Money written out and typed back in.
@Suite("Spec · amounts as text")
struct AmountTextSpec {
  static var minors: Gen<Int64> { .oneOf([Gen<Int64>.int(-10_000_00...10_000_00), Gen<Int64>.int(-999_999_999_99...999_999_999_99)]) }

  /// Digits in groups of three from the right, split by commas.
  static func isGrouped(_ s: Substring) -> Bool {
    let groups = s.split(separator: ",", omittingEmptySubsequences: false)
    guard let first = groups.first, (1...3).contains(first.count) else { return false }
    return groups.allSatisfy { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) } && groups.dropFirst().allSatisfy { $0.count == 3 }
      && (groups.count == 1 || first.first != "0") && (first != "0" || groups.count == 1)
  }

  /// Exact is dirhams and two digits of fils, compact drops ".00", rounded is the nearest
  /// dirham (half up); every style shows the size only, grouped by thousands, and the
  /// exact figure and a draft both read back as the amount.
  @Test func formattedMoneyReadsBack() throws {
    try forAll(Self.minors, count: 1000) { minor in
      let m = Int64(minor.magnitude)
      let exact = MoneyFormat.string(minor, style: .exact)
      let parts = exact.split(separator: ".")
      try same(parts.count, 2, "exact has a point: \(exact)")
      try same(Self.isGrouped(parts[0]), true, "grouped \(exact)")
      try same(parts[0].filter { $0 != "," }, Substring(String(m / 100)), "dirhams of \(exact)")
      try same(parts[1], Substring(String(format: "%02lld", m % 100)), "fils of \(exact)")
      try same(MoneyFormat.string(minor, style: .compact), m % 100 == 0 ? String(parts[0]) : exact, "compact")
      let rounded = MoneyFormat.string(minor, style: .rounded)
      try same(Self.isGrouped(Substring(rounded)), true, "grouped \(rounded)")
      try same(rounded.filter { $0 != "," }, String((m + 50) / 100), "rounded")
      try same(MoneyFormat.parseMinor(exact), m, "typing the exact figure")
      try same(MoneyFormat.parseMinor(MoneyFormat.draft(minor)), m, "typing a draft")
      try same(AmountEntry(minor: minor).minor, m, "a saved amount opens as itself")
      try same(AmountEntry(typing: exact).minor, m, "keying the exact figure")
      try same(AmountEntry.clamped(minor), min(max(0, minor), AmountEntry.maxMinor), "clamped")
      return true
    }
  }

  /// Typing on the keypad, any keys in any order: the text is always a well-formed amount
  /// (no leading zeros, at most nine whole digits, one point, two decimals), its value is
  /// what the text says in fils, the display is the text with thousands commas, and
  /// deleting after a key that was taken gives back what was there (a lone 0 reads as empty).
  @Test func theKeypadKeepsAWellFormedAmount() throws {
    let key = Gen<AmountKey>.oneOf([
      Gen<Int>.int(0...9).map { .digit($0) }, .always(.decimal), .always(.delete), .always(.digit(10)),
    ])
    // Long runs of digits too, to reach the nine-digit cap.
    let digits = Gen<[AmountKey]> { d in (0..<12).map { _ in .digit(1 + Int(d.draw(8))) } }
    try forAll(Gen.oneOf([key.array(max: 16), digits]), count: 1000) { keys in
      var e = AmountEntry()
      for k in keys {
        let before = e.text
        e.type(k)
        let t = e.text
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        let whole = parts[0], decimals = parts.count > 1 ? parts[1] : nil
        let wellFormed = parts.count <= 2 && whole.count <= 9 && (decimals?.count ?? 0) <= 2
          && (whole.count <= 1 || whole.first != "0") && (decimals == nil || !whole.isEmpty) && t != "0"
          && t.allSatisfy { $0 == "." || ("0"..."9").contains($0) }
        try same(wellFormed || t == "0", true, "after \(keys) the text is \(t.debugDescription)")
        try same(e.minor, t.isEmpty ? nil : MoneyFormat.parseMinor(t), "value of \(t)")
        try same(e.display.filter { $0 != "," }, t.isEmpty ? "0" : (t.hasPrefix(".") ? "0" + t : t), "display of \(t)")
        try same(Self.isGrouped(e.display.split(separator: ".", omittingEmptySubsequences: false)[0]), true, "commas in \(e.display)")
        try same(e.isZero, (e.minor ?? 0) == 0, "zero \(t)")
        if k != .delete, t != before, before != "0" {
          var back = e
          back.type(.delete)
          try same(back.text, before == "" && t == "0." ? "" : before, "delete after \(k) on \(before.debugDescription)")
        }
      }
      return true
    }
  }

  /// Typing a string types its digits and points in order, whatever script the digits are
  /// in, and ignores everything else.
  @Test func typingAStringIsTypingItsKeys() throws {
    let western = Array("0123456789"), arabic = Array("٠١٢٣٤٥٦٧٨٩"), persian = Array("۰۱۲۳۴۵۶۷۸۹")
    let ch = Gen<Character>.element(of: western + arabic + persian + [".", "٫", ",", " ", "x", "½"])
    try forAll(ch.array(max: 14), count: 1000) { chars in
      var keyed = AmountEntry()
      for c in chars {
        if c == "." || c == "٫" {
          keyed.type(.decimal)
        } else if let i = western.firstIndex(of: c) ?? arabic.firstIndex(of: c) ?? persian.firstIndex(of: c) {
          keyed.type(.digit(i))
        }
      }
      try same(AmountEntry(typing: String(chars)).text, keyed.text, "typing \(String(chars).debugDescription)")
      return true
    }
  }
}
