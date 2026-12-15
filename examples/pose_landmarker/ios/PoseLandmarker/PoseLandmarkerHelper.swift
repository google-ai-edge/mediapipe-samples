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

// MARK: - Model & Delegate Options

/// Available MediaPipe Pose Landmarker model variants.
public enum PoseLandmarkerModelOption: String, CaseIterable, Identifiable, Hashable, Sendable {
  case lite = "pose_landmarker_lite"
  case full = "pose_landmarker_full"
  case heavy = "pose_landmarker_heavy"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .lite: return "Lite"
    case .full: return "Full"
    case .heavy: return "Heavy"
    }
  }

  public var fullName: String {
    switch self {
    case .lite: return "Pose Landmarker Lite"
    case .full: return "Pose Landmarker Full"
    case .heavy: return "Pose Landmarker Heavy"
    }
  }

  public var summary: String {
    switch self {
    case .lite: return "Fastest model for low-latency tracking"
    case .full: return "Balanced accuracy and real-time speed"
    case .heavy: return "Highest landmark precision for complex poses"
    }
  }

  public var resourceName: String { rawValue }
  public var fileExtension: String { "task" }
  public var assetFilename: String { "\(resourceName).\(fileExtension)" }

  /// Whether GPU (Metal) acceleration is validated and exposed in the interactive UI.
  /// Programmatic `PoseLandmarkerConfiguration(delegate: .gpu)` remains available for validation
  /// harnesses even if a model is CPU-only in the UI.
  public var supportsGpuInUI: Bool {
    true
  }
}

/// Hardware execution delegate options exposed by `MediaPipeTasksVision`.
public enum PoseLandmarkerDelegateOption: String, CaseIterable, Identifiable, Hashable, Sendable {
  case cpu
  case gpu

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU (Metal)"
    }
  }

  public var shortName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU"
    }
  }

  fileprivate var mpDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Running mode for MediaPipe `PoseLandmarker`.
public enum PoseLandmarkerRunningMode: String, CaseIterable, Identifiable, Hashable, Sendable {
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

/// Immutable configuration passed to ``PoseLandmarkerHelper/load(configuration:liveStreamHandler:)``.
public struct PoseLandmarkerConfiguration: Equatable, Hashable, Sendable {
  public static let minPoses = 1
  public static let maxPoses = 4
  public static let defaultConfidence: Float = 0.5

  public let model: PoseLandmarkerModelOption
  public let delegate: PoseLandmarkerDelegateOption
  public let runningMode: PoseLandmarkerRunningMode
  public let numPoses: Int
  public let minPoseDetectionConfidence: Float
  public let minPosePresenceConfidence: Float
  public let minTrackingConfidence: Float
  public let outputSegmentationMasks: Bool

  public init(
    model: PoseLandmarkerModelOption = .full,
    delegate: PoseLandmarkerDelegateOption = .cpu,
    runningMode: PoseLandmarkerRunningMode = .image,
    numPoses: Int = 1,
    minPoseDetectionConfidence: Float = defaultConfidence,
    minPosePresenceConfidence: Float = defaultConfidence,
    minTrackingConfidence: Float = defaultConfidence,
    outputSegmentationMasks: Bool = false
  ) {
    self.model = model
    self.delegate = delegate
    self.runningMode = runningMode
    self.numPoses = min(max(numPoses, Self.minPoses), Self.maxPoses)
    self.minPoseDetectionConfidence = min(max(minPoseDetectionConfidence, 0.0), 1.0)
    self.minPosePresenceConfidence = min(max(minPosePresenceConfidence, 0.0), 1.0)
    self.minTrackingConfidence = min(max(minTrackingConfidence, 0.0), 1.0)
    self.outputSegmentationMasks = outputSegmentationMasks
  }
}

// MARK: - Anatomical Structure & Results

/// High-level anatomical group used for color-coded skeleton visualization and visibility telemetry.
public enum PoseBodyRegion: String, CaseIterable, Identifiable, Hashable, Sendable {
  case face
  case torso
  case leftArm
  case rightArm
  case leftLeg
  case rightLeg

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .face: return "Face"
    case .torso: return "Torso"
    case .leftArm: return "Left Arm"
    case .rightArm: return "Right Arm"
    case .leftLeg: return "Left Leg"
    case .rightLeg: return "Right Leg"
    }
  }

  /// Anatomical region for each of the 33 MediaPipe Pose landmark indices.
  public static func region(forLandmarkIndex index: Int) -> PoseBodyRegion {
    switch index {
    case 0...10:
      return .face
    case 11, 12, 23, 24:
      return .torso
    case 13, 15, 17, 19, 21:
      return .leftArm
    case 14, 16, 18, 20, 22:
      return .rightArm
    case 25, 27, 29, 31:
      return .leftLeg
    case 26, 28, 30, 32:
      return .rightLeg
    default:
      return .torso
    }
  }
}

