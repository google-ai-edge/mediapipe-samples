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
import CoreGraphics
import Foundation
import ImageIO
import MediaPipeSampleUI
private import MediaPipeTasksVision
import os
#if canImport(UIKit)
import UIKit
#endif

/// Supported MediaPipe Gesture Recognizer model assets.
public enum GestureRecognizerModelOption: String, CaseIterable, Identifiable, Sendable {
  case gestureRecognizer = "gesture_recognizer"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .gestureRecognizer: return "Gesture Recognizer"
    }
  }

  public var fullName: String {
    switch self {
    case .gestureRecognizer: return "MediaPipe Gesture Recognizer"
    }
  }

  public var resourceName: String {
    switch self {
    case .gestureRecognizer: return "gesture_recognizer"
    }
  }

  public var fileExtension: String {
    switch self {
    case .gestureRecognizer: return "task"
    }
  }

  public var assetFilename: String {
    "\(resourceName).\(fileExtension)"
  }
}

/// Hardware execution delegate supported programmatically by `GestureRecognizer`.
public enum GestureRecognizerDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

private extension GestureRecognizerDelegateOption {
  var mediaPipeDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Execution mode for the MediaPipe Gesture Recognizer task.
public enum GestureRecognizerRunningMode: String, CaseIterable, Identifiable, Equatable, Sendable {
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

private extension GestureRecognizerRunningMode {
  var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// Configuration passed to ``GestureRecognizerHelper/load(configuration:)``.
public struct GestureRecognizerConfiguration: Equatable, Sendable {
  public static let numHandsRange: ClosedRange<Int> = 1...4
  public static let confidenceRange: ClosedRange<Float> = 0.1...0.9

  public var model: GestureRecognizerModelOption
  public var delegate: GestureRecognizerDelegateOption
  public var runningMode: GestureRecognizerRunningMode
  public var numHands: Int
  public var minHandDetectionConfidence: Float
  public var minHandPresenceConfidence: Float
  public var minTrackingConfidence: Float

