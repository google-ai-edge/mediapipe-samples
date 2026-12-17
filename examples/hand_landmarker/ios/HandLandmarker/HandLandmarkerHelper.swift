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

/// Supported MediaPipe hand landmarker models bundled with this sample.
public enum HandLandmarkerModelOption: String, CaseIterable, Identifiable, Sendable {
  case full = "hand_landmarker"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .full: return "Hand Landmarker"
    }
  }

  public var fullName: String {
    switch self {
    case .full: return "Hand Landmarker (Full)"
    }
  }

  public var summary: String {
    switch self {
    case .full:
      return "Detects 21 3D hand keypoints and handedness for up to 4 hands on-device."
    }
  }

  public var resourceName: String { "hand_landmarker" }

  public var fileExtension: String { "task" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }
}

/// Hardware execution delegate supported programmatically by `MediaPipeTasksVision.HandLandmarker`.
public enum HandLandmarkerDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

private extension HandLandmarkerDelegateOption {
  var mediaPipeDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Running mode for MediaPipe `HandLandmarker`.
public enum HandLandmarkerRunningMode: String, CaseIterable, Identifiable, Sendable {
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
}

private extension HandLandmarkerRunningMode {
  var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// Immutable configuration passed to ``HandLandmarkerHelper``.
public struct HandLandmarkerConfiguration: Equatable, Sendable {
  public static let numHandsRange: ClosedRange<Int> = 1...4
  public static let confidenceRange: ClosedRange<Float> = 0.0...1.0
  public static let defaultNumHands: Int = 2
  public static let defaultMinHandDetectionConfidence: Float = 0.5
  public static let defaultMinHandPresenceConfidence: Float = 0.5
  public static let defaultMinTrackingConfidence: Float = 0.5

  public let model: HandLandmarkerModelOption
  public let delegate: HandLandmarkerDelegateOption
  public let runningMode: HandLandmarkerRunningMode
  public let numHands: Int
  public let minHandDetectionConfidence: Float
  public let minHandPresenceConfidence: Float
  public let minTrackingConfidence: Float

  public init(
    model: HandLandmarkerModelOption = .full,
    delegate: HandLandmarkerDelegateOption = .cpu,
    runningMode: HandLandmarkerRunningMode = .image,
    numHands: Int = HandLandmarkerConfiguration.defaultNumHands,
    minHandDetectionConfidence: Float = HandLandmarkerConfiguration.defaultMinHandDetectionConfidence,
    minHandPresenceConfidence: Float = HandLandmarkerConfiguration.defaultMinHandPresenceConfidence,
    minTrackingConfidence: Float = HandLandmarkerConfiguration.defaultMinTrackingConfidence
  ) {
    self.model = model
    self.delegate = delegate
    self.runningMode = runningMode
    self.numHands = min(max(numHands, Self.numHandsRange.lowerBound), Self.numHandsRange.upperBound)
    self.minHandDetectionConfidence = min(
      max(minHandDetectionConfidence, Self.confidenceRange.lowerBound),
      Self.confidenceRange.upperBound
    )
    self.minHandPresenceConfidence = min(
      max(minHandPresenceConfidence, Self.confidenceRange.lowerBound),
      Self.confidenceRange.upperBound
    )
    self.minTrackingConfidence = min(
      max(minTrackingConfidence, Self.confidenceRange.lowerBound),
      Self.confidenceRange.upperBound
    )
  }
}

/// Value-type 3D hand landmark point (normalized `[0, 1]` for image coordinates or meters for world).
public struct HandLandmarkPoint: Equatable, Sendable {
  public let index: Int
  public let x: Float
  public let y: Float
  public let z: Float
  public let visibility: Float?
  public let presence: Float?

  public init(
    index: Int,
    x: Float,
    y: Float,
    z: Float,
    visibility: Float? = nil,
    presence: Float? = nil
  ) {
    self.index = index
    self.x = x
    self.y = y
    self.z = z
    self.visibility = visibility
    self.presence = presence
  }
}

/// Skeletal connection between two of the 21 MediaPipe hand landmarks.
public struct HandLandmarkConnection: Equatable, Hashable, Sendable {
  public let start: Int
  public let end: Int

  public init(start: Int, end: Int) {
    self.start = start
    self.end = end
  }

