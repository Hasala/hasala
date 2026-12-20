import CoreCategorize
import Foundation
import HasalaSpec
import Testing

@testable import CoreStore

/// The model-answer cache, as plain state:
/// - an answer (a category with its grade, or "unknown") is cached per subject, taxonomy and
///   model tag for 30 days from when it was written; writing again replaces it and restarts it;
/// - purging drops exactly the entries whose 30 days are up, and says how many;
/// - a kept answer is keyed by subject and model tag only, outlives every purge, is replaced by
///   a newer one and goes only when dropped.
struct FMCacheModel: Spec {
  static let subjects = ["cafe example jbr", "مطعم الياسمين الشعبي"]
  static let taxonomies = [String(repeating: "ab", count: 32), String(repeating: "cd", count: 32)]
  static let tags = ["apple-fm/26.1", "cf-clef/1"]
  static let day: Int64 = 86_400_000

  struct Key: Hashable, CustomStringConvertible {
    var subject: Int
    var taxonomy: Int
    var tag: Int
    var description: String { "s\(subject)t\(taxonomy)m\(tag)" }
  }

  enum Answer: Hashable {
    case unknown
    case category(String, autoFile: Bool)
  }

  enum Action: Hashable, CustomStringConvertible {
    case unknown(Key)
    case answer(Key, String, autoFile: Bool)
    case keep(subject: Int, tag: Int, String)
    case drop(subject: Int, tag: Int)
    case purge
    case wait(Int64)

    var description: String {
      switch self {
      case .unknown(let k): "unknown \(k)"
      case .answer(let k, let c, let a): "answer \(k) \(c) auto:\(a)"
      case .keep(let s, let t, let c): "keep s\(s)m\(t) \(c)"
      case .drop(let s, let t): "drop s\(s)m\(t)"
      case .purge: "purge"
      case .wait(let ms): "wait \(ms)ms"
      }
    }
  }

  var now: Int64 = 1_000
  var cache: [Key: (expires: Int64, answer: Answer)] = [:]
  var kept: [Int: String] = [:]  // subject * 2 + tag
  var purged: Int?

  static func == (a: Self, b: Self) -> Bool { a.now == b.now && a.kept == b.kept && a.purged == b.purged && a.entries == b.entries }
  func hash(into h: inout Hasher) {
    h.combine(now)
    h.combine(kept)
    h.combine(entries)
  }
  private var entries: [String] { cache.map { "\($0.key)=\($0.value.expires):\($0.value.answer)" }.sorted() }

  static var keys: [Key] {
    (0..<2).flatMap { s in (0..<2).flatMap { t in (0..<2).map { m in Key(subject: s, taxonomy: t, tag: m) } } }
  }

  var actions: [Action] {
    let some = [Key(subject: 0, taxonomy: 0, tag: 0), Key(subject: 0, taxonomy: 1, tag: 1), Key(subject: 1, taxonomy: 0, tag: 1)]
    return some.map { .unknown($0) } + some.map { .answer($0, $0.tag == 1 ? "dining" : "shopping", autoFile: $0.tag == 1) }
      + [.answer(some[0], "dining", autoFile: false), .keep(subject: 0, tag: 1, "shopping"), .keep(subject: 0, tag: 1, "dining"),
         .keep(subject: 1, tag: 0, "dining"), .drop(subject: 0, tag: 1), .drop(subject: 1, tag: 1), .purge,
         .wait(10 * Self.day), .wait(20 * Self.day - 1), .wait(1)]
  }

  func answer(_ k: Key) -> Answer? { cache[k].flatMap { $0.expires > now ? $0.answer : nil } }

  mutating func apply(_ action: Action) -> Bool {
    purged = nil
    switch action {
    case .unknown(let k): cache[k] = (now + 30 * Self.day, .unknown)
    case .answer(let k, let c, let a): cache[k] = (now + 30 * Self.day, .category(c, autoFile: a))
    case .keep(let s, let t, let c): kept[s * 2 + t] = c
    case .drop(let s, let t): kept[s * 2 + t] = nil
    case .purge:
      let gone = cache.filter { $0.value.expires <= now }.map(\.key)
      for k in gone { cache[k] = nil }
      purged = gone.count
    case .wait(let ms): now += ms
    }
    return true
  }
}

@Suite("CoreStore: fm_cache against its spec")
struct FMCacheSpec {
  typealias F = FMCacheModel

  final class Real {
    let cache: FMCache
    var now: Int64 = 1_000
    var purged: Int?
    init() { cache = FMCache(try! LedgerStore.inMemory()) }
  }

  static var twin: Twin<FMCacheModel, Real> {
    Twin(
      make: { Real() },
      apply: { real, action in
        let c = real.cache
        real.purged = nil
        do {
          switch action {
          case .unknown(let k):
            try c.recordUnknown([(subject: F.subjects[k.subject], modelTag: F.tags[k.tag])], taxonomyHash: F.taxonomies[k.taxonomy], now: real.now)
          case .answer(let k, let category, let auto):
            try c.recordAnswers(
              [.init(subject: F.subjects[k.subject], category: category, modelTag: F.tags[k.tag], autoFile: auto)], taxonomyHash: F.taxonomies[k.taxonomy],
              now: real.now)
          case .keep(let s, let t, let category):
            try c.keepAnswers([.init(subject: F.subjects[s], category: category, modelTag: F.tags[t])])
          case .drop(let s, let t):
            try c.dropKept([(subject: F.subjects[s], modelTag: F.tags[t])])
          case .purge:
            real.purged = try c.purgeExpired(now: real.now)
          case .wait(let ms):
            real.now += ms
          }
          return true
        } catch {
          return false
        }
      },
      differences: { real, model in
        var out: [String] = []
        do {
          if real.purged != model.purged { out.append("purge dropped \(real.purged ?? -1), want \(model.purged ?? -1)") }
          for k in F.keys {
            let got = try real.cache.answer(subject: F.subjects[k.subject], taxonomyHash: F.taxonomies[k.taxonomy], modelTag: F.tags[k.tag], now: real.now)
            let want: CachedAnswer? =
              switch model.answer(k) {
              case nil: nil
              case .unknown: .unknown
              case .category(let c, let a): .category(c, autoFile: a)
              }
            if got != want { out.append("\(k): \(String(describing: got)), want \(String(describing: want))") }
          }
          for s in 0..<2 {
            for t in 0..<2 {
              let got = try real.cache.keptAnswer(subject: F.subjects[s], modelTag: F.tags[t])
              if got != model.kept[s * 2 + t] { out.append("kept s\(s)m\(t): \(got ?? "nil"), want \(model.kept[s * 2 + t] ?? "nil")") }
            }
          }
          if try real.cache.count() != model.cache.count { out.append("\(try real.cache.count()) entries, want \(model.cache.count)") }
          if try real.cache.keptCount() != model.kept.count { out.append("\(try real.cache.keptCount()) kept, want \(model.kept.count)") }
        } catch {
          out.append("read failed: \(error)")
        }
        return out
      })
  }

  @Test("every sequence of two cache steps does what the spec does")
  func exhaustive() throws {
    try explore(from: FMCacheModel(), Self.twin, depth: 2)
  }

  @Test("long runs of cache steps do what the spec does")
  func walks() throws {
    try walk(from: FMCacheModel(), Self.twin, walks: 100, steps: 40)
  }
}
