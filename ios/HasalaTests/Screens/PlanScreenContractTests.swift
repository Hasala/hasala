import HasalaModels
import Testing

@testable import Hasala

/// The plan: ready to assign, each category's page, moving money and changing a budget, and a
/// project's card. What the moves do to the numbers is PlanSpec's; here, that the screens show it.
@MainActor
@Suite("Plan · the screens", .serialized)
struct PlanScreenContractTests {
  /// A category over pace offers to cover the pace from ready to assign or the categories with most
  /// to spare, and the move lands back on the plan.
  @Test func movingMoneyCoversACategoryOverPace() async throws {
    let app = try HostedApp(scenario: nil, screen: "plan")
    defer { app.close() }
    #expect(await app.wait(label: "plan.readyToAssign", "AED 1,000.00"))
    let row = app.label("plan.row.groceries") ?? ""
    #expect(row.hasPrefix("Groceries, AED 1,387.60 left. 812 dirhams 40 fils of 2,200 dirhams, Over pace"), "\(row)")
    #expect(await app.tap("plan.row.groceries", opening: "category.hero"))
    #expect(app.label("category.hero")?.contains("AED 1,387.60 left of 2,200 dirhams this month. Over pace, on course for 2,518 dirhams") == true,
            "\(app.label("category.hero") ?? "")")

