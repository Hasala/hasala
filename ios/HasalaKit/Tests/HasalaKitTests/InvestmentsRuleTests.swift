import HasalaMocks
@testable import HasalaModels
import Testing

/// Contract 11.5 to 11.7: one rule for the holdings you track yourself, totals that keep their sign, and the
/// Kit refusing what the op refuses. Every figure here was worked by hand from the rule, not read back from
/// the code: the sums are in the comments. Dates are in 2026 unless they say otherwise; today is Saturday
/// 10 October 2026.
@MainActor
@Suite("Investments · one rule for your holdings")
struct InvestmentsRuleTests {
  typealias E = InvestmentsEngineTests

  static let today = MayaLedger.now.date

  static func on(_ month: Int, _ day: Int, _ year: Int = 2026) -> LocalDate { LocalDate(year, month, day) }

  /// Whole units as millionths.
  static func u(_ whole: Int64) -> Int64 { whole * 1_000_000 }

  /// `n` different made-up currency codes: "AAX", "ABX", …
  static func codes(_ n: Int) -> [String] {
    let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    return (0..<n).map { i in String([letters[i / 26], letters[i % 26], "X"]) }
  }

  static let dune = E.holding("h", "Dune Foods", kind: .listed, symbol: "DUNE", market: "DFM", instrument: .shares)
  static let gold = E.holding("h", "Gold bars", kind: .other)
  static let harbour = E.holding("h", "Harbour Coffee", kind: .privateCompany, instrument: .shares)
  static let noor = E.holding("h", "Noor Robotics", kind: .startup, currency: "USD", instrument: .safe)

  static func word(_ snap: InvestmentsSnapshot, _ id: HoldingID = "h") -> String? {
    E.shown(E.row(id, in: snap)?.summary.word)
  }

  static func percent(_ snap: InvestmentsSnapshot, _ id: HoldingID = "h") -> String? {
    E.row(id, in: snap)?.summary.percentText
  }

  /// A ledger holding these holdings and events, numbered in the order written.
  static func ledger(_ holdings: [Holding], _ events: [HoldingEvent] = [], statements: [BrokerStatement] = [])
    -> InMemoryLedger
  {
    var s = MayaLedger.state
    s.investments = InvestmentsState(holdings: holdings, events: E.numbered(events), statements: statements)
    return InMemoryLedger(state: s)
  }

  static func draft(
    _ kind: HoldingEventKind, _ on: LocalDate, units: Int64? = nil, amount: Int64? = nil, price: Int64? = nil,
    value: Int64? = nil, note: String? = nil
  ) -> HoldingEventDraft {
    HoldingEventDraft(
      on: on, kind: kind, unitsMicro: units, amountMinor: amount, priceMicro: price, valueMinor: value, note: note)
  }

  // MARK: 11.5, the walk-through

