import Foundation
import Testing

@testable import CoreAuth

@Suite("CoreAuth: sign-up mode")
struct SignupModeTests {
  private func meta(_ json: String) throws -> MetaResponse {
    try JSONDecoder().decode(MetaResponse.self, from: Data(json.utf8))
  }

  @Test("an older server omits the mode, and that is the invite mode")
  func absent() throws {
    let m = try meta(#"{"rp_id":"hasala.app","min_ios_build":0}"#)
    #expect(m.signup == nil)
    #expect(m.signupMode == .invite)
    #expect(m.rp_id == "hasala.app")
  }

  @Test("open and invite are read as they are")
  func known() throws {
    #expect(try meta(#"{"signup":"open"}"#).signupMode == .open)
    #expect(try meta(#"{"signup":"invite"}"#).signupMode == .invite)
  }

  @Test("an unknown value, a null or a value of another type is the invite mode and keeps the rest")
  func unknown() throws {
    #expect(try meta(#"{"signup":"waitlist"}"#).signupMode == .invite)
    #expect(try meta(#"{"signup":"OPEN"}"#).signupMode == .invite)
    #expect(try meta(#"{"signup":""}"#).signupMode == .invite)
    #expect(try meta(#"{"signup":null}"#).signupMode == .invite)
    let odd = try meta(#"{"signup":1,"log_generation":7}"#)
    #expect(odd.signupMode == .invite)
    #expect(odd.log_generation == 7)
  }

  @Test("the mode goes back on the wire as it came, and is left out when absent")
  func roundTrip() throws {
    let open = try JSONEncoder().encode(MetaResponse(signup: "open"))
    #expect(try meta(String(decoding: open, as: UTF8.self)).signupMode == .open)
    let none = String(decoding: try JSONEncoder().encode(MetaResponse()), as: UTF8.self)
    #expect(!none.contains("signup"))
  }

  @Test("an open sign-up sends an empty invite code, and keeps the field")
  func emptyCode() throws {
    let body = try JSONEncoder().encode(
      SignupBeginRequest(inviteCode: "", email: "maya@example.com", displayName: "Maya", inviteLinkKey: nil))
    let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(object["invite_code"] as? String == "")
  }
}
