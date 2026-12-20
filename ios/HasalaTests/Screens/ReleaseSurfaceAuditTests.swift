import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Hasala

/// What a TestFlight build shows, checked on every screen in `ScreenLaunch.registry` at once.
///
/// The release surface is decided when the app is compiled (`BuildSurface.showsUnfinished` is false
/// only without DEBUG), so this suite runs only in a Release build of the tests:
/// `ios/scripts/test-release-surface.sh`. In the everyday Debug run it shows as skipped.
///
/// Three rules hold on every screen:
/// 1. No placeholder copy: nothing promises a later build.
/// 2. Personal accounts only: Outlook is offered for personal Microsoft accounts, never work or school.
/// 3. `hidden`: the controls and lines the beta leaves out stay out on the screens a user can reach.
///
/// `offers` is the other side: what the beta gives instead (recovery rather than a reset, the
/// security actions that work), so a gate that hides too much fails as well.
@MainActor
@Suite(
  "Release surface audit", .serialized,
  .enabled(if: !BuildSurface.showsUnfinished, "the release surface exists only in a Release build; run ios/scripts/test-release-surface.sh"))
struct ReleaseSurfaceAuditTests {
  /// Copy that promises something the beta doesn't do yet, matched as whole words ignoring case
  /// ("the code arrives within a minute" is fine; "arrives with the next update" is not).
  static let placeholders = [
    "later build", "coming soon", "coming in a", "in this build", "in this beta", "arrives with", "arrives in", "arrive in",
  ]

  private static let placeholderPattern: NSRegularExpression = {
    let words = placeholders.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    return try! NSRegularExpression(pattern: "\\b(\(words))\\b", options: .caseInsensitive)
  }()

