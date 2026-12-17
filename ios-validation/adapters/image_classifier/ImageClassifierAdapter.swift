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

/// Drives the Image Classifier iOS sample through `ImageClassifierViewModel`.
@MainActor
public struct ImageClassifierAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      ImageClassifierView(
        viewModel: ImageClassifierViewModel(
          locator: locator,
          autoClassifyOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: ImageClassifierModelOption
    switch validationCase.modelId {
    case "efficientnet_lite0": model = .efficientnetLite0
    case "efficientnet_lite2": model = .efficientnetLite2
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: ImageClassifierRunningModeOption
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let maxResults = try validationCase.options.int("maxResults")
    let threshold: Float =
      validationCase.options.has("scoreThreshold")
      ? try validationCase.options.float("scoreThreshold")
      : 0.0
    let delegate: ImageClassifierDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = ImageClassifierViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoClassifyOnInitialLoad: false
    )
    await session.present(ImageClassifierView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      maxResults: maxResults,
      scoreThreshold: threshold,
      runningMode: runningMode
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("ImageClassifierViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("maxResults", wanted: maxResults, actual: viewModel.maxResults)
    try requireApplied("scoreThreshold", wanted: threshold, actual: viewModel.scoreThreshold)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let categories: [ImageClassificationCategory]?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        let res = await viewModel.classify(image: image)
        categories = res?.categories
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoResult = await viewModel.classifyVideo(at: videoURL, frameIntervalMs: 100)
        categories = videoResult?.frames.last?.categories
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let categories else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "categories": categories.map { cat -> [String: Any] in
              [
                "label": cat.label,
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
