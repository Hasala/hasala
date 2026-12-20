import Foundation
import HasalaModels
import Testing

@testable import Hasala

/// Your profile and the pages it opens: what each row says and what its controls change. The
/// settings' own rules (the switches' stores, the name check) are unit-tested; these check the
/// screen shows them and its controls reach them.
@MainActor
@Suite("Profile · rows, rules, settings and accounts", .serialized)
struct ProfileScreenContractTests {
  func openProfile(_ app: HostedApp, sourceLocation: SourceLocation = #_sourceLocation) async {
    #expect(await app.tap("header.profile", opening: "profile.name"), sourceLocation: sourceLocation)
  }

  /// The profile's rows say how things stand, and no row is a setting with nothing behind it.
  @Test func theRowsSayHowThingsStand() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    let alerts = try #require(app.element("profile.bankAlerts"))
    #expect(alerts.label.contains("Bank alerts are working") && alerts.isButton, "\(alerts)")
    let bills = try #require(app.label("profile.bills"))
    #expect(bills.hasPrefix("Recurring") && bills.contains("9 tracked · 3 to check"), "\(bills)")
    #expect(!app.words.contains { $0.hasPrefix("Appearance") || $0.hasPrefix("Swipe directions") },
            "Your profile shows a setting with nothing behind it")
    #expect(app.label("profile.buildFooter")?.hasSuffix("End\u{2011}to\u{2011}end encrypted, never sold") == true)
  }

  /// Recurring shows the next 14 days and what is late; tracking a found bill counts on the profile.
  @Test func recurringFromTheProfileTracksAFoundBill() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.tap("profile.bills", opening: "bills.next14"))
    #expect(app.label("bills.next14") == "AED 1,039.15")
    #expect(app.exists("bills.attention.late.axa"))
    #expect(await app.tap("bills.track.apple-bill"))
    #expect(await app.until { app.toast == "Tracking Apple.com/bill" }, "\(app.toast ?? "no toast")")
    app.router.profile.removeAll()
    #expect(await app.until { app.label("profile.bills")?.contains("10 tracked") == true })
  }

  /// Rules list what Always use made; there is no way to add one by hand.
  @Test func rulesComeOnlyFromAlwaysUse() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.tap("profile.rules", opening: "rule.r-carrefour"))
    #expect(app.exists("rules.segment"), "the page shows the Categories segment")
    #expect(!app.exists("rules.add") && !app.saysExactly("Add a rule"), "a rule comes only from Always use it")
  }

  /// A rule learned today says so.
  @Test func aRuleLearnedTodayShowsItsChip() async throws {
    let app = try HostedApp(scenario: nil, screen: "profile.rulesLearned")
    defer { app.close() }
    let row = try #require(await app.wait("rule.learned-lulu"))
    #expect(row.label.contains("learned today"), "\(row.label)")
  }

  /// Choosing a notification level shows on the profile's row.
  @Test func theNotificationLevelShowsOnTheRow() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.tap("profile.notifications", opening: "notifications.everything"))
    #expect(await app.tap("notifications.everything"))
    app.router.profile.removeAll()
    #expect(await app.until { app.element("profile.notifications")?.value == "Everything" },
            "\(app.element("profile.notifications")?.value ?? "")")
  }

  /// With amounts hidden, the profile's figures and a transaction's amount say Amount hidden.
  @Test func hiddenAmountsStayHiddenOnTheProfileAndATransaction() async throws {
    let app = try HostedApp(scenario: "mayaHidden")
    defer { app.close() }
    await openProfile(app)
    #expect(await app.until { app.label("profile.accounts")?.contains("net worth Amount hidden") == true },
            "\(app.label("profile.accounts") ?? "")")
    #expect(app.label("profile.plan")?.contains("Amount hidden") == true)
    #expect(await app.tap("profile.close"))
    #expect(await app.waitGone("profile.name"))
    await app.show(.activity)
    #expect(await app.tap("txn.talabat", opening: "txn.amount"))
    #expect(await app.wait(label: "txn.amount", "Amount hidden"))
  }

  /// A late bill: marking it paid with no payment listed says so and undoes; ending it shows it ended.
  @Test func aLateBillIsMarkedPaidUndoneAndEnded() async throws {
    let app = try HostedApp(scenario: "maya", screen: "bills")
    defer { app.close() }
    #expect(await app.tap("bill.axa", opening: "bills.detail.axa"))
    #expect(app.label("bills.detail.axa")?.contains("550.00") == true)
    #expect(app.saysExactly("3 days past usual") || app.exists("3 days past usual"))
    #expect(await app.tap("bills.detail.paid", opening: "bills.find.notListed"))
    #expect(await app.tap("bills.find.notListed"))
    #expect(await app.until { app.toast == "AXA Insurance marked paid" }, "\(app.toast ?? "")")
    app.app.toastAction()
    #expect(await app.wait("bills.detail.paid") != nil, "Undo brings the late bill back")
    #expect(await app.tap("bills.detail.end", opening: "bills.end.save"))
    #expect(await app.tap("bills.end.save"))
    #expect(await app.until { app.toast == "Ended AXA Insurance" }, "\(app.toast ?? "")")
    #expect(await app.wait("bills.detail.reactivate") != nil, "the page shows it ended")
    app.router.home.removeLast()
    #expect(await app.wait("bills.next14") != nil)
    #expect(!app.exists("bills.attention.late.axa"))
    #expect(app.exists("bills.ended.toggle"))
  }

  /// A price change opens its bill with the new price in words and Accept.
  @Test func aPriceChangeOpensItsBill() async throws {
    let app = try HostedApp(scenario: "maya", screen: "bills")
    defer { app.close() }
    #expect(await app.tap("bills.details.du", opening: "bills.detail.du"))
    #expect(app.exists("bills.detail.accept"))
    // Known bug: BillDetailView's price card passes the bill's current amount (already the new
    // 427.90) as the usual price, so the card reads "from AED 427.90 to AED 427.90. Charged 0
    // dirhams more than usual". The usual price is du's 389.00, so the change is 38.90.
    withKnownIssue("the price card compares the new price with itself") {
      #expect(app.shows("Charged 38.90 more than usual on Mon 5 Oct."),
              "\(app.automationWords.filter { $0.contains("Charged") })")
    }
  }

  /// Accounts: net worth, its change, the chart and each account, including net-worth-only ones.
  @Test func accountsShowNetWorthAndEachAccount() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.tap("profile.accounts", opening: "accounts.netWorth"))
    #expect(app.label("accounts.netWorth") == "AED 227,568.00")
    #expect(app.label("accounts.change")?.contains("plus AED 2,140.00") == true)
    #expect(app.exists("accounts.chart"))
    #expect(app.label("accounts.row.dib")?.contains("minus AED 4,210.50") == true)
    #expect(app.exists("accounts.add"), "Debug shows Add an account")
    #expect(app.label("accounts.row.sarwa")?.contains("Net worth only") == true)
  }

  /// Exchange rates: the pegged USD, adding SAR at its peg, removing its rate, and refusing AED itself.
  @Test func exchangeRatesAddRemoveAndRefuseAED() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.tap("profile.currency", opening: "rates.USD"))
    let usd = try #require(app.element("rates.USD"))
    #expect(usd.value == "3.6725" && usd.label.contains("Pegged rate"), "\(usd)")

    #expect(await app.tap("rates.add", opening: "rate.code"))
    #expect(await app.type("rate.code", "sar"))
    #expect(await app.tap("rate.usePeg"))
    #expect(await app.until { app.element("rate.value")?.value == "0.979333" }, "\(app.element("rate.value")?.value ?? "")")
    #expect(await app.tap("rate.save"))
    #expect(await app.until { app.element("rates.SAR")?.value == "0.979333" })

    #expect(await app.tap("rates.SAR", opening: "rate.remove"))
    #expect(await app.tap("rate.remove"))
    #expect(await app.until { app.label("rates.SAR")?.contains("No rate") == true }, "\(app.label("rates.SAR") ?? "")")

    #expect(await app.tap("rates.add", opening: "rate.code"))
    #expect(await app.type("rate.code", "AED"))
    #expect(await app.type("rate.value", "1"))
    #expect(await app.tap("rate.save"))
    #expect(await app.wait("rate.error") != nil)
  }

  /// The Gravatar switch shows its note and turns the picture off and on.
  @Test func theGravatarSwitchTurnsThePictureOffAndOn() async throws {
    let was = GravatarPreference.shared.isOn
    GravatarPreference.shared.setOn(true)
    defer { GravatarPreference.shared.setOn(was) }
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.wait("profile.gravatar") != nil, "Profile has no Gravatar switch")
    #expect(app.element("profile.gravatar")?.value == "1", "Gravatar starts on")
    #expect(app.exists("profile.gravatar.note"))
    #expect(await app.tap("profile.gravatar"))
    #expect(await app.until { app.element("profile.gravatar")?.value == "0" }, "the switch did not turn off")
    #expect(!GravatarPreference.shared.isOn)
    #expect(app.exists("profile.name"), "the profile closed")
    #expect(await app.tap("profile.gravatar"))
    #expect(await app.until { app.element("profile.gravatar")?.value == "1" }, "the switch did not turn back on")
    #expect(GravatarPreference.shared.isOn)
  }

  /// Cloud suggestions asks before turning on, and only then offers Sort automatically, which asks too.
  @Test func merchantSuggestionsAskBeforeTurningOn() async throws {
    let defaults = UserDefaults.standard
    let keys = [MerchantSuggestionsSetting.key, MerchantSuggestionsSetting.autoSortKey]
    let saved = keys.map { defaults.object(forKey: $0) }
    keys.forEach { defaults.removeObject(forKey: $0) }
    defer { for (k, v) in zip(keys, saved) { if let v { defaults.set(v, forKey: k) } else { defaults.removeObject(forKey: k) } } }

    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.wait("profile.merchantSuggestions") != nil, "Cloud suggestions is missing")
    #expect(app.saysExactly("Cloud suggestions"))
    #expect(app.element("profile.merchantSuggestions")?.value == "0", "Merchant suggestions starts off")
    #expect(!app.exists("profile.merchantAutoSort"), "Sort automatically waits for Merchant suggestions")
    #expect(await app.tap("profile.merchantSuggestions", opening: "merchantSuggestions.sheet"), "turning it on asks first")
    #expect(app.shows("What's not sent"))
    #expect(await app.tap("merchantSuggestions.turnOn"))
    #expect(await app.waitGone("merchantSuggestions.sheet"))
    #expect(await app.until { app.element("profile.merchantSuggestions")?.value == "1" }, "Turn on turns it on")
    let auto = try #require(await app.wait("profile.merchantAutoSort"), "Sort automatically shows now")
    #expect(auto.label.contains("Sort automatically") && auto.value == "0", "\(auto)")
    #expect(await app.tap("profile.merchantAutoSort", opening: "merchantAutoSort.sheet"), "sorting automatically asks first")
    #expect(app.shows("Counted right away"))
    #expect(await app.tap("merchantAutoSort.turnOn"))
    #expect(await app.until { app.element("profile.merchantAutoSort")?.value == "1" }, "Turn on sorts automatically")
    #expect(await app.tap("profile.merchantSuggestions"))
    #expect(await app.waitGone("profile.merchantAutoSort"), "turning suggestions off hides sorting")
    #expect(!app.exists("merchantSuggestions.sheet"), "turning it off asks nothing")
  }

  /// Editing the name: an empty name cannot be saved, a refused one says why, a good one is tidied and shown.
  @Test func changingTheName() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await openProfile(app)
    #expect(await app.tap("profile.editName", opening: "name.field"))
    #expect(await app.type("name.field", "   ", replacing: true))
    #expect(await app.until { app.element("name.save")?.enabled == false }, "Save is on for an empty name")
    #expect(await app.type("name.field", "Maya 42", replacing: true))
    #expect(await app.tap("name.save"))
    #expect(await app.wait("name.error") != nil, "a name with digits was not refused")
    #expect(app.exists("name.field"), "the page closed on a refused name")
    #expect(await app.type("name.field", "  Noor   Haddad ", replacing: true))
    #expect(!app.exists("name.error"), "the error stayed after typing")
    #expect(await app.tap("name.save"))
    #expect(await app.waitGone("name.field"), "the page did not close after saving")
    #expect(await app.wait(label: "profile.name", "Noor Haddad"))
  }
}
