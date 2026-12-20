import CoreProjection
import CoreTime
import Foundation
import HasalaModels

// Investments as the projection holds them, in the shape the screens read. Nothing is added up here:
// worth and totals are the Kit engine's. Money stays in minor units and units and prices in millionths.
nonisolated extension LedgerStateMapper {
  /// The reader's lists are in log order, so a row's place in its list is its order. A removed holding, a
  /// void event and a removed connection come through marked as such: the engine leaves them out.
  static func investments(_ rows: InvestmentRows) -> InvestmentsState {
    InvestmentsState(
      holdings: rows.holdings.enumerated().compactMap { holding($0.element, order: $0.offset) },
      events: rows.events.enumerated().compactMap { event($0.element, order: $0.offset) },
      statements: rows.statements.compactMap(statement))
  }

  /// Nil for a kind this build does not know. The fold lets through only the kinds it knows, so that is a
  /// row from a newer schema, and it is left out rather than shown as something it is not.
  static func holding(_ row: CoreProjection.HoldingRow, order: Int) -> Holding? {
    guard let kind = HoldingKind(rawValue: row.kind) else { return nil }
    let facts = HoldingFacts(
      name: row.name, kind: kind, currency: row.currency, place: row.place, symbol: row.symbol, market: row.market,
      instrument: row.instrument.flatMap(HoldingInstrument.init(rawValue:)), capMinor: row.capMinor,
      discountBP: row.discountBp.map { Int(clamping: $0) }, note: row.note)
    return Holding(id: row.id, facts: facts, active: row.active, order: order)
  }

  /// An event's day can be as early as 1900 (contract 11.2), so it is read with the event's own range.
  static func event(_ row: HoldingEventRow, order: Int) -> HoldingEvent? {
    guard let kind = HoldingEventKind(rawValue: row.kind), let on = row.onDate else { return nil }
    return HoldingEvent(
      id: row.id, holding: row.holding, on: local(on), kind: kind, unitsMicro: row.unitsMicro,
      amountMinor: row.amountMinor, priceMicro: row.priceMicro, valueMinor: row.valueMinor, note: row.note,
      void: row.void, order: order)
  }

  static func statement(_ row: BrokerStatementRow) -> BrokerStatement? {
    guard let asOf = row.asOfDate else { return nil }
    return BrokerStatement(
      id: row.id, connection: row.connection, broker: row.broker, label: row.label, asOf: local(asOf),
      base: row.base,
      positions: row.positions.map { p in
        BrokerPosition(
          key: p.key, symbol: p.symbol, name: p.name, market: p.market, asset: p.asset, currency: p.currency,
          unitsMicro: p.unitsMicro, priceMicro: p.priceMicro, costMinor: p.costMinor)
      },
      cash: row.cash.map { BrokerCash(currency: $0.currency, amountMinor: $0.amountMinor) }, removed: row.removed)
  }
}