/// A skeleton edge connecting two pose landmark indices.
public struct PoseConnection: Equatable, Hashable, Sendable {
  public let start: Int
  public let end: Int
  public let region: PoseBodyRegion

  public init(start: Int, end: Int, region: PoseBodyRegion) {
    self.start = start
    self.end = end
    self.region = region
  }

  /// Canonical 35 connections across MediaPipe's 33 pose landmarks.
  public static let canonicalConnections: [PoseConnection] = [
    // Face
    PoseConnection(start: 0, end: 1, region: .face),
    PoseConnection(start: 1, end: 2, region: .face),
    PoseConnection(start: 2, end: 3, region: .face),
    PoseConnection(start: 3, end: 7, region: .face),
    PoseConnection(start: 0, end: 4, region: .face),
    PoseConnection(start: 4, end: 5, region: .face),
    PoseConnection(start: 5, end: 6, region: .face),
    PoseConnection(start: 6, end: 8, region: .face),
    PoseConnection(start: 9, end: 10, region: .face),
    // Torso
    PoseConnection(start: 11, end: 12, region: .torso),
    PoseConnection(start: 11, end: 23, region: .torso),
    PoseConnection(start: 12, end: 24, region: .torso),
    PoseConnection(start: 23, end: 24, region: .torso),
    // Left Arm & Hand
    PoseConnection(start: 11, end: 13, region: .leftArm),
    PoseConnection(start: 13, end: 15, region: .leftArm),
    PoseConnection(start: 15, end: 17, region: .leftArm),
    PoseConnection(start: 15, end: 19, region: .leftArm),
    PoseConnection(start: 15, end: 21, region: .leftArm),
    PoseConnection(start: 17, end: 19, region: .leftArm),
    // Right Arm & Hand
    PoseConnection(start: 12, end: 14, region: .rightArm),
    PoseConnection(start: 14, end: 16, region: .rightArm),
    PoseConnection(start: 16, end: 18, region: .rightArm),
    PoseConnection(start: 16, end: 20, region: .rightArm),
    PoseConnection(start: 16, end: 22, region: .rightArm),
    PoseConnection(start: 18, end: 20, region: .rightArm),
    // Left Leg & Foot
    PoseConnection(start: 23, end: 25, region: .leftLeg),
    PoseConnection(start: 25, end: 27, region: .leftLeg),
    PoseConnection(start: 27, end: 29, region: .leftLeg),
    PoseConnection(start: 27, end: 31, region: .leftLeg),
    PoseConnection(start: 29, end: 31, region: .leftLeg),
    // Right Leg & Foot
    PoseConnection(start: 24, end: 26, region: .rightLeg),
    PoseConnection(start: 26, end: 28, region: .rightLeg),
    PoseConnection(start: 28, end: 30, region: .rightLeg),
    PoseConnection(start: 28, end: 32, region: .rightLeg),
    PoseConnection(start: 30, end: 32, region: .rightLeg),
  ]
}

/// A single normalized 3D pose landmark in image coordinates (`x, y` in `[0, 1]`).
public struct PoseLandmarkPoint: Equatable, Hashable, Sendable {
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

  public var region: PoseBodyRegion {
    PoseBodyRegion.region(forLandmarkIndex: index)
  }

  public var effectiveVisibility: Float {
    visibility ?? 1.0
  }
}

/// A single 3D pose landmark in real-world meters centered at the hips.
public struct PoseWorldLandmarkPoint: Equatable, Hashable, Sendable {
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

/// Extracted pose segmentation mask metrics and premultiplied RGBA8 overlay buffer.
public struct PoseSegmentationMask: Equatable, Sendable {
  public let width: Int
  public let height: Int
  public let channels: Int
  public let minConfidence: Float
  public let maxConfidence: Float
  public let nonFiniteCount: Int
  /// Fraction of mask pixels above the 0.5 foreground threshold, in `[0, 1]`.
  public let foregroundFraction: Double
  /// Normalized X centroid of foreground pixels, in `[0, 1]`.
  public let centroidX: Double
  /// Normalized Y centroid of foreground pixels, in `[0, 1]`.
  public let centroidY: Double
  /// Premultiplied RGBA8 pixels tinted for direct SwiftUI overlay rendering.
  public let rgbaData: Data

  public init(
    width: Int,
    height: Int,
    channels: Int = 1,
    minConfidence: Float = 0.0,
    maxConfidence: Float = 1.0,
    nonFiniteCount: Int = 0,
    foregroundFraction: Double,
    centroidX: Double,
    centroidY: Double,
    rgbaData: Data
  ) {
    self.width = width
    self.height = height
    self.channels = channels
    self.minConfidence = minConfidence
    self.maxConfidence = maxConfidence
    self.nonFiniteCount = nonFiniteCount
    self.foregroundFraction = foregroundFraction
    self.centroidX = centroidX
    self.centroidY = centroidY
    self.rgbaData = rgbaData
  }

