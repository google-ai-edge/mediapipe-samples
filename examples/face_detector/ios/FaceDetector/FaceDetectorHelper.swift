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
#if canImport(UIKit)
import UIKit
#endif
import os

/// Supported MediaPipe BlazeFace detection models bundled with this sample.
public enum FaceDetectorModelOption: String, CaseIterable, Identifiable, Sendable {
  case shortRange = "blaze_face_short_range"
  case fullRange = "blaze_face_full_range"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .shortRange: return "BlazeFace (Short)"
    case .fullRange: return "BlazeFace (Full)"
    }
  }

  public var shortLabel: String {
    switch self {
    case .shortRange: return "Short-Range"
    case .fullRange: return "Full-Range"
    }
  }

  public var fullName: String {
    switch self {
    case .shortRange: return "BlazeFace Short-Range"
    case .fullRange: return "BlazeFace Full-Range"
    }
  }

  public var summary: String {
    switch self {
    case .shortRange:
      return "Fast close-range detector optimized for faces within ~2 m (selfies & portraits)."
    case .fullRange:
      return "Wide-range detector for smaller and farther faces up to ~5 m (groups & scenes)."
    }
  }

  public var resourceName: String { rawValue }

  public var fileExtension: String { "tflite" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }

  /// Hardware delegates exposed in the interactive Settings UI for this model.
  ///
  /// Programmatic callers (`FaceDetectorHelper.load` / `FaceDetectorViewModel.configure`) can
  /// still pass any ``FaceDetectorDelegateOption`` for diagnostics or validation harnesses.
  public var supportedUIDelegates: [FaceDetectorDelegateOption] {
    switch self {
    case .shortRange, .fullRange:
      return [.cpu, .gpu]
    }
  }
}

/// Hardware execution delegate supported by `FaceDetector`.
public enum FaceDetectorDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

private extension FaceDetectorDelegateOption {
  var mediaPipeDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Running modes supported by `MediaPipeTasksVision.FaceDetector`.
public enum FaceDetectorRunningMode: String, CaseIterable, Identifiable, Sendable {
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

private extension FaceDetectorRunningMode {
  var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// Canonical 6-keypoint ordering emitted by MediaPipe BlazeFace models.
public enum FaceKeypointKind: Int, CaseIterable, Equatable, Sendable {
  case rightEye = 0
  case leftEye = 1
  case noseTip = 2
  case mouthCenter = 3
  case rightEar = 4
  case leftEar = 5

  public var label: String {
    switch self {
    case .rightEye: return "Right Eye"
    case .leftEye: return "Left Eye"
    case .noseTip: return "Nose Tip"
    case .mouthCenter: return "Mouth"
    case .rightEar: return "Right Ear"
    case .leftEar: return "Left Ear"
    }
  }
}

/// A normalized facial landmark point in `[0, 1] x [0, 1]` display coordinates.
public struct FaceKeypoint: Equatable, Sendable {
  public let index: Int
  public let x: Double
  public let y: Double
  public let label: String?
  public let score: Float

  public init(index: Int, x: Double, y: Double, label: String? = nil, score: Float = 0) {
    self.index = index
    self.x = x
    self.y = y
    self.label = label
    self.score = score
  }

  public var kind: FaceKeypointKind? {
    FaceKeypointKind(rawValue: index)
  }

  public var displayLabel: String {
    if let label, !label.isEmpty {
      return label
    }
    return kind?.label ?? "Keypoint \(index)"
  }
}

/// A single detected face with pixel and normalized bounding boxes plus 6 facial keypoints.
public struct DetectedFace: Identifiable, Equatable, Sendable {
  public let id: Int
  public let score: Float
  public let categoryName: String?
  public let boundingBoxPixels: CGRect
  public let normalizedBoundingBox: CGRect
  public let keypoints: [FaceKeypoint]

  public init(
    id: Int,
    score: Float,
    categoryName: String? = nil,
    boundingBoxPixels: CGRect,
    normalizedBoundingBox: CGRect,
    keypoints: [FaceKeypoint]
  ) {
    self.id = id
    self.score = score
    self.categoryName = categoryName
    self.boundingBoxPixels = boundingBoxPixels
    self.normalizedBoundingBox = normalizedBoundingBox
    self.keypoints = keypoints
  }

