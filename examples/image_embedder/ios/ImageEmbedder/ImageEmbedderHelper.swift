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

@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import MediaPipeSampleUI
private import MediaPipeTasksVision
#if canImport(UIKit)
import UIKit
#endif

/// Supported MediaPipe image embedding models bundled with this sample.
public enum ImageEmbedderModelOption: String, CaseIterable, Identifiable, Sendable {
  case mobilenetV3Small = "mobilenet_v3_small"
  case mobilenetV3Large = "mobilenet_v3_large"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .mobilenetV3Small: return "MobileNetV3 Small"
    case .mobilenetV3Large: return "MobileNetV3 Large"
    }
  }

  public var shortName: String {
    switch self {
    case .mobilenetV3Small: return "Small"
    case .mobilenetV3Large: return "Large"
    }
  }

  public var fullName: String {
    switch self {
    case .mobilenetV3Small: return "MobileNetV3 Small (1024d)"
    case .mobilenetV3Large: return "MobileNetV3 Large (1280d)"
    }
  }

  public var dimensions: Int {
    switch self {
    case .mobilenetV3Small: return 1024
    case .mobilenetV3Large: return 1280
    }
  }

  public var summary: String {
    switch self {
    case .mobilenetV3Small:
      return "Fast, lightweight 1024d image embeddings (~4.1 MB)."
    case .mobilenetV3Large:
      return "Higher-capacity 1280d image embeddings (~10.9 MB)."
    }
  }

  public var resourceName: String { rawValue }

  public var fileExtension: String { "tflite" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }

  /// Whether GPU (Metal) delegate is verified reliable for this model in the Settings UI.
  /// Updated empirically against MediaPipeTasksVision on iOS.
  public var supportsGpuInUI: Bool {
    switch self {
    case .mobilenetV3Small, .mobilenetV3Large:
      return true
    }
  }
}

/// Hardware execution delegate supported programmatically by MediaPipe Tasks Vision.
public enum ImageEmbedderDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

  fileprivate var mediaPipeDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// MediaPipe ImageEmbedder running mode.
public enum ImageEmbedderRunningModeOption: String, CaseIterable, Identifiable, Sendable {
  case image = "IMAGE"
  case video = "VIDEO"
  case liveStream = "LIVE_STREAM"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .image: return "Image"
    case .video: return "Video"
    case .liveStream: return "Live Stream"
    }
  }

  public var shortName: String {
    switch self {
    case .image: return "Image"
    case .video: return "Video"
    case .liveStream: return "Live"
    }
  }

  fileprivate var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// A single visual input passed to ``ImageEmbedderHelper``.
public enum ImageEmbedderInput: Equatable, Sendable {
  case imageData(Data, label: String = "Image")
  case imageURL(URL, label: String? = nil)
  case videoFrame(URL, timestampMs: Int = 0, label: String? = nil)

  public var isVideo: Bool {
    if case .videoFrame = self { return true }
    return false
  }

  public var displayLabel: String {
    switch self {
    case .imageData(_, let label):
      return label
    case .imageURL(let url, let label):
      return label ?? url.deletingPathExtension().lastPathComponent
    case .videoFrame(let url, _, let label):
      return label ?? url.deletingPathExtension().lastPathComponent
    }
  }
}

/// Structured output of embedding a single image or video frame.
public struct ImageEmbeddingVector: Equatable, Sendable {
  public let floatEmbedding: [Float]?
  public let quantizedEmbedding: [UInt8]?
  public let dimensions: Int
  public let l2Norm: Double
  public let isQuantized: Bool
  public let headIndex: Int
  public let timestampMs: Int
  public let inferenceTimeMs: Double
  public let runningMode: ImageEmbedderRunningModeOption

  public init(
    floatEmbedding: [Float]?,
    quantizedEmbedding: [UInt8]?,
    dimensions: Int,
    l2Norm: Double,
    isQuantized: Bool,
    headIndex: Int = 0,
    timestampMs: Int = 0,
    inferenceTimeMs: Double,
    runningMode: ImageEmbedderRunningModeOption
  ) {
    self.floatEmbedding = floatEmbedding
    self.quantizedEmbedding = quantizedEmbedding
    self.dimensions = dimensions
    self.l2Norm = l2Norm
    self.isQuantized = isQuantized
    self.headIndex = headIndex
    self.timestampMs = timestampMs
    self.inferenceTimeMs = inferenceTimeMs
    self.runningMode = runningMode
  }
}

