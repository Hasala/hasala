import CoreStore
import Foundation
import Security
import Testing

@testable import HasalaKeychain

// The connection id, the token and the query id here are invented.

@Suite("HasalaKeychain: broker secrets")
struct BrokerKeychainTests {
  static let connection = "bc_00000000000000000000000000000001"
  static let token = Data("000000000000000000000000".utf8)
  static let query = Data("1234567".utf8)

  @Test("the Flex token and the query id are data-protection items that do not sync and do not leave the device")
  func attributes() throws {
    let api = InMemoryKeychainAPI()
    let k = KeychainSecretStore(accessGroup: "TEAM.app.hasala.ios", api: api)
    try k.write(.flexToken(connection: Self.connection), Self.token)
    try k.write(.flexQuery(connection: Self.connection), Self.query)
    for service in ["app.hasala.flex.token", "app.hasala.flex.query"] {
      let a = try #require(api.attributes(service: service, account: Self.connection, group: "TEAM.app.hasala.ios"))
      #expect(a["accessible"] == "\(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)")
      #expect(a["sync"] == "false" && a["dpk"] == "true")
    }
    #expect(try k.read(.flexToken(connection: Self.connection)) == Self.token)
    #expect(try k.read(.flexQuery(connection: Self.connection)) == Self.query)
    #expect(try k.accounts(service: "app.hasala.flex.token") == [Self.connection])
    #expect(try k.read(.flexToken(connection: "bc_00000000000000000000000000000002")) == nil)
  }

  @Test("a new token replaces the old one, and removing the connection removes the pair")
  func replaceAndRemove() throws {
    let api = InMemoryKeychainAPI()
    let k = KeychainSecretStore(accessGroup: nil, api: api)
    try k.write(.flexToken(connection: Self.connection), Self.token)
    try k.write(.flexQuery(connection: Self.connection), Self.query)
    let renewed = Data("111111111111111111111111".utf8)
    try k.write(.flexToken(connection: Self.connection), renewed)
    #expect(try k.read(.flexToken(connection: Self.connection)) == renewed)
    #expect(api.count == 2)
    try k.delete(.flexToken(connection: Self.connection))
    try k.delete(.flexQuery(connection: Self.connection))
    try k.delete(.flexQuery(connection: Self.connection))
    #expect(api.count == 0)
  }

  @Test("a locked Keychain says 'not now' for the token, never that there is none")
  func locked() throws {
    let api = InMemoryKeychainAPI()
    let k = KeychainSecretStore(accessGroup: nil, api: api)
    try k.write(.flexToken(connection: Self.connection), Self.token)
    api.locked = true
    #expect(throws: SecretStoreError.notNow(status: errSecInteractionNotAllowed)) {
      _ = try k.read(.flexToken(connection: Self.connection))
    }
  }

  @Test("the purge and the account wipe both take every connection's pair")
  func purgeAndWipe() throws {
    let api = InMemoryKeychainAPI()
    let k = KeychainSecretStore(accessGroup: "G1", api: api)
    func fill() throws {
      for connection in [Self.connection, "bc_00000000000000000000000000000002"] {
        try k.write(.flexToken(connection: connection), Self.token)
        try k.write(.flexQuery(connection: connection), Self.query)
      }
    }
    try fill()
    #expect(api.count == 4)
    #expect(k.purgeAll(groups: ["G1"]).complete)
    #expect(api.count == 0)

    try fill()
    try Secrets(store: k, apiHost: "h").wipeAccount(userID: user, writerID: nil)
    #expect(api.count == 0)
  }
}
