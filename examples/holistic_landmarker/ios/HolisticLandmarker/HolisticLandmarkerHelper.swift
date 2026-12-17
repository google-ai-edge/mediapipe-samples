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

import Accelerate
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

/// Supported MediaPipe holistic landmarking models bundled with this sample.
public enum HolisticLandmarkerModelOption: String, CaseIterable, Identifiable, Sendable {
  case holisticLandmarker = "holistic_landmarker"

  public var id: String { rawValue }

  public var displayName: String { "Holistic Landmarker" }

  public var fullName: String { "MediaPipe Holistic Landmarker" }

  public var resourceName: String { "holistic_landmarker" }

  public var fileExtension: String { "task" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }
}

/// Hardware execution delegate supported by `HolisticLandmarker`.
public enum HolisticLandmarkerDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

/// MediaPipe Vision running mode for `HolisticLandmarker`.
public enum HolisticRunningModeOption: String, CaseIterable, Identifiable, Sendable {
  case image = "IMAGE"
  case video = "VIDEO"
  case liveStream = "LIVE_STREAM"

  public var id: String { rawValue }

  public var displayName: String { rawValue }

  fileprivate var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// Full configuration for initializing `HolisticLandmarker`.
public struct HolisticLandmarkerConfiguration: Equatable, Sendable {
  public var model: HolisticLandmarkerModelOption
  public var delegate: HolisticLandmarkerDelegateOption
  public var runningMode: HolisticRunningModeOption
  public var minFaceDetectionConfidence: Float
  public var minFaceSuppressionThreshold: Float
  public var minFacePresenceConfidence: Float
  public var minPoseDetectionConfidence: Float
  public var minPoseSuppressionThreshold: Float
  public var minPosePresenceConfidence: Float
  public var minHandLandmarksConfidence: Float
  public var outputFaceBlendshapes: Bool
  public var outputPoseSegmentationMask: Bool

  public static let defaultValue = HolisticLandmarkerConfiguration()

  public init(
    model: HolisticLandmarkerModelOption = .holisticLandmarker,
    delegate: HolisticLandmarkerDelegateOption = .cpu,
    runningMode: HolisticRunningModeOption = .image,
    minFaceDetectionConfidence: Float = 0.5,
    minFaceSuppressionThreshold: Float = 0.5,
    minFacePresenceConfidence: Float = 0.5,
    minPoseDetectionConfidence: Float = 0.5,
    minPoseSuppressionThreshold: Float = 0.5,
    minPosePresenceConfidence: Float = 0.5,
    minHandLandmarksConfidence: Float = 0.5,
    outputFaceBlendshapes: Bool = true,
    outputPoseSegmentationMask: Bool = false
  ) {
    self.model = model
    self.delegate = delegate
    self.runningMode = runningMode
    self.minFaceDetectionConfidence = minFaceDetectionConfidence
    self.minFaceSuppressionThreshold = minFaceSuppressionThreshold
    self.minFacePresenceConfidence = minFacePresenceConfidence
    self.minPoseDetectionConfidence = minPoseDetectionConfidence
    self.minPoseSuppressionThreshold = minPoseSuppressionThreshold
    self.minPosePresenceConfidence = minPosePresenceConfidence
    self.minHandLandmarksConfidence = minHandLandmarksConfidence
    self.outputFaceBlendshapes = outputFaceBlendshapes
    self.outputPoseSegmentationMask = outputPoseSegmentationMask
  }
}

/// A 3D normalized landmark point in `[0, 1]` image coordinates.
public struct HolisticNormalizedLandmark: Equatable, Sendable {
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

/// A 3D metric world landmark point in meters.
public struct HolisticWorldLandmark: Equatable, Sendable {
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

/// A pair of landmark indices representing a skeletal or mesh edge.
public struct HolisticLandmarkConnection: Equatable, Hashable, Sendable {
  public let start: Int
  public let end: Int

  public init(start: Int, end: Int) {
    self.start = start
    self.end = end
  }
}

/// A single facial blendshape coefficient predicted by `HolisticLandmarker`.
public struct HolisticBlendshapeCategory: Identifiable, Equatable, Sendable {
  public let id: String
  public let index: Int
  public let name: String
  public let displayName: String
  public let score: Float

  public init(index: Int, name: String, displayName: String? = nil, score: Float) {
    self.index = index
    self.name = name
    self.displayName =
      (displayName?.isEmpty == false ? displayName! : Self.formatDisplayName(name))
    self.score = score
    self.id = "\(index)_\(name)"
  }

