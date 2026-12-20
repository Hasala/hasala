import HasalaModels
import Testing

@testable import Hasala

/// Insights: the month so far or a closed month, each figure readable by VoiceOver, and every
/// bucket and category opening its drill-down.
@MainActor
@Suite("Insights · the screen", .serialized)
struct InsightsScreenContractTests {
  /// This month reads as spent so far; a closed month as what was kept; a legend row and a
  /// category row each open their drill-down with that total.
  @Test func fromHomeToSeptemberAndItsDrillDown() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.tap("home.insights", opening: "insights.screen"))
    #expect(await app.wait(label: "insights.status", "Day 10 of 31"))
    #expect(app.label("insights.figure") == "Spent so far")
    #expect(app.value("insights.figure") == "AED 11,115.62")
    #expect(app.router.tab == .home, "Insights is not under Home")
    #expect(app.exists("insights.share"))

    #expect(await app.tap("insights.period", opening: "period.show"))
    #expect(await app.tap("period.month.2026-09"))
    #expect(await app.wait(label: "period.show", "Show September 2026"))
    #expect(await app.tap("period.show"))
    #expect(await app.wait(label: "insights.status", "Closed month"))
    #expect(await app.wait(value: "insights.figure", containing: "plus AED 6,587.40"))
    #expect(app.value("insights.kept") == "26 percent of income")
    #expect(app.label("insights.legend.wants") == "Wants, AED 5,832.10, down 17 percent from August")

    #expect(await app.tap("insights.legend.wants", opening: "drill.sheet"))
    #expect(await app.wait(value: "drill.total", containing: "AED 5,832.10"))
    #expect(await app.tap("drill.category.dining", opening: "drill.line"))
    #expect(await app.wait(value: "drill.total", containing: "AED 1,486.20"))
    // A category row opens its drill-down straight away.
    app.close()
    let again = try HostedApp()
    defer { again.close() }
    #expect(await again.tap("home.insights", opening: "insights.screen"))
    #expect(await again.tap("insights.row.category.rent", opening: "drill.sheet"))
    #expect(await again.wait(value: "drill.total", containing: "AED 7,500.00"))
    #expect(await again.tap("drill.close"))
    #expect(await again.waitGone("drill.sheet"))

    let chart = try #require(await again.wait("insights.flow.chart"))
    #expect(chart.label.hasPrefix("Money in vs out"))
    #expect(chart.value.hasPrefix("Out averaged"), "\(chart.value)")
    #expect(await again.tap("insights.flow.toggle", opening: "insights.flow.table"))
  }

  /// The first days of a month have nothing to compare and say so, instead of empty charts; with no
  /// income yet there is no Kept figure.
  @Test func firstDaysShowNothingToCompare() async throws {
    let app = try HostedApp(scenario: nil, screen: "home.insights.firstDays")
    defer { app.close() }
    #expect(await app.wait(label: "insights.status", "Day 3 of 31"))
    #expect(app.value("insights.figure") == "AED 486.75")
    #expect(!app.exists("insights.kept"), "with no income yet there is nothing kept to show")
    #expect(!app.exists("insights.legend.savings"))
    #expect(app.label("insights.legend.needs") == "Needs, AED 412.50")
    #expect(app.label("insights.changes.empty")?.hasPrefix("Nothing to compare yet") == true)
    #expect(app.exists("insights.flow.empty"))
  }
}
