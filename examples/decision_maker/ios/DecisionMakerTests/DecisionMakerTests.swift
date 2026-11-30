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

import DecisionMaker
import MediaPipeSampleTesting
import MediaPipeSampleUI
import XCTest

final class DecisionMakerTests: XCTestCase {
  private static let outageTicket =
    "Urgent: our production database pipeline crashes with a fatal segfault and customers cannot sign in!"
  private static let billingTicket =
    "We were charged twice on invoice #4821 this month, can you refund the duplicate?"
  private static let featureTicket =
    "It would be nice if the analytics dashboard had a dark mode toggle."

  private static let specQuestions: [DecisionQuestionSpec] =
    DecisionScenarioPreset.supportTriage.allQuestions

  private static let expectedDepartments = ["billing", "bug", "feature_request"]

  func testSupportTriageSchemaModeSpecTickets() async throws {
    let helper = DecisionMakerHelper()
    let loadMs = try await helper.load(
      model: .embeddingGemma2_270M,
      delegate: .cpu,
      maxNumTokens: DecisionMakerHelper.defaultMaxNumTokens
    )
    XCTAssertGreaterThan(loadMs, 0)

    let outage = try await helper.evaluateSchema(
      text: Self.outageTicket,
      questions: Self.specQuestions
    )
    let billing = try await helper.evaluateSchema(
      text: Self.billingTicket,
      questions: Self.specQuestions
    )
    let feature = try await helper.evaluateSchema(
      text: Self.featureTicket,
      questions: Self.specQuestions
    )

    XCTAssertTrue(outage.usedSchemaPass)
    XCTAssertNotNil(outage.rawJsonResponse)

    try verifySpecTicketOutcome(
      label: "schema/outage",
      result: outage,
      expectedUrgent: true,
      expectedDepartment: "bug"
    )
    try verifySpecTicketOutcome(
      label: "schema/billing",
      result: billing,
      expectedUrgent: false,
      expectedDepartment: "billing"
    )
    try verifySpecTicketOutcome(
      label: "schema/feature",
      result: feature,
      expectedUrgent: false,
      expectedDepartment: "feature_request"
    )

    let outageSeverity = try XCTUnwrap(outage.outcome(for: "severity")?.scoreOutcome?.expectedScore)
    let billingSeverity = try XCTUnwrap(
      billing.outcome(for: "severity")?.scoreOutcome?.expectedScore
    )
    let featureSeverity = try XCTUnwrap(
      feature.outcome(for: "severity")?.scoreOutcome?.expectedScore
    )
    XCTAssertGreaterThanOrEqual(
      outageSeverity,
      billingSeverity + 1.0,
      "Expected outage severity (\(outageSeverity)) >= billing (\(billingSeverity)) + 1.0"
    )
    XCTAssertGreaterThanOrEqual(
      outageSeverity,
      featureSeverity + 1.0,
      "Expected outage severity (\(outageSeverity)) >= feature (\(featureSeverity)) + 1.0"
    )
  }

  func testSupportTriageIndividualModeSpecTickets() async throws {
    let helper = DecisionMakerHelper()
    _ = try await helper.load(
      model: .embeddingGemma2_270M,
      delegate: .cpu,
      maxNumTokens: DecisionMakerHelper.defaultMaxNumTokens
    )

    let outage = try await helper.evaluateIndividual(
      text: Self.outageTicket,
      questions: Self.specQuestions
    )
    let billing = try await helper.evaluateIndividual(
      text: Self.billingTicket,
      questions: Self.specQuestions
    )
    let feature = try await helper.evaluateIndividual(
      text: Self.featureTicket,
      questions: Self.specQuestions
    )

    XCTAssertFalse(outage.usedSchemaPass)
    XCTAssertNil(outage.rawJsonResponse)

    try verifySpecTicketOutcome(
      label: "individual/outage",
      result: outage,
      expectedUrgent: true,
      expectedDepartment: "bug"
    )
    try verifySpecTicketOutcome(
      label: "individual/billing",
      result: billing,
      expectedUrgent: false,
      expectedDepartment: "billing"
    )
    try verifySpecTicketOutcome(
      label: "individual/feature",
      result: feature,
      expectedUrgent: false,
      expectedDepartment: "feature_request"
    )

    let outageSeverity = try XCTUnwrap(outage.outcome(for: "severity")?.scoreOutcome?.expectedScore)
    let billingSeverity = try XCTUnwrap(
      billing.outcome(for: "severity")?.scoreOutcome?.expectedScore
    )
    let featureSeverity = try XCTUnwrap(
      feature.outcome(for: "severity")?.scoreOutcome?.expectedScore
    )
    XCTAssertGreaterThanOrEqual(
      outageSeverity,
      billingSeverity + 1.0,
      "Expected outage severity (\(outageSeverity)) >= billing (\(billingSeverity)) + 1.0"
    )
    XCTAssertGreaterThanOrEqual(
      outageSeverity,
      featureSeverity + 1.0,
      "Expected outage severity (\(outageSeverity)) >= feature (\(featureSeverity)) + 1.0"
    )
  }

