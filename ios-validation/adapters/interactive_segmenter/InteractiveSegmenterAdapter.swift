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

/// Drives the Interactive Segmenter iOS sample through `InteractiveSegmenterViewModel`.
@MainActor
public struct InteractiveSegmenterAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      InteractiveSegmenterView(
        viewModel: InteractiveSegmenterViewModel(
          locator: locator,
          autoSegmentOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "magic_touch" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = InteractiveSegmenterModelOption.magicTouch
    try session.usesModelAsset(model.assetFilename)

    let selectMode = try validationCase.options.string("select")
    let delegate: InteractiveSegmenterDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let probesSpec = validationCase.fixtureObject("probes") ?? [:]

    let viewModel = InteractiveSegmenterViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoSegmentOnInitialLoad: false
    )
    await session.present(InteractiveSegmenterView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(model: model, delegate: delegate)
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("InteractiveSegmenterViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let imageName = try step.string("image")
      let image = try session.inputCGImage(imageName)
      let imageSet = await viewModel.setImage(image, label: step.key)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      if !imageSet {
        throw RunnerError("Failed to set image \(imageName) for \(step.key).")
      }

      var strokes: [InteractiveStroke] = []
      switch selectMode {
      case "point":
        let pt = try step.doubleArray("point")
        guard pt.count >= 2 else {
          throw RunnerError("Step \(step.key) 'point' must have 2 coordinates.")
        }
        strokes.append(
          InteractiveStroke.point(NormalizedPoint(x: pt[0], y: pt[1]), brushMode: .positive)
        )
      case "lasso":
        let box = try step.doubleArray("lasso")
        guard box.count >= 4 else {
          throw RunnerError("Step \(step.key) 'lasso' must have 4 coordinates.")
        }
        strokes.append(
          InteractiveStroke.lassoBox(minX: box[0], minY: box[1], maxX: box[2], maxY: box[3])
        )
      default:
        throw RunnerError("Unsupported select mode \"\(selectMode)\".")
      }

      if step.has("negativeStroke") {
        let neg = try step.doubleArray("negativeStroke")
        guard neg.count >= 4 else {
          throw RunnerError("Step \(step.key) 'negativeStroke' must have 4 coordinates.")
        }
        strokes.append(
          InteractiveStroke.line(
            from: NormalizedPoint(x: neg[0], y: neg[1]),
            to: NormalizedPoint(x: neg[2], y: neg[3]),
            steps: 25,
            brushMode: .negative
          )
        )
      }

      let result = await viewModel.segment(strokes: strokes)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither a mask nor an error.")
      }

      let inputImage = viewModel.inputImage ?? image
      let (imgW, imgH) = session.pixelSize(of: inputImage)

      var minVal = Float.greatestFiniteMagnitude
      var maxVal = -Float.greatestFiniteMagnitude
      var nonFinite = 0
      for v in result.confidenceMask {
        if v.isFinite {
          if v < minVal { minVal = v }
          if v > maxVal { maxVal = v }
        } else {
          nonFinite += 1
        }
      }
      let resolvedMin = minVal == Float.greatestFiniteMagnitude ? 0.0 : Double(minVal)
      let resolvedMax = maxVal == -Float.greatestFiniteMagnitude ? 0.0 : Double(maxVal)

      var probesJSON: [String: Bool] = [:]
      for (name, rawCoords) in probesSpec {
        if let arr = rawCoords as? [NSNumber], arr.count >= 2 {
          probesJSON[name] = result.isSelected(
            at: NormalizedPoint(x: arr[0].doubleValue, y: arr[1].doubleValue)
          )
        }
      }

      let centroidJSON: Any =
        result.centroid.map { ["x": $0.x, "y": $0.y] } ?? NSNull()
      let boundsJSON: Any =
        result.boundingBox.map {
          ["minX": $0.minX, "maxX": $0.maxX, "minY": $0.minY, "maxY": $0.maxY]
        } ?? NSNull()

      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "imageWidth": imgW,
            "imageHeight": imgH,
            "mask": [
              "width": result.maskWidth,
              "height": result.maskHeight,
              "channels": 1,
              "min": resolvedMin,
              "max": resolvedMax,
              "nonFinite": nonFinite,
            ],
            "fraction": result.selectedFraction,
            "centroid": centroidJSON,
            "bounds": boundsJSON,
            "probes": probesJSON,
          ]
        )
      )
    }
    return runs
  }
}
