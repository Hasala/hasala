import HasalaModels
import Testing

@testable import Hasala

/// Review's Cloudflare AI ask, the import row and Profile's cloud suggestions, as the screens offer them.
/// CloudSortDeckTests owns the sorting rules.
@MainActor
@Suite("Cloud sort · the ask, the import row, Profile", .serialized)
struct CloudSortScreenContractTests {
  static func phase(_ phase: String?) -> [String] { phase.map { ["-HasalaCloudSortPhase", $0] } ?? [] }

  /// Review asks once over the queue; its sheet says only the merchant name goes, and Turn on answers it.
  @Test func reviewAsksOnceAndTurnOnAnswersIt() async throws {
    let app = try HostedApp(scenario: nil, screen: "review.cloudSort")
    defer { app.close() }
    let card = try #require(await app.wait("review.cloudSort", 10))
    #expect(card.label.contains("Sort the rest with Cloudflare AI?"), "\(card.label)")
    #expect(app.exists("review.card"), "the ask hid the queue")
    #expect(await app.tap("review.cloudSort", opening: "sort.turnOn"))
    #expect(app.words.contains { $0.hasPrefix("Only the merchant name, ") })
    #expect(app.words.contains { $0.hasPrefix("What's not sent, The amount, date, card, bank") })
    #expect(app.exists("sort.notNow"))
    #expect(await app.tap("sort.turnOn"))
    #expect(await app.waitGone("review.cloudSort"), "the ask stayed after Turn on")
    #expect(app.exists("review.card"))
  }

  /// Not now leaves it off: no run offered, and not asked again after leaving Review.
  @Test func notNowLeavesItOff() async throws {
    let app = try HostedApp(scenario: nil, screen: "review.cloudSort")
    defer { app.close() }
    #expect(await app.tap("review.cloudSort", opening: "sort.notNow", 10))
    #expect(await app.tap("sort.notNow"))
    #expect(await app.waitGone("review.cloudSort"))
    #expect(app.exists("review.card"))
    #expect(!app.exists("review.sort.card"), "Not now offered a run")
    await app.show(.home)
    #expect(await app.wait("home.hero.left") != nil)
    await app.show(.review)
    #expect(await app.wait("review.card") != nil)
    #expect(!app.exists("review.cloudSort"), "asked again after Not now")
  }

  /// Only one row shows above the stack: the ask comes before the import row, which follows Not now.
  @Test func theAskComesBeforeTheImport() async throws {
    let app = try HostedApp(scenario: nil, screen: "review.cloudSort.importing")
    defer { app.close() }
    #expect(await app.wait("review.cloudSort", 10) != nil)
    #expect(!app.exists("review.slot.importing"), "two rows above the stack")
    #expect(await app.tap("review.cloudSort", opening: "sort.notNow"))
    #expect(await app.tap("sort.notNow"))
    #expect(await app.wait("review.slot.importing") != nil)
    #expect(!app.exists("review.cloudSort"))
  }

  /// While mail is read the import row sits over the queue (and says start sorting), or over the
  /// empty state (and says where they will show); it never invites a run.
  @Test func theImportRowSaysWhatToDoMeanwhile() async throws {
    let queue = try HostedApp(scenario: nil, screen: "review.importing")
    let card = try #require(await queue.wait("review.slot.importing", 10))
    #expect(card.label.hasPrefix("Reading your mail, 312 so far. Start sorting."), "\(card.label)")
    #expect(queue.exists("review.card"), "the import hid the queue")
    #expect(!queue.exists("review.sort.card") && !queue.exists("review.cloudSort"))
    queue.close()
    let empty = try HostedApp(scenario: nil, screen: "review.empty.importing")
    defer { empty.close() }
    let row = try #require(await empty.wait("review.slot.importing", 10))
    #expect(row.label == "Reading your mail, 312 so far. Transactions to sort show up here.")
    #expect(empty.exists("review.done") && !empty.exists("review.card"))
  }

