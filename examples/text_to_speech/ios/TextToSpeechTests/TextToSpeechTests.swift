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

import MediaPipeSampleTesting
import MediaPipeSampleUI
import XCTest
@testable import TextToSpeech

final class TextToSpeechTests: XCTestCase {
  /// Spec sentence from `.github/scripts/release_validate/spec/audio/text_to_speech.json`.
  private static let specSentence =
    "The quick brown fox jumps over the lazy dog near the quiet river bank."

  private func assertValidSpeechResult(
    _ result: TextToSpeechSynthesisResult,
    model: TextToSpeechModelOption,
    expectStreaming: Bool,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    let tag = "\(model.rawValue) [\(expectStreaming ? "stream" : "speak")]"
    XCTAssertEqual(result.isStreaming, expectStreaming, "\(tag): mode mismatch", file: file, line: line)
    XCTAssertEqual(result.nonFiniteCount, 0, "\(tag): non-finite samples found", file: file, line: line)
    XCTAssertGreaterThanOrEqual(
      result.sampleRateHz,
      8_000,
      "\(tag): sampleRateHz=\(result.sampleRateHz) below 8000",
      file: file,
      line: line
    )
    XCTAssertLessThanOrEqual(
      result.sampleRateHz,
      48_000,
      "\(tag): sampleRateHz=\(result.sampleRateHz) above 48000",
      file: file,
      line: line
    )
    XCTAssertGreaterThanOrEqual(
      result.durationSec,
      2.5,
      "\(tag): durationSec=\(result.durationSec) below 2.5s",
      file: file,
      line: line
    )
    XCTAssertLessThanOrEqual(
      result.durationSec,
      12.0,
      "\(tag): durationSec=\(result.durationSec) above 12.0s",
      file: file,
      line: line
    )
    XCTAssertGreaterThanOrEqual(
      result.rms,
      0.005,
      "\(tag): rms=\(result.rms) below 0.005",
      file: file,
      line: line
    )
    XCTAssertLessThanOrEqual(
      result.peak,
      1.0 + 1e-6,
      "\(tag): peak=\(result.peak) above 1.0",
      file: file,
      line: line
    )
    XCTAssertGreaterThan(result.latencyMs, 0, "\(tag): latencyMs should be positive", file: file, line: line)
    XCTAssertTrue(result.rtf.isFinite && result.rtf > 0, "\(tag): invalid rtf=\(result.rtf)", file: file, line: line)
    XCTAssertEqual(result.waveformBins.count, 44, "\(tag): expected 44 waveform bins", file: file, line: line)

    if expectStreaming {
      XCTAssertGreaterThanOrEqual(result.pieces.count, 1, "\(tag): expected >= 1 pieces", file: file, line: line)
      XCTAssertNotNil(result.ttfaMs, "\(tag): streaming should report ttfaMs", file: file, line: line)
    } else {
      XCTAssertEqual(result.pieces.count, 1, "\(tag): unary should have 1 piece", file: file, line: line)
      XCTAssertNil(result.ttfaMs, "\(tag): unary should not report ttfaMs", file: file, line: line)
    }

    let indices = result.pieces.map(\.chunkIndex)
    XCTAssertEqual(
      indices,
      Array(0..<result.pieces.count),
      "\(tag): piece indices out of order: \(indices)",
      file: file,
      line: line
    )
    XCTAssertEqual(
      result.pieces.last?.isFinal,
      true,
      "\(tag): final piece must have isFinal == true",
      file: file,
      line: line
    )
    let pieceSampleSum = result.pieces.reduce(0) { $0 + $1.sampleCount }
    XCTAssertEqual(
      pieceSampleSum,
      result.samples.count,
      "\(tag): piece sample sum mismatch",
      file: file,
      line: line
    )
    for piece in result.pieces {
      XCTAssertEqual(piece.sampleRateHz, result.sampleRateHz, "\(tag): piece rate mismatch", file: file, line: line)
    }

    // Verify 16-bit mono RIFF WAV export matches samples accurately.
    let wavData = result.makeWavData()
    XCTAssertEqual(wavData.count, 44 + result.samples.count * 2, "\(tag): WAV byte count mismatch", file: file, line: line)
    XCTAssertEqual(String(data: wavData.prefix(4), encoding: .ascii), "RIFF", "\(tag): missing RIFF header", file: file, line: line)
    XCTAssertEqual(String(data: wavData.subdata(in: 8..<12), encoding: .ascii), "WAVE", "\(tag): missing WAVE header", file: file, line: line)
  }

