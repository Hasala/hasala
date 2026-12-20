import CorePrimitives
import CoreResources
import Foundation
import Testing

@testable import CoreTemplate

private func codes(_ p: String, _ flags: [String] = []) -> [Dialect.Reason] { Dialect.validate(p, flags: flags) }

private func match(_ p: String, _ text: String, ci: Bool = false) throws -> String? {
  let re = try ICUPattern.compile(p, caseInsensitive: ci)
  let u = Array(text.utf16)
  return try re.firstMatch(in: u).map { String(decoding: u[$0.range], as: UTF16.self) }
}

private func repoRoot() -> URL {
  var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  while dir.path != "/" {
    if FileManager.default.fileExists(atPath: dir.appendingPathComponent("server/internal/tmpl/seed").path) { return dir }
    dir.deleteLastPathComponent()
  }
  return dir
}

@Suite("dialect rules (tmpl/dialect.test.ts)")
struct DialectRuleTests {
  /// The dialect's verdicts, as a table: a pattern and the code it must earn (nil: none).
  static let table: [(String, Dialect.Reason?)] =
    // the polynomial backtracking shapes are refused
    [
      "[0-9]+[0-9]+z", "[0-9]+[0-9]+[0-9]+[0-9]+z", "[^\\n]+X[^\\n]+Y", "[^\\n]+X[^\\n]+Y[^\\n]+Z",
      "(?P<v>[0-9]+)[0-9]+z", "[0-9]{2,}[0-9]{3,}z", "(a+)(b+)", "(a+|b)c+",
    ].map { ($0, Dialect.Reason.multipleUnboundedQuantifiers) }
    // a variable-length repetition inside a repeated group is refused
    + [
      "(?:[a-z0-9 ]{1,8}){8}z", "(?:(?:[a-z]{1,4}){4}){4}z", "(?:[a-z0-9 ]{1,4}){8}z", "(?:a?){60}", "(?:a|aa){30}",
      "(?:a|){40}", "(?P<v>[0-9]{1,4}){2}", "(?:[0-9]{1,4}){2,4}", "(?:[0-9]{1,4}){0,2}", "(?:a{1,4}?){4}",
      "(?:(?:a|bcd)x){2}",
    ].map { ($0, Dialect.Reason.nestedVariableRepetition) }
    // the backtracking width of one branch is bounded; alternatives add, concatenation multiplies
    + [
      "[a-z]{1,8}[a-z]{1,8}[a-z]{1,8}[a-z]{1,8}[a-z]{1,8}[a-z]{1,8}[a-z]{1,8}[a-z]{1,8}z", "[0-9]{1,64}[0-9]{1,64}z",
      "[0-9]{1,25}[0-9]{1,41}z", "a?a?a?a?a?a?a?a?a?a?a?bz", "(?:a|bcd){20}", "x{0,24}x{0,24}|y{0,24}y{0,24}",
    ].map { ($0, Dialect.Reason.repetitionWidthTooLarge) }
    // what JavaScript-u refuses to compile is not_compilable here too, and so is a count over Go's repeat limit
    + ["a]", "a}", "[z-a]", "[\\d-z]", "[a-\\w]", "[a--b]", "a{1001,}"].map { ($0, Dialect.Reason.notCompilable) }
    // a count Go cannot hold is malformed; \s is refused; lengths are runes
    + [
      ("a{99999999999999999999}", .malformedRepetition), ("المبلغ\\s", .escapePerlSpace),
      (String(repeating: "🏪", count: Dialect.maxPatternRunes + 1), .patternTooLong),
    ]
    // still expressible: one unbounded quantifier per branch, every seed anchor, bounded widths
    + [
      "[0-9]{2,}z", "[0-9]+z|[a-z]+q", "(a+|b+)c",
      "المبلغ\\n(?P<ccy>[A-Z]{3} )?(?P<amt>[0-9][0-9,]{0,24}\\.[0-9]{2})", "الدفع الى\\n(?P<v>[^\\n]+)",
      "رقم البطاقة\\n(?P<v>[^ \\n]+)", "بتاريخ (?P<d>[0-9]{2}-[0-9]{2}-[0-9]{4})",
      "(?P<ccy>[A-Z]{3} )?(?P<amt>[0-9][0-9,]{0,24}\\.[0-9]{2})[ \\t\\n\\f\\r]has been[ \\t\\n\\f\\r](?:withdrawn|debited|deducted)[ \\t\\n\\f\\r]from your account",
      "(?P<ccy>[A-Z]{3})(?P<amt>[0-9][0-9,]{0,24}\\.[0-9]{2})[ \\t\\n\\f\\r]has been[ \\t\\n\\f\\r](?:credited|deposited)[ \\t\\n\\f\\r](?:in)?to your account",
      "(?P<ccy>[A-Z]{3} ?)?(?P<amt>[0-9][0-9,]{0,24}\\.[0-9]{2})[ \\t\\n\\f\\r]has been[ \\t\\n\\f\\r](?:credited|deposited)[ \\t\\n\\f\\r](?:in)?to your account",
      "account ending with[ \\t\\n\\f\\r]+(?P<v>[0-9]{4})", "Debit Amount:\\n(?P<ccy>[A-Z]{3} ?)?(?P<amt>[0-9][0-9,]{0,24}\\.[0-9]{2})",
      "Transaction Date:\\n(?P<d>[^\\n]+)", "Beneficiary Name:\\n(?P<v>[^\\n]+)", "DEBIT$",
      "([0-9]{1,4})?", "([0-9]{1,4}){0,1}", "([0-9]{1,4}){1}", "(?:[a-z]{8}){8}", "[a-z]{1,64}", "(?:ab|cd){8}",
      "[0-9]{4,16}", "\\(a{1,4}\\){4}", "(?:[a{1,4}]x){4}",
      "[0-9]{1,32}[0-9]{1,32}z", "[0-9]{1,25}[0-9]{1,40}z", "a?a?a?a?a?a?a?a?a?a?bz", "[0-9]{3,48}z", "x{0,24}x{0,19}|y{0,24}y{0,19}",
      "a{1000,}", "[a-b-c]", "[--a]", "[a-]", "[-a]", "a|", "()", "(?:)", String(repeating: "🏪", count: Dialect.maxPatternRunes),
    ].map { ($0, nil) }

