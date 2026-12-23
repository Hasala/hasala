import Foundation

/// What the iPhone sends to the dashboard its owner runs: every sorted transaction, all of them each time. The
/// dashboard reads the same format (`scripts/hasala-format.js` there), so a change here is a change there too.
/// docs/decisions/dashboard-export.md says what is sent, what never is, and why.
public struct DashboardExport: Hashable, Sendable, Encodable {
  public enum Kind: String, Hashable, Sendable, Encodable {
    case income
    case spending
    /// Spending in a project that is kept out of the plan. Hasala leaves it out of its own total.
    case project
  }

  /// One transaction, or one part of a split one.
  public struct Line: Hashable, Sendable, Encodable {
    /// The day Hasala shows for it, `yyyy-MM-dd`.
    public var date: String
    public var kind: Kind
    /// Fils. Income and spending are both positive; a refund is negative spending.
    public var amount: Int64
    public var merchant: String
    public var category: String
    /// Not in the document when there is none, or when its name is only a number.
    public var account: String?
  }

  public let format = "hasala.transactions"
  public let version = 1
  /// UTC, in whole seconds.
  public var sentAt: String
  public var currency: String
  /// Rows in Review, also the ones skipped for today. They stay on the iPhone until they are sorted.
  public var waiting: Int
  /// Sorted rows that are missing from the list, whole or in part, only because they have no exchange rate yet.
  public var notCounted: Int
  /// Oldest first.
  public var transactions: [Line]

  public init(_ state: LedgerState, sentAt: Date) {
    let rows = state.txns.filter { !$0.isSample }
    let sorted = rows.filter { !$0.inReview }.sorted { a, b in
      a.postedAt == b.postedAt ? a.id < b.id : a.postedAt < b.postedAt
    }
    self.sentAt = sentAt.ISO8601Format()
    currency = Money.home
    waiting = rows.count - sorted.count
    notCounted = sorted.count(where: { t in
      Self.parts(t.withAnyRate, in: state).count > Self.parts(t, in: state).count
    })
    transactions = sorted.flatMap { t in
      Self.parts(t, in: state).map { part in
        Line(
          date: CSVExport.date(t.postedAt.date), kind: part.kind, amount: part.amount,
          merchant: Self.name(t.merchant.withoutNumbers) ?? MerchantName.unknown,
          category: part.category.flatMap { Self.name($0.name) } ?? "Uncategorized",
          account: state.account(t.accountID).flatMap { Self.name($0.shortName.withoutNumbers) })
      }
    }
  }

  /// The document as the dashboard reads it: sorted keys, slashes as they are.
  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }

  /// The same bytes without the time, to tell whether anything changed since the last send.
  public func content() throws -> Data {
    var timeless = self
    timeless.sentAt = ""
    return try timeless.encoded()
  }

  /// What a row is on the dashboard: one entry for each part that counts, and none for a row that Hasala counts
  /// neither as spending nor as income. The rules are Hasala's own, so a month adds up to the same there and here.
  private static func parts(_ t: Txn, in s: LedgerState) -> [(kind: Kind, amount: Int64, category: Category?)] {
    var out: [(kind: Kind, amount: Int64, category: Category?)] = []
    for line in InsightsEngine.lines(s, of: [t]) {
      switch line.kind {
      case .spent: out.append((.spending, line.minor, s.category(line.categoryID)))
      case .income: out.append((.income, line.minor, s.category(line.categoryID)))
      case .saved: break
      }
    }
    if Spending.carvedOut(t, in: s) != nil {
      out += Spending.measured(t, in: s).map { (.project, $0.minor, $0.category) }
    }
    return out.filter { $0.amount != 0 }
  }

  /// A name the dashboard takes, or nil if there is nothing to read in it. One name that is blank or longer than
  /// 500 UTF-16 units makes the dashboard refuse the whole list, so a long one is cut, between two characters.
  /// JavaScript counts more as blank than `trimmedSpaces` does, such as U+00A0 and U+FEFF.
  private static func name(_ text: String) -> String? {
    var name = String(text.trimmedSpaces.prefix(500))
    while name.utf16.count > 500 { name.removeLast() }
    let isBlank = name.unicodeScalars.allSatisfy {
      $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint
    }
    return isBlank ? nil : name
  }
}

extension Txn {
  /// The row as if every amount without an exchange rate had one, to ask whether it would count then.
  fileprivate var withAnyRate: Txn {
    var t = self
    t.homeMinor = homeMinor ?? amount.minor.signum()
    for i in splits.indices { t.splits[i].homeMinor = splits[i].homeMinor ?? splits[i].amount.minor.signum() }
    return t
  }
}

extension String {
  /// Without card and account numbers. Whatever stands between two words goes if it holds four digits or more, also
  /// in groups or behind a mask: `···0002`, `0000 0002`, `012XXX34XXX56`, `012***34`. A shorter number stays: `24/7`.
  fileprivate var withoutNumbers: String {
    var out = ""
    var gap = ""
    var word = ""
    func endGap() {
      let digits = gap.unicodeScalars.count(where: { $0.properties.numericType != nil })
      out += digits < 4 ? gap : " "
      gap = ""
    }
    func endWord() {
      // Letters that are only X are how many banks mask a number, so they go with it.
      if word.allSatisfy({ $0 == "X" || $0 == "x" }) {
        gap += word
      } else {
        endGap()
        out += word
      }
      word = ""
    }
    for c in self {
      if c.isLetter {
        word.append(c)
      } else {
        endWord()
        gap.append(c)
      }
    }
    endWord()
    endGap()
    return out
  }
}