  /// Converts camelCase ARKit blendshape identifiers (e.g. `mouthSmileLeft`) into readable labels.
  public static func formatDisplayName(_ rawName: String) -> String {
    if rawName == "_neutral" {
      return "Neutral"
    }
    let cleaned = rawName.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    guard !cleaned.isEmpty else { return rawName }
    var words: [String] = []
    var current = ""
    for char in cleaned {
      if char == "_" {
        if !current.isEmpty {
          words.append(current)
          current = ""
        }
      } else if char.isUppercase && !current.isEmpty {
        words.append(current)
        current = String(char)
      } else {
        current.append(char)
      }
    }
    if !current.isEmpty {
      words.append(current)
    }
    return words.map { word in
      guard let first = word.first else { return word }
      return first.uppercased() + word.dropFirst()
    }.joined(separator: " ")
  }
}

/// Extracted pose segmentation mask with precomputed coverage statistics and 8-bit alpha data.
public struct HolisticSegmentationMask: Equatable, Sendable {
  public let width: Int
  public let height: Int
  public let channels: Int
  public let minConfidence: Float
  public let maxConfidence: Float
  public let nonFiniteCount: Int
  /// Single-channel `[0, 255]` foreground confidence values in row-major order.
  public let alphaBytes: [UInt8]
  /// Fraction of pixels classified as foreground (`confidence >= 0.5`).
  public let foregroundFraction: Double
  /// Normalized horizontal centroid of foreground pixels in `[0, 1]`.
  public let centroidX: Double
  /// Normalized vertical centroid of foreground pixels in `[0, 1]`.
  public let centroidY: Double

  public init(
    width: Int,
    height: Int,
    channels: Int = 1,
    minConfidence: Float = 0.0,
    maxConfidence: Float = 1.0,
    nonFiniteCount: Int = 0,
    alphaBytes: [UInt8],
    foregroundFraction: Double,
    centroidX: Double,
    centroidY: Double
  ) {
    self.width = width
    self.height = height
    self.channels = channels
    self.minConfidence = minConfidence
    self.maxConfidence = maxConfidence
    self.nonFiniteCount = nonFiniteCount
    self.alphaBytes = alphaBytes
    self.foregroundFraction = foregroundFraction
    self.centroidX = centroidX
    self.centroidY = centroidY
  }

  /// Renders the mask as a translucent RGBA `CGImage` tinted with the specified RGB color.
  public func makeTintedCGImage(
    red: UInt8 = 18,
    green: UInt8 = 181,
    blue: UInt8 = 203,
    maxOpacity: Float = 0.36
  ) -> CGImage? {
    let pixelCount = width * height
    guard width > 0, height > 0, alphaBytes.count == pixelCount else { return nil }
    var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
    let clampedOpacity = max(0, min(1, maxOpacity))

    rgba.withUnsafeMutableBufferPointer { outBuf in
      guard let outPtr = outBuf.baseAddress else { return }
      alphaBytes.withUnsafeBufferPointer { alphaBuf in
        guard let alphaPtr = alphaBuf.baseAddress else { return }
        for i in 0..<pixelCount {
          let rawAlpha = alphaPtr[i]
          guard rawAlpha >= 32 else { continue }
          let scaledAlpha = UInt8((Float(rawAlpha) * clampedOpacity).rounded())
          let alphaFactor = Float(scaledAlpha) / 255.0
          let base = i * 4
          outPtr[base] = UInt8((Float(red) * alphaFactor).rounded())
          outPtr[base + 1] = UInt8((Float(green) * alphaFactor).rounded())
          outPtr[base + 2] = UInt8((Float(blue) * alphaFactor).rounded())
          outPtr[base + 3] = scaledAlpha
        }
      }
    }

    return SampleImageIO.makeRGBAImage(
      bytes: rgba,
      width: width,
      height: height,
      premultiplied: true
    )
  }
}

/// Complete Sendable result produced by a single `HolisticLandmarker` inference pass.
public struct HolisticLandmarkerOutput: Equatable, Sendable {
  public let faceLandmarks: [HolisticNormalizedLandmark]
  public let faceBlendshapes: [HolisticBlendshapeCategory]
  public let poseLandmarks: [HolisticNormalizedLandmark]
  public let poseWorldLandmarks: [HolisticWorldLandmark]
  public let leftHandLandmarks: [HolisticNormalizedLandmark]
  public let leftHandWorldLandmarks: [HolisticWorldLandmark]
  public let rightHandLandmarks: [HolisticNormalizedLandmark]
  public let rightHandWorldLandmarks: [HolisticWorldLandmark]
  public let segmentationMask: HolisticSegmentationMask?
  public let imageSize: CGSize
  public let timestampMs: Int
  public let inferenceTimeMs: Double

  public var hasFace: Bool { !faceLandmarks.isEmpty }
  public var hasPose: Bool { !poseLandmarks.isEmpty }
  public var hasLeftHand: Bool { !leftHandLandmarks.isEmpty }
  public var hasRightHand: Bool { !rightHandLandmarks.isEmpty }

  public var detectedHandsCount: Int {
    (hasLeftHand ? 1 : 0) + (hasRightHand ? 1 : 0)
  }

  public var hasAnyLandmarks: Bool {
    hasFace || hasPose || hasLeftHand || hasRightHand
  }

  public var totalLandmarkCount: Int {
    faceLandmarks.count + poseLandmarks.count + leftHandLandmarks.count + rightHandLandmarks.count
  }

