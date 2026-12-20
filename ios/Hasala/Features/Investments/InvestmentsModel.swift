import Foundation
import HasalaDesign
import HasalaModels
import Observation

/// The one line under the page's hero.
nonisolated struct InvestmentsPageNote: Equatable {
  enum Action: Equatable {
    /// Open the holding the note is about.
    case holding(HoldingID)
    /// Fetch the broker's report again.
    case retry
    /// Open the connect sheet: the token or the query needs fixing.
    case fixBroker
  }

  var text: String
  var icon: HIcon
  var action: Action

  /// A failed sync is marked: the figures may be old. A holding checked long ago is a quieter line.
  var marked: Bool {
    switch action {
    case .retry, .fixBroker: true
    case .holding: false
    }
  }
}

/// The read model of the Investments page and of every holding's page, made again only when the ledger
/// changes.
@MainActor
@Observable
final class InvestmentsViewModel {
  private let app: AppModel
  @ObservationIgnored private var memo = Memo<Int, InvestmentsSnapshot>()
  /// The wall clock, for "Last synced 3 days ago".
  @ObservationIgnored var clock: @MainActor () -> Date = { Date() }
  var splitKind: InvestmentSplitKind = .type

  init(app: AppModel) { self.app = app }

  var snapshot: InvestmentsSnapshot {
    memo.value(for: app.store.revision) { InvestmentsEngine.snapshot(app.store.state, now: app.store.now) }
  }

  var hidden: Bool { app.amountsHidden }

  /// The split the switch shows.
  var split: InvestmentSplit? { snapshot.split(splitKind) ?? snapshot.splits.first }

  /// "Where it is" answers nothing while every way of splitting gives one part at 100%.
  var showsSplit: Bool { snapshot.splits.contains { $0.parts.count > 1 } }

  /// False where there is no broker link, and then nothing offers one.
  var offersBroker: Bool { app.brokers != nil }
  var sync: BrokerSyncState? { app.brokers?.sync }
  var isSyncing: Bool { sync?.isSyncing == true }
  var brokerName: String { snapshot.connections.first?.label ?? BrokerCopy.name }

  /// A failed sync comes first: the figures may be old. Then the holding checked longest ago.
  var note: InvestmentsPageNote? {
    if let sync, sync.isConnected, let failure = sync.failure {
      let last = sync.lastSynced.map { RelativeTime.ago($0, now: clock()) }
      return InvestmentsPageNote(
        text: failure.note(brokerName, lastSynced: last), icon: .alert, action: failure.stops ? .fixBroker : .retry)
    }
    if let stale = snapshot.note {
      return InvestmentsPageNote(text: stale.text, icon: .clock, action: .holding(stale.holding))
    }
    return nil
  }

  /// "2 futures or CFD positions aren't counted.", while the connection this iPhone fetched for is live.
  var leftOutLine: String? {
    guard let sync, sync.isConnected, !snapshot.connections.isEmpty else { return nil }
    return BrokerCopy.leftOut(sync.leftOut)
  }

  /// Tries the broker again. Says so when it worked; a failure stays in the note.
  func retrySync() async {
    guard let brokers = app.brokers else { return }
    await brokers.refresh()
    if brokers.sync.failure == nil { app.say(BrokerCopy.refreshed) }
  }

  /// A holding's row detail, with the words that say it is left out of the totals. Hidden, its share count
  /// goes with the amounts.
  static func detail(_ row: HoldingRowModel, hidden: Bool = false) -> String {
    let detail = row.detail(hidden: hidden)
    guard row.notCounted else { return detail }
    return detail.isEmpty ? "Not counted" : detail + " · not counted"
  }
}
