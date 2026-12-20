import HasalaModels
import Testing

@testable import Hasala

/// Setup after sign-up and Home's Finish setting up, as the screens offer them. The step rules are
/// SetupFlowTests' and FinishSetupTests' business.
@MainActor
@Suite("Setup · bank alerts and Finish setting up", .serialized)
struct SetupScreenContractTests {
  static func hosted(scenario: String? = nil, screen: String? = nil) throws -> HostedApp {
    let app = try HostedApp(scenario: scenario, screen: screen)
    app.answerAtOnce()
    return app
  }

  /// Connects the mailbox shown and answers the past-mail question, landing on Home.
  static func connect(_ app: HostedApp, _ id: String = "mail.connect.gmail") async {
    #expect(await app.tap(id, opening: "mail.pastMail.import"))
    #expect(await app.tap("mail.pastMail.import"))
    #expect(await app.wait("home.hero.left", 10) != nil, "Home did not open")
  }

  /// The bank step names Gmail, explains Google's screens, offers Outlook in place, lists the banks
  /// with their how-to, and connecting leads to Home's Finish setting up, not a Done screen.
  @Test func theBankStepConnectsGmailAndLandsOnFinishSettingUp() async throws {
    let app = try Self.hosted(scenario: "setupBank")
    defer { app.close() }
    #expect(await app.wait("bank.summary") != nil)
    #expect(app.label("mail.connect.gmail") == "Continue with Google")
    #expect(app.saysExactly("Connect your bank alerts"))
    #expect(app.exists("mail.googleBriefing"), "the Google card is missing")
    #expect(app.label("mail.change")?.contains("Use Outlook") == true)
    #expect(!app.exists("setup.chooseEmail"))
    #expect(await app.tap("bank.change", opening: "banks.sheet"))
    #expect(app.element("bank.enbd")?.isSelected == true)
    #expect(await app.tap("bank.howTo", opening: "alertsHelp.enbd"))
    #expect(app.exists("alertsHelp.adib"))
    #expect(await app.tap("alertsHelp.done"))
    #expect(await app.tap("banks.done"))
    #expect(await app.waitGone("banks.sheet"))
    await Self.connect(app)
    #expect(await app.wait("home.finish.plan") != nil)
    #expect(app.exists("home.finish.notifications"))
    #expect(!app.saysExactly("You're set, Maya."), "setup still ends on Done")
  }

  /// Use Outlook swaps the mailbox in place (no chooser), and the Outlook mailbox shows in Bank alerts.
  @Test func useOutlookSwapsTheMailboxInPlace() async throws {
    let app = try Self.hosted(scenario: "setupBank")
    defer { app.close() }
    #expect(await app.tap("mail.change", opening: "mail.connect.outlook"), "Use Outlook did not swap the mailbox")
    #expect(!app.exists("setup.chooseEmail"), "Use Outlook opened the chooser")
    await Self.connect(app, "mail.connect.outlook")
    app.router.open(.profile)
    // Settings' Bank alerts row; the summary card above it hides its button from activation.
    #expect(await app.tap("profile.mailboxes"))
    #expect(await app.wait(text: "maya.k@example.com"), "Bank alerts doesn't show the Outlook mailbox")
  }

