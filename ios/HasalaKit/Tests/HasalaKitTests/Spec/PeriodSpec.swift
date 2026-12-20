import Foundation
import HasalaModels
import HasalaSpec
import Testing

@Suite("Spec · calendar and periods")
struct PeriodSpec {
  static var yearMonths: Gen<YearMonth> { Gen { d in YearMonth(1890 + Int(d.draw(420)), 1 + Int(d.draw(11))) } }
  static var dates: Gen<LocalDate> {
    Gen { d in
      let m = YearMonth(1900 + Int(d.draw(300)), 1 + Int(d.draw(11)))
      return LocalDate(m.year, m.month, 1 + Int(d.draw(UInt64(m.days - 1))))
    }
  }

  /// Days in a month, by the Gregorian rule written out plainly.
  static func daysIn(_ y: Int, _ m: Int) -> Int {
    let leap = y % 400 == 0 || (y % 4 == 0 && y % 100 != 0)
    return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
  }

  /// Month arithmetic: an index is a month and back, adding composes, previous and next
  /// undo each other, and months(until:) counts what adding moved.
  @Test func monthArithmetic() throws {
    try forAll(zip(Self.yearMonths, Gen<Int>.int(-400...400), Gen<Int>.int(-400...400)), count: 500) { m, a, b in
      try same(YearMonth(index: m.index), m, "index round trip")
      try same(m.adding(months: a).adding(months: b), m.adding(months: a + b), "adding composes")
      try same(m.months(until: m.adding(months: a)), a, "months(until:) counts the months added")
      try same(m.next.previous, m, "next then previous")
      try same(m.next, m.adding(months: 1), "next is one month on")
      try same(m.previous, m.adding(months: -1), "previous is one month back")
      try same(m < m.next, true, "months are ordered")
      try same(m.days, Self.daysIn(m.year, m.month), "days in \(m)")
      try same(m.lastDay.adding(days: 1), m.next.firstDay, "the day after a month's last is the next month's first")
      let shifted = m.adding(months: a)
      try same(shifted.month >= 1 && shifted.month <= 12, true, "a month number stays 1 to 12")
      return true
    }
  }

  /// Days: an ordinal is a day and back, adding days composes, a week later is the same
  /// weekday, and the last working day of a month is a weekday with only weekend after it.
  @Test func dayArithmetic() throws {
    try forAll(zip(Self.dates, Gen<Int>.int(-5_000...5_000), Gen<Int>.int(-5_000...5_000)), count: 500) { day, a, b in
      try same(LocalDate(ordinal: day.ordinal), day, "ordinal round trip")
      try same(day.adding(days: a).adding(days: b), day.adding(days: a + b), "adding days composes")
      try same(day.days(until: day.adding(days: a)), a, "days(until:) counts the days added")
      try same(day.adding(days: 7).weekday, day.weekday, "a week later is the same weekday")
      try same(day.adding(days: 1).weekday, (day.weekday + 1) % 7, "weekdays follow each other")
      try same(day < day.adding(days: 1), true, "days are ordered")
      let next = day.adding(days: 1)
      try same(next.day == 1 ? next.yearMonth == day.yearMonth.next : next.yearMonth == day.yearMonth, true, "\(day) → \(next)")
      let last = day.yearMonth.lastWorkingDay
      try same(last.weekday < 5 && last.yearMonth == day.yearMonth, true, "last working day is a weekday of the month")
      var after = last.adding(days: 1)
      while after.yearMonth == day.yearMonth {
        try same(after.weekday >= 5, true, "only weekend after the last working day of \(day.yearMonth)")
        after = after.adding(days: 1)
      }
      return true
    }
  }

  /// A period is the months between its ends in either order: it contains exactly those
  /// months and the days in them, lists them in order, and never reaches past today once clamped.
  @Test func aPeriodIsTheMonthsBetweenItsEnds() throws {
    let span = Gen<Int>.int(-30...30)
    try forAll(zip(Self.yearMonths, span, span, span), count: 500) { a, toB, toM, toToday in
      let b = a.adding(months: toB), m = a.adding(months: toM), today = a.adding(months: toToday)
      let p = Period(a, b)
      try same(p, Period(b, a), "the order of the ends does not matter")
      try same(p.first, min(a, b), "first")
      try same(p.last, max(a, b), "last")
      try same(p.contains(m), min(a, b) <= m && m <= max(a, b), "contains \(m)")
      try same(p.contains(LocalDate(m.year, m.month, m.days)), p.contains(m), "contains a day of \(m)")
      try same(p.months.count, p.count, "months listed")
      try same(p.months.first, p.first, "months start at first")
      try same(zip(p.months, p.months.dropFirst()).allSatisfy { $0.next == $1 }, true, "months run one after another")
      try same(p.isMonth, a == b, "a one-month period")
      let c = p.clamped(to: today)
      try same(c.last <= today && c.first <= c.last, true, "clamped never passes today")
      if p.last <= today { try same(c, p, "a period before today is left alone") }
      let all = Period.allTime(since: a, today: today)
      try same(all.isAllTime && all.last == today && all.first == min(a, today), true, "all time runs to today")
      try same(all.clamped(to: today.next).last, today.next, "all time grows with today")
      try same(all.clamped(to: today.next).isAllTime, true, "and stays all time")
      for period in [p, all] {
        try same(try JSONDecoder().decode(Period.self, from: JSONEncoder().encode(period)), period, "coding \(period)")
      }
      return true
    }
  }

