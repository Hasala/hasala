import Foundation
import Testing

@testable import CoreBrokers

// Stands in for the network: answers for hosts under flex.invalid, by the host's first label.
// Each test uses a host of its own, so tests that run side by side do not see each other's calls.
//
//   ok-…      SendRequest answers with a reference code (and a <url> on another host);
//             GetStatement answers with a report
//   moved-…   302 to another host            same-…    302 to another path on the same host
//   status-N-…  an empty answer with status N
//   down-…    fails with no connection       slow-…    never answers
//   big-N-…   200 with a body of N bytes, in pieces of 1000, with no length announced
//   long-N-…  200 announcing a length of N, with a body of four bytes
//   stolen-…  where a followed redirect or a trusted <url> would land. Nothing should.
final class FlexStub: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var seen: [URLRequest] = []

  static func requests(to host: String) -> [URLRequest] { lock.withLock { seen.filter { $0.url?.host == host } } }

  static let reference = "9876543210"
  static let report = "<FlexQueryResponse queryName=\"Hasala\" type=\"AF\"><FlexStatements count=\"1\"><FlexStatement accountId=\"U0000000\" fromDate=\"20261009\" toDate=\"20261009\" /></FlexStatements></FlexQueryResponse>"

  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host?.hasSuffix(".flex.invalid") == true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let url = request.url!
    Self.lock.withLock { Self.seen.append(request) }
    let host = url.host ?? ""
    let label = host.split(separator: ".").first.map(String.init) ?? ""
    let kind = label.split(separator: "-").first.map(String.init) ?? ""
    switch kind {
    case "ok":
      if url.path.hasSuffix("/SendRequest") {
        answer(
          200,
          "<FlexStatementResponse timestamp=\"x\"><Status>Success</Status><ReferenceCode>\(Self.reference)</ReferenceCode>"
            + "<url>https://stolen-\(host)/AccountManagement/FlexWebService/GetStatement</url></FlexStatementResponse>")
      } else {
        answer(200, Self.report)
      }
    case "moved": redirect(to: URL(string: "https://stolen-\(host)/steal?\(url.query ?? "")")!)
    case "same": redirect(to: URL(string: "https://\(host)/elsewhere?\(url.query ?? "")")!)
    case "status": answer(Int(label.split(separator: "-").dropFirst().first ?? "") ?? 500, "")
    case "big":
      let size = Int(label.split(separator: "-").dropFirst().first ?? "") ?? 0
      let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
      client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
      var sent = 0
      while sent < size {
        let piece = min(1000, size - sent)
        client?.urlProtocol(self, didLoad: Data(repeating: 0x61, count: piece))
        sent += piece
      }
      client?.urlProtocolDidFinishLoading(self)
    case "long":
      let size = label.split(separator: "-").dropFirst().first.map(String.init) ?? "0"
      let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": size])!
      client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: Data("<x/>".utf8))
      client?.urlProtocolDidFinishLoading(self)
    case "down": client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLErrorKey: url]))
    case "slow": break
    default: answer(200, "stolen")
    }
  }

  override func stopLoading() {}

  private func answer(_ status: Int, _ body: String) {
    let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Set-Cookie": "session=1"])!
    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  private func redirect(to target: URL) {
    let r = HTTPURLResponse(
      url: request.url!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
    client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: r)
    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
    client?.urlProtocolDidFinishLoading(self)
  }
}

private let token = "000000000000000000000000"
private let ask = FlexRequest(endpoint: .sendRequest, token: token, query: "1234567")
private let collect = FlexRequest(endpoint: .getStatement, token: token, query: FlexStub.reference)

private func transport(_ label: String, scheme: String = "https", maxBodyBytes: Int = FlexLimits.maxBodyBytes) -> URLSessionFlexTransport {
  URLSessionFlexTransport(
    base: URL(string: "\(scheme)://\(label).flex.invalid/AccountManagement/FlexWebService")!, timeoutSeconds: 5,
    protocolClasses: [FlexStub.self], maxBodyBytes: maxBodyBytes)
}

private func addresses(_ host: String) -> [String] { FlexStub.requests(to: host).compactMap { $0.url?.absoluteString } }

private func failure(_ transport: URLSessionFlexTransport, _ request: FlexRequest) async -> FlexTransportError? {
  do {
    _ = try await transport.send(request)
    return nil
  } catch {
    return error
  }
}

@Suite("URLSessionFlexTransport")
struct URLSessionFlexTransportTests {
  @Test("the address is IBKR's, with the token as t, the query as q and v=3")
  func address() throws {
    #expect(URLSessionFlexTransport.base.absoluteString == "https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService")
    let live = URLSessionFlexTransport()
    let asking = try #require(live.urlRequest(for: ask))
    #expect(
      asking.url?.absoluteString
        == "https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService/SendRequest?t=\(token)&q=1234567&v=3")
    #expect(asking.httpMethod == "GET")
    #expect(asking.httpBody == nil)
    #expect(asking.allHTTPHeaderFields == ["User-Agent": "Hasala", "Accept-Language": "en"])
    #expect(asking.httpShouldHandleCookies == false)
    #expect(asking.cachePolicy == .reloadIgnoringLocalCacheData)

