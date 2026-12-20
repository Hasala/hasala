import CoreBrokers
import CoreTime
import Foundation
import HasalaModels

/// A Flex report as the statement Hasala keeps of it.
///
/// What comes out names no account and no holder: the parser never reads those, and nothing here adds
/// any. A report this cannot turn into a statement is `.unreadable`. When the report lacks a field the
/// query should have ticked, the failure names that field as the broker's query editor does, which says
/// nothing of the report itself.
nonisolated enum FlexImport {
  /// What one report gives: the day, the rows, and how many futures and CFD positions were left out.
  struct Mapped: Sendable, Equatable {
    var asOf: LocalDate
    var base: String
    var positions: [BrokerPosition]
    var cash: [BrokerCash]
    /// Futures, CFDs and futures-style options are not counted: their gains and losses settle into cash,
    /// which the cash rows show.
    var leftOut: Int
  }

  /// Why a fetch failed, in the words the screens have.
  static func failure(_ error: FlexError) -> BrokerFailure {
    switch error {
    case .tokenExpired: .tokenExpired
    case .tokenInvalid: .tokenInvalid
    case .queryInvalid: .queryInvalid
    case .ipRestricted: .ipRestricted
    case .refused: .refused
    case .notReady: .notReady
    case .rateLimited: .rateLimited
    case .server, .network: .noAnswer
    case .malformed: .unreadable()
    }
  }

  /// Why a report could not be read. Only a field the query leaves out is named: a field in a section the
  /// person can tick it in. Anything else gets the general words.
  static func failure(_ error: FlexStatementError) -> BrokerFailure {
    guard case .missingField(let field) = error, let section = field.section else { return .unreadable() }
    return .unreadable(missing: BrokerReportField(name: field.screenName, section: section))
  }

  /// Fetches the report, reads it and maps it, all in one place so the report's bytes never leave it:
  /// what comes back is the mapped statement or a plain failure. Call it off the main actor.
  static func load(
    _ client: FlexClient, token: String, queryID: String, today: CivilDate?
  ) async -> Result<Mapped, BrokerFailure> {
    let data: Data
    do throws(FlexError) {
      data = try await client.fetch(token: token, queryID: queryID)
    } catch {
      return .failure(failure(error))
    }
    let report: FlexStatement
    do throws(FlexStatementError) {
      report = try FlexStatementParser.parse(data)
    } catch {
      return .failure(failure(error))
    }
    guard let today else { return .failure(.unreadable()) }
    do throws(BrokerFailure) {
      return .success(try map(report, today: today))
    } catch {
      return .failure(error)
    }
  }

  /// - A position of nothing, and a row the broker files under cash or forex, is dropped: the cash rows
  ///   already count that money.
  /// - Futures, CFDs and futures-style options are left out and counted.
  /// - Every key fits the op and is used once.
  /// - More positions than one op carries are folded into one row, smallest first.
  /// - A balance of nothing is dropped. More than 20 balances cannot be kept.
  /// - A day before 2000 or later than tomorrow is not a statement the op can carry.
  ///
  /// `label` is the name the statement will carry; it counts towards the size of the op.
  static func map(_ report: FlexStatement, today: CivilDate, label: String = BrokerCopy.name) throws(BrokerFailure) -> Mapped {
    guard let tomorrow = today.adding(days: 1), report.asOf <= tomorrow, CivilDate.wireYears.contains(report.asOf.year),
      isCurrency(report.base)
    else { throw .unreadable() }
    let asOf = LocalDate(report.asOf.year, report.asOf.month, report.asOf.day)

    var leftOut = 0
    var keys = BrokerStatementFit.Keys()
    var rated: [BrokerStatementFit.Rated] = []
    for p in report.positions {
      if p.unitsMicro == 0 || p.isCash { continue }
      if p.isLeftOut {
        leftOut += 1
        continue
      }
      let position = BrokerPosition(
        key: keys.key(for: p.key), symbol: p.symbol, name: p.name, market: p.market, asset: p.asset.rawValue,
        currency: p.currency, unitsMicro: p.unitsMicro, priceMicro: p.priceMicro, costMinor: p.costMinor)
      // What the op would refuse is refused here, so a statement that maps can always be written.
      guard p.priceMicro >= 0, isCurrency(p.currency), let written = BrokerStatementFit.written(position),
        !written.symbol.isEmpty
      else { throw .unreadable() }
      rated.append(BrokerStatementFit.Rated(position: written, baseRateMicro: p.baseRateMicro))
    }

    var cash: [BrokerCash] = []
    for c in report.cash where c.amountMinor != 0 {
      guard isCurrency(c.currency) else { throw .unreadable() }
      // The parser gives one balance for a currency. Two would be two rows with one name, so they are added.
      if let i = cash.firstIndex(where: { $0.currency == c.currency }) {
        let (sum, overflow) = cash[i].amountMinor.addingReportingOverflow(c.amountMinor)
        if overflow { throw .unreadable() }
        cash[i].amountMinor = sum
      } else {
        cash.append(BrokerCash(currency: c.currency, amountMinor: c.amountMinor))
      }
    }
    cash.removeAll { $0.amountMinor == 0 }
    guard cash.count <= BrokerStatement.maxCash else { throw .unreadable() }

    // Measured with the longest ids an op can hold, so the statement fits whatever its ids turn out to be.
    let longest = String(repeating: "0", count: 64)
    let shell = BrokerStatement(
      id: longest, connection: longest, broker: LiveBrokerConnector.broker, label: label, asOf: asOf, base: report.base,
      cash: cash)
    guard let positions = BrokerStatementFit.fitted(rated, in: shell) else { throw .unreadable() }
    return Mapped(asOf: asOf, base: report.base, positions: positions, cash: cash, leftOut: leftOut)
  }

  /// A currency as an op carries one: three capital letters.
  private static func isCurrency(_ code: String) -> Bool {
    code.utf8.count == 3 && code.utf8.allSatisfy { $0 >= 0x41 && $0 <= 0x5a }
  }
}
