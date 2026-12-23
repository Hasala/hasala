import HasalaModels
import Testing
import UIKit

@testable import Hasala

/// Every screen in `ScreenLaunch.registry`, opened in-process the way `-HasalaScreen` opens it, held
/// to the rules every screen must keep. A screen added to the registry is checked here at once, and
/// the audit fails until it names the anchors it is known by.
///
/// Rules, on every registered screen:
/// - It reaches the state it is registered for: its anchors (identifiers, or `text:` for a label
///   VoiceOver reads) are on screen once it settles.
/// - Every control VoiceOver reaches has a name.
/// - No list says it is empty while the ledger holds what it lists.
/// The release surface's rules (nothing unfinished, no placeholder copy) are ReleaseSurfaceAuditTests',
/// which runs in the Release build of ios/scripts/test-release-surface.sh.
@MainActor
@Suite("Screen catalog · every registered screen keeps the rules", .serialized)
struct ScreenCatalogAuditTests {
  /// What each registered screen is known by: what it shows that its scenario's own start does not.
  /// An identifier, `prefix*` for identifiers that carry an id, or `text:` and words VoiceOver reads.
  static let anchors: [String: [String]] = [
    "welcome.story1": ["stories.progress", "stories.pager"],
    "welcome.story2": ["text:Page 2 of 4"],
    "welcome.story3": ["text:Page 3 of 4"],
    "welcome.story4": ["text:Page 4 of 4"],
    "welcome.whoSees": ["whoSees.sheet", "whoSees.privacy"],
    "welcome.inviteFound": ["stories.inviteFound", "stories.useInvite"],
    "join.invite": ["invite.field", "invite.paste"],
    "join.aboutOpen": ["about.name", "about.email"],
    "join.full": ["about.name", "about.email"],
    "join.inviteNotFound": ["invite.field", "invite.paste"],
    "join.inviteReady": ["inviteReady.card", "inviteReady.create"],
    "join.aboutTyped": ["about.name", "about.email"],
    "join.aboutLink": ["about.name", "about.email"],
    "join.code": ["code.field", "code.changeEmail"],
    "join.codeWrong": ["code.field", "status.error"],
    "join.codeExpired": ["code.field", "status.warning"],
    "join.method": ["code.field", "code.changeEmail"],
    "join.passwordShort": ["code.field", "code.changeEmail"],
    "join.passwordStrong": ["code.field", "code.changeEmail"],
    "phrase.why": ["phrase.start"],
    "phrase.hidden": ["phrase.reveal", "phrase.written"],
    "phrase.revealed": ["method.passkey", "method.password"],
    "phrase.saved": ["phrase.hide", "phrase.grid"],
    "phrase.savedPassword": ["phrase.hide", "phrase.grid"],
    "resume.interrupted": ["resume.start", "resume.signOut"],
    "setup.bank": ["bank.summary", "bank.change"],
    "setup.chooseEmail": ["setup.chooseEmail", "mail.choose.gmail"],
    "setup.source": ["source.texts", "source.email"],
    "setup.texts": ["texts.keepsOnly", "texts.steps"],
    "setup.texts.waiting": ["textsTest.copy", "textsTest.phrase"],
    "setup.texts.works": ["textsTest.received", "textsTest.confirmNote"],
    "setup.texts.nothing": ["textsTest.checklist", "textsTest.watching"],
    "mail.connectGmail": ["bank.summary", "bank.change"],
    "mail.connectOutlook": ["mail.connect.outlook"],
    "mail.permissionMissing": ["mail.error.retry", "mail.error.chooseDifferent"],
    "mail.errorAdmin": ["account.failure", "mail.connect.outlook"],
    "mail.errorCancelled": ["mail.error.retry", "mail.error.chooseDifferent"],
    "mail.connectGmail.review": ["bank.summary", "bank.change"],
    "bankAlerts": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.oneGmail": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.texts": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.texts.waiting": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.texts.paste": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.emailOrTexts": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.emailIgnored": ["bankAlerts.hero", "bankAlerts.status"],
    "mail.disconnectTexts": ["mailbox.disconnectPage", "mailbox.disconnect.keep"],
    "bankAlerts.unlisted": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.none": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.refused": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.refusedReview": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.syncing": ["home.importPill", "bankAlerts.hero"],
    "bankAlerts.signIn": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.signInNoMailbox": ["bankAlerts.hero", "bankAlerts.status"],
    "bankAlerts.signInOtherAddress": ["bankAlerts.hero", "bankAlerts.status"],
    "mail.detailSignInOtherAddress": ["mailbox.signInAgain", "mailbox.details"],
    "mail.add": ["mail.choose", "mail.choose.gmail"],
    "mail.add.signIn": ["mail.choose", "mail.choose.gmail"],
    "mail.add.gmail": ["mail.confirmNote", "mail.connect.gmail"],
    "mail.profile.gmail": ["mail.confirmNote", "mail.connect.gmail"],
    "mail.add.outlook": ["mail.confirmNote", "mail.connect.outlook"],
    "mail.add.errorAdmin": ["mail.confirmNote", "mail.status"],
    "mail.add.errorCancelled": ["mail.error.retry", "mail.error.chooseDifferent"],
    "mail.add.errorNoMailbox": ["mail.error.retry", "mail.error.chooseDifferent"],
    "mail.add.errorNoMailboxGmail": ["mail.error.retry", "mail.error.chooseDifferent"],
    "mail.detail": ["mailbox.card", "mailbox.disconnect"],
    "mail.detailSignIn": ["mailbox.signInAgain", "mailbox.details"],
    "mail.disconnect": ["mailbox.disconnectPage", "mailbox.disconnect.keep"],
    "mail.disconnectGmail": ["mailbox.disconnectPage", "mailbox.disconnect.keep"],
    "mail.disconnected": ["bankAlerts.hero", "bankAlerts.status"],
    "signin": ["signIn.passkey", "orDivider.label"],
    "signin.wrongPassword": ["signIn.passkey", "orDivider.label"],
    "unlock.words": ["unlock.words", "unlock.noWords"],
    "unlock.options": ["unlock.passkey", "unlock.words"],
    "unlock.entry": ["phraseEntry.cellButton.0", "phraseEntry.cellButton.1"],
    "unlock.unlocking": ["unlock.unlocking"],
    "unlock.welcomeBack": ["unlock.addPasskey", "unlock.open"],
    "unlock.honestEnd": ["honest.foundWords", "honest.talk"],
    "forgot.email": ["forgot.email", "forgot.send"],
    "forgot.code": ["code.field", "code.resendWait"],
    "forgot.check": ["code.field", "code.resendWait"],
    "forgot.newPassword": ["code.field", "code.resendWait"],
    "forgot.waiting": ["password.new", "password.confirm"],
    "forgot.locked": ["unlock.words", "unlock.noWords"],
    "approval.sheet": ["home.period", "home.hero.left"],
    "recover.intro": ["recover.afterNote", "recover.start"],
    "recover.words": ["phraseEntry.cellButton.0", "phraseEntry.cellButton.1"],
    "recover.code": ["code.field", "code.resendWait"],
    "recover.method": ["phraseEntry.cellButton.0", "phraseEntry.cellButton.1"],
    "recover.backIn": ["recover.home"],
    "recover.honestEnd": ["honest.foundWords", "honest.talk"],
    "security": ["security.hero", "security.changeEmail"],
    "security.passwordOnly": ["security.hero", "security.changeEmail"],
    "security.removePasskey": ["security.hero", "security.changeEmail"],
    "security.removeDevice": ["security.hero", "security.changeEmail"],
    "security.removeThisIPhone": ["home.uploadsStuck", "home.uploadsStuck.message"],
    "security.signOut": ["security.hero", "security.changeEmail"],
    "security.signOutAll": ["security.hero", "security.changeEmail"],
    "security.viewWords": ["security.hero", "security.changeEmail"],
    "security.lockdown": ["lockdown.signOutAll", "lockdown.talk"],
    "security.delete": ["delete.subtitle", "delete.export"],
    "security.changeEmail": ["security.hero", "security.changeEmail"],
    "security.changeEmailCodes": ["security.hero", "security.changeEmail"],
    "confirm.faceID": ["security.hero", "security.changeEmail"],
    "confirm.password": ["password.new", "password.meter"],
    "confirm.noKey": ["password.new", "password.meter"],
    "frozen": ["frozen.unfreeze", "frozen.leave"],
    "unfreeze": ["unfreeze.passkey", "orDivider.label"],
    "security.frozen": ["frozenBanner.signOut", "frozenBanner.unfreeze"],
    "home": ["home.period", "home.hero.left"],
    "home.insights": ["insights.screen", "insights.period"],
    "home.insights.firstDays": ["insights.screen", "insights.period"],
    "home.hidden": ["text:Amount hidden"],
    "home.notifications": ["bell.sheet", "bell.row.bill.axa"],
    "home.allClear": ["bell.sheet", "bell.allClear"],
    "home.overPace": ["text:Ahead of pace, 884 dirhams 38 fils left"],
    "home.period": ["period.sheet", "period.close"],
    "home.edit": ["home.doneWidgets", "home.editHint"],
    "home.gallery": ["home.doneWidgets", "home.editHint"],
    "home.widgetConfig": ["home.doneWidgets", "home.editHint"],
    "home.noWidgets": ["home.widgetsEmpty"],
    "home.periodRange": ["home.backToThisMonth", "home.hero.months"],
    "home.importing": ["home.importPill"],
    "home.finishSetup": ["home.importPill"],
    "home.finishSetup.words": ["home.importPill", "home.finish.phrase"],
    "home.finishSetup.plan": ["plan.setup", "income.figure"],
    "home.finishSetup.notifications": ["notifications.ask", "hasala.cappedFigure"],
    "home.noAlerts": ["home.period", "home.hero.left"],
    "home.uploadsStuck": ["home.uploadsStuck", "home.uploadsStuck.message"],
    "home.setAside": ["setAside.title", "setAside.message"],
    "home.noAlerts.sheet": ["noAlerts.howTo.enbd", "noAlerts.howTo.dib"],
    "home.noAlerts.found": ["home.period", "home.hero.left"],
    "home.september": ["home.backToThisMonth", "home.hero.notCounted"],
    "home.range": ["home.backToThisMonth", "home.hero.months"],
    "home.allTime": ["home.backToThisMonth", "home.hero.notCounted"],
    "home.sortedForYou": ["home.sortedForYou"],
    "home.sortedForYou.list": ["sortedForYou.batch.*", "sortedForYou.undoAll.*"],
    "home.overBudget": ["text:Over by 2,115 dirhams 62 fils"],
    "activity": ["activity.period", "activity.count"],
    "activity.range": ["activity.period", "activity.backToThisMonth"],
    "activity.txn": ["activity.period", "activity.count"],
    "activity.category": ["activity.period", "activity.count"],
    "activity.split": ["activity.period", "activity.count"],
    "activity.filtered": ["activity.period", "activity.filter.dining"],
    "review": ["review.period", "review.position"],
    "review.texts": ["review.period", "review.position"],
    "review.pasteText": ["review.period", "review.position"],
    "review.pasteText.match": ["review.period", "review.position"],
    "review.pasteText.worst": ["review.period", "review.position"],
    "review.cloudSort": ["review.period", "review.position"],
    "review.unread": ["review.period", "review.position"],
    "review.unread.list": ["unread.intro", "unread.row.unread-gmail"],
    "review.unread.add": ["unread.intro", "unread.row.unread-gmail"],
    "review.range": ["review.period", "review.position"],
    "review.deck": ["review.period", "review.position"],
    "review.pick": ["review.period", "review.position"],
    "review.done": ["review.period", "review.position"],
    "review.copy": ["review.period", "review.position"],
    "review.samePurchase": ["review.period", "review.position"],
    "review.empty": ["review.period", "review.more"],
    "review.importing": ["review.period", "review.position"],
    "review.cloudSort.importing": ["review.period", "review.position"],
    "review.empty.importing": ["review.period", "review.more"],
    "review.unread.importing": ["review.period", "review.position"],
    "review.unread.ask": ["review.period", "review.position"],
    "review.unread.empty": ["review.period", "review.more"],
    "review.sort.deck": ["review.period", "review.position"],
    "review.backlog": ["review.period", "review.position"],
    "review.undoLine": ["review.period", "review.position"],
    "search": ["search.placeholder", "search.ask.dining"],
    "search.results": ["search.top", "search.txn.carrefour"],
    // "Thinking" shows for well under a second; the audit looks after the screen settles.
    "search.ask": ["search.answer", "search.answer.seeAll"],
    "search.ask.coffee": ["search.answer", "search.answer.matched"],
    "search.ask.ready": ["search.placeholder", "search.ask.dining"],
    "search.ask.arabic": ["search.shownFor", "search.top"],
    "plan": ["plan.readyToAssign", "plan.assign"],
    "plan.dining": ["category.hero", "plan.chart"],
    "plan.budget": ["category.hero", "plan.chart"],
    "plan.move": ["category.hero", "plan.chart"],
    "plan.project": ["project.hero", "project.countInPlan"],
    "plan.assign": ["plan.readyToAssign", "plan.assign"],
    "plan.groceries": ["category.hero", "plan.chart"],
    "plan.rent": ["category.hero", "plan.chart"],
    "plan.dining.hidden": ["category.hero", "plan.chart"],
    "plan.projects": ["projects.new", "projects.project.japan"],
    "profile": ["profile.name", "profile.bankAlerts"],
    "profile.signInAgain": ["profile.name", "profile.bankAlerts"],
    "profile.passwordOnly": ["profile.name", "profile.bankAlerts"],
    "profile.hidden": ["profile.name", "profile.bankAlerts"],
    "profile.rules": ["rules.segment", "rule.r-carrefour"],
    "profile.categories": ["rules.segment", "categories.capLine"],
    "profile.rulesLearned": ["rules.segment", "rule.r-carrefour"],
    "profile.categoryNew": ["categoryEditor.name", "categoryEditor.parent"],
    "profile.categoryEdit": ["categoryEditor.name", "categoryEditor.icon.tag"],
    "profile.categoryCustom": ["categoryEditor.name", "categoryEditor.parent"],
    "profile.delete": ["delete.subtitle", "delete.export"],
    "profile.help": ["help.email", "help.support"],
    "profile.bills": ["bills.next14", "bills.next14.estimates"],
    "profile.accounts": ["accounts.netWorth", "accounts.change"],
    "profile.cloudSort": ["profile.name", "profile.bankAlerts"],
    "profile.cloudConsent": ["profile.name", "profile.bankAlerts"],
    "profile.exchangeRates": ["rates.USD", "rates.add"],
    "profile.editName": ["name.field", "name.save"],
    "profile.dashboard": ["dashboard.intro", "dashboard.turnOn"],
    "profile.dashboard.on": ["dashboard.lastSent", "dashboard.sendNow"],
    "profile.dashboard.failed": ["dashboard.error", "dashboard.turnOff"],
    "bills": ["bills.next14", "bills.next14.estimates"],
    "bills.axa": ["bills.detail.name", "bills.detail.axa"],
    "bills.du": ["bills.detail.name", "bills.detail.du"],
    "bills.dewa": ["bills.detail.name", "bills.detail.dewa"],
    "accounts": ["accounts.netWorth", "accounts.change"],
    // Investments. Some page states differ from "investments" only in words (down, sync failed,
    // token expired); their anchors check the page reaches its settled state.
    "investments": ["investments.worth", "investments.split", "investments.row.*"],
    "investments.empty": ["investments.empty", "investments.add"],
    "investments.one": ["investments.worth", "investments.row.holding-1"],
    "investments.hidden": ["investments.worth", "toast"],
    "investments.down": ["investments.worth", "investments.verdict"],
    "investments.noRate": ["investments.notCounted", "investments.group.other"],
    "investments.longNames": ["investments.split.other", "investments.group.other"],
    "investments.closed": ["investments.worth", "investments.closed"],
    "investments.syncFailed": ["investments.worth", "investments.note"],
    "investments.tokenExpired": ["investments.worth", "investments.note"],
    "investments.profile": ["widget.investments", "investments.worth"],
    "investments.nothingHeld": ["investments.closed", "investments.closed.*"],
    "investments.owed": ["investments.worth", "investments.row.ibkr-1:cash:USD"],
    "investments.holding": ["holding.worth", "holding.readOnly"],
    "investments.holding.safe": ["holding.worth", "holding.action.convert"],
    "investments.holding.manual": ["holding.worth", "holding.update"],
    "investments.holding.down": ["holding.worth", "holding.verdict"],
    "investments.holding.sold": ["holding.worth", "holding.event.holding-event-1"],
    "investments.holding.private": ["holding.worth", "holding.action.payout"],
    "investments.holding.cash": ["holding.worth", "holding.event.stmt-ibkr-1:cash:AED"],
    "investments.holding.closed": ["holding.readOnly", "holding.event.holding-event-1"],
    "investments.holding.noRate": ["holding.worth", "holding.notCounted"],
    "investments.holding.hidden": ["holding.worth", "toast"],
    "investments.add": ["investments.add.broker", "investments.add.listed", "investments.add.startup"],
    "investments.add.connected": ["investments.add.listed", "investments.add.close"],
    "investments.edit": ["investments.form.name", "investments.form.save"],
    "investments.update": ["holding.event.amount", "holding.event.save"],
    "investments.update.price": ["holding.event.price", "holding.event.save"],
    "investments.event.buy": ["holding.event.units", "holding.event.amount", "holding.event.save"],
    "investments.event.sell": ["holding.event.units", "holding.event.amount", "holding.event.save"],
    "investments.event.convert": ["holding.event.units", "holding.event.price", "holding.event.save"],
    "investments.event.payout": ["holding.event.closing", "holding.event.amount"],
    "investments.event.writeoff": ["holding.event.closing", "holding.event.undo"],
    "investments.connect": ["investments.connect.token", "investments.connect.submit"],
    "investments.connect.connected": ["investments.connect.status", "investments.connect.refresh"],
    "investments.connect.failed": ["investments.connect.error", "investments.connect.refresh"],
    "investments.connect.expired": ["investments.connect.error", "investments.connect.token"],
  ]