  public var confidencePercentage: Int {
    Int((min(max(score, 0), 1) * 100).rounded())
  }
}

/// Structured result produced for a single image, video frame, or live stream frame.
public struct FaceDetectionResult: Equatable, Sendable {
  public let faces: [DetectedFace]
  public let imageSize: CGSize
  public let inferenceTimeMs: Double
  public let timestampMs: Int?

  public init(
    faces: [DetectedFace],
    imageSize: CGSize,
    inferenceTimeMs: Double,
    timestampMs: Int? = nil
  ) {
    self.faces = faces
    self.imageSize = imageSize
    self.inferenceTimeMs = inferenceTimeMs
    self.timestampMs = timestampMs
  }

  public var faceCount: Int { faces.count }

  public var topScore: Float? {
    faces.map(\.score).max()
  }
}

/// Aggregated result of running `.video` detection across sampled frames of an `AVAsset`.
public struct FaceDetectionVideoResult: Equatable, Sendable {
  public let frames: [FaceDetectionResult]
  public let durationMs: Double
  public let frameIntervalMs: Double
  public let videoSize: CGSize
  public let averageInferenceTimeMs: Double

  public init(
    frames: [FaceDetectionResult],
    durationMs: Double,
    frameIntervalMs: Double,
    videoSize: CGSize,
    averageInferenceTimeMs: Double
  ) {
    self.frames = frames
    self.durationMs = durationMs
    self.frameIntervalMs = frameIntervalMs
    self.videoSize = videoSize
    self.averageInferenceTimeMs = averageInferenceTimeMs
  }

  /// Returns the sampled frame result closest to `timeMs` at or before playback time.
  public func frame(atTimeMs timeMs: Double) -> FaceDetectionResult? {
    guard !frames.isEmpty else { return nil }
    let rawIndex = Int((max(timeMs, 0) / max(frameIntervalMs, 1)).rounded(.down))
    let clampedIndex = min(max(rawIndex, 0), frames.count - 1)
    return frames[clampedIndex]
  }
}

/// Sendable wrapper carrying an immutable `CMSampleBuffer` camera frame into ``FaceDetectorHelper``.
public struct LiveCameraFrame: @unchecked Sendable {
  public let sampleBuffer: CMSampleBuffer
  public let orientation: CGImagePropertyOrientation
  public let timestampMs: Int

