import Foundation
import Testing

@testable import CoreBrokers

// Everything here is invented: the token, the query id, the reference code and the report.

private let token = "000000000000000000000000"
private let queryID = "1234567"
private let reference = "9876543210"

private enum Step: Sendable {
  case answer(Int, String)
  case fail(FlexTransportError)

  static func ok(_ body: String) -> Step { .answer(200, body) }
}

// Answers the calls in order, then `last` for every call after them.
private final class FakeTransport: FlexTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var steps: [Step]
  private let last: Step?
  private var seen: [FlexRequest] = []

  init(_ steps: [Step], then last: Step? = nil) {
    self.steps = steps
    self.last = last
  }

  var requests: [FlexRequest] { lock.withLock { seen } }

  func send(_ request: FlexRequest) async throws(FlexTransportError) -> FlexHTTPResponse {
    let step: Step? = lock.withLock {
      seen.append(request)
      return steps.isEmpty ? last : steps.removeFirst()
    }
    switch step {
    case .answer(let status, let body): return FlexHTTPResponse(status: status, body: Data(body.utf8))
    case .fail(let error): throw error
    case nil: throw .failed
    }
  }
}

// Answers with the responses given, in order: for bodies that are not text.
private final class DataTransport: FlexTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var answers: [FlexHTTPResponse]

  init(_ answers: [FlexHTTPResponse]) { self.answers = answers }

  func send(_ request: FlexRequest) async throws(FlexTransportError) -> FlexHTTPResponse {
    let next: FlexHTTPResponse? = lock.withLock { answers.isEmpty ? nil : answers.removeFirst() }
    guard let next else { throw .failed }
    return next
  }
}

private final class Clock: @unchecked Sendable {
  private let lock = NSLock()
  private var waits: [Duration] = []

  var slept: [Duration] { lock.withLock { waits } }
  func sleep(_ d: Duration) { lock.withLock { waits.append(d) } }
}

private func client(_ transport: FakeTransport, _ clock: Clock = Clock()) -> FlexClient {
  FlexClient(transport: transport, sleep: { clock.sleep($0) })
}

private func failure(_ client: FlexClient, token t: String = token, queryID q: String = queryID) async -> FlexError? {
  do {
    _ = try await client.fetch(token: t, queryID: q)
    return nil
  } catch {
    return error
  }
}

// SendRequest's answer. The <url> names another host, as a hostile answer might: it is ignored.
private func accepted(_ code: String = reference) -> String {
  """
  <?xml version="1.0" encoding="UTF-8"?>
  <FlexStatementResponse timestamp="09 October, 2026 03:45 AM EDT">
  <Status>Success</Status>
  <ReferenceCode>\(code)</ReferenceCode>
  <url>https://elsewhere.invalid/AccountManagement/FlexWebService/GetStatement</url>
  </FlexStatementResponse>
  """
}

private func refused(_ code: Int, status: String = "Fail") -> String {
  """
  <?xml version="1.0" encoding="UTF-8"?>
  <FlexStatementResponse timestamp="09 October, 2026 03:45 AM EDT">
  <Status>\(status)</Status>
  <ErrorCode>\(code)</ErrorCode>
  <ErrorMessage>An invented message naming token \(token) and query \(queryID).</ErrorMessage>
  </FlexStatementResponse>
  """
}

private let report = """
  <?xml version="1.0" encoding="UTF-8"?>
  <FlexQueryResponse queryName="Hasala" type="AF">
  <FlexStatements count="1">
  <FlexStatement accountId="U0000000" fromDate="20261009" toDate="20261009" period="LastBusinessDay" whenGenerated="20261010;034512">
  <OpenPositions>
  <OpenPosition accountId="U0000000" currency="USD" assetCategory="STK" symbol="NVDA" description="NVIDIA CORP" conid="700001" reportDate="20261009" position="45" markPrice="168" positionValue="7560" costBasisMoney="5445" levelOfDetail="SUMMARY" />
  </OpenPositions>
  </FlexStatement>
  </FlexStatements>
  </FlexQueryResponse>
  """

