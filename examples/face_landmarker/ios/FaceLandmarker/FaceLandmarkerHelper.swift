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
import CoreMedia
import Foundation
import ImageIO
import MediaPipeSampleUI
private import MediaPipeTasksVision
#if canImport(UIKit)
import UIKit
#endif

/// Hardware delegate options exposed programmatically to callers and validation harnesses.
public enum FaceLandmarkerDelegateOption: String, CaseIterable, Identifiable, Sendable {
  case cpu
  case gpu

  public var id: String { rawValue }

  public var shortName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU"
    }
  }

  public var displayName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU (Metal)"
    }
  }

  fileprivate var mpDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Running mode for ``FaceLandmarkerHelper``.
public enum FaceLandmarkerRunningMode: String, CaseIterable, Identifiable, Sendable {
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

  fileprivate var mpRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// Immutable configuration passed to ``FaceLandmarkerHelper/load(configuration:)``.
public struct FaceLandmarkerConfiguration: Equatable, Sendable {
  public var runningMode: FaceLandmarkerRunningMode
  public var numFaces: Int
  public var minFaceDetectionConfidence: Float
  public var minFacePresenceConfidence: Float
  public var minTrackingConfidence: Float
  public var outputFaceBlendshapes: Bool
  public var outputFacialTransformationMatrixes: Bool
  public var delegate: FaceLandmarkerDelegateOption

  public init(
    runningMode: FaceLandmarkerRunningMode = .image,
    numFaces: Int = 1,
    minFaceDetectionConfidence: Float = 0.5,
    minFacePresenceConfidence: Float = 0.5,
    minTrackingConfidence: Float = 0.5,
    outputFaceBlendshapes: Bool = true,
    outputFacialTransformationMatrixes: Bool = true,
    delegate: FaceLandmarkerDelegateOption = .cpu
  ) {
    self.runningMode = runningMode
    self.numFaces = max(1, numFaces)
    self.minFaceDetectionConfidence = minFaceDetectionConfidence
    self.minFacePresenceConfidence = minFacePresenceConfidence
    self.minTrackingConfidence = minTrackingConfidence
    self.outputFaceBlendshapes = outputFaceBlendshapes
    self.outputFacialTransformationMatrixes = outputFacialTransformationMatrixes
    self.delegate = delegate
  }
}

/// A single normalized 3D facial landmark (`x` and `y` in `[0, 1]`).
public struct FaceLandmarkPoint: Equatable, Sendable {
  public let x: Float
  public let y: Float
  public let z: Float
  public let visibility: Float?
  public let presence: Float?

  public init(
    x: Float,
    y: Float,
    z: Float,
    visibility: Float? = nil,
    presence: Float? = nil
  ) {
    self.x = x
    self.y = y
    self.z = z
    self.visibility = visibility
    self.presence = presence
  }
}

/// A single face blendshape coefficient (`score` in `[0, 1]`).
public struct FaceBlendshapeCategory: Identifiable, Equatable, Sendable {
  public let index: Int
  public let categoryName: String
  public let displayName: String
  public let score: Float

  public var id: String { "\(index)_\(categoryName)" }

  public init(index: Int, categoryName: String, displayName: String? = nil, score: Float) {
    self.index = index
    self.categoryName = categoryName
    self.displayName = displayName ?? Self.formatBlendshapeName(categoryName)
    self.score = score
  }