  /// Creates a `CGImage` from the premultiplied RGBA8 mask buffer.
  public func makeOverlayImage() -> CGImage? {
    guard width > 0, height > 0, rgbaData.count == width * height * 4 else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let provider = CGDataProvider(data: rgbaData as CFData) else { return nil }
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent
    )
  }
}

/// Summary of a single detected person's 33 landmarks, world coordinates, and optional mask.
public struct DetectedPose: Identifiable, Equatable, Sendable {
  public let id: Int
  public let landmarks: [PoseLandmarkPoint]
  public let worldLandmarks: [PoseWorldLandmarkPoint]
  public let segmentationMask: PoseSegmentationMask?

  public init(
    id: Int,
    landmarks: [PoseLandmarkPoint],
    worldLandmarks: [PoseWorldLandmarkPoint] = [],
    segmentationMask: PoseSegmentationMask? = nil
  ) {
    self.id = id
    self.landmarks = landmarks
    self.worldLandmarks = worldLandmarks
    self.segmentationMask = segmentationMask
  }

  /// Mean landmark visibility score in `[0, 1]`.
  public var averageVisibility: Float {
    guard !landmarks.isEmpty else { return 0 }
    let total = landmarks.reduce(Float(0)) { $0 + $1.effectiveVisibility }
    return total / Float(landmarks.count)
  }

  /// Number of landmarks with visibility >= 0.5.
  public var visibleLandmarkCount: Int {
    landmarks.filter { $0.effectiveVisibility >= 0.5 }.count
  }

  /// Average visibility for a specific subset of landmark indices.
  public func averageVisibility(forIndices indices: [Int]) -> Float {
    let matching = indices.compactMap { idx -> Float? in
      guard idx >= 0, idx < landmarks.count else { return nil }
      return landmarks[idx].effectiveVisibility
    }
    guard !matching.isEmpty else { return 0 }
    return matching.reduce(0, +) / Float(matching.count)
  }
}

/// Complete output of a single Pose Landmarker inference call.
public struct PoseLandmarkerDetectionResult: Equatable, Sendable {
  public let poses: [DetectedPose]
  public let inferenceTimeMs: Double
  public let imageSize: CGSize
  public let timestampMs: Int
  public let model: PoseLandmarkerModelOption
  public let delegate: PoseLandmarkerDelegateOption
  public let runningMode: PoseLandmarkerRunningMode

  public init(
    poses: [DetectedPose],
    inferenceTimeMs: Double,
    imageSize: CGSize,
    timestampMs: Int = 0,
    model: PoseLandmarkerModelOption,
    delegate: PoseLandmarkerDelegateOption,
    runningMode: PoseLandmarkerRunningMode
  ) {
    self.poses = poses
    self.inferenceTimeMs = inferenceTimeMs
    self.imageSize = imageSize
    self.timestampMs = timestampMs
    self.model = model
    self.delegate = delegate
    self.runningMode = runningMode
  }

  public var totalLandmarkCount: Int {
    poses.reduce(0) { $0 + $1.landmarks.count }
  }

  public var totalVisibleLandmarkCount: Int {
    poses.reduce(0) { $0 + $1.visibleLandmarkCount }
  }

  public var combinedMaskCoverageFraction: Double? {
    let masks = poses.compactMap(\.segmentationMask)
    guard !masks.isEmpty else { return nil }
    return min(masks.reduce(0.0) { $0 + $1.foregroundFraction }, 1.0)
  }
}

/// Aggregated result of running Pose Landmarker across sampled frames of a video asset.
public struct PoseLandmarkerVideoResult: Equatable, Sendable {
  public let frameResults: [PoseLandmarkerDetectionResult]
  public let videoSize: CGSize
  public let durationMs: Double
  public let frameIntervalMs: Double
  public let averageInferenceTimeMs: Double

  public init(
    frameResults: [PoseLandmarkerDetectionResult],
    videoSize: CGSize,
    durationMs: Double,
    frameIntervalMs: Double,
    averageInferenceTimeMs: Double
  ) {
    self.frameResults = frameResults
    self.videoSize = videoSize
    self.durationMs = durationMs
    self.frameIntervalMs = frameIntervalMs
    self.averageInferenceTimeMs = averageInferenceTimeMs
  }
}

// MARK: - Errors

/// Typed errors surfaced by ``PoseLandmarkerHelper`` without silent GPU-to-CPU fallback.
public enum PoseLandmarkerError: LocalizedError, Equatable, Sendable {
  case modelAssetUnavailable(SampleModelError)
  case initializationFailed(String, isGpuError: Bool)
  case notInitialized
  case invalidImage
  case modeMismatch(expected: PoseLandmarkerRunningMode, actual: PoseLandmarkerRunningMode)
  case detectionFailed(String, isGpuError: Bool)
  case videoLoadFailed(String)

