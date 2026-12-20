import CoreDomain
import CoreProjection
import CoreTime
import Foundation
import HasalaModels

/// The ids the store gave the holding and the events an investment edit adds, in the order it asked for
/// them. The store mints them when it patches the screen's state and hands them to the author, so each op
/// is written under the id the screen already shows.
nonisolated struct InvestmentIDs: Sendable, Equatable {
  private(set) var holdings: [String]
  private(set) var events: [String]

  init(holdings: [String] = [], events: [String] = []) {
    self.holdings = holdings
    self.events = events
  }

  /// Mints an id and keeps it for the author.
  mutating func mint(_ kind: InvestmentsEdit.NewID) -> String {
    let id = LiveLedgerStore.newInvestmentID(kind)
    switch kind {
    case .holding: holdings.append(id)
    case .event: events.append(id)
    }
    return id
  }

  /// The next id the store gave, oldest first. Nil when it gave no more.
  mutating func takeHolding() -> String? { holdings.isEmpty ? nil : holdings.removeFirst() }

  mutating func takeEvent() -> String? { events.isEmpty ? nil : events.removeFirst() }
}

// The seven investment edits as ops. Each one checks what `InvestmentsEdit.apply` checks, against the
// projection, and writes what that function did to the screen's state: the two must agree, and
// `LiveInvestmentsTests` pins them together. Where the check depends on the holding or the connection as
// it stands (the rule of contract 11.5, a removal being final), the author runs `InvestmentsEdit.apply`
// itself on the log's own state, so the two cannot drift.
nonisolated extension LedgerEditAuthor {
  func authorInvestment(_ edit: LedgerEdit, today: LocalDate, minted: InvestmentIDs) async throws {
    switch edit {
    case .addHolding(let draft): try await addHolding(draft, today: today, minted: minted)
    case .editHolding(let id, let facts): try await editHolding(id, facts)
    case .removeHolding(let id): try await removeHolding(id)
    case .addHoldingEvent(let id, let draft): try await addHoldingEvent(id, draft, today: today, minted: minted)
    case .voidHoldingEvent(let id): try await voidHoldingEvent(id, today: today)
    case .importBrokerStatement(let statement): try await importBrokerStatement(statement, today: today)
    case .removeBrokerConnection(let connection): try await removeBrokerConnection(connection, today: today)
    default: break
    }
  }

  /// What `InvestmentsEdit.apply` makes of the edit on the state the log holds now: `notFound` and its
  /// refusals as the author's own, and true when it changes anything. The ids it mints are thrown away.
  private func kitTakes(_ edit: LedgerEdit, today: LocalDate) throws -> Bool {
    let before = LedgerStateMapper.investments(try reader.investments())
    var after = before
    var minted = 0
    do throws(ActionError) {
      try InvestmentsEdit.apply(edit, to: &after, today: today) { _ in
        minted += 1
        return "check-\(minted)"
      }
    } catch .notFound {
      throw Failure.notFound
    } catch .refused(let why) {
      throw Failure.refused(why)
    } catch {
      throw Failure.refused("investments")
    }
    return after != before
  }

  /// `holding_set`, then the buy, then a mark when a price or a value for today was given. All three go
  /// in one build, so a refusal of any of them writes none.
  private func addHolding(_ d: HasalaModels.HoldingDraft, today: LocalDate, minted: InvestmentIDs) async throws {
    if d.refusal(today: today) != nil { throw Failure.refused("holding") }
    guard let holding = Self.holdingDraft(d.facts.normalized, active: true) else { throw Failure.refused("holding") }
    let bought = try Self.day(d.boughtOn)
    // The mark never sorts before the buy it prices.
    let marked = try Self.day(max(today, d.boughtOn))
    var ids = minted
    try await build { a throws(AuthorError) in
      let id = try Self.holdingID(&ids, a)
      try a.setHolding(id: id, holding)
      try a.setHoldingEvent(
        id: try Self.eventID(&ids, a),
        OpAuthor.HoldingEventDraft(holding: id, on: bought, kind: .buy, unitsMicro: d.unitsMicro, amountMinor: d.putInMinor))
      if let price = d.nowPriceMicro {
        try a.setHoldingEvent(
          id: try Self.eventID(&ids, a), OpAuthor.HoldingEventDraft(holding: id, on: marked, kind: .mark, priceMicro: price))
      } else if let value = d.nowValueMinor {
        try a.setHoldingEvent(
          id: try Self.eventID(&ids, a), OpAuthor.HoldingEventDraft(holding: id, on: marked, kind: .mark, valueMinor: value))
      }
    }
  }

  /// The last `holding_set` for an id wins whole, so the whole record goes again.
  private func editHolding(_ id: String, _ given: HoldingFacts) async throws {
    let rows = try reader.investments()
    guard let row = rows.holdings.first(where: { $0.id == id && $0.active }) else { throw Failure.notFound }
    if given.refusal != nil { throw Failure.refused("holding") }
    let facts = given.normalized
    // Its entries are amounts in the old currency, so a new one would restate them all.
    if facts.currency != row.currency, rows.events.contains(where: { $0.holding == id && !$0.void }) {
      throw Failure.refused("currency")
    }
    guard let draft = Self.holdingDraft(facts, active: true) else { throw Failure.refused("holding") }
    try await build { a throws(AuthorError) in try a.setHolding(id: id, draft) }
  }

  /// The record as it stands, with `active` false. Its events stay in the log.
  private func removeHolding(_ id: String) async throws {
    guard let row = try reader.investments().holdings.first(where: { $0.id == id && $0.active }) else {
      throw Failure.notFound
    }
    guard let draft = Self.holdingDraft(row, active: false) else { throw Failure.refused("holding") }
    try await build { a throws(AuthorError) in try a.setHolding(id: id, draft) }
  }

  /// The entry, once the holding as the log has it can take it (contract 11.5): a sold holding takes only
  /// a buy, a closed-for-good one nothing, and units go with a holding that counts them.
  private func addHoldingEvent(
    _ id: String, _ d: HasalaModels.HoldingEventDraft, today: LocalDate, minted: InvestmentIDs
  ) async throws {
    guard try reader.investments().holdings.contains(where: { $0.id == id && $0.active }) else { throw Failure.notFound }
    if d.refusal(today: today) != nil { throw Failure.refused("entry") }
    guard let draft = Self.eventDraft(id, d) else { throw Failure.refused("entry") }
    _ = try kitTakes(.addHoldingEvent(id, d), today: today)
    var ids = minted
    try await build { a throws(AuthorError) in try a.setHoldingEvent(id: try Self.eventID(&ids, a), draft) }
  }

  /// The event as it stands, with `void` true. The only entry an open holding counts is refused: the
  /// holding goes instead, as its page says.
  private func voidHoldingEvent(_ id: String, today: LocalDate) async throws {
    guard let row = try reader.investments().events.first(where: { $0.id == id && !$0.void }) else {
      throw Failure.notFound
    }
    guard let kind = OpAuthor.HoldingEventKind(rawValue: row.kind), let on = row.onDate else {
      throw Failure.refused("entry")
    }
    _ = try kitTakes(.voidHoldingEvent(id), today: today)
    let draft = OpAuthor.HoldingEventDraft(
      holding: row.holding, on: on, kind: kind, unitsMicro: row.unitsMicro, amountMinor: row.amountMinor,
      priceMicro: row.priceMicro, valueMinor: row.valueMinor, note: row.note, void: true)
    try await build { a throws(AuthorError) in try a.setHoldingEvent(id: id, draft) }
  }

  /// One `broker_statement`. A statement too large for one op keeps the positions worth most and folds
  /// the rest into one row, so no value is dropped.
  ///
  /// Nothing is written when the statement would change nothing the fold keeps (contract 11.3): a day
  /// older than the one kept, or any statement for a connection that was removed, since a removal is
  /// final. The screen's state was left alone for the same reasons.
  private func importBrokerStatement(_ statement: HasalaModels.BrokerStatement, today: LocalDate) async throws {
    guard !statement.connection.isEmpty else { throw Failure.notFound }
    guard statement.positions.count <= HasalaModels.BrokerStatement.maxPositions,
      statement.cash.count <= HasalaModels.BrokerStatement.maxCash, let draft = BrokerStatementFit.draft(statement)
    else { throw Failure.refused("statement") }
    guard try kitTakes(.importBrokerStatement(statement), today: today) else { return }
    do {
      try await build { a throws(AuthorError) in try a.setBrokerStatement(draft) }
    } catch AuthorError.opTooLarge {
      // No rates come with the statement, so only positions in its base currency can be folded.
      let rated = statement.positions.map { BrokerStatementFit.Rated(position: $0, baseRateMicro: nil) }
      var smaller = statement
      guard let fitted = BrokerStatementFit.fitted(rated, in: statement) else { throw Failure.refused("statement") }
      smaller.positions = fitted
      guard let refit = BrokerStatementFit.draft(smaller) else { throw Failure.refused("statement") }
      try await build { a throws(AuthorError) in try a.setBrokerStatement(refit) }
    }
  }

  /// A removed statement with no rows, the day of the statement it removes, and that statement's own id:
  /// it takes the kept statement's place and is the record that the connection is gone. A kept day later
  /// than tomorrow (this iPhone's clock went back) is written as today, a day the op takes.
  private func removeBrokerConnection(_ connection: String, today: LocalDate) async throws {
    guard let kept = try reader.investments().statements.first(where: { $0.connection == connection && !$0.removed })
    else { throw Failure.notFound }
    guard let broker = OpAuthor.Broker(rawValue: kept.broker), let had = kept.asOfDate else {
      throw Failure.refused("statement")
    }
    let tomorrow = try Self.day(today.adding(days: 1))
    let asOf = had <= tomorrow ? had : try Self.day(today)
    let draft = OpAuthor.BrokerStatementDraft(
      id: kept.id, connection: connection, broker: broker, label: kept.label, asOf: asOf, base: kept.base, removed: true)
    try await build { a throws(AuthorError) in try a.setBrokerStatement(draft) }
  }

  // MARK: Drafts

  /// The facts as a `holding_set`. Nil for a kind or an instrument the op does not know.
  static func holdingDraft(_ f: HoldingFacts, active: Bool) -> OpAuthor.HoldingDraft? {
    guard let kind = OpAuthor.HoldingKind(rawValue: f.kind.rawValue) else { return nil }
    var instrument: OpAuthor.HoldingInstrument?
    if let given = f.instrument {
      guard let known = OpAuthor.HoldingInstrument(rawValue: given.rawValue) else { return nil }
      instrument = known
    }
    return OpAuthor.HoldingDraft(
      name: f.name, kind: kind, currency: f.currency, place: f.place, symbol: f.symbol, market: f.market,
      instrument: instrument, capMinor: f.capMinor, discountBp: f.discountBP.map { Int64($0) }, note: f.note, active: active)
  }

  /// The holding as the projection has it, to write again whole.
  static func holdingDraft(_ row: HoldingRow, active: Bool) -> OpAuthor.HoldingDraft? {
    guard let kind = OpAuthor.HoldingKind(rawValue: row.kind) else { return nil }
    var instrument: OpAuthor.HoldingInstrument?
    if let given = row.instrument {
      guard let known = OpAuthor.HoldingInstrument(rawValue: given) else { return nil }
      instrument = known
    }
    return OpAuthor.HoldingDraft(
      name: row.name, kind: kind, currency: row.currency, place: row.place, symbol: row.symbol, market: row.market,
      instrument: instrument, capMinor: row.capMinor, discountBp: row.discountBp, note: row.note, active: active)
  }

  /// The entry as a `holding_event`. Nil for a kind or a day the op does not know.
  static func eventDraft(_ holding: String, _ d: HasalaModels.HoldingEventDraft) -> OpAuthor.HoldingEventDraft? {
    guard let kind = OpAuthor.HoldingEventKind(rawValue: d.kind.rawValue),
      let on = CivilDate(year: d.on.year, month: d.on.month, day: d.on.day)
    else { return nil }
    return OpAuthor.HoldingEventDraft(
      holding: holding, on: on, kind: kind, unitsMicro: d.unitsMicro, amountMinor: d.amountMinor,
      priceMicro: d.priceMicro, valueMinor: d.valueMinor, note: d.note.map(unixLines))
  }

  /// CR LF made LF, as the Kit keeps a note (`HoldingFacts.normalized`): the author refuses a CR, and the
  /// screen already shows the note without one. A CR on its own stays, and both refuse it.
  static func unixLines(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n") }

  private static func day(_ d: LocalDate) throws -> CivilDate {
    guard let c = CivilDate(year: d.year, month: d.month, day: d.day) else { throw Failure.refused("date") }
    return c
  }

  private static func holdingID(_ ids: inout InvestmentIDs, _ a: OpAuthor) throws(AuthorError) -> String {
    if let given = ids.takeHolding() { return given }
    return try a.newHoldingID()
  }

  private static func eventID(_ ids: inout InvestmentIDs, _ a: OpAuthor) throws(AuthorError) -> String {
    if let given = ids.takeEvent() { return given }
    return try a.newHoldingEventID()
  }
}
