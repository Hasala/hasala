import CorePrimitives
import CoreStore
import Foundation
import HasalaSpec
import Security
import Testing

@testable import HasalaKeychain

/// What the Keychain secret store promises, as plain state: one value per (access group, item).
///
/// - A write stores the value (a second write replaces it); a delete removes it, and deleting an
///   absent item succeeds; a read is the stored value, or nil when there is none.
/// - Access groups are separate: a store sees and lists only its own group's items.
/// - `accounts(service:)` lists exactly the accounts of that service's items in the group.
/// - While the device is locked every operation throws `notNow`, never answers nil, and changes
///   nothing.
struct KeychainStoreSpec: Spec {
  static let groups = ["G1", "G2"]
  static let items: [SecretItem] = [.accountBinding, .writerKey(userID: user, writerID: writer), .epochKey(userID: user, epoch: 1), .epochKey(userID: user, epoch: 2)]
  static let values = [Data("a".utf8), Data("bb".utf8)]

  struct Slot: Hashable { let group: Int, item: Int }
  enum Action: Hashable, CustomStringConvertible {
    case write(Slot, value: Int), delete(Slot), lock, unlock
    var description: String {
      switch self {
      case .write(let s, let v): "write(\(KeychainStoreSpec.groups[s.group]), \(KeychainStoreSpec.items[s.item]), \(v))"
      case .delete(let s): "delete(\(KeychainStoreSpec.groups[s.group]), \(KeychainStoreSpec.items[s.item]))"
      case .lock: "lock"
      case .unlock: "unlock"
      }
    }
  }

  var stored: [Slot: Int] = [:]
  var locked = false

  static let slots = groups.indices.flatMap { g in items.indices.map { Slot(group: g, item: $0) } }

  var actions: [Action] {
    Self.slots.flatMap { s in Self.values.indices.map { Action.write(s, value: $0) } + [.delete(s)] } + [.lock, .unlock]
  }

  mutating func apply(_ a: Action) -> Bool {
    switch a {
    case .lock: locked = true
    case .unlock: locked = false
    case .write(let s, let v):
      if locked { return false }
      stored[s] = v
    case .delete(let s):
      if locked { return false }
      stored[s] = nil
    }
    return true
  }
}

struct KeychainRig {
  let api = InMemoryKeychainAPI()
  let stores: [KeychainSecretStore]
  init() { stores = KeychainStoreSpec.groups.map { [api] in KeychainSecretStore(accessGroup: $0, api: api) } }
}

@Suite("keychain store spec")
struct KeychainStoreSpecTests {
  nonisolated(unsafe) static let twin = Twin<KeychainStoreSpec, KeychainRig>(
    make: { KeychainRig() },
    apply: { rig, action in
      do {
        switch action {
        case .lock: rig.api.locked = true
        case .unlock: rig.api.locked = false
        case .write(let s, let v):
          try rig.stores[s.group].write(KeychainStoreSpec.items[s.item], KeychainStoreSpec.values[v])
        case .delete(let s): try rig.stores[s.group].delete(KeychainStoreSpec.items[s.item])
        }
        return true
      } catch {
        return false
      }
    },
    differences: { rig, spec in
      var out: [String] = []
      if spec.locked {
        for s in KeychainStoreSpec.slots {
          do {
            _ = try rig.stores[s.group].read(KeychainStoreSpec.items[s.item])
            out.append("read of \(KeychainStoreSpec.items[s.item]) answered while locked")
          } catch let error as SecretStoreError {
            if case .notNow = error {} else { out.append("locked read threw \(error)") }
          } catch {
            out.append("locked read threw \(error)")
          }
        }
        if (try? rig.stores[0].accounts(service: "app.hasala.epoch-key")) != nil { out.append("accounts answered while locked") }
        return out
      }
      for s in KeychainStoreSpec.slots {
        let want = spec.stored[s].map { KeychainStoreSpec.values[$0] }
        let got: Data?
        do { got = try rig.stores[s.group].read(KeychainStoreSpec.items[s.item]) } catch {
          out.append("read of \(KeychainStoreSpec.items[s.item]) threw \(error)")
          continue
        }
        if got != want { out.append("\(KeychainStoreSpec.groups[s.group]) \(KeychainStoreSpec.items[s.item]) is \(String(describing: got)), want \(String(describing: want))") }
      }
      for (g, store) in rig.stores.enumerated() {
        for service in Set(KeychainStoreSpec.items.map(\.service)) {
          let want = Set(spec.stored.keys.filter { $0.group == g && KeychainStoreSpec.items[$0.item].service == service }
            .map { KeychainStoreSpec.items[$0.item].account })
          let got = (try? store.accounts(service: service)).map { Set($0) }
          if got != want { out.append("\(KeychainStoreSpec.groups[g]) accounts(\(service)) is \(String(describing: got)), want \(want)") }
        }
      }
      return out
    })

  @Test("every sequence of writes, deletes, locks and unlocks up to depth 3 matches the spec")
  func exhaustive() throws {
    try explore(from: KeychainStoreSpec(), Self.twin, depth: 3)
  }

  @Test("long random walks match the spec")
  func walks() throws {
    try walk(from: KeychainStoreSpec(), Self.twin, walks: 60, steps: 30)
  }
}
