import CoreAuth
import CoreCrypto
import CoreDomain
import CoreJSON
import CoreProjection
import CoreReplay
import CoreTestSupport
import CoreTime
import Foundation
import Testing

@testable import CoreSync

// The three investment kinds across two iPhones and the fake server: what one writes, the other
// reads the same, through edits from both sides, a removal race, an update and a lost answer.
// Synthetic data only: fictional companies, no account identifier of any kind.
//
// The world's clock reads 3 Oct 2026, 08:00 in the UAE, and the author refuses a statement dated
// later than tomorrow, so every as_of here is 4 Oct 2026 or before.
@Suite("Investments across two iPhones (FakeServer)")
struct InvestmentsSyncTests {
  typealias A = OpAuthor

  static let investmentKinds: Set<OpType> = [.holdingSet, .holdingEvent, .brokerStatement]

  static func d(_ s: String) -> CivilDate { CivilDate(wire: s)! }

  static func position(_ key: String, units: Int64 = 45_000_000) -> A.BrokerPositionDraft {
    A.BrokerPositionDraft(
      key: key, symbol: "EXMPL", name: "Example Holdings", market: "NASDAQ", asset: .stock, currency: "USD", unitsMicro: units,
      priceMicro: 168_000_000, costMinor: 544_500)
  }

  static func statement(
    _ id: String, connection: String, asOf: String, positions: [A.BrokerPositionDraft], cash: [A.BrokerCashDraft] = [],
    removed: Bool = false
  ) -> A.BrokerStatementDraft {
    A.BrokerStatementDraft(
      id: id, connection: connection, label: "Interactive Brokers", asOf: d(asOf), base: "USD", positions: positions, cash: cash,
      removed: removed)
  }