/// Structured output of comparing two images or video frames via cosine similarity.
public struct ImageComparisonResult: Equatable, Sendable {
  public let similarity: Double
  public let dimensions: Int
  public let firstNorm: Double
  public let secondNorm: Double
  public let isQuantized: Bool
  public let firstInferenceTimeMs: Double
  public let secondInferenceTimeMs: Double
  public let totalInferenceTimeMs: Double
  public let runningMode: ImageEmbedderRunningModeOption

  public init(
    similarity: Double,
    dimensions: Int,
    firstNorm: Double,
    secondNorm: Double,
    isQuantized: Bool,
    firstInferenceTimeMs: Double,
    secondInferenceTimeMs: Double,
    totalInferenceTimeMs: Double,
    runningMode: ImageEmbedderRunningModeOption
  ) {
    self.similarity = similarity
    self.dimensions = dimensions
    self.firstNorm = firstNorm
    self.secondNorm = secondNorm
    self.isQuantized = isQuantized
    self.firstInferenceTimeMs = firstInferenceTimeMs
    self.secondInferenceTimeMs = secondInferenceTimeMs
    self.totalInferenceTimeMs = totalInferenceTimeMs
    self.runningMode = runningMode
  }
}

/// Extracted representative frame metadata from a user-selected video clip.
public struct ExtractedVideoFrame: Sendable {
  public let imageData: Data
  public let timestampMs: Int
  public let durationMs: Int

  public init(imageData: Data, timestampMs: Int, durationMs: Int) {
    self.imageData = imageData
    self.timestampMs = timestampMs
    self.durationMs = durationMs
  }
}

/// Asynchronous events emitted during `LIVE_STREAM` camera comparison.
public enum LiveEmbeddingComparisonEvent: Sendable {
  case comparison(ImageComparisonResult)
  case error(String)
}