  /// Converts camelCase MediaPipe blendshape identifiers (e.g. `mouthSmileLeft`) into
  /// clean human-readable labels (e.g. `Mouth Smile (L)`).
  public static func formatBlendshapeName(_ raw: String) -> String {
    if raw == "_neutral" {
      return "Neutral"
    }
    var trimmed = raw
    var sideSuffix = ""
    if trimmed.hasSuffix("Left") {
      trimmed = String(trimmed.dropLast(4))
      sideSuffix = " (L)"
    } else if trimmed.hasSuffix("Right") {
      trimmed = String(trimmed.dropLast(5))
      sideSuffix = " (R)"
    }

    var words: [String] = []
    var current = ""
    for char in trimmed {
      if char == "_" {
        if !current.isEmpty {
          words.append(current)
          current = ""
        }
        continue
      }
      if char.isUppercase, !current.isEmpty {
        words.append(current)
        current = String(char)
      } else {
        current.append(char)
      }
    }
    if !current.isEmpty {
      words.append(current)
    }
    let formatted = words
      .map { $0.prefix(1).uppercased() + $0.dropFirst() }
      .joined(separator: " ")
    return formatted + sideSuffix
  }
}

/// 3D Euler head pose angles derived from a 4×4 facial transformation matrix (in degrees).
public struct FaceHeadPose: Equatable, Sendable {
  public let pitchDegrees: Double
  public let yawDegrees: Double
  public let rollDegrees: Double

  public init(pitchDegrees: Double, yawDegrees: Double, rollDegrees: Double) {
    self.pitchDegrees = pitchDegrees
    self.yawDegrees = yawDegrees
    self.rollDegrees = rollDegrees
  }
}

/// Pure-Swift value representation of MediaPipe's 4×4 facial transformation matrix.
public struct FaceTransformMatrix: Equatable, Sendable {
  public let rows: Int
  public let columns: Int
  /// Flattened row-major elements (`values[row * columns + column]`).
  public let values: [Float]

  public init(rows: Int, columns: Int, values: [Float]) {
    self.rows = rows
    self.columns = columns
    self.values = values
  }

  public var shape: [Int] { [rows, columns] }

  public func value(atRow row: Int, column: Int) -> Float {
    guard row >= 0, row < rows, column >= 0, column < columns else { return 0 }
    return values[row * columns + column]
  }

  /// Extracts approximate head pose (pitch, yaw, roll in degrees) from a 4×4 rotation matrix.
  public var headPose: FaceHeadPose? {
    guard rows >= 3, columns >= 3 else { return nil }
    let r00 = Double(value(atRow: 0, column: 0))
    let r10 = Double(value(atRow: 1, column: 0))
    let r20 = Double(value(atRow: 2, column: 0))
    let r21 = Double(value(atRow: 2, column: 1))
    let r22 = Double(value(atRow: 2, column: 2))

    let sy = hypot(r21, r22)
    let pitch = atan2(r21, r22)
    let yaw = atan2(-r20, sy)
    let roll = atan2(r10, r00)
    let radToDeg = 180.0 / .pi

    return FaceHeadPose(
      pitchDegrees: pitch * radToDeg,
      yawDegrees: yaw * radToDeg,
      rollDegrees: roll * radToDeg
    )
  }
}

/// Complete landmark, blendshape, and transform matrix payload for one detected face.
public struct DetectedFace: Identifiable, Equatable, Sendable {
  public let id: Int
  public let landmarks: [FaceLandmarkPoint]
  public let blendshapes: [FaceBlendshapeCategory]
  public let transformationMatrix: FaceTransformMatrix?

  public init(
    id: Int,
    landmarks: [FaceLandmarkPoint],
    blendshapes: [FaceBlendshapeCategory],
    transformationMatrix: FaceTransformMatrix?
  ) {
    self.id = id
    self.landmarks = landmarks
    self.blendshapes = blendshapes
    self.transformationMatrix = transformationMatrix
  }

  /// Looks up a blendshape score by exact MediaPipe category name (e.g. `"eyeBlinkLeft"`).
  public func blendshapeScore(named name: String) -> Float? {
    blendshapes.first(where: { $0.categoryName == name })?.score
  }

  /// Returns blendshapes sorted by descending score, optionally omitting `_neutral`.
  public func sortedBlendshapes(
    limit: Int? = nil,
    excludingNeutral: Bool = true
  ) -> [FaceBlendshapeCategory] {
    let filtered = excludingNeutral
      ? blendshapes.filter { $0.categoryName != "_neutral" }
      : blendshapes
    let sorted = filtered.sorted { lhs, rhs in
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      return lhs.index < rhs.index
    }
    if let limit {
      return Array(sorted.prefix(limit))
    }
    return sorted
  }
}

/// An edge connecting two landmark indices in the 478-point face mesh.
public struct FaceMeshConnection: Equatable, Sendable {
  public let start: Int
  public let end: Int