  /// While the alerts are read, Home counts only what can be done, holds notifications back, says the
  /// hero is still reading, and the plan is set on the money keypad.
  @Test func finishSettingUpWhileTheAlertsAreRead() async throws {
    let app = try Self.hosted(screen: "home.finishSetup")
    defer { app.close() }
    #expect(await app.wait("home.finish", 10) != nil)
    #expect(app.saysExactly("Finish setting up"))
    #expect(app.saysExactly("0 of 1"), "the waiting notifications row was counted")
    let note = try #require(app.element("home.finish.notifications"))
    #expect(!note.enabled, "notifications were offered before the alerts were read")
    #expect(note.label.contains("Offered once your alerts are read."))
    #expect(app.exists("home.importPill"))
    #expect(app.element("home.hero.left")?.value.contains("spent so far · still reading your alerts") == true)
    #expect(!app.exists("home.tile.needs"), "the hero shows tiles without a plan")
    #expect(await app.tap("home.finish.plan", opening: "keypad.2"))
    #expect(app.element("income.continue")?.enabled == false, "Continue was on at 0")
    for d in "25000" { #expect(await app.tap("keypad.\(d)")) }
    #expect(await app.until { Self.figure(app).contains("25,000") }, "the figure reads \(Self.figure(app))")
    #expect(await app.tap("income.continue", opening: "plan.split.handle.0"))
    #expect(app.says("AED 12,500"), "the needs amount is missing")
    #expect(await app.tap("plan.use"))
    #expect(await app.waitGone("home.finish.plan"), "the plan item stayed")
    #expect(await app.wait(text: "1 of 1"))
  }

  static func figure(_ app: HostedApp) -> String {
    guard let e = app.element("income.figure") else { return "" }
    return [e.label, e.value].joined(separator: " ")
  }

  /// After the import, notifications are offered from Home, and Not now answers the item.
  @Test func notificationsAreAskedFromHomeAfterTheImport() async throws {
    let app = try Self.hosted(scenario: "finishSetup")
    defer { app.close() }
    let note = try #require(await app.wait("home.finish.notifications", 10))
    #expect(note.enabled)
    #expect(await app.tap("home.finish.notifications", opening: "notifications.allow"))
    #expect(await app.tap("notifications.notNow"))
    #expect(await app.waitGone("home.finish.notifications"), "the notifications item stayed")
    #expect(app.exists("home.finish.plan"))
  }

  /// With no alerts found, Home says so first; its sheet says where it looked, opens each bank's how-to,
  /// stays while nothing turns up, and offers another mailbox.
  @Test func homeSaysNoBankAlertsYet() async throws {
    let app = try Self.hosted(scenario: "noAlerts")
    defer { app.close() }
    #expect(await app.wait("home.finish.bankAlerts", 10) != nil, "Home did not say no bank alerts were found")
    #expect(app.saysExactly("0 of 3"))
    let order = app.elements.map(\.id)
    let item = try #require(order.firstIndex(of: "home.finish.bankAlerts"))
    let plan = try #require(order.firstIndex(of: "home.finish.plan"))
    #expect(item < plan, "the no-alerts item is not first")
    #expect(await app.tap("home.finish.bankAlerts"))
    #expect(await app.wait(text: "No bank alerts yet."), "the sheet did not open")
    #expect(app.words.contains {
      $0.hasPrefix("Searched 90 days of Gmail for Emirates NBD, DIB") && $0.hasSuffix("ADIB. Your bank may send only SMS alerts.")
    }, "the 90-day line is missing")
    #expect(app.saysExactly("Alerts go to another address? Use that mailbox."))
    #expect(app.label("noAlerts.checkAgain") == "Check for new alerts")
    #expect(await app.tap("noAlerts.howTo.dib", opening: "alertsHelp.dib"))
    #expect(!app.exists("alertsHelp.enbd"), "How to showed another bank")
    #expect(await app.tap("alertsHelp.done"))
    #expect(await app.waitGone("alertsHelp.dib"))
    #expect(await app.tap("noAlerts.checkAgain"))
    await app.pause(1)
    #expect(app.saysExactly("No bank alerts yet."), "the sheet closed with nothing found")
    #expect(await app.tap("noAlerts.close"))
    #expect(await app.waitGone("noAlerts.close"))
    #expect(await app.wait("home.finish.bankAlerts") != nil, "the item left with nothing found")
    await app.pause(1)
    #expect(await app.tap("home.finish.bankAlerts", opening: "noAlerts.differentEmail"))
    #expect(await app.tap("noAlerts.differentEmail", opening: "bankAlerts.status", 10), "Bank alerts did not open")
  }

  /// When Check again finds alerts, the sheet closes and the item leaves, counted as done.
  @Test func checkAgainFindsAlertsAndTheItemLeaves() async throws {
    let app = try Self.hosted(screen: "home.noAlerts.found")
    defer { app.close() }
    #expect(await app.tap("home.finish.bankAlerts", opening: "noAlerts.checkAgain", 10))
    #expect(await app.tap("noAlerts.checkAgain"))
    #expect(await app.waitGone("noAlerts", 30), "the sheet stayed after alerts arrived")
    #expect(await app.waitGone("home.finish.bankAlerts"), "the item stayed after alerts arrived")
    #expect(app.saysExactly("1 of 3"))
    #expect(app.exists("home.finish.plan"))
  }

  /// A Gmail grant without mail access has its own screen saying what to tick, and trying again connects.
  @Test func aMissingGmailGrantSaysWhatToTick() async throws {
    let app = try Self.hosted(screen: "mail.permissionMissing")
    defer { app.close() }
    #expect(await app.wait(text: "Gmail isn't connected.", 10), "the missing grant has no screen of its own")
    #expect(app.says("Tick \u{201C}View your email messages and settings\u{201D}"), "the screen does not say what to tick")
    #expect(await app.tap("mail.error.retry", opening: "home.hero.left", 10), "trying again did not connect")
  }
}
