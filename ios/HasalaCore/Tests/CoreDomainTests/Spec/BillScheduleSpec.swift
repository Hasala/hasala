import CoreReplay
import CoreTime
import HasalaSpec
import Testing

@testable import CoreDomain

/// The rules of a bill's schedule (`BillScheduleView`), each stated once against a plain reference:
///
/// - The dues are `anchor + k·every` units for every whole `k` (days, weeks, months or years), a month
///   or year step keeping the anchor's day clamped to the month's length (the 31st is the 30th in
///   April, Feb 28 or 29 in February), kept only from `start` through `end`.
/// - `dues(from:through:)` is exactly those in the range; `due(onOrAfter:)` the first at or after a
///   day; `due(before:)` the last strictly before it.
/// - `terms(at:)` are the original terms until the first change, then the last change dated on or
///   before the due. A variable bill has no tolerance.
/// - A pause runs from its `from` (inclusive) to its `until` (exclusive), or forever with no `until`;
///   the open pause is the last one when it has no end.
/// - The half window is 15 days a month, 3 a week, half the days of a daily cadence, 30 a year, times
///   `every`, never over 45.
/// - Tracking starts on the later of `start` and the create's day at the fixed +04:00 offset.
@Suite("Spec: bill schedule")
struct BillScheduleSpec {
  static let base = CivilDate(year: 2026, month: 1, day: 1)!
  static let epoch = CivilDate(year: 1970, month: 1, day: 1)!

  struct Shape: CustomStringConvertible {
    var unit: String
    var every: Int
    var anchor: CivilDate
    var start: CivilDate
    var end: CivilDate?
    var from: CivilDate
    var through: CivilDate
    var probe: CivilDate
    var description: String {
      "\(unit)×\(every) anchor \(anchor.wire) start \(start.wire) end \(end?.wire ?? "-") range \(from.wire)…\(through.wire) probe \(probe.wire)"
    }
  }

  /// Any day near the app's years, one in three a month end or a leap day, where clamping bites.
  nonisolated(unsafe) static let day: Gen<CivilDate> = .oneOf([
    Gen.int(0...1_400).map { base.adding(days: $0)! },
    zip(Gen.int(2024...2030), Gen.int(1...12)).map { CivilMonth(year: $0, month: $1)!.lastDay },
    Gen.element(of: [2024, 2028]).map { CivilDate(year: $0, month: 2, day: 29)! },
  ])

  nonisolated(unsafe) static let shape: Gen<Shape> = Gen.element(of: ["day", "week", "month", "year"]).flatMap { unit in
    zip(zip(Gen.int(1...(unit == "year" ? 3 : 6)), day, day), zip(Gen.int(0...700).optional(), day, Gen.int(0...800)), day).map {
      let ((every, anchor, start), (endGap, from, span), probe) = $0
      return Shape(
        unit: unit, every: every, anchor: anchor, start: start, end: endGap.map { start.adding(days: $0)! }, from: from,
        through: from.adding(days: span)!, probe: probe)
    }
  }

  static func bill(
    _ s: Shape, mode: String = "fixed", amount: Int64 = 5_600, tolerance: Int64? = 200, changes: [BillChange] = [],
    pauses: [BillPause] = [], createdAt: String? = nil
  ) -> CoreReplay.Bill {
    CoreReplay.Bill(
      name: "Bill", keys: ["bill"], direction: "debit", currency: "AED", amountMode: mode, amountMinor: amount,
      toleranceBp: mode == "fixed" ? tolerance : nil, cadence: BillCadence(unit: s.unit, every: Int64(s.every)), anchor: s.anchor.wire,
      start: s.start.wire, end: s.end?.wire, source: "manual", status: s.end == nil ? "active" : "cancelled", changes: changes,
      pauses: pauses, createdAt: createdAt, firstSeq: 1, version: 1)
  }

