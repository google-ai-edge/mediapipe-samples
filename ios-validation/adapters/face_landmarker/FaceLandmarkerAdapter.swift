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

/// Drives the Face Landmarker iOS sample through `FaceLandmarkerViewModel`.
@MainActor
public struct FaceLandmarkerAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      FaceLandmarkerView(
        viewModel: FaceLandmarkerViewModel(
          autoDetectOnInitialLoad: true,
          modelLocator: locator
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "face_landmarker" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(FaceLandmarkerHelper.modelFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: FaceLandmarkerRunningMode
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let numFaces = try validationCase.options.int("numFaces")
    let outputBlendshapes = try validationCase.options.bool("outputFaceBlendshapes")
    let outputMatrices = try validationCase.options.bool("outputFacialTransformationMatrixes")
    let delegate: FaceLandmarkerDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = FaceLandmarkerViewModel(
      autoDetectOnInitialLoad: false,
      modelLocator: session.modelLocator
    )
    await session.present(FaceLandmarkerView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    await viewModel.configure(
      numFaces: numFaces,
      outputFaceBlendshapes: outputBlendshapes,
      outputFacialTransformationMatrixes: outputMatrices,
      delegate: delegate,
      runningMode: runningMode
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !viewModel.isReady {
      throw RunnerError("FaceLandmarkerViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("numFaces", wanted: numFaces, actual: viewModel.numFaces)
    try requireApplied(
      "outputFaceBlendshapes",
      wanted: outputBlendshapes,
      actual: viewModel.outputFaceBlendshapes
    )
    try requireApplied(
      "outputFacialTransformationMatrixes",
      wanted: outputMatrices,
      actual: viewModel.outputFacialTransformationMatrixes
    )

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let output: FaceLandmarkerOutput?
      switch runningMode {
      case .image:
        let image = try session.inputCGImage(imageName)
        viewModel.currentImage = image
        output = await viewModel.detect(image: image)
      case .video:
        let videoURL = try await session.inputVideoURL(imageName)
        let videoOutput = await viewModel.detectVideo(at: videoURL, intervalMs: 100)
        output = videoOutput?.frameResults.last
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let output else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      var values: [String: Double] = [:]
      for b in output.faces.first?.blendshapes ?? [] {
        values[b.categoryName] = Double(b.score)
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "faces": output.faces.map { face -> [String: Any] in
              [
                "landmarks": face.landmarks.map { [Double($0.x), Double($0.y)] }
              ]
            },
            "blendshapeCounts": output.blendshapeCounts,
            "matrixShapes": output.matrixShapes,
            "values": values,
          ]
        )
      )
    }
    return runs
  }
}
