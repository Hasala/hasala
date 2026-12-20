#if HASALA_MOCKS
  import Foundation
  import HasalaMocks
  import HasalaModels

  extension ScreenLaunch {
    private static let investmentsPage: [HomeRoute] = [.investments]
    private static let nvidia: HoldingID = "\(MayaInvestments.connection):NVDA.NASDAQ"
    private static let brokerCash: HoldingID = "\(MayaInvestments.connection):cash:AED"

    static let investmentsScreens: [Screen] = [
      // The page.
      Screen("investments", scenario: "maya", prepare: shell(.home, home: investmentsPage)),
      Screen("investments.empty", scenario: "mayaCaughtUp", prepare: shell(.home, home: investmentsPage)),
      Screen("investments.one", scenario: "mayaCaughtUp", prepare: { graph in
        invest(graph, [.addHolding(oneHolding)])
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.hidden", scenario: "maya", prepare: { graph in
        graph.app.toggleAmountsHidden()
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.down", scenario: "maya", prepare: { graph in
        invest(graph, downRound)
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.noRate", scenario: "maya", prepare: { graph in
        invest(graph, [.addHolding(noRateHolding)])
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.longNames", scenario: "maya", prepare: { graph in
        invest(graph, [.addHolding(longNameHolding)])
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.closed", scenario: "maya", prepare: { graph in
        invest(graph, [payout])
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.syncFailed", scenario: "maya", prepare: { graph in
        broker(graph)?.script(failure: .noAnswer, lastSynced: daysAgo(3))
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.tokenExpired", scenario: "maya", prepare: { graph in
        broker(graph)?.script(failure: .tokenExpired, lastSynced: daysAgo(3))
        shell(.home, home: investmentsPage)(graph)
      }),
      Screen("investments.profile", scenario: "maya", prepare: profile([.investments])),
      // Everything sold: the page keeps what closed and says nothing is held now.
      Screen("investments.nothingHeld", scenario: "mayaCaughtUp", prepare: { graph in
        invest(graph, [.addHolding(oneHolding)])
        if let added = graph.app.store.state.investments.holdings.last(where: { $0.facts.name == oneHolding.facts.name }) {
          invest(graph, [.addHoldingEvent(added.id, sellAll)])
        }
        shell(.home, home: investmentsPage)(graph)
      }),
      // The broker's cash is below zero: the row, the group and the split caption say what is owed.
      Screen("investments.owed", scenario: "maya", prepare: { graph in
        invest(graph, [.importBrokerStatement(owedStatement)])
        shell(.home, home: investmentsPage)(graph)
      }),

      // One holding.
      Screen("investments.holding", scenario: "maya", prepare: holding(nvidia)),
      Screen("investments.holding.safe", scenario: "maya", prepare: holding(MayaInvestments.qamar)),
      Screen("investments.holding.manual", scenario: "maya", prepare: holding(MayaInvestments.emaar)),
      Screen("investments.holding.down", scenario: "maya", prepare: holding(MayaInvestments.salik)),
      Screen("investments.holding.sold", scenario: "maya", prepare: { graph in
        invest(graph, [.addHoldingEvent(MayaInvestments.emaar, sellAll)])
        holding(MayaInvestments.emaar)(graph)
      }),
      Screen("investments.holding.private", scenario: "maya", prepare: holding(MayaInvestments.lumen)),
      Screen("investments.holding.cash", scenario: "maya", prepare: holding(brokerCash)),
      Screen("investments.holding.closed", scenario: "maya", prepare: { graph in
        invest(graph, [payout])
        holding(MayaInvestments.lumen)(graph)
      }),
      Screen("investments.holding.noRate", scenario: "maya", prepare: { graph in
        invest(graph, [.addHolding(noRateHolding)])
        let added = graph.app.store.state.investments.holdings.last { $0.facts.name == noRateHolding.facts.name }
        holding(added?.id ?? MayaInvestments.lumen)(graph)
      }),
      Screen("investments.holding.hidden", scenario: "maya", prepare: { graph in
        graph.app.toggleAmountsHidden()
        holding(nvidia)(graph)
      }),

      // Adding and editing.
      Screen("investments.add", scenario: "maya", prepare: { graph in
        broker(graph)?.reset()
        shell(.home, home: investmentsPage, sheet: .addInvestment)(graph)
      }),
      Screen("investments.add.connected", scenario: "maya",
             prepare: shell(.home, home: investmentsPage, sheet: .addInvestment)),
      Screen("investments.edit", scenario: "maya", prepare: holding(MayaInvestments.qamar, sheet: .editHolding(MayaInvestments.qamar))),

      // What happened to a holding.
      Screen("investments.update", scenario: "maya",
             prepare: holding(MayaInvestments.qamar, sheet: .updateHoldingValue(MayaInvestments.qamar))),
      Screen("investments.update.price", scenario: "maya",
             prepare: holding(MayaInvestments.emaar, sheet: .updateHoldingValue(MayaInvestments.emaar))),
      Screen("investments.event.buy", scenario: "maya",
             prepare: holding(MayaInvestments.emaar, sheet: .holdingEvent(MayaInvestments.emaar, .buy))),
      Screen("investments.event.sell", scenario: "maya",
             prepare: holding(MayaInvestments.emaar, sheet: .holdingEvent(MayaInvestments.emaar, .sell))),
      Screen("investments.event.convert", scenario: "maya",
             prepare: holding(MayaInvestments.qamar, sheet: .holdingEvent(MayaInvestments.qamar, .convert))),
      Screen("investments.event.payout", scenario: "maya",
             prepare: holding(MayaInvestments.qamar, sheet: .holdingEvent(MayaInvestments.qamar, .payout))),
      Screen("investments.event.writeoff", scenario: "maya",
             prepare: holding(MayaInvestments.qamar, sheet: .holdingEvent(MayaInvestments.qamar, .writeoff))),

      // The broker.
      Screen("investments.connect", scenario: "maya", prepare: { graph in
        broker(graph)?.reset()
        shell(.home, home: investmentsPage, sheet: .connectBroker)(graph)
      }),
      Screen("investments.connect.connected", scenario: "maya",
             prepare: shell(.home, home: investmentsPage, sheet: .connectBroker)),
      Screen("investments.connect.failed", scenario: "maya", prepare: { graph in
        broker(graph)?.script(failure: .noAnswer, lastSynced: daysAgo(3))
        shell(.home, home: investmentsPage, sheet: .connectBroker)(graph)
      }),
      Screen("investments.connect.expired", scenario: "maya", prepare: { graph in
        broker(graph)?.script(failure: .tokenExpired, lastSynced: daysAgo(3))
        shell(.home, home: investmentsPage, sheet: .connectBroker)(graph)
      }),
    ]

    // MARK: Parts

    private static func holding(_ id: HoldingID, sheet: SheetRoute? = nil) -> @MainActor (MockGraph) -> Void {
      shell(.home, home: investmentsPage + [.holding(id)], sheet: sheet)
    }

    @MainActor private static func broker(_ graph: MockGraph) -> MockBrokerConnector? {
      graph.app.brokers as? MockBrokerConnector
    }

    @MainActor private static func invest(_ graph: MockGraph, _ edits: [LedgerEdit]) {
      for edit in edits { _ = try? graph.app.store.apply(edit) }
    }

    private static func daysAgo(_ days: Int) -> Date {
      Date().addingTimeInterval(TimeInterval(-days * 86_400))
    }

    // MARK: Made-up holdings

    private static let today = MayaLedger.now.date

    private static let oneHolding = HoldingDraft(
      facts: HoldingFacts(
        name: "Emaar Properties", kind: .listed, currency: "AED", symbol: "EMAAR", market: "DFM", instrument: .shares),
      boughtOn: LocalDate(2025, 2, 3), putInMinor: 12_240_00, unitsMicro: 1_200_000_000, nowPriceMicro: 13_450_000)

    /// The euro has no rate in Maya's ledger, so this is shown and left out of the totals.
    private static let noRateHolding = HoldingDraft(
      facts: HoldingFacts(name: "Flat share in Lisbon", kind: .other, currency: "EUR", place: "Family"),
      boughtOn: LocalDate(2024, 5, 6), putInMinor: 25_000_00, nowValueMinor: 27_500_00)

    private static let longNameHolding = HoldingDraft(
      facts: HoldingFacts(
        name: "A one-fifth share of the family building on Al Wasl Road, Dubai", kind: .other, currency: "AED",
        place: "Held jointly with four cousins through the family office"),
      boughtOn: LocalDate(2023, 11, 20), putInMinor: 1_250_000_00, nowValueMinor: 1_612_500_00)

    /// A round that marks the startup down and a lower price for the private company: the total turns down.
    private static let downRound: [LedgerEdit] = [
      .addHoldingEvent(MayaInvestments.qamar, HoldingEventDraft(on: today, kind: .mark, valueMinor: 2_500_00)),
      .addHoldingEvent(MayaInvestments.lumen, HoldingEventDraft(on: today, kind: .mark, priceMicro: 40_000_000)),
    ]

    private static let payout: LedgerEdit =
      .addHoldingEvent(MayaInvestments.lumen, HoldingEventDraft(on: today, kind: .payout, amountMinor: 13_550_00))

    /// Sells all 1,200 of the Emaar shares at AED 14.00.
    private static let sellAll = HoldingEventDraft(
      on: today, kind: .sell, unitsMicro: 1_200_000_000, amountMinor: 16_800_00)

    /// Maya's statement a day later, with the cash in dollars and below zero: USD 100.00 owed.
    private static var owedStatement: BrokerStatement {
      var statement = MayaInvestments.statement
      statement.id = "stmt-ibkr-1-owed"
      statement.asOf = LocalDate(2026, 10, 10)
      statement.cash = [BrokerCash(currency: "USD", amountMinor: -100_00)]
      return statement
    }
  }
#endif
