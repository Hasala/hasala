import CoreGraphics
import HasalaMocks
import HasalaModels
import Testing

@testable import Hasala

@MainActor
@Suite("Plan models")
struct PlanModelTests {
  /// Which sources are offered, in what order and with how much, is `PlanMoneySpec`'s; this
  /// pins the shortfall and the words each kind of source uses.
  @Test func moveMoneyOffersTheShortfallInWords() throws {
    let app = AppModel(store: InMemoryLedger())
    let sheet = BudgetSheetViewModel(app: app, category: "groceries")
    #expect(sheet.shortfall == .aed(318_00))
    let sources = sheet.sources(to: "groceries")
    let ready = try #require(sources.first)
    #expect(ready.name == "Ready to assign" && ready.glyph == .wallet && ready.hue == .mint)
    #expect(ready.detail.rendered(hidden: false) == "1,000.00 not in a budget yet")
    let travel = try #require(sources.first { $0.id == "travel" })
    #expect(travel.glyph == .travel && travel.hue == .lilac)
    #expect(travel.detail.rendered(hidden: false) == "2,500.00 left · nothing spent yet")
    #expect(travel.detail.rendered(hidden: true) == "••• left · nothing spent yet")
    #expect(sources.first { $0.id == "shopping" }?.detail.rendered(hidden: false) == "1,168.20 left")
  }

  @Test func assignAndMoveMoneyShareTheirWordsWithTheButton() {
    let app = AppModel(store: InMemoryLedger())
    let assign = BudgetSheetViewModel(app: app, category: nil)
    let assigns = MoveMoneySheet.assigns(row: assign.row, readyToAssign: assign.plan.readyToAssign)
    #expect(assigns)
    #expect(MoveMoneySheet.title(assigns: assigns) == "Assign")
    #expect(MoveMoneySheet.commitLabel(amount: 1_000_00, assigns: assigns) == "Assign AED 1,000.00")
    #expect(MoveMoneySheet.footnote(assigns: assigns, month: "October")
      == "Stays in the budget from October on. You can undo this right after.")
    #expect(!MoveMoneySheet.assigns(row: nil, readyToAssign: .aed(0)))
    #expect(MoveMoneySheet.title(assigns: false) == "Move money")
    #expect(MoveMoneySheet.commitLabel(amount: nil, assigns: true) == "Enter an amount")