  func testAllFourSpecModelsUnaryAndStreamingSynthesis() async throws {
    let helper = TextToSpeechHelper()

    for model in TextToSpeechModelOption.allCases {
      let loadInfo = try await helper.load(model: model, delegate: .cpu, speakingRate: 1.0)
      print(
        "[TTS-TEST] Loaded \(model.rawValue): loadMs=\(String(format: "%.1f", loadInfo.modelLoadTimeMs)) "
          + "voices=\(loadInfo.voices.count) "
          + "sampleVoices=\(loadInfo.voices.prefix(3).map { "\($0.voiceId)(\($0.locale),\($0.displayName),\($0.sampleRateHz)Hz)" })"
      )

      let unary = try await helper.synthesize(text: Self.specSentence)
      print(
        "[TTS-TEST] \(model.rawValue) unary: rate=\(unary.sampleRateHz)Hz dur=\(String(format: "%.2f", unary.durationSec))s "
          + "rms=\(String(format: "%.4f", unary.rms)) peak=\(String(format: "%.4f", unary.peak)) "
          + "latency=\(String(format: "%.0f", unary.latencyMs))ms rtf=\(String(format: "%.2f", unary.rtf))x "
          + "words=\(unary.wordTimestamps.count)"
      )
      assertValidSpeechResult(unary, model: model, expectStreaming: false)

      let streamed = try await helper.synthesizeStream(text: Self.specSentence)
      print(
        "[TTS-TEST] \(model.rawValue) stream: rate=\(streamed.sampleRateHz)Hz dur=\(String(format: "%.2f", streamed.durationSec))s "
          + "pieces=\(streamed.pieces.count) ttfa=\(String(format: "%.0f", streamed.ttfaMs ?? -1))ms "
          + "rms=\(String(format: "%.4f", streamed.rms)) peak=\(String(format: "%.4f", streamed.peak)) "
          + "latency=\(String(format: "%.0f", streamed.latencyMs))ms rtf=\(String(format: "%.2f", streamed.rtf))x"
      )
      assertValidSpeechResult(streamed, model: model, expectStreaming: true)

      await helper.close()
    }
  }

