import HasalaModels
import Testing

@testable import Hasala

/// Connecting a mailbox, Bank alerts and one mailbox's page: what each screen says and where each
/// control leads. The connect questions are alerts, answered through their buttons.
@MainActor
@Suite("Mail · connect, Bank alerts and a mailbox", .serialized)
struct MailboxScreenContractTests {
  static let connected = ["Syncing", "Connected"]

  /// A mailbox row reads Syncing or Connected once it is added.
  func expectAdded(_ app: HostedApp, _ id: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    let row = "bankAlerts.mailbox.\(id)"
    #expect(await app.wait(row) != nil, "\(id) is not listed", sourceLocation: sourceLocation)
    let reads = await app.until { Self.connected.contains(app.element(row)?.value ?? "") }
    #expect(reads, "\(id) reads \(app.element(row)?.value ?? "nothing")", sourceLocation: sourceLocation)
  }

  /// Connecting asks about past email first; importing it finishes setup on Home.
  @Test func setupConnectsGmailAndAsksAboutPastEmail() async throws {
    let app = try HostedApp(scenario: "setupBank")
    defer { app.close() }
    #expect(await app.wait(label: "mail.connect.gmail", "Continue with Google"))
    #expect(await app.tap("mail.connect.gmail"))
    #expect(await app.waitForAlert("Import your past email?"))
    #expect(await app.answerAlert("Import past email"))
    #expect(await app.wait("home.hero.left", 10) != nil, "Home did not open")
    #expect(await app.wait("home.finish.plan") != nil, "Home has no Finish setting up")
  }

  /// Outlook's connect screen is read-only Microsoft; Use Outlook swaps the mailbox in place.
  @Test func outlookConnectsInPlaceOfGmail() async throws {
    let shown = try HostedApp(scenario: nil, screen: "mail.connectOutlook")
    #expect(await shown.wait(label: "mail.connect.outlook", "Continue with Microsoft"))
    #expect(shown.label("mail.provider")?.contains("Work or school account?") == true)
    #expect(!shown.exists("mail.googleBriefing"))
    shown.close()

    let app = try HostedApp(scenario: "setupBank")
    defer { app.close() }
    #expect(await app.tap("mail.change", opening: "mail.connect.outlook"))
    #expect(!app.exists("setup.chooseEmail"), "Use Outlook opened the chooser")
    #expect(await app.tap("mail.connect.outlook"))
    #expect(await app.answerAlert("Import past email"))
    #expect(await app.wait("home.hero.left", 10) != nil, "the pick did not connect Outlook")
  }

  /// With no mailbox Home offers one; choosing to add by hand puts the offer away.
  @Test func homeOffersAMailboxUntilYouAddByHand() async throws {
    let app = try HostedApp(scenario: "noMailbox")
    defer { app.close() }
    #expect(await app.tap("home.finish.connectEmail", opening: "bankAlerts.addMailbox"))
    #expect(await app.tap("bankAlerts.addMailbox", opening: "mail.choose.gmail"))
    #expect(app.exists("mail.choose.outlook"))

    let byHand = try HostedApp(scenario: "noMailbox")
    defer { byHand.close() }
    #expect(await byHand.tap("home.finish.connectEmail.byHand"))
    #expect(await byHand.waitGone("home.finish.connectEmail"), "the row stayed")
    #expect(!byHand.exists("home.finish.connectEmail.byHand"))
  }

  /// Bank alerts without a mailbox offers one, unless connecting is refused, and then says why.
  @Test func bankAlertsWithNoMailboxOffersOrSaysWhyNot() async throws {
    let none = try HostedApp(scenario: nil, screen: "bankAlerts.none")
    #expect(await none.wait("bankAlerts.addMailbox") != nil)
    #expect(!none.exists("bankAlerts.connectRefused"))
    none.close()

    let refused = try HostedApp(scenario: nil, screen: "bankAlerts.refused")
    let line = await refused.wait("bankAlerts.connectRefused")
    #expect(line?.label.contains("sample data") == true)
    #expect(!refused.exists("bankAlerts.addMailbox"))
    refused.close()

    let review = try HostedApp(scenario: nil, screen: "bankAlerts.refusedReview")
    defer { review.close() }
    let said = try #require(await review.wait("bankAlerts.connectRefused"))
    #expect(said.label.contains("App Review account"))
    #expect(!said.label.contains("sample"), "a review account without the sample says it shows sample data")
  }

