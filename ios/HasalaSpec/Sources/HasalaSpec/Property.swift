import Foundation

/// The choices a generator made. Shrinking edits these, so every generator shrinks
/// for free: smaller choices mean simpler values.
public struct Draws {
  private var replaying: [UInt64]?
  private var rng: SplitMix64
  public private(set) var made: [UInt64] = []

  public init(seed: UInt64) {
    rng = SplitMix64(seed: seed)
  }

  init(replay choices: [UInt64]) {
    replaying = choices
    rng = SplitMix64(seed: 0)
  }

  /// A choice in `0...bound`.
  public mutating func draw(_ bound: UInt64) -> UInt64 {
    let choice: UInt64
    if let replaying {
      choice = made.count < replaying.count ? min(replaying[made.count], bound) : 0
    } else {
      let raw = rng.next()
      choice = bound == .max ? raw : raw % (bound + 1)
    }
    made.append(choice)
    return choice
  }
}

/// Makes values of `T` from draws.
public struct Gen<T> {
  public let run: (inout Draws) -> T
  public init(_ run: @escaping (inout Draws) -> T) { self.run = run }

  public func map<U>(_ f: @escaping (T) -> U) -> Gen<U> { Gen<U> { f(run(&$0)) } }
  public func flatMap<U>(_ f: @escaping (T) -> Gen<U>) -> Gen<U> { Gen<U> { d in f(run(&d)).run(&d) } }
  /// Draws until the value passes. Keep the filter loose, or generation slows.
  public func filter(_ keep: @escaping (T) -> Bool) -> Gen<T> {
    Gen { d in
      for _ in 0..<100 {
        let v = run(&d)
        if keep(v) { return v }
      }
      return run(&d)
    }
  }
}

extension Gen {
  public static func always(_ value: T) -> Gen<T> { Gen { _ in value } }

  public static func element(of options: [T]) -> Gen<T> {
    precondition(!options.isEmpty)
    return Gen { d in options[Int(d.draw(UInt64(options.count - 1)))] }
  }

  /// One of the generators, the earlier ones being where a failure shrinks to.
  public static func oneOf(_ gens: [Gen<T>]) -> Gen<T> {
    precondition(!gens.isEmpty)
    return Gen { d in gens[Int(d.draw(UInt64(gens.count - 1)))].run(&d) }
  }

  /// Several values; a failure shrinks to fewer.
  public func array(max: Int = 12) -> Gen<[T]> {
    Gen<[T]> { d in
      var out: [T] = []
      while out.count < max, d.draw(3) != 0 { out.append(run(&d)) }
      return out
    }
  }

  public func optional() -> Gen<T?> { Gen<T?> { d in d.draw(4) == 0 ? nil : run(&d) } }
}

extension Gen where T == Bool {
  public static var bool: Gen<Bool> { Gen { $0.draw(1) == 1 } }
}

extension Gen where T: FixedWidthInteger {
  /// Integers in the range, one draw in eight landing on an edge (the bounds, 0, ±1).
  /// A failure shrinks toward 0 when the range holds 0, else toward the lower bound.
  public static func int(_ range: ClosedRange<T>) -> Gen<T> {
    let edges = [0, 1, T.isSigned ? T(0) &- 1 : 2, range.lowerBound, range.upperBound].filter(range.contains)
    return Gen { d in
      // One draw per number, so shrinking it is a plain search downward. Below 2^32 a
      // choice is always a plain number, small choices small numbers, so a shrink never
      // gets stuck on an edge; above, one choice in eight picks an edge.
      let c = d.draw(.max)
      if c >= 1 << 32, c & 7 == 7, !edges.isEmpty { return edges[Int((c >> 3) % UInt64(edges.count))] }
      if range.contains(0) {
        let hi = UInt64(truncatingIfNeeded: range.upperBound)
        let lo = UInt64(range.lowerBound.magnitude)
        let (sum, overflow) = hi.addingReportingOverflow(lo)
        let z = overflow || sum == .max ? c : c % (sum + 1)
        // Zigzag while both sides have room (0, -1, 1, -2, 2, …), then on along the longer side.
        let k = Swift.min(hi, lo)
        if z / 2 <= k, z <= k &* 2 {
          return z % 2 == 0 ? T(truncatingIfNeeded: z / 2) : T(0) &- T(truncatingIfNeeded: z / 2) &- 1
        }
        let r = z &- k &* 2
        return hi > lo ? T(truncatingIfNeeded: k &+ r) : T(0) &- T(truncatingIfNeeded: k &+ r)
      }
      let width = UInt64(truncatingIfNeeded: range.upperBound &- range.lowerBound)
      return range.lowerBound &+ T(truncatingIfNeeded: width == .max ? c : c % (width + 1))
    }
  }
}

extension Gen where T == String {
  /// Strings drawn from the characters given; a failure shrinks to shorter strings
  /// of earlier characters.
  public static func string(_ alphabet: String, max: Int = 16) -> Gen<String> {
    let chars = Array(alphabet)
    return Gen<Character>.element(of: chars).array(max: max).map { String($0) }
  }
}

