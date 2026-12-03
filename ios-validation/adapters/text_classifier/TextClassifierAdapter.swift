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

/// Drives the Text Classifier iOS sample through `TextClassifierViewModel`.
@MainActor
public struct TextClassifierAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      TextClassifierView(
        viewModel: TextClassifierViewModel(
          locator: locator,
          autoClassifyOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: TextClassifierModelOption
    switch validationCase.modelId {
    case "bert_classifier": model = .mobileBert
    case "average_word_classifier": model = .wordVec
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let delegate: TextClassifierDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = TextClassifierViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoClassifyOnInitialLoad: false
    )
    await session.present(TextClassifierView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(model: model, delegate: delegate)
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("TextClassifierViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let text = try step.string("text")
      viewModel.inputText = text
      let output = await viewModel.classify()
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let output else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      try requireApplied("input text", wanted: text, actual: viewModel.inputText)
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "categories": output.categories.map { cat -> [String: Any] in
              [
                "label": cat.rawLabel,
                "score": Double(cat.score),
              ]
            }
          ]
        )
      )
    }
    return runs
  }
}
