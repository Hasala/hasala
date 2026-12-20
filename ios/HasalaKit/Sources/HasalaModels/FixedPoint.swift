/// Exact fixed-point arithmetic for units and prices. A micro is a millionth: `unitsMicro` counts millionths
/// of one unit, `priceMicro` millionths of one major currency unit. Money stays in minor units (hundredths).
/// Nothing here goes through floating point.
public enum FixedPoint {
  public static let microPerOne: Int64 = 1_000_000

  static let minus = "\u{2212}"

  /// Millionths from typed text, with up to 6 decimals. Grouping marks are skipped; a seventh decimal, a
  /// sign or any other character is refused.
  public static func micro(from text: String, decimalSeparator: String = ".") -> Int64? {
    parse(text, places: 6, decimalSeparator: decimalSeparator)
  }

  /// Minor units from typed text. `MoneyFormat.parseMinor` already covers it, so this is that parser.
  public static func minor(from text: String, decimalSeparator: String = ".") -> Int64? {
    MoneyFormat.parseMinor(text, decimalSeparator: decimalSeparator)
  }

  /// What a count or a price too small for four decimals shows, so it never reads as nothing.
  public static let dust = "<0.0001"

  /// "1,200", "0.3542": grouped, at most 4 decimals (half up), trailing zeros trimmed. Under 0.00005 but not
  /// zero, "<0.0001".
  public static func unitsText(micro: Int64) -> String {
    let scaled = (micro.magnitude + 50) / 100
    if scaled == 0, micro != 0 { return dust }
    var out = MoneyFormat.grouped(scaled / 10_000)
    let fraction = scaled % 10_000
    if fraction > 0 { out += "." + trimmed(padded(fraction, to: 4), keeping: 0) }
    return (micro < 0 && scaled > 0 ? minus : "") + out
  }

  /// "168.00", "0.3542": 2 decimals (half up), and up to 4 when the price is under 1. Under 0.00005 but not
  /// zero, "<0.0001".
  public static func priceText(micro: Int64) -> String {
    let magnitude = micro.magnitude
    if magnitude < UInt64(microPerOne) {
      let scaled = (magnitude + 50) / 100
      if scaled == 0, micro != 0 { return dust }
      if scaled < 10_000 {
        return (micro < 0 && scaled > 0 ? minus : "") + "0." + trimmed(padded(scaled, to: 4), keeping: 2)
      }
    }
    let cents = (magnitude + 5_000) / 10_000
    return (micro < 0 && cents > 0 ? minus : "") + MoneyFormat.grouped(cents / 100) + "." + padded(cents % 100, to: 2)
  }

  /// A plain figure for a text field: "1200", "13.45", "0.3542". Exact, ungrouped, trailing zeros trimmed.
  public static func draft(micro: Int64) -> String {
    let magnitude = micro.magnitude
    let per = UInt64(microPerOne)
    var out = String(magnitude / per)
    let fraction = magnitude % per
    if fraction > 0 { out += "." + trimmed(padded(fraction, to: 6), keeping: 0) }
    return (micro < 0 ? "-" : "") + out
  }

  /// Worth in minor units: `unitsMicro × priceMicro / 10^10`, rounded half up (away from zero for a short
  /// position), in 128 bits.
  public static func worthMinor(unitsMicro: Int64, priceMicro: Int64) -> Int64 {
    let product = Int128(unitsMicro) * Int128(priceMicro)
    let rounded = (Int128(product.magnitude) + 5_000_000_000) / 10_000_000_000
    return Int64(clamping: product < 0 ? -rounded : rounded)
  }

  /// The price of one unit when `unitsMicro` cost `amountMinor`: `amountMinor × 10^10 / unitsMicro`, half up.
  /// Nil with no units.
  public static func priceMicro(amountMinor: Int64, unitsMicro: Int64) -> Int64? {
    guard unitsMicro != 0 else { return nil }
    let units = Int128(unitsMicro.magnitude)
    let rounded = (Int128(amountMinor.magnitude) * 20_000_000_000 + units) / (units * 2)
    return Int64(clamping: (amountMinor < 0) != (unitsMicro < 0) ? -rounded : rounded)
  }

  static func parse(_ draft: String, places: Int, decimalSeparator: String) -> Int64? {
    let chars = Array(draft)
    var decimalComma: Int?
    if decimalSeparator == ",", !chars.contains(where: MoneyFormat.isPoint), let last = chars.lastIndex(of: ",") {
      let after = chars[(last + 1)...].filter { !MoneyFormat.isGrouping($0) }
      if after.count <= places { decimalComma = last }
    }
    var whole: Int64 = 0
    var fraction: Int64 = 0
    var decimals = -1
    var digits = 0
    for (i, ch) in chars.enumerated() {
      if MoneyFormat.isPoint(ch) || i == decimalComma {
        guard decimals < 0 else { return nil }
        decimals = 0
        continue
      }
      if MoneyFormat.isGrouping(ch) { continue }
      guard let d = MoneyFormat.typedDigit(ch) else { return nil }
      digits += 1
      if decimals >= 0 {
        decimals += 1
        guard decimals <= places else { return nil }
        fraction = fraction * 10 + Int64(d)
      } else {
        guard whole < 100_000_000_000 else { return nil }
        whole = whole * 10 + Int64(d)
      }
    }
    guard digits > 0 else { return nil }
    var scale: Int64 = 1
    for _ in 0..<places { scale *= 10 }
    for _ in max(decimals, 0)..<places { fraction *= 10 }
    return whole * scale + fraction
  }

  static func padded(_ value: UInt64, to width: Int) -> String {
    let digits = String(value)
    return String(repeating: "0", count: max(0, width - digits.count)) + digits
  }

  static func trimmed(_ fraction: String, keeping least: Int) -> String {
    var out = fraction
    while out.count > least, out.hasSuffix("0") { out.removeLast() }
    return out
  }
}
