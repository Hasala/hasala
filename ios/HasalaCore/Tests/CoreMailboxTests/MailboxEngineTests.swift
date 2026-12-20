import CoreJSON
import CoreMail
import CoreMailbox
import CorePrimitives
import CoreTemplate
import CoreTestSupport
import Foundation
import Testing

@Suite struct ConnectTests {
  @Test func firstConnectLinksStoresTheTokenAndStartsTheScan() async throws {
    let rig = Rig()
    let r = await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90)
    #expect(r == .connected(address: "synthetic.user@example.com"))
    #expect(try rig.keychain.read() == "fake-refresh-token")
    let puts = await rig.server.puts
    #expect(puts.count == 1)
    #expect(puts[0].1["p"] == .string(Hex.encode(sha256(Data(puts[0].0.utf8)))))
    #expect(puts[0].1["kind"] == .string("mailbox.link"))
    #expect(await rig.server.linkedProviders == [.gmail])
    let s = await rig.state()
    #expect(s.phase == .scanning && s.backfillDays == 90 && s.scanStartedMs == Rig.t0)
    #expect(s.address == "synthetic.user@example.com")
    #expect(s.profileHistoryID == "1000")
  }

  @Test func aDeniedProfileCheckIsRefusedBeforeTheLink() async throws {
    let rig = Rig()
    rig.gmail.fail("/gmail/v1/users/me/profile", with: [403], reason: "insufficientPermissions")
    #expect(await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90) == .failed(.permissionMissing))
    #expect(await rig.server.linkedProviders.isEmpty)
    #expect(try rig.keychain.read() == nil)
    #expect(await rig.state().phase == .unlinked)
  }

  @Test func aRateLimitedProfileCheckStillLinks() async {
    let rig = Rig()
    rig.gmail.fail("/gmail/v1/users/me/profile", with: [403], reason: "userRateLimitExceeded")
    #expect(await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90) != .failed(.permissionMissing))
    #expect(await rig.server.linkedProviders.isEmpty == false)
  }

  @Test func anAccountWithoutGmailIsRefusedBeforeTheLink() async throws {
    let rig = Rig()
    rig.gmail.noMailbox = true
    #expect(await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90) == .failed(.noMailbox))
    #expect(await rig.server.puts.isEmpty)
    #expect(await rig.server.linkedProviders.isEmpty)
    #expect(try rig.keychain.read() == nil)
    #expect(await rig.state().phase == .unlinked)
    #expect(rig.gmail.requests.filter { $0.path.hasPrefix("/gmail/") }.map(\.path) == ["/gmail/v1/users/me/profile"])
  }

  @Test func aGmailProbeThatFailsOtherwiseDoesNotBlockTheLink() async throws {
    let rig = Rig()
    rig.gmail.fail("/profile", with: [400])
    #expect(await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90) == .connected(address: "synthetic.user@example.com"))
    #expect(await rig.server.linkedProviders == [.gmail])
  }

  @Test func cancelledSheetChangesNothing() async {
    let rig = Rig()
    var p = FakePresenter(gmail: rig.gmail)
    p.cancel = true
    #expect(await rig.engine.connect(presenter: p, backfillDays: 90) == .cancelled)
    #expect(await rig.state().phase == .unlinked)
    #expect(await rig.server.puts.isEmpty)
  }

  @Test func missingGmailScopeIsReported() async throws {
    let rig = Rig()
    rig.gmail.omitGmailScope = true
    #expect(await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90) == .failed(.permissionMissing))
    #expect(try rig.keychain.read() == nil)
  }

  @Test func refusedStepUpLinksNothing() async throws {
    let rig = Rig(stepUpFails: true)
    #expect(await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 90) == .failed(.stepUpFailed))
    #expect(await rig.server.puts.isEmpty)
    #expect(try rig.keychain.read() == nil)
  }
}

