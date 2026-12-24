import CorePrimitives
import Foundation
import Testing

@testable import Hasala

/// The address of the owner's own dashboard: the account it was sealed for reads it, and nobody else does.
@MainActor
@Suite("Dashboard seal")
struct DashboardSealTests {
  /// Made by ios/tools/dashboard/seal.ts, for a made-up account.
  private static let account = "3f8a2c61-5d0e-4b7a-9c42-7e1d6f0b8a35"
  private static let seal =
    "d86d936a7de1d7f2acc29187f8e8134f3ddc4db49817f2b54a6677b1bdb3cc8c40fc5124c0f574d6ba932013f9f7f3a19facc8827413d842"
    + "b2410e587d66008a7ef40537ce1dc0816babc4a2908ce88e9d26e1a0c28c0de7de9c77b8"

  /// The same as the tool makes, for any account and for what the tool refuses to seal.
  static func seal(_ text: String, for account: String = Self.account) throws -> String {
    let key = try hkdfSHA256(inputKeyMaterial: Data(account.utf8), salt: DashboardSeal.salt, info: Data())
    let nonce = Data(repeating: 7, count: AESGCM.nonceByteCount)
    return Hex.encode(nonce + (try AESGCM.seal(key: key, nonce: nonce, aad: Data(), plaintext: Data(text.utf8))))
  }

  @Test func itsAccountOpensIt() throws {
    #expect(DashboardSeal.open(Self.seal, account: Self.account)?.absoluteString == "https://dashboard.example.com")
    #expect(DashboardSeal.open(try Self.seal("https://dashboard.example.com"), account: Self.account) != nil)
  }

  @Test func noOtherAccountDoes() {
    for other in [
      "3f8a2c61-5d0e-4b7a-9c42-7e1d6f0b8a34", "00000000-0000-0000-0000-000000000000", UUID().uuidString.lowercased(),
      Self.account.uppercased(), " " + Self.account, String(Self.account.dropLast()), "",
    ] {
      #expect(DashboardSeal.open(Self.seal, account: other) == nil, "it opens for \"\(other)\"")
    }
  }

  @Test func aDamagedSealOpensForNobody() throws {
    for bad: String? in [
      nil, "", "   ", "$(HASALA_DASHBOARD_SEAL)", "https://dashboard.example.com", "d86d", String(Self.seal.prefix(24)),
      String(Self.seal.dropLast(2)), String(Self.seal.dropFirst(2)), Self.seal + "00", "0" + Self.seal,
      Self.seal.uppercased(),
    ] {
      #expect(DashboardSeal.open(bad, account: Self.account) == nil, "\(bad ?? "nil") opens")
    }
    let bytes = [UInt8](try Hex.decode(Self.seal))
    for i in bytes.indices {
      var damaged = bytes
      damaged[i] ^= 1
      #expect(DashboardSeal.open(Hex.encode(damaged), account: Self.account) == nil, "byte \(i) does not matter")
    }
  }

  /// What opens has to be an address too, or the link would have nowhere to send.
  @Test func aSealedTextThatIsNoAddressIsNone() throws {
    for text in ["", "http://dashboard.example.com", "https://dashboard.example.com/finance", "dashboard.example.com"] {
      #expect(DashboardSeal.open(try Self.seal(text), account: Self.account) == nil, "\"\(text)\" is taken for an address")
    }
  }

  @Test(arguments: [
    "https://dashboard.example.com", "https://dashboard.example.com/", " https://dashboard.example.com ",
    "https://dashboard.example.com:8443",
  ])
  func anHTTPSHostIsAnAddress(_ text: String) {
    #expect(DashboardSeal.address(text)?.host() == "dashboard.example.com")
  }

  @Test func anythingElseIsNone() {
    for bad in [
      "", "   ", "http://dashboard.example.com", "dashboard.example.com", "https:", "https://", "https:///",
      // More than a host.
      "https://someone@dashboard.example.com", "https://a:b@dashboard.example.com",
      "https://dashboard.example.com?a=b", "https://dashboard.example.com#top", "https://dashboard.example.com/?",
      "https://dashboard.example.com/hasala.json", "https://dashboard.example.com/finance/",
    ] {
      #expect(DashboardSeal.address(bad) == nil, "\"\(bad)\" is taken for an address")
    }
  }

  /// What the app is built with is sealed, or nothing at all: never an address that anyone can read.
  @Test func thisBuildHasNoAddressInTheClear() {
    let seal = BuildInfo.current.dashboardSeal ?? ""
    #expect(seal.isEmpty || seal.wholeMatch(of: /[0-9a-f]{184}/) != nil, "\(seal)")
    #expect(DashboardSeal.open(seal, account: Self.account) == nil)
  }
}