  // The ops of each stored row this iPhone folded, in log order: one array a blob.
  static func storedBlobs(_ ctx: SyncContext) throws -> [(seq: Int64, ops: [Op])] {
    let key = try EpochKey(epoch: 1, key: try #require(try ctx.secrets.epochKey(userID: ctx.userID, epoch: 1)))
    let opener = Opener(epochHWM: 1, keys: [key])
    var out: [(seq: Int64, ops: [Op])] = []
    for r in try ctx.store.wireRows(after: 0, limit: 10_000) where r.disposition == .folded {
      let env = try Envelope(userID: ctx.userID, writerID: r.writerID, counter: r.counter)
      guard case .opened(let p) = opener.open(r.blob, envelope: env, prevHash: r.prevHash) else { continue }
      out.append((r.seq, try OpCodec.decodeBlobOps(p)))
    }
    return out
  }

  @Test("A authors a holding, events and statements; B pulls; B's projection and state equal A's, through edits from both sides")
  func twoPhones() async throws {
    let (_, a, b) = try await twoRuntimes()
    try await a.bootstrap()
    #expect(await a.run(.authored).stop == nil)
    #expect(await b.run(.launch).stop == nil)
    #expect(try a.reader.investments().isEmpty && b.reader.investments().isEmpty)

    // A: a holding with a buy and a mark, written together, the way the app adds a holding.
    var hd = "", buy = "", mark = ""
    try await a.author { x in
      hd = try x.newHoldingID()
      buy = try x.newHoldingEventID()
      mark = try x.newHoldingEventID()
      try x.setHolding(
        id: hd,
        A.HoldingDraft(
          name: "Example Holdings", kind: .listed, currency: "AED", place: "Broker app", symbol: "EXMPL", market: "DFM",
          instrument: .shares, note: "Two lots"))
      try x.setHoldingEvent(
        id: buy, A.HoldingEventDraft(holding: hd, on: Self.d("2026-01-05"), kind: .buy, unitsMicro: 1_200_000_000, amountMinor: 1_224_000))
      try x.setHoldingEvent(
        id: mark, A.HoldingEventDraft(holding: hd, on: Self.d("2026-10-02"), kind: .mark, priceMicro: 13_450_000, note: "Close"))
    }
    // Still in the outbox: shown at once, each op at a seq of its own after the folded log.
    let hot = try await a.state().cursors.hot
    let waiting = try a.reader.investments()
    #expect(waiting.holdings.map(\.id) == [hd] && waiting.events.map(\.id) == [buy, mark])
    #expect(waiting.holdings.map(\.firstSeq) == [hot + 1] && waiting.events.map(\.seq) == [hot + 2, hot + 3])
    #expect(try a.reader.meta()?.pendingOps == 3)
    // The pusher gives each of the three a blob of its own.
    let groups = try Pusher.buildBatch(try a.context.store.pendingOps(), ctx: a.context).map(\.opIDs)
    #expect(groups.count == 3 && groups.allSatisfy { $0.count == 1 })

    // B writes first, so A's ops land later in the log than the overlay placed them.
    var hdB = "", buyB = ""
    try await b.author { x in
      hdB = try x.newHoldingID()
      buyB = try x.newHoldingEventID()
      try x.setHolding(
        id: hdB,
        A.HoldingDraft(name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe, capMinor: 800_000_000, discountBp: 2000))
      try x.setHoldingEvent(id: buyB, A.HoldingEventDraft(holding: hdB, on: Self.d("2025-03-14"), kind: .buy, amountMinor: 1_000_000))
    }
    #expect(await b.run(.authored).stop == nil)
    let pushed = await a.run(.authored)
    #expect(pushed.stop == nil && pushed.pushed.blobs == 3 && pushed.pushed.opsAcknowledged == 3)
    #expect(await b.run(.foreground).stop == nil)
    var viewA = try a.reader.investments()
    var viewB = try b.reader.investments()
    #expect(viewA == viewB)
    // Log order on both: B's holding and buy came first, then A's three, each at the seq the server gave it.
    #expect(viewA.holdings.map(\.id) == [hdB, hd] && viewA.events.map(\.id) == [buyB, buy, mark])
    #expect(viewA.holdings.map(\.firstSeq) == [hot + 1, hot + 3] && viewA.events.map(\.seq) == [hot + 2, hot + 4, hot + 5])
    #expect(try a.reader.meta()?.pendingOps == 0)

    // Both sides edit at once: B adds a sale to A's holding; A voids its mark and renames the holding.
    var sale = ""
    try await b.author { x in
      sale = try x.newHoldingEventID()
      try x.setHoldingEvent(
        id: sale, A.HoldingEventDraft(holding: hd, on: Self.d("2026-10-02"), kind: .sell, unitsMicro: 200_000_000, amountMinor: 270_000))
    }
    try await a.author { x in
      try x.setHoldingEvent(
        id: mark,
        A.HoldingEventDraft(holding: hd, on: Self.d("2026-10-02"), kind: .mark, priceMicro: 13_450_000, note: "Close", void: true))
      try x.setHolding(
        id: hd,
        A.HoldingDraft(name: "Example Holdings PJSC", kind: .listed, currency: "AED", symbol: "EXMPL", market: "DFM", instrument: .shares))
    }
    #expect(await a.run(.authored).stop == nil)
    #expect(await b.run(.authored).stop == nil)
    #expect(await a.run(.foreground).stop == nil)
    viewA = try a.reader.investments()
    viewB = try b.reader.investments()
    #expect(viewA == viewB)
    // The edits kept each row's place: a void and a rename do not move a row.
    #expect(viewA.holdings.map(\.id) == [hdB, hd] && viewA.events.map(\.id) == [buyB, buy, mark, sale])
    #expect(viewA.holdings.last?.name == "Example Holdings PJSC" && viewA.holdings.last?.place == nil && viewA.holdings.last?.note == nil)
    #expect(viewA.events.first { $0.id == mark }?.void == true && viewA.events.first { $0.id == mark }?.seq == hot + 5)

    // A imports a statement, then a newer one that replaces it whole.
    var bc = ""
    try await a.author { x in
      bc = try x.newBrokerConnectionID()
      try x.setBrokerStatement(
        Self.statement(
          try x.newBrokerStatementID(), connection: bc, asOf: "2026-10-01", positions: [Self.position("100001"), Self.position("100002")],
          cash: [A.BrokerCashDraft(currency: "USD", amountMinor: -2500)]))
    }
    #expect(await a.run(.authored).stop == nil)
    try await a.author { x in
      try x.setBrokerStatement(
        Self.statement(
          try x.newBrokerStatementID(), connection: bc, asOf: "2026-10-02", positions: [Self.position("100002", units: -9_000_000)],
          cash: [A.BrokerCashDraft(currency: "AED", amountMinor: 108_664), A.BrokerCashDraft(currency: "USD", amountMinor: 1)]))
    }
    #expect(await a.run(.authored).stop == nil)
    #expect(await b.run(.foreground).stop == nil)
    let kept = try b.reader.investments().statements
    #expect(kept.count == 1 && kept.first?.connection == bc && kept.first?.asOf == "2026-10-02" && kept.first?.removed == false)
    #expect(kept.first?.positions.map(\.key) == ["100002"] && kept.first?.positions.map(\.unitsMicro) == [-9_000_000])
    #expect(kept.first?.cash == [BrokerCashRow(currency: "AED", amountMinor: 108_664), BrokerCashRow(currency: "USD", amountMinor: 1)])
    #expect(try a.reader.investments() == b.reader.investments())

    // B removes the connection while A, which has not pulled, imports a later statement. B's removal
    // reaches the server first. A removal is final, so A's later statement is ignored and both
    // iPhones show the connection removed.
    var removal = ""
    try await b.author { x in
      removal = try x.newBrokerStatementID()
      try x.setBrokerStatement(Self.statement(removal, connection: bc, asOf: "2026-10-02", positions: [], removed: true))
    }
    try await a.author { x in
      try x.setBrokerStatement(
        Self.statement(try x.newBrokerStatementID(), connection: bc, asOf: "2026-10-03", positions: [Self.position("100002")]))
    }
    // Before it pushes, A shows its own statement: the overlay folds the outbox after the log it has.
    #expect(try a.reader.investments().statements.first?.asOf == "2026-10-03")
    #expect(await b.run(.authored).stop == nil)
    #expect(await a.run(.authored).stop == nil)
    #expect(await b.run(.foreground).stop == nil)
    viewA = try a.reader.investments()
    viewB = try b.reader.investments()
    #expect(viewA == viewB && viewA.statements.count == 1)
    let gone = viewA.statements.first
    #expect(gone?.connection == bc && gone?.id == removal && gone?.removed == true && gone?.asOf == "2026-10-02")
    #expect(gone?.positions.isEmpty == true && gone?.cash.isEmpty == true)
    let stateA = try await a.state()
    let stateB = try await b.state()
    #expect(stateA.serialized() == stateB.serialized())
    #expect(stateA == stateB)
    // The race is ordinary: the ignored statement raises no notice.
    #expect(stateA.anomalies.isEmpty && stateA.unreadable.isEmpty)

    // On the server every investment op sits in a blob of its own.
    let blobs = try Self.storedBlobs(b.context)
    let investment = blobs.filter { $0.ops.contains { Self.investmentKinds.contains($0.type) } }
    #expect(investment.count == 12 && investment.allSatisfy { $0.ops.count == 1 })

    // A relaunch reads the stored snapshot and projects the same rows; so does a cold fold of the stored log.
    let relaunched = try Runtime(b.context)
    try await relaunched.observer.open()
    #expect(try relaunched.reader.investments() == viewB)
    try await b.context.store.db.write { db in try db.execute(sql: "UPDATE fold_snapshot SET fold_print = 'older semantics'") }
    let cold = try Runtime(b.context)
    try await cold.observer.open()
    #expect(try cold.reader.investments() == viewB)
    #expect(try await cold.state() == a.state())
  }

  @Test("the removal race both ways: whichever reaches the server first, both iPhones end with the connection removed")
  func removalRaceBothWays() async throws {
    let (_, a, b) = try await twoRuntimes()
    try await a.bootstrap()
    var first = "", second = ""
    try await a.author { x in
      first = try x.newBrokerConnectionID()
      second = try x.newBrokerConnectionID()
      try x.setBrokerStatement(Self.statement(try x.newBrokerStatementID(), connection: first, asOf: "2026-10-01", positions: [Self.position("100001")]))
      try x.setBrokerStatement(Self.statement(try x.newBrokerStatementID(), connection: second, asOf: "2026-10-01", positions: [Self.position("100002")]))
    }
    #expect(await a.run(.authored).stop == nil)
    #expect(await b.run(.launch).stop == nil)
    #expect(try b.reader.investments().statements.map(\.removed) == [false, false])

    // The first connection: B's removal reaches the server before A's refresh.
    var removeFirst = ""
    try await b.author { x in
      removeFirst = try x.newBrokerStatementID()
      try x.setBrokerStatement(Self.statement(removeFirst, connection: first, asOf: "2026-10-01", positions: [], removed: true))
    }
    #expect(await b.run(.authored).stop == nil)
    // The second connection: A's refresh reaches the server before B's removal, which B dates by the
    // statement it last saw, two days before the refresh.
    try await a.author { x in
      try x.setBrokerStatement(Self.statement(try x.newBrokerStatementID(), connection: first, asOf: "2026-10-03", positions: [Self.position("100001")]))
      try x.setBrokerStatement(Self.statement(try x.newBrokerStatementID(), connection: second, asOf: "2026-10-03", positions: [Self.position("100002")]))
    }
    #expect(await a.run(.authored).stop == nil)
    var removeSecond = ""
    try await b.author { x in
      removeSecond = try x.newBrokerStatementID()
      try x.setBrokerStatement(Self.statement(removeSecond, connection: second, asOf: "2026-10-01", positions: [], removed: true))
    }
    #expect(await b.run(.authored).stop == nil)
    #expect(await a.run(.foreground).stop == nil)
    #expect(await b.run(.foreground).stop == nil)

    let viewA = try a.reader.investments()
    #expect(try viewA == b.reader.investments())
    #expect(viewA.statements.map(\.connection) == [first, second])
    #expect(viewA.statements.map(\.id) == [removeFirst, removeSecond])
    #expect(viewA.statements.allSatisfy { $0.removed && $0.positions.isEmpty && $0.cash.isEmpty && $0.asOf == "2026-10-01" })
    let stateA = try await a.state()
    let stateB = try await b.state()
    #expect(stateA == stateB && stateA.serialized() == stateB.serialized())
    #expect(stateA.anomalies.isEmpty && stateA.unreadable.isEmpty)
    #expect(try a.reader.meta()?.pendingOps == 0 && b.reader.meta()?.pendingOps == 0)
  }

  @Test("an iPhone that set the investment rows aside on an older build reads them when its update folds the log again")
  func updateReadsSetAsideRows() async throws {
    let (_, a, b) = try await twoRuntimes()
    try await a.bootstrap()
    var hd = ""
    try await a.author { x in
      hd = try x.newHoldingID()
      try x.setHolding(id: hd, A.HoldingDraft(name: "Lumen Data", kind: .privateCompany, currency: "USD"))
      try x.setHoldingEvent(
        id: try x.newHoldingEventID(), A.HoldingEventDraft(holding: hd, on: Self.d("2024-02-01"), kind: .buy, amountMinor: 5_000_000))
      try x.setBrokerStatement(Self.statement("bs_1", connection: "bc_1", asOf: "2026-10-02", positions: [Self.position("100001")]))
      try x.setRate(currency: "EUR", rateMicro: 4_000_000)
    }
    #expect(await a.run(.authored).stop == nil)
    #expect(await b.run(.launch).stop == nil)
    let full = try b.reader.investments()
    #expect(full.holdings.count == 1 && full.events.count == 1 && full.statements.count == 1)

    // What the older build left behind: the three investment rows set aside, and a snapshot under its own fold print.
    let seqs = try Self.storedBlobs(b.context).filter { $0.ops.contains { Self.investmentKinds.contains($0.type) } }.map(\.seq)
    #expect(seqs.count == 3)
    try await b.context.store.db.write { db in
      for s in seqs { try db.execute(sql: "UPDATE wire_rows SET disposition = 'set_aside' WHERE seq = ?", arguments: [s]) }
      try db.execute(sql: "UPDATE fold_snapshot SET fold_print = 'older semantics'")
    }
    let updated = try Runtime(b.context)
    try await updated.observer.open()
    #expect(try updated.reader.investments() == full)
    #expect(try await updated.state() == a.state())
    #expect(try await updated.state().unreadable.isEmpty)
    let events = try b.context.store.foldEvents().map { "\($0.kind):\($0.detail)" }
    #expect(events.contains("snapshot_rejected:fold_print") && events.contains("set_aside_reread:rows_3"))
    #expect(!events.contains { $0.hasPrefix("integrity_alarm") })
  }

  @Test("every investment op is pushed in a blob of its own: among older kinds, past eight blobs, and when a batch is sent again")
  func pushedAlone() async throws {
    let (w, a, b) = try await twoRuntimes()
    var hd = ""
    let blob = try await a.author { x in
      x.setHomeCurrency("AED")
      try x.setRate(currency: "USD", rateMicro: 3_672_500)
      hd = try x.newHoldingID()
      try x.setHolding(id: hd, A.HoldingDraft(name: "Lumen Data", kind: .privateCompany, currency: "USD"))
      try x.setHoldingEvent(
        id: try x.newHoldingEventID(), A.HoldingEventDraft(holding: hd, on: Self.d("2024-02-01"), kind: .buy, amountMinor: 5_000_000))
      try x.setRate(currency: "EUR", rateMicro: 4_000_000)
      try x.setBrokerStatement(Self.statement("bs_1", connection: "bc_1", asOf: "2026-10-02", positions: [Self.position("100001")]))
      try x.setHoldingEvent(
        id: try x.newHoldingEventID(), A.HoldingEventDraft(holding: hd, on: Self.d("2026-10-02"), kind: .mark, valueMinor: 6_000_000))
      try x.setRate(currency: "GBP", rateMicro: 4_600_000)
      try x.setRate(currency: "JPY", rateMicro: 24_500)
      for i in 0..<9 {
        try x.setHoldingEvent(
          id: try x.newHoldingEventID(),
          A.HoldingEventDraft(holding: hd, on: Self.d("2026-10-03"), kind: .payout, amountMinor: Int64(100 + i)))
      }
    }
    #expect(blob.ops.count == 18)
    let pending = try a.context.store.pendingOps()
    #expect(pending.map(\.opID) == blob.ops.map(\.opID))
    var typeOf: [String: String] = [:]
    for p in pending { typeOf[p.opID] = p.opType }
    // The first batch stops at eight blobs. An investment op closes the blob before it and the blob it is in.
    let batch = try Pusher.buildBatch(pending, ctx: a.context)
    #expect(
      batch.map { $0.opIDs.map { typeOf[$0] ?? "?" } } == [
        ["home_currency_set", "rate_set"], ["holding_set"], ["holding_event"], ["rate_set"], ["broker_statement"], ["holding_event"],
        ["rate_set", "rate_set"], ["holding_event"],
      ])

    // The server stores three blobs of the first upload and the answer is lost; the next run sends the batch again.
    w.server.partiallyApplyNextUpload(rows: 3)
    let first = await a.run(.authored)
    #expect(first.stop != nil)
    #expect(w.server.storedRowCount(user: a.context.userID) == 3)
    let second = await a.run(.authored)
    #expect(second.stop == nil)
    #expect(try a.context.store.pendingCount() == 0)
    // 8 blobs, then the 8 payouts left: 16 rows for 18 ops.
    #expect(w.server.storedRowCount(user: a.context.userID) == 16)

    #expect(await b.run(.launch).stop == nil)
    let rows = try Self.storedBlobs(b.context)
    #expect(rows.flatMap(\.ops).map(\.opID) == blob.ops.map(\.opID))
    #expect(
      rows.map { $0.ops.map(\.type.rawValue) }
        == [
          ["home_currency_set", "rate_set"], ["holding_set"], ["holding_event"], ["rate_set"], ["broker_statement"], ["holding_event"],
          ["rate_set", "rate_set"],
        ] + Array(repeating: ["holding_event"], count: 9))
    #expect(try a.reader.investments() == b.reader.investments())
    #expect(try b.reader.investments().events.count == 11)
    #expect(try await a.state() == b.state())
    #expect(try await b.state().anomalies.isEmpty)
  }

  @Test("an upload acknowledged just before the pull is lost keeps the holding on screen, in the same order, until a pull folds it")
  func acknowledgedStaysOnScreen() async throws {
    let (w, a, _) = try await twoRuntimes()
    try await a.bootstrap()
    #expect(await a.run(.authored).stop == nil)
    var hd = ""
    try await a.author { x in
      hd = try x.newHoldingID()
      try x.setHolding(id: hd, A.HoldingDraft(name: "Lumen Data", kind: .privateCompany, currency: "USD"))
      try x.setHoldingEvent(
        id: try x.newHoldingEventID(), A.HoldingEventDraft(holding: hd, on: Self.d("2024-02-01"), kind: .buy, amountMinor: 5_000_000))
      try x.setHoldingEvent(
        id: try x.newHoldingEventID(), A.HoldingEventDraft(holding: hd, on: Self.d("2026-10-02"), kind: .mark, valueMinor: 6_000_000))
    }
    let waiting = try a.reader.investments()
    w.server.losePullAfterNextUpload()
    let out = await a.run(.authored)
    #expect(out.pushed.opsAcknowledged == 3 && out.stop != nil)
    #expect(try a.context.store.pendingCount() == 0)
    #expect(try a.reader.investments() == waiting)
    let relaunched = try Runtime(a.context, projection: a.projection)
    try await relaunched.observer.open()
    #expect(try relaunched.reader.investments() == waiting)
    #expect(await relaunched.run(.foreground).stop == nil)
    #expect(try relaunched.reader.investments() == waiting)
    #expect(try relaunched.reader.meta()?.pendingOps == 0)
  }
}