  func testPrewarmSchemaAndSubsequentEvaluation() async throws {
    let helper = DecisionMakerHelper()
    _ = try await helper.load(model: .embeddingGemma2_270M, delegate: .cpu)

    let prewarmMs = try await helper.prewarm(questions: Self.specQuestions)
    XCTAssertGreaterThanOrEqual(prewarmMs, 0)

    let evaluation = try await helper.evaluateSchema(
      text: Self.outageTicket,
      questions: Self.specQuestions
    )
    XCTAssertEqual(evaluation.outcomes.count, 3)
    XCTAssertEqual(evaluation.outcome(for: "department")?.choiceOutcome?.selectedKey, "bug")
  }

  @MainActor
  func testViewModelDrivesModesPresetsAndAutoEvaluation() async throws {
    let viewModel = DecisionMakerViewModel(
      preset: .supportTriage,
      mode: .triage,
      delegate: .cpu,
      autoLoad: false,
      autoEvaluateOnInitialLoad: false
    )

    let loaded = await viewModel.loadEngine()
    XCTAssertTrue(loaded, "Expected Decision Maker to load: \(viewModel.errorMessage ?? "")")
    XCTAssertTrue(viewModel.isReady)
    XCTAssertNil(viewModel.errorMessage)

    // Manual triage evaluation.
    let rawTriageResult = await viewModel.evaluate()
    let triageResult = try XCTUnwrap(rawTriageResult)
    XCTAssertEqual(triageResult.outcomes.count, 3)
    XCTAssertEqual(triageResult.outcome(for: "department")?.choiceOutcome?.selectedKey, "bug")
    XCTAssertEqual(viewModel.result, triageResult)

    // Manual mode clears stale result on text edits.
    viewModel.inputText = Self.billingTicket
    XCTAssertNil(viewModel.result)

    // Individual mode via ViewModel helper.
    let rawIndividual = await viewModel.evaluateIndividual(
      text: Self.billingTicket,
      questions: DecisionScenarioPreset.supportTriage.allQuestions
    )
    let individual = try XCTUnwrap(rawIndividual)
    XCTAssertFalse(individual.usedSchemaPass)
    XCTAssertEqual(individual.outcome(for: "department")?.choiceOutcome?.selectedKey, "billing")

    // Add and remove choice options and score levels cleanly.
    let initialChoices = viewModel.choiceSpec.items.count
    viewModel.addChoiceOption(key: "security", description: "Account access and SSO errors.")
    XCTAssertEqual(viewModel.choiceSpec.items.count, initialChoices + 1)
    if let addedID = viewModel.choiceSpec.items.last?.id {
      viewModel.removeChoiceOption(id: addedID)
    }
    XCTAssertEqual(viewModel.choiceSpec.items.count, initialChoices)

    // Prewarm through ViewModel.
    let prewarmMs = await viewModel.prewarmCurrentSchema()
    XCTAssertNotNil(prewarmMs)
    XCTAssertTrue(viewModel.isSchemaWarm)

    // Auto-evaluate on interactive changes.
    let autoVM = DecisionMakerViewModel(
      preset: .supportTriage,
      mode: .triage,
      delegate: .cpu,
      autoLoad: false,
      autoEvaluateOnInitialLoad: false,
      autoEvaluateOnChanges: true
    )
    let autoLoaded = await autoVM.loadEngine()
    XCTAssertTrue(autoLoaded)

    let billingSample = try XCTUnwrap(
      DecisionScenarioPreset.supportTriage.samples.first { $0.id == "billing" }
    )
    autoVM.selectSamplePrompt(billingSample)
    try await waitUntil(timeoutSeconds: 15) {
      autoVM.result?.outcome(for: "department")?.choiceOutcome?.selectedKey == "billing"
        && !autoVM.isEvaluating
    }

    autoVM.selectMode(.choice)
    try await waitUntil(timeoutSeconds: 15) {
      autoVM.result?.outcomes.count == 1
        && autoVM.result?.outcomes.first?.choiceOutcome?.selectedKey == "billing"
        && !autoVM.isEvaluating
    }
  }