  /// Unread mail is always reachable: as its own row, or in the More menu when the ask or the import
  /// holds the one row above the stack.
  @Test(arguments: [
    ("review.unread.ask", nil, "review.cloudSort", false),
    ("review.unread.importing", nil, "review.slot.importing", false),
    ("review.unread", "running", "review.card", true),
    ("review.unread.empty", nil, "review.done", true),
  ] as [(String, String?, String, Bool)])
  func unreadMailIsReachableWhateverShowsAboveTheStack(_ c: (String, String?, String, Bool)) async throws {
    let (screen, phase, slot, asRow) = c
    let app = try HostedApp(scenario: nil, screen: screen, arguments: Self.phase(phase))
    defer { app.close() }
    #expect(await app.wait(slot, 10) != nil)
    if asRow {
      #expect(app.label("review.tab.unreadable")?.contains("bank emails we couldn't read") == true)
    } else {
      #expect(!app.exists("review.tab.unreadable"), "two rows above the stack")
      #expect(app.exists("review.more"))
      // The menu's items are system menu rows; the menu lists what ReviewDoors offers.
      #expect(ReviewDoors(app: app.graph.app).unreadMail > 0, "the More menu has no unread mail line")
    }
  }

  /// Whatever the background stage is doing, the maya queue shows no sorting card, ask or button.
  @Test(arguments: ["off", "running", "busy", "done"])
  func noSortingCardShowsWhateverTheStageIsDoing(_ phase: String) async throws {
    let app = try HostedApp(arguments: Self.phase(phase))
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait("review.card") != nil)
    #expect(!app.exists("review.sort.card") && !app.exists("review.cloudSort"))
    for words in ["Sorting with Cloudflare AI", "Sort with Cloudflare AI", "Check suggestions"] {
      #expect(!app.saysExactly(words), "\(phase): \(words)")
    }
  }

  /// While Cloudflare sorts, the deck still deals every card once, holding none back.
  @Test func theDeckHoldsNoCardBackWhileCloudflareSorts() async throws {
    let app = try HostedApp(arguments: Self.phase("running"))
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait("review.card") != nil)
    #expect(!app.exists("review.waitingForCloud"))
    var merchants: Set<String> = []
    for i in 0..<6 {
      #expect(await app.wait(label: "review.position", "\(i + 1) of 6"), "\(app.label("review.position") ?? "")")
      let merchant = (app.label("review.merchant") ?? "").components(separatedBy: ", ")[0]
      #expect(merchants.insert(merchant).inserted, "card \(i + 1) shows \(merchant) again")
      #expect(await app.tap("review.skip"))
    }
    #expect(await app.wait("review.done") != nil)
  }

  /// Profile sends Cloudflare's sorting back to Review after asking, and the row leaves.
  @Test func profileSendsCloudflaresSortingBack() async throws {
    let app = try HostedApp(scenario: nil, screen: "profile.cloudSort")
    defer { app.close() }
    #expect(await app.wait("profile.cloudSendBack", 10) != nil)
    #expect(!app.exists("profile.cloudLastSort"))
    #expect(await app.tap("profile.cloudSendBack"))
    #expect(await app.wait(text: "Send 104 payments back to Review?"))
    #expect(await app.tap(label: "Send back"))
    #expect(await app.wait(text: "Sent 104 payments back to Review"))
    #expect(await app.waitGone("profile.cloudSendBack"))
  }

  /// Turning merchant suggestions on goes through its sheet and offers no sort, in Profile or Review.
  @Test func turningSuggestionsOnOffersNothingMore() async throws {
    let app = try HostedApp(scenario: nil, screen: "profile.cloudSort", arguments: Self.phase("idle"))
    defer { app.close() }
    let toggle = try #require(await app.wait("profile.merchantSuggestions", 10))
    if toggle.value == "1" {
      #expect(await app.tap("profile.merchantSuggestions"))
      #expect(await app.until { app.element("profile.merchantSuggestions")?.value == "0" })
    }
    #expect(await app.tap("profile.merchantSuggestions", opening: "merchantSuggestions.turnOn"))
    #expect(await app.tap("merchantSuggestions.turnOn"))
    #expect(await app.waitGone("merchantSuggestions.sheet"))
    #expect(await app.until { app.element("profile.merchantSuggestions")?.value == "1" })
    await app.pause(1)
    #expect(!app.says("Sort the rest") && !app.says("Sort with Cloudflare AI"), "turning on offered a sort")
    #expect(await app.tap("profile.close"))
    await app.show(.review)
    #expect(await app.wait("review.card") != nil)
    #expect(!app.exists("review.sort.card"))
  }
}
