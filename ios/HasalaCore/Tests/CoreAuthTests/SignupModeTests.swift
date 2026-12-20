import Foundation
import Testing

@testable import CoreAuth

// Reading and writing the mode itself is in SignupModeSpec.swift.
@Suite("CoreAuth: sign-up mode")
struct SignupModeTests {
  @Test("an open sign-up sends an empty invite code, and keeps the field")
  func emptyCode() throws {
    let body = try JSONEncoder().encode(
      SignupBeginRequest(inviteCode: "", email: "maya@example.com", displayName: "Maya", inviteLinkKey: nil))
    let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(object["invite_code"] as? String == "")
  }
}
