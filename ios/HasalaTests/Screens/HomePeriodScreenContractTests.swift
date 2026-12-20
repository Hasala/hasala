import HasalaModels
import Testing

@testable import Hasala

/// The period pill: one period for the whole app, picked on Home, Activity or Review, that scopes
/// every tab's figures and lists.
@MainActor
@Suite("Home · the period pill scopes the app", .serialized)
struct HomePeriodScreenContractTests {
  /// Opens the picker from a pill, picks with the given taps, and shows the result.
  private func pick(_ app: HostedApp, from pill: String = "home.period", _ taps: [String]) async {
    #expect(await app.tap(pill, opening: "period.sheet"))
    for id in taps { #expect(await app.tap(id)) }
    #expect(await app.tap("period.show"))
    #expect(await app.waitGone("period.sheet"))
  }

  /// The picker starts on this month, refuses future months, and a range or a preset rescopes the hero.
  @Test func thePillPicksAMonthOrARangeAndScopesHome() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.wait(label: "home.hero.left", "AED 11,115.62"))
    #expect(!app.exists("home.backToThisMonth"))

    #expect(await app.tap("home.period", opening: "period.sheet"))
    #expect(app.element("period.preset.thisMonth")?.isSelected == true)
    #expect(app.label("period.hint") == "Tap a month, or two for a range.")
    #expect(app.element("period.month.2026-11")?.enabled == false, "a future month is offered")
    #expect(app.element("period.nextYear")?.enabled == false)
    #expect(await app.tap("period.month.2026-08"))
    #expect(await app.tap("period.month.2026-10"))
    #expect(app.element("period.preset.last3Months")?.isSelected == true)
    #expect(app.label("period.hint") == "Aug to Oct. Tap a month to start again.")
    #expect(app.label("period.show") == "Show Aug – Oct 2026")
    #expect(await app.tap("period.show"))

    #expect(await app.wait(label: "home.hero.left", "AED 48,811.32"))
    #expect(app.label("home.period") == "Period, Aug – Oct 2026")
    #expect(app.exists("home.hero.months") && app.exists("home.aboutNow.nextBill"))
    #expect(!app.exists("widget.budgetPace"), "a range shows the month's budget pace")

    await pick(app, ["period.preset.lastMonth"])
    #expect(await app.wait(label: "home.hero.left", "AED 18,412.60"))
    #expect(app.saysExactly("September"))
    #expect(app.exists("widget.budgetPace"))