@Suite struct ScanTests {
  @Test func aScanLeftAtTheRetiredCardsStepIsAuthoredOnTheNextCycle() async throws {
    let rig = Rig()
    rig.gmail.add(SyntheticMail.dibCard(id: "d1", dateMs: Rig.t0 - day))
    _ = await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 30)
    var parked = await rig.state()
    parked.phase = .awaitingCards
    var c = MailboxCommit()
    c.state = parked
    try await rig.store.commit(c)
    let r = await rig.engine.runCycle(trigger: .launch)
    #expect(r.phase == .active && r.completed)
  }

  @Test func scanWaitsForATrustedSender() async {
    let rig = Rig()
    await rig.ledger.setTrust([:])
    rig.gmail.add(SyntheticMail.dibCard(id: "d1", dateMs: Rig.t0 - day))
    _ = await rig.engine.connect(presenter: FakePresenter(gmail: rig.gmail), backfillDays: 30)
    #expect(await rig.engine.runCycle(trigger: .launch).phase == .scanning)
    await rig.ledger.setTrust(["dib.ae": true])
    let r = await rig.engine.runCycle(trigger: .launch)
    #expect(r.staged == 1 && r.ops == 1 && r.phase == .active)
  }

  @Test func progressIsReportedForTheFirstScanBoard() async {
    let rig = Rig()
    for i in 0..<3 { rig.gmail.add(SyntheticMail.dibCard(id: "d\(i)", dateMs: Rig.t0 - Int64(i + 1) * day)) }
    let seen = ProgressLog()
    await rig.engine.setProgressHandler { seen.append($0) }
    await rig.connectAndActivate()
    let log = seen.all
    #expect(log.contains { $0.stage == .downloading && $0.done == 3 && $0.total == 3 })
    #expect(log.filter { $0.stage == .authoring } == [MailboxProgress(stage: .authoring, done: 3, total: 3, thisMonthRead: true)])
    #expect(log.suffix(2) == [
      MailboxProgress(stage: .authoring, done: 3, total: 3, thisMonthRead: true),
      MailboxProgress(stage: .done, done: 3, total: 3, thisMonthRead: true),
    ])
  }

  @Test func aNewAccountOnTheSameMailboxReadsItInFull() async throws {
    let gmail = FakeGmail()
    gmail.add(SyntheticMail.dibCard(id: "d1", dateMs: Rig.t0 - 5 * day))
    gmail.add(SyntheticMail.enbdAlert(id: "e1", dateMs: Rig.t0 - 2 * day))
    let first = Rig(gmail: gmail) { $0.grantID = "00000000-0000-4000-8000-00000000000a" }
    await first.connectAndActivate()
    #expect(Set(await first.enqueued().map(\.messageID)) == ["d1", "e1"])
    #expect(await first.state().phase == .active)

    gmail.refreshToken = "fake-refresh-token-second-account"
    let second = Rig(gmail: gmail) { $0.grantID = "00000000-0000-4000-8000-00000000000b" }
    let r = await second.engine.connect(presenter: FakePresenter(gmail: gmail), backfillDays: 90)
    #expect(r == .connected(address: "synthetic.user@example.com"))
    let done = await second.engine.runCycle(trigger: .refresh)
    #expect(done.ops == 2 && done.phase == .active && done.haltedOn == nil)
    let drafts = await second.enqueued()
    #expect(Set(drafts.map(\.messageID)) == ["d1", "e1"])
    let grant = MailboxEngineConfig(grantID: "00000000-0000-4000-8000-00000000000b")
      .grantID(provider: .gmail, address: "synthetic.user@example.com")
    #expect(grant.hasPrefix("00000000-0000-4000-8000-00000000000b/mbx-"))
    #expect(drafts.allSatisfy { $0.payload["provenance"]?["grant_id"] == .string(grant) })
    #expect(try second.keychain.read() == "fake-refresh-token-second-account")
  }
}

@Suite struct CycleTests {
  @Test func ingestedElsewhereIsADup() async {
    let rig = Rig()
    await rig.connectAndActivate()
    let m = SyntheticMail.dibCard(id: "dup", dateMs: rig.clock.nowMs() - 1000)
    rig.gmail.add(m)
    await rig.ledger.setIngested([Hex.encode(sha256(Data(m.raw)))])
    let r = await rig.engine.runCycle(trigger: .refresh)
    #expect(r.ops == 0 && r.dup == 1 && r.completed)
    #expect(await rig.accounted("dup") == .dup)
  }

