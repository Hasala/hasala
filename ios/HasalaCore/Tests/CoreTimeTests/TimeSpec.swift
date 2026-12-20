import HasalaSpec
import Testing

@testable import CoreTime

/// The time rules, each stated once and checked over generated instants and dates.
///
/// - Instants: every millisecond in years 0000-9999 (but Go's zero time) is written as
///   `YYYY-MM-DDTHH:MM:SS.sssZ` and parsed back to itself; the same wall clock written with any
///   offset up to ±23:59 parses to the same instant; extra fraction digits are cut, not rounded.
///   A field out of range is refused, naming the first bad field (month, day, hour, minute,
///   second, offset). Outside four-digit years there is no ISO text.
/// - Civil dates: days since the epoch and dates map one to one over 0000-01-01…9999-12-31;
///   adding days or months is index arithmetic and nil past the range for any Int, never a trap;
///   ordering is by day; ISO weekdays step Monday=1…Sunday=7. The wire form of a date or a month
///   is accepted exactly for real dates in 2000-2099.
/// - The local date is the UTC+04:00 civil date, for any Int64 instant.
@Suite("time spec")
struct TimeSpec {
  static let firstMs = Civil.daysFromCivil(year: 0, month: 1, day: 1) * Civil.msPerDay
  static let endMs = Civil.daysFromCivil(year: 10_000, month: 1, day: 1) * Civil.msPerDay
  static let dayRange = Civil.daysFromCivil(year: 0, month: 1, day: 1)...Civil.daysFromCivil(year: 9999, month: 12, day: 31)

  /// Instants across the whole range, biased to day, month and year edges.
  nonisolated(unsafe) static let instant: Gen<Int64> = Gen.oneOf([
    Gen<Int64>.int(firstMs...(endMs - 1)),
    zip(Gen<Int64>.int(dayRange), Gen<Int64>.int(-2...2)).map { d, k in min(endMs - 1, max(firstMs, d * Civil.msPerDay + k)) },
    zip(Gen<Int>.int(1990...2110), Gen<Int>.int(1...12)).map { y, m in
      Civil.daysFromCivil(year: Int64(y), month: m, day: 1) * Civil.msPerDay - 1
    },
    Gen.element(of: [0, -1, firstMs, endMs - 1, Instant.goZeroTimeMs + 1, Instant.goZeroTimeMs - 1]),
  ])

  nonisolated(unsafe) static let offsetMinutes = Gen.oneOf([Gen<Int64>.int(-(23 * 60 + 59)...(23 * 60 + 59)), Gen.element(of: [240, 0, -0])])

  @Test("ISO text and instants round-trip, under any offset, with the fraction cut")
  func instants() throws {
    try forAll(zip(Self.instant, Self.offsetMinutes, Gen<Int>.int(0...9)), count: 500) { ms, offset, extra in
      guard let text = Instant.iso(ms) else { throw SpecFailure("no text for \(ms)") }
      if ms == Instant.goZeroTimeMs { return (try? parseInstantMs(text)) == nil }
      guard try parseInstantMs(text) == ms, try canonicalTime(text) == text else { throw SpecFailure("\(text)") }
      // The same instant as a wall clock elsewhere.
      let local = ms + offset * 60_000
      if let wall = Instant.iso(local) {
        let sign = offset < 0 ? "-" : "+"
        let m = offset.magnitude
        let zone = sign + Civil.pad(Int(m / 60), 2) + ":" + Civil.pad(Int(m % 60), 2)
        let digits = String(repeating: String(extra), count: extra)
        let written = wall.dropLast() + digits + zone
        guard try parseInstantMs(String(written)) == ms else { throw SpecFailure("\(written) is not \(ms)") }
      }
      return true
    }
    try forAll(Gen<Int64>.int(Int64.min...Int64.max)) { ms in
      (Instant.iso(ms) == nil) == !(Self.firstMs..<Self.endMs).contains(ms)
    }
  }

