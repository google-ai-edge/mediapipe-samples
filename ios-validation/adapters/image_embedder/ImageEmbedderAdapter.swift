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

/// Drives the Image Embedder iOS sample through `ImageEmbedderViewModel`.
@MainActor
public struct ImageEmbedderAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      ImageEmbedderView(
        viewModel: ImageEmbedderViewModel(
          locator: locator,
          autoCompareOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: ImageEmbedderModelOption
    switch validationCase.modelId {
    case "mobilenet_v3_small": model = .mobilenetV3Small
    case "mobilenet_v3_large": model = .mobilenetV3Large
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: ImageEmbedderRunningModeOption
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let l2Normalize = try validationCase.options.bool("l2Normalize")
    let quantize = try validationCase.options.bool("quantize")
    let delegate: ImageEmbedderDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = ImageEmbedderViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoCompareOnInitialLoad: false
    )
    await session.present(ImageEmbedderView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      l2Normalize: l2Normalize,
      quantize: quantize,
      runningMode: runningMode
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("ImageEmbedderViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("l2Normalize", wanted: l2Normalize, actual: viewModel.l2Normalize)
    try requireApplied("quantize", wanted: quantize, actual: viewModel.quantize)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let pair = try step.objectArray("pair")
      guard pair.count == 2,
        let firstAsset = pair[0]["image"] as? String,
        let secondAsset = pair[1]["image"] as? String
      else {
        throw RunnerError("Step \(step.key) 'pair' must have two image entries.")
      }
      let firstURL = try session.inputFile(firstAsset)
      let secondURL = try session.inputFile(secondAsset)
      let firstData = try Data(contentsOf: firstURL)
      let secondData = try Data(contentsOf: secondURL)

      viewModel.slotA = ImageSlotState(
        samplePhoto: .burger,
        customImageData: firstData,
        customMediaLabel: firstAsset,
        isVideo: runningMode == .video
      )
      viewModel.slotB = ImageSlotState(
        samplePhoto: .burgerCrop,
        customImageData: secondData,
        customMediaLabel: secondAsset,
        isVideo: runningMode == .video
      )

      let result: ImageComparisonResult?
      switch runningMode {
      case .image:
        result = await viewModel.compare(.imageURL(firstURL), .imageURL(secondURL))
      case .video:
        let firstVideo = try await session.inputVideoURL(firstAsset)
        let secondVideo = try await session.inputVideoURL(secondAsset)
        result = await viewModel.compare(
          .videoFrame(firstVideo, timestampMs: 0),
          .videoFrame(secondVideo, timestampMs: 100)
        )
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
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
}