  /// Landmark indices for the five fingertips (`Thumb`, `Index`, `Middle`, `Ring`, `Pinky`).
  public static let fingertipIndices: Set<Int> = [4, 8, 12, 16, 20]

  /// Landmark index for the wrist anchor.
  public static let wristIndex: Int = 0

  /// Standard 21 MediaPipe hand skeleton connections matching `HandLandmarker.handConnections`.
  public static let all: [HandLandmarkConnection] = [
    // Palm
    HandLandmarkConnection(start: 0, end: 1),
    HandLandmarkConnection(start: 0, end: 5),
    HandLandmarkConnection(start: 5, end: 9),
    HandLandmarkConnection(start: 9, end: 13),
    HandLandmarkConnection(start: 13, end: 17),
    HandLandmarkConnection(start: 0, end: 17),
    // Thumb
    HandLandmarkConnection(start: 1, end: 2),
    HandLandmarkConnection(start: 2, end: 3),
    HandLandmarkConnection(start: 3, end: 4),
    // Index finger
    HandLandmarkConnection(start: 5, end: 6),
    HandLandmarkConnection(start: 6, end: 7),
    HandLandmarkConnection(start: 7, end: 8),
    // Middle finger
    HandLandmarkConnection(start: 9, end: 10),
    HandLandmarkConnection(start: 10, end: 11),
    HandLandmarkConnection(start: 11, end: 12),
    // Ring finger
    HandLandmarkConnection(start: 13, end: 14),
    HandLandmarkConnection(start: 14, end: 15),
    HandLandmarkConnection(start: 15, end: 16),
    // Pinky finger
    HandLandmarkConnection(start: 17, end: 18),
    HandLandmarkConnection(start: 18, end: 19),
    HandLandmarkConnection(start: 19, end: 20),
  ]
}

/// Handedness prediction (`Left` or `Right`) associated with a detected hand.
public struct HandednessCategory: Equatable, Sendable {
  public let label: String
  public let categoryName: String
  public let score: Float
  public let index: Int

  public init(label: String, categoryName: String, score: Float, index: Int) {
    self.label = label
    self.categoryName = categoryName
    self.score = score
    self.index = index
  }

  public var confidencePercent: Int {
    Int((min(max(Double(score), 0.0), 1.0) * 100.0).rounded())
  }
}

/// A single detected hand containing its 21 normalized landmarks, 3D world landmarks, and handedness.
public struct DetectedHand: Identifiable, Equatable, Sendable {
  public let id: Int
  public let landmarks: [HandLandmarkPoint]
  public let worldLandmarks: [HandLandmarkPoint]
  public let handedness: HandednessCategory?

  public init(
    id: Int,
    landmarks: [HandLandmarkPoint],
    worldLandmarks: [HandLandmarkPoint],
    handedness: HandednessCategory?
  ) {
    self.id = id
    self.landmarks = landmarks
    self.worldLandmarks = worldLandmarks
    self.handedness = handedness
  }

  public var displayTitle: String {
    if let label = handedness?.label, !label.isEmpty {
      return "\(label) Hand"
    }
    return "Hand \(id + 1)"
  }
}

/// Hand landmarking output for a single image, video frame, or live camera frame.
public struct HandLandmarkerFrameResult: Equatable, Sendable {
  public let hands: [DetectedHand]
  public let inferenceTimeMs: Double
  public let timestampMs: Int
  public let imageSize: CGSize

  public init(
    hands: [DetectedHand],
    inferenceTimeMs: Double,
    timestampMs: Int = 0,
    imageSize: CGSize = .zero
  ) {
    self.hands = hands
    self.inferenceTimeMs = inferenceTimeMs
    self.timestampMs = timestampMs
    self.imageSize = imageSize
  }

  public var handCount: Int { hands.count }

  public var totalLandmarkCount: Int {
    hands.reduce(0) { $0 + $1.landmarks.count }
  }
}

/// Aggregated hand landmarking output across sampled frames of a video asset.
public struct HandLandmarkerVideoResult: Equatable, Sendable {
  public let frames: [HandLandmarkerFrameResult]
  public let averageInferenceTimeMs: Double
  public let durationMs: Double
  public let intervalMs: Double
  public let videoSize: CGSize