  @Test("a field out of range is refused, naming the first bad one")
  func fieldRanges() throws {
    let field = Gen<Int>.int(0...99)
    let fields = zip(zip(Gen<Int>.int(1999...2101), field, field), zip(field, field, field), zip(Gen<Int>.int(0...30), Gen<Int>.int(0...70), Gen.bool))
    try forAll(fields, count: 600) { a, b, z in
      let (y, mo, d) = a
      let (h, mi, s) = b
      let (oh, om, west) = z
      let text = "\(y)-\(Civil.pad2(mo))-\(Civil.pad2(d))T\(Civil.pad2(h)):\(Civil.pad2(mi)):\(Civil.pad2(s))"
        + (west ? "-" : "+") + Civil.pad2(oh) + ":" + Civil.pad2(om)
      var want: InstantError?
      if oh > 23 || om > 59 { want = .outOfRange("offset") }
      else if !(1...12).contains(mo) { want = .outOfRange("month") }
      else if d < 1 || d > Civil.daysInMonth(year: Int64(y), month: mo) { want = .outOfRange("day") }
      else if h > 23 { want = .outOfRange("hour") }
      else if mi > 59 { want = .outOfRange("minute") }
      else if s > 59 { want = .outOfRange("second") }
      do {
        let ms = try parseInstantMs(text)
        let offset = Int64(west ? -1 : 1) * Int64(oh * 60 + om) * 60_000
        let wall = Civil.daysFromCivil(year: Int64(y), month: mo, day: d) * Civil.msPerDay
          + Int64((h * 60 + mi) * 60 + s) * 1000
        guard want == nil, ms == wall - offset else { throw SpecFailure("\(text) parsed to \(ms)") }
      } catch let e as InstantError {
        guard e == want else { throw SpecFailure("\(text) refused as \(e), want \(String(describing: want))") }
      }
      return true
    }
    // Grammar: only the RFC 3339 profile, ASCII digits, no trailing bytes; Go's zero time and
    // anything that canonicalises past four-digit years are refused.
    for text in ["2026-06-05t10:00:00z", "2026-06-05T10:00:00Z\n", "２026-06-05T10:00:00Z", "2026-06-05T10:00:00.Z", "2026-06-05T10:00:00"] {
      #expect(throws: InstantError.notRFC3339, "\(text)") { try parseInstantMs(text) }
    }
    #expect(throws: InstantError.zeroTime) { try parseInstantMs("0001-01-01T00:00:00Z") }
    #expect(throws: InstantError.outsideFourDigitYears) { try canonicalTime("9999-12-31T23:59:59-23:59") }
  }

  nonisolated(unsafe) static let anyInt = Gen.oneOf([Gen<Int>.int(-50_000...50_000), Gen<Int>.int(Int.min...Int.max)])

  @Test("civil dates are day indices: round trip, arithmetic, order, weekday, never a trap")
  func civilDates() throws {
    #expect(CivilDate(year: 1970, month: 1, day: 1)?.isoWeekday == 4)
    let days = Gen.oneOf([
      Gen<Int64>.int(Self.dayRange), Gen.element(of: [Self.dayRange.lowerBound, Self.dayRange.upperBound, 0, -1]),
    ])
    try forAll(zip(days, Self.anyInt, Gen<Int64>.int(Int64.min...Int64.max)), count: 500) { d, n, wild in
      guard let date = CivilDate(daysSinceEpoch: d), date.daysSinceEpoch == d,
        CivilDate(year: date.year, month: date.month, day: date.day) == date
      else { throw SpecFailure("day \(d)") }
      if CivilDate(daysSinceEpoch: wild) != nil, !Self.dayRange.contains(wild) { throw SpecFailure("day \(wild)") }
      let target = Int128(d) + Int128(n)
      let moved = date.adding(days: n)
      let want = Int64(exactly: target).flatMap { CivilDate(daysSinceEpoch: $0) }
      guard moved == want else { throw SpecFailure("\(date) + \(n) days is \(String(describing: moved))") }
      if let next = date.adding(days: 1) {
        guard date < next, next.isoWeekday == date.isoWeekday % 7 + 1 else { throw SpecFailure("after \(date)") }
        guard (next.day == 1) == (date.day == date.yearMonth.daysInMonth) else { throw SpecFailure("month end \(date)") }
        guard (next.yearMonth == date.yearMonth) || next.yearMonth == date.yearMonth.adding(months: 1)
        else { throw SpecFailure("month step \(date)") }
      }
      return date.yearMonth.lastDay.day == date.yearMonth.daysInMonth && date.yearMonth.firstDay.day == 1
    }
  }

