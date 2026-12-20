import HasalaModels
import HasalaSpec
import Testing

@Suite("Spec · exchange rates")
struct ExchangeRatesSpec {
  static var rates: Gen<Int64> { .oneOf([Gen<Int64>.int(1...10_000_000), Gen<Int64>.int(1...ExchangeRates.maxRateMicro)]) }

  /// A conversion is the amount times the rate rounded to the nearest fil (half up), never
  /// for a negative figure; a rate of 1 changes nothing, and more money or a higher rate
  /// never converts to less.
  @Test func conversionRoundsToTheNearestFil() throws {
    let amounts = Gen<Int64>.int(-10...999_999_999_99)
    try forAll(zip(amounts, Self.rates, Gen<Int64>.int(0...1_000)), count: 1000) { amount, rate, more in
      let home = ExchangeRates.convert(amount, rate)
      guard amount >= 0 else { return home == nil }
      guard let home else { throw Broken("no home amount for \(amount) at \(rate)") }
      let exact = Int128(amount) * Int128(rate)  // in millionths of a fil
      let error = Int128(home) * 1_000_000 - exact
      try same(error > -500_000 && error <= 500_000, true, "\(amount) at \(rate) is \(home)")
      try same(ExchangeRates.convert(amount, 1_000_000), amount, "a rate of 1")
      try same(ExchangeRates.convert(amount + more, rate).map { $0 >= home }, true, "more money")
      try same(ExchangeRates.convert(amount, rate + more).map { $0 >= home }, true, "a higher rate")
      return true
    }
  }

  /// A rate written out reads back as the same rate, and a typed rate is its digits
  /// with up to six decimals, with a comma read as the point.
  @Test func ratesReadBackAsTyped() throws {
    let digits = Gen<String>.string("0123456789", max: 8)
    let decimals = Gen<String>.string("0123456789", max: 7)
    try forAll(zip(Self.rates, digits, decimals, Gen<Bool>.bool), count: 1000) { rate, whole, fraction, comma in
      try same(ExchangeRates.parse(ExchangeRates.format(rate)), rate, "format then parse \(rate)")
      try same(ExchangeRates.format(rate).split(separator: ".").last.map { $0.count >= 2 }, true, "two decimals at least")
      // A whole rate may be typed without a point at all.
      let point = fraction.isEmpty && whole.count % 2 == 0 ? "" : comma ? "," : "."
      let typed = " \(whole)\(point)\(fraction) "
      let micro = (Int128(whole.isEmpty ? "0" : whole) ?? 0) * 1_000_000
        + (Int128(fraction.padding(toLength: 6, withPad: "0", startingAt: 0).prefix(6)) ?? 0)
      let fine = !(whole.isEmpty && fraction.isEmpty) && whole.count <= 7 && fraction.count <= 6
        && micro > 0 && micro <= Int128(ExchangeRates.maxRateMicro)
      try same(ExchangeRates.parse(typed).map { Int128($0) }, fine ? micro : nil, "parse \(typed.debugDescription)")
      return true
    }
  }

  /// A rate can be set for any three capital letters but the home currency, with no rate
  /// or one from 1 to the cap.
  @Test func whatRateCanBeSet() throws {
    let codes = Gen<String>.string("AEDUSRaz1 ", max: 4)
    try forAll(zip(codes, Gen<Int64>.int(-2...ExchangeRates.maxRateMicro + 2).optional()), count: 1000) { code, rate in
      let isCode = code.count == 3 && code.allSatisfy { $0.isASCII && $0.isUppercase }
      let want = isCode && code != Money.home && (rate.map { $0 > 0 && $0 <= ExchangeRates.maxRateMicro } ?? true)
      try same(ExchangeRates.isSettable(code, rate), want, "settable \(code) \(String(describing: rate))")
      return true
    }
  }

  /// Setting a rate counts every row of that currency that had no home amount, at that
  /// rate, as an estimate, along with its split lines; nothing else changes. Taking the
  /// rate away keeps what was counted. The rates page lists every currency still not counted, and
  /// how many rows each leaves out when it has no rate.
  @Test func settingARateCountsOnlyTheRowsWithout() throws {
    try forAll(zip(Synthetic.ledger().shown, Self.rates, Gen<String>.element(of: ["EUR", "USD"])), count: 300) { shown, rate, ccy in
      let before = shown.value
      var s = before
      s.setRate(ccy, micro: rate)
      try same(s.rates.first { $0.currency == ccy }?.rateMicro, rate, "the rate is kept")
      try same(s.txns.map(\.id), before.txns.map(\.id), "the same rows")
      for (old, new) in zip(before.txns, s.txns) {
        guard old.amount.currency == ccy, old.homeMinor == nil else {
          try same(new, old, "\(old.id) is untouched")
          continue
        }
        try same(new.homeMinor, ExchangeRates.convert(old.amount.minor, rate), "\(old.id) home amount")
        try same(new.homeSource, .rate, "\(old.id) is an estimate")
        try same(new.homeRateMicro, rate, "\(old.id) remembers its rate")
        for (a, b) in zip(old.splits, new.splits) {
          try same(b.homeMinor, a.homeMinor ?? ExchangeRates.convert(a.amount.minor, rate), "\(old.id) split \(a.id)")
        }
      }
      var unset = s
      unset.unsetRate(ccy)
      try same(unset.txns, s.txns, "taking a rate away keeps what it counted")
      try same(unset.rates.first { $0.currency == ccy }?.rateMicro, nil, "and forgets the rate")
      let page = ExchangeRates.page(unset)
      var missing: [String: Int] = [:]
      for t in unset.txns where !t.archived && t.homeMinor == nil && t.amount.currency != Money.home { missing[t.amount.currency, default: 0] += 1 }
      for row in page.missing where missing[row.currency] != nil {
        try same(row.notCounted, missing[row.currency], "\(row.currency) rows not counted")
      }
      try same(Set(missing.keys).isSubset(of: (page.missing + page.rates).map(\.currency)), true, "every uncounted currency is listed")
      try same(page.rates.map(\.currency), page.rates.map(\.currency).sorted(), "rates in order")
      try same(page.rates.allSatisfy { $0.rateMicro != nil }, true, "a listed rate has a rate")
      return true
    }
  }
}