    let move = BudgetSheetViewModel(app: app, category: "groceries")
    let moves = MoveMoneySheet.assigns(row: move.row, readyToAssign: move.plan.readyToAssign)
    #expect(!moves)
    #expect(MoveMoneySheet.title(assigns: moves) == "Move money")
    #expect(MoveMoneySheet.commitLabel(amount: 318_00, assigns: moves) == "Move AED 318.00")
    #expect(MoveMoneySheet.footnote(assigns: moves, month: "October") == "You can undo this right after.")
  }

  @Test func keepingTheEndedMovesSetsThisMonthsBudgets() {
    var state = MayaLedger.state
    state.plan.expiredMoves = ["dining": .aed(100_00), "travel": .aed(-100_00)]
    let app = AppModel(store: InMemoryLedger(state: state))
    let model = PlanViewModel(app: app)
    #expect(model.snapshot.expiredMovesLine == "1 move from September has ended")
    let before = model.snapshot.row("dining")?.budget.minor ?? 0
    let travel = model.snapshot.row("travel")?.budget
    model.keepExpiredMoves()
    #expect(model.snapshot.row("dining")?.budget.minor == before + 100_00)
    #expect(model.snapshot.row("travel")?.budget == travel)
    #expect(model.snapshot.expiredMovesLine == nil)
    model.keepExpiredMoves()
    #expect(model.snapshot.row("dining")?.budget.minor == before + 100_00)
  }

  @Test func theLiveStoreStopsOfferingAMoveOnceThisMonthsBudgetIsSet() throws {
    var s = MayaLedger.state
    let month = MayaLedger.now.date.yearMonth
    s.plan.expiredMoves = ["dining": .aed(100_00), "groceries": .aed(50_00)]
    _ = try LiveLedgerStore.patch(.setBudget("groceries", month.next, .aed(10_00)), &s, now: MayaLedger.now)
    #expect(s.plan.expiredMoves["groceries"] == .aed(50_00))
    _ = try LiveLedgerStore.patch(.setBudget("dining", month, .aed(2_000_00)), &s, now: MayaLedger.now)
    #expect(s.plan.expiredMoves == ["groceries": .aed(50_00)])
  }

  @Test func moveMoneyAsksBeforeDiscardingOnlyAfterAChange() {
    func dirty(_ destination: CategoryID? = "groceries", _ draft: String = "318.00",
               _ source: CategoryID?? = nil) -> Bool {
      MoveMoneySheet.isDirty(destination: destination, openedDestination: "groceries", draft: draft,
                             openedDraft: "318.00", source: source, openedSource: nil)
    }
    #expect(!dirty())
    #expect(!dirty("groceries", "318"))
    #expect(!dirty("groceries", "318.00", .some(nil)))
    #expect(dirty("dining"))
    #expect(dirty("groceries", "300.00"))
    #expect(dirty("groceries", ""))
    #expect(dirty("groceries", "318.00", .some("travel")))
  }

  @Test func changeBudgetAsksBeforeDiscardingOnlyAfterAChange() {
    #expect(!BudgetEditSheet.isDirty(draft: "1,800", openedDraft: "1,800", source: nil, openedSource: nil))
    #expect(!BudgetEditSheet.isDirty(draft: "1800", openedDraft: "1,800", source: nil, openedSource: nil))
    #expect(BudgetEditSheet.isDirty(draft: "2,000", openedDraft: "1,800", source: nil, openedSource: nil))
    #expect(BudgetEditSheet.isDirty(draft: "", openedDraft: "1,800", source: nil, openedSource: nil))
    #expect(BudgetEditSheet.isDirty(draft: "1,800", openedDraft: "1,800", source: "travel", openedSource: nil))
  }

  @Test func aSourceWithoutEnoughIsRefusedOnTheSheet() {
    let app = AppModel(store: InMemoryLedger())
    let sheet = BudgetSheetViewModel(app: app, category: "groceries")
    #expect(sheet.refusal(moving: .aed(318_00), from: nil) == nil)
    #expect(sheet.refusal(moving: .aed(1_000_01), from: nil) == "Ready to assign doesn't have that much")
    #expect(sheet.refusal(moving: .aed(2_500_00), from: "travel") == nil)
    #expect(sheet.refusal(moving: .aed(2_500_01), from: "travel") == "Travel doesn't have that much left")
    #expect(app.toast == nil)
  }

  @Test func aSourceNoLongerOfferedIsRefusedInWordsTheSheetsAlreadyUse() {
    let app = AppModel(store: InMemoryLedger())
    let sheet = BudgetSheetViewModel(app: app, category: "groceries")
    #expect(sheet.refusal(noLongerOffered: "travel") == "Travel doesn't have that much left")
    #expect(sheet.refusal(noLongerOffered: "no-such-category") == "This category is gone")
    #expect(app.toast == nil)
  }

  @Test func aPickThatIsNowTheDestinationLeavesNothingChosen() {
    let app = AppModel(store: InMemoryLedger())
    let assign = BudgetSheetViewModel(app: app, category: nil)
    let picked: CategoryID?? = .some("shopping")
    #expect(PlanEngine.moveSource(picked: picked, offered: assign.sources(to: nil))?.id == "shopping")
    #expect(PlanEngine.moveSource(picked: picked, offered: assign.sources(to: "shopping")) == nil)
  }

  @Test func lastMonthIsWhatTheCategorySpent() {
    let app = AppModel(store: InMemoryLedger())
    let groceries = BudgetSheetViewModel(app: app, category: "groceries")
    #expect(groceries.lastMonth?.name == "September")
    #expect(groceries.lastMonth?.spent == .aed(689_80))
    #expect(BudgetSheetViewModel(app: app, category: "dining").lastMonth == nil)
  }

  @Test func planOpensItsScreens() {
    let app = AppModel(store: InMemoryLedger())
    let plan = PlanViewModel(app: app)
    plan.open("dining")
    plan.open(project: "japan")
    #expect(app.router.plan == [.category("dining"), .project("japan")])
    plan.moveMoney(to: nil)
    #expect(app.router.sheet == .moveMoney(to: nil))
  }

  @Test func inTheProfilePlanPushesAndPresentsOverTheSheet() {
    let app = AppModel(store: InMemoryLedger())
    app.router.open(.profile, profile: [.plan])
    let plan = PlanViewModel(app: app)
    plan.open("dining")
    plan.open(project: "japan")
    #expect(app.router.profile == [.plan, .category("dining"), .project("japan")])
    plan.editBudget("dining")
    #expect(app.router.sheet == .profile && app.router.overProfile == .budget("dining"))
    let sheet = BudgetSheetViewModel(app: app, category: "dining")
    sheet.close()
    #expect(app.router.overProfile == nil && app.router.sheet == .profile)
    let category = CategoryDetailViewModel(app: app, category: "dining")
    category.moveMoneyIn()
    #expect(app.router.overProfile == .moveMoney(to: "dining"))
    app.router.overProfile = nil
    category.openRules()
    #expect(app.router.profile.last == .rules)
  }

  @Test func diningOpensWhatItNames() {
    let app = AppModel(store: InMemoryLedger())
    let dining = CategoryDetailViewModel(app: app, category: "dining")
    #expect(dining.detail?.left == .aed(957_25))
    #expect(dining.detail?.transactions.count == 5)
    dining.changeBudget()
    #expect(app.router.sheet == .budget("dining"))
    app.router.sheet = nil
    app.router.sheetDismissed()
    dining.moveMoneyIn()
    #expect(app.router.sheet == .moveMoney(to: "dining"))
    app.router.sheet = nil
    app.router.sheetDismissed()
    dining.open("zuma")
    #expect(app.router.sheet == .transaction("zuma"))
    app.router.sheet = nil
    app.router.sheetDismissed()
    dining.openRules()
    #expect(app.router.sheet == .profile)
    #expect(app.router.profile == [.rules])
  }

  @Test func detailsFollowTheLedger() {
    let app = AppModel(store: InMemoryLedger())
    let dining = CategoryDetailViewModel(app: app, category: "dining")
    #expect(dining.detail?.left == .aed(957_25))
    #expect(app.perform(.setBudget("dining", YearMonth(2026, 10), .aed(2_500_00))))
    #expect(dining.detail?.left == .aed(1_857_25))
    #expect(dining.detail?.verdict == .onTrack)

    let japan = ProjectDetailViewModel(app: app, project: "japan")
    #expect(japan.detail?.left == .aed(7_140_00))
    #expect(ProjectDetailViewModel(app: app, project: "gone").detail == nil)
    #expect(CategoryDetailViewModel(app: app, category: "gone").detail == nil)
  }

}
