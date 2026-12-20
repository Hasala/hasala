import CoreTime
import Foundation
import Testing

@testable import CoreBrokers

// Every statement here is invented: the account id, the names, the positions and the amounts.

private typealias Position = FlexStatement.Position
private typealias Cash = FlexStatement.Cash
private typealias Field = FlexStatementError.Field

private func day(_ wire: String) -> CivilDate { CivilDate(wire: wire)! }

private func escaped(_ s: String) -> String {
  s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    .replacingOccurrences(of: "\"", with: "&quot;")
}

private func element(_ name: String, _ attributes: [(String, String)]) -> String {
  "<\(name) " + attributes.map { "\($0.0)=\"\(escaped($0.1))\"" }.joined(separator: " ") + " />"
}

// An <OpenPosition> row for 45 shares at 168.00, with the attributes a real report carries.
// `changes` sets an attribute, adds one, or with nil takes one away.
private func position(_ changes: [String: String?] = [:]) -> String {
  var attributes: [(String, String)] = [
    ("accountId", "U0000000"), ("acctAlias", "Sample alias"), ("model", " "), ("currency", "USD"), ("fxRateToBase", "1"),
    ("assetCategory", "STK"), ("subCategory", "COMMON"), ("symbol", "NVDA"), ("description", "NVIDIA CORP"),
    ("conid", "700001"), ("securityID", " "), ("securityIDType", " "), ("cusip", " "), ("isin", " "),
    ("listingExchange", "NASDAQ"), ("underlyingConid", " "), ("underlyingSymbol", " "), ("issuer", " "), ("multiplier", "1"),
    ("strike", " "), ("expiry", " "), ("putCall", " "), ("principalAdjustFactor", " "), ("reportDate", "20261009"),
    ("position", "45"), ("markPrice", "168"), ("positionValue", "7560"), ("openPrice", "121"), ("costBasisPrice", "121"),
    ("costBasisMoney", "5445"), ("percentOfNAV", "27.11"), ("fifoPnlUnrealized", "2115"), ("side", "Long"),
    ("levelOfDetail", "SUMMARY"), ("openDateTime", " "), ("holdingPeriodDateTime", " "), ("code", " "),
    ("originatingOrderID", " "), ("originatingTransactionID", " "), ("accruedInt", " "),
  ]
  for (name, value) in changes {
    attributes.removeAll { $0.0 == name }
    if let value { attributes.append((name, value)) }
  }
  return element("OpenPosition", attributes)
}

private func cashRow(_ currency: String, _ endingCash: String?, level: String? = "Currency") -> String {
  var attributes = [("accountId", "U0000000"), ("acctAlias", "Sample alias"), ("model", " "), ("currency", currency)]
  if let level { attributes.append(("levelOfDetail", level)) }
  attributes += [("fromDate", "20261009"), ("toDate", "20261009"), ("startingCash", "12.5")]
  if let endingCash { attributes += [("endingCash", endingCash), ("endingSettledCash", endingCash)] }
  return element("CashReportCurrency", attributes)
}

private func account(
  positions: [String] = [], cash: [String]? = nil, information: String? = nil, toDate: String? = "20261009"
) -> String {
  var attributes = [("accountId", "U0000000"), ("fromDate", "20261009")]
  if let toDate { attributes.append(("toDate", toDate)) }
  attributes += [("period", "LastBusinessDay"), ("whenGenerated", "20261010;034512")]
  var out = "<FlexStatement " + attributes.map { "\($0.0)=\"\($0.1)\"" }.joined(separator: " ") + ">\n"
  if let information { out += information + "\n" }
  if let cash { out += "<CashReport>\n" + cash.joined(separator: "\n") + "\n</CashReport>\n" }
  out += "<OpenPositions>\n" + positions.joined(separator: "\n") + "\n</OpenPositions>\n"
  return out + "</FlexStatement>"
}

private func wrap(_ accounts: [String]) -> Data {
  Data(
    ("<FlexQueryResponse queryName=\"Hasala\" type=\"AF\"><FlexStatements count=\"\(accounts.count)\">"
      + accounts.joined() + "</FlexStatements></FlexQueryResponse>").utf8)
}

private func failure(_ data: Data) -> FlexStatementError? {
  do {
    _ = try FlexStatementParser.parse(data)
    return nil
  } catch {
    return error
  }
}

private func failure(_ accounts: String...) -> FlexStatementError? { failure(wrap(accounts)) }

// One account: a stock with its two lots, another stock, a fund listed as an ETF, a fund with no
// level of detail, a short option, a cash report in several currencies, and sections the app does
// not read.
private let fullReport = Data(
  """
  <?xml version="1.0" encoding="UTF-8"?>
  <!-- An invented statement. -->
  <FlexQueryResponse queryName="Hasala" type="AF">
  <FlexStatements count="1">
  <FlexStatement accountId="U0000000" fromDate="20261009" toDate="20261009" period="LastBusinessDay" whenGenerated="20261010;034512">
  <AccountInformation accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" name="Maya Example" accountType="Individual" customerType="Individual" accountCapabilities="Cash" primaryEmail="maya@example.test" street="1 Example Street" city="Dubai" country="United Arab Emirates" ibEntity="IB-UK" />
  <CashReport>
  <CashReportCurrency accountId="U0000000" acctAlias="Sample alias" model=" " currency="BASE_SUMMARY" levelOfDetail="BaseCurrency" fromDate="20261009" toDate="20261009" startingCash="1500.123456789" endingCash="1045.887321" endingSettledCash="1045.887321" />
  <CashReportCurrency accountId="U0000000" acctAlias="Sample alias" model=" " currency="AED" levelOfDetail="Currency" fromDate="20261009" toDate="20261009" startingCash="1086.64" endingCash="1086.64" endingSettledCash="1086.64" />
  <CashReportCurrency accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" levelOfDetail="Currency" fromDate="20261009" toDate="20261009" startingCash="900" endingCash="1000.004999" endingSettledCash="1000.004999" />
  <CashReportCurrency accountId="U0000000" acctAlias="Sample alias" model=" " currency="EUR" levelOfDetail="Currency" fromDate="20261009" toDate="20261009" startingCash="0" endingCash="-250.005" endingSettledCash="-250.005" />
  <CashReportCurrency accountId="U0000000" acctAlias="Sample alias" model=" " currency="GBP" levelOfDetail="Currency" fromDate="20261009" toDate="20261009" startingCash="4" endingCash="0" endingSettledCash="0" />
  <CashReportCurrency accountId="U0000000" acctAlias="Sample alias" model=" " currency="CHF" levelOfDetail="Currency" fromDate="20261009" toDate="20261009" startingCash=" " endingCash=" " endingSettledCash=" " />
  </CashReport>
  <OpenPositions>
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="STK" subCategory="COMMON" symbol="NVDA" description="NVIDIA CORP" conid="700001" securityID=" " securityIDType=" " cusip=" " isin=" " listingExchange="NASDAQ" underlyingConid=" " underlyingSymbol=" " issuer=" " multiplier="1" strike=" " expiry=" " putCall=" " principalAdjustFactor=" " reportDate="20261009" position="45" markPrice="168" positionValue="7560" openPrice="121" costBasisPrice="121" costBasisMoney="5445" percentOfNAV="27.11" fifoPnlUnrealized="2115" side="Long" levelOfDetail="SUMMARY" openDateTime=" " holdingPeriodDateTime=" " code=" " originatingOrderID=" " originatingTransactionID=" " accruedInt=" " />
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="STK" subCategory="COMMON" symbol="NVDA" description="NVIDIA CORP" conid="700001" listingExchange="NASDAQ" multiplier="1" reportDate="20261009" position="20" markPrice="168" positionValue="3360" openPrice="120" costBasisPrice="120" costBasisMoney="2400" side="Long" levelOfDetail="LOT" openDateTime="20250114;101500" holdingPeriodDateTime=" " code=" " originatingOrderID="900000001" originatingTransactionID="900000002" accruedInt=" " />
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="STK" subCategory="COMMON" symbol="NVDA" description="NVIDIA CORP" conid="700001" listingExchange="NASDAQ" multiplier="1" reportDate="20261009" position="25" markPrice="168" positionValue="4200" openPrice="121.8" costBasisPrice="121.8" costBasisMoney="3045" side="Long" levelOfDetail="LOT" openDateTime="20250603;143000" holdingPeriodDateTime=" " code=" " originatingOrderID="900000003" originatingTransactionID="900000004" accruedInt=" " />
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="STK" subCategory="COMMON" symbol="AAPL" description="APPLE INC" conid="700002" listingExchange="NASDAQ" multiplier="1" reportDate="20261009" position="30" markPrice="246" positionValue="7380" costBasisPrice="195" costBasisMoney="5850" side="Long" levelOfDetail="SUMMARY" />
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="STK" subCategory="ETF" symbol="VOO" description="VANGUARD S&amp;P 500 ETF" conid="700003" listingExchange="ARCA" multiplier="1" reportDate="20261009" position="9" markPrice="604" positionValue="5436" costBasisPrice="548" costBasisMoney="4932" side="Long" levelOfDetail="SUMMARY" />
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="FUND" symbol="EXMF" description="EXAMPLE MONEY FUND" conid="700004" listingExchange=" " multiplier="1" reportDate="20261009" position="1250.375" markPrice="10.0412" positionValue="12555.2655" costBasisPrice="9.997" costBasisMoney="12500.00" side="Long" />
  <OpenPosition accountId="U0000000" acctAlias="Sample alias" model=" " currency="USD" fxRateToBase="1" assetCategory="OPT" symbol="EXM   270115C00100000" description="EXM 15JAN27 100 C" conid="700005" listingExchange="CBOE" underlyingConid="700009" underlyingSymbol="EXM" multiplier="100" strike="100" expiry="20270115" putCall="C" reportDate="20261009" position="-2" markPrice="1.7412" positionValue="-348.24" openPrice="2.5" costBasisPrice="2.50525" costBasisMoney="-501.05" side="Short" levelOfDetail="SUMMARY" />
  </OpenPositions>
  <Trades>
  <Trade accountId="U0000000" currency="USD" symbol="NVDA" conid="700001" quantity="not a number" tradePrice="?" levelOfDetail="EXECUTION" />
  </Trades>
  <SomethingNew added="later"><Nested deeper="still">with text</Nested></SomethingNew>
  </FlexStatement>
  </FlexStatements>
  </FlexQueryResponse>
  """.utf8)

