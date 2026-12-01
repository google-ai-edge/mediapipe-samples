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
@preconcurrency private import MediaPipeTasksAudio

/// Supported MediaPipe Text-to-Speech LiteRT-LM models bundled with this sample.
public enum TextToSpeechModelOption: String, CaseIterable, Identifiable, Sendable {
  case kokoro82mCpu = "kokoro_82m_cpu"
  case kokoro82mGpu = "kokoro_82m_gpu"
  case pocketTtsEn = "pocket_tts_en"
  case phonon31mEn = "phonon_31m_en"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .kokoro82mCpu: return "Kokoro 82M"
    case .kokoro82mGpu: return "Kokoro GPU"
    case .pocketTtsEn: return "PocketTTS"
    case .phonon31mEn: return "Phonon 31M"
    }
  }

  public var fullName: String {
    switch self {
    case .kokoro82mCpu: return "Kokoro 82M (CPU)"
    case .kokoro82mGpu: return "Kokoro 82M (GPU)"
    case .pocketTtsEn: return "PocketTTS EN"
    case .phonon31mEn: return "Phonon 31M EN"
    }
  }

  public var summary: String {
    switch self {
    case .kokoro82mCpu:
      return "82M-parameter multilingual neural voice tuned for XNNPACK CPU synthesis."
    case .kokoro82mGpu:
      return "82M-parameter multilingual neural voice with FP16 vocoder tuned for Metal GPU on device."
    case .pocketTtsEn:
      return "Compact English neural voice optimized for fast on-device CPU synthesis."
    case .phonon31mEn:
      return "Lightweight 31M-parameter English TTS model with minimal footprint on CPU."
    }
  }

  public var resourceName: String {
    switch self {
    case .kokoro82mCpu: return "kokoro_int8_fp16"
    case .kokoro82mGpu: return "kokoro_int8_gpu_fp16"
    case .pocketTtsEn: return "pocket_tts_en_int8"
    case .phonon31mEn: return "phonon_int8"
    }
  }

  public var fileExtension: String { "litertlm" }

  public var assetFilename: String {
    "\(resourceName).\(fileExtension)"
  }

  /// Whether this model supports Metal GPU acceleration on physical iOS devices.
  public var supportsGpuOnDevice: Bool {
    switch self {
    case .kokoro82mGpu:
      return true
    case .kokoro82mCpu, .pocketTtsEn, .phonon31mEn:
      return false
    }
  }

  /// Default hardware delegate matching this model's compiled target.
  public var defaultDelegate: TextToSpeechDelegateOption {
    switch self {
    case .kokoro82mGpu:
      return .gpu
    case .kokoro82mCpu, .pocketTtsEn, .phonon31mEn:
      return .cpu
    }
  }

  /// Hardware delegates exposed in the Settings UI for this model.
  /// Each bundled TTS variant targets either CPU or Metal GPU directly.
  public var supportedUiDelegates: [TextToSpeechDelegateOption] {
    [defaultDelegate]
  }
}

/// Hardware execution delegate for MediaPipe TextToSpeech.
public enum TextToSpeechDelegateOption: String, CaseIterable, Identifiable, Sendable {
  case cpu = "CPU"
  case gpu = "GPU"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU (Metal)"
    }
  }

  public var shortName: String { rawValue }
}

private extension TextToSpeechDelegateOption {
  var mediaPipeDelegate: TTSHardwareDelegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Voice metadata surfaced by MediaPipe TextToSpeech.
public struct TextToSpeechVoice: Identifiable, Hashable, Sendable {
  public var id: String { voiceId }
  public let voiceId: String
  public let displayName: String
  public let locale: String
  public let sampleRateHz: Int
  public let isDownloaded: Bool

  public init(
    voiceId: String,
    displayName: String,
    locale: String,
    sampleRateHz: Int,
    isDownloaded: Bool
  ) {
    self.voiceId = voiceId
    self.displayName = displayName
    self.locale = locale
    self.sampleRateHz = sampleRateHz
    self.isDownloaded = isDownloaded
  }