  /// From Bank alerts with one Gmail: Add a mailbox names what is connected, and Outlook joins it.
  @Test func addOutlookBesideGmail() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.oneGmail")
    defer { app.close() }
    #expect(await app.wait("bankAlerts.mailbox.gmail-1") != nil)
    #expect(app.label("bankAlerts.status")?.contains("Working") == true)
    #expect(await app.tap("bankAlerts.addMailbox", opening: "mail.choose.outlook"))
    #expect(app.label("mail.choose.gmail")?.contains("maya@example.com is connected. Add another Google account.") == true)
    #expect(await app.tap("mail.choose.outlook", opening: "mail.connect.outlook"))
    #expect(app.label("mail.connect.outlook") == "Continue with Microsoft")
    #expect(!app.says("Step 2 of 4"), "the profile's connect screen shows setup's step")
    #expect(await app.tap("mail.connect.outlook"))
    #expect(await app.answerAlert("Import past email"))
    await expectAdded(app, "outlook-1")
  }

  /// A work account is refused in words; a cancelled Microsoft sign-in offers to retry or pick another email.
  @Test func outlookErrorsSayWhatHappenedAndOfferAWayOn() async throws {
    let admin = try HostedApp(scenario: nil, screen: "mail.add.errorAdmin")
    #expect(await admin.wait(text: "Only personal Microsoft accounts work."), "the work account line is missing")
    #expect(!admin.saysExactly("Your organisation needs to approve Hasala."))
    admin.close()

    let app = try HostedApp(scenario: nil, screen: "mail.add.errorCancelled")
    defer { app.close() }
    #expect(await app.wait(text: "Outlook isn't connected."))
    #expect(app.says("Permissions not accepted"))
    #expect(app.label("mail.error.retry") == "Continue with Microsoft")
    #expect(await app.tap("mail.error.retry"))
    #expect(await app.wait(text: "Outlook isn't connected."))
    #expect(app.label("mail.error.chooseDifferent") == "Wrong account? Choose a different email")
    #expect(await app.tap("mail.error.chooseDifferent", opening: "mail.choose.gmail"))
    #expect(await app.tap("mail.choose.gmail", opening: "mail.connect.gmail"))
    #expect(await app.tap("mail.connect.gmail"))
    #expect(await app.answerAlert("Import past email"))
    await expectAdded(app, "gmail-2")
  }

  /// Only new email leaves past email to import later from the mailbox's page.
  @Test func onlyNewEmailThenImportPastEmailLater() async throws {
    let app = try HostedApp(scenario: nil, screen: "mail.profile.gmail")
    defer { app.close() }
    #expect(await app.tap("mail.connect.gmail"))
    #expect(await app.answerAlert("Only new email"))
    #expect(await app.tap("bankAlerts.mailbox.gmail-1", opening: "mailbox.importPast"))
    #expect(await app.tap("mailbox.importPast"))
    #expect(await app.wait(text: "past transactions added"))
    #expect(await app.waitGone("mailbox.importPast"))
  }

  /// An account with no mailbox says so and offers another account of the same kind.
  @Test func anAccountWithNoMailboxOffersAnotherAccount() async throws {
    let outlook = try HostedApp(scenario: nil, screen: "mail.add.errorNoMailbox")
    #expect(await outlook.wait(text: "Outlook isn't connected."))
    #expect(outlook.says("This Microsoft account has no Outlook mailbox."))
    #expect(outlook.says("like you@outlook.com or you@hotmail.com"))
    #expect(outlook.label("mail.error.retry") == "Use another Microsoft account")
    #expect(outlook.label("mail.error.chooseDifferent") == "Alerts go somewhere else? Choose a different email")
    #expect(await outlook.tap("mail.error.retry"))
    await expectAdded(outlook, "outlook-1")
    outlook.close()

    let differently = try HostedApp(scenario: nil, screen: "mail.add.errorNoMailbox")
    #expect(await differently.tap("mail.error.chooseDifferent", opening: "mail.choose.outlook"))
    differently.close()

    let gmail = try HostedApp(scenario: nil, screen: "mail.add.errorNoMailboxGmail")
    defer { gmail.close() }
    #expect(await gmail.wait(text: "Gmail isn't connected."))
    #expect(gmail.says("This Google account has no Gmail. Use the one your alerts go to."))
    #expect(gmail.label("mail.error.retry") == "Use another Google account")
    #expect(gmail.label("mail.error.chooseDifferent") == "Alerts go somewhere else? Choose a different email")
    #expect(await gmail.tap("mail.error.retry"))
    await expectAdded(gmail, "gmail-1")
  }

  /// Signing Outlook in again from the hero clears the sign-in ask; with no mailbox it offers another account.
  @Test func signInAgainFromTheHero() async throws {
    let app = try HostedApp(scenario: "outlookSignIn", screen: "bankAlerts")
    let status = try #require(await app.wait("bankAlerts.status"))
    #expect(status.label.contains("Sign in again"))
    #expect(app.label("bankAlerts.signInAgain") == "Continue with Microsoft")
    #expect(await app.tap("bankAlerts.signInAgain"))
    #expect(app.toast == "Outlook connected again. Catching up." || app.toast?.hasPrefix("Outlook connected again") == true,
            "\(app.toast ?? "no toast")")
    #expect(await app.until { app.label("bankAlerts.status")?.contains("Working") == true }, "the hero still asks for a sign-in")
    #expect(!app.exists("bankAlerts.signInAgain"))
    app.close()

    let none = try HostedApp(scenario: nil, screen: "bankAlerts.signInNoMailbox")
    defer { none.close() }
    #expect(await none.tap("bankAlerts.signInAgain"))
    #expect(await none.wait(text: "Outlook isn't connected."))
    #expect(none.says("This Microsoft account has no Outlook mailbox."))
    #expect(none.label("mail.error.retry") == "Use another Microsoft account")
    #expect(await none.tap("mail.error.retry"))
    #expect(await none.until { none.toast?.hasPrefix("Outlook connected again. Catching up.") == true })
    #expect(await none.until { none.label("bankAlerts.status")?.contains("Working") == true }, "the hero still asks for a sign-in")
  }

  /// Signing in as another address asks first: Try again keeps the mailbox, Switch keeps or removes its transactions.
  @Test func signInAsAnotherAddressAsksFirst() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.signInOtherAddress")
    #expect(await app.tap("bankAlerts.signInAgain"))
    #expect(await app.waitForAlert("You signed in as maya.other@example.com."), "the switch was not asked first")
    #expect(app.alert?.message?.hasPrefix("Hasala reads maya.k@example.com. Switch to maya.other@example.com?") == true)
    #expect(app.alert?.message?.contains("maya.k@example.com brought in 12 transactions.") == true)
    #expect(app.alertButtons.contains("Switch, remove them"))
    #expect(await app.answerAlert("Try again"))
    #expect(app.label("bankAlerts.status")?.contains("Sign in again") == true, "Try again changed the mailbox")
    #expect(await app.tap("bankAlerts.signInAgain"))
    #expect(await app.answerAlert("Switch, keep the 12 transactions"))
    #expect(await app.until { app.toast?.hasPrefix("Now reading maya.other@example.com.") == true }, "\(app.toast ?? "")")
    #expect(app.toast?.contains("Catching up") != true)
    #expect(await app.until { app.label("bankAlerts.status")?.contains("Working") == true }, "the hero still asks for a sign-in")
    app.close()

    let detail = try HostedApp(scenario: nil, screen: "mail.detailSignInOtherAddress")
    defer { detail.close() }
    #expect(await detail.tap("mailbox.signInAgain"))
    #expect(await detail.waitForAlert("You signed in as maya.other@example.com."))
    #expect(detail.alertButtons.contains("Switch, keep the 12 transactions"))
    #expect(await detail.answerAlert("Switch, remove them"))
    #expect(await detail.until { detail.toast == "Now reading maya.other@example.com. 12 transactions removed." }, "\(detail.toast ?? "")")
    #expect(await detail.wait("mailbox.card", 10) != nil, "the page did not turn connected")
  }

  /// While Outlook needs a sign-in, Add a mailbox says so on its row and signs it in again.
  @Test func addAMailboxWhileOutlookNeedsASignIn() async throws {
    let app = try HostedApp(scenario: "outlookSignIn", screen: "bankAlerts")
    defer { app.close() }
    #expect(await app.tap("bankAlerts.addMailbox", opening: "mail.choose.outlook"))
    let outlook = try #require(app.label("mail.choose.outlook"))
    #expect(outlook.contains("Sign in to maya.k@example.com again."), "\(outlook)")
    #expect(!outlook.contains("is connected"))
    #expect(app.label("mail.choose.gmail")?.contains("maya@example.com is connected.") == true)
    #expect(await app.tap("mail.choose.outlook"))
    #expect(await app.wait(text: "Sign in to Outlook again."))
    #expect(await app.tap("mail.connect.outlook"))
    #expect(await app.until { app.toast?.hasPrefix("Outlook connected again. Catching up.") == true })
    #expect(await app.until { app.label("bankAlerts.status")?.contains("Working") == true })
    #expect(await app.until { app.label("bankAlerts.mailbox.outlook-1")?.contains("Checked just now") == true })
  }

  /// A mailbox that needs a sign-in says why; signed in, it can be disconnected keeping its transactions.
  @Test func mailboxSignsInAgainThenDisconnectsKeeping() async throws {
    let app = try HostedApp(scenario: "outlookSignIn", screen: "bankAlerts")
    defer { app.close() }
    #expect(await app.tap("bankAlerts.mailbox.outlook-1", opening: "mailbox.signInAgain"))
    #expect(app.saysExactly("Microsoft ended Hasala's access"))
    #expect(await app.tap("mailbox.signInAgain"))
    #expect(await app.wait("mailbox.card", 10) != nil, "the page did not turn connected")
    #expect(!app.exists("mailbox.signInAgain"))
    #expect(await app.tap("mailbox.disconnect", opening: "mailbox.disconnectPage"))
    #expect(app.saysExactly("Hasala stops reading maya.k@example.com and deletes its sign-in from this iPhone."))
    #expect(app.label("mailbox.disconnect.permissions")?.contains("account.live.com/consent/Manage") == true)
    #expect(app.label("mailbox.disconnect.keep")?.contains("Keep the 12 transactions") == true)
    #expect(app.element("mailbox.disconnect.keep")?.isSelected == true, "Keep is not the default")
    #expect(app.label("mailbox.disconnect.remove")?.contains("Remove the 12 transactions") == true)
    #expect(await app.tap("mailbox.disconnect.confirm"))
    #expect(await app.until(10) { app.label("bankAlerts.mailbox.outlook-1")?.contains("Off since 10 Oct") == true })
    #expect(await app.until { app.toast == "Outlook disconnected. Past transactions stay." }, "\(app.toast ?? "")")
  }

  /// Disconnecting can remove the mailbox's transactions instead, and says how many.
  @Test func disconnectCanRemoveTheTransactions() async throws {
    let gmail = try HostedApp(scenario: "passkeyUser", screen: "bankAlerts.oneGmail")
    defer { gmail.close() }
    #expect(await gmail.tap("bankAlerts.mailbox.gmail-1", opening: "mailbox.card"))
    #expect(await gmail.tap("mailbox.disconnect", opening: "mailbox.disconnectPage"))
    #expect(gmail.label("mailbox.disconnect.keep")?.contains("Keep the 42 transactions") == true)
    #expect(gmail.element("mailbox.disconnect.keep")?.isSelected == true, "Keep is not the default")
    #expect(gmail.says("with the 3 you changed"))
    #expect(gmail.label("mailbox.disconnect.permissions")?.contains("Check Google's permissions") == true)
    #expect(await gmail.tap("mailbox.disconnect.remove"))
    #expect(await gmail.until { gmail.element("mailbox.disconnect.remove")?.isSelected == true })
    #expect(await gmail.tap("mailbox.disconnect.confirm"))
    #expect(await gmail.until { gmail.toast == "Gmail disconnected. 42 transactions removed." }, "\(gmail.toast ?? "")")
    #expect(await gmail.until { gmail.label("bankAlerts.mailbox.gmail-1")?.contains("Off since 10 Oct") == true })
  }

  /// "Not your email?" goes back to the choice of providers.
  @Test func notYourEmailOpensTheProviders() async throws {
    let app = try HostedApp(scenario: nil, screen: "mail.profile.gmail")
    defer { app.close() }
    #expect(await app.wait(label: "mail.notYours", "Not your email? Choose a different email"))
    #expect(await app.tap("mail.notYours", opening: "mail.choose.gmail"))
  }
}
