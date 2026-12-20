import HasalaMocks
@testable import HasalaModels
import Testing

@MainActor
@Suite("In-memory ledger · investments")
struct InvestmentsLedgerTests {
  /// Saturday 10 October 2026.
  static let today = MayaLedger.now.date

  static func maya() -> InMemoryLedger { InMemoryLedger(state: Scenario.maya.state) }

  static func snapshot(_ ledger: InMemoryLedger) -> InvestmentsSnapshot {
    InvestmentsEngine.snapshot(ledger.state, now: ledger.now)
  }

  static func row(_ id: HoldingID, in ledger: InMemoryLedger) -> HoldingRowModel? {
    snapshot(ledger).groups.flatMap(\.rows).first { $0.id == id }
  }

  static func position(_ id: HoldingID, in ledger: InMemoryLedger) -> HoldingPosition? {
    InvestmentsEngine.positions(ledger.state.investments).first { $0.id == id }
  }

  static func shares(
    _ name: String = "Dune Foods", bought: LocalDate = LocalDate(2026, 9, 2), putIn: Int64 = 4_000_00,
    units: Int64? = 400_000_000, price: Int64? = nil, value: Int64? = nil
  ) -> HoldingDraft {
    HoldingDraft(
      facts: HoldingFacts(
        name: name, kind: .listed, currency: "AED", symbol: "DUNE", market: "DFM", instrument: .shares),
      boughtOn: bought, putInMinor: putIn, unitsMicro: units, nowPriceMicro: price, nowValueMinor: value)
  }

  /// A ledger with one private company in it: 100 shares for 10,000.00, as "holding-1".
  static func withCompany() throws -> InMemoryLedger {
    let ledger = InMemoryLedger()
    try ledger.apply(.addHolding(HoldingDraft(
      facts: HoldingFacts(name: "Harbour Coffee", kind: .privateCompany, currency: "AED", instrument: .shares),
      boughtOn: LocalDate(2026, 1, 5), putInMinor: 10_000_00, unitsMicro: 100_000_000)))
    return ledger
  }

  /// A ledger with one SAFE in it: USD 10,000.00, as "holding-1".
  static func withSafe() throws -> InMemoryLedger {
    let ledger = InMemoryLedger()
    try ledger.apply(.addHolding(HoldingDraft(
      facts: HoldingFacts(
        name: "Noor Robotics", kind: .startup, currency: "USD", instrument: .safe, capMinor: 5_000_000_00,
        discountBP: 1_500),
      boughtOn: LocalDate(2025, 6, 1), putInMinor: 10_000_00)))
    return ledger
  }

  static func event(
    _ kind: HoldingEventKind, _ on: LocalDate, units: Int64? = nil, amount: Int64? = nil, price: Int64? = nil,
    value: Int64? = nil, note: String? = nil
  ) -> HoldingEventDraft {
    HoldingEventDraft(
      on: on, kind: kind, unitsMicro: units, amountMinor: amount, priceMicro: price, valueMinor: value, note: note)
  }

  // MARK: Where the data is

  @Test func onlyTheMainScenarioHasInvestments() {
    #expect(Scenario.allCases.filter { $0.state.investments != .empty } == [.maya])
    #expect(Scenario.maya.state.investments == MayaInvestments.state)
    #expect(InMemoryLedger().state.investments == .empty)
    #expect(Self.maya().state.investments == MayaInvestments.state)
    #expect(MayaLedger.state.investments == .empty)
  }