  fileprivate init(_ info: VoiceInfo) {
    self.voiceId = info.voiceId
    self.displayName = info.displayName
    self.locale = info.locale
    self.sampleRateHz = info.sampleRateHz
    self.isDownloaded = info.isDownloaded
  }

  /// Human-friendly label for menus (e.g. "Heart (Female)" or "Alba").
  public var label: String {
    let base = shortLabel
    if voiceId.count >= 2, voiceId.contains("_") {
      let secondChar = voiceId[voiceId.index(after: voiceId.startIndex)]
      if secondChar == "f" {
        return "\(base) (Female)"
      } else if secondChar == "m" {
        return "\(base) (Male)"
      }
    }
    return base
  }

  /// Concise voice name stripped of redundant model/locale tags (e.g. "Heart", "Alba", "Freya").
  public var shortLabel: String {
    var cleaned = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if let parenRange = cleaned.range(of: " (", options: .backwards), cleaned.hasSuffix(")") {
      cleaned = String(cleaned[..<parenRange.lowerBound])
    }
    for prefix in ["Kokoro ", "PocketTTS ", "Phonon "] {
      if cleaned.hasPrefix(prefix) {
        cleaned = String(cleaned.dropFirst(prefix.count))
        break
      }
    }
    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleaned.isEmpty && cleaned != voiceId && !cleaned.contains("_") {
      return cleaned
    }
    let stem: String
    if let underscore = voiceId.firstIndex(of: "_") {
      stem = String(voiceId[voiceId.index(after: underscore)...])
    } else {
      stem = voiceId
    }
    let titled = stem.replacingOccurrences(of: "_", with: " ").capitalized
    return titled.isEmpty ? voiceId : titled
  }

  /// Formats a BCP-47 locale tag (e.g. `en-us`, `en-gb`, `ja`) concisely for UI display.
  public static func languageDisplayName(for tag: String) -> String {
    let normalized = tag.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "Default" }
    let english = Locale(identifier: "en_US")
    let parts = normalized.replacingOccurrences(of: "_", with: "-").split(separator: "-")
    if let langCode = parts.first.map(String.init),
      let langName = english.localizedString(forLanguageCode: langCode)?.capitalized
    {
      if parts.count >= 2 {
        let regionCode = parts[1].uppercased()
        let regionLabel = regionCode == "GB" ? "UK" : regionCode
        return "\(langName) (\(regionLabel))"
      }
      return langName
    }
    return english.localizedString(forIdentifier: normalized) ?? normalized
  }
}

/// Metadata for a single synthesized audio piece (one for unary, one or more for streaming).
public struct TextToSpeechAudioPiece: Equatable, Sendable {
  public let chunkIndex: Int
  public let isFinal: Bool
  public let sampleCount: Int
  public let sampleRateHz: Int

  public init(chunkIndex: Int, isFinal: Bool, sampleCount: Int, sampleRateHz: Int) {
    self.chunkIndex = chunkIndex
    self.isFinal = isFinal
    self.sampleCount = sampleCount
    self.sampleRateHz = sampleRateHz
  }
}

/// Word-level timing alignment produced during synthesis.
public struct TextToSpeechWordTimestamp: Equatable, Sendable, Identifiable {
  public var id: String { "\(startChar)-\(endChar)-\(word)" }
  public let word: String
  public let startChar: Int
  public let endChar: Int
  public let startSec: Double
  public let endSec: Double

  public init(word: String, startChar: Int, endChar: Int, startSec: Double, endSec: Double) {
    self.word = word
    self.startChar = startChar
    self.endChar = endChar
    self.startSec = startSec
    self.endSec = endSec
  }

  fileprivate init(_ stamp: WordTimestamp) {
    self.word = stamp.word
    self.startChar = stamp.startChar
    self.endChar = stamp.endChar
    self.startSec = Double(stamp.startSec)
    self.endSec = Double(stamp.endSec)
  }
}

