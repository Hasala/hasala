import Foundation
import HasalaMocks
import HasalaModels
import Testing

@Suite("Dashboard export")
struct DashboardExportTests {
  /// 2026-12-23 18:30:00 UTC.
  static let sentAt = Date(timeIntervalSince1970: 1_798_050_600)

  static let categories: [HasalaModels.Category] = [
    .init(id: "groceries", name: "Groceries", bucket: .needs, glyph: .groceries),
    .init(id: "home", name: "Home", bucket: .needs, glyph: .rent),
    .init(id: "travel", name: "Travel", bucket: .wants, glyph: .travel),
    .init(id: "dining", name: "Dining out", bucket: .wants, glyph: .dining),
    .init(id: "savings", name: "Savings", bucket: .savings, glyph: .savingsJar, role: .saving),
    .init(id: "salary", name: "Salary", kind: .income, bucket: .income, glyph: .salary, role: .none),
    .init(id: "refunds", name: "Refunds", kind: .excluded, bucket: .other, glyph: .refunds, role: .none),
    .init(id: "transfer", name: "Transfer", kind: .excluded, bucket: .other, glyph: .transfer, role: .none),
  ]

  static let accounts = [
    Account(id: "current", name: "Example Bank current account", shortName: "Example Bank", last4: "0001",
            kind: .current, balance: .aed(0)),
    Account(id: "card", name: "Example Bank credit card", shortName: "Example Bank card", last4: "0002",
            kind: .credit, balance: .aed(0)),
  ]

  /// "trip" is kept out of the plan, "party" counts in it.
  static let projects = [
    Project(id: "trip", name: "Example trip", glyph: .travel, budget: nil, starts: nil, ends: nil),
    Project(id: "party", name: "Example party", glyph: .flag, budget: nil, starts: nil, ends: nil, countInPlan: true),
  ]

  static func ledger(
    _ txns: [Txn], categories: [HasalaModels.Category] = categories, accounts: [Account] = accounts
  ) -> LedgerState {
    LedgerState(
      categories: categories, accounts: accounts, txns: txns,
      plan: PlanState(income: .aed(0), payday: 28, startingSplit: [50, 30, 20], budgets: [:]), projects: projects,
      profile: ProfileInfo(displayName: "Test", email: "test@example.com"),
      mailbox: MailboxHealth(status: .working, lastEmail: "now", banks: "Example Bank"))
  }

  /// Money out on groceries, by card, on 1 December at noon, unless the test says otherwise.
  static func row(
    _ id: TxnID, _ minor: Int64 = 100_00, _ category: CategoryID? = "groceries", _ direction: Direction = .out,
    day: Int = 1, _ change: (inout Txn) -> Void = { _ in }
  ) -> Txn {
    var t = Txn(id: id, merchant: "Example Shop", amount: .aed(minor), direction: direction,
                postedAt: LocalDateTime(2026, 12, day, 12, 0), accountID: "card", categoryID: category)
    change(&t)
    return t
  }

  static func part(_ id: Int, _ category: CategoryID, _ minor: Int64, currency: String = "AED") -> SplitLine {
    SplitLine(id: id, categoryID: category, amount: Money(minor: minor, currency: currency))
  }

  static func export(_ txns: Txn...) -> DashboardExport { DashboardExport(ledger(txns), sentAt: sentAt) }

  static func brief(_ export: DashboardExport) -> [String] {
    export.transactions.map { "\($0.kind) \($0.amount) \($0.category)" }
  }

  // MARK: The document

