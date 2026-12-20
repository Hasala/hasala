import CorePrimitives
import Foundation
import Testing

@testable import CoreStore

// The connection ids, the token and the query id here are invented.

@Suite("CoreStore: broker secrets")
struct BrokerSecretTests {
  static let connection = "bc_00000000000000000000000000000001"
  static let second = "bc_00000000000000000000000000000002"
  static let token = Data("000000000000000000000000".utf8)
  static let query = Data("1234567".utf8)

  @Test("the Flex token and the query id are two items for each connection, on this device only")
  func mapping() {
    let token = SecretItem.flexToken(connection: Self.connection)
    let query = SecretItem.flexQuery(connection: Self.connection)
    #expect(token.service == "app.hasala.flex.token")
    #expect(query.service == "app.hasala.flex.query")
    #expect(token.account == Self.connection && query.account == Self.connection)
    #expect(token.accessibility == .afterFirstUnlockThisDeviceOnly)
    #expect(query.accessibility == .afterFirstUnlockThisDeviceOnly)
    #expect(token != query)
    #expect(SecretItem.flexToken(connection: Self.second) != token)
    #expect(SecretItem.brokerServices == [token.service, query.service])
    // The purge on a fresh install goes by this list.
    for service in SecretItem.brokerServices { #expect(SecretItem.allServices.contains(service)) }
    #expect(Set(SecretItem.allServices).count == SecretItem.allServices.count)
  }

  @Test("each connection keeps its own pair")
  func pairs() throws {
    let m = MemorySecretStore()
    try m.write(.flexToken(connection: Self.connection), Self.token)
    try m.write(.flexQuery(connection: Self.connection), Self.query)
    try m.write(.flexToken(connection: Self.second), Data("111111111111111111111111".utf8))
    #expect(try m.read(.flexToken(connection: Self.connection)) == Self.token)
    #expect(try m.read(.flexQuery(connection: Self.connection)) == Self.query)
    #expect(try m.read(.flexQuery(connection: Self.second)) == nil)
    #expect(try m.accounts(service: "app.hasala.flex.token").sorted() == [Self.connection, Self.second])
    #expect(try m.accounts(service: "app.hasala.flex.query") == [Self.connection])
    // Removing a connection removes its pair and no other.
    try m.delete(.flexToken(connection: Self.connection))
    try m.delete(.flexQuery(connection: Self.connection))
    #expect(try m.read(.flexToken(connection: Self.connection)) == nil)
    #expect(try m.read(.flexToken(connection: Self.second)) != nil)
    #expect(m.count == 1)
  }

  @Test("a wipe takes every connection's token and query id, a lone half included")
  func wipe() throws {
    let m = MemorySecretStore()
    let s = Secrets(store: m, apiHost: "h")
    try s.writeEpochKey(Data(count: 32), userID: user, epoch: 1)
    try m.write(.flexToken(connection: Self.connection), Self.token)
    try m.write(.flexQuery(connection: Self.connection), Self.query)
    try m.write(.flexToken(connection: Self.second), Self.token)
    try m.write(.flexQuery(connection: "bc_00000000000000000000000000000003"), Self.query)
    #expect(m.count == 5)
    try s.wipeAccount(userID: user, writerID: writer)
    #expect(m.count == 0)
    // With nothing to take, it takes nothing and does not fail.
    try s.wipeAccount(userID: user, writerID: nil)
  }

  struct RefusesFlexToken: SecretStore {
    let inner: MemorySecretStore
    func read(_ item: SecretItem) throws(SecretStoreError) -> Data? { try inner.read(item) }
    func write(_ item: SecretItem, _ value: Data) throws(SecretStoreError) { try inner.write(item, value) }
    func delete(_ item: SecretItem) throws(SecretStoreError) {
      if case .flexToken = item { throw .notNow(status: -25308) }
      try inner.delete(item)
    }
    func accounts(service: String) throws(SecretStoreError) -> [String] { try inner.accounts(service: service) }
  }

  struct CannotList: SecretStore {
    let inner: MemorySecretStore
    func read(_ item: SecretItem) throws(SecretStoreError) -> Data? { try inner.read(item) }
    func write(_ item: SecretItem, _ value: Data) throws(SecretStoreError) { try inner.write(item, value) }
    func delete(_ item: SecretItem) throws(SecretStoreError) { try inner.delete(item) }
    func accounts(service: String) throws(SecretStoreError) -> [String] {
      if service == "app.hasala.flex.token" { throw .failed(status: -50) }
      return try inner.accounts(service: service)
    }
  }

  @Test("a refusal on the way is reported, and everything else still goes")
  func wipeReportsARefusal() throws {
    let m = MemorySecretStore()
    try m.write(.flexToken(connection: Self.connection), Self.token)
    try m.write(.flexQuery(connection: Self.connection), Self.query)
    try m.write(.textKeySecret, Data(repeating: 9, count: 32))
    let refusing = Secrets(store: RefusesFlexToken(inner: m), apiHost: "h")
    #expect(throws: SecretStoreError.notNow(status: -25308)) { try refusing.wipeAccount(userID: user, writerID: writer) }
    #expect(try m.read(.flexQuery(connection: Self.connection)) == nil)
    #expect(try m.read(.textKeySecret) == nil)
    #expect(try m.read(.flexToken(connection: Self.connection)) == Self.token)
    #expect(m.count == 1)

    // A service that cannot be listed: the other one still tells which connections there are.
    try m.write(.flexQuery(connection: Self.connection), Self.query)
    let unlisted = Secrets(store: CannotList(inner: m), apiHost: "h")
    #expect(throws: SecretStoreError.failed(status: -50)) { try unlisted.wipeAccount(userID: user, writerID: writer) }
    #expect(m.count == 0)
  }
}
