import CoreCategorize
import Foundation
import Synchronization
import Testing

@testable import HasalaCloud

final class StubExchange: CloudHTTPExchange {
  enum Outcome: Sendable {
    case response(CloudResponse)
    case error(CloudExchangeError)
    case hang
  }

  private let outcome: Outcome
  private let sent = Mutex<[CloudRequest]>([])

  init(_ outcome: Outcome) { self.outcome = outcome }

  convenience init(status: Int, json: String) {
    self.init(.response(CloudResponse(status: status, body: Data(json.utf8))))
  }

  var requests: [CloudRequest] { sent.withLock { $0 } }

  func send(_ request: CloudRequest) async throws(CloudExchangeError) -> CloudResponse {
    sent.withLock { $0.append(request) }
    switch outcome {
    case .response(let r): return r
    case .error(let e): throw e
    case .hang:
      do {
        try await Task.sleep(for: .seconds(30))
      } catch {
        throw .cancelled
      }
      throw .transport
    }
  }
}

let base = URL(string: "https://assist.example.test")!
let builtinAllowed = ModelTier.allowed(TaxonomyV1.builtins)
let customCategory = AllowedCategory(id: "u_pets", name: "Pets", hint: nil)

func model(_ exchange: StubExchange, enabled: Bool = true, autoFile: Bool = false) -> CloudCategoryModel {
  CloudCategoryModel(
    baseURL: base, clientVersion: "1.2.3", isEnabled: { enabled }, isAutoFileEnabled: { autoFile }, exchange: exchange, pause: {},
    onScreen: { true })
}

func reply(choice: String, _ probabilities: [String: Double], tag: String = "cf-clef/1") -> String {
  let probs = probabilities.sorted { $0.key < $1.key }.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",")
  return "{\"tag\":\"\(tag)\",\"choice\":\"\(choice)\",\"probabilities\":{\(probs)}}"
}

func bodyObject(_ request: CloudRequest) throws -> [String: Any] {
  try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
}


@Suite("CloudCategoryModel answers")
struct CloudAnswerTests {



  @Test(
    "HTTP status mapping",
    arguments: [
      (400, ModelAnswer.failed(.refused)), (403, .failed(.refused)), (404, .failed(.other)), (405, .failed(.other)),
      (413, .failed(.refused)), (429, .failed(.rateLimited)), (502, .failed(.decoding)), (503, .failed(.busy)),
      (500, .failed(.other)),
    ])
  func status(code: Int, want: ModelAnswer) async {
    let ex = StubExchange(status: code, json: "{\"error\":\"x\"}")
    #expect(await model(ex).suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == want)
  }

  @Test("transport errors")
  func transport() async {
    let timedOut = StubExchange(.error(.timedOut))
    #expect(await model(timedOut).suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .failed(.timeout))
    let offline = StubExchange(.error(.transport))
    #expect(await model(offline).suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .failed(.other))
  }

  @Test("malformed JSON fails as decoding", arguments: ["not json", "{\"tag\":\"cf-clef/1\"}", "{\"tag\":\"cf-clef/1\",\"choice\":1,\"probabilities\":{}}", ""])
  func malformed(json: String) async {
    let ex = StubExchange(status: 200, json: json)
    #expect(await model(ex).suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .failed(.decoding))
  }

  @Test("a cancelled call returns without an answer")
  func cancellation() async {
    let ex = StubExchange(.hang)
    let m = model(ex)
    let task = Task { await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) }
    while ex.requests.isEmpty { await Task.yield() }
    task.cancel()
    #expect(await task.value == .failed(.timeout))
  }

  @Test("an already-cancelled task sends nothing")
  func cancelledBefore() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let m = model(ex)
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed)
    }
    #expect(await task.value == .failed(.timeout))
    #expect(ex.requests.isEmpty)
  }

  @Test("the tier's per-call limit cancels a hanging call")
  func tierTimeout() async {
    let ex = StubExchange(.hang)
    let r = await ModelTier.run(
      subjects: ["CAFE EXAMPLE JBR"], model: model(ex), allowed: builtinAllowed, context: .foreground, now: { 0 },
      callTimeout: .milliseconds(50))
    #expect(r.suggestions.isEmpty && r.unknown.isEmpty && r.stoppedBy == nil)
  }

  @Test("the factory needs a base URL")
  func factory() {
    #expect(HasalaCloudFactory.makeCategoryModel(baseURL: nil, clientVersion: "1", isEnabled: { true }, isAutoFileEnabled: { true }, onScreen: { true }) == nil)
    let m = HasalaCloudFactory.makeCategoryModel(baseURL: base, clientVersion: "1", isEnabled: { false }, isAutoFileEnabled: { false }, onScreen: { true })
    #expect(m?.modelTag == "cf-clef/1")
    #expect(m?.availability() == .notEnabled)
  }
}

