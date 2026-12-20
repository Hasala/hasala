import HasalaModels
import Testing

@testable import Hasala

/// Archived transactions: the Archived chip lists every month's (not the period's), Profile counts
/// them and opens that list, and the last one restored leaves the list empty and Profile's row gone.
/// The swipe that archives is HasalaUITests' (ActivitySwipeUITests); here the archive goes through
/// the same ledger edit.
@MainActor
@Suite("Activity · archived transactions", .serialized)
struct ActivityArchivedScreenContractTests {
  @Test func archivedListsEveryMonthAndProfileOpensIt() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.activity)
    #expect(await app.wait("txn.carrefour") != nil)
    #expect(app.app.perform(.archive("carrefour", true)))
    #expect(await app.waitGone("txn.carrefour"))

    // A past month still counts the archived row from October.
    await app.show(.home)
    #expect(await app.tap("home.period", opening: "period.sheet"))
    #expect(await app.tap("period.preset.lastMonth"))
    #expect(await app.tap("period.show"))
    #expect(await app.wait(label: "home.period", "Period, September 2026"))
    await app.show(.activity)
    #expect(await app.wait(label: "activity.chip.archived", containing: "1"))
    #expect(await app.tap("activity.chip.archived", opening: "txn.carrefour"))
    #expect(app.label("activity.count") == "1 archived · all time")
    #expect(!app.exists("activity.period") && !app.exists("activity.backToThisMonth"), "Archived is scoped to a period")

    #expect(await app.tap("activity.chip.all"))
    #expect(await app.wait(label: "activity.period", "Period, September 2026"))
    #expect(await app.waitGone("txn.carrefour"))

    #expect(await app.tap("header.profile", opening: "profile.archived"))
    let entry = app.label("profile.archived") ?? ""
    #expect(entry.contains("Archived transactions") && entry.contains("1 kept out of your plan"), "\(entry)")
    #expect(await app.tap("profile.archived"))
    #expect(await app.waitGone("profile.name"))
    #expect(app.router.tab == .activity)
    #expect(await app.until { app.element("activity.chip.archived")?.isSelected == true })
    #expect(await app.wait("txn.carrefour") != nil)
    #expect(app.label("activity.count") == "1 archived · all time")

    #expect(app.app.perform(.archive("carrefour", false)))
    #expect(await app.waitGone("txn.carrefour"))
    #expect(await app.wait("activity.empty") != nil)
    #expect(await app.wait(label: "activity.count", "0 archived · all time"))

    #expect(await app.tap("header.profile", opening: "profile.name"))
    #expect(!app.exists("profile.archived"))
  }
}