  /// Every due of the shape up to `horizon`, by plain stepping from the anchor.
  static func reference(_ s: Shape, horizon: CivilDate) -> [CivilDate] {
    func clamp(_ y: Int, _ m: Int, _ d: Int) -> CivilDate {
      CivilDate(year: y, month: m, day: min(d, Civil.daysInMonth(year: Int64(y), month: m)))!
    }
    func due(_ k: Int) -> CivilDate {
      switch s.unit {
      case "day": return s.anchor.adding(days: k * s.every)!
      case "week": return s.anchor.adding(days: 7 * k * s.every)!
      case "year": return clamp(s.anchor.year + k * s.every, s.anchor.month, s.anchor.day)
      default:
        let index = s.anchor.year * 12 + (s.anchor.month - 1) + k * s.every
        return clamp(index / 12, index % 12 + 1, s.anchor.day)
      }
    }
    var k = 0
    while due(k) >= s.start { k -= 1 }
    var out: [CivilDate] = []
    while true {
      let d = due(k)
      k += 1
      if d < s.start { continue }
      if let end = s.end, d > end { break }
      if d > horizon { break }
      out.append(d)
    }
    return out
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("dues, the next due and the last due are the reference stepping from the anchor")
  func dues() throws {
    try forAll(Self.shape, count: 400) { s in
      let v = try #require(BillScheduleView(Self.bill(s)))
      let got = v.dues(from: s.from, through: s.through)
      let want = Self.reference(s, horizon: s.through).filter { $0 >= s.from }
      guard got == want else { throw Wrong(description: "dues \(got.map(\.wire)) want \(want.map(\.wire))") }
      let all = Self.reference(s, horizon: max(s.probe, s.start).adding(days: 2_000)!)
      let next = v.due(onOrAfter: s.probe)
      guard next == all.first(where: { $0 >= s.probe }) else { throw Wrong(description: "due(onOrAfter:) \(next?.wire ?? "nil")") }
      let last = v.due(before: s.probe)
      guard last == all.last(where: { $0 < s.probe }) else { throw Wrong(description: "due(before:) \(last?.wire ?? "nil")") }
      return true
    }
  }

  struct Terms: CustomStringConvertible {
    var original: (mode: String, amount: Int64, tolerance: Int64)
    var changes: [BillChange]
    var pauses: [BillPause]
    var probe: CivilDate
    var description: String { "original \(original) changes \(changes) pauses \(pauses) probe \(probe.wire)" }
  }

  nonisolated(unsafe) static let mode = Gen.element(of: ["fixed", "variable"])
  nonisolated(unsafe) static let terms: Gen<Terms> = {
    let original = zip(mode, Gen.int(1...100_000), Gen.int(0...2_000)).map { (mode: $0, amount: Int64($1), tolerance: Int64($2)) }
    let change = zip(day, mode, zip(Gen.int(1...100_000), Gen.int(0...2_000))).map { d, m, at in
      BillChange(from: d.wire, amountMode: m, amountMinor: Int64(at.0), toleranceBp: m == "fixed" ? Int64(at.1) : nil)
    }
    // Pauses in order, each starting on or after the last one's end, the last maybe open.
    let pauses = zip(day, Gen.int(1...200).optional().array(max: 4)).map { first, gaps -> [BillPause] in
      var out: [BillPause] = []
      var at = first
      for (i, g) in gaps.enumerated() {
        let until = g.map { at.adding(days: $0)! }
        out.append(BillPause(from: at.wire, until: i == gaps.count - 1 ? until?.wire : (until ?? at.adding(days: 30)!).wire))
        at = (until ?? at.adding(days: 30)!).adding(days: i % 2 == 0 ? 0 : 5)!
      }
      return out
    }
    let sortedChanges = change.array(max: 4).map { $0.sorted { $0.from < $1.from } }
    return zip(zip(original, sortedChanges), pauses, day).map { Terms(original: $0.0, changes: $0.1, pauses: $1, probe: $2) }
  }()

  @Test("terms are the last change on or before the due; a pause holds from its start until its end")
  func termsAndPauses() throws {
    try forAll(Self.terms, count: 300) { t in
      let s = Shape(unit: "month", every: 1, anchor: Self.base, start: Self.base, end: nil, from: Self.base, through: Self.base, probe: t.probe)
      let v = try #require(
        BillScheduleView(
          Self.bill(s, mode: t.original.mode, amount: t.original.amount, tolerance: t.original.tolerance, changes: t.changes, pauses: t.pauses)))
      // The generated day, and each boundary the rules turn on and the days either side of it.
      let edges = (t.changes.map(\.from) + t.pauses.map(\.from) + t.pauses.compactMap(\.until)).map { CivilDate(wire: $0)! }
      for probe in [t.probe] + edges.flatMap({ [$0.adding(days: -1)!, $0, $0.adding(days: 1)!] }) {
        let change = t.changes.last { CivilDate(wire: $0.from)! <= probe }
        let mode = change?.amountMode ?? t.original.mode
        let want = BillTerms(
          variable: mode == "variable", amountMinor: change?.amountMinor ?? t.original.amount,
          toleranceBp: mode == "variable" ? 0 : change.map { $0.toleranceBp ?? 0 } ?? t.original.tolerance)
        guard v.terms(at: probe) == want else { throw Wrong(description: "terms at \(probe.wire) \(v.terms(at: probe)) want \(want)") }
        let paused = t.pauses.contains { p in
          CivilDate(wire: p.from)! <= probe && (p.until.map { probe < CivilDate(wire: $0)! } ?? true)
        }
        guard v.isPaused(probe) == paused else { throw Wrong(description: "isPaused at \(probe.wire) \(v.isPaused(probe)) want \(paused)") }
      }
      let open = t.pauses.last.flatMap { $0.until == nil ? CivilDate(wire: $0.from) : nil }
      guard v.openPause?.from == open, v.openPause?.until == nil else { throw Wrong(description: "openPause \(String(describing: v.openPause))") }
      return true
    }
  }

