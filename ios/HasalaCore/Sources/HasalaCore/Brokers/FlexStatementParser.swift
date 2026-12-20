import CoreTime
import Foundation

// Reads an Interactive Brokers Activity Flex report in XML:
//
//   <FlexQueryResponse>
//     <FlexStatements>
//       <FlexStatement accountId fromDate toDate whenGenerated>      one per account and period
//         <AccountInformation currency … />
//         <CashReport> <CashReportCurrency currency endingCash … /> … </CashReport>
//         <OpenPositions> <OpenPosition … /> … </OpenPositions>
//
// The values are attributes. IBKR documents the fields by their screen names only ("Mark
// Price"); the attribute names here are the ones its reports carry.
//
// Forgiving about what it does not need: every other element and attribute is skipped, and so is
// a detail row, a row that is not a currency's, or a section that is not there. Strict about what
// it keeps: a position with a number that cannot be read is an error naming the field, never a
// silent zero. A row the app never writes (a cash row, or a contract marked `isLeftOut`) may have
// no cost basis and a mark below zero; what it does have must still be readable.
//
// A report can hold several statements. Statements for the same day are several accounts, and
// are added up. Statements for different days are one query broken out by day, and only the
// latest day's count: the days before it are earlier states of the same account.
//
// It never reads accountId, acctAlias or any other attribute that names the account or its
// holder, so nothing of that kind can reach a FlexStatement or an error.
//
// A document over 16 MiB, or with one tag over 16 KiB, is refused before it is parsed, which
// bounds both the memory and the time a parse can take.
public enum FlexStatementParser {
  public static func parse(_ data: Data) throws(FlexStatementError) -> FlexStatement {
    guard FlexLimits.fits(data) else { throw .tooLarge }
    let reader = Reader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.delegate = reader
    let finished = parser.parse()
    parser.delegate = nil
    if let failure = reader.failure { throw failure }
    guard finished else { throw .notXML }
    return try reader.statement()
  }
}

private final class Reader: NSObject, XMLParserDelegate {
  typealias Position = FlexStatement.Position
  typealias Cash = FlexStatement.Cash

  // One <FlexStatement>, with its rows as they were read. A row that cannot be read is kept as
  // its error, which is thrown only if the statement turns out to count.
  private struct Section {
    // The statement's last day (toDate); without one, the greatest report date among its rows.
    var day: CivilDate? { lastDay ?? reportDay }
    var lastDay: CivilDate?
    var accountCurrency: String?
    var hasRows = false

    // The greatest report date among its <OpenPosition> rows.
    var reportDay: CivilDate?
    var unreadReportDate = false
    // Rows at the SUMMARY level, or with no level, are the positions; nil is a position of
    // nothing. Rows at any other level (LOT) are the same holdings again in detail: they count
    // only when the report has no summary row at all, so they are kept until one is seen.
    var sawSummary = false
    // Some row says its level. When none does, a summary and its lots cannot be told apart, and
    // an instrument listed twice is refused rather than counted twice.
    var levelGiven = false
    var summaries: [Result<Position?, FlexStatementError>] = []
    var details: [Result<Position?, FlexStatementError>] = []

    // The cash report's balances, one row per currency.
    var cash: [Result<Cash, FlexStatementError>] = []
    // The cash report's total over every currency, in the base currency. It is not a balance of
    // its own: it names the base currency at best, and it is the account's cash only when the
    // report gives no balance by currency at all.
    var baseTotalCurrency: String?
    var baseTotalMinor: Int64?
    // The total is not fully known: a total row states no balance, or one that cannot be read.
    var baseTotalUnread = false
    // A total row states a balance that cannot be read.
    var baseTotalBad = false
  }

  var failure: FlexStatementError?
  private var depth = 0
  private var sections: [Section] = []
  // The depth of the <FlexStatement> being read; nil outside one.
  private var openAt: Int?

