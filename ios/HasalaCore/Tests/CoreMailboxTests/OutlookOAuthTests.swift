import CoreJSON
import CoreMailbox
import CorePrimitives
import CoreTestSupport
import CoreTime
import Foundation
import Testing

@Suite struct OutlookOAuthTests {
  let graph = FakeGraph()
  var client: MicrosoftOAuthClient { MicrosoftOAuthClient(config: OutlookRig.config, http: graph) }

  @Test func theExchangeNeedsARefreshTokenAnIDTokenAndMailRead() async throws {
    let auth = try client.begin(nonce: "n", random: CountingRandom())
    _ = graph.consent(authorizeURL: auth.url)
    let grant = try await client.exchange(code: "fake-ms-code", auth: auth)
    #expect(grant.refreshToken == "fake-ms-refresh-0" && grant.idToken != nil)
    let form = Dictionary(graph.requests.last!.form, uniquingKeysWith: { a, _ in a })
    #expect(form["grant_type"] == "authorization_code" && form["code_verifier"] == auth.codeVerifier)
    #expect(form["redirect_uri"] == "msauth.app.hasala.ios://auth" && form["client_secret"] == nil)

    graph.omitMailScope = true
    await #expect(throws: MailOAuthError.missingGrant) { try await client.exchange(code: "c", auth: auth) }
    graph.omitMailScope = false
    graph.omitRefreshToken = true
    await #expect(throws: MailOAuthError.missingGrant) { try await client.exchange(code: "c", auth: auth) }
  }

  @Test func revokeSendsNothing() async throws {
    try await client.revoke(token: "fake-ms-refresh-0")
    #expect(graph.requests.isEmpty)
  }

  @Test func aRotatedRefreshTokenIsKept() async throws {
    let store = MemoryMailRefreshTokenStore(token: "fake-ms-refresh-0")
    let clock = ManualClock(OutlookRig.t0)
    let tokens = RefreshingMailTokenProvider(oauth: client, store: store, clock: clock)
    _ = try await tokens.accessToken(forceRefresh: false)
    #expect(try store.read() == "fake-ms-refresh-1")
    _ = try await tokens.accessToken(forceRefresh: true)
    #expect(try store.read() == "fake-ms-refresh-2")
  }

  @Test func invalidGrantOnRefreshDeletesTheToken() async throws {
    let store = MemoryMailRefreshTokenStore(token: "fake-ms-refresh-0")
    graph.invalidGrant = true
    let tokens = RefreshingMailTokenProvider(oauth: client, store: store, clock: ManualClock(OutlookRig.t0))
    await #expect(throws: MailAuthError.reconnectRequired) { try await tokens.accessToken(forceRefresh: false) }
    #expect(try store.read() == nil)
  }
}
