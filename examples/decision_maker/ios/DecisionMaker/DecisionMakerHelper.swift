// Copyright 2026 The MediaPipe Authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import MediaPipeSampleUI
@preconcurrency private import MediaPipeTasksDecision

// MARK: - Model & Hardware Options

/// Supported MediaPipe Decision Maker model bundled with this sample.
public enum DecisionMakerModelOption: String, CaseIterable, Identifiable, Sendable {
  case embeddingGemma2_270M = "embeddinggemma2_text_270m"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .embeddingGemma2_270M:
      return "Gemma 270M"
    }
  }

  public var fullName: String {
    switch self {
    case .embeddingGemma2_270M:
      return "EmbeddingGemma-2 270M"
    }
  }

  public var summary: String {
    switch self {
    case .embeddingGemma2_270M:
      return "On-device 270M LiteRT-LM model for calibrated boolean, choice, score, and multi-question schema decisions."
    }
  }

  public var resourceName: String {
    switch self {
    case .embeddingGemma2_270M:
      return "embeddinggemma-2-text-270m"
    }
  }

  public var fileExtension: String {
    "litertlm"
  }

  public var assetFilename: String {
    "\(resourceName).\(fileExtension)"
  }
}

/// Hardware execution delegate supported programmatically by ``DecisionMakerHelper``.
public enum DecisionMakerDelegateOption: String, CaseIterable, Identifiable, Sendable {
  case cpu = "CPU"
  case gpu = "GPU"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU (Metal)"
    }
  }

  public var shortName: String { rawValue }

  fileprivate var sdkDelegate: DecisionMakerDelegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

// MARK: - Question Specifications

/// Discriminator for supported Decision Maker question types.
public enum DecisionQuestionKind: String, CaseIterable, Identifiable, Sendable {
  case boolean
  case choice
  case score

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .boolean: return "Boolean"
    case .choice: return "Choice"
    case .score: return "Score"
    }
  }
}

/// Specification for a yes/no predicate question.
public struct DecisionBooleanSpec: Equatable, Sendable {
  public var id: String
  public var title: String
  public var condition: String
  public var positiveLabel: String
  public var negativeLabel: String
  public var positiveDescription: String?
  public var negativeDescription: String?
  public var domainContext: String?
  public var threshold: Float
  public var normalizePrior: Bool
  /// When true, a `true` verdict represents an alert/risk (e.g., urgent outage, phishing, block).
  public var trueIsAlert: Bool

  public init(
    id: String,
    title: String,
    condition: String,
    positiveLabel: String = "Yes",
    negativeLabel: String = "No",
    positiveDescription: String? = nil,
    negativeDescription: String? = nil,
    domainContext: String? = nil,
    threshold: Float = 0.5,
    normalizePrior: Bool = false,
    trueIsAlert: Bool = true
  ) {
    self.id = id
    self.title = title
    self.condition = condition
    self.positiveLabel = positiveLabel
    self.negativeLabel = negativeLabel
    self.positiveDescription = positiveDescription
    self.negativeDescription = negativeDescription
    self.domainContext = domainContext
    self.threshold = threshold
    self.normalizePrior = normalizePrior
    self.trueIsAlert = trueIsAlert
  }
}

/// A single candidate choice key and optional semantic description.
public struct DecisionChoiceItem: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var key: String
  public var description: String

  public init(id: UUID = UUID(), key: String, description: String) {
    self.id = id
    self.key = key
    self.description = description
  }
}

/// Specification for a multiple-choice classification question.
public struct DecisionChoiceSpec: Equatable, Sendable {
  public var id: String
  public var title: String
  public var instructions: String
  public var items: [DecisionChoiceItem]
  public var domainContext: String?
  public var normalizePrior: Bool

  public init(
    id: String,
    title: String,
    instructions: String = "",
    items: [DecisionChoiceItem],
    domainContext: String? = nil,
    normalizePrior: Bool = false
  ) {
    self.id = id
    self.title = title
    self.instructions = instructions
    self.items = items
    self.domainContext = domainContext
    self.normalizePrior = normalizePrior
  }
}

