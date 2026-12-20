import HasalaModels
import HasalaSpec
import Testing

/// Which payments wait to be sorted, written from the rules:
///
/// - An archived row never waits. A held copy and a same-purchase question always wait.
/// - A transfer matched to its other side never waits.
/// - A row flagged for review waits, and so does a model's guess the person turned down.
/// - Otherwise a transfer is settled, and any other row waits while it has no category
///   and no split.
enum ReviewModel {
  static func waits(_ t: Txn) -> Bool {
    if t.archived { return false }
    if t.heldCopy != nil || t.samePurchase != nil { return true }
    if t.isMatchedTransfer { return false }
    let turnedDown: Bool = {
      guard case .model = t.categorySource, let c = t.categoryID else { return false }
      return t.rejectedCategories.contains(c)
    }()
    if t.needsReview || turnedDown { return true }
    if t.isTransfer { return false }
    return t.categoryID == nil && t.splits.isEmpty
  }

  /// The rows waiting on these days, skipped ones aside, oldest first (ties by id).
  static func queue(_ s: LedgerState, from: LocalDate?, to: LocalDate?) -> [TxnID] {
    s.txns.filter { t in
      waits(t) && !s.skippedReview.contains(t.id) && from.map { t.postedAt.date >= $0 } ?? true
        && to.map { t.postedAt.date <= $0 } ?? true
    }
    .sorted { $0.postedAt != $1.postedAt ? $0.postedAt < $1.postedAt : $0.id < $1.id }.map(\.id)
  }
}

@Suite("Spec · review queue")
struct ReviewQueueSpec {
  static var periods: Gen<Period> {
    let m = Gen<YearMonth>.element(of: [YearMonth(2026, 6)] + Synthetic.months)
    return Gen.oneOf([zip(m, m).map { Period($0, $1) }, m.map { .allTime(since: $0, today: Synthetic.thisMonth) }])
  }

  /// Ledgers whose rows often share a posting time, so ties in the order come up.
  static var ledgers: Gen<Shown<LedgerState>> {
    zip(Synthetic.ledger(), Gen<Bool>.bool).map { s, tie in
      var s = s
      if tie {
        for i in s.txns.indices { s.txns[i].postedAt = LocalDateTime(2026, 9 + i % 2, 12, 9, 0) }
      }
      return Shown(value: s, describe: \.brief)
    }
  }

  /// The queue in any period, in either order, is exactly the waiting rows of those days,
  /// oldest or newest first, rows posted at the same time in one fixed order; the review
  /// cards and their month groups list the same rows.
  @Test func theQueueIsTheWaitingRowsInOrder() throws {
    try forAll(zip(Self.ledgers, Self.periods), count: 400) { shown, period in
      let s = shown.value
      let window = ReviewWindow(period)
      try same(window.from, period.first.firstDay, "a period's window starts on its first day")
      try same(window.to, period.last.lastDay, "and ends on its last")
      let want = ReviewModel.queue(s, from: window.from, to: window.to)
      try same(ReviewEngine.queue(s, in: window, order: .oldestFirst).map(\.id), want, "oldest first in \(period)")
      try same(ReviewEngine.queue(s, in: window, order: .newestFirst).map(\.id), want.reversed(), "newest first in \(period)")
      try same(ReviewEngine.queue(s).map(\.id), ReviewModel.queue(s, from: nil, to: nil).reversed(), "the whole queue")
      for t in s.txns { try same(t.inReview, ReviewModel.waits(t), "\(t.id) waits") }
      let cards = ReviewEngine.cards(s, in: window, order: .newestFirst)
      try same(cards.map(\.id), want.reversed(), "cards in \(period)")
      try same(ReviewEngine.months(cards, now: Synthetic.now).flatMap(\.cards).map(\.id), want.reversed(), "month groups")
      return true
    }
  }

  /// Outside the period: the count of waiting rows in other months (a future month counts
  /// as this one), which side they fall on, and the period that would take them all in.
  /// Inside plus outside is the whole queue.
  @Test func elsewhereCountsWhatThePeriodLeavesOut() throws {
    // Screens only ever ask with a period clamped to today.
    try forAll(zip(Synthetic.ledger().shown, Self.periods.map { $0.clamped(to: Synthetic.thisMonth) }), count: 400) { shown, period in
      let s = shown.value
      let today = Synthetic.thisMonth
      let found = ReviewEngine.elsewhere(s, in: period, today: today)
      let window = ReviewEngine.window(period, today: today)
      let shownHere = ReviewEngine.queue(s, in: window).count
      let months = ReviewEngine.queue(s).map { min($0.postedAt.date.yearMonth, today) }.filter { !period.contains($0) }
      if period.isAllTime || months.isEmpty {
        try same(found, nil, "nothing elsewhere for \(period)")
        if period.isAllTime { try same(window, .all, "all time shows every row") }
      } else {
        try same(found?.count, months.count, "count elsewhere of \(period)")
        let first = months.min()!, last = months.max()!
        try same(found?.widened, Period(min(first, period.first), max(last, period.last)), "widened")
        let side: ReviewElsewhere.Side = last < period.first ? .earlier : first > period.last ? .later : .other
        try same(found?.side, side, "side")
      }
      if !period.isAllTime {
        try same(shownHere + (found?.count ?? 0), ReviewEngine.queue(s).count, "here plus elsewhere is the queue for \(period)")
      }
      return true
    }
  }

  /// Every count of what is left to sort is the whole queue: the widget, the Activity
  /// overview and the bell.
  @Test func everyToSortCountIsTheQueue() throws {
    try forAll(Synthetic.ledger().shown, count: 200) { shown in
      let s = shown.value
      let now = Synthetic.now
      let n = ReviewEngine.queue(s).count
      try same(ActivityEngine.reviewSummary(s, now: now).count, n, "Activity summary")
      if !s.txns.isEmpty {
        let glance = GlanceEngine.snapshot(s, now: now, home: HomeEngine.snapshot(s, now: now), amountsHidden: false)
        try same(glance.toReview?.count, n, "widget")
      }
      let bell = NotificationsEngine.snapshot(s, now: now).needsALook.first { $0.id == "review" }
      try same(bell != nil, n > 0, "the bell asks while anything waits")
      for period in [Period.month(YearMonth(2026, 9)), Period(YearMonth(2026, 8), Synthetic.thisMonth)] {
        let review = ActivityEngine.snapshot(s, now: now, filter: .all, period: period).review?.count ?? 0
        try same(review, ReviewEngine.queue(s, in: ReviewWindow(period)).count, "Activity review in \(period)")
      }
      return true
    }
  }
}
