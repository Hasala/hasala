import HasalaModels
import SwiftUI
import Testing

@testable import Hasala

/// Recurring and a bill's page: adding from a payment, I paid it, the manage sheets, ending,
/// undoing a delete and editing the salary. The bill's Manage menu only opens under XCUITest
/// (RecurringManageUITests keeps one run through it); its items each set one sheet, so these
/// present that sheet directly.
@MainActor
@Suite("Recurring · add, pay, manage and salary", .serialized)
struct RecurringScreenContractTests {
  func open(_ bill: String? = nil, sourceLocation: SourceLocation = #_sourceLocation) async throws -> HostedApp {
    let app = try HostedApp(scenario: "maya", screen: "bills")
    #expect(await app.wait("bills.next14") != nil, "Recurring did not appear", sourceLocation: sourceLocation)
    if let bill {
      #expect(await app.tap("bill.\(bill)", opening: "bills.detail.\(bill)"), sourceLocation: sourceLocation)
    }
    return app
  }

  func linkedByYou(_ app: HostedApp) async -> Bool {
    await app.until { app.screen.everything.contains { $0.label.contains("Linked by you") } }
  }

  /// Starting from a payment fills the form; ticking a past payment links it to the new item.
  @Test func addAnItemFromAPaymentAndLinkIt() async throws {
    let app = try await open()
    defer { app.close() }
    #expect(await app.tap("bills.add", opening: "bills.add.fromPayment"))
    #expect(await app.tap("bills.add.fromPayment", opening: "bills.recent.apple"))
    #expect(await app.press("bills.recent.apple", opening: "bills.add.name"))
    #expect(app.element("bills.add.name")?.value == "Apple.com")
    #expect(app.element("bills.add.amount")?.value == "14.99")
    #expect(app.label("bills.add.category")?.contains("Subscriptions") == true, "\(app.label("bills.add.category") ?? "")")

    #expect(await app.tap("bills.add.next", opening: "bills.past.apple"))
    #expect(app.element("bills.past.apple")?.isSelected == false, "a past payment is ticked before a tap")
    #expect(await app.press("bills.past.apple"))
    #expect(await app.until { app.label("bills.add.save") == "Add and link 1 payment" }, "\(app.label("bills.add.save") ?? "")")
    #expect(await app.tap("bills.add.save"))
    #expect(await app.until { app.toast == "Added Apple.com" }, "\(app.toast ?? "no toast")")

    #expect(await app.tap("bill.bill-manual-1", opening: "bills.detail.bill-manual-1"))
    #expect(await linkedByYou(app), "the linked payment is not in the history")
  }

  /// I paid it offers the payments, holds one pick, and linking it clears the late bill.
  @Test func iPaidItLinksThePaymentThatIsPicked() async throws {
    let app = try await open()
    defer { app.close() }
    #expect(await app.tap("bills.paid.axa", opening: "bills.find.save"))
    #expect(app.element("bills.find.save")?.enabled == false, "Link payment is on before a payment is picked")
    #expect(app.element("bills.find.notListed")?.enabled == true)
    let rows = app.elements(prefix: "bills.past.")
    try #require(rows.count >= 2, "fewer than two payments are offered: \(rows)")
    #expect(await app.press(rows[0].id))
    #expect(await app.press(rows[1].id))
    #expect(await app.until { app.element(rows[1].id)?.isSelected == true && app.element(rows[0].id)?.isSelected == false },
            "a second pick did not replace the first")
    #expect(app.element("bills.find.save")?.enabled == true)
    #expect(await app.tap("bills.find.save"))
    #expect(await app.until { app.toast == "Linked 1 payment" }, "\(app.toast ?? "no toast")")
    #expect(await app.waitGone("bills.paid.axa"), "the bill is still late after its payment was linked")