  public var isGpuError: Bool {
    switch self {
    case .initializationFailed(_, let isGpu), .detectionFailed(_, let isGpu):
      return isGpu
    default:
      return false
    }
  }

  public var errorDescription: String? {
    switch self {
    case .modelAssetUnavailable(let err):
      return err.localizedDescription
    case .initializationFailed(let message, let isGpu):
      return isGpu
        ? "GPU initialization failed: \(message)"
        : "Pose Landmarker initialization failed: \(message)"
    case .notInitialized:
      return "Pose Landmarker is not initialized."
    case .invalidImage:
      return "Could not convert the input image for MediaPipe Pose Landmarker."
    case .modeMismatch(let expected, let actual):
      return "Pose Landmarker is configured for \(actual.displayName) mode, expected \(expected.displayName)."
    case .detectionFailed(let message, let isGpu):
      return isGpu
        ? "GPU pose detection failed: \(message)"
        : "Pose detection failed: \(message)"
    case .videoLoadFailed(let message):
      return "Could not process video: \(message)"
    }
  }
}

// MARK: - Live Stream Infrastructure

/// Forwards `PoseLandmarkerOptions.liveStreamResultHandler` callbacks to the sample's handler,
/// pairing each result with the metadata of the frame it belongs to.
private final class LiveStreamResultBridge: @unchecked Sendable {
  private let lock = NSLock()
  private let configuration: PoseLandmarkerConfiguration
  private var handler: (@Sendable (Result<PoseLandmarkerDetectionResult, PoseLandmarkerError>) -> Void)?
  private var inFlightMetadata: [Int: (startTime: CFAbsoluteTime, imageSize: CGSize)] = [:]

  init(
    configuration: PoseLandmarkerConfiguration,
    handler: @escaping @Sendable (Result<PoseLandmarkerDetectionResult, PoseLandmarkerError>) -> Void
  ) {
    self.configuration = configuration
    self.handler = handler
  }

  func recordSubmission(timestampMs: Int, imageSize: CGSize) {
    lock.lock()
    inFlightMetadata[timestampMs] = (CFAbsoluteTimeGetCurrent(), imageSize)
    if inFlightMetadata.count > 16 {
      let cutoff = timestampMs - 5_000
      inFlightMetadata = inFlightMetadata.filter { $0.key >= cutoff }
    }
    lock.unlock()
  }

  func removeSubmission(timestampMs: Int) {
    lock.lock()
    inFlightMetadata.removeValue(forKey: timestampMs)
    lock.unlock()
  }

  func invalidate() {
    lock.lock()
    handler = nil
    inFlightMetadata.removeAll()
    lock.unlock()
  }

  func didFinishDetection(
    _ outcome: Result<PoseLandmarkerResult, any Error>,
    timestampInMilliseconds: Int
  ) {
    let now = CFAbsoluteTimeGetCurrent()
    lock.lock()
    let currentHandler = handler
    let metadata = inFlightMetadata.removeValue(forKey: timestampInMilliseconds)
    lock.unlock()

    guard let currentHandler else { return }

    let result: PoseLandmarkerResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      currentHandler(
        .failure(
          .detectionFailed(
            error.localizedDescription,
            isGpuError: configuration.delegate == .gpu
          )
        )
      )
      return
    }

    let elapsedMs = metadata.map { max(0, (now - $0.startTime) * 1000.0) } ?? 0
    let imageSize = metadata?.imageSize ?? .zero
    let converted = PoseLandmarkerHelper.convertResult(
      result,
      inferenceTimeMs: elapsedMs,
      imageSize: imageSize,
      timestampMs: timestampInMilliseconds,
      configuration: configuration
    )
    currentHandler(.success(converted))
  }
}

private final class LiveStreamSlot: @unchecked Sendable {
  private let lock = NSLock()
  private var landmarker: PoseLandmarker?
  private var bridge: LiveStreamResultBridge?
  private var configuration: PoseLandmarkerConfiguration?
  private var generation: UInt64 = 0

  func set(
    landmarker: PoseLandmarker?,
    bridge: LiveStreamResultBridge?,
    configuration: PoseLandmarkerConfiguration?
  ) {
    lock.lock()
    generation &+= 1
    self.landmarker = landmarker
    self.bridge = bridge
    self.configuration = configuration
    lock.unlock()
  }