/// Errors surfaced by ``ImageEmbedderHelper``.
public enum ImageEmbedderError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case inferenceFailed(String)
  case invalidImage(String)
  case videoLoadFailed(String)
  case notInitialized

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
    case .inferenceFailed(let message):
      return message
    case .invalidImage(let message):
      return message
    case .videoLoadFailed(let message):
      return message
    case .notInitialized:
      return "Image Embedder is not initialized."
    }
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksVision.ImageEmbedder`.
///
/// Runs model loading, `IMAGE`, `VIDEO`, and `LIVE_STREAM` embedding extraction off the main
/// actor, resolves bundled/sideloaded models via `SampleModelLocator`, and surfaces exact delegate
/// errors without silent GPU-to-CPU fallback.
public actor ImageEmbedderHelper {
  private struct Configuration: Equatable {
    let model: ImageEmbedderModelOption
    let modelPath: String
    let delegate: ImageEmbedderDelegateOption
    let runningMode: ImageEmbedderRunningModeOption
    let l2Normalize: Bool
    let quantize: Bool
  }

  private let locator: SampleModelLocator
  private var activeConfig: Configuration?
  private var imageEmbedder: ImageEmbedder?
  private var videoEmbedder: ImageEmbedder?
  private var lastVideoTimestampMs: Int = -1
  private let liveStreamBox = LiveStreamBox()

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `ImageEmbedder` with the requested options and returns load time in ms.
  @discardableResult
  public func load(
    model: ImageEmbedderModelOption = .mobilenetV3Small,
    delegate: ImageEmbedderDelegateOption = .cpu,
    runningMode: ImageEmbedderRunningModeOption = .image,
    l2Normalize: Bool = true,
    quantize: Bool = false
  ) throws -> Double {
    imageEmbedder = nil
    videoEmbedder = nil
    lastVideoTimestampMs = -1
    liveStreamBox.reset()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw ImageEmbedderError.initializationFailed(error.localizedDescription)
    }

    let config = Configuration(
      model: model,
      modelPath: modelURL.path,
      delegate: delegate,
      runningMode: runningMode,
      l2Normalize: l2Normalize,
      quantize: quantize
    )

    let start = ContinuousClock.now
    switch runningMode {
    case .image:
      imageEmbedder = try Self.createEmbedder(config: config, liveStreamResultHandler: nil)
    case .video:
      videoEmbedder = try Self.createEmbedder(config: config, liveStreamResultHandler: nil)
    case .liveStream:
      let session = LiveStreamSession()
      let embedder = try Self.createEmbedder(
        config: config,
        liveStreamResultHandler: liveStreamBox.resultHandler(for: session)
      )
      liveStreamBox.install(embedder: embedder, session: session, onEvent: nil)
    }

    activeConfig = config
    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases all underlying MediaPipe task instances.
  public func close() {
    imageEmbedder = nil
    videoEmbedder = nil
    lastVideoTimestampMs = -1
    liveStreamBox.reset()
    activeConfig = nil
  }

  // MARK: - IMAGE Mode

  /// Computes a single image embedding in `IMAGE` mode.
  public func embed(
    image: CGImage,
    regionOfInterest: CGRect? = nil
  ) throws -> ImageEmbeddingVector {
    let embedder = try ensureImageEmbedder()
    let (embedding, elapsedMs) = try runImageEmbed(
      embedder: embedder,
      image: image,
      regionOfInterest: regionOfInterest
    )
    return Self.mapEmbedding(
      embedding,
      timestampMs: 0,
      inferenceTimeMs: elapsedMs,
      runningMode: .image
    )
  }

  /// Decodes raw image bytes and computes a single embedding in `IMAGE` mode.
  public func embed(imageData: Data) throws -> ImageEmbeddingVector {
    guard let image = SampleImageIO.decodeUprightCGImage(from: imageData) else {
      throw ImageEmbedderError.invalidImage("Could not decode image data.")
    }
    return try embed(image: image)
  }

  /// Loads an image file from disk and computes a single embedding in `IMAGE` mode.
  public func embed(imageURL: URL) throws -> ImageEmbeddingVector {
    guard let image = SampleImageIO.decodeUprightCGImage(at: imageURL) else {
      throw ImageEmbedderError.invalidImage(
        "Could not read image at '\(imageURL.lastPathComponent)'."
      )
    }
    return try embed(image: image)
  }

  /// Compares two `CGImage` inputs using MediaPipe's `ImageEmbedder.cosineSimilarity`.
  public func compare(
    firstImage: CGImage,
    secondImage: CGImage
  ) throws -> ImageComparisonResult {
    let embedder = try ensureImageEmbedder()
    let totalStart = ContinuousClock.now
    let (firstEmbedding, firstMs) = try runImageEmbed(
      embedder: embedder,
      image: firstImage,
      regionOfInterest: nil
    )
    let (secondEmbedding, secondMs) = try runImageEmbed(
      embedder: embedder,
      image: secondImage,
      regionOfInterest: nil
    )
    let totalMs = Self.elapsedMilliseconds(since: totalStart)
    return try Self.makeComparisonResult(
      firstEmbedding: firstEmbedding,
      secondEmbedding: secondEmbedding,
      firstMs: firstMs,
      secondMs: secondMs,
      totalMs: totalMs,
      runningMode: .image
    )
  }

  /// Compares two ``ImageEmbedderInput`` values (photos or video frames).
  ///
  /// Uses `VIDEO` running mode when either input is a `.videoFrame`, and `IMAGE` running mode
  /// otherwise.
  public func compare(
    _ first: ImageEmbedderInput,
    _ second: ImageEmbedderInput
  ) async throws -> ImageComparisonResult {
    let firstImage = try await resolveCGImage(for: first)
    let secondImage = try await resolveCGImage(for: second)

    if first.isVideo || second.isVideo {
      return try compareVideoPair(
        firstImage: firstImage,
        secondImage: secondImage
      )
    }
    return try compare(firstImage: firstImage, secondImage: secondImage)
  }

  // MARK: - VIDEO Mode

  /// Computes a single video-frame embedding at a monotonically increasing timestamp in `VIDEO`
  /// mode.
  public func embedVideoFrame(
    image: CGImage,
    timestampMs: Int,
    regionOfInterest: CGRect? = nil
  ) throws -> ImageEmbeddingVector {
    let embedder = try ensureVideoEmbedder()
    let effectiveTs = max(lastVideoTimestampMs + 1, timestampMs)
    let mpImage = try Self.makeMPImage(from: image)
    let start = ContinuousClock.now
    let rawResult: ImageEmbedderResult
    do {
      if let roi = regionOfInterest {
        rawResult = try embedder.embed(
          videoFrame: mpImage,
          timestampInMilliseconds: effectiveTs,
          imageProcessingOptions: ImageProcessingOptions(regionOfInterest: roi)
        )
      } else {
        rawResult = try embedder.embed(
          videoFrame: mpImage,
          timestampInMilliseconds: effectiveTs
        )
      }
    } catch {
      throw ImageEmbedderError.inferenceFailed(error.localizedDescription)
    }
    lastVideoTimestampMs = effectiveTs
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    guard let embedding = rawResult.embeddingResult.embeddings.first else {
      throw ImageEmbedderError.inferenceFailed("Model returned no embeddings.")
    }
    return Self.mapEmbedding(
      embedding,
      timestampMs: effectiveTs,
      inferenceTimeMs: elapsedMs,
      runningMode: .video
    )
  }

  /// Embeds two frames sequentially in `VIDEO` mode (monotonically increasing timestamps) and
  /// computes their cosine similarity.
  public func compareVideoPair(
    firstImage: CGImage,
    secondImage: CGImage,
    firstTimestampMs: Int = 0,
    secondTimestampMs: Int = 100
  ) throws -> ImageComparisonResult {
    let embedder = try ensureVideoEmbedder()
    let firstTs = max(lastVideoTimestampMs + 1, firstTimestampMs)
    let secondTs = max(firstTs + 1, secondTimestampMs)

    let firstMP = try Self.makeMPImage(from: firstImage)
    let secondMP = try Self.makeMPImage(from: secondImage)

    let totalStart = ContinuousClock.now

    let firstStart = ContinuousClock.now
    let firstResult: ImageEmbedderResult
    do {
      firstResult = try embedder.embed(
        videoFrame: firstMP,
        timestampInMilliseconds: firstTs
      )
    } catch {
      throw ImageEmbedderError.inferenceFailed(error.localizedDescription)
    }
    let firstMs = Self.elapsedMilliseconds(since: firstStart)
    lastVideoTimestampMs = firstTs

    let secondStart = ContinuousClock.now
    let secondResult: ImageEmbedderResult
    do {
      secondResult = try embedder.embed(
        videoFrame: secondMP,
        timestampInMilliseconds: secondTs
      )
    } catch {
      throw ImageEmbedderError.inferenceFailed(error.localizedDescription)
    }
    let secondMs = Self.elapsedMilliseconds(since: secondStart)
    lastVideoTimestampMs = secondTs

    let totalMs = Self.elapsedMilliseconds(since: totalStart)
    guard
      let firstEmbedding = firstResult.embeddingResult.embeddings.first,
      let secondEmbedding = secondResult.embeddingResult.embeddings.first
    else {
      throw ImageEmbedderError.inferenceFailed("Model returned no embeddings.")
    }
    return try Self.makeComparisonResult(
      firstEmbedding: firstEmbedding,
      secondEmbedding: secondEmbedding,
      firstMs: firstMs,
      secondMs: secondMs,
      totalMs: totalMs,
      runningMode: .video
    )
  }

  /// Extracts a representative frame from a video asset URL as normalized JPEG bytes for preview
  /// and `VIDEO` mode comparison.
  public static func extractRepresentativeVideoFrame(
    from url: URL,
    maxDimension: CGFloat = 1024
  ) async throws -> ExtractedVideoFrame {
    let asset = AVURLAsset(url: url)
    let duration: CMTime
    do {
      duration = try await asset.load(.duration)
    } catch {
      throw ImageEmbedderError.videoLoadFailed(
        "Could not inspect video '\(url.lastPathComponent)': \(error.localizedDescription)"
      )
    }

    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      throw ImageEmbedderError.videoLoadFailed("Selected video has an invalid or zero duration.")
    }
    let durationMs = max(1, Int((durationSeconds * 1000.0).rounded()))
    let sampleMs = min(durationMs / 4, 1_000)

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
    generator.requestedTimeToleranceBefore = CMTime(value: 100, timescale: 1000)
    generator.requestedTimeToleranceAfter = CMTime(value: 100, timescale: 1000)

    let cgImage: CGImage
    do {
      cgImage = try await generator.image(at: CMTime(value: Int64(sampleMs), timescale: 1000)).image
    } catch {
      do {
        cgImage = try await generator.image(at: .zero).image
      } catch {
        throw ImageEmbedderError.videoLoadFailed(
          "Could not decode a frame from '\(url.lastPathComponent)': \(error.localizedDescription)"
        )
      }
    }

    guard let jpegData = SampleImageIO.encodeJPEG(cgImage, quality: 0.9) else {
      throw ImageEmbedderError.videoLoadFailed("Could not encode extracted video frame.")
    }
    return ExtractedVideoFrame(
      imageData: jpegData,
      timestampMs: sampleMs,
      durationMs: durationMs
    )
  }

  // MARK: - LIVE_STREAM Mode

  /// Starts a `LIVE_STREAM` embedder comparing every incoming camera frame against `referenceImage`
  /// and delivering asynchronous events to `onEvent`.
  @discardableResult
  public func startLiveStream(
    model: ImageEmbedderModelOption = .mobilenetV3Small,
    delegate: ImageEmbedderDelegateOption = .cpu,
    l2Normalize: Bool = true,
    quantize: Bool = false,
    referenceImage: CGImage,
    onEvent: @escaping @Sendable (LiveEmbeddingComparisonEvent) -> Void
  ) throws -> Double {
    liveStreamBox.reset()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw ImageEmbedderError.initializationFailed(error.localizedDescription)
    }

    let imageConfig = Configuration(
      model: model,
      modelPath: modelURL.path,
      delegate: delegate,
      runningMode: .image,
      l2Normalize: l2Normalize,
      quantize: quantize
    )
    let liveConfig = Configuration(
      model: model,
      modelPath: modelURL.path,
      delegate: delegate,
      runningMode: .liveStream,
      l2Normalize: l2Normalize,
      quantize: quantize
    )

    let start = ContinuousClock.now
    let refEmbedder = try Self.createEmbedder(config: imageConfig, liveStreamResultHandler: nil)
    let (referenceEmbedding, referenceMs) = try runImageEmbed(
      embedder: refEmbedder,
      image: referenceImage,
      regionOfInterest: nil
    )

    let session = LiveStreamSession()
    let liveEmbedder = try Self.createEmbedder(
      config: liveConfig,
      liveStreamResultHandler: liveStreamBox.resultHandler(for: session)
    )

    imageEmbedder = refEmbedder
    activeConfig = liveConfig
    liveStreamBox.install(
      embedder: liveEmbedder,
      session: session,
      referenceEmbedding: referenceEmbedding,
      referenceInferenceMs: referenceMs,
      onEvent: onEvent
    )
    return Self.elapsedMilliseconds(since: start)
  }

  /// Updates the reference photo compared against incoming live camera frames without tearing down
  /// the active `LIVE_STREAM` session.
  public func updateLiveReference(image: CGImage) throws {
    let refEmbedder = try ensureImageEmbedder()
    let (referenceEmbedding, referenceMs) = try runImageEmbed(
      embedder: refEmbedder,
      image: image,
      regionOfInterest: nil
    )
    liveStreamBox.updateReference(
      embedding: referenceEmbedding,
      inferenceMs: referenceMs
    )
  }

  /// Stops and releases the active `LIVE_STREAM` embedder.
  public func stopLiveStream() {
    liveStreamBox.reset()
  }

  /// Submits a live camera `CMSampleBuffer` off-actor with zero copies and automatic backpressure.
  /// Drops the incoming frame if an earlier live frame is still being embedded.
  public nonisolated func submitLiveSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up
  ) {
    liveStreamBox.submit(sampleBuffer: sampleBuffer, orientation: orientation)
  }

  /// Submits a `CGImage` frame to an active `LIVE_STREAM` embedder (for tests and validation).
  public func embedLiveStreamFrame(
    image: CGImage,
    timestampMs: Int
  ) throws {
    let mpImage = try Self.makeMPImage(from: image)
    try liveStreamBox.submit(mpImage: mpImage, timestampMs: timestampMs)
  }

  // MARK: - Private MediaPipe Helpers

  private func ensureImageEmbedder() throws -> ImageEmbedder {
    guard let config = activeConfig else {
      throw ImageEmbedderError.notInitialized
    }
    if let existing = imageEmbedder {
      return existing
    }
    let imageConfig = Configuration(
      model: config.model,
      modelPath: config.modelPath,
      delegate: config.delegate,
      runningMode: .image,
      l2Normalize: config.l2Normalize,
      quantize: config.quantize
    )
    let created = try Self.createEmbedder(config: imageConfig, liveStreamResultHandler: nil)
    imageEmbedder = created
    return created
  }

  private func ensureVideoEmbedder() throws -> ImageEmbedder {
    guard let config = activeConfig else {
      throw ImageEmbedderError.notInitialized
    }
    if let existing = videoEmbedder {
      return existing
    }
    let videoConfig = Configuration(
      model: config.model,
      modelPath: config.modelPath,
      delegate: config.delegate,
      runningMode: .video,
      l2Normalize: config.l2Normalize,
      quantize: config.quantize
    )
    let created = try Self.createEmbedder(config: videoConfig, liveStreamResultHandler: nil)
    videoEmbedder = created
    lastVideoTimestampMs = -1
    return created
  }

  private func runImageEmbed(
    embedder: ImageEmbedder,
    image: CGImage,
    regionOfInterest: CGRect?
  ) throws -> (Embedding, Double) {
    let mpImage = try Self.makeMPImage(from: image)
    let start = ContinuousClock.now
    let rawResult: ImageEmbedderResult
    do {
      if let roi = regionOfInterest {
        rawResult = try embedder.embed(
          image: mpImage,
          imageProcessingOptions: ImageProcessingOptions(regionOfInterest: roi)
        )
      } else {
        rawResult = try embedder.embed(image: mpImage)
      }
    } catch {
      throw ImageEmbedderError.inferenceFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    guard let embedding = rawResult.embeddingResult.embeddings.first else {
      throw ImageEmbedderError.inferenceFailed("Model returned no embeddings.")
    }
    return (embedding, elapsedMs)
  }

  private func resolveCGImage(for input: ImageEmbedderInput) async throws -> CGImage {
    switch input {
    case .imageData(let data, _):
      guard !data.isEmpty, let image = SampleImageIO.decodeUprightCGImage(from: data) else {
        throw ImageEmbedderError.invalidImage("Could not decode image data.")
      }
      return image
    case .imageURL(let url, _):
      guard let image = SampleImageIO.decodeUprightCGImage(at: url) else {
        throw ImageEmbedderError.invalidImage(
          "Could not load image at '\(url.lastPathComponent)'."
        )
      }
      return image
    case .videoFrame(let url, let timestampMs, _):
      let asset = AVURLAsset(url: url)
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 1024, height: 1024)
      generator.requestedTimeToleranceBefore = CMTime(value: 100, timescale: 1000)
      generator.requestedTimeToleranceAfter = CMTime(value: 100, timescale: 1000)
      do {
        return try await generator.image(
          at: CMTime(value: Int64(max(0, timestampMs)), timescale: 1000)
        ).image
      } catch {
        throw ImageEmbedderError.videoLoadFailed(
          "Could not decode video frame at \(timestampMs) ms: \(error.localizedDescription)"
        )
      }
    }
  }

  private static func createEmbedder(
    config: Configuration,
    liveStreamResultHandler: ImageEmbedderOptions.LiveStreamResultHandler?
  ) throws -> ImageEmbedder {
    var options = ImageEmbedderOptions()
    options.baseOptions.modelAssetPath = config.modelPath
    options.baseOptions.delegate = config.delegate.mediaPipeDelegate
    options.runningMode = config.runningMode.mediaPipeRunningMode
    options.l2Normalize = config.l2Normalize
    options.quantize = config.quantize
    if config.runningMode == .liveStream {
      options.liveStreamResultHandler = liveStreamResultHandler
    }

    do {
      return try ImageEmbedder(options: options)
    } catch {
      if config.delegate == .gpu {
        throw ImageEmbedderError.gpuUnsupported(error.localizedDescription)
      }
      throw ImageEmbedderError.initializationFailed(error.localizedDescription)
    }
  }

  fileprivate static func makeMPImage(from image: CGImage) throws -> MPImage {
    guard image.width > 0, image.height > 0 else {
      throw ImageEmbedderError.invalidImage("Input image has zero dimensions.")
    }
    // Ensure a valid RGB+Alpha CGImage if the source uses a non-RGB color space.
    if image.colorSpace?.model == .rgb {
      if let mpImage = try? MPImage(cgImage: image) {
        return mpImage
      }
    }
    guard let normalized = normalizeToRGBA(image) else {
      throw ImageEmbedderError.invalidImage(
        "Could not prepare image for MediaPipe embedding."
      )
    }
    do {
      return try MPImage(cgImage: normalized)
    } catch {
      throw ImageEmbedderError.invalidImage(error.localizedDescription)
    }
  }

  private static func normalizeToRGBA(_ image: CGImage) -> CGImage? {
    let width = image.width
    let height = image.height
    guard width > 0, height > 0 else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }

  fileprivate static func mpImageOrientation(
    from orientation: CGImagePropertyOrientation
  ) -> MPImageOrientation {
    #if canImport(UIKit)
    switch orientation {
    case .up: return .up
    case .upMirrored: return .upMirrored
    case .down: return .down
    case .downMirrored: return .downMirrored
    case .left: return .left
    case .leftMirrored: return .leftMirrored
    case .right: return .right
    case .rightMirrored: return .rightMirrored
    }
    #else
    return orientation
    #endif
  }

  fileprivate static func mapEmbedding(
    _ embedding: Embedding,
    timestampMs: Int,
    inferenceTimeMs: Double,
    runningMode: ImageEmbedderRunningModeOption
  ) -> ImageEmbeddingVector {
    let extracted = extractValues(from: embedding)
    return ImageEmbeddingVector(
      floatEmbedding: extracted.floats,
      quantizedEmbedding: extracted.quantized,
      dimensions: extracted.dimensions,
      l2Norm: extracted.norm,
      isQuantized: extracted.quantized != nil,
      headIndex: embedding.headIndex,
      timestampMs: timestampMs,
      inferenceTimeMs: inferenceTimeMs,
      runningMode: runningMode
    )
  }

  fileprivate static func makeComparisonResult(
    firstEmbedding: Embedding,
    secondEmbedding: Embedding,
    firstMs: Double,
    secondMs: Double,
    totalMs: Double,
    runningMode: ImageEmbedderRunningModeOption
  ) throws -> ImageComparisonResult {
    let similarity: Double
    do {
      similarity = try ImageEmbedder.cosineSimilarity(
        embedding1: firstEmbedding,
        embedding2: secondEmbedding
      )
    } catch {
      throw ImageEmbedderError.inferenceFailed(error.localizedDescription)
    }

    let firstStats = extractValues(from: firstEmbedding)
    let secondStats = extractValues(from: secondEmbedding)
    return ImageComparisonResult(
      similarity: similarity,
      dimensions: firstStats.dimensions,
      firstNorm: firstStats.norm,
      secondNorm: secondStats.norm,
      isQuantized: firstStats.quantized != nil,
      firstInferenceTimeMs: firstMs,
      secondInferenceTimeMs: secondMs,
      totalInferenceTimeMs: totalMs,
      runningMode: runningMode
    )
  }

  fileprivate static func extractValues(
    from embedding: Embedding
  ) -> (floats: [Float]?, quantized: [UInt8]?, dimensions: Int, norm: Double) {
    if let floats = embedding.floatEmbedding, !floats.isEmpty {
      let sumSq = floats.reduce(0.0) { acc, value in
        let d = Double(value)
        return acc + d * d
      }
      return (floats, nil, floats.count, sqrt(sumSq))
    }
    if let bytes = embedding.quantizedEmbedding, !bytes.isEmpty {
      let sumSq = bytes.reduce(0.0) { acc, value in
        let signed = Double(Int8(bitPattern: value))
        return acc + signed * signed
      }
      return (nil, bytes, bytes.count, sqrt(sumSq))
    }
    return (nil, nil, 0, 0.0)
  }

  fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}

// MARK: - Thread-Safe Live Stream Result Bridge

/// Identifies the live-stream embedder that a result comes from. MediaPipe's
/// `ImageEmbedderOptions.liveStreamResultHandler` does not receive the embedder and is set before
/// the embedder exists, so the handler of each embedder captures a session instead.
private final class LiveStreamSession: Sendable {}

private final class LiveStreamBox: @unchecked Sendable {
  private let lock = NSLock()
  private var embedder: ImageEmbedder?
  private var session: LiveStreamSession?
  private var referenceEmbedding: Embedding?
  private var referenceInferenceMs: Double = 0
  private var onEvent: (@Sendable (LiveEmbeddingComparisonEvent) -> Void)?
  private var isFrameInFlight: Bool = false
  private var lastTimestampMs: Int = 0
  private var pendingStarts: [Int: ContinuousClock.Instant] = [:]

  /// Returns the `liveStreamResultHandler` for the embedder of `session`. The helper owns the box:
  /// once it is released, results still in flight are dropped.
  func resultHandler(
    for session: LiveStreamSession
  ) -> ImageEmbedderOptions.LiveStreamResultHandler {
    { [weak self] outcome, timestampInMilliseconds in
      self?.didFinishEmbedding(
        outcome,
        timestampInMilliseconds: timestampInMilliseconds,
        session: session
      )
    }
  }

  func install(
    embedder: ImageEmbedder,
    session: LiveStreamSession,
    referenceEmbedding: Embedding? = nil,
    referenceInferenceMs: Double = 0,
    onEvent: (@Sendable (LiveEmbeddingComparisonEvent) -> Void)?
  ) {
    lock.lock()
    self.embedder = embedder
    self.session = session
    self.referenceEmbedding = referenceEmbedding
    self.referenceInferenceMs = referenceInferenceMs
    self.onEvent = onEvent
    self.isFrameInFlight = false
    self.lastTimestampMs = 0
    self.pendingStarts.removeAll()
    lock.unlock()
  }

  func updateReference(embedding: Embedding, inferenceMs: Double) {
    lock.lock()
    self.referenceEmbedding = embedding
    self.referenceInferenceMs = inferenceMs
    lock.unlock()
  }

  func reset() {
    lock.lock()
    self.embedder = nil
    self.session = nil
    self.referenceEmbedding = nil
    self.referenceInferenceMs = 0
    self.onEvent = nil
    self.isFrameInFlight = false
    self.lastTimestampMs = 0
    self.pendingStarts.removeAll()
    lock.unlock()
  }

  func submit(sampleBuffer: CMSampleBuffer, orientation: CGImagePropertyOrientation) {
    lock.lock()
    guard let activeEmbedder = embedder, !isFrameInFlight else {
      lock.unlock()
      return
    }
    let nowMs = Int(Date().timeIntervalSince1970 * 1000.0)
    let timestampMs = max(lastTimestampMs + 1, nowMs)
    lastTimestampMs = timestampMs
    isFrameInFlight = true
    pendingStarts[timestampMs] = .now
    let callback = onEvent
    lock.unlock()

    do {
      let mpImage = try MPImage(
        sampleBuffer: sampleBuffer,
        orientation: ImageEmbedderHelper.mpImageOrientation(from: orientation)
      )
      try activeEmbedder.embedAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      lock.lock()
      if embedder === activeEmbedder {
        isFrameInFlight = false
        pendingStarts.removeValue(forKey: timestampMs)
      }
      lock.unlock()
      callback?(.error(error.localizedDescription))
    }
  }

  func submit(mpImage: MPImage, timestampMs: Int) throws {
    lock.lock()
    guard let activeEmbedder = embedder else {
      lock.unlock()
      throw ImageEmbedderError.notInitialized
    }
    let effectiveTs = max(lastTimestampMs + 1, timestampMs)
    lastTimestampMs = effectiveTs
    pendingStarts[effectiveTs] = .now
    lock.unlock()

    do {
      try activeEmbedder.embedAsync(image: mpImage, timestampInMilliseconds: effectiveTs)
    } catch {
      lock.lock()
      pendingStarts.removeValue(forKey: effectiveTs)
      lock.unlock()
      throw ImageEmbedderError.inferenceFailed(error.localizedDescription)
    }
  }

  func didFinishEmbedding(
    _ outcome: Result<ImageEmbedderResult, any Error>,
    timestampInMilliseconds: Int,
    session: LiveStreamSession
  ) {
    lock.lock()
    guard self.session === session else {
      lock.unlock()
      return
    }
    isFrameInFlight = false
    let startInstant = pendingStarts.removeValue(forKey: timestampInMilliseconds)
    let refEmbedding = referenceEmbedding
    let refMs = referenceInferenceMs
    let callback = onEvent
    lock.unlock()

    let latencyMs = startInstant.map { ImageEmbedderHelper.elapsedMilliseconds(since: $0) } ?? 0.0

    let result: ImageEmbedderResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      callback?(.error(error.localizedDescription))
      return
    }
    guard let liveEmbedding = result.embeddingResult.embeddings.first else {
      callback?(.error("Live stream returned an empty embedding result."))
      return
    }
    guard let refEmbedding else {
      callback?(.error("Live stream reference embedding is unavailable."))
      return
    }

    do {
      let comparison = try ImageEmbedderHelper.makeComparisonResult(
        firstEmbedding: liveEmbedding,
        secondEmbedding: refEmbedding,
        firstMs: latencyMs,
        secondMs: refMs,
        totalMs: latencyMs,
        runningMode: .liveStream
      )
      callback?(.comparison(comparison))
    } catch {
      callback?(.error(error.localizedDescription))
    }
  }
}
