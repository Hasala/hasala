import Foundation

/// What a feature should do, as plain state.
///
/// Keep it small and free of the app: the point is that it can be read as the rules.
public protocol Spec: Hashable {
  associatedtype Action: Hashable & CustomStringConvertible
  /// Every action worth trying from this state, including ones the spec refuses.
  var actions: [Action] { get }
  /// Applies the action. Returns false, changing nothing, when the action is not on offer.
  mutating func apply(_ action: Action) -> Bool
}

/// How to drive the real implementation with a spec's actions, and compare the two.
public struct Twin<S: Spec, Real> {
  public var make: () -> Real
  public var apply: (inout Real, S.Action) -> Bool
  /// Every way the real thing differs from the spec, in words. Empty when they agree.
  public var differences: (Real, S) -> [String]

  public init(
    make: @escaping () -> Real,
    apply: @escaping (inout Real, S.Action) -> Bool,
    differences: @escaping (Real, S) -> [String]
  ) {
    self.make = make
    self.apply = apply
    self.differences = differences
  }
}

/// A sequence of actions on which the real thing and its spec part ways.
public struct Counterexample: Error, CustomStringConvertible {
  public let steps: [String]
  public let problem: String
  public let seed: UInt64?

  public var description: String {
    let trail = steps.isEmpty ? "at the start" : "after [\(steps.joined(separator: ", "))]"
    let replay = seed.map { " (replay with HASALA_SPEC_SEED=\($0))" } ?? ""
    return "\(trail): \(problem)\(replay)"
  }
}

/// How much of the spec a check covered.
public struct Coverage: CustomStringConvertible, Sendable {
  public var states = 0
  public var transitions = 0
  public var depth = 0
  public var description: String { "\(states) states, \(transitions) transitions, depth \(depth)" }
}

/// Knobs read from the environment, so a long run needs no code change.
public enum SpecBudget {
  /// `HASALA_SPEC_DEEP`: multiplies walks and generated values. 1 by default.
  public static var scale: Int { max(1, Int(env("HASALA_SPEC_DEEP") ?? "") ?? 1) }
  /// `HASALA_SPEC_SEED`: replays a seed a failure printed.
  public static var seed: UInt64? { env("HASALA_SPEC_SEED").flatMap { UInt64($0) } }

  private static func env(_ key: String) -> String? { ProcessInfo.processInfo.environment[key] }
}

// MARK: - Every sequence up to a depth

/// Runs every sequence of actions up to `depth` on the spec and on fresh real things.
///
/// By default a spec state already seen is not explored again. That assumes the real
/// thing's state follows from the spec's, and lets the check go deep. With
/// `remember: false` every sequence is run, however many there are: use it for a short
/// depth when the real thing may hold state the spec does not. `walk` covers the rest.
/// Breadth first, so a failure is the shortest sequence that shows it.
@discardableResult
public func explore<S: Spec, Real>(
  from start: S, _ twin: Twin<S, Real>, depth: Int, remember: Bool = true, maxStates: Int = 200_000,
  isolation: isolated (any Actor)? = #isolation
) throws -> Coverage {
  var coverage = Coverage()
  let fresh = twin.make()
  if let wrong = twin.differences(fresh, start).first {
    throw Counterexample(steps: [], problem: wrong, seed: nil)
  }
  var seen: Set<S> = [start]
  var level: [(state: S, path: [S.Action])] = [(start, [])]
  coverage.states = 1
  for d in 0..<depth {
    var next: [(state: S, path: [S.Action])] = []
    for (state, path) in level {
      for action in state.actions {
        var spec = state
        let wanted = spec.apply(action)
        var real = twin.make()
        for step in path { _ = twin.apply(&real, step) }
        let did = twin.apply(&real, action)
        coverage.transitions += 1
        let steps = (path + [action]).map(\.description)
        if wanted != did {
          throw Counterexample(
            steps: steps, problem: "the spec \(wanted ? "takes" : "refuses") \(action), the real thing \(did ? "takes" : "refuses") it",
            seed: nil)
        }
        if let wrong = twin.differences(real, spec).first {
          throw Counterexample(steps: steps, problem: wrong, seed: nil)
        }
        if wanted, !remember || seen.insert(spec).inserted {
          next.append((spec, path + [action]))
          guard max(seen.count, next.count) <= maxStates else { throw SpecTooBig(states: max(seen.count, next.count), depth: d + 1) }
        }
      }
    }
    coverage.states = remember ? seen.count : coverage.states + next.count
    coverage.depth = d + 1
    if next.isEmpty { break }
    level = next
  }
  return coverage
}

/// The spec has more states within the depth than the check allows.
public struct SpecTooBig: Error, CustomStringConvertible {
  public let states: Int
  public let depth: Int
  public var description: String { "over \(states) spec states by depth \(depth): lower the depth or make the spec smaller" }
}

// MARK: - Long random walks

/// Takes `walks` random walks of up to `steps` actions, with no memory of states seen,
/// checking after every action. A failure is shrunk to the fewest steps that still fail.
public func walk<S: Spec, Real>(
  from start: S, _ twin: Twin<S, Real>, walks: Int = 200, steps: Int = 40,
  seed: UInt64? = nil, isolation: isolated (any Actor)? = #isolation
) throws {
  let base = SpecBudget.seed ?? seed ?? 0x4A5A_1A00
  for w in 0..<(walks * SpecBudget.scale) {
    let walkSeed = base &+ UInt64(w)
    var rng = SplitMix64(seed: walkSeed)
    var trail: [S.Action] = []
    var spec = start
    for _ in 0..<steps {
      let offered = spec.actions
      guard !offered.isEmpty else { break }
      let action = offered[Int(rng.next() % UInt64(offered.count))]
      trail.append(action)
      if !spec.apply(action) { continue }
    }
    if var failure = replay(start, twin, trail) {
      // Shrink: drop chunks of steps, then single steps, while some failure remains.
      var chunk = max(1, trail.count / 2)
      while chunk >= 1 {
        var i = 0
        var shrunk = false
        while i < trail.count {
          var shorter = trail
          shorter.removeSubrange(i..<min(i + chunk, trail.count))
          if let still = replay(start, twin, shorter) {
            trail = shorter
            failure = still
            shrunk = true
          } else {
            i += chunk
          }
        }
        if !shrunk { chunk /= 2 }
      }
      throw Counterexample(steps: failure.steps, problem: failure.problem, seed: walkSeed)
    }
  }
}

private func replay<S: Spec, Real>(
  _ start: S, _ twin: Twin<S, Real>, _ trail: [S.Action],
  isolation: isolated (any Actor)? = #isolation
) -> Counterexample? {
  var spec = start
  var real = twin.make()
  if let wrong = twin.differences(real, spec).first { return Counterexample(steps: [], problem: wrong, seed: nil) }
  for (i, action) in trail.enumerated() {
    let wanted = spec.apply(action)
    let did = twin.apply(&real, action)
    let steps = trail[...i].map(\.description)
    if wanted != did {
      return Counterexample(
        steps: steps, problem: "the spec \(wanted ? "takes" : "refuses") \(action), the real thing \(did ? "takes" : "refuses") it",
        seed: nil)
    }
    if let wrong = twin.differences(real, spec).first { return Counterexample(steps: steps, problem: wrong, seed: nil) }
  }
  return nil
}

/// A small fast generator with a fixed sequence for each seed.
public struct SplitMix64: RandomNumberGenerator, Sendable {
  private var state: UInt64
  public init(seed: UInt64) { state = seed }
  public mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
