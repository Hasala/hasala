import Foundation
import HasalaModels
import Testing

@testable import Hasala

/// Bank texts: setting up the Shortcuts automation, Bank alerts for a texts account, and pasting a
/// text by hand. What each screen says and where each control leads.
@MainActor
@Suite("Bank texts · set up, Bank alerts and paste", .serialized)
struct BankTextsScreenContractTests {
  /// `-HasalaAutomationLink`: the ready-made automation offered, or none for an empty string.
  func withAutomationLink<T>(_ link: String?, _ body: () async throws -> T) async rethrows -> T {
    let key = "HasalaAutomationLink"
    let old = UserDefaults.standard.string(forKey: key)
    if let link { UserDefaults.standard.set(link, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    defer {
      if let old { UserDefaults.standard.set(old, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }
    return try await body()
  }

  func lane(_ app: HostedApp) -> MockBankTexts? { app.graph.session.services.bankTexts as? MockBankTexts }

  /// The choice preselects nothing; texts skip the bank list, guide, test and land on Home without asking for email.
  @Test func textsSetUpByHandThroughToHome() async throws {
    try await withAutomationLink("") {
      let app = try HostedApp(scenario: "setupTexts")
      defer { app.close() }
      #expect(await app.wait("source.texts") != nil)
      #expect(app.saysExactly("How do your banks reach you?"))
      #expect(app.exists("source.email"))
      #expect(app.element("source.texts")?.isSelected == false && app.element("source.email")?.isSelected == false,
              "a card was preselected")

      #expect(await app.press("source.texts", opening: "texts.steps"))
      #expect(app.saysExactly("Make the automation"))
      #expect(!app.saysExactly("Which banks text you?"), "texts still ask for banks")
      #expect(!app.exists("bank.summary"))
      #expect(app.exists("texts.keepsOnly"), "the privacy line is missing")
      #expect(app.label("texts.anyBank")?.contains("from any bank") == true)
      #expect(app.exists("texts.openShortcuts"))

      #expect(await app.tap("texts.showMeHow", opening: "textsGuide.step6"))
      #expect(await app.tap("textsGuide.done"))
      #expect(await app.tap("texts.toTest", opening: "textsTest.phrase"))
      #expect(app.saysExactly("Send yourself a test"))
      #expect(app.exists("textsTest.skip"))
      #expect(await app.wait("textsTest.received") != nil, "the test text never arrived")
      #expect(app.saysExactly("Your automation works"))
      #expect(await app.tap("textsTest.done"))
      #expect(await app.wait("home.hero.left", 10) != nil, "Home did not open")
      #expect(!app.exists("home.finish.connectEmail"), "Home asked for email after texts")
    }
  }

  /// A ready-made automation leads the set-up, the hand steps stay in the guide, and the test confirms it.
  @Test func aReadyMadeAutomationLeads() async throws {
    try await withAutomationLink("https://www.icloud.com/shortcuts/test") {
      let app = try HostedApp(scenario: "setupTexts")
      defer { app.close() }
      #expect(await app.press("source.texts", opening: "texts.steps"))
      #expect(app.saysExactly("Add the automation"))
      #expect(app.exists("texts.addAutomation"))
      #expect(!app.exists("texts.openShortcuts"), "the hand path leads while a ready-made one is offered")
      #expect(await app.tap("texts.showMeHow", opening: "textsGuide.step6"))
      #expect(app.exists("textsGuide.addAutomation"))
      #expect(await app.tap("textsGuide.done"))
      #expect(await app.tap("texts.toTest", opening: "textsTest.phrase"))
      #expect(await app.wait("textsTest.received") != nil, "the test text never arrived")
      #expect(app.exists("textsTest.confirmNote"), "the confirmation note is missing")
    }
  }

  /// When no test text arrives, a checklist (asking whether a ready-made automation is on) and Skip to Home.
  @Test func nothingArrivedShowsTheChecklistAndSkipGoesHome() async throws {
    try await withAutomationLink("https://www.icloud.com/shortcuts/test") {
      let app = try HostedApp(scenario: nil, screen: "setup.texts.nothing")
      defer { app.close() }
      #expect(await app.wait("textsTest.checklist") != nil, "the checklist is missing")
      #expect(app.says("The automation is on"), "the checklist does not ask whether the automation is on")
    }
    let app = try HostedApp(scenario: nil, screen: "setup.texts.nothing")
    defer { app.close() }
    #expect(await app.wait("textsTest.checklist") != nil)
    #expect(app.saysExactly("Nothing arrived yet"))
    #expect(app.exists("textsTest.again"))
    #expect(await app.tap("textsTest.skip"))
    #expect(await app.wait("home.hero.left", 10) != nil, "Skip did not finish setup")
  }

  /// The automation step can be skipped straight to Home.
  @Test func theAutomationStepCanBeSkipped() async throws {
    let app = try HostedApp(scenario: nil, screen: "setup.texts")
    defer { app.close() }
    #expect(await app.tap("texts.skip"))
    #expect(await app.wait("home.hero.left", 10) != nil, "Skip did not finish setup")
  }

  /// Email from the choice keeps the bank step, without the texts-only line; back returns to the choice.
  @Test func emailFromTheChoiceKeepsTheBankStep() async throws {
    let app = try HostedApp(scenario: "setupTexts")
    defer { app.close() }
    #expect(await app.press("source.email", opening: "bank.summary"))
    #expect(app.saysExactly("Connect your bank alerts"))
    #expect(!app.says("not SMS"), "the email-only line is still there")
    #expect(await app.tap(label: "Back"))
    #expect(await app.wait("source.texts") != nil, "back did not return to the choice")
    #expect(app.exists("source.email"))
  }

  /// A working texts account: status, last run, any bank, no bank list; guide, test and switching to email.
  @Test func bankAlertsForAWorkingTextsAccount() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.texts")
    defer { app.close() }
    let status = try #require(await app.wait("bankAlerts.status"))
    #expect(status.label.contains("Working") && status.label.contains("Last text added 4 min ago"), "\(status.label)")
    #expect(app.label("bankAlerts.texts.automation")?.contains("Ran 4 min ago") == true)
    #expect(app.says("from any bank"), "the any-bank line is missing")
    #expect(!app.elements.contains { $0.id.hasPrefix("bankAlerts.texts.bank.") }, "texts still show a bank list")
    #expect(!app.saysExactly("Banks") && !app.words.contains { $0.localizedCaseInsensitiveContains("bank isn't listed") })
    #expect(!app.exists("bankAlerts.requestBank"), "texts still ask for a bank")
    let skipped = try #require(app.element("bankAlerts.texts.setAside.DIB"), "the skipped-text counts are missing")
    #expect(skipped.label.contains("11 texts skipped in the last 30 days"), "\(skipped.label)")
    #expect(skipped.label.contains("8 one-time codes"), "\(skipped.label)")

    #expect(await app.tap("bankAlerts.texts.showMeHow", opening: "textsGuide.step1"))
    #expect(await app.tap("textsGuide.done"))
    #expect(await app.waitGone("textsGuide.step1"))
    #expect(await app.tap("bankAlerts.texts.test", opening: "textsTest.phrase"))
    #expect(await app.wait("textsTest.received") != nil)
    #expect(await app.tap("textsTest.done"))

    #expect(await app.tap("bankAlerts.texts.useEmail"))
    #expect(await app.waitForAlert("Switch to bank email?"), "the switch alert did not open")
    #expect(app.alert?.message?.contains("Mail that may repeat a text waits in Review") == true, "the overlap sentence is missing")
    #expect(await app.answerAlert("Connect email"))
    #expect(await app.wait("mail.choose.gmail") != nil, "Add a mailbox did not open")
    await app.back()
    #expect(await app.wait("bankAlerts.texts.automation") != nil, "backing out left bank texts")
  }

  /// The privacy row's info tip opens what Hasala keeps of a text.
  @Test func theKeepingTipOpensItsDetail() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.texts")
    defer { app.close() }
    #expect(await app.wait("bankAlerts.status") != nil)
    #expect(await app.tap(label: "About what Hasala keeps"), "the privacy row's info tip is missing")
    #expect(await app.until { app.words.contains { $0.hasPrefix("The text itself is never kept") } }, "the info tip did not open")
  }

  /// Waiting for the first text says so, after a passed test.
  @Test func waitingForTheFirstText() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.texts.waiting")
    defer { app.close() }
    let status = try #require(await app.wait("bankAlerts.status"))
    #expect(status.label.contains("Waiting for your first bank text"), "\(status.label)")
    #expect(app.label("bankAlerts.texts.automation")?.contains("Test passed") == true)
  }

