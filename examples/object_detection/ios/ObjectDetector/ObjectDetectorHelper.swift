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
import CoreMedia
import Foundation
import MediaPipeSampleUI
private import MediaPipeTasksVision
import UIKit
import os

/// Supported MediaPipe Object Detector models bundled with this sample.
public enum ObjectDetectorModelOption: String, CaseIterable, Identifiable, Sendable {
  case efficientDetLite0Float32 = "efficientdet_lite0_float32"
  case efficientDetLite0Int8 = "efficientdet_lite0_int8"
  case efficientDetLite2Float32 = "efficientdet_lite2_float32"
  case ssdMobileNetV2Float32 = "ssd_mobilenet_v2_float32"
  case ssdMobileNetV2Float16 = "ssd_mobilenet_v2_float16"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .efficientDetLite0Float32: return "Lite0 FP32"
    case .efficientDetLite0Int8: return "Lite0 Int8"
    case .efficientDetLite2Float32: return "Lite2 FP32"
    case .ssdMobileNetV2Float32: return "SSD V2 FP32"
    case .ssdMobileNetV2Float16: return "SSD V2 FP16"
    }
  }

  public var fullName: String {
    switch self {
    case .efficientDetLite0Float32: return "EfficientDet-Lite0 (FP32)"
    case .efficientDetLite0Int8: return "EfficientDet-Lite0 (Int8)"
    case .efficientDetLite2Float32: return "EfficientDet-Lite2 (FP32)"
    case .ssdMobileNetV2Float32: return "SSD MobileNet V2 (FP32)"
    case .ssdMobileNetV2Float16: return "SSD MobileNet V2 (FP16)"
    }
  }

  public var summary: String {
    switch self {
    case .efficientDetLite0Float32:
      return "Fast, accurate COCO detector with floating-point weights for CPU and Metal GPU."
    case .efficientDetLite0Int8:
      return "Compact 8-bit quantized EfficientDet-Lite0 optimized for fast CPU execution."
    case .efficientDetLite2Float32:
      return "Higher-resolution EfficientDet-Lite2 for stronger small-object accuracy."
    case .ssdMobileNetV2Float32:
      return "Lightweight single-shot MobileNet V2 detector with FP32 weights."
    case .ssdMobileNetV2Float16:
      return "Half-precision MobileNet V2 detector with smaller bundle footprint."
    }
  }

  public var resourceName: String { rawValue }

  public var fileExtension: String { "tflite" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }

  /// Whether the Apple Metal GPU delegate supports this model cleanly on iOS.
  ///
  /// Quantized int8 models are rejected by the Metal GPU delegate and run on CPU only.
  public var supportsGpu: Bool {
    switch self {
    case .efficientDetLite0Int8:
      return false
    case .efficientDetLite0Float32,
      .efficientDetLite2Float32,
      .ssdMobileNetV2Float32,
      .ssdMobileNetV2Float16:
      return true
    }
  }
}

/// Hardware execution delegate selectable for object detection.
public enum ObjectDetectorDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

/// Running mode for `ObjectDetector`.
public enum ObjectDetectorRunningMode: String, CaseIterable, Identifiable, Sendable {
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

  fileprivate var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

/// Single detected object with upright pixel and normalized `[0, 1]` bounding boxes.
public struct DetectedObjectItem: Identifiable, Equatable, Sendable {
  public let id: String
  public let index: Int
  public let label: String
  public let displayName: String?
  public let categoryIndex: Int
  public let score: Float
  public let pixelRect: CGRect
  public let normalizedRect: CGRect

  public init(
    id: String,
    index: Int,
    label: String,
    displayName: String?,
    categoryIndex: Int,
    score: Float,
    pixelRect: CGRect,
    normalizedRect: CGRect
  ) {
    self.id = id
    self.index = index
    self.label = label
    self.displayName = displayName
    self.categoryIndex = categoryIndex
    self.score = score
    self.pixelRect = pixelRect
    self.normalizedRect = normalizedRect
  }

