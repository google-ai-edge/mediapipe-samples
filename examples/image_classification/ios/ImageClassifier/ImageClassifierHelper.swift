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

/// Supported MediaPipe image classification models bundled with this sample.
public enum ImageClassifierModelOption: String, CaseIterable, Identifiable, Sendable {
  case efficientnetLite0 = "efficientnet_lite0"
  case efficientnetLite2 = "efficientnet_lite2"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .efficientnetLite0: return "EfficientNet-Lite0"
    case .efficientnetLite2: return "EfficientNet-Lite2"
    }
  }

  public var shortName: String {
    switch self {
    case .efficientnetLite0: return "Lite0"
    case .efficientnetLite2: return "Lite2"
    }
  }

  public var fullName: String {
    switch self {
    case .efficientnetLite0: return "EfficientNet-Lite0 (Float32)"
    case .efficientnetLite2: return "EfficientNet-Lite2 (Float32)"
    }
  }

  public var summary: String {
    switch self {
    case .efficientnetLite0:
      return "Fast, lightweight 1,000-class ImageNet classifier (~18.6 MB)."
    case .efficientnetLite2:
      return "Higher-accuracy 1,000-class ImageNet classifier (~24.3 MB)."
    }
  }

  public var resourceName: String { rawValue }

  public var fileExtension: String { "tflite" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }

  /// Whether GPU (Metal) delegate is verified reliable for this model in the Settings UI.
  /// Updated empirically against MediaPipeTasksVision on iOS.
  public var supportsGpuInUI: Bool {
    switch self {
    case .efficientnetLite0, .efficientnetLite2:
      return true
    }
  }
}

/// Hardware execution delegate supported programmatically by MediaPipe Tasks Vision.
public enum ImageClassifierDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

/// MediaPipe ImageClassifier running mode.
public enum ImageClassifierRunningModeOption: String, CaseIterable, Identifiable, Sendable {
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

/// Ranked image class prediction returned by MediaPipe `ImageClassifier`.
public struct ImageClassificationCategory: Identifiable, Equatable, Sendable {
  public let id: String
  public let index: Int
  public let categoryName: String
  public let displayName: String?
  public let score: Float

  /// Raw category label preferring `displayName` over `categoryName`.
  public var label: String {
    if let displayName, !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return displayName
    }
    if !categoryName.isEmpty {
      return categoryName
    }
    return "Category \(index)"
  }

  /// Display-ready label with sentence capitalization while preserving inner capitalization.
  public var displayLabel: String {
    let raw = label
    guard let first = raw.first else { return raw }
    return first.uppercased() + raw.dropFirst()
  }

  public init(
    index: Int,
    categoryName: String,
    displayName: String?,
    score: Float
  ) {
    self.index = index
    self.categoryName = categoryName
    self.displayName = displayName
    self.score = score
    let resolved = (displayName?.isEmpty == false ? displayName! : categoryName)
    self.id = "\(index)-\(resolved)"
  }
}

/// Structured output of classifying a single image or frame.
public struct ImageClassificationResult: Equatable, Sendable {
  public let categories: [ImageClassificationCategory]
  public let headIndex: Int
  public let timestampMs: Int
  public let inferenceTimeMs: Double
  public let runningMode: ImageClassifierRunningModeOption

  public var topCategory: ImageClassificationCategory? {
    categories.first
  }

  public init(
    categories: [ImageClassificationCategory],
    headIndex: Int = 0,
    timestampMs: Int = 0,
    inferenceTimeMs: Double,
    runningMode: ImageClassifierRunningModeOption
  ) {
    self.categories = categories
    self.headIndex = headIndex
    self.timestampMs = timestampMs
    self.inferenceTimeMs = inferenceTimeMs
    self.runningMode = runningMode
  }
}

/// Classification result for a single sampled frame of a video.
public struct VideoFrameClassification: Identifiable, Equatable, Sendable {
  public var id: Int { frameIndex }
  public let frameIndex: Int
  public let timestampMs: Int
  public let categories: [ImageClassificationCategory]
  public let inferenceTimeMs: Double

  public var topCategory: ImageClassificationCategory? {
    categories.first
  }