  /// An email account offers bank texts instead; switching asks, disconnects the mailbox and opens the guide.
  @Test func useBankTextsInsteadOfEmail() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.emailOrTexts")
    defer { app.close() }
    #expect(await app.tap("bankAlerts.useTexts"))
    #expect(await app.waitForAlert("Switch to bank texts?"))
    #expect(app.alert?.message?.contains("disconnects your mailbox") == true)
    #expect(await app.answerAlert("Switch to texts"))
    #expect(await app.tap("textsGuide.done", 10), "the guide did not open")
    #expect(await app.until { app.label("bankAlerts.status")?.contains("Waiting for your first bank text") == true },
            "\(app.label("bankAlerts.status") ?? "no status")")
  }

  /// An email account counts the payment texts it ignored and offers to delete the automation.
  @Test func anEmailAccountCountsTheTextsItIgnored() async throws {
    let app = try HostedApp(scenario: nil, screen: "bankAlerts.emailIgnored")
    defer { app.close() }
    let ignored = try #require(await app.wait("bankAlerts.useTexts.ignored"), "the ignored count is missing")
    #expect(ignored.label.contains("3 texts that look like payments were ignored in the last 30 days"), "\(ignored.label)")
    #expect(app.exists("bankAlerts.useTexts.deleteAutomation"), "Delete the automation is missing")
    #expect(app.exists("bankAlerts.useTexts"))
    #expect(app.label("bankAlerts.useTexts.note")?.contains("This account reads bank email, so bank texts aren't added.") == true)
  }

  /// Disconnecting the last mailbox of a texts account says the Shortcuts automation stays on.
  @Test func theLastDisconnectSaysTheAutomationStaysOn() async throws {
    let app = try HostedApp(scenario: nil, screen: "mail.disconnectTexts")
    defer { app.close() }
    #expect(await app.wait("mailbox.disconnectPage", 10) != nil, "the disconnect page did not open")
    let note = try #require(await app.wait("mailbox.disconnect.textsNote"), "the automation sentence is missing")
    #expect(note.label.contains("If your Shortcuts automation is still there"), "\(note.label)")
  }

  /// Pasting a text shows Hasala's reading; Add closes the sheet and Review's More still offers the paste.
  @Test func pasteABankTextFromReview() async throws {
    let app = try HostedApp(scenario: nil, screen: "review.pasteText")
    defer { app.close() }
    #expect(await app.wait("pasteText.read", 10) != nil, "Hasala's reading is missing")
    #expect(app.exists("pasteText.paste"), "the system paste button is missing")
    #expect(app.says("Sample Grocer"))
    #expect(await app.tap("pasteText.add"))
    #expect(await app.waitGone("pasteText"), "the sheet stayed")
    #expect(app.app.offersBankTextPaste, "More has no Paste a bank text")
  }

  /// A paste that may replace an unread text asks: Replace it, or add a new one.
  @Test func aPasteThatMayReplaceAnUnreadTextAsks() async throws {
    let app = try HostedApp(scenario: nil, screen: "review.pasteText.match")
    defer { app.close() }
    #expect(await app.wait("pasteText.match", 10) != nil, "the matching row is missing")
    #expect(app.exists("pasteText.undated"), "the undated note is missing")
    #expect(app.exists("pasteText.addNew"))
    #expect(app.label("pasteText.add") == "Replace it")
    #expect(await app.tap("pasteText.addNew"))
    #expect(await app.waitGone("pasteText"), "the sheet stayed")
  }

  /// After a restart, texts that arrived while locked are announced, and Paste a text opens the paste sheet.
  @Test func theNoticeAfterUnlockOffersPaste() async throws {
    let app = try HostedApp(scenario: "textsWorking")
    defer { app.close() }
    lane(app)?.lockedNotice = 2
    #expect(await app.waitForAlert("Bank texts while locked"), "the notice did not show")
    #expect(app.alert?.message?.contains("2 texts that look like payments arrived after a restart") == true,
            "\(app.alertText ?? "")")
    #expect(await app.answerAlert("Paste a text"))
    #expect(await app.wait("pasteText") != nil, "the paste sheet did not open")
    #expect(app.alert == nil)
  }
}
