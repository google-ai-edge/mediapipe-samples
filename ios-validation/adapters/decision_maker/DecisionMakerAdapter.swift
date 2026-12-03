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
import SwiftUI
import ValidationRunner

/// Drives the Decision Maker iOS sample through `DecisionMakerViewModel` in both `schema`
/// (`evaluateJson` triage) and `individual` modes.
@MainActor
public struct DecisionMakerAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      DecisionMakerView(
        viewModel: DecisionMakerViewModel(
          locator: locator,
          autoEvaluateOnInitialLoad: false
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "embeddinggemma2_text_270m" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = DecisionMakerModelOption.embeddingGemma2_270M
    try session.usesModelAsset(model.assetFilename)

    let evaluateMode = try validationCase.options.string("evaluate")
    guard evaluateMode == "schema" || evaluateMode == "individual" else {
      throw RunnerError("Unsupported evaluate mode: \(evaluateMode).")
    }
    let useSchemaPass = (evaluateMode == "schema")
    let delegate: DecisionMakerDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    guard let questionsSpec = validationCase.fixtureObject("questions"),
      let urgentSpec = questionsSpec["urgent"] as? [String: Any],
      let condition = urgentSpec["condition"] as? String,
      let deptSpec = questionsSpec["department"] as? [String: Any],
      let criteriaMap = deptSpec["criteria"] as? [String: String],
      let severitySpec = questionsSpec["severity"] as? [String: Any],
      let rubric = severitySpec["rubric"] as? [String]
    else {
      throw RunnerError("Decision maker case has a malformed 'questions' fixture.")
    }

    let threshold = (urgentSpec["threshold"] as? NSNumber)?.floatValue ?? 0.5
    let deptInstructions = (deptSpec["instructions"] as? String) ?? ""
    let severityInstructions = (severitySpec["instructions"] as? String) ?? ""

    let viewModel = DecisionMakerViewModel(
      mode: .triage,
      model: model,
      delegate: delegate,
      useSchemaPass: useSchemaPass,
      locator: session.modelLocator,
      autoLoad: false,
      autoEvaluateOnInitialLoad: false,
      autoEvaluateOnChanges: false
    )
    await session.present(DecisionMakerView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      useSchemaPass: useSchemaPass
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("DecisionMakerViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("useSchemaPass", wanted: useSchemaPass, actual: viewModel.useSchemaPass)

    viewModel.selectMode(.triage)
    viewModel.booleanSpec = DecisionBooleanSpec(
      id: "urgent",
      title: "Urgency",
      condition: condition,
      threshold: threshold,
      normalizePrior: false
    )
    viewModel.choiceSpec = DecisionChoiceSpec(
      id: "department",
      title: "Department",
      instructions: deptInstructions,
      items: criteriaMap.keys.sorted().map { key in
        DecisionChoiceItem(key: key, description: criteriaMap[key] ?? "")
      },
      normalizePrior: false
    )
    viewModel.scoreSpec = DecisionScoreSpec(
      id: "severity",
      title: "Severity",
      instructions: severityInstructions,
      levels: rubric.enumerated().map { idx, text in
        DecisionScoreLevel(label: "Level \(idx)", rubricText: text)
      }
    )

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let text = try step.string("text")
      if text != text.trimmingCharacters(in: .whitespacesAndNewlines) {
        throw RunnerError("The sample trims input text, which would alter \"\(text)\".")
      }
      viewModel.inputText = text
      let result = await viewModel.evaluate()
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither outcomes nor an error.")
      }
      guard
        let urgent = result.outcome(for: "urgent")?.booleanOutcome,
        let department = result.outcome(for: "department")?.choiceOutcome,
        let severity = result.outcome(for: "severity")?.scoreOutcome
      else {
        throw SampleError("Decision evaluation did not return all three triage outcomes.")
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "urgent": [
              "value": urgent.value,
              "probabilityTrue": urgent.probabilityTrue,
            ],
            "department": [
              "selected": department.selectedKey,
              "probabilities": department.probabilities,
            ],
            "severity": [
              "expectedScore": severity.expectedScore,
              "probabilities": severity.probabilities,
            ],
          ]
        )
      )
    }
    return runs
  }
}
