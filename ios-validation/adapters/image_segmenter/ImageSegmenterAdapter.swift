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

/// Drives the Image Segmenter iOS sample through `ImageSegmenterViewModel`.
@MainActor
public struct ImageSegmenterAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      ImageSegmenterView(
        viewModel: ImageSegmenterViewModel(
          helper: ImageSegmenterHelper(locator: locator),
          autoSegmentOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: ImageSegmenterModelOption
    switch validationCase.modelId {
    case "deeplab_v3": model = .deepLabV3
    case "hair_segmenter": model = .hairSegmenter
    case "selfie_segmenter": model = .selfieSegmenter
    case "selfie_segmenter_landscape": model = .selfieSegmenterLandscape
    case "selfie_multiclass": model = .selfieMulticlass
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: ImageSegmenterRunningMode
    switch rawMode {
    case "IMAGE": runningMode = .image
    case "VIDEO": runningMode = .video
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let confidenceCategory: String? =
      validationCase.options.has("confidenceCategory")
      ? try validationCase.options.string("confidenceCategory")
      : nil
    let delegate: ImageSegmenterDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = ImageSegmenterViewModel(
      helper: ImageSegmenterHelper(locator: session.modelLocator),
      autoSegmentOnInitialLoad: false
    )
    await session.present(ImageSegmenterView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    await viewModel.configure(
      model: model,
      delegate: delegate,
      runningMode: runningMode,
      outputCategoryMask: true,
      outputConfidenceMasks: confidenceCategory != nil
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !viewModel.isModelReady {
      throw RunnerError("ImageSegmenterViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("runningMode", wanted: runningMode, actual: viewModel.runningMode)

    if confidenceCategory != nil {
      viewModel.setDisplayStyle(.confidence)
    }

    var runs: [ValidationRun] = []
    var videoTimestampMs = 0
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let image = try session.inputCGImage(imageName)
      let (imgW, imgH) = session.pixelSize(of: image)

      let output: ImageSegmenterOutput?
      switch runningMode {
      case .image:
        output = await viewModel.segment(image: image)
      case .video:
        // Feed 3 consecutive frames at exact full resolution (matching the Python/Android spec
        // without the interactive 720px preview downsampler).
        var last: ImageSegmenterOutput?
        for _ in 0..<3 {
          last = await viewModel.segmentVideoFrame(image: image, timestampMs: videoTimestampMs)
          videoTimestampMs += 100
          if let error = viewModel.errorMessage {
            throw SampleError(error)
          }
        }
        output = last
      case .liveStream:
        throw RunnerError("Unsupported runningMode LIVE_STREAM.")
      }
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let output else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }

      let classesJSON: [[String: Any]] = output.classes.map { seg in
        [
          "index": seg.categoryIndex,
          "label": seg.label,
          "fraction": seg.fraction,
          "centroid": seg.centroid.map { ["x": $0.x, "y": $0.y] } ?? NSNull(),
        ]
      }

      let confidenceJSON: Any
      if let wantedCategory = confidenceCategory,
        let conf = output.confidenceStats(labeled: wantedCategory)
      {
        confidenceJSON = [
          "category": conf.label,
          "index": conf.categoryIndex,
          "count": output.confidenceStats.count,
          "width": conf.width,
          "height": conf.height,
          "channels": conf.channels,
          "min": Double(conf.minConfidence),
          "max": Double(conf.peakConfidence),
          "nonFinite": conf.nonFiniteCount,
          "fraction": conf.activeFraction,
          "centroid": conf.centroid.map { ["x": $0.x, "y": $0.y] } ?? NSNull(),
        ]
      } else {
        confidenceJSON = NSNull()
      }

      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "imageWidth": imgW,
            "imageHeight": imgH,
            "maskWidth": output.width,
            "maskHeight": output.height,
            "labels": output.labels,
            "classes": classesJSON,
            "confidence": confidenceJSON,
          ]
        )
      )
    }
    return runs
  }
}