  public init(start: Int, end: Int) {
    self.start = start
    self.end = end
  }
}

/// Pure-Swift cached MediaPipe face mesh topology used by SwiftUI `Canvas` rendering.
public struct FaceMeshTopology: Sendable {
  public let tesselation: [FaceMeshConnection]
  public let faceOval: [FaceMeshConnection]
  public let leftEyebrow: [FaceMeshConnection]
  public let rightEyebrow: [FaceMeshConnection]
  public let leftEye: [FaceMeshConnection]
  public let rightEye: [FaceMeshConnection]
  public let leftIris: [FaceMeshConnection]
  public let rightIris: [FaceMeshConnection]
  public let lips: [FaceMeshConnection]

  public static let shared: FaceMeshTopology = {
    func convert(_ connections: [Connection]) -> [FaceMeshConnection] {
      connections.map { FaceMeshConnection(start: $0.start, end: $0.end) }
    }
    return FaceMeshTopology(
      tesselation: convert(FaceLandmarker.tesselationConnections),
      faceOval: convert(FaceLandmarker.faceOvalConnections),
      leftEyebrow: convert(FaceLandmarker.leftEyebrowConnections),
      rightEyebrow: convert(FaceLandmarker.rightEyebrowConnections),
      leftEye: convert(FaceLandmarker.leftEyeConnections),
      rightEye: convert(FaceLandmarker.rightEyeConnections),
      leftIris: convert(FaceLandmarker.leftIrisConnections),
      rightIris: convert(FaceLandmarker.rightIrisConnections),
      lips: convert(FaceLandmarker.lipsConnections)
    )
  }()
}

/// Structured, Sendable face landmarking result aligned with the release validation spec.
public struct FaceLandmarkerOutput: Equatable, Sendable {
  public let faces: [DetectedFace]
  public let inferenceTimeMs: Double
  public let timestampMs: Int
  public let imageSize: CGSize
  public let delegate: FaceLandmarkerDelegateOption
  public let runningMode: FaceLandmarkerRunningMode

  public init(
    faces: [DetectedFace],
    inferenceTimeMs: Double,
    timestampMs: Int = 0,
    imageSize: CGSize,
    delegate: FaceLandmarkerDelegateOption,
    runningMode: FaceLandmarkerRunningMode
  ) {
    self.faces = faces
    self.inferenceTimeMs = inferenceTimeMs
    self.timestampMs = timestampMs
    self.imageSize = imageSize
    self.delegate = delegate
    self.runningMode = runningMode
  }

  /// Number of blendshapes returned for each detected face (e.g. `[52]`).
  public var blendshapeCounts: [Int] {
    faces.map { $0.blendshapes.count }
  }

  /// Dimensions `[rows, columns]` of each returned facial transformation matrix (e.g. `[[4, 4]]`).
  public var matrixShapes: [[Int]] {
    faces.compactMap { $0.transformationMatrix?.shape }
  }
}

/// Aggregated result for multi-frame video landmarking.
public struct FaceLandmarkerVideoOutput: Equatable, Sendable {
  public let frameResults: [FaceLandmarkerOutput]
  public let averageInferenceTimeMs: Double
  public let videoSize: CGSize
  public let intervalMs: Int

  public init(
    frameResults: [FaceLandmarkerOutput],
    averageInferenceTimeMs: Double,
    videoSize: CGSize,
    intervalMs: Int
  ) {
    self.frameResults = frameResults
    self.averageInferenceTimeMs = averageInferenceTimeMs
    self.videoSize = videoSize
    self.intervalMs = intervalMs
  }
}

/// Wrapper for forwarding a live camera `CMSampleBuffer` into ``FaceLandmarkerHelper``.
public struct LiveCameraFrame: @unchecked Sendable {
  public let sampleBuffer: CMSampleBuffer
  public let orientation: CGImagePropertyOrientation
  public let imageSize: CGSize
  public let timestampMs: Int