  @Test func mayasAccountsAreAsTheyWere() {
    #expect(Scenario.maya.state.accounts == MayaHistory.state.accounts)
    #expect(AccountsEngine.snapshot(Scenario.maya.state, now: MayaLedger.now)
      == AccountsEngine.snapshot(MayaHistory.state, now: MayaLedger.now))
  }

  // MARK: Add a holding

  @Test func addingAHoldingWithoutACurrentPriceRecordsTheFirstBuy() throws {
    let ledger = InMemoryLedger()
    var draft = Self.shares()
    draft.facts.name = "  Dune Foods "
    draft.facts.currency = "aed"
    draft.facts.symbol = "dune"
    draft.facts.market = " dfm"
    let token = try #require(try ledger.apply(.addHolding(draft)))
    #expect(token.title == "Added Dune Foods")

    let facts = HoldingFacts(
      name: "Dune Foods", kind: .listed, currency: "AED", symbol: "DUNE", market: "DFM", instrument: .shares)
    #expect(ledger.state.investments.holdings == [Holding(id: "holding-1", facts: facts, active: true, order: 0)])
    #expect(ledger.state.investments.events == [
      HoldingEvent(
        id: "holding-event-1", holding: "holding-1", on: LocalDate(2026, 9, 2), kind: .buy, unitsMicro: 400_000_000,
        amountMinor: 4_000_00, order: 0)
    ])
    #expect(ledger.state.investments.statements.isEmpty)

    let snap = Self.snapshot(ledger)
    #expect(snap.groups.map(\.label) == ["UAE shares · set by you"])
    let row = try #require(Self.row("holding-1", in: ledger))
    #expect(row.name == "Dune Foods")
    #expect(row.detail == "400 shares · DFM")
    #expect(row.summary.worth == .aed(4_000_00))
    #expect(row.summary.putIn == .aed(4_000_00))
    #expect(row.chip == HoldingChip(tone: .level, text: "At cost"))
    // Priced by the buy itself, 4,000.00 for 400 shares, so it reads at cost.
    #expect(row.basis == .trade(LocalDate(2026, 9, 2)))
    #expect(snap.total.worth == .aed(4_000_00))
    #expect(snap.freshness == "Values set by you")
    #expect(snap.note == nil)
    #expect(InvestmentsEngine.hasHoldings(ledger.state))

    ledger.undo(token)
    #expect(ledger.state.investments == .empty)
    #expect(!InvestmentsEngine.hasHoldings(ledger.state))
  }

  @Test func addingAHoldingWithACurrentPriceAlsoMarksItToday() throws {
    let ledger = InMemoryLedger()
    let token = try #require(try ledger.apply(.addHolding(Self.shares(price: 12_500_000))))
    #expect(token.title == "Added Dune Foods")
    #expect(ledger.state.investments.events == [
      HoldingEvent(
        id: "holding-event-1", holding: "holding-1", on: LocalDate(2026, 9, 2), kind: .buy, unitsMicro: 400_000_000,
        amountMinor: 4_000_00, order: 0),
      HoldingEvent(id: "holding-event-2", holding: "holding-1", on: Self.today, kind: .mark, priceMicro: 12_500_000, order: 1),
    ])
    let row = try #require(Self.row("holding-1", in: ledger))
    #expect(row.summary.worth == .aed(5_000_00))
    #expect(row.summary.putIn == .aed(4_000_00))
    #expect(row.chip == HoldingChip(tone: .up, text: "25.0%"))
    #expect(row.ratioPermille == 1250)
    #expect(row.basis == .price(Self.today))
    #expect(Self.snapshot(ledger).detail("holding-1")?.timeline.map(\.title) == ["Price updated", "Bought 400 shares"])

    // One undo takes the holding and both entries away.
    ledger.undo(token)
    #expect(ledger.state.investments == .empty)
  }

  @Test func addingAHoldingWithACurrentValueMarksTheValue() throws {
    let ledger = InMemoryLedger()
    let facts = HoldingFacts(
      name: "Noor Robotics", kind: .startup, currency: "USD", instrument: .safe, capMinor: 5_000_000_00,
      discountBP: 1_500, note: " Met at a demo day ")
    let draft = HoldingDraft(
      facts: facts, boughtOn: LocalDate(2026, 6, 1), putInMinor: 10_000_00, nowValueMinor: 12_000_00)
    let token = try #require(try ledger.apply(.addHolding(draft)))
    #expect(token.title == "Added Noor Robotics")
    let stored = try #require(ledger.state.investments.holding("holding-1"))
    #expect(stored.facts.capMinor == 5_000_000_00)
    #expect(stored.facts.discountBP == 1_500)
    #expect(stored.facts.note == "Met at a demo day")
    #expect(ledger.state.investments.events == [
      HoldingEvent(
        id: "holding-event-1", holding: "holding-1", on: LocalDate(2026, 6, 1), kind: .buy, amountMinor: 10_000_00,
        order: 0),
      HoldingEvent(id: "holding-event-2", holding: "holding-1", on: Self.today, kind: .mark, valueMinor: 12_000_00, order: 1),
    ])
    let row = try #require(Self.row("holding-1", in: ledger))
    // USD 12,000.00 on USD 10,000.00 at 3.6725.
    #expect(row.summary.worth == .aed(44_070_00))
    #expect(row.summary.putIn == .aed(36_725_00))
    #expect(row.chip == HoldingChip(tone: .up, text: "20.0%"))
    #expect(row.detail == "SAFE · signed 1 Jun 2026")
    #expect(row.basis == .value(Self.today))
    #expect(Self.snapshot(ledger).groups.map(\.label) == ["Startups · set by you"])
    #expect(Self.snapshot(ledger).detail("holding-1")?.userNote == "Met at a demo day")
  }

  @Test func aBuyCannotBeDatedAfterToday() throws {
    let ledger = InMemoryLedger()
    #expect(throws: ActionError.refused(InvestmentsEdit.dateRefused)) {
      try ledger.apply(.addHolding(Self.shares(bought: Self.today.adding(days: 1), price: 12_500_000)))
    }
    #expect(ledger.state.investments == .empty)
    // Bought today and priced today: the mark falls on the buy's day, after it.
    try ledger.apply(.addHolding(Self.shares(bought: Self.today, price: 12_500_000)))
    #expect(ledger.state.investments.events.map(\.on) == [Self.today, Self.today])
    #expect(ledger.state.investments.events.map(\.kind) == [.buy, .mark])
    #expect(Self.position("holding-1", in: ledger)?.worthMinor == 5_000_00)
  }

  @Test func aHoldingBoughtLongAgoWithNoPriceAsksToBeChecked() throws {
    let ledger = InMemoryLedger()
    try ledger.apply(.addHolding(Self.shares(bought: LocalDate(2026, 3, 2))))
    // 222 days since the buy, and no price was ever set.
    #expect(Self.snapshot(ledger).note == InvestmentsNote(holding: "holding-1", text: "Dune Foods has no price yet."))
    #expect(Self.snapshot(ledger).detail("holding-1")?.note == "You haven't set a price yet.")
    // A price today clears it.
    try ledger.apply(.addHoldingEvent("holding-1", Self.event(.mark, Self.today, price: 11_000_000)))
    #expect(Self.snapshot(ledger).note == nil)
  }

  @Test func factsAreStoredTidy() {
    let messy = HoldingFacts(
      name: " Harbour Coffee ", kind: .privateCompany, currency: " usd ", place: "  ", symbol: "hc", market: "dfm",
      instrument: .shares, capMinor: 1_000_00, discountBP: 500, note: "\n")
    #expect(messy.normalized == HoldingFacts(
      name: "Harbour Coffee", kind: .privateCompany, currency: "USD", instrument: .shares))
    #expect(messy.refusal == nil)
    let listed = HoldingFacts(name: "Tea Co", kind: .listed, currency: "GBP", symbol: " tea.l ", market: "lse")
    #expect(listed.normalized.symbol == "TEA.L")
    #expect(listed.normalized.market == "LSE")
    #expect(listed.normalized.normalized == listed.normalized)
  }

  @Test func aHoldingThatCannotBeSavedIsRefused() throws {
    let ledger = InMemoryLedger()
    func refused(_ why: String, _ change: (inout HoldingDraft) -> Void) {
      var draft = Self.shares()
      change(&draft)
      #expect(throws: ActionError.refused(why)) { try ledger.apply(.addHolding(draft)) }
    }
    func invalid(_ change: (inout HoldingDraft) -> Void) {
      var draft = Self.shares()
      change(&draft)
      #expect(throws: ActionError.invalidAmount) { try ledger.apply(.addHolding(draft)) }
    }

    refused("Give it a name") { $0.facts.name = "   " }
    refused("Use 64 characters or fewer for the name") { $0.facts.name = String(repeating: "a", count: 65) }
    refused("Choose a currency") { $0.facts.currency = "dirhams" }
    refused("Choose a currency") { $0.facts.currency = "" }
    refused("Use 64 characters or fewer for where it is held") { $0.facts.place = String(repeating: "b", count: 65) }
    refused(InvestmentsEdit.symbolRefused) { $0.facts.symbol = "DU NE" }
    refused(InvestmentsEdit.symbolRefused) { $0.facts.symbol = "DUNE_FOODS" }
    refused(InvestmentsEdit.symbolRefused) { $0.facts.symbol = String(repeating: "D", count: 17) }
    refused(InvestmentsEdit.marketRefused) { $0.facts.market = "DUBAI FINANCIAL MARKET" }
    refused(InvestmentsEdit.marketRefused) { $0.facts.market = "DFM/2" }
    refused("Make the note shorter") { $0.facts.note = String(repeating: "n", count: 281) }
    refused("Enter the valuation cap") {
      $0.facts.instrument = .safe
      $0.facts.capMinor = -1
    }
    refused("Enter a discount from 0 to 100%") {
      $0.facts.instrument = .note
      $0.facts.discountBP = 10_001
    }

    invalid { $0.putInMinor = -1 }
    invalid { $0.putInMinor = InvestmentsEdit.maxMinor + 1 }
    invalid { $0.unitsMicro = 0 }
    invalid { $0.unitsMicro = -5_000_000 }
    invalid { $0.nowPriceMicro = -1 }
    invalid {
      $0.unitsMicro = nil
      $0.nowPriceMicro = 12_500_000
    }
    invalid { $0.nowValueMinor = -1 }
    invalid {
      $0.nowPriceMicro = 12_500_000
      $0.nowValueMinor = 5_000_00
    }

    // Nothing was written, and no id was spent.
    #expect(ledger.state.investments == .empty)
    try ledger.apply(.addHolding(Self.shares()))
    #expect(ledger.state.investments.holdings.map(\.id) == ["holding-1"])
    #expect(ledger.state.investments.events.map(\.id) == ["holding-event-1"])
  }

  @Test func theLimitsThemselvesAreAllowed() throws {
    let ledger = InMemoryLedger()
    var draft = Self.shares(putIn: InvestmentsEdit.maxMinor, units: 1, price: 0)
    draft.facts.name = String(repeating: "a", count: 64)
    draft.facts.symbol = "ABCDEFGH.IJKL-12"
    draft.facts.market = "NASDAQ DUBAI"
    draft.facts.note = String(repeating: "n", count: 280)
    try ledger.apply(.addHolding(draft))
    var safe = Self.shares("Noor Robotics", putIn: 0, units: nil, value: 0)
    safe.facts.kind = .startup
    safe.facts.instrument = .safe
    safe.facts.capMinor = 0
    safe.facts.discountBP = 10_000
    try ledger.apply(.addHolding(safe))
    #expect(ledger.state.investments.holdings.count == 2)
    #expect(ledger.state.investments.holdings.map(\.order) == [0, 1])
    // A startup has no symbol or market to keep.
    #expect(ledger.state.investments.holdings[1].facts.symbol == nil)
    #expect(ledger.state.investments.holdings[1].facts.market == nil)
    #expect(ledger.state.investments.holdings[1].facts.discountBP == 10_000)
  }

  @Test func newIdsSkipOnesAlreadyInUse() throws {
    var s = MayaLedger.state
    s.investments = InvestmentsState(
      holdings: [Holding(id: "holding-1", facts: HoldingFacts(name: "Gold bars", kind: .other, currency: "AED"))],
      events: [
        HoldingEvent(id: "holding-event-1", holding: "holding-1", on: LocalDate(2026, 9, 1), kind: .buy, amountMinor: 900_00),
        HoldingEvent(id: "holding-event-2", holding: "holding-1", on: LocalDate(2026, 9, 5), kind: .mark, valueMinor: 950_00, order: 1),
      ])
    let ledger = InMemoryLedger(state: s)
    try ledger.apply(.addHolding(Self.shares(price: 12_500_000)))
    #expect(ledger.state.investments.holdings.map(\.id) == ["holding-1", "holding-2"])
    #expect(ledger.state.investments.events.map(\.id) == [
      "holding-event-1", "holding-event-2", "holding-event-3", "holding-event-4",
    ])
    #expect(ledger.state.investments.holdings.map(\.order) == [0, 1])
    #expect(ledger.state.investments.events.map(\.order) == [0, 1, 2, 3])
    #expect(ledger.state.investments.events.suffix(2).map(\.holding) == ["holding-2", "holding-2"])

    // An id is never handed out twice, even after an undo.
    let other = InMemoryLedger()
    let first = try #require(try other.apply(.addHolding(Self.shares())))
    other.undo(first)
    try other.apply(.addHolding(Self.shares()))
    #expect(other.state.investments.holdings.map(\.id) == ["holding-2"])
    #expect(other.state.investments.events.map(\.id) == ["holding-event-2"])
  }

  // MARK: Edit and remove

  @Test func editingAHoldingChangesItsFactsAndNothingElse() throws {
    let ledger = Self.maya()
    var facts = try #require(ledger.state.investments.holding(MayaInvestments.emaar)).facts
    facts.name = "  Emaar "
    facts.place = "My broker"
    facts.note = "Bought on a dip "
    let r0 = ledger.revision
    #expect(try ledger.apply(.editHolding(MayaInvestments.emaar, facts)) == nil)
    #expect(ledger.revision > r0)

    let stored = try #require(ledger.state.investments.holding(MayaInvestments.emaar))
    #expect(stored.facts == HoldingFacts(
      name: "Emaar", kind: .listed, currency: "AED", place: "My broker", symbol: "EMAAR", market: "DFM",
      instrument: .shares, note: "Bought on a dip"))
    #expect(stored.active && stored.order == 0)
    #expect(ledger.state.investments.events == MayaInvestments.events)
    #expect(ledger.state.investments.statements == [MayaInvestments.statement])

    let snap = Self.snapshot(ledger)
    #expect(Self.row(MayaInvestments.emaar, in: ledger)?.name == "Emaar")
    #expect(snap.total.worth == .aed(189_405_00))
    let place = try #require(snap.split(.place))
    #expect(place.parts.map(\.name) == ["Interactive Brokers", "Held by you", "Pre-IPO broker", "My broker"])
    #expect(place.parts.map(\.value) == [.aed(75_917_50), .aed(64_295_00), .aed(33_052_50), .aed(16_140_00)])
    #expect(place.parts.map(\.percent).reduce(0, +) == 100)
    let detail = try #require(snap.detail(MayaInvestments.emaar))
    #expect(detail.userNote == "Bought on a dip")
    #expect(detail.sections.first?.rows.first?.label == "Held at")
    #expect(detail.sections.first?.rows.first?.value.rendered(hidden: false) == "My broker")
  }

  @Test func changingTheKindDropsWhatTheNewKindCannotHave() throws {
    let ledger = Self.maya()
    var facts = try #require(ledger.state.investments.holding(MayaInvestments.emaar)).facts
    facts.kind = .other
    try ledger.apply(.editHolding(MayaInvestments.emaar, facts))
    let stored = try #require(ledger.state.investments.holding(MayaInvestments.emaar)).facts
    #expect(stored.symbol == nil && stored.market == nil)
    #expect(Self.snapshot(ledger).groups.map(\.kind) == [.usShares, .uaeShares, .startups, .privateCompanies, .other, .cash])
    #expect(Self.row(MayaInvestments.emaar, in: ledger)?.detail == "1,200 units · marked Oct 2026")

    var safe = try #require(ledger.state.investments.holding(MayaInvestments.qamar)).facts
    safe.instrument = .shares
    try ledger.apply(.editHolding(MayaInvestments.qamar, safe))
    let shares = try #require(ledger.state.investments.holding(MayaInvestments.qamar)).facts
    #expect(shares.capMinor == nil && shares.discountBP == nil)
  }

  @Test func anEditThatCannotBeSavedIsRefused() throws {
    let ledger = Self.maya()
    let facts = try #require(ledger.state.investments.holding(MayaInvestments.emaar)).facts

    var renamed = facts
    renamed.name = " "
    #expect(throws: ActionError.refused("Give it a name")) {
      try ledger.apply(.editHolding(MayaInvestments.emaar, renamed))
    }
    // Its entries are amounts in dirhams: another currency would restate every one of them.
    var dollars = facts
    dollars.currency = "USD"
    #expect(throws: ActionError.refused("The currency can't be changed. Remove the holding and add it again.")) {
      try ledger.apply(.editHolding(MayaInvestments.emaar, dollars))
    }
    #expect(throws: ActionError.notFound) { try ledger.apply(.editHolding("nothing", facts)) }
    // A broker's holding is not yours to edit.
    #expect(throws: ActionError.notFound) { try ledger.apply(.editHolding("ibkr-1:NVDA.NASDAQ", facts)) }
    #expect(ledger.state.investments == MayaInvestments.state)

    try ledger.apply(.removeHolding(MayaInvestments.emaar))
    #expect(throws: ActionError.notFound) { try ledger.apply(.editHolding(MayaInvestments.emaar, facts)) }
  }

  @Test func theCurrencyCanChangeWhileNothingIsRecordedInIt() throws {
    let ledger = InMemoryLedger()
    try ledger.apply(.addHolding(Self.shares()))
    var facts = try #require(ledger.state.investments.holding("holding-1")).facts
    facts.currency = "usd"
    #expect(throws: ActionError.refused(InvestmentsEdit.currencyFixed)) {
      try ledger.apply(.editHolding("holding-1", facts))
    }
    // Its only entry goes with the holding, so it cannot be taken out on its own (11.5).
    #expect(throws: ActionError.refused(InvestmentsEdit.removeInstead)) {
      try ledger.apply(.voidHoldingEvent("holding-event-1"))
    }
    // A holding whose entries were all taken out, as two phones can do between them, has nothing in its
    // currency.
    var s = ledger.state
    s.investments.events[0].void = true
    let emptied = InMemoryLedger(state: s)
    try emptied.apply(.editHolding("holding-1", facts))
    #expect(emptied.state.investments.holding("holding-1")?.facts.currency == "USD")
  }

  @Test func removingAHoldingTakesItOutAndUndoPutsItBack() throws {
    let ledger = Self.maya()
    let token = try #require(try ledger.apply(.removeHolding(MayaInvestments.salik)))
    #expect(token.title == "Removed Salik")
    #expect(ledger.state.investments.holding(MayaInvestments.salik)?.active == false)
    // Its entries stay in the log.
    #expect(ledger.state.investments.events == MayaInvestments.events)

    let snap = Self.snapshot(ledger)
    #expect(snap.total.worth == .aed(175_355_00))
    #expect(snap.total.putIn == .aed(142_107_68))
    #expect(snap.total.percentText == "23.4%")
    #expect(snap.count == 7)
    #expect(snap.detail(MayaInvestments.salik) == nil)
    #expect(Self.row(MayaInvestments.salik, in: ledger) == nil)
    #expect(snap.closed.isEmpty)
    #expect(snap.groups.first { $0.kind == .uaeShares }?.total == .aed(29_660_00))

    #expect(throws: ActionError.notFound) { try ledger.apply(.removeHolding(MayaInvestments.salik)) }
    #expect(throws: ActionError.notFound) { try ledger.apply(.removeHolding("nothing")) }
    #expect(throws: ActionError.notFound) {
      try ledger.apply(.addHoldingEvent(MayaInvestments.salik, Self.event(.mark, Self.today, price: 6_000_000)))
    }

    ledger.undo(token)
    #expect(ledger.state.investments == MayaInvestments.state)
    #expect(Self.snapshot(ledger).total.worth == .aed(189_405_00))
  }

  // MARK: Events

  @Test func buyingMoreAddsToWhatIsHeld() throws {
    let ledger = try Self.withCompany()
    let draft = Self.event(.buy, LocalDate(2026, 2, 1), units: 50_000_000, amount: 6_000_00, note: "  Second round ")
    let token = try #require(try ledger.apply(.addHoldingEvent("holding-1", draft)))
    #expect(token.title == "Added to Harbour Coffee")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-2", holding: "holding-1", on: LocalDate(2026, 2, 1), kind: .buy, unitsMicro: 50_000_000,
      amountMinor: 6_000_00, note: "Second round", order: 1))
    let p = try #require(Self.position("holding-1", in: ledger))
    #expect(p.unitsMicro == 150_000_000)
    #expect(p.costMinor == 16_000_00)
    // The new buy prices all 150 shares: 6,000.00 for 50 is 120.00 each, 18,000.00 in all (11.5).
    #expect(p.worthMinor == 18_000_00)
    #expect(p.basis == .trade(LocalDate(2026, 2, 1)))
    #expect(p.priceMicro == 120_000_000)
    #expect(p.buys == 2)
    let detail = try #require(Self.snapshot(ledger).detail("holding-1"))
    #expect(detail.timeline.map(\.title) == ["Bought 50 shares", "Bought 100 shares"])
    #expect(detail.timeline.first?.note == "Second round")
    #expect(detail.timeline.map(\.canVoid) == [true, true])
    // With two buys there is no one date to give.
    #expect(detail.putInLine.rendered(hidden: false) == "You put in 16,000.00")

    ledger.undo(token)
    #expect(ledger.state.investments.events.map(\.id) == ["holding-event-1"])
    #expect(Self.position("holding-1", in: ledger)?.costMinor == 10_000_00)
  }

  @Test func theToastSaysWhatTheSaleDid() throws {
    let shares = try Self.withCompany()
    let some = try #require(try shares.apply(.addHoldingEvent(
      "holding-1", Self.event(.sell, LocalDate(2026, 3, 1), units: 40_000_000, amount: 5_000_00))))
    #expect(some.title == "Sold some of Harbour Coffee")
    let rest = try #require(try shares.apply(.addHoldingEvent(
      "holding-1", Self.event(.sell, LocalDate(2026, 4, 1), units: 60_000_000, amount: 7_800_00))))
    #expect(rest.title == "Sold Harbour Coffee")

    let safe = try Self.withSafe()
    let out = try #require(try safe.apply(.addHoldingEvent(
      "holding-1", Self.event(.sell, LocalDate(2026, 3, 1), amount: 2_000_00))))
    #expect(out.title == "Took some out of Noor Robotics")
  }

  @Test func sellingSomeTakesItsShareOfTheCost() throws {
    let ledger = try Self.withCompany()
    try ledger.apply(.addHoldingEvent("holding-1", Self.event(.buy, LocalDate(2026, 2, 1), units: 50_000_000, amount: 6_000_00)))
    let draft = Self.event(.sell, LocalDate(2026, 3, 1), units: 30_000_000, amount: 4_500_00)
    let token = try #require(try ledger.apply(.addHoldingEvent("holding-1", draft)))
    #expect(token.title == "Sold some of Harbour Coffee")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-3", holding: "holding-1", on: LocalDate(2026, 3, 1), kind: .sell, unitsMicro: 30_000_000,
      amountMinor: 4_500_00, order: 2))
    let p = try #require(Self.position("holding-1", in: ledger))
    // 30 of 150 shares carry 3,200.00 of the 16,000.00 put in.
    #expect(p.unitsMicro == 120_000_000)
    #expect(p.costMinor == 12_800_00)
    #expect(p.realisedMinor == 1_300_00)
    // The sale prices the 120 left: 4,500.00 for 30 is 150.00 each, 18,000.00 in all.
    #expect(p.worthMinor == 18_000_00)
    #expect(p.basis == .trade(LocalDate(2026, 3, 1)))
    #expect(p.tradeKind == .sell)
    #expect(Self.snapshot(ledger).total.putIn == .aed(12_800_00))

    // A holding counted in shares is sold in shares: a sale without them is refused and nothing changes.
    let before = ledger.state.investments
    #expect(throws: ActionError.refused(InvestmentsEdit.soldUnitsNeeded)) {
      try ledger.apply(.addHoldingEvent("holding-1", Self.event(.sell, LocalDate(2026, 3, 2), amount: 800_00)))
    }
    #expect(ledger.state.investments == before)
  }

  @Test func updatingThePriceOrTheValueMarksIt() throws {
    let ledger = try Self.withCompany()
    let priced = try #require(try ledger.apply(.addHoldingEvent(
      "holding-1", Self.event(.mark, LocalDate(2026, 4, 1), price: 120_000_000))))
    #expect(priced.title == "Price updated")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-2", holding: "holding-1", on: LocalDate(2026, 4, 1), kind: .mark, priceMicro: 120_000_000,
      order: 1))
    var p = try #require(Self.position("holding-1", in: ledger))
    #expect(p.worthMinor == 12_000_00)
    #expect(p.basis == .price(LocalDate(2026, 4, 1)))
    #expect(p.priceMicro == 120_000_000)
    #expect(Self.row("holding-1", in: ledger)?.chip == HoldingChip(tone: .up, text: "20.0%"))
    #expect(Self.row("holding-1", in: ledger)?.detail == "100 shares · marked Apr 2026")

    let valued = try #require(try ledger.apply(.addHoldingEvent(
      "holding-1", Self.event(.mark, LocalDate(2026, 4, 2), value: 9_000_00))))
    #expect(valued.title == "Value updated")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-3", holding: "holding-1", on: LocalDate(2026, 4, 2), kind: .mark, valueMinor: 9_000_00,
      order: 2))
    p = try #require(Self.position("holding-1", in: ledger))
    #expect(p.worthMinor == 9_000_00)
    #expect(p.basis == .value(LocalDate(2026, 4, 2)))
    #expect(Self.row("holding-1", in: ledger)?.chip == HoldingChip(tone: .down, text: "10.0%"))

    // Taking the value back leaves the price standing again.
    ledger.undo(valued)
    #expect(Self.position("holding-1", in: ledger)?.worthMinor == 12_000_00)
    // Taking the price back leaves the buy's own price: 10,000.00 for 100 shares.
    ledger.undo(priced)
    #expect(Self.position("holding-1", in: ledger)?.basis == .trade(LocalDate(2026, 1, 5)))
    #expect(Self.position("holding-1", in: ledger)?.worthMinor == 10_000_00)
  }

  @Test func aSafeConvertsToSharesAndThenPaysOut() throws {
    let ledger = try Self.withSafe()
    #expect(Self.row("holding-1", in: ledger)?.detail == "SAFE · signed 1 Jun 2025")
    #expect(Self.snapshot(ledger).detail("holding-1")?.actions.map(\.kind) == [.buy, .sell, .convert, .payout, .writeoff])

    let converted = try #require(try ledger.apply(.addHoldingEvent(
      "holding-1", Self.event(.convert, LocalDate(2026, 2, 1), units: 1_250_000_000, price: 12_000_000))))
    #expect(converted.title == "Noor Robotics converted to shares")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-2", holding: "holding-1", on: LocalDate(2026, 2, 1), kind: .convert,
      unitsMicro: 1_250_000_000, priceMicro: 12_000_000, order: 1))
    var p = try #require(Self.position("holding-1", in: ledger))
    #expect(p.unitsMicro == 1_250_000_000)
    #expect(p.worthMinor == 15_000_00)
    #expect(p.costMinor == 10_000_00)
    #expect(Self.row("holding-1", in: ledger)?.summary.worth == .aed(55_087_50))
    #expect(Self.row("holding-1", in: ledger)?.chip == HoldingChip(tone: .up, text: "50.0%"))

    let paid = try #require(try ledger.apply(.addHoldingEvent(
      "holding-1", Self.event(.payout, LocalDate(2026, 9, 1), amount: 18_000_00))))
    #expect(paid.title == "Noor Robotics paid out")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-3", holding: "holding-1", on: LocalDate(2026, 9, 1), kind: .payout, amountMinor: 18_000_00,
      order: 2))
    p = try #require(Self.position("holding-1", in: ledger))
    #expect(p.isClosed)
    #expect(p.closedAs == .paidOut)
    #expect(p.realisedMinor == 8_000_00)
    let snap = Self.snapshot(ledger)
    #expect(snap.groups.isEmpty)
    #expect(snap.total.worth == .aed(0))
    #expect(snap.closed.map(\.name) == ["Noor Robotics"])
    #expect(snap.closed.first?.resultText.rendered(hidden: false) == "Made 29,380.00")
    #expect(snap.closed.first?.detail == "Paid out 1 Sep 2026")

    // Undo opens it again.
    ledger.undo(paid)
    #expect(Self.position("holding-1", in: ledger)?.isClosed == false)
    #expect(Self.snapshot(ledger).closed.isEmpty)
  }

  @Test func writingItOffClosesItAtALoss() throws {
    let ledger = try Self.withCompany()
    let token = try #require(try ledger.apply(.addHoldingEvent("holding-1", Self.event(.writeoff, LocalDate(2026, 6, 1)))))
    #expect(token.title == "Harbour Coffee written off")
    #expect(ledger.state.investments.events.last == HoldingEvent(
      id: "holding-event-2", holding: "holding-1", on: LocalDate(2026, 6, 1), kind: .writeoff, order: 1))
    let p = try #require(Self.position("holding-1", in: ledger))
    #expect(p.basis == .closed(.writtenOff, LocalDate(2026, 6, 1)))
    #expect(p.closedAs == .writtenOff)
    #expect(p.realisedMinor == -10_000_00)
    #expect(p.worthMinor == 0 && p.costMinor == 0 && p.unitsMicro == 0)
    let snap = Self.snapshot(ledger)
    #expect(snap.total.worth == .aed(0))
    #expect(snap.closed.first?.resultText.rendered(hidden: false) == "Lost 10,000.00")
    #expect(snap.closed.first?.detail == "Written off 1 Jun 2026")
    #expect(!snap.isEmpty)
  }

  @Test func anEntryWithTheWrongFiguresIsRefused() throws {
    let ledger = try Self.withCompany()
    let before = ledger.state.investments
    let on = LocalDate(2026, 5, 1)
    let wrong: [HoldingEventDraft] = [
      Self.event(.buy, on),
      Self.event(.buy, on, amount: -1),
      Self.event(.buy, on, units: 0, amount: 100_00),
      Self.event(.buy, on, amount: 100_00, price: 10_000_000),
      Self.event(.buy, on, amount: 100_00, value: 100_00),
      Self.event(.sell, on, units: 5_000_000),
      Self.event(.sell, on, units: -5_000_000, amount: 100_00),
      Self.event(.sell, on, amount: InvestmentsEdit.maxMinor + 1),
      Self.event(.mark, on),
      Self.event(.mark, on, price: 10_000_000, value: 100_00),
      Self.event(.mark, on, price: -1),
      Self.event(.mark, on, value: -1),
      Self.event(.mark, on, units: 5_000_000, price: 10_000_000),
      Self.event(.mark, on, amount: 100_00, value: 100_00),
      Self.event(.convert, on),
      Self.event(.convert, on, units: 0),
      Self.event(.convert, on, units: 5_000_000, amount: 100_00),
      Self.event(.convert, on, units: 5_000_000, value: 100_00),
      Self.event(.convert, on, units: 5_000_000, price: -1),
      Self.event(.payout, on),
      Self.event(.payout, on, units: 5_000_000, amount: 100_00),
      Self.event(.payout, on, amount: 100_00, price: 10_000_000),
      Self.event(.writeoff, on, amount: 100_00),
      Self.event(.writeoff, on, units: 5_000_000),
    ]
    for draft in wrong {
      #expect(draft.refusal == .invalidAmount, "\(draft)")
      #expect(throws: ActionError.invalidAmount) { try ledger.apply(.addHoldingEvent("holding-1", draft)) }
    }
    let wordy = Self.event(.mark, on, value: 100_00, note: String(repeating: "n", count: 281))
    #expect(throws: ActionError.refused("Make the note shorter")) {
      try ledger.apply(.addHoldingEvent("holding-1", wordy))
    }
    #expect(throws: ActionError.notFound) {
      try ledger.apply(.addHoldingEvent("nothing", Self.event(.mark, on, value: 100_00)))
    }
    #expect(ledger.state.investments == before)

    // The same kinds with the right figures pass, the least they need and the most they may carry.
    let right: [HoldingEventDraft] = [
      Self.event(.buy, on, amount: 0),
      Self.event(.buy, on, units: 1, amount: InvestmentsEdit.maxMinor),
      Self.event(.sell, on, amount: 100_00),
      Self.event(.mark, on, price: 0),
      Self.event(.mark, on, value: 0),
      Self.event(.convert, on, units: 1),
      Self.event(.convert, on, units: 1, price: 0),
      Self.event(.payout, on, amount: 0),
      Self.event(.writeoff, on, note: String(repeating: "n", count: 280)),
    ]
    for draft in right {
      #expect(draft.refusal == nil, "\(draft)")
    }
  }

  @Test func voidingAnEntryTakesItOutAndUndoPutsItBack() throws {
    let ledger = Self.maya()
    let token = try #require(try ledger.apply(.voidHoldingEvent("e-lumen-mark")))
    #expect(token.title == "Entry removed")
    #expect(ledger.state.investments.event("e-lumen-mark")?.void == true)
    #expect(ledger.state.investments.events.count == MayaInvestments.events.count)

    // With its price gone Lumen Data is back at cost: USD 5,550.00.
    let row = try #require(Self.row(MayaInvestments.lumen, in: ledger))
    #expect(row.summary.worth == .aed(20_382_38))
    #expect(row.chip == HoldingChip(tone: .level, text: "At cost"))
    #expect(row.detail == "60 shares · at cost")
    #expect(row.basis == .trade(LocalDate(2024, 8, 20)))
    let snap = Self.snapshot(ledger)
    #expect(snap.total.worth == .aed(176_734_88))
    #expect(snap.total.putIn == .aed(157_232_68))
    #expect(snap.detail(MayaInvestments.lumen)?.timeline.map(\.id) == ["e-lumen-buy"])
    #expect(snap.detail(MayaInvestments.lumen)?.timeline.map(\.canVoid) == [false])
    // Its price was the one check it had, so it now has none.
    #expect(snap.note == InvestmentsNote(holding: MayaInvestments.lumen, text: "Lumen Data has no price yet."))
    #expect(snap.detail(MayaInvestments.lumen)?.note == "You haven't set a price yet.")

    #expect(throws: ActionError.notFound) { try ledger.apply(.voidHoldingEvent("e-lumen-mark")) }
    #expect(throws: ActionError.notFound) { try ledger.apply(.voidHoldingEvent("nothing")) }

    ledger.undo(token)
    #expect(ledger.state.investments == MayaInvestments.state)
    #expect(Self.snapshot(ledger).total.worth == .aed(189_405_00))
  }

  // MARK: Broker statements

  @Test func importingAStatementShowsWhatTheBrokerHolds() throws {
    let ledger = InMemoryLedger()
    let r0 = ledger.revision
    #expect(try ledger.apply(.importBrokerStatement(MayaInvestments.statement)) == nil)
    #expect(ledger.revision > r0)
    #expect(ledger.state.investments.statements == [MayaInvestments.statement])
    #expect(ledger.state.investments.holdings.isEmpty)

    let snap = Self.snapshot(ledger)
    #expect(snap.groups.map(\.label) == ["US shares", "Cash"])
    #expect(snap.groups.map(\.total) == [.aed(74_830_86), .aed(1_086_64)])
    #expect(snap.total.worth == .aed(75_917_50))
    #expect(snap.total.putIn == .aed(60_680_30))
    #expect(snap.freshness == "Prices from Friday's close")
    #expect(snap.connections.map(\.id) == ["ibkr-1"])
    #expect(snap.connections.map(\.holdings) == [3])
    #expect(snap.split(.pricing)?.parts.map(\.name) == ["Priced by the market"])
    #expect(snap.countLine == "3 holdings and cash")
    #expect(InvestmentsEngine.hasHoldings(ledger.state))
  }

  @Test func aNewerStatementReplacesTheOneThatStandsAndAnOlderOneIsIgnored() throws {
    let ledger = InMemoryLedger()
    try ledger.apply(.importBrokerStatement(MayaInvestments.statement))

    var older = MayaInvestments.statement
    older.id = "stmt-older"
    older.asOf = LocalDate(2026, 10, 2)
    older.positions = []
    #expect(try ledger.apply(.importBrokerStatement(older)) == nil)
    #expect(ledger.state.investments.statements == [MayaInvestments.statement])

    // The same day again: the later import stands.
    var again = MayaInvestments.statement
    again.id = "stmt-again"
    again.positions[0].priceMicro = 170_000_000
    try ledger.apply(.importBrokerStatement(again))
    #expect(ledger.state.investments.statements == [again])
    #expect(Self.row("ibkr-1:NVDA.NASDAQ", in: ledger)?.summary.worth == .aed(28_094_63))

    var newer = MayaInvestments.statement
    newer.id = "stmt-newer"
    newer.asOf = Self.today
    newer.cash = []
    try ledger.apply(.importBrokerStatement(newer))
    #expect(ledger.state.investments.statements == [newer])
    let snap = Self.snapshot(ledger)
    #expect(snap.freshness == "Prices from today")
    #expect(snap.groups.map(\.kind) == [.usShares])
    #expect(snap.total.worth == .aed(74_830_86))
  }

  @Test func eachConnectionKeepsItsPlaceAndItsOwnStatement() throws {
    let ledger = InMemoryLedger()
    try ledger.apply(.importBrokerStatement(MayaInvestments.statement))
    var second = MayaInvestments.statement
    second.id = "stmt-second"
    second.connection = "ibkr-2"
    second.label = "Second account"
    second.asOf = LocalDate(2026, 10, 7)
    try ledger.apply(.importBrokerStatement(second))
    #expect(ledger.state.investments.statements == [MayaInvestments.statement, second])

    var first = MayaInvestments.statement
    first.id = "stmt-first-again"
    first.asOf = Self.today
    try ledger.apply(.importBrokerStatement(first))
    #expect(ledger.state.investments.statements == [first, second])

    let snap = Self.snapshot(ledger)
    #expect(snap.connections.map(\.id) == ["ibkr-1", "ibkr-2"])
    #expect(snap.connections.map(\.line) == ["Prices from today", "Prices from Wednesday's close"])
    #expect(snap.total.worth == .aed(151_835_00))
    #expect(snap.split(.place)?.parts.map(\.name) == ["Interactive Brokers", "Second account"])
    #expect(snap.split(.place)?.parts.map(\.percent) == [50, 50])
    #expect(Self.row("ibkr-2:NVDA.NASDAQ", in: ledger) != nil)
  }

  @Test func aStatementThatCannotBeKeptIsRefused() throws {
    let ledger = InMemoryLedger()
    var tooMany = MayaInvestments.statement
    tooMany.positions = (0..<61).map { i in
      BrokerPosition(
        key: "K\(i)", symbol: "K\(i)", name: "Holding \(i)", market: "NASDAQ", asset: "stock", currency: "USD",
        unitsMicro: 1_000_000, priceMicro: 10_000_000, costMinor: 10_00)
    }
    #expect(throws: ActionError.refused("A statement holds up to 60 holdings and 20 cash balances")) {
      try ledger.apply(.importBrokerStatement(tooMany))
    }
    var tooMuchCash = MayaInvestments.statement
    tooMuchCash.cash = InvestmentsRuleTests.codes(21).map { BrokerCash(currency: $0, amountMinor: 1_00) }
    #expect(throws: ActionError.refused(InvestmentsEdit.statementTooLarge)) {
      try ledger.apply(.importBrokerStatement(tooMuchCash))
    }
    var nowhere = MayaInvestments.statement
    nowhere.connection = ""
    #expect(throws: ActionError.notFound) { try ledger.apply(.importBrokerStatement(nowhere)) }
    #expect(ledger.state.investments == .empty)

    // Sixty and twenty are the most a statement holds.
    var full = tooMany
    full.positions.removeLast()
    full.cash = Array(tooMuchCash.cash.dropLast())
    try ledger.apply(.importBrokerStatement(full))
    #expect(Self.snapshot(ledger).connections.map(\.holdings) == [60])
    #expect(Self.snapshot(ledger).details.count == 80)
  }

  @Test func removingAConnectionTakesItsHoldingsAwayAndUndoBringsThemBack() throws {
    let ledger = Self.maya()
    let token = try #require(try ledger.apply(.removeBrokerConnection(MayaInvestments.connection)))
    #expect(token.title == "Removed Interactive Brokers")
    #expect(ledger.state.investments.statements == [
      BrokerStatement(
        id: "stmt-ibkr-1", connection: "ibkr-1", broker: "ibkr", label: "Interactive Brokers",
        asOf: LocalDate(2026, 10, 9), base: "USD", removed: true)
    ])
    #expect(ledger.state.investments.liveStatements.isEmpty)
    #expect(ledger.state.investments.holdings == MayaInvestments.holdings)

    let snap = Self.snapshot(ledger)
    #expect(snap.groups.map(\.kind) == [.uaeShares, .startups, .privateCompanies])
    #expect(snap.total.worth == .aed(113_487_50))
    #expect(snap.total.putIn == .aed(96_552_38))
    #expect(snap.freshness == "Values set by you")
    #expect(snap.connections.isEmpty)
    #expect(snap.detail("ibkr-1:NVDA.NASDAQ") == nil)
    #expect(snap.split(.pricing)?.parts.map(\.name) == ["Set by you"])
    #expect(snap.countLine == "5 holdings")

    #expect(throws: ActionError.notFound) { try ledger.apply(.removeBrokerConnection(MayaInvestments.connection)) }
    #expect(throws: ActionError.notFound) { try ledger.apply(.removeBrokerConnection("nothing")) }

    ledger.undo(token)
    #expect(ledger.state.investments == MayaInvestments.state)
    #expect(Self.snapshot(ledger).total.worth == .aed(189_405_00))
  }

  @Test func aRemovalIsFinalAndConnectingAgainComesInUnderANewConnection() throws {
    let ledger = Self.maya()
    try ledger.apply(.removeBrokerConnection(MayaInvestments.connection))
    let removed = ledger.state.investments

    // Nothing brings the removed connection back, whatever its date (11.3).
    var older = MayaInvestments.statement
    older.id = "stmt-older"
    older.asOf = LocalDate(2026, 10, 8)
    #expect(try ledger.apply(.importBrokerStatement(older)) == nil)
    #expect(try ledger.apply(.importBrokerStatement(MayaInvestments.statement)) == nil)
    var newer = MayaInvestments.statement
    newer.id = "stmt-newer"
    newer.asOf = Self.today
    #expect(try ledger.apply(.importBrokerStatement(newer)) == nil)
    #expect(ledger.state.investments == removed)
    #expect(ledger.state.investments.liveStatements.isEmpty)

    // Connecting again writes under a new connection, and the broker is back.
    var again = MayaInvestments.statement
    again.id = "stmt-ibkr-2"
    again.connection = "ibkr-2"
    try ledger.apply(.importBrokerStatement(again))
    #expect(ledger.state.investments.liveStatements == [again])
    #expect(Self.snapshot(ledger).connections.map(\.id) == ["ibkr-2"])
    #expect(Self.snapshot(ledger).total.worth == .aed(189_405_00))
  }

  // MARK: The shared edit

  @Test func theSharedEditHandlesTheSevenAndLeavesTheRestAlone() throws {
    let facts = HoldingFacts(name: "Gold bars", kind: .other, currency: "AED")
    let seven: [LedgerEdit] = [
      .addHolding(HoldingDraft(facts: facts, boughtOn: Self.today, putInMinor: 900_00)),
      .editHolding("h", facts), .removeHolding("h"),
      .addHoldingEvent("h", Self.event(.mark, Self.today, value: 950_00)), .voidHoldingEvent("e"),
      .importBrokerStatement(MayaInvestments.statement), .removeBrokerConnection("ibkr-1"),
    ]
    #expect(seven.allSatisfy { InvestmentsEdit.handles($0) })
    #expect(!InvestmentsEdit.handles(.setDisplayName("Maya")))
    #expect(!InvestmentsEdit.handles(.setFaceIDLock(true)))
    #expect(!InvestmentsEdit.handles(.setRate(currency: "EUR", rateMicro: 4_000_000)))

    var state = MayaInvestments.state
    var minted = 0
    let title = try InvestmentsEdit.apply(.setDisplayName("Maya"), to: &state, today: Self.today) { _ in
      minted += 1
      return "x"
    }
    #expect(title == nil)
    #expect(minted == 0)
    #expect(state == MayaInvestments.state)

    // Any store can use it with ids of its own.
    var ids = ["h9", "e9", "e10"].makeIterator()
    let added = try InvestmentsEdit.apply(
      .addHolding(HoldingDraft(facts: facts, boughtOn: Self.today, putInMinor: 900_00, nowValueMinor: 950_00)),
      to: &state, today: Self.today
    ) { _ in ids.next() ?? "?" }
    #expect(added == "Added Gold bars")
    #expect(state.holdings.last == Holding(id: "h9", facts: facts, active: true, order: 5))
    #expect(state.events.suffix(2).map(\.id) == ["e9", "e10"])
    #expect(state.events.suffix(2).map(\.order) == [10, 11])
  }

  @Test func everyEngineStillReadsMayaWithInvestments() {
    let ledger = Self.maya()
    _ = HomeEngine.snapshot(ledger.state, now: ledger.now)
    _ = ProfileEngine.snapshot(ledger.state, now: ledger.now)
    _ = AccountsEngine.snapshot(ledger.state, now: ledger.now)
    #expect(Self.snapshot(ledger) == InvestmentsEngine.snapshot(Scenario.maya.state, now: MayaLedger.now))
  }
}
