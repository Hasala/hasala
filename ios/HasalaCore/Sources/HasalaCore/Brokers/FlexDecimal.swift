// Decimal text from a broker statement, read digit by digit into a fixed-point integer.
//
// A statement's money, units and prices must come out exact, so nothing here goes through
// floating point: the digits are counted and moved, never converted to a binary fraction.
public enum FlexDecimal {
  /// Units and prices are kept in millionths.
  public static let microScale = 6
  /// Money is kept in hundredths of the currency, whichever currency it is.
  public static let minorScale = 2

  /// `text` as a whole number of 10^-scale: "168.5" at scale 6 is 168_500_000 and "51.730897778"
  /// at scale 2 is 5173.
  ///
  /// Reads an optional sign, digits with an optional fraction ("1234", "-0.5", ".5"), thousands
  /// grouped by commas the way IBKR may write them ("1,234.56") and an optional power of ten
  /// ("1.2E-7"). White space around the number is ignored. When the text has more digits than the
  /// scale holds, the result is rounded half up, a half going away from zero ("-1.005" at scale 2
  /// is -101).
  ///
  /// Anything else is nil, never a guess: blank text, words, two points, a comma out of place, a
  /// number that does not fit in Int64, a scale outside 0...18.
  public static func parse(_ text: String, scale: Int) -> Int64? {
    guard (0...18).contains(scale), let wide = Number(text)?.scaled(by: scale, maxDigits: 19) else { return nil }
    return Int64(exactly: wide)
  }

  /// Millionths: units and prices.
  public static func micro(_ text: String) -> Int64? { parse(text, scale: microScale) }

  /// Hundredths: money.
  public static func minor(_ text: String) -> Int64? { parse(text, scale: minorScale) }

  /// As `parse`, for sums that need more room than Int64 before they are brought back to scale.
  /// nil when the result would need more than `maxDigits` digits (at most 36).
  static func wide(_ text: String, scale: Int, maxDigits: Int) -> Int128? {
    Number(text)?.scaled(by: scale, maxDigits: maxDigits)
  }

  /// `numerator / denominator` rounded half up, for a numerator of 0 or more and a denominator above 0.
  /// Nothing is doubled, so it cannot overflow, up to `Int128.max` over 1.
  static func dividedHalfUp(_ numerator: Int128, by denominator: Int128) -> Int128 {
    let (q, r) = numerator.quotientAndRemainder(dividingBy: denominator)
    return r >= denominator - r ? q + 1 : q
  }

  // A decimal number as its digits: `digits` has no leading zero and is empty for zero, and
  // `point` of them stand before the decimal point (`point` may be below 0 or beyond the end).
  struct Number: Equatable {
    var negative: Bool
    var digits: [UInt8]
    var point: Int

    init?(_ text: String) {
      var u = Array(text.utf8)[...]
      while let c = u.first, Self.isSpace(c) { u.removeFirst() }
      while let c = u.last, Self.isSpace(c) { u.removeLast() }
      guard !u.isEmpty, u.count <= 80 else { return nil }

      var negative = false
      if u.first == 0x2d || u.first == 0x2b {
        negative = u.first == 0x2d
        u.removeFirst()
      }

      // The whole part. Commas may group it in threes: one to three digits, not starting with 0,
      // then exactly three after each comma. "1234,56" is not grouping, so it is refused.
      var whole: [UInt8] = []
      var sinceComma = 0
      var commas = 0
      while let c = u.first, Self.isDigit(c) || c == 0x2c {
        if c == 0x2c {
          let wellPlaced = commas == 0 ? (1...3).contains(sinceComma) && whole.first != 0 : sinceComma == 3
          guard wellPlaced else { return nil }
          commas += 1
          sinceComma = 0
        } else {
          whole.append(c - 0x30)
          sinceComma += 1
        }
        u.removeFirst()
      }
      guard commas == 0 || sinceComma == 3 else { return nil }

      var fraction: [UInt8] = []
      if u.first == 0x2e {
        u.removeFirst()
        while let c = u.first, Self.isDigit(c) {
          fraction.append(c - 0x30)
          u.removeFirst()
        }
      }
      guard !whole.isEmpty || !fraction.isEmpty else { return nil }

      var exponent = 0
      if u.first == 0x45 || u.first == 0x65 {
        u.removeFirst()
        var down = false
        if u.first == 0x2d || u.first == 0x2b {
          down = u.first == 0x2d
          u.removeFirst()
        }
        var count = 0
        while let c = u.first, Self.isDigit(c) {
          exponent = exponent * 10 + Int(c - 0x30)
          count += 1
          u.removeFirst()
        }
        guard (1...3).contains(count) else { return nil }
        if down { exponent = -exponent }
      }
      guard u.isEmpty else { return nil }

      var digits = whole + fraction
      var point = whole.count + exponent
      let zeros = digits.prefix { $0 == 0 }.count
      digits.removeFirst(zeros)
      point -= zeros
      self.negative = negative && !digits.isEmpty
      self.digits = digits
      self.point = digits.isEmpty ? 0 : point
    }

    /// The number times 10^scale, rounded half up to a whole number; nil when that needs more
    /// than `maxDigits` digits.
    func scaled(by scale: Int, maxDigits: Int) -> Int128? {
      precondition(scale >= 0 && maxDigits <= 36)
      if digits.isEmpty { return 0 }
      let keep = point + scale
      if keep < 0 { return 0 }
      guard keep <= maxDigits else { return nil }
      var value: Int128 = 0
      for i in 0..<keep { value = value * 10 + Int128(i < digits.count ? digits[i] : 0) }
      // Half up needs only the first digit that is dropped.
      if keep < digits.count, digits[keep] >= 5 { value += 1 }
      return negative ? -value : value
    }

    static func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }
    static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d }
  }
}