  @MainActor
  func testEveryUserSelectableOptionCombinationSucceedsWithoutError() async throws {
    let viewModel = TextToSpeechViewModel(autoLoad: false)
    let pangramPreset = try XCTUnwrap(TextToSpeechPreset.defaults.first { $0.id == "pangram" })
    viewModel.applyPreset(pangramPreset)
    XCTAssertEqual(viewModel.activePresetID, "pangram")

    let speakingRates: [Float] = [0.85, 1.0, 1.25]

    for model in TextToSpeechModelOption.allCases {
      for delegate in model.supportedUiDelegates {
        for rate in speakingRates {
          let loaded = await viewModel.configure(
            model: model,
            delegate: delegate,
            speakingRate: rate
          )
          XCTAssertTrue(
            loaded,
            "Failed to load \(model.rawValue) delegate=\(delegate.rawValue) rate=\(rate): \(viewModel.errorMessage ?? "")"
          )
          XCTAssertTrue(viewModel.isReady)
          XCTAssertNil(viewModel.errorMessage)

          let unary = await viewModel.synthesize(playAudio: false)
          let unwrappedUnary = try XCTUnwrap(
            unary,
            "Unary failed for \(model.rawValue) delegate=\(delegate.rawValue) rate=\(rate): \(viewModel.errorMessage ?? "")"
          )
          XCTAssertEqual(unwrappedUnary.nonFiniteCount, 0)
          XCTAssertGreaterThan(unwrappedUnary.durationSec, 1.0)
          XCTAssertGreaterThanOrEqual(unwrappedUnary.rms, 0.005)
          XCTAssertLessThanOrEqual(unwrappedUnary.peak, 1.0 + 1e-6)
          XCTAssertEqual(viewModel.result, unwrappedUnary)
          XCTAssertNil(viewModel.errorMessage)

          // Verify streaming once at default rate per model/delegate combo.
          if abs(rate - 1.0) < 0.01 {
            let streamed = await viewModel.synthesizeStreaming(playAudio: false)
            let unwrappedStreamed = try XCTUnwrap(
              streamed,
              "Stream failed for \(model.rawValue) delegate=\(delegate.rawValue): \(viewModel.errorMessage ?? "")"
            )
            XCTAssertTrue(unwrappedStreamed.isStreaming)
            XCTAssertGreaterThanOrEqual(unwrappedStreamed.pieces.count, 1)
            XCTAssertNotNil(unwrappedStreamed.ttfaMs)
            XCTAssertEqual(unwrappedStreamed.nonFiniteCount, 0)
            XCTAssertNil(viewModel.errorMessage)
          }
        }
      }
    }
  }

  @MainActor
  func testViewModelStateTransitionsVoiceSwitchingAndPresets() async throws {
    let viewModel = TextToSpeechViewModel(
      model: .kokoro82mCpu,
      delegate: .cpu,
      autoLoad: false
    )

    let loaded = await viewModel.loadEngine()
    XCTAssertTrue(loaded, "Kokoro CPU should load: \(viewModel.errorMessage ?? "")")
    XCTAssertTrue(viewModel.isReady)
    XCTAssertGreaterThan(viewModel.availableVoices.count, 1)
    XCTAssertGreaterThanOrEqual(viewModel.availableLanguages.count, 1)
    XCTAssertEqual(viewModel.selectedVoiceId, "af_heart")

    // Switch voice within language and verify synthesis uses the chosen voice.
    if let alternateVoice = viewModel.filteredVoices.first(where: { $0.voiceId != viewModel.selectedVoiceId }) {
      viewModel.selectVoice(alternateVoice.voiceId)
      XCTAssertEqual(viewModel.selectedVoiceId, alternateVoice.voiceId)
    }

    // Switch language if multiple locales exist and ensure voice & localized sample text update.
    if let nonEnglishLocale = viewModel.availableLanguages.first(where: {
      !$0.lowercased().hasPrefix("en")
    }) {
      let originalLocale = viewModel.selectedLanguage
      let initialEnglishText = viewModel.textToSynthesize
      viewModel.selectLanguage(nonEnglishLocale)
      XCTAssertEqual(viewModel.selectedLanguage, nonEnglishLocale)
      XCTAssertEqual(viewModel.selectedVoice?.locale, nonEnglishLocale)
      XCTAssertEqual(viewModel.activePresetID, "welcome")
      XCTAssertNotEqual(
        viewModel.textToSynthesize,
        initialEnglishText,
        "Switching to \(nonEnglishLocale) should update the sample text to that language"
      )
      XCTAssertEqual(viewModel.textToSynthesize, viewModel.activePresets.first?.text)

      // Custom user text is preserved when switching languages.
      let customText = "Custom user utterance"
      viewModel.textToSynthesize = customText
      viewModel.selectLanguage(originalLocale)
      XCTAssertEqual(viewModel.textToSynthesize, customText)
    } else if let otherLocale = viewModel.availableLanguages.first(where: {
      $0 != viewModel.selectedLanguage
    }) {
      viewModel.selectLanguage(otherLocale)
      XCTAssertEqual(viewModel.selectedLanguage, otherLocale)
      XCTAssertEqual(viewModel.selectedVoice?.locale, otherLocale)
    }

    // Apply preset and synthesize.
    let welcomePreset = try XCTUnwrap(TextToSpeechPreset.defaults.first { $0.id == "welcome" })
    viewModel.applyPreset(welcomePreset)
    XCTAssertEqual(viewModel.activePresetID, "welcome")
    XCTAssertEqual(viewModel.textToSynthesize, welcomePreset.text)

    // Switch back to af_heart and synthesize headlessly (default playAudio == false).
    viewModel.selectVoice("af_heart")
    let result = await viewModel.synthesize()
    let unwrapped = try XCTUnwrap(result)
    XCTAssertEqual(unwrapped.voiceId, "af_heart")
    XCTAssertFalse(viewModel.isPlaying, "Headless synthesize() should not auto-play by default")
    XCTAssertTrue(viewModel.canReplay)

    // Empty text disables synthesis cleanly.
    viewModel.textToSynthesize = "   "
    XCTAssertFalse(viewModel.canSynthesize)
    let emptyResult = await viewModel.synthesize(playAudio: false)
    XCTAssertNil(emptyResult)
  }

