import Foundation
import HasalaSpec
import Testing

@testable import CoreCategorize

/// A category table with some built-ins retired.
struct RetiredTable: CategoryLookup {
  var retired: Set<String> = []
  func info(_ id: String) -> CategoryInfo? {
    guard let b = TaxonomyV1.builtin(id) else { return nil }
    return CategoryInfo(
      id: b.id, name: b.name, kind: b.kind, bucket: b.bucket, icon: b.icon, active: !retired.contains(id), builtin: true, sortKey: b.sortKey)
  }
}

/// The first two stages of categorization (`Categorizer.decide`, `Sweep.plan`):
///
/// - A user rule that matches wins; only when none does is the UAE merchant dictionary asked.
/// - A rule or entry whose category is retired is passed over as if it were not there.
/// - On a credit, a spending category is only suggested, never filed; other kinds file as on a debit.
/// - The sweep re-files a row when the decision differs from what it holds, keeping its needs_review;
///   it never un-files, never touches the person's own or held rows, and queues for the models only
///   unfiled debits that neither stage decides.
@Suite("Spec: rules, then the dictionary")
struct CategorizerSpec {
  static let bundled = try! MerchantDictionary.bundled().get()

  /// The bundled entries that hit a merchant below, and a few others, in their order: the rules
  /// read the same, and building a categorizer stays cheap enough to do on every generated case.
  static let dictionary: MerchantDictionary = {
    let prepared = Matcher.prepare(rules: [], entries: bundled.entries).entries
    let kept = bundled.entries.enumerated().filter { i, _ in
      i < 20 || merchants.contains { m in !Canon.subject(m).isEmpty && prepared[i].hits(Array(Canon.subject(m).utf8)) }
    }.map(\.element)
    return MerchantDictionary(bundle: bundled.bundle, entries: kept, defects: [])
  }()

  static let merchants = [
    "TALABAT DUBAI", "CARREFOUR MOE", "كارفور السيف", "OWN ACCOUNT TRNSFER", "NETFLIX.COM", "CAREEM FOOD 12", "QASR CORNER STORE",
    "ZZ TEST SHOP 9", "SPINNEYS JLT", "   ", "",
  ]
  static let patterns = ["carrefour", "talabat", "qasr", "own account", "zz test shop 9", "netflix.com", "spinneys", "careem"]
  static let categories = ["shopping", "dining", "groceries", "rent", "salary", "transfer", "refunds"]

  struct Setup: CustomStringConvertible {
    var rules: [RuleInput]
    var retired: Set<String>
    var description: String {
      "rules \(rules.map { "\($0.id.suffix(2)) \($0.patterns) \($0.match) → \($0.category) p\($0.priority)\($0.enabled ? "" : " off")" }) retired \(retired.sorted())"
    }
  }

  nonisolated(unsafe) static let rule: Gen<RuleInput> = zip(
    zip(Gen.int(0...99), zip(Gen.element(of: patterns), Gen.element(of: patterns).array(max: 2)).map { [$0] + $1 }, Gen.element(of: ["contains", "exact", "starts_with"])),
    Gen.element(of: categories), zip(Gen.int(Int64(1)...20), Gen.int(0...7))
  ).map { a, category, p in
    RuleInput(id: String(format: "01JC000000000000000000R%03d", a.0), patterns: a.1, match: a.2, category: category, priority: p.0, enabled: p.1 != 0)
  }

  nonisolated(unsafe) static let setup: Gen<Setup> = zip(rule.array(max: 4), Gen.element(of: ["shopping", "groceries", "transfer", "dining"]).array(max: 2))
    .map { rules, retired in
      var seen: Set<String> = []
      return Setup(rules: rules.filter { seen.insert($0.id).inserted }, retired: Set(retired))
    }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("a rule beats the dictionary, retired categories are passed over, and a credit only suggests spending")
  func decide() throws {
    try forAll(Self.setup, count: 200) { s in
      let table = RetiredTable(retired: s.retired)
      let all = Categorizer(rules: s.rules, dictionary: Self.dictionary, categories: table)
      let rulesOnly = Categorizer(rules: s.rules, dictionary: .empty, categories: table)
      let dictOnly = Categorizer(rules: [], dictionary: Self.dictionary, categories: table)
      let live = Categorizer(
        rules: s.rules.filter { !s.retired.contains($0.category) },
        dictionary: MerchantDictionary(bundle: Self.dictionary.bundle, entries: Self.dictionary.entries.filter { !s.retired.contains($0.category) }, defects: []),
        categories: RetiredTable())
      for m in Self.merchants {
        let debit = all.decide(merchantRaw: m, direction: .debit)
        let byRule = rulesOnly.decide(merchantRaw: m, direction: .debit)
        let want = byRule != .none ? byRule : dictOnly.decide(merchantRaw: m, direction: .debit)
        guard debit == want else { throw Wrong(description: "\(m): \(debit) want \(want)") }
        guard debit == live.decide(merchantRaw: m, direction: .debit) else { throw Wrong(description: "\(m): a retired category was used") }
        let credit = all.decide(merchantRaw: m, direction: .credit)
        let spending = debit.category.flatMap { TaxonomyV1.builtin($0) }?.kind == .spending
        let wantCredit = spending ? Decision(category: nil, source: .none, display: debit.display, suggested: debit.category) : debit
        guard credit == wantCredit else { throw Wrong(description: "\(m) credit: \(credit) want \(wantCredit)") }
      }
      return true
    }
  }