@Suite("CloudCategoryModel switch, refusal and pause")
struct CloudGuardTests {
  @Test("a switch turned off before the request sends nothing")
  func switchedOff() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let flag = Atomic<Bool>(true)
    let m = CloudCategoryModel(
      baseURL: base, clientVersion: "1", isEnabled: { flag.load(ordering: .relaxed) }, isAutoFileEnabled: { false }, exchange: ex,
      pause: { flag.store(false, ordering: .relaxed) }, onScreen: { true })
    #expect(await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .failed(.notEnabled))
    #expect(ex.requests.isEmpty)
    #expect(await model(ex, enabled: false).suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .failed(.notEnabled))
    #expect(ex.requests.isEmpty)
  }

  @Test("the app leaving the screen during the pause sends nothing")
  func offScreen() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let on = Atomic<Bool>(true)
    let m = CloudCategoryModel(
      baseURL: base, clientVersion: "1", isEnabled: { true }, isAutoFileEnabled: { false }, exchange: ex,
      pause: { on.store(false, ordering: .relaxed) }, onScreen: { on.load(ordering: .relaxed) })
    #expect(await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .failed(.offScreen))
    #expect(ex.requests.isEmpty)
  }

  @Test("leaving the screen mid-run sends no later request and counts only the one sent")
  func offScreenMidRun() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let m = CloudCategoryModel(
      baseURL: base, clientVersion: "1", isEnabled: { true }, isAutoFileEnabled: { false }, exchange: ex, pause: {},
      onScreen: { ex.requests.isEmpty })
    let r = await ModelTier.run(
      subjects: ["CAFE EXAMPLE JBR", "BOOKS EXAMPLE MALL", "TAXI EXAMPLE DXB"], stages: [.cloud(m)], allowed: builtinAllowed,
      context: .foreground, now: { 0 })
    #expect(ex.requests.count == 1)
    #expect(r.requests == 1 && r.cloudRequests == 1 && r.asked.map(\.subject) == ["CAFE EXAMPLE JBR"])
    #expect(r.failed.isEmpty && r.unknown.isEmpty && r.stoppedBy.isEmpty)
  }

  @Test("the switch going off mid-run stops the stage after one request")
  func switchedOffMidRun() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let m = CloudCategoryModel(
      baseURL: base, clientVersion: "1", isEnabled: { ex.requests.isEmpty }, isAutoFileEnabled: { false }, exchange: ex, pause: {},
      onScreen: { true })
    let r = await ModelTier.run(
      subjects: ["CAFE EXAMPLE JBR", "BOOKS EXAMPLE MALL", "TAXI EXAMPLE DXB"], model: m, allowed: builtinAllowed, context: .foreground,
      now: { 0 })
    #expect(ex.requests.count == 1)
    #expect(r.suggestions.map(\.subject) == ["CAFE EXAMPLE JBR"])
    #expect(r.stoppedBy == .notEnabled)
  }


  @Test("a subject with no letter inside the cut is not asked")
  func noLetterInsideTheCut() {
    let cloud = ModelStage.cloud(model(StubExchange(status: 200, json: "{}")))
    #expect(!cloud.accepts(String(repeating: "7", count: 128) + "x"))
    #expect(cloud.accepts(String(repeating: "7", count: 127) + "x"))
    #expect(!cloud.accepts(String(repeating: "\u{01}", count: 200)))
  }

  @Test("a subject with no letter inside the cut does not reach the sweep's requests")
  func stagedRunSkipsIt() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.9, "shopping": 0.05]))
    let r = await ModelTier.run(
      subjects: [String(repeating: "7", count: 128) + "x", "CAFE EXAMPLE JBR"], stages: [.cloud(model(ex))], allowed: builtinAllowed,
      context: .foreground, now: { 0 })
    #expect(ex.requests.count == 1)
    #expect(r.suggestions.map(\.subject) == ["CAFE EXAMPLE JBR"])
  }

  @Test("a refused request stops the stage for the run", arguments: [400, 403, 413])
  func refusedStops(code: Int) async {
    let ex = StubExchange(status: code, json: "{\"error\":\"x\"}")
    let r = await ModelTier.run(
      subjects: ["CAFE EXAMPLE JBR", "BOOKS EXAMPLE MALL"], model: model(ex), allowed: builtinAllowed, context: .foreground, now: { 0 })
    #expect(ex.requests.count == 1)
    #expect(r.stoppedBy == .refused)
    #expect(r.suggestions.isEmpty && r.unknown.isEmpty)
  }






  @Test("the pause runs before the request")
  func pauseFirst() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let seen = Mutex<[Int]>([])
    let m = CloudCategoryModel(
      baseURL: base, clientVersion: "1", isEnabled: { true }, isAutoFileEnabled: { false }, exchange: ex,
      pause: { seen.withLock { $0.append(ex.requests.count) } }, onScreen: { true })
    #expect(await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == .category("dining"))
    #expect(seen.withLock { $0 } == [0])
    #expect(ex.requests.count == 1)
    #expect(CloudCategoryModel.jitterRange == 100...400)
  }

  @Test("a task cancelled during the pause sends nothing")
  func cancelledInPause() async {
    let ex = StubExchange(status: 200, json: reply(choice: "dining", ["dining": 0.97]))
    let m = CloudCategoryModel(
      baseURL: base, clientVersion: "1", isEnabled: { true }, isAutoFileEnabled: { false }, exchange: ex,
      pause: { withUnsafeCurrentTask { $0?.cancel() } }, onScreen: { true })
    let task = Task { await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) }
    #expect(await task.value == .failed(.timeout))
    #expect(ex.requests.isEmpty)
  }
}

