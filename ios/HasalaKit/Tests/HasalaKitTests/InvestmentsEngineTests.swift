import HasalaMocks
@testable import HasalaModels
import Testing

@Suite("Investments engine")
struct InvestmentsEngineTests {
  /// Saturday 10 October 2026, 13:40.
  static let now = MayaLedger.now
  static let today = MayaLedger.now.date
  static let maya = InvestmentsEngine.snapshot(Scenario.maya.state, now: MayaLedger.now)

  static func state(_ investments: InvestmentsState, rates: [CurrencyRate]? = nil) -> LedgerState {
    var s = MayaLedger.state
    s.investments = investments
    if let rates { s.rates = rates }
    return s
  }

  static func snapshot(
    _ holdings: [Holding] = [], _ events: [HoldingEvent] = [], statements: [BrokerStatement] = [],
    rates: [CurrencyRate]? = nil, now: LocalDateTime = now
  ) -> InvestmentsSnapshot {
    let investments = InvestmentsState(holdings: holdings, events: numbered(events), statements: statements)
    return InvestmentsEngine.snapshot(state(investments, rates: rates), now: now)
  }

  static func holding(
    _ id: HoldingID = "h", _ name: String = "Holding", kind: HoldingKind = .other, currency: String = "AED",
    place: String? = nil, symbol: String? = nil, market: String? = nil, instrument: HoldingInstrument? = nil,
    cap: Int64? = nil, discount: Int? = nil, active: Bool = true
  ) -> Holding {
    Holding(
      id: id,
      facts: HoldingFacts(
        name: name, kind: kind, currency: currency, place: place, symbol: symbol, market: market,
        instrument: instrument, capMinor: cap, discountBP: discount),
      active: active)
  }

  /// Gives each event an id and its place in the log, in the order written.
  static func numbered(_ events: [HoldingEvent]) -> [HoldingEvent] {
    events.enumerated().map { i, e in
      var e = e
      e.order = i
      if e.id.isEmpty { e.id = "e\(i)" }
      return e
    }
  }

