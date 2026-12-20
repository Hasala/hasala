import Foundation
import Observation

/// The link to a broker's read-only daily report. The screens talk to this and nothing else: the mock
/// imports a made-up statement, and the live one (stage L1) fetches a Flex report and keeps the query id
/// and the token in this iPhone's Keychain.
///
/// Neither value is ever logged or shown again. A failure never clears data: holdings stay as they were
/// and `sync.failure` says what went wrong.
@MainActor
protocol BrokerConnecting: AnyObject, Observable {
  /// What the page shows about the connection and its last sync.
  var sync: BrokerSyncState { get }

  /// Checks the two values with the broker, keeps them on this iPhone and imports the first statement.
  /// Throws a `BrokerFailure` when the broker refuses them or does not answer. Nothing is kept then.
  func connect(queryID: String, token: String) async throws

  /// Fetches a new statement. On failure the holdings stay and `sync.failure` is set.
  func refresh() async

  /// Forgets the query id and the token, and removes the connection's holdings.
  func disconnect() async
}

nonisolated struct BrokerSyncState: Equatable, Sendable {
  /// A query id and a token are kept on this iPhone.
  var isConnected = false
  /// A statement is being fetched right now.
  var isSyncing = false
  /// The fetch is waiting its turn: the broker allows a few requests a minute, and the last fetch used
  /// most of them.
  var isWaiting = false
  /// When a statement last came in.
  var lastSynced: Date?
  /// Why the last sync failed. Nil once one succeeds.
  var failure: BrokerFailure?
  /// How many futures and CFD positions the last statement left out. Their gains and losses settle into
  /// cash, which the cash rows show, so they are not holdings of their own. Kept on the iPhone that
  /// fetched the statement.
  var leftOut = 0
}

/// A field of the broker's report, by the name its query editor gives it and the section it is ticked in.
/// Nothing of a statement: the same two words for everyone.
nonisolated struct BrokerReportField: Equatable, Hashable, Sendable, Codable {
  /// "Cost Basis Money"
  var name: String
  /// "Open Positions"
  var section: String
}

/// Why a broker sync or a first connection failed.
nonisolated enum BrokerFailure: Error, Hashable, Sendable, CaseIterable {
  case tokenExpired
  case tokenInvalid
  case queryInvalid
  case ipRestricted
  /// The broker refused the two values for one of its other documented reasons.
  case refused
  /// The report is still being made.
  case notReady
  case rateLimited
  /// No network, or the broker's servers failed.
  case noAnswer
  /// The report came back in a shape Hasala cannot read. Names the field the query left out, when the
  /// report says which.
  case unreadable(missing: BrokerReportField? = nil)

  static var allCases: [BrokerFailure] {
    [.tokenExpired, .tokenInvalid, .queryInvalid, .ipRestricted, .refused, .notReady, .rateLimited, .noAnswer,
     .unreadable()]
  }

  /// The name the case is kept under between launches. A missing field is kept beside it.
  var name: String {
    switch self {
    case .tokenExpired: "tokenExpired"
    case .tokenInvalid: "tokenInvalid"
    case .queryInvalid: "queryInvalid"
    case .ipRestricted: "ipRestricted"
    case .refused: "refused"
    case .notReady: "notReady"
    case .rateLimited: "rateLimited"
    case .noAnswer: "noAnswer"
    case .unreadable: "unreadable"
    }
  }

  /// The failure kept under `name`, with its field. Nil for a name no case has.
  init?(name: String, missing: BrokerReportField? = nil) {
    guard let found = Self.allCases.first(where: { $0.name == name }) else { return nil }
    self = found == .unreadable() ? .unreadable(missing: missing) : found
  }

  /// The field an unreadable report left out.
  var missing: BrokerReportField? { if case .unreadable(let field) = self { field } else { nil } }

  /// A stop code: trying again cannot help until something is fixed at the broker.
  var stops: Bool {
    switch self {
    case .tokenExpired, .tokenInvalid, .queryInvalid, .ipRestricted, .refused: true
    case .notReady, .rateLimited, .noAnswer, .unreadable: false
    }
  }

  /// What happened and what to do, for the connect sheet.
  func message(_ broker: String = BrokerCopy.name) -> String {
    switch self {
    case .tokenExpired: "That token has expired. Make a new one in Client Portal and paste it here."
    case .tokenInvalid: "\(broker) didn't accept that token. Copy it again from the Flex Web Service page."
    case .queryInvalid: "\(broker) couldn't find that query. Check the Query ID on the Flex Queries page."
    case .ipRestricted: "That token only works from set IP addresses. Remove the IP restriction in Client Portal."
    case .refused: "\(broker) refused those values. Check the Query ID and copy the token again."
    case .notReady: "The report isn't ready yet. Try again in a minute."
    case .rateLimited: "\(broker) is asking for a pause. Try again in a few minutes."
    case .noAnswer: "\(broker) did not answer. Check your connection and try again."
    case .unreadable(let field?): "The report has no \(field.name). Add it to \(field.section) in your Flex Query."
    case .unreadable(nil):
      "The report couldn't be read. Check the query has Open Positions and Cash Report with every field, in XML."
    }
  }

  /// The line for the page's note row. A stop code says what to fix in one sentence; anything else says
  /// what happened and how old the figures are.
  func note(_ broker: String = BrokerCopy.name, lastSynced: String?) -> String {
    let last = lastSynced.map { " Last synced \($0)." } ?? ""
    switch self {
    case .tokenExpired: return "Your \(broker) token has expired, so paste a new one."
    case .tokenInvalid: return "\(broker) refused your token, so paste a new one."
    case .queryInvalid: return "\(broker) can't find your Flex Query, so check its ID."
    case .ipRestricted: return "Your \(broker) token is limited by IP address, so lift that limit."
    case .refused: return "\(broker) refused your query or token, so check both."
    case .notReady: return "The \(broker) report wasn't ready." + last
    case .rateLimited: return "\(broker) asked for a pause." + last
    case .noAnswer: return "\(broker) did not answer." + last
    case .unreadable(let field?): return "The \(broker) report has no \(field.name)." + last
    case .unreadable(nil): return "The \(broker) report couldn't be read." + last
    }
  }
}

nonisolated enum BrokerCopy {
  /// The one broker there is.
  static let name = "Interactive Brokers"
  static let plate = "IB"
  static let connected = "\(name) connected"
  static let refreshed = "\(name) is up to date"
  /// Under the Connect button while a fetch waits its turn.
  static let waiting = "Waiting a minute for \(name)"

  /// "2 futures or CFD positions aren't counted." Nil for none.
  static func leftOut(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? "1 futures or CFD position isn't counted." : "\(count) futures or CFD positions aren't counted."
  }
}
