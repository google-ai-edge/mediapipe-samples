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

/// Drives the Universal Embedder iOS sample through `UniversalEmbedderViewModel`.
@MainActor
public struct UniversalEmbedderAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      UniversalEmbedderView(
        viewModel: UniversalEmbedderViewModel(
          locator: locator,
          autoCompareOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "embeddinggemma2_text_vision_440m" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = UniversalEmbedderModelOption.embeddingGemma2
    try session.usesModelAsset(model.assetFilename)

    let l2Normalize = try validationCase.options.bool("l2Normalize")
    let delegate: UniversalEmbedderDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = UniversalEmbedderViewModel(
      model: model,
      delegate: delegate,
      l2Normalize: l2Normalize,
      locator: session.modelLocator,
      autoLoad: false,
      autoCompareOnInitialLoad: false,
      autoCompareOnChanges: false
    )
    await session.present(UniversalEmbedderView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(delegate: delegate, l2Normalize: l2Normalize)
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("UniversalEmbedderViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("l2Normalize", wanted: l2Normalize, actual: viewModel.l2Normalize)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let pair = try step.objectArray("pair")
      guard pair.count == 2 else {
        throw RunnerError("Step \(step.key) 'pair' must have two inputs.")
      }
      try applySlot(&viewModel.slotA, input: pair[0], session: session)
      try applySlot(&viewModel.slotB, input: pair[1], session: session)

      let result = await viewModel.compare()
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: ["similarity": result.similarity]
        )
      )
    }
    return runs
  }

  private func applySlot(
    _ slot: inout EmbedderSlotState,
    input: [String: Any],
    session: SampleSession
  ) throws {
    if let text = input["text"] as? String {
      if text != text.trimmingCharacters(in: .whitespacesAndNewlines) {
        throw RunnerError("The sample trims slot text, which would alter \"\(text)\".")
      }
      slot.modality = .text
      slot.text = text
      slot.customImageData = nil
      slot.customImageLabel = nil
    } else if let imageName = input["image"] as? String {
      let url = try session.inputFile(imageName)
      let data = try Data(contentsOf: url)
      slot.modality = .image
      slot.customImageData = data
      slot.customImageLabel = imageName
    } else {
      throw RunnerError("Unsupported pair input entry: \(input).")
    }
  }
}
