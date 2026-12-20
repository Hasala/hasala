import HasalaDesign
import HasalaMocks
import HasalaModels
import HasalaSpec
import Testing

@testable import Hasala

/// The amount text fields (budget, move money, project budget), checked over generated typing.
///
/// Rules, for whatever a person types, pastes or deletes, in any of the decimal separators a
/// phone may use:
/// - The field only ever shows an amount: empty, or one that reads back as fils within the
///   keypad's cap, with at most nine whole digits and two decimals, grouped by commas.
/// - What the field shows is settled: showing it again changes nothing.
/// - A digit typed or deleted at the end does what it does on the keypad: a grouping comma
///   never turns into a decimal point.
/// - The phone's decimal key types a point, and Arabic-Indic digits type the same amount as
///   Latin ones.
/// - An amount put into the field from the ledger reads back as that amount, clamped to the cap.
/// - The project editor saves exactly the amount its field shows, or says why not.
@MainActor
@Suite("Amount fields · only ever show an amount")
struct AmountFieldSpec {
  enum Keystroke: CustomStringConvertible {
    case type(Character)
    case paste(String)
    case deleteLast
    case clear

    var description: String {
      switch self {
      case .type(let c): "type(\(String(c).debugDescription))"
      case .paste(let s): "paste(\(s.debugDescription))"
      case .deleteLast: "delete"
      case .clear: "clear"
      }
    }
  }

  static let separators = [".", ",", "٫"]
  static let keys = Array("0123456789.,٫١٢٣٠٩ -a")
  static let keystroke: Gen<Keystroke> = .oneOf([
    Gen<Character>.element(of: keys).map { .type($0) },
    Gen<Character>.element(of: keys).map { .type($0) },
    Gen<String>.string("0123456789.,٫٥ ", max: 14).map { .paste($0) },
    .always(.deleteLast),
    .always(.clear),
  ])
  static let typing = zip(Gen<String>.element(of: separators), keystroke.array(max: 24))

  /// The text the field holds after the keystroke, before the field corrects it.
  static func edit(_ text: String, _ k: Keystroke) -> String {
    switch k {
    case .type(let c): text + String(c)
    case .paste(let s): text + s
    case .deleteLast: String(text.dropLast())
    case .clear: ""
    }
  }

  /// What a shown amount must look like.
  static func problem(_ shown: String) -> String? {
    if shown.isEmpty { return nil }
    guard shown.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "," || $0 == ".") }) else { return "odd characters" }
    guard let minor = MoneyFormat.parseMinor(shown) else { return "does not read as an amount" }
    guard (0...AmountEntry.maxMinor).contains(minor) else { return "\(minor) is outside the cap" }
    let parts = shown.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count <= 2 else { return "two points" }
    if parts.count == 2, parts[1].count > 2 { return "more than two decimals" }
    let whole = parts[0].filter(\.isNumber)
    guard whole.count <= AmountEntry.maxWholeDigits else { return "more than nine whole digits" }
    guard String(parts[0]) == MoneyFormat.grouped(UInt64(whole) ?? 0) else { return "not grouped" }
    return nil
  }

  @Test func theFieldOnlyEverShowsAnAmountAndIsSettled() throws {
    try forAll(Self.typing, count: 600) { (sep, strokes) in
      var shown = ""
      for k in strokes {
        let typed = Self.edit(shown, k)
        let next = PlanAmountField.shown(typed, after: shown, decimalSeparator: sep)
        if let p = Self.problem(next) { throw SpecIssue("\(k) on \(shown.debugDescription) shows \(next.debugDescription): \(p)") }
        // A digit typed or deleted at the end acts as on the keypad, whatever the commas.
        var keypad = AmountEntry(typing: shown.filter { $0 != "," })
        var keyed = true
        switch k {
        case .type(let c) where c.isASCII && c.isNumber: keypad.type(.digit(c.wholeNumberValue!))
        case .deleteLast where !shown.isEmpty: keypad.type(.delete)
        default: keyed = false
        }
        // Compared as amounts: the field may keep a lone "0" where the keypad clears.
        if keyed, (MoneyFormat.parseMinor(next) ?? 0) != (keypad.minor ?? 0) {
          throw SpecIssue("\(k) on \(shown.debugDescription) shows \(next.debugDescription), the keypad says \(keypad.display.debugDescription)")
        }
        let again = PlanAmountField.shown(next, after: next, decimalSeparator: sep)
        guard again == next else { throw SpecIssue("\(next.debugDescription) is not settled: shows \(again.debugDescription)") }
        shown = next
      }
      return true
    }
  }

  @Test func theDecimalKeyTypesAPoint() throws {
    let digits = Gen<String>.string("0123456789", max: 6)
    try forAll(zip(Gen<String>.element(of: Self.separators), digits), count: 300) { (sep, typed) in
      let before = PlanAmountField.shown(typed, after: "", decimalSeparator: sep)
      let after = PlanAmountField.shown(before + sep, after: before, decimalSeparator: sep)
      return after == (before.isEmpty ? "0" : before) + "."
    }
  }

  @Test func arabicIndicDigitsTypeTheSameAmount() throws {
    let latin = Array("0123456789"), arabic = Array("٠١٢٣٤٥٦٧٨٩")
    let text = Gen<String>.string("0123456789.", max: 12)
    try forAll(zip(Gen<String>.element(of: Self.separators), text), count: 300) { (sep, typed) in
      let indic = String(typed.map { c in latin.firstIndex(of: c).map { arabic[$0] } ?? c })
      return PlanAmountField.shown(indic, after: "", decimalSeparator: sep)
        == PlanAmountField.shown(typed, after: "", decimalSeparator: sep)
    }
  }

  @Test func anAmountFromTheLedgerReadsBackClamped() throws {
    try forAll(Gen<Int64>.int(.min ... .max), count: 600) { minor in
      let text = PlanAmountField.text(for: minor)
      if let p = Self.problem(text) { throw SpecIssue("\(minor) shows \(text.debugDescription): \(p)") }
      // A negative or zero amount shows as 0; the field never offers a figure past the cap.
      return MoneyFormat.parseMinor(text) == AmountEntry.clamped(minor)
    }
  }

  @Test func theProjectEditorSavesWhatItsFieldShows() throws {
    try forAll(Self.typing, count: 150) { (sep, strokes) in
      let app = AppModel(store: InMemoryLedger())
      let editor = ProjectEditorModel(app: app, project: nil, decimalSeparator: sep)
      editor.name = "Spec project"
      for k in strokes { editor.budgetText = editor.budgetShown(Self.edit(editor.budgetText, k), after: editor.budgetText) }
      editor.save()
      let made = app.store.state.projects.first { $0.name == "Spec project" }
      let wanted = MoneyFormat.parseMinor(editor.budgetText)
      // A budget of nothing is refused, in words, and nothing is saved.
      if wanted == 0 { return made == nil && editor.refusal != nil }
      guard let made else { throw SpecIssue("no project saved with budget text \(editor.budgetText.debugDescription)") }
      guard made.budget?.minor == wanted else {
        throw SpecIssue("field shows \(editor.budgetText.debugDescription), saved \(String(describing: made.budget))")
      }
      return true
    }
  }
}
