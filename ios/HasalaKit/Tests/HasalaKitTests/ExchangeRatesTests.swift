import HasalaMocks
import HasalaModels
import Testing

@Suite("Exchange rates")
struct ExchangeRatesTests {
  let october = MayaLedger.october

  static func row(_ id: TxnID, _ minor: Int64, _ ccy: String, home: Int64? = nil, archived: Bool = false) -> Txn {
    Txn(id: id, merchant: "Shop", amount: Money(minor: minor, currency: ccy), homeMinor: .some(home),
        postedAt: LocalDateTime(2026, 10, 10, 12, 0), accountID: "dib", categoryID: "dining", archived: archived)
  }

  @Test func parseRefusesWhatIsNotARate() {
    for bad in ["", ".", "0", "0.0000001", "-1", "1.2.3", "abc", "1e3", "٣.٦", "99999999"] {
      #expect(ExchangeRates.parse(bad) == nil, "\(bad)")
    }
  }

  @Test func pegsFollowTheDirhamsUSDollarPeg() {
    #expect(ExchangeRates.pegs["USD"] == 3_672_500)
    #expect(ExchangeRates.pegs["SAR"] == 979_333)
    #expect(ExchangeRates.pegs["QAR"] == 1_008_929)
    #expect(ExchangeRates.pegs["OMR"] == 9_551_365)
    #expect(ExchangeRates.pegs["BHD"] == 9_767_287)
    #expect(ExchangeRates.pegs["AED"] == nil)
  }

  @Test func pageListsRatesAndCurrenciesNotCounted() {
    var s = MayaLedger.state
    s.txns += [
      Self.row("eur-1", 10_00, "EUR"), Self.row("eur-2", 20_00, "EUR"), Self.row("sar-1", 50_00, "SAR"),
      Self.row("gbp-old", 5_00, "GBP", archived: true), Self.row("usd-1", 25_00, "USD", home: 91_81),
    ]
    let page = ExchangeRates.page(s)
    #expect(page.rates.map(\.currency) == ["USD"])
    #expect(page.rates.first?.isPeg == true)
    #expect(page.missing.map(\.currency) == ["EUR", "SAR"])
    #expect(page.missing.map(\.notCounted) == [2, 1])
    #expect(page.missing.last?.peg == 979_333)
  }

  @Test func aRemovedRateShowsUnderNotCounted() {
    var s = MayaLedger.state
    s.unsetRate("USD")
    let page = ExchangeRates.page(s)
    #expect(page.rates.isEmpty)
    #expect(page.missing.map(\.currency) == ["USD"])
  }

  @MainActor @Test func theMockAppliesRateEdits() throws {
    var state = MayaLedger.state
    state.txns.append(Self.row("eur-1", 10_00, "EUR"))
    let store = InMemoryLedger(state: state)
    #expect(try store.apply(.setRate(currency: "EUR", rateMicro: 4_000_000)) == nil)
    #expect(store.state.txn("eur-1")?.homeMinor == 40_00)
    #expect(throws: ActionError.invalidAmount) { try store.apply(.setRate(currency: "AED", rateMicro: 1_000_000)) }
    #expect(throws: ActionError.invalidAmount) { try store.apply(.setRate(currency: "EUR", rateMicro: 0)) }
    try store.apply(.unsetRate(currency: "EUR"))
    #expect(store.state.rates.first { $0.currency == "EUR" }?.rateMicro == nil)
  }
}

@Suite("Exchange rates · a rate that reads backwards")
struct RateDirectionTests {
  @Test func theExampleShowsWhatTheRateMeans() {
    #expect(ExchangeRates.fieldLabel("USD") == "1 USD in AED")
    #expect(ExchangeRates.exampleLine("USD", rateMicro: 3_672_500) == "100 USD counts as 367.25 AED")
    #expect(ExchangeRates.exampleLine("USD", rateMicro: 270_000) == "100 USD counts as 27 AED")
  }

  @Test func aRateFarFromThePegWarnsWithoutBlocking() {
    #expect(ExchangeRates.pegWarning("USD", rateMicro: 270_000) == "That's far from the usual 3.6725. Check it's AED for 1 USD.")
    #expect(ExchangeRates.pegWarning("USD", rateMicro: 3_700_000) == nil)
    #expect(ExchangeRates.pegWarning("EUR", rateMicro: 270_000) == nil)
    #expect(ExchangeRates.parse("0.27") == 270_000)
  }

  @Test func theUSDNoteIsNotCircular() {
    #expect(ExchangeRates.note("USD") == "The dirham is pegged to the US dollar, so the peg is a close estimate.")
  }
}