  public init(
    sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up,
    imageSize: CGSize,
    timestampMs: Int
  ) {
    self.sampleBuffer = sampleBuffer
    self.orientation = orientation
    self.imageSize = imageSize
    self.timestampMs = timestampMs
  }
}

/// Errors surfaced by ``FaceLandmarkerHelper``.
public enum FaceLandmarkerError: LocalizedError, Sendable {
  case notLoaded
  case runningModeMismatch(expected: FaceLandmarkerRunningMode, actual: FaceLandmarkerRunningMode)
  case invalidImage
  case emptyVideo
  case inferenceFailed(String)

  public var errorDescription: String? {
    switch self {
    case .notLoaded:
      return "Face Landmarker is not initialized."
    case .runningModeMismatch(let expected, let actual):
      return "Face Landmarker is configured for \(actual.displayName) mode, not \(expected.displayName) mode."
    case .invalidImage:
      return "Unable to convert the input image into an RGBA MediaPipe image."
    case .emptyVideo:
      return "Unable to extract video frames from the selected video."
    case .inferenceFailed(let reason):
      return reason
    }
  }
}

/// Actor wrapping `MediaPipeTasksVision.FaceLandmarker` off the main thread.
///
/// Uses `private import MediaPipeTasksVision` so hosted XCTest targets never
/// link duplicate MediaPipe C++ static calculator registrations.
public actor FaceLandmarkerHelper {
  public static let modelResourceName = "face_landmarker"
  public static let modelFileExtension = "task"
  public static let modelFilename = "\(modelResourceName).\(modelFileExtension)"

  private let modelLocator: SampleModelLocator
  private var landmarker: FaceLandmarker?
  private var activeConfiguration: FaceLandmarkerConfiguration?
  private var liveStreamBridge: LiveStreamBridge?

  public init(modelLocator: SampleModelLocator = SampleModelLocator()) {
    self.modelLocator = modelLocator
  }

  public var currentConfiguration: FaceLandmarkerConfiguration? {
    activeConfiguration
  }

  public var isLoaded: Bool {
    landmarker != nil
  }

  /// Loads (or reloads) the underlying `FaceLandmarker` with the given configuration.
  ///
  /// Never silently falls back from GPU to CPU when GPU is explicitly requested.
  /// Returns model initialization latency in milliseconds.
  @discardableResult
  public func load(
    configuration: FaceLandmarkerConfiguration,
    liveStreamHandler: (@Sendable (Result<FaceLandmarkerOutput, Error>) -> Void)? = nil
  ) throws -> Double {
    close()

    let modelURL = try modelLocator.locate(
      resourceName: Self.modelResourceName,
      fileExtension: Self.modelFileExtension
    )

    var options = FaceLandmarkerOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = configuration.delegate.mpDelegate
    options.runningMode = configuration.runningMode.mpRunningMode
    options.numFaces = configuration.numFaces
    options.minFaceDetectionConfidence = configuration.minFaceDetectionConfidence
    options.minFacePresenceConfidence = configuration.minFacePresenceConfidence
    options.minTrackingConfidence = configuration.minTrackingConfidence
    options.outputFaceBlendshapes = configuration.outputFaceBlendshapes
    options.outputFacialTransformationMatrixes = configuration.outputFacialTransformationMatrixes

    var bridge: LiveStreamBridge?
    if configuration.runningMode == .liveStream {
      let createdBridge = LiveStreamBridge(
        delegateOption: configuration.delegate,
        handler: liveStreamHandler
      )
      // The helper owns the bridge: once it is released, results still in flight are dropped.
      options.liveStreamResultHandler = { [weak createdBridge] outcome, timestampInMilliseconds in
        createdBridge?.didFinishDetection(outcome, timestampInMilliseconds: timestampInMilliseconds)
      }
      bridge = createdBridge
    }

    let startTime = CFAbsoluteTimeGetCurrent()
    let instance = try FaceLandmarker(options: options)
    let loadTimeMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000.0

    self.liveStreamBridge = bridge
    self.landmarker = instance
    self.activeConfiguration = configuration
    return loadTimeMs
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    liveStreamBridge?.invalidate()
    liveStreamBridge = nil
    landmarker = nil
    activeConfiguration = nil
  }

  /// Runs single-image face landmarking (requires `.image` running mode).
  public func detect(image: CGImage) throws -> FaceLandmarkerOutput {
    guard let landmarker, let config = activeConfiguration else {
      throw FaceLandmarkerError.notLoaded
    }
    guard config.runningMode == .image else {
      throw FaceLandmarkerError.runningModeMismatch(expected: .image, actual: config.runningMode)
    }

    let prepared = Self.normalizedUpImage(image)
    let mpImage = try MPImage(cgImage: prepared)
    let imageSize = CGSize(width: prepared.width, height: prepared.height)

    let startTime = CFAbsoluteTimeGetCurrent()
    let rawResult = try landmarker.detect(image: mpImage)
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000.0

    return Self.convert(
      rawResult,
      inferenceTimeMs: elapsedMs,
      timestampMs: rawResult.timestampInMilliseconds,
      imageSize: imageSize,
      delegate: config.delegate,
      runningMode: .image
    )
  }

  /// Runs face landmarking on a single video frame (requires `.video` running mode).
  /// `timestampMs` must be monotonically increasing across consecutive calls.
  public func detectVideoFrame(image: CGImage, timestampMs: Int) throws -> FaceLandmarkerOutput {
    guard let landmarker, let config = activeConfiguration else {
      throw FaceLandmarkerError.notLoaded
    }
    guard config.runningMode == .video else {
      throw FaceLandmarkerError.runningModeMismatch(expected: .video, actual: config.runningMode)
    }

    let prepared = Self.normalizedUpImage(image)
    let mpImage = try MPImage(cgImage: prepared)
    let imageSize = CGSize(width: prepared.width, height: prepared.height)

    let startTime = CFAbsoluteTimeGetCurrent()
    let rawResult = try landmarker.detect(
      videoFrame: mpImage,
      timestampInMilliseconds: timestampMs
    )
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000.0

    return Self.convert(
      rawResult,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampMs,
      imageSize: imageSize,
      delegate: config.delegate,
      runningMode: .video
    )
  }

  /// Samples frames from a local video file and runs `.video` mode landmarking across them.
  public func detectVideo(
    at url: URL,
    intervalMs: Int = 150,
    maxFrames: Int = 180,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> FaceLandmarkerVideoOutput {
    guard let config = activeConfiguration else {
      throw FaceLandmarkerError.notLoaded
    }
    guard config.runningMode == .video else {
      throw FaceLandmarkerError.runningModeMismatch(expected: .video, actual: config.runningMode)
    }

    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration)
    let durationMs = Int(CMTimeGetSeconds(duration) * 1_000.0)
    guard durationMs > 0 else {
      throw FaceLandmarkerError.emptyVideo
    }

    let safeIntervalMs = max(50, intervalMs)
    let totalFrames = min(maxFrames, max(1, durationMs / safeIntervalMs))

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)

    var results: [FaceLandmarkerOutput] = []
    results.reserveCapacity(totalFrames)
    var videoSize = CGSize.zero
    var totalInferenceMs = 0.0

    for index in 0..<totalFrames {
      try Task.checkCancellation()
      let timestampMs = index * safeIntervalMs
      let time = CMTime(value: CMTimeValue(timestampMs), timescale: 1_000)

      do {
        let (cgImage, _) = try await generator.image(at: time)
        if videoSize == .zero {
          videoSize = CGSize(width: cgImage.width, height: cgImage.height)
        }
        let output = try detectVideoFrame(image: cgImage, timestampMs: timestampMs)
        totalInferenceMs += output.inferenceTimeMs
        results.append(output)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // Stop gracefully if the last frame extends past the video's readable track range.
        if !results.isEmpty { break }
        throw error
      }

      onProgress?(index + 1, totalFrames)
    }

    guard !results.isEmpty else {
      throw FaceLandmarkerError.emptyVideo
    }

    return FaceLandmarkerVideoOutput(
      frameResults: results,
      averageInferenceTimeMs: totalInferenceMs / Double(results.count),
      videoSize: videoSize,
      intervalMs: safeIntervalMs
    )
  }

