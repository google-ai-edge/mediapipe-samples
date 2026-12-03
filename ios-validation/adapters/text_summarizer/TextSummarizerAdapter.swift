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

/// Drives the Text Summarizer iOS sample through `TextSummarizerViewModel`.
@MainActor
public struct TextSummarizerAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      TextSummarizerView(
        viewModel: TextSummarizerViewModel(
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
    let model = TextSummarizerModelOption.gemma200M
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("summaryMode")
    let summaryMode: TextSummarizerModeOption
    switch rawMode {
    case "KEYPOINTS": summaryMode = .keyPoints
    case "TLDR": summaryMode = .tldr
    default:
      throw RunnerError("Unsupported summaryMode \(rawMode).")
    }

    let delegate: TextSummarizerDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = TextSummarizerViewModel(
      model: model,
      mode: summaryMode,
      delegate: delegate,
      streamingEnabled: false,
      locator: session.modelLocator,
      autoLoad: false,
      autoRunOnInitialLoad: false
    )
    await session.present(TextSummarizerView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      mode: summaryMode,
      delegate: delegate,
      streamingEnabled: false
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("TextSummarizerViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("summaryMode", wanted: summaryMode, actual: viewModel.selectedMode)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let text = try step.string("text")
      if text != text.trimmingCharacters(in: .whitespacesAndNewlines) {
        throw RunnerError(
          "The sample would summarize \"\(text.trimmingCharacters(in: .whitespacesAndNewlines))\" for \"\(text)\"."
        )
      }
      viewModel.inputText = text
      let output = await viewModel.summarize(streaming: false)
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
          data: ["summary": output.summary]
        )
      )
    }
    return runs
  }
}
