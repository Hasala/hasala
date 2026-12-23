import Foundation
import Testing

@testable import Hasala

/// The address of the owner's own dashboard: what a build takes for one, and that this build has none.
@MainActor
@Suite("Dashboard address")
struct DashboardAddressTests {
  @Test(arguments: [
    "https://dashboard.example.com", "https://dashboard.example.com/", " https://dashboard.example.com ",
    "https://dashboard.example.com:8443",
  ])
  func anHTTPSHostIsAnAddress(_ value: String) {
    #expect(BuildInfo.dashboardURL(value)?.host() == "dashboard.example.com")
  }

  @Test func anythingElseIsNone() {
    for bad: Any? in [
      nil, "", "   ", "$(HASALA_DASHBOARD_URL)", "http://dashboard.example.com", "dashboard.example.com", 42,
      // No host. "https:" is what an xcconfig makes of an address with plain slashes: "//" starts a comment there.
      "https:", "https://", "https:///",
      // More than a host.
      "https://someone@dashboard.example.com", "https://a:b@dashboard.example.com",
      "https://dashboard.example.com?a=b", "https://dashboard.example.com#top", "https://dashboard.example.com/?",
      "https://dashboard.example.com/hasala.json", "https://dashboard.example.com/finance/",
    ] {
      #expect(BuildInfo.dashboardURL(bad) == nil, "\(String(describing: bad)) is taken for an address")
    }
  }

  /// Xcode may drop a key whose setting is empty, so a build without the key has to start as well.
  @Test func theKeyIsOptional() throws {
    var info = Bundle.main.infoDictionary ?? [:]
    info["HasalaDashboardURL"] = nil
    #expect(try BuildInfo(infoDictionary: info).dashboardURL == nil)
    info["HasalaDashboardURL"] = "https://dashboard.example.com"
    #expect(try BuildInfo(infoDictionary: info).dashboardURL?.host() == "dashboard.example.com")
  }

  /// The settings in the repository give no address. Only a Mac with the git-ignored `Local.xcconfig` may have
  /// one, for personal builds, and there this proves nothing.
  @Test(.enabled(if: !DashboardAddressTests.hasLocalSettings, "ios/Config/Local.xcconfig may give this build an address"))
  func thisBuildHasNone() {
    #expect((Bundle.main.object(forInfoDictionaryKey: "HasalaDashboardURL") as? String ?? "").isEmpty)
    #expect(BuildInfo.current.dashboardURL == nil)
  }

  nonisolated private static let hasLocalSettings = FileManager.default.fileExists(
    atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Config/Local.xcconfig").path)
}

/// The dashboard's page over its mock: on, off, and what is left when the dashboard does not answer.
@MainActor
@Suite("Dashboard · the row, on, off and a copy left behind", .serialized)
struct DashboardScreenContractTests {
  private func open(_ screen: String) throws -> (HostedApp, MockDashboardLink) {
    let app = try HostedApp(scenario: nil, screen: screen)
    let link = try #require(app.app.dashboard as? MockDashboardLink)
    link.delay = .zero
    return (app, link)
  }

  /// A build with no address says nothing of a dashboard.
  @Test func profileHasTheRowOnlyWithALink() async throws {
    let app = try HostedApp(scenario: nil, screen: "profile")
    defer { app.close() }
    #expect(await app.wait("profile.currency") != nil)
    #expect(!app.exists("profile.dashboard"))
    app.app.dashboard = MockDashboardLink.on()
    let row = try #require(await app.wait("profile.dashboard"))
    #expect(row.label == "Dashboard" && row.value == "On", "\(row)")
  }

  /// The page says where the transactions go before Turn on, and what Turn off deletes before Turn off.
  @Test func turningOnAndOff() async throws {
    let (app, link) = try open("profile.dashboard")
    defer { app.close() }
    let intro = try #require(await app.wait("dashboard.intro"))
    #expect(intro.label.contains(link.host), "\(intro)")
    #expect(await app.tap("dashboard.turnOn", opening: "dashboard.lastSent"))
    #expect(app.element("dashboard.lastSent")?.value == "just now")
    #expect(app.label("dashboard.turnOffNote") == "Turning off also deletes the copy on \(link.host).")
    #expect(await app.tap("dashboard.turnOff", opening: "dashboard.turnOn"))
    #expect(await app.until { app.toast == "Copy on \(link.host) deleted" }, "\(app.toast ?? "no toast")")
    #expect(!app.exists("dashboard.leftBehind"))
  }

  @Test func turnOffWorksDuringASend() async throws {
    let (app, link) = try open("profile.dashboard.on")
    defer { app.close() }
    link.delay = .seconds(30)
    #expect(await app.tap("dashboard.sendNow"))
    #expect(await app.until { app.element("dashboard.sendNow")?.enabled == false })
    #expect(link.link.isBusy && app.element("dashboard.turnOff")?.enabled == true)
    link.delay = .zero
    #expect(await app.tap("dashboard.turnOff", opening: "dashboard.turnOn"))
    #expect(!link.link.isOn)
  }

  /// The failure says what to do; off is off even so, and the copy can be deleted later.
  @Test func aCopyLeftBehindIsSaidAndDeletedLater() async throws {
    let (app, link) = try open("profile.dashboard.failed")
    defer { app.close() }
    let error = try #require(await app.wait("dashboard.error"))
    #expect(error.label == DashboardFailure.noAnswer.message(host: link.host), "\(error)")
    #expect(await app.tap("dashboard.sendNow"))
    #expect(await app.wait("dashboard.error") != nil && app.toast == nil, "nothing was sent: \(app.toast ?? "")")
    #expect(await app.tap("dashboard.turnOff", opening: "dashboard.deleteCopy"))
    #expect(await app.wait(label: "dashboard.leftBehind", "Sending is off, but \(link.host) may still have a copy."))
    #expect(!link.link.isOn)
    link.failing = nil
    #expect(await app.tap("dashboard.deleteCopy"))
    #expect(await app.waitGone("dashboard.leftBehind"))
    #expect(app.exists("dashboard.turnOn"))
  }
}
