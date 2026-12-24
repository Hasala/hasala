import Foundation
import Observation

/// The link to a dashboard its owner runs for themselves. The screens talk to this and nothing else: the
/// mock pretends to send, and the live one (`LiveDashboardLink`) sends the sorted transactions to one
/// address, which is fixed when the app is built and which only its owner's account can open (`DashboardSeal`).
/// Every other account has no link: `AppModel.dashboard` is nil and no screen mentions one.
///
/// `DashboardExport` (HasalaModels) says what is sent. docs/decisions/dashboard-export.md says why.
@MainActor
protocol DashboardLinking: AnyObject, Observable {
  var link: DashboardLinkState { get }
  /// The dashboard's host name: where the screens say the transactions go.
  var host: String { get }

  /// Sends everything once, and stays on only if the dashboard took it. Throws a `DashboardFailure` if not,
  /// and the link stays off.
  func turnOn() async throws

  /// Sends everything now, changed or not. A failure is in `link.failure`; the link stays on.
  func sendNow() async

  /// Stops sending at once, then deletes what the dashboard holds. If the dashboard cannot be reached the link
  /// is off all the same, `link.leftBehind` says that a copy is still there, and calling this again tries again.
  /// If another install is linked there by now, nothing of this one's is left, and `link.failure` says so.
  func turnOff() async
}

nonisolated struct DashboardLinkState: Equatable, Sendable {
  /// Transactions are sent on their own after the ledger changes.
  var isOn = false
  /// A request is on its way: a send or the delete.
  var isBusy = false
  /// When the dashboard last took a send. Nil: never, or not since the link was turned on.
  var lastSent: Date?
  /// How many transactions that send held.
  var sent = 0
  /// How many were waiting in Review at that send. They are not sent until they are sorted.
  var waiting = 0
  /// Why the last send or the delete failed. Nil once one works.
  var failure: DashboardFailure?
  /// The link is off, and the dashboard still holds a copy.
  var leftBehind = false
}

/// Why the dashboard did not take a send or a delete. The raw value is what the iPhone remembers.
nonisolated enum DashboardFailure: String, Error, Hashable, Sendable, Codable, CaseIterable {
  /// No connection, or no answer in time.
  case noAnswer
  /// The dashboard, or the proxy in front of it, doesn't let this iPhone in (401 or 403).
  case notAllowed
  /// The dashboard is linked to another install of Hasala: it knows another key (409).
  case otherKey
  /// The dashboard does not take this document: one of the two is older than the other.
  case notUnderstood
  /// The dashboard failed, or gave an answer that means nothing.
  case dashboardFailed
  /// The key cannot be read or written in this iPhone's Keychain just now.
  case locked
  /// No transaction is sorted yet, so there is nothing to send.
  case nothingToSend

  /// What happened and what to do, in one or two sentences.
  func message(host: String) -> String {
    switch self {
    case .noAnswer: "\(host) didn't answer. Check that this iPhone can reach it, then try again."
    case .notAllowed: "\(host) doesn't let this iPhone in."
    case .otherKey: "\(host) is linked to another install of Hasala. Reset the link there, then try again."
    case .notUnderstood: "\(host) couldn't read what Hasala sent. One of the two needs an update."
    case .dashboardFailed: "\(host) had a problem. Try again later."
    case .locked: "This iPhone's Keychain can't be read just now. Unlock the iPhone and try again."
    case .nothingToSend: "There are no sorted transactions to send yet."
    }
  }
}
