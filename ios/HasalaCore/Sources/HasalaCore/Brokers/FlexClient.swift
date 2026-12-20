import Foundation

// Fetches a report from the Interactive Brokers Flex Web Service, straight from the phone.
//
// Two calls: SendRequest asks IBKR to build the report for a saved Flex query and answers with a
// reference code; GetStatement returns the report once it is ready. The service is read-only by
// construction: a token can fetch reports and nothing else.
//
// IBKR allows a token one request a second and ten a minute. One fetch makes one SendRequest and
// at most eight GetStatement calls, three seconds apart, so a single fetch stays inside both
// limits. Two fetches for the same token in one minute may not.
//
// The token is a secret and travels only as a query parameter, so the address of a request is a
// secret too. Nothing here logs, and no error carries an address, a token or any text IBKR sent.

/// Why a fetch failed.
public enum FlexError: Error, Sendable, Equatable {
  /// The token has passed its expiry date (IBKR code 1012). The user makes a new one.
  case tokenExpired
  /// IBKR does not know the token (1015), or cannot read it (1020: a token of the wrong shape, such
  /// as a query id pasted in its place, or one cut short), or none was given.
  case tokenInvalid
  /// IBKR does not know the query id (1014), or none was given.
  case queryInvalid
  /// The token is tied to another IP address (1013).
  case ipRestricted
  /// IBKR is still building the report, or cannot build it just now. Try again later.
  case notReady
  /// Too many requests for this token (1018, or HTTP 429). Try again in a minute or more.
  case rateLimited
  /// IBKR refused the values it was given, for a reason it documents: the statement is not
  /// available (1003), a legacy query (1010), an inactive service (1011), an invalid account
  /// (1016) or reference code (1017), or 1025. Asking again will not change it: the user checks
  /// the query id and copies the token again.
  case refused
  /// IBKR refused with a code not known here, or answered with an HTTP status that is not a
  /// success, which is always below 1000; a redirect is never followed, so it arrives here as its
  /// 3xx status. Also an answer to SendRequest that is not a Flex reply (a maintenance page served
  /// as a success, or an empty one), with its success status: IBKR did not answer properly.
  case server(Int)
  /// No answer: offline, timed out, a failed TLS handshake, the fetch was cancelled, or the answer
  /// was larger than the transport reads.
  case network
  /// A report that is not an XML Flex report: a Flex query set to CSV or text ends here.
  case malformed

  /// IBKR's error codes, as documented for both endpoints.
  init(code: Int) {
    switch code {
    case 1012: self = .tokenExpired
    case 1015, 1020: self = .tokenInvalid
    case 1014: self = .queryInvalid
    case 1013: self = .ipRestricted
    case 1018: self = .rateLimited
    case 1003, 1010, 1011, 1016, 1017, 1025: self = .refused
    case 1001, 1004...1009, 1019, 1021: self = .notReady
    default: self = .server(code)
    }
  }
}

/// One call to the Flex Web Service. It holds the token, so it never describes itself.
public struct FlexRequest: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public enum Endpoint: String, Sendable, Equatable {
    case sendRequest = "SendRequest"
    case getStatement = "GetStatement"
  }

  public var endpoint: Endpoint
  public var token: String
  /// The Flex query id for `sendRequest`; the reference code for `getStatement`.
  public var query: String

  public init(endpoint: Endpoint, token: String, query: String) {
    self.endpoint = endpoint
    self.token = token
    self.query = query
  }

  public var description: String { "FlexRequest(\(endpoint.rawValue))" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: ["endpoint": endpoint.rawValue]) }
}

public struct FlexHTTPResponse: Sendable, Equatable {
  public var status: Int
  public var body: Data

  public init(status: Int, body: Data = Data()) {
    self.status = status
    self.body = body
  }
}

/// A request that got no HTTP answer. It says nothing about the request.
public enum FlexTransportError: Error, Sendable, Equatable {
  case cancelled
  case failed
}

/// Carries a request to IBKR. A transport sends it to IBKR's own host and nowhere else, and does
/// not follow a redirect: it hands back the 3xx answer instead.
public protocol FlexTransport: Sendable {
  func send(_ request: FlexRequest) async throws(FlexTransportError) -> FlexHTTPResponse
}

public struct FlexClient: Sendable {
  /// How many times one fetch asks for the report, and how long it waits before each ask.
  public static let pollLimit = 8
  public static let pollGap: Duration = .seconds(3)

  let transport: any FlexTransport
  let sleep: @Sendable (Duration) async throws -> Void

  public init(
    transport: any FlexTransport = URLSessionFlexTransport(),
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.transport = transport
    self.sleep = sleep
  }