  /// The labels that promise a later build.
  static func promises(_ labels: [String]) -> [String] {
    labels.filter { placeholderPattern.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
  }

  /// Copy that offers a work or school Microsoft account; the beta reads personal Outlook only.
  static let workAccounts = ["work or school", "Work or school", "Microsoft 365", "Entra", "organisation"]

  /// What the beta must not show, per registered screen. An entry is an identifier or an exact label;
  /// `prefix*` is any identifier starting with the prefix; `~words` is any label containing the words.
  static let hidden: [String: [String]] = [
    "home": ["home.seeMonth", "home.sampleData", "Needs you", "See all", "See month", "needsYou.*"],
    "home.notifications": ["bell.row.review", "bell.markAllRead", "Mark all as read", "Earlier", "bell.settings",
                           "Notification settings"],
    "home.allClear": ["Needs a look", "Earlier", "bell.settings", "Notification settings"],
    "home.insights": ["insights.report.inVsSpent", "insights.report.ageOfMoney", "insights.report.yearOnYear"],
    "home.finishSetup": ["done.home", "result.continue"],
    "home.finishSetup.notifications": ["notifications.details"],
    "activity.txn": ["txn.sample", "txn.viewEmail"],
    "review": ["review.viewEmail", "View bank email"],
    "review.deck": ["review.viewEmail", "View bank email"],
    "bankAlerts.texts": ["bankAlerts.requestBank", "bankAlerts.texts.bank.*", "Banks", "~bank isn't listed"],
    "bankAlerts.emailIgnored": ["bankAlerts.useTexts.paste"],
    "bankAlerts.none": ["bankAlerts.unreadable", "~when new mail arrives"],
    "setup.bank": ["setup.chooseEmail", "mail.choose.other", "~our server is told"],
    "mail.connectGmail": ["~our server is told", "~Step 2 of 4"],
    "mail.connectOutlook": ["mail.googleBriefing", "~our server is told"],
    "mail.connectGmail.review": ["~our server is told"],
    "mail.add": ["~Pick another email", "~each one separately", "~Add another Google account"],
    "mail.add.gmail": ["~our server is told", "~Step 2 of 4"],
    "mail.add.outlook": ["mail.workAccount", "~our server is told"],
    "plan": ["Auto-assign"],
    "plan.budget": ["plan.addRule", "Add a rule"],
    "signin.wrongPassword": ["~reset your password"],
    "recover.method": ["recover.password"],
    "unlock.words": ["unlock.passkey"],
    "unlock.honestEnd": ["honest.startFresh", "~Starting fresh", "~add a passkey", "~can show your words"],
    "security": ["security.changeEmail", "security.removePasskey.*", "security.removeDevice.*", "security.newWords",
                 "security.freeze", "security.lockdown", "security.setPassword", "security.changePassword",
                 "security.removePassword"],
    "security.signOutAll": ["~erase"],
    "security.frozen": ["security.frozenTalk", "security.freeze"],
    "phrase.savedPassword": ["~Add Face ID in Profile", "~code we email"],
    "profile": ["profile.notifications", "profile.connectGmail", "profile.faceID", "profile.projects"],
    "accounts": ["accounts.add", "Add an account"],
    "bills": ["bills.remind.*", "bills.allSchedules", "Remind me"],
    "bills.axa": ["bills.detail.remind", "bills.detail.stop"],
    "profile.rules": ["rules.add", "rules.seeAll"],
  ]

  /// What the beta offers in place of what it hides, per registered screen, written as in `hidden`.
  static let offers: [String: [String]] = [
    "welcome.whoSees": ["~Google or Microsoft"],
    "setup.source": ["source.texts", "source.email"],
    "mail.add.gmail": ["~New alerts are checked when you open Hasala"],
    "mail.add.outlook": ["~Outlook: personal Microsoft accounts only."],
    "mail.connectOutlook": ["mail.connect.outlook", "~Outlook: personal Microsoft accounts only."],
    "recover.method": ["recover.choosePasskey", "recover.choosePassword"],
    "home.insights": ["insights.report.netWorth"],
    "home": ["home.insights", "home.editWidgets", "home.addWidget", "header.notifications", "header.search"],
    "home.notifications": ["bell.row.bill.axa", "bell.row.found.apple-bill", "bell.row.price.du"],
    "home.finishSetup.notifications": ["notifications.notNow", "~This beta doesn't send them yet."],
    "home.noAlerts.sheet": ["noAlerts.howTo.enbd", "noAlerts.howTo.dib", "noAlerts.howTo.adib", "noAlerts.checkAgain"],
    "activity.txn": ["txn.rawMerchant"],
    "review": ["review.period", "review.merchant", "review.skip", "review.pill.need", "review.pill.want",
               "review.pill.save", "review.pill.transfer"],
    "review.unread.list": ["unread.add.unread-gmail", "unread.dismiss.unread-gmail"],
    "bankAlerts.texts": ["bankAlerts.texts.automation", "bankAlerts.texts.paste"],
    "bankAlerts.emailIgnored": ["bankAlerts.useTexts", "bankAlerts.useTexts.ignored"],
    "bankAlerts.none": ["bankAlerts.addMailbox"],
    "setup.bank": ["mail.googleBriefing", "mail.change", "bank.change", "mail.connect.gmail",
                   "~View your email messages and settings"],
    "mail.connectGmail.review": ["mail.sample", "mail.connect.gmail"],
    "mail.add": ["mail.choose.gmail", "mail.choose.outlook", "~Your pick replaces the current mailbox."],
    "plan": ["plan.assign"],
    "plan.budget": ["plan.rule.r-talabat", "category.changeBudget"],
    "plan.assign": ["plan.assign"],
    "signin": ["signIn.forgot", "signIn.email", "signIn.password", "signIn.withPassword", "signIn.recover", "signIn.support"],
    "unlock.honestEnd": ["honest.talk", "honest.delete", "~can't show your words"],
    "security": ["security.addPasskey", "security.appLock", "security.viewPhrase", "security.signOut",
                 "security.signOutEverywhere", "security.delete", "security.support"],
    "security.frozen": ["security.unfreeze"],
    "frozen": ["frozen.unfreeze"],
    "profile": ["profile.accounts", "profile.bills", "profile.rules", "profile.plan", "profile.security",
                "profile.bankAlerts"],
    "bills": ["bills.add"],
    "bills.axa": ["bills.detail.paid", "bills.detail.end"],
    "profile.rules": ["rules.segment"],
    "profile.categories": ["categories.add"],
    "profile.exchangeRates": ["rates.add"],
  ]

  @Test("every registered screen keeps to the release surface")
  func everyScreen() async throws {
    for screen in ScreenLaunch.registry { try await audit(screen.id) }
  }

  private func audit(_ id: String) async throws {
    let hosted = try HostedApp(scenario: nil, screen: id, reviewOrder: nil)
    defer { hosted.close() }
    await hosted.settle(2)
    let read = Read(hosted)

    let promises = Self.promises(read.labels)
    #expect(promises.isEmpty, "\(id) promises a later build: \(promises)")
    let work = read.labels.filter { label in Self.workAccounts.contains { label.contains($0) } }
    #expect(work.isEmpty, "\(id) offers a work or school account: \(work)")
    for entry in Self.hidden[id] ?? [] {
      #expect(!read.shows(entry), "\(id) shows \(entry), which the beta leaves out")
    }
    for offer in Self.offers[id] ?? [] {
      #expect(read.shows(offer), "\(id) is missing \(offer)")
    }
  }

  @Test("the tables name only registered screens")
  func tablesNameRegisteredScreens() {
    let registered = Set(ScreenLaunch.registry.map(\.id))
    #expect(Set(Self.hidden.keys).subtracting(registered).isEmpty)
    #expect(Set(Self.offers.keys).subtracting(registered).isEmpty)
  }

  /// Every identifier and label on screen, from both trees: what VoiceOver reads and what XCUITest reads.
  private struct Read {
    var ids: Set<String> = []
    var labels: [String] = []

    init(_ hosted: HostedApp) {
      ids = Set(hosted.screen.everything.map(\.id).filter { !$0.isEmpty })
      labels = hosted.words + hosted.automationWords + (hosted.alertText.map { [$0] } ?? [])
      Self.visit(hosted.screen.window, 0, into: &self)
    }

    func shows(_ entry: String) -> Bool {
      if entry.hasPrefix("~") {
        let words = entry.dropFirst()
        return labels.contains { $0.localizedCaseInsensitiveContains(words) }
      }
      if entry.hasSuffix("*") {
        let prefix = entry.dropLast()
        return ids.contains { $0.hasPrefix(prefix) }
      }
      return ids.contains(entry) || labels.contains(entry)
    }

    private static func visit(_ object: NSObject, _ depth: Int, into read: inout Read) {
      guard depth < 60, (object as? UIView)?.isHidden != true else { return }
      if let id = (object as? UIAccessibilityIdentification)?.accessibilityIdentifier, !id.isEmpty { read.ids.insert(id) }
      for child in children(object) { visit(child, depth + 1, into: &read) }
    }

    private static func children(_ object: NSObject) -> [NSObject] {
      let selector = NSSelectorFromString("automationElements")
      if object.responds(to: selector), let listed = object.perform(selector)?.takeUnretainedValue() as? [NSObject],
        !listed.isEmpty
      {
        return listed
      }
      if let listed = object.accessibilityElements as? [NSObject], !listed.isEmpty { return listed }
      let count = object.accessibilityElementCount()
      if count != NSNotFound, count > 0 { return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject } }
      return (object as? UIView)?.subviews ?? []
    }
  }
}
