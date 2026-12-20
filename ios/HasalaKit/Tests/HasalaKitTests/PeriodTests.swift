import Foundation
import HasalaMocks
import HasalaModels
import Testing

@Suite("Period")
struct PeriodTests {
  let oct = YearMonth(2026, 10)

  @Test func titlesReadLikeThePill() {
    #expect(Period.month(oct).title == "October 2026")
    #expect(Period(YearMonth(2026, 8), oct).title == "Aug – Oct 2026")
    #expect(Period(oct, YearMonth(2026, 8)).title == "Aug – Oct 2026")
    #expect(Period(YearMonth(2025, 11), YearMonth(2026, 2)).title == "Nov 2025 – Feb 2026")
    #expect(Period(YearMonth(2026, 8), oct).span == "Aug to Oct")
    #expect(Period(YearMonth(2026, 8), oct).months == [YearMonth(2026, 8), YearMonth(2026, 9), oct])
  }

  /// The picker's words; how taps and presets move it is PeriodSpec.thePickerFollowsItsSpec.
  @Test func thePickerSaysWhatItWillShow() {
    var p = PeriodPicking(period: .month(oct), today: oct, earliest: YearMonth(2025, 6))
    #expect(p.hint == "Tap a month, or two for a range.")
    #expect(p.confirmTitle == "Show October 2026")
    #expect(!p.canGoForward && p.canGoBack)
    p.tap(YearMonth(2026, 8))
    p.tap(oct)
    #expect(p.hint == "Aug to Oct. Tap a month to start again.")
    #expect(p.confirmTitle == "Show Aug – Oct 2026")
    p.previousYear()
    #expect(!p.canGoBack)
    p.tap(YearMonth(2025, 11))
    p.nextYear()
    p.tap(YearMonth(2026, 2))
    #expect(p.hint == "Nov 2025 to Feb 2026. Tap a month to start again.")
    p.choose(.allTime)
    #expect(p.hint == "Since June 2025. Tap a month to start again.")
    #expect(p.confirmTitle == "Show all time")
  }

  @Test func allTimeRunsFromTheOldestMonthToThisMonth() {
    let since = YearMonth(2025, 6)
    let all = PeriodPreset.allTime.period(today: oct, earliest: since)
    #expect(all.isAllTime && all.first == since && all.last == oct && all.count == 17)
    #expect(all.title == "All time" && PeriodPreset.allTime.title == "All time")
    #expect(!all.showsBudgets && Period(since, oct).showsBudgets)
    #expect(all.preset(today: oct) == .allTime)
    #expect(all != Period(since, oct))
    #expect(Period(since, oct).preset(today: oct) == nil)
    #expect(Period(YearMonth(2026, 1), oct).preset(today: oct) == .thisYear)
    #expect(PeriodPreset.allTime.period(today: oct, earliest: YearMonth(2027, 2)) == .allTime(since: oct, today: oct))
  }

  @Test func allTimeWithoutTransactionsIsThisMonthButStillAllTime() {
    let all = PeriodPreset.allTime.period(today: oct)
    #expect(all.isAllTime && all.range == oct...oct && all.isMonth)
    #expect(all != .month(oct))
    #expect(all.title == "All time")
    #expect(all.preset(today: oct) == .allTime)
    #expect(Period.month(oct).preset(today: oct) == .thisMonth)
  }

  @Test func allTimeSurvivesCodingAndOlderDataStillDecodes() throws {
    let all = Period.allTime(since: YearMonth(2026, 8), today: oct)
    let data = try JSONEncoder().encode(all)
    #expect(try JSONDecoder().decode(Period.self, from: data) == all)
    let range = Period(YearMonth(2026, 8), oct)
    let plain = try JSONEncoder().encode(range)
    #expect(!String(decoding: plain, as: UTF8.self).contains("isAllTime"))
    #expect(try JSONDecoder().decode(Period.self, from: plain) == range)
  }

}

@Suite("Total spent")
struct SpendingTests {
  let oct = MayaLedger.october
  let day = LocalDateTime(2026, 10, 9, 12, 0)

  func total(_ s: LedgerState) -> Int64 { Spending.total(s, in: oct) }

  func with(_ txns: Txn...) -> LedgerState {
    var s = MayaLedger.state
    s.txns.append(contentsOf: txns)
    return s
  }

  @Test func mayasOctoberIsEveryExpenseIncludingWhatIsNotSorted() {
    #expect(total(MayaLedger.state) == 11_115_62)
    let s = MayaLedger.state
    let unsorted = s.txns.filter { $0.categoryID == nil && $0.direction == .out && $0.postedAt.date.yearMonth == oct }
    #expect(unsorted.reduce(Int64(0)) { $0 + $1.amount.minor } == 827_28)
  }

