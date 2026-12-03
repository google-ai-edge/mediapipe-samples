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

/// Drives the Language Detector iOS sample through `LanguageDetectorViewModel`.
@MainActor
public struct LanguageDetectorAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      LanguageDetectorView(
        viewModel: LanguageDetectorViewModel(
          locator: locator,
          autoDetectOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "language_detector" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(LanguageDetectorHelper.modelAssetFilename)

    let delegate: LanguageDetectorDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = LanguageDetectorViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoDetectOnInitialLoad: false
    )
    await session.present(LanguageDetectorView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(delegate: delegate, maxResults: 5)
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("LanguageDetectorViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let text = try step.string("text")
      let output = await viewModel.detect(text: text)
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
            "categories": output.predictions.map { pred -> [String: Any] in
              [
                "label": pred.languageCode,
                "score": Double(pred.probability),
              ]
            }
          ]
        )
      )
    }
    return runs
  }
}