@Suite("URLSessionCloudExchange redirects")
struct CloudRedirectTests {
  @Test("a 3xx status is a transport failure", arguments: [300, 301, 302, 303, 304, 307, 308, 399])
  func redirectStatus(code: Int) {
    #expect(throws: CloudExchangeError.transport) { try URLSessionCloudExchange.response(status: code, body: Data()) }
  }

  @Test("other statuses pass through", arguments: [200, 299, 400, 403, 429, 503])
  func otherStatus(code: Int) throws {
    #expect(try URLSessionCloudExchange.response(status: code, body: Data("x".utf8)) == CloudResponse(status: code, body: Data("x".utf8)))
  }

  @Test("the session delegate refuses to follow a redirect")
  func delegateRefuses() throws {
    let url = URL(string: "https://assist.example.test/v1/category")!
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: url)
    let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": "https://elsewhere.example.test/"]))
    let followed = Mutex<[URLRequest?]>([])
    CloudRefuseRedirects().urlSession(
      session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: "https://elsewhere.example.test/")!)
    ) { r in followed.withLock { $0.append(r) } }
    let calls = followed.withLock { $0 }
    #expect(calls.count == 1)
    #expect(calls.first.map { $0 == nil } == true)
  }
}


@Test func cloudModelIsGraded() {
  let model: any CategoryModel = CloudCategoryModel(
    baseURL: URL(string: "https://assist.hasala.app")!, clientVersion: "1.0.0", isEnabled: { true }, isAutoFileEnabled: { true },
    exchange: URLSessionCloudExchange(), onScreen: { true })
  #expect(model is any GradedCategoryModel)
  #expect(ModelTier.mayAutoFile(modelTag: model.modelTag))
}
