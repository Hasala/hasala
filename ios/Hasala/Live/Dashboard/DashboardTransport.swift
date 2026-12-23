import Foundation

/// The two requests the owner's dashboard takes. A test gives its own.
nonisolated protocol DashboardTransport: Sendable {
  /// Replaces what the dashboard holds with this document.
  func put(_ document: Data, key: String) async throws(DashboardFailure)
  /// Deletes what the dashboard holds, and with it the key it remembers.
  func delete(key: String) async throws(DashboardFailure)
}

// The live transport: one HTTPS request to the address the app was built with.
//
//   PUT    https://dashboard.example.com/hasala.json    Authorization: Bearer <key>, and the document as JSON
//   DELETE https://dashboard.example.com/hasala.json    Authorization: Bearer <key>
//
// The address is fixed when the transport is made and used nowhere else, so a request can only go there:
// not to one an answer names, and not to one a redirect names, because no redirect is followed. The session
// is ephemeral: no cookies, no cache, no stored credentials. Nothing is logged. A failure is one of a few
// plain cases, without the address, the key or anything of the document.
nonisolated final class URLSessionDashboardTransport: DashboardTransport {
  static let file = "hasala.json"
  static let headers = ["User-Agent": "Hasala", "Accept-Language": "en"]

  let address: URL
  let session: URLSession

  init(address: URL, timeoutSeconds: Int = 30, protocolClasses: [AnyClass]? = nil) {
    self.address = address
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
    session = URLSession(configuration: c, delegate: DashboardRefuseRedirects(), delegateQueue: nil)
  }

  deinit { session.invalidateAndCancel() }

  func put(_ document: Data, key: String) async throws(DashboardFailure) {
    try await send("PUT", key: key, document: document)
  }

  func delete(key: String) async throws(DashboardFailure) {
    try await send("DELETE", key: key)
  }

  /// The request as it goes out; nil when it would not be an HTTPS request to the dashboard's host.
  func urlRequest(_ method: String, key: String, document: Data? = nil) -> URLRequest? {
    let url = address.appendingPathComponent(Self.file)
    guard url.scheme?.lowercased() == "https", let host = url.host(), !host.isEmpty, host == address.host() else {
      return nil
    }
    var r = URLRequest(url: url)
    r.httpMethod = method
    r.httpBody = document
    r.httpShouldHandleCookies = false
    r.cachePolicy = .reloadIgnoringLocalCacheData
    for (name, value) in Self.headers { r.setValue(value, forHTTPHeaderField: name) }
    if document != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    return r
  }

  private func send(_ method: String, key: String, document: Data? = nil) async throws(DashboardFailure) {
    guard let request = urlRequest(method, key: key, document: document) else { throw .noAnswer }
    let status: Int?
    do {
      let (bytes, response) = try await session.bytes(for: request)
      // The status says it all. Whatever follows it is not read.
      bytes.task.cancel()
      status = (response as? HTTPURLResponse)?.statusCode
    } catch {
      // A URLError carries the address it failed on. It stops here.
      throw .noAnswer
    }
    if let failure = Self.failure(status: status) { throw failure }
  }

  /// What a status means. Nil is success, and only 204 is: a proxy's sign-in page is a 200 too.
  static func failure(status: Int?) -> DashboardFailure? {
    switch status {
    case 204: nil
    case 401, 403: .notAllowed
    case 409: .otherKey
    case 400, 404, 405, 413, 415, 422: .notUnderstood
    default: .dashboardFailed
    }
  }
}

nonisolated final class DashboardRefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