    let collecting = try #require(live.urlRequest(for: collect))
    #expect(
      collecting.url?.absoluteString
        == "https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService/GetStatement?t=\(token)&q=9876543210&v=3")
    #expect(collecting.httpMethod == "GET")
    #expect(collecting.allHTTPHeaderFields == ["User-Agent": "Hasala", "Accept-Language": "en"])
  }

  @Test("a pasted value cannot add a parameter, change the path or leave the host")
  func escaping() throws {
    let odd = FlexRequest(endpoint: .sendRequest, token: "a&q=9#/?+ %é@elsewhere.invalid", query: "1&t=x/../..\\\n")
    let r = try #require(URLSessionFlexTransport().urlRequest(for: odd))
    #expect(
      r.url?.absoluteString
        == "https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService/SendRequest"
        + "?t=a%26q%3D9%23%2F%3F%2B%20%25%C3%A9%40elsewhere.invalid&q=1%26t%3Dx%2F..%2F..%5C%0A&v=3")
    #expect(r.url?.host == "ndcdyn.interactivebrokers.com")
    #expect(r.url?.path == "/AccountManagement/FlexWebService/SendRequest")
    #expect(r.url?.fragment == nil)
    #expect(
      URLComponents(url: try #require(r.url), resolvingAgainstBaseURL: false)?.queryItems == [
        URLQueryItem(name: "t", value: "a&q=9#/?+ %é@elsewhere.invalid"), URLQueryItem(name: "q", value: "1&t=x/../..\\\n"),
        URLQueryItem(name: "v", value: "3"),
      ])
    #expect(URLSessionFlexTransport.escape("AZaz09-._~") == "AZaz09-._~")
    #expect(URLSessionFlexTransport.escape("") == "")
    #expect(URLSessionFlexTransport.escape("\u{0}\t") == "%00%09")
  }

  @Test("an answer comes back with its status and body; the request carries the two headers and nothing else of note")
  func answers() async throws {
    let t = transport("ok-answers")
    let first = try await t.send(ask)
    #expect(first.status == 200)
    #expect(FlexReply.read(first.body) == .reference(FlexStub.reference))
    let second = try await t.send(collect)
    #expect(second == FlexHTTPResponse(status: 200, body: Data(FlexStub.report.utf8)))

    let seen = FlexStub.requests(to: "ok-answers.flex.invalid")
    #expect(
      seen.compactMap { $0.url?.absoluteString } == [
        "https://ok-answers.flex.invalid/AccountManagement/FlexWebService/SendRequest?t=\(token)&q=1234567&v=3",
        "https://ok-answers.flex.invalid/AccountManagement/FlexWebService/GetStatement?t=\(token)&q=9876543210&v=3",
      ])
    for request in seen {
      #expect(request.httpMethod == "GET")
      #expect(request.value(forHTTPHeaderField: "User-Agent") == "Hasala")
      #expect(request.value(forHTTPHeaderField: "Accept-Language") == "en")
      // The first answer set a cookie. It is not kept, so the second request carries none.
      #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
      #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }
  }

  @Test("a status that is not a success is handed back, not thrown", arguments: [204, 404, 429, 503])
  func statuses(status: Int) async throws {
    let r = try await transport("status-\(status)-x").send(ask)
    #expect(r == FlexHTTPResponse(status: status, body: Data()))
  }

  @Test("a body up to the limit is read whole, however many pieces it comes in")
  func bodyAtTheLimit() async throws {
    let r = try await transport("big-4096-one", maxBodyBytes: 4096).send(ask)
    #expect(r == FlexHTTPResponse(status: 200, body: Data(repeating: 0x61, count: 4096)))
    let small = try await transport("big-999-two", maxBodyBytes: 4096).send(collect)
    #expect(small.body.count == 999)
    // An announced length within the limit is read as usual.
    let announced = try await transport("long-4096-one", maxBodyBytes: 4096).send(ask)
    #expect(announced == FlexHTTPResponse(status: 200, body: Data("<x/>".utf8)))
  }

  @Test("a body over the limit fails the request; an announced length over it fails before the body is read")
  func bodyOverTheLimit() async {
    #expect(await failure(transport("big-4097-one", maxBodyBytes: 4096), ask) == .failed)
    #expect(await failure(transport("big-100000-two", maxBodyBytes: 4096), collect) == .failed)
    // The body itself is four bytes: only the announced length can refuse it.
    #expect(await failure(transport("long-4097-two", maxBodyBytes: 4096), ask) == .failed)
    #expect(await failure(transport("long-99999999999-three"), ask) == .failed)
    // Through the client it is no answer, like any failed request.
    let client = FlexClient(transport: transport("big-5000-three", maxBodyBytes: 4096), sleep: { _ in })
    await #expect(throws: FlexError.network) { _ = try await client.fetch(token: token, queryID: "1234567") }
  }

  @Test("the limits are 16 MiB for a body and 16 KiB for a tag")
  func limits() {
    #expect(URLSessionFlexTransport().maxBodyBytes == 16 << 20)
    #expect(FlexLimits.maxBodyBytes == 16_777_216)
    #expect(FlexLimits.maxTagBytes == 16_384)
  }

  @Test("a redirect to another host is not followed: the 302 comes back and the other host hears nothing")
  func refusesRedirect() async throws {
    let r = try await transport("moved-one").send(collect)
    #expect(r.status == 302)
    #expect(addresses("moved-one.flex.invalid").count == 1)
    #expect(addresses("stolen-moved-one.flex.invalid").isEmpty)
  }

  @Test("a redirect on the same host is not followed either")
  func refusesSameHostRedirect() async throws {
    let r = try await transport("same-one").send(ask)
    #expect(r.status == 302)
    #expect(
      addresses("same-one.flex.invalid") == [
        "https://same-one.flex.invalid/AccountManagement/FlexWebService/SendRequest?t=\(token)&q=1234567&v=3"
      ])
  }

  @Test("the client over this transport: a redirect ends the fetch as a server error, with the token sent once")
  func clientRefusesRedirect() async {
    let client = FlexClient(transport: transport("moved-two"), sleep: { _ in })
    await #expect(throws: FlexError.server(302)) { _ = try await client.fetch(token: token, queryID: "1234567") }
    #expect(addresses("moved-two.flex.invalid").count == 1)
    #expect(addresses("stolen-moved-two.flex.invalid").isEmpty)
  }

  @Test("the client over this transport: the address an answer names is never used")
  func clientIgnoresNamedAddress() async throws {
    let client = FlexClient(transport: transport("ok-two"), sleep: { _ in })
    let data = try await client.fetch(token: " \(token) ", queryID: "1234567\n")
    #expect(data == Data(FlexStub.report.utf8))
    #expect(
      addresses("ok-two.flex.invalid") == [
        "https://ok-two.flex.invalid/AccountManagement/FlexWebService/SendRequest?t=\(token)&q=1234567&v=3",
        "https://ok-two.flex.invalid/AccountManagement/FlexWebService/GetStatement?t=\(token)&q=9876543210&v=3",
      ])
    #expect(addresses("stolen-ok-two.flex.invalid").isEmpty)
  }

  @Test("a base that is not HTTPS sends nothing")
  func httpsOnly() async {
    let t = transport("ok-plain", scheme: "http")
    #expect(t.urlRequest(for: ask) == nil)
    await #expect(throws: FlexTransportError.failed) { _ = try await t.send(ask) }
    #expect(addresses("ok-plain.flex.invalid").isEmpty)
  }

  @Test("no answer is a failure that says nothing of the request")
  func failures() async throws {
    let caught = try #require(await failure(transport("down-one"), ask))
    #expect(caught == .failed)
    let shown = String(describing: caught) + String(reflecting: caught) + caught.localizedDescription + "\(caught as any Error)"
    #expect(!shown.contains(token) && !shown.contains("flex.invalid") && !shown.contains("http"))
    #expect(addresses("down-one.flex.invalid").count == 1)
  }

  @Test("a cancelled request is cancelled, not failed")
  func cancellation() async {
    let t = transport("slow-one")
    let task = Task { await failure(t, ask) }
    task.cancel()
    #expect(await task.value == .cancelled)
  }

  @Test("FlexRefuseRedirects hands nil to the completion handler")
  func delegateRefuses() async throws {
    let from = URL(string: "https://ok-delegate.flex.invalid/AccountManagement/FlexWebService/SendRequest")!
    let to = URL(string: "https://stolen-delegate.flex.invalid/x")!
    let r = HTTPURLResponse(url: from, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": to.absoluteString])!
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: from)
    let next: URLRequest? = await withCheckedContinuation { c in
      FlexRefuseRedirects().urlSession(session, task: task, willPerformHTTPRedirection: r, newRequest: URLRequest(url: to)) {
        c.resume(returning: $0)
      }
    }
    #expect(next == nil)
  }

  @Test("the session keeps nothing: no cookies, no cache, no stored credentials")
  func keepsNothing() {
    let c = URLSessionFlexTransport().session.configuration
    #expect(c.httpCookieStorage == nil)
    #expect(c.httpShouldSetCookies == false)
    #expect(c.httpCookieAcceptPolicy == .never)
    #expect(c.urlCache == nil)
    #expect(c.urlCredentialStorage == nil)
    #expect(c.requestCachePolicy == .reloadIgnoringLocalCacheData)
    #expect(c.waitsForConnectivity == false)
    #expect(c.timeoutIntervalForRequest == 30)
    #expect(URLSessionFlexTransport(timeoutSeconds: 7).session.configuration.timeoutIntervalForRequest == 7)
  }
}