/// Single streamed chunk delivered live during streaming synthesis.
public struct TextToSpeechStreamChunk: Equatable, Sendable {
  public let samples: [Float]
  public let sampleRateHz: Int
  public let chunkIndex: Int
  public let isFinal: Bool
  public let elapsedMs: Double
}

/// Engine load telemetry returned by ``TextToSpeechHelper/load(model:delegate:speakingRate:)``.
public struct TextToSpeechLoadInfo: Equatable, Sendable {
  public let modelLoadTimeMs: Double
  public let voices: [TextToSpeechVoice]
}

/// Structured synthesis result matching the MediaPipe release validation schema.
public struct TextToSpeechSynthesisResult: Equatable, Sendable {
  public let samples: [Float]
  public let pieces: [TextToSpeechAudioPiece]
  public let sampleRateHz: Int
  public let durationSec: Double
  public let rms: Double
  public let peak: Double
  public let nonFiniteCount: Int
  public let wordTimestamps: [TextToSpeechWordTimestamp]
  public let latencyMs: Double
  public let ttfaMs: Double?
  public let rtf: Double
  public let isStreaming: Bool
  public let voiceId: String
  public let locale: String
  public let synthesizedText: String
  public let waveformBins: [Float]

  public var chunkCount: Int { pieces.count }

  /// Encodes the mono float32 samples into a standard 16-bit PCM RIFF `.wav` payload.
  public func makeWavData() -> Data {
    let rate = UInt32(sampleRateHz > 0 ? sampleRateHz : 24_000)
    let numSamples = UInt32(samples.count)
    let bytesPerSample: UInt16 = 2
    let numChannels: UInt16 = 1
    let dataSize = numSamples * UInt32(bytesPerSample)
    let riffSize = 36 + dataSize
    let byteRate = rate * UInt32(numChannels) * UInt32(bytesPerSample)
    let blockAlign = numChannels * bytesPerSample
    let bitsPerSample: UInt16 = 16

    var data = Data(capacity: Int(44 + dataSize))
    data.append(contentsOf: "RIFF".utf8)
    withUnsafeBytes(of: riffSize.littleEndian) { data.append(contentsOf: $0) }
    data.append(contentsOf: "WAVE".utf8)
    data.append(contentsOf: "fmt ".utf8)
    withUnsafeBytes(of: UInt32(16).littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: numChannels.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: rate.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: byteRate.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: blockAlign.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: bitsPerSample.littleEndian) { data.append(contentsOf: $0) }
    data.append(contentsOf: "data".utf8)
    withUnsafeBytes(of: dataSize.littleEndian) { data.append(contentsOf: $0) }

    for sample in samples {
      let finite = sample.isFinite ? sample : 0.0
      let clamped = max(-1.0, min(1.0, finite))
      let pcm16 = Int16(clamped * 32767.0).littleEndian
      withUnsafeBytes(of: pcm16) { data.append(contentsOf: $0) }
    }
    return data
  }

  /// Writes the synthesized audio to a 16-bit mono PCM `.wav` file on disk.
  public func writeWavFile(to url: URL) throws {
    try makeWavData().write(to: url, options: .atomic)
  }
}

