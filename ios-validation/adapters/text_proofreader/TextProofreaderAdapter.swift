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

/// Drives the Text Proofreader iOS sample through `TextProofreaderViewModel`.
@MainActor
public struct TextProofreaderAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      TextProofreaderView(
        viewModel: TextProofreaderViewModel(
          locator: locator,
          autoRunOnInitialLoad: false
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "gemma_200m" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = TextProofreaderModelOption.gemma200M
    try session.usesModelAsset(model.assetFilename)

    let delegate: TextProofreaderDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = TextProofreaderViewModel(
      model: model,
      delegate: delegate,
      isStreamingEnabled: false,
      locator: session.modelLocator,
      autoLoad: false,
      autoRunOnInitialLoad: false
    )
    await session.present(TextProofreaderView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      streamingEnabled: false
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("TextProofreaderViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let text = try step.string("text")
      if text != text.trimmingCharacters(in: .whitespacesAndNewlines) {
        throw RunnerError(
          "The sample would proofread \"\(text.trimmingCharacters(in: .whitespacesAndNewlines))\" for \"\(text)\"."
        )
      }
      viewModel.inputText = text
      let output = await viewModel.proofread(streaming: false)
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
            "proofreadText": output.proofreadText,
            "corrections": output.corrections.map { correction -> [String: Any] in
              [
                "type": correction.type.rawValue.uppercased(),
                "text": correction.text,
              ]
            },
          ]
        )
      )
    }
    return runs
  }
}
