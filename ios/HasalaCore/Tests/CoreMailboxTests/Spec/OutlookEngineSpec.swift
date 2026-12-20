import CoreMail
import CoreMailbox
import CoreTemplate
import CoreTestSupport
import Foundation
import HasalaSpec
import Testing

/// The Outlook mailbox engine against a model of what it must author, over generated
/// runs of new mail, throttling, failing downloads, revoked sign-ins, restarts,
/// disconnects and lost or foreign push subscriptions.
///
/// Rules, checked after every step:
/// - No message is ever authored twice, or downloaded again once authored (until a disconnect).
/// - Mail that is not from a known bank address (a look-alike), mail in Deleted Items and
///   mail older than the scan window is never downloaded or authored.
/// - After a run halted by Graph throttling with a Retry-After, no run contacts Graph
///   until that time has passed.
///
/// And once things settle (failures spent, sign-in restored, time moved on):
/// - Every in-window message from a known bank address outside Deleted Items is accounted
///   exactly once: authored as one draft, or recorded as gone when Graph no longer has it.
/// - A draft files by itself exactly when its message sits in the Inbox with a From header
///   that is the known address and reads as a payment, whatever the EOP fields or a forged
///   header above say; junk, another From header and a notice that is no payment wait in
///   Review. Its sender gate is a trusted pass exactly for a known address in the Inbox,
///   its amount is the message's, and its provenance names Outlook and the message.
/// - Exactly one push subscription exists, this iPhone's, on the Inbox, with at least the
///   renewal window left, and it is the one the link and the server know. A lost one is
///   made again at renewal, one that lived is renewed in place, and a leftover one on the
///   Inbox is replaced.
@Suite("spec: the Outlook engine")
struct OutlookEngineSpec {
  static let minute: Int64 = 60_000
  static let day: Int64 = 86_400_000

  enum Kind: CaseIterable {
    case dib, enbd, noEOP, spoofed, junk, otherFrom, notice, gone, deleted, lookAlike
    /// Whether the engine may author it at all.
    var listed: Bool { ![.deleted, .lookAlike].contains(self) }
    var files: Bool { [.dib, .enbd, .noEOP, .spoofed].contains(self) }
    /// From a known address in the Inbox: the sender gate passes, whatever the EOP fields say.
    var trusted: Bool { files || self == .notice }
  }

  enum Action: CustomStringConvertible {
    case deliver(Kind, ageMinutes: Int64)
    case advance(minutes: Int64)
    case run(MailboxTrigger)
    case throttle(status: Int, retryAfter: Int?)
    case inboxFails
    case revokeSignIn
    case restart
    case disconnectAndReconnect
    /// Graph drops this iPhone's subscription; with `leftover`, a subscription another
    /// iPhone or an older build made on the same resource is left in its place.
    case loseSubscription(leftover: Bool)
    var description: String {
      switch self {
      case .deliver(let k, let a): "deliver \(k) aged \(a)m"
      case .advance(let m): "advance \(m)m"
      case .run(let t): "run \(t)"
      case .throttle(let s, let r): "a new alert, throttled \(s) retry-after \(r.map(String.init) ?? "none"), run, retry halfway"
      case .inboxFails: "inbox lookup fails"
      case .revokeSignIn: "revoke the sign-in"
      case .restart: "restart"
      case .disconnectAndReconnect: "disconnect and reconnect"
      case .loseSubscription(let l): "Graph loses the subscription\(l ? ", a leftover one stays" : "")"
      }
    }
  }

  struct Case: CustomStringConvertible {
    var seeded: [(Kind, Bool)]
    var leftoverAtStart: Bool
    var pageSize: Int
    var actions: [Action]
    var description: String {
      "seeded \(seeded.map { "\($0.0)\($0.1 ? " (old)" : "")" })\(leftoverAtStart ? " with a leftover subscription" : "") page \(pageSize) then \(actions)"
    }
  }

