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

/// Drives the Hand Landmarker iOS sample through `HandLandmarkerViewModel`.
@MainActor
public struct HandLandmarkerAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      HandLandmarkerView(
        viewModel: HandLandmarkerViewModel(
          locator: locator,
          autoDetectOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "hand_landmarker" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = HandLandmarkerModelOption.full
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: HandLandmarkerRunningMode
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let numHands = try validationCase.options.int("numHands")
    let delegate: HandLandmarkerDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = HandLandmarkerViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoDetectOnInitialLoad: false
    )
    await session.present(HandLandmarkerView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      runningMode: runningMode,
      numHands: numHands
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("HandLandmarkerViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("runningMode", wanted: runningMode, actual: viewModel.runningMode)
    try requireApplied("numHands", wanted: numHands, actual: viewModel.numHands)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let frame: HandLandmarkerFrameResult?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        frame = await viewModel.detect(image: image)
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoResult = await viewModel.detectVideo(at: videoURL, intervalMs: 100)
        frame = videoResult?.frames.last
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let frame else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "hands": frame.hands.map { hand -> [String: Any] in
              [
                "landmarks": hand.landmarks.map { [Double($0.x), Double($0.y)] },
                "handedness": hand.handedness?.categoryName as Any,
                "handednessScore": hand.handedness.map { Double($0.score) } as Any,
              ]
            }
          ]
        )
      )
    }
    return runs
  }
}