  /// Submits a live camera `CMSampleBuffer` asynchronously (requires `.liveStream` mode).
  public func detectLiveStream(frame: LiveCameraFrame) throws {
    guard let landmarker, let config = activeConfiguration else {
      throw FaceLandmarkerError.notLoaded
    }
    guard config.runningMode == .liveStream else {
      throw FaceLandmarkerError.runningModeMismatch(
        expected: .liveStream,
        actual: config.runningMode
      )
    }

    let mpImage = try MPImage(
      sampleBuffer: frame.sampleBuffer,
      orientation: Self.mpImageOrientation(from: frame.orientation)
    )
    liveStreamBridge?.recordDispatch(
      timestampMs: frame.timestampMs,
      imageSize: frame.imageSize
    )
    do {
      try landmarker.detectAsync(image: mpImage, timestampInMilliseconds: frame.timestampMs)
    } catch {
      liveStreamBridge?.clearDispatch(timestampMs: frame.timestampMs)
      throw error
    }
  }

  /// Submits a `CGImage` asynchronously in `.liveStream` mode (useful for deterministic tests).
  public func detectLiveStream(image: CGImage, timestampMs: Int) throws {
    guard let landmarker, let config = activeConfiguration else {
      throw FaceLandmarkerError.notLoaded
    }
    guard config.runningMode == .liveStream else {
      throw FaceLandmarkerError.runningModeMismatch(
        expected: .liveStream,
        actual: config.runningMode
      )
    }

    let prepared = Self.normalizedUpImage(image)
    let mpImage = try MPImage(cgImage: prepared)
    let imageSize = CGSize(width: prepared.width, height: prepared.height)
    liveStreamBridge?.recordDispatch(timestampMs: timestampMs, imageSize: imageSize)
    do {
      try landmarker.detectAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      liveStreamBridge?.clearDispatch(timestampMs: timestampMs)
      throw error
    }
  }