  public init(
    model: GestureRecognizerModelOption = .gestureRecognizer,
    delegate: GestureRecognizerDelegateOption = .cpu,
    runningMode: GestureRecognizerRunningMode = .image,
    numHands: Int = 2,
    minHandDetectionConfidence: Float = 0.5,
    minHandPresenceConfidence: Float = 0.5,
    minTrackingConfidence: Float = 0.5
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

/// A 3D hand landmark coordinate.
///
/// For image-space landmarks, `x` and `y` are normalized to `[0, 1]` relative to image dimensions.
/// For world landmarks, coordinates are in meters relative to the hand's geometric center.
public struct HandLandmarkPoint: Equatable, Sendable {
  public let x: Float
  public let y: Float
  public let z: Float

  public init(x: Float, y: Float, z: Float) {
    self.x = x
    self.y = y
    self.z = z
  }
}

/// Anatomical finger grouping for hand skeleton visualization.
public enum HandFingerGroup: String, CaseIterable, Equatable, Hashable, Sendable {
  case palm
  case thumb
  case index
  case middle
  case ring
  case pinky
}

/// A skeletal edge connecting two of the 21 MediaPipe hand landmarks.
public struct HandLandmarkConnection: Hashable, Sendable {
  public let start: Int
  public let end: Int
  public let group: HandFingerGroup

  public init(start: Int, end: Int, group: HandFingerGroup) {
    self.start = start
    self.end = end
    self.group = group
  }

  /// Standard 21 MediaPipe hand landmark connections matching `HandLandmarker.handConnections`.
  public static let all: [HandLandmarkConnection] = [
    // Palm
    HandLandmarkConnection(start: 0, end: 1, group: .palm),
    HandLandmarkConnection(start: 0, end: 5, group: .palm),
    HandLandmarkConnection(start: 5, end: 9, group: .palm),
    HandLandmarkConnection(start: 9, end: 13, group: .palm),
    HandLandmarkConnection(start: 13, end: 17, group: .palm),
    HandLandmarkConnection(start: 0, end: 17, group: .palm),
    // Thumb
    HandLandmarkConnection(start: 1, end: 2, group: .thumb),
    HandLandmarkConnection(start: 2, end: 3, group: .thumb),
    HandLandmarkConnection(start: 3, end: 4, group: .thumb),
    // Index finger
    HandLandmarkConnection(start: 5, end: 6, group: .index),
    HandLandmarkConnection(start: 6, end: 7, group: .index),
    HandLandmarkConnection(start: 7, end: 8, group: .index),
    // Middle finger
    HandLandmarkConnection(start: 9, end: 10, group: .middle),
    HandLandmarkConnection(start: 10, end: 11, group: .middle),
    HandLandmarkConnection(start: 11, end: 12, group: .middle),
    // Ring finger
    HandLandmarkConnection(start: 13, end: 14, group: .ring),
    HandLandmarkConnection(start: 14, end: 15, group: .ring),
    HandLandmarkConnection(start: 15, end: 16, group: .ring),
    // Pinky finger
    HandLandmarkConnection(start: 17, end: 18, group: .pinky),
    HandLandmarkConnection(start: 18, end: 19, group: .pinky),
    HandLandmarkConnection(start: 19, end: 20, group: .pinky),
  ]

  /// Landmark indices representing the five fingertips (thumb, index, middle, ring, pinky).
  public static let fingertipIndices: Set<Int> = [4, 8, 12, 16, 20]
}

/// Classification category returned for a recognized gesture or handedness prediction.
public struct GestureCategory: Equatable, Sendable {
  public let categoryName: String
  public let displayName: String
  public let score: Float
  public let index: Int

  public init(categoryName: String, displayName: String = "", score: Float, index: Int = -1) {
    self.categoryName = categoryName
    self.displayName = displayName
    self.score = score
    self.index = index
  }
}

/// Canned gestures supported by `gesture_recognizer.task` with display metadata.
public enum RecognizedGestureKind: String, CaseIterable, Equatable, Sendable {
  case thumbUp = "Thumb_Up"
  case thumbDown = "Thumb_Down"
  case victory = "Victory"
  case pointingUp = "Pointing_Up"
  case openPalm = "Open_Palm"
  case closedFist = "Closed_Fist"
  case iLoveYou = "ILoveYou"
  case none = "None"

  public var displayName: String {
    switch self {
    case .thumbUp: return "Thumb Up"
    case .thumbDown: return "Thumb Down"
    case .victory: return "Victory"
    case .pointingUp: return "Pointing Up"
    case .openPalm: return "Open Palm"
    case .closedFist: return "Closed Fist"
    case .iLoveYou: return "I Love You"
    case .none: return "No Gesture"
    }
  }

  public var emoji: String {
    switch self {
    case .thumbUp: return "👍"
    case .thumbDown: return "👎"
    case .victory: return "✌️"
    case .pointingUp: return "☝️"
    case .openPalm: return "✋"
    case .closedFist: return "✊"
    case .iLoveYou: return "🤟"
    case .none: return "🖐️"
    }
  }

  public var symbolName: String {
    switch self {
    case .thumbUp: return "hand.thumbsup.fill"
    case .thumbDown: return "hand.thumbsdown.fill"
    case .victory: return "hand.raised.fingers.spread.fill"
    case .pointingUp: return "hand.point.up.left.fill"
    case .openPalm: return "hand.raised.fill"
    case .closedFist: return "hand.raised.slash.fill"
    case .iLoveYou: return "heart.fill"
    case .none: return "hand.raised"
    }
  }

  public static func from(categoryName: String) -> RecognizedGestureKind {
    RecognizedGestureKind(rawValue: categoryName) ?? .none
  }

  /// Formats any gesture category name (canned or custom) into a clean human-readable title.
  public static func formattedLabel(for categoryName: String) -> String {
    if let known = RecognizedGestureKind(rawValue: categoryName) {
      return known.displayName
    }
    let cleaned = categoryName.replacingOccurrences(of: "_", with: " ").trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    return cleaned.isEmpty ? "No Gesture" : cleaned
  }
}

/// Complete recognition output for one detected hand.
public struct RecognizedHand: Identifiable, Equatable, Sendable {
  public let id: Int
  public let gestures: [GestureCategory]
  public let handedness: [GestureCategory]
  public let landmarks: [HandLandmarkPoint]
  public let worldLandmarks: [HandLandmarkPoint]

  public init(
    id: Int,
    gestures: [GestureCategory],
    handedness: [GestureCategory],
    landmarks: [HandLandmarkPoint],
    worldLandmarks: [HandLandmarkPoint]
  ) {
    self.id = id
    self.gestures = gestures
    self.handedness = handedness
    self.landmarks = landmarks
    self.worldLandmarks = worldLandmarks
  }

  public var topGesture: GestureCategory? {
    gestures.first
  }

  public var topHandedness: GestureCategory? {
    handedness.first
  }

  public var gestureName: String {
    topGesture?.categoryName ?? RecognizedGestureKind.none.rawValue
  }

  public var gestureKind: RecognizedGestureKind {
    RecognizedGestureKind.from(categoryName: gestureName)
  }

  public var gestureDisplayName: String {
    if let display = topGesture?.displayName, !display.isEmpty {
      return display
    }
    return RecognizedGestureKind.formattedLabel(for: gestureName)
  }

  public var gestureEmoji: String {
    gestureKind.emoji
  }

  public var gestureScore: Float {
    topGesture?.score ?? 0
  }

  public var isNamedGesture: Bool {
    !gestureName.isEmpty && gestureName != RecognizedGestureKind.none.rawValue
  }

  public var handednessLabel: String? {
    guard let top = topHandedness else { return nil }
    let name = top.displayName.isEmpty ? top.categoryName : top.displayName
    return name.isEmpty ? nil : name
  }

  public var handednessScore: Float? {
    topHandedness?.score
  }
}

/// Structured output from a single gesture recognition pass.
public struct GestureRecognitionResult: Equatable, Sendable {
  public let hands: [RecognizedHand]
  public let inferenceTimeMs: Double
  public let timestampMs: Int
  public let imageSize: CGSize
  public let runningMode: GestureRecognizerRunningMode

  public init(
    hands: [RecognizedHand],
    inferenceTimeMs: Double,
    timestampMs: Int = 0,
    imageSize: CGSize = .zero,
    runningMode: GestureRecognizerRunningMode = .image
  ) {
    self.hands = hands
    self.inferenceTimeMs = inferenceTimeMs
    self.timestampMs = timestampMs
    self.imageSize = imageSize
    self.runningMode = runningMode
  }

  public var primaryHand: RecognizedHand? {
    hands.first(where: \.isNamedGesture) ?? hands.first
  }

  public var totalLandmarkCount: Int {
    hands.reduce(0) { $0 + $1.landmarks.count }
  }
}

/// Recognition result paired with its sampled video timestamp in milliseconds.
public struct GestureVideoFrameResult: Equatable, Sendable {
  public let timestampMs: Int
  public let result: GestureRecognitionResult

  public init(timestampMs: Int, result: GestureRecognitionResult) {
    self.timestampMs = timestampMs
    self.result = result
  }
}

/// Aggregated results produced by scanning a video in `.video` running mode.
public struct GestureVideoRecognitionSummary: Equatable, Sendable {
  public let frames: [GestureVideoFrameResult]
  public let videoSize: CGSize
  public let durationMs: Double
  public let averageInferenceTimeMs: Double
  public let totalInferenceTimeMs: Double

  public init(
    frames: [GestureVideoFrameResult],
    videoSize: CGSize,
    durationMs: Double,
    averageInferenceTimeMs: Double,
    totalInferenceTimeMs: Double
  ) {
    self.frames = frames
    self.videoSize = videoSize
    self.durationMs = durationMs
    self.averageInferenceTimeMs = averageInferenceTimeMs
    self.totalInferenceTimeMs = totalInferenceTimeMs
  }

  /// Returns the closest frame recognition result at or immediately before `timestampMs`.
  public func result(at timestampMs: Int) -> GestureRecognitionResult? {
    guard !frames.isEmpty else { return nil }
    var best = frames[0]
    for frame in frames {
      if frame.timestampMs <= timestampMs {
        best = frame
      } else {
        break
      }
    }
    return best.result
  }
}

/// Sendable transfer wrapper for an immutable `CMSampleBuffer` delivered by AVFoundation.
public struct SendableSampleBuffer: @unchecked Sendable {
  public let buffer: CMSampleBuffer

  public init(_ buffer: CMSampleBuffer) {
    self.buffer = buffer
  }
}

/// Errors surfaced by ``GestureRecognizerHelper``.
public enum GestureRecognizerError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case inferenceFailed(String)
  case invalidImage(String)
  case invalidVideo(String)
  case wrongRunningMode(
    expected: GestureRecognizerRunningMode,
    actual: GestureRecognizerRunningMode
  )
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
    case .invalidVideo(let message):
      return message
    case .wrongRunningMode(let expected, let actual):
      return "Gesture Recognizer is configured for \(actual.displayName) mode, expected \(expected.displayName)."
    case .notInitialized:
      return "Gesture Recognizer is not initialized."
    }
  }
}

/// Private bridge that forwards MediaPipe `LIVE_STREAM` results, delivered through
/// `GestureRecognizerOptions.liveStreamResultHandler`, into a Swift `AsyncStream` without leaking
/// `MediaPipeTasksVision` symbols outside this file.
private final class LiveStreamResultBridge: Sendable {
  private struct PendingFrame {
    let startInstant: ContinuousClock.Instant
    let imageSize: CGSize
  }