  @Test("the half window and the day tracking starts")
  func windowAndTracking() throws {
    let gen = zip(Self.shape, Gen.int(Int64(1_735_689_600_000)...Int64(1_830_297_600_000)).optional())
    try forAll(gen, count: 300) { s, createdMs in
      let v = try #require(BillScheduleView(Self.bill(s, createdAt: createdMs.map { Instant.iso($0)! })))
      let per = ["day": s.every / 2, "week": 3 * s.every, "month": 15 * s.every, "year": 30 * s.every][s.unit]!
      guard v.halfWindowDays(at: s.probe) == min(per, 45) else { throw Wrong(description: "half window \(v.halfWindowDays(at: s.probe))") }
      // The create's day at +04:00, by plain division of the instant.
      let local = createdMs.map { Self.epoch.adding(days: Int(($0 + 4 * 3_600_000) / 86_400_000))! }
      let want = local.map { max(s.start, $0) } ?? s.start
      guard v.trackingSince == want else { throw Wrong(description: "trackingSince \(v.trackingSince.wire) want \(want.wire)") }
      return true
    }
  }

  @Test("a date that does not parse gives no view")
  func unparsable() {
    let s = Shape(unit: "month", every: 1, anchor: Self.base, start: Self.base, end: nil, from: Self.base, through: Self.base, probe: Self.base)
    var b = Self.bill(s)
    b.anchor = "2026-02-30"
    #expect(BillScheduleView(b) == nil)
    b = Self.bill(s)
    b.start = "x"
    #expect(BillScheduleView(b) == nil)
    b = Self.bill(s)
    b.end = "2026-13-01"
    #expect(BillScheduleView(b) == nil)
    #expect(BillScheduleView(Self.bill(s, changes: [BillChange(from: "soon", amountMode: "fixed", amountMinor: 1, toleranceBp: 0)])) == nil)
    #expect(BillScheduleView(Self.bill(s, pauses: [BillPause(from: "2026-02-01", until: "later")])) == nil)
  }
}