  @Test func archivedCategoriesStillCountAndOtherMonthsDoNot() {
    var s = with(Txn(id: "a1", merchant: "Gym", amount: .aed(30_00), postedAt: day, categoryID: "dining"))
    s.categories[s.categories.firstIndex { $0.id == "dining" }!].archived = true
    #expect(total(s) == 11_115_62 + 30_00)
    #expect(Spending.total(MayaLedger.state, in: YearMonth(2026, 9)) == 689_80)
    #expect(Spending.total(MayaLedger.state, in: Period(YearMonth(2026, 8), oct)) == 11_805_42)
  }
}

@Suite("Home · period")
struct HomePeriodTests {
  let s = MayaLedger.state
  let now = MayaLedger.now
  let sep = YearMonth(2026, 9)

  @Test func thisMonthIsTheDefaultHome() {
    #expect(HomeEngine.snapshot(s, now: now, period: .month(MayaLedger.october)) == HomeEngine.snapshot(s, now: now))
    #expect(HomeEngine.snapshot(s, now: now, period: .month(YearMonth(2027, 1))) == HomeEngine.snapshot(s, now: now))
    #expect(HomeEngine.snapshot(s, now: now).isThisMonth)
  }

  @Test func aClosedMonthEnds() {
    let home = HomeEngine.snapshot(s, now: now, period: .month(sep))
    let h = home.hero
    #expect(!home.isThisMonth && home.period == .month(sep))
    #expect(h.state == .ended)
    #expect(h.overline == "Month ended")
    #expect(h.spent == .aed(689_80))
    #expect(h.caption.rendered(hidden: false) == "spent of 19,000 planned")
    #expect(h.word.rendered(hidden: false) == "Ended 18,310.20 under")
    #expect(h.word.rendered(hidden: true) == "Ended ••• under")
    #expect(h.verdict == .onTrack && h.tick == nil && h.wash == .sky)
    #expect(h.tiles.map(\.value) == [.aed(689_80), .aed(0), .aed(0)])
    #expect(h.note == nil)
    #expect(home.canvasTitle == "September")
    guard case .budgetPace(let pace) = home.widgets.first, home.widgets.count == 1 else {
      Issue.record("a closed month shows Budget pace alone")
      return
    }
    #expect(pace.monthGone == "Ended 30 Sep")
    #expect(home.aboutNow.map(\.title) == ["Next bill · DEWA", "To sort"])
    #expect(home.aboutNow.map { $0.detail.rendered(hidden: false) } == ["~489.15 · in 4 days", "6 waiting"])
    #expect(home.aboutNow.map(\.destination) == [.bills, .review(nil)])
  }

  @Test func aClosedMonthOverItsPlanNamesTheTopWant() {
    var over = s
    over.txns.append(Txn(id: "big", merchant: "Zuma", amount: .aed(19_000_00), postedAt: LocalDateTime(2026, 9, 20, 21, 0),
                         categoryID: "dining"))
    over.txns.append(Txn(id: "film", merchant: "VOX", amount: .aed(80_00), postedAt: LocalDateTime(2026, 9, 21, 21, 0),
                         categoryID: "entertainment"))
    let h = HomeEngine.snapshot(over, now: now, period: .month(sep)).hero
    #expect(h.verdict == .overBudget && h.wash == .rose)
    #expect(h.word.rendered(hidden: false) == "Ended 769.80 over")
    #expect(h.note?.rendered(hidden: false) == "Dining 19,000.00 · your top want")
  }

  @Test func aClosedMonthWithoutAPlan() {
    let h = HomeEngine.snapshot(s, now: now, period: .month(YearMonth(2026, 7))).hero
    #expect(h.state == .ended && h.verdict == nil)
    #expect(h.word.rendered(hidden: false) == "No plan for July")
    #expect(h.caption.rendered(hidden: false) == "spent in July")
  }

  @Test func aRangeHasABarPerMonth() {
    let home = HomeEngine.snapshot(s, now: now, period: Period(YearMonth(2026, 8), MayaLedger.october))
    let h = home.hero
    #expect(h.state == .range)
    #expect(h.overline == "3 months · Oct to day 10")
    #expect(h.spent == .aed(11_805_42))
    #expect(h.plan == .aed(57_000_00))
    #expect(h.caption.rendered(hidden: false) == "spent of 57,000 planned")
    #expect(h.bars.map(\.label) == ["Aug", "Sep", "Oct"])
    #expect(h.bars.map(\.spent) == [.aed(0), .aed(689_80), .aed(11_115_62)])
    #expect(h.bars.map(\.verdict) == [.onTrack, .onTrack, .onTrack])
    #expect(h.word.rendered(hidden: false) == "Average 344.90")
    #expect(h.fact?.rendered(hidden: false) == "full months only")
    #expect(h.tiles.map { MoneyFormat.string($0.value.minor, style: $0.style) } == ["9,731", "1,248", "5,000"])
    #expect(home.widgets.isEmpty)
    #expect(home.aboutNow.map { $0.detail.rendered(hidden: false) }.last == "6 waiting")
  }