    #expect(await app.tap("category.moveMoney", opening: "move.save"))
    #expect(app.label("move.save") == "Move AED 318.00")
    #expect(app.label("move.to") == "To, Groceries, On course for 2,518 dirhams of 2,200 dirhams")
    #expect(app.value("move.amount") == "318.00", "the amount is not what covers the pace")
    #expect(app.exists("move.preview"))
    // Ready to assign first, then the categories with the most to spare; the rest behind Show all.
    #expect(app.elements(prefix: "move.from.").map(\.id) == ["move.from.rta", "move.from.travel", "move.from.shopping", "move.from.dining"])
    #expect(app.label("move.showAll") == "Show all 7")
    #expect(app.element("move.from.rta")?.isSelected == true)
    #expect(await app.tap("move.save"))
    #expect(await app.waitGone("move.save"))
    #expect(app.toast?.hasPrefix("Moved to Groceries") == true, "\(app.toast ?? "no toast")")
    app.router.profile.removeLast()
    #expect(await app.wait(label: "plan.readyToAssign", "AED 682.00"))
  }

  /// The budget sheet steps by 200 (back by 100), says what ready to assign becomes, even below
  /// zero, and saves.
  @Test func changingABudgetSaysWhatItCosts() async throws {
    let app = try HostedApp(scenario: nil, screen: "plan")
    defer { app.close() }
    #expect(await app.wait("plan.readyToAssign") != nil)
    #expect(await app.tap("plan.row.dining", opening: "category.changeBudget"))
    #expect(await app.tap("category.changeBudget", opening: "budget.amount"))
    #expect(app.value("budget.amount") == "1,600")
    #expect(await app.tap(label: "Add 200"))
    #expect(await app.wait(label: "budget.save", "Set to AED 1,800"))
    #expect(app.label("budget.consequence") == "Ready to assign becomes 800 dirhams")
    for _ in 0..<5 { #expect(await app.tap(label: "Add 200")) }
    #expect(await app.wait(label: "budget.consequence", "Ready to assign becomes \u{2212}200 dirhams"))
    for _ in 0..<10 { #expect(await app.tap(label: "Less")) }
    #expect(await app.wait(label: "budget.save", "Set to AED 1,800"))
    #expect(await app.tap("budget.save"))
    #expect(await app.waitGone("budget.amount"))
    #expect(app.toast == "Dining budget changed", "\(app.toast ?? "no toast")")
    #expect(await app.wait(label: "category.hero", containing: "AED 1,157.25 left of 1,800 dirhams this month"))
  }

  /// A category page shows its day-by-day chart in words, its rules (made only by Always use it)
  /// and its payments, each opening its own page.
  @Test func diningOpensItsPaymentsAndRules() async throws {
    let app = try HostedApp(scenario: nil, screen: "plan.dining")
    defer { app.close() }
    let chart = try #require(await app.wait("plan.chart"))
    #expect(chart.label == "Day by day, 1–10 Oct")
    #expect(chart.value == "Largest day Wed 7 Oct, Zuma, AED 412.00. Daily budget AED 51.61.")
    #expect(app.label("plan.rule.r-talabat")?.contains("Merchant contains") == true)
    #expect(!app.exists("plan.addRule") && !app.saysExactly("Add a rule"), "a rule comes only from Always use it")
    #expect(await app.tap("plan.rule.r-talabat", opening: "rule.r-talabat"))
    app.router.profile.removeLast()
    #expect(await app.tap("plan.txn.talabat", opening: "txn.merchant"))
    #expect(await app.tap("txn.close"))
  }

  /// Assigning ready-to-assign waits for a destination, then never offers it as a source.
  @Test func assignChoosesWhereTheMoneyGoes() async throws {
    let app = try HostedApp(scenario: nil, screen: "plan.assign")
    defer { app.close() }
    #expect(await app.wait("move.to") != nil)
    #expect(app.element("move.save")?.enabled == false)
    #expect(await app.tap("move.to", opening: "destination.shopping"))
    #expect(await app.tap("destination.shopping"))
    #expect(await app.wait(label: "move.to", containing: "Shopping"))
    #expect(!app.exists("move.from.shopping"))
    #expect(app.element("move.save")?.enabled == true)
    #expect(app.label("move.save") == "Assign AED 1,000.00")
  }

  /// Hidden amounts reach every figure on a category page, its chart's words and its budget sheet.
  @Test func hiddenAmountsReachEveryPlanFigure() async throws {
    let app = try HostedApp(scenario: "mayaHidden", screen: "plan.dining")
    defer { app.close() }
    let hero = try #require(await app.wait("category.hero"))
    #expect(hero.label.hasPrefix("Dining, Amount hidden left of Amount hidden this month. On track"), "\(hero.label)")
    #expect(!hero.label.contains("dirhams"))
    #expect(!hero.label.contains("957"))
    #expect(app.value("plan.chart") == "Largest day Wed 7 Oct, Zuma, Amount hidden. Daily budget Amount hidden.")
    #expect(await app.tap("category.changeBudget", opening: "budget.amount"))
    #expect(app.saysExactly("Cover the pace, Amount hidden"))
    #expect(app.value("budget.amount") == "1,600")
  }

  /// A project's card on the plan reads its dates and what is left, and opens the project.
  @Test func japanTripFromItsCard() async throws {
    let app = try HostedApp(scenario: nil, screen: "plan")
    defer { app.close() }
    #expect(await app.wait(label: "plan.project.japan",
      "Japan trip, 14–28 Dec, 65 days to go. AED 7,140.00 left of 12,000 dirhams. Not counted in your monthly plan."))
    #expect(await app.tap("plan.project.japan", opening: "project.hero"))
    #expect(app.label("project.hero") == "Japan trip, AED 7,140.00 left of 12,000 dirhams. 14–28 Dec, 65 days to go.")
    #expect(app.exists("project.countInPlan"))
    #expect(await app.wait("project.txn.jr-pass") != nil)
  }

  /// Profile's Plan row is the way into the plan; Projects has its own tab, so no Projects row.
  @Test func profileOffersPlanNotProjects() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.tap("header.profile", opening: "profile.plan"))
    #expect(app.label("profile.plan")?.contains("Plan") == true)
    #expect(!app.exists("profile.projects"))
    #expect(await app.tap("profile.plan", opening: "plan.readyToAssign"))
    #expect(await app.tap("plan.assign", opening: "move.to"))
  }
}