  public init(
    frames: [HandLandmarkerFrameResult],
    averageInferenceTimeMs: Double,
    durationMs: Double,
    intervalMs: Double,
    videoSize: CGSize
  ) {
    self.frames = frames
    self.averageInferenceTimeMs = averageInferenceTimeMs
    self.durationMs = durationMs
    self.intervalMs = intervalMs
    self.videoSize = videoSize
  }

  /// Returns the detected frame closest to `timeSeconds` for synchronized video overlay playback.
  public func frame(atSeconds timeSeconds: Double) -> HandLandmarkerFrameResult? {
    guard !frames.isEmpty else { return nil }
    let targetMs = max(0, Int((timeSeconds * 1_000.0).rounded()))
    guard intervalMs > 0 else { return frames.first }
    let idx = min(max(Int(Double(targetMs) / intervalMs), 0), frames.count - 1)
    return frames[idx]
  }
}

/// Errors surfaced by ``HandLandmarkerHelper``.
public enum HandLandmarkerError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case inferenceFailed(String)
  case invalidInput(String)
  case notInitialized
  case wrongRunningMode(expected: HandLandmarkerRunningMode, actual: HandLandmarkerRunningMode)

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
    case .invalidInput(let message):
      return message
    case .notInitialized:
      return "Hand Landmarker is not initialized."
    case .wrongRunningMode(let expected, let actual):
      return "Hand Landmarker is configured for \(actual.displayName) mode, not \(expected.displayName) mode."
    }
  }
}

/// Callback type for asynchronous `LIVE_STREAM` hand landmarking results.
public typealias HandLandmarkerLiveStreamHandler =
  @Sendable (Result<HandLandmarkerFrameResult, HandLandmarkerError>) -> Void

// MARK: - Private Live Stream Bridge & Thread-Safe Submission State

private final class LiveStreamResultBridge: @unchecked Sendable {
  private let lock = NSLock()
  private var pendingSubmissions: [Int: (start: ContinuousClock.Instant, imageSize: CGSize)] = [:]
  private var isInvalidated = false
  private let handler: HandLandmarkerLiveStreamHandler

  init(handler: @escaping HandLandmarkerLiveStreamHandler) {
    self.handler = handler
  }

  func invalidate() {
    lock.lock()
    isInvalidated = true
    pendingSubmissions.removeAll(keepingCapacity: false)
    lock.unlock()
  }

  func recordSubmission(timestampMs: Int, start: ContinuousClock.Instant, imageSize: CGSize) {
    lock.lock()
    if !isInvalidated {
      pendingSubmissions[timestampMs] = (start, imageSize)
      if pendingSubmissions.count > 64 {
        let cutoff = timestampMs - 10_000
        pendingSubmissions = pendingSubmissions.filter { $0.key >= cutoff }
      }
    }
    lock.unlock()
  }

  func removeSubmission(timestampMs: Int) {
    lock.lock()
    pendingSubmissions.removeValue(forKey: timestampMs)
    lock.unlock()
  }

  func didFinishDetection(
    _ outcome: Result<HandLandmarkerResult, Error>,
    timestampInMilliseconds: Int
  ) {
    let submission: (start: ContinuousClock.Instant, imageSize: CGSize)?
    let invalidated: Bool
    lock.lock()
    invalidated = isInvalidated
    submission = invalidated ? nil : pendingSubmissions.removeValue(forKey: timestampInMilliseconds)
    lock.unlock()

    guard !invalidated else { return }

    let result: HandLandmarkerResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      handler(.failure(.inferenceFailed(error.localizedDescription)))
      return
    }

    let elapsedMs = submission.map { HandLandmarkerHelper.elapsedMilliseconds(since: $0.start) } ?? 0.0
    let imageSize = submission?.imageSize ?? .zero
    let frameResult = HandLandmarkerHelper.convert(
      result: result,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampInMilliseconds,
      imageSize: imageSize
    )
    handler(.success(frameResult))
  }
}

private final class LiveStreamSubmissionBox: @unchecked Sendable {
  private let lock = NSLock()
  private var landmarker: HandLandmarker?
  private var bridge: LiveStreamResultBridge?
  private var generation: UInt64 = 0
  private var lastTimestampMs: Int = -1

