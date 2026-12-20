import Foundation
import Synchronization
import Testing

@testable import CoreCategorize

struct Table: CategoryLookup {
  var retired: [String] = []
  func info(_ id: String) -> CategoryInfo? {
    guard let b = TaxonomyV1.builtin(id) else { return nil }
    return CategoryInfo(id: b.id, name: b.name, kind: b.kind, bucket: b.bucket, icon: b.icon, active: !retired.contains(id), builtin: true, sortKey: b.sortKey)
  }
}

@Suite("CoreCategorize")
struct CoreCategorizeTests {
  static let dictionary = try! MerchantDictionary.bundled().get()

  @Test("latin.json subset: the gate passes Latin merchants only")
  func latin() {
    for s in ["talabat", "café de flore", "carrefour 24", "noon.com", "starbucks difc", "zara"] { #expect(LatinGate.passes(s), "\(s)") }
    for s in ["كارفور", "٧-١١", "ab", "pizza 🍕", "talabat كارفور", "12345"] { #expect(!LatinGate.passes(s), "\(s)") }
  }

  @Test("model tier: allowed set, prompt, budget and refusal handling")
  func modelTier() async {
    let infos = TaxonomyV1.builtins
    let allowed = ModelTier.allowed(infos)
    #expect(allowed.map(\.id) == ["rent", "utilities", "groceries", "transport", "healthcare", "insurance", "dining", "entertainment", "shopping", "travel", "subscriptions"])
    #expect(ModelTier.instructions(allowed).contains("- groceries: Groceries (supermarkets and grocery stores)"))
    #expect(ModelTier.prompt(subject: "café  de flore") == "Merchant: caf de flore")

    final class Fake: CategoryModel, @unchecked Sendable {
      let calls = Mutex(0)
      let modelTag = "apple-fm/26.1"
      func availability() -> ModelAvailability { .available }
      func suggest(subject: String, allowed: [AllowedCategory]) async -> ModelAnswer {
        calls.withLock { $0 += 1 }
        if subject.hasPrefix("zuma") { return .category("dining") }
        if subject.hasPrefix("weird") { return .category("salary") }
        return .unknown
      }
    }
    let fake = Fake()
    let r = await ModelTier.run(
      subjects: ["zuma", "zuma", "weird place", "كارفور", "mystery shop"], model: fake, allowed: allowed, context: .foreground,
      now: { 0 })
    #expect(r.suggestions == [ModelTier.Suggestion(subject: "zuma", category: "dining")])
    #expect(r.unknown == ["weird place", "mystery shop"])
    #expect(fake.calls.withLock { $0 } == 3)
    let none = await ModelTier.run(subjects: ["zuma"], model: fake, allowed: allowed, context: .refresh, now: { 0 })
    #expect(none.suggestions.isEmpty)
    #expect(ModelTier.cacheKey(subject: "zuma", taxonomyHash: ModelTier.taxonomyHash(allowed), modelTag: fake.modelTag).utf8.count == 64)
  }

  @Test("model tier: a hung call times out and is skipped; a context overflow is retried once")
  func modelTimeouts() async {
    let allowed = ModelTier.allowed(TaxonomyV1.builtins)
    final class Hangs: CategoryModel, @unchecked Sendable {
      let calls = Mutex([String: Int]())
      let hangAnswered = Mutex(false)
      let modelTag = "apple-fm/26.1"
      func availability() -> ModelAvailability { .available }
      func suggest(subject: String, allowed: [AllowedCategory]) async -> ModelAnswer {
        let n = calls.withLock { c -> Int in
          c[subject, default: 0] += 1
          return c[subject]!
        }
        switch subject {
        case "hang forever":
          await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + 300) { k.resume() }
          }
          hangAnswered.withLock { $0 = true }
          return .category("shopping")
        case "overflow once": return n == 1 ? .failed(.contextOverflow) : .category("dining")
        case "overflow twice": return .failed(.contextOverflow)
        default: return .category("groceries")
        }
      }
    }
    let m = Hangs()
    let r = await ModelTier.run(
      subjects: ["hang forever", "overflow once", "overflow twice", "spinneys"], model: m, allowed: allowed, context: .foreground, now: { 0 },
      callTimeout: .milliseconds(200))
    #expect(!m.hangAnswered.withLock { $0 })
    #expect(r.suggestions == [.init(subject: "overflow once", category: "dining"), .init(subject: "spinneys", category: "groceries")])
    #expect(r.unknown.isEmpty && r.stoppedBy == nil)
    #expect(m.calls.withLock { $0 } == ["hang forever": 1, "overflow once": 2, "overflow twice": 2, "spinneys": 1])
    #expect(ModelTier.Context.foreground.budget.callMs == 6_000)
  }
}
