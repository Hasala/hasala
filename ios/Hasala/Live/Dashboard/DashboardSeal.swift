import CorePrimitives
import Foundation

/// The address of the owner's own dashboard, sealed for their Hasala account.
///
/// Every build carries the same seal (`HASALA_DASHBOARD_SEAL`), and only the id of that one account opens it. In
/// everyone else's app it is noise: no row in Profile, no page and no request, and nothing to read the address from.
/// docs/decisions/dashboard-export.md says why.
///
/// `ios/tools/dashboard/seal.ts` makes it, as lowercase hex: a random nonce (12 bytes), then the address, padded with
/// spaces to 64 bytes, under AES-256-GCM (64 and 16 bytes). The key is HKDF-SHA256 of the account's id.
nonisolated enum DashboardSeal {
  static let salt = Data("hasala.dashboard.seal.v1".utf8)

  /// The address, if this is the account it was sealed for.
  static func open(_ seal: String?, account: String) -> URL? {
    guard let seal, let bytes = try? Hex.decode(seal),
      let key = try? hkdfSHA256(inputKeyMaterial: Data(account.utf8), salt: salt, info: Data())
    else { return nil }
    let (nonce, sealed) = (bytes.prefix(AESGCM.nonceByteCount), bytes.dropFirst(AESGCM.nonceByteCount))
    guard let text = try? AESGCM.open(key: key, nonce: nonce, aad: Data(), sealed: sealed) else { return nil }
    return address(String(decoding: text, as: UTF8.self))
  }

  /// An https address that names a host and nothing more: the app adds the path itself. Anything else is no address.
  static func address(_ text: String) -> URL? {
    guard let url = BuildInfo.assistURL(text), url.user() == nil, url.password() == nil, url.query() == nil,
      url.fragment() == nil, url.path().isEmpty || url.path() == "/"
    else { return nil }
    return url
  }
}