  @Test func aGmailServiceThatIsTurnedOffHaltsWithItsOwnReason() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.noMailbox = true
    let r = await rig.engine.runCycle(trigger: .refresh)
    #expect(r.haltedOn == .noMailbox)
    #expect(await rig.state().phase == .halted)
  }

  @Test func revokedGrantAsksToReconnect() async {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.tokens.invalidate()
    rig.gmail.invalidGrant = true
    let r = await rig.engine.runCycle(trigger: .refresh)
    #expect(r.haltedOn == .reconnectRequired && r.phase == .reconnectRequired)
    #expect(try! rig.keychain.read() == nil)
    #expect(await rig.engine.status().hero == .needsYou)
  }

  @Test func lockedKeychainIsNotNow() async {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.tokens.invalidate()
    rig.keychain.locked = true
    let r = await rig.engine.runCycle(trigger: .appRefresh)
    #expect(r.haltedOn == nil && !r.completed && r.phase == .active)
  }

  @Test func anotherHolderStopsThisDeviceAndForgetsItsOwnToken() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.server.setLink(.holder(isThisDevice: false, watchExpiresAtMs: nil))
    let r = await rig.engine.runCycle(trigger: .launch)
    #expect(r.phase == .otherDevice && r.haltedOn == .notHolder)
    #expect(try rig.keychain.read() == nil)
    #expect(!rig.gmail.requests.contains { $0.form.contains { $0.0 == "token" } })
    #expect(!rig.gmail.requests.contains { $0.path.hasSuffix("/stop") })
    #expect(await rig.engine.status().hero == .otherDevice)
  }

  @Test func lostLinkAsksToReconnect() async {
    let rig = Rig()
    await rig.connectAndActivate()
    await rig.server.setLink(.noLink)
    let r = await rig.engine.runCycle(trigger: .launch)
    #expect(r.phase == .reconnectRequired)
  }

  @Test func watchIsRenewedAndReportedOnlyWithATopic() async {
    let rig = Rig()
    await rig.connectAndActivate()
    #expect(rig.gmail.requests.contains { $0.path.hasSuffix("/watch") })
    #expect(await rig.server.watches == [Rig.t0 + 7 * day])
    #expect(await rig.state().watchExpiresAtMs == Rig.t0 + 7 * day)

    let quiet = Rig()
    await quiet.server.setTopic(nil)
    await quiet.connectAndActivate()
    #expect(!quiet.gmail.requests.contains { $0.path.hasSuffix("/watch") })
    #expect(await quiet.engine.status().watchActive == false)
  }

  @Test func aTopicTheServerGainsLaterIsWatchedWithoutARelaunch() async {
    let rig = Rig()
    await rig.server.setTopic(nil)
    await rig.connectAndActivate()
    #expect(!rig.gmail.requests.contains { $0.path.hasSuffix("/watch") })
    let reads = await rig.server.topicReads
    #expect(reads == 1)

    await rig.server.setTopic("projects/synthetic/topics/hasala-gmail-test")
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(await rig.server.topicReads == reads)
    #expect(!rig.gmail.requests.contains { $0.path.hasSuffix("/watch") })

    rig.clock.advance(MailboxEngineConfig(grantID: "x").holderCheckIntervalMs)
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(await rig.server.topicReads == reads + 1)
    #expect(rig.gmail.requests.contains { $0.path.hasSuffix("/watch") })
    #expect(await rig.server.watches == [Rig.t0 + 7 * day])
    #expect(await rig.engine.status().watchActive)
  }

  @Test func aBackwardsClockJumpDoesNotPostponeTheTopicReRead() async {
    let rig = Rig()
    await rig.server.setTopic(nil)
    await rig.connectAndActivate()
    let reads = await rig.server.topicReads
    #expect(reads == 1)

    await rig.server.setTopic("projects/synthetic/topics/hasala-gmail-test")
    rig.clock.advance(-day)
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(await rig.server.topicReads == reads + 1)
    #expect(rig.gmail.requests.contains { $0.path.hasSuffix("/watch") })
  }

  @Test func aWatchTheServerNoLongerRelaysIsStoppedAndTheTopicReadAgain() async {
    let rig = Rig()
    await rig.connectAndActivate()
    #expect(await rig.server.watches == [Rig.t0 + 7 * day])
    #expect(!rig.gmail.requests.contains { $0.path.hasSuffix("/stop") })

    await rig.server.setTopic(nil)
    await rig.server.setWatchRefusal(.noWatchTopic)
    rig.clock.advance(5 * day)
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(rig.gmail.requests.filter { $0.path.hasSuffix("/watch") }.count == 2)
    #expect(rig.gmail.requests.contains { $0.path.hasSuffix("/stop") })
    #expect(await rig.state().watchExpiresAtMs == nil)
    #expect(await rig.engine.status().watchActive == false)

    let reads = await rig.server.topicReads
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(await rig.server.topicReads == reads + 1)
    #expect(rig.gmail.requests.filter { $0.path.hasSuffix("/watch") }.count == 2)
  }

  @Test func noTrustedSenderListsNothing() async {
    let rig = Rig()
    await rig.ledger.setTrust([:])
    await rig.connectAndActivate()
    _ = await rig.engine.runCycle(trigger: .refresh)
    #expect(rig.listRequests.isEmpty)
  }

  @Test func addASenderTrustsAndImportsWithoutMovingTheWatermark() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    let before = await rig.state().watermarkMs
    let raw = SyntheticMail.rfc822(
      from: "Alerts <alerts@newbank.example>", subject: "Notice", body: "Hello", dateMs: Rig.t0 - 3 * day,
      authDomain: "newbank.example")
    rig.gmail.add(FakeGmail.Message(id: "nb1", raw: raw, internalDateMs: Rig.t0 - 3 * day, from: "Alerts <alerts@newbank.example>"))
    let r = try await rig.engine.importSender("alerts@NewBank.example").get()
    #expect(r.ops == 1 && r.review == 1)
    #expect(await rig.ledger.authoredTrust.map(\.0) == ["newbank.example"])
    #expect(await rig.state().watermarkMs == before)
    if case .failure(let e) = await rig.engine.importSender("x@gmail.com") { #expect(e == .forwarder) } else { Issue.record("forwarder accepted") }
  }

  @Test func probeSendersListsIdsOnly() async {
    let rig = Rig()
    #expect(await rig.engine.probeSenders(["newbank.example"]) == .notReading)
    await rig.connectAndActivate()
    let raw = SyntheticMail.rfc822(
      from: "Alerts <alerts@newbank.example>", subject: "Notice", body: "Hello", dateMs: Rig.t0 - 3 * day,
      authDomain: "newbank.example")
    rig.gmail.add(FakeGmail.Message(id: "nb1", raw: raw, internalDateMs: Rig.t0 - 3 * day, from: "Alerts <alerts@newbank.example>"))
    let before = rig.gmail.requests.count
    let accounted = await rig.accountedCount()
    let r = await rig.engine.probeSenders(["NewBank.example", "other.example", "bad domain", "newbank.example"])
    #expect(r == .found(["newbank.example"]))
    let made = rig.gmail.requests.dropFirst(before)
    #expect(made.count == 2)
    #expect(made.allSatisfy { $0.path.hasSuffix("/messages") })
    #expect(await rig.ledger.authoredTrust.isEmpty)
    #expect(await rig.accountedCount() == accounted)
  }

  @Test func viewEmailShowsNormalizedTextOnly() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.add(SyntheticMail.enbdAlert(id: "v1", dateMs: Rig.t0))
    let v = await rig.engine.viewEmail(messageID: "v1")
    guard case .ready(let subject, let text) = v else {
      Issue.record("not ready: \(v)")
      return
    }
    #expect(subject.contains("8642"))
    #expect(text.contains("has been debited"))
    #expect(await rig.engine.viewEmail(messageID: "missing") == .gone)
  }

  @Test func disconnectStopsRevokesUnlinksAndClears() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    #expect(await rig.engine.disconnect())
    #expect(rig.gmail.requests.contains { $0.path.hasSuffix("/stop") })
    #expect(rig.gmail.requests.contains { $0.form.contains { $0.0 == "token" } })
    #expect(try rig.keychain.read() == nil)
    #expect(await rig.server.deletes == 1)
    #expect(await rig.state().phase == .unlinked)
    #expect(await rig.accountedCount() == 0)
  }

  @Test func aFailedRevokeKeepsTheTokenAndTheLink() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    let token = try rig.keychain.read()
    #expect(token != nil)
    rig.gmail.fail("/revoke", with: [503])
    #expect(await rig.engine.disconnect() == false)
    #expect(try rig.keychain.read() == token)
    #expect(await rig.server.deletes == 0)
    #expect(await rig.state().phase == .active)
    rig.gmail.offline = true
    #expect(await rig.engine.disconnect() == false)
    #expect(try rig.keychain.read() == token)
    #expect(await rig.server.deletes == 0)
    rig.gmail.offline = false
    rig.gmail.clearRequests()
    #expect(await rig.engine.disconnect())
    #expect(rig.gmail.requests.contains { $0.path.hasSuffix("/revoke") && $0.form.contains { $0 == ("token", token!) } })
    #expect(try rig.keychain.read() == nil)
    #expect(await rig.server.deletes == 1)
    #expect(await rig.state().phase == .unlinked)
  }

  @Test func aRevokeOfAnUnknownTokenStillDisconnects() async throws {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.fail("/revoke", with: [400])
    #expect(await rig.engine.disconnect())
    #expect(try rig.keychain.read() == nil)
    #expect(await rig.server.deletes == 1)
  }

  @Test func concurrentTriggersAreSingleFlight() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.add(SyntheticMail.dibCard(id: "x", dateMs: rig.clock.nowMs() - 1000))
    async let a = rig.engine.runCycle(trigger: .refresh)
    async let b = rig.engine.runCycle(trigger: .refresh)
    let (ra, rb) = await (a, b)
    #expect(ra.ops + rb.ops == 1)
    #expect(await rig.enqueued().filter { $0.messageID == "x" }.count == 1)
  }
}