  static func buy(_ on: LocalDate, _ amount: Int64, units: Int64? = nil, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .buy, unitsMicro: units, amountMinor: amount)
  }

  static func sell(_ on: LocalDate, _ amount: Int64, units: Int64? = nil, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .sell, unitsMicro: units, amountMinor: amount)
  }

  static func price(_ on: LocalDate, _ micro: Int64, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .mark, priceMicro: micro)
  }

  static func value(_ on: LocalDate, _ minor: Int64, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .mark, valueMinor: minor)
  }

  static func convert(_ on: LocalDate, units: Int64, price: Int64? = nil, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .convert, unitsMicro: units, priceMicro: price)
  }

  static func payout(_ on: LocalDate, _ amount: Int64, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .payout, amountMinor: amount)
  }

  static func writeoff(_ on: LocalDate, of h: HoldingID = "h") -> HoldingEvent {
    HoldingEvent(id: "", holding: h, on: on, kind: .writeoff)
  }

  static func position(_ holding: Holding, _ events: [HoldingEvent]) -> HoldingPosition {
    InvestmentsEngine.position(of: holding, events: numbered(events))
  }

  static func statement(
    _ id: String = "s1", connection: String = "c1", asOf: LocalDate = LocalDate(2026, 10, 9),
    positions: [BrokerPosition] = [], cash: [BrokerCash] = [], removed: Bool = false
  ) -> BrokerStatement {
    BrokerStatement(
      id: id, connection: connection, broker: "ibkr", label: "Interactive Brokers", asOf: asOf, base: "USD",
      positions: positions, cash: cash, removed: removed)
  }

  static func stock(
    _ key: String = "X", units: Int64 = 10_000_000, price: Int64 = 20_000_000, cost: Int64 = 150_00,
    currency: String = "USD", market: String? = "NASDAQ", asset: String = "stock"
  ) -> BrokerPosition {
    BrokerPosition(
      key: key, symbol: key, name: "Holding \(key)", market: market, asset: asset, currency: currency,
      unitsMicro: units, priceMicro: price, costMinor: cost)
  }

  static func row(_ id: HoldingID, in snap: InvestmentsSnapshot) -> HoldingRowModel? {
    snap.groups.flatMap(\.rows).first { $0.id == id }
  }

  static func shown(_ phrase: MoneyPhrase?) -> String? { phrase?.rendered(hidden: false) }

  static let jan1 = LocalDate(2026, 1, 1)
  static let mar1 = LocalDate(2026, 3, 1)
  static let apr1 = LocalDate(2026, 4, 1)
  static let jun1 = LocalDate(2026, 6, 1)

  // MARK: Maya

  @Test func mayaTotalsToTheFils() {
    let total = Self.maya.total
    #expect(total.worth == .aed(189_405_00))
    #expect(total.putIn == .aed(157_232_68))
    #expect(total.change == .aed(32_172_32))
    #expect(total.tone == .up)
    #expect(total.percentText == "20.5%")
    #expect(total.ratioPermille == 1205)
    #expect(total.ratio == Permille(1205))
    #expect(total.hasPutIn)
    #expect(total.wash == .onTrack)
    #expect(Self.shown(total.word) == "Up 32,172.32")
    #expect(Self.shown(total.fact) == "20.5%")
    #expect(total.word.rendered(hidden: true) == "Up ••••")
    #expect(total.spoken(hidden: false) == "Up 32,172 dirhams 32 fils, 20.5 percent")
    #expect(Self.shown(Self.maya.putInLine) == "You put in 157,232.68")
    #expect(Self.maya.putInLine?.rendered(hidden: true) == "You put in ••••")
    #expect(!Self.maya.isEmpty)
  }

  @Test func mayaTypesToTheFils() throws {
    let groups = Self.maya.groups
    #expect(groups.map(\.kind) == [.usShares, .uaeShares, .startups, .privateCompanies, .cash])
    #expect(groups.map(\.total) == [.aed(74_830_86), .aed(43_710_00), .aed(36_725_00), .aed(33_052_50), .aed(1_086_64)])
    #expect(groups.map(\.title) == ["US shares", "UAE shares", "Startups", "Private companies", "Cash"])
    // Only the broker prices anything here: Maya types the UAE prices in herself.
    #expect(groups.map(\.setByYou) == [false, true, true, true, false])
    #expect(groups.map(\.label) == [
      "US shares", "UAE shares · set by you", "Startups · set by you", "Private companies · set by you", "Cash",
    ])
    #expect(groups.map { $0.rows.map(\.name) } == [
      ["Nvidia", "Apple", "Vanguard S&P 500"], ["Emaar Properties", "Salik", "First Abu Dhabi Bank"], ["Qamar Labs"],
      ["Lumen Data"], ["Interactive Brokers"],
    ])

    let type = try #require(Self.maya.split(.type))
    #expect(type.title == "Type")
    #expect(type.parts.map(\.name) == ["US shares", "UAE shares", "Startups", "Private companies", "Cash"])
    #expect(type.parts.map(\.value) == groups.map(\.total))
    #expect(type.parts.map(\.percent) == [40, 23, 19, 17, 1])
    #expect(type.parts.map(\.share) == ["40%", "23%", "19%", "17%", "1%"])
    #expect(type.parts.map(\.note) == ["3", "3", "1", "1", ""])
    #expect(type.parts.map(\.swatch) == [
      .group(.usShares), .group(.uaeShares), .group(.startups), .group(.privateCompanies), .group(.cash),
    ])
    #expect(type.parts.map(\.weight) == [74_830_86, 43_710_00, 36_725_00, 33_052_50, 1_086_64])
  }

  @Test(arguments: [
    ("ibkr-1:NVDA.NASDAQ", 27_764_10, 19_996_76, WorthTone.up, "38.8%", 1388, "45 shares · NASDAQ"),
    ("ibkr-1:AAPL.NASDAQ", 27_103_05, 21_484_13, .up, "26.2%", 1262, "30 shares · NASDAQ"),
    ("ibkr-1:VOO.ARCA", 19_963_71, 18_112_77, .up, "10.2%", 1102, "9 shares · NYSE Arca"),
    ("h-emaar", 16_140_00, 12_240_00, .up, "31.9%", 1319, "1,200 shares · DFM"),
    ("h-salik", 14_050_00, 15_125_00, .down, "7.1%", 929, "2,500 shares · DFM"),
    ("h-fab", 13_520_00, 12_080_00, .up, "11.9%", 1119, "800 shares · ADX"),
    ("h-lumen", 33_052_50, 20_382_38, .up, "62.2%", 1622, "60 shares · marked Dec 2025"),
  ] as [(String, Int64, Int64, WorthTone, String, Int, String)])
  func mayaHoldingsToTheFils(
    id: String, worth: Int64, putIn: Int64, tone: WorthTone, percent: String, ratio: Int, detail: String
  ) throws {
    let row = try #require(Self.row(id, in: Self.maya))
    #expect(row.summary.worth == .aed(worth))
    #expect(row.summary.putIn == .aed(putIn))
    #expect(row.summary.change == .aed(worth - putIn))
    #expect(row.summary.tone == tone)
    #expect(row.chip == HoldingChip(tone: tone, text: percent))
    #expect(row.ratioPermille == ratio)
    #expect(row.ratio == Permille(ratio))
    #expect(row.showsBar)
    #expect(row.detail == detail)
    #expect(Self.shown(row.worth) == MoneyFormat.string(worth))
    #expect(row.worth.rendered(hidden: true) == "••••")
    #expect(!row.notCounted)
  }

  @Test func mayaSalikIsDown() throws {
    let salik = try #require(Self.row(MayaInvestments.salik, in: Self.maya))
    #expect(salik.summary.change == .aed(-1_075_00))
    #expect(Self.shown(salik.summary.word) == "Down 1,075.00")
    #expect(salik.summary.wash == .overPace)
    #expect(salik.chip?.spoken == "down 7.1 percent")
    #expect(salik.spoken(hidden: false) == "Salik, 2,500 shares · DFM, 14,050 dirhams, down 7.1 percent")
  }

  @Test func mayaSafeSitsAtCost() throws {
    let qamar = try #require(Self.row(MayaInvestments.qamar, in: Self.maya))
    #expect(qamar.summary.worth == .aed(36_725_00))
    #expect(qamar.summary.putIn == .aed(36_725_00))
    #expect(qamar.summary.tone == .level)
    #expect(qamar.chip == HoldingChip(tone: .level, text: "At cost"))
    #expect(!qamar.showsBar)
    #expect(qamar.ratioPermille == 1000)
    #expect(qamar.detail == "SAFE · signed 14 Mar 2025")
    #expect(qamar.plate == "Q")
    #expect(qamar.hue == .peach)
    #expect(qamar.basis == .value(LocalDate(2026, 3, 14)))
  }

  @Test func mayaCashHasNoChipAndNoBar() throws {
    let cash = try #require(Self.row("ibkr-1:cash:AED", in: Self.maya))
    // Under the "Cash" heading the row goes by where the cash is.
    #expect(cash.name == "Interactive Brokers")
    #expect(cash.detail == "Waiting to be invested")
    #expect(cash.spoken(hidden: false) == "Interactive Brokers, Waiting to be invested, 1,086 dirhams 64 fils")
    #expect(Self.maya.detail("ibkr-1:cash:AED")?.name == "Cash")
    #expect(cash.plate == "IB")
    #expect(cash.hue == .mint)
    #expect(cash.summary.worth == .aed(1_086_64))
    #expect(cash.summary.putIn == .aed(1_086_64))
    #expect(cash.chip == nil)
    #expect(!cash.showsBar)
    #expect(cash.basis == .broker(LocalDate(2026, 10, 9)))
  }

  @Test func mayaPlatesTakeTheHueOfTheirKind() throws {
    #expect(try #require(Self.row("ibkr-1:NVDA.NASDAQ", in: Self.maya)).plate == "N")
    #expect(try #require(Self.row("ibkr-1:NVDA.NASDAQ", in: Self.maya)).hue == .sky)
    #expect(try #require(Self.row(MayaInvestments.emaar, in: Self.maya)).hue == .sand)
    #expect(try #require(Self.row(MayaInvestments.lumen, in: Self.maya)).hue == .lilac)
  }

  @Test func mayaPlaceAndPricingSplits() throws {
    let place = try #require(Self.maya.split(.place))
    #expect(place.parts.map(\.name) == ["Held by you", "Interactive Brokers", "Pre-IPO broker"])
    #expect(place.parts.map(\.value) == [.aed(80_435_00), .aed(75_917_50), .aed(33_052_50)])
    #expect(place.parts.map(\.percent) == [43, 40, 17])
    #expect(place.parts.map(\.note) == ["4", "3", "1"])
    #expect(place.parts.map(\.swatch) == [.place(0), .place(1), .place(2)])

    let pricing = try #require(Self.maya.split(.pricing))
    #expect(pricing.parts.map(\.name) == ["Priced by the market", "Set by you"])
    #expect(pricing.parts.map(\.value) == [.aed(75_917_50), .aed(113_487_50)])
    #expect(pricing.parts.map(\.percent) == [40, 60])
    #expect(pricing.parts.map(\.swatch) == [.market, .you])

    #expect(Self.maya.splits.map(\.kind) == [.type, .place, .pricing])
    for split in Self.maya.splits {
      #expect(split.parts.map(\.percent).reduce(0, +) == 100)
      #expect(Fils.sum(split.parts.map(\.value.minor)) == 189_405_00)
    }
  }

  @Test func mayaLinesUnderTheHero() {
    #expect(Self.maya.freshness == "Prices from Friday's close")
    #expect(Self.shown(Self.maya.splitCaption) == "189,405.00 across 8 holdings and cash")
    #expect(Self.maya.splitCaption.rendered(hidden: true) == "•••• across 8 holdings and cash")
    #expect(Self.maya.count == 8)
    #expect(Self.maya.countLine == "8 holdings and cash")
    #expect(Self.maya.closed.isEmpty)
    #expect(Self.maya.mark?.leftOutCount == 0)
    #expect(Self.maya.mark?.line == nil)
    #expect(Self.maya.connections == [
      BrokerConnectionRow(
        id: "ibkr-1", broker: "ibkr", label: "Interactive Brokers", asOf: LocalDate(2026, 10, 9),
        line: "Prices from Friday's close", holdings: 3)
    ])
  }

  /// The note names the open holding of your own that was checked longest ago. For Maya that is Lumen Data
  /// (marked 12 Dec 2025, 302 days back), ahead of Qamar Labs (checked 14 Mar 2026, 210 days back). Both are
  /// past 180 days, and each says so on its own page.
  @Test func mayaNoteNamesTheHoldingCheckedLongestAgo() throws {
    #expect(Self.maya.note == InvestmentsNote(
      holding: MayaInvestments.lumen, text: "Lumen Data was last checked 10 months ago."))
    #expect(Self.maya.detail(MayaInvestments.lumen)?.note == "You last checked this 10 months ago.")
    #expect(Self.maya.detail(MayaInvestments.qamar)?.note == "You last checked this 7 months ago.")
    #expect(Self.maya.detail(MayaInvestments.emaar)?.note == nil)
    #expect(Self.maya.detail("ibkr-1:NVDA.NASDAQ")?.note == nil)
  }

  @Test func mayaListedHoldingPage() throws {
    let d = try #require(Self.maya.detail("ibkr-1:NVDA.NASDAQ"))
    #expect(d.name == "Nvidia")
    #expect(d.overline == "Worth today")
    #expect(d.summary.worth == .aed(27_764_10))
    #expect(d.summary.putIn == .aed(19_996_76))
    #expect(Self.shown(d.summary.word) == "Up 7,767.34")
    #expect(Self.shown(d.summary.fact) == "38.8%")
    #expect(Self.shown(d.putInLine) == "You put in 19,996.76")
    #expect(d.notCountedLine == nil)
    // Bare figures; the note carries the ticker, or the currency and where the figure is from (10.4.7).
    #expect(d.tiles.map(\.label) == ["Shares", "Price", "You paid"])
    #expect(d.tiles.map { Self.shown($0.value) } == ["45", "168.00", "121.00"])
    #expect(d.tiles.map(\.note) == ["NVDA", "USD, Friday's close", "USD a share"])
    // Hidden, a share count and a price give the worth away (10.4.5).
    #expect(d.tiles.map { $0.value.rendered(hidden: true) } == ["••••", "••••", "••••"])
    #expect(d.tiles[0].spoken(hidden: true) == "Shares, Amount hidden, NVDA")
    #expect(d.sections.map(\.title) == ["The facts"])
    let facts = try #require(d.sections.first).rows
    #expect(facts.map(\.label) == [
      "Held at", "Listed on", "Worth in dollars", "Rate used", "Share of your investments",
    ])
    #expect(facts.map { Self.shown($0.value) } == [
      "Interactive Brokers", "NASDAQ · NVDA", "USD 7,560.00", "3.6725", "14.7%",
    ])
    #expect(facts.map(\.note) == [nil, nil, nil, "The dirham is pegged to the dollar", nil])
    #expect(facts[2].value.rendered(hidden: true) == "USD ••••")
    #expect(d.timelineTitle == "What happened")
    #expect(d.timelineSubtitle == "Synced from Interactive Brokers")
    #expect(d.timeline.map(\.title) == ["Last statement"])
    #expect(d.timeline.map(\.dateLine) == ["9 Oct 2026 · 45 shares at USD 168.00"])
    #expect(d.timeline.map { $0.dateLine(hidden: true) } == ["9 Oct 2026 · •••• shares at USD ••••"])
    // What it was worth at the statement, in its own currency like every amount in the list (10.2).
    #expect(d.timeline.map { Self.shown($0.amount) } == ["USD 7,560.00"])
    #expect(d.timeline.map(\.canVoid) == [false])
    #expect(d.update == nil)
    #expect(d.actions.isEmpty)
    #expect(!d.canEdit)
    #expect(d.connection == "ibkr-1")

    let voo = try #require(Self.maya.detail("ibkr-1:VOO.ARCA"))
    #expect(Self.shown(voo.sections.first?.rows[1].value) == "NYSE Arca · VOO")
  }

  @Test func mayaSafePage() throws {
    let d = try #require(Self.maya.detail(MayaInvestments.qamar))
    #expect(d.overline == "Worth today · set by you")
    #expect(d.summary.worth == .aed(36_725_00))
    #expect(d.summary.tone == .level)
    #expect(d.summary.ratioPermille == 1000)
    #expect(Self.shown(d.summary.word) == "At cost")
    #expect(Self.shown(d.summary.fact) == "no price until a funding round")
    #expect(Self.shown(d.putInLine) == "You put in USD 10,000.00 on 14 Mar 2025")
    #expect(d.putInLine.rendered(hidden: true) == "You put in USD •••• on 14 Mar 2025")
    #expect(d.tiles.isEmpty)
    #expect(d.sections.map(\.title) == ["The note", "The facts"])
    let note = d.sections[0].rows
    #expect(note.map(\.label) == ["Kind", "Valuation cap", "Discount", "Signed", "At the cap, you own about"])
    #expect(note.map { Self.shown($0.value) } == ["SAFE", "USD 8,000,000", "20%", "14 Mar 2025", "0.125%"])
    #expect(note.map(\.note) == [nil, nil, nil, nil, "Before any later dilution"])
    let facts = d.sections[1].rows
    #expect(facts.map(\.label) == ["Worth in dollars", "Rate used", "Share of your investments"])
    #expect(facts.map { Self.shown($0.value) } == ["USD 10,000.00", "3.6725", "19.4%"])
    #expect(d.timelineSubtitle == nil)
    #expect(d.timeline.map(\.title) == ["Checked, still at cost", "Signed the SAFE"])
    #expect(d.timeline.map(\.dateLine) == ["14 Mar 2026", "14 Mar 2025"])
    // Every amount in the list is in the holding's own currency (10.2): the check's worth too.
    #expect(d.timeline.map { Self.shown($0.amount) } == ["USD 10,000.00", "USD 10,000.00"])
    #expect(d.timeline.map { $0.amount?.rendered(hidden: true) } == ["USD ••••", "USD ••••"])
    #expect(d.timeline.map(\.id) == ["e-qamar-mark", "e-qamar-buy"])
    #expect(d.timeline.map(\.canVoid) == [true, true])
    #expect(d.update == HoldingUpdate(
      title: "Update value", byPrice: false, currency: "USD", priceMicro: nil, valueMinor: 10_000_00))
    #expect(d.actionsTitle == "When it changes")
    // It holds money and counts no units: money in and out, and a startup's three endings (11.5).
    #expect(d.actions.map(\.kind) == [.buy, .sell, .convert, .payout, .writeoff])
    #expect(d.actions.map(\.title) == ["Put in more", "Took some out", "It converted", "It paid out", "Write it off"])
    #expect(d.actions.map(\.detail) == [
      "Add to what you put in", "Record money that came back", "Into shares, after a priced round",
      "The company was sold", "The company closed",
    ])
    #expect(d.actions.map(\.asksUnits) == [false, false, true, false, false])
    // The cap gives the stake away, so it hides too.
    #expect(note[1].value.rendered(hidden: true) == "USD ••••")
    #expect(d.canEdit)
    #expect(d.facts.capMinor == 8_000_000_00)
  }

  @Test func mayaPrivateCompanyPage() throws {
    let d = try #require(Self.maya.detail(MayaInvestments.lumen))
    #expect(Self.shown(d.summary.word) == "Up 12,670.12")
    #expect(Self.shown(d.putInLine) == "You put in USD 5,550.00 on 20 Aug 2024")
    #expect(d.tiles.map(\.label) == ["Shares", "Price", "You paid"])
    #expect(d.tiles.map { Self.shown($0.value) } == ["60", "150.00", "92.50"])
    #expect(d.tiles.map(\.note) == [nil, "USD, set 12 Dec 2025", "USD a share"])
    let facts = try #require(d.sections.first).rows
    #expect(d.sections.map(\.title) == ["The facts"])
    #expect(facts.map(\.label) == ["Held at", "Kind", "Worth in dollars", "Rate used", "Share of your investments"])
    #expect(facts.map { Self.shown($0.value) } == ["Pre-IPO broker", "Shares", "USD 9,000.00", "3.6725", "17.5%"])
    #expect(d.timeline.map(\.title) == ["Price updated", "Bought 60 shares"])
    #expect(d.timeline.map(\.dateLine) == ["12 Dec 2025 · USD 150.00 a share", "20 Aug 2024 · USD 92.50 a share"])
    // The price check is worth 60 × 150.00 in its own currency.
    #expect(d.timeline.map { Self.shown($0.amount) } == ["USD 9,000.00", "USD 5,550.00"])
    #expect(d.timeline.map { $0.title(hidden: true) } == ["Price updated", "Bought •••• shares"])
    #expect(d.timeline.map { $0.dateLine(hidden: true) } == [
      "12 Dec 2025 · USD •••• a share", "20 Aug 2024 · USD •••• a share",
    ])
    #expect(d.update?.title == "Update price")
    #expect(d.update?.byPrice == true)
    #expect(d.update?.priceMicro == 150_000_000)
    #expect(d.actions.map(\.kind) == [.buy, .sell, .payout, .writeoff])
  }

  @Test func mayaShareYouPriceYourselfPage() throws {
    let d = try #require(Self.maya.detail(MayaInvestments.emaar))
    #expect(d.overline == "Worth today · set by you")
    #expect(Self.shown(d.putInLine) == "You put in 12,240.00 on 3 Feb 2025")
    #expect(d.tiles.map { Self.shown($0.value) } == ["1,200", "13.45", "10.20"])
    #expect(d.tiles.map(\.note) == ["EMAAR", "AED, set 9 Oct", "AED a share"])
    let facts = try #require(d.sections.first).rows
    #expect(facts.map(\.label) == ["Listed on", "Share of your investments"])
    #expect(facts.map { Self.shown($0.value) } == ["DFM · EMAAR", "8.5%"])
    #expect(d.timeline.map(\.title) == ["Price updated", "Bought 1,200 shares"])
    #expect(d.timeline.map(\.dateLine) == ["9 Oct 2026 · AED 13.45 a share", "3 Feb 2025 · AED 10.20 a share"])
    #expect(d.timeline.map { Self.shown($0.amount) } == ["16,140.00", "12,240.00"])
    #expect(d.actions.map(\.kind) == [.buy, .sell])
    #expect(d.actions.map(\.title) == ["Bought more", "Sold some"])
    #expect(d.update?.title == "Update price")
  }

  @Test func mayaCashPage() throws {
    let d = try #require(Self.maya.detail("ibkr-1:cash:AED"))
    #expect(d.name == "Cash")
    #expect(d.overline == "Worth today")
    #expect(Self.shown(d.summary.word) == "Cash")
    #expect(Self.shown(d.summary.fact) == "waiting to be invested")
    #expect(Self.shown(d.putInLine) == "Held at Interactive Brokers")
    #expect(d.tiles.isEmpty)
    let facts = try #require(d.sections.first).rows
    #expect(facts.map(\.label) == ["Held at", "Currency", "Share of your investments"])
    #expect(facts.map { Self.shown($0.value) } == ["Interactive Brokers", "AED", "0.6%"])
    #expect(d.timeline.map(\.dateLine) == ["9 Oct 2026"])
    #expect(d.actions.isEmpty)
  }

  @Test func everyRowHasItsPage() {
    let rows = Self.maya.groups.flatMap(\.rows)
    #expect(rows.count == 9)
    #expect(Set(rows.map(\.id)) == Set(Self.maya.details.keys))
    for row in rows {
      #expect(Self.maya.detail(row.id)?.summary == row.summary)
    }
  }

  // MARK: Rounding

  @Test func thePercentRoundsHalfUpToTenths() {
    #expect(InvestmentsEngine.summary(worth: 2_409_00, putIn: 2_000_00, currency: "AED").percentText == "20.5%")
    #expect(InvestmentsEngine.summary(worth: 2_408_99, putIn: 2_000_00, currency: "AED").percentText == "20.4%")
    #expect(InvestmentsEngine.summary(worth: 1_000_50, putIn: 1_000_00, currency: "AED").percentText == "0.1%")
    #expect(InvestmentsEngine.summary(worth: 1_000_49, putIn: 1_000_00, currency: "AED").percentText == "<0.1%")
    #expect(InvestmentsEngine.summary(worth: 14_050_00, putIn: 15_125_00, currency: "AED").percentText == "7.1%")
    #expect(InvestmentsEngine.summary(worth: 30_000_00, putIn: 2_00, currency: "AED").percentText == "1,499,900.0%")
  }

  @Test func withNothingPutInThereIsNoPercent() {
    let free = InvestmentsEngine.summary(worth: 500_00, putIn: 0, currency: "AED")
    #expect(free.tone == .up)
    #expect(free.percentText == nil)
    #expect(free.fact == nil)
    #expect(!free.hasPutIn)
    #expect(free.ratioPermille == 2000)
    #expect(Self.shown(free.word) == "Up 500.00")
    let nothing = InvestmentsEngine.summary(worth: 0, putIn: 0, currency: "AED")
    #expect(nothing.tone == .level)
    #expect(nothing.ratioPermille == 1000)
    #expect(Self.shown(nothing.word) == "At cost")
  }

  @Test func theBarRatioRoundsHalfUpAndStaysOnTheTrack() {
    #expect(InvestmentsEngine.ratioPermille(worth: 2_409_00, putIn: 2_000_00) == 1205)
    #expect(InvestmentsEngine.ratioPermille(worth: 2_408_99, putIn: 2_000_00) == 1204)
    #expect(InvestmentsEngine.ratioPermille(worth: 2_000_00, putIn: 2_000_00) == 1000)
    #expect(InvestmentsEngine.ratioPermille(worth: 3_999_99, putIn: 2_000_00) == 2000)
    #expect(InvestmentsEngine.ratioPermille(worth: 9_000_00, putIn: 2_000_00) == 2000)
    #expect(InvestmentsEngine.ratioPermille(worth: 0, putIn: 2_000_00) == 0)
    #expect(InvestmentsEngine.ratioPermille(worth: -50_00, putIn: 2_000_00) == 0)
    #expect(InvestmentsEngine.ratioPermille(worth: 1, putIn: 2_000_00) == 0)
    #expect(InvestmentsEngine.ratioPermille(worth: 1_00, putIn: 2_000_00) == 1)
  }

  @Test func eachHoldingIsConvertedHalfUpThenSummed() {
    // 0.10 USD is 36.725 fils and 0.02 USD is 7.345 fils. Each rounds on its own: 37 + 7, not 44.07 → 44.
    let snap = Self.snapshot(
      [Self.holding("a", currency: "USD"), Self.holding("b", currency: "USD")],
      [Self.buy(Self.jan1, 10, of: "a"), Self.buy(Self.jan1, 2, of: "b")])
    #expect(Self.row("a", in: snap)?.summary.worth == .aed(37))
    #expect(Self.row("b", in: snap)?.summary.worth == .aed(7))
    #expect(snap.total.worth == .aed(44))
    #expect(snap.total.putIn == .aed(44))
    // Three holdings of 0.01 USD (3.6725 fils each) come to 12, where their sum converted once would be 11.
    let thirds = Self.snapshot(
      ["a", "b", "c"].map { Self.holding($0, currency: "USD") },
      ["a", "b", "c"].map { Self.buy(Self.jan1, 1, of: $0) })
    #expect(thirds.total.worth == .aed(12))
  }

  @Test func worthIsUnitsTimesPriceRoundedHalfUp() {
    let h = Self.holding(kind: .listed, market: "DFM")
    let half = Self.position(h, [Self.buy(Self.jan1, 1, units: 1_000_000), Self.price(Self.mar1, 5_000)])
    #expect(half.worthMinor == 1)
    let under = Self.position(h, [Self.buy(Self.jan1, 1, units: 1_000_000), Self.price(Self.mar1, 4_999)])
    #expect(under.worthMinor == 0)
    let fraction = Self.position(h, [Self.buy(Self.jan1, 200_00, units: 354_200), Self.price(Self.mar1, 604_000_000)])
    #expect(fraction.worthMinor == 213_94)
    #expect(fraction.basis == .price(Self.mar1))
    #expect(fraction.priceMicro == 604_000_000)
  }

  // MARK: One holding from its events

  @Test func aPartialSaleWithUnitsTakesItsShareOfTheCost() throws {
    let h = Self.holding("h", "Dune Foods", kind: .listed, market: "DFM")
    let bought = Self.buy(Self.jan1, 1_000_00, units: 100_000_000)
    let sold = Self.position(h, [bought, Self.sell(Self.mar1, 600_00, units: 40_000_000)])
    #expect(sold.unitsMicro == 60_000_000)
    #expect(sold.costMinor == 600_00)
    #expect(sold.realisedMinor == 200_00)
    // The sale prices what is left (11.5): 40 went for 600.00, 15.00 each, so the 60 left are worth 900.00.
    #expect(sold.worthMinor == 900_00)
    #expect(sold.basis == .trade(Self.mar1))
    #expect(sold.tradeKind == .sell)
    #expect(sold.priceMicro == 15_000_000)
    #expect(sold.boughtMinor == 1_000_00)
    #expect(!sold.isClosed)

    let marked = Self.position(h, [bought, Self.sell(Self.mar1, 600_00, units: 40_000_000), Self.price(Self.apr1, 12_000_000)])
    #expect(marked.worthMinor == 720_00)
    #expect(marked.costMinor == 600_00)
    #expect(marked.basis == .price(Self.apr1))

    let snap = Self.snapshot([h], [bought, Self.sell(Self.mar1, 600_00, units: 40_000_000)])
    let d = try #require(snap.detail("h"))
    #expect(d.timeline.map(\.title) == ["Sold 40 shares", "Bought 100 shares"])
    #expect(d.timeline.map(\.dateLine) == ["1 Mar 2026 · AED 15.00 a share", "1 Jan 2026 · AED 10.00 a share"])
    #expect(d.timeline.map { Self.shown($0.amount) } == ["600.00", "1,000.00"])
    #expect(Self.shown(d.putInLine) == "You put in 600.00 on 1 Jan 2026")
    // The price tile says where its figure is from: the sale.
    #expect(d.tiles.map { Self.shown($0.value) } == ["60", "15.00", "10.00"])
    #expect(d.tiles.map(\.note) == [nil, "AED, your sale on 1 Mar", "AED a share"])
    #expect(Self.row("h", in: snap)?.detail == "60 shares · DFM")
    #expect(Self.shown(Self.row("h", in: snap)?.summary.word) == "Up 300.00")
    let facts = try #require(d.sections.first).rows
    #expect(facts.first { $0.label == "Made on sales" }.map { Self.shown($0.value) } == "200.00")
  }

  @Test func sellingMoreThanIsHeldSellsWhatIsHeld() {
    let h = Self.holding(kind: .listed, market: "DFM")
    let p = Self.position(h, [
      Self.buy(Self.jan1, 1_000_00, units: 100_000_000), Self.sell(Self.mar1, 600_00, units: 40_000_000),
      Self.price(Self.mar1, 12_000_000), Self.sell(Self.apr1, 900_00, units: 80_000_000),
    ])
    // 80 asked, 60 held: the 60 go for 900.00 and take the 600.00 still put in with them.
    #expect(p.unitsMicro == 0)
    #expect(p.costMinor == 0)
    #expect(p.realisedMinor == 500_00)
    // Units reaching zero close it as sold that day, and the price goes with them.
    #expect(p.worthMinor == 0)
    #expect(p.basis == .closed(.sold, Self.apr1))
    #expect(p.closedAs == .sold)
    #expect(p.isClosed)
    #expect(p.priceMicro == nil)
    #expect(p.countsUnits)
  }

  @Test func aHoldingSoldInFullMovesToClosedUntilBoughtAgain() throws {
    let h = Self.holding("h", "Dune Foods", kind: .listed, market: "DFM")
    let events = [
      Self.buy(LocalDate(2025, 9, 5), 1_000_00, units: 100_000_000),
      Self.sell(LocalDate(2025, 10, 5), 1_500_00, units: 100_000_000),
    ]
    let p = Self.position(h, events)
    #expect(p.unitsMicro == 0 && p.costMinor == 0 && p.worthMinor == 0)
    #expect(p.realisedMinor == 500_00)
    #expect(p.basis == .closed(.sold, LocalDate(2025, 10, 5)))
    #expect(p.closedAs == .sold && p.isClosed)
    #expect(p.closedAs?.isFinal == false)

    let snap = Self.snapshot([h], events)
    #expect(Self.row("h", in: snap) == nil)
    #expect(snap.groups.isEmpty)
    #expect(snap.total.worth == .aed(0))
    #expect(Self.shown(snap.total.word) == "Nothing held now")
    #expect(snap.putInLine == nil)
    let row = try #require(snap.closed.first)
    #expect(row.detail == "Sold 5 Oct 2025")
    // 1,500.00 came back for the 1,000.00 put in.
    #expect(row.result == .aed(500_00))
    #expect(row.tone == .up)
    #expect(Self.shown(row.resultText) == "Made 500.00")
    // Nothing is left to check, however long ago that was.
    #expect(snap.note == nil)
    let d = try #require(snap.detail("h"))
    #expect(d.overline == "Sold 5 Oct 2025")
    #expect(Self.shown(d.summary.word) == "Made 500.00")
    #expect(Self.shown(d.putInLine) == "You put in 1,000.00")
    #expect(d.note == nil)
    #expect(d.tiles.isEmpty)
    #expect(d.update == nil)
    #expect(d.sections.first?.rows.map(\.label) == ["Listed on"])
    #expect(d.timeline.map(\.title) == ["Sold 100 shares", "Bought 100 shares"])
    // Sold is not final: it can be bought again, in shares as before.
    #expect(d.actions.map(\.kind) == [.buy])
    #expect(d.actions.map(\.title) == ["Bought again"])
    #expect(d.actions.map(\.detail) == ["Add shares you bought"])
    #expect(d.actions.map(\.asksUnits) == [true])

    // Buying again opens it afresh, priced by that buy, and it can go stale again.
    let again = events + [Self.buy(LocalDate(2026, 3, 1), 300_00, units: 20_000_000)]
    let back = Self.position(h, again)
    #expect(back.closedAs == nil && !back.isClosed)
    #expect(back.costMinor == 300_00 && back.unitsMicro == 20_000_000)
    #expect(back.worthMinor == 300_00)
    #expect(back.basis == .trade(LocalDate(2026, 3, 1)))
    #expect(back.realisedMinor == 500_00)
    let reopened = Self.snapshot([h], again)
    #expect(Self.row("h", in: reopened)?.chip == HoldingChip(tone: .level, text: "At cost"))
    #expect(reopened.closed.isEmpty)
    // 1 Mar 2026 is 223 days back, and nobody has set a price since it opened again.
    #expect(reopened.note == InvestmentsNote(holding: "h", text: "Dune Foods has no price yet."))

    // Taking out all that was put in, with no units and no value set, sells it too (11.5).
    let gold = Self.holding("h", "Gold bars")
    let emptied = [Self.buy(Self.jan1, 1_000_00), Self.sell(Self.mar1, 1_000_00)]
    #expect(Self.position(gold, emptied).basis == .closed(.sold, Self.mar1))
    #expect(Self.position(gold, emptied).realisedMinor == 0)
    #expect(Self.snapshot([gold], emptied).detail("h")?.actions.map(\.detail) == ["Add what you put in"])
    #expect(Self.snapshot([gold], emptied).detail("h")?.actions.map(\.asksUnits) == [false])

    // A SAFE that converted and was then sold in full is not waiting to convert again.
    let safe = Self.holding("h", "Noor Robotics", kind: .startup, instrument: .safe)
    let exit = [
      Self.buy(Self.jan1, 1_000_00), Self.convert(Self.mar1, units: 100_000_000),
      Self.sell(Self.apr1, 4_000_00, units: 100_000_000),
    ]
    let sold = Self.position(safe, exit)
    #expect(sold.closedAs == .sold && !sold.awaitsConversion)
    #expect(sold.realisedMinor == 3_000_00)
    #expect(InvestmentsEngine.detailLine(sold) == "Sold 1 Apr 2026")
    #expect(Self.snapshot([safe], exit).detail("h")?.actions.map(\.kind) == [.buy])
    // A payout after it closes it for good, and what it paid counts.
    let closed = Self.position(safe, exit + [Self.payout(Self.jun1, 50_00)])
    #expect(closed.basis == .closed(.paidOut, Self.jun1))
    #expect(closed.closedAs?.isFinal == true)
    #expect(closed.realisedMinor == 3_050_00)
  }

  @Test func theCostThatLeavesWithASaleRoundsHalfUp() {
    let h = Self.holding(kind: .listed, market: "DFM")
    let half = Self.position(h, [Self.buy(Self.jan1, 1_01, units: 2_000_000), Self.sell(Self.mar1, 1_00, units: 1_000_000)])
    #expect(half.costMinor == 50)
    #expect(half.realisedMinor == 49)

    let first = Self.position(h, [Self.buy(Self.jan1, 100_00, units: 3_000_000), Self.sell(Self.mar1, 40_00, units: 1_000_000)])
    #expect(first.costMinor == 66_67)
    #expect(first.realisedMinor == 6_67)
    let second = Self.position(h, [
      Self.buy(Self.jan1, 100_00, units: 3_000_000), Self.sell(Self.mar1, 40_00, units: 1_000_000),
      Self.sell(Self.apr1, 40_00, units: 1_000_000),
    ])
    #expect(second.costMinor == 33_33)
    #expect(second.realisedMinor == 13_33)
    #expect(second.unitsMicro == 1_000_000)
    #expect(InvestmentsEngine.portion(of: 1_01, 1_000_000, in: 2_000_000) == 51)
    #expect(InvestmentsEngine.portion(of: 1_000_00, 1, in: 3) == 333_33)
    #expect(InvestmentsEngine.portion(of: 2_000_00, 1, in: 3) == 666_67)
  }

  @Test func aSaleWithoutUnitsGivesBackWhatWasPutInFirst() throws {
    let h = Self.holding("h", "Gold bars")
    let once = Self.position(h, [Self.buy(Self.jan1, 1_000_00), Self.sell(Self.mar1, 300_00)])
    #expect(once.costMinor == 700_00)
    #expect(once.realisedMinor == 0)
    #expect(once.worthMinor == 700_00)
    #expect(!once.isClosed)

    // The second sale takes the 700.00 left and makes 200.00. Nothing put in and no value: it is sold.
    let twice = Self.position(h, [Self.buy(Self.jan1, 1_000_00), Self.sell(Self.mar1, 300_00), Self.sell(Self.apr1, 900_00)])
    #expect(twice.costMinor == 0)
    #expect(twice.realisedMinor == 200_00)
    #expect(twice.worthMinor == 0)
    #expect(twice.basis == .closed(.sold, Self.apr1))

    // Units on the sale count for nothing when none were ever recorded.
    let stray = Self.position(h, [Self.buy(Self.jan1, 1_000_00), Self.sell(Self.mar1, 300_00, units: 5_000_000)])
    #expect(stray.costMinor == 700_00)
    #expect(stray.unitsMicro == 0)
    #expect(!stray.countsUnits)

    let snap = Self.snapshot([h], [Self.buy(Self.jan1, 1_000_00), Self.sell(Self.mar1, 300_00)])
    #expect(snap.detail("h")?.timeline.map(\.title) == ["Took some out", "Bought in"])
    #expect(snap.detail("h")?.actions.map(\.title) == [
      "Put in more", "Took some out", "It converted", "It paid out", "Write it off",
    ])
    #expect(snap.detail("h")?.actions.map(\.detail) == [
      "Add to what you put in", "Record money that came back", "Into units you can count",
      "You got your money back", "It is worth nothing now",
    ])
    #expect(snap.total.putIn == .aed(700_00))
  }

  @Test func aValueYouSetMovesWithWhatIsPutInAfterIt() {
    let h = Self.holding()
    let set = Self.position(h, [Self.buy(Self.jan1, 1_000_00), Self.value(Self.mar1, 1_500_00)])
    #expect(set.worthMinor == 1_500_00)
    #expect(set.basis == .value(Self.mar1))
    #expect(set.lastChecked == Self.mar1)
    #expect(set.isChecked)

    let more = Self.position(h, [Self.buy(Self.jan1, 1_000_00), Self.value(Self.mar1, 1_500_00), Self.buy(Self.apr1, 200_00)])
    #expect(more.worthMinor == 1_700_00)
    #expect(more.costMinor == 1_200_00)
    #expect(more.lastChecked == Self.mar1)

    // Taking out 1,500.00 gives back the 1,200.00 put in and makes 300.00. The value loses all 1,500.00.
    let some = Self.position(h, [
      Self.buy(Self.jan1, 1_000_00), Self.value(Self.mar1, 1_500_00), Self.buy(Self.apr1, 200_00),
      Self.sell(Self.jun1, 1_500_00),
    ])
    #expect(some.costMinor == 0)
    #expect(some.realisedMinor == 300_00)
    #expect(some.worthMinor == 200_00)
    #expect(some.basis == .value(Self.mar1))

    // Taking out more than the value leaves nothing, never less. With nothing put in either, it is sold.
    let out = Self.position(h, [
      Self.buy(Self.jan1, 1_000_00), Self.value(Self.mar1, 1_500_00), Self.buy(Self.apr1, 200_00),
      Self.sell(Self.jun1, 2_000_00),
    ])
    #expect(out.costMinor == 0)
    #expect(out.worthMinor == 0)
    #expect(out.realisedMinor == 800_00)
    #expect(out.basis == .closed(.sold, Self.jun1))

    let low = Self.position(h, [Self.buy(Self.jan1, 1_000_00), Self.value(Self.mar1, 100_00), Self.sell(Self.apr1, 1_000_00)])
    #expect(low.worthMinor == 0)
    #expect(low.realisedMinor == 0)
    #expect(low.closedAs == .sold)
  }

  @Test func theLatestMarkWins() {
    let h = Self.holding(kind: .privateCompany)
    let bought = Self.buy(Self.jan1, 1_000_00, units: 10_000_000)
    let priced = Self.position(h, [bought, Self.value(Self.mar1, 1_500_00), Self.price(Self.apr1, 200_000_000)])
    #expect(priced.worthMinor == 2_000_00)
    #expect(priced.basis == .price(Self.apr1))
    let valued = Self.position(h, [bought, Self.price(Self.mar1, 200_000_000), Self.value(Self.apr1, 1_500_00)])
    #expect(valued.worthMinor == 1_500_00)
    #expect(valued.basis == .value(Self.apr1))
    #expect(valued.priceMicro == nil)
  }

  @Test func eventsCountInDateOrderThenLogOrder() {
    let h = Self.holding(kind: .listed, market: "DFM")
    // Written newest first: the engine still buys before it sells.
    let p = Self.position(h, [
      Self.sell(Self.mar1, 600_00, units: 40_000_000), Self.buy(Self.jan1, 1_000_00, units: 100_000_000),
    ])
    #expect(p.unitsMicro == 60_000_000)
    #expect(p.costMinor == 600_00)
    // On one day the log order decides: the second price is the one that stands.
    let sameDay = Self.position(h, [
      Self.buy(Self.jan1, 1_000_00, units: 100_000_000), Self.price(Self.mar1, 11_000_000),
      Self.price(Self.mar1, 12_000_000),
    ])
    #expect(sameDay.worthMinor == 1_200_00)
  }

  @Test func aSafeAtCostThenConvertedThenPaidOut() throws {
    let safe = Self.holding(
      "h", "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe, cap: 8_000_000_00, discount: 2_000)
    let signed = Self.buy(LocalDate(2025, 3, 14), 10_000_00)
    let converted = Self.convert(LocalDate(2026, 2, 1), units: 1_250_000_000, price: 12_000_000)
    let paid = Self.payout(LocalDate(2026, 9, 1), 18_000_00)

    // At cost.
    var snap = Self.snapshot([safe], [signed])
    var row = try #require(Self.row("h", in: snap))
    #expect(row.summary.worth == .aed(36_725_00))
    #expect(row.chip == HoldingChip(tone: .level, text: "At cost"))
    #expect(row.detail == "SAFE · signed 14 Mar 2025")
    #expect(row.basis == .cost)
    #expect(!row.showsBar)
    #expect(snap.groups.map(\.label) == ["Startups · set by you"])
    #expect(snap.total.tone == .level)
    #expect(snap.total.percentText == nil)
    #expect(Self.shown(snap.total.word) == "At cost")
    #expect(Self.shown(snap.detail("h")?.summary.fact) == "no price until a funding round")
    #expect(snap.detail("h")?.actions.map(\.kind) == [.buy, .sell, .convert, .payout, .writeoff])
    #expect(snap.detail("h")?.update?.title == "Update value")
    #expect(snap.detail("h")?.timeline.map(\.canVoid) == [false])

    // Converted to shares at a price.
    snap = Self.snapshot([safe], [signed, converted])
    row = try #require(Self.row("h", in: snap))
    #expect(row.summary.worth == .aed(55_087_50))
    #expect(row.summary.putIn == .aed(36_725_00))
    #expect(row.summary.change == .aed(18_362_50))
    #expect(row.chip == HoldingChip(tone: .up, text: "50.0%"))
    #expect(row.ratioPermille == 1500)
    #expect(row.detail == "1,250 shares · marked Feb 2026")
    #expect(row.basis == .price(LocalDate(2026, 2, 1)))
    var d = try #require(snap.detail("h"))
    #expect(d.tiles.map { Self.shown($0.value) } == ["1,250", "12.00", "8.00"])
    #expect(d.tiles.map(\.note) == [nil, "USD, set 1 Feb", "USD a share"])
    #expect(d.sections.map(\.title) == ["The facts"])
    #expect(d.sections[0].rows.first.map { [$0.label, Self.shown($0.value) ?? ""] } == ["Began as", "SAFE"])
    #expect(d.timeline.first?.title == "Converted to 1,250 shares")
    #expect(d.timeline.first?.dateLine == "1 Feb 2026 · USD 12.00 a share")
    // 1,250 shares at USD 12.00, in its own currency.
    #expect(Self.shown(d.timeline.first?.amount) == "USD 15,000.00")
    #expect(d.actions.map(\.kind) == [.buy, .sell, .payout, .writeoff])
    #expect(d.update?.title == "Update price")

    // Converted with no price yet: the shares are there, the worth is still what was put in.
    let unpriced = Self.position(safe, [signed, Self.convert(LocalDate(2026, 2, 1), units: 1_250_000_000)])
    #expect(unpriced.unitsMicro == 1_250_000_000)
    #expect(unpriced.worthMinor == 10_000_00)
    #expect(unpriced.basis == .cost)
    #expect(InvestmentsEngine.detailLine(unpriced) == "1,250 shares · at cost")

    // Paid out.
    snap = Self.snapshot([safe], [signed, converted, paid])
    let p = try #require(snap.detail("h")).position
    #expect(p.isClosed)
    #expect(p.basis == .closed(.paidOut, LocalDate(2026, 9, 1)))
    #expect(p.closedAs == .paidOut)
    #expect(p.realisedMinor == 8_000_00)
    #expect(p.costMinor == 0 && p.unitsMicro == 0 && p.worthMinor == 0)
    #expect(snap.groups.isEmpty)
    #expect(snap.total.worth == .aed(0))
    #expect(snap.total.putIn == .aed(0))
    #expect(snap.splits.allSatisfy { $0.parts.isEmpty })
    #expect(!snap.isEmpty)
    #expect(Self.shown(snap.total.word) == "Nothing held now")
    #expect(snap.total.fact == nil)
    #expect(snap.putInLine == nil)
    #expect(snap.closed.count == 1)
    let gone = try #require(snap.closed.first)
    #expect(gone.detail == "Paid out 1 Sep 2026")
    #expect(gone.result == .aed(29_380_00))
    #expect(gone.tone == .up)
    #expect(Self.shown(gone.resultText) == "Made 29,380.00")
    d = try #require(snap.detail("h"))
    #expect(d.overline == "Paid out 1 Sep 2026")
    #expect(d.summary.worth == .aed(66_105_00))
    #expect(d.summary.putIn == .aed(36_725_00))
    #expect(d.summary.percentText == "80.0%")
    #expect(Self.shown(d.summary.word) == "Made 29,380.00")
    #expect(Self.shown(d.putInLine) == "You put in USD 10,000.00")
    #expect(d.update == nil)
    #expect(d.actions.isEmpty)
    #expect(d.note == nil)
    #expect(d.tiles.isEmpty)
    #expect(d.timeline.map(\.title) == ["Paid out", "Converted to 1,250 shares", "Signed the SAFE"])
    // It became shares before it paid out, so it is no longer a SAFE with terms: it began as one.
    #expect(d.sections.map(\.title) == ["The facts"])
    #expect(d.sections.last?.rows.map(\.label) == ["Began as", "You got back", "Rate used"])
    #expect(d.sections.last?.rows.map { Self.shown($0.value) } == ["SAFE", "USD 18,000.00", "3.6725"])
  }

  @Test func nothingAfterTheCloseCounts() throws {
    let safe = Self.holding("h", "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe)
    let events = [
      Self.buy(LocalDate(2025, 3, 14), 10_000_00), Self.payout(LocalDate(2026, 9, 1), 18_000_00),
      Self.buy(LocalDate(2026, 9, 1), 500_00), Self.value(LocalDate(2026, 9, 2), 99_999_00),
    ]
    let p = Self.position(safe, events)
    #expect(p.isClosed)
    #expect(p.realisedMinor == 8_000_00)
    #expect(p.costMinor == 0)
    #expect(p.boughtMinor == 10_000_00)
    #expect(p.lastChecked == LocalDate(2026, 9, 1))
    let d = try #require(Self.snapshot([safe], events).detail("h"))
    #expect(d.timeline.map(\.title) == ["Checked", "Bought", "Paid out", "Signed the SAFE"])
    #expect(d.timeline.map(\.counted) == [false, false, true, true])
    // An event dated before the close still counts, however late it was written.
    let late = Self.position(safe, [
      Self.buy(LocalDate(2025, 3, 14), 10_000_00), Self.payout(LocalDate(2026, 9, 1), 18_000_00),
      Self.buy(LocalDate(2026, 1, 1), 2_000_00),
    ])
    #expect(late.realisedMinor == 6_000_00)
    #expect(late.boughtMinor == 12_000_00)
  }

  @Test func aWriteOffLosesWhatWasPutIn() throws {
    let h = Self.holding("h", "Harbour Coffee", kind: .privateCompany)
    let events = [Self.buy(Self.jan1, 5_000_00), Self.writeoff(Self.jun1)]
    let p = Self.position(h, events)
    #expect(p.realisedMinor == -5_000_00)
    #expect(p.costMinor == 0 && p.unitsMicro == 0 && p.worthMinor == 0)
    #expect(p.basis == .closed(.writtenOff, Self.jun1))
    #expect(p.closedAs == .writtenOff)

    let snap = Self.snapshot([h], events)
    #expect(snap.groups.isEmpty)
    #expect(snap.total.worth == .aed(0))
    #expect(snap.total.tone == .level)
    #expect(snap.note == nil)
    let row = try #require(snap.closed.first)
    #expect(row.name == "Harbour Coffee")
    #expect(row.detail == "Written off 1 Jun 2026")
    #expect(row.result == .aed(-5_000_00))
    #expect(row.tone == .down)
    #expect(Self.shown(row.resultText) == "Lost 5,000.00")
    #expect(row.spoken(hidden: true) == "Harbour Coffee, Written off 1 Jun 2026, Lost Amount hidden")
    let d = try #require(snap.detail("h"))
    #expect(d.overline == "Written off 1 Jun 2026")
    #expect(d.summary.worth == .aed(0))
    #expect(d.summary.putIn == .aed(5_000_00))
    #expect(d.summary.percentText == "100.0%")
    #expect(d.summary.ratioPermille == 0)
    #expect(d.summary.wash == .overPace)
    #expect(Self.shown(d.putInLine) == "You put in 5,000.00")
    #expect(d.timeline.map(\.title) == ["Written off", "Bought in"])
    #expect(d.timeline.map { Self.shown($0.amount) } == [nil, "5,000.00"])
    #expect(d.actions.isEmpty)
  }

  @Test func aVoidEventCountsForNothing() throws {
    let h = Self.holding("h", "Dune Foods", kind: .listed, market: "DFM")
    var second = Self.buy(Self.mar1, 500_00, units: 50_000_000)
    second.void = true
    var mark = Self.price(Self.apr1, 20_000_000)
    mark.void = true
    let events = [Self.buy(Self.jan1, 1_000_00, units: 100_000_000), second, mark]
    let p = Self.position(h, events)
    #expect(p.costMinor == 1_000_00)
    #expect(p.unitsMicro == 100_000_000)
    #expect(p.worthMinor == 1_000_00)
    // Priced by the one buy left: 1,000.00 for 100 shares.
    #expect(p.basis == .trade(Self.jan1))
    #expect(p.lastChecked == Self.jan1)
    let d = try #require(Self.snapshot([h], events).detail("h"))
    #expect(d.timeline.map(\.title) == ["Bought 100 shares"])

    // Taking the payout back opens the holding again.
    var paid = Self.payout(Self.jun1, 2_000_00)
    paid.void = true
    let reopened = Self.position(h, [Self.buy(Self.jan1, 1_000_00, units: 100_000_000), paid])
    #expect(!reopened.isClosed)
    #expect(reopened.worthMinor == 1_000_00)
    #expect(reopened.realisedMinor == 0)
  }

  @Test func aRemovedHoldingIsOutOfEverything() {
    let kept = Self.holding("kept", "Kept")
    let removed = Self.holding("gone", "Gone", active: false)
    let snap = Self.snapshot([kept, removed], [Self.buy(Self.jan1, 1_000_00, of: "kept"), Self.buy(Self.jan1, 9_000_00, of: "gone")])
    #expect(snap.total.worth == .aed(1_000_00))
    #expect(snap.total.putIn == .aed(1_000_00))
    #expect(snap.groups.flatMap(\.rows).map(\.id) == ["kept"])
    #expect(snap.closed.isEmpty)
    #expect(snap.detail("gone") == nil)
    #expect(snap.count == 1)
    #expect(Self.shown(snap.splitCaption) == "1,000.00 across 1 holding")

    let only = Self.snapshot([removed], [Self.buy(Self.jan1, 9_000_00, of: "gone")])
    #expect(only.isEmpty)
    #expect(!InvestmentsEngine.hasHoldings(Self.state(InvestmentsState(holdings: [removed]))))
  }

  // MARK: Broker statements

  @Test func aNewerStatementStandsWhateverOrderTheyArriveIn() {
    let newer = Self.statement("s2", asOf: LocalDate(2026, 10, 9), positions: [Self.stock(price: 20_000_000)])
    let older = Self.statement("s1", asOf: LocalDate(2026, 10, 2), positions: [Self.stock(price: 15_000_000)])

    for statements in [[older, newer], [newer, older]] {
      let investments = InvestmentsState(statements: statements)
      #expect(investments.liveStatements == [newer])
      let snap = Self.snapshot(statements: statements)
      // 10 units at USD 20.00 is USD 200.00, AED 734.50. The cost of USD 150.00 is AED 550.88.
      #expect(snap.total.worth == .aed(734_50))
      #expect(snap.total.putIn == .aed(550_88))
      #expect(snap.freshness == "Prices from Friday's close")
      #expect(snap.groups.flatMap(\.rows).map(\.id) == ["c1:X"])
      #expect(snap.connections.map(\.asOf) == [LocalDate(2026, 10, 9)])
    }

    // The same day twice: the one that came later stands.
    let again = Self.statement("s3", asOf: LocalDate(2026, 10, 9), positions: [Self.stock(price: 21_000_000)])
    #expect(InvestmentsState(statements: [newer, again]).liveStatements == [again])
    #expect(InvestmentsState(statements: [again, newer]).liveStatements == [newer])
  }

  @Test func eachConnectionKeepsItsOwnStatement() {
    let one = Self.statement("s1", connection: "c1", asOf: LocalDate(2026, 10, 9), positions: [Self.stock("X")])
    let two = Self.statement("s2", connection: "c2", asOf: LocalDate(2026, 10, 7), positions: [Self.stock("X")])
    let snap = Self.snapshot(statements: [one, two])
    #expect(snap.groups.flatMap(\.rows).map(\.id).sorted() == ["c1:X", "c2:X"])
    #expect(snap.total.worth == .aed(1_469_00))
    #expect(snap.connections.map(\.id) == ["c1", "c2"])
    #expect(snap.connections.map(\.line) == ["Prices from Friday's close", "Prices from Wednesday's close"])
    // The page speaks for the newest.
    #expect(snap.freshness == "Prices from Friday's close")
  }

  @Test func aRemovedConnectionShowsNothing() {
    let live = Self.statement("s1", asOf: LocalDate(2026, 10, 9), positions: [Self.stock()], cash: [BrokerCash(currency: "AED", amountMinor: 50_00)])
    let gone = Self.statement("s1", asOf: LocalDate(2026, 10, 9), removed: true)
    let removed = InvestmentsState(statements: [live, gone])
    #expect(removed.liveStatements.isEmpty)
    #expect(removed.standingStatements == [gone])
    let snap = Self.snapshot(statements: [live, gone])
    #expect(snap.isEmpty)
    #expect(snap.groups.isEmpty)
    #expect(snap.connections.isEmpty)
    #expect(snap.total.worth == .aed(0))
    #expect(snap.freshness == "Values set by you")
    #expect(!InvestmentsEngine.hasHoldings(Self.state(removed)))

    // A removal stands whatever its date, and once it stands every later statement for that connection is
    // ignored (11.3).
    let early = Self.statement("s0", asOf: LocalDate(2026, 10, 2), removed: true)
    #expect(InvestmentsState(statements: [live, early]).liveStatements.isEmpty)
    #expect(InvestmentsState(statements: [live, early]).standingStatements == [early])
    #expect(InvestmentsState(statements: [early, live]).liveStatements.isEmpty)
    let back = Self.statement("s4", asOf: LocalDate(2026, 10, 10), positions: [Self.stock()])
    #expect(InvestmentsState(statements: [live, gone, back]).liveStatements.isEmpty)
    // Connecting again comes in under a new connection.
    let anew = Self.statement("s5", connection: "c2", asOf: LocalDate(2026, 10, 10), positions: [Self.stock()])
    #expect(InvestmentsState(statements: [live, gone, anew]).liveStatements == [anew])
  }

  @Test func brokerRowsTakeTheirKindFromTheStatement() throws {
    let st = Self.statement(
      positions: [
        Self.stock("BOND1", units: 10_000_000, price: 99_500_000, cost: 1_000_00, market: nil, asset: "bond"),
        Self.stock("OPT1", units: -2_000_000, price: 3_000_000, cost: -5_00, market: "CBOE", asset: "option"),
        Self.stock("FND", units: 1_000_000, price: 50_000_000, cost: 40_00, currency: "AED", market: "DFM", asset: "fund"),
        Self.stock("FND", units: 2_000_000, price: 50_000_000, cost: 80_00, currency: "AED", market: "DFM", asset: "fund"),
      ],
      cash: [BrokerCash(currency: "USD", amountMinor: -100_00)])
    let snap = Self.snapshot(statements: [st])
    #expect(snap.groups.map(\.kind) == [.uaeShares, .other, .cash])
    #expect(snap.groups.map(\.label) == ["UAE shares", "Other", "Cash"])
    let bond = try #require(Self.row("c1:BOND1", in: snap))
    #expect(bond.detail == "10 units · Bond")
    #expect(bond.summary.worth == .aed(3_654_14))
    let option = try #require(Self.row("c1:OPT1", in: snap))
    #expect(option.detail == "\u{2212}2 contracts · CBOE")
    #expect(Self.shown(option.worth) == "\u{2212}22.04")
    #expect(option.summary.ratioPermille == 1000)
    // A key the statement repeats still gets a row and an id of its own.
    #expect(snap.groups[0].rows.map(\.id) == ["c1:FND#2", "c1:FND"])
    #expect(snap.groups[0].total == .aed(150_00))
    let cash = try #require(Self.row("c1:cash:USD", in: snap))
    #expect(Self.shown(cash.worth) == "\u{2212}367.25")
    #expect(cash.name == "Interactive Brokers")
    #expect(cash.detail == "Owed to the broker · USD")
    #expect(Self.shown(cash.summary.word) == "Cash")
    #expect(Self.shown(cash.summary.fact) == "owed to the broker")
    // 3,654.14 − 22.04 + 150.00 − 367.25
    #expect(snap.total.worth == .aed(3_414_85))
    // Each group total carries its sign (11.6).
    #expect(snap.groups.map { Self.shown($0.totalPhrase) } == ["150.00", "3,632.10", "\u{2212}367.25"])
    #expect(snap.groups.last?.totalPhrase.spoken(hidden: false) == "minus 367 dirhams 25 fils")
    // What is owed has no share of the split. The split and its caption are over what is held, 150.00 +
    // 3,654.14, and the caption says what is owed besides: 22.04 + 367.25.
    #expect(snap.split(.type)?.parts.map(\.name) == ["UAE shares", "Other"])
    #expect(snap.split(.type)?.parts.map(\.percent).reduce(0, +) == 100)
    #expect(Fils.sum(snap.split(.type)?.parts.map(\.value.minor) ?? []) == 3_804_14)
    #expect(Self.shown(snap.splitCaption) == "3,804.14 across 3 holdings, after 389.29 owed")
    #expect(snap.count == 4)
    #expect(snap.countLine == "4 holdings and cash")
  }

  // MARK: Home currency

  @Test func aCurrencyWithNoRateIsLeftOutAndFlagged() throws {
    let aed = Self.holding("a", "Dirham thing")
    let eur = Self.holding("e", "Euro thing", currency: "EUR")
    let events = [Self.buy(Self.jan1, 1_000_00, of: "a"), Self.buy(Self.jan1, 1_200_00, of: "e")]

    for rates in [nil, [CurrencyRate(currency: "EUR", rateMicro: nil)]] as [[CurrencyRate]?] {
      let snap = Self.snapshot([aed, eur], events, rates: rates)
      #expect(snap.total.worth == .aed(1_000_00))
      #expect(snap.total.putIn == .aed(1_000_00))
      #expect(snap.mark?.leftOut == ["EUR": 1])
      #expect(snap.mark?.line == "No rate yet: 1 in EUR")
      #expect(snap.mark?.estimate == false)
      #expect(snap.groups.map(\.total) == [.aed(1_000_00)])
      #expect(snap.groups.first?.mark?.caption == "1 with no rate yet")
      // The one that counts comes first.
      #expect(snap.groups.first?.rows.map(\.id) == ["a", "e"])
      let row = try #require(Self.row("e", in: snap))
      #expect(row.notCounted)
      #expect(Self.shown(row.worth) == "EUR 1,200.00")
      #expect(row.worth.rendered(hidden: true) == "EUR ••••")
      #expect(row.summary.worth == Money(minor: 1_200_00, currency: "EUR"))
      #expect(row.spoken(hidden: false) == "Euro thing, At cost, EUR 1,200.00, At cost, not counted")
      #expect(snap.split(.type)?.parts.map(\.value) == [.aed(1_000_00)])
      #expect(snap.split(.type)?.parts.map(\.percent) == [100])
      #expect(snap.split(.type)?.parts.map(\.count) == [1])
      #expect(snap.count == 1)
      let d = try #require(snap.detail("e"))
      #expect(d.notCountedLine == "Not counted. No exchange rate for EUR yet.")
      #expect(Self.shown(d.putInLine) == "You put in EUR 1,200.00 on 1 Jan 2026")
      #expect(d.sections.first?.rows.map(\.label) == ["Worth in EUR"])
      #expect(snap.detail("a")?.notCountedLine == nil)
    }

    let rated = Self.snapshot([aed, eur], events, rates: [CurrencyRate(currency: "EUR", rateMicro: 4_000_000)])
    #expect(rated.total.worth == .aed(5_800_00))
    #expect(rated.mark?.leftOut == [:])
    #expect(rated.mark?.estimate == true)
    #expect(rated.mark?.line == nil)
    #expect(Self.row("e", in: rated)?.notCounted == false)
    #expect(Self.shown(Self.row("e", in: rated)?.worth) == "4,800.00")
    #expect(rated.detail("e")?.sections.first?.rows.map(\.label) == [
      "Worth in EUR", "Rate used", "Share of your investments",
    ])
    #expect(rated.detail("e")?.sections.first?.rows[1].note == nil)
  }

  @Test func everyAmountInTheListIsInTheHoldingsOwnCurrency() throws {
    let eur = Self.holding("e", "Euro thing", currency: "EUR")
    let events = [
      Self.buy(Self.jan1, 1_200_00, of: "e"), Self.value(Self.mar1, 1_300_00, of: "e"),
      Self.sell(Self.apr1, 200_00, of: "e"),
    ]
    let unrated = try #require(Self.snapshot([eur], events).detail("e"))
    #expect(unrated.timeline.map(\.title) == ["Took some out", "Value updated", "Bought in"])
    #expect(unrated.timeline.map { Self.shown($0.amount) } == ["EUR 200.00", "EUR 1,300.00", "EUR 1,200.00"])
    let rated = try #require(
      Self.snapshot([eur], events, rates: [CurrencyRate(currency: "EUR", rateMicro: 4_000_000)]).detail("e"))
    // A rate moves the figures at the top, not the list (10.2).
    #expect(rated.timeline.map { Self.shown($0.amount) } == ["EUR 200.00", "EUR 1,300.00", "EUR 1,200.00"])
    // 1,300.00 less the 200.00 taken out, at 4.
    #expect(rated.summary.worth == .aed(4_400_00))
    #expect(rated.summary.putIn == .aed(4_000_00))
  }

  @Test func theTotalsAreTheOnesMoneyHomeTotalGives() {
    let s = Scenario.maya.state
    let positions = InvestmentsEngine.positions(s.investments)
    #expect(positions.count == 9)
    #expect(s.homeTotal(positions.map(\.worth)).minor == 189_405_00)
    #expect(s.homeTotal(positions.map(\.putIn)).minor == 157_232_68)
    #expect(Self.maya.mark?.estimate == true)
  }

  // MARK: Groups, split, note, freshness

  @Test(arguments: [
    (HoldingKind.listed, "NASDAQ", "EUR", HoldingGroupKind.usShares),
    (.listed, "NYSE", "USD", .usShares),
    (.listed, "ARCA", "USD", .usShares),
    (.listed, "NYSE ARCA", "USD", .usShares),
    (.listed, "AMEX", "USD", .usShares),
    (.listed, "BATS", "USD", .usShares),
    (.listed, "IEX", "USD", .usShares),
    (.listed, "PINK", "USD", .usShares),
    (.listed, "US", "USD", .usShares),
    (.listed, "nasdaq", "USD", .usShares),
    (.listed, "DFM", "USD", .uaeShares),
    (.listed, "ADX", "AED", .uaeShares),
    (.listed, "NASDAQ DUBAI", "USD", .uaeShares),
    (.listed, "DIFX", "USD", .uaeShares),
    (.listed, "LSE", "USD", .otherShares),
    (.listed, "", "USD", .usShares),
    (.listed, "", "AED", .uaeShares),
    (.listed, "", "GBP", .otherShares),
    (.startup, "", "USD", .startups),
    (.privateCompany, "", "USD", .privateCompanies),
    (.other, "", "AED", .other),
    (.cash, "", "AED", .cash),
  ] as [(HoldingKind, String, String, HoldingGroupKind)])
  func aHoldingIsTypedByItsKindAndMarket(kind: HoldingKind, market: String, currency: String, group: HoldingGroupKind) {
    let facts = HoldingFacts(name: "X", kind: kind, currency: currency, market: market.isEmpty ? nil : market)
    #expect(InvestmentsEngine.group(facts) == group)
  }

  @Test func groupsComeInTypeOrderWithTheBiggestHoldingFirst() {
    let holdings = [
      Self.holding("cash", "Petty cash", kind: .cash), Self.holding("other", "Gold"),
      Self.holding("pc", "Lumen Data", kind: .privateCompany), Self.holding("su", "Qamar Labs", kind: .startup),
      Self.holding("ldn", "Tea Co", kind: .listed, market: "LSE"), Self.holding("small", "Small", kind: .listed, market: "DFM"),
      Self.holding("big", "Big", kind: .listed, market: "ADX"), Self.holding("us", "Stateside", kind: .listed, market: "NYSE"),
      Self.holding("alpha", "Alpha", kind: .listed, market: "DFM"), Self.holding("beta", "Beta", kind: .listed, market: "DFM"),
    ]
    let amounts: [HoldingID: Int64] = [
      "cash": 10_00, "other": 20_00, "pc": 30_00, "su": 40_00, "ldn": 50_00, "small": 60_00, "big": 900_00, "us": 80_00,
      "alpha": 70_00, "beta": 70_00,
    ]
    let snap = Self.snapshot(holdings, holdings.map { Self.buy(Self.jan1, amounts[$0.id] ?? 0, of: $0.id) })
    #expect(snap.groups.map(\.kind) == HoldingGroupKind.allCases)
    #expect(snap.groups.map(\.title) == [
      "US shares", "UAE shares", "Other shares", "Startups", "Private companies", "Other", "Cash",
    ])
    // Equal worth falls back to the name, so the order never flickers.
    #expect(snap.groups[1].rows.map(\.id) == ["big", "alpha", "beta", "small"])
    #expect(snap.groups.allSatisfy { $0.setByYou })
    #expect(snap.groups.map(\.label).allSatisfy { $0.hasSuffix(" · set by you") })
    #expect(snap.split(.type)?.parts.map(\.id) == HoldingGroupKind.allCases.map(\.rawValue))
    #expect(snap.split(.pricing)?.parts.map(\.name) == ["Set by you"])
    #expect(snap.split(.pricing)?.parts.map(\.percent) == [100])
  }

  @Test func aGroupIsSetByYouUnlessABrokerPricesSomethingInIt() {
    let manual = Self.holding("m", "Stateside", kind: .listed, currency: "USD", market: "NYSE")
    let st = Self.statement(positions: [Self.stock()])
    let mixed = Self.snapshot([manual], [Self.buy(Self.jan1, 100_00, units: 1_000_000, of: "m")], statements: [st])
    #expect(mixed.groups.map(\.label) == ["US shares"])
    #expect(mixed.groups.map(\.setByYou) == [false])
    #expect(mixed.split(.pricing)?.parts.map(\.name) == ["Priced by the market", "Set by you"])
    let alone = Self.snapshot([manual], [Self.buy(Self.jan1, 100_00, units: 1_000_000, of: "m")])
    #expect(alone.groups.map(\.label) == ["US shares · set by you"])
  }

  @Test func splitSharesAreWholePercentsThatAddToAHundred() throws {
    #expect(InvestmentsText.wholeShares([1, 1, 1]) == [34, 33, 33])
    #expect(InvestmentsText.wholeShares([74_830_86, 43_710_00, 36_725_00, 33_052_50, 1_086_64]) == [40, 23, 19, 17, 1])
    #expect(InvestmentsText.wholeShares([1, 1, 1, 997]) == [0, 0, 0, 100])
    #expect(InvestmentsText.wholeShares([5, 0, -3]) == [100, 0, 0])
    #expect(InvestmentsText.wholeShares([0, 0]) == [0, 0])
    #expect(InvestmentsText.wholeShares([]) == [])
    #expect(InvestmentsText.wholeShares([Int64.max, Int64.max, Int64.max]) == [34, 33, 33])
    for values in [[1, 2, 3, 4, 5, 6, 7], [999, 1], [333, 333, 334], [1, 1, 1, 1, 1, 1], [17, 29, 31, 23]] as [[Int64]] {
      #expect(InvestmentsText.wholeShares(values).reduce(0, +) == 100)
    }

    let holdings = [
      Self.holding("a", "A", place: "Vault"), Self.holding("b", "B", place: "Broker"), Self.holding("c", "C"),
    ]
    let snap = Self.snapshot(holdings, holdings.map { Self.buy(Self.jan1, 100_00, of: $0.id) })
    let place = try #require(snap.split(.place))
    // Equal places fall in name order, and the odd percent goes to the first.
    #expect(place.parts.map(\.name) == ["Broker", "Held by you", "Vault"])
    #expect(place.parts.map(\.percent) == [34, 33, 33])
    #expect(place.parts.map(\.share) == ["34%", "33%", "33%"])
    for split in snap.splits {
      #expect(split.parts.map(\.percent).reduce(0, +) == 100)
    }
    #expect(snap.split(.type)?.parts.map(\.percent) == [100])
    #expect(place.parts.first?.spoken(hidden: false) == "Broker, 1 holding, 100 dirhams, 34 percent")

    // A place that holds something never reads 0%: it is under 1%.
    let big = Self.holding("d", "D", place: "Bank")
    let small = Self.holding("e", "E", place: "Drawer")
    let tilted = Self.snapshot([big, small], [Self.buy(Self.jan1, 1_000_000_00, of: "d"), Self.buy(Self.jan1, 1_00, of: "e")])
    let tiltedPlace = try #require(tilted.split(.place))
    #expect(tiltedPlace.parts.map(\.percent) == [100, 0])
    #expect(tiltedPlace.parts.map(\.share) == ["100%", "<1%"])
    #expect(tiltedPlace.parts.last?.spoken(hidden: false) == "Drawer, 1 holding, 1 dirham, less than 1 percent")
  }

  @Test func theNoteIsRaisedAfter180DaysAndNotOnTheDay() {
    let h = Self.holding("h", "Old Mill", kind: .privateCompany)
    let on180 = Self.snapshot([h], [Self.buy(Self.today.adding(days: -180), 1_000_00)])
    #expect(on180.note == nil)
    #expect(on180.detail("h")?.note == nil)

    // Never valued, it is asked about from its first buy.
    let on181 = Self.snapshot([h], [Self.buy(Self.today.adding(days: -181), 1_000_00)])
    #expect(on181.note == InvestmentsNote(holding: "h", text: "Old Mill has no value yet."))
    #expect(on181.detail("h")?.note == "You haven't set a value yet.")

    // Valued once, it says when.
    let valued = Self.snapshot([h], [
      Self.buy(Self.today.adding(days: -400), 1_000_00), Self.value(Self.today.adding(days: -181), 1_200_00),
    ])
    #expect(valued.note == InvestmentsNote(holding: "h", text: "Old Mill was last checked 6 months ago."))
    #expect(valued.detail("h")?.note == "You last checked this 6 months ago.")
    let valuedOn180 = Self.snapshot([h], [
      Self.buy(Self.today.adding(days: -400), 1_000_00), Self.value(Self.today.adding(days: -180), 1_200_00),
    ])
    #expect(valuedOn180.note == nil)

    // The same holding a day later, by the clock and not by the data.
    let bought = Self.today.adding(days: -180)
    let nextDay = LocalDateTime(date: Self.today.adding(days: 1), hour: 0, minute: 5)
    #expect(Self.snapshot([h], [Self.buy(bought, 1_000_00)], now: nextDay).note?.holding == "h")
  }

  @Test func theNoteGoesToWhatWasCheckedLongestAgoAndAMarkClearsIt() {
    let old = Self.holding("old", "Old Mill", kind: .privateCompany)
    let older = Self.holding("older", "Older Mill", kind: .privateCompany)
    let buys = [
      Self.buy(Self.today.adding(days: -300), 1_000_00, of: "old"),
      Self.buy(Self.today.adding(days: -400), 1_000_00, of: "older"),
    ]
    // Neither was ever valued: the note goes to the one bought longest ago.
    #expect(Self.snapshot([old, older], buys).note == InvestmentsNote(holding: "older", text: "Older Mill has no value yet."))

    // Checking the older one hands the note to the other.
    let checked = buys + [Self.value(Self.today.adding(days: -3), 1_000_00, of: "older")]
    #expect(Self.snapshot([old, older], checked).note?.holding == "old")
    #expect(Self.snapshot([old, older], checked).detail("older")?.note == nil)

    // A mark counts even when a later buy follows it: the buy is not a check.
    let boughtAfter = [
      Self.buy(Self.today.adding(days: -400), 1_000_00, of: "old"),
      Self.value(Self.today.adding(days: -200), 1_000_00, of: "old"),
      Self.buy(Self.today.adding(days: -10), 50_00, of: "old"),
    ]
    #expect(Self.snapshot([old], boughtAfter).note?.text == "Old Mill was last checked 6 months ago.")
  }

  @Test func onlyAnOpenHoldingYouValueYourselfRaisesTheNote() {
    let longAgo = Self.today.adding(days: -900)
    let closed = Self.holding("closed", "Closed", kind: .privateCompany)
    let st = Self.statement(asOf: longAgo, positions: [Self.stock()])
    let snap = Self.snapshot([closed], [Self.buy(longAgo, 1_000_00, of: "closed"), Self.writeoff(longAgo, of: "closed")], statements: [st])
    #expect(snap.note == nil)
    #expect(snap.details.values.allSatisfy { $0.note == nil })
    #expect(snap.freshness == "Prices from the close on 23 Apr 2024")
  }

  @Test func timeSinceTheLastCheckIsSaidInMonths() {
    #expect(InvestmentsText.ago(days: 0) == "today")
    #expect(InvestmentsText.ago(days: 1) == "yesterday")
    #expect(InvestmentsText.ago(days: 29) == "29 days ago")
    #expect(InvestmentsText.ago(days: 45) == "1 month ago")
    #expect(InvestmentsText.ago(days: 181) == "6 months ago")
    #expect(InvestmentsText.ago(days: 210) == "7 months ago")
    #expect(InvestmentsText.ago(days: 302) == "10 months ago")
    #expect(InvestmentsText.ago(days: 729) == "24 months ago")
    #expect(InvestmentsText.ago(days: 730) == "2 years ago")
    #expect(LocalDate(2026, 3, 14).days(until: Self.today) == 210)
    #expect(LocalDate(2025, 12, 12).days(until: Self.today) == 302)
  }

  @Test func freshnessSaysWhenThePricesAreFrom() {
    let today = Self.today
    #expect(InvestmentsText.freshness(nil, today: today) == "Values set by you")
    #expect(InvestmentsText.freshness(today, today: today) == "Prices from today")
    #expect(InvestmentsText.freshness(LocalDate(2026, 10, 9), today: today) == "Prices from Friday's close")
    #expect(InvestmentsText.freshness(LocalDate(2026, 10, 5), today: today) == "Prices from Monday's close")
    #expect(InvestmentsText.freshness(LocalDate(2026, 10, 4), today: today) == "Prices from Sunday's close")
    // A week back the weekday alone could mean two days, so the date is given.
    #expect(InvestmentsText.freshness(LocalDate(2026, 10, 3), today: today) == "Prices from the close on 3 Oct")
    #expect(InvestmentsText.freshness(LocalDate(2025, 12, 30), today: today) == "Prices from the close on 30 Dec 2025")
    #expect(InvestmentsText.freshness(today.adding(days: 1), today: today) == "Prices from today")

    let st = Self.statement(asOf: today, positions: [Self.stock()])
    let snap = Self.snapshot(statements: [st])
    #expect(snap.freshness == "Prices from today")
    #expect(snap.detail("c1:X")?.tiles.map(\.note) == ["X", "USD, today", "USD a share"])
    #expect(Self.snapshot([Self.holding()], [Self.buy(Self.jan1, 1_00)]).freshness == "Values set by you")
  }

  @Test func detailLinesSayWhatIsHeldAndHowItWasPriced() {
    func line(_ h: Holding, _ events: [HoldingEvent]) -> String { InvestmentsEngine.detailLine(Self.position(h, events)) }
    let on = LocalDate(2025, 3, 14)
    #expect(line(Self.holding(kind: .startup, instrument: .note), [Self.buy(on, 1_00)]) == "Convertible note · signed 14 Mar 2025")
    #expect(line(Self.holding(kind: .privateCompany, instrument: .shares), [Self.buy(on, 1_00, units: 1_000_000)]) == "1 share · at cost")
    #expect(line(Self.holding(kind: .privateCompany, instrument: .shares), [Self.buy(on, 1_00)]) == "Shares · at cost")
    #expect(line(Self.holding(kind: .privateCompany, instrument: .fund), [Self.buy(on, 1_00), Self.value(Self.mar1, 2_00)]) == "Fund · valued Mar 2026")
    #expect(line(Self.holding(), [Self.buy(on, 1_00)]) == "At cost")
    #expect(line(Self.holding(), [Self.buy(on, 1_00), Self.value(Self.mar1, 2_00)]) == "Valued Mar 2026")
    #expect(line(Self.holding(), [Self.buy(on, 1_00, units: 354_200)]) == "0.3542 units · at cost")
    #expect(line(Self.holding(kind: .listed, symbol: "TEA"), [Self.buy(on, 1_00, units: 2_000_000)]) == "2 shares · TEA")
    #expect(line(Self.holding(kind: .listed, market: "NASDAQ DUBAI"), [Self.buy(on, 1_00, units: 2_000_000)]) == "2 shares · Nasdaq Dubai")
    #expect(line(Self.holding(kind: .listed), [Self.buy(on, 1_00)]) == "At cost")
    #expect(line(Self.holding(kind: .cash, place: "Safe at home"), [Self.buy(on, 1_00)]) == "Safe at home · AED")
    #expect(line(Self.holding(kind: .cash), [Self.buy(on, 1_00)]) == "Held by you · AED")
    // A price from your own trade says so once it moves the worth off what was paid (ENGINE-7b).
    let shares = Self.holding(kind: .privateCompany, instrument: .shares)
    #expect(line(shares, [Self.buy(on, 100_00, units: 10_000_000), Self.buy(Self.mar1, 300_00, units: 10_000_000)])
      == "20 shares · from your buy Mar 2026")
    #expect(line(shares, [Self.buy(on, 100_00, units: 10_000_000), Self.sell(Self.mar1, 60_00, units: 2_000_000)])
      == "8 shares · from your sale Mar 2026")
  }

  @Test func aNoteHoldingShowsItsTerms() throws {
    let note = Self.holding("h", "Noor Robotics", kind: .startup, instrument: .note, cap: 2_500_000_00, discount: 1_250)
    let d = try #require(Self.snapshot([note], [Self.buy(Self.jan1, 50_000_00)]).detail("h"))
    #expect(d.sections.map(\.title) == ["The note", "The facts"])
    #expect(d.sections[0].rows.map { Self.shown($0.value) } == ["Convertible note", "AED 2,500,000", "12.5%", "1 Jan 2026", "2%"])
    #expect(d.timeline.map(\.title) == ["Signed the note"])
    // With no cap and no discount written down, those rows are simply not there.
    let bare = Self.holding("h", "Noor Robotics", kind: .startup, instrument: .safe)
    let plain = try #require(Self.snapshot([bare], [Self.buy(Self.jan1, 50_000_00)]).detail("h"))
    #expect(plain.sections[0].rows.map(\.label) == ["Kind", "Signed"])
  }

  @Test func cashSaysWhereItIsAndWhatItIsDoing() throws {
    let st = Self.statement(cash: [
      BrokerCash(currency: "USD", amountMinor: 1_000_00), BrokerCash(currency: "AED", amountMinor: 0),
      BrokerCash(currency: "EUR", amountMinor: 50_00),
    ])
    let snap = Self.snapshot(statements: [st])
    let dollars = try #require(Self.row("c1:cash:USD", in: snap))
    #expect(dollars.name == "Interactive Brokers")
    #expect(dollars.detail == "Waiting to be invested · USD")
    #expect(dollars.summary.worth == .aed(3_672_50))
    #expect(dollars.plate == "IB")
    let none = try #require(Self.row("c1:cash:AED", in: snap))
    #expect(none.detail == "Cash")
    #expect(none.summary.fact == nil)
    // No rate for the euro: it is shown in euros and left out.
    let euros = try #require(Self.row("c1:cash:EUR", in: snap))
    #expect(euros.notCounted)
    #expect(Self.shown(euros.worth) == "EUR 50.00")
    #expect(snap.groups.map(\.kind) == [.cash])
    #expect(snap.groups.first?.rows.map(\.id) == ["c1:cash:USD", "c1:cash:AED", "c1:cash:EUR"])
    #expect(snap.total.worth == .aed(3_672_50))
    #expect(snap.mark?.line == "No rate yet: 1 in EUR")
    #expect(Self.shown(snap.splitCaption) == "3,672.50 in cash")
    #expect(snap.split(.type)?.parts.map(\.note) == [""])
    #expect(snap.detail("c1:cash:USD")?.name == "Cash")
    #expect(Self.shown(snap.detail("c1:cash:USD")?.putInLine) == "Held at Interactive Brokers")
    #expect(snap.detail("c1:cash:USD")?.sections.first?.rows.map(\.label) == [
      "Held at", "Currency", "Worth in dollars", "Rate used", "Share of your investments",
    ])

    // Cash you hold yourself keeps the name you gave it.
    let own = Self.snapshot([Self.holding("h", "Rainy day cash", kind: .cash)], [Self.buy(Self.jan1, 500_00)])
    #expect(Self.row("h", in: own)?.name == "Rainy day cash")
    #expect(Self.row("h", in: own)?.detail == "Held by you · AED")
    #expect(Self.row("h", in: own)?.chip == nil)
    #expect(Self.shown(own.detail("h")?.summary.word) == "Cash")
    #expect(own.detail("h")?.summary.fact == nil)
  }

  // MARK: Nothing yet

  @Test func withNothingHeldThePageIsEmpty() {
    let snap = Self.snapshot()
    #expect(snap.isEmpty)
    #expect(snap.total.worth == .aed(0))
    #expect(snap.total.putIn == .aed(0))
    #expect(snap.total.tone == .level)
    #expect(snap.total.percentText == nil)
    #expect(snap.total.ratioPermille == 1000)
    #expect(!snap.total.hasPutIn)
    #expect(snap.total.wash == .onTrack)
    #expect(Self.shown(snap.total.word) == "Nothing held now")
    #expect(snap.putInLine == nil)
    #expect(snap.mark == nil)
    #expect(snap.note == nil)
    #expect(snap.groups.isEmpty)
    #expect(snap.closed.isEmpty)
    #expect(snap.connections.isEmpty)
    #expect(snap.details.isEmpty)
    #expect(snap.splits.map(\.kind) == [.type, .place, .pricing])
    #expect(snap.splits.allSatisfy { $0.parts.isEmpty })
    #expect(snap.freshness == "Values set by you")
    #expect(snap.count == 0)
    #expect(snap.countLine == "no holdings")
    #expect(Self.shown(snap.splitCaption) == "0.00")
    #expect(!InvestmentsEngine.hasHoldings(MayaLedger.state))
    #expect(InvestmentsEngine.hasHoldings(Scenario.maya.state))
    #expect(InvestmentsEngine.snapshot(MayaLedger.state, now: Self.now) == snap)
  }

  @Test func aStatementWithNothingInItKeepsThePage() {
    let st = Self.statement()
    let snap = Self.snapshot(statements: [st])
    // The connection keeps the page out of its empty state, so its row and its note can show (11.6).
    #expect(!snap.isEmpty)
    #expect(snap.groups.isEmpty)
    #expect(Self.shown(snap.total.word) == "Nothing held now")
    #expect(snap.connections.map(\.holdings) == [0])
    #expect(snap.freshness == "Prices from Friday's close")
    #expect(!InvestmentsEngine.hasHoldings(Self.state(InvestmentsState(statements: [st]))))
    let cashOnly = Self.snapshot(statements: [Self.statement(cash: [BrokerCash(currency: "AED", amountMinor: 250_00)])])
    #expect(Self.shown(cashOnly.splitCaption) == "250.00 in cash")
    #expect(cashOnly.countLine == "cash")
    #expect(cashOnly.count == 0)
    #expect(!cashOnly.isEmpty)
  }
}