  /// The dashboard's own tests read exactly these bytes (`scripts/hasala.fixture.json` there).
  static let fixture = #"""
    {"currency":"AED","format":"hasala.transactions","notCounted":1,"sentAt":"2026-12-23T18:30:00Z","transactions":[\#
    {"account":"Example Bank","amount":1500000,"category":"Salary","date":"2026-11-27","kind":"income",\#
    "merchant":"Example Employer"},\#
    {"account":"Example Bank card","amount":34215,"category":"Groceries","date":"2026-12-01","kind":"spending",\#
    "merchant":"Example Shop"},\#
    {"account":"Example Bank card","amount":12000,"category":"Groceries","date":"2026-12-03","kind":"spending",\#
    "merchant":"Example Store"},\#
    {"account":"Example Bank card","amount":8050,"category":"Home","date":"2026-12-03","kind":"spending",\#
    "merchant":"Example Store"},\#
    {"account":"Example Bank card","amount":-4215,"category":"Groceries","date":"2026-12-05","kind":"spending",\#
    "merchant":"Example Shop"},\#
    {"account":"Example Bank","amount":250000,"category":"Travel","date":"2026-12-10","kind":"project",\#
    "merchant":"Example Air"},\#
    {"amount":5000,"category":"Dining out","date":"2026-12-12","kind":"spending","merchant":"مطعم المثال"}\#
    ],"version":1,"waiting":3}
    """#

  static let fixtureRows = [
    row("pay", 15_000_00, "salary", .in) {
      $0.merchant = "Example Employer"
      $0.accountID = "current"
      $0.postedAt = LocalDateTime(2026, 11, 27, 9, 0)
    },
    row("shop", 342_15),
    row("store", 200_50, day: 3) {
      $0.merchant = "Example Store"
      $0.splits = [part(1, "groceries", 120_00), part(2, "home", 80_50)]
    },
    row("refund", 42_15, "refunds", .in, day: 5) { $0.refundOf = "shop" },
    row("flight", 2_500_00, "travel", day: 10) {
      $0.merchant = "Example Air"
      $0.accountID = "current"
      $0.projectID = "trip"
    },
    row("dinner", 50_00, "dining", day: 12) {
      $0.merchant = "مطعم المثال"
      $0.accountID = nil
    },
    row("no-rate", day: 13) { $0.amount = Money(minor: 20_00, currency: "USD") },
    row("no-category", 100_00, nil, day: 14),
    row("unsure", day: 15) { $0.needsReview = true },
    row("copy", 342_15) { $0.heldCopy = HeldCopy(of: "shop", fromOtherInbox: true) },
    row("archived") { $0.archived = true },
    row("sample") { $0.mailboxMessageID = "sample-1" },
    row("card-payment", 500_00, "transfer") { $0.isTransfer = true },
    row("saved", 500_00, "savings"),
  ]

  @Test func writesTheDocumentTheDashboardReadsByteForByte() throws {
    let bytes = try DashboardExport(Self.ledger(Self.fixtureRows), sentAt: Self.sentAt).encoded()
    #expect(bytes == Data(Self.fixture.utf8), "\(String(decoding: bytes, as: UTF8.self))")
  }

  @Test func aSlashStaysAsItIs() throws {
    let row = Self.row("row") { $0.merchant = "24/7 Example" }
    let text = String(decoding: try Self.export(row).encoded(), as: UTF8.self)
    #expect(text.contains(#""merchant":"24/7 Example""#))
  }

  @Test func theTimeSentIsInWholeSecondsAndUTC() {
    let almostASecondLater = DashboardExport(Self.ledger([]), sentAt: Self.sentAt.addingTimeInterval(0.9))
    #expect(almostASecondLater.sentAt == "2026-12-23T18:30:00Z")
  }

  @Test func theContentIsTheSameUntilTheLedgerChanges() throws {
    var s = Self.ledger(Self.fixtureRows)
    let content = try DashboardExport(s, sentAt: Self.sentAt).content()
    #expect(try DashboardExport(s, sentAt: Self.sentAt.addingTimeInterval(900)).content() == content)
    s.txns[1].categoryID = "home"
    #expect(try DashboardExport(s, sentAt: Self.sentAt).content() != content)
  }

  @Test func theOrderIsTheDayThenTheTimeThenTheID() {
    let rows = [
      Self.row("b", 4_00, day: 2), Self.row("a", 3_00, day: 2), Self.row("z", 1_00, day: 1),
      Self.row("c", 2_00, day: 2) { $0.postedAt.hour = 9 },
      Self.row("d", 11_00, day: 3) { $0.splits = [Self.part(1, "home", 5_00), Self.part(2, "dining", 6_00)] },
    ]
    let export = DashboardExport(Self.ledger(rows), sentAt: Self.sentAt)
    #expect(export.transactions.map(\.amount) == [1_00, 2_00, 3_00, 4_00, 5_00, 6_00])
    #expect(DashboardExport(Self.ledger(rows.reversed()), sentAt: Self.sentAt) == export)
  }

  // MARK: What counts

  /// Holds the list against what Hasala itself shows for the same rows, month by month: the total of `Spending`,
  /// the income and the categories of Insights, and what projects keep out of the plan.
  static func expectAgreement(_ s: LedgerState) {
    let export = DashboardExport(s, sentAt: sentAt)
    let rows = s.txns.filter { !$0.inReview && !$0.isSample }
    var sorted = s
    sorted.txns = rows
    var seen = 0
    for month in Set(rows.map(\.postedAt.date.yearMonth)) {
      let list = export.transactions.filter { $0.date.hasPrefix(month.description) }
      func sum(_ kind: DashboardExport.Kind) -> Int64 { Fils.sum(list.filter { $0.kind == kind }.map(\.amount)) }
      let insights = InsightsEngine.Totals(InsightsEngine.lines(sorted, in: InsightsEngine.wholeMonth(month)))
      #expect(sum(.spending) == Spending.total(sorted, in: month), "spending in \(month)")
      #expect(sum(.spending) == insights.spent, "spending on Insights in \(month)")
      #expect(sum(.income) == insights.income, "income in \(month)")
      let kept = Spending.notCounted(sorted, in: .month(month)).map(\.minor)
      #expect(sum(.project) == Fils.sum(kept), "kept out of the plan in \(month)")

      var here: [String: Int64] = [:]
      for line in list where line.kind == .spending { here[line.category, default: 0] += line.amount }
      var there: [String: Int64] = [:]
      for line in InsightsEngine.lines(s, of: rows, in: InsightsEngine.wholeMonth(month)) where line.kind == .spent {
        there[s.category(line.categoryID)?.name ?? "Uncategorized", default: 0] += line.minor
      }
      #expect(here.filter { $0.value != 0 } == there.filter { $0.value != 0 }, "categories in \(month)")
      seen += list.count
    }
    #expect(seen == export.transactions.count)
    #expect(export.waiting == s.txns.count(where: { $0.inReview && !$0.isSample }))
  }

  @Test(arguments: Scenario.allCases)
  func everyMonthAddsUpToWhatHasalaShows(scenario: Scenario) {
    Self.expectAgreement(scenario.state)
  }

  @Test func theFiguresOfMayasLedger() {
    Self.expectAgreement(MayaLedger.state)
    let export = DashboardExport(MayaLedger.state, sentAt: Self.sentAt)
    let october = export.transactions.filter { $0.date.hasPrefix("2026-10") }
    let september = export.transactions.filter { $0.date.hasPrefix("2026-09") }
    #expect(october.count + september.count == export.transactions.count)
    #expect(october.map(\.kind) == Array(repeating: .spending, count: 18))
    #expect(Fils.sum(october.map(\.amount)) == 10_288_34)
    #expect(Fils.sum(september.filter { $0.kind == .spending }.map(\.amount)) == 689_80)
    #expect(Fils.sum(september.filter { $0.kind == .project }.map(\.amount)) == 4_860_00)
    #expect(export.waiting == 6)
    #expect(export.notCounted == 0)
  }

  /// What a row, or a part of a split one, comes to: from the rules in words, not from the engines.
  ///
  /// - Money out in a spending category is spending. Money in is negative spending, marked as a refund or not.
  /// - Money in in an income category is income, also in a project kept out of the plan.
  /// - Savings and excluded categories are never sent. Only a refund counts, in the category of its purchase.
  /// - Hasala counts three things neither as spending nor as income, so they give no line either: money out in an
  ///   income category, money in that is no refund and whose category is gone, and a part whose category is gone.
  static func expected(
    _ category: CategoryID, _ direction: Direction, _ minor: Int64, isRefund: Bool, isPart: Bool, project: ProjectID?
  ) -> String? {
    let spending = "\(project == "trip" ? "project" : "spending") \(direction == .out ? minor : -minor)"
    switch category {
    case "groceries": return "\(spending) Groceries"
    case "salary": return direction == .in ? "income \(minor) Salary" : nil
    case "refunds": return isPart ? nil : "\(spending) Uncategorized"
    case "gone": return isPart || (direction == .in && !isRefund) ? nil : "\(spending) Uncategorized"
    default: return nil
    }
  }

  @Test(arguments: ["groceries", "salary", "savings", "transfer", "refunds", "gone"], [Direction.out, .in])
  func everyWayToFileARowGivesOneLineOrHasAReasonForNone(category: CategoryID, direction: Direction) {
    for project in [nil, "party", "trip", "gone"] as [ProjectID?] {
      for isRefund in [false, true] {
        func rows(_ currency: String) -> (whole: Txn, split: Txn) {
          let whole = Self.row("row", 60_00, category, direction) {
            $0.amount = Money(minor: 60_00, currency: currency)
            $0.projectID = project
            $0.isRefund = isRefund
          }
          var split = whole
          split.amount = Money(minor: 100_00, currency: currency)
          split.splits = [
            Self.part(1, category, 60_00, currency: currency), Self.part(2, "dining", 40_00, currency: currency),
          ]
          return (whole, split)
        }
        let what: Comment = "project \(project ?? "none"), refund \(isRefund)"
        let home = rows("AED")
        let whole = Self.expected(category, direction, 60_00, isRefund: isRefund, isPart: false, project: project)
        #expect(Self.brief(Self.export(home.whole)) == [whole].compactMap { $0 }, what)
        #expect(Self.export(home.whole).notCounted == 0, what)

        let part = Self.expected(category, direction, 60_00, isRefund: isRefund, isPart: true, project: project)
        let dining = "\(project == "trip" ? "project" : "spending") \(direction == .out ? 40_00 : -40_00) Dining out"
        #expect(Set(Self.brief(Self.export(home.split))) == Set([part, dining].compactMap { $0 }), what)
        #expect(Self.export(home.split).transactions.count == (part == nil ? 1 : 2), what)

        // Without an exchange rate the same rows give nothing, and count once if they would have given a line.
        let foreign = rows("USD")
        #expect(Self.export(foreign.whole).transactions.isEmpty, what)
        #expect(Self.export(foreign.whole).notCounted == (whole == nil ? 0 : 1), what)
        #expect(Self.export(foreign.split).transactions.isEmpty, what)
        #expect(Self.export(foreign.split).notCounted == 1, what)

        for row in [home.whole, home.split, foreign.whole, foreign.split] { Self.expectAgreement(Self.ledger([row])) }
      }
    }
  }

  @Test func aRefundGoesToTheCategoryOfItsPurchase() {
    let purchase = Self.row("purchase", 100_00, "dining")
    let refund = Self.row("refund", 30_00, "refunds", .in, day: 2) {
      $0.isRefund = true
      $0.refundOf = "purchase"
    }
    #expect(Self.brief(Self.export(purchase, refund)) == ["spending 10000 Dining out", "spending -3000 Dining out"])
    #expect(Self.brief(Self.export(refund)) == ["spending -3000 Uncategorized"])
  }

  @Test func aSplitRowWithOnePartWithoutARateSendsTheOtherAndIsCounted() {
    let split = Self.row("split") {
      $0.splits = [Self.part(1, "home", 60_00), Self.part(2, "dining", 40_00)]
      $0.splits[1].homeMinor = nil
    }
    #expect(Self.brief(Self.export(split)) == ["spending 6000 Home"])
    #expect(Self.export(split).notCounted == 1)
  }

  @Test func rowsInReviewStayOnTheIPhoneAndAreCounted() {
    var s = Self.ledger([
      Self.row("new", 1_00, nil), Self.row("skipped", 1_00, nil),
      Self.row("unsure") { $0.needsReview = true },
      Self.row("rejected") {
        $0.categorySource = .model(tag: nil)
        $0.rejectedCategories = ["groceries"]
      },
      Self.row("copy") { $0.heldCopy = HeldCopy(of: "new", fromOtherInbox: true) },
      Self.row("same") { $0.samePurchase = SamePurchaseMatch(of: "new") },
      Self.row("no-rate", 1_00, nil) { $0.amount = Money(minor: 1_00, currency: "USD") },
    ])
    s.skippedReview = ["skipped"]
    let export = DashboardExport(s, sentAt: Self.sentAt)
    #expect(export.transactions.isEmpty)
    #expect(export.waiting == 7)
    #expect(export.notCounted == 0)
  }

  @Test func whatIsNeverSentIsNotCountedEither() {
    let never = [
      Self.row("archived") { $0.archived = true }, Self.row("archived-new", 1_00, nil) { $0.archived = true },
      Self.row("sample") { $0.mailboxMessageID = "sample-1" },
      Self.row("sample-new", 1_00, nil) { $0.mailboxMessageID = "sample-2" },
      Self.row("transfer", 1_00, "transfer") { $0.isTransfer = true },
      Self.row("matched", 1_00, nil) { ($0.isTransfer, $0.isMatchedTransfer) = (true, true) },
      Self.row("saved", 1_00, "savings"), Self.row("taken-back", 1_00, "savings", .in),
      Self.row("excluded", 1_00, "transfer"), Self.row("zero", 0),
    ]
    let foreign = never.map { t in
      var t = t
      t.amount = Money(minor: t.amount.minor, currency: "USD")
      return t
    }
    for rows in [never, foreign] {
      let export = DashboardExport(Self.ledger(rows), sentAt: Self.sentAt)
      #expect(export.transactions.isEmpty)
      #expect(export.waiting == 0)
      #expect(export.notCounted == 0)
    }
    #expect(DashboardExport(Scenario.mayaSample.state, sentAt: Self.sentAt).waiting == 0)
  }

  // MARK: What stays private

  @Test func nothingElseAboutARowIsInTheDocument() throws {
    let sorted = Self.row("private-id", 367_25) {
      $0.amount = Money(minor: 99_77, currency: "USD")
      $0.homeMinor = 367_25
      $0.place = "Private Mall"
      $0.note = "private note"
      $0.projectID = "party"
      $0.billID = "private-bill"
      $0.merchantKey = "private key"
      $0.detailOverride = "private detail"
      $0.mailboxMessageID = "private-message"
      $0.provenance = Provenance(title: "Private alert", readAt: "private time", rawMerchant: "PRIVATE SHOP")
      $0.splits = [Self.part(1, "home", 367_25)]
      $0.splits[0].note = "private part"
    }
    let waiting = Self.row("waiting", 123_45, nil) { $0.merchant = "Private Shop" }
    let text = String(decoding: try Self.export(sorted, waiting).encoded(), as: UTF8.self)
    #expect(text.contains(#""amount":36725,"category":"Home""#))
    for word in ["private", "usd", "9977", "0002", "party", "12345"] {
      #expect(!text.lowercased().contains(word), "\(word)")
    }
  }

  /// Names a person typed, or a bank wrote, and what is left of them. The numbers are made up.
  static let names: [(given: String, sent: String?)] = [
    ("Example Bank", "Example Bank"), ("  Example Bank ", "Example Bank"),
    ("Example 0002", "Example"), ("Example ···0002", "Example"), ("Example-0002", "Example"),
    ("Example0002", "Example"), ("Example (0002) Gold", "Example Gold"), ("0000 0000 0000 0002 Example", "Example"),
    ("Example 00-00-02", "Example"), ("Example 012***34***56", "Example"), ("Example 012XXX34XXX56", "Example"),
    ("Example 012-345-XXXX678-90", "Example"), ("Example XX0002 Gold", "Example Gold"), ("Example xxxx0002", "Example"),
    ("مثال ٠٠٠٢", "مثال"), ("Example ０００２", "Example"),
    ("Example 365", "Example 365"), ("24/7 Example", "24/7 Example"), ("Route 66, Exit 12", "Route 66, Exit 12"),
    ("Example X", "Example X"), ("Example XL 12", "Example XL 12"), ("Exxample", "Exxample"),
    ("0002", nil), ("···0002", nil), ("XXXX0002", nil), ("", nil), (" \n", nil), ("\u{A0}\u{3000}", nil),
    ("\u{FEFF}", nil), ("\u{200B}", nil),
  ]

  @Test(arguments: DashboardExportTests.names)
  func aCardOrAccountNumberInANameStaysOnTheIPhone(given: String, sent: String?) {
    let account = Account(id: "card", name: given, shortName: given, kind: .credit, balance: .aed(0))
    let row = Self.row("row") { $0.merchant = given }
    let line = DashboardExport(Self.ledger([row], accounts: [account]), sentAt: Self.sentAt).transactions.first
    #expect(line?.account == sent)
    #expect(line?.merchant == sent ?? "Unknown merchant")
  }

  @Test func anAccountThatIsNotThereIsLeftOut() {
    let none = Self.row("none") { $0.accountID = nil }
    let gone = Self.row("gone") { $0.accountID = "gone" }
    #expect(Self.export(none, gone).transactions.map(\.account) == [nil, nil])
  }

  /// Unlike an account, a category is named after what it is for, and the year tells one from another.
  @Test(arguments: [
    ("Example trip 2026", "Example trip 2026"), ("\u{A0}", "Uncategorized"),
    (String(repeating: "x", count: 501), String(repeating: "x", count: 500)),
  ])
  func aCategoryKeepsItsNumbers(given: String, sent: String) {
    let category = HasalaModels.Category(id: "groceries", name: given, bucket: .needs, glyph: .groceries)
    let export = DashboardExport(Self.ledger([Self.row("row")], categories: [category]), sentAt: Self.sentAt)
    #expect(export.transactions.map(\.category) == [sent])
  }

  @Test(arguments: ["é", "ش", "🛒", "👨‍👩‍👧‍👦"])
  func aLongNameIsCutBetweenCharacters(character: String) throws {
    let row = Self.row("row") { $0.merchant = String(repeating: character, count: 600) }
    let merchant = try #require(Self.export(row).transactions.first?.merchant)
    #expect(merchant == String(repeating: character, count: 500 / character.utf16.count))
  }
}
