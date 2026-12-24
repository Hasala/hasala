#if HASALA_MOCKS
  import Foundation
  import Observation

  /// The mock dashboard link: it pretends to send, and nothing leaves the app.
  ///
  /// Only the dashboard's own debug screens and tests set it. Every other mock launch has no dashboard, as every
  /// account but its owner's has none.
  @MainActor
  @Observable
  final class MockDashboardLink: DashboardLinking {
    private(set) var link: DashboardLinkState
    let host = "dashboard.example.com"
    /// What every send and every delete fails with. Nil: they work.
    @ObservationIgnored var failing: DashboardFailure?
    /// How long a send or a delete takes. Zero in tests.
    @ObservationIgnored var delay: Duration = .milliseconds(700)

    init(_ link: DashboardLinkState = DashboardLinkState(), failing: DashboardFailure? = nil) {
      self.link = link
      self.failing = failing
    }

    /// Turned on. The last send that worked was two hours ago, or three days ago when sends fail.
    static func on(failing: DashboardFailure? = nil) -> MockDashboardLink {
      let hours: Double = failing == nil ? 2 : 72
      var link = sent(at: Date().addingTimeInterval(-hours * 3600))
      link.failure = failing
      return MockDashboardLink(link, failing: failing)
    }

    private static func sent(at time: Date) -> DashboardLinkState {
      DashboardLinkState(isOn: true, lastSent: time, sent: 1_204, waiting: 6)
    }

    private func request() async {
      link.isBusy = true
      if delay > .zero { try? await Task.sleep(for: delay) }
    }

    func turnOn() async throws {
      await request()
      link.isBusy = false
      if let failing { throw failing }
      link = Self.sent(at: Date())
    }

    func sendNow() async {
      await request()
      // Turned off in the meantime: the delete says how this ends.
      guard link.isOn else { return }
      link.isBusy = false
      if let failing { link.failure = failing } else { link = Self.sent(at: Date()) }
    }

    func turnOff() async {
      link.isOn = false
      await request()
      link = DashboardLinkState(failure: failing, leftBehind: failing != nil)
    }
  }
#endif