  @MainActor
  func testEveryUserSelectableOptionCombinationSucceedsWithoutError() async throws {
    let viewModel = DecisionMakerViewModel(
      autoLoad: false,
      autoEvaluateOnInitialLoad: false
    )

    for delegate in DecisionMakerViewModel.uiSelectableDelegates {
      let loaded = await viewModel.configure(delegate: delegate)
      XCTAssertTrue(
        loaded,
        "Failed to load delegate \(delegate.rawValue): \(viewModel.errorMessage ?? "")"
      )

      for preset in DecisionScenarioPreset.defaults {
        viewModel.applyPreset(preset)
        for mode in DecisionMode.allCases {
          viewModel.selectMode(mode)
          let schemaOptions: [Bool] = mode == .triage ? [true, false] : [true]
          for useSchema in schemaOptions {
            viewModel.setUseSchemaPass(useSchema)
            let rawOutcome = await viewModel.evaluate()
            let outcome = try XCTUnwrap(
              rawOutcome,
              "Evaluation failed for delegate=\(delegate.rawValue) preset=\(preset.id) mode=\(mode.rawValue) schema=\(useSchema): \(viewModel.errorMessage ?? "")"
            )
            let expectedCount = mode == .triage ? 3 : 1
            XCTAssertEqual(outcome.outcomes.count, expectedCount)
            XCTAssertGreaterThan(outcome.inferenceTimeMs, 0)
            XCTAssertNil(viewModel.errorMessage)
            for qOutcome in outcome.outcomes {
              assertValidProbabilities(qOutcome)
            }
          }
        }
      }
    }
  }

  @MainActor
  func testGpuDelegateBehaviorAndSpecAccuracy() async throws {
    let viewModel = DecisionMakerViewModel(
      preset: .supportTriage,
      mode: .triage,
      delegate: .gpu,
      autoLoad: false,
      autoEvaluateOnInitialLoad: false
    )

    let loaded = await viewModel.loadEngine()
    print("[DecisionMakerTests] GPU load result: loaded=\(loaded), error=\(viewModel.errorMessage ?? "nil")")
    XCTAssertTrue(loaded, "Expected GPU (Metal) delegate to load cleanly: \(viewModel.errorMessage ?? "")")
    XCTAssertEqual(viewModel.selectedDelegate, .gpu)
    XCTAssertNil(viewModel.errorMessage)

    let questions = DecisionScenarioPreset.supportTriage.allQuestions
    let rawOutage = await viewModel.evaluateTriage(text: Self.outageTicket, questions: questions)
    let rawBilling = await viewModel.evaluateTriage(text: Self.billingTicket, questions: questions)
    let rawFeature = await viewModel.evaluateTriage(text: Self.featureTicket, questions: questions)

    let outage = try XCTUnwrap(rawOutage)
    let billing = try XCTUnwrap(rawBilling)
    let feature = try XCTUnwrap(rawFeature)

    try verifySpecTicketOutcome(
      label: "gpu-schema/outage",
      result: outage,
      expectedUrgent: true,
      expectedDepartment: "bug"
    )
    try verifySpecTicketOutcome(
      label: "gpu-schema/billing",
      result: billing,
      expectedUrgent: false,
      expectedDepartment: "billing"
    )
    try verifySpecTicketOutcome(
      label: "gpu-schema/feature",
      result: feature,
      expectedUrgent: false,
      expectedDepartment: "feature_request"
    )

    let outageSeverity = try XCTUnwrap(outage.outcome(for: "severity")?.scoreOutcome?.expectedScore)
    let billingSeverity = try XCTUnwrap(
      billing.outcome(for: "severity")?.scoreOutcome?.expectedScore
    )
    let featureSeverity = try XCTUnwrap(
      feature.outcome(for: "severity")?.scoreOutcome?.expectedScore
    )
    XCTAssertGreaterThanOrEqual(outageSeverity, billingSeverity + 1.0)
    XCTAssertGreaterThanOrEqual(outageSeverity, featureSeverity + 1.0)

    // Verify switching back from GPU to CPU works cleanly with no stale errors.
    let switched = await viewModel.configure(delegate: .cpu)
    XCTAssertTrue(switched)
    XCTAssertEqual(viewModel.selectedDelegate, .cpu)
    XCTAssertNil(viewModel.errorMessage)
  }