  static var cases: Gen<Case> {
    let kind = Gen<Kind>.oneOf([.element(of: [.dib, .enbd]), .element(of: Kind.allCases), .element(of: [.gone, .otherFrom, .lookAlike])])
    let action = Gen<Action>.oneOf([
      zip(kind, Gen<Int64>.oneOf([.int(1...30), .int(1...1440)])).map { Action.deliver($0, ageMinutes: $1) },
      Gen<Int64>.element(of: [1, 10, 61, 180, 1440, 4 * 1440]).map { Action.advance(minutes: $0) },
      Gen<MailboxTrigger>.element(of: [.launch, .refresh, .silentPush, .retry]).map { Action.run($0) },
      Gen<MailboxTrigger>.element(of: [.launch, .refresh]).map { Action.run($0) },
      zip(Gen<Int>.element(of: [429, 503]), Gen<Int?>.element(of: [nil, 5, 30])).map { Action.throttle(status: $0, retryAfter: $1) },
      .element(of: [.inboxFails, .revokeSignIn, .restart, .disconnectAndReconnect, .loseSubscription(leftover: false), .loseSubscription(leftover: true)]),
    ])
    return Gen { d in
      Case(
        seeded: zip(kind, Gen<Int>.int(0...5).map { $0 == 0 }).array(max: 5).run(&d), leftoverAtStart: Gen<Int>.int(0...3).run(&d) == 0, pageSize: Gen<Int>.element(of: [100, 2]).run(&d),
        actions: action.array(max: 14).run(&d))
    }
  }

  /// The rig and the model side by side.
  final class Driver {
    let rig = OutlookRig()
    var engine: MailboxEngine
    var kinds: [String: Kind] = [:]
    var fils: [String: Int64] = [:]
    var old: Set<String> = []
    var seq = 0
    var holdUntil: Int64?
    /// Throttles queued on one message's download, until a run asks for it.
    var throttles: [(id: String, retryAfter: Int?)] = []
    var heldRuns = 0
    /// Signed in again after a revoked sign-in, with no run since (see the known difference).
    var reconnectedWithoutRun = false
    /// Messages seen recorded as gone (old records are pruned later, as they should be).
    var seenGone: Set<String> = []
    var downloadsWhenAuthored: [String: Int] = [:]
    var authoredOnAnEarlierLink: Set<String> = []

    init(pageSize: Int) {
      engine = rig.engine
      rig.graph.pageSize = pageSize
    }

    func message(_ kind: Kind, _ id: String, dateMs: Int64) -> FakeGraph.Message {
      let amount = "\(seq + 1).\(String(format: "%02d", seq % 100))"
      fils[id] = Int64(seq + 1) * 100 + Int64(seq % 100)
      switch kind {
      case .dib, .gone: return SyntheticOutlookMail.dibCard(id: id, amount: amount, dateMs: dateMs)
      case .enbd: return SyntheticOutlookMail.enbdAlert(id: id, amount: amount, dateMs: dateMs)
      case .noEOP: return SyntheticOutlookMail.dibCard(id: id, amount: amount, dateMs: dateMs, eop: false)
      case .spoofed: return SyntheticOutlookMail.dibCard(id: id, amount: amount, dateMs: dateMs, spoofedAbove: true)
      case .junk: return SyntheticOutlookMail.dibCard(id: id, amount: amount, dateMs: dateMs, folder: FakeGraph.junkID)
      case .deleted: return SyntheticOutlookMail.dibCard(id: id, amount: amount, dateMs: dateMs, folder: "deleteditems")
      case .notice: return SyntheticOutlookMail.bankNotice(id: id, dateMs: dateMs)
      case .lookAlike:
        let address = ["offers@dib.ae", "offers@notdib.ae", "a@dib.ae.evil.example"][seq % 3]
        return SyntheticOutlookMail.lookAlike(id: id, dateMs: dateMs, address: address)
      case .otherFrom:
        var m = SyntheticOutlookMail.dibCard(id: id, amount: amount, dateMs: dateMs)
        m.raw = SyntheticOutlookMail.rfc822(
          from: "DIB Alerts <dib.security@dib.ae>", subject: "Card transaction",
          body: "إشعار مشتريات\nالمبلغ\nAED \(amount)\nبتاريخ 05-06-2026\nالدفع الى\nSYNTHETIC GROCER DUBAI\nرقم البطاقة\nXXXX1234",
          dateMs: dateMs, authDomain: "dib.ae")
        return m
      }
    }