    #expect(await app.tap("home.backToThisMonth"))
    #expect(await app.wait(label: "home.hero.left", "AED 11,115.62"))
    #expect(app.saysExactly("Your widgets"))
  }

  /// A past month names the project spending it leaves out (the line's tap is HasalaUITests':
  /// HomePeriodTests.testNotCountedAtLargeTextSizes).
  @Test func notCountedNamesTheProject() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.wait(label: "home.hero.left", "AED 11,115.62"))
    #expect(!app.exists("home.hero.notCounted"))
    await pick(app, ["period.preset.lastMonth"])
    let line = try #require(await app.wait("home.hero.notCounted"))
    #expect(line.label == "Not counted: 4,860 dirhams on Japan trip" && line.isButton)
  }

  /// A past month leaves the bell's count on the whole queue, the bell leaves review to Review,
  /// and Review deals only that month.
  @Test func aPastMonthKeepsTheBellOnTheWholeQueueAndReviewOnTheMonth() async throws {
    let app = try HostedApp(scenario: "mayaRange")
    defer { app.close() }
    await pick(app, ["period.preset.lastMonth"])
    #expect(await app.wait(label: "home.period", "Period, September 2026"))
    #expect(app.label("header.notifications") == "Notifications, 3 need a look")
    #expect(await app.tap("header.notifications", opening: "bell.row.bill.axa"))
    #expect(!app.exists("bell.row.review"))
    #expect(await app.tap("bell.close"))
    #expect(await app.waitGone("bell.sheet"))

    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 1"))
    #expect(app.label("review.period") == "Period, September 2026")
    #expect(app.label("review.merchant")?.contains("Steam") == true)
    #expect(app.label("header.notifications") == "Notifications")
  }

  /// All time drops the budget from Home and carries to Activity and Review; Back to this month undoes it.
  @Test func allTimeShowsEveryMonthWithoutABudget() async throws {
    let app = try HostedApp(scenario: "mayaRange")
    defer { app.close() }
    #expect(await app.wait(value: "home.hero.left", containing: "planned"))

    #expect(await app.tap("home.period", opening: "period.sheet"))
    #expect(app.element("period.preset.allTime")?.isSelected == false)
    #expect(await app.tap("period.preset.allTime"))
    #expect(await app.until { app.element("period.preset.allTime")?.isSelected == true })
    #expect(app.element("period.preset.thisMonth")?.isSelected == false)
    let hint = app.label("period.hint") ?? ""
    #expect(hint.hasPrefix("Since ") && hint.hasSuffix(". Tap a month to start again."), "\(hint)")
    #expect(app.label("period.show") == "Show all time")
    #expect(await app.tap("period.show"))

    #expect(await app.wait(label: "home.period", "Period, All time"))
    #expect(await app.wait(value: "home.hero.left", containing: "spent, all time"))
    #expect(app.value("home.hero.left")?.contains("planned") == false)
    #expect(!app.exists("home.hero.months") && !app.exists("widget.budgetPace"))
    #expect(app.exists("home.backToThisMonth"))
    #expect(app.says("Since "))

    await app.show(.activity)
    #expect(await app.wait(label: "activity.period", "Period, All time"))
    #expect(app.label("activity.count")?.hasSuffix(" · All time") == true, "\(app.label("activity.count") ?? "")")
    await app.show(.review)
    #expect(await app.wait(label: "review.period", "Period, All time"))
    #expect(await app.wait(label: "review.position", "1 of 9"))
    #expect(await app.tap("review.period", opening: "period.sheet"))
    #expect(app.element("period.preset.allTime")?.isSelected == true)
    #expect(await app.tap("period.close"))
    #expect(await app.waitGone("period.sheet"))

    await app.show(.home)
    #expect(await app.tap("home.backToThisMonth"))
    #expect(await app.wait(label: "home.period", "Period, October 2026"))
    #expect(await app.wait(value: "home.hero.left", containing: "planned"))
  }

  /// Home's range scopes Activity and Review; Activity's Back to this month resets every tab.
  @Test func homesRangeScopesActivityAndReview() async throws {
    let app = try HostedApp(scenario: "mayaRange")
    defer { app.close() }
    await pick(app, ["period.month.2026-08", "period.month.2026-10"])
    #expect(await app.wait(label: "home.period", "Period, Aug – Oct 2026"))

    await app.show(.activity)
    #expect(await app.wait(label: "activity.period", "Period, Aug – Oct 2026"))
    #expect(app.exists("activity.backToThisMonth"))
    #expect(app.label("activity.chip.toReview")?.contains("9") == true, "\(app.label("activity.chip.toReview") ?? "")")
    // The range's rows: an August one is in it (the list is lazy, so ask the model, not the screen).
    let shown = ActivityViewModel(app: app.app).snapshot.days.flatMap(\.rows).map(\.id)
    #expect(shown.contains("h-bounce-8"), "August is not in Aug – Oct")

    await app.show(.review)
    #expect(await app.wait(label: "review.period", "Period, Aug – Oct 2026"))
    #expect(await app.wait(label: "review.position", "1 of 9"))

    await app.show(.activity)
    #expect(await app.tap("activity.backToThisMonth"))
    #expect(await app.wait(label: "activity.period", "Period, October 2026"))
    #expect(await app.wait(label: "activity.count", "26 transactions this month"))
    await app.show(.home)
    #expect(await app.wait(label: "home.period", "Period, October 2026"))
    await app.show(.review)
    #expect(await app.wait(label: "review.period", "Period, October 2026"))
    #expect(await app.wait(label: "review.position", "1 of 6"))
  }

  /// Review's pill is the app's period: a month with nothing waiting says where the rest are and
  /// offers to widen to them.
  @Test func reviewsPillIsTheAppsPeriod() async throws {
    let app = try HostedApp(scenario: "mayaRange")
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.period", "Period, October 2026"))
    #expect(await app.wait(label: "review.position", "1 of 6"))

    await pick(app, from: "review.period", ["period.preset.lastMonth"])
    #expect(await app.wait(label: "review.period", "Period, September 2026"))
    #expect(await app.wait(label: "review.position", "1 of 1"))
    #expect(await app.wait(label: "review.merchant", containing: "Steam"))

    await pick(app, from: "review.period", ["period.month.2026-08", "period.month.2026-10"])
    #expect(await app.wait(label: "review.period", "Period, Aug – Oct 2026"))
    #expect(await app.wait(label: "review.position", "1 of 9"))
    await app.show(.activity)
    #expect(await app.wait(label: "activity.period", "Period, Aug – Oct 2026"))

    await app.show(.review)
    await pick(app, from: "review.period", ["period.month.2026-07"])
    #expect(await app.wait(label: "review.period", "Period, July 2026"))
    #expect(await app.wait(label: "review.done", "All caught up"))
    #expect(app.label("review.done.tally") == "Nothing to sort in July 2026.")
    #expect(app.label("review.done.elsewhere") == "9 more in later months")
    #expect(!app.exists("review.position"))
    #expect(app.label("review.showElsewhere") == "Show Jul – Oct 2026")
    #expect(await app.tap("review.showElsewhere"))
    #expect(await app.wait(label: "review.period", "Period, Jul – Oct 2026"))
    #expect(await app.wait(label: "review.position", "1 of 9"))
    await app.show(.home)
    #expect(await app.wait(label: "home.period", "Period, Jul – Oct 2026"))
  }
}
