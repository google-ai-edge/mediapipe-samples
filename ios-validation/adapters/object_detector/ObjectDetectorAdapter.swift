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

/// Drives the Object Detector iOS sample through `ObjectDetectorViewModel`.
@MainActor
public struct ObjectDetectorAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      ObjectDetectorView(
        viewModel: ObjectDetectorViewModel(
          locator: locator,
          autoDetectSampleOnLaunch: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: ObjectDetectorModelOption
    switch validationCase.modelId {
    case "efficientdet_lite0_int8": model = .efficientDetLite0Int8
    case "efficientdet_lite0_float32": model = .efficientDetLite0Float32
    case "efficientdet_lite2_float32": model = .efficientDetLite2Float32
    case "ssd_mobilenet_v2_float32": model = .ssdMobileNetV2Float32
    case "ssd_mobilenet_v2_float16": model = .ssdMobileNetV2Float16
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: ObjectDetectorRunningMode
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let threshold = try validationCase.options.float("scoreThreshold")
    let delegate: ObjectDetectorDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = ObjectDetectorViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoDetectSampleOnLaunch: false
    )
    await session.present(ObjectDetectorView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      scoreThreshold: threshold,
      runningMode: runningMode
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("ObjectDetectorViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("runningMode", wanted: runningMode, actual: viewModel.currentRunningMode)
    try requireApplied("scoreThreshold", wanted: threshold, actual: viewModel.scoreThreshold)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let frame: ObjectDetectionFrame?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        frame = await viewModel.detect(image: image, label: step.key)
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoResult = await viewModel.detect(videoURL: videoURL, sampleIntervalMs: 100)
        frame = videoResult?.frames.last
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let frame else {
        throw RunnerError(
          "The sample finished \(step.key) with neither a result nor an error."
        )
      }
      let detections: [[String: Any]] = frame.detections.map { item in
        [
          "label": item.label,
          "score": Double(item.score),
          "box": [
            "x": Double(item.pixelRect.origin.x),
            "y": Double(item.pixelRect.origin.y),
            "width": Double(item.pixelRect.width),
            "height": Double(item.pixelRect.height),
          ],
        ]
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "imageWidth": frame.imageWidth,
            "imageHeight": frame.imageHeight,
            "detections": detections,
          ]
        )
      )
    }
    return runs
  }
}