/// A single ordered rubric level for a score question.
public struct DecisionScoreLevel: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var label: String
  public var rubricText: String

  public init(id: UUID = UUID(), label: String, rubricText: String) {
    self.id = id
    self.label = label
    self.rubricText = rubricText
  }

  public var resolvedRubricEntry: String {
    let trimmedRubric = rubricText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedRubric.isEmpty {
      return trimmedRubric
    }
    return label.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Specification for an ordered rubric scoring question.
public struct DecisionScoreSpec: Equatable, Sendable {
  public var id: String
  public var title: String
  public var instructions: String
  public var levels: [DecisionScoreLevel]
  public var domainContext: String?

  public init(
    id: String,
    title: String,
    instructions: String = "",
    levels: [DecisionScoreLevel],
    domainContext: String? = nil
  ) {
    self.id = id
    self.title = title
    self.instructions = instructions
    self.levels = levels
    self.domainContext = domainContext
  }
}

/// Polymorphic question specification supporting Boolean, Choice, and Score questions.
public enum DecisionQuestionSpec: Identifiable, Equatable, Sendable {
  case boolean(DecisionBooleanSpec)
  case choice(DecisionChoiceSpec)
  case score(DecisionScoreSpec)

  public var id: String {
    switch self {
    case .boolean(let spec): return spec.id
    case .choice(let spec): return spec.id
    case .score(let spec): return spec.id
    }
  }

  public var kind: DecisionQuestionKind {
    switch self {
    case .boolean: return .boolean
    case .choice: return .choice
    case .score: return .score
    }
  }

  public var title: String {
    switch self {
    case .boolean(let spec): return spec.title
    case .choice(let spec): return spec.title
    case .score(let spec): return spec.title
    }
  }
}

// MARK: - Structured Outcomes

/// Outcome of a boolean decision question.
public struct BooleanDecisionOutcome: Equatable, Sendable {
  public let questionId: String
  public let title: String
  public let condition: String
  public let value: Bool
  public let probabilityTrue: Double
  public let confidence: Double
  public let threshold: Double
  public let positiveLabel: String
  public let negativeLabel: String
  public let trueIsAlert: Bool

  public init(
    questionId: String,
    title: String,
    condition: String,
    value: Bool,
    probabilityTrue: Double,
    confidence: Double,
    threshold: Double,
    positiveLabel: String = "Yes",
    negativeLabel: String = "No",
    trueIsAlert: Bool = true
  ) {
    self.questionId = questionId
    self.title = title
    self.condition = condition
    self.value = value
    self.probabilityTrue = probabilityTrue
    self.confidence = confidence
    self.threshold = threshold
    self.positiveLabel = positiveLabel
    self.negativeLabel = negativeLabel
    self.trueIsAlert = trueIsAlert
  }

  public var probabilityFalse: Double {
    min(max(1.0 - probabilityTrue, 0.0), 1.0)
  }

  public var winningProbability: Double {
    value ? probabilityTrue : probabilityFalse
  }

  public var verdictLabel: String {
    value ? positiveLabel : negativeLabel
  }
}

/// Ranked probability entry for choice or rubric level visualization.
public struct DecisionProbabilityBar: Identifiable, Equatable, Sendable {
  public let id: String
  public let label: String
  public let probability: Double
  public let isHighlighted: Bool

  public init(id: String, label: String, probability: Double, isHighlighted: Bool) {
    self.id = id
    self.label = label
    self.probability = probability
    self.isHighlighted = isHighlighted
  }
}

/// Outcome of a multiple-choice decision question.
public struct ChoiceDecisionOutcome: Equatable, Sendable {
  public let questionId: String
  public let title: String
  public let selectedKey: String
  public let probabilities: [String: Double]
  public let rankedBars: [DecisionProbabilityBar]
  public let confidence: Double
  public let predictionSet: [String]

  public init(
    questionId: String,
    title: String,
    selectedKey: String,
    probabilities: [String: Double],
    rankedBars: [DecisionProbabilityBar],
    confidence: Double,
    predictionSet: [String]
  ) {
    self.questionId = questionId
    self.title = title
    self.selectedKey = selectedKey
    self.probabilities = probabilities
    self.rankedBars = rankedBars
    self.confidence = confidence
    self.predictionSet = predictionSet
  }

  public var topProbability: Double {
    probabilities[selectedKey] ?? rankedBars.first?.probability ?? confidence
  }
}

/// Outcome of an ordered rubric score decision question.
public struct ScoreDecisionOutcome: Equatable, Sendable {
  public let questionId: String
  public let title: String
  public let selectedKey: String
  public let expectedScore: Double
  public let probabilities: [Double]
  public let levelBars: [DecisionProbabilityBar]
  public let confidence: Double
  public let scaleMin: Double
  public let scaleMax: Double

  public init(
    questionId: String,
    title: String,
    selectedKey: String,
    expectedScore: Double,
    probabilities: [Double],
    levelBars: [DecisionProbabilityBar],
    confidence: Double,
    scaleMin: Double,
    scaleMax: Double
  ) {
    self.questionId = questionId
    self.title = title
    self.selectedKey = selectedKey
    self.expectedScore = expectedScore
    self.probabilities = probabilities
    self.levelBars = levelBars
    self.confidence = confidence
    self.scaleMin = scaleMin
    self.scaleMax = scaleMax
  }

  /// Normalized score in `[0, 1]` along `[scaleMin, scaleMax]`.
  public var normalizedScore: Double {
    let span = scaleMax - scaleMin
    guard span > 0 else { return 0 }
    return min(max((expectedScore - scaleMin) / span, 0.0), 1.0)
  }

  public var mostLikelyLevelLabel: String? {
    levelBars.first(where: \.isHighlighted)?.label
  }
}

/// Tagged outcome for any evaluated question.
public enum DecisionQuestionOutcome: Identifiable, Equatable, Sendable {
  case boolean(BooleanDecisionOutcome)
  case choice(ChoiceDecisionOutcome)
  case score(ScoreDecisionOutcome)

  public var id: String {
    switch self {
    case .boolean(let outcome): return outcome.questionId
    case .choice(let outcome): return outcome.questionId
    case .score(let outcome): return outcome.questionId
    }
  }

  public var kind: DecisionQuestionKind {
    switch self {
    case .boolean: return .boolean
    case .choice: return .choice
    case .score: return .score
    }
  }

  public var booleanOutcome: BooleanDecisionOutcome? {
    if case .boolean(let outcome) = self { return outcome }
    return nil
  }

  public var choiceOutcome: ChoiceDecisionOutcome? {
    if case .choice(let outcome) = self { return outcome }
    return nil
  }

  public var scoreOutcome: ScoreDecisionOutcome? {
    if case .score(let outcome) = self { return outcome }
    return nil
  }
}

/// Complete output of evaluating one or more questions against an input text.
public struct DecisionEvaluationResult: Equatable, Sendable {
  public let outcomes: [DecisionQuestionOutcome]
  public let inferenceTimeMs: Double
  public let rawJsonResponse: String?
  public let usedSchemaPass: Bool

  public init(
    outcomes: [DecisionQuestionOutcome],
    inferenceTimeMs: Double,
    rawJsonResponse: String? = nil,
    usedSchemaPass: Bool
  ) {
    self.outcomes = outcomes
    self.inferenceTimeMs = inferenceTimeMs
    self.rawJsonResponse = rawJsonResponse
    self.usedSchemaPass = usedSchemaPass
  }

  public func outcome(for questionId: String) -> DecisionQuestionOutcome? {
    outcomes.first { $0.id == questionId }
  }
}

// MARK: - Errors

/// Errors surfaced by ``DecisionMakerHelper``.
public enum DecisionMakerHelperError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case evaluationFailed(String)
  case invalidInput(String)
  case notInitialized

  public var isGpuError: Bool {
    if case .gpuUnsupported = self { return true }
    return false
  }

  public var errorDescription: String? {
    switch self {
    case .gpuUnsupported(let message),
      .initializationFailed(let message),
      .evaluationFailed(let message),
      .invalidInput(let message):
      return message
    case .notInitialized:
      return "Decision Maker is not initialized."
    }
  }
}