  @Test func allTimeIsEveryMonthWithoutABudget() {
    let earliest = s.txns.map(\.postedAt.date.yearMonth).min()!
    let all = Period.allTime(since: earliest, today: MayaLedger.october)
    let home = HomeEngine.snapshot(s, now: now, period: all)
    let h = home.hero
    #expect(!home.isThisMonth && home.period == all && home.canvasTitle == "All time")
    #expect(h.state == .range && h.bars.isEmpty)
    #expect(h.plan == .aed(0) && h.verdict == nil && h.tick == nil)
    #expect(h.spent == .aed(Spending.total(s, in: Period(earliest, MayaLedger.october))))
    #expect(h.overline == "All time · Since \(earliest.shortName) \(earliest.year)")
    #expect(h.caption.rendered(hidden: false) == "spent, all time")
    #expect(!h.caption.rendered(hidden: false).contains("planned"))
    let range = Period(earliest, MayaLedger.october)
    let buckets = [Bucket.needs, .wants, .savings].map { b in
      Fils.sum(s.categories(in: b)) { Spending.spent(s, category: $0.id, in: range) }
    }
    #expect(h.tiles.map(\.value.minor) == buckets)
    #expect(home.widgets.isEmpty)
    #expect(home.aboutNow.last?.destination == .review(nil))
  }

  @Test func allTimeAverageLeavesOutTheFirstMonth() {
    var older = s
    older.txns.append(Txn(id: "old-dining", merchant: "Zuma", amount: .aed(60_00),
                          postedAt: LocalDateTime(2026, 8, 28, 10, 0), categoryID: "dining"))
    let h = HomeEngine.snapshot(older, now: now, period: .allTime(since: YearMonth(2026, 8), today: MayaLedger.october)).hero
    let september = Spending.total(older, in: .month(YearMonth(2026, 9)))
    #expect(h.word.rendered(hidden: false) == MoneyPhrase([.text("Average "), .amount(.aed(september), hidden: 3)]).rendered(hidden: false))
    let new = HomeEngine.snapshot(older, now: now, period: .allTime(since: YearMonth(2026, 9), today: MayaLedger.october)).hero
    #expect(new.word.rendered(hidden: false) == "No full month yet" && new.fact == nil)
  }

  @Test func aCategoryUnderAllTimeHasNoBudget() {
    let all = Period.allTime(since: YearMonth(2026, 8), today: MayaLedger.october)
    let snap = ActivityEngine.snapshot(s, now: now, filter: TxnFilter(category: "groceries"), period: all)
    let summary = snap.summary!
    #expect(!summary.budgeted && summary.progress == Permille(0))
    #expect(summary.caption.rendered(hidden: false) == "All time · since Aug 2026")
    #expect(summary.total == .aed(Spending.spent(s, category: "groceries", in: Period(YearMonth(2026, 8), MayaLedger.october))))
    let month = ActivityEngine.snapshot(s, now: now, filter: TxnFilter(category: "groceries")).summary!
    #expect(month.budgeted)
    #expect(snap.countLine.hasSuffix(" · All time"))
  }

  @Test func allTimeActivityEndsThisMonthLikeItsTotal() {
    var later = s
    later.txns.append(Txn(id: "next-month", merchant: "Zuma", amount: .aed(60_00),
                          postedAt: LocalDateTime(2026, 11, 3, 10, 0), categoryID: "dining"))
    let all = Period.allTime(since: YearMonth(2026, 8), today: MayaLedger.october)
    let a = ActivityEngine.snapshot(later, now: now, filter: .all, period: all)
    #expect(!a.days.flatMap(\.rows).contains { $0.id == "next-month" })
    let dining = ActivityEngine.snapshot(later, now: now, filter: TxnFilter(category: "dining"), period: all)
    #expect(!dining.rows.contains { $0.id == "next-month" })
    #expect(dining.summary?.total == .aed(Spending.spent(later, category: "dining", in: all)))
  }

  @Test func reviewUnderAllTimeIsTheWholeQueue() {
    let all = Period.allTime(since: YearMonth(2026, 8), today: MayaLedger.october)
    #expect(ReviewEngine.window(all, today: MayaLedger.october) == .all)
    #expect(ReviewEngine.elsewhere(s, in: all, today: MayaLedger.october) == nil)
  }

  @Test func aPastRangeHasNoToday() {
    let h = HomeEngine.snapshot(s, now: now, period: Period(YearMonth(2026, 8), sep)).hero
    #expect(h.overline == "2 months")
    #expect(h.word.rendered(hidden: false) == "Average 344.90")
  }
}