  /// Display title suitable for UI pills and cards (e.g. `"Person"`, `"Wine Glass"`).
  public var formattedLabel: String {
    let source = (displayName?.isEmpty == false ? displayName! : label)
    return source.prefix(1).uppercased() + source.dropFirst()
  }

  /// Intersection-over-Union against another normalized `[0, 1]` bounding box.
  public func iou(with otherNormalizedRect: CGRect) -> Double {
    let intersection = normalizedRect.intersection(otherNormalizedRect)
    guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
      return 0.0
    }
    let interArea = Double(intersection.width * intersection.height)
    let selfArea = Double(max(0, normalizedRect.width) * max(0, normalizedRect.height))
    let otherArea = Double(max(0, otherNormalizedRect.width) * max(0, otherNormalizedRect.height))
    let unionArea = selfArea + otherArea - interArea
    guard unionArea > 0 else { return 0.0 }
    return interArea / unionArea
  }
}

/// Detection output for a single image, video frame, or camera frame.
public struct ObjectDetectionFrame: Equatable, Sendable {
  public let detections: [DetectedObjectItem]
  public let inferenceTimeMs: Double
  public let imageWidth: Int
  public let imageHeight: Int
  public let timestampMs: Int?

  public init(
    detections: [DetectedObjectItem],
    inferenceTimeMs: Double,
    imageWidth: Int,
    imageHeight: Int,
    timestampMs: Int? = nil
  ) {
    self.detections = detections
    self.inferenceTimeMs = inferenceTimeMs
    self.imageWidth = imageWidth
    self.imageHeight = imageHeight
    self.timestampMs = timestampMs
  }
}

/// Aggregated detection output sampled across a video clip.
public struct ObjectDetectionVideoResult: Equatable, Sendable {
  public let frames: [ObjectDetectionFrame]
  public let sampleIntervalMs: Int
  public let durationMs: Int
  public let averageInferenceTimeMs: Double
  public let imageWidth: Int
  public let imageHeight: Int

  public init(
    frames: [ObjectDetectionFrame],
    sampleIntervalMs: Int,
    durationMs: Int,
    averageInferenceTimeMs: Double,
    imageWidth: Int,
    imageHeight: Int
  ) {
    self.frames = frames
    self.sampleIntervalMs = sampleIntervalMs
    self.durationMs = durationMs
    self.averageInferenceTimeMs = averageInferenceTimeMs
    self.imageWidth = imageWidth
    self.imageHeight = imageHeight
  }

  /// Returns the sampled frame closest to `timeMs` for synchronized playback overlays.
  public func frame(atMilliseconds timeMs: Int) -> ObjectDetectionFrame? {
    guard !frames.isEmpty else { return nil }
    guard sampleIntervalMs > 0 else { return frames.first }
    let index = min(max(timeMs / sampleIntervalMs, 0), frames.count - 1)
    return frames[index]
  }
}

/// `Sendable` wrapper for transferring an immutable camera `CMSampleBuffer` across concurrency boundaries.
public final class SendableSampleBuffer: @unchecked Sendable {
  public let sampleBuffer: CMSampleBuffer

  public init(_ sampleBuffer: CMSampleBuffer) {
    self.sampleBuffer = sampleBuffer
  }
}

/// Errors surfaced by ``ObjectDetectorHelper``.
public enum ObjectDetectorError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case inferenceFailed(String)
  case invalidImage(String)
  case invalidVideo(String)
  case wrongRunningMode(expected: ObjectDetectorRunningMode, actual: ObjectDetectorRunningMode)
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
      return "Object Detector is configured for \(actual.displayName) mode, but \(expected.displayName) mode was requested."
    case .notInitialized:
      return "Object Detector is not initialized."
    }
  }
}

// MARK: - Live Stream Bridge