  func install(landmarker: HandLandmarker?, bridge: LiveStreamResultBridge?) {
    lock.lock()
    self.generation &+= 1
    self.bridge?.invalidate()
    self.landmarker = landmarker
    self.bridge = bridge
    self.lastTimestampMs = -1
    lock.unlock()
  }

  func clear() {
    install(landmarker: nil, bridge: nil)
  }

  func submit(
    sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation,
    timestampMs: Int?
  ) throws {
    let imageSize: CGSize
    if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
      let rawWidth = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
      let rawHeight = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
      switch orientation {
      case .left, .leftMirrored, .right, .rightMirrored:
        imageSize = CGSize(width: rawHeight, height: rawWidth)
      default:
        imageSize = CGSize(width: rawWidth, height: rawHeight)
      }
    } else {
      imageSize = .zero
    }

    let mpImage: MPImage
    do {
      mpImage = try MPImage(
        sampleBuffer: sampleBuffer,
        orientation: HandLandmarkerHelper.mpImageOrientation(from: orientation)
      )
    } catch {
      throw HandLandmarkerError.invalidInput(error.localizedDescription)
    }

    try submitMPImage(mpImage, imageSize: imageSize, timestampMs: timestampMs)
  }

  func submit(image: CGImage, timestampMs: Int?) throws {
    let normalized = try HandLandmarkerHelper.normalizedRGBAImage(from: image)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: normalized)
    } catch {
      throw HandLandmarkerError.invalidInput(error.localizedDescription)
    }
    try submitMPImage(
      mpImage,
      imageSize: CGSize(width: normalized.width, height: normalized.height),
      timestampMs: timestampMs
    )
  }

  private func submitMPImage(_ mpImage: MPImage, imageSize: CGSize, timestampMs: Int?) throws {
    lock.lock()
    guard let landmarker else {
      lock.unlock()
      throw HandLandmarkerError.notInitialized
    }
    let candidateMs = timestampMs ?? Int(ProcessInfo.processInfo.systemUptime * 1_000.0)
    let resolvedMs = max(candidateMs, lastTimestampMs + 1)
    lastTimestampMs = resolvedMs
    let bridge = self.bridge
    let start = ContinuousClock.now
    bridge?.recordSubmission(timestampMs: resolvedMs, start: start, imageSize: imageSize)
    do {
      try landmarker.detectAsync(image: mpImage, timestampInMilliseconds: resolvedMs)
      lock.unlock()
    } catch {
      bridge?.removeSubmission(timestampMs: resolvedMs)
      lock.unlock()
      throw HandLandmarkerError.inferenceFailed(error.localizedDescription)
    }
  }
}

// MARK: - HandLandmarkerHelper Actor