  @Test func theWalkThroughOfOneHolding() throws {
    // 1. 100 shares for 1,000.00: one buy alone is worth what was paid.
    var events = [E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100))]
    var p = E.position(Self.dune, events)
    #expect(p.unitsMicro == Self.u(100) && p.costMinor == 1_000_00 && p.worthMinor == 1_000_00)
    #expect(p.basis == .trade(Self.on(1, 1)) && p.tradeKind == .buy)
    #expect(p.lastChecked == Self.on(1, 1))
    #expect(p.countsUnits && !p.isChecked)
    var snap = E.snapshot([Self.dune], events)
    #expect(Self.word(snap) == "At cost")
    #expect(E.row("h", in: snap)?.chip == HoldingChip(tone: .level, text: "At cost"))

    // 2. A price of 12.00: 100 × 12.00 = 1,200.00, up 200.00 on 1,000.00.
    events.append(E.price(Self.on(3, 1), 12_000_000))
    p = E.position(Self.dune, events)
    #expect(p.worthMinor == 1_200_00 && p.basis == .price(Self.on(3, 1)) && p.lastChecked == Self.on(3, 1))
    #expect(p.isChecked)
    snap = E.snapshot([Self.dune], events)
    #expect(Self.word(snap) == "Up 200.00")
    #expect(Self.percent(snap) == "20.0%")

    // 3. 50 more for 700.00, so 14.00 a share: 150 × 14.00 = 2,100.00 on 1,700.00, up 400.00 (23.5%).
    events.append(E.buy(Self.on(4, 1), 700_00, units: Self.u(50)))
    p = E.position(Self.dune, events)
    #expect(p.unitsMicro == Self.u(150) && p.costMinor == 1_700_00 && p.worthMinor == 2_100_00)
    #expect(p.basis == .trade(Self.on(4, 1)) && p.tradeKind == .buy && p.lastChecked == Self.on(4, 1))
    #expect(p.priceMicro == 14_000_000)
    snap = E.snapshot([Self.dune], events)
    #expect(Self.word(snap) == "Up 400.00")
    #expect(Self.percent(snap) == "23.5%")

    // 4. 60 sold for 900.00: they take 1,700.00 × 60 / 150 = 680.00 of the cost, so 220.00 made; the 90
    // left at 900.00 / 60 = 15.00 are 1,350.00 on 1,020.00, up 330.00 (32.4%).
    events.append(E.sell(Self.on(5, 1), 900_00, units: Self.u(60)))
    p = E.position(Self.dune, events)
    #expect(p.unitsMicro == Self.u(90) && p.costMinor == 1_020_00 && p.realisedMinor == 220_00)
    #expect(p.worthMinor == 1_350_00 && p.basis == .trade(Self.on(5, 1)) && p.tradeKind == .sell)
    snap = E.snapshot([Self.dune], events)
    #expect(Self.word(snap) == "Up 330.00")
    #expect(Self.percent(snap) == "32.4%")
    let made = try #require(snap.detail("h")?.sections.flatMap(\.rows).first { $0.label == "Made on sales" })
    #expect(E.shown(made.value) == "220.00")

    // 5. The last 90 sold for 1,260.00: they take the 1,020.00 left, 240.00 more made, 460.00 in all. Closed
    // as sold: 2,160.00 back on 1,700.00 put in, 27.1%.
    events.append(E.sell(Self.on(6, 1), 1_260_00, units: Self.u(90)))
    p = E.position(Self.dune, events)
    #expect(p.unitsMicro == 0 && p.costMinor == 0 && p.worthMinor == 0 && p.realisedMinor == 460_00)
    #expect(p.boughtMinor == 1_700_00)
    #expect(p.basis == .closed(.sold, Self.on(6, 1)) && p.closedAs == .sold && p.isClosed)
    #expect(p.countsUnits)
    snap = E.snapshot([Self.dune], events)
    #expect(snap.groups.isEmpty)
    #expect(snap.closed.map(\.detail) == ["Sold 1 Jun 2026"])
    #expect(E.shown(snap.closed.first?.resultText) == "Made 460.00")
    #expect(snap.detail("h")?.summary.percentText == "27.1%")
    #expect(snap.detail("h")?.overline == "Sold 1 Jun 2026")
    #expect(snap.detail("h")?.update == nil)
    #expect(snap.detail("h")?.actions.map(\.kind) == [.buy])
    #expect(snap.detail("h")?.actions.map(\.title) == ["Bought again"])
    #expect(snap.detail("h")?.actions.map(\.asksUnits) == [true])

    // 6. Bought 50 again for 700.00: open again, at cost, and the 460.00 made stays.
    events.append(E.buy(Self.on(7, 1), 700_00, units: Self.u(50)))
    p = E.position(Self.dune, events)
    #expect(!p.isClosed && p.unitsMicro == Self.u(50) && p.costMinor == 700_00 && p.worthMinor == 700_00)
    #expect(p.realisedMinor == 460_00 && p.boughtMinor == 2_400_00)
    #expect(p.basis == .trade(Self.on(7, 1)) && p.lastChecked == Self.on(7, 1) && !p.isChecked)
    snap = E.snapshot([Self.dune], events)
    #expect(Self.word(snap) == "At cost")
    #expect(snap.closed.isEmpty)
    let still = try #require(snap.detail("h")?.sections.flatMap(\.rows).first { $0.label == "Made on sales" })
    #expect(E.shown(still.value) == "460.00")

    // 6b. Those 50 sold for 650.00: 50.00 lost on them, 410.00 made in all, on 2,400.00 put in (17.1%).
    events.append(E.sell(Self.on(8, 1), 650_00, units: Self.u(50)))
    p = E.position(Self.dune, events)
    #expect(p.closedAs == .sold && p.basis == .closed(.sold, Self.on(8, 1)) && p.realisedMinor == 410_00)
    snap = E.snapshot([Self.dune], events)
    #expect(E.shown(snap.closed.first?.resultText) == "Made 410.00")
    #expect(snap.detail("h")?.summary.percentText == "17.1%")
  }

  // MARK: 11.5, money without units

  static let goldBase = [
    E.buy(on(1, 1), 10_000_00), E.value(on(3, 1), 15_000_00), E.buy(on(4, 1), 5_000_00),
  ]

  @Test func moneyWithoutUnitsMovesItsValue() {
    // 10,000.00 in, valued at 15,000.00.
    var p = E.position(Self.gold, Array(Self.goldBase.prefix(2)))
    #expect(p.worthMinor == 15_000_00 && p.costMinor == 10_000_00 && p.basis == .value(Self.on(3, 1)))
    #expect(!p.countsUnits && p.isChecked)

    // 5,000.00 more goes onto the value: 20,000.00 on 15,000.00 (33.3%), still checked on 1 Mar.
    p = E.position(Self.gold, Self.goldBase)
    #expect(p.worthMinor == 20_000_00 && p.costMinor == 15_000_00 && p.lastChecked == Self.on(3, 1))
    #expect(Self.percent(E.snapshot([Self.gold], Self.goldBase)) == "33.3%")

    // 9a. 8,000.00 taken out: 12,000.00 on 7,000.00, up 5,000.00 (71.4%), nothing made yet.
    let a = Self.goldBase + [E.sell(Self.on(5, 1), 8_000_00)]
    p = E.position(Self.gold, a)
    #expect(p.worthMinor == 12_000_00 && p.costMinor == 7_000_00 && p.realisedMinor == 0)
    #expect(Self.percent(E.snapshot([Self.gold], a)) == "71.4%")

    // 9b. 18,000.00 taken out: all 15,000.00 put in came back and 3,000.00 more; 2,000.00 of value is left.
    let b = Self.goldBase + [E.sell(Self.on(5, 1), 18_000_00)]
    p = E.position(Self.gold, b)
    #expect(p.worthMinor == 2_000_00 && p.costMinor == 0 && p.realisedMinor == 3_000_00 && !p.isClosed)
    let snapB = E.snapshot([Self.gold], b)
    #expect(Self.word(snapB) == "Up 2,000.00")
    #expect(Self.percent(snapB) == nil)
    #expect(E.row("h", in: snapB)?.summary.hasPutIn == false)

    // 9c. 25,000.00 taken out: nothing put in and no value left, so it closes as sold: 25,000.00 back on
    // 15,000.00, made 10,000.00 (66.7%).
    let c = Self.goldBase + [E.sell(Self.on(5, 1), 25_000_00)]
    p = E.position(Self.gold, c)
    #expect(p.isClosed && p.closedAs == .sold && p.basis == .closed(.sold, Self.on(5, 1)))
    #expect(p.worthMinor == 0 && p.realisedMinor == 10_000_00 && p.boughtMinor == 15_000_00)
    let snapC = E.snapshot([Self.gold], c)
    #expect(snapC.closed.map(\.detail) == ["Sold 1 May 2026"])
    #expect(E.shown(snapC.closed.first?.resultText) == "Made 10,000.00")
    #expect(snapC.detail("h")?.summary.percentText == "66.7%")
    // It counted no units, so buying again puts money in.
    #expect(snapC.detail("h")?.actions.map(\.asksUnits) == [false])
  }

  @Test func aBackdatedSaleDoesNotUnseatALaterPrice() {
    // Typed after the price, dated before it: 40 of 100 sold for 440.00 on 15 Feb take 400.00 of the cost.
    // The price of 1 Mar is still the newest fact: 60 × 12.00 = 720.00 on 600.00, up 120.00 (20.0%).
    let events = [
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.price(Self.on(3, 1), 12_000_000),
      E.sell(Self.on(2, 15), 440_00, units: Self.u(40)),
    ]
    let p = E.position(Self.dune, events)
    #expect(p.worthMinor == 720_00 && p.costMinor == 600_00 && p.realisedMinor == 40_00)
    #expect(p.basis == .price(Self.on(3, 1)))
    #expect(Self.percent(E.snapshot([Self.dune], events)) == "20.0%")
  }

  // MARK: ENGINE-6, a trade after a value

  static let converted = [
    E.buy(on(1, 1), 10_000_00), E.value(on(3, 1), 12_000_00), E.convert(on(4, 1), units: u(2_500)),
  ]

  @Test func aConvertedSafeThenTradedFollowsTheTrade() {
    // A convert with no price keeps the value: 12,000.00 for 2,500 shares.
    var p = E.position(Self.noor, Self.converted)
    #expect(p.worthMinor == 12_000_00 && p.unitsMicro == Self.u(2_500) && p.countsUnits)
    #expect(p.basis == .value(Self.on(3, 1)))

    // (a) 500 sold for 4,000.00: they take 10,000.00 × 500 / 2,500 = 2,000.00, so 2,000.00 made; the
    // 2,000 left at 8.00 are 16,000.00 on 8,000.00, up 100.0%.
    p = E.position(Self.noor, Self.converted + [E.sell(Self.on(5, 1), 4_000_00, units: Self.u(500))])
    #expect(p.worthMinor == 16_000_00 && p.costMinor == 8_000_00 && p.realisedMinor == 2_000_00)
    #expect(p.unitsMicro == Self.u(2_000) && p.basis == .trade(Self.on(5, 1)))

    // (b) 500 bought for 4,000.00 instead: 3,000 at 8.00 are 24,000.00 on 14,000.00, up 10,000.00 (71.4%).
    p = E.position(Self.noor, Self.converted + [E.buy(Self.on(5, 1), 4_000_00, units: Self.u(500))])
    #expect(p.worthMinor == 24_000_00 && p.costMinor == 14_000_00 && p.unitsMicro == Self.u(3_000))
    let snap = E.snapshot(
      [Self.noor], Self.converted + [E.buy(Self.on(5, 1), 4_000_00, units: Self.u(500))])
    #expect(Self.percent(snap) == "71.4%")
  }

  @Test func unitsOnAHoldingThatCountsNoneAreIgnoredAndRefused() throws {
    // (c) 1,000.00 in with no units, valued at 1,500.00, then 10 units for 200.00: the units are not counted
    // and the 200.00 goes onto the value: 1,700.00 on 1,200.00, up 500.00 (41.7%).
    let events = [
      E.buy(Self.on(1, 1), 1_000_00), E.value(Self.on(3, 1), 1_500_00),
      E.buy(Self.on(4, 1), 200_00, units: Self.u(10)),
    ]
    let p = E.position(Self.gold, events)
    #expect(p.worthMinor == 1_700_00 && p.costMinor == 1_200_00 && p.unitsMicro == 0 && !p.countsUnits)
    #expect(p.basis == .value(Self.on(3, 1)))
    #expect(Self.percent(E.snapshot([Self.gold], events)) == "41.7%")

    // The Kit does not write it.
    let ledger = Self.ledger([Self.gold], Array(events.prefix(2)))
    let before = ledger.state.investments
    #expect(throws: ActionError.refused(InvestmentsEdit.unitsNotCounted)) {
      try ledger.apply(.addHoldingEvent("h", Self.draft(.buy, Self.on(4, 1), units: Self.u(10), amount: 200_00)))
    }
    #expect(throws: ActionError.refused(InvestmentsEdit.unitsNotCounted)) {
      try ledger.apply(.addHoldingEvent("h", Self.draft(.sell, Self.on(4, 1), units: Self.u(10), amount: 200_00)))
    }
    #expect(ledger.state.investments == before)
  }

  // MARK: ENGINE-7, a price from a trade

  @Test func aTradePricesTheWholeHolding() throws {
    let base = [E.buy(Self.on(1, 1), 12_240_00, units: Self.u(1_000)), E.price(Self.on(3, 1), 13_450_000)]
    // (14) 100 more for 100.00 is 1.00 a share for all 1,100: 1,100.00 on 12,340.00, down 11,240.00 (91.1%).
    let token = base + [E.buy(Self.on(4, 1), 100_00, units: Self.u(100))]
    var p = E.position(Self.dune, token)
    #expect(p.worthMinor == 1_100_00 && p.costMinor == 12_340_00 && p.basis == .trade(Self.on(4, 1)))
    var snap = E.snapshot([Self.dune], token)
    #expect(Self.word(snap) == "Down 11,240.00")
    #expect(Self.percent(snap) == "91.1%")
    // The sheet says so before it is saved.
    let held = E.position(Self.dune, base)
    #expect(held.tradeLine(.buy, unitsMicro: Self.u(100), amountMinor: 100_00) == "Sets all 1,100 shares at AED 1.00")

    // (14b) For nothing, the price of 13.45 stands: 1,100 × 13.45 = 14,795.00 on 12,240.00, up 2,555.00 (20.9%).
    let free = base + [E.buy(Self.on(4, 1), 0, units: Self.u(100))]
    p = E.position(Self.dune, free)
    #expect(p.worthMinor == 14_795_00 && p.costMinor == 12_240_00 && p.basis == .price(Self.on(3, 1)))
    snap = E.snapshot([Self.dune], free)
    #expect(Self.word(snap) == "Up 2,555.00")
    #expect(Self.percent(snap) == "20.9%")
    #expect(held.tradeLine(.buy, unitsMicro: Self.u(100), amountMinor: 0) == nil)

    // (17b) 3 for 100.00, 7 for 233.33, then 1 sold for 33.33: it takes 333.33 / 10 = 33.33 of the cost
    // (33.333 half up), so 300.00 is left; 9 at 33.33 are 299.97, down 0.03.
    let small = [
      E.buy(Self.on(1, 1), 100_00, units: Self.u(3)), E.buy(Self.on(2, 1), 233_33, units: Self.u(7)),
      E.sell(Self.on(3, 1), 33_33, units: Self.u(1)),
    ]
    p = E.position(Self.dune, small)
    #expect(p.costMinor == 300_00 && p.worthMinor == 299_97 && p.realisedMinor == 0)
    snap = E.snapshot([Self.dune], small)
    #expect(Self.word(snap) == "Down 0.03")
    #expect(Self.percent(snap) == "<0.1%")
  }

  @Test func whatATradeWillDoIsSaidOnTheSheet() {
    let one = E.position(Self.dune, [E.buy(Self.on(1, 1), 100_00, units: Self.u(1))])
    #expect(one.tradeLine(.buy, unitsMicro: Self.u(1), amountMinor: 120_00) == "Sets all 2 shares at AED 120.00")
    #expect(one.tradeLine(.sell, unitsMicro: Self.u(1), amountMinor: 130_00) == "Sells your 1 share. It moves to Closed.")
    let held = E.position(Self.dune, [E.buy(Self.on(1, 1), 1_500_00, units: Self.u(150))])
    #expect(held.tradeLine(.sell, unitsMicro: Self.u(60), amountMinor: 900_00) == "Sets the 90 shares left at AED 15.00")
    #expect(held.tradeLine(.sell, unitsMicro: Self.u(149), amountMinor: 1_490_00) == "Sets the 1 share left at AED 10.00")
    #expect(held.tradeLine(.sell, unitsMicro: Self.u(200), amountMinor: 900_00) == "Sells all 150 shares. It moves to Closed.")
    #expect(held.tradeLine(.sell, unitsMicro: nil, amountMinor: 900_00) == nil)
    let first = E.position(Self.dune, [E.buy(Self.on(1, 1), 0)])
    #expect(first.tradeLine(.buy, unitsMicro: Self.u(1), amountMinor: 50_00) == "Sets your 1 share at AED 50.00")
    // Money that counts no units has no price to set.
    #expect(E.position(Self.gold, [E.buy(Self.on(1, 1), 1_000_00)]).tradeLine(.buy, unitsMicro: nil, amountMinor: 5_00) == nil)
  }

  @Test func aConvertWithoutAPriceKeepsTheWorth() {
    // (16) 100 shares for 1,000.00, then 1,000 after a split with no price: still 1,000.00, now a value dated
    // on the buy it came from.
    let p = E.position(Self.harbour, [
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.convert(Self.on(2, 1), units: Self.u(1_000)),
    ])
    #expect(p.worthMinor == 1_000_00 && p.unitsMicro == Self.u(1_000) && p.basis == .value(Self.on(1, 1)))
    #expect(p.lastChecked == Self.on(1, 1) && !p.isChecked)
  }

  @Test func anOldHoldingAddedTodayHasNoPriceYet() throws {
    let ledger = InMemoryLedger()
    try ledger.apply(.addHolding(InvestmentsLedgerTests.shares(bought: LocalDate(2015, 3, 1))))
    let snap = InvestmentsEngine.snapshot(ledger.state, now: ledger.now)
    #expect(snap.note == InvestmentsNote(holding: "holding-1", text: "Dune Foods has no price yet."))
    #expect(snap.detail("holding-1")?.note == "You haven't set a price yet.")
    // Bought this year, it is not asked about.
    let recent = InMemoryLedger()
    try recent.apply(.addHolding(InvestmentsLedgerTests.shares(bought: LocalDate(2026, 6, 1))))
    #expect(InvestmentsEngine.snapshot(recent.state, now: recent.now).note == nil)
    // Money with no units asks for a value.
    let safe = InMemoryLedger()
    try safe.apply(.addHolding(HoldingDraft(
      facts: HoldingFacts(name: "Gold bars", kind: .other, currency: "AED"), boughtOn: LocalDate(2019, 5, 1),
      putInMinor: 900_00)))
    #expect(InvestmentsEngine.snapshot(safe.state, now: safe.now).note?.text == "Gold bars has no value yet.")
  }

  // MARK: ENGINE-8, closing as sold

  @Test func buyingAgainIsNotPricedByAnOldMark() {
    let sold = [
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.price(Self.on(3, 1), 12_000_000),
      E.sell(Self.on(6, 1), 1_300_00, units: Self.u(100)),
    ]
    var p = E.position(Self.dune, sold)
    #expect(p.closedAs == .sold && p.realisedMinor == 300_00)
    // 50 for 700.00 are worth 700.00, not 50 × 12.00.
    p = E.position(Self.dune, sold + [E.buy(Self.on(7, 1), 700_00, units: Self.u(50))])
    #expect(p.worthMinor == 700_00 && p.basis == .trade(Self.on(7, 1)))
    // For nothing they are worth what was put in: nothing.
    p = E.position(Self.dune, sold + [E.buy(Self.on(7, 1), 0, units: Self.u(50))])
    #expect(p.worthMinor == 0 && p.basis == .cost && p.unitsMicro == Self.u(50) && !p.isClosed)
    // (24) Selling more than is held sells what is held: 500.00 made, closed as sold.
    p = E.position(Self.dune, [
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.sell(Self.on(6, 1), 1_500_00, units: Self.u(150)),
    ])
    #expect(p.closedAs == .sold && p.realisedMinor == 500_00 && p.unitsMicro == 0)
  }

  @Test func aPayoutAfterASaleIsFinal() {
    // (23) Sold all for 1,300.00, then 50.00 more paid out: 350.00 made, 1,350.00 back on 1,000.00 (35.0%).
    let events = [
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.sell(Self.on(6, 1), 1_300_00, units: Self.u(100)),
      E.payout(Self.on(7, 1), 50_00), E.buy(Self.on(8, 1), 500_00, units: Self.u(10)),
    ]
    let p = E.position(Self.harbour, events)
    #expect(p.closedAs == .paidOut && p.basis == .closed(.paidOut, Self.on(7, 1)) && p.realisedMinor == 350_00)
    let snap = E.snapshot([Self.harbour], events)
    #expect(snap.closed.map(\.detail) == ["Paid out 1 Jul 2026"])
    #expect(E.shown(snap.closed.first?.resultText) == "Made 350.00")
    #expect(snap.detail("h")?.summary.percentText == "35.0%")
    // The buy after it is listed and counts for nothing.
    #expect(snap.detail("h")?.timeline.map(\.counted) == [false, true, true, true])
    #expect(snap.detail("h")?.timeline.first?.title == "Bought")
    #expect(snap.detail("h")?.actions.isEmpty == true)
  }

  @Test func aSaleBelowCostAndEntriesOnOneDay() {
    // (15) 100 for 1,025.00, 40 sold for 395.00: they take 410.00, so 15.00 lost; 60 at 9.875 are 592.50 on
    // 615.00, down 22.50 (3.7%).
    let low = [E.buy(Self.on(1, 1), 1_025_00, units: Self.u(100)), E.sell(Self.on(2, 1), 395_00, units: Self.u(40))]
    var p = E.position(Self.dune, low)
    #expect(p.costMinor == 615_00 && p.realisedMinor == -15_00 && p.worthMinor == 592_50)
    let snap = E.snapshot([Self.dune], low)
    #expect(Self.word(snap) == "Down 22.50")
    #expect(Self.percent(snap) == "3.7%")
    let lost = snap.detail("h")?.sections.flatMap(\.rows).first { $0.label == "Lost on sales" }
    #expect(E.shown(lost?.value) == "15.00")

    // (18) All on one day, in the order written: the last trade wins: 150 at 14.00 = 2,100.00 on 1,700.00.
    p = E.position(Self.dune, [
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.price(Self.on(1, 1), 13_450_000),
      E.buy(Self.on(1, 1), 700_00, units: Self.u(50)),
    ])
    #expect(p.worthMinor == 2_100_00 && p.costMinor == 1_700_00 && p.basis == .trade(Self.on(1, 1)))
  }

  // MARK: ENGINE-5, what can be done

  @Test func actionsFollowTheState() throws {
    func page(_ h: Holding, _ events: [HoldingEvent]) throws -> HoldingDetail {
      try #require(E.snapshot([h], events).detail(h.id))
    }
    let shares = try page(Self.dune, [E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100))])
    #expect(shares.actions.map(\.title) == ["Bought more", "Sold some"])
    #expect(shares.actions.map(\.asksUnits) == [true, true])
    #expect(shares.update?.title == "Update price" && shares.update?.byPrice == true)

    let listedMoney = try page(Self.dune, [E.buy(Self.on(1, 1), 1_000_00)])
    #expect(listedMoney.actions.map(\.title) == ["Put in more", "Took some out"])
    #expect(listedMoney.update?.title == "Update value" && listedMoney.update?.byPrice == false)

    let safe = try page(Self.noor, [E.buy(Self.on(1, 1), 10_000_00)])
    #expect(safe.actions.map(\.kind) == [.buy, .sell, .convert, .payout, .writeoff])
    #expect(safe.actions.map(\.title) == ["Put in more", "Took some out", "It converted", "It paid out", "Write it off"])
    #expect(safe.actions.map(\.asksUnits) == [false, false, true, false, false])

    // Once it counts units it no longer converts.
    let company = try page(Self.harbour, [E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100))])
    #expect(company.actions.map(\.kind) == [.buy, .sell, .payout, .writeoff])
    let after = try page(Self.noor, Self.converted)
    #expect(after.actions.map(\.title) == ["Bought more", "Sold some", "It paid out", "Write it off"])
    #expect(after.update?.byPrice == true)

    let gone = try page(Self.harbour, [E.buy(Self.on(1, 1), 1_000_00), E.writeoff(Self.on(2, 1))])
    #expect(gone.actions.isEmpty && gone.update == nil)
  }

  @Test func theKitRefusesWhatTheRuleCannotTake() throws {
    let ledger = Self.ledger(
      [Self.dune, E.holding("g", "Gold bars"), E.holding("w", "Lost cause")],
      [
        E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.buy(Self.on(1, 1), 900_00, of: "g"),
        E.buy(Self.on(1, 1), 500_00, of: "w"), E.writeoff(Self.on(2, 1), of: "w"),
      ])
    let before = ledger.state.investments
    func refused(_ why: String, _ id: HoldingID, _ d: HoldingEventDraft) {
      #expect(throws: ActionError.refused(why), "\(d)") { try ledger.apply(.addHoldingEvent(id, d)) }
    }
    // A holding that counts units needs them on a buy and a sale.
    refused(InvestmentsEdit.boughtUnitsNeeded, "h", Self.draft(.buy, Self.on(3, 1), amount: 100_00))
    refused(InvestmentsEdit.soldUnitsNeeded, "h", Self.draft(.sell, Self.on(3, 1), amount: 100_00))
    // One that holds money without units takes none.
    refused(InvestmentsEdit.unitsNotCounted, "g", Self.draft(.buy, Self.on(3, 1), units: Self.u(1), amount: 100_00))
    // Nothing more happens to a holding written off.
    refused(InvestmentsEdit.closedForGood, "w", Self.draft(.mark, Self.on(3, 1), value: 100_00))
    refused(InvestmentsEdit.closedForGood, "w", Self.draft(.buy, Self.on(3, 1), amount: 100_00))
    // The only entry of an open holding goes with the holding.
    #expect(throws: ActionError.refused(InvestmentsEdit.removeInstead)) { try ledger.apply(.voidHoldingEvent("e0")) }
    #expect(E.snapshot(ledger.state.investments.holdings, ledger.state.investments.events).detail("h")?
      .timeline.map(\.canVoid) == [false])
    #expect(ledger.state.investments == before)

    // Sold in full, only a buy is taken.
    try ledger.apply(.addHoldingEvent("h", Self.draft(.sell, Self.on(3, 1), units: Self.u(100), amount: 1_200_00)))
    refused(InvestmentsEdit.soldNothingHeld, "h", Self.draft(.mark, Self.on(3, 2), price: 13_000_000))
    refused(InvestmentsEdit.soldNothingHeld, "h", Self.draft(.convert, Self.on(3, 2), units: Self.u(10)))
    refused(InvestmentsEdit.soldNothingHeld, "h", Self.draft(.sell, Self.on(3, 2), units: Self.u(1), amount: 1_00))
    refused(InvestmentsEdit.boughtUnitsNeeded, "h", Self.draft(.buy, Self.on(3, 2), amount: 700_00))
    try ledger.apply(.addHoldingEvent("h", Self.draft(.buy, Self.on(3, 2), units: Self.u(50), amount: 700_00)))
    #expect(InvestmentsLedgerTests.position("h", in: ledger)?.worthMinor == 700_00)
    // With three entries any of them can go.
    try ledger.apply(.voidHoldingEvent("e0"))
  }

  // MARK: 11.2, dates

  @Test func eventDatesRunFrom1900ToToday() throws {
    let ledger = Self.ledger([Self.dune], [E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100))])
    func refused(_ day: LocalDate) {
      let d = Self.draft(.mark, day, price: 11_000_000)
      #expect(d.refusal(today: Self.today) == .refused(InvestmentsEdit.dateRefused), "\(day)")
      #expect(throws: ActionError.refused(InvestmentsEdit.dateRefused)) { try ledger.apply(.addHoldingEvent("h", d)) }
    }
    refused(LocalDate(1899, 12, 31))
    refused(Self.today.adding(days: 1))
    refused(LocalDate(2100, 1, 1))
    // A date the op cannot carry is refused even without today.
    #expect(Self.draft(.mark, LocalDate(1899, 12, 31), price: 1).refusal == .refused(InvestmentsEdit.dateRefused))
    #expect(Self.draft(.mark, LocalDate(2100, 1, 1), price: 1).refusal == .refused(InvestmentsEdit.dateRefused))
    try ledger.apply(.addHoldingEvent("h", Self.draft(.mark, LocalDate(1900, 1, 1), price: 9_000_000)))
    try ledger.apply(.addHoldingEvent("h", Self.draft(.mark, Self.today, price: 11_000_000)))

    // A purchase before 2000 can be added; one dated tomorrow cannot.
    let old = InMemoryLedger()
    try old.apply(.addHolding(InvestmentsLedgerTests.shares(bought: LocalDate(1998, 3, 14))))
    #expect(old.state.investments.events.map(\.on) == [LocalDate(1998, 3, 14)])
    #expect(throws: ActionError.refused(InvestmentsEdit.dateRefused)) {
      try old.apply(.addHolding(InvestmentsLedgerTests.shares(bought: Self.today.adding(days: 1))))
    }
    #expect(InvestmentsLedgerTests.shares(bought: LocalDate(1899, 1, 1)).refusal == .refused(InvestmentsEdit.dateRefused))
  }

  // MARK: 11.6, signs

  static let ibkr = "Interactive Brokers"

  @Test func aLoanAloneReadsBelowZero() throws {
    // AED -40,000.00 of cash and nothing else.
    let s = E.statement(cash: [BrokerCash(currency: "AED", amountMinor: -40_000_00)])
    let snap = E.snapshot(statements: [s])
    #expect(snap.total.worth == .aed(-40_000_00))
    #expect(E.shown(snap.total.worthPhrase) == "\u{2212}40,000.00")
    #expect(snap.total.worthPhrase.spoken(hidden: false) == "minus 40,000 dirhams")
    #expect(E.shown(snap.putInLine) == "You put in \u{2212}40,000.00")
    #expect(snap.putInLine?.spoken(hidden: false) == "You put in minus 40,000 dirhams")
    #expect(E.shown(snap.total.word) == "At cost")
    #expect(snap.groups.map { E.shown($0.totalPhrase) } == ["\u{2212}40,000.00"])
    #expect(snap.splits.allSatisfy { $0.parts.isEmpty })
    #expect(E.shown(snap.splitCaption) == "0.00, after 40,000.00 owed")

    let state = E.state(InvestmentsState(statements: [s]))
    #expect(InvestmentsEngine.hasHoldings(state))
    let widget = try #require(HomeEngine.investmentsWidget(state, now: MayaLedger.now))
    #expect(widget.spoken(hidden: false) == "Investments, minus 40,000 dirhams, At cost")
    #expect(widget.spoken(hidden: true).hasPrefix("Investments, Amount hidden"))
  }

  @Test func aLoanBesideSharesSplitsOverWhatIsHeld() throws {
    // USD 200.00 of shares (cost 150.00) and USD -100.00 of cash, at 3.6725: 734.50 held, 367.25 owed.
    let s = E.statement(
      positions: [E.stock("ATL", units: Self.u(2), price: 100_000_000, cost: 150_00)],
      cash: [BrokerCash(currency: "USD", amountMinor: -100_00)])
    let snap = E.snapshot(statements: [s])
    // Worth 734.50 - 367.25 = 367.25; put in 550.88 - 367.25 = 183.63; up 183.62, 18,362 / 18,363 = 100.0%.
    #expect(snap.total.worth == .aed(367_25))
    #expect(snap.total.putIn == .aed(183_63))
    #expect(E.shown(snap.total.word) == "Up 183.62")
    #expect(snap.total.percentText == "100.0%")
    for kind in InvestmentSplitKind.allCases {
      #expect(snap.split(kind)?.parts.map(\.value) == [.aed(734_50)], "\(kind)")
      #expect(snap.split(kind)?.parts.map(\.percent) == [100], "\(kind)")
    }
    #expect(E.shown(snap.splitCaption) == "734.50 across 1 holding, after 367.25 owed")
    #expect(snap.groups.map { E.shown($0.totalPhrase) } == ["734.50", "\u{2212}367.25"])
    let share = snap.detail("c1:ATL")?.sections.flatMap(\.rows).first { $0.label == "Share of your investments" }
    #expect(E.shown(share?.value) == "100.0%")
  }

  @Test func aShortReadsWithItsSign() {
    // -10 at 20.00 is USD -200.00 (AED -734.50) against a cost of USD -180.00 (AED -661.05): down 73.45.
    let s = E.statement(positions: [E.stock("SHRT", units: -Self.u(10), price: 20_000_000, cost: -180_00)])
    let snap = E.snapshot(statements: [s])
    #expect(E.shown(snap.total.worthPhrase) == "\u{2212}734.50")
    #expect(E.shown(snap.putInLine) == "You put in \u{2212}661.05")
    #expect(E.shown(snap.total.word) == "Down 73.45")
    #expect(snap.total.percentText == nil)
    #expect(E.shown(snap.splitCaption) == "0.00, after 734.50 owed")
    #expect(E.row("c1:SHRT", in: snap)?.detail == "\u{2212}10 shares · NASDAQ")
  }

  // MARK: ENGINE-9, nothing open

  @Test func nothingOpenReadsNothingHeldNow() {
    let events = [E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.payout(Self.on(6, 1), 1_200_00)]
    let snap = E.snapshot([Self.harbour], events)
    #expect(!snap.isEmpty)
    #expect(E.shown(snap.total.word) == "Nothing held now")
    #expect(snap.total.fact == nil)
    #expect(snap.putInLine == nil)
    #expect(snap.closed.count == 1)
    let state = E.state(InvestmentsState(holdings: [Self.harbour], events: E.numbered(events)))
    #expect(!InvestmentsEngine.hasHoldings(state))
    #expect(!HomeEngine.defaultLayout(state, now: MayaLedger.now).contains("investments"))
    #expect(HomeEngine.investmentsWidget(state, now: MayaLedger.now) == nil)
    // Sold in full is closed too.
    let sold = E.state(InvestmentsState(holdings: [Self.dune], events: E.numbered([
      E.buy(Self.on(1, 1), 1_000_00, units: Self.u(100)), E.sell(Self.on(6, 1), 1_200_00, units: Self.u(100)),
    ])))
    #expect(!InvestmentsEngine.hasHoldings(sold))
  }

  @Test func aConnectionWithNothingInItKeepsThePage() {
    let snap = E.snapshot(statements: [E.statement()])
    #expect(!snap.isEmpty)
    #expect(snap.connections.map(\.id) == ["c1"])
    #expect(E.shown(snap.total.word) == "Nothing held now")
    #expect(!InvestmentsEngine.hasHoldings(E.state(InvestmentsState(statements: [E.statement()]))))
    #expect(E.snapshot().isEmpty)
  }

  // MARK: ENGINE-11, small figures

  @Test func pluralsFollowThePrintedFigure() {
    let share = (one: "share", many: "shares")
    #expect(InvestmentsText.units(999_960, share) == "1 share")
    #expect(InvestmentsText.units(1_000_040, share) == "1 share")
    #expect(InvestmentsText.units(-1_000_000, share) == "\u{2212}1 share")
    #expect(InvestmentsText.units(1_000_050, share) == "1.0001 shares")
    #expect(InvestmentsText.units(40, share) == "<0.0001 shares")
    #expect(InvestmentsText.units(0, share) == "0 shares")
    #expect(FixedPoint.unitsText(micro: 40) == "<0.0001")
    #expect(FixedPoint.priceText(micro: 49) == "<0.0001")
    #expect(FixedPoint.priceText(micro: 0) == "0.00")
  }

  @Test func theRatesPageListsAHoldingsCurrency() {
    let tea = E.holding("h", "Tea Co", kind: .listed, currency: "GBP", symbol: "TEA", market: "LSE")
    let bought = E.buy(Self.on(1, 1), 500_00, units: Self.u(10))
    let open = E.state(InvestmentsState(holdings: [tea], events: E.numbered([bought])))
    #expect(!ExchangeRates.page(E.state(.empty)).missing.map(\.currency).contains("GBP"))
    let row = ExchangeRates.page(open).missing.first { $0.currency == "GBP" }
    #expect(row?.rateMicro == nil && row?.notCounted == 0)
    #expect(E.snapshot([tea], [bought]).detail("h")?.notCountedLine == "Not counted. No exchange rate for GBP yet.")
    // Closed, it needs no rate.
    let sold = E.state(InvestmentsState(
      holdings: [tea], events: E.numbered([bought, E.sell(Self.on(2, 1), 600_00, units: Self.u(10))])))
    #expect(!ExchangeRates.page(sold).missing.map(\.currency).contains("GBP"))
  }

  // MARK: 11.7, text the op takes

  @Test func textIsTidiedAndRefusedAsTheOpDoes() {
    func facts(name: String = "Acme Holdings", place: String? = nil, note: String? = nil) -> HoldingFacts {
      HoldingFacts(name: name, kind: .other, currency: "AED", place: place, note: note)
    }
    // Every edge space the op trims is trimmed, the no-break space and CR LF included.
    #expect(facts(name: "\u{00A0} Acme\u{3000}\r\n").normalized.name == "Acme")
    #expect(facts(name: "\u{00A0}").refusal == InvestmentsEdit.nameEmpty)
    // Composed before it is counted: 64 accented letters typed as 128 scalars fit.
    let accented = String(repeating: "e\u{0301}", count: 64)
    #expect(facts(name: accented).refusal == nil)
    #expect(facts(name: accented).normalized.name.unicodeScalars.count == 64)
    #expect(facts(name: accented + "e").refusal == InvestmentsEdit.nameTooLong)
    for bad in ["Acme\tHoldings", "Acme\nHoldings", "Acme\u{202E}", "\u{FEFF}Acme", "Acme\u{2066}x", "A\u{0007}"] {
      #expect(facts(name: bad).refusal == InvestmentsEdit.nameRefused, "\(Array(bad.unicodeScalars))")
    }
    #expect(facts(place: "Desk\tdrawer").refusal == InvestmentsEdit.placeRefused)
    #expect(facts(place: "\u{202B}Broker").refusal == InvestmentsEdit.placeRefused)
    #expect(facts(place: " \u{00A0} ").normalized.place == nil)

    // A note keeps its line feeds; CR LF becomes LF; a tab or a lone CR is refused.
    #expect(facts(note: "First line\nSecond").refusal == nil)
    #expect(facts(note: "First line\r\nSecond\r\n").normalized.note == "First line\nSecond")
    #expect(facts(note: "First line\r\nSecond").refusal == nil)
    #expect(facts(note: "Tab\there").refusal == InvestmentsEdit.noteRefused)
    #expect(facts(note: "Lone\rreturn").refusal == InvestmentsEdit.noteRefused)
    #expect(facts(note: "Line\u{2028}separator").refusal == InvestmentsEdit.noteRefused)
    #expect(facts(note: " \n ").normalized.note == nil)
    #expect(facts(note: String(repeating: "n", count: 281)).refusal == InvestmentsEdit.noteTooLong)
    // An event's note follows the same rule.
    #expect(Self.draft(.mark, Self.on(1, 1), value: 1, note: "Tab\there").refusal == .refused(InvestmentsEdit.noteRefused))

    // Codes go to capitals the way the op writes them, ASCII only, and a market's spaces become one.
    let listed = HoldingFacts(
      name: "Tea", kind: .listed, currency: " gbp ", symbol: " tea.l ", market: " nasdaq\u{00A0}\u{00A0}dubai ")
    #expect(listed.normalized.currency == "GBP")
    #expect(listed.normalized.symbol == "TEA.L")
    #expect(listed.normalized.market == "NASDAQ DUBAI")
    #expect(listed.refusal == nil)
    #expect(HoldingFacts(name: "Tea", kind: .listed, currency: "GBP", symbol: "ß").refusal == InvestmentsEdit.symbolRefused)
  }

  @Test func aStatementIsCheckedAsTheOpChecksIt() throws {
    func refused(_ why: String = InvestmentsEdit.statementRefused, _ change: (inout BrokerStatement) -> Void) {
      let ledger = InMemoryLedger()
      var st = MayaInvestments.statement
      change(&st)
      #expect(throws: ActionError.refused(why)) { try ledger.apply(.importBrokerStatement(st)) }
      #expect(ledger.state.investments == .empty)
    }
    refused { $0.positions[0].key = "" }
    refused { $0.positions[0].key = String(repeating: "K", count: 41) }
    refused { $0.positions[0].key = " NVDA" }
    refused { $0.positions[0].key = "NVDA\u{00E9}" }
    refused { $0.positions[1].key = $0.positions[0].key }
    refused { $0.positions[0].priceMicro = -1 }
    refused { $0.positions[0].currency = "usd" }
    refused { $0.positions[0].currency = "USDT" }
    refused { $0.positions[0].asset = "warrant" }
    refused { $0.cash.append(BrokerCash(currency: "AED", amountMinor: 1_00)) }
    refused { $0.cash[0].currency = "aed" }
    refused { $0.base = "us dollar" }
    refused { $0.label = "\u{00A0}" }
    refused { $0.label = "Interactive\tBrokers" }
    refused { $0.id = "stmt 1" }
    refused { $0.connection = "ibkr/1" }
    refused { $0.broker = "other" }
    refused { $0.asOf = LocalDate(1999, 12, 31) }
    refused { $0.asOf = Self.today.adding(days: 2) }
    refused {
      $0.removed = true
      $0.cash = []
    }
    refused { $0.positions[0].key = "NV\u{0007}DA" }
    refused(InvestmentsEdit.statementTooLarge) {
      $0.cash = Self.codes(21).map { BrokerCash(currency: $0, amountMinor: 1_00) }
    }

    // What is kept is what the op writes: a long name cut to 64 characters, a symbol taken from the key,
    // a market the op cannot carry left out, and the label tidied.
    let ledger = InMemoryLedger()
    var st = MayaInvestments.statement
    st.label = " Interactive Brokers\u{00A0}"
    st.asOf = Self.today.adding(days: 1)
    st.positions[0].name = String(repeating: "N", count: 70)
    st.positions[1].symbol = " "
    st.positions[2].market = "NYSE/ARCA"
    try ledger.apply(.importBrokerStatement(st))
    let kept = try #require(ledger.state.investments.statements.first)
    #expect(kept.label == "Interactive Brokers")
    #expect(kept.positions[0].name == String(repeating: "N", count: 64))
    #expect(kept.positions[1].symbol == "AAPL.NASDAQ")
    #expect(kept.positions[2].market == nil)
  }

  @Test func aRemovalIsFinal() throws {
    let ledger = InMemoryLedger()
    try ledger.apply(.importBrokerStatement(MayaInvestments.statement))
    try ledger.apply(.removeBrokerConnection(MayaInvestments.connection))
    // A later statement for the removed connection is ignored, silently.
    var later = MayaInvestments.statement
    later.id = "stmt-later"
    later.asOf = Self.today
    #expect(try ledger.apply(.importBrokerStatement(later)) == nil)
    #expect(ledger.state.investments.liveStatements.isEmpty)
    #expect(ledger.state.investments.statements.map(\.id) == ["stmt-ibkr-1"])
    // A removal wins over a newer statement already standing.
    let st = InvestmentsState(statements: [
      E.statement("s2", asOf: Self.today), E.statement("s1", asOf: LocalDate(2026, 10, 1), removed: true),
      E.statement("s3", asOf: Self.today, positions: [E.stock()]),
    ])
    #expect(st.standingStatements.map(\.id) == ["s1"])
    #expect(st.liveStatements.isEmpty)
    // Connecting again uses a new connection.
    var again = MayaInvestments.statement
    again.id = "stmt-again"
    again.connection = "ibkr-2"
    try ledger.apply(.importBrokerStatement(again))
    #expect(ledger.state.investments.liveStatements.map(\.connection) == ["ibkr-2"])
  }

  // MARK: ENGINE-12, the mock's undo

  @Test func undoingAnAddAfterAnEditTakesTheHoldingAway() throws {
    let ledger = InMemoryLedger()
    let token = try #require(try ledger.apply(.addHolding(InvestmentsLedgerTests.shares())))
    var facts = try #require(ledger.state.investments.holding("holding-1")).facts
    facts.name = "Dune Foods Co"
    try ledger.apply(.editHolding("holding-1", facts))
    ledger.undo(token)
    #expect(ledger.state.investments == .empty)
  }
}
