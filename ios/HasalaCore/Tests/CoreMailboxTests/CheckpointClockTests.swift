import CoreMailbox
import CoreTestSupport
import Foundation
import Testing

@Suite struct CheckpointClockTests {
  let day: Int64 = 86_400_000
  let t0 = Rig.t0

  func ranAhead(_ rig: Rig, by ahead: Int64) async {
    await rig.connectAndActivate()
    rig.clock.set(t0 + ahead)
    #expect(await rig.engine.runCycle(trigger: .refresh).completed)
    #expect(await rig.state().watermarkMs == t0 + ahead)
  }

  @Test func theListingGoesBackOverTheConnectWindowOnce() async {
    let rig = Rig()
    await ranAhead(rig, by: 10 * day)
    let now = t0 + 5 * day
    rig.clock.set(now)
    rig.gmail.clearRequests()
    _ = await rig.engine.runCycle(trigger: .refresh)
    func after() -> String { rig.listRequests.last?.query.first { $0.0 == "q" }?.1 ?? "" }
    #expect(after().contains("after:\((now - 92 * day) / 1000)"), "\(after())")
    rig.clock.advance(60_000)
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(after().contains("after:\((now - 2 * day) / 1000)"), "\(after())")
  }

  func listedAfter(_ rig: Rig) -> String { rig.listRequests.last?.query.first { $0.0 == "q" }?.1 ?? "" }

  @Test func aClockSetBackPastTheWholeWindowGoesBackOnce() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.clock.set(t0 - 120 * day)
    rig.gmail.clearRequests()
    #expect(await rig.engine.runCycle(trigger: .refresh).completed)
    #expect(listedAfter(rig).contains("after:\((t0 - 90 * day) / 1000)"), "\(listedAfter(rig))")
    #expect(await rig.state().watermarkMs == t0 - 88 * day)
    rig.gmail.clearRequests()
    #expect(await rig.engine.runCycle(trigger: .silentPush).completed)
    #expect(rig.listRequests.isEmpty)
  }

  @Test func aClockThatNeverRanAheadListsFromTheCheckpoint() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.clock.advance(3_600_000)
    rig.gmail.clearRequests()
    _ = await rig.engine.runCycle(trigger: .refresh)
    let q = rig.listRequests.last?.query.first { $0.0 == "q" }?.1 ?? ""
    #expect(q.contains("after:\((t0 - 2 * day) / 1000)"), "\(q)")
  }
}
