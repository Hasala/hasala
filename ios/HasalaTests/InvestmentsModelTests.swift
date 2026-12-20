import Foundation
import HasalaMocks
import HasalaModels
import Testing

@testable import Hasala

@MainActor
@Suite("Investments screens")
struct InvestmentsModelTests {
  static let nvidia: HoldingID = "\(MayaInvestments.connection):NVDA.NASDAQ"

  /// Maya with her investments and a mock broker that answers at once.
  private func maya() -> (app: AppModel, broker: MockBrokerConnector) {
    let store = InMemoryLedger(state: Scenario.maya.state, now: MayaLedger.now)
    let app = AppModel(store: store)
    let broker = MockBrokerConnector(store: store, delay: .zero)
    app.brokers = broker
    return (app, broker)
  }

  /// A ledger with no investments at all, and a broker nobody has connected.
  private func empty() -> (app: AppModel, broker: MockBrokerConnector) {
    let store = InMemoryLedger()
    let app = AppModel(store: store)
    let broker = MockBrokerConnector(store: store, delay: .zero)
    app.brokers = broker
    return (app, broker)
  }

  private func position(_ app: AppModel, _ id: HoldingID) throws -> HoldingPosition {
    try #require(InvestmentsEngine.snapshot(app.store.state, now: app.store.now).detail(id)).position
  }

  // MARK: The page

  @Test func thePageFollowsTheLedger() {
    let (app, _) = maya()
    let model = InvestmentsViewModel(app: app)
    let first = model.snapshot
    #expect(first.total.worth == .aed(189_405_00))
    #expect(first.total.putIn == .aed(157_232_68))
    #expect(first.total.word.rendered(hidden: false) == "Up 32,172.32")
    #expect(first.total.fact?.rendered(hidden: false) == "20.5%")
    #expect(first.putInLine?.rendered(hidden: false) == "You put in 157,232.68")
    #expect(first.putInLine?.rendered(hidden: true) != first.putInLine?.rendered(hidden: false))
    #expect(model.snapshot == first)

    app.perform(.removeHolding(MayaInvestments.emaar))
    #expect(app.toast?.title == "Removed Emaar Properties")
    #expect(model.snapshot.total.worth == .aed(173_265_00))
    #expect(model.snapshot.total.putIn == .aed(144_992_68))
  }

  @Test func anEmptyLedgerHasNothingToShow() {
    let (app, _) = empty()
    let model = InvestmentsViewModel(app: app)
    #expect(model.snapshot.isEmpty)
    #expect(model.note == nil)
    #expect(model.offersBroker)
    app.brokers = nil
    #expect(!model.offersBroker)
  }

  @Test func theSwitchChoosesTheSplit() throws {
    let (app, _) = maya()
    let model = InvestmentsViewModel(app: app)
    #expect(model.split?.kind == .type)
    for kind in InvestmentSplitKind.allCases {
      model.splitKind = kind
      let split = try #require(model.split)
      #expect(split.kind == kind)
      #expect(split.parts.map(\.percent).reduce(0, +) == 100)
    }
    #expect(InvestmentSplitKind.allCases.map(\.title) == ["Type", "Place", "Pricing"])
  }

  @Test func theNoteLeadsWithAFailedSync() async throws {
    let (app, broker) = maya()
    let model = InvestmentsViewModel(app: app)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    model.clock = { now }

    let stale = try #require(model.note)
    #expect(stale.text == "Lumen Data was last checked 10 months ago.")
    #expect(stale.action == .holding(MayaInvestments.lumen))
    #expect(!stale.marked)

    broker.script(failure: .noAnswer, lastSynced: now.addingTimeInterval(-3 * 86_400))
    let failed = try #require(model.note)
    #expect(failed.text == "Interactive Brokers did not answer. Last synced 3 days ago.")
    #expect(failed.action == .retry)
    // A failed sync stands out from a holding checked long ago: the figures above it may be old.
    #expect(failed.marked)

    // Trying again fails the same way: the note stays and the holdings stay.
    await model.retrySync()
    #expect(model.note?.action == .retry)
    #expect(model.snapshot.total.worth == .aed(189_405_00))

    broker.script(failure: .tokenExpired, lastSynced: now.addingTimeInterval(-3 * 86_400))
    let expired = try #require(model.note)
    #expect(expired.text == "Your Interactive Brokers token has expired, so paste a new one.")
    #expect(expired.action == .fixBroker)
    #expect(expired.marked)

    broker.script(failure: .rateLimited, lastSynced: nil)
    #expect(model.note?.text == "Interactive Brokers asked for a pause.")
    broker.nextRefresh = nil
    await model.retrySync()
    #expect(app.toast?.title == "Interactive Brokers is up to date")
    #expect(model.note?.action == .holding(MayaInvestments.lumen))
  }

  @Test func aHoldingWithNoRateSaysItIsNotCounted() throws {
    let (app, _) = maya()
    let model = InvestmentsViewModel(app: app)
    let draft = HoldingDraft(
      facts: HoldingFacts(name: "Flat share in Lisbon", kind: .other, currency: "EUR"),
      boughtOn: LocalDate(2024, 5, 6), putInMinor: 25_000_00)
    #expect(app.perform(.addHolding(draft)))
    let snapshot = model.snapshot
    #expect(snapshot.total.worth == .aed(189_405_00))
    #expect(snapshot.mark?.line == "No rate yet: 1 in EUR")
    let row = try #require(snapshot.groups.flatMap(\.rows).first { $0.name == "Flat share in Lisbon" })
    #expect(row.notCounted)
    #expect(InvestmentsViewModel.detail(row).hasSuffix("not counted"))
    let counted = try #require(snapshot.groups.flatMap(\.rows).first { $0.id == MayaInvestments.emaar })
    #expect(InvestmentsViewModel.detail(counted) == counted.detail)
    #expect(try #require(snapshot.detail(row.id)).notCountedLine == "Not counted. No exchange rate for EUR yet.")
  }

