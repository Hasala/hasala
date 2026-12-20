import CoreCategorize
import CoreReplay
import HasalaSpec
import HasalaText
import Testing

@testable import CoreDomain

/// What a person may do to categories (`CategoryRules`), over generated sets of custom categories:
///
/// - A name, once normalized, must not be empty, longer than 24 scalars or hold a character a label
///   may not; nor may it equal, ignoring case (NFC and NFD alike), the name of another active category.
/// - Create: a valid name and icon, a parent that is a parent built-in still active, and fewer than 20
///   active custom categories (however far over the cap the set already is).
/// - Edit: the category must exist; a changed name must be valid; a built-in keeps its parent; a custom
///   category may keep its parent while that one is hidden, or move to a parent on offer.
/// - Hide: anything but transfer, refunds and salary. Show: its name must be free, and a custom one
///   needs room under the cap.
@Suite("Spec: category rules")
struct CategoryRulesSpec {
  static let names = ["Coffee", "coffee", "COFFEE ", "Caf\u{E9}", "CAFE\u{301}", "Pets", "Kids", "Dining", "Tea", "  \n ", "Bad\u{7}name",
    String(repeating: "a", count: 24), String(repeating: "a", count: 25), "Eating out"]
  static let parents = ["dining", "shopping", "groceries", "salary", "savings", "transfer", "refunds", "c_1", "nope"]
  static let ids = ["c_1", "c_2", "c_5", "c_99", "dining", "transfer", "refunds", "salary", "freelance", "groceries"]

  struct World: CustomStringConvertible {
    var customs: [CategoryInfo]
    var hidden: Set<String>
    var description: String {
      "customs \(customs.map { "\($0.id) \($0.name)\($0.active ? "" : " hidden") ← \($0.parent ?? "-")" }) hidden built-ins \(hidden.sorted())"
    }
  }

  nonisolated(unsafe) static let world: Gen<World> = zip(
    Gen.element(of: [0, 1, 3, 19, 20, 21]),
    zip(Gen.element(of: names), Gen.int(0...3), Gen.element(of: ["dining", "groceries", "salary"])).array(max: 4),
    Gen.element(of: ["dining", "groceries", "freelance", "salary"]).array(max: 2)
  ).map { filler, named, hidden in
    var customs = named.enumerated().map { i, n in
      CategoryInfo(
        // Some stored names are as typed (NFD, spaced), as an older or another phone may have written them.
        id: "c_\(i + 1)", name: UserText.normalize(n.0).isEmpty ? "Spare \(i)" : n.1 == 1 ? n.0 : UserText.normalize(n.0), kind: n.2 == "salary" ? .income : .spending,
        bucket: n.2 == "salary" ? nil : n.2 == "dining" ? .want : .need, icon: "tag", active: n.1 != 0, builtin: false, sortKey: 100 + i, parent: n.2)
    }
    customs += (0..<filler).map { i in
      CategoryInfo(id: "f_\(i)", name: "Filler \(i)", kind: .spending, bucket: .want, icon: "tag", active: true, builtin: false, sortKey: 200 + i, parent: "dining")
    }
    return World(customs: customs, hidden: Set(hidden))
  }

  static func view(_ w: World) -> TaxonomyView {
    TaxonomyView(
      TaxonomyV1.builtins.map { b in
        CategoryInfo(
          id: b.id, name: b.name, kind: b.kind, bucket: b.bucket, icon: b.icon, active: !w.hidden.contains(b.id), builtin: true, sortKey: b.sortKey)
      } + w.customs)
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("create, edit, hide and show follow the name, parent and cap rules")
  func rules() throws {
    let request = zip(zip(Gen.element(of: Self.names), Gen.element(of: Self.parents), Gen.element(of: [nil, "tag", "bad icon"])), Gen.element(of: Self.ids), Gen.bool)
    try forAll(zip(Self.world, request.array(max: 6)), count: 300) { w, requests in
      let v = Self.view(w)
      let r = CategoryRules(v)
      let all = v.ordered
      let activeCustom = all.filter { !$0.builtin && $0.active }.count
      guard r.activeCustomCount == activeCustom else { throw Wrong(description: "count \(r.activeCustomCount)") }
      func info(_ id: String) -> CategoryInfo? { all.first { $0.id == id } }
      func nameRefusal(_ typed: String, excluding id: String?) -> CategoryRefusal? {
        let n = UserText.normalize(typed)
        if n.isEmpty { return .nameEmpty }
        if n.unicodeScalars.count > 24 { return .nameTooLong(max: 24) }
        if n.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return .nameInvalid }
        let key = n.precomposedStringWithCanonicalMapping.lowercased()
        if let clash = all.first(where: { $0.active && $0.id != id && UserText.normalize($0.name).precomposedStringWithCanonicalMapping.lowercased() == key }) {
          return .nameTaken(clash.name)
        }
        return nil
      }
      let parentKinds: Set<String> = Set(TaxonomyV1.builtins.map(\.id)).subtracting(["transfer", "refunds"])
      func offered(_ p: String) -> Bool { parentKinds.contains(p) && info(p)?.active != false }

      for ((name, parent, icon), id, flag) in requests {
        let iconBad = icon == "bad icon"
        let create = nameRefusal(name, excluding: nil) ?? (iconBad ? .iconInvalid : nil) ?? (offered(parent) ? nil : .parentNotAllowed)
          ?? (activeCustom < 20 ? nil : .atCap(max: 20))
        guard r.checkCreate(name: name, parent: parent, icon: icon) == create else {
          throw Wrong(description: "create \(name)/\(parent)/\(icon ?? "-"): \(String(describing: r.checkCreate(name: name, parent: parent, icon: icon))) want \(String(describing: create))")
        }

        let edit: CategoryRefusal?
        if let c = info(id) {
          let renamed = !flag && UserText.normalize(name) != c.name ? nameRefusal(name, excluding: c.id) : nil
          let reparent: CategoryRefusal? =
            !flag ? nil : c.builtin ? .builtinLocked : (c.parent == parent ? parentKinds.contains(parent) : offered(parent)) ? nil : .parentNotAllowed
          edit = renamed ?? (iconBad ? .iconInvalid : nil) ?? reparent
        } else {
          edit = .unknownCategory
        }
        // A re-parenting edit leaves the name alone, so the parent rule is what decides it.
        let gotEdit = r.checkEdit(id: id, name: flag ? nil : name, icon: icon, parent: flag ? parent : nil)
        guard gotEdit == edit else { throw Wrong(description: "edit \(id) \(name)/\(flag ? parent : "-"): \(String(describing: gotEdit)) want \(String(describing: edit))") }

        let show: CategoryRefusal?
        let hide: CategoryRefusal?
        if let c = info(id) {
          hide = c.builtin && ["transfer", "refunds", "salary"].contains(c.id) ? .systemCannotHide : nil
          if c.active {
            show = nil
          } else if case .nameTaken(let n)? = nameRefusal(c.name, excluding: c.id) {
            show = .nameTaken(n)
          } else {
            show = c.builtin || activeCustom < 20 ? nil : .atCap(max: 20)
          }
        } else {
          (show, hide) = (.unknownCategory, .unknownCategory)
        }
        guard r.checkSetActive(id: id, active: false) == hide, r.checkSetActive(id: id, active: true) == show else {
          throw Wrong(description: "hide/show \(id): \(String(describing: r.checkSetActive(id: id, active: false)))/\(String(describing: r.checkSetActive(id: id, active: true))) want \(String(describing: hide))/\(String(describing: show))")
        }
      }
      return true
    }
  }
}