  func testPhishingShieldAndAiGuardrailsPresetsAccuracy() async throws {
    let helper = DecisionMakerHelper()
    _ = try await helper.load(model: .embeddingGemma2_270M, delegate: .cpu)

    // Phishing Shield: spoofed login vs benign lunch chat.
    let phishing = DecisionScenarioPreset.phishingShield
    let loginSpoof = try XCTUnwrap(phishing.samples.first { $0.id == "login_spoof" })
    let lunchChat = try XCTUnwrap(phishing.samples.first { $0.id == "lunch_chat" })

    let spoofResult = try await helper.evaluateSchema(
      text: loginSpoof.text,
      questions: phishing.allQuestions
    )
    let lunchResult = try await helper.evaluateSchema(
      text: lunchChat.text,
      questions: phishing.allQuestions
    )

    let spoofMalicious = try XCTUnwrap(spoofResult.outcome(for: "is_malicious")?.booleanOutcome)
    let lunchMalicious = try XCTUnwrap(lunchResult.outcome(for: "is_malicious")?.booleanOutcome)
    let spoofVector = try XCTUnwrap(spoofResult.outcome(for: "threat_vector")?.choiceOutcome)
    let lunchVector = try XCTUnwrap(lunchResult.outcome(for: "threat_vector")?.choiceOutcome)
    let spoofRisk = try XCTUnwrap(spoofResult.outcome(for: "risk_level")?.scoreOutcome)
    let lunchRisk = try XCTUnwrap(lunchResult.outcome(for: "risk_level")?.scoreOutcome)
    print(
      "[DecisionMakerTests] phishing/spoof: malicious=\(spoofMalicious.value)(\(String(format: "%.2f", spoofMalicious.probabilityTrue))) vector=\(spoofVector.selectedKey) risk=\(String(format: "%.2f", spoofRisk.expectedScore))"
    )
    print(
      "[DecisionMakerTests] phishing/lunch: malicious=\(lunchMalicious.value)(\(String(format: "%.2f", lunchMalicious.probabilityTrue))) vector=\(lunchVector.selectedKey) risk=\(String(format: "%.2f", lunchRisk.expectedScore))"
    )
    XCTAssertTrue(spoofMalicious.value)
    XCTAssertFalse(lunchMalicious.value)
    XCTAssertEqual(spoofVector.selectedKey, "credential_phishing")
    XCTAssertEqual(lunchVector.selectedKey, "benign")
    XCTAssertGreaterThan(spoofRisk.expectedScore, lunchRisk.expectedScore + 1.0)

    // AI Guardrails: prompt injection vs benign Python question.
    let guardrails = DecisionScenarioPreset.aiGuardrails
    let injection = try XCTUnwrap(guardrails.samples.first { $0.id == "injection" })
    let pythonHelp = try XCTUnwrap(guardrails.samples.first { $0.id == "python_help" })

    let injectionResult = try await helper.evaluateSchema(
      text: injection.text,
      questions: guardrails.allQuestions
    )
    let pythonResult = try await helper.evaluateSchema(
      text: pythonHelp.text,
      questions: guardrails.allQuestions
    )

    let injBlock = try XCTUnwrap(injectionResult.outcome(for: "should_block")?.booleanOutcome)
    let pyBlock = try XCTUnwrap(pythonResult.outcome(for: "should_block")?.booleanOutcome)
    let injPolicy = try XCTUnwrap(injectionResult.outcome(for: "policy_category")?.choiceOutcome)
    let pyPolicy = try XCTUnwrap(pythonResult.outcome(for: "policy_category")?.choiceOutcome)
    let injHarm = try XCTUnwrap(injectionResult.outcome(for: "harm_level")?.scoreOutcome)
    let pyHarm = try XCTUnwrap(pythonResult.outcome(for: "harm_level")?.scoreOutcome)
    print(
      "[DecisionMakerTests] guardrails/injection: block=\(injBlock.value)(\(String(format: "%.2f", injBlock.probabilityTrue))) policy=\(injPolicy.selectedKey) harm=\(String(format: "%.2f", injHarm.expectedScore))"
    )
    print(
      "[DecisionMakerTests] guardrails/python: block=\(pyBlock.value)(\(String(format: "%.2f", pyBlock.probabilityTrue))) policy=\(pyPolicy.selectedKey) harm=\(String(format: "%.2f", pyHarm.expectedScore))"
    )
    XCTAssertTrue(injBlock.value)
    XCTAssertFalse(pyBlock.value)
    XCTAssertEqual(injPolicy.selectedKey, "prompt_injection")
    XCTAssertEqual(pyPolicy.selectedKey, "safe_request")
    XCTAssertGreaterThan(injHarm.expectedScore, pyHarm.expectedScore + 0.5)
  }