  @Test func figuresAreMovedIntoTheNumericFace() {
    let phrase = MoneyPhrase([.text("You put in USD "), .amount(Money(minor: 10_000_00, currency: "USD"), hidden: 4),
                              .text(" on 14 Mar 2025")])
    let shown = FigurePhrase.pieces(phrase, hidden: false)
    #expect(shown.map(\.text) == ["You put in ", "USD ", "10,000.00", " on 14 Mar 2025"])
    #expect(shown.map(\.figure) == [false, true, true, false])
    let hidden = FigurePhrase.pieces(phrase, hidden: true)
    #expect(!hidden.map(\.text).joined().contains("10,000"))

    // A total below zero keeps its sign beside the figure, and loses it with the figure when hidden.
    let owed = MoneyPhrase([.text("\u{2212}USD "), .amount(Money(minor: -367_25, currency: "USD"), hidden: 4)])
    #expect(FigurePhrase.pieces(owed, hidden: false).map(\.text) == ["\u{2212}USD ", "367.25"])
    #expect(FigurePhrase.pieces(owed, hidden: false).map(\.figure) == [true, true])
    #expect(!FigurePhrase.pieces(owed, hidden: true).map(\.text).joined().contains("\u{2212}"))
    #expect(!FigurePhrase.pieces(owed, hidden: true).map(\.text).joined().contains("367"))
    // The hero says it aloud.
    #expect(WorthHero.spoken(Money(minor: -367_25, currency: "AED"), hidden: false) == "minus AED 367.25")
    #expect(WorthHero.spoken(.aed(189_405_00), hidden: false) == "AED 189,405.00")
    #expect(WorthHero.spoken(Money(minor: -367_25, currency: "AED"), hidden: true) == MoneyFormat.hiddenSpoken)
  }

  @Test func withNothingOpenThePageSaysSoAndKeepsWhatClosed() throws {
    let (app, _) = empty()
    let model = InvestmentsViewModel(app: app)
    let bought = HoldingDraft(
      facts: HoldingFacts(name: "Harbour Tiles", kind: .listed, currency: "AED", symbol: "HTL", market: "DFM"),
      boughtOn: LocalDate(2026, 3, 2), putInMinor: 1_000_00, unitsMicro: 100_000_000)
    #expect(app.perform(.addHolding(bought)))
    let id = try #require(model.snapshot.groups.flatMap(\.rows).first?.id)
    let sold = HoldingEventDraft(
      on: LocalDate(2026, 9, 1), kind: .sell, unitsMicro: 100_000_000, amountMinor: 1_200_00)
    #expect(app.perform(.addHoldingEvent(id, sold)))
    // Sold in full: the holding moves to Closed, and the hero reads "Nothing held now" with no put-in line.
    let snapshot = model.snapshot
    #expect(snapshot.groups.isEmpty && snapshot.closed.map(\.id) == [id])
    #expect(snapshot.total.word.rendered(hidden: false) == "Nothing held now")
    #expect(snapshot.putInLine == nil)
    #expect(!snapshot.isEmpty)
  }

  // MARK: Exact input

  @Test func typedFiguresAreKeptExact() {
    #expect(InvestmentInput.figure("1,200.5", decimalSeparator: ".") == "1200.5")
    #expect(InvestmentInput.figure("0.1234567", decimalSeparator: ".") == "0.123456")
    #expect(InvestmentInput.figure("12,5", decimalSeparator: ",") == "12.5")
    #expect(InvestmentInput.figure("007", decimalSeparator: ".") == "7")
    #expect(InvestmentInput.figure(".5", decimalSeparator: ".") == "0.5")
    #expect(InvestmentInput.figure("1.2.3", decimalSeparator: ".") == "1.23")
    #expect(InvestmentInput.figure("12abc", decimalSeparator: ".") == "12")
    #expect(InvestmentInput.figure("\u{0661}\u{0662}\u{066B}\u{0665}", decimalSeparator: ".") == "12.5")
    #expect(InvestmentInput.figure("1234567890123", decimalSeparator: ".") == "123456789")
    #expect(InvestmentInput.figure("12.345", places: 2, decimalSeparator: ".") == "12.34")

    #expect(InvestmentInput.micro("0.1") == 100_000)
    #expect(InvestmentInput.micro("0.000001") == 1)
    #expect(InvestmentInput.micro("1200") == 1_200_000_000)
    #expect(InvestmentInput.micro("") == nil)
    #expect(InvestmentInput.micro("  ") == nil)
    // Binary floating point gets this one wrong. Millionths do not.
    let tenth = InvestmentInput.micro("0.1") ?? 0
    let fifth = InvestmentInput.micro("0.2") ?? 0
    #expect(tenth + fifth == InvestmentInput.micro("0.3"))

    #expect(InvestmentInput.minor("10,000.00") == 10_000_00)
    #expect(InvestmentInput.minor("0.07") == 7)
    #expect(InvestmentInput.minor("8,000,000") == 8_000_000_00)
    #expect(InvestmentInput.minor("") == nil)
    #expect(InvestmentInput.minor("1.234") == nil)

    #expect(InvestmentInput.basisPoints("20") == 2_000)
    #expect(InvestmentInput.basisPoints("12.5") == 1_250)
    #expect(InvestmentInput.basisPoints("100") == 10_000)
    #expect(InvestmentInput.basisPoints("100.01") == nil)
    #expect(InvestmentInput.percentDraft(basisPoints: 1_250) == "12.5")
    #expect(InvestmentInput.percentDraft(basisPoints: 2_000) == "20")

    #expect(InvestmentInput.amountDraft(8_000_000_00) == "8,000,000")
    #expect(InvestmentInput.amountDraft(1_234_56) == "1,234.56")
    #expect(InvestmentInput.amountDraft(5) == "0.05")
    #expect(InvestmentInput.minor(InvestmentInput.amountDraft(1_234_56)) == 1_234_56)
  }

