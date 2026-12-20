import HasalaModels
import HasalaSpec
import Testing

/// The small sums every screen leans on, each checked against the exact answer worked out
/// in wide integers.
@Suite("Spec · money arithmetic")
struct ArithmeticSpec {
  static var fils: Gen<Int64> { .oneOf([Gen<Int64>.int(-5_000_00...5_000_00), Gen<Int64>.int(Int64.min...Int64.max)]) }
  static func clamp(_ x: Int128) -> Int64 { Int64(clamping: x) }

  /// Sums and products never trap: each is the exact answer, clamped to Int64.
  @Test func filsNeverTrapAndClampToTheEdge() throws {
    try forAll(zip(Self.fils.array(max: 6), Self.fils, Self.fils), count: 500) { xs, a, b in
      try same(Fils.sum(xs), Self.clamp(xs.reduce(Int128(0)) { $0 + Int128($1) }), "sum")
      try same(a.plus(b), Self.clamp(Int128(a) + Int128(b)), "plus")
      try same(a.minus(b), Self.clamp(Int128(a) - Int128(b)), "minus")
      try same(a.negated, Self.clamp(-Int128(a)), "negated")
      try same(Fils.mulDiv(a, 1000, b), b == 0 ? 0 : Self.clamp(Int128(a) * 1000 / Int128(b)), "mulDiv")
      return true
    }
  }

  /// A rounded percent is within half a point of the exact one, rounding half away from
  /// zero, and 0 with no whole. A permille is the floor of the share, 0 for nothing.
  @Test func percentsAndPermille() throws {
    try forAll(zip(Self.fils, Gen<Int64>.int(-10...5_000_00)), count: 500) { part, whole in
      let p = Int128(Fils.percentRounded(part, of: whole))
      if whole <= 0 {
        try same(p, 0, "percent of nothing")
      } else if p == Int128(Int64.max) || p == Int128(Int64.min) {
        // Clamped: the exact percent lies at or past the edge.
        try same((Int128(part) * 100 / Int128(whole)).magnitude >= Int128(Int64.max).magnitude, true, "a clamped percent")
      } else {
        // |100·part − p·whole| ≤ whole/2, and a tie goes away from zero.
        let error = Int128(part) * 100 - p * Int128(whole)
        try same(error.magnitude * 2 <= UInt128(whole), true, "percent \(part) of \(whole) is \(p)")
        if error.magnitude * 2 == UInt128(whole) { try same(p.magnitude * Int128(whole).magnitude > (Int128(part) * 100).magnitude, true, "a tie rounds away from zero") }
        try same(Int128(InsightsEngine.percent(part, of: whole)), p, "Insights share")
      }
      let pm = Int128(Permille.ratio(part, of: whole).value)
      if whole <= 0 || part <= 0 {
        try same(pm, 0, "permille of nothing")
      } else {
        try same(pm == Int128(Self.clamp(Int128(part) * 1000 / Int128(whole))), true, "permille \(part) of \(whole)")
      }
      return true
    }
  }

  /// The plan's percent labels add up to exactly 100 whenever anything is planned, each
  /// within one point of its exact share, and are all 0 when nothing is.
  @Test func splitPercentsAddUpToAHundred() throws {
    try forAll(Gen<Int64>.int(-1_000_00...900_000_00).array(max: 5), count: 500) { parts in
      let percents = PlanEngine.largestRemainderPercents(parts)
      let clamped = parts.map { max(0, $0) }
      let whole = clamped.reduce(Int128(0)) { $0 + Int128($1) }
      try same(percents.count, parts.count, "one label a part")
      guard whole > 0 else { return percents.allSatisfy { $0 == 0 } }
      try same(percents.reduce(0, +), 100, "labels of \(parts)")
      for (p, part) in zip(percents, clamped) {
        let exact = Int128(part) * 100  // compared against p·whole
        try same((Int128(p) * whole - exact).magnitude < UInt128(whole), true, "\(p)% for \(part) of \(whole)")
      }
      return true
    }
  }

  /// An average is the mean rounded half away from zero; the top changes are the biggest
  /// non-zero moves, largest first, ties by category id.
  @Test func averagesAndTopChanges() throws {
    let money = Gen<Int64>.int(-900_00...900_00)
    let ids = Gen<String>.element(of: ["a", "b", "c", "d", "e"])
    let book = zip(ids, money).array(max: 6).map { Dictionary($0, uniquingKeysWith: { a, _ in a }) }
    try forAll(zip(money.array(max: 8), book, book, Gen<Int>.int(0...4)), count: 500) { xs, now, before, limit in
      let avg = Int128(InsightsEngine.average(xs))
      if xs.isEmpty {
        try same(avg, 0, "average of nothing")
      } else {
        let n = Int128(xs.count), sum = xs.reduce(Int128(0)) { $0 + Int128($1) }
        try same((avg * n - sum).magnitude * 2 <= UInt128(n), true, "average of \(xs) is \(avg)")
      }
      let top = InsightsEngine.topChanges(current: now, previous: before, limit: limit)
      let all = Set(now.keys).union(before.keys).map { ($0, (now[$0] ?? 0) - (before[$0] ?? 0)) }.filter { $0.1 != 0 }
        .sorted { ($0.1.magnitude, $1.0) > ($1.1.magnitude, $0.0) }
      try same(top.map(\.category), Array(all.prefix(limit)).map(\.0), "top changes")
      try same(top.map(\.change), Array(all.prefix(limit)).map(\.1), "their sizes")
      return true
    }
  }

