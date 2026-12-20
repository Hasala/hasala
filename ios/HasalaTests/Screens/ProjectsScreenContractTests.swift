import HasalaModels
import Testing

@testable import Hasala

/// Projects: making one, putting transactions in it from either side, completing it, and starting
/// again from a suggestion when there are none.
@MainActor
@Suite("Projects · the screens", .serialized)
struct ProjectsScreenContractTests {
  private func newProject(_ app: HostedApp, name: String, budget: String) async {
    #expect(await app.tap("projects.new", opening: "projectEditor.name"))
    #expect(await app.type("projectEditor.name", name))
    #expect(await app.type("projectEditor.budget", budget))
    #expect(await app.tap("projectEditor.icon.rent"))
    #expect(await app.tap("projectEditor.save", opening: "project.hero"))
  }

  /// A new project starts with its whole budget left; adding transactions asks you to narrow first,
  /// spends from it, and completing it moves it under Completed.
  @Test func createAssignSeeAndComplete() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.projects)
    await newProject(app, name: "Kitchen refresh", budget: "8000")
    #expect(app.label("project.hero")?.hasPrefix("Kitchen refresh, AED 8,000.00 left of 8,000 dirhams.") == true,
            "\(app.label("project.hero") ?? "")")

    #expect(await app.tap("project.addTransactions", opening: "projectAdd.merchant"))
    #expect(await app.wait("projectAdd.narrowFirst") != nil)
    #expect(app.elements(prefix: "projectAdd.txn.").isEmpty, "rows show before narrowing")
    #expect(app.exists("projectAdd.category"))
    #expect(await app.type("projectAdd.merchant", "Carrefour"))
    #expect(await app.until { !app.elements(prefix: "projectAdd.txn.").isEmpty })
    let row = try #require(app.elements(prefix: "projectAdd.txn.").first)
    let id = String(row.id.dropFirst("projectAdd.txn.".count))
    #expect(await app.tap(row.id))
    #expect(await app.wait(label: "projectAdd.add", "Add 1 to Kitchen refresh"))
    #expect(await app.tap("projectAdd.add", opening: "project.txn.\(id)"))
    #expect(app.label("project.hero")?.hasPrefix("Kitchen refresh, AED 8,000.00") == false, "the spend did not count")

    #expect(await app.tap("project.markComplete"))
    #expect(await app.wait(label: "project.markComplete", "Reopen"))
    #expect(await app.wait(label: "project.hero", containing: "Completed."))

    app.router.projects.removeAll()
    #expect(await app.until { !app.elements(prefix: "projects.project.p-").isEmpty })
    #expect(app.elements(prefix: "projects.project.p-").first?.label.contains("Kitchen refresh") == true)
    #expect(app.says("Completed"))
  }

  /// A transaction's sheet puts it in a project and takes it out again.
  @Test func aTransactionJoinsAndLeavesAProjectFromItsSheet() async throws {
    let app = try HostedApp(scenario: nil, screen: "activity.txn")
    defer { app.close() }
    #expect(await app.wait(label: "txn.project", "Project, None"))
    #expect(await app.open("txn.project", pushing: .project, opening: "txnProject.japan"))
    #expect(await app.tap("txnProject.japan"))
    #expect(await app.wait(label: "txn.project", "Project, Japan trip"))
    #expect(await app.open("txn.project", pushing: .project, opening: "txnProject.none"))
    #expect(await app.tap("txnProject.none"))
    #expect(await app.wait(label: "txn.project", "Project, None"))
  }

  /// An Activity row, and a search result, name the project the transaction is in.
  @Test func activityRowsShowTheirProject() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.activity)
    let before = try #require(await app.wait("txn.talabat"))
    #expect(!before.label.contains("project"), "\(before.label)")
    #expect(await app.tap("txn.talabat", opening: "txn.project"))
    #expect(await app.open("txn.project", pushing: .project, opening: "txnProject.japan"))
    #expect(await app.tap("txnProject.japan"))
    #expect(await app.wait(label: "txn.project", "Project, Japan trip"))
    #expect(await app.tap("txn.close"))
    #expect(await app.wait(label: "txn.talabat", containing: "Japan trip project"))

    app.router.showActivity(TxnFilter(text: "Emirates"))
    #expect(await app.wait(label: "txn.emirates", containing: "Japan trip project"))
  }

  /// With no projects the tab suggests starting points; a suggestion fills the editor's name and icon.
  @Test func withNoProjectsATripStartsANewOne() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.projects)
    #expect(await app.wait("projects.project.japan") != nil)
    // The edit menu and its confirmation are system UI; removal goes through the same edit.
    #expect(app.app.perform(.removeProject("japan")))
    #expect(await app.wait("projects.start.travel") != nil)
    #expect(app.saysExactly("Set money aside for one thing"))
    #expect(app.exists("projects.start.rent") && app.exists("projects.start.shopping") && app.exists("projects.new"))
    #expect(!app.exists("projects.project.japan"))

    #expect(await app.tap("projects.start.travel", opening: "projectEditor.name"))
    #expect(app.value("projectEditor.name") == "Trip")
    #expect(app.element("projectEditor.icon.travel")?.isSelected == true)
    #expect(!app.exists("projectEditor.remove"))
    #expect(await app.tap("projectEditor.save", opening: "project.hero"))
    #expect(app.label("project.hero")?.hasPrefix("Trip,") == true)
  }
}