  @Test("each pattern in the table earns its code (and nothing else when it is a syntax code); flags are checked")
  func table() {
    let shapes: [Dialect.Reason] = [.multipleUnboundedQuantifiers, .nestedVariableRepetition, .repetitionWidthTooLarge]
    for (p, code) in Self.table {
      let got = codes(p)
      if let code {
        #expect(shapes.contains(code) ? got.contains(code) : got == [code], "\(p): \(got)")
      } else {
        #expect(got == [], "\(p): \(got)")
      }
    }
    #expect(codes("a", ["i"]) == [])
    #expect(codes("a", ["g"]) == [.flagNotAllowed])
    #expect(codes("a", ["i", "i"]) == [.duplicateFlag])
  }
}

@Suite("ICU translation semantics")
struct EngineTests {
  /// ICU answers as Go does: a pattern, a text, case folding, and the first match (nil: none).
  static let matches: [(String, String, Bool, String?)] = [
    // $ is the end of input only, and ^ the start only
    ("abc$", "abc\n", false, nil), ("abc$", "abc", false, "abc"), ("^b", "a\nb", false, nil), ("DEBIT$", "x DEBIT", true, "DEBIT"),
    // \d and \w are ASCII; [0-9] never matches Arabic-Indic digits
    ("\\d", "٢", false, nil), ("[0-9]", "٢٥", false, nil), ("\\w", "é", false, nil), ("\\W", "é", false, "é"), ("\\D+", "ab12", false, "ab"),
    // case-insensitive matching is SIMPLE folding, as in Go and JavaScript-iu
    ("k", "\u{212A}", true, "\u{212A}"), ("s", "\u{17F}", true, "\u{17F}"), ("[a-z]", "\u{212A}", true, "\u{212A}"),
    ("\\w", "\u{17F}", true, "\u{17F}"), ("\\w", "\u{17F}", false, nil), ("[^a-z]", "\u{212A}", true, nil), ("\\W", "K", true, nil),
    ("ss", "ß", true, nil), ("fi", "\u{FB01}", true, nil), ("aed", "AED", true, "AED"),
    // ICU set operators and nested sets have no meaning in a translated pattern
    ("[a&&b]", "&", false, "&"), ("[a&&b]", "b", false, "b"), ("[\\^x]", "^", false, "^"),
    // empty and full classes compile; an empty text is searchable
    ("[^\\d\\D]", "abc", false, nil), ("[\\d\\D]", "\u{10FFFF}", false, "\u{10FFFF}"), ("a?", "", false, ""), ("🏪+", "x🏪🏪y", false, "🏪🏪"),
  ]

