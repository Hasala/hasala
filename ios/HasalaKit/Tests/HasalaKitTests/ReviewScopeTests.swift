import HasalaMocks
import HasalaModels
import Testing

@Suite("Review queue · uncategorized rows and the period")
struct ReviewScopeTests {
  let october = ReviewWindow.month(YearMonth(2026, 10))
  let september = ReviewWindow.month(YearMonth(2026, 9))

  func ledger(_ extra: [Txn]) -> LedgerState {
    var s = MayaLedger.state
    s.txns += extra
    return s
  }

  func unsorted(_ id: TxnID, _ at: LocalDateTime) -> Txn {
    Txn(id: id, merchant: "Corner Shop", amount: .aed(12_50), postedAt: at, accountID: "dib")
  }

  @MainActor @Test func sortingItTakesItOutOfTheQueue() throws {
    let store = InMemoryLedger(state: ledger([unsorted("sep-shop", LocalDateTime(2026, 9, 12, 10, 0))]))
    #expect(ReviewEngine.queue(store.state, in: september).count == 1)
    try store.apply(.categorize("sep-shop", "groceries", learnRule: false, project: nil))
    #expect(ReviewEngine.queue(store.state, in: september).isEmpty)
    #expect(ReviewEngine.queue(store.state).count == 6)
  }

  @Test func elsewhereSaysOneMonthForOne() {
    let p = Period.month(YearMonth(2026, 10))
    #expect(ReviewElsewhere(count: 1, side: .earlier, widened: p).line == "1 more in an earlier month")
    #expect(ReviewElsewhere(count: 1, side: .later, widened: p).line == "1 more in a later month")
    #expect(ReviewElsewhere(count: 1, side: .other, widened: p).line == "1 more in another month")
    #expect(ReviewElsewhere(count: 2, side: .earlier, widened: p).line == "2 more in earlier months")
    #expect(ReviewElsewhere(count: 7, side: .other, widened: p).line == "7 more in other months")
  }

  @Test func aModelPickStandsUnlessItWasFlagged() {
    var picked = unsorted("picked", LocalDateTime(2026, 9, 12, 10, 0))
    picked.categoryID = "groceries"
    picked.categorySource = .model(tag: "apple-fm/1")
    var flagged = unsorted("flagged", LocalDateTime(2026, 9, 13, 10, 0))
    flagged.categoryID = "groceries"
    flagged.categorySource = .model(tag: "cf-clef/1")
    flagged.needsReview = true
    let s = ledger([picked, flagged])
    #expect(!picked.inReview && flagged.inReview)
    #expect(ReviewEngine.queue(s, in: september).map(\.id) == ["flagged"])
    #expect(ReviewEngine.cards(s, in: september).first?.suggestion?.name == "Groceries")
  }

  @Test func oldestFirstRunsTheOldestMonthAndCardFirst() {
    let s = ledger([
      unsorted("dec-shop", LocalDateTime(2025, 12, 20, 9, 0)),
      unsorted("sep-late", LocalDateTime(2026, 9, 28, 9, 0)),
      unsorted("sep-early", LocalDateTime(2026, 9, 2, 9, 0)),
    ])
    let ids = ReviewEngine.queue(s, order: .oldestFirst).map(\.id)
    #expect(ids == ReviewEngine.queue(s, order: .newestFirst).map(\.id).reversed())
    #expect(ids.prefix(3) == ["dec-shop", "sep-early", "sep-late"])
    let months = ReviewEngine.months(ReviewEngine.cards(s, order: .oldestFirst), now: MayaLedger.now)
    #expect(months.map(\.title) == ["December 2025", "September", "This month"])
    #expect(months.map(\.cards.count) == [1, 2, 6])
    #expect(months.flatMap(\.cards).map(\.id) == ids)
  }

