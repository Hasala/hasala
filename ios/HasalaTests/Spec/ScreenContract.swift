import SwiftUI
import UIKit

/// Hosts a SwiftUI screen in a real window, inside the test process, and reads what it offers
/// to accessibility: the same identifiers and labels a UI test sees, without launching the app.
@MainActor
struct HostedScreen {
  struct Element: Equatable, CustomStringConvertible {
    let id: String
    let label: String
    let isButton: Bool
    let enabled: Bool
    var value: String = ""
    var isSelected: Bool = false
    var description: String {
      "\(id) “\(label)”\(value.isEmpty ? "" : " = \(value)")\(isButton ? " button" : "")\(enabled ? "" : " (off)")"
    }
  }

  let window: UIWindow
  private let host: UIViewController

  /// SwiftUI builds its accessibility tree only once something asks for automation, as XCUITest
  /// and VoiceOver do. This flips the same switch for the test process. It is a private call, so
  /// it lives in the test bundle only; if it ever goes away, `elements` comes back empty and the
  /// contract tests fail loudly rather than pass on nothing.
  private static let automation: Void = {
    typealias Setter = @convention(c) (Bool) -> Void
    guard let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
          let symbol = dlsym(lib, "_AXSSetAutomationEnabled")
    else { return }
    unsafeBitCast(symbol, to: Setter.self)(true)
  }()

  init(_ view: some View, size: CGSize = CGSize(width: 402, height: 874)) {
    _ = Self.automation
    host = UIHostingController(rootView: AnyView(view))
    // In the host app's scene when there is one, so the screen sees an active scene as it would on a phone.
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
    window.frame = CGRect(origin: .zero, size: size)
    window.rootViewController = host
    window.makeKeyAndVisible()
    settle()
  }

  /// Lets SwiftUI lay out and run the work it queued for this turn of the run loop.
  func settle(_ seconds: TimeInterval = 0.05) {
    host.view.setNeedsLayout()
    host.view.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  var elements: [Element] {
    var out: [Element] = []
    Self.walk(window, into: &out, depth: 0)
    return out
  }

  func element(_ id: String) -> Element? { elements.first { $0.id == id } }

  /// The accessibility object behind an identifier, for the few things activation cannot do.
  func object(_ id: String) -> NSObject? { Self.find(id, in: window, depth: 0) }

  /// Runs the element's default action, as VoiceOver's double tap would.
  @discardableResult
  func activate(_ id: String) -> Bool {
    guard let object = Self.find(id, in: window, depth: 0) else { return false }
    var done = object.accessibilityActivate()
    // UIKit controls (bar buttons, for one) leave activation to VoiceOver's simulated tap.
    if !done, let control = object as? UIControl, control.isEnabled {
      control.sendActions(for: control.allControlEvents.contains(.touchUpInside) ? .touchUpInside : .primaryActionTriggered)
      done = true
    }
    settle()
    return done
  }

  func close() {
    window.isHidden = true
    window.rootViewController = nil
  }

  /// SwiftUI's nodes answer the selector without declaring the protocol, so ask by selector.
  private static func identifier(_ object: NSObject) -> String? {
    let selector = NSSelectorFromString("accessibilityIdentifier")
    guard object.responds(to: selector) else { return nil }
    return object.perform(selector)?.takeUnretainedValue() as? String
  }

  /// Every node's class, for finding out why a screen reads as empty.
  var classes: [String: Int] {
    var out: [String: Int] = [:]
    func visit(_ o: NSObject, _ depth: Int) {
      guard depth < 60 else { return }
      out[String(describing: type(of: o)), default: 0] += 1
      for c in Self.children(o) { visit(c, depth + 1) }
    }
    visit(window, 0)
    return out
  }

  private static func children(_ object: NSObject) -> [NSObject] {
    if let listed = object.accessibilityElements as? [NSObject], !listed.isEmpty { return listed }
    let count = object.accessibilityElementCount()
    if count != NSNotFound, count > 0 {
      return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
    }
    return (object as? UIView)?.subviews ?? []
  }

  private static func walk(_ object: NSObject, into out: inout [Element], depth: Int, includeUnnamed: Bool = false) {
    guard depth < 60 else { return }
    if (object as? UIView)?.isHidden == true || object.accessibilityElementsHidden { return }
    let id = identifier(object) ?? ""
    let label = object.accessibilityLabel ?? ""
    if !id.isEmpty || (includeUnnamed && object.isAccessibilityElement) {
      let traits = object.accessibilityTraits
      out.append(Element(id: id, label: label, isButton: traits.contains(.button),
                         enabled: !traits.contains(.notEnabled), value: object.accessibilityValue ?? "",
                         isSelected: traits.contains(.selected)))
    }
    for child in children(object) { walk(child, into: &out, depth: depth + 1, includeUnnamed: includeUnnamed) }
  }

  /// Every element accessibility offers, with or without an identifier: what VoiceOver reads.
  var everything: [Element] {
    var out: [Element] = []
    Self.walk(window, into: &out, depth: 0, includeUnnamed: true)
    return out
  }

  private static func find(_ id: String, in object: NSObject, depth: Int) -> NSObject? {
    guard depth < 60 else { return nil }
    if identifier(object) == id { return object }
    for child in children(object) {
      if let hit = find(id, in: child, depth: depth + 1) { return hit }
    }
    return nil
  }
}
