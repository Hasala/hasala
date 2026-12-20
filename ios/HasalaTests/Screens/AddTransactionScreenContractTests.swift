import HasalaModels
import Testing

@testable import Hasala

/// Add a transaction: the save button says what is missing until the entry is whole, then adds it
/// to Activity.
@MainActor
@Suite("Add a transaction · the screen", .serialized)
struct AddTransactionScreenContractTests {
  @Test func saveSaysWhatIsMissingThenAddsTheRow() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.activity)
    #expect(await app.wait(label: "activity.count", "26 transactions this month"))
    await app.show(.add)
    #expect(await app.wait("add.amount") != nil)
    #expect(app.element("add.save")?.enabled == false)
    for key in ["3", "2", "decimal", "7", "5"] { #expect(await app.tap("keypad.\(key)")) }
    #expect(app.label("add.save") == "Add who it was with")
    #expect(app.element("add.save")?.enabled == false)
    #expect(await app.type("add.merchant", "Corner Bakery"))
    await app.endEditing()
    #expect(await app.wait(label: "add.save", "Choose a category"))
    #expect(app.element("add.save")?.enabled == false)
    #expect(await app.tap("add.category", opening: "addCategory.dining"))
    #expect(await app.tap("addCategory.dining"))
    #expect(await app.wait(label: "add.save", "Add AED 32.75"))
    #expect(app.element("add.save")?.enabled == true)
    #expect(await app.tap("add.save"))
    #expect(await app.waitGone("add.amount"))
    let row = try #require(await app.wait("txn.manual-1"), "the new row is not in Activity")
    #expect(row.label.contains("Corner Bakery"))
    #expect(await app.wait(label: "activity.count", "27 transactions this month"))
    #expect(await app.tap("txn.manual-1", opening: "txn.merchant"))
    #expect(app.label("txn.merchant")?.contains("Corner Bakery") == true)
  }
}