private struct PendingLiveFrameMetadata: Sendable {
  let imageSize: CGSize
  let orientation: UIImage.Orientation
  let startedAt: ContinuousClock.Instant
}

/// Bridges MediaPipe's `ObjectDetectorOptions.liveStreamResultHandler` callbacks to the sample's
/// handler, pairing each result with the metadata of the frame it belongs to.
private final class LiveStreamResultBridge: Sendable {
  private let lock = OSAllocatedUnfairLock<
    (
      pending: [Int: PendingLiveFrameMetadata],
      handler: (@Sendable (Result<ObjectDetectionFrame, ObjectDetectorError>) -> Void)?
    )
  >(initialState: (pending: [:], handler: nil))

  init(handler: (@Sendable (Result<ObjectDetectionFrame, ObjectDetectorError>) -> Void)?) {
    lock.withLock { $0.handler = handler }
  }

  func recordPendingFrame(
    timestampMs: Int,
    imageSize: CGSize,
    orientation: UIImage.Orientation,
    startedAt: ContinuousClock.Instant
  ) {
    lock.withLock { state in
      state.pending[timestampMs] = PendingLiveFrameMetadata(
        imageSize: imageSize,
        orientation: orientation,
        startedAt: startedAt
      )
      // Bound dictionary size in case MediaPipe drops late frames without invoking the delegate.
      if state.pending.count > 32 {
        let cutoff = timestampMs - 10_000
        state.pending = state.pending.filter { $0.key >= cutoff }
      }
    }
  }

  func invalidate() {
    lock.withLock { state in
      state.pending.removeAll()
      state.handler = nil
    }
  }

  func didFinishDetection(
    _ outcome: Result<ObjectDetectorResult, any Error>,
    timestampInMilliseconds: Int
  ) {
    let (metadata, handler) = lock.withLock { state -> (
      PendingLiveFrameMetadata?,
      (@Sendable (Result<ObjectDetectionFrame, ObjectDetectorError>) -> Void)?
    ) in
      let meta = state.pending.removeValue(forKey: timestampInMilliseconds)
      return (meta, state.handler)
    }

    guard let handler else { return }

    let result: ObjectDetectorResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      handler(.failure(.inferenceFailed(error.localizedDescription)))
      return
    }

    let elapsedMs: Double
    if let startedAt = metadata?.startedAt {
      elapsedMs = ObjectDetectorHelper.elapsedMilliseconds(since: startedAt)
    } else {
      elapsedMs = 0
    }

    let size = metadata?.imageSize ?? CGSize(width: 1, height: 1)
    let orientation = metadata?.orientation ?? .up
    let frame = ObjectDetectorHelper.makeFrame(
      from: result,
      rawImageSize: size,
      orientation: orientation,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampInMilliseconds
    )
    handler(.success(frame))
  }
}

// MARK: - ObjectDetectorHelper Actor