  public var handsSummaryLabel: String {
    switch (hasLeftHand, hasRightHand) {
    case (true, true): return "2 (L+R)"
    case (true, false): return "1 (Left)"
    case (false, true): return "1 (Right)"
    case (false, false): return "0"
    }
  }

  /// Returns blendshapes sorted by descending score, optionally excluding `_neutral`.
  public func topBlendshapes(limit: Int = 5, excludeNeutral: Bool = true)
    -> [HolisticBlendshapeCategory]
  {
    let filtered =
      excludeNeutral
      ? faceBlendshapes.filter { $0.name != "_neutral" }
      : faceBlendshapes
    let sorted = filtered.sorted { lhs, rhs in
      if lhs.score == rhs.score {
        return lhs.index < rhs.index
      }
      return lhs.score > rhs.score
    }
    return Array(sorted.prefix(max(0, limit)))
  }
}

/// Aggregated result of running `HolisticLandmarker` in `VIDEO` mode across sampled video frames.
public struct HolisticVideoDetectionResult: Equatable, Sendable {
  public let frames: [HolisticLandmarkerOutput]
  public let videoSize: CGSize
  public let frameIntervalMs: Double
  public let averageInferenceTimeMs: Double
}

/// Thread-safe transfer wrapper for read-only `CVPixelBuffer` camera frames.
public struct HolisticPixelBufferBox: @unchecked Sendable {
  public let pixelBuffer: CVPixelBuffer

  public init(_ pixelBuffer: CVPixelBuffer) {
    self.pixelBuffer = pixelBuffer
  }
}

/// Cached landmark connection tables extracted from `MediaPipeTasksVision`.
public enum HolisticLandmarkTopology {
  public static let poseConnections: [HolisticLandmarkConnection] =
    PoseLandmarker.poseLandmarks.map {
      HolisticLandmarkConnection(start: $0.start, end: $0.end)
    }

  public static let handConnections: [HolisticLandmarkConnection] =
    HandLandmarker.handConnections.map {
      HolisticLandmarkConnection(start: $0.start, end: $0.end)
    }

  public static let faceTesselationConnections: [HolisticLandmarkConnection] =
    FaceLandmarker.tesselationConnections.map {
      HolisticLandmarkConnection(start: $0.start, end: $0.end)
    }

  public static let faceContourConnections: [HolisticLandmarkConnection] = {
    let groups =
      FaceLandmarker.faceOvalConnections
      + FaceLandmarker.leftEyeConnections
      + FaceLandmarker.rightEyeConnections
      + FaceLandmarker.leftEyebrowConnections
      + FaceLandmarker.rightEyebrowConnections
      + FaceLandmarker.lipsConnections
    return groups.map {
      HolisticLandmarkConnection(start: $0.start, end: $0.end)
    }
  }()

  public static let faceIrisConnections: [HolisticLandmarkConnection] = {
    let groups =
      FaceLandmarker.leftIrisConnections + FaceLandmarker.rightIrisConnections
    return groups.map {
      HolisticLandmarkConnection(start: $0.start, end: $0.end)
    }
  }()
}

/// Pure geometric projection helpers for aligning normalized landmarks with SwiftUI views.
public enum HolisticGeometry {
  /// Returns the rendered rectangle of an image displayed with `.scaledToFit()` in `containerSize`.
  public static func aspectFitRect(for imageSize: CGSize, in containerSize: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0,
      containerSize.width > 0, containerSize.height > 0
    else {
      return .zero
    }
    let scale = min(
      containerSize.width / imageSize.width,
      containerSize.height / imageSize.height
    )
    let width = imageSize.width * scale
    let height = imageSize.height * scale
    return CGRect(
      x: (containerSize.width - width) * 0.5,
      y: (containerSize.height - height) * 0.5,
      width: width,
      height: height
    )
  }

  /// Returns the rendered rectangle of an image/video displayed with `.scaledToFill()` in `containerSize`.
  public static func aspectFillRect(for imageSize: CGSize, in containerSize: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0,
      containerSize.width > 0, containerSize.height > 0
    else {
      return .zero
    }
    let scale = max(
      containerSize.width / imageSize.width,
      containerSize.height / imageSize.height
    )
    let width = imageSize.width * scale
    let height = imageSize.height * scale
    return CGRect(
      x: (containerSize.width - width) * 0.5,
      y: (containerSize.height - height) * 0.5,
      width: width,
      height: height
    )
  }

  /// Projects a normalized `[0, 1]` landmark into pixel/point coordinates within `contentRect`.
  public static func point(
    for landmark: HolisticNormalizedLandmark,
    in contentRect: CGRect
  ) -> CGPoint {
    CGPoint(
      x: contentRect.minX + CGFloat(landmark.x) * contentRect.width,
      y: contentRect.minY + CGFloat(landmark.y) * contentRect.height
    )
  }
}

/// Errors surfaced by ``HolisticLandmarkerHelper``.
public enum HolisticLandmarkerError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case inferenceFailed(String)
  case invalidImage(String)
  case notInitialized
  case invalidRunningMode(expected: HolisticRunningModeOption, actual: HolisticRunningModeOption)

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
    case .notInitialized:
      return "Holistic Landmarker is not initialized."
    case .invalidRunningMode(let expected, let actual):
      return
        "Holistic Landmarker is configured for \(actual.displayName) mode, but \(expected.displayName) mode was requested."
    }
  }
}

