import CoreDomain
import CoreJSON
import CoreProjection
import CoreStore
import CoreTime
import Foundation
import HasalaMocks
import HasalaModels
import Testing

@testable import Hasala

// The live store's investments: reader rows mapped to the Kit state, the seven edits written as ops, and
// the optimistic patch. The private companies are made up, and so is every figure.
@MainActor
@Suite("Live investments")
struct LiveInvestmentsTests {
  typealias Mapper = LiveLedgerMapperTests

  final class Flag {
    var raised = false
  }

  struct Live {
    let a: Mapper.Account
    let author: LedgerEditAuthor
    let store: LiveLedgerStore
    let failed: Flag

    var investments: InvestmentsState { store.state.investments }

    /// What the log gives back: the ops folded and projected, read through the mapper.
    func mapped() throws -> InvestmentsState { LedgerStateMapper.investments(try a.projection.reader.investments()) }

    func pending() throws -> [PendingOp] { try a.context.store.pendingOps() }

    /// The ops written since there were `count` of them.
    func written(since count: Int) throws -> [PendingOp] { Array(try pending().dropFirst(count)) }
  }

  static let today = MayaLedger.now.date

  static func live() async throws -> Live {
    let a = try Mapper.account()
    for b in try await Mapper.seed(a) { try await a.outbox.enqueue(b.ops) }
    try await a.observer.reproject()
    let author = LedgerEditAuthor(observer: a.observer, outbox: a.outbox)
    let store = LiveLedgerStore(
      reader: a.projection.reader, author: author, profile: Mapper.context().profile,
      prefs: DevicePrefsStore(defaults: try #require(UserDefaults(suiteName: "live.investments.tests"))),
      clock: { MayaLedger.now })
    await store.reload()
    let failed = Flag()
    store.onWriteFailed = { failed.raised = true }
    return Live(a: a, author: author, store: store, failed: failed)
  }

  /// Applies the edit and holds the two paths together: what the patch showed at once is what the ops give
  /// back once they are authored, folded, projected and mapped.
  @discardableResult
  static func pin(_ l: Live, _ edit: LedgerEdit, _ at: SourceLocation = #_sourceLocation) async throws -> UndoToken? {
    let token = try l.store.apply(edit)
    let patched = l.investments
    await l.store.writesFinished()
    #expect(!l.failed.raised, sourceLocation: at)
    #expect(try l.mapped() == patched, sourceLocation: at)
    #expect(l.investments == patched, sourceLocation: at)
    return token
  }

  static func payload(_ op: PendingOp) throws -> JSONObject { try LiveCurrencyTests.payload(op) }

  static let shares = HoldingDraft(
    facts: HoldingFacts(name: "Emaar Properties", kind: .listed, currency: "AED", symbol: "EMAAR", market: "DFM", instrument: .shares),
    boughtOn: LocalDate(2026, 3, 2), putInMinor: 12_240_00, unitsMicro: 1_200_000_000, nowPriceMicro: 13_450_000)

  static let safe = HoldingDraft(
    facts: HoldingFacts(
      name: "Qamar Labs", kind: .startup, currency: "USD", place: "Fig Tree Angels", instrument: .safe,
      capMinor: 8_000_000_00, discountBP: 2_000, note: "Seed round"),
    boughtOn: LocalDate(2025, 3, 14), putInMinor: 10_000_00)

  // MARK: The mapper

  @Test func theMapperCarriesEveryRowAndItsPlaceIsItsOrder() {
    let rows = InvestmentRows(
      holdings: [
        CoreProjection.HoldingRow(
          id: "hd_1", name: "Qamar Labs", kind: "startup", currency: "USD", place: "Fig Tree Angels", instrument: "safe",
          capMinor: 8_000_000_00, discountBp: 2_000, note: "Seed round", active: true, firstSeq: 12),
        CoreProjection.HoldingRow(
          id: "hd_2", name: "Emaar Properties", kind: "listed", currency: "AED", symbol: "EMAAR", market: "DFM",
          instrument: "shares", active: false, firstSeq: 40),
        CoreProjection.HoldingRow(id: "hd_3", name: "Lumen Data", kind: "private", currency: "USD", active: true, firstSeq: 41),
      ],
      events: [
        HoldingEventRow(id: "he_1", holding: "hd_1", on: "2025-03-14", kind: "buy", amountMinor: 10_000_00, void: false, seq: 13),
        HoldingEventRow(
          id: "he_2", holding: "hd_2", on: "2026-03-02", kind: "buy", unitsMicro: 1_200_000_000, amountMinor: 12_240_00,
          note: "First lot", void: false, seq: 41),
        HoldingEventRow(id: "he_3", holding: "hd_2", on: "2026-10-09", kind: "mark", priceMicro: 13_450_000, void: true, seq: 42),
        HoldingEventRow(id: "he_4", holding: "hd_1", on: "2026-03-14", kind: "mark", valueMinor: 10_000_00, void: false, seq: 50),
      ],
      statements: [
        BrokerStatementRow(
          connection: "bc_1", id: "bs_1", broker: "ibkr", label: "Interactive Brokers", asOf: "2026-10-09", base: "USD",
          removed: false, seq: 60,
          positions: [
            BrokerPositionRow(
              key: "700001", symbol: "NVDA", name: "NVIDIA CORP", market: "NASDAQ", asset: "stock", currency: "USD",
              unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 5_445_00),
            BrokerPositionRow(
              key: "700005", symbol: "EXM 270115C0010", name: "EXM 15JAN27 100 C", asset: "option", currency: "USD",
              unitsMicro: -2_000_000, priceMicro: 174_120_000, costMinor: -501_05),
          ],
          cash: [BrokerCashRow(currency: "AED", amountMinor: 1_086_64), BrokerCashRow(currency: "EUR", amountMinor: -250_01)]),
        BrokerStatementRow(
          connection: "bc_0", id: "bs_0", broker: "ibkr", label: "Interactive Brokers", asOf: "2026-08-03", base: "USD",
          removed: true, seq: 70),
      ])

    let state = LedgerStateMapper.investments(rows)
    #expect(
      state.holdings == [
        Holding(
          id: "hd_1",
          facts: HoldingFacts(
            name: "Qamar Labs", kind: .startup, currency: "USD", place: "Fig Tree Angels", instrument: .safe,
            capMinor: 8_000_000_00, discountBP: 2_000, note: "Seed round"),
          active: true, order: 0),
        Holding(
          id: "hd_2",
          facts: HoldingFacts(
            name: "Emaar Properties", kind: .listed, currency: "AED", symbol: "EMAAR", market: "DFM", instrument: .shares),
          active: false, order: 1),
        Holding(id: "hd_3", facts: HoldingFacts(name: "Lumen Data", kind: .privateCompany, currency: "USD"), active: true, order: 2),
      ])
    #expect(
      state.events == [
        HoldingEvent(id: "he_1", holding: "hd_1", on: LocalDate(2025, 3, 14), kind: .buy, amountMinor: 10_000_00, order: 0),
        HoldingEvent(
          id: "he_2", holding: "hd_2", on: LocalDate(2026, 3, 2), kind: .buy, unitsMicro: 1_200_000_000,
          amountMinor: 12_240_00, note: "First lot", order: 1),
        HoldingEvent(
          id: "he_3", holding: "hd_2", on: LocalDate(2026, 10, 9), kind: .mark, priceMicro: 13_450_000, void: true, order: 2),
        HoldingEvent(id: "he_4", holding: "hd_1", on: LocalDate(2026, 3, 14), kind: .mark, valueMinor: 10_000_00, order: 3),
      ])
    #expect(
      state.statements == [
        BrokerStatement(
          id: "bs_1", connection: "bc_1", broker: "ibkr", label: "Interactive Brokers", asOf: LocalDate(2026, 10, 9),
          base: "USD",
          positions: [
            BrokerPosition(
              key: "700001", symbol: "NVDA", name: "NVIDIA CORP", market: "NASDAQ", asset: "stock", currency: "USD",
              unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 5_445_00),
            BrokerPosition(
              key: "700005", symbol: "EXM 270115C0010", name: "EXM 15JAN27 100 C", asset: "option", currency: "USD",
              unitsMicro: -2_000_000, priceMicro: 174_120_000, costMinor: -501_05),
          ],
          cash: [BrokerCash(currency: "AED", amountMinor: 1_086_64), BrokerCash(currency: "EUR", amountMinor: -250_01)]),
        BrokerStatement(
          id: "bs_0", connection: "bc_0", broker: "ibkr", label: "Interactive Brokers", asOf: LocalDate(2026, 8, 3),
          base: "USD", removed: true),
      ])
    #expect(state.liveStatements.map(\.connection) == ["bc_1"])
    #expect(LedgerStateMapper.investments(.empty) == .empty)
  }

  @Test func theMapperLeavesOutARowItCannotRead() {
    let rows = InvestmentRows(
      holdings: [
        CoreProjection.HoldingRow(id: "hd_1", name: "Lumen Data", kind: "warrant", currency: "USD", active: true, firstSeq: 1),
        CoreProjection.HoldingRow(
          id: "hd_2", name: "Qamar Labs", kind: "startup", currency: "USD", instrument: "token", active: true, firstSeq: 2),
      ],
      events: [
        HoldingEventRow(id: "he_1", holding: "hd_2", on: "2025-03-14", kind: "split", void: false, seq: 3),
        HoldingEventRow(id: "he_2", holding: "hd_2", on: "14 March", kind: "buy", amountMinor: 1, void: false, seq: 4),
        HoldingEventRow(id: "he_3", holding: "hd_2", on: "2025-03-14", kind: "buy", amountMinor: 1, void: false, seq: 5),
      ],
      statements: [
        BrokerStatementRow(
          connection: "bc_1", id: "bs_1", broker: "ibkr", label: "Interactive Brokers", asOf: "yesterday", base: "USD",
          removed: false, seq: 6)
      ])
    let state = LedgerStateMapper.investments(rows)
    // A kind from a newer build is not shown as something it is not. An instrument it does not know is no
    // instrument, and the holding stays.
    #expect(state.holdings.map(\.id) == ["hd_2"] && state.holdings.first?.facts.instrument == nil)
    #expect(state.holdings.map(\.order) == [1])
    #expect(state.events.map(\.id) == ["he_3"] && state.events.map(\.order) == [2])
    #expect(state.statements.isEmpty)
  }

  // MARK: The patch

  @Test func thePatchIsTheFunctionTheMockUses() throws {
    let state = Scenario.maya.state
    let mark = try #require(state.investments.events.first { $0.holding == MayaInvestments.emaar && $0.kind == .mark })
    var newer = MayaInvestments.statement
    newer.id = "stmt-ibkr-2"
    // Tomorrow is the latest day a statement can carry.
    newer.asOf = LocalDate(2026, 10, 11)
    newer.positions.removeLast()
    var renamed = try #require(state.investments.holding(MayaInvestments.salik)).facts
    renamed.name = "Salik Company"
    let edits: [LedgerEdit] = [
      .addHolding(Self.shares), .addHolding(Self.safe), .editHolding(MayaInvestments.salik, renamed),
      .removeHolding(MayaInvestments.fab),
      .addHoldingEvent(MayaInvestments.lumen, HoldingEventDraft(on: Self.today, kind: .mark, priceMicro: 161_000_000)),
      .voidHoldingEvent(mark.id), .importBrokerStatement(newer), .removeBrokerConnection(MayaInvestments.connection),
    ]
    for edit in edits {
      var counts = (live: 0, kit: 0)
      var live = state
      let (title, inverses) = try LiveLedgerStore.patch(edit, &live, now: MayaLedger.now) { _ in
        counts.live += 1
        return "minted-\(counts.live)"
      }
      var kit = state.investments
      let want = try InvestmentsEdit.apply(edit, to: &kit, today: Self.today) { _ in
        counts.kit += 1
        return "minted-\(counts.kit)"
      }
      #expect(live.investments == kit && live.investments != state.investments)
      #expect(title == want && inverses.isEmpty)
      // Nothing else on the page moves.
      live.investments = state.investments
      #expect(live == state)
    }
    #expect(throws: ActionError.notFound) {
      var s = state
      _ = try LiveLedgerStore.patch(.removeHolding("hd_missing"), &s, now: MayaLedger.now)
    }
  }

  @Test func theIdsThePatchMintsAreTheAuthorsKind() {
    var ids = InvestmentIDs()
    let holding = ids.mint(.holding)
    let buy = ids.mint(.event)
    let mark = ids.mint(.event)
    #expect(holding.hasPrefix("hd_") && buy.hasPrefix("he_") && mark.hasPrefix("he_"))
    #expect([holding, buy, mark].allSatisfy { $0.utf8.count == 35 } && Set([holding, buy, mark]).count == 3)
    // The author takes them in the order the patch asked for them.
    #expect(ids.takeHolding() == holding && ids.takeHolding() == nil)
    #expect(ids.takeEvent() == buy && ids.takeEvent() == mark && ids.takeEvent() == nil)
  }

  // MARK: The pin, edit by edit

  @Test func addingAHoldingWritesItsRecordThenTheBuyThenTheMark() async throws {
    let l = try await Self.live()
    #expect(l.investments == .empty)
    let before = try l.pending().count
    let token = try await Self.pin(l, .addHolding(Self.shares))
    #expect(token?.title == "Added Emaar Properties")
    #expect(token.map(l.store.canUndo) == false)

    let ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["holding_set", "holding_event", "holding_event"])
    let holding = try #require(l.investments.holdings.first)
    #expect(holding.id.hasPrefix("hd_") && holding.id.utf8.count == 35)
    #expect(holding.facts == Self.shares.facts && holding.active && holding.order == 0)
    let events = l.investments.events
    #expect(events.map(\.kind) == [.buy, .mark] && events.map(\.order) == [0, 1])
    #expect(events.allSatisfy { $0.holding == holding.id && $0.id.hasPrefix("he_") && !$0.void })
    #expect(events.first?.on == LocalDate(2026, 3, 2) && events.first?.amountMinor == 12_240_00)
    #expect(events.first?.unitsMicro == 1_200_000_000)
    #expect(events.last?.on == Self.today && events.last?.priceMicro == 13_450_000 && events.last?.valueMinor == nil)

    // The ops are written under the ids the screen already showed.
    let payloads = try ops.map(Self.payload)
    #expect(payloads.first?["id"]?.stringValue == holding.id)
    #expect(payloads.dropFirst().map { $0["id"]?.stringValue } == events.map(\.id))
    #expect(payloads.dropFirst().map { $0["holding"]?.stringValue } == [holding.id, holding.id])
    #expect(payloads.dropFirst().map { $0["kind"]?.stringValue } == ["buy", "mark"])
  }

  @Test func aHoldingWithNoPriceForTodayGetsNoMark() async throws {
    let l = try await Self.live()
    let before = try l.pending().count
    try await Self.pin(l, .addHolding(Self.safe))
    #expect(try l.written(since: before).map(\.opType) == ["holding_set", "holding_event"])
    #expect(l.investments.holdings.map(\.facts) == [Self.safe.facts])
    #expect(l.investments.events.map(\.kind) == [.buy])
    #expect(l.investments.events.first?.unitsMicro == nil && l.investments.events.first?.amountMinor == 10_000_00)
  }

  @Test func aValueForTodayIsAMarkDatedToday() async throws {
    let l = try await Self.live()
    let stake = HoldingDraft(
      facts: HoldingFacts(name: "Lumen Data", kind: .privateCompany, currency: "USD", instrument: .shares),
      boughtOn: LocalDate(2024, 8, 20), putInMinor: 40_000_00, nowValueMinor: 46_000_00)
    try await Self.pin(l, .addHolding(stake))
    let mark = try #require(l.investments.events.last)
    #expect(mark.kind == .mark && mark.valueMinor == 46_000_00 && mark.priceMicro == nil)
    #expect(mark.on == Self.today)

    // A purchase after today is refused on both paths (contract 11.2), so the mark never comes before the buy.
    var later = stake
    later.boughtOn = Self.today.adding(days: 10)
    let before = try l.pending().count
    #expect(throws: ActionError.refused(InvestmentsEdit.dateRefused)) { try l.store.apply(.addHolding(later)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("holding")) {
      try await l.author.author(.addHolding(later), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before)
  }

  @Test func typedTextIsTidiedTheSameWayOnBothPaths() async throws {
    let l = try await Self.live()
    var draft = Self.shares
    draft.facts.name = "  Emaar Properties "
    draft.facts.currency = "aed"
    draft.facts.symbol = " emaar"
    draft.facts.market = "dfm "
    draft.facts.place = "   "
    draft.facts.capMinor = 5
    draft.facts.note = " Long term \n"
    try await Self.pin(l, .addHolding(draft))
    let facts = try #require(l.investments.holdings.first?.facts)
    #expect(facts.name == "Emaar Properties" && facts.currency == "AED" && facts.symbol == "EMAAR" && facts.market == "DFM")
    // Only a SAFE or a note has a cap, and a place of spaces is no place.
    #expect(facts.place == nil && facts.capMinor == nil && facts.note == "Long term")
  }

  @Test func editingAHoldingResendsTheWholeRecord() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.safe))
    let id = try #require(l.investments.holdings.first?.id)
    var facts = Self.safe.facts
    facts.name = "Qamar Labs Holdings"
    facts.place = nil
    facts.capMinor = 10_000_000_00
    facts.note = nil
    let before = try l.pending().count
    let token = try await Self.pin(l, .editHolding(id, facts))
    #expect(token == nil)

    let ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["holding_set"])
    let p = try Self.payload(try #require(ops.first))
    #expect(p["id"]?.stringValue == id && p["name"]?.stringValue == "Qamar Labs Holdings")
    #expect(p["kind"]?.stringValue == "startup" && p["currency"]?.stringValue == "USD")
    #expect(p["instrument"]?.stringValue == "safe" && p["cap_minor"]?.stringValue == "1000000000")
    // Every key goes again, so what was cleared is written as cleared.
    #expect(p["place"] == JSONValue.null && p["note"] == JSONValue.null && p["symbol"] == JSONValue.null)
    #expect(p["active"]?.boolValue == true)
    #expect(l.investments.holdings.map(\.facts) == [facts] && l.investments.holdings.map(\.order) == [0])
    #expect(l.investments.events.count == 1)
  }

  @Test func aHoldingWithEntriesKeepsItsCurrency() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.shares))
    let id = try #require(l.investments.holdings.first?.id)
    var dollars = Self.shares.facts
    dollars.currency = "USD"
    let before = try l.pending().count
    #expect(throws: ActionError.refused(InvestmentsEdit.currencyFixed)) { try l.store.apply(.editHolding(id, dollars)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("currency")) {
      try await l.author.author(.editHolding(id, dollars), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before)

    // The only entry an open holding counts goes with the holding, so an open holding always has one.
    let mark = try #require(l.investments.events.last)
    try await Self.pin(l, .voidHoldingEvent(mark.id))
    let buy = try #require(l.investments.events.first)
    #expect(throws: ActionError.refused(InvestmentsEdit.removeInstead)) { try l.store.apply(.voidHoldingEvent(buy.id)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused(InvestmentsEdit.removeInstead)) {
      try await l.author.author(.voidHoldingEvent(buy.id), before: l.store.state, today: Self.today)
    }
    #expect(throws: ActionError.refused(InvestmentsEdit.currencyFixed)) { try l.store.apply(.editHolding(id, dollars)) }

    // A holding paid out can lose every entry, and then there is nothing to restate.
    try await Self.pin(l, .addHoldingEvent(id, HoldingEventDraft(on: Self.today, kind: .payout, amountMinor: 16_000_00)))
    for event in l.investments.events where !event.void { try await Self.pin(l, .voidHoldingEvent(event.id)) }
    try await Self.pin(l, .editHolding(id, dollars))
    #expect(l.investments.holdings.first?.facts.currency == "USD")
  }

  @Test func removingAHoldingResendsItInactiveAndKeepsItsEntries() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.shares))
    let id = try #require(l.investments.holdings.first?.id)
    let before = try l.pending().count
    let token = try await Self.pin(l, .removeHolding(id))
    #expect(token?.title == "Removed Emaar Properties")

    let ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["holding_set"])
    let p = try Self.payload(try #require(ops.first))
    #expect(p["id"]?.stringValue == id && p["active"]?.boolValue == false)
    #expect(p["name"]?.stringValue == "Emaar Properties" && p["kind"]?.stringValue == "listed")
    #expect(p["symbol"]?.stringValue == "EMAAR" && p["market"]?.stringValue == "DFM" && p["instrument"]?.stringValue == "shares")
    #expect(l.investments.holdings.map(\.active) == [false] && l.investments.holdings.first?.facts == Self.shares.facts)
    #expect(l.investments.events.count == 2)

    // What is removed takes no more edits, on either path.
    let entry = HoldingEventDraft(on: Self.today, kind: .writeoff)
    #expect(throws: ActionError.notFound) { try l.store.apply(.removeHolding(id)) }
    #expect(throws: ActionError.notFound) { try l.store.apply(.editHolding(id, Self.shares.facts)) }
    #expect(throws: ActionError.notFound) { try l.store.apply(.addHoldingEvent(id, entry)) }
    for edit in [LedgerEdit.removeHolding(id), .editHolding(id, Self.shares.facts), .addHoldingEvent(id, entry)] {
      await #expect(throws: LedgerEditAuthor.Failure.notFound) {
        try await l.author.author(edit, before: l.store.state, today: Self.today)
      }
    }
    #expect(try l.pending().count == before + 1)
  }

  @Test func everyKindOfEntryIsWrittenAsItWasShown() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.shares))
    try await Self.pin(l, .addHolding(Self.safe))
    let shares = try #require(l.investments.holdings.first?.id)
    let safe = try #require(l.investments.holdings.last?.id)
    // Shares count units, so their trades carry them; the SAFE counts money until it converts. Each holding
    // closes for good at its last entry.
    let entries: [(HoldingID, HoldingEventDraft, String)] = [
      (
        shares,
        HoldingEventDraft(
          on: LocalDate(2026, 6, 1), kind: .buy, unitsMicro: 300_000_000, amountMinor: 3_900_00, note: " Top up\r\nlot two "),
        "Added to Emaar Properties"
      ),
      (
        shares, HoldingEventDraft(on: LocalDate(2026, 7, 9), kind: .sell, unitsMicro: 100_000_000, amountMinor: 1_400_00),
        "Sold some of Emaar Properties"
      ),
      (shares, HoldingEventDraft(on: Self.today, kind: .mark, priceMicro: 14_100_000), "Price updated"),
      (shares, HoldingEventDraft(on: Self.today, kind: .mark, valueMinor: 19_000_00), "Value updated"),
      (shares, HoldingEventDraft(on: Self.today, kind: .payout, amountMinor: 20_000_00), "Emaar Properties paid out"),
      (safe, HoldingEventDraft(on: LocalDate(2025, 9, 1), kind: .buy, amountMinor: 500_00), "Added to Qamar Labs"),
      (
        safe, HoldingEventDraft(on: LocalDate(2026, 8, 1), kind: .convert, unitsMicro: 2_500_000, priceMicro: 4_000_000),
        "Qamar Labs converted to shares"
      ),
      (safe, HoldingEventDraft(on: LocalDate(2026, 8, 2), kind: .convert, unitsMicro: 1), "Qamar Labs converted to shares"),
      (safe, HoldingEventDraft(on: LocalDate(2026, 9, 15), kind: .writeoff), "Qamar Labs written off"),
    ]
    for (id, draft, toast) in entries {
      let before = try l.pending().count
      let token = try await Self.pin(l, .addHoldingEvent(id, draft))
      #expect(token?.title == toast)
      #expect(token.map(l.store.canUndo) == false)
      #expect(try l.written(since: before).map(\.opType) == ["holding_event"])
      let event = try #require(l.investments.events.last)
      #expect(event.id.hasPrefix("he_") && event.holding == id && event.kind == draft.kind && event.on == draft.on)
      #expect(event.unitsMicro == draft.unitsMicro && event.amountMinor == draft.amountMinor)
      #expect(event.priceMicro == draft.priceMicro && event.valueMinor == draft.valueMinor && !event.void)
    }
    #expect(l.investments.events.map(\.order) == Array(0..<(3 + entries.count)))
    // CR LF is a line break on both paths.
    #expect(l.investments.events[3].note == "Top up\nlot two")
    #expect(Set(l.investments.events.map(\.id)).count == 3 + entries.count)

    // An entry the op does not allow is refused before anything is written, and so is any entry on a holding
    // closed for good.
    let before = try l.pending().count
    let nothing = HoldingEventDraft(on: Self.today, kind: .mark)
    #expect(throws: ActionError.invalidAmount) { try l.store.apply(.addHoldingEvent(safe, nothing)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("entry")) {
      try await l.author.author(.addHoldingEvent(safe, nothing), before: l.store.state, today: Self.today)
    }
    let more = HoldingEventDraft(on: Self.today, kind: .buy, amountMinor: 100_00)
    for id in [shares, safe] {
      #expect(throws: ActionError.refused(InvestmentsEdit.closedForGood)) { try l.store.apply(.addHoldingEvent(id, more)) }
      await #expect(throws: LedgerEditAuthor.Failure.refused(InvestmentsEdit.closedForGood)) {
        try await l.author.author(.addHoldingEvent(id, more), before: l.store.state, today: Self.today)
      }
    }
    #expect(try l.pending().count == before)
  }

  @Test func removingAnEntryResendsItVoid() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.shares))
    let buy = try #require(l.investments.events.first)
    let mark = try #require(l.investments.events.last)
    let before = try l.pending().count
    let token = try await Self.pin(l, .voidHoldingEvent(mark.id))
    #expect(token?.title == "Entry removed")

    var ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["holding_event"])
    var p = try Self.payload(try #require(ops.first))
    #expect(p["id"]?.stringValue == mark.id && p["holding"]?.stringValue == mark.holding && p["void"]?.boolValue == true)
    #expect(p["kind"]?.stringValue == "mark" && p["on"]?.stringValue == "2026-10-10")
    #expect(p["price_micro"]?.stringValue == "13450000" && p["value_minor"] == nil && p["amount_minor"] == nil)
    #expect(l.investments.events.map(\.void) == [false, true])

    // The buy is now the only entry the holding counts: it goes with the holding, on both paths.
    #expect(throws: ActionError.refused(InvestmentsEdit.removeInstead)) { try l.store.apply(.voidHoldingEvent(buy.id)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused(InvestmentsEdit.removeInstead)) {
      try await l.author.author(.voidHoldingEvent(buy.id), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before + 1)

    // With a second buy, the first can go.
    let more = HoldingEventDraft(on: LocalDate(2026, 6, 1), kind: .buy, unitsMicro: 100_000_000, amountMinor: 1_300_00)
    try await Self.pin(l, .addHoldingEvent(buy.holding, more))
    let second = try #require(l.investments.events.last)
    try await Self.pin(l, .voidHoldingEvent(buy.id))
    ops = try l.written(since: before + 2)
    p = try Self.payload(try #require(ops.first))
    #expect(ops.count == 1 && p["id"]?.stringValue == buy.id && p["void"]?.boolValue == true)
    #expect(p["kind"]?.stringValue == "buy" && p["on"]?.stringValue == "2026-03-02")
    #expect(p["units_micro"]?.stringValue == "1200000000" && p["amount_minor"]?.stringValue == "1224000")
    #expect(p["price_micro"] == nil && p["value_minor"] == nil)
    // It keeps its place among the others, though its op is the newest in the log.
    #expect(l.investments.events.map(\.id) == [buy.id, mark.id, second.id])
    #expect(l.investments.events.map(\.void) == [true, true, false] && l.investments.events.map(\.order) == [0, 1, 2])

    #expect(throws: ActionError.notFound) { try l.store.apply(.voidHoldingEvent(mark.id)) }
    for missing in [mark.id, "he_missing"] {
      await #expect(throws: LedgerEditAuthor.Failure.notFound) {
        try await l.author.author(.voidHoldingEvent(missing), before: l.store.state, today: Self.today)
      }
    }
    #expect(try l.pending().count == before + 3)
  }

  /// Refused on both paths, with the same words, and nothing written.
  static func refuses(
    _ l: Live, _ edit: LedgerEdit, _ why: String, _ at: SourceLocation = #_sourceLocation
  ) async throws {
    let before = try l.pending().count
    #expect(throws: ActionError.refused(why), sourceLocation: at) { try l.store.apply(edit) }
    await #expect(throws: LedgerEditAuthor.Failure.refused(why), sourceLocation: at) {
      try await l.author.author(edit, before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before, sourceLocation: at)
  }

  @Test func whatAHoldingTakesFollowsItsStateOnBothPaths() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.shares))
    try await Self.pin(l, .addHolding(Self.safe))
    let shares = try #require(l.investments.holdings.first?.id)
    let safe = try #require(l.investments.holdings.last?.id)
    func entry(_ kind: HoldingEventKind, units: Int64? = nil, amount: Int64? = nil, on: LocalDate = LocalDate(2026, 7, 1))
      -> HoldingEventDraft
    {
      HoldingEventDraft(on: on, kind: kind, unitsMicro: units, amountMinor: amount)
    }

    // Shares count units: a trade says how many.
    try await Self.refuses(l, .addHoldingEvent(shares, entry(.buy, amount: 500_00)), InvestmentsEdit.boughtUnitsNeeded)
    try await Self.refuses(l, .addHoldingEvent(shares, entry(.sell, amount: 500_00)), InvestmentsEdit.soldUnitsNeeded)
    // Sold in full, they take only a buy, and that buy says how many.
    let all = try await Self.pin(l, .addHoldingEvent(shares, entry(.sell, units: 1_200_000_000, amount: 16_000_00)))
    #expect(all?.title == "Sold Emaar Properties")
    let sold = try #require(l.investments.holding(shares))
    #expect(InvestmentsEngine.position(of: sold, events: l.investments.events).closedAs == .sold)
    let mark = HoldingEventDraft(on: Self.today, kind: .mark, priceMicro: 14_000_000)
    try await Self.refuses(l, .addHoldingEvent(shares, mark), InvestmentsEdit.soldNothingHeld)
    try await Self.refuses(
      l, .addHoldingEvent(shares, entry(.sell, units: 1_000_000, amount: 10_00, on: Self.today)), InvestmentsEdit.soldNothingHeld)
    try await Self.refuses(
      l, .addHoldingEvent(shares, entry(.buy, amount: 500_00, on: Self.today)), InvestmentsEdit.boughtUnitsNeeded)
    try await Self.pin(l, .addHoldingEvent(shares, entry(.buy, units: 100_000_000, amount: 1_350_00, on: Self.today)))
    let again = try #require(l.investments.holding(shares))
    #expect(InvestmentsEngine.position(of: again, events: l.investments.events).closedAs == nil)
    try await Self.pin(l, .addHoldingEvent(shares, mark))

    // The SAFE counts money: units are refused while money is in it.
    try await Self.refuses(
      l, .addHoldingEvent(safe, entry(.buy, units: 1_000_000, amount: 500_00)), InvestmentsEdit.unitsNotCounted)
    try await Self.refuses(
      l, .addHoldingEvent(safe, entry(.sell, units: 1_000_000, amount: 500_00)), InvestmentsEdit.unitsNotCounted)
    let out = try await Self.pin(l, .addHoldingEvent(safe, entry(.sell, amount: 2_000_00)))
    #expect(out?.title == "Took some out of Qamar Labs")
    try await Self.pin(l, .addHoldingEvent(safe, HoldingEventDraft(on: Self.today, kind: .mark, valueMinor: 9_000_00)))
    try await Self.pin(l, .addHoldingEvent(safe, entry(.buy, amount: 1_000_00, on: Self.today)))
    let position = InvestmentsEngine.position(of: try #require(l.investments.holding(safe)), events: l.investments.events)
    #expect(!position.countsUnits && position.closedAs == nil)
  }

  @Test func aStatementIsOneOpAndTheNewestDayStands() async throws {
    let l = try await Self.live()
    let first = MayaInvestments.statement
    var before = try l.pending().count
    #expect(try await Self.pin(l, .importBrokerStatement(first)) == nil)
    var ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["broker_statement"])
    #expect(l.investments.statements == [first])
    let p = try Self.payload(try #require(ops.first))
    #expect(p["id"]?.stringValue == first.id && p["connection"]?.stringValue == first.connection)
    #expect(p["broker"]?.stringValue == "ibkr" && p["label"]?.stringValue == "Interactive Brokers")
    #expect(p["as_of"]?.stringValue == "2026-10-09" && p["base"]?.stringValue == "USD" && p["removed"] == nil)
    #expect(p["positions"]?.arrayValue?.count == 3 && p["cash"]?.arrayValue?.count == 1)

    // A later day takes its place, in its place.
    var next = first
    next.id = "stmt-ibkr-2"
    next.asOf = LocalDate(2026, 10, 11)
    next.positions.removeLast()
    next.positions[0].priceMicro = 171_500_000
    next.positions[1].unitsMicro = -30_000_000
    next.positions[1].costMinor = -5_850_00
    next.cash = [BrokerCash(currency: "AED", amountMinor: 1_086_64), BrokerCash(currency: "USD", amountMinor: -250_00)]
    before = try l.pending().count
    try await Self.pin(l, .importBrokerStatement(next))
    ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["broker_statement"])
    #expect(l.investments.statements == [next])

    // An older day changes nothing, so nothing is written for it.
    before = try l.pending().count
    try await Self.pin(l, .importBrokerStatement(first))
    #expect(try l.pending().count == before)
    #expect(l.investments.statements == [next])

    // The same day again replaces what stood.
    var again = next
    again.id = "stmt-ibkr-3"
    again.cash = []
    before = try l.pending().count
    try await Self.pin(l, .importBrokerStatement(again))
    #expect(try l.pending().count == before + 1)
    #expect(l.investments.statements == [again])

    // A day after tomorrow is refused on both paths, and nothing is written.
    var ahead = next
    ahead.id = "stmt-ibkr-4"
    ahead.asOf = LocalDate(2026, 10, 12)
    #expect(throws: ActionError.refused(InvestmentsEdit.statementRefused)) {
      try l.store.apply(.importBrokerStatement(ahead))
    }
    await #expect(throws: LedgerEditAuthor.Failure.refused(InvestmentsEdit.statementRefused)) {
      try await l.author.author(.importBrokerStatement(ahead), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before + 1)
  }

  @Test func removingAConnectionWritesARemovedStatementForTheSameDay() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .importBrokerStatement(MayaInvestments.statement))
    let before = try l.pending().count
    let token = try await Self.pin(l, .removeBrokerConnection(MayaInvestments.connection))
    #expect(token?.title == "Removed Interactive Brokers")

    let ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["broker_statement"])
    let p = try Self.payload(try #require(ops.first))
    #expect(p["removed"]?.boolValue == true && p["as_of"]?.stringValue == "2026-10-09")
    #expect(p["connection"]?.stringValue == MayaInvestments.connection && p["id"]?.stringValue == MayaInvestments.statement.id)
    #expect(p["positions"]?.arrayValue?.isEmpty == true && p["cash"]?.arrayValue?.isEmpty == true)
    #expect(p["label"]?.stringValue == "Interactive Brokers" && p["base"]?.stringValue == "USD" && p["broker"]?.stringValue == "ibkr")

    let gone = try #require(l.investments.statements.first)
    #expect(gone.removed && gone.positions.isEmpty && gone.cash.isEmpty && gone.asOf == MayaInvestments.asOf)
    #expect(l.investments.statements.count == 1 && l.investments.liveStatements.isEmpty)

    #expect(throws: ActionError.notFound) { try l.store.apply(.removeBrokerConnection(MayaInvestments.connection)) }
    for missing in [MayaInvestments.connection, "bc_missing"] {
      await #expect(throws: LedgerEditAuthor.Failure.notFound) {
        try await l.author.author(.removeBrokerConnection(missing), before: l.store.state, today: Self.today)
      }
    }
    #expect(try l.pending().count == before + 1)
  }

  // MARK: The author on its own

  @Test func aStatementAfterARemovalWritesNothing() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .importBrokerStatement(MayaInvestments.statement))
    try await Self.pin(l, .removeBrokerConnection(MayaInvestments.connection))
    let gone = l.investments.statements
    // A removal is final (contract 11.3): a statement for the connection after it, of any day, is passed
    // over on both paths, and nothing is written for it.
    let before = try l.pending().count
    for (id, day) in [("stmt-ibkr-9", LocalDate(2026, 10, 11)), ("stmt-ibkr-8", LocalDate(2026, 10, 1))] {
      var after = MayaInvestments.statement
      after.id = id
      after.asOf = day
      try await Self.pin(l, .importBrokerStatement(after))
      try await l.author.author(.importBrokerStatement(after), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before)
    #expect(l.investments.statements == gone && l.investments.liveStatements.isEmpty)
  }

  @Test func twoConnectionsKeepTheirPlaces() async throws {
    let l = try await Self.live()
    var second = MayaInvestments.statement
    second.id = "stmt-ibkr-b1"
    second.connection = "ibkr-2"
    second.positions = [second.positions[0]]
    second.cash = []
    try await Self.pin(l, .importBrokerStatement(MayaInvestments.statement))
    try await Self.pin(l, .importBrokerStatement(second))
    var next = MayaInvestments.statement
    next.id = "stmt-ibkr-2"
    next.asOf = LocalDate(2026, 10, 11)
    try await Self.pin(l, .importBrokerStatement(next))
    #expect(l.investments.statements.map(\.connection) == [MayaInvestments.connection, "ibkr-2"])
    try await Self.pin(l, .removeBrokerConnection(MayaInvestments.connection))
    #expect(l.investments.statements.map(\.removed) == [true, false])
    #expect(l.investments.liveStatements.map(\.connection) == ["ibkr-2"])
  }

  @Test func withNoIdsFromTheStoreTheAuthorMintsItsOwn() async throws {
    let l = try await Self.live()
    try await l.author.author(.addHolding(Self.shares), before: l.store.state, today: Self.today)
    let mapped = try l.mapped()
    let holding = try #require(mapped.holdings.first)
    #expect(holding.id.hasPrefix("hd_") && holding.facts == Self.shares.facts)
    #expect(mapped.events.map(\.kind) == [.buy, .mark] && mapped.events.allSatisfy { $0.id.hasPrefix("he_") })
    try await l.author.author(
      .addHoldingEvent(holding.id, HoldingEventDraft(on: Self.today, kind: .payout, amountMinor: 75_00)),
      before: l.store.state, today: Self.today)
    #expect(try l.mapped().events.map(\.kind) == [.buy, .mark, .payout])
    #expect(Set(try l.mapped().events.map(\.id)).count == 3)
  }

  @Test func aHoldingTheOpWouldRefuseWritesNothingAtAll() async throws {
    let l = try await Self.live()
    let before = try l.pending().count
    var owed = Self.shares
    owed.putInMinor = -1
    var unnamed = Self.shares
    unnamed.facts.name = "  "
    for draft in [owed, unnamed] {
      await #expect(throws: LedgerEditAuthor.Failure.refused("holding")) {
        try await l.author.author(.addHolding(draft), before: l.store.state, today: Self.today)
      }
    }
    #expect(throws: ActionError.invalidAmount) { try l.store.apply(.addHolding(owed)) }
    #expect(throws: ActionError.refused(InvestmentsEdit.nameEmpty)) { try l.store.apply(.addHolding(unnamed)) }
    #expect(try l.pending().count == before)
    #expect(try l.mapped() == .empty && l.investments == .empty)

    // A name the text rules refuse is refused by the form's own checks too (contract 11.7).
    var odd = Self.shares
    odd.facts.name = "Emaar\u{7}Properties"
    #expect(odd.refusal == .refused(InvestmentsEdit.nameRefused))
    #expect(throws: ActionError.refused(InvestmentsEdit.nameRefused)) { try l.store.apply(.addHolding(odd)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("holding")) {
      try await l.author.author(.addHolding(odd), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before)
    #expect(!l.failed.raised && l.investments == .empty)
  }

  @Test func whatTheLogRefusesGoesBackToWhatItHolds() async throws {
    let l = try await Self.live()
    try await Self.pin(l, .addHolding(Self.shares))
    let id = try #require(l.investments.holdings.first?.id)
    // Another write removes the holding before the screen hears of it: the screen still takes the entry,
    // the log does not, and the screen goes back to what the log holds.
    try await l.author.author(.removeHolding(id), before: l.store.state, today: Self.today)
    #expect(l.investments.holdings.first?.active == true)
    let before = try l.pending().count
    try l.store.apply(.addHoldingEvent(id, HoldingEventDraft(on: Self.today, kind: .mark, priceMicro: 14_000_000)))
    #expect(l.investments.events.count == 3)
    await l.store.writesFinished()
    #expect(l.failed.raised)
    #expect(try l.pending().count == before)
    #expect(l.investments == (try l.mapped()) && l.investments.holdings.first?.active == false)
    #expect(l.investments.events.count == 2)
  }

  @Test func aStatementTooLargeForOneOpKeepsTheLargestAndFoldsTheRest() async throws {
    let l = try await Self.live()
    // Sixty positions with names as long as a name can be: more than one op holds.
    let positions = (1...60).map { i in
      BrokerPosition(
        key: "70\(1000 + i)", symbol: "EX\(i)", name: "Example Holding \(i) " + String(repeating: "x", count: 44),
        market: "NASDAQ", asset: "stock", currency: "USD", unitsMicro: Int64(i) * 1_000_000, priceMicro: 10_000_000,
        costMinor: Int64(i) * 900)
    }
    var big = MayaInvestments.statement
    big.positions = positions
    #expect(try #require(BrokerStatementFit.bytes(big)) > OpAuthor.maxOpBytes)

    let before = try l.pending().count
    try await l.author.author(.importBrokerStatement(big), before: l.store.state, today: Self.today)
    let ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["broker_statement"])
    let kept = try #require(try l.mapped().statements.first)
    let folded = 61 - kept.positions.count
    #expect(folded >= 2 && kept.positions.count < 60)
    // The smallest by worth went, the rest kept their order, and the folded row comes last.
    #expect(Array(kept.positions.dropLast()) == Array(positions.dropFirst(folded)))
    let worth = Int64((1...folded).reduce(0, +)) * 1_000
    let cost = Int64((1...folded).reduce(0, +)) * 900
    #expect(
      kept.positions.last
        == BrokerPosition(
          key: "other", symbol: "other", name: "\(folded) other holdings", asset: "other", currency: "USD",
          unitsMicro: 1_000_000, priceMicro: worth * 10_000, costMinor: cost))
    // No value is dropped.
    func total(_ rows: [BrokerPosition]) -> Int64 {
      rows.reduce(0) { $0 + FixedPoint.worthMinor(unitsMicro: $1.unitsMicro, priceMicro: $1.priceMicro) }
    }
    #expect(total(kept.positions) == total(positions))
    #expect(kept.positions.reduce(0) { $0 + $1.costMinor } == positions.reduce(0) { $0 + $1.costMinor })
    // No more went than had to: one more kept would not fit.
    let rated = positions.map { BrokerStatementFit.Rated(position: $0, baseRateMicro: nil) }
    var roomier = big
    roomier.positions = try #require(BrokerStatementFit.folded(rated, base: "USD", keeping: kept.positions.count))
    #expect(try #require(BrokerStatementFit.bytes(roomier)) > OpAuthor.maxOpBytes)
    var written = big
    written.positions = kept.positions
    #expect(try #require(BrokerStatementFit.bytes(written)) <= OpAuthor.maxOpBytes)
  }

  @Test func aStatementThatCannotBeMadeToFitIsRefused() async throws {
    let l = try await Self.live()
    // Every position is in a currency that is not the statement's, and no rate comes with it: none can
    // be folded, so nothing smaller can be written.
    var big = MayaInvestments.statement
    big.positions = (1...60).map { i in
      BrokerPosition(
        key: "70\(1000 + i)", symbol: "EX\(i)", name: "Example Holding \(i) " + String(repeating: "x", count: 44),
        market: "LSE", asset: "stock", currency: "GBP", unitsMicro: Int64(i) * 1_000_000, priceMicro: 10_000_000,
        costMinor: Int64(i) * 900)
    }
    let before = try l.pending().count
    await #expect(throws: LedgerEditAuthor.Failure.refused("statement")) {
      try await l.author.author(.importBrokerStatement(big), before: l.store.state, today: Self.today)
    }
    var many = MayaInvestments.statement
    many.positions = (1...61).map { i in
      BrokerPosition(
        key: "k\(i)", symbol: "EX\(i)", name: "Example \(i)", asset: "stock", currency: "USD", unitsMicro: 1_000_000,
        priceMicro: 1_000_000, costMinor: 100)
    }
    #expect(throws: ActionError.refused(InvestmentsEdit.statementTooLarge)) { try l.store.apply(.importBrokerStatement(many)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("statement")) {
      try await l.author.author(.importBrokerStatement(many), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before)
  }
}