public func zip<A, B>(_ a: Gen<A>, _ b: Gen<B>) -> Gen<(A, B)> { Gen { d in (a.run(&d), b.run(&d)) } }
public func zip<A, B, C>(_ a: Gen<A>, _ b: Gen<B>, _ c: Gen<C>) -> Gen<(A, B, C)> {
  Gen { d in (a.run(&d), b.run(&d), c.run(&d)) }
}

/// A value that breaks a property, shrunk.
public struct PropertyFailure: Error, CustomStringConvertible {
  public let value: String
  public let problem: String
  public let seed: UInt64
  public let tries: Int
  public var description: String {
    "fails for \(value): \(problem) (after \(tries) values; replay with HASALA_SPEC_SEED=\(seed))"
  }
}

/// Checks the rule on `count` generated values. The rule returns false or throws to fail.
/// On failure the value is shrunk to the simplest one that still fails.
public func forAll<T>(
  _ gen: Gen<T>, count: Int = 200, seed: UInt64? = nil,
  isolation: isolated (any Actor)? = #isolation,
  _ rule: (T) throws -> Bool
) throws {
  let base = SpecBudget.seed ?? seed ?? 0x5EED_0001
  func failure(_ value: T) -> String? {
    do { return try rule(value) ? nil : "the rule is false" } catch { return "\(error)" }
  }
  for i in 0..<(count * SpecBudget.scale) {
    let s = base &+ UInt64(i)
    var draws = Draws(seed: s)
    let value = gen.run(&draws)
    guard var problem = failure(value) else { continue }
    var choices = draws.made
    var best = value
    var improved = true
    var budget = 20_000
    while improved, budget > 0 {
      improved = false
      for candidate in shrinks(of: choices) {
        budget -= 1
        if budget <= 0 { break }
        var replay = Draws(replay: candidate)
        let v = gen.run(&replay)
        if simpler(replay.made, than: choices), let p = failure(v) {
          choices = replay.made
          best = v
          problem = p
          improved = true
          break
        }
      }
    }
    throw PropertyFailure(value: String(describing: best), problem: problem, seed: s, tries: i + 1)
  }
}

/// `forAll` for a rule that has to wait, such as one that writes through a store and
/// reloads it. Same generation and shrinking.
public func forAll<T>(
  _ gen: Gen<T>, count: Int = 50, seed: UInt64? = nil,
  isolation: isolated (any Actor)? = #isolation,
  _ rule: nonisolated(nonsending) (T) async throws -> Bool
) async throws {
  let base = SpecBudget.seed ?? seed ?? 0x5EED_0001
  nonisolated(nonsending) func failure(_ value: T) async -> String? {
    do { return try await rule(value) ? nil : "the rule is false" } catch { return "\(error)" }
  }
  for i in 0..<(count * SpecBudget.scale) {
    let s = base &+ UInt64(i)
    var draws = Draws(seed: s)
    let value = gen.run(&draws)
    guard var problem = await failure(value) else { continue }
    var choices = draws.made
    var best = value
    var improved = true
    var budget = 2_000
    while improved, budget > 0 {
      improved = false
      for candidate in shrinks(of: choices) {
        budget -= 1
        if budget <= 0 { break }
        var replay = Draws(replay: candidate)
        let v = gen.run(&replay)
        guard simpler(replay.made, than: choices) else { continue }
        if let p = await failure(v) {
          choices = replay.made
          best = v
          problem = p
          improved = true
          break
        }
      }
    }
    throw PropertyFailure(value: String(describing: best), problem: problem, seed: s, tries: i + 1)
  }
}

/// Shorter, or as long and smaller at the first difference. Shrinking only ever moves
/// this way, so it always ends.
private func simpler(_ a: [UInt64], than b: [UInt64]) -> Bool {
  if a.count != b.count { return a.count < b.count }
  return a.lexicographicallyPrecedes(b)
}

/// Simpler choice sequences to try: shorter first, then smaller numbers.
private func shrinks(of choices: [UInt64]) -> [[UInt64]] {
  var out: [[UInt64]] = []
  // Halves first, then every run of 8 down to 1 choices at every place: a list item is a
  // few draws, so some run lines up with it whatever its size.
  var sizes: [Int] = []
  var half = choices.count / 2
  while half > 8 {
    sizes.append(half)
    half /= 2
  }
  sizes += Array((1...8).reversed())
  for size in sizes where size <= choices.count {
    for start in 0...(choices.count - size) {
      var c = choices
      c.removeSubrange(start..<(start + size))
      out.append(c)
    }
  }
  for i in choices.indices where choices[i] > 0 {
    // 0, then a binary search down: c/2, 3c/4, 7c/8, … c-1. The first that still fails wins.
    let c = choices[i]
    var tries: [UInt64] = [0]
    // Its low bits alone: small numbers, in case the choice is reduced modulo a range.
    for bits in 1..<64 where c >> UInt64(bits) > 0 { tries.append(c & ((1 << UInt64(bits)) - 1)) }
    var k: UInt64 = 1
    while k < 64, c >> k > 0 {
      tries.append(c - (c >> k))
      k += 1
    }
    tries.append(c - 1)
    // Two down keeps a zigzagged number's sign.
    if c >= 2 { tries.append(c - 2) }
    for smaller in tries where smaller < c {
      var c = choices
      c[i] = smaller
      out.append(c)
    }
  }
  return out
}
