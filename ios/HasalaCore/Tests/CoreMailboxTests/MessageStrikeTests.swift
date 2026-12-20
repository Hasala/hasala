import CoreMailbox
import CoreTestSupport
import Foundation
import Testing

@Suite struct MessageStrikeTests {
  @Test(arguments: [Backend.sqlite, .memory])
  func aMessageThatKeepsFailingIsSkippedAcrossRestarts(_ backend: Backend) async {
    let rig = Rig(backend: backend)
    await rig.connectAndActivate()
    rig.clock.advance(3_600_000)
    rig.gmail.add(SyntheticMail.dibCard(id: "empty", dateMs: rig.clock.nowMs() - 1000))
    rig.gmail.fail("/messages/empty?format=raw", with: Array(repeating: 200, count: 9))
    let r1 = await rig.restarted().runCycle(trigger: .refresh)
    #expect(r1.haltedOn == .gmail && !r1.completed)
    let r2 = await rig.restarted().runCycle(trigger: .refresh)
    #expect(r2.haltedOn == .gmail && !r2.completed)
    let r3 = await rig.restarted().runCycle(trigger: .refresh)
    #expect(r3.completed && r3.unreadable == 1)
    #expect(await rig.accounted("empty") == .unreadable)
    #expect(await rig.unreadableReasons() == [.undecodable])
  }

}
