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

/// Drives the Text Embedder iOS sample through `TextEmbedderViewModel`.
@MainActor
public struct TextEmbedderAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      TextEmbedderView(
        viewModel: TextEmbedderViewModel(
          locator: locator,
          autoCompareOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: TextEmbedderModelOption
    switch validationCase.modelId {
    case "universal_sentence_encoder": model = .universalSentenceEncoder
    case "embedding_gemma": model = .embeddingGemma
    case "bert_embedder": model = .mobileBert
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let l2Normalize = try validationCase.options.bool("l2Normalize")
    let quantize = try validationCase.options.bool("quantize")
    let delegate: TextEmbedderDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = TextEmbedderViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoCompareOnInitialLoad: false
    )
    await session.present(TextEmbedderView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      l2Normalize: l2Normalize,
      quantize: quantize,
      contextMode: TextEmbedderContextMode.none
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("TextEmbedderViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("l2Normalize", wanted: l2Normalize, actual: viewModel.l2Normalize)
    try requireApplied("quantize", wanted: quantize, actual: viewModel.quantize)
    try requireApplied("contextMode", wanted: TextEmbedderContextMode.none, actual: viewModel.contextMode)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let pair = try step.objectArray("pair")
      guard pair.count == 2,
        let first = pair[0]["text"] as? String,
        let second = pair[1]["text"] as? String
      else {
        throw RunnerError("Step \(step.key) 'pair' must have two text entries.")
      }
      viewModel.firstText = first
      viewModel.secondText = second
      let result = await viewModel.compare()
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      try requireApplied("first text", wanted: first, actual: viewModel.firstText)
      try requireApplied("second text", wanted: second, actual: viewModel.secondText)
      runs.append(
        ValidationRun(
          key: step.key,
          data: ["similarity": result.similarity]
        )
      )
    }
    return runs
  }
}