private func reply(_ inner: String) -> String { "<FlexStatementResponse timestamp=\"x\">\(inner)</FlexStatementResponse>" }

@Suite("FlexClient")
struct FlexClientTests {
  @Test("asks for the report, waits three seconds, collects it and returns it as IBKR sent it")
  func fetches() async throws {
    let transport = FakeTransport([.ok(accepted()), .ok(report)])
    let clock = Clock()
    let data = try await client(transport, clock).fetch(token: token, queryID: queryID)
    #expect(data == Data(report.utf8))
    #expect(
      transport.requests == [
        FlexRequest(endpoint: .sendRequest, token: token, query: queryID),
        FlexRequest(endpoint: .getStatement, token: token, query: reference),
      ])
    #expect(clock.slept == [.seconds(3)])
    #expect(try FlexStatementParser.parse(data).positions.map(\.symbol) == ["NVDA"])
  }

  @Test("success after two answers that the report is still being built")
  func succeedsAfterTwoNotReady() async throws {
    // IBKR has sent 1019 with the status Warn as well as Fail.
    let transport = FakeTransport([.ok(accepted()), .ok(refused(1019)), .ok(refused(1019, status: "Warn")), .ok(report)])
    let clock = Clock()
    let data = try await client(transport, clock).fetch(token: token, queryID: queryID)
    #expect(data == Data(report.utf8))
    #expect(transport.requests.map(\.endpoint) == [.sendRequest, .getStatement, .getStatement, .getStatement])
    #expect(transport.requests.first?.query == queryID)
    #expect(transport.requests.dropFirst().allSatisfy { $0.query == reference })
    #expect(transport.requests.allSatisfy { $0.token == token })
    #expect(clock.slept == [.seconds(3), .seconds(3), .seconds(3)])
  }

  @Test(
    "each stop code is its own error and ends the fetch at once",
    arguments: [
      (1012, FlexError.tokenExpired), (1015, .tokenInvalid), (1020, .tokenInvalid), (1014, .queryInvalid),
      (1013, .ipRestricted), (1003, .refused), (1010, .refused), (1011, .refused), (1016, .refused), (1017, .refused),
      (1025, .refused), (1002, .server(1002)), (1099, .server(1099)), (7, .server(7)),
    ])
  func stopCodes(code: Int, want: FlexError) async {
    // When asking for the report.
    let asking = FakeTransport([.ok(refused(code))], then: .ok(accepted()))
    let askingClock = Clock()
    #expect(await failure(client(asking, askingClock)) == want)
    #expect(asking.requests.map(\.endpoint) == [.sendRequest])
    #expect(askingClock.slept.isEmpty)
    // When collecting it.
    let collecting = FakeTransport([.ok(accepted()), .ok(refused(code))], then: .ok(report))
    let collectingClock = Clock()
    #expect(await failure(client(collecting, collectingClock)) == want)
    #expect(collecting.requests.map(\.endpoint) == [.sendRequest, .getStatement])
    #expect(collectingClock.slept == [.seconds(3)])
    // Whatever the status says, the code decides.
    let warned = FakeTransport([.ok(refused(code, status: "Warn"))])
    #expect(await failure(client(warned)) == want)
  }

  @Test(
    "a code that means later: not ready when asking, asked again when collecting",
    arguments: [1019, 1001, 1004, 1005, 1006, 1007, 1008, 1009, 1021])
  func laterCodes(code: Int) async throws {
    // SendRequest is not repeated: each one would start another report.
    let asking = FakeTransport([.ok(refused(code))], then: .ok(accepted()))
    #expect(await failure(client(asking)) == .notReady)
    #expect(asking.requests.map(\.endpoint) == [.sendRequest])

    let collecting = FakeTransport([.ok(accepted()), .ok(refused(code)), .ok(report)])
    let clock = Clock()
    let data = try await client(collecting, clock).fetch(token: token, queryID: queryID)
    #expect(data == Data(report.utf8))
    #expect(collecting.requests.map(\.endpoint) == [.sendRequest, .getStatement, .getStatement])
    #expect(clock.slept == [.seconds(3), .seconds(3)])
  }

  @Test("the rate limit ends the fetch, whichever call meets it and however IBKR says it")
  func rateLimit() async {
    let asking = FakeTransport([.ok(refused(1018))], then: .ok(accepted()))
    #expect(await failure(client(asking)) == .rateLimited)
    #expect(asking.requests.count == 1)

    // No more asking once the limit is met: each ask counts against it.
    let collecting = FakeTransport([.ok(accepted()), .ok(refused(1019)), .ok(refused(1018))], then: .ok(report))
    #expect(await failure(client(collecting)) == .rateLimited)
    #expect(collecting.requests.count == 3)

    let busy = FakeTransport([.answer(429, "")], then: .ok(accepted()))
    #expect(await failure(client(busy)) == .rateLimited)
    #expect(busy.requests.count == 1)

    let busyLater = FakeTransport([.ok(accepted()), .answer(429, report)], then: .ok(report))
    #expect(await failure(client(busyLater)) == .rateLimited)
    #expect(busyLater.requests.count == 2)
  }

  @Test("a redirect is refused: the 3xx answer ends the fetch and nothing follows it", arguments: [301, 302, 303, 307, 308])
  func redirect(status: Int) async {
    // The transport does not follow a redirect. It hands back the 3xx answer, body and all.
    let asking = FakeTransport([.answer(status, accepted())], then: .ok(accepted()))
    let clock = Clock()
    #expect(await failure(client(asking, clock)) == .server(status))
    #expect(asking.requests.map(\.endpoint) == [.sendRequest])
    #expect(clock.slept.isEmpty)

    let collecting = FakeTransport([.ok(accepted()), .answer(status, report)], then: .ok(report))
    #expect(await failure(client(collecting)) == .server(status))
    #expect(collecting.requests.map(\.endpoint) == [.sendRequest, .getStatement])
  }

  @Test("the poll limit: eight asks three seconds apart, then not ready")
  func pollLimit() async {
    let transport = FakeTransport([.ok(accepted())], then: .ok(refused(1019)))
    let clock = Clock()
    #expect(await failure(client(transport, clock)) == .notReady)
    #expect(transport.requests.map(\.endpoint) == [.sendRequest] + Array(repeating: .getStatement, count: 8))
    #expect(clock.slept == Array(repeating: Duration.seconds(3), count: 8))
    #expect(FlexClient.pollLimit == 8)
    #expect(FlexClient.pollGap == .seconds(3))

    // A report that is ready on the eighth ask is still taken.
    let late = FakeTransport([.ok(accepted())] + Array(repeating: .ok(refused(1019)), count: 7) + [.ok(report)])
    #expect(await failure(client(late)) == nil)
    #expect(late.requests.count == 9)

    // One fetch stays inside IBKR's ten requests a minute.
    #expect(1 + FlexClient.pollLimit < 10)
  }

  @Test("no answer is a network error")
  func network() async {
    for error in [FlexTransportError.failed, .cancelled] {
      let asking = FakeTransport([.fail(error)], then: .ok(accepted()))
      #expect(await failure(client(asking)) == .network)
      #expect(asking.requests.count == 1)

      let collecting = FakeTransport([.ok(accepted()), .ok(refused(1019)), .fail(error)], then: .ok(report))
      #expect(await failure(client(collecting)) == .network)
      #expect(collecting.requests.count == 3)
    }
    // A wait that is cut short (the task was cancelled) ends the fetch before the next call.
    let transport = FakeTransport([.ok(accepted())], then: .ok(report))
    let cut = FlexClient(transport: transport, sleep: { _ in throw CancellationError() })
    #expect(await failure(cut) == .network)
    #expect(transport.requests.map(\.endpoint) == [.sendRequest])
  }

  @Test("an HTTP status that is not a success is a server error, whatever the body", arguments: [400, 401, 403, 404, 500, 502, 503])
  func httpStatus(status: Int) async {
    let asking = FakeTransport([.answer(status, accepted())], then: .ok(accepted()))
    #expect(await failure(client(asking)) == .server(status))
    #expect(asking.requests.count == 1)

    let collecting = FakeTransport([.ok(accepted()), .answer(status, report)], then: .ok(report))
    #expect(await failure(client(collecting)) == .server(status))
    #expect(collecting.requests.count == 2)
  }

  @Test(
    "an answer that is neither a Flex reply nor an XML report: IBKR did not answer when asking, malformed when collecting",
    arguments: [
      "", "   ", "not xml", "<html><body>Service unavailable</body></html>",
      // A Flex query set to CSV.
      "\"ClientAccountID\",\"Symbol\",\"Quantity\"\n\"U0000000\",\"NVDA\",\"45\"\n",
      reply(""), reply("<Status>Success</Status>"), reply("<Status>Fail</Status>"),
      reply("<Status>Fail</Status><ErrorMessage>No code.</ErrorMessage>"),
      reply("<Status>Fail</Status><ErrorCode>abc</ErrorCode>"), reply("<Status>Fail</Status><ErrorCode>-5</ErrorCode>"),
      reply("<Status>Fail</Status><ErrorCode>10190000</ErrorCode>"), reply("<Status>Fail</Status><ErrorCode> </ErrorCode>"),
      reply("<Status>Fail</Status><ReferenceCode>9876543210</ReferenceCode>"),
      reply("<Status>Success</Status><ReferenceCode> </ReferenceCode>"),
      reply("<Status>Success</Status><ReferenceCode>98 76</ReferenceCode>"),
      reply("<Status>Success</Status><ReferenceCode>9876&amp;t=other</ReferenceCode>"),
      reply("<Status>Success</Status><ReferenceCode>../../elsewhere</ReferenceCode>"),
      reply("<Status>Success</Status><ReferenceCode>\(String(repeating: "9", count: 65))</ReferenceCode>"),
      reply("<Nested><Status>Success</Status><ReferenceCode>9876543210</ReferenceCode></Nested>"),
      // Cut short.
      "<FlexStatementResponse timestamp=\"x\"><Status>Success</Status><ReferenceCode>9876543210</ReferenceCode>",
      "<Other><Status>Success</Status><ReferenceCode>9876543210</ReferenceCode></Other>",
      "<!DOCTYPE FlexStatementResponse [<!ENTITY r \"9876543210\">]>" + reply("<Status>Success</Status><ReferenceCode>&r;</ReferenceCode>"),
    ])
  func malformed(body: String) async {
    // SendRequest never answers with a report, so a page there (a maintenance page served as a
    // success, an empty body) is the service not answering properly: the query is not at fault.
    let asking = FakeTransport([.ok(body)], then: .ok(accepted()))
    #expect(await failure(client(asking)) == .server(200))
    #expect(asking.requests.count == 1)
    let accepted203 = FakeTransport([.answer(203, body)], then: .ok(accepted()))
    #expect(await failure(client(accepted203)) == .server(203))

    // At GetStatement it is a report in another format, or no report at all.
    let collecting = FakeTransport([.ok(accepted()), .ok(body)], then: .ok(report))
    #expect(await failure(client(collecting)) == .malformed)
    #expect(collecting.requests.count == 2)
  }

  @Test("an answer larger than any, or with a tag longer than any, is not read: no answer when asking, malformed when collecting")
  func oversized() async {
    let huge = Data(count: FlexLimits.maxBodyBytes + 1)
    let longTag = reply("<Status>Success</Status><ReferenceCode>\(reference)</ReferenceCode><Note x=\"\(String(repeating: "a", count: 16 << 10))\" />")
    #expect(FlexReply.read(huge) == .unreadable)
    #expect(FlexReply.read(Data(longTag.utf8)) == .unreadable)
    // A long text, comment or CDATA section is no tag, and the reply is read.
    let longText = reply("<Status>Success</Status><ReferenceCode>\(reference)</ReferenceCode><Note>\(String(repeating: "a", count: 20 << 10))</Note>")
    let longComment = reply("<!--\(String(repeating: "a", count: 20 << 10))--><Status>Success</Status><ReferenceCode>\(reference)</ReferenceCode>")
    #expect(FlexReply.read(Data(longText.utf8)) == .reference(reference))
    #expect(FlexReply.read(Data(longComment.utf8)) == .reference(reference))

    for body in [huge, Data(longTag.utf8)] {
      let asking = DataTransport([FlexHTTPResponse(status: 200, body: body)])
      #expect(await failure(FlexClient(transport: asking, sleep: { _ in })) == .server(200))
      let collecting = DataTransport([
        FlexHTTPResponse(status: 200, body: Data(accepted().utf8)), FlexHTTPResponse(status: 200, body: body),
      ])
      #expect(await failure(FlexClient(transport: collecting, sleep: { _ in })) == .malformed)
    }
  }

  @Test("each call takes only its own kind of answer")
  func wrongAnswer() async {
    // A report where the reference code should be: SendRequest never sends one.
    let asking = FakeTransport([.ok(report)], then: .ok(report))
    #expect(await failure(client(asking)) == .server(200))
    #expect(asking.requests.count == 1)
    // A reference code where the report should be.
    let collecting = FakeTransport([.ok(accepted()), .ok(accepted("5555"))], then: .ok(report))
    #expect(await failure(client(collecting)) == .malformed)
    #expect(collecting.requests.count == 2)
  }

  @Test("an empty token or query id fails before any call, and white space around a pasted one is dropped")
  func inputs() async throws {
    let unused = FakeTransport([], then: .ok(accepted()))
    #expect(await failure(client(unused), token: "") == .tokenInvalid)
    #expect(await failure(client(unused), token: " \n\t") == .tokenInvalid)
    #expect(await failure(client(unused), queryID: "") == .queryInvalid)
    #expect(await failure(client(unused), queryID: "  ") == .queryInvalid)
    #expect(await failure(client(unused), token: "", queryID: "") == .tokenInvalid)
    #expect(unused.requests.isEmpty)

    let pasted = FakeTransport([.ok(accepted()), .ok(report)])
    _ = try await client(pasted).fetch(token: " \(token)\n", queryID: "\t\(queryID) ")
    #expect(pasted.requests.map(\.token) == [token, token])
    #expect(pasted.requests.map(\.query) == [queryID, reference])
  }

  @Test("no error and no request says the token, the query id, the reference code, an address or IBKR's words")
  func nothingLeaks() async {
    var errors: [FlexError] = [
      .tokenExpired, .tokenInvalid, .queryInvalid, .ipRestricted, .notReady, .rateLimited, .refused, .server(1099), .network,
      .malformed,
    ]
    let scripts: [[Step]] = [
      [.ok(refused(1012))], [.ok(refused(1015))], [.ok(refused(1014))], [.ok(refused(1013))], [.ok(refused(1018))],
      [.ok(refused(1003))], [.ok(refused(1020))], [.ok(refused(1099))], [.ok(refused(1019))], [.fail(.failed)],
      [.ok("not xml")], [.answer(302, "")],
      [.ok(accepted()), .ok(refused(1012))], [.ok(accepted()), .fail(.failed)], [.ok(accepted()), .ok("not xml")],
      [.ok(accepted()), .ok(refused(1019))] + Array(repeating: .ok(refused(1019)), count: 7),
    ]
    for script in scripts {
      let transport = FakeTransport(script)
      if let error = await failure(client(transport)) { errors.append(error) }
    }
    #expect(errors.count == 10 + scripts.count)

    var shown = ""
    for error in errors {
      shown += String(describing: error) + String(reflecting: error) + error.localizedDescription + "\(error as any Error)"
      dump(error, to: &shown)
    }
    let requests = [
      FlexRequest(endpoint: .sendRequest, token: token, query: queryID),
      FlexRequest(endpoint: .getStatement, token: token, query: reference),
    ]
    for request in requests {
      shown += String(describing: request) + String(reflecting: request) + "\(request) \([request]) \(Optional(request) as Any)"
      dump(request, to: &shown)
      shown += Mirror(reflecting: request).children.map { "\($0.label ?? "") \($0.value)" }.joined()
    }
    for secret in [token, queryID, reference, "interactivebrokers", "http", "invented", "elsewhere", "?t=", "U0000000"] {
      #expect(!shown.contains(secret))
    }
    #expect(String(describing: requests[0]) == "FlexRequest(SendRequest)")
    #expect(String(reflecting: requests[1]) == "FlexRequest(GetStatement)")
  }

  @Test("IBKR's codes, one by one")
  func codes() {
    #expect(FlexError(code: 1012) == .tokenExpired)
    // 1020 is a token IBKR cannot read: a query id pasted in its place, or one cut short.
    #expect(FlexError(code: 1015) == .tokenInvalid)
    #expect(FlexError(code: 1020) == .tokenInvalid)
    #expect(FlexError(code: 1014) == .queryInvalid)
    #expect(FlexError(code: 1013) == .ipRestricted)
    #expect(FlexError(code: 1018) == .rateLimited)
    for code in [1003, 1010, 1011, 1016, 1017, 1025] { #expect(FlexError(code: code) == .refused) }
    for code in [1001, 1004, 1005, 1006, 1007, 1008, 1009, 1019, 1021] { #expect(FlexError(code: code) == .notReady) }
    for code in [1002, 1022, 1023, 1024, 1026, 0, 999, 2000] { #expect(FlexError(code: code) == .server(code)) }
    // Every code from 0 to 2000 is one of these, and only the documented ones are not a server error.
    let named: Set<Int> = [1001, 1003, 1004, 1005, 1006, 1007, 1008, 1009, 1010, 1011, 1012, 1013, 1014, 1015, 1016, 1017, 1018, 1019, 1020, 1021, 1025]
    for code in 0...2000 { #expect((FlexError(code: code) != .server(code)) == named.contains(code)) }
  }

  @Test("a reply is known by its first element, its status and its code, whatever the case and the spacing")
  func replies() {
    func read(_ text: String) -> FlexReply { FlexReply.read(Data(text.utf8)) }
    #expect(read(accepted()) == .reference(reference))
    #expect(read(reply("<Status> SUCCESS </Status><ReferenceCode>\n 42 \n</ReferenceCode><Url>https://elsewhere.invalid/</Url>")) == .reference("42"))
    #expect(read(reply("<status>success</status><referencecode>Ab-1_2</referencecode>")) == .reference("Ab-1_2"))
    #expect(read(refused(1019)) == .error(1019))
    #expect(read(refused(1019, status: "Warn")) == .error(1019))
    #expect(read(reply("<ErrorCode> 1012 </ErrorCode>")) == .error(1012))
    // Success needs a reference code; without one the code speaks.
    #expect(read(reply("<Status>Success</Status><ErrorCode>1001</ErrorCode>")) == .error(1001))
    // A report is known by its first element alone. Reading the rest is the parser's work.
    #expect(read(report) == .report)
    #expect(read("<FlexQueryResponse queryName=\"Hasala\"><FlexStatements count=\"1\"><FlexStat") == .report)
    #expect(read("") == .unreadable)
    #expect(read("<flexqueryresponse />") == .unreadable)
    #expect(read(reply(String(repeating: "<Status>Success</Status>", count: 3) + "<ReferenceCode>1</ReferenceCode>")) == .unreadable)
    #expect(FlexReply.isReference("9876543210"))
    #expect(!FlexReply.isReference(""))
    #expect(!FlexReply.isReference("98 76"))
    #expect(!FlexReply.isReference("9876&t=1"))
    #expect(!FlexReply.isReference("٩٨٧٦"))
  }
}