  // MARK: - Image Normalization Helpers

  /// Normalizes any `CGImage` into an 8-bit sRGB RGBA image so `MPImage(cgImage:)`
  /// succeeds reliably across grayscale, wide-color, or palette inputs.
  public static func normalizedUpImage(_ image: CGImage) -> CGImage {
    if image.bitsPerComponent == 8,
      image.colorSpace?.model == .rgb,
      isSupportedAlpha(image.alphaInfo)
    {
      return image
    }

    let width = max(1, image.width)
    let height = max(1, image.height)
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
      return image
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage() ?? image
  }

  private static func isSupportedAlpha(_ alphaInfo: CGImageAlphaInfo) -> Bool {
    switch alphaInfo {
    case .premultipliedLast, .premultipliedFirst, .last, .first, .noneSkipLast, .noneSkipFirst:
      return true
    case .none, .alphaOnly:
      return false
    @unknown default:
      return false
    }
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

  // MARK: - Result Conversion

  fileprivate static func convert(
    _ rawResult: FaceLandmarkerResult,
    inferenceTimeMs: Double,
    timestampMs: Int,
    imageSize: CGSize,
    delegate: FaceLandmarkerDelegateOption,
    runningMode: FaceLandmarkerRunningMode
  ) -> FaceLandmarkerOutput {
    let landmarkSets = rawResult.faceLandmarks
    let blendshapeSets = rawResult.faceBlendshapes
    let matrixSets = rawResult.facialTransformationMatrixes

    var faces: [DetectedFace] = []
    faces.reserveCapacity(landmarkSets.count)

    for index in 0..<landmarkSets.count {
      let points = landmarkSets[index].map { lm in
        FaceLandmarkPoint(
          x: lm.x,
          y: lm.y,
          z: lm.z,
          visibility: lm.visibility,
          presence: lm.presence
        )
      }

      let blendshapes: [FaceBlendshapeCategory]
      if index < blendshapeSets.count {
        blendshapes = blendshapeSets[index].categories.map { category in
          let rawName = category.categoryName ?? "blendshape_\(category.index)"
          let label = (category.displayName?.isEmpty == false)
            ? category.displayName
            : nil
          return FaceBlendshapeCategory(
            index: category.index,
            categoryName: rawName,
            displayName: label,
            score: category.score
          )
        }
      } else {
        blendshapes = []
      }

      let matrix: FaceTransformMatrix?
      if index < matrixSets.count {
        let rawMatrix = matrixSets[index]
        let rows = rawMatrix.rows
        let columns = rawMatrix.columns
        var values: [Float] = []
        values.reserveCapacity(rows * columns)
        for r in 0..<rows {
          for c in 0..<columns {
            values.append(rawMatrix.value(atRow: r, column: c))
          }
        }
        matrix = FaceTransformMatrix(rows: rows, columns: columns, values: values)
      } else {
        matrix = nil
      }

      faces.append(
        DetectedFace(
          id: index,
          landmarks: points,
          blendshapes: blendshapes,
          transformationMatrix: matrix
        )
      )
    }

    return FaceLandmarkerOutput(
      faces: faces,
      inferenceTimeMs: inferenceTimeMs,
      timestampMs: timestampMs,
      imageSize: imageSize,
      delegate: delegate,
      runningMode: runningMode
    )
  }
}

// MARK: - Live Stream Result Bridge

/// Forwards `FaceLandmarkerOptions.liveStreamResultHandler` callbacks to the sample's handler,
/// pairing each result with the metadata of the frame it belongs to.
private final class LiveStreamBridge: @unchecked Sendable {
  private let lock = NSLock()
  private let delegateOption: FaceLandmarkerDelegateOption
  private var handler: (@Sendable (Result<FaceLandmarkerOutput, Error>) -> Void)?
  private var dispatchMeta: [Int: (startTime: CFAbsoluteTime, imageSize: CGSize)] = [:]

