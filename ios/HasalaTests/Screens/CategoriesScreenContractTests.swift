import HasalaModels
import Testing

@testable import Hasala

/// Profile › Categories: the list, renaming, archiving and restoring, and hiding a built-in. The
/// editor's own rules (Counts as, names, goals) are in CategoryEditorModelTests; choosing Counts
/// as goes through a menu, which only XCUITest can open, so a category is added through the store.
@MainActor
@Suite("Categories · add, rename, archive, restore and hide", .serialized)
struct CategoriesScreenContractTests {
  func open(sourceLocation: SourceLocation = #_sourceLocation) async throws -> HostedApp {
    let app = try HostedApp(scenario: nil, screen: "profile.categories")
    #expect(await app.wait("categories.capLine") != nil, "Categories did not open", sourceLocation: sourceLocation)
    return app
  }

  /// The cap line counts custom categories; a rename, an archive and a restore each show in the list.
  @Test func aCustomCategoryIsRenamedArchivedAndRestored() async throws {
    let app = try await open()
    defer { app.close() }
    #expect(app.label("categories.capLine") == "1 of 20 custom categories")
    #expect(app.label("category.emergency-fund")?.contains("Counts as Savings") == true)

    #expect(app.app.perform(.addCategory(CategoryDraft(name: "Coffee", glyph: .dining, parent: "dining"))))
    #expect(await app.wait(label: "categories.capLine", "2 of 20 custom categories"))
    let row = try #require(app.elements(prefix: "category.").first { $0.label.contains("Coffee") })
    #expect(row.label.contains("Counts as Wants"), "\(row.label)")

    #expect(await app.tap(row.id, opening: "categoryEditor.name"))
    #expect(app.element("categoryEditor.parent")?.value == "Wants", "Counts as shows the category's bucket")
    #expect(await app.type("categoryEditor.name", "Coffee shops", replacing: true))
    #expect(await app.tap("categoryEditor.save"))
    #expect(await app.until { app.toast == "Category saved" }, "\(app.toast ?? "no toast")")
    #expect(await app.until { app.label(row.id)?.contains("Coffee shops") == true })

    #expect(await app.tap(row.id, opening: "categoryEditor.archive"))
    #expect(await app.tap("categoryEditor.archive"))
    #expect(await app.waitForAlert())
    #expect(app.alertButtons.contains("Archive and move to\u{2026}"), "\(app.alertButtons)")
    #expect(await app.answerAlert("Archive"))
    #expect(await app.until { app.toast == "Coffee shops archived" }, "\(app.toast ?? "no toast")")
    #expect(await app.wait(label: "categories.capLine", "1 of 20 custom categories"))

    #expect(await app.tap("categories.archived"))
    #expect(await app.until { app.element(row.id)?.value == "Restore" }, "the archived row offers no Restore")
    #expect(await app.tap(row.id))
    #expect(await app.until { app.toast == "Coffee shops restored" }, "\(app.toast ?? "no toast")")
    #expect(await app.wait(label: "categories.capLine", "2 of 20 custom categories"))
  }

  /// A goal keeps its category from being archived, and says why.
  @Test func aGoalKeepsItsCategory() async throws {
    let app = try await open()
    defer { app.close() }
    #expect(await app.tap("category.emergency-fund", opening: "categoryEditor.archive"))
    #expect(await app.tap("categoryEditor.archive"))
    #expect(await app.wait(label: "categoryEditor.refusal", "A goal uses this category. Finish or change the goal first."))
    #expect(app.alert == nil, "a refused archive still asks")
  }

  /// A built-in has no Counts as; hiding it asks, then the list marks it Hidden.
  @Test func aBuiltInHides() async throws {
    let app = try await open()
    defer { app.close() }
    #expect(await app.tap("category.dining", opening: "categoryEditor.hide"))
    #expect(!app.exists("categoryEditor.parent"), "a built-in has no Counts as")
    #expect(app.label("categoryEditor.hide")?.contains("Hide category") == true)
    #expect(await app.tap("categoryEditor.hide"))
    #expect(await app.answerAlert("Hide"))
    #expect(await app.until { app.toast == "Dining hidden" }, "\(app.toast ?? "no toast")")
    app.router.profile.removeAll { $0 == .categoryEditor("dining") }
    #expect(await app.until { app.element("category.dining")?.value == "Hidden" }, "\(app.element("category.dining").map(\.description) ?? "")")
  }
}