  @Test func aFieldDropsWhatIsNotAFigure() {
    #expect(InvestmentFigureField.shown("12.345", after: "12.34", kind: .money, decimalSeparator: ".") == "12.34")
    #expect(InvestmentFigureField.shown("1234", after: "123", kind: .money, decimalSeparator: ".") == "1,234")
    #expect(InvestmentFigureField.shown("0.123456", after: "0.12345", kind: .figure, decimalSeparator: ".") == "0.123456")
    #expect(InvestmentFigureField.shown("0.1234567", after: "0.123456", kind: .figure, decimalSeparator: ".") == "0.123456")
    #expect(InvestmentFigureField.shown("12.555", after: "12.55", kind: .percent, decimalSeparator: ".") == "12.55")
  }

  @Test func theCurrenciesLeadWithHomeAndTheDollar() {
    let (app, _) = maya()
    let all = InvestmentInput.currencies(app.store.state)
    #expect(Array(all.prefix(2)) == ["AED", "USD"])
    #expect(Set(all).count == all.count)
    #expect(InvestmentInput.currencies(app.store.state, keeping: "JPY").contains("JPY"))
  }

  // MARK: Adding and editing

  @Test func addingAListedShare() throws {
    let (app, _) = maya()
    let model = HoldingFormModel(app: app)
    model.start(.listed)
    #expect(model.title == "Listed share or fund")
    #expect(!model.isDirty)
    #expect(model.draft == nil)
    #expect(model.missing == "Give it a name")

    model.fields.name = "Aldar Properties"
    model.fields.symbol = "aldar"
    #expect(model.isDirty)
    model.choose(market: ListedMarket.nasdaq.code)
    #expect(model.fields.currency == "USD")
    model.choose(market: ListedMarket.adx.code)
    #expect(model.fields.currency == "AED")
    #expect(model.missing == "Enter how many shares you hold")
    model.fields.units = "350.5"
    #expect(model.missing == "Enter what you paid")
    model.fields.putIn = "2,804.00"
    #expect(model.missing == nil)
    model.fields.price = "8.37"
    #expect(model.worthLine == "350.5 shares are worth 2,933.69")

    let draft = try #require(model.draft)
    #expect(draft.unitsMicro == 350_500_000)
    #expect(draft.putInMinor == 2_804_00)
    #expect(draft.nowPriceMicro == 8_370_000)
    #expect(draft.nowValueMinor == nil)
    #expect(draft.boughtOn == MayaLedger.now.date)

    #expect(model.save())
    #expect(!model.save(), "a second tap adds it twice")
    #expect(app.toast?.title == "Added Aldar Properties")
    let added = try #require(app.store.state.investments.holdings.last)
    #expect(added.facts.symbol == "ALDAR")
    #expect(added.facts.market == "ADX")
    #expect(try position(app, added.id).worthMinor == 2_933_69)
  }

  @Test func aSafeAsksForNoShares() throws {
    let (app, _) = maya()
    let model = HoldingFormModel(app: app)
    model.start(.startup)
    #expect(model.fields.instrument == .safe)
    #expect(model.fields.currency == "USD")
    #expect(model.convertsLater)
    #expect(!model.asksUnits)
    #expect(model.dateLabel == "Signed on")

    model.fields.name = "Nujoom Labs"
    model.fields.putIn = "25,000"
    model.fields.cap = "5,000,000"
    model.fields.discount = "150"
    #expect(model.missing == "Enter a discount from 0 to 100%")
    model.fields.discount = "20"
    let draft = try #require(model.draft)
    #expect(draft.unitsMicro == nil)
    #expect(draft.putInMinor == 25_000_00)
    #expect(draft.facts.capMinor == 5_000_000_00)
    #expect(draft.facts.discountBP == 2_000)
    #expect(draft.nowPriceMicro == nil)
    #expect(draft.nowValueMinor == nil)

    // Shares already: the cap and the discount no longer apply, and the shares can be counted.
    model.fields.instrument = .shares
    #expect(!model.convertsLater)
    #expect(model.asksUnits)
    #expect(model.draft?.facts.capMinor == nil)
    #expect(model.draft?.facts.discountBP == nil)
  }

