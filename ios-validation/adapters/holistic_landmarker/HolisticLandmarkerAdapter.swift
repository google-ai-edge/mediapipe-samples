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

/// Drives the Holistic Landmarker iOS sample through `HolisticLandmarkerViewModel`.
@MainActor
public struct HolisticLandmarkerAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      HolisticLandmarkerView(
        viewModel: HolisticLandmarkerViewModel(
          locator: locator,
          autoDetectOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "holistic_landmarker" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = HolisticLandmarkerModelOption.holisticLandmarker
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: HolisticRunningModeOption
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let outputBlendshapes = try validationCase.options.bool("outputFaceBlendshapes")
    let outputMask = try validationCase.options.bool("outputSegmentationMask")
    let delegate: HolisticLandmarkerDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = HolisticLandmarkerViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoDetectOnInitialLoad: false
    )
    await session.present(HolisticLandmarkerView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      delegate: delegate,
      runningMode: runningMode,
      outputFaceBlendshapes: outputBlendshapes,
      outputPoseSegmentationMask: outputMask
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("HolisticLandmarkerViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied(
      "outputFaceBlendshapes",
      wanted: outputBlendshapes,
      actual: viewModel.outputFaceBlendshapes
    )
    try requireApplied(
      "outputSegmentationMask",
      wanted: outputMask,
      actual: viewModel.outputPoseSegmentationMask
    )

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let output: HolisticLandmarkerOutput?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        output = await viewModel.detect(image: image)
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoResult = await viewModel.loadCustomVideo(
          url: videoURL,
          label: step.key,
          inferenceIntervalMs: 100
        )
        output = videoResult?.frames.last
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let output else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }

      func group(_ points: [HolisticNormalizedLandmark]) -> [[String: Any]] {
        if points.isEmpty { return [] }
        return [["landmarks": points.map { [Double($0.x), Double($0.y)] }]]
      }

      let maskJSON: Any
      if let mask = output.segmentationMask {
        let centroid: Any =
          mask.foregroundFraction > 0
          ? ["x": mask.centroidX, "y": mask.centroidY]
          : NSNull()
        maskJSON = [
          "width": mask.width,
          "height": mask.height,
          "channels": mask.channels,
          "imageWidth": Int(output.imageSize.width.rounded()),
          "imageHeight": Int(output.imageSize.height.rounded()),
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
            "pose": group(output.poseLandmarks),
            "face": group(output.faceLandmarks),
            "leftHand": group(output.leftHandLandmarks),
            "rightHand": group(output.rightHandLandmarks),
            "blendshapeCount": output.faceBlendshapes.count,
            "mask": maskJSON,
          ]
        )
      )
    }
    return runs
  }
}
