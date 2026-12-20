import HasalaModels
import Testing

@testable import Hasala

/// Bank mail and texts Hasala could not read, and mail that may repeat a text: how Review, the bell
/// and the lists name them, and what dismissing, pasting and adding by hand do.
@MainActor
@Suite("Review · unread mail and texts", .serialized)
struct UnreadScreenContractTests {
  /// Unread emails count on the bell and Review; the list names each, dismisses with undo, and adds by hand.
  @Test func unreadEmailsAreCountedListedDismissedAndAddedByHand() async throws {
    let app = try HostedApp(scenario: "mayaUnreadMail")
    defer { app.close() }
    #expect(await app.wait(label: "header.notifications", "Notifications, 4 need a look"))
    #expect(await app.tap("header.notifications", opening: "bell.row.unread"))
    #expect(app.label("bell.row.unread")?.contains("2 bank emails we couldn't read") == true, "\(app.label("bell.row.unread") ?? "")")
    #expect(await app.tap("bell.row.unread", opening: "unread.intro"), "the bell did not open the list")
    #expect(app.router.tab == .review)
    app.router.review.removeAll()

    let line = try #require(await app.wait("review.tab.unreadable"))
    #expect(line.label.contains("3 bank emails we couldn't read"), "\(line.label)")
    #expect(await app.wait(label: "review.position", "1 of 6"))
    #expect(await app.tap("review.tab.unreadable", opening: "unread.row.unread-gmail"))
    #expect(app.exists("unread.row.unread-outlook"))
    #expect(app.says("Received Fri 9 Oct · in Gmail"))
    #expect(app.label("unread.notDownloaded")?.contains("1 more email couldn't be downloaded.") == true)
    #expect(app.words.contains { $0.hasPrefix("DIB email") })
    #expect(app.words.contains { $0.hasPrefix("Bank email") })

    #expect(await app.tap("unread.dismiss.unread-gmail"))
    #expect(await app.waitGone("unread.row.unread-gmail"))
    #expect(app.app.toast?.title == "Dismissed")
    app.app.toastAction()
    #expect(await app.wait("unread.row.unread-gmail") != nil, "Undo did not bring it back")

    #expect(await app.tap("unread.add.unread-gmail", opening: "add.amount"))
    #expect(app.label("add.account")?.contains("DIB card") == true, "\(app.label("add.account") ?? "")")
    #expect(await app.tap("add.close"))
    #expect(await app.waitGone("add.amount"))
    #expect(app.exists("unread.row.unread-gmail"))

    #expect(await app.tap("unread.add.unread-outlook", opening: "add.amount"))
    for key in ["1", "2", "0"] { #expect(await app.tap("keypad.\(key)")) }
    #expect(await app.type("add.merchant", "Transfer to a friend"))
    await app.endEditing()
    #expect(await app.tap("add.category", opening: "addCategory.transfer"))
    #expect(await app.tap("addCategory.transfer"))
    #expect(await app.tap("add.save"))
    #expect(await app.waitGone("add.amount"))
    #expect(await app.waitGone("unread.row.unread-outlook"))
    #expect(app.exists("unread.row.unread-gmail"))

    #expect(await app.tap("unread.dismiss.unread-gmail"))
    #expect(await app.waitGone("unread.row.unread-gmail"))
    #expect(app.exists("unread.notDownloaded"))
    #expect(!app.exists("unread.intro"))
    app.router.review.removeAll()
    let rest = try #require(await app.wait("review.tab.unreadable"))
    #expect(rest.label.contains("1 bank email we couldn't read"), "\(rest.label)")
    #expect(rest.isButton)
    #expect(await app.tap("review.tab.unreadable", opening: "add.amount"))
    #expect(await app.tap("add.close"))
    #expect(await app.waitGone("add.amount"))
  }

  /// Maya's ledger has nothing unread, so Review shows no unread line.
  @Test func theMayaLedgerShowsNoUnreadLine() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait("review.card") != nil)
    #expect(!app.exists("review.tab.unreadable"))
    #expect(!app.exists("review.tab.unreadTexts"))
  }

  /// Unread texts are named on Review; the list pastes, dismisses with undo, and adds by hand on the text's account.
  @Test func unreadTextsAreListedPastedDismissedAndAddedByHand() async throws {
    let app = try HostedApp(scenario: "mayaTexts")
    defer { app.close() }
    await app.show(.review)
    let line = try #require(await app.wait("review.tab.unreadTexts"))
    #expect(line.label.contains("2 bank texts we couldn't read"), "\(line.label)")
    #expect(!app.exists("review.tab.unreadable"))
    #expect(await app.tap("review.tab.unreadTexts", opening: "unreadTexts.body.unread-text-dib"))
    #expect(app.label("unreadTexts.body.unread-text-dib") == "Copy it from Messages and paste it here, or add the payment yourself.")
    #expect(app.says("Received Thu 8 Oct, 19:12"))
    #expect(app.words.contains { $0.hasPrefix("Text from DIB") })

    #expect(await app.tap("unreadTexts.dismiss.unread-text-other"))
    #expect(await app.waitGone("unreadTexts.row.unread-text-other"))
    #expect(app.app.toast?.title == "Dismissed")
    app.app.toastAction()
    #expect(await app.wait("unreadTexts.row.unread-text-other") != nil, "Undo did not bring it back")

    #expect(await app.tap("unreadTexts.add.unread-text-dib", opening: "add.amount"))
    #expect(app.label("add.account")?.contains("DIB") == true, "\(app.label("add.account") ?? "")")
    #expect(await app.tap("add.close"))
    #expect(await app.waitGone("add.amount"))

    let paste = try HostedApp(scenario: "mayaTexts")
    defer { paste.close() }
    await paste.show(.review)
    #expect(await paste.tap("review.tab.unreadTexts", opening: "unreadTexts.paste.unread-text-dib"))
    #expect(await paste.tap("unreadTexts.paste.unread-text-dib", opening: "pasteText"))
  }

  /// Mail that may repeat a text names it on the card; Keep the text moves on, About this alert archives.
  @Test func aMailThatMayRepeatATextNamesItAndArchives() async throws {
    let app = try HostedApp(scenario: "mayaTexts", arguments: ["-HasalaReviewStart", "mail-twin"])
    defer { app.close() }
    await app.show(.review)
    let strip = try #require(await app.wait("review.sameText"), "the deck did not open at mail-twin")
    #expect(strip.label == "This may be the same payment as a bank text from DIB on 9 October.")
    #expect(app.exists("review.samePayment") && app.exists("review.keepText"))
    #expect(!app.exists("review.pill.want"), "the pills show over the question")
    #expect(await app.tap("review.keepText"))
    #expect(await app.waitGone("review.sameText"))
    #expect(app.label("review.merchant")?.contains("Sample Grocer") == true)
    #expect(await app.press("review.reason.may_repeat", opening: "reason.archive"))
    #expect(app.label("reason.guidance") == "Not sure? Check your bank app.")
    #expect(app.exists("reason.sort"))
    #expect(await app.tap("reason.archive"))
    #expect(await app.waitGone("reason.archive"))
    #expect(await app.until { app.app.toast?.title == "Archived" })
  }

  /// Keep both, from About this alert or from the transaction, answers the card: the pills come back.
  @Test func keepBothAnswersTheCardWhereverItIsSaid() async throws {
    let app = try HostedApp(scenario: "mayaTexts", arguments: ["-HasalaReviewStart", "mail-twin"])
    await app.show(.review)
    #expect(await app.wait("review.sameText") != nil, "the deck did not open at mail-twin")
    #expect(await app.press("review.reason.may_repeat", opening: "reason.sort"))
    #expect(await app.tap("reason.sort"))
    #expect(await app.waitGone("review.sameText"))
    #expect(await app.wait("review.pill.want") != nil)
    app.close()

    let txn = try HostedApp(scenario: "mayaTexts", arguments: ["-HasalaReviewStart", "mail-twin"])
    defer { txn.close() }
    await txn.show(.activity)
    #expect(await txn.tap("txn.mail-twin", opening: "txn.reviewReason.may_repeat"))
    #expect(await txn.press("txn.reviewReason.may_repeat", opening: "reason.sort"))
    #expect(await txn.tap("reason.sort"))
    #expect(await txn.waitGone("reason.sort"))
    #expect(await txn.tap("txn.close"))
    #expect(await txn.waitGone("txn.close"))
    await txn.show(.review)
    #expect(await txn.wait("review.pill.want") != nil)
    #expect(txn.label("review.merchant")?.contains("Sample Grocer") == true, "\(txn.label("review.merchant") ?? "")")
    #expect(!txn.exists("review.sameText"))
  }

  /// Same payment on the card archives the mail and moves on.
  @Test func samePaymentOnTheCardArchivesIt() async throws {
    let app = try HostedApp(scenario: "mayaTexts", arguments: ["-HasalaReviewStart", "mail-twin"])
    defer { app.close() }
    await app.show(.review)
    #expect(await app.tap("review.samePayment"))
    #expect(await app.until { app.app.toast?.title == "Archived" })
    #expect(app.label("review.merchant")?.contains("Sample Grocer") != true)
  }

  /// A transaction from a text names the bank text as its source and offers no email.
  @Test func aTextRowShowsBankTextAsItsSource() async throws {
    let app = try HostedApp(scenario: "mayaTexts")
    defer { app.close() }
    await app.show(.activity)
    #expect(await app.tap("txn.text-grocer", opening: "txn.source"))
    #expect(app.label("txn.source") == "Bank text from DIB")
    #expect(!app.exists("txn.viewEmail"))
  }
}