  @Test("each translated pattern in the table finds the match Go finds")
  func matchTable() throws {
    for (p, text, ci, want) in Self.matches {
      #expect(try match(p, text, ci: ci) == want, "\(p) on \(text.debugDescription)")
    }
  }

  @Test("where JavaScript and Go disagree on an accepted pattern, ICU answers as Go does")
  func goSemantics() throws {
    let re = try ICUPattern.compile("(?:(?P<v>a)|b){2}", caseInsensitive: false)
    #expect(Dialect.validatePattern("(?:(?P<v>a)|b){2}", flags: []) == [])
    let u = Array("ab".utf16)
    let m = try #require(try re.firstMatch(in: u))
    #expect(m.groups[0] == 0..<1)
    #expect(try match("[a-z]", "\u{212A}", ci: true) == "\u{212A}")
    #expect(Dialect.validatePattern("(?:^b)?A", flags: []) == [])
    let anchored = try ICUPattern.compile("(?:^b)?A", caseInsensitive: false)
    let text = Array("c A".utf16)
    #expect(try anchored.firstMatch(in: text)?.range == 2..<3)
  }

  @Test("named groups (underscores included) map to ICU's numbered groups; absent and empty differ")
  func groups() throws {
    let re = try ICUPattern.compile("(?P<a_b>x)?(y)(?P<c>z*)", caseInsensitive: false)
    #expect(re.groups == ["a_b", nil, "c"])
    let u = Array("y".utf16)
    let m = try #require(try re.firstMatch(in: u))
    #expect(m.groups[0] == nil)
    #expect(m.groups[1] == 0..<1)
    #expect(m.groups[2] == 1..<1)
  }

  @Test("ICU's time limit stops a dialect-accepted pattern that is pathological in a backtracking engine")
  func timeLimit() throws {
    let re = try ICUPattern.compile("[0-9]{1,32}[0-9]{1,32}z", caseInsensitive: false)
    let body = Array(String(repeating: "1", count: 1_000_000).utf16)
    let start = ContinuousClock.now
    #expect(throws: EngineError.limitExceeded) { try re.firstMatch(in: body) }
    #expect(ContinuousClock.now - start < .seconds(10))
  }

  @Test("a search that fails for any reason but a limit is not reported as a limit")
  func failureIsNotALimit() throws {
    let re = try ICUPattern.compile("a", caseInsensitive: false)
    #expect(throws: EngineError.matchFailed) { try re.firstMatch(in: Array("a".utf16), timeLimit: -1) }
  }

  @Test("ICU's stack limit stopping a search counts as a limit")
  func stackLimit() throws {
    let re = try ICUPattern.compile("(a|b)*z", caseInsensitive: false)
    let body = Array(String(repeating: "a", count: 2_000_000).utf16)
    #expect(throws: EngineError.limitExceeded) { try re.firstMatch(in: body, timeLimit: 0) }
  }

  @Test("one compiled pattern serves concurrent callers")
  func concurrency() async throws {
    let re = try ICUPattern.compile("(?P<v>[0-9]{4})$", caseInsensitive: false)
    try await withThrowingTaskGroup(of: Bool.self) { group in
      for i in 0..<64 {
        group.addTask {
          let s = "card \(1000 + i)"
          let u = Array(s.utf16)
          let m = try re.firstMatch(in: u)
          return m.flatMap { $0.groups[0] }.map { String(decoding: u[$0], as: UTF16.self) } == String(1000 + i)
        }
      }
      for try await ok in group { #expect(ok) }
    }
  }
}

@Suite("executor")
struct ExecutorTests {
  static func definition(_ extra: String = "", required: String = "[\"amount\"]") -> [UInt8] {
    Array(
      """
      {"id":"t.v1","version":1,"bank":"t","normalizer_version":1,"match":{"sender_domain":["t.example"]},
       "default_currency":"AED","date_from":"email","required":\(required),
       "extract":[{"field":"amount","type":"amount","source":"body","patterns":["Amt: (?P<amt>[0-9][0-9,]{0,24}\\\\.[0-9]{2})"]}\(extra)]}
      """.utf8)
  }

  @Test("bounds refuse, never truncate")
  func bounds() throws {
    let t = try CompiledTemplate(json: Self.definition())
    #expect(try t.execute(subject: "", normalizedBody: "Amt: 1.00").matched)
    let big = "Amt: 1.00 " + String(repeating: "x", count: TemplateBounds.maxBodyBytes)
    #expect(try t.execute(subject: "", normalizedBody: big).error == .tooLarge)
    let subj = String(repeating: "x", count: TemplateBounds.maxSubjectBytes + 1)
    #expect(try t.execute(subject: subj, normalizedBody: "Amt: 1.00").error == .tooLarge)
  }