  @MainActor
  func testSelectModelAutoSwitchesToCpuForCpuOnlyModels() async {
    let viewModel = TextToSpeechViewModel(
      model: .kokoro82mCpu,
      delegate: .cpu,
      autoLoad: false
    )
    XCTAssertEqual(viewModel.selectedDelegate, .cpu)
    XCTAssertEqual(viewModel.availableUiDelegates, [.cpu])

    viewModel.selectModel(.kokoro82mGpu)
    XCTAssertEqual(viewModel.selectedModel, .kokoro82mGpu)
    XCTAssertEqual(viewModel.selectedDelegate, .gpu)
    XCTAssertEqual(viewModel.availableUiDelegates, [.gpu])
    viewModel.stop()

    viewModel.selectModel(.pocketTtsEn)
    XCTAssertEqual(viewModel.selectedModel, .pocketTtsEn)
    XCTAssertEqual(viewModel.selectedDelegate, .cpu)
    XCTAssertEqual(viewModel.availableUiDelegates, [.cpu])
    viewModel.stop()

    let loaded = await viewModel.configure(model: .kokoro82mGpu, delegate: .gpu)
    XCTAssertTrue(loaded, "Expected Kokoro GPU to load: \(viewModel.errorMessage ?? "")")
    viewModel.selectModel(.phonon31mEn)
    XCTAssertEqual(viewModel.selectedDelegate, .cpu)
    XCTAssertEqual(viewModel.availableUiDelegates, [.cpu])
    viewModel.stop()
  }

  @MainActor
  func testGpuDelegateBehaviorWithoutSilentFallback() async {
    for model in TextToSpeechModelOption.allCases {
      let viewModel = TextToSpeechViewModel(
        model: model,
        delegate: .gpu,
        autoLoad: false
      )
      viewModel.textToSynthesize = Self.specSentence
      let loaded = await viewModel.loadEngine()
      if loaded {
        let res = await viewModel.synthesize(playAudio: false)
        XCTAssertNotNil(
          res,
          "If \(model.rawValue) accepts .gpu on load, synthesis must succeed without silent corruption: \(viewModel.errorMessage ?? "")"
        )
        if let res {
          XCTAssertEqual(res.nonFiniteCount, 0)
          XCTAssertGreaterThanOrEqual(res.rms, 0.005)
          XCTAssertLessThanOrEqual(res.peak, 1.0 + 1e-6)
        }
      } else {
        XCTAssertTrue(viewModel.isGpuError)
        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertFalse(viewModel.isReady)
      }
    }
  }
}
