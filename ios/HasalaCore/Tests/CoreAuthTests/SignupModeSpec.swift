import Foundation
import HasalaSpec
import Testing

@testable import CoreAuth

/// The sign-up mode a server reports (docs/decisions/signup-mode.md): only the exact string
/// `"open"` is the open mode. Absent, null, any other string (case matters) or a value of another
/// type is the invite mode, and never costs the rest of the meta response. The mode goes back on
/// the wire as it came, and is left out when absent.
@Suite("sign-up mode spec")
struct SignupModeSpec {
  @Test("only the exact string \"open\" is open; anything else is invite and keeps the rest")
  func mode() throws {
    let value = Gen.element(of: [
      nil, "null", #""open""#, #""invite""#, #""OPEN""#, #""Open""#, #"" open""#, #""""#, #""waitlist""#, "1", "true",
      #"["open"]"#, #"{"mode":"open"}"#,
    ])
    try forAll(zip(value, Gen<Int64>.int(0...1_000_000).optional(), Gen.bool), count: 200) { signup, generation, rp in
      var fields: [String] = []
      if let signup { fields.append(#""signup":\#(signup)"#) }
      if let generation { fields.append(#""log_generation":\#(generation)"#) }
      if rp { fields.append(#""rp_id":"hasala.app""#) }
      let m = try JSONDecoder().decode(MetaResponse.self, from: Data("{\(fields.joined(separator: ","))}".utf8))
      let open = signup == #""open""#
      guard m.signupMode == (open ? .open : .invite), m.log_generation == generation, (m.rp_id != nil) == rp else {
        throw SpecFailure("meta with signup \(signup ?? "absent") read as \(m)")
      }
      // Back on the wire: a string comes back as itself, anything else is left out.
      let written = String(decoding: try JSONEncoder().encode(m), as: UTF8.self)
      let again = try JSONDecoder().decode(MetaResponse.self, from: Data(written.utf8))
      return again == m && (m.signup != nil || !written.contains("signup"))
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
