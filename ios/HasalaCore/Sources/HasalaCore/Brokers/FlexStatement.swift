import CoreTime

// What the app keeps of an Interactive Brokers Flex report: where the positions and the cash
// stood at one day's close. It holds no account identifier of any kind. The report names the
// account on almost every element, and the parser reads none of those attributes.
//
// Money is in minor units (hundredths of the currency), units and prices in micro units
// (millionths). The worth of a position, in minor units of its currency, is
// unitsMicro × priceMicro / 10^10.
public struct FlexStatement: Sendable, Equatable {
  /// The day the figures are for: the greatest report date among the positions, else the
  /// statement's last day. A report broken out by day gives its latest day only.
  public var asOf: CivilDate
  /// The account's base currency; the first account's when the report covers several.
  public var base: String
  /// One per instrument, in the order the report lists them. Several accounts are added up.
  public var positions: [Position]
  /// One per currency with a balance, in the order the report lists them. Several accounts are
  /// added up. When an account's cash report gives no balance by currency, its total in the base
  /// currency stands for them.
  public var cash: [Cash]

  public init(asOf: CivilDate, base: String, positions: [Position] = [], cash: [Cash] = []) {
    self.asOf = asOf
    self.base = base
    self.positions = positions
    self.cash = cash
  }

  public struct Position: Sendable, Equatable {
    /// Stable for this instrument from one statement to the next, and one per position: IBKR's
    /// contract id (`conid`) when the report has it, else the symbol, a dot and the market, else
    /// the symbol alone. When two positions would share a key (one symbol in two currencies, in a
    /// report with no contract ids), each gets a dot and its currency after it. The text is the
    /// report's own and can be of any length.
    public var key: String
    public var symbol: String
    /// IBKR's description; the symbol when it gave none.
    public var name: String
    /// The listing exchange, when the report has it.
    public var market: String?
    public var asset: Asset
    public var currency: String
    /// Negative for a short position.
    public var unitsMicro: Int64
    /// What one unit is worth in `currency`. For a share it is the mark price. For a contract
    /// with a multiplier it is the mark price times the multiplier, and for a bond it is the price
    /// of one unit of face value, so that units × price is the broker's own value of the position,
    /// as near as a price in millionths can say it: within units × 0.0000005 of the broker's
    /// figure, which for a large count of cheap units can be more than a cent.
    public var priceMicro: Int64
    /// The cost basis in `currency`. Negative for a short position.
    public var costMinor: Int64
    /// How much of the statement's base currency one unit of `currency` is, in millionths, as the
    /// report gives it (`fxRateToBase`). nil when the report does not say, or says it for an
    /// account with another base currency.
    public var baseRateMicro: Int64?
    /// True when IBKR files the row under cash or forex (asset category `CASH`, `FX` or
    /// `FOREX`): a currency balance or a currency pair, not an instrument. The cash report
    /// already counts that money, so a statement leaves such a row out. Its `asset` is `other`.
    public var isCash: Bool
    /// True for a contract whose gains and losses settle into cash as they happen: a future
    /// (`FUT`), a CFD (`CFD`, `FXCFD`) or a futures-style option (`FSOPT`, `FSFOP`). Units × price
    /// is then the notional, not what the position is worth, and the cash report already counts
    /// the money. The app leaves such a row out of what it writes, and counts it so it can say how
    /// many it left out. Its `asset` is still the one its class gives (`future`, `other`, `option`).
    ///
    /// Because such a row is never written, a blank cost basis is read as 0 and a negative mark
    /// price (a future can settle below zero) as a price of 0, rather than making the report
    /// unreadable. The same goes for a cash row.
    public var isLeftOut: Bool

    public init(
      key: String, symbol: String, name: String, market: String? = nil, asset: Asset, currency: String, unitsMicro: Int64,
      priceMicro: Int64, costMinor: Int64, baseRateMicro: Int64? = nil, isCash: Bool = false, isLeftOut: Bool = false
    ) {
      self.key = key
      self.symbol = symbol
      self.name = name
      self.market = market
      self.asset = asset
      self.currency = currency
      self.unitsMicro = unitsMicro
      self.priceMicro = priceMicro
      self.costMinor = costMinor
      self.baseRateMicro = baseRateMicro
      self.isCash = isCash
      self.isLeftOut = isLeftOut
    }
  }

