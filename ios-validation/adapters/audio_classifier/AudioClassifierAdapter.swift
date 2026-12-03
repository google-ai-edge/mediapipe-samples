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

/// Drives the Audio Classifier iOS sample through `AudioClassifierViewModel`.
@MainActor
public struct AudioClassifierAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      AudioClassifierView(
        viewModel: AudioClassifierViewModel(
          locator: locator,
          autoClassifyOnInitialLoad: true
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "yamnet" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = AudioClassifierModelOption.yamnet
    try session.usesModelAsset(model.assetFilename)

    let rawMode = try validationCase.options.string("runningMode")
    let runningMode: AudioClassifierRunningModeOption
    switch rawMode {
    case "AUDIO_CLIPS": runningMode = .audioClips
    case "AUDIO_STREAM": runningMode = .audioStream
    default:
      throw RunnerError("Unsupported runningMode \(rawMode).")
    }
    let maxResults = try validationCase.options.int("maxResults")
    let delegate: AudioClassifierDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = AudioClassifierViewModel(
      locator: session.modelLocator,
      autoLoad: false,
      autoClassifyOnInitialLoad: false
    )
    await session.present(AudioClassifierView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      model: model,
      delegate: delegate,
      clipRunningMode: runningMode,
      maxResults: maxResults,
      scoreThreshold: 0.0
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("AudioClassifierViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("runningMode", wanted: runningMode, actual: viewModel.clipRunningMode)
    try requireApplied("maxResults", wanted: maxResults, actual: viewModel.maxResults)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let audioAsset = try step.string("audio")
      let audioURL = try session.inputFile(audioAsset)
      let result = await viewModel.classifyAudioFile(at: audioURL)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "results": result.windows.map { window -> [String: Any] in
              [
                "timestampMs": window.timestampMs,
                "categories": window.categories.map { cat -> [String: Any] in
                  [
                    "label": cat.label,
                    "score": Double(cat.score),
                  ]
                },
              ]
            }
          ]
        )
      )
    }
    return runs
  }
}
