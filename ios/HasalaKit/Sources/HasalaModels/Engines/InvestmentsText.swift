/// The words and small figures the Investments pages show. Integer arithmetic only.
enum InvestmentsText {
  static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
  static let usMarkets: Set<String> = ["NASDAQ", "NYSE", "ARCA", "NYSE ARCA", "AMEX", "BATS", "IEX", "PINK", "US"]
  static let uaeMarkets: Set<String> = ["DFM", "ADX", "NASDAQ DUBAI", "DIFX"]
  static let heldByYou = "Held by you"
  static let pricedByMarket = "Priced by the market"
  static let setByYou = "Set by you"
  static let cash = "Cash"
  static let nothingHeld = "Nothing held now"
  static let lastStatement = "Last statement"

  /// "14 Mar 2025"
  static func date(_ d: LocalDate) -> String { "\(d.dayMonth) \(d.year)" }

  /// "Dec 2025"
  static func month(_ d: LocalDate) -> String { "\(d.yearMonth.shortName) \(d.year)" }

  /// "7 months ago", counting whole 30-day months, and whole years from two years on.
  static func ago(days: Int) -> String {
    if days <= 0 { return "today" }
    if days == 1 { return "yesterday" }
    if days < 30 { return "\(days) days ago" }
    if days < 60 { return "1 month ago" }
    if days < 730 { return "\(days / 30) months ago" }
    return "\(days / 365) years ago"
  }

  /// "9 Oct" this year, "12 Dec 2025" in any other.
  static func shortDate(_ d: LocalDate, today: LocalDate) -> String {
    d.year == today.year ? d.dayMonth : date(d)
  }

  /// When a statement's prices are from: "Friday's close", "today", or the date once the weekday alone
  /// could mean more than one day (a week or more back).
  static func close(_ asOf: LocalDate, today: LocalDate) -> String {
    let days = asOf.days(until: today)
    if days <= 0 { return "today" }
    if days < 7 { return "\(weekdays[asOf.weekday])'s close" }
    return "the close on " + shortDate(asOf, today: today)
  }

  static func freshness(_ asOf: LocalDate?, today: LocalDate) -> String {
    guard let asOf else { return "Values set by you" }
    return "Prices from " + close(asOf, today: today)
  }

  static func capitalised(_ text: String) -> String {
    guard let first = text.first else { return text }
    return first.uppercased() + text.dropFirst()
  }

  /// `|part| × 1000 / whole`, rounded half up to tenths: "20.5%". Nil with nothing to measure against.
  static func percentTenths(_ part: Int64, of whole: Int64) -> String? {
    guard whole > 0 else { return nil }
    let tenths = (Int128(part.magnitude) * 2000 + Int128(whole)) / (Int128(whole) * 2)
    if tenths == 0, part != 0 { return "<0.1%" }
    return MoneyFormat.grouped(UInt64(clamping: tenths / 10)) + "." + String(Int(tenths % 10)) + "%"
  }

  /// "20.5%" as VoiceOver should say it. Anything that is not a percent is said as it is.
  static func spokenPercent(_ text: String) -> String {
    guard text.hasSuffix("%") else { return text }
    let figure = String(text.dropLast())
    return (figure.hasPrefix("<") ? "less than " + figure.dropFirst() : figure) + " percent"
  }

  /// A discount in basis points: 2000 is "20%", 1250 is "12.5%".
  static func percent(basisPoints bp: Int) -> String {
    let whole = bp / 100
    let fraction = bp % 100
    guard fraction != 0 else { return "\(whole)%" }
    return "\(whole)." + FixedPoint.trimmed(FixedPoint.padded(UInt64(fraction.magnitude), to: 2), keeping: 0) + "%"
  }

  /// What `part` is of `whole` as a percent with up to 3 decimals, half up: "0.125%".
  static func finePercent(_ part: Int64, of whole: Int64) -> String? {
    guard part > 0, whole > 0 else { return nil }
    let thousandths = (Int128(part) * 200_000 + Int128(whole)) / (Int128(whole) * 2)
    guard thousandths > 0 else { return "<0.001%" }
    let fraction = FixedPoint.trimmed(FixedPoint.padded(UInt64(clamping: thousandths % 1000), to: 3), keeping: 0)
    return MoneyFormat.grouped(UInt64(clamping: thousandths / 1000)) + (fraction.isEmpty ? "" : "." + fraction) + "%"
  }

