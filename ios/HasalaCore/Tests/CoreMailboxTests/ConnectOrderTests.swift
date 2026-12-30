import CoreMailbox
import CoreTestSupport
import Foundation
import Testing

@Suite struct ConnectOrderTests {
  var elsewhere: MailboxLinkStatus { .holder(isThisDevice: false, watchExpiresAtMs: nil) }

  func connect(_ rig: Rig) async -> ConnectResult {
    await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90)
  }

  @Test func aTokenThatCannotBeKeptLeavesTheOtherIPhonesLinkInPlace() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.server.setLink(elsewhere)
    #expect(await rig.engine.runCycle(trigger: .launch).phase == .otherDevice)
    let before = await rig.state()
    let puts = await rig.server.puts.count
    rig.keychain.locked = true
    #expect(await connect(rig) == .failed(.keychain))
    rig.keychain.locked = false
    #expect(await rig.server.puts.count == puts)
    #expect(await rig.server.link == elsewhere)
    #expect(await rig.state() == before)
    #expect(await connect(rig) == .connected(address: SyntheticMail.defaultTo))
    #expect(await rig.server.puts.count == puts + 1)
    #expect(try rig.keychain.read() != nil)
  }

  @Test func aTokenThatCannotBeKeptOnAReconnectMakesNoLink() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.tokens.invalidate()
    rig.gmail.invalidGrant = true
    #expect(await rig.engine.runCycle(trigger: .launch).phase == .reconnectRequired)
    rig.gmail.invalidGrant = false
    let before = await rig.state()
    let puts = await rig.server.puts.count
    rig.keychain.locked = true
    #expect(await connect(rig) == .failed(.keychain))
    rig.keychain.locked = false
    #expect(await rig.server.puts.count == puts)
    #expect(await rig.state() == before)
  }

  @Test func aCancelledStepUpLeavesTheOldSignInAlone() async throws {
    let rig = Rig(stepUpFails: true)
    let old = "old-refresh-token"
    try rig.keychain.write(old)
    rig.gmail.refreshToken = "fresh-refresh-token"
    #expect(await connect(rig) == .failed(.stepUpFailed))
    #expect(try rig.keychain.read() == old)
  }

  @Test(arguments: [
    (MailboxServerError.offline, ConnectFailure.offline),
    (.refused(403, "link_rejected"), .serverRefused),
    (.refused(409, "mailbox_in_use"), .mailboxInUse),
  ])
  func aLinkTheServerDoesNotMakePutsTheOldSignInBack(_ refusal: MailboxServerError, _ failure: ConnectFailure) async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    let old = try #require(try rig.keychain.read())
    let before = await rig.state()
    rig.gmail.refreshToken = "fresh-refresh-token"
    await rig.server.setLinkRefusal(refusal)
    #expect(await connect(rig) == .failed(failure))
    #expect(try rig.keychain.read() == old)
    #expect(await rig.state() == before)
  }

  @Test func aLinkTheServerDoesNotMakeLeavesNoTokenWhereThereWasNone() async throws {
    let rig = Rig()
    await rig.server.setLinkRefusal(.offline)
    #expect(await connect(rig) == .failed(.offline))
    #expect(try rig.keychain.read() == nil)
  }

  /// The link moved here but the row was not saved: no cycle may read a window nobody chose.
  @Test(arguments: [Backend.sqlite, .memory])
  func aConnectWhoseStateIsNotSavedReadsNothingUntilItIsDoneAgain(_ backend: Backend) async throws {
    let phone = Phone(backend: backend)
    let rig = phone.rig
    rig.gmail.add(SyntheticMail.dibCard(id: "past", dateMs: Rig.t0 - 20 * day))
    // Another iPhone reads the mailbox, and this one never did.
    await rig.server.setLink(elsewhere)
    #expect(await phone.engine.disconnect(removing: nil) == .otherDevice)

    await phone.faults.failCommits(1)
    #expect(await phone.connect(days: 90, pastMail: .skip()) == .failed(.keychain))
    #expect(await rig.server.link == .holder(isThisDevice: true, watchExpiresAtMs: nil))
    #expect(await phone.state().phase == .otherDevice)

    let next = await phone.cycle(.launch)
    #expect(next.phase == .unlinked && next.listed == 0 && next.ops == 0)
    #expect(await phone.state() == MailboxState())
    #expect(await phone.cycle(.refresh).listed == 0)
    #expect(await rig.enqueued().isEmpty)

    #expect(await phone.connect(days: 90, pastMail: .skip()) == .connected(address: SyntheticMail.defaultTo))
    #expect(await phone.cycle(.launch).completed)
    let state = await phone.state()
    #expect(state.address == SyntheticMail.defaultTo && state.readFromMs == Rig.t0 && state.scanStartedMs == nil)
    #expect(await rig.enqueued().isEmpty)
  }

  @Test func aReconnectInstallsTheNewTokenAndReadsWithIt() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.refreshToken = "fresh-refresh-token"
    #expect(await connect(rig) == .connected(address: SyntheticMail.defaultTo))
    #expect(try rig.keychain.read() == "fresh-refresh-token")
    await rig.tokens.invalidate()
    #expect(await rig.engine.runCycle(trigger: .launch).phase == .active)
  }
}