  func submit(
    sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation,
    timestampMs: Int
  ) throws {
    lock.lock()
    let activeLandmarker = landmarker
    let activeBridge = bridge
    let activeConfig = configuration
    let capturedGeneration = generation
    lock.unlock()

    guard let activeLandmarker, let activeBridge, let activeConfig else {
      throw PoseLandmarkerError.notInitialized
    }
    guard activeConfig.runningMode == .liveStream else {
      throw PoseLandmarkerError.modeMismatch(
        expected: .liveStream,
        actual: activeConfig.runningMode
      )
    }

    let (mpImage, imageSize) = try PoseLandmarkerHelper.makeLiveStreamMPImage(
      sampleBuffer: sampleBuffer,
      orientation: orientation,
      maxDimension: 512
    )

    lock.lock()
    let isCurrent = generation == capturedGeneration
    lock.unlock()
    guard isCurrent else {
      throw PoseLandmarkerError.notInitialized
    }

    activeBridge.recordSubmission(timestampMs: timestampMs, imageSize: imageSize)
    do {
      try activeLandmarker.detectAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      activeBridge.removeSubmission(timestampMs: timestampMs)
      throw PoseLandmarkerError.detectionFailed(
        error.localizedDescription,
        isGpuError: activeConfig.delegate == .gpu
      )
    }
  }
}

// MARK: - Helper Actor

