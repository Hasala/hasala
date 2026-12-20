import HasalaSpec
import Testing

/// The checker on a toy with a known bug, so we know a failure is found and shown short.
struct CheckerTests {
  /// A counter that should never pass 3.
  struct Counter: Spec {
    var value = 0
    enum Action: String, Hashable, CustomStringConvertible { case up, down, reset
      var description: String { rawValue }
    }
    var actions: [Action] { [.up, .down, .reset] }
    mutating func apply(_ a: Action) -> Bool {
      switch a {
      case .up: guard value < 3 else { return false }; value += 1
      case .down: guard value > 0 else { return false }; value -= 1
      case .reset: value = 0
      }
      return true
    }
  }

  final class BuggyCounter {
    var value = 0
    var downs = 0
  }

  /// Gets `down` wrong on the third use only: shallow tests miss it.
  static var buggy: Twin<Counter, BuggyCounter> { Twin(
    make: { BuggyCounter() },
    apply: { real, a in
      switch a {
      case .up: guard real.value < 3 else { return false }; real.value += 1
      case .down:
        guard real.value > 0 else { return false }
        real.downs += 1
        real.value -= real.downs == 3 ? 2 : 1
      case .reset: real.value = 0
      }
      return true
    },
    differences: { real, spec in real.value == spec.value ? [] : ["value \(real.value) ≠ \(spec.value)"] }) }

  @Test func exploreFindsTheShortestBreakingSequence() {
    // The bug lives in state the spec does not have (a count of downs), so remembering
    // spec states would skip it; this is what `remember: false` is for.
    do {
      try explore(from: Counter(), Self.buggy, depth: 6, remember: false)
      Issue.record("explore missed the bug")
    } catch let failure as Counterexample {
      // Up twice, down three times needs 2 ups first: up, up, down, up, down, down is 6 steps.
      #expect(failure.steps.count <= 6, "\(failure)")
    } catch { Issue.record(error) }
  }

  @Test func walkFindsItAndShrinksIt() {
    do {
      try walk(from: Counter(), Self.buggy, walks: 50, steps: 30)
      Issue.record("the walk missed the bug")
    } catch let failure as Counterexample {
      #expect(failure.steps.count <= 8, "\(failure)")
    } catch { Issue.record(error) }
  }

  @Test func forAllShrinksToTheSimplestValue() {
    do {
      try forAll(Gen<Int>.int(-1_000_000...1_000_000).array()) { xs in xs.allSatisfy { $0 < 500 } }
      Issue.record("the property held")
    } catch let failure as PropertyFailure {
      #expect(failure.value == "[500]", "\(failure)")
    } catch { Issue.record(error) }
  }
}

extension CheckerTests {
  /// Generated numbers stay in range and reach both signs and the bounds.
  @Test func integersCoverTheirRange() throws {
    var seen = Set<Int>()
    try forAll(Gen<Int>.int(-5...9), count: 400) { n in
      seen.insert(n)
      return (-5...9).contains(n)
    }
    #expect(seen == Set(-5...9))
    try forAll(Gen<Int64>.int(.min ... .max)) { _ in true }
    try forAll(Gen<UInt8>.int(3...200)) { (3...200).contains($0) }
  }
}