  enum Severity: Int, Comparable {
    case fine, pace, budget
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    init(_ v: Verdict) { self = v == .overBudget ? .budget : v == .overPace ? .pace : .fine }
  }

  /// The pace verdict: no budget means over as soon as anything is spent; past the budget
  /// is over; an unpaced category is done once it reaches its budget; a paced one is never
  /// ahead of pace in its first week and otherwise is ahead when the month's projection
  /// passes the budget by more than the margin. Spending more never makes a verdict better,
  /// and the projection at month end is what was spent.
  @Test func theBudgetVerdict() throws {
    let anyDay = zip(Gen<Int64>.int(-1_000_00...20_000_00), Gen<Int64>.int(-100...10_000_00), Gen<Int>.int(1...31), Gen<Int64>.int(0...20_000_00))
    // Right on the margin: on day 10 of 31, 210·j spent projects to 651·j, exactly 105% of 620·j.
    let onTheMargin = Gen<Int64>.int(1...5_000).map { j in (210 * j, 620 * j, 10, Int64(0)) }
    let g = Gen.oneOf([anyDay, onTheMargin])
    try forAll(zip(g, Gen<Bool>.bool), count: 1000) { input, paced in
      let (spent, budget, day, largestDraw) = input
      let days = 31
      let largest = spent > 0 ? largestDraw % (spent + 1) : 0
      let v = Pace.verdict(spent: spent, budget: budget, day: day, days: days, paced: paced, largest: largest)
      let projected = Pace.projected(spent, day: day, days: days, largest: largest)
      let want: Verdict
      if budget <= 0 {
        want = spent > 0 ? .overBudget : .onTrack
      } else if spent > budget {
        want = .overBudget
      } else if !paced {
        want = spent >= budget ? .done : .onTrack
      } else if day < 7 {
        want = .onTrack
      } else {
        want = Int128(projected) * 100 > Int128(budget) * 105 ? .overPace : .onTrack
      }
      try same(v, want, "verdict for \(spent) of \(budget) on day \(day) (projected \(projected))")
      if spent >= 0 {
        try same(projected >= spent, true, "a projection never falls below what was spent")
        try same(Pace.projected(spent, day: days, days: days, largest: largest), spent, "the month-end projection")
        try same(Pace.projected(spent, day: day, days: days) >= projected, true, "one big payment projects no higher")
      }
      let more = Pace.verdict(spent: spent + 1_00, budget: budget, day: day, days: days, paced: paced, largest: largest)
      try same(Severity(more) >= Severity(v), true, "spending 1 more turned \(v) into \(more)")
      return true
    }
  }

  /// Money per day spreads what is left over the days left, today included, never below 0;
  /// the share of the month gone rises from 0 to 1000 in whole tenths.
  @Test func perDayAndMonthGone() throws {
    try forAll(zip(Gen<Int64>.int(-5_000_00...50_000_00), Gen<Int>.int(28...31), Gen<Int>.int(0...31)), count: 500) { left, days, d in
      let day = min(d, days)
      let perDay = Pace.perDay(left: left, day: day, days: days)
      let remaining = Int64(max(1, days - day + 1))
      try same(perDay * remaining <= max(0, left) && max(0, left) < (perDay + 1) * remaining, true, "\(left) over \(remaining) days")
      let gone = Pace.monthGone(day: day, days: days).value
      try same((0...1000).contains(gone) && gone % 10 == 0, true, "month gone \(gone)")
      try same(day == days ? gone == 1000 : true, true, "the last day is the whole month")
      if day > 0 { try same(Pace.monthGone(day: day - 1, days: days).value <= gone, true, "month gone rises") }
      return true
    }
  }

  /// Home's pace mark starts at the bills already paid and climbs to the whole plan (or the
  /// bills, if they are more) on the last day, never going down.
  @Test func theHomePaceMark() throws {
    try forAll(zip(Synthetic.ledger(maxRows: 10).shown, Gen<Int64>.int(0...20_000_00)), count: 150) { shown, plan in
      let s = shown.value
      let m = Synthetic.thisMonth
      let bills = HomeEngine.billsThisMonth(s, month: m)
      let days = m.days
      let marks = (0...days).map { HomeEngine.tick(s, month: m, plan: plan, day: $0, days: days) }
      try same(marks[0], bills.paid, "day 0 is the bills paid")
      try same(marks[days], bills.paid + max(0, plan - bills.paid - bills.toCome), "the last day")
      try same(zip(marks, marks.dropFirst()).allSatisfy { $0 <= $1 }, true, "the mark never goes down")
      return true
    }
  }
}