/// Thread-safe Swift `actor` wrapping MediaPipe's `PoseLandmarker` off the main thread.
///
/// `MediaPipeTasksVision` is imported privately so hosted XCTest targets never link it directly
/// and never hit duplicate static C++ calculator registrations.
public actor PoseLandmarkerHelper {
  private let locator: SampleModelLocator
  private var poseLandmarker: PoseLandmarker?
  private var liveStreamBridge: LiveStreamResultBridge?
  private var loadedConfiguration: PoseLandmarkerConfiguration?
  private let liveStreamSlot = LiveStreamSlot()

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Exposes MediaPipe's built-in `PoseLandmarker.poseLandmarks` connection index pairs so tests
  /// can verify parity with ``PoseConnection/canonicalConnections``.
  public static var sdkConnectionPairs: [(start: Int, end: Int)] {
    PoseLandmarker.poseLandmarks.map { (start: $0.start, end: $0.end) }
  }

  /// Currently loaded configuration, if initialized.
  public var currentConfiguration: PoseLandmarkerConfiguration? {
    loadedConfiguration
  }

  /// Initializes or reinitializes `PoseLandmarker` for the requested configuration.
  /// - Returns: Initialization time in milliseconds.
  @discardableResult
  public func load(
    configuration: PoseLandmarkerConfiguration,
    liveStreamHandler: (
      @Sendable (Result<PoseLandmarkerDetectionResult, PoseLandmarkerError>) -> Void
    )? = nil
  ) throws -> Double {
    close()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: configuration.model.resourceName,
        fileExtension: configuration.model.fileExtension
      )
    } catch let error as SampleModelError {
      throw PoseLandmarkerError.modelAssetUnavailable(error)
    } catch {
      throw PoseLandmarkerError.initializationFailed(
        error.localizedDescription,
        isGpuError: false
      )
    }

    var options = PoseLandmarkerOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = configuration.delegate.mpDelegate
    options.runningMode = configuration.runningMode.mpRunningMode
    options.numPoses = configuration.numPoses
    options.minPoseDetectionConfidence = configuration.minPoseDetectionConfidence
    options.minPosePresenceConfidence = configuration.minPosePresenceConfidence
    options.minTrackingConfidence = configuration.minTrackingConfidence
    options.outputSegmentationMasks = configuration.outputSegmentationMasks

    var bridge: LiveStreamResultBridge?
    if configuration.runningMode == .liveStream {
      let liveBridge = LiveStreamResultBridge(
        configuration: configuration,
        handler: liveStreamHandler ?? { _ in }
      )
      // The helper owns the bridge: once it is released, results still in flight are dropped.
      options.liveStreamResultHandler = { [weak liveBridge] outcome, timestampInMilliseconds in
        liveBridge?.didFinishDetection(outcome, timestampInMilliseconds: timestampInMilliseconds)
      }
      bridge = liveBridge
    }

    let start = CFAbsoluteTimeGetCurrent()
    let landmarker: PoseLandmarker
    do {
      landmarker = try PoseLandmarker(options: options)
    } catch {
      throw PoseLandmarkerError.initializationFailed(
        error.localizedDescription,
        isGpuError: configuration.delegate == .gpu
      )
    }
    let loadTimeMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

    self.poseLandmarker = landmarker
    self.liveStreamBridge = bridge
    self.loadedConfiguration = configuration
    if configuration.runningMode == .liveStream {
      liveStreamSlot.set(landmarker: landmarker, bridge: bridge, configuration: configuration)
    }
    return loadTimeMs
  }

  /// Releases the underlying MediaPipe task and clears any live stream state.
  public func close() {
    liveStreamSlot.set(landmarker: nil, bridge: nil, configuration: nil)
    liveStreamBridge?.invalidate()
    poseLandmarker = nil
    liveStreamBridge = nil
    loadedConfiguration = nil
  }

  /// Runs pose landmarking on a single still image (requires `.image` running mode).
  public func detect(image: CGImage) throws -> PoseLandmarkerDetectionResult {
    guard let poseLandmarker, let config = loadedConfiguration else {
      throw PoseLandmarkerError.notInitialized
    }
    guard config.runningMode == .image else {
      throw PoseLandmarkerError.modeMismatch(expected: .image, actual: config.runningMode)
    }

    let preparedImage = Self.normalizedRGBAImage(from: image) ?? image
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: preparedImage)
    } catch {
      throw PoseLandmarkerError.invalidImage
    }

    let start = CFAbsoluteTimeGetCurrent()
    let result: PoseLandmarkerResult
    do {
      result = try poseLandmarker.detect(image: mpImage)
    } catch {
      throw PoseLandmarkerError.detectionFailed(
        error.localizedDescription,
        isGpuError: config.delegate == .gpu
      )
    }
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

    return Self.convertResult(
      result,
      inferenceTimeMs: elapsedMs,
      imageSize: CGSize(width: preparedImage.width, height: preparedImage.height),
      timestampMs: 0,
      configuration: config
    )
  }

  /// Runs pose landmarking on a single video frame with a monotonically increasing timestamp
  /// (requires `.video` running mode).
  public func detectVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) throws -> PoseLandmarkerDetectionResult {
    guard let poseLandmarker, let config = loadedConfiguration else {
      throw PoseLandmarkerError.notInitialized
    }
    guard config.runningMode == .video else {
      throw PoseLandmarkerError.modeMismatch(expected: .video, actual: config.runningMode)
    }

    let preparedImage = Self.normalizedRGBAImage(from: image) ?? image
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: preparedImage)
    } catch {
      throw PoseLandmarkerError.invalidImage
    }

    let start = CFAbsoluteTimeGetCurrent()
    let result: PoseLandmarkerResult
    do {
      result = try poseLandmarker.detect(
        videoFrame: mpImage,
        timestampInMilliseconds: timestampMs
      )
    } catch {
      throw PoseLandmarkerError.detectionFailed(
        error.localizedDescription,
        isGpuError: config.delegate == .gpu
      )
    }
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

    return Self.convertResult(
      result,
      inferenceTimeMs: elapsedMs,
      imageSize: CGSize(width: preparedImage.width, height: preparedImage.height),
      timestampMs: timestampMs,
      configuration: config
    )
  }

  /// Samples frames from a local video URL and runs `.video` mode pose landmarking across them.
  public func detectVideo(
    at url: URL,
    frameIntervalMs: Double = 250,
    maxFrames: Int = 60,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> PoseLandmarkerVideoResult {
    guard let config = loadedConfiguration else {
      throw PoseLandmarkerError.notInitialized
    }
    guard config.runningMode == .video else {
      throw PoseLandmarkerError.modeMismatch(expected: .video, actual: config.runningMode)
    }

    let asset = AVURLAsset(url: url)
    let durationCMTime: CMTime
    do {
      durationCMTime = try await asset.load(.duration)
    } catch {
      throw PoseLandmarkerError.videoLoadFailed(error.localizedDescription)
    }

    let durationSeconds = CMTimeGetSeconds(durationCMTime)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      throw PoseLandmarkerError.videoLoadFailed("Video has zero duration.")
    }

    let durationMs = durationSeconds * 1000.0
    let clampedInterval = max(50.0, frameIntervalMs)
    let rawCount = max(1, Int(floor(durationMs / clampedInterval)) + 1)
    let frameCount = min(rawCount, max(1, maxFrames))
    let effectiveIntervalMs =
      frameCount > 1 ? max(clampedInterval, durationMs / Double(frameCount)) : clampedInterval

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)

    var results: [PoseLandmarkerDetectionResult] = []
    results.reserveCapacity(frameCount)
    var videoSize: CGSize = .zero
    var totalInferenceMs: Double = 0

    for frameIndex in 0..<frameCount {
      try Task.checkCancellation()
      let timestampMs = Int((Double(frameIndex) * effectiveIntervalMs).rounded())
      let cmTime = CMTime(value: Int64(timestampMs), timescale: 1000)
      let cgImage: CGImage
      do {
        let generated = try await generator.image(at: cmTime)
        cgImage = generated.image
      } catch {
        if results.isEmpty {
          throw PoseLandmarkerError.videoLoadFailed(error.localizedDescription)
        }
        break
      }

      videoSize = CGSize(width: cgImage.width, height: cgImage.height)
      let frameResult = try detectVideoFrame(image: cgImage, timestampMs: timestampMs)
      results.append(frameResult)
      totalInferenceMs += frameResult.inferenceTimeMs
      onProgress?(frameIndex + 1, frameCount)
    }

    guard !results.isEmpty else {
      throw PoseLandmarkerError.videoLoadFailed("No decodable frames found in video.")
    }

    return PoseLandmarkerVideoResult(
      frameResults: results,
      videoSize: videoSize,
      durationMs: durationMs,
      frameIntervalMs: effectiveIntervalMs,
      averageInferenceTimeMs: totalInferenceMs / Double(results.count)
    )
  }

  /// Submits a `CGImage` asynchronously in `.liveStream` mode (useful for programmatic and test
  /// verification of the live stream callback path).
  public func detectAsync(image: CGImage, timestampMs: Int) throws {
    guard let poseLandmarker, let bridge = liveStreamBridge, let config = loadedConfiguration else {
      throw PoseLandmarkerError.notInitialized
    }
    guard config.runningMode == .liveStream else {
      throw PoseLandmarkerError.modeMismatch(expected: .liveStream, actual: config.runningMode)
    }

    let preparedImage = Self.normalizedRGBAImage(from: image) ?? image
    let mpImage: MPImage
    do {
      mpImage = try MPImage(cgImage: preparedImage)
    } catch {
      throw PoseLandmarkerError.invalidImage
    }

    bridge.recordSubmission(
      timestampMs: timestampMs,
      imageSize: CGSize(width: preparedImage.width, height: preparedImage.height)
    )
    do {
      try poseLandmarker.detectAsync(image: mpImage, timestampInMilliseconds: timestampMs)
    } catch {
      bridge.removeSubmission(timestampMs: timestampMs)
      throw PoseLandmarkerError.detectionFailed(
        error.localizedDescription,
        isGpuError: config.delegate == .gpu
      )
    }
  }

  /// Synchronous lock-guarded fast path for `AVCaptureVideoDataOutput` frames so live camera
  /// buffers never hop asynchronously across actors or stall capture queues.
  public nonisolated func submitLiveStreamFrame(
    sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up,
    timestampMs: Int
  ) throws {
    try liveStreamSlot.submit(
      sampleBuffer: sampleBuffer,
      orientation: orientation,
      timestampMs: timestampMs
    )
  }

  // MARK: - Result Conversion & Image Normalization

  fileprivate static func convertResult(
    _ result: PoseLandmarkerResult,
    inferenceTimeMs: Double,
    imageSize: CGSize,
    timestampMs: Int,
    configuration: PoseLandmarkerConfiguration
  ) -> PoseLandmarkerDetectionResult {
    let landmarkLists = result.landmarks
    let worldLists = result.worldLandmarks
    let masks = result.segmentationMasks ?? []

    var detectedPoses: [DetectedPose] = []
    detectedPoses.reserveCapacity(landmarkLists.count)

    for (poseIndex, rawLandmarks) in landmarkLists.enumerated() {
      let points = rawLandmarks.enumerated().map { idx, lm in
        PoseLandmarkPoint(
          index: idx,
          x: lm.x,
          y: lm.y,
          z: lm.z,
          visibility: lm.visibility,
          presence: lm.presence
        )
      }

      let worldPoints: [PoseWorldLandmarkPoint]
      if poseIndex < worldLists.count {
        worldPoints = worldLists[poseIndex].enumerated().map { idx, lm in
          PoseWorldLandmarkPoint(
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

      let mask: PoseSegmentationMask?
      if configuration.outputSegmentationMasks, poseIndex < masks.count {
        mask = extractMask(masks[poseIndex], poseIndex: poseIndex)
      } else {
        mask = nil
      }

      detectedPoses.append(
        DetectedPose(
          id: poseIndex,
          landmarks: points,
          worldLandmarks: worldPoints,
          segmentationMask: mask
        )
      )
    }

    return PoseLandmarkerDetectionResult(
      poses: detectedPoses,
      inferenceTimeMs: inferenceTimeMs,
      imageSize: imageSize,
      timestampMs: timestampMs,
      model: configuration.model,
      delegate: configuration.delegate,
      runningMode: configuration.runningMode
    )
  }

  private static func extractMask(_ mask: Mask, poseIndex: Int) -> PoseSegmentationMask? {
    let width = mask.width
    let height = mask.height
    guard width > 0, height > 0 else { return nil }
    let pixelCount = width * height

    // Distinct translucent brand-aligned tints when multiple poses are segmented.
    let tintRGB: (UInt8, UInt8, UInt8) =
      switch poseIndex % 4 {
      case 0: (18, 181, 203)  // MediaPipe bright teal
      case 1: (255, 148, 61)  // Warm coral-amber
      case 2: (94, 214, 152)  // Emerald mint
      default: (168, 130, 255)  // Soft violet
      }

    var rgba = Data(count: pixelCount * 4)
    var foregroundCount = 0
    var sumX = 0.0
    var sumY = 0.0
    var minVal = Float.greatestFiniteMagnitude
    var maxVal = -Float.greatestFiniteMagnitude
    var nonFiniteCount = 0

    rgba.withUnsafeMutableBytes { rawBuffer in
      guard let dst = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
      let isFloat = mask.dataType == .float32
      let floatValues = isFloat ? mask.float32Elements : nil
      let uint8Values = isFloat ? nil : mask.uint8Elements

      for y in 0..<height {
        let rowOffset = y * width
        let normalizedY = (Double(y) + 0.5) / Double(height)
        for x in 0..<width {
          let idx = rowOffset + x
          let rawConfidence: Float
          if let floatValues {
            rawConfidence = floatValues[idx]
          } else if let uint8Values {
            rawConfidence = Float(uint8Values[idx]) / 255.0
          } else {
            rawConfidence = 0
          }

          let confidence: Float
          if rawConfidence.isFinite {
            if rawConfidence < minVal { minVal = rawConfidence }
            if rawConfidence > maxVal { maxVal = rawConfidence }
            confidence = min(max(rawConfidence, 0.0), 1.0)
          } else {
            nonFiniteCount += 1
            confidence = 0
          }

          if confidence >= 0.5 {
            foregroundCount += 1
            sumX += (Double(x) + 0.5) / Double(width)
            sumY += normalizedY
          }

          // Smooth translucent fill for confident foreground pixels.
          let alphaFloat = confidence > 0.25 ? min(confidence * 0.42, 0.42) : 0.0
          let outIdx = idx * 4
          if alphaFloat > 0 {
            let alphaByte = UInt8((alphaFloat * 255.0).rounded())
            // Premultiplied RGBA8
            dst[outIdx] = UInt8((Float(tintRGB.0) * alphaFloat).rounded())
            dst[outIdx + 1] = UInt8((Float(tintRGB.1) * alphaFloat).rounded())
            dst[outIdx + 2] = UInt8((Float(tintRGB.2) * alphaFloat).rounded())
            dst[outIdx + 3] = alphaByte
          } else {
            dst[outIdx] = 0
            dst[outIdx + 1] = 0
            dst[outIdx + 2] = 0
            dst[outIdx + 3] = 0
          }
        }
      }
    }

    let fraction = Double(foregroundCount) / Double(pixelCount)
    let centroidX = foregroundCount > 0 ? sumX / Double(foregroundCount) : 0.0
    let centroidY = foregroundCount > 0 ? sumY / Double(foregroundCount) : 0.0
    let resolvedMin = minVal == Float.greatestFiniteMagnitude ? 0.0 : minVal
    let resolvedMax = maxVal == -Float.greatestFiniteMagnitude ? 0.0 : maxVal

    return PoseSegmentationMask(
      width: width,
      height: height,
      channels: 1,
      minConfidence: resolvedMin,
      maxConfidence: resolvedMax,
      nonFiniteCount: nonFiniteCount,
      foregroundFraction: fraction,
      centroidX: centroidX,
      centroidY: centroidY,
      rgbaData: rgba
    )
  }

  /// Normalizes any `CGImage` into an 8-bit sRGB RGBA image so `MPImage(cgImage:)` always
  /// succeeds and landmark coordinates match display geometry 1:1.
  public static func normalizedRGBAImage(
    from image: CGImage,
    maxDimension: CGFloat? = nil
  ) -> CGImage? {
    SampleImageIO.normalizeCGImage(image, maxDimension: maxDimension)
  }

  fileprivate nonisolated static func makeLiveStreamMPImage(
    sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation,
    maxDimension: Int
  ) throws -> (mpImage: MPImage, imageSize: CGSize) {
    if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
      let srcWidth = CVPixelBufferGetWidth(pixelBuffer)
      let srcHeight = CVPixelBufferGetHeight(pixelBuffer)
      let orientedSize: CGSize
      switch orientation {
      case .left, .right, .leftMirrored, .rightMirrored:
        orientedSize = CGSize(width: srcHeight, height: srcWidth)
      default:
        orientedSize = CGSize(width: srcWidth, height: srcHeight)
      }

      if orientation == .up,
        CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
        max(srcWidth, srcHeight) > maxDimension,
        maxDimension > 0
      {
        let scale = Double(maxDimension) / Double(max(srcWidth, srcHeight))
        let targetWidth = max(1, Int((Double(srcWidth) * scale).rounded()))
        let targetHeight = max(1, Int((Double(srcHeight) * scale).rounded()))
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
                height: vImagePixelCount(srcHeight),
                width: vImagePixelCount(srcWidth),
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
              throw PoseLandmarkerError.invalidImage
            }
          }
        }
      }

      do {
        let mpImage = try MPImage(
          sampleBuffer: sampleBuffer,
          orientation: mpImageOrientation(from: orientation)
        )
        return (mpImage, orientedSize)
      } catch {
        throw PoseLandmarkerError.invalidImage
      }
    }

    do {
      let mpImage = try MPImage(
        sampleBuffer: sampleBuffer,
        orientation: mpImageOrientation(from: orientation)
      )
      return (mpImage, CGSize(width: mpImage.width, height: mpImage.height))
    } catch {
      throw PoseLandmarkerError.invalidImage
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
}