  nonisolated(unsafe) static let row: Gen<SweepRow> = zip(
    zip(Gen.element(of: merchants), Gen.element(of: [Direction.debit, .debit, .credit, nil]), Gen.element(of: [nil, "groceries", "dining"])),
    zip(Gen.element(of: [SweepRow.SourceKind.none, .user, .held, .rule, .dictionary, .model]), Gen.element(of: [nil, "x", "01JC000000000000000000R001"])),
    zip(Gen.bool, Gen.int(0...7))
  ).map { a, b, c in
    SweepRow(id: "t", merchantRaw: a.0, direction: a.1, category: a.2, sourceKind: b.0, sourceRef: b.1, needsReview: c.0, candidate: c.1 != 0)
  }

  @Test("the sweep re-files what changed, never un-files, leaves the person's and held rows, and queues the undecided")
  func sweep() throws {
    try forAll(zip(Self.setup, Self.row.array(max: 8)), count: 200) { s, generated in
      let rows = generated.enumerated().map { i, r in
        SweepRow(
          id: "t\(i)", merchantRaw: r.merchantRaw, direction: r.direction, category: r.category, sourceKind: r.sourceKind, sourceRef: r.sourceRef,
          needsReview: r.needsReview, candidate: r.candidate)
      }
      let c = Categorizer(rules: s.rules, dictionary: Self.dictionary, categories: RetiredTable(retired: s.retired))
      let (actions, queue) = Sweep.plan(rows, c)
      var wantActions: [SweepAction] = []
      var wantQueue: [String] = []
      for r in rows where r.candidate && r.sourceKind != .user && r.sourceKind != .held {
        guard let dir = r.direction else { continue }
        let d = c.decide(merchantRaw: r.merchantRaw, direction: dir)
        guard let category = d.category else {
          if r.category == nil && dir == .debit { wantQueue.append(r.id) }
          continue
        }
        let (kind, ref): (SweepRow.SourceKind, String?) =
          switch d.source {
          case .rule(let id): (.rule, id)
          case .dictionary(let b, let e): (.dictionary, "\(b)|\(e)")
          case .none: (.none, nil)
          }
        if (r.category, r.sourceKind, r.sourceRef) != (category, kind, ref) {
          wantActions.append(SweepAction(txnID: r.id, category: category, source: d.source, needsReview: r.needsReview))
        }
      }
      guard actions == wantActions else { throw Wrong(description: "actions \(actions) want \(wantActions)") }
      guard queue.map(\.id) == wantQueue else { throw Wrong(description: "queue \(queue.map(\.id)) want \(wantQueue)") }
      return true
    }
  }

  @Test("the bundled dictionary: loads clean, refuses regex, income and refund entries, files own-account transfers both ways")
  func dictionary() {
    #expect(Self.bundled.bundle == DictionaryManifest.bundle)
    #expect(Self.bundled.entries.count == DictionaryManifest.entries)
    #expect(Self.bundled.defects.isEmpty)
    let doc = #"{"format":"hasala.merchant-dictionary","format_version":1,"bundle":"2026.10.11-1","taxonomy":1,"entries":[{"m":"regex","p":"^x","c":"dining"},{"m":"contains","p":"acme","c":"salary"},{"m":"contains","p":"ACME","c":"dining"},{"m":"contains","p":"acme","c":"dining"},{"m":"contains","p":"acme refund","c":"refunds"},{"m":"contains","p":"acme own","c":"transfer"}]}"#
    let bytes = Array(doc.utf8)
    #expect(MerchantDictionary.load(bytes, expectedSHA256: String(repeating: "0", count: 64)) == .failure(.digestMismatch))
    let d = try! MerchantDictionary.load(bytes, expectedSHA256: nil).get()
    #expect(d.entries.map(\.category) == ["dining", "transfer"])
    #expect(d.defects.map(\.code) == ["regex_not_allowed", "category_not_spending", "pattern_not_canonical", "category_not_spending"])
    let c = Categorizer(rules: [], dictionary: Self.bundled, categories: RetiredTable())
    for (m, dir) in [("DIB OWN ACCOUNT TRANSFER", Direction.debit), ("OWN ACCOUNT TRNSFER", .debit), ("OWN ACCOUNT TRNSFER", .credit)] {
      let d = c.decide(merchantRaw: m, direction: dir)
      #expect(d.category == "transfer" && d.display == "Own account transfer" && d.suggested == nil, "\(m) \(dir)")
    }
    for m in ["DIB TRANSFER", "SAMPLE BANK PJSC", "MB FUND TRANSFER DEBIT", "OUTWARD UAE FUNDS TRANS IPI", "ACC TO ACC TRANSFER CREDIT"] {
      #expect(c.decide(merchantRaw: m, direction: .debit).category == nil, "\(m)")
    }
    #expect(c.decide(merchantRaw: "TALABAT DUBAI", direction: .debit).source == .dictionary(bundle: DictionaryManifest.bundle, entry: "contains:talabat"))
    #expect(c.decide(merchantRaw: "كارفور السيف", direction: .debit).category == "groceries")
  }
}