    #expect(await app.tap("bill.axa", opening: "bills.detail.axa"))
    #expect(await linkedByYou(app), "the linked payment is not in the history")
    #expect(!app.exists("bills.detail.paid"))
  }

  /// Edit amount sets a new price from a later date; Pause marks it paused on its page and the list;
  /// Resume, End and Start tracking again each change the page.
  @Test func editAmountPauseResumeEndAndReactivate() async throws {
    let app = try await open("netflix")
    defer { app.close() }

    await app.present(RecurringSheetHost(app: app.app, sheet: .editAmount("netflix")))
    #expect(await app.wait("bills.amount.field") != nil)
    #expect(app.says("Earlier payments keep their price."))
    #expect(await app.type("bills.amount.field", "63.00", replacing: true))
    await app.endEditing()
    let start = try #require(app.elements(prefix: "bills.amount.start.").first { $0.label.contains("Sun 6 Dec") },
                             "\(app.elements(prefix: "bills.amount.start."))")
    #expect(await app.press(start.id))
    #expect(await app.tap("bills.amount.save"))
    #expect(await app.until { app.toast == "Netflix amount changed" }, "\(app.toast ?? "no toast")")
    #expect(await app.waitGone("bills.amount.field"), "the sheet stayed after saving")
    #expect(await app.until { app.label("bills.detail.banner.nextAmount")?.contains("Changes to 63 dirhams from 6 Dec") == true },
            "\(app.elements(prefix: "bills.detail.banner"))")

    await app.present(RecurringSheetHost(app: app.app, sheet: .pause("netflix")))
    #expect(await app.tap("bills.pause.save"))
    #expect(await app.until { app.toast == "Paused Netflix" }, "\(app.toast ?? "no toast")")
    #expect(await app.wait("bills.detail.banner.paused") != nil)
    app.router.home.removeLast()
    #expect(await app.wait("bills.section.paused") != nil)
    #expect(app.label("bill.netflix")?.contains("Paused") == true, "\(app.label("bill.netflix") ?? "")")

    #expect(await app.tap("bill.netflix", opening: "bills.detail.resume"))
    #expect(await app.tap("bills.detail.resume"))
    #expect(await app.until { app.toast == "Resumed Netflix" }, "\(app.toast ?? "no toast")")
    #expect(await app.waitGone("bills.detail.banner.paused"))

    #expect(await app.tap("bills.detail.end", opening: "bills.end.save"))
    #expect(await app.tap("bills.end.save"))
    #expect(await app.until { app.toast == "Ended Netflix" }, "\(app.toast ?? "no toast")")
    #expect(await app.wait("bills.detail.banner.ended") != nil)
    #expect(await app.tap("bills.detail.reactivate"))
    #expect(await app.until { app.toast == "Tracking Netflix again" }, "\(app.toast ?? "no toast")")
    #expect(await app.wait("bills.detail.end") != nil)
  }

  /// Not a bill leaves Recurring with an Undo that brings it back.
  @Test func notABillUndoes() async throws {
    let app = try await open("dewa")
    defer { app.close() }
    #expect(app.app.perform(.deleteBill("dewa")))
    app.router.home.removeLast()
    #expect(await app.until { app.toast == "DEWA is not a bill" }, "\(app.toast ?? "no toast")")
    app.app.toastAction()
    #expect(await app.wait("bill.dewa") != nil, "Undo brings DEWA back")
  }

  /// The salary opens its own sheet and a new amount shows on its row.
  @Test func editTheSalary() async throws {
    let app = try await open()
    defer { app.close() }
    #expect(await app.tap("bill.salary", opening: "bills.salary.amount"))
    #expect(await app.type("bills.salary.amount", "26000", replacing: true))
    #expect(await app.tap("bills.salary.save"))
    #expect(await app.until { app.toast == "Income updated" }, "\(app.toast ?? "no toast")")
    #expect(await app.until { app.label("bill.salary")?.contains("26,000.00") == true }, "\(app.label("bill.salary") ?? "")")
  }
}
