import Foundation
import Testing

@testable import Hasala

/// Release-only checks a registered screen can't make alone: a scenario with no registered screen,
/// a sheet a tap opens, or a tab. Like the audit, these run only in a Release build
/// (`ios/scripts/test-release-surface.sh`) and show as skipped in Debug.
@MainActor
@Suite(
  "Release surface · flows", .serialized,
  .enabled(if: !BuildSurface.showsUnfinished, "the release surface exists only in a Release build; run ios/scripts/test-release-surface.sh"))
struct ReleaseSurfaceScreenContractTests {
  private func promisesNothingLater(_ app: HostedApp, sourceLocation: SourceLocation = #_sourceLocation) {
    let hits = ReleaseSurfaceAuditTests.promises(app.words + app.automationWords)
    #expect(hits.isEmpty, "placeholder copy: \(hits)", sourceLocation: sourceLocation)
  }

  /// The App Review account's sample data says so on Home and on each transaction, with no bank email behind it.
  @Test func theReviewAccountShowsSampleData() async throws {
    let app = try HostedApp(scenario: "mayaSample", reviewOrder: nil)
    defer { app.close() }
    #expect(await app.wait("home.sampleData") != nil, "Home does not say it is sample data")
    await app.show(.activity)
    #expect(await app.tap("txn.carrefour", opening: "txn.sample"))
    #expect(app.label("txn.sample") == "Sample data. No bank email behind it.")
    #expect(!app.exists("txn.rawMerchant"))
    promisesNothingLater(app)
  }

  /// The widget gallery offers only widgets that open something in the beta.
  @Test func theWidgetGalleryOffersWhatWorks() async throws {
    let app = try HostedApp(reviewOrder: nil)
    defer { app.close() }
    #expect(await app.tap("home.addWidget", opening: "gallery.sheet"))
    for kind in ["spentSoFar", "budgetPace", "categoryWatch", "nextBill", "netWorth", "comingUp", "project", "goal",
                 "toReview", "today"] {
      #expect(await app.wait("gallery.\(kind)") != nil, "gallery.\(kind) is missing")
    }
    promisesNothingLater(app)
  }

  /// Projects is a tab of its own: a profile button, no back button.
  @Test func theProjectsTabStandsAlone() async throws {
    let app = try HostedApp(reviewOrder: nil)
    defer { app.close() }
    await app.show(.projects)
    #expect(await app.wait("projects.new") != nil)
    #expect(app.exists("header.profile"))
    #expect(!app.exists("BackButton"))
    promisesNothingLater(app)
  }

  /// Adding a recurring payment promises nothing for later.
  @Test func addingARecurringPaymentPromisesNothingLater() async throws {
    let app = try HostedApp(scenario: "maya", screen: "bills", reviewOrder: nil)
    defer { app.close() }
    #expect(await app.tap("bills.add", opening: "bills.add.fromPayment"))
    promisesNothingLater(app)
  }

  /// With Gmail skipped, the bell counts the mailbox and its row opens Bank alerts.
  @Test func theBellOffersTheSkippedMailbox() async throws {
    let app = try HostedApp(scenario: "gmailSkipped", reviewOrder: nil)
    defer { app.close() }
    #expect(await app.wait(label: "header.notifications", "Notifications, 4 need a look"))
    #expect(await app.tap("header.notifications", opening: "bell.row.mail.connect"))
    #expect(await app.tap("bell.row.mail.connect", opening: "bankAlerts.hero"))
    promisesNothingLater(app)
  }
}