  // MARK: XML

  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
    attributes a: [String: String] = [:]
  ) {
    guard failure == nil else { return }
    depth += 1
    if depth == 1 {
      if name != "FlexQueryResponse" { stop(parser, .notAStatement) }
      return
    }
    if name == "FlexStatement" {
      sections.append(Section(lastDay: Self.value(a, "toDate").flatMap(Self.day)))
      openAt = depth
      return
    }
    // A row belongs to the statement it is in. Outside one it is not part of any.
    guard openAt != nil, !sections.isEmpty else { return }
    let last = sections.count - 1
    switch name {
    case "AccountInformation":
      sections[last].accountCurrency = sections[last].accountCurrency ?? Self.value(a, "currency").flatMap(Self.currency)
    case "OpenPosition": Self.positionRow(a, into: &sections[last])
    case "CashReportCurrency": Self.cashRow(a, into: &sections[last])
    default: break
    }
  }

  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    if depth == openAt { openAt = nil }
    depth -= 1
  }

  // A Flex report declares nothing of its own. A document that declares an entity or a default
  // value for an attribute is not one: it is refused at the declaration, before anything is
  // expanded. (An external entity is never fetched: `shouldResolveExternalEntities` is off.)
  func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
    stop(parser, .notXML)
  }

  func parser(
    _ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?
  ) {
    stop(parser, .notXML)
  }

  func parser(
    _ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?, systemID: String?,
    notationName: String?
  ) {
    stop(parser, .notXML)
  }

  func parser(
    _ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String, forElement elementName: String,
    type: String?, defaultValue: String?
  ) {
    stop(parser, .notXML)
  }

  func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {
    stop(parser, .notXML)
  }

  private func stop(_ parser: XMLParser, _ why: FlexStatementError) {
    failure = failure ?? why
    parser.abortParsing()
  }

  // MARK: Rows

  private static func positionRow(_ a: [String: String], into section: inout Section) {
    section.hasRows = true
    if let text = value(a, "reportDate") {
      if let day = day(text) { section.reportDay = max(section.reportDay ?? day, day) } else { section.unreadReportDate = true }
    }
    let level = value(a, "levelOfDetail").map(upper)
    if level != nil { section.levelGiven = true }
    let summary = level == nil || level == "SUMMARY"
    if summary { section.sawSummary = true } else if section.sawSummary { return }
    let read: Result<Position?, FlexStatementError>
    do { read = .success(try position(a)) } catch { read = .failure(error) }
    if summary { section.summaries.append(read) } else { section.details.append(read) }
  }

  private static func cashRow(_ a: [String: String], into section: inout Section) {
    section.hasRows = true
    let token = value(a, "currency")
    let balance = value(a, "endingCash")
    // The total over every currency, in the base currency ("Base Currency Summary").
    if token.map(upper) == "BASE_SUMMARY" || value(a, "levelOfDetail").map(upper) == "BASECURRENCY" {
      section.baseTotalCurrency = section.baseTotalCurrency ?? token.flatMap(currency)
      guard let balance else {
        section.baseTotalUnread = true
        return
      }
      guard let more = FlexDecimal.minor(balance) else {
        section.baseTotalUnread = true
        section.baseTotalBad = true
        return
      }
      let (sum, overflow) = (section.baseTotalMinor ?? 0).addingReportingOverflow(more)
      section.baseTotalMinor = sum
      if overflow {
        section.baseTotalUnread = true
        section.baseTotalBad = true
      }
      return
    }
    // A row with no three-letter currency, or with no ending balance, is cash the report does not
    // state. Missing cash is not an error. A balance that is there and cannot be read is.
    guard let currency = token.flatMap(currency), let balance else { return }
    if let minor = FlexDecimal.minor(balance) {
      section.cash.append(.success(Cash(currency: currency, amountMinor: minor)))
    } else {
      section.cash.append(.failure(.badNumber(.endingCash)))
    }
  }

  // MARK: Result

  func statement() throws(FlexStatementError) -> FlexStatement {
    guard !sections.isEmpty else { throw .notAStatement }
    // The statements that count: those for the latest day that has anything in it. A statement
    // with no rows at all (a day with no business) hides nothing that came before it.
    let filled = sections.filter(\.hasRows)
    let dated = filled.isEmpty ? sections : filled
    let lastDay = dated.compactMap(\.day).max()
    // A statement with no day to go by cannot be shown to be an earlier one, so it counts.
    let counted = dated.filter { $0.day == nil || $0.day == lastDay }

    // The base currency the report states: the first account's. Another account can have another,
    // and then its rates to base say nothing about this one, so its positions carry none.
    let stated = counted.lazy.compactMap(\.accountCurrency).first ?? sections.lazy.compactMap(\.accountCurrency).first
    var rows: [Position] = []
    for section in counted {
      let otherBase = section.accountCurrency.map { $0 != stated } ?? false
      // One account lists an instrument once. With no level on any row, a second row for it is
      // a lot of the same holding, or the summary of its lots: which one cannot be told (two
      // equal lots look like a summary and its one lot), so the statement is refused.
      var seen: Set<String> = []
      for row in section.sawSummary ? section.summaries : section.details {
        guard var position = try row.get() else { continue }
        if !section.levelGiven, !seen.insert(Self.id(position)).inserted { throw .missingField(.levelOfDetail) }
        if otherBase { position.baseRateMicro = nil }
        rows.append(position)
      }
    }
    let positions = try Self.merged(rows)

    var cash = Sums()
    for section in counted {
      for row in section.cash { try cash.add(try row.get()) }
    }
    let base = stated ?? Self.inferredBase(counted, positions, cash.balances)
    // A cash report with a total and no balance by currency: the total is all it says of the
    // account's cash, and it is in that account's base currency. Leaving it out, as a total is
    // otherwise, would lose the cash.
    for section in counted where section.cash.isEmpty {
      if section.baseTotalBad { throw .badNumber(.endingCash) }
      guard let total = section.baseTotalMinor else { continue }
      try cash.add(Cash(currency: section.accountCurrency ?? section.baseTotalCurrency ?? base, amountMinor: total))
    }

    guard let asOf = counted.compactMap(\.reportDay).max() ?? counted.compactMap(\.lastDay).max() else {
      throw .badDate(counted.contains { $0.unreadReportDate } ? .reportDate : .toDate)
    }
    return FlexStatement(asOf: asOf, base: base, positions: positions, cash: cash.balances)
  }

  // Balances added up by currency, in the order the currencies first came.
  private struct Sums {
    private var order: [String] = []
    private var sums: [String: Int64] = [:]

    mutating func add(_ balance: Cash) throws(FlexStatementError) {
      guard let held = sums[balance.currency] else {
        order.append(balance.currency)
        sums[balance.currency] = balance.amountMinor
        return
      }
      let (sum, overflow) = held.addingReportingOverflow(balance.amountMinor)
      if overflow { throw .badNumber(.endingCash) }
      sums[balance.currency] = sum
    }

    // A balance of nothing is left out.
    var balances: [Cash] {
      order.compactMap { currency in
        guard let amount = sums[currency], amount != 0 else { return nil }
        return Cash(currency: currency, amountMinor: amount)
      }
    }
  }

  // The base currency when no account information states it: what the report gives away. The
  // cash report's base total names no currency, but the only cash balance is in the base currency
  // when it equals that total, and so is a position whose rate to base is exactly 1. With nothing
  // to go on it is USD, IBKR's default.
  private static func inferredBase(_ counted: [Section], _ positions: [Position], _ cash: [Cash]) -> String {
    for section in counted { if let named = section.baseTotalCurrency { return named } }
    var total: Int64?
    var unread = false
    for section in counted {
      unread = unread || section.baseTotalUnread
      guard let more = section.baseTotalMinor else { continue }
      let (sum, overflow) = (total ?? 0).addingReportingOverflow(more)
      total = sum
      unread = unread || overflow
    }
    if cash.count == 1, !unread, total == cash[0].amountMinor { return cash[0].currency }
    if let atPar = positions.first(where: { $0.baseRateMicro == 1_000_000 }) { return atPar.currency }
    return "USD"
  }

  // One position per key. The same instrument comes more than once when a report covers several
  // accounts, and when it gives lots without a summary: units and cost are added up, and the
  // price is the one that keeps the worth of the whole.
  //
  // One instrument has one currency. The same key in two currencies is two instruments that share
  // a symbol, which only a report without contract ids can show: they are kept apart, and each
  // key then ends in its currency so that a key still stands for one position.
  private static func merged(_ rows: [Position]) throws(FlexStatementError) -> [Position] {
    struct Sum {
      var first: Position
      var units: Int128
      var cost: Int128
      var worth: Int128
      var onePrice = true
    }
    var order: [String] = []
    var sums: [String: Sum] = [:]
    for p in rows {
      // Two Int64 values multiply within Int128. Units and cost are Int64 values too, and a
      // report holds far fewer than 2^64 rows, so their sums cannot overflow; the worth's can.
      let worth = Int128(p.unitsMicro) * Int128(p.priceMicro)
      let id = Self.id(p)
      guard var sum = sums[id] else {
        order.append(id)
        sums[id] = Sum(first: p, units: Int128(p.unitsMicro), cost: Int128(p.costMinor), worth: worth)
        continue
      }
      sum.units += Int128(p.unitsMicro)
      sum.cost += Int128(p.costMinor)
      let (total, over) = sum.worth.addingReportingOverflow(worth)
      guard !over else { throw .badNumber(.position) }
      sum.worth = total
      sum.onePrice = sum.onePrice && p.priceMicro == sum.first.priceMicro
      sums[id] = sum
    }
    var out: [Position] = []
    for id in order {
      guard let sum = sums[id], sum.units != 0 else { continue }
      guard let units = Int64(exactly: sum.units) else { throw .badNumber(.position) }
      guard let cost = Int64(exactly: sum.cost) else { throw .badNumber(.costBasisMoney) }
      var position = sum.first
      position.unitsMicro = units
      position.costMinor = cost
      if !sum.onePrice, sum.worth == 0 || (sum.worth < 0) == (sum.units < 0) {
        guard let price = Int64(exactly: FlexDecimal.dividedHalfUp(abs(sum.worth), by: abs(sum.units))) else {
          throw .badNumber(.markPrice)
        }
        position.priceMicro = price
      }
      out.append(position)
    }
    var uses: [String: Int] = [:]
    for position in out { uses[position.key, default: 0] += 1 }
    return out.map { position in
      guard uses[position.key, default: 0] > 1 else { return position }
      var apart = position
      apart.key = "\(position.key).\(position.currency)"
      return apart
    }
  }

  // A currency is three letters, so this names one key in one currency and nothing else.
  private static func id(_ p: Position) -> String { "\(p.currency) \(p.key)" }

  // nil for a position of nothing, which is left out.
  private static func position(_ a: [String: String]) throws(FlexStatementError) -> Position? {
    guard let held = value(a, "position") else { throw .missingField(.position) }
    guard let units = FlexDecimal.micro(held) else { throw .badNumber(.position) }
    if units == 0 { return nil }
    guard let symbol = value(a, "symbol") else { throw .missingField(.symbol) }
    guard let code = value(a, "currency") else { throw .missingField(.currency) }
    guard let currency = currency(code) else { throw .badCurrency(.currency) }
    let category = value(a, "assetCategory")
    let cash = isCash(category: category)
    let leftOut = isLeftOut(category: category)
    // A row that is never written needs no cost, and its price may be below zero.
    let lenient = cash || leftOut
    let cost: Int64
    if let basis = value(a, "costBasisMoney") {
      guard let read = FlexDecimal.minor(basis) else { throw .badNumber(.costBasisMoney) }
      cost = read
    } else {
      guard lenient else { throw .missingField(.costBasisMoney) }
      cost = 0
    }
    let asset = asset(category: category, sub: value(a, "subCategory"))
    let price = try unitPrice(a, units: units, asset: asset, lenient: lenient)
    let market = value(a, "listingExchange")
    // The rate is an extra the app can do without, so one that cannot be read is simply absent.
    let rate = value(a, "fxRateToBase").flatMap(FlexDecimal.micro).flatMap { $0 > 0 ? $0 : nil }
    return Position(
      key: value(a, "conid") ?? market.map { "\(symbol).\($0)" } ?? symbol, symbol: symbol,
      name: value(a, "description") ?? symbol, market: market, asset: asset, currency: currency, unitsMicro: units,
      priceMicro: price, costMinor: cost, baseRateMicro: rate, isCash: cash, isLeftOut: leftOut)
  }

  // IBKR files a currency balance and a currency pair under CASH. FX and FOREX are other
  // spellings of the same class, let through in case a report uses one.
  private static func isCash(category: String?) -> Bool {
    switch category.map(upper) ?? "" {
    case "CASH", "FX", "FOREX": true
    default: false
    }
  }

  // Contracts whose gains and losses settle into cash as they happen: futures, CFDs on shares
  // and on currencies, and futures-style options. What units × price gives is their notional.
  private static func isLeftOut(category: String?) -> Bool {
    switch category.map(upper) ?? "" {
    case "FUT", "CFD", "FXCFD", "FSOPT", "FSFOP": true
    default: false
    }
  }

  // One hundredth of the currency, and one, at twelve decimal places.
  private static let oneMinor: Int128 = 10_000_000_000
  private static let one: Int128 = 1_000_000_000_000

  // What one unit is worth, in millionths of the position's currency.
  //
  // The quoted price is the mark price times the contract multiplier (100 for most options, 1 for
  // a share); a bond's mark is a percentage of its face value. When the report also gives the
  // position's value and the quoted price does not explain it to the cent, the value wins and the
  // price is value / units, so that units × price is the broker's own figure as near as a price
  // in millionths allows: within units × 0.0000005 of it, which for a large count of cheap units
  // can be more than a cent.
  //
  // `lenient` is for a row that is never written: a mark below zero is then a price of 0.
  private static func unitPrice(_ a: [String: String], units: Int64, asset: FlexStatement.Asset, lenient: Bool)
    throws(FlexStatementError) -> Int64
  {
    var price: Int64?
    if let text = value(a, "markPrice") {
      guard let mark = FlexDecimal.wide(text, scale: 12, maxDigits: 24), mark >= 0 || lenient else {
        throw .badNumber(.markPrice)
      }
      var multiplier: Int128 = 1_000_000
      if let text = value(a, "multiplier") {
        guard let m = FlexDecimal.wide(text, scale: 6, maxDigits: 12), m > 0 else { throw .badNumber(.multiplier) }
        multiplier = m
      }
      let perUnit = asset == .bond ? one * 100 : one
      guard let quoted = Int64(exactly: FlexDecimal.dividedHalfUp(max(mark, 0) * multiplier, by: perUnit)) else {
        throw .badNumber(.markPrice)
      }
      price = quoted
    }
    if let text = value(a, "positionValue") {
      guard let worth = FlexDecimal.wide(text, scale: 12, maxDigits: 30) else { throw .badNumber(.positionValue) }
      let explained = price.map { abs(Int128(units) * Int128($0) - worth) <= oneMinor } ?? false
      if !explained, worth == 0 || (worth < 0) == (units < 0) {
        guard let implied = Int64(exactly: FlexDecimal.dividedHalfUp(abs(worth), by: abs(Int128(units)))) else {
          throw .badNumber(.positionValue)
        }
        price = implied
      }
    }
    guard let price else { throw .missingField(.markPrice) }
    return price
  }

  // IBKR's asset classes, as the kinds a statement carries. An exchange-traded fund is listed as
  // a stock with the sub-category ETF. Anything not known is `other`.
  private static func asset(category: String?, sub: String?) -> FlexStatement.Asset {
    switch category.map(upper) ?? "" {
    case "STK": sub.map(upper) == "ETF" ? .fund : .stock
    case "FUND": .fund
    case "BOND", "BILL": .bond
    case "OPT", "FOP", "FSOPT", "FSFOP": .option
    case "FUT": .future
    case "CRYPTO": .crypto
    default: .other
    }
  }

  // MARK: Values

  // An attribute's value; nil when it is absent or blank. IBKR writes a blank as " ", "", "-",
  // "--" or "N/A".
  private static func value(_ a: [String: String], _ name: String) -> String? {
    guard let raw = a[name] else { return nil }
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty || text == "-" || text == "--" || text == "N/A" ? nil : text
  }

  // A three-letter currency code, in capitals.
  private static func currency(_ text: String) -> String? {
    let u = Array(text.utf8)
    guard u.count == 3, u.allSatisfy({ ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) }) else { return nil }
    return upper(text)
  }

  // A day as yyyyMMdd (IBKR's default) or yyyy-MM-dd. The other formats a Flex query offers put
  // the day and the month in an order that cannot be told apart, so they are not read.
  private static func day(_ text: String) -> CivilDate? {
    let u = Array(text.utf8)
    if u.count == 8, u.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) {
      return CivilDate(wire: String(decoding: u[0..<4] + [0x2d] + u[4..<6] + [0x2d] + u[6..<8], as: UTF8.self))
    }
    return CivilDate(wire: text)
  }

  private static func upper(_ text: String) -> String {
    String(decoding: text.utf8.map { $0 >= 0x61 && $0 <= 0x7a ? $0 - 0x20 : $0 }, as: UTF8.self)
  }
}
