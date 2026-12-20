import Foundation

// The live transport: one HTTPS GET to the Flex Web Service.
//
//   GET https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService/SendRequest?t=<token>&q=<query id>&v=3
//   GET https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService/GetStatement?t=<token>&q=<reference code>&v=3
//
// IBKR documents the token only as the query parameter `t`, and requires a User-Agent header.
//
// The address is built here from a fixed base and nowhere else, so a request can only go to
// IBKR's host: not to one an answer names, and not to one a redirect names, because no redirect
// is followed. The session is ephemeral: no cookies, no cache, no stored credentials. Nothing is
// logged, and a failure is reported without the address it failed on.
//
// A body is read up to 16 MiB, far above any Last Business Day report. A larger one fails the
// request: at once when its length is announced, else as soon as it passes the limit.
public final class URLSessionFlexTransport: FlexTransport {
  public static let base = URL(string: "https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService")!
  public static let headers = ["User-Agent": "Hasala", "Accept-Language": "en"]

  let base: URL
  let session: URLSession
  let maxBodyBytes: Int

  public convenience init(timeoutSeconds: Int = 30) {
    self.init(base: Self.base, timeoutSeconds: timeoutSeconds, protocolClasses: nil)
  }

  init(base: URL, timeoutSeconds: Int, protocolClasses: [AnyClass]?, maxBodyBytes: Int = FlexLimits.maxBodyBytes) {
    self.base = base
    self.maxBodyBytes = maxBodyBytes
    let c = URLSessionConfiguration.ephemeral
    c.httpCookieStorage = nil
    c.httpShouldSetCookies = false
    c.httpCookieAcceptPolicy = .never
    c.urlCache = nil
    c.urlCredentialStorage = nil
    c.requestCachePolicy = .reloadIgnoringLocalCacheData
    c.timeoutIntervalForRequest = TimeInterval(timeoutSeconds)
    c.timeoutIntervalForResource = TimeInterval(timeoutSeconds * 4)
    c.waitsForConnectivity = false
    c.httpAdditionalHeaders = nil
    if let protocolClasses { c.protocolClasses = protocolClasses }
    session = URLSession(configuration: c, delegate: FlexRefuseRedirects(), delegateQueue: nil)
  }

  deinit { session.invalidateAndCancel() }

  /// The request as it goes out; nil when it would not be an HTTPS request to the base's host.
  func urlRequest(for request: FlexRequest) -> URLRequest? {
    let address = base.appendingPathComponent(request.endpoint.rawValue)
    guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return nil }
    parts.percentEncodedQuery = "t=\(Self.escape(request.token))&q=\(Self.escape(request.query))&v=3"
    guard let url = parts.url, url.scheme == "https", url.host == base.host, url.port == base.port else { return nil }
    var r = URLRequest(url: url)
    r.httpMethod = "GET"
    r.httpShouldHandleCookies = false
    r.cachePolicy = .reloadIgnoringLocalCacheData
    for (name, value) in Self.headers { r.setValue(value, forHTTPHeaderField: name) }
    return r
  }

  public func send(_ request: FlexRequest) async throws(FlexTransportError) -> FlexHTTPResponse {
    guard let r = urlRequest(for: request) else { throw .failed }
    do {
      let (bytes, response) = try await session.bytes(for: r)
      // An announced length over the limit is refused before the body is read. Without one,
      // expectedContentLength is -1.
      guard let http = response as? HTTPURLResponse, http.expectedContentLength <= Int64(maxBodyBytes) else {
        bytes.task.cancel()
        throw FlexTransportError.failed
      }
      var body: [UInt8] = []
      if http.expectedContentLength > 0 { body.reserveCapacity(Int(http.expectedContentLength)) }
      for try await byte in bytes {
        guard body.count < maxBodyBytes else {
          bytes.task.cancel()
          throw FlexTransportError.failed
        }
        body.append(byte)
      }
      return FlexHTTPResponse(status: http.statusCode, body: Data(body))
    } catch let e as FlexTransportError {
      throw e
    } catch is CancellationError {
      throw .cancelled
    } catch let e as URLError where e.code == .cancelled {
      throw .cancelled
    } catch {
      // A URLError carries the address it failed on, token and all. It stops here.
      throw .failed
    }
  }

  // Percent-encodes everything but letters, digits and "-._~", so a pasted value cannot add a
  // parameter or change the path.
  static func escape(_ s: String) -> String {
    var out = ""
    for b in s.utf8 {
      let plain = (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5a) || (b >= 0x61 && b <= 0x7a)
        || b == 0x2d || b == 0x2e || b == 0x5f || b == 0x7e
      if plain {
        out.unicodeScalars.append(Unicode.Scalar(b))
      } else {
        let hex = String(b, radix: 16, uppercase: true)
        out += "%" + (hex.count == 1 ? "0" : "") + hex
      }
    }
    return out
  }
}

final class FlexRefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