  private struct State {
    var continuation: AsyncStream<Result<GestureRecognitionResult, GestureRecognizerError>>.Continuation?
    var pendingFrames: [Int: PendingFrame] = [:]
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  func makeStream() -> AsyncStream<Result<GestureRecognitionResult, GestureRecognizerError>> {
    AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
      self.state.withLock { state in
        state.continuation?.finish()
        state.continuation = continuation
      }
      continuation.onTermination = { [weak self] _ in
        self?.state.withLock { state in
          state.continuation = nil
          state.pendingFrames.removeAll()
        }
      }
    }
  }

  func recordSubmission(timestampMs: Int, startInstant: ContinuousClock.Instant, imageSize: CGSize) {
    state.withLock { state in
      if state.pendingFrames.count > 32 {
        let staleKeys = state.pendingFrames.keys.sorted().prefix(state.pendingFrames.count - 16)
        for key in staleKeys {
          state.pendingFrames.removeValue(forKey: key)
        }
      }
      state.pendingFrames[timestampMs] = PendingFrame(
        startInstant: startInstant,
        imageSize: imageSize
      )
    }
  }

  func removeSubmission(timestampMs: Int) {
    state.withLock { state in
      state.pendingFrames.removeValue(forKey: timestampMs)
    }
  }

  func finish() {
    let continuation = state.withLock { state -> AsyncStream<Result<GestureRecognitionResult, GestureRecognizerError>>.Continuation? in
      let current = state.continuation
      state.continuation = nil
      state.pendingFrames.removeAll()
      return current
    }
    continuation?.finish()
  }