  public struct Cash: Sendable, Equatable {
    public var currency: String
    /// Negative when the account owes this currency.
    public var amountMinor: Int64

    public init(currency: String, amountMinor: Int64) {
      self.currency = currency
      self.amountMinor = amountMinor
    }
  }

  /// The raw values are the ones a `broker_statement` op carries.
  public enum Asset: String, Sendable, Equatable, CaseIterable {
    case stock, fund, bond, option, future, crypto, other
  }
}

/// Why a report could not be read. A case names a field of the report at most, never a value from
/// it, so an error can be shown or logged without giving anything of the statement away.
public enum FlexStatementError: Error, Sendable, Equatable {
  /// The bytes are not XML: the Flex query is set to another format (CSV or text), or the
  /// download is damaged.
  case notXML
  /// XML, but not a Flex report with a statement in it.
  case notAStatement
  /// Larger than any Flex report: over 16 MiB, or with one tag over 16 KiB. It is refused before
  /// anything in it is parsed.
  case tooLarge
  /// A row has no value for a field the app needs: the Flex query leaves that field out.
  case missingField(Field)
  /// A field the app keeps holds something that is not a number, or a number it cannot hold.
  case badNumber(Field)
  /// A position's currency is not a three-letter code.
  case badCurrency(Field)
  /// No day could be read for the statement. Dates must be yyyyMMdd or yyyy-MM-dd.
  case badDate(Field)

  /// The field the error names; nil when it names none.
  public var field: Field? {
    switch self {
    case .missingField(let f), .badNumber(let f), .badCurrency(let f), .badDate(let f): f
    case .notXML, .notAStatement, .tooLarge: nil
    }
  }

  /// A field of the report, as Element.attribute. Each is noted with the name Interactive Brokers
  /// gives it in the Flex query editor, which is what the user ticks there (`screenName`), and the
  /// section it is in (`section`).
  public enum Field: String, Sendable, Equatable, CaseIterable {
    /// Open Positions: "Symbol".
    case symbol = "OpenPosition.symbol"
    /// Open Positions: "Currency".
    case currency = "OpenPosition.currency"
    /// Open Positions: "Quantity".
    case position = "OpenPosition.position"
    /// Open Positions: "Mark Price".
    case markPrice = "OpenPosition.markPrice"
    /// Open Positions: "Multiplier".
    case multiplier = "OpenPosition.multiplier"
    /// Open Positions: "Position Value".
    case positionValue = "OpenPosition.positionValue"
    /// Open Positions: "Cost Basis Money".
    case costBasisMoney = "OpenPosition.costBasisMoney"
    /// Open Positions: "Report Date". The query's date format must be yyyyMMdd or yyyy-MM-dd.
    case reportDate = "OpenPosition.reportDate"
    /// Open Positions: "Level of Detail". Missing when one statement lists an instrument more
    /// than once and no row says whether it is the summary or a lot: the query has both Summary
    /// and Lot on without this field, and adding the rows up would count each holding twice.
    case levelOfDetail = "OpenPosition.levelOfDetail"
    /// Cash Report: "Ending Cash".
    case endingCash = "CashReportCurrency.endingCash"
    /// The statement's own last day. The query's date format must be yyyyMMdd or yyyy-MM-dd.
    case toDate = "FlexStatement.toDate"

    /// The field's name in the Flex query editor, as the user ticks it: "Cost Basis Money".
    public var screenName: String {
      switch self {
      case .symbol: "Symbol"
      case .currency: "Currency"
      case .position: "Quantity"
      case .markPrice: "Mark Price"
      case .multiplier: "Multiplier"
      case .positionValue: "Position Value"
      case .costBasisMoney: "Cost Basis Money"
      case .reportDate: "Report Date"
      case .levelOfDetail: "Level of Detail"
      case .endingCash: "Ending Cash"
      case .toDate: "To Date"
      }
    }

    /// The section of the Flex query the field is ticked in: "Open Positions" or "Cash Report".
    /// nil for the statement's own last day, which is no field the user can tick: when it cannot
    /// be read, the query's date format is the thing to check.
    public var section: String? {
      switch self {
      case .symbol, .currency, .position, .markPrice, .multiplier, .positionValue, .costBasisMoney, .reportDate,
        .levelOfDetail:
        "Open Positions"
      case .endingCash: "Cash Report"
      case .toDate: nil
      }
    }
  }
}
