import HasalaModels
import Testing

@testable import Hasala

/// Home's header, the bell and amount hiding, as the screen offers them to accessibility.
@MainActor
@Suite("Shell · header, bell and hidden amounts", .serialized)
struct ShellScreenContractTests {
  @Test func homeShowsTheMonthAndTheBellCountsWhatNeedsALook() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.wait(label: "home.hero.left", "AED 11,115.62"))
    #expect(app.saysExactly("Your widgets"))
    #expect(!app.saysExactly("Needs you"))
    #expect(app.label("header.notifications") == "Notifications, 3 need a look")
    #expect(app.exists("widget.budgetPace"))
  }

  @Test func theBellListsWhatNeedsALookAndOpeningItMarksItRead() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.tap("header.notifications", opening: "bell.sheet"))
    #expect(app.saysExactly("Needs a look") && app.saysExactly("Earlier"))
    #expect(!app.exists("bell.row.review"))
    #expect(!app.exists("bell.markAllRead"))
    for id in ["bill.axa", "found.apple-bill", "price.du"] { #expect(app.exists("bell.row.\(id)"), "bell.row.\(id)") }
    #expect(await app.tap("bell.close"))
    #expect(await app.waitGone("bell.sheet"))
    #expect(await app.wait(label: "header.notifications", "Notifications"))
  }

  @Test func aBellRowOpensItsBillOnHome() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.activity)
    #expect(await app.tap("header.notifications", opening: "bell.row.bill.axa"))
    #expect(await app.tap("bell.row.bill.axa", opening: "bills.detail.axa"))
    #expect(app.router.tab == .home && app.router.sheet == nil)
  }

  @Test func hidingAmountsHidesTheHeroAndSaysSo() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.wait(label: "home.hero.left", "AED 11,115.62"))
    #expect(await app.tap("header.hideAmounts"))
    #expect(await app.wait(label: "home.hero.left", "Amount hidden"))
    #expect(app.toast != nil)
    #expect(!app.says("11,115.62"))
    #expect(await app.tap("header.hideAmounts"))
    #expect(await app.wait(label: "home.hero.left", "AED 11,115.62"))
  }

  @Test func theHiddenScenarioStartsHiddenAndTheButtonNamesTheAction() async throws {
    let app = try HostedApp(scenario: "mayaHidden")
    defer { app.close() }
    #expect(await app.wait(label: "home.hero.left", "Amount hidden"))
    let button = try #require(app.element("header.hideAmounts"))
    #expect(button.label == "Show amounts")
    #expect(!button.isSelected, "the label names the action; no selected trait")
  }
}