// MARK: - Actor Helper

/// Thread-safe actor wrapper around `MediaPipeTasksDecision.DecisionMaker`.
///
/// Runs model loading, schema prewarming, and both single-pass (`evaluateJson`) and typed
/// individual (`evaluate(text:question:)`) inference off the main actor. Surfaces explicit
/// delegate errors without silently falling back from GPU to CPU.
public actor DecisionMakerHelper {
  public static let defaultMaxNumTokens: Int = 1024

  private let locator: SampleModelLocator
  private var decisionMaker: DecisionMaker?

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `DecisionMaker` with the requested model, delegate, and token budget.
  ///
  /// Returns the elapsed model load duration in milliseconds.
  public func load(
    model: DecisionMakerModelOption = .embeddingGemma2_270M,
    delegate: DecisionMakerDelegateOption = .cpu,
    maxNumTokens: Int = DecisionMakerHelper.defaultMaxNumTokens
  ) throws -> Double {
    decisionMaker?.close()
    decisionMaker = nil

    guard maxNumTokens > 0 else {
      throw DecisionMakerHelperError.invalidInput("maxNumTokens must be greater than zero.")
    }

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw DecisionMakerHelperError.initializationFailed(error.localizedDescription)
    }

    let options = DecisionMakerOptions(
      modelPath: modelURL.path,
      maxNumTokens: maxNumTokens,
      delegate: delegate.sdkDelegate
    )

    let start = ContinuousClock.now
    do {
      decisionMaker = try DecisionMaker(options: options)
    } catch {
      if delegate == .gpu {
        throw DecisionMakerHelperError.gpuUnsupported(error.localizedDescription)
      }
      throw DecisionMakerHelperError.initializationFailed(error.localizedDescription)
    }
    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    decisionMaker?.close()
    decisionMaker = nil
  }

  /// Prewarms a multi-question JSON schema so subsequent evaluations reuse cached question embeddings.
  public func prewarm(questions: [DecisionQuestionSpec]) throws -> Double {
    guard let decisionMaker else { throw DecisionMakerHelperError.notInitialized }
    guard !questions.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("At least one question is required to prewarm.")
    }

    let schemaString = try Self.encodeQuestionsDictionary(questions)
    let start = ContinuousClock.now
    do {
      try decisionMaker.prewarmJson(schemaString)
    } catch {
      throw DecisionMakerHelperError.evaluationFailed(error.localizedDescription)
    }
    return Self.elapsedMilliseconds(since: start)
  }

  /// Evaluates a single boolean question via the typed `BooleanQuestion` API.
  public func evaluateBoolean(
    text: String,
    spec: DecisionBooleanSpec
  ) throws -> DecisionEvaluationResult {
    guard let decisionMaker else { throw DecisionMakerHelperError.notInitialized }
    let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedText.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("Input text must not be empty.")
    }

    let start = ContinuousClock.now
    let outcome = try runBoolean(decisionMaker: decisionMaker, text: trimmedText, spec: spec)
    return DecisionEvaluationResult(
      outcomes: [.boolean(outcome)],
      inferenceTimeMs: Self.elapsedMilliseconds(since: start),
      rawJsonResponse: nil,
      usedSchemaPass: false
    )
  }

  /// Evaluates a single multiple-choice question via the typed `ChoiceQuestion` API.
  public func evaluateChoice(
    text: String,
    spec: DecisionChoiceSpec
  ) throws -> DecisionEvaluationResult {
    guard let decisionMaker else { throw DecisionMakerHelperError.notInitialized }
    let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedText.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("Input text must not be empty.")
    }

    let start = ContinuousClock.now
    let outcome = try runChoice(decisionMaker: decisionMaker, text: trimmedText, spec: spec)
    return DecisionEvaluationResult(
      outcomes: [.choice(outcome)],
      inferenceTimeMs: Self.elapsedMilliseconds(since: start),
      rawJsonResponse: nil,
      usedSchemaPass: false
    )
  }

  /// Evaluates a single rubric score question via the typed `ScoreQuestion` API.
  public func evaluateScore(
    text: String,
    spec: DecisionScoreSpec
  ) throws -> DecisionEvaluationResult {
    guard let decisionMaker else { throw DecisionMakerHelperError.notInitialized }
    let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedText.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("Input text must not be empty.")
    }

    let start = ContinuousClock.now
    let outcome = try runScore(decisionMaker: decisionMaker, text: trimmedText, spec: spec)
    return DecisionEvaluationResult(
      outcomes: [.score(outcome)],
      inferenceTimeMs: Self.elapsedMilliseconds(since: start),
      rawJsonResponse: nil,
      usedSchemaPass: false
    )
  }

  /// Evaluates multiple questions individually via `evaluate(text:question:)` and returns all outcomes.
  public func evaluateIndividual(
    text: String,
    questions: [DecisionQuestionSpec]
  ) throws -> DecisionEvaluationResult {
    guard let decisionMaker else { throw DecisionMakerHelperError.notInitialized }
    let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedText.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("Input text must not be empty.")
    }
    guard !questions.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("At least one question is required.")
    }

    let start = ContinuousClock.now
    var outcomes: [DecisionQuestionOutcome] = []
    outcomes.reserveCapacity(questions.count)

    for question in questions {
      switch question {
      case .boolean(let spec):
        outcomes.append(.boolean(try runBoolean(decisionMaker: decisionMaker, text: trimmedText, spec: spec)))
      case .choice(let spec):
        outcomes.append(.choice(try runChoice(decisionMaker: decisionMaker, text: trimmedText, spec: spec)))
      case .score(let spec):
        outcomes.append(.score(try runScore(decisionMaker: decisionMaker, text: trimmedText, spec: spec)))
      }
    }

    return DecisionEvaluationResult(
      outcomes: outcomes,
      inferenceTimeMs: Self.elapsedMilliseconds(since: start),
      rawJsonResponse: nil,
      usedSchemaPass: false
    )
  }

  /// Evaluates all questions together in a single forward pass using `evaluateJson`.
  public func evaluateSchema(
    text: String,
    questions: [DecisionQuestionSpec]
  ) throws -> DecisionEvaluationResult {
    guard let decisionMaker else { throw DecisionMakerHelperError.notInitialized }
    let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedText.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("Input text must not be empty.")
    }
    guard !questions.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("At least one question is required.")
    }

    let requestString = try Self.encodeSchemaRequest(text: trimmedText, questions: questions)
    let start = ContinuousClock.now
    let rawResponse: String
    do {
      rawResponse = try decisionMaker.evaluateJson(requestString)
    } catch {
      throw DecisionMakerHelperError.evaluationFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    let outcomes = try Self.parseSchemaResponse(rawResponse, questions: questions)

    return DecisionEvaluationResult(
      outcomes: outcomes,
      inferenceTimeMs: elapsedMs,
      rawJsonResponse: rawResponse,
      usedSchemaPass: true
    )
  }

  // MARK: - Typed Single-Question Runners

  private func runBoolean(
    decisionMaker: DecisionMaker,
    text: String,
    spec: DecisionBooleanSpec
  ) throws -> BooleanDecisionOutcome {
    let trimmedCondition = spec.condition.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedCondition.isEmpty else {
      throw DecisionMakerHelperError.invalidInput("Boolean condition must not be blank.")
    }

    let clampedThreshold = min(max(spec.threshold, 0.0), 1.0)
    let question = BooleanQuestion(
      condition: trimmedCondition,
      threshold: clampedThreshold,
      normalizePrior: spec.normalizePrior
    )

    let result: BooleanResult
    do {
      result = try decisionMaker.evaluate(text: text, question: question)
    } catch {
      throw DecisionMakerHelperError.evaluationFailed(error.localizedDescription)
    }

    return BooleanDecisionOutcome(
      questionId: spec.id,
      title: spec.title,
      condition: trimmedCondition,
      value: result.value,
      probabilityTrue: Self.clampProbability(Double(result.probabilityTrue)),
      confidence: Self.clampProbability(Double(result.confidence)),
      threshold: Double(clampedThreshold),
      positiveLabel: spec.positiveLabel,
      negativeLabel: spec.negativeLabel,
      trueIsAlert: spec.trueIsAlert
    )
  }

  private func runChoice(
    decisionMaker: DecisionMaker,
    text: String,
    spec: DecisionChoiceSpec
  ) throws -> ChoiceDecisionOutcome {
    let validItems = spec.items.compactMap { item -> (key: String, description: String)? in
      let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty else { return nil }
      return (key, item.description.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    guard validItems.count >= 2 else {
      throw DecisionMakerHelperError.invalidInput("Choice question requires at least 2 options.")
    }

    let keys = validItems.map(\.key)
    let hasDescriptions = validItems.contains { !$0.description.isEmpty }
    let descriptions: [String]? =
      hasDescriptions ? validItems.map { $0.description.isEmpty ? $0.key : $0.description } : nil

    let question = ChoiceQuestion(
      choices: keys,
      descriptions: descriptions,
      instructions: spec.instructions.trimmingCharacters(in: .whitespacesAndNewlines),
      normalizePrior: spec.normalizePrior
    )

    let result: ChoiceResult
    do {
      result = try decisionMaker.evaluate(text: text, question: question)
    } catch {
      throw DecisionMakerHelperError.evaluationFailed(error.localizedDescription)
    }

    var probabilities: [String: Double] = [:]
    for (key, value) in result.probabilities {
      probabilities[key] = Self.clampProbability(Double(value))
    }

    let rankedBars = Self.buildChoiceBars(
      keys: keys,
      probabilities: probabilities,
      selectedKey: result.selectedKey
    )

    return ChoiceDecisionOutcome(
      questionId: spec.id,
      title: spec.title,
      selectedKey: result.selectedKey,
      probabilities: probabilities,
      rankedBars: rankedBars,
      confidence: Self.clampProbability(Double(result.confidence)),
      predictionSet: result.predictionSet
    )
  }

  private func runScore(
    decisionMaker: DecisionMaker,
    text: String,
    spec: DecisionScoreSpec
  ) throws -> ScoreDecisionOutcome {
    let validLevels = spec.levels.filter { !$0.resolvedRubricEntry.isEmpty }
    guard validLevels.count >= 2 else {
      throw DecisionMakerHelperError.invalidInput("Score question requires at least 2 rubric levels.")
    }

    let rubric = validLevels.map(\.resolvedRubricEntry)
    let question = ScoreQuestion(
      rubric: rubric,
      instructions: spec.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
    )

    let result: ScoreResult
    do {
      result = try decisionMaker.evaluate(text: text, question: question)
    } catch {
      throw DecisionMakerHelperError.evaluationFailed(error.localizedDescription)
    }

    let probabilities = result.probabilities.map { Self.clampProbability(Double($0)) }
    let levelBars = Self.buildScoreBars(levels: validLevels, probabilities: probabilities)
    let scaleMax = Double(max(1, validLevels.count - 1))

    return ScoreDecisionOutcome(
      questionId: spec.id,
      title: spec.title,
      selectedKey: result.selectedKey,
      expectedScore: Double(result.expectedScore),
      probabilities: probabilities,
      levelBars: levelBars,
      confidence: Self.clampProbability(Double(result.confidence)),
      scaleMin: 0.0,
      scaleMax: scaleMax
    )
  }

  // MARK: - JSON Schema Serialization & Parsing

  private static func buildQuestionsObject(
    _ questions: [DecisionQuestionSpec]
  ) throws -> [String: Any] {
    var questionsObject: [String: Any] = [:]

    for question in questions {
      switch question {
      case .boolean(let spec):
        let condition = spec.condition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !condition.isEmpty else {
          throw DecisionMakerHelperError.invalidInput("Boolean condition must not be blank.")
        }
        var obj: [String: Any] = [
          "type": "boolean",
          "condition": condition,
          "threshold": Double(min(max(spec.threshold, 0.0), 1.0)),
          "normalize_prior": spec.normalizePrior,
        ]
        if let positive = spec.positiveDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
          !positive.isEmpty
        {
          obj["positive_description"] = positive
        }
        if let negative = spec.negativeDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
          !negative.isEmpty
        {
          obj["negative_description"] = negative
        }
        if let context = spec.domainContext?.trimmingCharacters(in: .whitespacesAndNewlines),
          !context.isEmpty
        {
          obj["domain_context"] = context
        }
        questionsObject[spec.id] = obj

      case .choice(let spec):
        let validItems = spec.items.compactMap { item -> (key: String, description: String)? in
          let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !key.isEmpty else { return nil }
          return (key, item.description.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard validItems.count >= 2 else {
          throw DecisionMakerHelperError.invalidInput("Choice question requires at least 2 options.")
        }
        let choicesPayload: [[String: String]] = validItems.map { item in
          [
            "key": item.key,
            "description": item.description.isEmpty ? item.key : item.description,
          ]
        }
        var obj: [String: Any] = [
          "type": "choice",
          "choices": choicesPayload,
          "normalize_prior": spec.normalizePrior,
        ]
        let instructions = spec.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instructions.isEmpty {
          obj["instructions"] = instructions
        }
        if let context = spec.domainContext?.trimmingCharacters(in: .whitespacesAndNewlines),
          !context.isEmpty
        {
          obj["domain_context"] = context
        }
        questionsObject[spec.id] = obj

      case .score(let spec):
        let validLevels = spec.levels.filter { !$0.resolvedRubricEntry.isEmpty }
        guard validLevels.count >= 2 else {
          throw DecisionMakerHelperError.invalidInput(
            "Score question requires at least 2 rubric levels."
          )
        }
        let rubricPayload: [[String: String]] = validLevels.enumerated().map { idx, level in
          [
            "key": "\(idx)",
            "description": level.resolvedRubricEntry,
          ]
        }
        var obj: [String: Any] = [
          "type": "score",
          "rubric": rubricPayload,
        ]
        let instructions = spec.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instructions.isEmpty {
          obj["instructions"] = instructions
        }
        if let context = spec.domainContext?.trimmingCharacters(in: .whitespacesAndNewlines),
          !context.isEmpty
        {
          obj["domain_context"] = context
        }
        questionsObject[spec.id] = obj
      }
    }

    return questionsObject
  }

  private static func encodeQuestionsDictionary(_ questions: [DecisionQuestionSpec]) throws -> String {
    let questionsObject = try buildQuestionsObject(questions)
    let data = try JSONSerialization.data(withJSONObject: questionsObject, options: [.sortedKeys])
    guard let string = String(data: data, encoding: .utf8) else {
      throw DecisionMakerHelperError.evaluationFailed("Failed to encode schema JSON.")
    }
    return string
  }

  private static func encodeSchemaRequest(
    text: String,
    questions: [DecisionQuestionSpec]
  ) throws -> String {
    let questionsObject = try buildQuestionsObject(questions)
    let request: [String: Any] = [
      "text": text,
      "questions": questionsObject,
    ]
    let data = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
    guard let string = String(data: data, encoding: .utf8) else {
      throw DecisionMakerHelperError.evaluationFailed("Failed to encode JSON evaluation request.")
    }
    return string
  }

  private static func parseSchemaResponse(
    _ rawJson: String,
    questions: [DecisionQuestionSpec]
  ) throws -> [DecisionQuestionOutcome] {
    guard let data = rawJson.data(using: .utf8),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw DecisionMakerHelperError.evaluationFailed("Decision Maker returned invalid JSON.")
    }

    let resultsObj = (root["results"] as? [String: Any]) ?? root
    var outcomes: [DecisionQuestionOutcome] = []
    outcomes.reserveCapacity(questions.count)

    for question in questions {
      guard let qRes = resultsObj[question.id] as? [String: Any] else { continue }

      switch question {
      case .boolean(let spec):
        let probTrue = clampProbability(
          (qRes["probability_true"] as? NSNumber)?.doubleValue
            ?? (qRes["probability"] as? NSNumber)?.doubleValue
            ?? 0.5
        )
        let threshold = Double(min(max(spec.threshold, 0.0), 1.0))
        let value =
          (qRes["value"] as? Bool)
          ?? (qRes["is_satisfied"] as? Bool)
          ?? (probTrue >= threshold)
        let confidence = clampProbability(
          (qRes["confidence"] as? NSNumber)?.doubleValue ?? abs(2.0 * probTrue - 1.0)
        )
        outcomes.append(
          .boolean(
            BooleanDecisionOutcome(
              questionId: spec.id,
              title: spec.title,
              condition: spec.condition,
              value: value,
              probabilityTrue: probTrue,
              confidence: confidence,
              threshold: threshold,
              positiveLabel: spec.positiveLabel,
              negativeLabel: spec.negativeLabel,
              trueIsAlert: spec.trueIsAlert
            )
          )
        )

      case .choice(let spec):
        let selectedKey = (qRes["selected_key"] as? String) ?? ""
        let rawProbs = (qRes["probabilities"] as? [String: Any]) ?? [:]
        var probabilities: [String: Double] = [:]
        for (key, value) in rawProbs {
          if let number = value as? NSNumber {
            probabilities[key] = clampProbability(number.doubleValue)
          }
        }
        let keys = spec.items.map { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
        let rankedBars = buildChoiceBars(
          keys: keys,
          probabilities: probabilities,
          selectedKey: selectedKey
        )
        let confidence = clampProbability(
          (qRes["confidence"] as? NSNumber)?.doubleValue
            ?? probabilities[selectedKey]
            ?? rankedBars.first?.probability
            ?? 0.0
        )
        let predictionSet =
          (qRes["prediction_set"] as? [String])
          ?? (selectedKey.isEmpty ? [] : [selectedKey])

        outcomes.append(
          .choice(
            ChoiceDecisionOutcome(
              questionId: spec.id,
              title: spec.title,
              selectedKey: selectedKey,
              probabilities: probabilities,
              rankedBars: rankedBars,
              confidence: confidence,
              predictionSet: predictionSet
            )
          )
        )

      case .score(let spec):
        let validLevels = spec.levels.filter { !$0.resolvedRubricEntry.isEmpty }
        let probabilities: [Double]
        if let probArray = qRes["probabilities"] as? [NSNumber] {
          probabilities = probArray.map { clampProbability($0.doubleValue) }
        } else if let probDict = qRes["probabilities"] as? [String: NSNumber] {
          probabilities = validLevels.indices.map { idx in
            clampProbability(probDict["\(idx)"]?.doubleValue ?? 0.0)
          }
        } else {
          probabilities = []
        }

        let expectedScore: Double
        if let rawExpected = (qRes["expected_score"] as? NSNumber)?.doubleValue {
          expectedScore = rawExpected
        } else {
          expectedScore = probabilities.enumerated().reduce(0.0) { acc, pair in
            acc + Double(pair.offset) * pair.element
          }
        }

        let selectedKey = (qRes["selected_key"] as? String) ?? ""
        let confidence = clampProbability(
          (qRes["confidence"] as? NSNumber)?.doubleValue ?? (probabilities.max() ?? 0.0)
        )
        let levelBars = buildScoreBars(levels: validLevels, probabilities: probabilities)
        let scaleMax = Double(max(1, validLevels.count - 1))

        outcomes.append(
          .score(
            ScoreDecisionOutcome(
              questionId: spec.id,
              title: spec.title,
              selectedKey: selectedKey,
              expectedScore: expectedScore,
              probabilities: probabilities,
              levelBars: levelBars,
              confidence: confidence,
              scaleMin: 0.0,
              scaleMax: scaleMax
            )
          )
        )
      }
    }

    if outcomes.isEmpty {
      throw DecisionMakerHelperError.evaluationFailed(
        "Decision Maker response contained no matching question outcomes."
      )
    }
    return outcomes
  }

  private static func buildChoiceBars(
    keys: [String],
    probabilities: [String: Double],
    selectedKey: String
  ) -> [DecisionProbabilityBar] {
    var bars: [DecisionProbabilityBar] = []
    var seen = Set<String>()

    for key in keys {
      if let probability = probabilities[key] {
        bars.append(
          DecisionProbabilityBar(
            id: key,
            label: key,
            probability: probability,
            isHighlighted: key == selectedKey
          )
        )
        seen.insert(key)
      }
    }

    for (key, probability) in probabilities where !seen.contains(key) {
      bars.append(
        DecisionProbabilityBar(
          id: key,
          label: key,
          probability: probability,
          isHighlighted: key == selectedKey
        )
      )
    }

    bars.sort { lhs, rhs in
      if lhs.probability != rhs.probability {
        return lhs.probability > rhs.probability
      }
      return lhs.label < rhs.label
    }
    return bars
  }

  private static func buildScoreBars(
    levels: [DecisionScoreLevel],
    probabilities: [Double]
  ) -> [DecisionProbabilityBar] {
    let bestIndex = probabilities.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
    return probabilities.enumerated().map { idx, prob in
      let levelLabel = levels.indices.contains(idx) ? levels[idx].label : "Level \(idx)"
      return DecisionProbabilityBar(
        id: "level_\(idx)",
        label: "\(idx) · \(levelLabel)",
        probability: prob,
        isHighlighted: idx == bestIndex
      )
    }
  }

  private static func clampProbability(_ value: Double) -> Double {
    guard value.isFinite else { return 0.0 }
    return min(max(value, 0.0), 1.0)
  }

  private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