  /// Whole percents that add to 100, by largest remainder. A part that is not positive gets nothing.
  static func wholeShares(_ values: [Int64]) -> [Int] {
    let weights = values.map { Int128(max(0, $0)) }
    let total = weights.reduce(Int128(0), +)
    guard total > 0 else { return values.map { _ in 0 } }
    var shares = weights.map { Int($0 * 100 / total) }
    let remainders = weights.map { $0 * 100 % total }
    var left = 100 - shares.reduce(0, +)
    let byRemainder = remainders.indices.sorted {
      remainders[$0] != remainders[$1] ? remainders[$0] > remainders[$1] : $0 < $1
    }
    for i in byRemainder where left > 0 {
      shares[i] += 1
      left -= 1
    }
    return shares
  }

  static func market(_ code: String?) -> String? {
    guard let code = code?.trimmedSpaces.uppercased(), !code.isEmpty else { return nil }
    switch code {
    case "ARCA", "NYSE ARCA": return "NYSE Arca"
    case "NASDAQ DUBAI", "DIFX": return "Nasdaq Dubai"
    default: return code
    }
  }

  static func instrument(_ instrument: HoldingInstrument?) -> String? {
    switch instrument {
    case .safe: "SAFE"
    case .note: "Convertible note"
    case .shares: "Shares"
    case .fund: "Fund"
    case .other, nil: nil
    }
  }

  static func asset(_ asset: String?) -> String? {
    switch asset {
    case "bond": "Bond"
    case "option": "Option"
    case "future": "Future"
    case "crypto": "Crypto"
    default: nil
    }
  }

  /// What one unit of a holding is called: a share, a contract, or a unit.
  static func noun(kind: HoldingKind, asset: String?) -> (one: String, many: String) {
    switch asset {
    case "stock"?, "fund"?: return ("share", "shares")
    case "option"?, "future"?: return ("contract", "contracts")
    case .some: return ("unit", "units")
    case nil: break
    }
    switch kind {
    case .listed, .startup, .privateCompany: return ("share", "shares")
    case .other, .cash: return ("unit", "units")
    }
  }

  /// What a hidden count or price shows.
  static let hiddenFigure = MoneyFormat.hidden(count: 4)

  /// "45 shares", "1 share", "0.3542 shares", "<0.0001 shares": the noun follows the figure as printed.
  /// Hidden, the count is dots: "•••• shares".
  static func units(_ micro: Int64, _ noun: (one: String, many: String), hidden: Bool = false) -> String {
    if hidden { return hiddenFigure + " " + noun.many }
    return FixedPoint.unitsText(micro: micro) + " " + (isOne(micro) ? noun.one : noun.many)
  }

  /// True when the count prints as one, or minus one.
  static func isOne(_ micro: Int64) -> Bool {
    let text = FixedPoint.unitsText(micro: micro)
    return text == "1" || text == FixedPoint.minus + "1"
  }

  /// "USD 168.00": a price always names its currency. Hidden, "USD ••••".
  static func price(_ micro: Int64, _ currency: String, hidden: Bool = false) -> String {
    "\(currency) \(hidden ? hiddenFigure : FixedPoint.priceText(micro: micro))"
  }

  /// An amount in its own currency: bare in the home currency, with the code in any other, and a minus
  /// sign when it is owed.
  static func amount(_ minor: Int64, _ currency: String, lead: String = "", tail: String = "") -> MoneyPhrase {
    let before = lead + (minor < 0 ? FixedPoint.minus : "") + (currency == Money.home ? "" : currency + " ")
    var parts: [MoneyPhrase.Part] = []
    if !before.isEmpty { parts.append(.text(before)) }
    parts.append(.amount(Money(minor: minor, currency: currency), hidden: 4))
    if !tail.isEmpty { parts.append(.text(tail)) }
    return MoneyPhrase(parts)
  }

  /// The title of an entry that came after the holding closed, so it carries no figures of its own.
  static func plainTitle(_ kind: HoldingEventKind) -> String {
    switch kind {
    case .buy: "Bought"
    case .sell: "Sold"
    case .mark: "Checked"
    case .convert: "Converted to shares"
    case .payout: "Paid out"
    case .writeoff: "Written off"
    }
  }

  static func initial(_ name: String) -> String {
    (name.first(where: { $0.isLetter || $0.isNumber }) ?? name.first).map { String($0).uppercased() } ?? "?"
  }

  static func pegNote(_ currency: String, rateMicro: Int64) -> String? {
    guard ExchangeRates.pegs[currency] == rateMicro else { return nil }
    return currency == "USD" ? "The dirham is pegged to the dollar" : "\(currency) is pegged to the dollar"
  }

  static func worthLabel(_ currency: String) -> String {
    currency == "USD" ? "Worth in dollars" : "Worth in \(currency)"
  }

  /// "8 holdings and cash", "1 holding", "cash".
  static func count(_ holdings: Int, cash: Bool) -> String {
    if holdings == 0 { return cash ? "cash" : "no holdings" }
    return "\(MoneyFormat.count(holdings)) holding" + (holdings == 1 ? "" : "s") + (cash ? " and cash" : "")
  }
}
