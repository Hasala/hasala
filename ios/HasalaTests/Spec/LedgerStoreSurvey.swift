import Foundation
import HasalaMocks
import HasalaModels
import HasalaSpec
import Testing

@testable import Hasala

/// Not a check: lists every kind of difference between the stores over many sequences,
/// once each, so they can be judged together. Runs only with HASALA_SPEC_SURVEY=1.
@MainActor
@Suite("Ledger stores · survey of differences", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["HASALA_SPEC_SURVEY"] == "1"))
struct LedgerStoreSurvey {
  typealias Checks = LedgerStoreChecks

  static func kind(_ e: LedgerEdit) -> String { String(String(describing: e).prefix { $0 != "(" }) }
  static func field(_ d: String) -> String {
    // "mock vs live, txn X.ruled: a ≠ b" → "txn.ruled"
    // "mock vs live, txns[X].ruled: a ≠ b" → "txns.ruled"
    let s = d.replacingOccurrences(of: "mock vs live, ", with: "")
    let path = String(s.prefix { $0 != ":" })
    return path.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
  }

  /// The same, with the live store writing for real: one edit, reload, compare; undo,
  /// reload, compare with the start.
  @Test func listEveryDifferenceAfterAReload() async throws {
    var seen: [String: String] = [:]
    // The same values the check draws, so the survey lists what the check would trip on.
    for round in 0..<600 {
      var draws = Draws(seed: 0x4C45_4447 &+ UInt64(round))
      let move = LedgerMove.gen(undo: false).run(&draws)
      let (live, _, suite) = try await Checks.live(writing: true)
      defer { UserDefaults().removePersistentDomain(forName: suite) }
      let start = live.state
      let mock = InMemoryLedger(state: start, now: live.now)
      guard let edit = move.edit(on: mock.state, month: mock.now.date.yearMonth) else { continue }
      let m = try? mock.apply(edit)
      let l = try? live.apply(edit)
      await live.writesFinished()
      await live.reload()
      let kind = Self.kind(edit)
      if (m == nil) != (l == nil) { seen["\(kind) → undo offered by one only"] = "round \(round): \(edit)" }
      for f in Checks.differences(mock.state, live.state) where KnownDifference.matching(kind, f) == nil {
        let key = "\(kind) → \(Self.field(f))"
        if seen[key] == nil { seen[key] = "round \(round): \(String(describing: edit).prefix(160)) — \(f)" }
      }
      if let m, let l {
        mock.undo(m)
        live.undo(l)
        await live.writesFinished()
        await live.reload()
        for f in Checks.differences(start, live.state) where KnownDifference.matching("undo " + kind, f) == nil {
          let key = "undo \(kind) → \(Self.field(f))"
          if seen[key] == nil { seen[key] = "round \(round): \(String(describing: edit).prefix(160)) — \(f)" }
        }
      }
    }
    for key in seen.keys.sorted() { print("RELOAD \(key)\n   e.g. \(seen[key]!.prefix(500))") }
  }

  @Test func listEveryDifference() async throws {
    var seen: [String: String] = [:]
    for round in 0..<80 {
      var draws = Draws(seed: 0x5041_5443 &+ UInt64(round))
      let moves = LedgerMove.gen(undo: false).array(max: 12).run(&draws)
      let (live, _, suite) = try await Checks.live(writing: false)
      defer { UserDefaults().removePersistentDomain(forName: suite) }
      let mock = InMemoryLedger(state: live.state, now: live.now)
      for move in moves {
        guard let edit = move.edit(on: mock.state, month: mock.now.date.yearMonth) else { continue }
        let m = Checks.outcome { () throws(ActionError) in try mock.apply(edit) }
        let l = Checks.outcome { () throws(ActionError) in try live.apply(edit) }
        var found: [String] = []
        switch (m, l) {
        case (.success(let a), .success(let b)) where (a == nil) != (b == nil):
          found.append("undo offered by \(a == nil ? "live" : "mock") only")
        case (.failure(let a), .failure(let b)) where a != b: found.append("refusals differ: mock \(a), live \(b)")
        case (.success, .failure(let e)): found.append("only live refuses: \(e)")
        case (.failure(let e), .success): found.append("only the mock refuses: \(e)")
        default: break
        }
        found += Checks.differences(mock.state, live.state, ignoring: Checks.workedOutOnReload).filter { KnownDifference.matching(Self.kind(edit), $0) == nil }
        guard !found.isEmpty else { continue }
        for f in found {
          let key = "\(Self.kind(edit)) → \(Self.field(f))"
          if seen[key] == nil { seen[key] = "round \(round): \(edit) — \(f)" }
        }
        break
      }
    }
    for key in seen.keys.sorted() { print("SURVEY \(key)\n   e.g. \(seen[key]!.prefix(400))") }
  }
}
