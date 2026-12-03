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

import AVFoundation
import Foundation
import MediaPipeSampleUI
@preconcurrency private import MediaPipeTasksAudio
import SwiftUI
import ValidationRunner

/// Drives the Text to Speech iOS sample through `TextToSpeechViewModel`, and performs the
/// `listenWith` CPU ASR round-trip check when configured by the spec.
@MainActor
public struct TextToSpeechAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      TextToSpeechView(
        viewModel: TextToSpeechViewModel(
          locator: locator,
          autoSynthesizeOnInitialLoad: false
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    let model: TextToSpeechModelOption
    switch validationCase.modelId {
    case "kokoro_82m_cpu": model = .kokoro82mCpu
    case "kokoro_82m_gpu": model = .kokoro82mGpu
    case "pocket_tts_en": model = .pocketTtsEn
    case "phonon_31m_en": model = .phonon31mEn
    default:
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(model.assetFilename)

    let stream = try validationCase.options.bool("stream")
    let delegate: TextToSpeechDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let listenWithAsset = validationCase.fixtureString("listenWith")
    let transcriberModelURL = try listenWithAsset.map { try session.assetFile($0) }

    let viewModel = TextToSpeechViewModel(
      model: model,
      delegate: delegate,
      locator: session.modelLocator,
      autoLoad: false,
      autoSynthesizeOnInitialLoad: false,
      playAudioOnInitialAutoSynthesize: false
    )
    await session.present(TextToSpeechView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(model: model, delegate: delegate)
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("TextToSpeechViewModel failed to load without an error message.")
    }
    try requireApplied("model", wanted: model, actual: viewModel.selectedModel)
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let text = try step.string("text")
      if text != text.trimmingCharacters(in: .whitespacesAndNewlines) {
        throw RunnerError("The sample trims input text, which would alter \"\(text)\".")
      }
      // Assign text AFTER configure() so voice/locale updates cannot overwrite it.
      viewModel.textToSynthesize = text
      let result: TextToSpeechSynthesisResult? =
        stream
        ? await viewModel.synthesizeStreaming(playAudio: false)
        : await viewModel.synthesize(playAudio: false)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither audio nor an error.")
      }

      var heard: String?
      var heardError: String?
      if let modelURL = transcriberModelURL, result.sampleRateHz > 0, !result.samples.isEmpty {
        let cleanSamples = result.samples.map { $0.isFinite ? $0 : Float(0) }
        let inputRate = Double(result.sampleRateHz)
        let outcome = await Task.detached(priority: .userInitiated) {
          Self.transcribeForVerification(
            samples: cleanSamples,
            sampleRateHz: inputRate,
            modelURL: modelURL
          )
        }.value
        heard = outcome.heard
        heardError = outcome.error
      }

      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "pieces": result.pieces.map { piece -> [String: Any] in
              [
                "chunkIndex": piece.chunkIndex,
                "isFinal": piece.isFinal,
                "samples": piece.sampleCount,
                "sampleRateHz": piece.sampleRateHz,
                "dtype": "float32",
                "ndim": 1,
              ]
            },
            "sampleRateHz": result.sampleRateHz,
            "durationSec": result.durationSec,
            "rms": result.rms,
            "peak": result.peak,
            "nonFinite": result.nonFiniteCount,
            "wordTimestamps": result.wordTimestamps.map { stamp -> [String: Any] in
              [
                "word": stamp.word,
                "startSec": Double(stamp.startSec),
                "endSec": Double(stamp.endSec),
              ]
            },
            "heard": heard as Any,
            "heardError": heardError as Any,
          ]
        )
      )
    }
    return runs
  }

  /// Runs CPU AudioTranscriber on synthesized audio for round-trip speech verification (`listenWith`).
  private nonisolated static func transcribeForVerification(
    samples: [Float],
    sampleRateHz: Double,
    modelURL: URL
  ) -> (heard: String?, error: String?) {
    do {
      let targetRate = 16_000.0
      let pcm16k: [Float]
      if abs(sampleRateHz - targetRate) < 0.5 {
        pcm16k = samples
      } else {
        pcm16k = try resampleMono(samples, from: sampleRateHz, to: targetRate)
      }

      let options = AudioTranscriberOptions()
      options.baseOptions.modelAssetPath = modelURL.path
      options.baseOptions.delegate = .CPU
      options.sampleRateHz = targetRate
      options.enableInterimResults = false
      options.modelArchitecture = .auto
      if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
        options.cacheDirectory = caches.path
      }

      let transcriber = try AudioTranscriber(options: options)
      defer { _ = try? transcriber.close() }
      try transcriber.prewarm()

      let result = try pcm16k.withUnsafeBufferPointer { buf in
        try transcriber.transcribe(
          samples: buf.baseAddress,
          count: UInt(buf.count),
          endOfStream: true
        )
      }
      let joined = result.segments
        .map { $0.transcript.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
      let text = joined.isEmpty ? result.text.trimmingCharacters(in: .whitespacesAndNewlines) : joined
      return (text, nil)
    } catch {
      return (nil, "\(type(of: error)): \(error.localizedDescription)")
    }
  }

  private nonisolated static func resampleMono(
    _ samples: [Float],
    from sourceRate: Double,
    to targetRate: Double
  ) throws -> [Float] {
    guard
      let inputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sourceRate,
        channels: 1,
        interleaved: false
      ),
      let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: targetRate,
        channels: 1,
        interleaved: false
      ),
      let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
      let inputBuffer = AVAudioPCMBuffer(
        pcmFormat: inputFormat,
        frameCapacity: AVAudioFrameCount(samples.count)
      )
    else {
      throw RunnerError("Could not initialize AVAudioConverter from \(sourceRate) Hz to \(targetRate) Hz.")
    }

    inputBuffer.frameLength = AVAudioFrameCount(samples.count)
    if let dst = inputBuffer.floatChannelData?[0] {
      samples.withUnsafeBufferPointer { src in
        if let base = src.baseAddress {
          dst.update(from: base, count: samples.count)
        }
      }
    }

    let ratio = targetRate / sourceRate
    let outCapacity = max(1, AVAudioFrameCount(ceil(Double(samples.count) * ratio)) + 1024)
    guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCapacity)
    else {
      throw RunnerError("Could not allocate resampled PCM buffer.")
    }

    var consumed = false
    var convError: NSError?
    let status = converter.convert(to: outputBuffer, error: &convError) { _, outStatus in
      if consumed {
        outStatus.pointee = .endOfStream
        return nil
      }
      consumed = true
      outStatus.pointee = .haveData
      return inputBuffer
    }
    if let convError {
      throw convError
    }
    guard status == .haveData || status == .endOfStream,
      let channel = outputBuffer.floatChannelData?[0]
    else {
      throw RunnerError("Audio resampling failed with status \(status.rawValue).")
    }
    return Array(UnsafeBufferPointer(start: channel, count: Int(outputBuffer.frameLength)))
  }
}