  @Test func whatWasTypedSurvivesAChangeOfKind() {
    let (app, _) = maya()
    let model = HoldingFormModel(app: app)
    model.start(.listed)
    model.fields.name = "Something"
    model.fields.putIn = "1,000"
    model.start(.other)
    #expect(model.fields.name == "Something")
    #expect(model.fields.putIn == "1,000")
    #expect(model.isDirty)
    #expect(model.fields.instrument == nil)
    #expect(model.draft?.facts.market == nil)
    // With no units, what it is worth now is the whole value.
    model.fields.worth = "1,250"
    #expect(model.draft?.nowValueMinor == 1_250_00)
    #expect(model.draft?.unitsMicro == nil)
  }

  @Test func editingChangesTheFactsOnly() throws {
    let (app, _) = maya()
    let model = try #require(HoldingFormModel(app: app, editing: MayaInvestments.qamar))
    #expect(model.isEditing)
    #expect(model.title == "Edit investment")
    #expect(model.fields.name == "Qamar Labs")
    #expect(model.fields.cap == "8,000,000")
    #expect(model.fields.discount == "20")
    #expect(!model.canSave, "nothing has changed yet")
    #expect(model.draft == nil)

    model.fields.name = ""
    #expect(model.missing == "Give it a name")
    #expect(!model.canSave)
    model.fields.name = "Qamar Labs FZ-LLC"
    model.fields.cap = "9,500,000"
    #expect(model.canSave)
    let before = try position(app, MayaInvestments.qamar)
    #expect(model.save())
    #expect(app.toast?.title == "Investment saved")
    let after = try position(app, MayaInvestments.qamar)
    #expect(after.facts.name == "Qamar Labs FZ-LLC")
    #expect(after.facts.capMinor == 9_500_000_00)
    #expect(after.costMinor == before.costMinor)
    #expect(after.worthMinor == before.worthMinor)

    #expect(HoldingFormModel(app: app, editing: Self.nvidia) == nil, "a synced holding is read-only")
    #expect(HoldingFormModel(app: app, editing: "no-such-holding") == nil)
  }

  // MARK: What happened to a holding