  @Test("civil months are month indices: round trip, arithmetic, never a trap")
  func civilMonths() throws {
    let lastIndex = 9999 * 12 + 11
    try forAll(zip(Gen<Int>.int(0...lastIndex), Self.anyInt, Self.anyInt), count: 400) { i, n, wild in
      guard let m = CivilMonth(index: i), m.index == i, CivilMonth(year: m.year, month: m.month) == m else {
        throw SpecFailure("index \(i)")
      }
      if CivilMonth(index: wild) != nil, !(0...lastIndex).contains(wild) { throw SpecFailure("index \(wild)") }
      let target = i.addingReportingOverflow(n)
      let want = target.overflow ? nil : CivilMonth(index: target.partialValue)
      guard m.adding(months: n) == want else { throw SpecFailure("\(m) + \(n) months") }
      if let w = want, monthsBetween(m, w) != n || (n > 0) != (m < w) { throw SpecFailure("between \(m), \(w)") }
      return true
    }
  }

  @Test("the wire forms are exactly the real dates and months of 2000-2099")
  func wireForms() throws {
    let parts = zip(Gen<Int>.int(1990...2110), Gen<Int>.int(0...13), Gen<Int>.int(0...32))
    let junk = Gen.element(of: Array("0123456789-/ ٠"))
    try forAll(zip(parts, Gen<Int>.int(0...12), junk), count: 600) { p, at, c in
      let (y, m, d) = p
      let real = (2000...2099).contains(y) && (1...12).contains(m) && d >= 1
        && d <= Civil.daysInMonth(year: Int64(y), month: m)
      let wire = "\(Civil.pad(y, 4))-\(Civil.pad2(m))-\(Civil.pad2(d))"
      guard (CivilDate(wire: wire)?.wire == wire) == real else { throw SpecFailure("\(wire) accepted is not \(real)") }
      let month = String(wire.prefix(7))
      let realMonth = (2000...2099).contains(y) && (1...12).contains(m)
      guard (CivilMonth(wire: month)?.wire == month) == realMonth else { throw SpecFailure("\(month)") }
      // One character changed or added: accepted only if it still spells a real date.
      var chars = Array(wire)
      if at < chars.count { chars[at] = c } else { chars.append(c) }
      let mutated = String(chars)
      if let parsed = CivilDate(wire: mutated), parsed.wire != mutated || !(2000...2099).contains(parsed.year) {
        throw SpecFailure("\(mutated) accepted as \(parsed)")
      }
      return true
    }
  }

  @Test("the local date is the UTC+04:00 civil date, for any instant")
  func localDate() throws {
    let ms = Gen.oneOf([Self.instant, Gen<Int64>.int(Int64.min...Int64.max)])
    try forAll(ms, count: 500) { ms in
      let (local, overflow) = ms.addingReportingOverflow(4 * 3_600_000)  // UTC+04:00, the UAE
      let want = overflow ? nil : CivilDate(daysSinceEpoch: Civil.floorDiv(local, Civil.msPerDay))
      guard LocalClock.localDate(ms) == want, LocalClock.localMonth(ms) == want?.yearMonth else {
        throw SpecFailure("local date of \(ms)")
      }
      guard let d = want else { return true }
      let start = LocalClock.startOfDay(d)
      return start <= ms && LocalClock.localDate(start) == d && LocalClock.localDate(start - 1) == d.adding(days: -1)
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
