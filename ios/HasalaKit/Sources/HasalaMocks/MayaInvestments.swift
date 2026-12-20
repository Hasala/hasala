import HasalaModels

/// Maya's investments: one broker statement, three UAE shares she prices herself, a SAFE and a stake in a
/// private company. The two private companies are made up, and so is every figure.
public enum MayaInvestments {
  public static let connection = "ibkr-1"
  public static let asOf = LocalDate(2026, 10, 9)

  /// The statement a mock broker connection imports.
  public static let statement = BrokerStatement(
    id: "stmt-ibkr-1", connection: connection, broker: "ibkr", label: "Interactive Brokers", asOf: asOf, base: "USD",
    positions: [
      BrokerPosition(
        key: "NVDA.NASDAQ", symbol: "NVDA", name: "Nvidia", market: "NASDAQ", asset: "stock", currency: "USD",
        unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 5_445_00),
      BrokerPosition(
        key: "AAPL.NASDAQ", symbol: "AAPL", name: "Apple", market: "NASDAQ", asset: "stock", currency: "USD",
        unitsMicro: 30_000_000, priceMicro: 246_000_000, costMinor: 5_850_00),
      BrokerPosition(
        key: "VOO.ARCA", symbol: "VOO", name: "Vanguard S&P 500", market: "ARCA", asset: "fund", currency: "USD",
        unitsMicro: 9_000_000, priceMicro: 604_000_000, costMinor: 4_932_00),
    ],
    cash: [BrokerCash(currency: "AED", amountMinor: 1_086_64)])

  public static let emaar: HoldingID = "h-emaar"
  public static let salik: HoldingID = "h-salik"
  public static let fab: HoldingID = "h-fab"
  public static let qamar: HoldingID = "h-qamar"
  public static let lumen: HoldingID = "h-lumen"

  public static let holdings: [Holding] = [
    Holding(
      id: emaar,
      facts: HoldingFacts(
        name: "Emaar Properties", kind: .listed, currency: "AED", symbol: "EMAAR", market: "DFM", instrument: .shares),
      order: 0),
    Holding(
      id: salik,
      facts: HoldingFacts(
        name: "Salik", kind: .listed, currency: "AED", symbol: "SALIK", market: "DFM", instrument: .shares),
      order: 1),
    Holding(
      id: fab,
      facts: HoldingFacts(
        name: "First Abu Dhabi Bank", kind: .listed, currency: "AED", symbol: "FAB", market: "ADX", instrument: .shares),
      order: 2),
    Holding(
      id: qamar,
      facts: HoldingFacts(
        name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe, capMinor: 8_000_000_00,
        discountBP: 2_000),
      order: 3),
    Holding(
      id: lumen,
      facts: HoldingFacts(
        name: "Lumen Data", kind: .privateCompany, currency: "USD", place: "Pre-IPO broker", instrument: .shares),
      order: 4),
  ]

  public static let events: [HoldingEvent] = [
    buy("e-emaar-buy", emaar, LocalDate(2025, 2, 3), units: 1_200_000_000, amount: 12_240_00, order: 0),
    price("e-emaar-mark", emaar, asOf, 13_450_000, order: 1),
    buy("e-salik-buy", salik, LocalDate(2025, 6, 18), units: 2_500_000_000, amount: 15_125_00, order: 2),
    price("e-salik-mark", salik, asOf, 5_620_000, order: 3),
    buy("e-fab-buy", fab, LocalDate(2024, 9, 22), units: 800_000_000, amount: 12_080_00, order: 4),
    price("e-fab-mark", fab, asOf, 16_900_000, order: 5),
    buy("e-qamar-buy", qamar, LocalDate(2025, 3, 14), units: nil, amount: 10_000_00, order: 6),
    HoldingEvent(
      id: "e-qamar-mark", holding: qamar, on: LocalDate(2026, 3, 14), kind: .mark, valueMinor: 10_000_00, order: 7),
    buy("e-lumen-buy", lumen, LocalDate(2024, 8, 20), units: 60_000_000, amount: 5_550_00, order: 8),
    price("e-lumen-mark", lumen, LocalDate(2025, 12, 12), 150_000_000, order: 9),
  ]

  public static let state = InvestmentsState(holdings: holdings, events: events, statements: [statement])

  public static func apply(to s: inout LedgerState) {
    s.investments = state
  }

  static func buy(
    _ id: HoldingEventID, _ holding: HoldingID, _ on: LocalDate, units: Int64?, amount: Int64, order: Int
  ) -> HoldingEvent {
    HoldingEvent(id: id, holding: holding, on: on, kind: .buy, unitsMicro: units, amountMinor: amount, order: order)
  }

  static func price(
    _ id: HoldingEventID, _ holding: HoldingID, _ on: LocalDate, _ micro: Int64, order: Int
  ) -> HoldingEvent {
    HoldingEvent(id: id, holding: holding, on: on, kind: .mark, priceMicro: micro, order: order)
  }
}