  /// Every preset is a period that ends this month (last month: the one before), and reads
  /// back as a preset with the same period.
  @Test func presetsReadBack() throws {
    try forAll(zip(Self.yearMonths, Gen<Int>.int(-30...30)), count: 300) { today, back in
      let earliest = today.adding(months: back)
      for preset in PeriodPreset.allCases {
        let p = preset.period(today: today, earliest: earliest)
        try same(p.last, preset == .lastMonth ? today.previous : today, "\(preset) ends")
        try same(p.isAllTime, preset == .allTime, "\(preset) is all time")
        let read = p.preset(today: today)
        try same(read.map { $0.period(today: today, earliest: earliest) }, p, "\(preset) reads back")
      }
      try same(PeriodPreset.last3Months.period(today: today).count, 3, "last 3 months")
      try same(PeriodPreset.thisYear.period(today: today).first, YearMonth(today.year, 1), "this year starts in January")
      return true
    }
  }

  /// The month picker, as plain state: a first tap picks a month and holds it as an anchor,
  /// a second tap on another month makes the range between them, a tap in the future does
  /// nothing, a preset replaces the period and drops the anchor, and the year pages between
  /// the earliest year and this one.
  struct Picker: Spec {
    var period: Period
    var anchor: YearMonth?
    var year: Int
    let today: YearMonth
    let earliest: YearMonth

    enum Action: Hashable, CustomStringConvertible {
      case tap(YearMonth), choose(PeriodPreset), previousYear, nextYear
      var description: String {
        switch self {
        case .tap(let m): "tap(\(m))"
        case .choose(let p): "choose(\(p))"
        case .previousYear: "previousYear"
        case .nextYear: "nextYear"
        }
      }
    }

    var actions: [Action] {
      [today.adding(months: -14), today.adding(months: -3), today, today.next].map(Action.tap)
        + PeriodPreset.allCases.map(Action.choose) + [.previousYear, .nextYear]
    }

    mutating func apply(_ action: Action) -> Bool {
      switch action {
      case .tap(let m):
        guard m <= today else { break }
        if let a = anchor, a != m {
          period = Period(a, m)
          anchor = nil
        } else {
          period = .month(m)
          anchor = m
        }
      case .choose(let p):
        period = p.period(today: today, earliest: earliest)
        anchor = nil
        year = period.last.year
      case .previousYear: if year > earliest.year { year -= 1 }
      case .nextYear: if year < today.year { year += 1 }
      }
      return true
    }
  }

  @Test func thePickerFollowsItsSpec() throws {
    let today = YearMonth(2026, 2), earliest = YearMonth(2024, 11)
    let start = Picker(period: .month(today), anchor: nil, year: today.year, today: today, earliest: earliest)
    let twin = Twin<Picker, PeriodPicking>(
      make: { PeriodPicking(period: .month(today), today: today, earliest: earliest) },
      apply: { real, action in
        switch action {
        case .tap(let m): real.tap(m)
        case .choose(let p): real.choose(p)
        case .previousYear: real.previousYear()
        case .nextYear: real.nextYear()
        }
        return true
      },
      differences: { real, spec in
        var out: [String] = []
        if real.period != spec.period { out.append("period \(real.period) ≠ \(spec.period)") }
        if real.anchor != spec.anchor { out.append("anchor \(String(describing: real.anchor)) ≠ \(String(describing: spec.anchor))") }
        if real.year != spec.year { out.append("year \(real.year) ≠ \(spec.year)") }
        for m in real.months + [today.next, earliest] {
          let want: PeriodPicking.Cell = m > today ? .future
            : (m == spec.period.first || m == spec.period.last) ? .end
            : spec.period.contains(m) ? .between : .open
          if real.cell(m) != want { out.append("cell \(m) is \(real.cell(m)), not \(want)") }
        }
        if real.preset != spec.period.preset(today: today) { out.append("preset") }
        return out
      })
    try explore(from: start, twin, depth: 4)
  }
}