  init(
    delegateOption: FaceLandmarkerDelegateOption,
    handler: (@Sendable (Result<FaceLandmarkerOutput, Error>) -> Void)?
  ) {
    self.delegateOption = delegateOption
    self.handler = handler
  }

  func recordDispatch(timestampMs: Int, imageSize: CGSize) {
    lock.lock()
    if dispatchMeta.count > 16 {
      dispatchMeta.removeAll(keepingCapacity: true)
    }
    dispatchMeta[timestampMs] = (CFAbsoluteTimeGetCurrent(), imageSize)
    lock.unlock()
  }

  func clearDispatch(timestampMs: Int) {
    lock.lock()
    dispatchMeta.removeValue(forKey: timestampMs)
    lock.unlock()
  }

  func invalidate() {
    lock.lock()
    handler = nil
    dispatchMeta.removeAll()
    lock.unlock()
  }

  func didFinishDetection(
    _ outcome: Result<FaceLandmarkerResult, Error>,
    timestampInMilliseconds: Int
  ) {
    let now = CFAbsoluteTimeGetCurrent()
    lock.lock()
    let currentHandler = handler
    let meta = dispatchMeta.removeValue(forKey: timestampInMilliseconds)
    lock.unlock()

    guard let currentHandler else { return }

    let result: FaceLandmarkerResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      currentHandler(.failure(error))
      return
    }

    let latencyMs = meta.map { max(0.0, (now - $0.startTime) * 1_000.0) } ?? 0.0
    let imageSize = meta?.imageSize ?? CGSize(width: 1, height: 1)
    let output = FaceLandmarkerHelper.convert(
      result,
      inferenceTimeMs: latencyMs,
      timestampMs: timestampInMilliseconds,
      imageSize: imageSize,
      delegate: delegateOption,
      runningMode: .liveStream
    )
    currentHandler(.success(output))
  }
}
