import Foundation
import HasalaSpec
import Synchronization
import Testing

@testable import CoreCategorize

/// A model that answers from a table, keeps a log of what it was asked, and may grade its answers.
final class TableModel: GradedCategoryModel, Sendable {
  let modelTag: String
  let answers: [String: ModelAnswer]
  let sure: Set<String>
  let log = Mutex<[String]>([])

  init(_ tag: String, _ answers: [String: ModelAnswer], sure: Set<String> = []) {
    modelTag = tag
    self.answers = answers
    self.sure = sure
  }

  func availability() -> ModelAvailability { .available }

  func suggest(subject: String, allowed: [AllowedCategory]) async -> ModelAnswer {
    await suggestGraded(subject: subject, allowed: allowed).answer
  }

  func suggestGraded(subject: String, allowed: [AllowedCategory]) async -> (answer: ModelAnswer, autoFile: Bool) {
    log.withLock { $0.append(subject) }
    return (answers[subject] ?? .unknown, sure.contains(subject))
  }

  var calls: [String] { log.withLock { $0 } }
}

/// The model stages of categorization (`ModelTier.run` with stages):
///
/// - Each subject goes to the stages in their order. A stage takes a subject only if it accepts it
///   (Apple's on-device model: Latin script only; Clef in the cloud: any subject with a letter), the
///   subject may go there (stay on the device, or leave it), and the stage has no cached answer.
/// - The first stage that answers a category from the allowed set wins; the stages after it are not
///   asked. An unknown, a guardrail, a refusal or a category outside the set falls through and is
///   recorded against that stage; other failures fall through as failures.
/// - A subject no stage answers gets no suggestion: it waits in Review. A subject is asked once per
///   run however often it appears.
/// - Only a cloud (cf-clef) answer may auto-file, and only when graded sure and in the set.
@Suite("Spec: model stages in order")
struct ModelStageSpec {
  static let allowed = ModelTier.allowed(TaxonomyV1.builtins)

  static let subjects = [
    "cafe example jbr", "qasr corner store", "مطعم الياسمين الشعبي", "كارفور", "12345", "ab", "pizza 🍕 place", "٧-١١ ب", "zuma",
  ]
  static let answers: [ModelAnswer] = [
    .category("dining"), .category("groceries"), .category("salary"), .unknown, .failed(.guardrail), .failed(.refusal), .failed(.decoding),
    .failed(.timeout),
  ]

  struct Run: CustomStringConvertible {
    var subjects: [String]
    var cloudFirst: Bool
    var device: [String: ModelAnswer]
    var cloud: [String: ModelAnswer]
    var sure: Set<String>
    var cached: Set<String>
    var stays: Set<String>
    var description: String {
      "subjects \(subjects) \(cloudFirst ? "cloud first" : "device first")\ndevice \(device)\ncloud \(cloud)\nsure \(sure.sorted()) cached \(cached.sorted()) stays \(stays.sorted())"
    }
  }

  static func table(_ picks: [Int]) -> [String: ModelAnswer] {
    Dictionary(uniqueKeysWithValues: subjects.enumerated().map { i, s in (s, picks.isEmpty ? .unknown : answers[picks[i % picks.count] % answers.count]) })
  }

  nonisolated(unsafe) static let run: Gen<Run> = zip(
    zip(Gen.element(of: subjects).array(max: 10), Gen.bool),
    zip(Gen.int(0...15).array(max: 9), Gen.int(0...15).array(max: 9)),
    zip(Gen.element(of: subjects).array(max: 4), Gen.element(of: subjects).array(max: 2), Gen.element(of: subjects).array(max: 2))
  ).map { a, b, c in
    // A cached entry is keyed by stage too: "d:" for the device, "c:" for the cloud.
    Run(
      subjects: a.0, cloudFirst: a.1, device: table(b.0), cloud: table(b.1), sure: Set(c.0),
      cached: Set(c.1.enumerated().map { ($0.offset % 2 == 0 ? "d:" : "c:") + $0.element }), stays: Set(c.2))
  }

  static func hasLetter(_ s: String) -> Bool {
    s.unicodeScalars.contains { [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter].contains($0.properties.generalCategory) }
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("the first stage that may take a subject and answers in the set wins; the rest fall through, and none means Review")
  func order() async throws {
    try await forAll(Self.run, count: 150) { r in
      let device = TableModel("apple-fm/26.1", r.device)
      let cloud = TableModel("cf-clef/1", r.cloud, sure: r.sure)
      let stages: [ModelStage] = r.cloudFirst ? [.cloud(cloud), .onDevice(device)] : [.onDevice(device), .cloud(cloud)]
      let cached = r.cached, stays = r.stays
      let got = await ModelTier.run(
        subjects: r.subjects, stages: stages, allowed: Self.allowed, context: .foreground, now: { 0 },
        isCached: { s, tag in cached.contains((tag == "cf-clef/1" ? "c:" : "d:") + s) }, mayLeaveDevice: { !stays.contains($0) })

      var want: [ModelTier.StagedSuggestion] = []
      var unknown: [String] = []
      var failed: [String] = []
      var asked: [String: [String]] = ["apple-fm/26.1": [], "cf-clef/1": []]
      var seen: Set<String> = []
      for s in r.subjects where seen.insert(s).inserted {
        let order: [(tag: String, takes: Bool, table: [String: ModelAnswer])] = [
          ("apple-fm/26.1", LatinGate.passes(s) && !cached.contains("d:" + s), r.device),
          ("cf-clef/1", Self.hasLetter(s) && !stays.contains(s) && !cached.contains("c:" + s), r.cloud),
        ]
        for stage in r.cloudFirst ? order.reversed() : order where stage.takes {
          asked[stage.tag]!.append(s)
          let answer = stage.table[s] ?? .unknown
          if case .category(let c) = answer, Self.allowed.contains(where: { $0.id == c }) {
            want.append(.init(subject: s, category: c, modelTag: stage.tag, autoFile: stage.tag == "cf-clef/1" && r.sure.contains(s)))
            break
          }
          switch answer {
          case .failed(.decoding), .failed(.timeout): failed.append("\(s)|\(stage.tag)")
          default: unknown.append("\(s)|\(stage.tag)")
          }
        }
      }
      guard got.suggestions == want else { throw Wrong(description: "suggestions \(got.suggestions) want \(want)") }
      guard got.unknown.map({ "\($0.subject)|\($0.modelTag)" }) == unknown else { throw Wrong(description: "unknown \(got.unknown) want \(unknown)") }
      guard got.failed.map({ "\($0.subject)|\($0.modelTag)" }) == failed else { throw Wrong(description: "failed \(got.failed) want \(failed)") }
      guard device.calls == asked["apple-fm/26.1"], cloud.calls == asked["cf-clef/1"] else {
        throw Wrong(description: "asked device \(device.calls) cloud \(cloud.calls) want \(asked)")
      }
      guard got.cloudRequests == cloud.calls.count, got.requests == device.calls.count + cloud.calls.count, got.stoppedBy.isEmpty, !got.cutShort
      else { throw Wrong(description: "counts \(got.requests)/\(got.cloudRequests)") }
      return true
    }
  }

  @Test("only cf-clef tags may auto-file, and nothing auto-confirms")
  func autoFile() {
    #expect(ModelTier.mayAutoFile(modelTag: "cf-clef/1") && !ModelTier.mayAutoFile(modelTag: "apple-fm/26.1"))
    #expect(!ModelTier.autoConfirm)
  }
}