  func didFinishGestureRecognition(
    _ outcome: Result<GestureRecognizerResult, any Error>,
    timestampInMilliseconds: Int
  ) {
    let (continuation, pending) = state.withLock { state in
      (state.continuation, state.pendingFrames.removeValue(forKey: timestampInMilliseconds))
    }
    guard let continuation else { return }

    let result: GestureRecognizerResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      continuation.yield(.failure(.inferenceFailed(error.localizedDescription)))
      return
    }

    let elapsedMs = pending.map { GestureRecognizerHelper.elapsedMilliseconds(since: $0.startInstant) } ?? 0
    let imageSize = pending?.imageSize ?? .zero
    let converted = GestureRecognizerHelper.convertResult(
      result,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampInMilliseconds,
      imageSize: imageSize,
      runningMode: .liveStream
    )
    continuation.yield(.success(converted))
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksVision.GestureRecognizer`.
///
/// Runs model loading and `IMAGE`, `VIDEO`, and `LIVE_STREAM` gesture recognition off the main
/// actor, locates models via ``SampleModelLocator``, and surfaces exact delegate errors without
/// silent GPU-to-CPU fallback.
public actor GestureRecognizerHelper {
  private let locator: SampleModelLocator
  private var recognizer: GestureRecognizer?
  private var activeConfiguration: GestureRecognizerConfiguration?
  private var liveStreamBridge: LiveStreamResultBridge?

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Current configuration of the loaded recognizer, if initialized.
  public var configuration: GestureRecognizerConfiguration? {
    activeConfiguration
  }

  /// Loads or reloads `GestureRecognizer` with the requested configuration.
  ///
  /// Returns the elapsed model initialization time in milliseconds.
  @discardableResult
  public func load(
    configuration: GestureRecognizerConfiguration = GestureRecognizerConfiguration()
  ) throws -> Double {
    recognizer = nil
    activeConfiguration = nil
    liveStreamBridge?.finish()
    liveStreamBridge = nil

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: configuration.model.resourceName,
        fileExtension: configuration.model.fileExtension
      )
    } catch {
      throw GestureRecognizerError.initializationFailed(error.localizedDescription)
    }

    var options = GestureRecognizerOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = configuration.delegate.mediaPipeDelegate
    options.runningMode = configuration.runningMode.mediaPipeRunningMode
    options.numHands = configuration.numHands
    options.minHandDetectionConfidence = configuration.minHandDetectionConfidence
    options.minHandPresenceConfidence = configuration.minHandPresenceConfidence
    options.minTrackingConfidence = configuration.minTrackingConfidence

    var newBridge: LiveStreamResultBridge?
    if configuration.runningMode == .liveStream {
      let bridge = LiveStreamResultBridge()
      // The helper owns the bridge: once it is released, results still in flight are dropped.
      options.liveStreamResultHandler = { [weak bridge] outcome, timestampInMilliseconds in
        bridge?.didFinishGestureRecognition(
          outcome,
          timestampInMilliseconds: timestampInMilliseconds
        )
      }
      newBridge = bridge
    }

    let start = ContinuousClock.now
    do {
      recognizer = try GestureRecognizer(options: options)
    } catch {
      if configuration.delegate == .gpu {
        throw GestureRecognizerError.gpuUnsupported(error.localizedDescription)
      }
      throw GestureRecognizerError.initializationFailed(error.localizedDescription)
    }

    liveStreamBridge = newBridge
    activeConfiguration = configuration
    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases the underlying MediaPipe task instance and closes any live stream.
  public func close() {
    recognizer = nil
    activeConfiguration = nil
    liveStreamBridge?.finish()
    liveStreamBridge = nil
  }

  /// Performs synchronous single-image gesture recognition (`IMAGE` running mode).
  public func recognize(image: CGImage) throws -> GestureRecognitionResult {
    let (recognizer, _) = try requireRecognizer(for: .image)
    let normalized = try Self.normalizeImage(image)
    let imageSize = CGSize(width: normalized.width, height: normalized.height)

    let start = ContinuousClock.now
    let rawResult: GestureRecognizerResult
    do {
      let mpImage = try MPImage(cgImage: normalized)
      rawResult = try recognizer.recognize(image: mpImage)
    } catch {
      throw GestureRecognizerError.inferenceFailed(error.localizedDescription)
    }

    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.convertResult(
      rawResult,
      inferenceTimeMs: elapsedMs,
      timestampMs: 0,
      imageSize: imageSize,
      runningMode: .image
    )
  }

  /// Decodes encoded image bytes (JPEG/PNG/HEIC) and runs `IMAGE` mode gesture recognition.
  public func recognize(imageData: Data) throws -> GestureRecognitionResult {
    guard !imageData.isEmpty else {
      throw GestureRecognizerError.invalidImage("Image data is empty.")
    }
    guard let image = SampleImageIO.decodeUprightCGImage(from: imageData) else {
      throw GestureRecognizerError.invalidImage("Unable to decode image data.")
    }
    return try recognize(image: image)
  }

  /// Loads an image file at `imageURL` and runs `IMAGE` mode gesture recognition.
  public func recognize(imageURL: URL) throws -> GestureRecognitionResult {
    let data: Data
    do {
      data = try Data(contentsOf: imageURL)
    } catch {
      throw GestureRecognizerError.invalidImage(
        "Unable to read image '\(imageURL.lastPathComponent)': \(error.localizedDescription)"
      )
    }
    return try recognize(imageData: data)
  }

  /// Performs gesture recognition on a single video frame (`VIDEO` running mode).
  ///
  /// `timestampMs` must increase monotonically across calls on the same recognizer instance.
  public func recognizeVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) throws -> GestureRecognitionResult {
    let (recognizer, _) = try requireRecognizer(for: .video)
    let normalized = try Self.normalizeImage(image)
    let imageSize = CGSize(width: normalized.width, height: normalized.height)

    let start = ContinuousClock.now
    let rawResult: GestureRecognizerResult
    do {
      let mpImage = try MPImage(cgImage: normalized)
      rawResult = try recognizer.recognize(
        videoFrame: mpImage,
        timestampInMilliseconds: timestampMs
      )
    } catch {
      throw GestureRecognizerError.inferenceFailed(error.localizedDescription)
    }

    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.convertResult(
      rawResult,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampMs,
      imageSize: imageSize,
      runningMode: .video
    )
  }

  /// Decodes frames at `frameIntervalMs` from a local video file and runs `VIDEO` mode recognition.
  public func recognizeVideo(
    at url: URL,
    frameIntervalMs: Int = 250,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> GestureVideoRecognitionSummary {
    let _ = try requireRecognizer(for: .video)
    let intervalMs = max(frameIntervalMs, 33)

    let asset = AVURLAsset(url: url)
    let duration: CMTime
    do {
      duration = try await asset.load(.duration)
    } catch {
      throw GestureRecognizerError.invalidVideo(
        "Unable to read video duration: \(error.localizedDescription)"
      )
    }

    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite && durationSeconds > 0 else {
      throw GestureRecognizerError.invalidVideo("Video has zero or invalid duration.")
    }

    let durationMs = durationSeconds * 1_000.0
    let frameCount = max(1, Int(floor(durationMs / Double(intervalMs))))

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    let tolerance = CMTime(value: Int64(max(intervalMs / 4, 15)), timescale: 1_000)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance

    var frames: [GestureVideoFrameResult] = []
    frames.reserveCapacity(frameCount)
    var videoSize = CGSize.zero
    var totalInferenceMs = 0.0

    onProgress?(0, frameCount)

    for index in 0..<frameCount {
      try Task.checkCancellation()
      let timestampMs = index * intervalMs
      let requestedTime = CMTime(value: Int64(timestampMs), timescale: 1_000)
      let cgImage: CGImage
      do {
        cgImage = try await generator.image(at: requestedTime).image
      } catch {
        if index == 0 {
          throw GestureRecognizerError.invalidVideo(
            "Unable to decode video frame: \(error.localizedDescription)"
          )
        }
        break
      }

      videoSize = CGSize(width: cgImage.width, height: cgImage.height)
      let result = try recognizeVideoFrame(image: cgImage, timestampMs: timestampMs)
      totalInferenceMs += result.inferenceTimeMs
      frames.append(GestureVideoFrameResult(timestampMs: timestampMs, result: result))
      onProgress?(index + 1, frameCount)
    }

    let averageMs = frames.isEmpty ? 0.0 : totalInferenceMs / Double(frames.count)
    return GestureVideoRecognitionSummary(
      frames: frames,
      videoSize: videoSize,
      durationMs: durationMs,
      averageInferenceTimeMs: averageMs,
      totalInferenceTimeMs: totalInferenceMs
    )
  }

  /// Returns an `AsyncStream` delivering asynchronous results in `LIVE_STREAM` running mode.
  public func liveStreamResults() throws
    -> AsyncStream<Result<GestureRecognitionResult, GestureRecognizerError>>
  {
    let _ = try requireRecognizer(for: .liveStream)
    guard let bridge = liveStreamBridge else {
      throw GestureRecognizerError.notInitialized
    }
    return bridge.makeStream()
  }

  /// Submits a live camera `CMSampleBuffer` for asynchronous recognition (`LIVE_STREAM` mode).
  public func recognizeAsync(
    sampleBuffer: SendableSampleBuffer,
    orientation: CGImagePropertyOrientation = .up,
    timestampMs: Int
  ) throws {
    let (recognizer, _) = try requireRecognizer(for: .liveStream)
    guard let bridge = liveStreamBridge else {
      throw GestureRecognizerError.notInitialized
    }

    let pixelSize: CGSize
    if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer.buffer) {
      let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
      let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
      switch orientation {
      case .left, .leftMirrored, .right, .rightMirrored:
        pixelSize = CGSize(width: height, height: width)
      default:
        pixelSize = CGSize(width: width, height: height)
      }
    } else {
      pixelSize = .zero
    }

    bridge.recordSubmission(
      timestampMs: timestampMs,
      startInstant: ContinuousClock.now,
      imageSize: pixelSize
    )

    do {
      let mpImage = try MPImage(
        sampleBuffer: sampleBuffer.buffer,
        orientation: Self.mpImageOrientation(from: orientation)
      )
      try recognizer.recognizeAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      bridge.removeSubmission(timestampMs: timestampMs)
      throw GestureRecognizerError.inferenceFailed(error.localizedDescription)
    }
  }

  /// Submits a `CGImage` for asynchronous recognition (`LIVE_STREAM` mode), useful for tests.
  public func recognizeAsync(image: CGImage, timestampMs: Int) throws {
    let (recognizer, _) = try requireRecognizer(for: .liveStream)
    guard let bridge = liveStreamBridge else {
      throw GestureRecognizerError.notInitialized
    }

    let normalized = try Self.normalizeImage(image)
    let imageSize = CGSize(width: normalized.width, height: normalized.height)

    bridge.recordSubmission(
      timestampMs: timestampMs,
      startInstant: ContinuousClock.now,
      imageSize: imageSize
    )

    do {
      let mpImage = try MPImage(cgImage: normalized)
      try recognizer.recognizeAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      bridge.removeSubmission(timestampMs: timestampMs)
      throw GestureRecognizerError.inferenceFailed(error.localizedDescription)
    }
  }

  // MARK: - Private Helpers

  private func requireRecognizer(
    for expectedMode: GestureRecognizerRunningMode
  ) throws -> (GestureRecognizer, GestureRecognizerConfiguration) {
    guard let recognizer, let activeConfiguration else {
      throw GestureRecognizerError.notInitialized
    }
    guard activeConfiguration.runningMode == expectedMode else {
      throw GestureRecognizerError.wrongRunningMode(
        expected: expectedMode,
        actual: activeConfiguration.runningMode
      )
    }
    return (recognizer, activeConfiguration)
  }

  /// Normalizes any `CGImage` into an 8-bit sRGB RGBA image so `MPImage(cgImage:)`
  /// accepts all Photo Library formats and normalized landmarks align 1:1 with the displayed image.
  public nonisolated static func normalizeImage(_ image: CGImage) throws -> CGImage {
    let pixelWidth = image.width
    let pixelHeight = image.height
    guard pixelWidth > 0, pixelHeight > 0 else {
      throw GestureRecognizerError.invalidImage("Image has zero dimensions.")
    }

    if image.bitsPerComponent == 8,
      image.bitsPerPixel == 32,
      image.colorSpace?.model == .rgb,
      image.alphaInfo != .none
    {
      return image
    }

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
      throw GestureRecognizerError.invalidImage("Unable to create graphics context for image.")
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
    guard let rendered = context.makeImage() else {
      throw GestureRecognizerError.invalidImage("Unable to render image into RGBA buffer.")
    }
    return rendered
  }

  private nonisolated static func mpImageOrientation(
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

  fileprivate nonisolated static func convertResult(
    _ result: GestureRecognizerResult,
    inferenceTimeMs: Double,
    timestampMs: Int,
    imageSize: CGSize,
    runningMode: GestureRecognizerRunningMode
  ) -> GestureRecognitionResult {
    let handCount = max(
      result.landmarks.count,
      result.gestures.count,
      result.handedness.count
    )

    var hands: [RecognizedHand] = []
    hands.reserveCapacity(handCount)

    for index in 0..<handCount {
      let gestures: [GestureCategory] =
        index < result.gestures.count
        ? result.gestures[index].map { category in
          GestureCategory(
            categoryName: category.categoryName ?? "",
            displayName: category.displayName ?? "",
            score: category.score,
            index: category.index
          )
        }
        : []

      let handedness: [GestureCategory] =
        index < result.handedness.count
        ? result.handedness[index].map { category in
          GestureCategory(
            categoryName: category.categoryName ?? "",
            displayName: category.displayName ?? "",
            score: category.score,
            index: category.index
          )
        }
        : []

      let landmarks: [HandLandmarkPoint] =
        index < result.landmarks.count
        ? result.landmarks[index].map { point in
          HandLandmarkPoint(x: point.x, y: point.y, z: point.z)
        }
        : []

      let worldLandmarks: [HandLandmarkPoint] =
        index < result.worldLandmarks.count
        ? result.worldLandmarks[index].map { point in
          HandLandmarkPoint(x: point.x, y: point.y, z: point.z)
        }
        : []

      hands.append(
        RecognizedHand(
          id: index,
          gestures: gestures,
          handedness: handedness,
          landmarks: landmarks,
          worldLandmarks: worldLandmarks
        )
      )
    }

    return GestureRecognitionResult(
      hands: hands,
      inferenceTimeMs: inferenceTimeMs,
      timestampMs: timestampMs,
      imageSize: imageSize,
      runningMode: runningMode
    )
  }

  fileprivate nonisolated static func elapsedMilliseconds(
    since start: ContinuousClock.Instant
  ) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