  @Test("a match the time limit stops is refused as too_large, not reported as no match")
  func limitIsTooLarge() throws {
    let def = Array(
      """
      {"id":"t.v1","version":1,"bank":"t","normalizer_version":1,"match":{"sender_domain":["t.example"]},
       "default_currency":"AED","date_from":"email","required":["merchant"],
       "extract":[{"field":"merchant","type":"text","source":"body","patterns":["(?P<v>[0-9]{1,32}[0-9]{1,32})z"]}]}
      """.utf8)
    let t = try CompiledTemplate(json: def)
    let r = try t.execute(subject: "", normalizedBody: String(repeating: "1", count: 1_000_000))
    #expect(r.error == .tooLarge)
    #expect(!r.matched)
  }

  @Test("only a limit refuses the message as too_large; another engine failure is not a verdict on it")
  func engineFailureIsNotTooLarge() {
    #expect(CompiledTemplate.runError(.limitExceeded) == .limitExceeded)
    #expect(CompiledTemplate.runError(.matchFailed) == .definition)
    #expect(CompiledTemplate.runError(.notCompilable) == .definition)
  }

  @Test("a cancelled task stops before the next pattern search and records no verdict")
  func cancellation() async throws {
    let t = try CompiledTemplate(json: Self.definition())
    let task = Task { () -> TemplateError? in
      withUnsafeCurrentTask { $0?.cancel() }
      do throws(TemplateError) {
        _ = try t.execute(subject: "", normalizedBody: "Amt: 1.00")
        return nil
      } catch {
        return error
      }
    }
    #expect(await task.value == .cancelled)
    #expect(try t.execute(subject: "", normalizedBody: "Amt: 1.00").matched)
  }

