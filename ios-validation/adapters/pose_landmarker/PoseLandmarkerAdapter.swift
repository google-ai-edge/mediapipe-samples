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

/// Drives the Pose Landmarker iOS sample through `PoseLandmarkerViewModel`.
@MainActor
public struct PoseLandmarkerAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      PoseLandmarkerView(
        viewModel: PoseLandmarkerViewModel(
          locator: locator,
          autoDetectOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: PoseLandmarkerModelOption
    switch validationCase.modelId {
    case "pose_landmarker_lite": model = .lite
    case "pose_landmarker_full": model = .full
    case "pose_landmarker_heavy": model = .heavy
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: PoseLandmarkerRunningMode
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let outputMasks = try validationCase.options.bool("outputSegmentationMasks")
    let delegate: PoseLandmarkerDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = PoseLandmarkerViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoDetectOnInitialLoad: false
    )
    await session.present(PoseLandmarkerView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      runningMode: runningMode,
      outputSegmentationMasks: outputMasks
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("PoseLandmarkerViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied(
      "outputSegmentationMasks",
      wanted: outputMasks,
      actual: viewModel.outputSegmentationMasks
    )

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let frame: PoseLandmarkerDetectionResult?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        frame = await viewModel.detect(image: image)
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoResult = await viewModel.detectVideo(at: videoURL, frameIntervalMs: 100)
        frame = videoResult?.frameResults.last
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let frame else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }

      let maskJSON: Any
      if let mask = frame.poses.first?.segmentationMask {
        let centroid: Any =
          mask.foregroundFraction > 0
          ? ["x": mask.centroidX, "y": mask.centroidY]
          : NSNull()
        maskJSON = [
          "width": mask.width,
          "height": mask.height,
          "channels": mask.channels,
          "imageWidth": Int(frame.imageSize.width.rounded()),
          "imageHeight": Int(frame.imageSize.height.rounded()),
          "min": Double(mask.minConfidence),
          "max": Double(mask.maxConfidence),
          "nonFinite": mask.nonFiniteCount,
          "fraction": mask.foregroundFraction,
          "centroid": centroid,
        ]
      } else {
        maskJSON = NSNull()
      }

      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "poses": frame.poses.map { pose -> [String: Any] in
              [
                "landmarks": pose.landmarks.map { [Double($0.x), Double($0.y)] }
              ]
            },
            "mask": maskJSON,
          ]
        )
      )
    }
    return runs
  }
}