// MARK: - Live Stream Result Bridge

/// Forwards `HolisticLandmarkerOptions.liveStreamResultHandler` callbacks to the sample's handler,
/// pairing each result with the metadata of the frame it belongs to.
private final class LiveStreamResultBridge: Sendable {
  private struct State: Sendable {
    var handler: (@Sendable (Result<HolisticLandmarkerOutput, HolisticLandmarkerError>) -> Void)?
    var pendingFrames: [Int: (start: ContinuousClock.Instant, imageSize: CGSize, generation: UInt64)] = [:]
    var generation: UInt64 = 0
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  func setHandler(
    _ handler: (@Sendable (Result<HolisticLandmarkerOutput, HolisticLandmarkerError>) -> Void)?
  ) {
    state.withLock { $0.handler = handler }
  }

  func recordSubmission(timestampMs: Int, imageSize: CGSize, start: ContinuousClock.Instant) {
    state.withLock { state in
      if state.pendingFrames.count > 16 {
        // Drop stale entries if frames were skipped by MediaPipe.
        let sortedKeys = state.pendingFrames.keys.sorted()
        for staleKey in sortedKeys.prefix(state.pendingFrames.count - 8) {
          state.pendingFrames.removeValue(forKey: staleKey)
        }
      }
      state.pendingFrames[timestampMs] = (start, imageSize, state.generation)
    }
  }

  func removeSubmission(timestampMs: Int) {
    state.withLock { $0.pendingFrames.removeValue(forKey: timestampMs) }
  }

  func invalidatePending() {
    state.withLock { state in
      state.generation &+= 1
      state.pendingFrames.removeAll()
    }
  }

  func didFinishDetection(
    _ outcome: Result<HolisticLandmarkerResult, Error>,
    timestampInMilliseconds: Int
  ) {
    let (handler, metadata, currentGeneration) = state.withLock { state in
      (
        state.handler,
        state.pendingFrames.removeValue(forKey: timestampInMilliseconds),
        state.generation
      )
    }
    guard let handler else { return }
    if let metadata, metadata.generation != currentGeneration {
      return
    }

    let result: HolisticLandmarkerResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      handler(.failure(.inferenceFailed(error.localizedDescription)))
      return
    }

    let elapsedMs: Double
    if let start = metadata?.start {
      elapsedMs = HolisticLandmarkerHelper.elapsedMilliseconds(since: start)
    } else {
      elapsedMs = 0
    }
    let imageSize = metadata?.imageSize ?? .zero
    let output = HolisticLandmarkerHelper.convert(
      result: result,
      imageSize: imageSize,
      timestampMs: timestampInMilliseconds,
      inferenceTimeMs: elapsedMs
    )
    handler(.success(output))
  }
}

// MARK: - Helper Actor