  /// The report for a saved Flex query, as IBKR returns it. The bytes name the account and, when
  /// the query includes account information, its holder: parse them with FlexStatementParser and
  /// let them go. Do not store or log them.
  ///
  /// White space around a pasted token or query id is dropped. An empty one fails before any call.
  public func fetch(token: String, queryID: String) async throws(FlexError) -> Data {
    let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    let queryID = queryID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !token.isEmpty else { throw .tokenInvalid }
    guard !queryID.isEmpty else { throw .queryInvalid }

    let asked = try await call(.sendRequest, token: token, query: queryID)
    let reference: String
    switch FlexReply.read(asked.body) {
    case .reference(let code): reference = code
    case .error(let code): throw FlexError(code: code)
    // SendRequest never answers with the report, so anything but a Flex reply here (an HTML page
    // served as a success, an empty body) is IBKR's service not answering properly. Nothing the
    // user could change in the query would help.
    case .report, .unreadable: throw .server(asked.status)
    }

    for _ in 0..<Self.pollLimit {
      do { try await sleep(Self.pollGap) } catch { throw .network }
      let body = try await call(.getStatement, token: token, query: reference).body
      switch FlexReply.read(body) {
      case .report: return body
      case .error(let code):
        // Still building: ask again. Anything else, the rate limit included, ends this fetch.
        let failure = FlexError(code: code)
        if failure != .notReady { throw failure }
      // A query set to CSV or text answers here with its report in that format.
      case .reference, .unreadable: throw .malformed
      }
    }
    throw .notReady
  }

  // A successful answer; any other status ends the fetch.
  private func call(_ endpoint: FlexRequest.Endpoint, token: String, query: String) async throws(FlexError) -> FlexHTTPResponse {
    let response: FlexHTTPResponse
    do {
      response = try await transport.send(FlexRequest(endpoint: endpoint, token: token, query: query))
    } catch {
      throw .network
    }
    switch response.status {
    case 200..<300: return response
    case 429: throw .rateLimited
    default: throw .server(response.status)
    }
  }
}

// What an answer from either endpoint is.
//
//   <FlexStatementResponse timestamp="…">
//     <Status>Success</Status> <ReferenceCode>…</ReferenceCode> <url>…</url>
//   or
//     <Status>Fail</Status> <ErrorCode>…</ErrorCode> <ErrorMessage>…</ErrorMessage>
//
// GetStatement answers with the report itself (<FlexQueryResponse>) once it is ready. The <url>
// is ignored, as IBKR's documentation says to: the next call goes to the same fixed address, never
// to one an answer names. An error is known by its code, whatever the Status says (IBKR has sent
// "Warn" as well as "Fail" for a report still being built). The message is not kept.
enum FlexReply: Equatable {
  case report
  case reference(String)
  case error(Int)
  case unreadable

  static func read(_ data: Data) -> FlexReply {
    // A body larger than any answer, or a tag longer than any of a report's, is not one, and is
    // refused before XMLParser spends its time on it.
    guard FlexLimits.fits(data) else { return .unreadable }
    let reader = Reader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.delegate = reader
    let finished = parser.parse()
    parser.delegate = nil
    if reader.root == "FlexQueryResponse" { return .report }
    guard finished, reader.root == "FlexStatementResponse" else { return .unreadable }
    let status = reader.text("status")
    if status == "success", let reference = reader.text("referencecode", lowered: false), isReference(reference) {
      return .reference(reference)
    }
    if let code = reader.text("errorcode"), code.utf8.count <= 6, let number = Int(code), number >= 0 { return .error(number) }
    return .unreadable
  }

  // A reference code is a number. Letters, hyphens and underscores are let through; anything that
  // could change the shape of an address is not.
  static func isReference(_ s: String) -> Bool {
    let u = Array(s.utf8)
    return (1...64).contains(u.count)
      && u.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) || $0 == 0x2d || $0 == 0x5f }
  }

  private final class Reader: NSObject, XMLParserDelegate {
    var root: String?
    private var depth = 0
    private var field: String?
    private var fields: [String: String] = [:]

    func text(_ name: String, lowered: Bool = true) -> String? {
      guard let raw = fields[name] else { return nil }
      let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty { return nil }
      return lowered ? Self.lower(text) : text
    }

    private var refused = false

    func parser(
      _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
      attributes: [String: String] = [:]
    ) {
      guard !refused else { return }
      depth += 1
      if depth == 1 {
        root = name
        // A report can be large, and only its first element matters here.
        if name != "FlexStatementResponse" { parser.abortParsing() }
      } else if depth == 2 {
        field = Self.lower(name)
      }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
      guard depth == 2, let field, (fields[field]?.utf8.count ?? 0) + string.utf8.count <= 256 else { return }
      fields[field, default: ""] += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
      if depth == 2 { field = nil }
      depth -= 1
    }

    // Neither answer declares an entity. One that does is not from the Flex Web Service.
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
      refused = true
      root = nil
      parser.abortParsing()
    }

    static func lower(_ text: String) -> String {
      String(decoding: text.utf8.map { $0 >= 0x41 && $0 <= 0x5a ? $0 + 0x20 : $0 }, as: UTF8.self)
    }
  }
}