  @Test("load-time refusals: dialect, unknown fields, impossible requirements")
  func refusals() throws {
    let bad = Array(
      """
      {"id":"t.v1","version":1,"bank":"t","normalizer_version":1,"match":{"sender_domain":["t"]},
       "default_currency":"AED","date_from":"email","required":["amount"],
       "extract":[{"field":"amount","type":"amount","source":"body","patterns":["(?P<amt>.+)"]}]}
      """.utf8)
    #expect(throws: TemplateError.self) { try CompiledTemplate(json: bad) }
    do throws(TemplateError) {
      _ = try CompiledTemplate(json: bad)
    } catch .dialect(_, let c) {
      #expect(c == ["bare_dot"])
    } catch {
      Issue.record("expected a dialect error, got \(error)")
    }
    #expect(throws: TemplateError.self) { try CompiledTemplate(json: Self.definition(required: "[\"toString\"]")) }
    #expect(throws: TemplateError.self) { try CompiledTemplate(json: Self.definition(required: "[\"is_transfer\"]")) }
    #expect(throws: TemplateError.self) { try CompiledTemplate(json: Array("{\"version\":\"1\"}".utf8)) }
  }
}

@Suite("bundled templates")
struct BundledTemplateTests {
  @Test("the bundle loads every seed template, and they are the server's seed byte for byte")
  func bundle() throws {
    let mail = BundledTemplates.load(channel: .mail)
    let texts = BundledTemplates.load(channel: .sms)
    #expect(mail.skipped == [] && texts.skipped == [])
    #expect(
      mail.templates.map(\.definition.id) == [
        "adib.account.v1", "adib.alert.v1", "dib.account.v1", "dib.card-refund.v1", "dib.card-reversal.v1", "dib.card.v1",
        "dib.money-transfer.v1", "dib.transfer.v1", "enbd.alert.v1", "enbd.transfer.v1",
      ])
    #expect(
      texts.templates.map(\.definition.id) == [
        "dib.sms.card-payment.v1", "dib.sms.credit.v1", "dib.sms.debit.v1", "dib.sms.own-transfer.v1", "dib.sms.purchase.v1",
        "dib.sms.refund.v1", "dib.sms.reversal.v1", "dib.sms.salary.v1", "enbd.sms.bill-payment.v1", "enbd.sms.card-purchase.v1",
        "enbd.sms.cash-withdrawal.v1", "enbd.sms.cheque-deposit.v1", "enbd.sms.credit-card-purchase.v1", "enbd.sms.credit.v1",
        "enbd.sms.debit.v1", "enbd.sms.funds-transfer.v1", "enbd.sms.refund.v1", "enbd.sms.transfer-in.v1",
      ])
    #expect(
      (mail.templates + texts.templates).map(\.definition.id).sorted() == TemplatesManifest.entries.map(\.id).sorted())
    let seed = repoRoot().appendingPathComponent("server/internal/tmpl/seed")
    let seedFiles = try FileManager.default.contentsOfDirectory(atPath: seed.path).filter { $0.hasSuffix(".json") }.sorted()
    #expect(seedFiles == TemplatesManifest.entries.map(\.file))
    for e in TemplatesManifest.entries {
      let bundled = try Data(contentsOf: try #require(CoreResources.bundle.url(forResource: e.file, withExtension: nil, subdirectory: "templates")))
      #expect(bundled == (try Data(contentsOf: seed.appendingPathComponent(e.file))), "\(e.file) differs from the seed")
      #expect(Hex.encode(sha256(bundled)) == e.sha256)
    }
  }

  @Test("a tampered or broken template is skipped and named; the others still load")
  func skips() throws {
    let good = TemplatesManifest.entries[0]
    let entries = [
      good,
      TemplatesManifest.Entry(file: "x.json", id: "x", version: 1, sha256: String(repeating: "0", count: 64)),
      TemplatesManifest.Entry(file: "missing.json", id: "missing", version: 1, sha256: ""),
    ]
    let r = BundledTemplates.load(entries: entries, channel: .mail) { f in
      if f == "missing.json" { return nil }
      return CoreResources.bundle.url(forResource: good.file, withExtension: nil, subdirectory: "templates")
        .flatMap { try? Data(contentsOf: $0) }
    }
    #expect(r.templates.count == 1)
    let want = [
      BundledTemplates.Skipped(id: "x", reason: "sha256"), BundledTemplates.Skipped(id: "missing", reason: "missing"),
    ]
    #expect(r.skipped == want)
  }

  @Test("no hostile body is super-linear against a shipping template, and none trips the time limit")
  func cost() throws {
    let n = 200_000
    func rep(_ s: String, _ k: Int) -> String { String(repeating: s, count: k) }
    let hostile: [(String, String)] = [
      ("digits and commas", rep("1,", n / 2)), ("digits after a currency word", "AED " + rep("1,", n / 2)),
      ("one enormous line", rep("x", n)), ("zeros then a decimal point", rep("0", n) + ".00"),
      ("the DIB amount anchor then a run", "المبلغ\n" + rep("1,", n / 2)),
      ("the DIB amount anchor repeated", rep("المبلغ\n1,", n / 20)),
      ("the DIB merchant anchor repeated", rep("الدفع الى\n", n / 20)),
      ("the ENBD verb, never completed", rep("AED 1.00 has been ", n / 40)), ("newlines only", rep("\n", n)),
      ("a near-miss subject line", rep("account ending with ", n / 40)),
      ("the purchase phrase then a run", "مشتريات بمبلغ " + rep("1,", n / 2)),
      ("the purchase time anchor repeated", rep("12:30 من x", n / 10)),
      ("the balance word repeated", rep("في 05-06-2026 x رصيدك", n / 20)),
      ("the card payment preposition repeated", rep("لبطاقتك المنتهية بـ", n / 20)),
    ]
    let subject = "Transaction advice for your account ending with 8642"
    let hostileSubject = rep("account ending with ", 3_000)
    for t in BundledTemplates.load(channel: .mail).templates + BundledTemplates.load(channel: .sms).templates {
      var runs = hostile.map { ($0.0, subject, $0.1) }
      runs.append(("a hostile subject", hostileSubject, "AED 1.00"))
      for (name, s, b) in runs {
        #expect(b.utf8.count < TemplateBounds.maxBodyBytes && s.utf8.count < TemplateBounds.maxSubjectBytes)
        let start = ContinuousClock.now
        let got = try t.execute(subject: s, normalizedBody: b)
        let took = ContinuousClock.now - start
        #expect(got.error != .tooLarge, "\(t.definition.id) on \(name): stopped by the time limit")
        #expect(took < .seconds(2), "\(t.definition.id) took \(took) on \(name)")
      }
    }
  }

  @Test("every bundled amount anchor has a bounded digit run")
  func boundedAmounts() {
    var checked = 0
    for t in BundledTemplates.load(channel: .mail).templates + BundledTemplates.load(channel: .sms).templates {
      for x in t.definition.extract where x.type == "amount" {
        for p in x.patterns {
          #expect(!p.contains("[0-9,]*"), "\(t.definition.id): \(p)")
          checked += 1
        }
      }
    }
    #expect(checked > 5)
  }
}
