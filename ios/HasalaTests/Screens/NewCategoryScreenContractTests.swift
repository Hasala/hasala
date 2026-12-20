import HasalaModels
import Testing

@testable import Hasala

/// The pick sheet's New category row: a category made from a card sorts the card into it, a name
/// already taken is refused with nothing written, and buckets without categories of your own
/// (Transfer, money in) don't offer it.
@MainActor
@Suite("Review · New category from the pick sheet", .serialized)
struct NewCategoryScreenContractTests {
  static let alNoor = "bl-alnoor-t-2"

  private func deck(at id: String = alNoor) async throws -> HostedApp {
    let app = try HostedApp(scenario: "mayaBacklog", arguments: ["-HasalaReviewStart", id])
    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 30"), "the deck did not open at \(id)")
    return app
  }

  private func categories(_ app: HostedApp) async -> String? {
    app.router.open(.profile, profile: [.categories])
    return await app.wait("categories.capLine", 8)?.label
  }

  /// The form names its bucket, its icon follows the name, and saving sorts the card into the new
  /// category, which then counts as that bucket.
  @Test func aNewCategorySortsTheCardIntoIt() async throws {
    let app = try await deck()
    defer { app.close() }
    #expect(app.label("review.merchant")?.hasPrefix("Al Noor Trading") == true)
    #expect(await app.tap("review.pill.need", opening: "pick.close"))
    #expect(app.saysExactly("Need · which one?"))
    #expect(await app.tap("pick.newCategory", opening: "pick.newCategory.name"))
    #expect(app.label("pick.newCategory.title") == "Need · new category")
    #expect(!app.exists("pick.close"))
    #expect(app.element("pick.newCategory.icon.tag")?.isSelected == true)
    #expect(await app.type("pick.newCategory.name", "Coffee"))
    #expect(await app.until { app.element("pick.newCategory.icon.dining")?.isSelected == true }, "the icon does not follow the name")
    #expect(await app.type("pick.newCategory.name", " beans"))
    #expect(app.element("pick.newCategory.icon.dining")?.isSelected == true)
    #expect(await app.tap("pick.newCategory.save"))
    #expect(await app.waitGone("pick.newCategory.name"))
    #expect(app.toast == "Sorted into Coffee beans" || app.toast?.hasPrefix("Sorted into Coffee beans") == true, "\(app.toast ?? "no toast")")
    #expect(await app.wait(label: "review.position", "2 of 30"))
    let merchant = app.label("review.merchant") ?? ""
    #expect(merchant.contains("Al Noor Trading") && merchant.contains("Looks like Coffee beans. Your last pick."), "\(merchant)")

    #expect(await categories(app) == "2 of 20 custom categories")
    let row = app.elements.first { $0.id.hasPrefix("category.") && $0.label.contains("Coffee beans") }
    #expect(row?.label.contains("Counts as Needs") == true, "\(row?.label ?? "no row")")
  }

  /// A name already taken says why, writes nothing, and Back returns to the list with the card unsorted.
  @Test func aClashingNameShowsWhyAndWritesNothing() async throws {
    let app = try await deck()
    defer { app.close() }
    #expect(await app.tap("review.pill.need", opening: "pick.close"))
    #expect(await app.tap("pick.newCategory", opening: "pick.newCategory.name"))
    #expect(await app.type("pick.newCategory.name", "groceries"))
    #expect(await app.tap("pick.newCategory.save"))
    #expect(await app.wait(label: "pick.newCategory.refusal", "You already have a category named Groceries."))
    #expect(app.exists("pick.newCategory.name"))
    #expect(app.toast == nil)

    #expect(await app.tap("pick.newCategory.back", opening: "pick.groceries"))
    #expect(app.exists("pick.newCategory") && !app.exists("pick.newCategory.name"))
    #expect(await app.tap("pick.close"))
    #expect(await app.waitGone("pick.close"))
    #expect(app.label("review.position") == "1 of 30")
    #expect(app.label("review.merchant")?.hasPrefix("Al Noor Trading") == true)
    #expect(app.toast == nil)

    #expect(await categories(app) == "1 of 20 custom categories")
    #expect(!app.elements.contains { $0.id.hasPrefix("category.") && $0.label.contains("groceries") })
  }

  /// Transfer, and Need on money coming in, list no New category row.
  @Test func transferAndMoneyInHaveNoNewCategoryRow() async throws {
    let app = try await deck()
    defer { app.close() }
    #expect(await app.tap("review.pill.transfer", opening: "pick.close"))
    #expect(app.saysExactly("Transfer · which one?"))
    #expect(!app.exists("pick.newCategory"))
    #expect(await app.tap("pick.close"))
    #expect(await app.waitGone("pick.close"))
    app.close()

    let refund = try await deck(at: "bl-ts-refund")
    defer { refund.close() }
    #expect(await refund.tap("review.pill.need", opening: "pick.close"))
    #expect(refund.saysExactly("Need · which one?"))
    #expect(!refund.exists("pick.newCategory"))
  }
}