@Suite struct ListingAndErrorTests {
  @Test func gmailQuota403IsARetryNotAReconnect() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.add(SyntheticMail.dibCard(id: "busy", dateMs: rig.clock.nowMs() - 1000))
    rig.gmail.fail("/messages/busy", with: [403, 403], reason: "userRateLimitExceeded")
    let r = await rig.engine.runCycle(trigger: .refresh)
    #expect(r.ops == 1 && r.completed && r.phase == .active)

    rig.gmail.add(SyntheticMail.dibCard(id: "busier", amount: "3.00", dateMs: rig.clock.nowMs() - 500))
    rig.gmail.fail("/messages/busier", with: [403, 403, 403, 403, 403], reason: "rateLimitExceeded")
    let r2 = await rig.engine.runCycle(trigger: .refresh)
    #expect(r2.haltedOn == .gmail && r2.phase == .active)
  }

  @Test func gmailPermission403AsksToReconnect() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.add(SyntheticMail.dibCard(id: "nope", dateMs: rig.clock.nowMs() - 1000))
    rig.gmail.fail("/messages/nope", with: [403], reason: "insufficientPermissions")
    let r = await rig.engine.runCycle(trigger: .refresh)
    #expect(r.haltedOn == .reconnectRequired && r.phase == .reconnectRequired)
  }

  @Test func deadlineRunsDownloadEachPageBeforeListingTheNext() async {
    let rig = Rig()
    await rig.connectAndActivate()
    rig.gmail.pageSize = 2
    for i in 0..<5 { rig.gmail.add(SyntheticMail.dibCard(id: "p\(i)", amount: "\(i + 1).00", dateMs: rig.clock.nowMs() - Int64(i + 1) * 1000)) }
    rig.gmail.historyID = "3000"
    rig.gmail.clearRequests()
    let r = await rig.engine.runCycle(trigger: .appRefresh, deadlineMs: rig.clock.nowMs() + 60_000)
    #expect(r.completed && r.ops == 5 && r.listed == 5)
    let paths = rig.gmail.requests.map { r in r.path.hasSuffix("/messages") ? "list" : (r.query.contains { $0 == ("format", "raw") } ? "raw" : "") }
    let firstRaw = paths.firstIndex(of: "raw") ?? Int.max
    let lastList = paths.lastIndex(of: "list") ?? -1
    #expect(firstRaw < lastList)
    #expect(paths.filter { $0 == "list" }.count == 3)
  }

  @Test func aSpentDeadlineListsNothing() async {
    let rig = Rig()
    await rig.connectAndActivate()
    let before = await rig.state().watermarkMs
    rig.gmail.add(SyntheticMail.dibCard(id: "late", dateMs: rig.clock.nowMs() - 1000))
    rig.gmail.historyID = "3001"
    rig.gmail.clearRequests()
    let r = await rig.engine.runCycle(trigger: .appRefresh, deadlineMs: rig.clock.nowMs() + 1_000)
    #expect(!r.completed && r.listed == 0)
    #expect(rig.listRequests.isEmpty)
    #expect(await rig.state().watermarkMs == before)
  }

}

final class ProgressLog: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [MailboxProgress] = []
  func append(_ p: MailboxProgress) { lock.withLock { items.append(p) } }
  var all: [MailboxProgress] { lock.withLock { items } }
}