  /// Empty states, each with what must be true of the ledger for it to show.
  static let empties: [String: (LedgerState) -> Bool] = [
    "activity.empty": { $0.txns.isEmpty },
    "budgetPace.empty": { $0.txns.isEmpty },
  ]

  @Test func everyRegisteredScreenHasAnchorsAndEveryAnchorAScreen() {
    let ids = Set(ScreenLaunch.registry.map(\.id))
    for id in ids.sorted() where Self.anchors[id]?.isEmpty != false {
      Issue.record("\(id) has no anchors: add what it shows to ScreenCatalogAuditTests.anchors")
    }
    for id in Self.anchors.keys.sorted() where !ids.contains(id) {
      Issue.record("\(id) is in the anchors but not in ScreenLaunch.registry")
    }
  }

  @Test func everyScreenReachesItsStateNamesItsControlsAndShowsNoFalseEmpty() async throws {
    for screen in ScreenLaunch.registry {
      UIPasteboard.general.items = []
      let app = try HostedApp(scenario: nil, screen: screen.id, reviewOrder: nil)
      await app.settle(2)
      for anchor in Self.anchors[screen.id] ?? [] {
        let shown: Bool
        if anchor.hasPrefix("text:") {
          let text = String(anchor.dropFirst(5))
          shown = await app.until(3) { app.says(text) }
        } else if anchor.hasSuffix("*") {
          shown = await app.until(3) { !app.elements(prefix: String(anchor.dropLast())).isEmpty }
        } else {
          shown = await app.wait(anchor, 3) != nil
        }
        if !shown { Issue.record("\(screen.id) does not show \(anchor)") }
      }
      let unnamed = app.screen.everything.filter { $0.isButton && $0.label.trimmingCharacters(in: .whitespaces).isEmpty }
      if !unnamed.isEmpty {
        // A compact system DatePicker reads, in-process, one inner button with no name right after
        // its date (review.unread.add and every investments entry sheet). Kept visible as a known
        // issue on screens that hold a date picker, rather than exempted.
        let hasDatePicker = app.screen.everything.contains { $0.label == "Date Picker" }
        withKnownIssue("an unnamed inner button of the system date picker", isIntermittent: true) {
          Issue.record("\(screen.id) has \(unnamed.count) control(s) VoiceOver reads with no name: \(unnamed)")
        } when: { hasDatePicker && unnamed.count == 1 }
      }
      for (empty, allowed) in Self.empties where app.exists(empty) && !allowed(app.state) {
        Issue.record("\(screen.id) shows \(empty) while the ledger holds \(app.state.txns.count) transactions")
      }
      app.close()
    }
  }
}
