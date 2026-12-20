import CoreMail
import CoreMailbox
import CorePrimitives
import CoreReplay
import CoreTestSupport
import Foundation
import HasalaSpec
import Testing

/// The rules of what the app asks Microsoft for and how it reads the answers, each
/// checked against its plain statement over generated inputs.
@Suite("spec: Outlook requests and answers")
struct OutlookRuleSpec {
  // MARK: - What a listing may ask

  static let safeDomains = ["dib.ae", "adib.ae", "emiratesnbd.com", "bank.example", "alerts.dib.ae"]
  static let unsafeDomains = ["dib.ae') or true or ('", "DIB.AE", "a b.example", "", "ae", "dib..ae"]

  /// A known address names a bank domain when its domain is that domain or under it.
  static func member(_ address: String, _ domains: [String]) -> Bool {
    guard let at = address.lastIndex(of: "@") else { return false }
    let d = address[address.index(after: at)...].lowercased()
    return domains.contains { d == $0 || d.hasSuffix("." + $0) }
  }

  /// Rule: a listing never leaves the phone unfiltered. With no domain, more than the cap,
  /// or any domain that is not plain lowercase labels, it is refused before any request.
  /// A domain with no known address lists nothing, also with no request. Otherwise the one
  /// request filters on the received time and names exactly the known addresses of those
  /// domains, each once, selecting only the listing fields, with no search or ordering.
  @Test("a listing is filtered on the phone and names exactly the known addresses")
  func listing() async throws {
    let domain = Gen<String>.oneOf([.element(of: Self.safeDomains), .element(of: Self.safeDomains), .element(of: Self.unsafeDomains)])
    let gen = zip(Gen<[String]>.oneOf([domain.array(max: 4), domain.array(max: 4), Gen<Int>.int(19...22).map { n in (0..<n).map { "bank\($0).example" } }]), Gen<Int64>.int(0...2_000_000_000))
    try await forAll(gen, count: 150) { (senders, since) in
      let graph = FakeGraph()
      let client = GraphClient(http: graph, accessToken: "t", link: MemoryOutlookLinkStore(), nowMs: { 0 })
      let refused = senders.isEmpty || senders.count > GraphClient.maxDomainsPerList || !senders.allSatisfy(BankDomains.isQuerySafe)
      let addresses = OutlookSenders.known.filter { Self.member($0, senders) }
      do {
        let page = try await client.list(senders: senders, since: since, pageToken: nil)
        try holds(!refused, "\(senders) was listed")
        if addresses.isEmpty {
          try holds(page.ids.isEmpty && graph.requests.isEmpty, "a listing with no known address was sent")
          return true
        }
      } catch MailAPIError.unfilteredListing {
        try holds(refused && graph.requests.isEmpty, "\(senders) was refused, or refused after a request")
        return true
      }
      let lists = graph.graphRequests.filter { $0.path == "/v1.0/me/messages" }
      try holds(lists.count == 1, "\(lists.count) listings")
      let q = lists[0].query
      let filter = q.first { $0.0 == "$filter" }?.1 ?? ""
      let named = filter.components(separatedBy: "from/emailAddress/address eq '").dropFirst().map { $0.prefix { $0 != "'" } }.map(String.init)
      try holds(named == addresses, "the filter names \(named), want \(addresses)")
      try holds(filter.hasPrefix("receivedDateTime ge ") && !filter.contains("endswith("), "filter \(filter)")
      try holds(q.contains { $0 == ("$select", "id,receivedDateTime,from,parentFolderId") }, "select")
      try holds(!q.contains { $0.0 == "$orderby" || $0.0 == "$search" }, "a search or ordering was asked")
      try holds(graph.graphRequests.allSatisfy { $0.prefer == "IdType=\"ImmutableId\"" }, "an id that is not immutable was asked")
      return true
    }
    let graph = FakeGraph()
    let client = GraphClient(http: graph, accessToken: "t", link: MemoryOutlookLinkStore(), nowMs: { 0 })
    await #expect(throws: MailAPIError.status(200, op: "list")) {
      try await client.list(senders: ["dib.ae"], since: 0, pageToken: "https://evil.example/v1.0/me/messages?$skiptoken=1")
    }
    #expect(graph.requests.isEmpty)
  }

  /// Rule: the addresses listed for some domains are the known addresses, in their order,
  /// that are safe in a query (a plain local part and domain) and sit at or under one of
  /// the domains, each once whatever its case. A domain with none is unlisted.
  @Test("the known addresses for some domains, and the domains with none")
  func addresses() throws {
    let address = Gen<String>.element(of: [
      "a@dib.ae", "A@dib.ae", "a@alerts.dib.ae", "b@notdib.ae", "x@ib.ae", "alerts@newbank.example", "x'@dib.ae", "x y@dib.ae",
      "@dib.ae", "x@dib.ae'", "OnlineBanking@emiratesnbd.com", "onlinebanking@EmiratesNBD.com",
    ])
    let domains = Gen<String>.element(of: ["dib.ae", "adib.ae", "emiratesnbd.com", "newbank.example", "ib.ae", "bank.example"]).array(max: 3)
    try forAll(zip(address.array(max: 6), domains), count: 300) { (known, ds) in
      var seen = Set<String>()
      let want = known.filter { a in
        Self.querySafe(a) && Self.member(a, ds) && seen.insert(a.lowercased()).inserted
      }
      let got = OutlookSenders.addresses(for: ds, known: known)
      try holds(got == want, "addresses \(got), want \(want)")
      try holds(OutlookSenders.unlisted(ds, known: known) == ds.filter { d in !known.contains { Self.querySafe($0) && Self.member($0, [d]) } }, "unlisted")
      return true
    }
    #expect(OutlookSenders.known.allSatisfy(OutlookSenders.isQuerySafe))
    #expect(OutlookSenders.unlisted(["dib.ae", "adib.ae", "emiratesnbd.com", "newbank.example"]) == ["newbank.example"])
  }

  static func querySafe(_ a: String) -> Bool {
    let parts = a.split(separator: "@", omittingEmptySubsequences: false)
    guard parts.count == 2, (1...64).contains(parts[0].count), a.utf8.count <= 120 else { return false }
    let local = parts[0].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._+-".contains($0)) }
    return local && BankDomains.isQuerySafe(parts[1].lowercased())
  }

  // MARK: - Reading Graph's errors

  /// Rule: a mailbox Graph says has no REST mailbox is noMailbox, whatever the status; a
  /// 429 or 503 with a whole, non-negative Retry-After is throttled for that long; Graph's
  /// item-not-found is a 404; anything else keeps its status.
  @Test("Graph's errors map to the engine's errors")
  func graphErrors() throws {
    let gen = zip(
      Gen<Int>.oneOf([.element(of: [400, 401, 403, 404, 429, 500, 503, 504]), .int(400...599)]),
      Gen<String?>.element(of: [nil, GraphClient.noMailboxCode, "ErrorItemNotFound", "ErrorAccessDenied", "SyntheticFailure"]),
      Gen<String?>.element(of: [nil, "12", " 7 ", "0", "-1", "abc", "1.5"]))
    try forAll(gen, count: 400) { (status, code, retry) in
      let body = code.map { "{\"error\":{\"code\":\"\($0)\",\"message\":\"m\"}}" } ?? ""
      let res = HTTPResponse(status: status, body: Data(body.utf8), headers: retry.map { [("Retry-After", $0)] } ?? [])
      let ra = retry.flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 >= 0 ? $0 : nil }
      let want: MailAPIError =
        code == GraphClient.noMailboxCode
        ? .noMailbox
        : (status == 429 || status == 503) && ra != nil
          ? .throttled(retryAfterSec: ra!, op: "x") : code == "ErrorItemNotFound" ? .status(404, op: "x") : .status(status, op: "x")
      try holds(GraphClient.failure(res, op: "x") == want, "\(status) \(code ?? "-") \(retry ?? "-") → \(GraphClient.failure(res, op: "x"))")
      return true
    }
    #expect(MailAPIError.throttled(retryAfterSec: 1, op: "x").status == 429)
  }

  // MARK: - Sign-in

  static let config = OutlookRig.config

  /// Rule: the sign-in page is Microsoft's consumer endpoint with the app's client, the
  /// redirect back to the app, a code answer, the Outlook mail scope and consent asked,
  /// the server's nonce, a fresh 43-character state and a PKCE S256 challenge of the
  /// verifier the app keeps. Two sign-ins never share a state or verifier.
  @Test("the sign-in request has its fixed shape, the nonce and a fresh state and verifier")
  func authorize() throws {
    let client = MicrosoftOAuthClient(config: Self.config, http: FakeGraph())
    let random = SystemRandom()
    var states = Set<String>()
    var verifiers = Set<String>()
    try forAll(Gen<String>.string("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_", max: 43), count: 60) { nonce in
      let auth = try client.begin(nonce: nonce, random: random)
      try holds(auth.url.absoluteString.hasPrefix("https://login.microsoftonline.com/consumers/oauth2/v2.0/authorize?"), "\(auth.url)")
      let q = Dictionary(
        (URLComponents(url: auth.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
        uniquingKeysWith: { a, _ in a })
      let want = [
        "client_id": Self.config.clientID, "response_type": "code", "redirect_uri": "msauth.app.hasala.ios://auth", "response_mode": "query",
        "scope": "openid email profile offline_access https://graph.microsoft.com/Mail.Read", "code_challenge_method": "S256",
        "prompt": "consent", "nonce": nonce, "state": auth.state, "code_challenge": PKCE.challenge(verifier: auth.codeVerifier),
      ]
      try holds(q == want, "query \(q)")
      try holds(auth.nonce == nonce && auth.state.count == 43, "state \(auth.state)")
      try holds(states.insert(auth.state).inserted && verifiers.insert(auth.codeVerifier).inserted, "a state or verifier came again")
      return true
    }
    let unset = MicrosoftOAuthClient(config: MicrosoftOAuthConfig(clientID: "unset", redirectScheme: "msauth.app.hasala.ios"), http: FakeGraph())
    #expect(!unset.isConfigured)
    #expect(throws: MailOAuthError.notConfigured) { try unset.begin(nonce: "n", random: CountingRandom()) }
  }

  /// Rule: a callback is only read from the app's own scheme; its state must be the one
  /// the sign-in made, before anything else is believed; then an access_denied error is a
  /// cancel and any other error a denial; otherwise the code is the answer, and a
  /// callback with none is malformed.
  @Test("the callback is checked: scheme, then state, then error, then code")
  func callback() throws {
    let client = MicrosoftOAuthClient(config: Self.config, http: FakeGraph())
    let auth = try client.begin(nonce: "n", random: CountingRandom())
    let gen = zip(
      Gen<String>.element(of: ["msauth.app.hasala.ios", "com.example.other"]),
      Gen<String?>.element(of: [auth.state, auth.state, "forged", nil]),
      zip(Gen<String?>.element(of: [nil, nil, "access_denied", "server_error"]), Gen<String?>.element(of: ["c0de", nil, ""])))
    try forAll(gen, count: 200) { (scheme, state, rest) in
      let (error, code) = rest
      var items: [URLQueryItem] = []
      if let code { items.append(URLQueryItem(name: "code", value: code)) }
      if let state { items.append(URLQueryItem(name: "state", value: state)) }
      if let error { items.append(URLQueryItem(name: "error", value: error)) }
      var comps = URLComponents(string: "\(scheme)://auth")!
      comps.queryItems = items
      let want: Result<String, MailOAuthError> =
        scheme != Self.config.redirectScheme
        ? .failure(.malformedCallback)
        : state != auth.state
          ? .failure(.stateMismatch)
          : error == "access_denied"
            ? .failure(.cancelled)
            : error != nil ? .failure(.denied(error!)) : (code ?? "").isEmpty ? .failure(.malformedCallback) : .success(code!)
      let got: Result<String, MailOAuthError>
      do throws(MailOAuthError) { got = .success(try client.code(fromCallback: comps.url!, for: auth)) } catch { got = .failure(error) }
      try holds(got == want, "\(comps.url!) → \(got), want \(want)")
      return true
    }
  }

  /// Rule: the grant reads Mail.Read whether or not the Graph resource is written, in
  /// any case, and nothing else (Mail.ReadBasic is not it).
  @Test("Mail.Read is read from a granted scope with or without its resource")
  func mailRead() throws {
    let token = Gen<String>.element(of: ["openid", "email", "Mail.Read", "mail.read", "https://graph.microsoft.com/Mail.Read", "Mail.ReadBasic", "Mail.ReadWrite", "profile"])
    try forAll(token.array(max: 5).optional(), count: 300) { tokens in
      let scope = tokens?.joined(separator: " ")
      let want = tokens?.contains { ["mail.read", "https://graph.microsoft.com/mail.read"].contains($0.lowercased()) } ?? false
      try holds(MicrosoftOAuthConfig.grantsMailRead(scope) == want, "\(scope ?? "nil")")
      return true
    }
  }

  /// Rule: only a personal Microsoft account's token (the consumers tenant) names an
  /// identity, its email and nonce as signed; anything else, or no token, names none.
  @Test("an identity is read only from a consumer account's token")
  func identity() throws {
    let client = MicrosoftOAuthClient(config: Self.config, http: FakeGraph())
    let consumers = MicrosoftOAuthConfig.consumersTenantID
    let gen = zip(
      Gen<String>.element(of: [consumers, "11111111-1111-4111-8111-111111111111"]),
      Gen<String?>.element(of: [nil, "someone@outlook.example", "a@b.example"]), Gen<String>.element(of: ["n1", "nonce-2", ""]))
    try forAll(gen, count: 100) { (tid, email, nonce) in
      let got = client.identity(idToken: FakeGraph.idToken(email: email, tid: tid, nonce: nonce))
      try holds(got == (tid == consumers ? MailIdentity(email: email, nonce: nonce) : nil), "\(tid) \(email ?? "nil") → \(String(describing: got))")
      return true
    }
    #expect(client.identity(idToken: "not-a-jwt") == nil)
  }

  // MARK: - The sender gate on a row

  /// Rule: a row's sender is unverified exactly when it carries a mail verdict that is
  /// not a pass from a trusted sender; a row with no verdict (a text, a manual entry) is
  /// not unverified.
  @Test("a row is sender-unverified exactly when its verdict is not a trusted pass")
  func senderUnverified() {
    let reasons: [AuthResults.Reason] = [
      .pass, .noAR, .multipleAR, .notTopmost, .fail, .parseError, .noEOP, .notInbox, .unknownSender, .noDMARCReject,
    ]
    let verdicts: [String?] = [nil] + reasons.map(\.rawValue) + ["no_such_reason"]
    for ar in verdicts {
      for sender in [nil, "trusted", "untrusted"] as [String?] {
        let g = TxnGates(ar: ar, sender: sender)
        #expect(g.senderUnverified == (ar != nil && !(ar == "pass" && sender == "trusted")), "\(ar ?? "nil") \(sender ?? "nil")")
      }
    }
  }
}