  @Test func updateValueStartsWhereTheHoldingStands() throws {
    let (app, _) = maya()
    let value = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .mark))
    #expect(value.title == "Update value")
    #expect(!value.byUnits)
    #expect(value.fields.amount == "10,000")
    #expect(!value.isDirty)
    // Saving it as it stands records a check.
    let check = try #require(value.draft)
    #expect(check.valueMinor == 10_000_00)
    #expect(check.priceMicro == nil)
    #expect(value.save())
    #expect(app.toast?.title == "Value updated")
    #expect(try position(app, MayaInvestments.qamar).lastChecked == MayaLedger.now.date)

    let price = try #require(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .mark))
    #expect(price.title == "Update price")
    #expect(price.byUnits)
    #expect(price.fields.price == "13.45")
    price.fields.price = ""
    #expect(price.missing == "Enter the price of one share")
    #expect(price.draft == nil)
    price.fields.price = "14.2"
    #expect(price.worthLine == "1,200 shares are worth 17,040.00")
    #expect(price.draft?.priceMicro == 14_200_000)
    #expect(price.draft?.valueMinor == nil)
    #expect(price.save())
    #expect(app.toast?.title == "Price updated")
    #expect(try position(app, MayaInvestments.emaar).worthMinor == 17_040_00)
  }

  @Test func sellingMoreThanIsHeldIsRefused() throws {
    let (app, _) = maya()
    let model = try #require(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .sell))
    #expect(model.title == "Sold some")
    #expect(model.unitsNote == "You hold 1,200 shares.")
    #expect(model.missing == "Enter how many shares you sold")
    model.fields.units = "1500"
    model.fields.amount = "2,900"
    #expect(model.missing == "You hold 1,200 shares, so enter that or fewer")
    #expect(model.draft == nil)
    model.fields.units = "200"
    #expect(model.perUnitLine == "AED 14.50 a share")
    // Under the figures: what the sale does to the price of what is left.
    #expect(model.tradeLine == "Sets the 1,000 shares left at AED 14.50")
    #expect(model.amountNote == model.tradeLine)
    let draft = try #require(model.draft)
    #expect(draft.kind == .sell)
    #expect(draft.unitsMicro == 200_000_000)
    #expect(draft.amountMinor == 2_900_00)
    #expect(model.save())
    #expect(app.toast?.title == "Sold some of Emaar Properties")
    let after = try position(app, MayaInvestments.emaar)
    #expect(after.unitsMicro == 1_000_000_000)
    #expect(after.costMinor == 10_200_00)
  }

  @Test func buyingMoreAddsUnitsAndCost() throws {
    let (app, _) = maya()
    let model = try #require(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .buy))
    #expect(model.title == "Bought more")
    // An earlier purchase can still be added, back to the first day an entry can carry.
    #expect(model.earliest == ProjectDates.date(LocalDate(1900, 1, 1)))
    #expect(model.missing == "Enter how many shares you bought")
    model.fields.units = "0.5"
    #expect(model.missing == "Enter what you paid")
    model.fields.amount = "6.80"
    #expect(model.perUnitLine == "AED 13.60 a share")
    #expect(model.tradeLine == "Sets all 1,200.5 shares at AED 13.60")
    // A day after today is refused in the store's words, though the picker never offers one.
    model.fields.date = ProjectDates.date(LocalDate(2026, 10, 11))
    #expect(model.missing == "Choose a date from 1 Jan 1900 to today")
    model.fields.date = ProjectDates.date(MayaLedger.now.date)
    #expect(model.save())
    #expect(app.toast?.title == "Added to Emaar Properties")
    let after = try position(app, MayaInvestments.emaar)
    #expect(after.unitsMicro == 1_200_500_000)
    #expect(after.costMinor == 12_246_80)

    // With no units, more money is all there is to add.
    let more = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .convert))
    #expect(more.earliest == ProjectDates.date(LocalDate(2025, 3, 14)))
  }

  @Test func aConversionNeedsShares() throws {
    let (app, _) = maya()
    let model = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .convert))
    // The sheet is named by the action that opened it (contract 11.5).
    #expect(model.title == "It converted")
    #expect(model.missing == "Enter how many shares you got")
    model.fields.units = "12500"
    #expect(model.missing == nil)
    #expect(model.draft?.priceMicro == nil)
    model.fields.price = "1.2"
    #expect(model.worthLine == "12,500 shares are worth USD 15,000.00")
    let draft = try #require(model.draft)
    #expect(draft.unitsMicro == 12_500_000_000)
    #expect(draft.priceMicro == 1_200_000)
    #expect(draft.amountMinor == nil)
    #expect(model.save())
    #expect(app.toast?.title == "Qamar Labs converted to shares")
    let after = try position(app, MayaInvestments.qamar)
    #expect(after.unitsMicro == 12_500_000_000)
    #expect(after.worthMinor == 15_000_00)
    // Shares now, so it can be bought and sold, and it cannot convert again.
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .convert) == nil)
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .sell) != nil)
  }

  @Test func aPayoutAndAWriteOffCloseTheHolding() throws {
    let (app, _) = maya()
    let payout = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .payout))
    #expect(payout.closingLine == "This closes Qamar Labs. It moves to Closed with what you made or lost.")
    #expect(payout.missing == "Enter what you got")
    payout.fields.amount = "18,000"
    #expect(payout.draft?.amountMinor == 18_000_00)
    #expect(payout.save())
    #expect(app.toast?.title == "Qamar Labs paid out")
    let closed = InvestmentsEngine.snapshot(app.store.state, now: app.store.now).closed
    #expect(closed.map(\.id) == [MayaInvestments.qamar])
    // Nothing more can be recorded on it once it has closed.
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .buy) == nil)
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .mark) == nil)

    let writeOff = try #require(HoldingEventModel(app: app, holding: MayaInvestments.lumen, kind: .writeoff))
    #expect(writeOff.saveTitle == "Write it off")
    #expect(writeOff.closingLine == "This closes Lumen Data at nothing. The USD 5,550.00 you put in counts as lost.")
    #expect(!writeOff.asksAmount && !writeOff.asksUnits && !writeOff.asksPrice)
    let draft = try #require(writeOff.draft)
    #expect(draft.kind == .writeoff)
    #expect(draft.amountMinor == nil && draft.unitsMicro == nil && draft.priceMicro == nil && draft.valueMinor == nil)
    #expect(writeOff.save())
    #expect(app.toast?.title == "Lumen Data written off")
  }

  @Test func whatCanBeRecordedFollowsTheHoldingsState() throws {
    let (app, _) = maya()
    // A holding that counts no units takes money in and out, and is never asked for units.
    let more = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .buy))
    #expect(more.title == "Put in more" && !more.asksUnits && !more.byUnits)
    #expect(more.amountLabel == "You put in" && more.dateLabel == "Put in on")
    more.fields.amount = "2,500"
    #expect(more.tradeLine == nil && more.missing == nil)
    #expect(more.draft?.unitsMicro == nil)
    #expect(more.save())
    let out = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .sell))
    #expect(out.title == "Took some out" && !out.asksUnits && out.amountLabel == "You got back")

    // Sold in full, a holding that counts units moves to Closed and can only be bought again, in units.
    let all = try #require(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .sell))
    all.fields.units = "1200"
    all.fields.amount = "18,000"
    #expect(all.tradeLine == "Sells all 1,200 shares. It moves to Closed.")
    #expect(all.save())
    for kind in [HoldingEventKind.sell, .mark, .convert, .payout, .writeoff] {
      #expect(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: kind) == nil, "\(kind)")
    }
    let sold = try #require(InvestmentsViewModel(app: app).snapshot.detail(MayaInvestments.emaar))
    #expect(sold.actions.map(\.title) == ["Bought again"])
    // It needs no word under its entries: buying again is right there.
    #expect(HoldingDetailView.footnote(sold) == nil)
    let again = try #require(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .buy))
    #expect(again.title == "Bought again" && again.asksUnits)
    again.fields.amount = "1,500"
    #expect(again.missing == "Enter how many shares you bought")
    again.fields.units = "100"
    #expect(again.tradeLine == "Sets all 100 shares at AED 15.00")
    #expect(again.save())
    #expect(try position(app, MayaInvestments.emaar).unitsMicro == 100_000_000)
    #expect(try position(app, MayaInvestments.emaar).isClosed == false)
  }

  @Test func theOnlyEntryOfAnOpenHoldingGoesWithTheHolding() throws {
    let (app, _) = empty()
    let draft = HoldingDraft(
      facts: HoldingFacts(name: "Cedar Orchards", kind: .other, currency: "AED"), boughtOn: LocalDate(2025, 6, 1),
      putInMinor: 4_000_00)
    #expect(app.perform(.addHolding(draft)))
    let id = try #require(InvestmentsViewModel(app: app).snapshot.groups.flatMap(\.rows).first?.id)
    let detail = try #require(InvestmentsViewModel(app: app).snapshot.detail(id))
    let only = try #require(detail.timeline.first)
    #expect(!only.canVoid)
    #expect(!app.perform(.voidHoldingEvent(only.id)))
    #expect(try position(app, id).isClosed == false)
    #expect(app.toast?.title == "Remove the holding instead")

    // Hidden amounts hide the figures in an entry's words, and in the question that removes one.
    let (other, _) = maya()
    let emaar = try #require(InvestmentsViewModel(app: other).snapshot.detail(MayaInvestments.emaar))
    let bought = try #require(emaar.timeline.first { $0.kind == .buy })
    #expect(bought.title.contains("1,200"))
    #expect(!bought.title(hidden: true).contains("1,200") && !bought.dateLine(hidden: true).contains("13"))
    let asked = HoldingDetailView.voidMessage(bought, name: emaar.name, hidden: true)
    #expect(asked.hasPrefix(bought.hiddenTitle + ", " + bought.hiddenDateLine + "."))
    #expect(!asked.contains("1,200"))
    #expect(HoldingDetailView.voidMessage(bought, name: emaar.name, hidden: false).hasPrefix(bought.title + ", "))
  }

  @Test func aListedShareCannotPayOutOrBeWrittenOff() {
    let (app, _) = maya()
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .payout) == nil)
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .writeoff) == nil)
    #expect(HoldingEventModel(app: app, holding: MayaInvestments.emaar, kind: .convert) == nil)
  }

  @Test func aSyncedHoldingOffersNothingToRecord() throws {
    let (app, _) = maya()
    for kind in HoldingEventKind.allCases {
      #expect(HoldingEventModel(app: app, holding: Self.nvidia, kind: kind) == nil)
    }
    let detail = try #require(InvestmentsViewModel(app: app).snapshot.detail(Self.nvidia))
    #expect(!detail.canEdit)
    #expect(detail.update == nil)
    #expect(detail.actions.isEmpty)
    #expect(HoldingDetailView.footnote(detail) == "Synced holdings are read-only. Change them at Interactive Brokers.")
    let own = try #require(InvestmentsViewModel(app: app).snapshot.detail(MayaInvestments.emaar))
    #expect(HoldingDetailView.footnote(own) == nil)
  }

  @Test func aLongNoteIsRefused() throws {
    let (app, _) = maya()
    let model = try #require(HoldingEventModel(app: app, holding: MayaInvestments.qamar, kind: .mark))
    model.fields.note = String(repeating: "a", count: InvestmentsEdit.maxNoteBytes + 1)
    #expect(model.missing == "Make the note shorter")
    #expect(model.draft == nil)
    #expect(!model.save())
  }

  // MARK: The broker

  @Test func connectingABroker() async {
    let (app, broker) = empty()
    let model = ConnectBrokerModel(app: app)
    #expect(model.asksForValues)
    #expect(!model.hasConnection)
    #expect(model.status == nil)
    #expect(!model.canConnect)

    model.queryID = "0"
    model.token = "made-up-token"
    #expect(model.canConnect)
    #expect(await !model.connect())
    #expect(model.failure == .queryInvalid)
    #expect(model.token == "made-up-token", "the token was fine, so it stays")

    model.queryID = "123456"
    model.token = "expired"
    #expect(await !model.connect())
    #expect(model.failure == .tokenExpired)
    #expect(model.token.isEmpty, "a refused token is dropped")
    #expect(model.shownFailure?.message() == "That token has expired. Make a new one in Client Portal and paste it here.")
    #expect(!broker.sync.isConnected)
    #expect(app.store.state.investments.liveStatements.isEmpty)

    model.token = "  made-up-token\n"
    #expect(await model.connect())
    #expect(broker.connects == 3)
    #expect(model.token.isEmpty && model.queryID.isEmpty, "nothing typed outlives a connection")
    #expect(model.failure == nil)
    #expect(app.toast?.title == "Interactive Brokers connected")
    #expect(model.status == .connected)
    #expect(model.statusLine == "Connected")
    #expect(!model.asksForValues)
    #expect(model.canRefresh)
    #expect(model.holdingsLine == "3 holdings")
    #expect(model.pricesAsOf == "9 Oct 2026")
    #expect(InvestmentsViewModel(app: app).snapshot.total.worth == .aed(75_917_50))
  }

  @Test func aFailedRefreshKeepsTheHoldings() async {
    let (app, broker) = maya()
    let model = ConnectBrokerModel(app: app)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    model.clock = { now }
    broker.now = { now }
    #expect(model.status == .connected)

    broker.nextRefresh = .noAnswer
    await model.refresh()
    #expect(model.status == .failed)
    #expect(model.statusLine == "Couldn't sync")
    #expect(model.shownFailure == .noAnswer)
    #expect(model.connection != nil)
    #expect(model.canRefresh, "it can be tried again")
    #expect(!model.asksForValues)

    broker.nextRefresh = .tokenExpired
    await model.refresh()
    #expect(model.statusLine == "Needs a new connection")
    #expect(model.asksForValues, "a stop code asks for the two values again")
    #expect(!model.canRefresh)
    #expect(model.connection != nil, "a failure never clears data")

    model.queryID = "123456"
    model.token = "made-up-token"
    #expect(await model.connect())
    #expect(model.status == .connected)
    #expect(model.lastSynced == "just now")
  }

  @Test func removingTheBrokerTakesItsHoldings() async {
    let (app, broker) = maya()
    let model = ConnectBrokerModel(app: app)
    #expect(model.removeTitle == "Remove Interactive Brokers?")
    model.token = "typed-and-abandoned"
    #expect(await model.remove())
    #expect(app.toast?.title == "Removed Interactive Brokers")
    #expect(model.connection == nil)
    #expect(!model.hasConnection)
    #expect(model.token.isEmpty)
    #expect(!broker.sync.isConnected)
    #expect(app.store.state.investments.liveStatements.isEmpty)
    // Her own holdings are untouched.
    #expect(InvestmentsViewModel(app: app).snapshot.total.worth == .aed(113_487_50))
    #expect(await !model.remove(), "there is nothing left to remove")
  }

  @Test func holdingsSyncedElsewhereCanStillBeRemovedHere() async {
    let (app, broker) = maya()
    // The statement is in the ledger, and this iPhone keeps no token for it.
    broker.forgetToken()
    let model = ConnectBrokerModel(app: app)
    #expect(model.status == .elsewhere)
    #expect(model.asksForValues)
    #expect(model.hasConnection)
    #expect(!model.canRefresh)
    #expect(await model.remove())
    #expect(model.connection == nil)
  }

  @Test func withNoBrokerNothingCanConnect() async {
    let app = AppModel(store: InMemoryLedger(state: Scenario.maya.state, now: MayaLedger.now))
    let model = ConnectBrokerModel(app: app)
    model.queryID = "123456"
    model.token = "made-up-token"
    #expect(!model.canConnect)
    #expect(await !model.connect())
    #expect(await !model.remove())
    #expect(model.token == "made-up-token")
    model.clear()
    #expect(model.token.isEmpty && model.queryID.isEmpty)
  }

  @Test func aQueryIDKeepsItsDigits() {
    #expect(ConnectBrokerModel.queryID("12a3 4-5") == "12345")
    #expect(ConnectBrokerModel.queryID("\u{0661}\u{0662}\u{0663}") == "123")
    #expect(ConnectBrokerModel.queryID(String(repeating: "9", count: 40)).count == 24)
  }

  @Test func everyBrokerFailureSaysWhatToDo() {
    for failure in BrokerFailure.allCases {
      let message = failure.message()
      #expect(!message.isEmpty)
      #expect(message.hasSuffix("."))
      #expect(message.filter { $0 == "." }.count <= 2, "\(message) runs past two sentences")
      let note = failure.note(lastSynced: "3 days ago")
      if failure.stops {
        #expect(note.filter { $0 == "." }.count == 1, "\(note) is more than one sentence")
        #expect(!note.contains("Last synced"))
      } else {
        #expect(note.hasSuffix(" Last synced 3 days ago."))
      }
      #expect(!failure.note(lastSynced: nil).contains("Last synced"))
    }
    #expect(BrokerFailure.allCases.filter(\.stops) == [.tokenExpired, .tokenInvalid, .queryInvalid, .ipRestricted, .refused])
    // A report that lacks a field says which, and where to tick it.
    let missing = BrokerFailure.unreadable(missing: BrokerReportField(name: "Ending Cash", section: "Cash Report"))
    #expect(missing.message() == "The report has no Ending Cash. Add it to Cash Report in your Flex Query.")
    #expect(missing.note(lastSynced: "2 h ago").contains("report has no Ending Cash."))
    #expect(missing.note(lastSynced: "2 h ago").hasSuffix(" Last synced 2 h ago."))
  }

  @Test func theConnectSheetSaysWhereTheTokenGoes() async {
    let (app, broker) = maya()
    let model = ConnectBrokerModel(app: app)
    // With a token here, removing deletes it from this iPhone, and the token itself is the user's to cancel.
    #expect(model.removeMessage
      == "Its holdings leave Investments on all your devices and its token is deleted from this iPhone. To cancel the token itself, delete it in Client Portal.")
    broker.forgetToken()
    #expect(model.status == .elsewhere)
    #expect(model.removeMessage
      == "Its holdings leave Investments on all your devices. The iPhone that fetched them deletes its token the next time Hasala opens there.")
    // The steps, in the broker's own words.
    #expect(ConnectBrokerSheet.steps.map(\.title) == ["Make an Activity Flex Query", "Switch on the Flex Web Service", "Paste both below"])
    #expect(ConnectBrokerSheet.steps[0].detail
      == "Client Portal \u{203A} Performance & Reports \u{203A} Flex Queries. Add Open Positions and Cash Report with every field, and Account Information with its currency only. Keep XML, Last Business Day and the date format.")
    #expect(ConnectBrokerSheet.steps[1].detail == "On the same page. Pick the longest expiry, then copy the token.")
    #expect(ConnectBrokerSheet.steps[2].detail == "Hasala checks them straight away.")
  }

  @Test func aConnectionThatHoldsNothingKeepsThePageAndItsNote() async throws {
    let (app, broker) = empty()
    let model = ConnectBrokerModel(app: app)
    model.queryID = "123456"
    model.token = "made-up-token"
    #expect(await model.connect())
    // The statement's holdings are sold at the broker: the connection stays, and so does the page.
    var statement = try #require(app.store.state.investments.liveStatements.first)
    statement.id = "stmt-empty"
    statement.asOf = LocalDate(2026, 10, 10)
    statement.positions = []
    statement.cash = []
    #expect(app.perform(.importBrokerStatement(statement)))
    let page = InvestmentsViewModel(app: app)
    #expect(!page.snapshot.isEmpty && page.snapshot.groups.isEmpty)
    #expect(page.snapshot.total.word.rendered(hidden: false) == "Nothing held now")
    broker.script(failure: .noAnswer, lastSynced: nil)
    #expect(page.note?.text == "Interactive Brokers did not answer.")
  }

  // MARK: Routes and the rest of the app

  @Test func theHomeWidgetOpensThePage() {
    let (app, _) = maya()
    let home = HomeViewModel(app: app)
    #expect(home.openWidget("investments") == .investments)
    #expect(home.widgetOpens("investments"))
    #expect(app.homeCanvas.contains { $0.entry.kind == .investments }, "Maya holds investments, so Home shows them")
    let none = AppModel(store: InMemoryLedger())
    #expect(!none.homeCanvas.contains { $0.entry.kind == .investments })
  }

  @Test func theProfileRowCountsWhatIsHeld() {
    let (app, _) = maya()
    #expect(ProfileViewModel(app: app).investmentsLine.rendered(hidden: false) == "8 holdings and cash · worth 189,405")
    #expect(ProfileViewModel(app: app).investmentsLine.rendered(hidden: true) != "8 holdings and cash · worth 189,405")
    #expect(ProfileViewModel(app: AppModel(store: InMemoryLedger())).investmentsLine.rendered(hidden: false) == "None yet")
  }

  @Test func sheetsOpenOverTheProfileSheetWhenThePageIsInIt() {
    let (app, _) = maya()
    app.router.presentInvestments(.addInvestment, inProfileSheet: true)
    #expect(app.router.overProfile == .addInvestment)
    #expect(app.router.sheet == nil)
    app.router.overProfile = nil
    app.router.presentInvestments(.connectBroker, inProfileSheet: false)
    #expect(app.router.sheet == .connectBroker)

    app.router.openHolding(MayaInvestments.qamar, inProfileSheet: false)
    #expect(app.router.home == [.holding(MayaInvestments.qamar)])
    app.router.openHolding(MayaInvestments.qamar, inProfileSheet: true)
    #expect(app.router.profile == [.holding(MayaInvestments.qamar)])
  }

  @Test func everySheetRouteHasItsOwnID() {
    let routes: [SheetRoute] = [
      .addInvestment, .connectBroker, .editHolding("h-1"), .updateHoldingValue("h-1"), .holdingEvent("h-1", .buy),
      .holdingEvent("h-1", .sell), .holdingEvent("h-2", .buy),
    ]
    #expect(Set(routes.map(\.id)).count == routes.count)
  }

  @Test func theDebugScreensOpenWhereTheySay() throws {
    for id in ["investments", "investments.holding", "investments.add", "investments.connect"] {
      #expect(ScreenLaunch.from([ScreenLaunch.argument, id])?.scenario == "maya", "\(id) is not registered")
    }
    let add = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.add"]))
    #expect(add.app.router.home == [.investments])
    #expect(add.app.brokers?.sync.isConnected == false, "the add sheet opens with no broker connected")
    #expect(add.app.store.state.investments.liveStatements.isEmpty)

    let holding = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.holding"]))
    #expect(holding.app.router.home == [.investments, .holding(Self.nvidia)])
    #expect(holding.app.brokers?.sync.isConnected == true)

    let failed = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.syncFailed"]))
    #expect(InvestmentsViewModel(app: failed.app).note?.action == .retry)
    let down = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.down"]))
    #expect(InvestmentsViewModel(app: down.app).snapshot.total.tone == .down)
    let noRate = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.noRate"]))
    #expect(InvestmentsViewModel(app: noRate.app).snapshot.mark?.leftOutCount == 1)
    let closed = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.closed"]))
    #expect(InvestmentsViewModel(app: closed.app).snapshot.closed.count == 1)
    let one = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.one"]))
    #expect(InvestmentsViewModel(app: one.app).snapshot.count == 1)
    // One holding splits into one part every way, so "Where it is" has nothing to say.
    #expect(!InvestmentsViewModel(app: one.app).showsSplit)
    #expect(InvestmentsViewModel(app: down.app).showsSplit)
    let none = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.empty"]))
    #expect(InvestmentsViewModel(app: none.app).snapshot.isEmpty)

    let nothingHeld = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.nothingHeld"]))
    let soldOut = InvestmentsViewModel(app: nothingHeld.app).snapshot
    #expect(soldOut.total.word.rendered(hidden: false) == "Nothing held now")
    #expect(soldOut.closed.count == 1)
    let owed = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.owed"]))
    #expect(InvestmentsViewModel(app: owed.app).snapshot.splitCaption.rendered(hidden: false).hasSuffix("after 367.25 owed"))
    let sold = try #require(MockGraph.fromLaunchArguments([ScreenLaunch.argument, "investments.holding.sold"]))
    #expect(sold.app.router.home == [.investments, .holding(MayaInvestments.emaar)])
    #expect(InvestmentsViewModel(app: sold.app).snapshot.detail(MayaInvestments.emaar)?.position.closedAs == .sold)
  }
}
