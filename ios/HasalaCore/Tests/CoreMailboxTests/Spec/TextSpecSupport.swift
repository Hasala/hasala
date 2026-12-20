import CoreJSON
import Foundation
import HasalaSpec

@testable import CoreMailbox

/// A rule a spec found broken, in words.
struct SpecBreak: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}

/// Throws when the rule does not hold, naming what broke.
func holds(_ ok: Bool, _ why: @autoclosure () -> String) throws {
  if !ok { throw SpecBreak(why()) }
}

enum SpecGen {
  /// Fils written the way bank texts write them: thousands grouped, two decimals.
  static func written(_ fils: Int64) -> String {
    let whole = String(fils / 100)
    var grouped = ""
    for (i, ch) in whole.reversed().enumerated() {
      if i > 0, i % 3 == 0 { grouped.append(",") }
      grouped.append(ch)
    }
    return String(grouped.reversed()) + "." + String(format: "%02d", Int(fils % 100))
  }

  /// Amounts in fils, biased toward the edges texts get wrong: under a dirham, round
  /// thousands, and the most a text writes.
  nonisolated(unsafe) static let fils: Gen<Int64> = .oneOf([
    .int(1...999_999_999), .element(of: [1, 99, 100, 1_000_00, 1_234_56, 999_999_999]), .int(1...99_999),
  ])

  nonisolated(unsafe) static let last4: Gen<String> = Gen<Int>.int(0...9999).map { String(format: "%04d", $0) }

  /// Synthetic merchant names: words no wording rule reads as a signal.
  nonisolated(unsafe) static let merchant: Gen<String> = zip(
    .element(of: ["SAMPLE", "SYNTHETIC", "EXAMPLE", "DEMO"]),
    .element(of: ["SHOP", "CAFE", "BAKERY", "GROCER", "PHARMACY", "CINEMA", "FLORIST", "GARAGE", "BOOKS"])
  ).map { "\($0) \($1)" }
}