@Suite("FlexStatementParser")
struct FlexStatementParserTests {
  @Test("a statement with stock, fund and option rows, a cash report and sections the app does not read")
  func full() throws {
    let s = try FlexStatementParser.parse(fullReport)
    #expect(s.asOf == day("2026-10-09"))
    #expect(s.base == "USD")
    #expect(
      s.positions == [
        Position(
          key: "700001", symbol: "NVDA", name: "NVIDIA CORP", market: "NASDAQ", asset: .stock, currency: "USD",
          unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 544_500, baseRateMicro: 1_000_000),
        Position(
          key: "700002", symbol: "AAPL", name: "APPLE INC", market: "NASDAQ", asset: .stock, currency: "USD",
          unitsMicro: 30_000_000, priceMicro: 246_000_000, costMinor: 585_000, baseRateMicro: 1_000_000),
        Position(
          key: "700003", symbol: "VOO", name: "VANGUARD S&P 500 ETF", market: "ARCA", asset: .fund, currency: "USD",
          unitsMicro: 9_000_000, priceMicro: 604_000_000, costMinor: 493_200, baseRateMicro: 1_000_000),
        Position(
          key: "700004", symbol: "EXMF", name: "EXAMPLE MONEY FUND", market: nil, asset: .fund, currency: "USD",
          unitsMicro: 1_250_375_000, priceMicro: 10_041_200, costMinor: 1_250_000, baseRateMicro: 1_000_000),
        Position(
          key: "700005", symbol: "EXM   270115C00100000", name: "EXM 15JAN27 100 C", market: "CBOE", asset: .option,
          currency: "USD", unitsMicro: -2_000_000, priceMicro: 174_120_000, costMinor: -50_105, baseRateMicro: 1_000_000),
      ])
    #expect(
      s.cash == [
        Cash(currency: "AED", amountMinor: 108_664), Cash(currency: "USD", amountMinor: 100_000),
        Cash(currency: "EUR", amountMinor: -25_001),
      ])
  }

  @Test("units × price is the broker's own value of each position, to the cent")
  func worth() throws {
    let s = try FlexStatementParser.parse(fullReport)
    // units_micro × price_micro / 10^10, half up: the sum the app does.
    let minor = s.positions.map { p -> Int128 in
      let product = Int128(p.unitsMicro) * Int128(p.priceMicro)
      return product < 0 ? -((-product + 5_000_000_000) / 10_000_000_000) : (product + 5_000_000_000) / 10_000_000_000
    }
    #expect(minor == [756_000, 738_000, 543_600, 1_255_527, -34_824])
  }

  @Test("nothing that names the account or its holder is kept")
  func noAccountIdentifier() throws {
    let s = try FlexStatementParser.parse(fullReport)
    var dumped = ""
    dump(s, to: &dumped)
    let shown = dumped + String(describing: s) + String(reflecting: s)
    for secret in ["U0000000", "Sample alias", "Maya", "example.test", "Example Street", "900000001", "900000004", "IB-UK"] {
      #expect(String(decoding: fullReport, as: UTF8.self).contains(secret))
      #expect(!shown.contains(secret))
    }
    #expect(shown.contains("NVDA") && shown.contains("700001"))
  }

  @Test("SUMMARY rows are the positions; their LOT rows are skipped, wherever they stand and whatever they hold")
  func lotsSkipped() throws {
    let lots = [
      position(["levelOfDetail": "LOT", "position": "20", "positionValue": "3360", "costBasisMoney": "2400"]),
      position(["levelOfDetail": "LOT", "position": "not a number", "costBasisMoney": "?", "symbol": nil]),
    ]
    let summary = position()
    let want = [
      Position(
        key: "700001", symbol: "NVDA", name: "NVIDIA CORP", market: "NASDAQ", asset: .stock, currency: "USD",
        unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 544_500, baseRateMicro: 1_000_000)
    ]
    #expect(try FlexStatementParser.parse(wrap([account(positions: [summary] + lots)])).positions == want)
    #expect(try FlexStatementParser.parse(wrap([account(positions: lots + [summary])])).positions == want)
    #expect(try FlexStatementParser.parse(wrap([account(positions: [position(["levelOfDetail": "summary"])] + lots)])).positions == want)
    #expect(try FlexStatementParser.parse(wrap([account(positions: [position(["levelOfDetail": nil])] + lots)])).positions == want)
  }

  @Test("a report with lots and no summary: the lots of a position are added up")
  func lotsOnly() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          position(["levelOfDetail": "LOT", "position": "20", "positionValue": "3360", "costBasisMoney": "2400"]),
          position([
            "levelOfDetail": "LOT", "symbol": "AAPL", "description": "APPLE INC", "conid": "700002", "position": "30",
            "markPrice": "246", "positionValue": "7380", "costBasisMoney": "5850",
          ]),
          position(["levelOfDetail": "LOT", "position": "25", "positionValue": "4200", "costBasisMoney": "3045"]),
        ])
      ]))
    #expect(s.positions.map(\.key) == ["700001", "700002"])
    #expect(s.positions.map(\.unitsMicro) == [45_000_000, 30_000_000])
    #expect(s.positions.map(\.priceMicro) == [168_000_000, 246_000_000])
    #expect(s.positions.map(\.costMinor) == [544_500, 585_000])
    // Each statement goes by its own rows: one with lots only is not lost beside one with summaries.
    let mixed = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          position(["levelOfDetail": "LOT", "position": "20", "positionValue": "3360", "costBasisMoney": "2400"]),
          position(["levelOfDetail": "LOT", "position": "25", "positionValue": "4200", "costBasisMoney": "3045"]),
        ]),
        account(positions: [
          position(["position": "5", "positionValue": "840", "costBasisMoney": "700"]),
          position(["levelOfDetail": "LOT", "position": "5", "positionValue": "840", "costBasisMoney": "700"]),
        ]),
      ]))
    #expect(mixed.positions.map(\.unitsMicro) == [50_000_000])
    #expect(mixed.positions.map(\.costMinor) == [614_500])
    // With nothing but lots, a lot that cannot be read is an error, not a smaller position.
    #expect(
      failure(
        account(positions: [
          position(["levelOfDetail": "LOT", "position": "20"]), position(["levelOfDetail": "LOT", "position": "x"]),
        ])) == .badNumber(.position))
  }

  @Test("statements for the same day are several accounts: one instrument in two of them is one position")
  func severalAccounts() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(
          positions: [position(), position(["conid": "700010", "symbol": "EXB", "position": "3", "markPrice": "10", "positionValue": "30", "costBasisMoney": "27"])],
          cash: [cashRow("BASE_SUMMARY", "300", level: "BaseCurrency"), cashRow("USD", "100"), cashRow("AED", "734.50")]),
        account(
          positions: [
            position(["position": "5", "positionValue": "840", "costBasisMoney": "700.10"]),
            position(["conid": "700010", "symbol": "EXB", "position": "1", "markPrice": "10.000004", "positionValue": "10.000004", "costBasisMoney": "9"]),
            position(["conid": "700011", "symbol": "EXC", "position": "-45", "positionValue": "-7560", "costBasisMoney": "-5445"]),
            position(["conid": "700011", "symbol": "EXC", "position": "45"]),
          ],
          cash: [cashRow("BASE_SUMMARY", "50", level: "BaseCurrency"), cashRow("USD", "-40.25"), cashRow("EUR", "7")]),
      ]))
    #expect(s.positions.map(\.key) == ["700001", "700010"])
    #expect(s.positions.map(\.unitsMicro) == [50_000_000, 4_000_000])
    // 3 at 10.000000 and 1 at 10.000004: the price of the four is their worth shared out.
    #expect(s.positions.map(\.priceMicro) == [168_000_000, 10_000_001])
    #expect(s.positions.map(\.costMinor) == [614_510, 3_600])
    // Long 45 in one account and short 45 in the other is no position at all.
    #expect(!s.positions.contains { $0.key == "700011" })
    #expect(
      s.cash == [
        Cash(currency: "USD", amountMinor: 5_975), Cash(currency: "AED", amountMinor: 73_450),
        Cash(currency: "EUR", amountMinor: 700),
      ])
  }

  @Test(
    "the day is the greatest report date among the positions, in either date format",
    arguments: [
      (["20261007", "20261009", "20261008"], "20261001", "2026-10-09"),
      (["2026-10-07", "2026-10-09", "2026-10-08"], "2026-10-01", "2026-10-09"),
      (["20261009", "2026-10-12"], "20261001", "2026-10-12"),
      (["20261009", " ", "MULTI"], "20261001", "2026-10-09"),
      (["20261009"], "20261231", "2026-10-09"),
    ])
  func reportDates(dates: [String], toDate: String, want: String) throws {
    let rows = dates.enumerated().map { position(["conid": "70\($0.offset)", "reportDate": $0.element]) }
    let s = try FlexStatementParser.parse(wrap([account(positions: rows, toDate: toDate)]))
    #expect(s.asOf == day(want))
    // Every row of the one statement is a position, whatever date it carries.
    #expect(s.positions.count == dates.count)
  }

  @Test("statements for different days are one query broken out by day: only the latest day counts")
  func severalDays() throws {
    let monday = account(
      positions: [
        position(["reportDate": "20261005", "position": "40", "markPrice": "160", "positionValue": "6400", "costBasisMoney": "4840"]),
        position([
          "reportDate": "20261005", "conid": "700060", "symbol": "EXS", "description": "SOLD ON TUESDAY", "position": "10",
          "markPrice": "5", "positionValue": "50", "costBasisMoney": "40",
        ]),
      ], cash: [cashRow("BASE_SUMMARY", "900", level: "BaseCurrency"), cashRow("USD", "900")], toDate: "20261005")
    let tuesday = account(
      positions: [position(["reportDate": "20261006", "markPrice": "165", "positionValue": "7425"])],
      cash: [cashRow("BASE_SUMMARY", "125.5", level: "BaseCurrency"), cashRow("USD", "125.50")], toDate: "20261006")
    for report in [[monday, tuesday], [tuesday, monday]] {
      let s = try FlexStatementParser.parse(wrap(report))
      #expect(s.asOf == day("2026-10-06"))
      #expect(s.positions.map(\.key) == ["700001"])
      // 45, not the 85 that Monday's 40 and Tuesday's 45 would add up to.
      #expect(s.positions.map(\.unitsMicro) == [45_000_000])
      #expect(s.positions.map(\.priceMicro) == [165_000_000])
      #expect(s.cash == [Cash(currency: "USD", amountMinor: 12_550)])
      #expect(s.base == "USD")
    }

    // Two accounts, each broken out by day: the latest day of both.
    let second = account(
      positions: [position(["reportDate": "20261006", "position": "5", "markPrice": "165", "positionValue": "825", "costBasisMoney": "700"])],
      cash: [cashRow("USD", "4.50")], toDate: "2026-10-06")
    let both = try FlexStatementParser.parse(wrap([monday, tuesday, monday, second]))
    #expect(both.positions.map(\.unitsMicro) == [50_000_000])
    #expect(both.positions.map(\.costMinor) == [614_500])
    #expect(both.cash == [Cash(currency: "USD", amountMinor: 13_000)])

    // A row that cannot be read matters only in a statement that counts.
    let unreadable = account(
      positions: [position(["reportDate": "20261005", "position": "abc"])], cash: [cashRow("USD", "?")], toDate: "20261005")
    #expect(try FlexStatementParser.parse(wrap([unreadable, tuesday])).positions.map(\.unitsMicro) == [45_000_000])
    #expect(failure(tuesday, account(positions: [position(["position": "abc"])], toDate: "20261007")) == .badNumber(.position))
    #expect(failure(tuesday, account(cash: [cashRow("USD", "?")], toDate: "20261007")) == .badNumber(.endingCash))
  }

  @Test("an empty statement hides nothing; one with only cash is an account that holds nothing else")
  func emptyAndSoldOut() throws {
    let friday = account(positions: [position()], cash: [cashRow("USD", "125.50")], toDate: "20261009")
    // A day with no business: no rows at all.
    let sunday = account(toDate: "20261011")
    let quiet = try FlexStatementParser.parse(wrap([friday, sunday]))
    #expect(quiet.asOf == day("2026-10-09"))
    #expect(quiet.positions.map(\.unitsMicro) == [45_000_000])
    #expect(quiet.cash == [Cash(currency: "USD", amountMinor: 12_550)])

    // Everything sold on the last day: the cash is all there is.
    let monday = account(cash: [cashRow("BASE_SUMMARY", "7685.5", level: "BaseCurrency"), cashRow("USD", "7685.50")], toDate: "20261012")
    let soldOut = try FlexStatementParser.parse(wrap([friday, monday]))
    #expect(soldOut.asOf == day("2026-10-12"))
    #expect(soldOut.positions.isEmpty)
    #expect(soldOut.cash == [Cash(currency: "USD", amountMinor: 768_550)])

    // Nothing anywhere: an empty statement for the latest day.
    let nothing = try FlexStatementParser.parse(wrap([account(toDate: "20261008"), sunday]))
    #expect(nothing.asOf == day("2026-10-11") && nothing.positions.isEmpty && nothing.cash.isEmpty)
  }

  @Test("a statement with no last day goes by its rows' report date, and with no day at all it counts")
  func undatedStatements() throws {
    let old = account(positions: [position(["reportDate": "20261005", "position": "40"])], toDate: nil)
    let new = account(positions: [position(["reportDate": "20261006"])], toDate: nil)
    #expect(try FlexStatementParser.parse(wrap([old, new])).positions.map(\.unitsMicro) == [45_000_000])
    #expect(try FlexStatementParser.parse(wrap([old, new])).asOf == day("2026-10-06"))
    // No day to go by: it cannot be shown to be an earlier state, so it is added.
    let undated = account(positions: [position(["reportDate": nil, "position": "5", "positionValue": "840"])], toDate: nil)
    let s = try FlexStatementParser.parse(wrap([undated, new, old]))
    #expect(s.positions.map(\.unitsMicro) == [50_000_000])
    #expect(s.asOf == day("2026-10-06"))
  }

  @Test(
    "with no report date to read, the day is the statement's last day, in either date format",
    arguments: [
      ("20261009", "2026-10-09"), ("2026-10-09", "2026-10-09"), (" 20261009 ", "2026-10-09"), ("20280229", "2028-02-29"),
    ])
  func lastDay(toDate: String, want: String) throws {
    #expect(try FlexStatementParser.parse(wrap([account(positions: [position(["reportDate": " "])], toDate: toDate)])).asOf == day(want))
    #expect(try FlexStatementParser.parse(wrap([account(positions: [position(["reportDate": nil])], toDate: toDate)])).asOf == day(want))
    #expect(try FlexStatementParser.parse(wrap([account(toDate: toDate)])).asOf == day(want))
  }

  @Test(
    "a day in a format that cannot be told apart, or no day, is an error naming the field",
    arguments: ["10/09/2026", "09/10/26", "09-Oct-26", "20261309", "20260230", "2026-1-9", "19991231", "MULTI", "20261009;034512"])
  func unreadDates(text: String) {
    #expect(failure(account(positions: [position(["reportDate": text])], toDate: text)) == .badDate(.reportDate))
    #expect(failure(account(positions: [position(["reportDate": " "])], toDate: text)) == .badDate(.toDate))
    #expect(failure(account(positions: [position(["reportDate": nil])], toDate: nil)) == .badDate(.toDate))
    #expect(failure(account(toDate: " ")) == .badDate(.toDate))
  }

  @Test("an empty value is absent, however IBKR writes it", arguments: [" ", "", "   ", "-", "--", "N/A"])
  func blanks(blank: String) throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(
          positions: [
            position([
              "listingExchange": blank, "description": blank, "conid": blank, "fxRateToBase": blank, "multiplier": blank,
              "subCategory": blank, "assetCategory": blank, "positionValue": blank, "levelOfDetail": blank, "reportDate": blank,
            ])
          ], cash: [cashRow("USD", blank), cashRow(blank, "5"), cashRow("AED", "12")])
      ]))
    #expect(
      s.positions == [
        Position(
          key: "NVDA", symbol: "NVDA", name: "NVDA", market: nil, asset: .other, currency: "USD", unitsMicro: 45_000_000,
          priceMicro: 168_000_000, costMinor: 544_500, baseRateMicro: nil)
      ])
    #expect(s.cash == [Cash(currency: "AED", amountMinor: 1_200)])
    // A blank where the app needs a value is a missing field, not a zero.
    #expect(failure(account(positions: [position(["position": blank])])) == .missingField(.position))
    #expect(failure(account(positions: [position(["costBasisMoney": blank])])) == .missingField(.costBasisMoney))
    #expect(failure(account(positions: [position(["markPrice": blank, "positionValue": blank])])) == .missingField(.markPrice))
    #expect(failure(account(positions: [position(["symbol": blank])])) == .missingField(.symbol))
    #expect(failure(account(positions: [position(["currency": blank])])) == .missingField(.currency))
  }

  @Test("the key is the contract id; without one, the symbol and the market; without a market, the symbol")
  func keys() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          position(), position(["conid": nil]), position(["conid": nil, "listingExchange": nil, "symbol": "EMAAR"]),
          position(["conid": " 700020 ", "symbol": " EXD ", "description": " EXAMPLE D ", "listingExchange": " DFM "]),
        ])
      ]))
    #expect(s.positions.map(\.key) == ["700001", "NVDA.NASDAQ", "EMAAR", "700020"])
    #expect(s.positions.last.map { [$0.symbol, $0.name, $0.market ?? ""] } == ["EXD", "EXAMPLE D", "DFM"])
  }

  @Test("one symbol in two currencies, in a report with no contract ids, is two positions, each with a key of its own")
  func sameSymbolTwoCurrencies() throws {
    func bare(_ changes: [String: String?]) -> String {
      position(["conid": nil, "listingExchange": nil, "symbol": "EXD"].merging(changes) { $1 })
    }
    let s = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          bare(["currency": "USD", "position": "10", "markPrice": "20", "positionValue": "200", "costBasisMoney": "150"]),
          bare(["currency": "CAD", "position": "7", "markPrice": "27", "positionValue": "189", "costBasisMoney": "140"]),
          position(),
        ]),
        account(positions: [
          bare(["currency": "cad", "position": "3", "markPrice": "27", "positionValue": "81", "costBasisMoney": "60"])
        ]),
      ]))
    #expect(s.positions.map(\.key) == ["EXD.USD", "EXD.CAD", "700001"])
    #expect(s.positions.map(\.currency) == ["USD", "CAD", "USD"])
    // Nothing is added across the two currencies; within one, the accounts still add up.
    #expect(s.positions.map(\.unitsMicro) == [10_000_000, 10_000_000, 45_000_000])
    #expect(s.positions.map(\.costMinor) == [15_000, 20_000, 544_500])
    #expect(Set(s.positions.map(\.key)).count == s.positions.count)

    // Once only one of them is held, its key is the plain one again.
    let one = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          bare(["currency": "USD", "position": "10"]), bare(["currency": "CAD", "position": "7"]), bare(["currency": "CAD", "position": "-7"]),
        ])
      ]))
    #expect(one.positions.map(\.key) == ["EXD"])
    #expect(one.positions.map(\.currency) == ["USD"])
  }

  @Test(
    "IBKR's asset classes become the kinds a statement carries",
    arguments: [
      ("STK", "COMMON", FlexStatement.Asset.stock), ("STK", "ADR", .stock), ("STK", "ETF", .fund), ("stk", "etf", .fund),
      ("STK", " ", .stock), ("FUND", " ", .fund), ("BOND", " ", .bond), ("BILL", " ", .bond), ("OPT", "C", .option),
      ("FOP", "P", .option), ("FSOPT", " ", .option), ("FSFOP", " ", .option), ("FUT", " ", .future),
      ("CRYPTO", " ", .crypto), ("CASH", " ", .other), ("WAR", " ", .other), ("CFD", " ", .other), ("CMDTY", " ", .other),
      ("NEWKIND", " ", .other), (" ", "ETF", .other),
    ])
  func assets(category: String, sub: String, want: FlexStatement.Asset) throws {
    // No position value, so a bond's price here is its mark as a percentage of face value.
    let s = try FlexStatementParser.parse(
      wrap([account(positions: [position(["assetCategory": category, "subCategory": sub, "positionValue": nil])])]))
    #expect(s.positions.map(\.asset) == [want])
    #expect(FlexStatement.Asset.allCases.map(\.rawValue) == ["stock", "fund", "bond", "option", "future", "crypto", "other"])
  }

  @Test(
    "a row IBKR files under cash or forex is marked, and nothing else is",
    arguments: [
      ("CASH", true), ("cash", true), ("FX", true), ("FOREX", true), ("STK", false), ("FUT", false), ("FXCFD", false),
      ("CFD", false), (" ", false),
    ])
  func cashRows(category: String, want: Bool) throws {
    let s = try FlexStatementParser.parse(wrap([account(positions: [position(["assetCategory": category])])]))
    #expect(s.positions.map(\.isCash) == [want])
  }

  @Test(
    "a contract whose gains settle into cash as they happen is marked to be left out, and nothing else is",
    arguments: [
      ("FUT", true), ("fut", true), ("CFD", true), ("FXCFD", true), ("fxcfd", true), ("FSOPT", true), ("FSFOP", true),
      ("STK", false), ("OPT", false), ("FOP", false), ("BOND", false), ("FUND", false), ("CASH", false), ("FX", false),
      ("CRYPTO", false), ("WAR", false), (" ", false),
    ])
  func leftOutRows(category: String, want: Bool) throws {
    let s = try FlexStatementParser.parse(wrap([account(positions: [position(["assetCategory": category])])]))
    #expect(s.positions.map(\.isLeftOut) == [want])
    // A row is cash, or left out, or neither; never both.
    #expect(s.positions.allSatisfy { !($0.isCash && $0.isLeftOut) })
  }

  @Test("a row that is left out, or a cash row, needs no cost and may have a mark below zero; any other row needs both")
  func lenientRows() throws {
    func only(_ changes: [String: String?]) throws -> Position {
      try #require(try FlexStatementParser.parse(wrap([account(positions: [position(changes)])])).positions.first)
    }
    // A future that settles below zero, with a value or without one.
    let below = try only([
      "assetCategory": "FUT", "multiplier": "1000", "position": "2", "markPrice": "-37.63", "positionValue": "-75260",
      "costBasisMoney": "120000",
    ])
    #expect(below.priceMicro == 0 && below.costMinor == 12_000_000 && below.isLeftOut && below.asset == .future)
    #expect(try only(["assetCategory": "FUT", "markPrice": "-37.63", "positionValue": nil]).priceMicro == 0)
    for category in ["FUT", "CFD", "FXCFD", "FSOPT", "FSFOP", "CASH", "FX"] {
      #expect(try only(["assetCategory": category, "costBasisMoney": nil]).costMinor == 0)
      #expect(try only(["assetCategory": category, "costBasisMoney": " "]).costMinor == 0)
      #expect(try only(["assetCategory": category, "markPrice": "-1.5", "positionValue": nil]).priceMicro == 0)
    }
    // What is there must still be readable.
    #expect(failure(account(positions: [position(["assetCategory": "FUT", "costBasisMoney": "12x"])])) == .badNumber(.costBasisMoney))
    #expect(failure(account(positions: [position(["assetCategory": "FUT", "markPrice": "-x"])])) == .badNumber(.markPrice))
    #expect(failure(account(positions: [position(["assetCategory": "CFD", "position": "abc"])])) == .badNumber(.position))
    #expect(failure(account(positions: [position(["assetCategory": "CFD", "multiplier": "0"])])) == .badNumber(.multiplier))
    // A row that is written is held to every rule.
    for category in ["STK", "OPT", "FOP", "BOND", " "] {
      #expect(failure(account(positions: [position(["assetCategory": category, "costBasisMoney": nil])])) == .missingField(.costBasisMoney))
      #expect(failure(account(positions: [position(["assetCategory": category, "markPrice": "-37.63"])])) == .badNumber(.markPrice))
    }
    // One such row beside the others leaves the report readable.
    let s = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          position(),
          position(["conid": "700020", "assetCategory": "FUT", "markPrice": "-1", "positionValue": nil, "costBasisMoney": nil]),
        ])
      ]))
    #expect(s.positions.map(\.isLeftOut) == [false, true])
    #expect(s.positions.map(\.priceMicro) == [168_000_000, 0])
  }

  @Test("a statement that lists an instrument twice, with no level on any row, is refused rather than counted twice")
  func noLevelOfDetail() throws {
    func row(_ changes: [String: String?] = [:]) -> String { position(changes.merging(["levelOfDetail": nil]) { $1 }) }
    // A summary of 45 and its two lots, none saying which it is: 90 shares if they were added up.
    let doubled = [
      row(), row(["position": "20", "positionValue": "3360", "costBasisMoney": "2400"]),
      row(["position": "25", "positionValue": "4200", "costBasisMoney": "3045"]),
    ]
    #expect(failure(account(positions: doubled)) == .missingField(.levelOfDetail))
    // Two equal lots look just like a summary and its one lot.
    #expect(failure(account(positions: [row(["position": "20"]), row(["position": "20"])])) == .missingField(.levelOfDetail))
    // Wherever the repeat stands, with or without a contract id.
    #expect(failure(account(positions: [row(), row(["conid": "700002", "symbol": "AAPL"]), row()])) == .missingField(.levelOfDetail))
    #expect(failure(account(positions: [row(["conid": nil]), row(["conid": nil])])) == .missingField(.levelOfDetail))
    // A blank level is no level.
    #expect(failure(account(positions: [position(["levelOfDetail": " "]), position(["levelOfDetail": "-"])])) == .missingField(.levelOfDetail))

    // With no level and no repeat, each row is a position.
    let plain = try FlexStatementParser.parse(wrap([account(positions: [row(), row(["conid": "700002", "symbol": "AAPL"])])]))
    #expect(plain.positions.map(\.unitsMicro) == [45_000_000, 45_000_000])
    // One symbol in two currencies is two instruments, not a repeat.
    let twoCurrencies = try FlexStatementParser.parse(
      wrap([account(positions: [row(["conid": nil, "currency": "USD"]), row(["conid": nil, "currency": "CAD"])])]))
    #expect(twoCurrencies.positions.map(\.currency) == ["USD", "CAD"])
    // A position of nothing is no row to repeat.
    #expect(try FlexStatementParser.parse(wrap([account(positions: [row(), row(["position": "0"])])])).positions.count == 1)
    // Two accounts holding one instrument are added up, as before.
    let accounts = try FlexStatementParser.parse(
      wrap([account(positions: [row()]), account(positions: [row(["position": "5", "positionValue": "840", "costBasisMoney": "700"])])]))
    #expect(accounts.positions.map(\.unitsMicro) == [50_000_000])
    // When any row says its level, the levels decide, as before.
    let levels = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          row(), position(["levelOfDetail": "LOT", "position": "20"]), position(["levelOfDetail": "LOT", "position": "25"]),
        ])
      ]))
    #expect(levels.positions.map(\.unitsMicro) == [45_000_000])
    // An earlier day does not count, so its rows are not checked.
    let earlier = account(positions: [row(["reportDate": "20261008"]), row(["reportDate": "20261008"])], toDate: "20261008")
    #expect(try FlexStatementParser.parse(wrap([earlier, account(positions: [position()])])).positions.map(\.unitsMicro) == [45_000_000])
  }

  @Test("figures too large to add up are an error naming the field, never a crash")
  func sumsAtTheLimit() throws {
    // The largest units and price a position holds: Int64.max millionths of each.
    let top: [String: String?] = [
      "position": "9223372036854.775807", "markPrice": "92233720368.54775807", "multiplier": "100", "positionValue": nil,
      "costBasisMoney": "1",
    ]
    let one = try FlexStatementParser.parse(wrap([account(positions: [position(top)])]))
    #expect(one.positions.map(\.unitsMicro) == [Int64.max])
    #expect(one.positions.map(\.priceMicro) == [Int64.max])
    // Two rows of one instrument: the units do not fit.
    #expect(failure(account(positions: [position(top), position(top)])) == .badNumber(.position))
    // Three: their worths add past what Int128 holds.
    #expect(failure(account(positions: [position(top), position(top), position(top)])) == .badNumber(.position))
    // Two, and a short one at a price of 0: the units fit, and the price of the whole does not.
    let short = top.merging(["position": "-9223372036854.775807", "markPrice": "0"]) { $1 }
    #expect(failure(account(positions: [position(top), position(top), position(short)])) == .badNumber(.markPrice))
  }

  @Test("a document over 16 MiB, or with one tag over 16 KiB, is refused before it is parsed")
  func tooLarge() throws {
    #expect(failure(Data(count: (16 << 20) + 1)) == .tooLarge)
    let whole = String(decoding: wrap([account(positions: [position()])]), as: UTF8.self)
    #expect(failure(Data((whole + String(repeating: " ", count: (16 << 20) + 1 - whole.utf8.count)).utf8)) == .tooLarge)

    // A row whose tag, from "<" to ">", is exactly as long as asked, its last attribute filled
    // with `fill` and then "a".
    func row(_ size: Int, _ name: String = "note", fill: String = "a") -> String {
      let room = size - position([name: ""]).utf8.count
      let pattern = String(repeating: fill, count: room / fill.utf8.count)
      let row = position([name: pattern + String(repeating: "a", count: room - pattern.utf8.count)])
      #expect(row.utf8.count == size)
      return row
    }
    #expect(try FlexStatementParser.parse(wrap([account(positions: [row(16 << 10)])])).positions.count == 1)
    #expect(failure(account(positions: [row((16 << 10) + 1)])) == .tooLarge)
    // A ">" in a quoted value does not end the tag, in double quotes or in single ones.
    #expect(failure(account(positions: [row((16 << 10) + 1, "description", fill: "A>B ")])) == .tooLarge)
    let double = row((16 << 10) + 1, fill: "A>B ")
    let single = String(double.replacingOccurrences(of: "note=\"", with: "note='").dropLast(4)) + "' />"
    #expect(single.utf8.count == double.utf8.count)
    #expect(failure(account(positions: [single])) == .tooLarge)
    #expect(try FlexStatementParser.parse(wrap([account(positions: [position(["description": "A>B"])])])).positions.map(\.name) == ["A>B"])

    // A long comment, CDATA section, processing instruction or text is no tag.
    let long = String(repeating: "a", count: 20 << 10)
    for filler in ["<!--\(long)-->", "<![CDATA[\(long)]]>", "<?note \(long)?>", "<Note>\(long)</Note>", "<!-- <OpenPosition \(long) -->"] {
      #expect(try FlexStatementParser.parse(wrap([account(positions: [filler, position()])])).positions.count == 1)
    }
  }

  @Test("a document in UTF-16 is measured in its own code units")
  func tooLargeInUTF16() throws {
    func utf16(_ text: String, bigEndian: Bool, mark: Bool) -> Data {
      var bytes: [UInt8] = mark ? (bigEndian ? [0xfe, 0xff] : [0xff, 0xfe]) : []
      for unit in text.utf16 { bytes += bigEndian ? [UInt8(unit >> 8), UInt8(unit & 0xff)] : [UInt8(unit & 0xff), UInt8(unit >> 8)] }
      return Data(bytes)
    }
    func document(_ rows: [String]) -> String {
      "<?xml version=\"1.0\" encoding=\"UTF-16\"?>" + String(decoding: wrap([account(positions: rows)]), as: UTF8.self)
    }
    let long = String(repeating: "a", count: 20 << 10)
    // U+223E is the bytes 0x22 and 0x3E: a quote and a ">" to a reader that takes one byte at a time.
    let tricky = String(repeating: "\u{223E}", count: 8_200)
    for (bigEndian, mark) in [(false, true), (true, true), (false, false), (true, false)] {
      let plain = try FlexStatementParser.parse(utf16(document([position(["description": "\u{223E}\u{223E}"])]), bigEndian: bigEndian, mark: mark))
      #expect(plain.positions.map(\.name) == ["\u{223E}\u{223E}"])
      // A comment of 40 KiB is skipped, read in code units.
      #expect(try FlexStatementParser.parse(utf16(document(["<!--\(long)-->", position()]), bigEndian: bigEndian, mark: mark)).positions.count == 1)
      // A description of 8,200 such units is a tag of over 16 KiB.
      #expect(failure(utf16(document([position(["description": tricky])]), bigEndian: bigEndian, mark: mark)) == .tooLarge)
    }
  }

  @Test("a short position keeps its sign, in units and in cost")
  func shorts() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          position(["position": "-100", "markPrice": "35.53", "positionValue": "-3553", "costBasisMoney": "-3440.5", "side": "Short"])
        ])
      ]))
    #expect(s.positions.map(\.unitsMicro) == [-100_000_000])
    #expect(s.positions.map(\.priceMicro) == [35_530_000])
    #expect(s.positions.map(\.costMinor) == [-344_050])
  }

  @Test("the price of one unit: the mark, times a contract's multiplier, and for a bond per unit of face value")
  func unitPrices() throws {
    func price(_ changes: [String: String?]) throws -> Int64 {
      try #require(try FlexStatementParser.parse(wrap([account(positions: [position(changes)])])).positions.first).priceMicro
    }
    // A share: the mark price, whether or not the report gives a multiplier or a value.
    #expect(try price([:]) == 168_000_000)
    #expect(try price(["multiplier": nil]) == 168_000_000)
    #expect(try price(["positionValue": nil]) == 168_000_000)
    #expect(try price(["markPrice": "13.45", "position": "1200", "positionValue": "16140"]) == 13_450_000)
    // An option: 2 contracts of 100 at 1.7412 are worth 348.24.
    #expect(try price(["assetCategory": "OPT", "multiplier": "100", "position": "2", "markPrice": "1.7412", "positionValue": "348.24"]) == 174_120_000)
    #expect(try price(["assetCategory": "OPT", "multiplier": "100", "position": "2", "markPrice": "1.7412", "positionValue": nil]) == 174_120_000)
    #expect(try price(["assetCategory": "FUT", "multiplier": "0.5", "position": "4", "markPrice": "7.25", "positionValue": "14.5"]) == 3_625_000)
    // A bond: 10,000 of face value at 95.4375% is worth 9,543.75.
    #expect(try price(["assetCategory": "BOND", "position": "10000", "markPrice": "95.4375", "positionValue": "9543.75"]) == 954_375)
    #expect(try price(["assetCategory": "BOND", "position": "10000", "markPrice": "95.4375", "positionValue": nil]) == 954_375)
    #expect(try price(["assetCategory": "BILL", "position": "5000", "markPrice": "99.1", "positionValue": nil]) == 991_000)
    // The value wins when the mark does not explain it to the cent, whatever the asset class.
    #expect(try price(["assetCategory": "STK", "position": "10000", "markPrice": "95.4375", "positionValue": "9543.75"]) == 954_375)
    #expect(try price(["assetCategory": "BOND", "position": "10", "markPrice": "95.4375", "positionValue": "954.375"]) == 95_437_500)
    #expect(try price(["position": "3", "markPrice": "5", "positionValue": "0"]) == 0)
    // A value rounded to the cent is explained by the mark, so the mark stays.
    #expect(try price(["position": "0.3542", "markPrice": "168.37", "positionValue": "59.64"]) == 168_370_000)
    // No mark: the value shared over the units, half up.
    #expect(try price(["position": "3", "markPrice": nil, "positionValue": "100"]) == 33_333_333)
    #expect(try price(["position": "-3", "markPrice": " ", "positionValue": "-200"]) == 66_666_667)
    // A value with the wrong sign cannot be a price: the mark stays, and without a mark there is none.
    #expect(try price(["position": "3", "markPrice": "5", "positionValue": "-15"]) == 5_000_000)
    #expect(failure(account(positions: [position(["position": "3", "markPrice": nil, "positionValue": "-15"])])) == .missingField(.markPrice))
    // More decimals than a price holds are rounded half up, once.
    #expect(try price(["markPrice": "0.12345650", "positionValue": nil]) == 123_457)
    #expect(try price(["assetCategory": "OPT", "multiplier": "100", "markPrice": "0.12345678", "positionValue": nil]) == 12_345_678)
  }

  @Test(
    "a number the app keeps and cannot read is an error naming the field",
    arguments: [
      (["position": "abc"], FlexStatementError.badNumber(.position)),
      (["position": "45 shares"], .badNumber(.position)),
      (["position": "4.5.0"], .badNumber(.position)),
      (["position": "9999999999999999"], .badNumber(.position)),
      (["position": nil], .missingField(.position)),
      (["costBasisMoney": "12x"], .badNumber(.costBasisMoney)),
      (["costBasisMoney": "1e400"], .badNumber(.costBasisMoney)),
      (["costBasisMoney": nil], .missingField(.costBasisMoney)),
      (["markPrice": "1.2.3"], .badNumber(.markPrice)),
      (["markPrice": "-168"], .badNumber(.markPrice)),
      (["markPrice": "99999999999999"], .badNumber(.markPrice)),
      (["markPrice": "9999999999", "multiplier": "99999"], .badNumber(.markPrice)),
      (["markPrice": nil, "positionValue": nil], .missingField(.markPrice)),
      (["multiplier": "x"], .badNumber(.multiplier)),
      (["multiplier": "0"], .badNumber(.multiplier)),
      (["multiplier": "-100"], .badNumber(.multiplier)),
      (["positionValue": "?"], .badNumber(.positionValue)),
      (["positionValue": "7,56"], .badNumber(.positionValue)),
      (["position": "0.000001", "markPrice": nil, "positionValue": "99999999999999"], .badNumber(.positionValue)),
      (["symbol": nil], .missingField(.symbol)),
      (["currency": nil], .missingField(.currency)),
      (["currency": "US"], .badCurrency(.currency)),
      (["currency": "USDT"], .badCurrency(.currency)),
      (["currency": "U$D"], .badCurrency(.currency)),
      (["currency": "BASE_SUMMARY"], .badCurrency(.currency)),
    ] as [([String: String?], FlexStatementError)])
  func strict(changes: [String: String?], want: FlexStatementError) {
    #expect(failure(account(positions: [position(), position(changes)])) == want)
    #expect(failure(account(positions: [position(changes.merging(["levelOfDetail": nil]) { $1 })])) == want)
  }

  @Test("numbers are read as IBKR writes them: grouped thousands, long fractions, a lower-case currency")
  func asWritten() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(
          positions: [
            position([
              "currency": "aed", "position": "1,200", "markPrice": "13.450000", "positionValue": "16,140.00",
              "costBasisMoney": "12,240.004999", "fxRateToBase": "0.27229",
            ]),
            position(["conid": "700030", "position": "0.12345678", "markPrice": "64123.5", "positionValue": nil, "costBasisMoney": "7000.005"]),
          ], cash: [cashRow("usd", "1,086.645")])
      ]))
    #expect(s.positions.map(\.currency) == ["AED", "USD"])
    #expect(s.positions.map(\.unitsMicro) == [1_200_000_000, 123_457])
    #expect(s.positions.map(\.priceMicro) == [13_450_000, 64_123_500_000])
    #expect(s.positions.map(\.costMinor) == [1_224_000, 700_001])
    #expect(s.positions.map(\.baseRateMicro) == [272_290, 1_000_000])
    #expect(s.cash == [Cash(currency: "USD", amountMinor: 108_665)])
  }

  @Test("a position of nothing is left out")
  func zeroPositions() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(positions: [
          position(["position": "0", "markPrice": " ", "costBasisMoney": " ", "symbol": " "]),
          position(["conid": "700040", "position": "0.0000004"]), position(["conid": "700041", "position": "0.0000005"]),
        ])
      ]))
    #expect(s.positions.map(\.key) == ["700041"])
    #expect(s.positions.map(\.unitsMicro) == [1])
  }

  @Test("a cash report with several currencies: the base total and rows that are not a currency's are skipped")
  func cashReport() throws {
    let s = try FlexStatementParser.parse(
      wrap([
        account(cash: [
          cashRow("BASE_SUMMARY", "999999.99", level: "BaseCurrency"), cashRow("AED", "1086.64"), cashRow("USD", "51.730897778"),
          cashRow("EUR", "-0.005"), cashRow("JPY", "150000"), cashRow("GBP", "0.004"), cashRow("base_summary", "1"),
          cashRow("USD", "77", level: "BaseCurrency"), cashRow("USDT", "12"), cashRow("AED", "0.36", level: nil),
          cashRow("CHF", nil),
        ])
      ]))
    #expect(
      s.cash == [
        Cash(currency: "AED", amountMinor: 108_700), Cash(currency: "USD", amountMinor: 5_173),
        Cash(currency: "EUR", amountMinor: -1), Cash(currency: "JPY", amountMinor: 15_000_000),
      ])
    #expect(s.positions.isEmpty)
    #expect(failure(account(cash: [cashRow("USD", "12.x")])) == .badNumber(.endingCash))
    #expect(failure(account(cash: [cashRow("USD", "92233720368547758"), cashRow("USD", "1")])) == .badNumber(.endingCash))
  }

  @Test("a cash report with the base total and no balance by currency: the total is the cash, in the base currency")
  func totalOnly() throws {
    func cash(_ account: String...) throws -> [Cash] { try FlexStatementParser.parse(wrap(account)).cash }
    let total = cashRow("BASE_SUMMARY", "1045.887321", level: "BaseCurrency")
    let dirhams = element("AccountInformation", [("accountId", "U0000000"), ("currency", "AED")])
    // The account information names the currency.
    #expect(try cash(account(positions: [position()], cash: [total], information: dirhams)) == [Cash(currency: "AED", amountMinor: 104_589)])
    // Without it, the report gives the base currency away, or it is USD.
    let euro = position(["currency": "EUR", "fxRateToBase": "1"])
    #expect(try cash(account(positions: [euro], cash: [total])) == [Cash(currency: "EUR", amountMinor: 104_589)])
    #expect(try cash(account(cash: [total])) == [Cash(currency: "USD", amountMinor: 104_589)])
    #expect(try FlexStatementParser.parse(wrap([account(positions: [euro], cash: [total])])).base == "EUR")
    // A total that names its currency, and one known by its level alone.
    #expect(try cash(account(cash: [cashRow("GBP", "80", level: "BaseCurrency")])) == [Cash(currency: "GBP", amountMinor: 8_000)])
    let unnamed = element("CashReportCurrency", [("accountId", "U0000000"), ("levelOfDetail", "BaseCurrency"), ("endingCash", "-12.5")])
    #expect(try cash(account(cash: [unnamed], information: dirhams)) == [Cash(currency: "AED", amountMinor: -1_250)])
    // A total of nothing, or one that is not stated, is no cash.
    #expect(try cash(account(cash: [cashRow("BASE_SUMMARY", "0", level: "BaseCurrency")])).isEmpty)
    #expect(try cash(account(cash: [cashRow("BASE_SUMMARY", " ", level: "BaseCurrency")])).isEmpty)
    #expect(try cash(account(cash: [cashRow("BASE_SUMMARY", nil, level: "BaseCurrency")])).isEmpty)
    // It is all the report says of the cash, so a total that cannot be read is an error here.
    #expect(failure(account(cash: [cashRow("BASE_SUMMARY", "12.x", level: "BaseCurrency")])) == .badNumber(.endingCash))
    #expect(failure(account(cash: [cashRow("BASE_SUMMARY", "92233720368547758", level: "BaseCurrency"), cashRow("base_summary", "1")])) == .badNumber(.endingCash))

    // With a balance by currency, even one of nothing, the total stays out: it would count twice.
    #expect(try cash(account(cash: [total, cashRow("USD", "1045.887321")])) == [Cash(currency: "USD", amountMinor: 104_589)])
    #expect(try cash(account(cash: [total, cashRow("USD", "0")])).isEmpty)
    #expect(try cash(account(cash: [cashRow("BASE_SUMMARY", "12.x", level: "BaseCurrency"), cashRow("USD", "5")])) == [Cash(currency: "USD", amountMinor: 500)])

    // Account by account: one with balances by currency, one with its total only.
    let both = try cash(
      account(cash: [cashRow("BASE_SUMMARY", "300", level: "BaseCurrency"), cashRow("EUR", "7"), cashRow("AED", "100")], information: dirhams),
      account(cash: [cashRow("BASE_SUMMARY", "50", level: "BaseCurrency")], information: dirhams),
      account(cash: [cashRow("BASE_SUMMARY", "2.25", level: "BaseCurrency")], information: element("AccountInformation", [("currency", "USD")])))
    #expect(both == [Cash(currency: "EUR", amountMinor: 700), Cash(currency: "AED", amountMinor: 15_000), Cash(currency: "USD", amountMinor: 225)])
  }

  @Test("no cash report at all is not an error")
  func noCashReport() throws {
    let s = try FlexStatementParser.parse(wrap([account(positions: [position()])]))
    #expect(s.cash.isEmpty)
    #expect(s.positions.count == 1)
    let empty = try FlexStatementParser.parse(wrap([account(cash: [])]))
    #expect(empty.cash.isEmpty && empty.positions.isEmpty && empty.asOf == day("2026-10-09"))
  }

  @Test("the base currency: the account information, else what the report gives away, else USD")
  func baseCurrency() throws {
    func base(_ account: String) throws -> String { try FlexStatementParser.parse(wrap([account])).base }
    let information = element("AccountInformation", [("accountId", "U0000000"), ("currency", "AED"), ("name", "Maya Example")])
    #expect(try base(account(positions: [position()], information: information)) == "AED")
    #expect(try base(account(positions: [position()], information: element("AccountInformation", [("currency", "chf")]))) == "CHF")
    // No account information and no cash report: a position at a rate of exactly 1 is in the base currency.
    #expect(
      try base(
        account(positions: [
          position(["currency": "USD", "fxRateToBase": "3.6725"]), position(["conid": "700050", "currency": "AED", "fxRateToBase": "1"]),
        ])) == "AED")
    #expect(try base(account(positions: [position(["currency": "EUR", "fxRateToBase": "1.0000"])], information: element("AccountInformation", [("currency", " ")]))) == "EUR")
    // The only cash balance, when it is the whole of the base total. It comes before the rate.
    let noRate = position(["currency": "EUR", "fxRateToBase": nil])
    #expect(
      try base(
        account(
          positions: [position(["currency": "EUR", "fxRateToBase": "1"])],
          cash: [cashRow("BASE_SUMMARY", "250.00", level: "BaseCurrency"), cashRow("USD", "250")])) == "USD")
    #expect(try base(account(positions: [noRate], cash: [cashRow("BASE_SUMMARY", "1086.64", level: "BaseCurrency"), cashRow("AED", "1086.64")])) == "AED")
    #expect(try base(account(positions: [noRate], cash: [cashRow("BASE_SUMMARY", "295.89", level: "BaseCurrency"), cashRow("AED", "1086.64")])) == "USD")
    #expect(try base(account(positions: [noRate], cash: [cashRow("BASE_SUMMARY", "200", level: "BaseCurrency"), cashRow("AED", "100"), cashRow("EUR", "100")])) == "USD")
    #expect(try base(account(positions: [noRate], cash: [cashRow("BASE_SUMMARY", "?", level: "BaseCurrency"), cashRow("AED", "100")])) == "USD")
    #expect(try base(account(positions: [noRate], cash: [cashRow("AED", "100")])) == "USD")
    // A base total that names its currency.
    #expect(try base(account(positions: [noRate], cash: [cashRow("GBP", "80", level: "BaseCurrency"), cashRow("AED", "100")])) == "GBP")
    // Nothing to go on.
    #expect(try base(account(positions: [noRate])) == "USD")
    #expect(try base(account()) == "USD")
  }

  @Test("accounts with different base currencies: the first one's is the statement's, and the other's rates are not kept")
  func severalBases() throws {
    func information(_ currency: String) -> String { element("AccountInformation", [("accountId", "U0000000"), ("currency", currency)]) }
    let dollars = account(positions: [position(["fxRateToBase": "1"])], cash: [cashRow("USD", "10")], information: information("USD"))
    let dirhams = account(
      positions: [
        position(["conid": "700070", "symbol": "EXE", "currency": "AED", "fxRateToBase": "1"]),
        position(["conid": "700071", "symbol": "EXF", "currency": "USD", "fxRateToBase": "3.6725"]),
      ], cash: [cashRow("AED", "20")], information: information("AED"))
    let s = try FlexStatementParser.parse(wrap([dollars, dirhams]))
    #expect(s.base == "USD")
    #expect(s.positions.map(\.key) == ["700001", "700070", "700071"])
    // 1 dirham is not 1 dollar: a rate to another base is not a rate to this one.
    #expect(s.positions.map(\.baseRateMicro) == [1_000_000, nil, nil])
    #expect(s.cash == [Cash(currency: "USD", amountMinor: 1_000), Cash(currency: "AED", amountMinor: 2_000)])
    let turned = try FlexStatementParser.parse(wrap([dirhams, dollars]))
    #expect(turned.base == "AED")
    #expect(turned.positions.map(\.baseRateMicro) == [1_000_000, 3_672_500, nil])
    // The same base in both: every rate is kept.
    let same = try FlexStatementParser.parse(wrap([dollars, account(positions: [position(["conid": "700072", "currency": "AED", "fxRateToBase": "0.27229"])], information: information("usd"))]))
    #expect(same.positions.map(\.baseRateMicro) == [1_000_000, 272_290])
    // The base is the account's whichever day states it.
    let earlier = account(positions: [position(["reportDate": "20261008"])], information: information("AED"), toDate: "20261008")
    #expect(try FlexStatementParser.parse(wrap([earlier, account(positions: [position()])])).base == "AED")
  }

  @Test("unknown elements and attributes are skipped, wherever they are")
  func unknown() throws {
    let s = try FlexStatementParser.parse(
      Data(
        """
        <?xml version="1.0"?>
        <?note for="nobody"?>
        <FlexQueryResponse queryName="Hasala" type="AF" added="later">
        <Message>ignored</Message>
        <FlexStatements count="1" more="x">
        <FlexStatement toDate="2026-10-09" somethingNew="1">
        <EquitySummaryInBase><EquitySummaryByReportDateInBase reportDate="2026-10-09" cash="abc" total="?" /></EquitySummaryInBase>
        <OpenPositions newAttribute="1">
        \(position(["brandNew": "42", "another": "<>&"]))
        <Future><Deeper><OpenPosition2 position="x" /></Deeper></Future>
        </OpenPositions>
        <Wrapped><In><Something>\(position(["conid": "700090", "position": "2", "positionValue": "336"]))</Something></In></Wrapped>
        <![CDATA[ free text ]]>
        <PriorPeriodPositions><PriorPeriodPosition symbol="NVDA" price="bad" /></PriorPeriodPositions>
        </FlexStatement>
        </FlexStatements>
        </FlexQueryResponse>
        """.utf8))
    #expect(s.positions.map(\.unitsMicro) == [45_000_000, 2_000_000])
    #expect(s.asOf == day("2026-10-09"))
    // A row outside any statement belongs to none.
    let outside = Data(
      """
      <FlexQueryResponse>\(position(["position": "abc"]))\(cashRow("USD", "?"))
      <FlexStatements count="1"><FlexStatement toDate="20261009"><OpenPositions /></FlexStatement>\(position())</FlexStatements>
      </FlexQueryResponse>
      """.utf8)
    let none = try FlexStatementParser.parse(outside)
    #expect(none.positions.isEmpty && none.cash.isEmpty && none.asOf == day("2026-10-09"))
  }

  @Test("what is not an XML Flex report is refused, and says which way")
  func notAReport() {
    // A Flex query set to CSV, or to text.
    #expect(failure(Data("\"ClientAccountID\",\"Symbol\",\"Quantity\"\n\"U0000000\",\"NVDA\",\"45\"\n".utf8)) == .notXML)
    #expect(failure(Data()) == .notXML)
    #expect(failure(Data("   ".utf8)) == .notXML)
    #expect(failure(Data("not a report".utf8)) == .notXML)
    #expect(failure(Data([0xff, 0xfe, 0x00, 0x01, 0x02])) == .notXML)
    // A download cut short.
    let whole = String(decoding: fullReport, as: UTF8.self)
    #expect(failure(Data(whole.prefix(whole.count / 2).utf8)) == .notXML)
    #expect(failure(Data("<FlexQueryResponse><FlexStatements><FlexStatement toDate=\"20261009\">".utf8)) == .notXML)
    // XML, but something else.
    #expect(failure(Data("<html><body>Service unavailable</body></html>".utf8)) == .notAStatement)
    #expect(
      failure(
        Data("<FlexStatementResponse timestamp=\"x\"><Status>Fail</Status><ErrorCode>1019</ErrorCode></FlexStatementResponse>".utf8))
        == .notAStatement)
    #expect(failure(Data("<FlexQueryResponse queryName=\"Hasala\" type=\"AF\"><FlexStatements count=\"0\" /></FlexQueryResponse>".utf8)) == .notAStatement)
    #expect(failure(Data("<FlexQueryResponse />".utf8)) == .notAStatement)
    #expect(failure(Data("<flexqueryresponse><FlexStatement toDate=\"20261009\" /></flexqueryresponse>".utf8)) == .notAStatement)
  }

  @Test("a document that declares entities or default values is not a Flex report, and nothing in it is expanded")
  func declarations() throws {
    func document(_ declarations: String, row: String = "") -> Data {
      Data(
        """
        <?xml version="1.0"?>
        <!DOCTYPE FlexQueryResponse [
        \(declarations)
        ]>
        <FlexQueryResponse><FlexStatements count="1"><FlexStatement toDate="20261009">
        <OpenPositions>\(row)</OpenPositions>
        </FlexStatement></FlexStatements></FlexQueryResponse>
        """.utf8)
    }
    func using(_ entity: String) -> String {
      position(["description": "&\(entity);"]).replacingOccurrences(of: "&amp;\(entity);", with: "&\(entity);")
    }
    // Entities that multiply: refused at the first declaration.
    let bomb = """
      <!ENTITY a "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">
      <!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">
      <!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;">
      """
    #expect(failure(document(bomb, row: using("c"))) == .notXML)
    #expect(failure(document("<!ENTITY units \"45\">", row: position())) == .notXML)
    // A default value would put a number into a row that has none.
    #expect(failure(document("<!ATTLIST OpenPosition position CDATA \"45\">", row: position(["position": nil]))) == .notXML)
    #expect(failure(document("<!ELEMENT OpenPosition EMPTY>", row: position())) == .notXML)
    // An entity from outside the document is never fetched. In a value it is not well formed, and
    // in text it stands for nothing.
    let outside = "<!ENTITY outside SYSTEM \"https://outside.invalid/positions.xml\">"
    #expect(failure(document(outside, row: using("outside"))) == .notXML)
    let ignored = try FlexStatementParser.parse(document(outside, row: "&outside;" + position()))
    #expect(ignored.positions.map(\.name) == ["NVIDIA CORP"])
    // A document type with no declarations changes nothing.
    let plain = Data("<!DOCTYPE FlexQueryResponse><FlexQueryResponse><FlexStatement toDate=\"20261009\" /></FlexQueryResponse>".utf8)
    #expect(try FlexStatementParser.parse(plain).asOf == day("2026-10-09"))
  }

  @Test("an error names a field of the report and nothing from the statement")
  func errorsAreContentFree() {
    let all: [FlexStatementError] =
      [.notXML, .notAStatement, .tooLarge]
      + Field.allCases.flatMap { [FlexStatementError.missingField($0), .badNumber($0), .badCurrency($0), .badDate($0)] }
    for error in all {
      let shown =
        String(describing: error) + String(reflecting: error) + error.localizedDescription + (error.field?.screenName ?? "")
        + (error.field?.section ?? "")
      #expect(!shown.contains("U0000000") && !shown.contains("NVDA") && !shown.contains("168"))
    }
    #expect(Field.position.rawValue == "OpenPosition.position")
    #expect(Field.endingCash.rawValue == "CashReportCurrency.endingCash")
    #expect(Field.levelOfDetail.rawValue == "OpenPosition.levelOfDetail")
    #expect(Field.allCases.allSatisfy { $0.rawValue.contains(".") })
  }

  @Test("an error gives its field, by the name and the section the Flex query editor shows")
  func fieldNames() {
    #expect(FlexStatementError.missingField(.costBasisMoney).field == .costBasisMoney)
    #expect(FlexStatementError.badNumber(.markPrice).field == .markPrice)
    #expect(FlexStatementError.badCurrency(.currency).field == .currency)
    #expect(FlexStatementError.badDate(.reportDate).field == .reportDate)
    #expect([FlexStatementError.notXML, .notAStatement, .tooLarge].allSatisfy { $0.field == nil })
    #expect(
      Field.allCases.map(\.screenName) == [
        "Symbol", "Currency", "Quantity", "Mark Price", "Multiplier", "Position Value", "Cost Basis Money", "Report Date",
        "Level of Detail", "Ending Cash", "To Date",
      ])
    #expect(Field.allCases.filter { $0.section == "Open Positions" }.count == 9)
    #expect(Field.endingCash.section == "Cash Report")
    // The statement's last day is no field the user ticks.
    #expect(Field.toDate.section == nil)
  }
}