/// Thread-safe actor wrapper around `MediaPipeTasksVision.ObjectDetector`.
///
/// Runs model loading and `.image`, `.video`, and `.liveStream` object detection off the main
/// actor, resolving models via ``SampleModelLocator`` and surfacing exact GPU delegate errors
/// without silently falling back to CPU.
public actor ObjectDetectorHelper {
  private let locator: SampleModelLocator
  private var detector: ObjectDetector?
  private var liveStreamBridge: LiveStreamResultBridge?
  private var currentRunningMode: ObjectDetectorRunningMode?
  private var currentDelegate: ObjectDetectorDelegateOption = .cpu
  private var lastVideoTimestampMs: Int = -1
  private var lastLiveStreamTimestampMs: Int = -1

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `ObjectDetector` with the requested configuration.
  ///
  /// Returns the elapsed model load duration in milliseconds.
  public func load(
    model: ObjectDetectorModelOption,
    delegate: ObjectDetectorDelegateOption = .cpu,
    maxResults: Int = 5,
    scoreThreshold: Float = 0.5,
    runningMode: ObjectDetectorRunningMode = .image,
    onLiveStreamResult: (@Sendable (Result<ObjectDetectionFrame, ObjectDetectorError>) -> Void)? =
      nil
  ) throws -> Double {
    close()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw ObjectDetectorError.initializationFailed(error.localizedDescription)
    }

    let clampedMaxResults = max(1, maxResults)
    let clampedThreshold = min(max(scoreThreshold, 0.0), 1.0)

    var options = ObjectDetectorOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = delegate.mediaPipeDelegate
    options.runningMode = runningMode.mediaPipeRunningMode
    options.maxResults = clampedMaxResults
    options.scoreThreshold = clampedThreshold

    var bridge: LiveStreamResultBridge?
    if runningMode == .liveStream {
      let liveBridge = LiveStreamResultBridge(handler: onLiveStreamResult)
      // The helper owns the bridge: once it is released, results still in flight are dropped.
      options.liveStreamResultHandler = { [weak liveBridge] outcome, timestampInMilliseconds in
        liveBridge?.didFinishDetection(outcome, timestampInMilliseconds: timestampInMilliseconds)
      }
      bridge = liveBridge
    }

    let start = ContinuousClock.now
    do {
      detector = try ObjectDetector(options: options)
    } catch {
      bridge?.invalidate()
      if delegate == .gpu {
        throw ObjectDetectorError.gpuUnsupported(error.localizedDescription)
      }
      throw ObjectDetectorError.initializationFailed(error.localizedDescription)
    }

    liveStreamBridge = bridge
    currentRunningMode = runningMode
    currentDelegate = delegate
    lastVideoTimestampMs = -1
    lastLiveStreamTimestampMs = -1
    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases the underlying MediaPipe task instance and any live-stream result bridge.
  public func close() {
    liveStreamBridge?.invalidate()
    liveStreamBridge = nil
    detector = nil
    currentRunningMode = nil
    lastVideoTimestampMs = -1
    lastLiveStreamTimestampMs = -1
  }

  /// Runs object detection on a single still image in `.image` running mode.
  public func detect(image: UIImage) throws -> ObjectDetectionFrame {
    guard let detector, let currentRunningMode else {
      throw ObjectDetectorError.notInitialized
    }
    guard currentRunningMode == .image else {
      throw ObjectDetectorError.wrongRunningMode(expected: .image, actual: currentRunningMode)
    }

    let upright = try Self.prepareUprightRGBAImage(image)
    let imageSize = Self.pixelSize(of: upright)

    let mpImage: MPImage
    do {
      mpImage = try MPImage(uiImage: upright)
    } catch {
      throw ObjectDetectorError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    let result: ObjectDetectorResult
    do {
      result = try detector.detect(image: mpImage)
    } catch {
      throw Self.classifyInferenceError(error, delegate: currentDelegate)
    }

    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.makeFrame(
      from: result,
      rawImageSize: imageSize,
      orientation: .up,
      inferenceTimeMs: elapsedMs,
      timestampMs: nil
    )
  }

  /// Runs object detection on a single video frame in `.video` running mode.
  public func detect(videoFrame image: UIImage, timestampMs: Int) throws -> ObjectDetectionFrame {
    guard let detector, let currentRunningMode else {
      throw ObjectDetectorError.notInitialized
    }
    guard currentRunningMode == .video else {
      throw ObjectDetectorError.wrongRunningMode(expected: .video, actual: currentRunningMode)
    }

    let upright = try Self.prepareUprightRGBAImage(image)
    let imageSize = Self.pixelSize(of: upright)
    let monotonicTimestamp = max(timestampMs, lastVideoTimestampMs + 1)
    lastVideoTimestampMs = monotonicTimestamp

    let mpImage: MPImage
    do {
      mpImage = try MPImage(uiImage: upright)
    } catch {
      throw ObjectDetectorError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    let result: ObjectDetectorResult
    do {
      result = try detector.detect(
        videoFrame: mpImage,
        timestampInMilliseconds: monotonicTimestamp
      )
    } catch {
      throw Self.classifyInferenceError(error, delegate: currentDelegate)
    }

    let elapsedMs = Self.elapsedMilliseconds(since: start)
    return Self.makeFrame(
      from: result,
      rawImageSize: imageSize,
      orientation: .up,
      inferenceTimeMs: elapsedMs,
      timestampMs: monotonicTimestamp
    )
  }

  /// Samples frames from a local video file and detects objects across the clip in `.video` mode.
  public func detect(
    videoURL: URL,
    sampleIntervalMs: Int = 300,
    maxFrames: Int = 60,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> ObjectDetectionVideoResult {
    guard detector != nil, let currentRunningMode else {
      throw ObjectDetectorError.notInitialized
    }
    guard currentRunningMode == .video else {
      throw ObjectDetectorError.wrongRunningMode(expected: .video, actual: currentRunningMode)
    }
    guard sampleIntervalMs > 0 else {
      throw ObjectDetectorError.invalidVideo("Sample interval must be positive.")
    }

    let asset = AVURLAsset(url: videoURL)
    let duration: CMTime
    do {
      duration = try await asset.load(.duration)
    } catch {
      throw ObjectDetectorError.invalidVideo(
        "Unable to read video duration: \(error.localizedDescription)"
      )
    }

    let durationSeconds = CMTimeGetSeconds(duration)
    guard durationSeconds.isFinite, durationSeconds > 0 else {
      throw ObjectDetectorError.invalidVideo("Video has an invalid or zero duration.")
    }

    let durationMs = max(1, Int((durationSeconds * 1_000.0).rounded()))
    let rawCount = max(1, Int(ceil(Double(durationMs) / Double(sampleIntervalMs))))
    let frameCount = min(rawCount, max(1, maxFrames))
    let effectiveIntervalMs =
      rawCount > frameCount
      ? max(sampleIntervalMs, durationMs / frameCount)
      : sampleIntervalMs

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 50, timescale: 1000)
    generator.requestedTimeToleranceAfter = CMTime(value: 50, timescale: 1000)

    var frames: [ObjectDetectionFrame] = []
    frames.reserveCapacity(frameCount)
    var totalInferenceMs = 0.0
    var videoWidth = 0
    var videoHeight = 0

    for index in 0..<frameCount {
      try Task.checkCancellation()
      let requestedMs = min(index * effectiveIntervalMs, max(0, durationMs - 1))
      let time = CMTime(value: Int64(requestedMs), timescale: 1000)

      let cgImage: CGImage
      do {
        let generated = try await generator.image(at: time)
        cgImage = generated.image
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        continue
      }

      let uiImage = UIImage(cgImage: cgImage)
      let frame = try detect(videoFrame: uiImage, timestampMs: requestedMs)
      frames.append(frame)
      totalInferenceMs += frame.inferenceTimeMs
      if videoWidth == 0 {
        videoWidth = frame.imageWidth
        videoHeight = frame.imageHeight
      }
      onProgress?(index + 1, frameCount)
    }

    guard !frames.isEmpty else {
      throw ObjectDetectorError.invalidVideo("No frames could be decoded from the selected video.")
    }

    return ObjectDetectionVideoResult(
      frames: frames,
      sampleIntervalMs: effectiveIntervalMs,
      durationMs: durationMs,
      averageInferenceTimeMs: totalInferenceMs / Double(frames.count),
      imageWidth: videoWidth,
      imageHeight: videoHeight
    )
  }

  /// Submits a live camera `CMSampleBuffer` asynchronously in `.liveStream` running mode.
  public func detectAsync(
    sampleBufferBox: SendableSampleBuffer,
    orientation: UIImage.Orientation = .up,
    timestampMs: Int
  ) throws {
    guard let detector, let currentRunningMode, let bridge = liveStreamBridge else {
      throw ObjectDetectorError.notInitialized
    }
    guard currentRunningMode == .liveStream else {
      throw ObjectDetectorError.wrongRunningMode(expected: .liveStream, actual: currentRunningMode)
    }

    let sampleBuffer = sampleBufferBox.sampleBuffer
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
      throw ObjectDetectorError.invalidImage("Camera sample buffer contained no pixel buffer.")
    }

    let rawSize = CGSize(
      width: CVPixelBufferGetWidth(pixelBuffer),
      height: CVPixelBufferGetHeight(pixelBuffer)
    )
    let monotonicTimestamp = max(timestampMs, lastLiveStreamTimestampMs + 1)
    lastLiveStreamTimestampMs = monotonicTimestamp

    let mpImage: MPImage
    do {
      mpImage = try MPImage(sampleBuffer: sampleBuffer, orientation: orientation)
    } catch {
      throw ObjectDetectorError.invalidImage(error.localizedDescription)
    }

    bridge.recordPendingFrame(
      timestampMs: monotonicTimestamp,
      imageSize: rawSize,
      orientation: orientation,
      startedAt: .now
    )

    do {
      try detector.detectAsync(image: mpImage, timestampInMilliseconds: monotonicTimestamp)
    } catch {
      throw Self.classifyInferenceError(error, delegate: currentDelegate)
    }
  }

  /// Submits a `UIImage` asynchronously in `.liveStream` running mode (ideal for tests and harnesses).
  public func detectAsync(image: UIImage, timestampMs: Int) throws {
    guard let detector, let currentRunningMode, let bridge = liveStreamBridge else {
      throw ObjectDetectorError.notInitialized
    }
    guard currentRunningMode == .liveStream else {
      throw ObjectDetectorError.wrongRunningMode(expected: .liveStream, actual: currentRunningMode)
    }

    let upright = try Self.prepareUprightRGBAImage(image)
    let imageSize = Self.pixelSize(of: upright)
    let monotonicTimestamp = max(timestampMs, lastLiveStreamTimestampMs + 1)
    lastLiveStreamTimestampMs = monotonicTimestamp

    let mpImage: MPImage
    do {
      mpImage = try MPImage(uiImage: upright)
    } catch {
      throw ObjectDetectorError.invalidImage(error.localizedDescription)
    }

    bridge.recordPendingFrame(
      timestampMs: monotonicTimestamp,
      imageSize: imageSize,
      orientation: .up,
      startedAt: .now
    )

    do {
      try detector.detectAsync(image: mpImage, timestampInMilliseconds: monotonicTimestamp)
    } catch {
      throw Self.classifyInferenceError(error, delegate: currentDelegate)
    }
  }

  // MARK: - Helpers

  private static func classifyInferenceError(
    _ error: any Error,
    delegate: ObjectDetectorDelegateOption
  ) -> ObjectDetectorError {
    let message = error.localizedDescription
    if delegate == .gpu {
      let lowered = message.lowercased()
      if lowered.contains("gpu")
        || lowered.contains("metal")
        || lowered.contains("delegate")
        || lowered.contains("quantized")
      {
        return .gpuUnsupported(message)
      }
    }
    return .inferenceFailed(message)
  }

  fileprivate static func makeFrame(
    from result: ObjectDetectorResult,
    rawImageSize: CGSize,
    orientation: UIImage.Orientation,
    inferenceTimeMs: Double,
    timestampMs: Int?
  ) -> ObjectDetectionFrame {
    let orientedSize = orientedImageSize(for: rawImageSize, orientation: orientation)
    let width = max(1.0, orientedSize.width)
    let height = max(1.0, orientedSize.height)

    let items: [DetectedObjectItem] = result.detections.enumerated().map { idx, detection in
      let topCategory = detection.categories.first
      let rawLabel = topCategory?.categoryName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let label = (rawLabel?.isEmpty == false) ? rawLabel! : "object"
      let displayName = topCategory?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let score = topCategory?.score ?? 0
      let categoryIndex = topCategory?.index ?? -1

      let orientedBox = rotateBoundingBox(
        detection.boundingBox,
        rawImageSize: rawImageSize,
        orientation: orientation
      )
      let clampedPixel = CGRect(
        x: min(max(orientedBox.origin.x, 0), width),
        y: min(max(orientedBox.origin.y, 0), height),
        width: min(max(orientedBox.width, 0), width - min(max(orientedBox.origin.x, 0), width)),
        height: min(max(orientedBox.height, 0), height - min(max(orientedBox.origin.y, 0), height))
      )
      let normalized = CGRect(
        x: clampedPixel.origin.x / width,
        y: clampedPixel.origin.y / height,
        width: clampedPixel.width / width,
        height: clampedPixel.height / height
      )

      return DetectedObjectItem(
        id: "\(idx)-\(label)-\(Int((score * 1000).rounded()))",
        index: idx,
        label: label,
        displayName: (displayName?.isEmpty == false) ? displayName : nil,
        categoryIndex: categoryIndex,
        score: score,
        pixelRect: clampedPixel,
        normalizedRect: normalized
      )
    }

    return ObjectDetectionFrame(
      detections: items,
      inferenceTimeMs: inferenceTimeMs,
      imageWidth: Int(width.rounded()),
      imageHeight: Int(height.rounded()),
      timestampMs: timestampMs
    )
  }

  /// Ensures `image` has upright `.up` orientation and a 32-bit RGB+alpha `CGImage` accepted by `MPImage`.
  private static func prepareUprightRGBAImage(_ image: UIImage) throws -> UIImage {
    if image.imageOrientation == .up,
      let cgImage = image.cgImage,
      cgImage.width > 0,
      cgImage.height > 0,
      cgImage.bitsPerComponent == 8,
      cgImage.colorSpace?.model == .rgb,
      cgImage.alphaInfo != .none
    {
      return image
    }

    let pixelWidth = max(1, Int((image.size.width * image.scale).rounded()))
    let pixelHeight = max(1, Int((image.size.height * image.scale).rounded()))
    let targetSize = CGSize(width: pixelWidth, height: pixelHeight)
    guard targetSize.width > 0, targetSize.height > 0 else {
      throw ObjectDetectorError.invalidImage("Input image has zero dimensions.")
    }

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    let rendered = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    guard rendered.cgImage != nil else {
      throw ObjectDetectorError.invalidImage("Unable to render image into RGBA pixel buffer.")
    }
    return rendered
  }

  private static func pixelSize(of image: UIImage) -> CGSize {
    if let cgImage = image.cgImage {
      return CGSize(width: cgImage.width, height: cgImage.height)
    }
    return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
  }

  private static func orientedImageSize(
    for rawSize: CGSize,
    orientation: UIImage.Orientation
  ) -> CGSize {
    switch orientation {
    case .left, .right, .leftMirrored, .rightMirrored:
      return CGSize(width: rawSize.height, height: rawSize.width)
    default:
      return rawSize
    }
  }

  private static func rotateBoundingBox(
    _ box: CGRect,
    rawImageSize: CGSize,
    orientation: UIImage.Orientation
  ) -> CGRect {
    switch orientation {
    case .left:
      return CGRect(
        x: box.origin.y,
        y: rawImageSize.width - box.origin.x - box.width,
        width: box.height,
        height: box.width
      )
    case .right:
      return CGRect(
        x: rawImageSize.height - box.origin.y - box.height,
        y: box.origin.x,
        width: box.height,
        height: box.width
      )
    case .down:
      return CGRect(
        x: rawImageSize.width - box.maxX,
        y: rawImageSize.height - box.maxY,
        width: box.width,
        height: box.height
      )
    default:
      return box
    }
  }

  fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
