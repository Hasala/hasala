import Testing
import UIKit

@testable import Hasala

/// What the Home, Plan and Projects contracts share.
@MainActor
extension HostedApp {
  /// A transaction sheet row whose Button sits inside `.accessibilityElement(children: .ignore)`:
  /// in-process activation can't reach that Button (VoiceOver taps it instead), so check the row is
  /// a button and do what its action does, the push.
  @discardableResult
  func open(_ id: String, pushing route: TransactionRoute, opening next: String) async -> Bool {
    guard let row = await wait(id), row.isButton, row.enabled else { return false }
    router.transaction.append(route)
    return await wait(next) != nil
  }
}
