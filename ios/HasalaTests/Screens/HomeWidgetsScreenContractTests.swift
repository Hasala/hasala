import HasalaModels
import Testing

@testable import Hasala

/// Editing Home's widgets: each widget names its remove control, removing one takes it off Home,
/// and the gallery marks what is already on Home. Adding from the gallery
/// and reordering stay in HasalaUITests (HomeWidgetsEditTests): the gallery's cells and the drag
/// need a real touch.
@MainActor
@Suite("Home · editing widgets", .serialized)
struct HomeWidgetsScreenContractTests {
  @Test func editModeNamesItsControlsAndTheGalleryMarksWhatIsOnHome() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.tap("home.editWidgets", opening: "home.doneWidgets"))
    #expect(app.label("widget.budgetPace.remove") == "Remove Budget pace")
    #expect(app.label("home.addWidget") == "Add widget")

    #expect(await app.tap("widget.netWorth.remove"))
    #expect(await app.waitGone("widget.netWorth"), "Net worth is still on Home")

    #expect(await app.tap("home.addWidget", opening: "gallery.sheet"))
    #expect(app.value("gallery.budgetPace") == "On Home")
    #expect(app.value("gallery.netWorth").map { !$0.isEmpty && $0 != "On Home" } == true, "a removed widget is not offered back")
    #expect(app.value("gallery.toReview") != "On Home")
  }

  /// Done leaves edit mode with the edits kept.
  @Test func doneKeepsTheEdits() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.tap("home.editWidgets", opening: "widget.netWorth.remove"))
    #expect(await app.tap("widget.netWorth.remove"))
    #expect(await app.waitGone("widget.netWorth"))
    #expect(await app.tap("home.doneWidgets", opening: "home.editWidgets"))
    #expect(!app.exists("widget.budgetPace.remove") && !app.exists("widget.netWorth"))
    #expect(app.exists("widget.budgetPace"))
  }
}
