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

/// Drives the Audio Transcriber iOS sample through `AudioTranscriberViewModel`.
@MainActor
public struct AudioTranscriberAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      AudioTranscriberView(
        viewModel: AudioTranscriberViewModel(
          locator: locator,
          autoTranscribeSampleOnLaunch: false
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "parakeet_tdt_v3" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    let model = AudioTranscriberModelOption.parakeetTdtV3
    try session.usesModelAsset(model.assetFilename)

    let stream = try validationCase.options.bool("stream")
    let clipMode: AudioClipTranscriptionMode = stream ? .streaming : .fullClip
    let delegate: AudioTranscriberDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = AudioTranscriberViewModel(
      model: model,
      delegate: delegate,
      clipMode: clipMode,
      locator: session.modelLocator,
      autoLoad: false,
      autoTranscribeSampleOnLaunch: false
    )
    await session.present(AudioTranscriberView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(delegate: delegate, clipMode: clipMode)
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("AudioTranscriberViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("stream", wanted: clipMode, actual: viewModel.clipMode)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let audioAsset = try step.string("audio")
      let audioURL = try session.inputFile(audioAsset)
      let result = await viewModel.transcribeFile(url: audioURL, stream: stream)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither a result nor an error.")
      }
      let clipMs = Int((result.audioDurationSeconds * 1_000.0).rounded())
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "clipMs": clipMs,
            "segments": result.segments.map { seg -> [String: Any] in
              [
                "transcript": seg.transcript,
                "isFinal": seg.isFinal,
                "fromMs": seg.fromTimestampMs,
                "toMs": seg.toTimestampMs,
              ]
            },
          ]
        )
      )
    }
    return runs
  }
}