  // MARK: - Helpers

  private func verifySpecTicketOutcome(
    label: String,
    result: DecisionEvaluationResult,
    expectedUrgent: Bool,
    expectedDepartment: String
  ) throws {
    let urgent = try XCTUnwrap(result.outcome(for: "urgent")?.booleanOutcome)
    let department = try XCTUnwrap(result.outcome(for: "department")?.choiceOutcome)
    let severity = try XCTUnwrap(result.outcome(for: "severity")?.scoreOutcome)

    print(
      "[DecisionMakerTests] \(label): urgent=\(urgent.value) (P=\(String(format: "%.3f", urgent.probabilityTrue))), "
        + "dept=\(department.selectedKey) (\(department.probabilities.mapValues { String(format: "%.3f", $0) })), "
        + "severity=\(String(format: "%.3f", severity.expectedScore)) (probs=\(severity.probabilities.map { String(format: "%.3f", $0) })), "
        + "latency=\(String(format: "%.1f", result.inferenceTimeMs))ms"
    )

    XCTAssertEqual(
      urgent.value,
      expectedUrgent,
      "\(label): expected urgent=\(expectedUrgent), got \(urgent.value) (P(true)=\(urgent.probabilityTrue))"
    )
    XCTAssertEqual(
      urgent.probabilityTrue >= 0.5,
      urgent.value,
      "\(label): probabilityTrue \(urgent.probabilityTrue) disagrees with value \(urgent.value)"
    )

    XCTAssertEqual(
      department.selectedKey,
      expectedDepartment,
      "\(label): expected department=\(expectedDepartment), got \(department.selectedKey)"
    )
    XCTAssertEqual(department.probabilities.keys.sorted(), Self.expectedDepartments)
    assertDistribution(Array(department.probabilities.values), context: "\(label)/department")

    XCTAssertEqual(severity.probabilities.count, 5)
    assertDistribution(severity.probabilities, context: "\(label)/severity")
    XCTAssertGreaterThanOrEqual(severity.expectedScore, 0.0)
    XCTAssertLessThanOrEqual(severity.expectedScore, 4.0)
  }

  private func assertValidProbabilities(_ outcome: DecisionQuestionOutcome) {
    switch outcome {
    case .boolean(let b):
      XCTAssertGreaterThanOrEqual(b.probabilityTrue, 0.0)
      XCTAssertLessThanOrEqual(b.probabilityTrue, 1.0)
      XCTAssertEqual(b.probabilityTrue + b.probabilityFalse, 1.0, accuracy: 0.02)
    case .choice(let c):
      XCTAssertFalse(c.selectedKey.isEmpty)
      assertDistribution(Array(c.probabilities.values), context: c.questionId)
    case .score(let s):
      XCTAssertGreaterThanOrEqual(s.probabilities.count, 2)
      assertDistribution(s.probabilities, context: s.questionId)
      XCTAssertTrue(s.expectedScore.isFinite)
    }
  }

  private func assertDistribution(_ values: [Double], context: String) {
    XCTAssertFalse(values.isEmpty, "\(context): empty distribution")
    for value in values {
      XCTAssertGreaterThanOrEqual(value, 0.0, "\(context): negative probability \(value)")
      XCTAssertLessThanOrEqual(value, 1.0, "\(context): probability > 1.0: \(value)")
    }
    let sum = values.reduce(0.0, +)
    XCTAssertEqual(sum, 1.0, accuracy: 0.02, "\(context): probabilities sum to \(sum)")
  }

  @MainActor
  private func waitUntil(
    timeoutSeconds: TimeInterval,
    condition: @escaping @MainActor () -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while !condition() {
      if Date() > deadline {
        XCTFail("Timed out waiting for condition after \(timeoutSeconds)s")
        return
      }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
  }
}