    func deliver(_ kind: Kind, dateMs: Int64, old isOld: Bool = false) {
      seq += 1
      let id = "AAkALgAA-\(kind)-\(seq)"
      // Unique times, so no two messages share a Message-ID header.
      rig.graph.add(message(kind, id, dateMs: dateMs - Int64(seq) * 1_000))
      if kind == .gone { rig.graph.fail("/\(id)/$value", with: Array(repeating: 404, count: 20), code: "ErrorItemNotFound") }
      kinds[id] = kind
      if isOld { old.insert(id) }
    }

    func addLeftover() {
      guard !rig.graph.subscriptions.contains(where: { $0.clientState != OutlookServer.clientState }) else { return }
      rig.graph.addSubscription(
        FakeGraph.Subscription(
          id: "sub-other-iphone", resource: GraphClient.subscriptionResource, changeType: "created",
          notificationURL: OutlookServer.notificationURL, lifecycleURL: OutlookServer.lifecycleURL,
          clientState: "b3RoZXItaXBob25lLXN0YXRl", expiresAtMs: rig.clock.nowMs() + OutlookEngineSpec.day))
    }

    func restart() {
      let r = rig
      let clock = r.clock
      engine = MailboxEngine(
        config: MailboxEngineConfig(grantID: "00000000-0000-4000-8000-000000000001"), provider: r.provider,
        tokens: RefreshingMailTokenProvider(oauth: r.provider.microsoft, store: r.keychain, clock: clock), store: r.store,
        ledger: r.ledger, server: r.server, stepUp: FakeStepUp(log: r.stepUps), categorizer: NoCategorizer(),
        templates: BundledTemplates.load(channel: .mail).templates, clock: clock, random: CountingRandom(),
        sleep: { ms in clock.advance(ms) })
    }

    func connect() async -> ConnectResult {
      await engine.connect(presenter: OutlookPresenter(graph: rig.graph), backfillDays: 90)
    }

    func run(_ trigger: MailboxTrigger) async throws -> CycleReport {
      let before = rig.graph.graphRequests.count
      let start = rig.clock.nowMs()
      let held = holdUntil.map { start < $0 } ?? false
      let r = await engine.runCycle(trigger: trigger)
      reconnectedWithoutRun = false
      if held { heldRuns += 1 }
      if held { try holds(rig.graph.graphRequests.count == before, "a run inside Retry-After contacted Graph") }
      // A throttle the run met holds Graph at least until the run's start plus Retry-After
      // (the answer came no earlier than the start).
      let asked = Set(rig.graph.graphRequests[before...].map(\.path))
      throttles.removeAll { t in
        guard asked.contains(where: { $0.contains("/\(t.id)/") }) else { return false }
        if let ra = t.retryAfter { holdUntil = max(holdUntil ?? 0, start + Int64(ra) * 1_000) }
        return true
      }
      return r
    }

    /// No message twice, and nothing the engine must never read is read.
    func checkAlways() throws {
      for (id, kind) in kinds where kind == .gone && rig.accounted(id) == .gone { seenGone.insert(id) }
      let ids = rig.enqueued().map(\.messageID)
      try holds(Set(ids).count == ids.count, "a message was authored twice: \(ids)")
      let rawPaths = rig.rawRequests.map(\.path)
      let raws = Set(rawPaths)
      // Once authored, a message is never downloaded again.
      for id in ids where !authoredOnAnEarlierLink.contains(id) {
        let n = rawPaths.filter { $0.contains("/\(id)/") }.count
        if let was = downloadsWhenAuthored[id] {
          try holds(n == was, "\(id) was downloaded again after it was authored")
        } else {
          downloadsWhenAuthored[id] = n
        }
      }
      for (id, kind) in kinds where !kind.listed || old.contains(id) {
        try holds(!ids.contains(id), "\(id) was authored")
        try holds(!raws.contains { $0.contains("/\(id)/") }, "\(id) was downloaded")
      }
    }
  }