  public init(
    frameIndex: Int,
    timestampMs: Int,
    categories: [ImageClassificationCategory],
    inferenceTimeMs: Double
  ) {
    self.frameIndex = frameIndex
    self.timestampMs = timestampMs
    self.categories = categories
    self.inferenceTimeMs = inferenceTimeMs
  }
}

/// Structured output of classifying sampled frames across a video file in `VIDEO` mode.
public struct VideoClassificationResult: Equatable, Sendable {
  public let frames: [VideoFrameClassification]
  public let averageInferenceTimeMs: Double
  public let durationMs: Int
  public let frameIntervalMs: Int

  public init(
    frames: [VideoFrameClassification],
    averageInferenceTimeMs: Double,
    durationMs: Int,
    frameIntervalMs: Int
  ) {
    self.frames = frames
    self.averageInferenceTimeMs = averageInferenceTimeMs
    self.durationMs = durationMs
    self.frameIntervalMs = frameIntervalMs
  }
}

/// Asynchronous events emitted during `LIVE_STREAM` camera classification.
public enum LiveClassificationEvent: Sendable {
  case classification(ImageClassificationResult)
  case error(String)
}

/// Errors surfaced by ``ImageClassifierHelper``.
public enum ImageClassifierError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case classificationFailed(String)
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
    case .classificationFailed(let message):
      return message
    case .invalidImage(let message):
      return message
    case .videoLoadFailed(let message):
      return message
    case .notInitialized:
      return "Image Classifier is not initialized."
    }
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksVision.ImageClassifier`.
///
/// Runs model loading, `IMAGE`, `VIDEO`, and `LIVE_STREAM` inference off the main actor,
/// resolving bundled/sideloaded models via `SampleModelLocator` and surfacing exact delegate
/// errors without silent GPU-to-CPU fallback.
public actor ImageClassifierHelper {
  private struct Configuration: Equatable {
    let model: ImageClassifierModelOption
    let modelPath: String
    let delegate: ImageClassifierDelegateOption
    let runningMode: ImageClassifierRunningModeOption
    let maxResults: Int
    let scoreThreshold: Float
  }

  private let locator: SampleModelLocator
  private var activeConfig: Configuration?
  private var imageClassifier: ImageClassifier?
  private var videoClassifier: ImageClassifier?
  private var lastVideoTimestampMs: Int = -1
  private let liveStreamBox = LiveStreamBox()

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `ImageClassifier` with the requested options and returns load time in ms.
  @discardableResult
  public func load(
    model: ImageClassifierModelOption = .efficientnetLite0,
    delegate: ImageClassifierDelegateOption = .cpu,
    runningMode: ImageClassifierRunningModeOption = .image,
    maxResults: Int = 3,
    scoreThreshold: Float = 0.0
  ) throws -> Double {
    imageClassifier = nil
    videoClassifier = nil
    lastVideoTimestampMs = -1
    liveStreamBox.reset()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw ImageClassifierError.initializationFailed(error.localizedDescription)
    }

    let config = Configuration(
      model: model,
      modelPath: modelURL.path,
      delegate: delegate,
      runningMode: runningMode,
      maxResults: maxResults,
      scoreThreshold: scoreThreshold
    )

    let start = ContinuousClock.now
    switch runningMode {
    case .image:
      imageClassifier = try Self.createClassifier(config: config, liveStreamResultHandler: nil)
    case .video:
      videoClassifier = try Self.createClassifier(config: config, liveStreamResultHandler: nil)
    case .liveStream:
      let token = LiveStreamToken()
      let classifier = try Self.createClassifier(
        config: config,
        liveStreamResultHandler: liveStreamBox.resultHandler(for: token)
      )
      liveStreamBox.install(classifier: classifier, token: token, onEvent: nil)
    }

    activeConfig = config
    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases all underlying MediaPipe task instances.
  public func close() {
    imageClassifier = nil
    videoClassifier = nil
    lastVideoTimestampMs = -1
    liveStreamBox.reset()
    activeConfig = nil
  }

  // MARK: - IMAGE Mode

  /// Classifies a single `CGImage` in `IMAGE` mode.
  public func classify(image: CGImage) throws -> ImageClassificationResult {
    guard let config = activeConfig else {
      throw ImageClassifierError.notInitialized
    }
    let classifier: ImageClassifier
    if let existing = imageClassifier, config.runningMode == .image {
      classifier = existing
    } else {
      let imageConfig = Configuration(
        model: config.model,
        modelPath: config.modelPath,
        delegate: config.delegate,
        runningMode: .image,
        maxResults: config.maxResults,
        scoreThreshold: config.scoreThreshold
      )
      let created = try Self.createClassifier(config: imageConfig, liveStreamResultHandler: nil)
      imageClassifier = created
      classifier = created
    }

    let mpImage = try Self.makeMPImage(from: image)
    let start = ContinuousClock.now
    let rawResult: ImageClassifierResult
    do {
      rawResult = try classifier.classify(image: mpImage)
    } catch {
      throw ImageClassifierError.classificationFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.mapResult(
      rawResult,
      timestampMs: rawResult.timestampInMilliseconds,
      inferenceTimeMs: elapsedMs,
      runningMode: .image
    )
  }

  /// Decodes raw image bytes and classifies them in `IMAGE` mode.
  public func classify(imageData: Data) throws -> ImageClassificationResult {
    guard let image = SampleImageIO.decodeUprightCGImage(from: imageData) else {
      throw ImageClassifierError.invalidImage("Could not decode image data.")
    }
    return try classify(image: image)
  }

  /// Loads an image from disk and classifies it in `IMAGE` mode.
  public func classify(imageAt url: URL) throws -> ImageClassificationResult {
    guard let image = SampleImageIO.decodeUprightCGImage(at: url) else {
      throw ImageClassifierError.invalidImage("Could not read image at '\(url.lastPathComponent)'.")
    }
    return try classify(image: image)
  }

  // MARK: - VIDEO Mode

  /// Classifies a single video frame at a monotonically increasing timestamp in `VIDEO` mode.
  public func classifyVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) throws -> ImageClassificationResult {
    guard let config = activeConfig else {
      throw ImageClassifierError.notInitialized
    }
    let classifier: ImageClassifier
    if let existing = videoClassifier, config.runningMode == .video {
      classifier = existing
    } else {
      let videoConfig = Configuration(
        model: config.model,
        modelPath: config.modelPath,
        delegate: config.delegate,
        runningMode: .video,
        maxResults: config.maxResults,
        scoreThreshold: config.scoreThreshold
      )
      let created = try Self.createClassifier(config: videoConfig, liveStreamResultHandler: nil)
      videoClassifier = created
      lastVideoTimestampMs = -1
      classifier = created
    }

    let effectiveTs = max(lastVideoTimestampMs + 1, timestampMs)
    let mpImage = try Self.makeMPImage(from: image)
    let start = ContinuousClock.now
    let rawResult: ImageClassifierResult
    do {
      rawResult = try classifier.classify(
        videoFrame: mpImage,
        timestampInMilliseconds: effectiveTs
      )
    } catch {
      throw ImageClassifierError.classificationFailed(error.localizedDescription)
    }
    lastVideoTimestampMs = effectiveTs
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.mapResult(
      rawResult,
      timestampMs: effectiveTs,
      inferenceTimeMs: elapsedMs,
      runningMode: .video
    )
  }

  /// Samples frames from a video asset at `frameIntervalMs` intervals and classifies them in
  /// `VIDEO` mode with monotonically increasing timestamps.
  public func classifyVideo(
    at url: URL,
    frameIntervalMs: Int = 300,
    maxFrames: Int = 30,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> VideoClassificationResult {
    guard let config = activeConfig else {
      throw ImageClassifierError.notInitialized
    }

    let asset = AVURLAsset(url: url)
    let duration: CMTime
    do {
      duration = try await asset.load(.duration)
    } catch {
      throw ImageClassifierError.videoLoadFailed(
        "Could not inspect video '\(url.lastPathComponent)': \(error.localizedDescription)"
      )
    }

    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      throw ImageClassifierError.videoLoadFailed("Selected video has an invalid or zero duration.")
    }

    let durationMs = max(1, Int((durationSeconds * 1000.0).rounded()))
    let intervalMs = max(100, frameIntervalMs)
    let rawCount = max(1, Int(ceil(Double(durationMs) / Double(intervalMs))))
    let frameCount = min(max(1, maxFrames), rawCount)
    let effectiveIntervalMs =
      rawCount > frameCount
      ? max(intervalMs, durationMs / max(1, frameCount))
      : intervalMs

    // Create a clean VIDEO-mode classifier for monotonic timestamps starting at 0.
    let videoConfig = Configuration(
      model: config.model,
      modelPath: config.modelPath,
      delegate: config.delegate,
      runningMode: .video,
      maxResults: config.maxResults,
      scoreThreshold: config.scoreThreshold
    )
    let classifier = try Self.createClassifier(config: videoConfig, liveStreamResultHandler: nil)

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 50, timescale: 1000)
    generator.requestedTimeToleranceAfter = CMTime(value: 50, timescale: 1000)

    var frames: [VideoFrameClassification] = []
    frames.reserveCapacity(frameCount)
    var totalInferenceMs: Double = 0

    for index in 0..<frameCount {
      try Task.checkCancellation()
      let tsMs = min(index * effectiveIntervalMs, max(0, durationMs - 1))
      let cmTime = CMTime(value: Int64(tsMs), timescale: 1000)

      let cgImage: CGImage
      do {
        cgImage = try await generator.image(at: cmTime).image
      } catch {
        if !frames.isEmpty { break }
        throw ImageClassifierError.videoLoadFailed(
          "Could not extract frame at \(tsMs) ms: \(error.localizedDescription)"
        )
      }

      let mpImage = try Self.makeMPImage(from: cgImage)
      // Ensure strictly monotonic timestamps even near the end of very short clips.
      let monotonicTs = max(index == 0 ? tsMs : (frames.last!.timestampMs + 1), tsMs)

      let start = ContinuousClock.now
      let rawResult: ImageClassifierResult
      do {
        rawResult = try classifier.classify(
          videoFrame: mpImage,
          timestampInMilliseconds: monotonicTs
        )
      } catch {
        throw ImageClassifierError.classificationFailed(error.localizedDescription)
      }
      let elapsedMs = Self.elapsedMilliseconds(since: start)
      totalInferenceMs += elapsedMs

      let mapped = Self.mapResult(
        rawResult,
        timestampMs: monotonicTs,
        inferenceTimeMs: elapsedMs,
        runningMode: .video
      )
      frames.append(
        VideoFrameClassification(
          frameIndex: index,
          timestampMs: monotonicTs,
          categories: mapped.categories,
          inferenceTimeMs: elapsedMs
        )
      )
      onProgress?(index + 1, frameCount)
    }

    guard !frames.isEmpty else {
      throw ImageClassifierError.videoLoadFailed("No video frames could be decoded.")
    }

    return VideoClassificationResult(
      frames: frames,
      averageInferenceTimeMs: totalInferenceMs / Double(frames.count),
      durationMs: durationMs,
      frameIntervalMs: effectiveIntervalMs
    )
  }

  /// Extracts lightweight preview thumbnails for the given video frame timestamps.
  public static func extractVideoThumbnails(
    from url: URL,
    timestampsMs: [Int],
    maxDimension: CGFloat = 720
  ) async -> [Int: CGImage] {
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
    generator.requestedTimeToleranceBefore = CMTime(value: 50, timescale: 1000)
    generator.requestedTimeToleranceAfter = CMTime(value: 50, timescale: 1000)

    var thumbnails: [Int: CGImage] = [:]
    for (index, tsMs) in timestampsMs.enumerated() {
      if Task.isCancelled { break }
      let time = CMTime(value: Int64(tsMs), timescale: 1000)
      if let cgImage = try? await generator.image(at: time).image {
        thumbnails[index] = cgImage
      }
    }
    return thumbnails
  }

  // MARK: - LIVE_STREAM Mode

  /// Starts a `LIVE_STREAM` classifier delivering asynchronous callbacks to `onEvent`.
  public func startLiveStream(
    model: ImageClassifierModelOption = .efficientnetLite0,
    delegate: ImageClassifierDelegateOption = .cpu,
    maxResults: Int = 3,
    scoreThreshold: Float = 0.0,
    onEvent: @escaping @Sendable (LiveClassificationEvent) -> Void
  ) throws -> Double {
    liveStreamBox.reset()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw ImageClassifierError.initializationFailed(error.localizedDescription)
    }

    let config = Configuration(
      model: model,
      modelPath: modelURL.path,
      delegate: delegate,
      runningMode: .liveStream,
      maxResults: maxResults,
      scoreThreshold: scoreThreshold
    )

    let start = ContinuousClock.now
    let token = LiveStreamToken()
    let classifier = try Self.createClassifier(
      config: config,
      liveStreamResultHandler: liveStreamBox.resultHandler(for: token)
    )
    liveStreamBox.install(classifier: classifier, token: token, onEvent: onEvent)
    activeConfig = config
    return Self.elapsedMilliseconds(since: start)
  }

  /// Stops and releases the active `LIVE_STREAM` classifier.
  public func stopLiveStream() {
    liveStreamBox.reset()
  }

  /// Submits a live camera `CMSampleBuffer` off-actor with zero copies and automatic backpressure.
  /// Drops the incoming frame if an earlier live frame is still being classified.
  public nonisolated func submitLiveSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up
  ) {
    liveStreamBox.submit(sampleBuffer: sampleBuffer, orientation: orientation)
  }

  /// Submits a `CGImage` frame to an active `LIVE_STREAM` classifier (for tests and validation).
  public func classifyLiveStreamFrame(
    image: CGImage,
    timestampMs: Int
  ) throws {
    let mpImage = try Self.makeMPImage(from: image)
    try liveStreamBox.submit(mpImage: mpImage, timestampMs: timestampMs)
  }

  // MARK: - Private MediaPipe Helpers

  private static func createClassifier(
    config: Configuration,
    liveStreamResultHandler: ImageClassifierOptions.LiveStreamResultHandler?
  ) throws -> ImageClassifier {
    var options = ImageClassifierOptions()
    options.baseOptions.modelAssetPath = config.modelPath
    options.baseOptions.delegate = config.delegate.mediaPipeDelegate
    options.runningMode = config.runningMode.mediaPipeRunningMode
    options.maxResults = config.maxResults
    if config.scoreThreshold > 0 {
      options.scoreThreshold = config.scoreThreshold
    }
    if config.runningMode == .liveStream {
      options.liveStreamResultHandler = liveStreamResultHandler
    }

    do {
      return try ImageClassifier(options: options)
    } catch {
      if config.delegate == .gpu {
        throw ImageClassifierError.gpuUnsupported(error.localizedDescription)
      }
      throw ImageClassifierError.initializationFailed(error.localizedDescription)
    }
  }

  fileprivate static func makeMPImage(from image: CGImage) throws -> MPImage {
    guard image.width > 0, image.height > 0 else {
      throw ImageClassifierError.invalidImage("Input image has zero dimensions.")
    }
    // Ensure a valid RGB+Alpha CGImage if the source uses a non-RGB color space.
    if image.colorSpace?.model == .rgb {
      if let mpImage = try? MPImage(cgImage: image) {
        return mpImage
      }
    }
    guard let normalized = normalizeToRGBA(image) else {
      throw ImageClassifierError.invalidImage(
        "Could not prepare image for MediaPipe classification."
      )
    }
    do {
      return try MPImage(cgImage: normalized)
    } catch {
      throw ImageClassifierError.invalidImage(error.localizedDescription)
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

  fileprivate static func mapResult(
    _ result: ImageClassifierResult,
    timestampMs: Int,
    inferenceTimeMs: Double,
    runningMode: ImageClassifierRunningModeOption
  ) -> ImageClassificationResult {
    guard let firstHead = result.classificationResult.classifications.first else {
      return ImageClassificationResult(
        categories: [],
        headIndex: 0,
        timestampMs: timestampMs,
        inferenceTimeMs: inferenceTimeMs,
        runningMode: runningMode
      )
    }
    let categories = firstHead.categories.map { category in
      ImageClassificationCategory(
        index: category.index,
        categoryName: category.categoryName ?? "",
        displayName: category.displayName,
        score: category.score
      )
    }
    return ImageClassificationResult(
      categories: categories,
      headIndex: firstHead.headIndex,
      timestampMs: timestampMs,
      inferenceTimeMs: inferenceTimeMs,
      runningMode: runningMode
    )
  }

  fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}

// MARK: - Thread-Safe Live Stream Result Bridge

/// Identifies the classifier a live-stream result comes from. The `liveStreamResultHandler` of
/// `ImageClassifierOptions` is not passed the classifier and has to exist before it, so the
/// handler of each classifier captures a token of its own instead.
private final class LiveStreamToken: Sendable {}

private final class LiveStreamBox: @unchecked Sendable {
  private let lock = NSLock()
  private var classifier: ImageClassifier?
  private var token: LiveStreamToken?
  private var onEvent: (@Sendable (LiveClassificationEvent) -> Void)?
  private var isFrameInFlight: Bool = false
  private var lastTimestampMs: Int = 0
  private var pendingStarts: [Int: ContinuousClock.Instant] = [:]

  func install(
    classifier: ImageClassifier,
    token: LiveStreamToken,
    onEvent: (@Sendable (LiveClassificationEvent) -> Void)?
  ) {
    lock.lock()
    self.classifier = classifier
    self.token = token
    self.onEvent = onEvent
    self.isFrameInFlight = false
    self.lastTimestampMs = 0
    self.pendingStarts.removeAll()
    lock.unlock()
  }

  func reset() {
    lock.lock()
    self.classifier = nil
    self.token = nil
    self.onEvent = nil
    self.isFrameInFlight = false
    self.lastTimestampMs = 0
    self.pendingStarts.removeAll()
    lock.unlock()
  }

  func submit(sampleBuffer: CMSampleBuffer, orientation: CGImagePropertyOrientation) {
    lock.lock()
    guard let activeClassifier = classifier, !isFrameInFlight else {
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
        orientation: ImageClassifierHelper.mpImageOrientation(from: orientation)
      )
      try activeClassifier.classifyAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      lock.lock()
      if classifier === activeClassifier {
        isFrameInFlight = false
        pendingStarts.removeValue(forKey: timestampMs)
      }
      lock.unlock()
      callback?(.error(error.localizedDescription))
    }
  }

  func submit(mpImage: MPImage, timestampMs: Int) throws {
    lock.lock()
    guard let activeClassifier = classifier else {
      lock.unlock()
      throw ImageClassifierError.notInitialized
    }
    let effectiveTs = max(lastTimestampMs + 1, timestampMs)
    lastTimestampMs = effectiveTs
    pendingStarts[effectiveTs] = .now
    lock.unlock()

    do {
      try activeClassifier.classifyAsync(image: mpImage, timestampInMilliseconds: effectiveTs)
    } catch {
      lock.lock()
      pendingStarts.removeValue(forKey: effectiveTs)
      lock.unlock()
      throw ImageClassifierError.classificationFailed(error.localizedDescription)
    }
  }

  /// Returns the `liveStreamResultHandler` for the options of the classifier that is installed
  /// with `token`. The handler holds the box weakly: the box owns the classifier, which owns
  /// the handler.
  func resultHandler(
    for token: LiveStreamToken
  ) -> ImageClassifierOptions.LiveStreamResultHandler {
    { [weak self] outcome, timestampInMilliseconds in
      self?.didFinishClassification(
        outcome,
        timestampInMilliseconds: timestampInMilliseconds,
        token: token
      )
    }
  }

  private func didFinishClassification(
    _ outcome: Result<ImageClassifierResult, any Error>,
    timestampInMilliseconds: Int,
    token: LiveStreamToken
  ) {
    lock.lock()
    guard self.token === token else {
      lock.unlock()
      return
    }
    isFrameInFlight = false
    let startInstant = pendingStarts.removeValue(forKey: timestampInMilliseconds)
    let callback = onEvent
    lock.unlock()

    let latencyMs = startInstant.map { ImageClassifierHelper.elapsedMilliseconds(since: $0) } ?? 0.0

    let result: ImageClassifierResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      callback?(.error(error.localizedDescription))
      return
    }
    let mapped = ImageClassifierHelper.mapResult(
      result,
      timestampMs: timestampInMilliseconds,
      inferenceTimeMs: latencyMs,
      runningMode: .liveStream
    )
    callback?(.classification(mapped))
  }
}
