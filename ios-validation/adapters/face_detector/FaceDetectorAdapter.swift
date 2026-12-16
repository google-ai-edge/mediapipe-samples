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

/// Drives the Face Detector iOS sample through `FaceDetectorViewModel`.
@MainActor
public struct FaceDetectorAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      FaceDetectorView(
        viewModel: FaceDetectorViewModel(
          locator: locator,
          autoDetectOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: FaceDetectorModelOption
    switch validationCase.modelId {
    case "blaze_face_short_range": model = .shortRange
    case "blaze_face_full_range": model = .fullRange
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: FaceDetectorRunningMode
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let delegate: FaceDetectorDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = FaceDetectorViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoDetectOnInitialLoad: false
    )
    await session.present(FaceDetectorView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      runningMode: runningMode
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("FaceDetectorViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("runningMode", wanted: runningMode, actual: viewModel.activeRunningMode)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let frame: FaceDetectionResult?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        frame = await viewModel.detect(image: image)
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoResult = await viewModel.detectVideo(at: videoURL, frameIntervalMs: 100)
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
      let detections: [[String: Any]] = frame.faces.map { face in
        [
          "score": Double(face.score),
          "box": [
            "x": Double(face.boundingBoxPixels.origin.x),
            "y": Double(face.boundingBoxPixels.origin.y),
            "width": Double(face.boundingBoxPixels.width),
            "height": Double(face.boundingBoxPixels.height),
          ],
          "keypoints": face.keypoints.map { [Double($0.x), Double($0.y)] },
        ]
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "imageWidth": Int(frame.imageSize.width.rounded()),
            "imageHeight": Int(frame.imageSize.height.rounded()),
            "detections": detections,
          ]
        )
      )
    }
    return runs
  }
}
