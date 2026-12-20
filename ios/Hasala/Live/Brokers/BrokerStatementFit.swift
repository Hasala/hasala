import CoreDomain
import CorePrimitives
import enum CoreReplay.Grammar
import CoreTime
import Foundation
import HasalaModels

/// Fits a broker's positions to what one `broker_statement` op carries: a key of 40 bytes at most and
/// used once, 60 rows at most, and the whole statement inside the op size cap.
///
/// What does not fit is folded into one row, `other`, worth the sum of what it stands for, so no value is
/// dropped. Everything here is whole numbers: minor units, millionths, and `Int128` for the products.
nonisolated enum BrokerStatementFit {
  /// The key of the row that stands for the positions folded together. No position of the broker's may use it.
  static let otherKey = "other"
  static let otherAsset = "other"
  static let maxPositions = BrokerStatement.maxPositions

  /// A position, with what one unit of its currency is in the statement's base currency, in millionths.
  /// Nil when the report does not say.
  struct Rated: Sendable, Equatable {
    var position: BrokerPosition
    var baseRateMicro: Int64?
  }

  // MARK: Keys

  /// Keys as a statement carries them: 40 bytes at most, none used twice, none the folded row's.
  struct Keys {
    private var taken: Set<String> = [BrokerStatementFit.otherKey]

    /// The key for the broker's own. One that fits is kept as it is, so it stays the same from one
    /// statement to the next. A longer one becomes its first 28 bytes, "~" and the first 11 hex digits of
    /// its SHA-256, and so does one the op cannot carry or that is taken already.
    mutating func key(for raw: String) -> String {
      var key = BrokerStatementFit.fits(raw) ? raw : BrokerStatementFit.shortened(raw)
      if taken.contains(key) { key = BrokerStatementFit.shortened(raw) }
      var turn = 1
      while taken.contains(key) {
        key = BrokerStatementFit.shortened(raw, salt: turn)
        turn += 1
      }
      taken.insert(key)
      return key
    }
  }

  /// A key the op carries as it is: 1 to 40 bytes of printable ASCII with no space at either end. A key
  /// that starts with "cash:" is shortened too, so no position can take the id the page gives a cash row
  /// (`<connection>:cash:<currency>`).
  static func fits(_ key: String) -> Bool { Grammar.isBrokerKey(key) && !key.hasPrefix(cashPrefix) }

  static let cashPrefix = "cash:"

  /// The first 28 bytes of the key's printable ASCII, "~", and the first 11 hex digits of its SHA-256: 40
  /// bytes at most, all of them printable ASCII. `salt` tells apart two keys that would still come out the
  /// same.
  static func shortened(_ raw: String, salt: Int = 0) -> String {
    let hashed = salt == 0 ? raw : "\(raw)\u{1f}\(salt)"
    let digest = Hex.encode(sha256(Data(hashed.utf8))).prefix(11)
    return head(carried(raw), bytes: 28) + "~" + digest
  }

  /// The key's printable ASCII, with no space at its start: what a key may hold, and nothing else changed.
  private static func carried(_ text: String) -> String {
    let kept = text.utf8.filter { $0 >= 0x20 && $0 <= 0x7e }.drop(while: { $0 == 0x20 })
    return String(decoding: kept, as: UTF8.self)
  }

  /// As much of the text as fits in `max` bytes, cut between code points and never inside one.
  static func head(_ text: String, bytes max: Int) -> String {
    var out = String.UnicodeScalarView()
    var used = 0
    for scalar in text.unicodeScalars {
      let width = UTF8.width(scalar)
      if used + width > max { break }
      out.append(scalar)
      used += width
    }
    return String(out)
  }

  // MARK: The op's own spelling

  /// The position as the op spells it: the symbol, the name and the market fitted the way the author fits
  /// them, so the statement on screen is the statement the log holds.
  static func written(_ p: BrokerPosition) -> BrokerPosition? {
    guard let draft = draft(p) else { return nil }
    var out = p
    out.symbol = OpAuthor.brokerSymbol(draft)
    out.name = OpAuthor.brokerName(draft)
    out.market = OpAuthor.brokerMarket(draft)
    return out
  }

  static func draft(_ p: BrokerPosition) -> OpAuthor.BrokerPositionDraft? {
    guard let asset = OpAuthor.BrokerAsset(rawValue: p.asset) else { return nil }
    return OpAuthor.BrokerPositionDraft(
      key: p.key, symbol: p.symbol, name: p.name, market: p.market, asset: asset, currency: p.currency,
      unitsMicro: p.unitsMicro, priceMicro: p.priceMicro, costMinor: p.costMinor)
  }

  /// The statement as the author takes it. Nil for a broker, an asset or a day the op does not know.
  static func draft(_ s: BrokerStatement) -> OpAuthor.BrokerStatementDraft? {
    guard let broker = OpAuthor.Broker(rawValue: s.broker),
      let asOf = CivilDate(year: s.asOf.year, month: s.asOf.month, day: s.asOf.day)
    else { return nil }
    var positions: [OpAuthor.BrokerPositionDraft] = []
    for p in s.positions {
      guard let d = draft(p) else { return nil }
      positions.append(d)
    }
    return OpAuthor.BrokerStatementDraft(
      id: s.id, connection: s.connection, broker: broker, label: s.label, asOf: asOf, base: s.base, positions: positions,
      cash: s.cash.map { OpAuthor.BrokerCashDraft(currency: $0.currency, amountMinor: $0.amountMinor) },
      removed: s.removed)
  }

  /// The bytes the statement takes as an op. Nil when it cannot be authored as it stands.
  static func bytes(_ s: BrokerStatement) -> Int? {
    guard let d = draft(s) else { return nil }
    return try? OpAuthor.brokerStatementBytes(d)
  }

  // MARK: Folding

  /// What one unit of the position's currency is in the base currency, in millionths: the report's rate,
  /// or 1 for the base currency itself. Nil: the position cannot be put in base terms.
  static func rate(_ r: Rated, base: String) -> Int64? {
    if let given = r.baseRateMicro, given > 0 { return given }
    return r.position.currency == base ? FixedPoint.microPerOne : nil
  }

  /// `minor × rateMicro / 10^6`, rounded half up (away from zero for an amount owed).
  static func inBase(_ minor: Int64, rateMicro: Int64) -> Int128 {
    let product = Int128(minor) * Int128(rateMicro)
    let rounded = Int128((product.magnitude + 500_000) / 1_000_000)
    return product < 0 ? -rounded : rounded
  }

  /// How many positions a folded row stands for: the number its name opens with.
  static func otherCount(_ name: String) -> Int? {
    let digits = name.utf8.prefix { $0 >= 0x30 && $0 <= 0x39 }
    return Int(String(decoding: digits, as: UTF8.self))
  }

  static func otherName(_ count: Int) -> String { count == 1 ? "1 other holding" : "\(count) other holdings" }

  /// Keeps every position that cannot be put in base terms and the `keep` largest of the rest by worth in
  /// base terms, whichever way they point, and folds the others into one row: `other`, in the base
  /// currency, one unit priced at their summed worth, with their summed cost.
  ///
  /// The positions keep the report's order, and the folded row comes last. A price is never negative, so a
  /// summed worth below zero (the folded positions are mostly short) is one unit short. Nil when the sums
  /// cannot be held, or when a position that must stay already uses the folded row's key.
  static func folded(_ rated: [Rated], base: String, keeping keep: Int) -> [BrokerPosition]? {
    var rates: [Int: Int64] = [:]
    var worth: [Int: Int128] = [:]
    for (i, r) in rated.enumerated() {
      guard let rate = rate(r, base: base) else { continue }
      rates[i] = rate
      worth[i] = inBase(
        FixedPoint.worthMinor(unitsMicro: r.position.unitsMicro, priceMicro: r.position.priceMicro), rateMicro: rate)
    }
    // A row folded earlier never stays beside a new one: it joins it.
    let earlier = rated.indices.filter { rated[$0].position.key == otherKey && worth[$0] != nil }
    let ranked = rated.indices.filter { worth[$0] != nil && rated[$0].position.key != otherKey }.sorted { a, b in
      let (wa, wb) = (worth[a, default: 0].magnitude, worth[b, default: 0].magnitude)
      return wa != wb ? wa > wb : a < b
    }
    let dropped = ranked.dropFirst(max(0, keep))
    guard !dropped.isEmpty else { return rated.map(\.position) }
    let gone = Set(dropped).union(earlier)

    var count = 0
    var worthSum: Int128 = 0
    var costSum: Int128 = 0
    for i in gone {
      let p = rated[i].position
      count += p.key == otherKey ? (otherCount(p.name) ?? 1) : 1
      worthSum += worth[i, default: 0]
      costSum += inBase(p.costMinor, rateMicro: rates[i, default: FixedPoint.microPerOne])
    }
    let (price, overflow) = worthSum.magnitude.multipliedReportingOverflow(by: 10_000)
    guard !overflow, let priceMicro = Int64(exactly: price), let costMinor = Int64(exactly: costSum) else { return nil }

    var out = rated.indices.filter { !gone.contains($0) }.map { rated[$0].position }
    guard !out.contains(where: { $0.key == otherKey }) else { return nil }
    out.append(
      BrokerPosition(
        key: otherKey, symbol: otherKey, name: otherName(count), asset: otherAsset, currency: base,
        unitsMicro: worthSum < 0 ? -FixedPoint.microPerOne : FixedPoint.microPerOne, priceMicro: priceMicro,
        costMinor: costMinor))
    return out
  }

  /// The positions one op can carry: all of them when they fit; else the largest by worth in base terms,
  /// 59 at most, and one row for the rest. `statement` gives everything else the op holds (its positions
  /// are not read), so the size is the size of the op that will be written.
  ///
  /// Nil when even that does not fit: too many positions that cannot be put in base terms.
  static func fitted(_ rated: [Rated], in statement: BrokerStatement) -> [BrokerPosition]? {
    let base = statement.base
    let foldable = rated.filter { rate($0, base: base) != nil && $0.position.key != otherKey }.count
    var keep = foldable
    while true {
      guard let positions = folded(rated, base: base, keeping: keep) else { return nil }
      var candidate = statement
      candidate.positions = positions
      let over = positions.count - maxPositions
      if over <= 0, let size = bytes(candidate), size <= OpAuthor.maxOpBytes { return positions }
      // A row of its own for one position would save nothing, so the first fold takes two.
      let step = keep >= foldable ? max(over + 1, 2) : max(over, 1)
      guard keep - step >= 0 else { return nil }
      keep -= step
    }
  }
}