  @Test func windowsNameThemselves() {
    #expect(october.label == "October 2026")
    #expect(ReviewWindow.range(LocalDate(2026, 9, 1), LocalDate(2026, 10, 10)).label == "1 Sep – 10 Oct 2026")
    #expect(ReviewWindow.range(LocalDate(2025, 12, 20), LocalDate(2026, 1, 5)).label == "20 Dec 2025 – 5 Jan 2026")
    #expect(ReviewWindow.all.label == "All time")
    #expect(october.contains(LocalDate(2026, 10, 31)) && !october.contains(LocalDate(2026, 11, 1)))
  }
}

@MainActor
@Suite("Review queue · the copy lane and the sender reason in a period")
struct ReviewScopeReasonTests {
  let october = ReviewWindow.month(YearMonth(2026, 10))
  let september = ReviewWindow.month(YearMonth(2026, 9))
  let now = MayaLedger.now

  @Test func aHeldCopyIsInItsOwnPeriodAsACopyUntilKept() throws {
    let ledger = InMemoryLedger(state: Scenario.mayaCopy.state)
    let s = ledger.state
    #expect(ReviewEngine.queue(s, in: october).filter { $0.id == "starbucks-copy" }.count == 1)
    #expect(!ReviewEngine.queue(s, in: september).contains { $0.id == "starbucks-copy" })
    let card = try #require(ReviewEngine.cards(s, in: october).first { $0.id == "starbucks-copy" })
    #expect(card.reviewReason == .probableCopy)
    let row = ActivityEngine.row(try #require(s.txn("starbucks-copy")), s)
    #expect(row.toReview && row.reviewReason == .probableCopy)
    #expect(row.detail == "Looks like a copy · 09:09")
    let toReview = ActivityEngine.snapshot(s, now: now, filter: TxnFilter(kind: .toReview))
    #expect(toReview.days.flatMap(\.rows).contains { $0.id == "starbucks-copy" })
    let all = ActivityEngine.snapshot(s, now: now, filter: TxnFilter(kind: .all))
    #expect(all.days.flatMap(\.rows).contains { $0.id == "starbucks-copy" })
    let maya = ActivityEngine.snapshot(MayaLedger.state, now: now, filter: .all)
    #expect(all.days.map(\.total.minor) == maya.days.map(\.total.minor))

    _ = try ledger.apply(.resolveCopy("starbucks-copy", merge: false))
    #expect(!ReviewEngine.queue(ledger.state, in: october).contains { $0.id == "starbucks-copy" })
    #expect(ReviewEngine.queue(ledger.state, in: october).count == ReviewEngine.queue(s, in: october).count - 1)
  }

  @Test func anUnverifiedRowFollowsItsDateIntoThePeriod() throws {
    var s = MayaLedger.state
    var old = try #require(s.txn("steam"))
    old.id = "steam-sep"
    old.postedAt = LocalDateTime(2026, 9, 20, 11, 2)
    s.txns.append(old)
    let ledger = InMemoryLedger(state: s)
    #expect(ReviewEngine.cards(s, in: september).map(\.id) == ["steam-sep"])
    #expect(ReviewEngine.cards(s, in: october).contains { $0.id == "steam" })
    try ledger.apply(.categorize("steam-sep", "entertainment", learnRule: false, project: nil))
    #expect(ReviewEngine.cards(ledger.state, in: september).isEmpty)
    #expect(ReviewEngine.cards(ledger.state, in: october).contains { $0.id == "steam" })
  }

  @Test func aHeldCopyThatAlsoFailedTheSenderCheckShowsOnceAsACopy() throws {
    var s = Scenario.mayaCopy.state
    let i = try #require(s.txns.firstIndex { $0.id == "starbucks-copy" })
    s.txns[i].needsReview = true
    s.txns[i].senderUnverified = true
    let ids = ReviewEngine.queue(s, in: october).map(\.id)
    #expect(ids.filter { $0 == "starbucks-copy" }.count == 1)
    let card = try #require(ReviewEngine.cards(s, in: october).first { $0.id == "starbucks-copy" })
    #expect(card.reviewReason == .probableCopy)
  }
}