/// Thread-safe actor wrapper around `MediaPipeTasksVision.HolisticLandmarker`.
///
/// Runs model loading and landmark detection off the main actor across `IMAGE`, `VIDEO`, and
/// `LIVE_STREAM` running modes, and surfaces explicit delegate errors without silently falling
/// back from GPU to CPU.
public actor HolisticLandmarkerHelper {
  private let locator: SampleModelLocator
  private var landmarker: HolisticLandmarker?
  private var activeConfiguration: HolisticLandmarkerConfiguration?
  private var activeModelPath: String?
  private var hasExecutedImageInference: Bool = false
  private let liveStreamBridge = LiveStreamResultBridge()

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Registers a callback invoked on live-stream detection completion.
  public func setLiveStreamHandler(
    _ handler: (@Sendable (Result<HolisticLandmarkerOutput, HolisticLandmarkerError>) -> Void)?
  ) {
    liveStreamBridge.setHandler(handler)
  }

  /// Loads or reloads `HolisticLandmarker` with the requested configuration.
  ///
  /// Returns the elapsed model load duration in milliseconds.
  public func load(configuration: HolisticLandmarkerConfiguration) throws -> Double {
    landmarker = nil
    activeConfiguration = nil
    activeModelPath = nil
    hasExecutedImageInference = false
    liveStreamBridge.invalidatePending()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: configuration.model.resourceName,
        fileExtension: configuration.model.fileExtension
      )
    } catch {
      throw HolisticLandmarkerError.initializationFailed(error.localizedDescription)
    }

    let start = ContinuousClock.now
    landmarker = try makeLandmarker(configuration: configuration, modelPath: modelURL.path)
    activeConfiguration = configuration
    activeModelPath = modelURL.path
    hasExecutedImageInference = false

    return Self.elapsedMilliseconds(since: start)
  }

  private func makeLandmarker(
    configuration: HolisticLandmarkerConfiguration,
    modelPath: String
  ) throws -> HolisticLandmarker {
    var options = HolisticLandmarkerOptions()
    options.baseOptions.modelAssetPath = modelPath
    options.baseOptions.delegate = configuration.delegate.mediaPipeDelegate
    options.runningMode = configuration.runningMode.mediaPipeRunningMode
    options.minFaceDetectionConfidence = configuration.minFaceDetectionConfidence
    options.minFaceSuppressionThreshold = configuration.minFaceSuppressionThreshold
    options.minFacePresenceConfidence = configuration.minFacePresenceConfidence
    options.minPoseDetectionConfidence = configuration.minPoseDetectionConfidence
    options.minPoseSuppressionThreshold = configuration.minPoseSuppressionThreshold
    options.minPosePresenceConfidence = configuration.minPosePresenceConfidence
    options.minHandLandmarksConfidence = configuration.minHandLandmarksConfidence
    options.outputFaceBlendshapes = configuration.outputFaceBlendshapes
    options.outputPoseSegmentationMasks = configuration.outputPoseSegmentationMask

    if configuration.runningMode == .liveStream {
      // The helper owns the bridge: once it is released, results still in flight are dropped.
      options.liveStreamResultHandler = { [weak liveStreamBridge] outcome, timestampMs in
        liveStreamBridge?.didFinishDetection(outcome, timestampInMilliseconds: timestampMs)
      }
    }

    do {
      return try HolisticLandmarker(options: options)
    } catch {
      if configuration.delegate == .gpu {
        throw HolisticLandmarkerError.gpuUnsupported(error.localizedDescription)
      }
      throw HolisticLandmarkerError.initializationFailed(error.localizedDescription)
    }
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    landmarker = nil
    activeConfiguration = nil
    activeModelPath = nil
    hasExecutedImageInference = false
    liveStreamBridge.invalidatePending()
  }

  /// Runs single-image holistic landmark detection (`IMAGE` running mode).
  public func detect(image: CGImage) throws -> HolisticLandmarkerOutput {
    guard let config = activeConfiguration, let modelPath = activeModelPath else {
      throw HolisticLandmarkerError.notInitialized
    }
    guard config.runningMode == .image else {
      throw HolisticLandmarkerError.invalidRunningMode(expected: .image, actual: config.runningMode)
    }

    // MediaPipe's HolisticLandmarkerGraph retains temporal pose ROI and segmentation smoothing
    // buffers across calls even in IMAGE mode. Reinitializing for subsequent independent still
    // images prevents cross-image tracking bleed and dimension-mismatch errors.
    if hasExecutedImageInference || landmarker == nil {
      landmarker = try makeLandmarker(configuration: config, modelPath: modelPath)
    }
    guard let activeLandmarker = landmarker else {
      throw HolisticLandmarkerError.notInitialized
    }

    let upright = try Self.makeNormalizedRGBAImage(from: image)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: upright)
    } catch {
      throw HolisticLandmarkerError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    let rawResult: HolisticLandmarkerResult
    do {
      rawResult = try activeLandmarker.detect(image: mpImage)
    } catch {
      throw HolisticLandmarkerError.inferenceFailed(error.localizedDescription)
    }
    hasExecutedImageInference = true
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.convert(
      result: rawResult,
      imageSize: CGSize(width: upright.width, height: upright.height),
      timestampMs: 0,
      inferenceTimeMs: elapsedMs
    )
  }

  /// Runs holistic landmark detection on a single video frame (`VIDEO` running mode).
  ///
  /// `timestampInMilliseconds` must be strictly monotonically increasing across calls.
  public func detect(
    videoFrame image: CGImage,
    timestampInMilliseconds: Int
  ) throws -> HolisticLandmarkerOutput {
    guard let landmarker, let config = activeConfiguration else {
      throw HolisticLandmarkerError.notInitialized
    }
    guard config.runningMode == .video else {
      throw HolisticLandmarkerError.invalidRunningMode(expected: .video, actual: config.runningMode)
    }

    let upright = try Self.makeNormalizedRGBAImage(from: image)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: upright)
    } catch {
      throw HolisticLandmarkerError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    let rawResult: HolisticLandmarkerResult
    do {
      rawResult = try landmarker.detect(
        videoFrame: mpImage,
        timestampInMilliseconds: timestampInMilliseconds
      )
    } catch {
      throw HolisticLandmarkerError.inferenceFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.convert(
      result: rawResult,
      imageSize: CGSize(width: upright.width, height: upright.height),
      timestampMs: timestampInMilliseconds,
      inferenceTimeMs: elapsedMs
    )
  }

  /// Extracts frames from the video at `videoURL` at `inferenceIntervalMs` intervals and detects
  /// landmarks across the video using `VIDEO` running mode.
  public func detect(
    videoURL: URL,
    inferenceIntervalMs: Double = 200,
    maxFrames: Int = 90,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> HolisticVideoDetectionResult {
    guard let landmarker, let config = activeConfiguration else {
      throw HolisticLandmarkerError.notInitialized
    }
    guard config.runningMode == .video else {
      throw HolisticLandmarkerError.invalidRunningMode(expected: .video, actual: config.runningMode)
    }

    let videoAsset = AVURLAsset(url: videoURL)
    let duration = try await videoAsset.load(.duration)
    let durationMs = max(0, CMTimeGetSeconds(duration) * 1_000.0)
    let intervalMs = max(33.0, inferenceIntervalMs)
    let totalFrameCount = max(1, min(maxFrames, Int(ceil(durationMs / intervalMs))))

    let generator = AVAssetImageGenerator(asset: videoAsset)
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 25)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 25)
    generator.appliesPreferredTrackTransform = true

    var frames: [HolisticLandmarkerOutput] = []
    frames.reserveCapacity(totalFrameCount)
    var videoSize = CGSize.zero
    var totalInferenceMs = 0.0

    for frameIndex in 0..<totalFrameCount {
      try Task.checkCancellation()
      let timestampMs = Int((Double(frameIndex) * intervalMs).rounded())
      let cmTime = CMTime(value: Int64(timestampMs), timescale: 1_000)

      let cgImage: CGImage
      do {
        cgImage = try await generator.image(at: cmTime).image
      } catch {
        if frames.isEmpty {
          throw HolisticLandmarkerError.invalidImage(
            "Unable to decode video frame: \(error.localizedDescription)"
          )
        }
        break
      }

      let upright = try Self.makeNormalizedRGBAImage(from: cgImage)
      let uprightSize = CGSize(width: upright.width, height: upright.height)
      videoSize = uprightSize

      let mpImage: MPImage
      do {
        mpImage = try MPImage(cgImage: upright)
      } catch {
        throw HolisticLandmarkerError.invalidImage(error.localizedDescription)
      }

      let start = ContinuousClock.now
      let rawResult: HolisticLandmarkerResult
      do {
        rawResult = try landmarker.detect(
          videoFrame: mpImage,
          timestampInMilliseconds: timestampMs
        )
      } catch {
        throw HolisticLandmarkerError.inferenceFailed(error.localizedDescription)
      }
      let elapsedMs = Self.elapsedMilliseconds(since: start)
      totalInferenceMs += elapsedMs

      frames.append(
        Self.convert(
          result: rawResult,
          imageSize: uprightSize,
          timestampMs: timestampMs,
          inferenceTimeMs: elapsedMs
        )
      )
      onProgress?(frameIndex + 1, totalFrameCount)
    }

    let averageMs = frames.isEmpty ? 0 : totalInferenceMs / Double(frames.count)
    return HolisticVideoDetectionResult(
      frames: frames,
      videoSize: videoSize,
      frameIntervalMs: intervalMs,
      averageInferenceTimeMs: averageMs
    )
  }

  /// Submits a still `CGImage` asynchronously in `LIVE_STREAM` running mode.
  public func detectAsync(
    image: CGImage,
    timestampInMilliseconds: Int
  ) throws {
    guard let landmarker, let config = activeConfiguration else {
      throw HolisticLandmarkerError.notInitialized
    }
    guard config.runningMode == .liveStream else {
      throw HolisticLandmarkerError.invalidRunningMode(
        expected: .liveStream,
        actual: config.runningMode
      )
    }

    let upright = try Self.makeNormalizedRGBAImage(from: image)
    let uprightSize = CGSize(width: upright.width, height: upright.height)
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: upright)
    } catch {
      throw HolisticLandmarkerError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    liveStreamBridge.recordSubmission(
      timestampMs: timestampInMilliseconds,
      imageSize: uprightSize,
      start: start
    )
    do {
      try landmarker.detectAsync(
        image: mpImage,
        timestampInMilliseconds: timestampInMilliseconds
      )
    } catch {
      liveStreamBridge.removeSubmission(timestampMs: timestampInMilliseconds)
      throw HolisticLandmarkerError.inferenceFailed(error.localizedDescription)
    }
  }

  /// Submits a live camera `CVPixelBuffer` (`kCVPixelFormatType_32BGRA`) asynchronously in
  /// `LIVE_STREAM` running mode.
  public func detectAsync(
    pixelBufferBox: HolisticPixelBufferBox,
    orientation: CGImagePropertyOrientation = .up,
    timestampInMilliseconds: Int
  ) throws {
    guard let landmarker, let config = activeConfiguration else {
      throw HolisticLandmarkerError.notInitialized
    }
    guard config.runningMode == .liveStream else {
      throw HolisticLandmarkerError.invalidRunningMode(
        expected: .liveStream,
        actual: config.runningMode
      )
    }

    let pixelBuffer = pixelBufferBox.pixelBuffer
    let (mpImage, imageSize) = try Self.makeLiveStreamMPImage(
      pixelBuffer: pixelBuffer,
      orientation: orientation,
      maxDimension: 512
    )

    let start = ContinuousClock.now
    liveStreamBridge.recordSubmission(
      timestampMs: timestampInMilliseconds,
      imageSize: imageSize,
      start: start
    )
    do {
      try landmarker.detectAsync(
        image: mpImage,
        timestampInMilliseconds: timestampInMilliseconds
      )
    } catch {
      liveStreamBridge.removeSubmission(timestampMs: timestampInMilliseconds)
      throw HolisticLandmarkerError.inferenceFailed(error.localizedDescription)
    }
  }

  // MARK: - Internal Conversion Helpers

  /// Renders any `CGImage` into a standard 8-bit sRGB RGBA `CGImage` capped at 2048px on its
  /// longest edge so MediaPipe `MPImage(cgImage:)` always succeeds cleanly.
  private static func makeNormalizedRGBAImage(from image: CGImage) throws -> CGImage {
    guard image.width > 0, image.height > 0 else {
      throw HolisticLandmarkerError.invalidImage("Image has empty dimensions.")
    }
    guard let normalized = SampleImageIO.normalizeCGImage(image, maxDimension: 2048) else {
      throw HolisticLandmarkerError.invalidImage("Could not normalize input image.")
    }
    return normalized
  }

  private nonisolated static func makeLiveStreamMPImage(
    pixelBuffer: CVPixelBuffer,
    orientation: CGImagePropertyOrientation,
    maxDimension: Int
  ) throws -> (mpImage: MPImage, imageSize: CGSize) {
    let width = CVPixelBufferGetWidth(pixelBuffer)
    let height = CVPixelBufferGetHeight(pixelBuffer)
    let orientedSize: CGSize
    switch orientation {
    case .left, .right, .leftMirrored, .rightMirrored:
      orientedSize = CGSize(width: height, height: width)
    default:
      orientedSize = CGSize(width: width, height: height)
    }

    if orientation == .up,
      CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
      max(width, height) > maxDimension,
      maxDimension > 0
    {
      let scale = Double(maxDimension) / Double(max(width, height))
      let targetWidth = max(1, Int((Double(width) * scale).rounded()))
      let targetHeight = max(1, Int((Double(height) * scale).rounded()))
      CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
      defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

      if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
        let srcStride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let dstStride = targetWidth * 4
        let byteCount = targetHeight * dstStride
        var scaledBGRA = [UInt8](repeating: 0, count: byteCount)
        var rgba = [UInt8](repeating: 0, count: byteCount)

        let vImageError: vImage_Error = scaledBGRA.withUnsafeMutableBytes { scaledRaw in
          rgba.withUnsafeMutableBytes { rgbaRaw in
            var srcBuf = vImage_Buffer(
              data: baseAddress,
              height: vImagePixelCount(height),
              width: vImagePixelCount(width),
              rowBytes: srcStride
            )
            var scaledBuf = vImage_Buffer(
              data: scaledRaw.baseAddress,
              height: vImagePixelCount(targetHeight),
              width: vImagePixelCount(targetWidth),
              rowBytes: dstStride
            )
            let scaleStatus = vImageScale_ARGB8888(
              &srcBuf,
              &scaledBuf,
              nil,
              vImage_Flags(kvImageNoFlags)
            )
            guard scaleStatus == kvImageNoError else { return scaleStatus }

            var rgbaBuf = vImage_Buffer(
              data: rgbaRaw.baseAddress,
              height: vImagePixelCount(targetHeight),
              width: vImagePixelCount(targetWidth),
              rowBytes: dstStride
            )
            let permuteStatus = vImagePermuteChannels_ARGB8888(
              &scaledBuf,
              &rgbaBuf,
              [2, 1, 0, 3],
              vImage_Flags(kvImageNoFlags)
            )
            guard permuteStatus == kvImageNoError else { return permuteStatus }
            return vImageUnpremultiplyData_RGBA8888(
              &rgbaBuf,
              &rgbaBuf,
              vImage_Flags(kvImageNoFlags)
            )
          }
        }
        if vImageError == kvImageNoError {
          do {
            let mpImage = try MPImage(rgbaData: rgba, width: targetWidth, height: targetHeight)
            return (mpImage, CGSize(width: targetWidth, height: targetHeight))
          } catch {
            throw HolisticLandmarkerError.invalidImage(error.localizedDescription)
          }
        }
      }
    }

    do {
      let mpImage = try MPImage(
        pixelBuffer: pixelBuffer,
        orientation: mpImageOrientation(from: orientation)
      )
      return (mpImage, orientedSize)
    } catch {
      throw HolisticLandmarkerError.invalidImage(error.localizedDescription)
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

  fileprivate static func convert(
    result: HolisticLandmarkerResult,
    imageSize: CGSize,
    timestampMs: Int,
    inferenceTimeMs: Double
  ) -> HolisticLandmarkerOutput {
    let faceLandmarks = result.faceLandmarks.map(convertNormalizedLandmark)
    let poseLandmarks = result.poseLandmarks.map(convertNormalizedLandmark)
    let poseWorldLandmarks = result.poseWorldLandmarks.map(convertWorldLandmark)
    let leftHandLandmarks = result.leftHandLandmarks.map(convertNormalizedLandmark)
    let leftHandWorldLandmarks = result.leftHandWorldLandmarks.map(convertWorldLandmark)
    let rightHandLandmarks = result.rightHandLandmarks.map(convertNormalizedLandmark)
    let rightHandWorldLandmarks = result.rightHandWorldLandmarks.map(convertWorldLandmark)

    let blendshapes: [HolisticBlendshapeCategory]
    if let classifications = result.faceBlendshapes {
      blendshapes = classifications.categories.enumerated().map { offset, category in
        let rawName = category.categoryName ?? "blendshape_\(offset)"
        return HolisticBlendshapeCategory(
          index: category.index >= 0 ? category.index : offset,
          name: rawName,
          displayName: category.displayName,
          score: category.score
        )
      }
    } else {
      blendshapes = []
    }

    let mask = result.poseSegmentationMask.flatMap(convertSegmentationMask)

    return HolisticLandmarkerOutput(
      faceLandmarks: faceLandmarks,
      faceBlendshapes: blendshapes,
      poseLandmarks: poseLandmarks,
      poseWorldLandmarks: poseWorldLandmarks,
      leftHandLandmarks: leftHandLandmarks,
      leftHandWorldLandmarks: leftHandWorldLandmarks,
      rightHandLandmarks: rightHandLandmarks,
      rightHandWorldLandmarks: rightHandWorldLandmarks,
      segmentationMask: mask,
      imageSize: imageSize,
      timestampMs: timestampMs,
      inferenceTimeMs: inferenceTimeMs
    )
  }

  private static func convertNormalizedLandmark(
    _ landmark: NormalizedLandmark
  ) -> HolisticNormalizedLandmark {
    HolisticNormalizedLandmark(
      x: landmark.x,
      y: landmark.y,
      z: landmark.z,
      visibility: landmark.visibility,
      presence: landmark.presence
    )
  }

  private static func convertWorldLandmark(_ landmark: Landmark) -> HolisticWorldLandmark {
    HolisticWorldLandmark(
      x: landmark.x,
      y: landmark.y,
      z: landmark.z,
      visibility: landmark.visibility,
      presence: landmark.presence
    )
  }

  private static func convertSegmentationMask(_ mask: MPMask) -> HolisticSegmentationMask? {
    let width = mask.width
    let height = mask.height
    let totalPixels = width * height
    guard width > 0, height > 0, totalPixels > 0 else { return nil }

    var alphaBytes = [UInt8](repeating: 0, count: totalPixels)
    var foregroundCount = 0
    var sumX = 0.0
    var sumY = 0.0
    var minVal = Float.greatestFiniteMagnitude
    var maxVal = -Float.greatestFiniteMagnitude
    var nonFiniteCount = 0
    let invW = 1.0 / Double(width)
    let invH = 1.0 / Double(height)

    switch mask.dataType {
    case .float32:
      let elements = mask.float32Elements
      alphaBytes.withUnsafeMutableBufferPointer { alphaPtr in
        for y in 0..<height {
          let rowOffset = y * width
          let normY = (Double(y) + 0.5) * invH
          for x in 0..<width {
            let index = rowOffset + x
            let raw = elements[index]
            let value: Float
            if raw.isFinite {
              if raw < minVal { minVal = raw }
              if raw > maxVal { maxVal = raw }
              value = max(0.0, min(1.0, raw))
            } else {
              nonFiniteCount += 1
              value = 0.0
            }
            alphaPtr[index] = UInt8((value * 255.0).rounded())
            if value >= 0.5 {
              foregroundCount += 1
              sumX += (Double(x) + 0.5) * invW
              sumY += normY
            }
          }
        }
      }
    case .uInt8:
      let elements = mask.uint8Elements
      alphaBytes.withUnsafeMutableBufferPointer { alphaPtr in
        for y in 0..<height {
          let rowOffset = y * width
          let normY = (Double(y) + 0.5) * invH
          for x in 0..<width {
            let index = rowOffset + x
            let value = elements[index]
            let normalized = Float(value) / 255.0
            if normalized < minVal { minVal = normalized }
            if normalized > maxVal { maxVal = normalized }
            alphaPtr[index] = value
            if value >= 128 {
              foregroundCount += 1
              sumX += (Double(x) + 0.5) * invW
              sumY += normY
            }
          }
        }
      }
    @unknown default:
      return nil
    }

    let fraction = Double(foregroundCount) / Double(totalPixels)
    let centroidX = foregroundCount > 0 ? sumX / Double(foregroundCount) : 0.0
    let centroidY = foregroundCount > 0 ? sumY / Double(foregroundCount) : 0.0
    let resolvedMin = minVal == Float.greatestFiniteMagnitude ? 0.0 : minVal
    let resolvedMax = maxVal == -Float.greatestFiniteMagnitude ? 0.0 : maxVal

    return HolisticSegmentationMask(
      width: width,
      height: height,
      channels: 1,
      minConfidence: resolvedMin,
      maxConfidence: resolvedMax,
      nonFiniteCount: nonFiniteCount,
      alphaBytes: alphaBytes,
      foregroundFraction: fraction,
      centroidX: centroidX,
      centroidY: centroidY
    )
  }

  fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