/// Thread-safe Swift `actor` wrapping `MediaPipeTasksVision.HandLandmarker` off the main thread.
///
/// Supports `IMAGE`, `VIDEO`, and `LIVE_STREAM` running modes, resolves model files through
/// ``SampleModelLocator``, and surfaces explicit delegate errors without silent GPU-to-CPU
/// fallback.
public actor HandLandmarkerHelper {
  private let locator: SampleModelLocator
  private let liveStreamBox = LiveStreamSubmissionBox()
  private var handLandmarker: HandLandmarker?
  private var liveStreamBridge: LiveStreamResultBridge?
  private var currentConfiguration: HandLandmarkerConfiguration?
  private var lastVideoTimestampMs: Int = -1

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Active configuration currently loaded into the underlying MediaPipe task, if any.
  public var activeConfiguration: HandLandmarkerConfiguration? {
    currentConfiguration
  }

  /// Loads or reloads `HandLandmarker` with the provided configuration.
  ///
  /// Returns the elapsed model load duration in milliseconds.
  @discardableResult
  public func load(
    configuration: HandLandmarkerConfiguration,
    liveStreamHandler: HandLandmarkerLiveStreamHandler? = nil
  ) throws -> Double {
    close()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: configuration.model.resourceName,
        fileExtension: configuration.model.fileExtension
      )
    } catch {
      throw HandLandmarkerError.initializationFailed(error.localizedDescription)
    }

    var options = HandLandmarkerOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = configuration.delegate.mediaPipeDelegate
    options.runningMode = configuration.runningMode.mediaPipeRunningMode
    options.numHands = configuration.numHands
    options.minHandDetectionConfidence = configuration.minHandDetectionConfidence
    options.minHandPresenceConfidence = configuration.minHandPresenceConfidence
    options.minTrackingConfidence = configuration.minTrackingConfidence

    var bridge: LiveStreamResultBridge?
    if configuration.runningMode == .liveStream {
      let resolvedHandler = liveStreamHandler ?? { _ in }
      let createdBridge = LiveStreamResultBridge(handler: resolvedHandler)
      // The result handler holds the bridge weakly: the helper owns the bridge, and results stop
      // reaching the sample's handler once `close()` releases it.
      options.liveStreamResultHandler = { [weak createdBridge] outcome, timestampInMilliseconds in
        createdBridge?.didFinishDetection(outcome, timestampInMilliseconds: timestampInMilliseconds)
      }
      bridge = createdBridge
    }

    let start = ContinuousClock.now
    let createdLandmarker: HandLandmarker
    do {
      createdLandmarker = try HandLandmarker(options: options)
    } catch {
      if configuration.delegate == .gpu {
        throw HandLandmarkerError.gpuUnsupported(error.localizedDescription)
      }
      throw HandLandmarkerError.initializationFailed(error.localizedDescription)
    }

    self.handLandmarker = createdLandmarker
    self.liveStreamBridge = bridge
    self.currentConfiguration = configuration
    self.lastVideoTimestampMs = -1

    if configuration.runningMode == .liveStream {
      liveStreamBox.install(landmarker: createdLandmarker, bridge: bridge)
    }

    return Self.elapsedMilliseconds(since: start)
  }

  /// Convenience overload matching individual configuration fields.
  @discardableResult
  public func load(
    model: HandLandmarkerModelOption = .full,
    delegate: HandLandmarkerDelegateOption = .cpu,
    runningMode: HandLandmarkerRunningMode = .image,
    numHands: Int = HandLandmarkerConfiguration.defaultNumHands,
    minHandDetectionConfidence: Float = HandLandmarkerConfiguration.defaultMinHandDetectionConfidence,
    minHandPresenceConfidence: Float = HandLandmarkerConfiguration.defaultMinHandPresenceConfidence,
    minTrackingConfidence: Float = HandLandmarkerConfiguration.defaultMinTrackingConfidence,
    liveStreamHandler: HandLandmarkerLiveStreamHandler? = nil
  ) throws -> Double {
    try load(
      configuration: HandLandmarkerConfiguration(
        model: model,
        delegate: delegate,
        runningMode: runningMode,
        numHands: numHands,
        minHandDetectionConfidence: minHandDetectionConfidence,
        minHandPresenceConfidence: minHandPresenceConfidence,
        minTrackingConfidence: minTrackingConfidence
      ),
      liveStreamHandler: liveStreamHandler
    )
  }

  /// Releases the underlying MediaPipe task instance and clears live stream state.
  public func close() {
    liveStreamBox.clear()
    handLandmarker = nil
    liveStreamBridge = nil
    currentConfiguration = nil
    lastVideoTimestampMs = -1
  }

  // MARK: - IMAGE Mode

  /// Runs synchronous hand landmarking on a single `CGImage` (`.image` running mode).
  public func detect(image: CGImage) throws -> HandLandmarkerFrameResult {
    let landmarker = try requireLandmarker(for: .image)
    let normalized = try Self.normalizedRGBAImage(from: image)

    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: normalized)
    } catch {
      throw HandLandmarkerError.invalidInput(error.localizedDescription)
    }

    let start = ContinuousClock.now
    let result: HandLandmarkerResult
    do {
      result = try landmarker.detect(image: mpImage)
    } catch {
      throw HandLandmarkerError.inferenceFailed(error.localizedDescription)
    }

    return Self.convert(
      result: result,
      inferenceTimeMs: Self.elapsedMilliseconds(since: start),
      timestampMs: 0,
      imageSize: CGSize(width: normalized.width, height: normalized.height)
    )
  }

  /// Decodes raw image bytes and runs hand landmarking in `.image` mode.
  public func detect(imageData: Data) throws -> HandLandmarkerFrameResult {
    guard let image = SampleImageIO.decodeUprightCGImage(from: imageData) else {
      throw HandLandmarkerError.invalidInput("Unable to decode image data.")
    }
    return try detect(image: image)
  }

  /// Loads an image from a local file URL and runs hand landmarking in `.image` mode.
  public func detect(imageURL: URL) throws -> HandLandmarkerFrameResult {
    let data: Data
    do {
      data = try Data(contentsOf: imageURL)
    } catch {
      throw HandLandmarkerError.invalidInput("Unable to read image at \(imageURL.lastPathComponent).")
    }
    return try detect(imageData: data)
  }

  // MARK: - VIDEO Mode

  /// Runs hand landmarking on a single video frame with a monotonically increasing timestamp.
  public func detectVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) throws -> HandLandmarkerFrameResult {
    let landmarker = try requireLandmarker(for: .video)
    let normalized = try Self.normalizedRGBAImage(from: image)

    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: normalized)
    } catch {
      throw HandLandmarkerError.invalidInput(error.localizedDescription)
    }

    let resolvedTimestampMs = max(timestampMs, lastVideoTimestampMs + 1)
    lastVideoTimestampMs = resolvedTimestampMs

    let start = ContinuousClock.now
    let result: HandLandmarkerResult
    do {
      result = try landmarker.detect(
        videoFrame: mpImage,
        timestampInMilliseconds: resolvedTimestampMs
      )
    } catch {
      throw HandLandmarkerError.inferenceFailed(error.localizedDescription)
    }

    return Self.convert(
      result: result,
      inferenceTimeMs: Self.elapsedMilliseconds(since: start),
      timestampMs: resolvedTimestampMs,
      imageSize: CGSize(width: normalized.width, height: normalized.height)
    )
  }

  /// Samples frames from an on-disk video file at `intervalMs` steps and detects hand landmarks.
  public func detectVideo(
    assetURL: URL,
    intervalMs: Double = 150.0,
    maxFrames: Int = 200,
    progressHandler: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> HandLandmarkerVideoResult {
    _ = try requireLandmarker(for: .video)
    let asset = AVURLAsset(url: assetURL)
    let duration = try await asset.load(.duration)
    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      throw HandLandmarkerError.invalidInput("Selected video has an invalid duration.")
    }

    let durationMs = durationSeconds * 1_000.0
    let clampedIntervalMs = max(intervalMs, 50.0)
    let rawCount = max(1, Int(ceil(durationMs / clampedIntervalMs)))
    let effectiveIntervalMs =
      rawCount > maxFrames ? (durationMs / Double(maxFrames)) : clampedIntervalMs
    let frameCount = min(rawCount, maxFrames)

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)

    var frames: [HandLandmarkerFrameResult] = []
    frames.reserveCapacity(frameCount)
    var videoSize = CGSize.zero
    var totalInferenceMs = 0.0

    for index in 0..<frameCount {
      try Task.checkCancellation()
      let timestampMs = Int((Double(index) * effectiveIntervalMs).rounded())
      let cmTime = CMTime(value: Int64(timestampMs), timescale: 1_000)

      let cgImage: CGImage
      do {
        cgImage = try await generator.image(at: cmTime).image
      } catch {
        continue
      }

      videoSize = CGSize(width: cgImage.width, height: cgImage.height)

      let frameResult = try detectVideoFrame(image: cgImage, timestampMs: timestampMs)
      frames.append(frameResult)
      totalInferenceMs += frameResult.inferenceTimeMs
      progressHandler?(index + 1, frameCount)
    }

    guard !frames.isEmpty else {
      throw HandLandmarkerError.invalidInput("Could not decode any video frames from the selected clip.")
    }

    return HandLandmarkerVideoResult(
      frames: frames,
      averageInferenceTimeMs: totalInferenceMs / Double(frames.count),
      durationMs: durationMs,
      intervalMs: effectiveIntervalMs,
      videoSize: videoSize
    )
  }

  // MARK: - LIVE_STREAM Mode

  /// Submits a still `CGImage` frame asynchronously in `.liveStream` mode.
  public func detectLiveStream(image: CGImage, timestampMs: Int? = nil) throws {
    _ = try requireLandmarker(for: .liveStream)
    try liveStreamBox.submit(image: image, timestampMs: timestampMs)
  }

  /// Submits a live camera `CMSampleBuffer` synchronously from the capture queue without retaining
  /// the sample buffer across actor hops.
  public nonisolated func detectLiveStreamSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up,
    timestampMs: Int? = nil
  ) throws {
    try liveStreamBox.submit(
      sampleBuffer: sampleBuffer,
      orientation: orientation,
      timestampMs: timestampMs
    )
  }

  // MARK: - Helpers

  private func requireLandmarker(
    for expectedMode: HandLandmarkerRunningMode
  ) throws -> HandLandmarker {
    guard let handLandmarker, let currentConfiguration else {
      throw HandLandmarkerError.notInitialized
    }
    guard currentConfiguration.runningMode == expectedMode else {
      throw HandLandmarkerError.wrongRunningMode(
        expected: expectedMode,
        actual: currentConfiguration.runningMode
      )
    }
    return handLandmarker
  }

  /// Normalizes any `CGImage` into an 8-bit sRGB RGBA image so MediaPipe inference and SwiftUI
  /// overlays share exact pixel coordinates.
  public static func normalizedRGBAImage(from image: CGImage) throws -> CGImage {
    guard image.width > 0, image.height > 0 else {
      throw HandLandmarkerError.invalidInput("Input image has zero dimensions.")
    }
    if image.bitsPerComponent == 8,
      image.bitsPerPixel == 32,
      image.colorSpace?.model == .rgb,
      isSupportedAlpha(image.alphaInfo)
    {
      return image
    }

    let pixelWidth = image.width
    let pixelHeight = image.height
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: pixelWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: pixelWidth * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      throw HandLandmarkerError.invalidInput("Unable to render upright RGBA bitmap from image.")
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

    guard let rendered = context.makeImage() else {
      throw HandLandmarkerError.invalidInput("Unable to render upright RGBA bitmap from image.")
    }
    return rendered
  }

  fileprivate nonisolated static func mpImageOrientation(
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

  private static func isSupportedAlpha(_ alphaInfo: CGImageAlphaInfo) -> Bool {
    switch alphaInfo {
    case .premultipliedFirst, .premultipliedLast, .first, .last, .noneSkipFirst, .noneSkipLast:
      return true
    default:
      return false
    }
  }

  fileprivate static func convert(
    result: HandLandmarkerResult,
    inferenceTimeMs: Double,
    timestampMs: Int,
    imageSize: CGSize
  ) -> HandLandmarkerFrameResult {
    let handCount = result.landmarks.count
    var hands: [DetectedHand] = []
    hands.reserveCapacity(handCount)

    for handIndex in 0..<handCount {
      let normalizedPoints: [HandLandmarkPoint] = result.landmarks[handIndex].enumerated().map {
        idx,
        lm in
        HandLandmarkPoint(
          index: idx,
          x: lm.x,
          y: lm.y,
          z: lm.z,
          visibility: lm.visibility,
          presence: lm.presence
        )
      }

      let worldPoints: [HandLandmarkPoint]
      if handIndex < result.worldLandmarks.count {
        worldPoints = result.worldLandmarks[handIndex].enumerated().map { idx, lm in
          HandLandmarkPoint(
            index: idx,
            x: lm.x,
            y: lm.y,
            z: lm.z,
            visibility: lm.visibility,
            presence: lm.presence
          )
        }
      } else {
        worldPoints = []
      }

      let handedness: HandednessCategory?
      if handIndex < result.handedness.count, let top = result.handedness[handIndex].first {
        let name = top.categoryName ?? ""
        let label = (top.displayName?.isEmpty == false ? top.displayName : top.categoryName) ?? "Hand"
        handedness = HandednessCategory(
          label: label,
          categoryName: name,
          score: top.score,
          index: top.index
        )
      } else {
        handedness = nil
      }

      hands.append(
        DetectedHand(
          id: handIndex,
          landmarks: normalizedPoints,
          worldLandmarks: worldPoints,
          handedness: handedness
        )
      )
    }

    return HandLandmarkerFrameResult(
      hands: hands,
      inferenceTimeMs: inferenceTimeMs,
      timestampMs: timestampMs,
      imageSize: imageSize
    )
  }

  fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