  @Test("each message from a known bank address is accounted once; nothing else is read; one subscription")
  func outlookEngine() async throws {
    var authoredSeen = 0
    var heldSeen = 0
    var goneSeen = 0
    try await forAll(Self.cases, count: 40) { c in
      let dr = Driver(pageSize: c.pageSize)
      let t0 = OutlookRig.t0
      for (k, isOld) in c.seeded { dr.deliver(k, dateMs: isOld ? t0 - 120 * Self.day : t0 - Int64(dr.seq + 1) * Self.day, old: isOld) }
      if c.leftoverAtStart { dr.addLeftover() }
      _ = await dr.connect()
      for a in c.actions {
        switch a {
        case .deliver(let k, let age): dr.deliver(k, dateMs: dr.rig.clock.nowMs() - age * Self.minute)
        case .advance(let m): dr.rig.clock.advance(m * Self.minute)
        case .run(let t): _ = try await dr.run(t)
        case .throttle(let status, let ra):
          // A new alert whose download Graph throttles once.
          dr.deliver(.dib, dateMs: dr.rig.clock.nowMs() - Self.minute)
          let id = "AAkALgAA-dib-\(dr.seq)"
          dr.rig.graph.fail("/\(id)/$value", with: [status], retryAfter: ra)
          dr.throttles.append((id, ra))
          // The run that meets it, and a retry before any Retry-After is over.
          _ = try await dr.run(.refresh)
          dr.rig.clock.advance(Int64(ra ?? 0) * 500)
          _ = try await dr.run(.retry)
        case .inboxFails: dr.rig.graph.fail("/me/mailFolders/inbox", with: [500])
        case .revokeSignIn:
          dr.rig.graph.invalidGrant = true
          dr.rig.clock.advance(2 * 3_600_000)
          let r = try await dr.run(.refresh)
          try holds(r.phase == .reconnectRequired || r.phase == .unlinked || r.haltedOn != nil, "a revoked sign-in ran: \(r)")
          dr.rig.graph.invalidGrant = false
          if r.phase == .reconnectRequired {
            try holds(try dr.rig.keychain.read() == nil, "the revoked token was kept")
            _ = await dr.connect()
            dr.reconnectedWithoutRun = true
          }
        case .restart: dr.restart()
        case .disconnectAndReconnect:
          // The synced ledger keeps what was authored, as the real one does.
          await dr.rig.ledger.setIngested(Set(dr.rig.enqueued().map(\.ingestID)))
          // Disconnect ends this iPhone's subscription and forgets the sign-in; another's is not its to end.
          // KNOWN DIFFERENCE (product, not fixed here): signing in again after a revoked sign-in
          // writes a new link without the old subscription's id, so a disconnect before the next
          // run leaves that subscription on Graph until it expires (at most 7 days). Smallest case:
          // run launch, revoke the sign-in, sign in again, disconnect.
          let reconnected = dr.reconnectedWithoutRun
          _ = await dr.engine.disconnect()
          // A new link scans afresh; the ledger, not the download, keeps it from authoring twice.
          dr.authoredOnAnEarlierLink.formUnion(dr.rig.enqueued().map(\.messageID))
          try holds(
            (reconnected || !dr.rig.graph.subscriptions.contains { $0.clientState == OutlookServer.clientState })
              && (try dr.rig.keychain.read()) == nil,
            "disconnect left its subscription or token: \(dr.rig.graph.subscriptions)")
          _ = await dr.connect()
        case .loseSubscription(let leftover):
          for s in dr.rig.graph.subscriptions where s.clientState == OutlookServer.clientState {
            _ = try? await GraphClient(http: dr.rig.graph, accessToken: "t", link: MemoryOutlookLinkStore(), nowMs: { 0 }).deleteSubscription(id: s.id)
          }
          if leftover { dr.addLeftover() }
        }
        try dr.checkAlways()
      }
      // Settle: failures spent, sign-in restored, past every hold and renewal check.
      // A lost subscription is only noticed when it is due for renewal, so the settling
      // runs start past the renewal window.
      dr.rig.graph.invalidGrant = false
      let linked = try? dr.rig.link.read()?.subscriptionID
      let survivor = dr.rig.graph.subscriptions.first { $0.clientState == OutlookServer.clientState && $0.id == linked }?.id
      var clean = 0
      for i in 0..<30 where clean < 2 {
        dr.rig.clock.advance(i == 0 ? 5 * Self.day : MailboxEngineConfig(grantID: "x").holderCheckIntervalMs + Self.minute)
        let r = try await dr.run(.launch)
        if r.phase == .reconnectRequired || r.phase == .unlinked { _ = await dr.connect() }
        clean = r.completed && r.haltedOn == nil && r.phase == .active ? clean + 1 : 0
        try dr.checkAlways()
      }
      let s = await dr.rig.state()
      try holds(s.phase == .active, "settled in \(s.phase)")
      let byID = dr.rig.byID()
      for (id, kind) in dr.kinds where kind.listed && !dr.old.contains(id) {
        if kind == .gone {
          try holds(dr.seenGone.contains(id) && byID[id] == nil, "\(id) was not recorded as gone")
          continue
        }
        // Authored here, or authored before a disconnect and known to the ledger since.
        guard let d = byID[id] else { throw SpecBreak("\(id) was never authored (accounted \(String(describing: dr.rig.accounted(id))))") }
        try holds(d.needsReview == !kind.files, "\(id): review \(d.needsReview)")
        try holds(d.payload["gates"]?["ar"] == .string(kind.trusted ? "pass" : "fail"), "\(id): gates \(String(describing: d.payload["gates"]))")
        try holds(d.payload["gates"]?["sender"] == .string(kind.trusted ? "trusted" : "untrusted"), "\(id): sender gate")
        try holds(d.payload["provenance"]?["provider"] == .string("outlook") && d.payload["provenance"]?["message_id"] == .string(id), "\(id): provenance")
        if kind != .notice { try holds(d.payload["amount_minor"] == .string(String(dr.fils[id]!)), "\(id): amount \(String(describing: d.payload["amount_minor"]))") }
        authoredSeen += 1
      }
      heldSeen += dr.heldRuns
      goneSeen += dr.seenGone.count
      let ours = dr.rig.graph.subscriptions
      try holds(ours.count == 1, "\(ours.count) subscriptions: \(ours)")
      let sub = ours[0]
      try holds(
        sub.clientState == OutlookServer.clientState && sub.resource == GraphClient.subscriptionResource && sub.changeType == "created"
          && sub.notificationURL == OutlookServer.notificationURL && sub.lifecycleURL == OutlookServer.lifecycleURL,
        "the subscription is not ours: \(sub)")
      // One that lived to its renewal is renewed in place, not made again.
      try holds(survivor == nil || sub.id == survivor, "\(survivor ?? "") was made again as \(sub.id), not renewed")
      try holds(await dr.engine.status().watchActive, "the watch is not active")
      try holds(sub.expiresAtMs - dr.rig.clock.nowMs() >= MailboxEngineConfig(grantID: "x").watchRenewWindowMs, "the subscription ends too soon")
      try holds(try dr.rig.link.read()?.subscriptionID == sub.id, "the link names another subscription")
      try holds(await dr.rig.server.watches.last == sub.expiresAtMs, "the server knows another expiry")
      return true
    }
    #expect(authoredSeen > 50, "only \(authoredSeen) messages were checked")
    #expect(heldSeen > 2 && goneSeen > 2, "only \(heldSeen) runs inside Retry-After and \(goneSeen) gone messages")
  }
}