/// Errors surfaced by ``TextToSpeechHelper``.
public enum TextToSpeechError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case synthesisFailed(String)
  case notInitialized
  case emptyOutput

  public var isGpuError: Bool {
    if case .gpuUnsupported = self { return true }
    return false
  }

  public var errorDescription: String? {
    switch self {
    case .gpuUnsupported(let message):
      return message
    case .initializationFailed(let message):
      return message
    case .synthesisFailed(let message):
      return message
    case .notInitialized:
      return "Text-to-Speech engine is not initialized."
    case .emptyOutput:
      return "The engine returned no audio samples."
    }
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksAudio.TextToSpeech`.
///
/// Runs model loading and speech synthesis off the main actor and surfaces explicit delegate
/// errors without silently falling back from GPU to CPU.
public actor TextToSpeechHelper {
  private let locator: SampleModelLocator
  private var tts: TextToSpeech?
  private var loadedVoices: [TextToSpeechVoice] = []

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `TextToSpeech` with the requested model, delegate, and speaking rate.
  public func load(
    model: TextToSpeechModelOption,
    delegate: TextToSpeechDelegateOption,
    speakingRate: Float = 1.0
  ) throws -> TextToSpeechLoadInfo {
    tts?.cancel()
    tts = nil
    loadedVoices = []

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw TextToSpeechError.initializationFailed(error.localizedDescription)
    }

    let cacheDirectory = Self.ensureCacheDirectory()
    let options = TextToSpeechOptions(
      baseOptions: TTSBaseOptions(
        modelAssetPath: modelURL.path,
        delegate: delegate.mediaPipeDelegate
      ),
      defaultVoiceId: nil,
      defaultLocale: nil,
      speakingRate: speakingRate,
      targetBucket: 0,
      cacheDirectory: cacheDirectory
    )

    let start = ContinuousClock.now
    let engine: TextToSpeech
    do {
      engine = try TextToSpeech(options: options)
    } catch {
      if delegate == .gpu {
        throw TextToSpeechError.gpuUnsupported(error.localizedDescription)
      }
      throw TextToSpeechError.initializationFailed(error.localizedDescription)
    }

    let voices: [TextToSpeechVoice]
    do {
      voices = try engine.listVoices()
        .map(TextToSpeechVoice.init)
        .sorted { $0.voiceId < $1.voiceId }
    } catch {
      throw TextToSpeechError.initializationFailed(error.localizedDescription)
    }

    tts = engine
    loadedVoices = voices
    let loadMs = Self.elapsedMilliseconds(since: start)
    return TextToSpeechLoadInfo(modelLoadTimeMs: loadMs, voices: voices)
  }

  /// Cancels any in-flight synthesis call on the underlying native engine.
  public func cancel() {
    tts?.cancel()
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    tts?.cancel()
    tts = nil
    loadedVoices = []
  }

  /// Runs unary synthesis and returns complete audio samples, alignment timestamps, and telemetry.
  public func synthesize(
    text: String,
    voiceId: String? = nil,
    locale: String? = nil
  ) async throws -> TextToSpeechSynthesisResult {
    guard let engine = tts else { throw TextToSpeechError.notInitialized }
    let resolvedVoice = resolveVoice(voiceId: voiceId, locale: locale)
    let options = makeSynthesisOptions(voiceId: resolvedVoice.voiceId, locale: resolvedVoice.locale)

    let start = ContinuousClock.now
    let audio: AudioResult
    do {
      audio = try await withTaskCancellationHandler {
        try await engine.synthesizeAsync(text, options: options)
      } onCancel: {
        engine.cancel()
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      if Task.isCancelled {
        throw CancellationError()
      }
      throw TextToSpeechError.synthesisFailed(error.localizedDescription)
    }

    try Task.checkCancellation()
    let latencyMs = Self.elapsedMilliseconds(since: start)
    guard !audio.samples.isEmpty else {
      throw TextToSpeechError.emptyOutput
    }

    let piece = TextToSpeechAudioPiece(
      chunkIndex: 0,
      isFinal: true,
      sampleCount: audio.samples.count,
      sampleRateHz: audio.sampleRateHz
    )
    let timestamps = audio.wordTimestamps.map(TextToSpeechWordTimestamp.init)

    return Self.buildResult(
      samples: audio.samples,
      pieces: [piece],
      sampleRateHz: audio.sampleRateHz,
      wordTimestamps: timestamps,
      latencyMs: latencyMs,
      ttfaMs: nil,
      isStreaming: false,
      voiceId: resolvedVoice.voiceId ?? "",
      locale: resolvedVoice.locale ?? "",
      synthesizedText: text
    )
  }

  /// Runs clause-by-clause streaming synthesis, invoking `onChunk` as each chunk arrives.
  public func synthesizeStream(
    text: String,
    voiceId: String? = nil,
    locale: String? = nil,
    onChunk: (@Sendable (TextToSpeechStreamChunk) async -> Void)? = nil
  ) async throws -> TextToSpeechSynthesisResult {
    guard let engine = tts else { throw TextToSpeechError.notInitialized }
    let resolvedVoice = resolveVoice(voiceId: voiceId, locale: locale)
    let options = makeSynthesisOptions(voiceId: resolvedVoice.voiceId, locale: resolvedVoice.locale)

    let start = ContinuousClock.now
    var allSamples: [Float] = []
    var pieces: [TextToSpeechAudioPiece] = []
    var allTimestamps: [TextToSpeechWordTimestamp] = []
    var sampleRateHz = 0
    var ttfaMs: Double?

    do {
      try await withTaskCancellationHandler {
        let stream = engine.synthesizeStream(text, options: options)
        for try await chunk in stream {
          try Task.checkCancellation()
          let elapsedMs = Self.elapsedMilliseconds(since: start)
          if ttfaMs == nil {
            ttfaMs = elapsedMs
          }
          if sampleRateHz == 0 && chunk.sampleRateHz > 0 {
            sampleRateHz = chunk.sampleRateHz
          }
          allSamples.append(contentsOf: chunk.samples)
          pieces.append(
            TextToSpeechAudioPiece(
              chunkIndex: chunk.chunkIndex,
              isFinal: chunk.isFinal,
              sampleCount: chunk.samples.count,
              sampleRateHz: chunk.sampleRateHz
            )
          )
          if !chunk.wordTimestamps.isEmpty {
            allTimestamps.append(contentsOf: chunk.wordTimestamps.map(TextToSpeechWordTimestamp.init))
          }
          if let onChunk {
            await onChunk(
              TextToSpeechStreamChunk(
                samples: chunk.samples,
                sampleRateHz: chunk.sampleRateHz,
                chunkIndex: chunk.chunkIndex,
                isFinal: chunk.isFinal,
                elapsedMs: elapsedMs
              )
            )
          }
        }
      } onCancel: {
        engine.cancel()
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      if Task.isCancelled {
        throw CancellationError()
      }
      throw TextToSpeechError.synthesisFailed(error.localizedDescription)
    }

    try Task.checkCancellation()
    let latencyMs = Self.elapsedMilliseconds(since: start)
    guard !allSamples.isEmpty else {
      throw TextToSpeechError.emptyOutput
    }

    return Self.buildResult(
      samples: allSamples,
      pieces: pieces,
      sampleRateHz: sampleRateHz,
      wordTimestamps: allTimestamps,
      latencyMs: latencyMs,
      ttfaMs: ttfaMs,
      isStreaming: true,
      voiceId: resolvedVoice.voiceId ?? "",
      locale: resolvedVoice.locale ?? "",
      synthesizedText: text
    )
  }

  // MARK: - Private Helpers

  private func resolveVoice(
    voiceId: String?,
    locale: String?
  ) -> (voiceId: String?, locale: String?) {
    if let voiceId, !voiceId.isEmpty,
      let match = loadedVoices.first(where: { $0.voiceId == voiceId })
    {
      return (match.voiceId, match.locale)
    }
    if let locale, !locale.isEmpty,
      let match = loadedVoices.first(where: { $0.locale == locale })
    {
      return (match.voiceId, match.locale)
    }
    if let preferred = loadedVoices.first(where: { $0.voiceId == "af_heart" }) {
      return (preferred.voiceId, preferred.locale)
    }
    if let englishUs = loadedVoices.first(where: { $0.locale.lowercased() == "en-us" }) {
      return (englishUs.voiceId, englishUs.locale)
    }
    if let first = loadedVoices.first {
      return (first.voiceId, first.locale)
    }
    return (voiceId, locale)
  }

  private func makeSynthesisOptions(voiceId: String?, locale: String?) -> SynthesisOptions? {
    let cleanVoice = voiceId?.isEmpty == false ? voiceId : nil
    let cleanLocale = locale?.isEmpty == false ? locale : nil
    if cleanVoice == nil && cleanLocale == nil {
      return nil
    }
    return SynthesisOptions(voiceId: cleanVoice, locale: cleanLocale)
  }

  private static func buildResult(
    samples: [Float],
    pieces: [TextToSpeechAudioPiece],
    sampleRateHz: Int,
    wordTimestamps: [TextToSpeechWordTimestamp],
    latencyMs: Double,
    ttfaMs: Double?,
    isStreaming: Bool,
    voiceId: String,
    locale: String,
    synthesizedText: String
  ) -> TextToSpeechSynthesisResult {
    var nonFiniteCount = 0
    var sumSquares = 0.0
    var maxAbs = 0.0

    for sample in samples {
      if sample.isFinite {
        let value = Double(sample)
        sumSquares += value * value
        let magnitude = abs(value)
        if magnitude > maxAbs {
          maxAbs = magnitude
        }
      } else {
        nonFiniteCount += 1
      }
    }

    let rms = samples.isEmpty ? 0.0 : sqrt(sumSquares / Double(samples.count))
    let durationSec = sampleRateHz > 0 ? Double(samples.count) / Double(sampleRateHz) : 0.0
    let rtf = durationSec > 0 ? (latencyMs / 1_000.0) / durationSec : 0.0
    let waveformBins = computeWaveformBins(samples: samples, binCount: 44)

    return TextToSpeechSynthesisResult(
      samples: samples,
      pieces: pieces,
      sampleRateHz: sampleRateHz,
      durationSec: durationSec,
      rms: rms,
      peak: maxAbs,
      nonFiniteCount: nonFiniteCount,
      wordTimestamps: wordTimestamps,
      latencyMs: latencyMs,
      ttfaMs: ttfaMs,
      rtf: rtf,
      isStreaming: isStreaming,
      voiceId: voiceId,
      locale: locale,
      synthesizedText: synthesizedText,
      waveformBins: waveformBins
    )
  }

  /// Downsamples raw PCM samples into normalized visual amplitude bars in `[0.08, 1.0]`.
  private static func computeWaveformBins(samples: [Float], binCount: Int) -> [Float] {
    guard !samples.isEmpty, binCount > 0 else {
      return Array(repeating: 0.12, count: max(binCount, 0))
    }

    let count = samples.count
    var rawBins = [Float](repeating: 0, count: binCount)
    var maxBin: Float = 0

    for bin in 0..<binCount {
      let start = bin * count / binCount
      let end = max(start + 1, (bin + 1) * count / binCount)
      let strideStep = max(1, (end - start) / 64)
      var sumSq: Float = 0
      var peak: Float = 0
      var n = 0
      var idx = start
      while idx < end {
        let s = samples[idx]
        if s.isFinite {
          let a = abs(s)
          sumSq += a * a
          if a > peak { peak = a }
          n += 1
        }
        idx += strideStep
      }
      let rms = n > 0 ? sqrt(sumSq / Float(n)) : 0
      // Blend RMS and peak for a natural speech envelope.
      let level = 0.65 * rms + 0.35 * peak
      rawBins[bin] = level
      if level > maxBin { maxBin = level }
    }

    let normalizer = max(maxBin, 0.001)
    return rawBins.map { value in
      let normalized = pow(min(max(value / normalizer, 0), 1), 0.72)
      return max(0.08, min(1.0, normalized))
    }
  }

  private static func ensureCacheDirectory() -> String? {
    guard
      let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else {
      return nil
    }
    let cacheURL = base.appendingPathComponent("mediapipe_tts_cache", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)
      return cacheURL.path
    } catch {
      return nil
    }
  }

  private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
