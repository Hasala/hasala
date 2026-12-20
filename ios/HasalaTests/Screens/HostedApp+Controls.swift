import SwiftUI
import Testing
import UIKit

@testable import Hasala

/// What activation by identifier cannot reach: alerts and confirmation dialogs (a UIAlertController
/// the hosted window presents, pressed through their actions), controls inside elements that read
/// as one sentence, controls with only a label, menus, and values.
@MainActor
extension HostedApp {
  /// The alert or confirmation dialog in front, if any.
  var alert: UIAlertController? {
    var top = screen.window.rootViewController
    while let next = top?.presentedViewController {
      if let alert = next as? UIAlertController { return alert }
      top = next
    }
    return nil
  }

  /// Title and message of the alert in front.
  var alertText: String? { alert.map { [$0.title ?? "", $0.message ?? ""].joined(separator: "\n") } }

  /// Button titles of the alert in front.
  var alertButtons: [String] { alert?.actions.compactMap(\.title) ?? [] }

  @discardableResult
  func waitForAlert(_ title: String? = nil, _ timeout: TimeInterval = 5) async -> Bool {
    await until(timeout) { alert != nil && (title == nil || alert?.title == title) }
  }

  /// Presses the alert's button with this title, as a tap would: runs its action and closes the alert.
  @discardableResult
  func answerAlert(_ button: String, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    guard await waitForAlert(), let alert, let action = alert.actions.first(where: { $0.title == button }) else {
      Issue.record("no alert button \(button); alert: \(alertText ?? "none") \(alertButtons)", sourceLocation: sourceLocation)
      return false
    }
    typealias Handler = @convention(block) (UIAlertAction) -> Void
    let handler = action.value(forKey: "handler").map { unsafeBitCast($0 as AnyObject, to: Handler.self) }
    // As UIKit does for a tap: the alert goes first, and the action runs once it has gone, so
    // whatever the action presents next has a free presenter. SwiftUI's wrapper in the handler
    // clears the alert's binding.
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      alert.dismiss(animated: false) {
        handler?(action)
        done.resume()
      }
    }
    await until(3) { self.alert == nil }
    await pause(0.2)
    return true
  }

  /// Activates a control XCUITest can reach but plain accessibility cannot: one inside an element
  /// that ignores its children (a chip in a card read as one sentence), or a button whose own
  /// node ignores its children and so has no action of its own (VoiceOver taps its centre instead).
  /// It walks SwiftUI's automation elements, the tree XCUITest reads, and activates the control or
  /// the first button inside it.
  @discardableResult
  func press(_ id: String, _ timeout: TimeInterval = 5, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    var found: NSObject?
    await until(timeout) {
      found = Self.automation(id, in: screen.window)
      return found != nil
    }
    guard let found else {
      Issue.record("\(id) is not on screen, even to XCUITest", sourceLocation: sourceLocation)
      return false
    }
    var done = found.accessibilityActivate()
    if !done {
      var queue = Self.automationChildren(found)
      while !done, !queue.isEmpty {
        let next = queue.removeFirst()
        if next.accessibilityTraits.contains(.button) { done = next.accessibilityActivate() }
        queue += Self.automationChildren(next)
      }
    }
    if !done { Issue.record("\(id) did not respond to activation", sourceLocation: sourceLocation) }
    await pause(0.2)
    return done
  }

  @discardableResult
  func press(_ id: String, opening next: String, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    guard await press(id, sourceLocation: sourceLocation) else { return false }
    if await wait(next) != nil { return true }
    Issue.record("\(id) did not open \(next)", sourceLocation: sourceLocation)
    return false
  }

  /// Presents a view as a sheet over whatever is in front, as a menu item that sets a sheet would.
  /// For menus, which only XCUITest can open: the item's action is a one-line assignment, so the
  /// contract presents what it would and checks the sheet and its effect.
  func present<Content: View>(_ content: Content) async {
    var top = screen.window.rootViewController
    while let next = top?.presentedViewController { top = next }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      top?.present(UIHostingController(rootView: content), animated: false) { done.resume() }
    }
    await settle()
  }

  /// Every label in the tree XCUITest reads, including text inside elements that read as one.
  var automationWords: [String] {
    var out: [String] = []
    func visit(_ o: NSObject, _ depth: Int) {
      guard depth < 60, (o as? UIView)?.isHidden != true else { return }
      if let label = o.accessibilityLabel, !label.isEmpty { out.append(label) }
      for child in Self.automationChildren(o) { visit(child, depth + 1) }
    }
    visit(screen.window, 0)
    return out
  }

  /// Whether XCUITest would find a text with exactly these words.
  func shows(_ text: String) -> Bool { automationWords.contains(text) }

  /// Whether XCUITest would find `id`, including elements inside ones that read as one.
  func seen(_ id: String) -> Bool { Self.automation(id, in: screen.window) != nil }

  private static func automationChildren(_ object: NSObject) -> [NSObject] {
    let selector = NSSelectorFromString("automationElements")
    if object.responds(to: selector), let listed = object.perform(selector)?.takeUnretainedValue() as? [NSObject],
      !listed.isEmpty
    {
      return listed
    }
    if let listed = object.accessibilityElements as? [NSObject], !listed.isEmpty { return listed }
    let count = object.accessibilityElementCount()
    if count != NSNotFound, count > 0 { return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject } }
    return (object as? UIView)?.subviews ?? []
  }

  static func automation(_ id: String, in object: NSObject, depth: Int = 0) -> NSObject? {
    guard depth < 60 else { return nil }
    if (object as? UIView)?.isHidden == true { return nil }
    let selector = NSSelectorFromString("accessibilityIdentifier")
    if object.responds(to: selector), object.perform(selector)?.takeUnretainedValue() as? String == id { return object }
    for child in automationChildren(object) {
      if let hit = automation(id, in: child, depth: depth + 1) { return hit }
    }
    return nil
  }

  /// The first element whose label is exactly this, for controls that carry no identifier.
  func element(label: String) -> HostedScreen.Element? { screen.everything.first { $0.label == label } }

  func value(_ id: String) -> String? { element(id)?.value }

  @discardableResult
  func wait(value id: String, containing text: String, _ timeout: TimeInterval = 5) async -> Bool {
    await until(timeout) { element(id)?.value.contains(text) == true }
  }

  @discardableResult
  func wait(label id: String, containing text: String, _ timeout: TimeInterval = 5) async -> Bool {
    await until(timeout) { element(id)?.label.contains(text) == true }
  }

  /// Activates a button that carries only a label: an alert's action (run through UIKit's own tap
  /// path, so SwiftUI's alert bookkeeping runs as on a device), else the last enabled button
  /// VoiceOver reads with exactly these words (the last, because a sheet or alert sits after the
  /// page that raised it, whose own button often has the same words), else any element so named.
  @discardableResult
  func tap(label: String, _ timeout: TimeInterval = 5, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    var alertAction: (UIAlertController, UIAlertAction)?
    var target: NSObject?
    await until(timeout) {
      if let alert, let action = alert.actions.last(where: { $0.title == label }) {
        alertAction = (alert, action)
        return true
      }
      let named = Self.labelled(label, in: screen.window)
      let buttons = named.filter { $0.accessibilityTraits.contains(.button) }
      target = buttons.last { !$0.accessibilityTraits.contains(.notEnabled) } ?? buttons.last ?? named.last
      return target != nil
    }
    if let (alert, action) = alertAction {
      let tapPath = NSSelectorFromString("_dismissAnimated:triggeringAction:")
      guard alert.responds(to: tapPath) else {
        Issue.record("the alert no longer answers UIKit's tap path", sourceLocation: sourceLocation)
        return false
      }
      alert.perform(tapPath, with: nil, with: action)
      await until(3) { alert.presentingViewController == nil }
      await pause(0.5)
      return true
    }
    guard let target else {
      Issue.record("nothing reads “\(label)”", sourceLocation: sourceLocation)
      return false
    }
    var done = target.accessibilityActivate()
    if !done, let control = target as? UIControl, control.isEnabled {
      control.sendActions(for: control.allControlEvents.contains(.touchUpInside) ? .touchUpInside : .primaryActionTriggered)
      done = true
    }
    if !done { Issue.record("“\(label)” did not respond to activation", sourceLocation: sourceLocation) }
    await pause(0.3)
    return done
  }

  private static func labelled(_ label: String, in object: NSObject, depth: Int = 0) -> [NSObject] {
    guard depth < 60 else { return [] }
    if (object as? UIView)?.isHidden == true || object.accessibilityElementsHidden { return [] }
    var out: [NSObject] = []
    if object.isAccessibilityElement, object.accessibilityLabel == label { out.append(object) }
    let kids: [NSObject]
    if let listed = object.accessibilityElements as? [NSObject], !listed.isEmpty {
      kids = listed
    } else if object.accessibilityElementCount() != NSNotFound, object.accessibilityElementCount() > 0 {
      kids = (0..<object.accessibilityElementCount()).compactMap { object.accessibilityElement(at: $0) as? NSObject }
    } else {
      kids = (object as? UIView)?.subviews ?? []
    }
    for kid in kids { out += labelled(label, in: kid, depth: depth + 1) }
    return out
  }

  /// Pops the top page of the navigation stack the screen is in, as the back button does.
  func back() async {
    func nav(_ vc: UIViewController?) -> UINavigationController? {
      guard let vc else { return nil }
      if let presented = vc.presentedViewController, !(presented is UIAlertController), let hit = nav(presented) { return hit }
      if let n = vc as? UINavigationController, n.viewControllers.count > 1 { return n }
      for child in vc.children { if let hit = nav(child) { return hit } }
      return nil
    }
    nav(screen.window.rootViewController)?.popViewController(animated: false)
    await pause(0.4)
  }
}