  public init(
    sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up,
    timestampMs: Int
  ) {
    self.sampleBuffer = sampleBuffer
    self.orientation = orientation
    self.timestampMs = timestampMs
  }
}

/// Errors surfaced by ``FaceDetectorHelper``.
public enum FaceDetectorError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case invalidImage(String)
  case invalidVideo(String)
  case wrongRunningMode(expected: FaceDetectorRunningMode, actual: FaceDetectorRunningMode)
  case inferenceFailed(String)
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
    case .invalidImage(let message):
      return message
    case .invalidVideo(let message):
      return message
    case .wrongRunningMode(let expected, let actual):
      return "Face Detector is configured for \(actual.displayName) mode, expected \(expected.displayName)."
    case .inferenceFailed(let message):
      return message
    case .notInitialized:
      return "Face Detector is not initialized."
    }
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksVision.FaceDetector`.
///
/// Runs model loading and IMAGE/VIDEO/LIVE_STREAM inference off the main actor, resolves models
/// via ``SampleModelLocator``, and surfaces explicit MediaPipe errors without silently falling
/// back from GPU to CPU.
public actor FaceDetectorHelper {
  public static let defaultMinDetectionConfidence: Float = 0.5
  public static let defaultMinSuppressionThreshold: Float = 0.3

  private let locator: SampleModelLocator
  private var detector: FaceDetector?
  private var liveStreamBridge: LiveStreamBridge?
  private var currentRunningMode: FaceDetectorRunningMode = .image
  private var lastSubmittedTimestampMs: Int = -1

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `FaceDetector` with the requested model, delegate, mode, and thresholds.
  ///
  /// Returns the elapsed model load duration in milliseconds.
  public func load(
    model: FaceDetectorModelOption = .shortRange,
    delegate: FaceDetectorDelegateOption = .cpu,
    runningMode: FaceDetectorRunningMode = .image,
    minDetectionConfidence: Float = FaceDetectorHelper.defaultMinDetectionConfidence,
    minSuppressionThreshold: Float = FaceDetectorHelper.defaultMinSuppressionThreshold,
    onLiveStreamResult: (@Sendable (Result<FaceDetectionResult, FaceDetectorError>) -> Void)? = nil
  ) throws -> Double {
    detector = nil
    liveStreamBridge = nil
    lastSubmittedTimestampMs = -1

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw FaceDetectorError.initializationFailed(error.localizedDescription)
    }

    var options = FaceDetectorOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = delegate.mediaPipeDelegate
    options.runningMode = runningMode.mediaPipeRunningMode
    options.minDetectionConfidence = minDetectionConfidence
    options.minSuppressionThreshold = minSuppressionThreshold

    var bridge: LiveStreamBridge?
    if runningMode == .liveStream {
      let createdBridge = LiveStreamBridge(onResult: onLiveStreamResult)
      // The helper owns the bridge: once it is released, results still in flight are dropped.
      options.liveStreamResultHandler = { [weak createdBridge] outcome, timestampMs in
        createdBridge?.didFinishDetection(outcome, timestampInMilliseconds: timestampMs)
      }
      bridge = createdBridge
    }

    let start = ContinuousClock.now
    do {
      detector = try FaceDetector(options: options)
      liveStreamBridge = bridge
      currentRunningMode = runningMode
    } catch {
      if delegate == .gpu {
        throw FaceDetectorError.gpuUnsupported(error.localizedDescription)
      }
      throw FaceDetectorError.initializationFailed(error.localizedDescription)
    }

    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    detector = nil
    liveStreamBridge = nil
    lastSubmittedTimestampMs = -1
  }

  /// Detects faces in a single still image (`runningMode == .image`).
  public func detect(image: CGImage) throws -> FaceDetectionResult {
    guard let detector else { throw FaceDetectorError.notInitialized }
    guard currentRunningMode == .image else {
      throw FaceDetectorError.wrongRunningMode(expected: .image, actual: currentRunningMode)
    }

    let (preparedImage, pixelSize) = try Self.prepareCGImage(image)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: preparedImage)
    } catch {
      throw FaceDetectorError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    let rawResult: FaceDetectorResult
    do {
      rawResult = try detector.detect(image: mpImage)
    } catch {
      throw FaceDetectorError.inferenceFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)

    return Self.convert(
      result: rawResult,
      imageSize: pixelSize,
      inferenceTimeMs: elapsedMs,
      timestampMs: nil
    )
  }

  /// Detects faces in a single decoded video frame (`runningMode == .video`).
  public func detect(videoFrame image: CGImage, timestampMs: Int) throws -> FaceDetectionResult {
    guard let detector else { throw FaceDetectorError.notInitialized }
    guard currentRunningMode == .video else {
      throw FaceDetectorError.wrongRunningMode(expected: .video, actual: currentRunningMode)
    }

    let (preparedImage, pixelSize) = try Self.prepareCGImage(image)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: preparedImage)
    } catch {
      throw FaceDetectorError.invalidImage(error.localizedDescription)
    }

    let safeTimestamp = max(timestampMs, lastSubmittedTimestampMs + 1)
    lastSubmittedTimestampMs = safeTimestamp

    let start = ContinuousClock.now
    let rawResult: FaceDetectorResult
    do {
      rawResult = try detector.detect(
        videoFrame: mpImage,
        timestampInMilliseconds: safeTimestamp
      )
    } catch {
      throw FaceDetectorError.inferenceFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)

    return Self.convert(
      result: rawResult,
      imageSize: pixelSize,
      inferenceTimeMs: elapsedMs,
      timestampMs: safeTimestamp
    )
  }

  /// Extracts frames from a video file at `frameIntervalMs` and runs `.video` detection on each.
  public func detectVideo(
    at url: URL,
    frameIntervalMs: Double = 300,
    maxFrames: Int = 120,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> FaceDetectionVideoResult {
    guard detector != nil else { throw FaceDetectorError.notInitialized }
    guard currentRunningMode == .video else {
      throw FaceDetectorError.wrongRunningMode(expected: .video, actual: currentRunningMode)
    }

    let asset = AVURLAsset(url: url)
    let duration: CMTime
    do {
      duration = try await asset.load(.duration)
    } catch {
      throw FaceDetectorError.invalidVideo(
        "Unable to read video metadata: \(error.localizedDescription)"
      )
    }

    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      throw FaceDetectorError.invalidVideo("Video has an invalid or zero duration.")
    }

    let durationMs = durationSeconds * 1_000.0
    let clampedInterval = max(frameIntervalMs, 50.0)
    let rawCount = max(1, Int(durationMs / clampedInterval))
    let effectiveInterval: Double
    let frameCount: Int
    if rawCount > maxFrames {
      frameCount = maxFrames
      effectiveInterval = durationMs / Double(maxFrames)
    } else {
      frameCount = rawCount
      effectiveInterval = clampedInterval
    }

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 25)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 25)

    var frameResults: [FaceDetectionResult] = []
    frameResults.reserveCapacity(frameCount)
    var videoSize: CGSize = .zero
    var totalInferenceMs: Double = 0

    for index in 0..<frameCount {
      try Task.checkCancellation()
      let timestampMs = Int((Double(index) * effectiveInterval).rounded())
      let cmTime = CMTime(value: Int64(timestampMs), timescale: 1_000)

      let cgImage: CGImage
      do {
        cgImage = try await generator.image(at: cmTime).image
      } catch {
        if !frameResults.isEmpty {
          break
        }
        throw FaceDetectorError.invalidVideo(
          "Could not decode video frame at \(timestampMs) ms: \(error.localizedDescription)"
        )
      }

      let frameResult = try detect(videoFrame: cgImage, timestampMs: timestampMs)
      if videoSize == .zero {
        videoSize = frameResult.imageSize
      }
      totalInferenceMs += frameResult.inferenceTimeMs
      frameResults.append(frameResult)
      onProgress?(index + 1, frameCount)
    }

    guard !frameResults.isEmpty else {
      throw FaceDetectorError.invalidVideo("No frames could be decoded from the selected video.")
    }

    return FaceDetectionVideoResult(
      frames: frameResults,
      durationMs: durationMs,
      frameIntervalMs: effectiveInterval,
      videoSize: videoSize,
      averageInferenceTimeMs: totalInferenceMs / Double(frameResults.count)
    )
  }

  /// Submits a `CGImage` frame asynchronously in `.liveStream` mode.
  ///
  /// Results are delivered to the `onLiveStreamResult` closure passed to ``load(...)``.
  public func detectLiveStream(image: CGImage, timestampMs: Int) throws {
    guard let detector else { throw FaceDetectorError.notInitialized }
    guard currentRunningMode == .liveStream else {
      throw FaceDetectorError.wrongRunningMode(expected: .liveStream, actual: currentRunningMode)
    }

    let (preparedImage, pixelSize) = try Self.prepareCGImage(image)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: preparedImage)
    } catch {
      throw FaceDetectorError.invalidImage(error.localizedDescription)
    }

    let safeTimestamp = max(timestampMs, lastSubmittedTimestampMs + 1)
    lastSubmittedTimestampMs = safeTimestamp
    liveStreamBridge?.recordSubmission(
      timestampMs: safeTimestamp,
      imageSize: pixelSize,
      submittedAt: .now
    )

    do {
      try detector.detectAsync(image: mpImage, timestampInMilliseconds: safeTimestamp)
    } catch {
      throw FaceDetectorError.inferenceFailed(error.localizedDescription)
    }
  }

  /// Submits a live camera `CMSampleBuffer` asynchronously in `.liveStream` mode.
  public func detectLiveStream(frame: LiveCameraFrame) throws {
    guard let detector else { throw FaceDetectorError.notInitialized }
    guard currentRunningMode == .liveStream else {
      throw FaceDetectorError.wrongRunningMode(expected: .liveStream, actual: currentRunningMode)
    }
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(frame.sampleBuffer) else {
      throw FaceDetectorError.invalidImage("Camera frame does not contain a pixel buffer.")
    }

    let pixelSize = CGSize(
      width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)),
      height: CGFloat(CVPixelBufferGetHeight(pixelBuffer))
    )

    let mpImage: MPImage
    do {
      mpImage = try MPImage(
        sampleBuffer: frame.sampleBuffer,
        orientation: Self.mpImageOrientation(from: frame.orientation)
      )
    } catch {
      throw FaceDetectorError.invalidImage(error.localizedDescription)
    }

    let safeTimestamp = max(frame.timestampMs, lastSubmittedTimestampMs + 1)
    lastSubmittedTimestampMs = safeTimestamp
    liveStreamBridge?.recordSubmission(
      timestampMs: safeTimestamp,
      imageSize: pixelSize,
      submittedAt: .now
    )

    do {
      try detector.detectAsync(image: mpImage, timestampInMilliseconds: safeTimestamp)
    } catch {
      throw FaceDetectorError.inferenceFailed(error.localizedDescription)
    }
  }

  // MARK: - Helpers

  /// Validates `image` and normalizes non-RGB color spaces into 8-bit sRGB RGBA so MediaPipe
  /// pixel coordinates align 1:1 with SwiftUI display coordinates.
  static func prepareCGImage(_ image: CGImage) throws -> (CGImage, CGSize) {
    guard image.width > 0, image.height > 0 else {
      throw FaceDetectorError.invalidImage("Image has zero width or height.")
    }
    let pixelSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
    if image.colorSpace?.model == .rgb {
      return (image, pixelSize)
    }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: image.width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      throw FaceDetectorError.invalidImage("Unable to create RGBA context for input CGImage.")
    }
    context.draw(image, in: CGRect(origin: .zero, size: pixelSize))
    guard let normalized = context.makeImage() else {
      throw FaceDetectorError.invalidImage("Unable to normalize CGImage to RGBA.")
    }
    return (normalized, pixelSize)
  }

  private static func mpImageOrientation(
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

  fileprivate static func convert(
    result: FaceDetectorResult,
    imageSize: CGSize,
    inferenceTimeMs: Double,
    timestampMs: Int?
  ) -> FaceDetectionResult {
    let width = max(imageSize.width, 1)
    let height = max(imageSize.height, 1)

    let faces: [DetectedFace] = result.detections.enumerated().map { index, detection in
      let box = detection.boundingBox
      let normalizedBox = CGRect(
        x: box.origin.x / width,
        y: box.origin.y / height,
        width: box.size.width / width,
        height: box.size.height / height
      )
      let topCategory = detection.categories.first
      let keypoints: [FaceKeypoint] = (detection.keypoints ?? []).enumerated().map { kpIndex, kp in
        FaceKeypoint(
          index: kpIndex,
          x: Double(kp.location.x),
          y: Double(kp.location.y),
          label: kp.label,
          score: kp.score ?? 0
        )
      }
      return DetectedFace(
        id: index,
        score: topCategory?.score ?? 0,
        categoryName: topCategory?.categoryName,
        boundingBoxPixels: box,
        normalizedBoundingBox: normalizedBox,
        keypoints: keypoints
      )
    }

    return FaceDetectionResult(
      faces: faces,
      imageSize: imageSize,
      inferenceTimeMs: inferenceTimeMs,
      timestampMs: timestampMs
    )
  }

  fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}

// MARK: - Live Stream Result Bridge

private final class LiveStreamBridge: Sendable {
  private struct PendingFrame {
    let imageSize: CGSize
    let submittedAt: ContinuousClock.Instant
  }

  private struct State {
    var pendingFrames: [Int: PendingFrame] = [:]
    var lastImageSize: CGSize = CGSize(width: 1, height: 1)
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())
  private let onResult: (@Sendable (Result<FaceDetectionResult, FaceDetectorError>) -> Void)?

  init(onResult: (@Sendable (Result<FaceDetectionResult, FaceDetectorError>) -> Void)?) {
    self.onResult = onResult
  }

  func recordSubmission(
    timestampMs: Int,
    imageSize: CGSize,
    submittedAt: ContinuousClock.Instant
  ) {
    lock.withLock { state in
      state.lastImageSize = imageSize
      state.pendingFrames[timestampMs] = PendingFrame(
        imageSize: imageSize,
        submittedAt: submittedAt
      )
      if state.pendingFrames.count > 16 {
        let staleKeys = state.pendingFrames.keys.sorted().dropLast(8)
        for key in staleKeys {
          state.pendingFrames.removeValue(forKey: key)
        }
      }
    }
  }

  func didFinishDetection(
    _ outcome: Result<FaceDetectorResult, any Error>,
    timestampInMilliseconds: Int
  ) {
    guard let onResult else { return }

    let (imageSize, elapsedMs): (CGSize, Double) = lock.withLock { state in
      if let entry = state.pendingFrames.removeValue(forKey: timestampInMilliseconds) {
        return (entry.imageSize, FaceDetectorHelper.elapsedMilliseconds(since: entry.submittedAt))
      }
      return (state.lastImageSize, 0)
    }

    let result: FaceDetectorResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      onResult(.failure(.inferenceFailed(error.localizedDescription)))
      return
    }

    let converted = FaceDetectorHelper.convert(
      result: result,
      imageSize: imageSize,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampInMilliseconds
    )
    onResult(.success(converted))
  }
}
