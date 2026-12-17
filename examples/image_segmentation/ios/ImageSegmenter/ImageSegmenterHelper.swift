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
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import MediaPipeSampleUI
private import MediaPipeTasksVision
#if canImport(UIKit)
import UIKit
#endif
import os

// MARK: - Options & Domain Types

/// Supported MediaPipe Image Segmenter models bundled with this sample.
public enum ImageSegmenterModelOption: String, CaseIterable, Identifiable, Sendable {
  case deepLabV3 = "deeplab_v3"
  case selfieMulticlass = "selfie_multiclass"
  case hairSegmenter = "hair_segmenter"
  case selfieSegmenter = "selfie_segmenter"
  case selfieSegmenterLandscape = "selfie_segmenter_landscape"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .deepLabV3: return "DeepLab V3"
    case .selfieMulticlass: return "Selfie Multiclass"
    case .hairSegmenter: return "Hair Segmenter"
    case .selfieSegmenter: return "Selfie Square"
    case .selfieSegmenterLandscape: return "Selfie Landscape"
    }
  }

  public var shortName: String {
    switch self {
    case .deepLabV3: return "DeepLab V3"
    case .selfieMulticlass: return "Selfie 6-Class"
    case .hairSegmenter: return "Hair"
    case .selfieSegmenter: return "Selfie Square"
    case .selfieSegmenterLandscape: return "Selfie Wide"
    }
  }

  public var categorySummary: String {
    switch self {
    case .deepLabV3: return "21 scene classes"
    case .selfieMulticlass: return "6 portrait classes"
    case .hairSegmenter: return "2 classes (hair)"
    case .selfieSegmenter: return "Person vs background"
    case .selfieSegmenterLandscape: return "Widescreen person"
    }
  }

  public var summary: String {
    switch self {
    case .deepLabV3:
      return "Segments 21 Pascal VOC categories including people, animals, vehicles, and furniture."
    case .selfieMulticlass:
      return "Separates hair, face skin, body skin, clothes, accessories, and background."
    case .hairSegmenter:
      return "Isolates hair regions from the background for styling and recoloring."
    case .selfieSegmenter:
      return "Lightweight square 256×256 person-versus-background segmentation model."
    case .selfieSegmenterLandscape:
      return "Fast widescreen 256×144 person-versus-background model optimized for video."
    }
  }

  public var resourceName: String {
    switch self {
    case .deepLabV3: return "deeplab_v3"
    case .selfieMulticlass: return "selfie_multiclass_256x256"
    case .hairSegmenter: return "hair_segmenter"
    case .selfieSegmenter: return "selfie_segmenter"
    case .selfieSegmenterLandscape: return "selfie_segmenter_landscape"
    }
  }

  public var fileExtension: String { "tflite" }

  public var assetFilename: String { "\(resourceName).\(fileExtension)" }

  /// Whether GPU (Metal) delegate is offered in the interactive Settings UI for this model.
  ///
  /// All 5 float32 segmentation models have been verified on both CPU and Metal GPU delegates.
  public var supportsGpuInUI: Bool {
    true
  }
}

/// Hardware execution delegate supported programmatically by `ImageSegmenter`.
public enum ImageSegmenterDelegateOption: String, CaseIterable, Identifiable, Sendable {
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

/// MediaPipe task running modes supported by ``ImageSegmenterHelper``.
public enum ImageSegmenterRunningMode: String, CaseIterable, Identifiable, Sendable {
  case image = "IMAGE"
  case video = "VIDEO"
  case liveStream = "LIVE_STREAM"

  public var id: String { rawValue }
}

/// Visual presentation mode for rendered segmentation masks.
public enum ImageSegmenterDisplayStyle: String, CaseIterable, Identifiable, Sendable {
  case overlay = "Overlay"
  case mask = "Mask"
  case confidence = "Confidence"

  public var id: String { rawValue }

  public var systemImage: String {
    switch self {
    case .overlay: return "square.on.square"
    case .mask: return "circle.grid.2x2.fill"
    case .confidence: return "flame.fill"
    }
  }
}

/// Lightweight 8-bit sRGB color descriptor for segmentation categories.
public struct SegmentationRGBAColor: Equatable, Hashable, Sendable {
  public let red: UInt8
  public let green: UInt8
  public let blue: UInt8
  public let alpha: UInt8

  public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  public var redFraction: Double { Double(red) / 255.0 }
  public var greenFraction: Double { Double(green) / 255.0 }
  public var blueFraction: Double { Double(blue) / 255.0 }
}

/// Normalized 2D coordinate in `[0, 1] × [0, 1]` image space.
public struct NormalizedPoint: Equatable, Sendable {
  public let x: Double
  public let y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

/// Coverage and centroid statistics for a single detected segmentation class.
public struct ImageSegmenterClassStats: Identifiable, Equatable, Sendable {
  public var id: Int { categoryIndex }
  public let categoryIndex: Int
  public let label: String
  public let isBackground: Bool
  public let pixelCount: Int
  public let fraction: Double
  public let centroid: NormalizedPoint?
  public let color: SegmentationRGBAColor

  public var displayLabel: String {
    label
      .replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: "_", with: " ")
      .localizedCapitalized
  }

  public var percentageText: String {
    let pct = fraction * 100.0
    if pct >= 10.0 {
      return String(format: "%.1f%%", pct)
    } else if pct >= 0.1 {
      return String(format: "%.1f%%", pct)
    } else {
      return "<0.1%"
    }
  }
}

/// Exact float32 statistics computed from a single confidence mask plane.
public struct ImageSegmenterConfidenceStats: Identifiable, Equatable, Sendable {
  public var id: Int { categoryIndex }
  public let categoryIndex: Int
  public let label: String
  public let width: Int
  public let height: Int
  public let channels: Int
  public let activeFraction: Double
  public let minConfidence: Float
  public let peakConfidence: Float
  public let meanConfidence: Double
  public let nonFiniteCount: Int
  public let centroid: NormalizedPoint?

  public init(
    categoryIndex: Int,
    label: String,
    width: Int,
    height: Int,
    channels: Int = 1,
    activeFraction: Double,
    minConfidence: Float = 0.0,
    peakConfidence: Float,
    meanConfidence: Double,
    nonFiniteCount: Int = 0,
    centroid: NormalizedPoint?
  ) {
    self.categoryIndex = categoryIndex
    self.label = label
    self.width = width
    self.height = height
    self.channels = channels
    self.activeFraction = activeFraction
    self.minConfidence = minConfidence
    self.peakConfidence = peakConfidence
    self.meanConfidence = meanConfidence
    self.nonFiniteCount = nonFiniteCount
    self.centroid = centroid
  }
}

/// Quantized `UInt8` confidence mask plane sized for responsive heatmap rendering.
public struct ImageSegmenterConfidencePlane: Equatable, Sendable {
  public let categoryIndex: Int
  public let label: String
  public let width: Int
  public let height: Int
  public let bytes: Data
}

/// Complete, `Sendable` result snapshot from a single `ImageSegmenter` pass.
public struct ImageSegmenterOutput: Equatable, Sendable {
  public let width: Int
  public let height: Int
  public let labels: [String]
  public let classes: [ImageSegmenterClassStats]
  public let categoryMaskData: Data?
  public let confidenceStats: [ImageSegmenterConfidenceStats]
  public let confidencePlanes: [ImageSegmenterConfidencePlane]
  public let qualityScores: [Float]
  public let inferenceTimeMs: Double
  public let timestampMs: Int
  public let model: ImageSegmenterModelOption
  public let delegate: ImageSegmenterDelegateOption

  /// Detected foreground classes sorted by pixel share descending.
  public var foregroundClasses: [ImageSegmenterClassStats] {
    classes.filter { !$0.isBackground }
  }

  /// Looks up a detected class by raw label name (case-insensitive).
  public func classStats(labeled label: String) -> ImageSegmenterClassStats? {
    classes.first { $0.label.caseInsensitiveCompare(label) == .orderedSame }
  }

  /// Looks up confidence statistics by raw label name (case-insensitive).
  public func confidenceStats(labeled label: String) -> ImageSegmenterConfidenceStats? {
    confidenceStats.first { $0.label.caseInsensitiveCompare(label) == .orderedSame }
  }

  /// Default category index to display in Confidence Heatmap mode.
  public var defaultConfidenceCategoryIndex: Int? {
    if let topForeground = foregroundClasses.first,
      confidencePlanes.contains(where: { $0.categoryIndex == topForeground.categoryIndex })
    {
      return topForeground.categoryIndex
    }
    return confidencePlanes.first?.categoryIndex
  }
}

/// Errors surfaced by ``ImageSegmenterHelper``.
public enum ImageSegmenterError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case inferenceFailed(String)
  case invalidImage(String)
  case invalidMode(expected: ImageSegmenterRunningMode, actual: ImageSegmenterRunningMode)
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
    case .invalidMode(let expected, let actual):
      return "ImageSegmenter is loaded in \(actual.rawValue) mode; expected \(expected.rawValue)."
    case .notInitialized:
      return "Image Segmenter is not initialized."
    }
  }
}

// MARK: - Private MediaPipe Mappings & Live-Stream Bridge

private extension ImageSegmenterDelegateOption {
  var mediaPipeDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

private extension ImageSegmenterRunningMode {
  var mediaPipeRunningMode: VisionRunningMode {
    switch self {
    case .image: return .image
    case .video: return .video
    case .liveStream: return .liveStream
    }
  }
}

private struct LiveStreamActiveState: @unchecked Sendable {
  var segmenter: ImageSegmenter?
  var model: ImageSegmenterModelOption = .deepLabV3
  var delegate: ImageSegmenterDelegateOption = .cpu
  var labels: [String] = []
  var generation: UInt64 = 0
  var pendingStartByTimestamp: [Int: ContinuousClock.Instant] = [:]
  var handler: (@Sendable (Result<ImageSegmenterOutput, ImageSegmenterError>) -> Void)?
}

private final class LiveStreamBridge: Sendable {
  private let state: OSAllocatedUnfairLock<LiveStreamActiveState>

  init(state: OSAllocatedUnfairLock<LiveStreamActiveState>) {
    self.state = state
  }

  func didFinishSegmentation(
    _ outcome: Result<ImageSegmenterResult, Error>,
    timestampInMilliseconds: Int,
    expectedGeneration: UInt64
  ) {
    let snapshot: (
      model: ImageSegmenterModelOption,
      delegate: ImageSegmenterDelegateOption,
      labels: [String],
      startInstant: ContinuousClock.Instant?,
      handler: (@Sendable (Result<ImageSegmenterOutput, ImageSegmenterError>) -> Void)?
    )? = state.withLock { current in
      guard current.generation == expectedGeneration else {
        return nil
      }
      let start = current.pendingStartByTimestamp.removeValue(forKey: timestampInMilliseconds)
      if current.pendingStartByTimestamp.count > 32 {
        current.pendingStartByTimestamp.removeAll(keepingCapacity: true)
      }
      return (current.model, current.delegate, current.labels, start, current.handler)
    }

    guard let snapshot, let handler = snapshot.handler else { return }

    let result: ImageSegmenterResult
    switch outcome {
    case .success(let value):
      result = value
    case .failure(let error):
      handler(.failure(.inferenceFailed(error.localizedDescription)))
      return
    }

    let elapsedMs = snapshot.startInstant.map { ImageSegmenterHelper.elapsedMilliseconds(since: $0) } ?? 0.0
    do {
      let output = try ImageSegmenterHelper.extractOutput(
        from: result,
        labels: snapshot.labels,
        model: snapshot.model,
        delegate: snapshot.delegate,
        inferenceTimeMs: elapsedMs,
        timestampMs: timestampInMilliseconds
      )
      handler(.success(output))
    } catch let segError as ImageSegmenterError {
      handler(.failure(segError))
    } catch {
      handler(.failure(.inferenceFailed(error.localizedDescription)))
    }
  }
}

// MARK: - Helper Actor

/// Thread-safe actor wrapper around `MediaPipeTasksVision.ImageSegmenter`.
///
/// Runs model loading and segmentation off the main actor, keeps `MediaPipeTasksVision` private to
/// prevent duplicate static calculator registration in hosted XCTests, supports `IMAGE`, `VIDEO`,
/// and `LIVE_STREAM` running modes, and surfaces exact MediaPipe errors without silent GPU-to-CPU
/// fallback.
public actor ImageSegmenterHelper {
  private let locator: SampleModelLocator
  private var segmenter: ImageSegmenter?
  private var loadedModel: ImageSegmenterModelOption = .deepLabV3
  private var loadedDelegate: ImageSegmenterDelegateOption = .cpu
  private var loadedRunningMode: ImageSegmenterRunningMode = .image
  private var loadedLabels: [String] = []

  private let liveStreamState = OSAllocatedUnfairLock(initialState: LiveStreamActiveState())
  private let liveStreamBridge: LiveStreamBridge

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
    self.liveStreamBridge = LiveStreamBridge(state: liveStreamState)
  }

  /// Labels exposed by the currently loaded model's TFLite metadata.
  public var labels: [String] {
    loadedLabels
  }

  /// Registers a callback invoked on MediaPipe's callback queue whenever a `LIVE_STREAM` frame
  /// finishes segmentation.
  public nonisolated func setLiveStreamHandler(
    _ handler: (@Sendable (Result<ImageSegmenterOutput, ImageSegmenterError>) -> Void)?
  ) {
    liveStreamState.withLock { state in
      state.handler = handler
    }
  }

  /// Loads or reloads `ImageSegmenter` with the requested model, delegate, running mode, and mask
  /// outputs.
  ///
  /// Returns the elapsed model load time in milliseconds and the model's metadata label list.
  @discardableResult
  public func load(
    model: ImageSegmenterModelOption = .deepLabV3,
    delegate: ImageSegmenterDelegateOption = .cpu,
    runningMode: ImageSegmenterRunningMode = .image,
    outputCategoryMask: Bool = true,
    outputConfidenceMasks: Bool = true
  ) throws -> (loadTimeMs: Double, labels: [String]) {
    close()

    guard outputCategoryMask || outputConfidenceMasks else {
      throw ImageSegmenterError.initializationFailed(
        "At least one of outputCategoryMask or outputConfidenceMasks must be enabled."
      )
    }

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw ImageSegmenterError.initializationFailed(error.localizedDescription)
    }

    var options = ImageSegmenterOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = delegate.mediaPipeDelegate
    options.runningMode = runningMode.mediaPipeRunningMode
    options.outputCategoryMask = outputCategoryMask
    options.outputConfidenceMasks = outputConfidenceMasks
    if runningMode == .liveStream {
      let loadGeneration = liveStreamState.withLock { $0.generation }
      // The helper owns the bridge: once it is released or reloaded, stale results are dropped.
      options.liveStreamResultHandler = { [weak liveStreamBridge] outcome, timestampMs in
        liveStreamBridge?.didFinishSegmentation(
          outcome,
          timestampInMilliseconds: timestampMs,
          expectedGeneration: loadGeneration
        )
      }
    }

    let start = ContinuousClock.now
    let created: ImageSegmenter
    do {
      created = try ImageSegmenter(options: options)
    } catch {
      if delegate == .gpu {
        throw ImageSegmenterError.gpuUnsupported(error.localizedDescription)
      }
      throw ImageSegmenterError.initializationFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)

    let labels = created.labels
    segmenter = created
    loadedModel = model
    loadedDelegate = delegate
    loadedRunningMode = runningMode
    loadedLabels = labels

    if runningMode == .liveStream {
      // `ImageSegmenter` is not `Sendable`: every `LIVE_STREAM` call on it is made under this lock.
      liveStreamState.withLockUnchecked { state in
        state.segmenter = created
        state.model = model
        state.delegate = delegate
        state.labels = labels
        state.pendingStartByTimestamp.removeAll(keepingCapacity: true)
      }
    }

    return (elapsedMs, labels)
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    liveStreamState.withLock { state in
      state.generation &+= 1
      state.segmenter = nil
      state.labels = []
      state.pendingStartByTimestamp.removeAll(keepingCapacity: true)
    }
    segmenter = nil
    loadedLabels = []
  }

  /// Performs synchronous single-image segmentation (`IMAGE` mode).
  public func segment(image: CGImage) throws -> ImageSegmenterOutput {
    guard let segmenter else { throw ImageSegmenterError.notInitialized }
    guard loadedRunningMode == .image else {
      throw ImageSegmenterError.invalidMode(expected: .image, actual: loadedRunningMode)
    }

    let normalized = try Self.makeMediaPipeImage(from: image)
    let start = ContinuousClock.now
    let result: ImageSegmenterResult
    do {
      result = try segmenter.segment(image: normalized)
    } catch {
      if loadedDelegate == .gpu {
        throw ImageSegmenterError.gpuUnsupported(error.localizedDescription)
      }
      throw ImageSegmenterError.inferenceFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)

    return try Self.extractOutput(
      from: result,
      labels: loadedLabels,
      model: loadedModel,
      delegate: loadedDelegate,
      inferenceTimeMs: elapsedMs,
      timestampMs: 0
    )
  }

  /// Performs synchronous video-frame segmentation (`VIDEO` mode) at a monotonically increasing
  /// millisecond timestamp.
  public func segment(
    videoFrame image: CGImage,
    timestampInMilliseconds: Int
  ) throws -> ImageSegmenterOutput {
    guard let segmenter else { throw ImageSegmenterError.notInitialized }
    guard loadedRunningMode == .video else {
      throw ImageSegmenterError.invalidMode(expected: .video, actual: loadedRunningMode)
    }

    let normalized = try Self.makeMediaPipeImage(from: image)
    let start = ContinuousClock.now
    let result: ImageSegmenterResult
    do {
      result = try segmenter.segment(
        videoFrame: normalized,
        timestampInMilliseconds: timestampInMilliseconds
      )
    } catch {
      if loadedDelegate == .gpu {
        throw ImageSegmenterError.gpuUnsupported(error.localizedDescription)
      }
      throw ImageSegmenterError.inferenceFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)

    return try Self.extractOutput(
      from: result,
      labels: loadedLabels,
      model: loadedModel,
      delegate: loadedDelegate,
      inferenceTimeMs: elapsedMs,
      timestampMs: timestampInMilliseconds
    )
  }

  /// Submits a still `CGImage` to an active `LIVE_STREAM` segmenter (primarily for tests and
  /// deterministic harnesses).
  public func segmentAsync(
    image: CGImage,
    timestampInMilliseconds: Int
  ) throws {
    guard loadedRunningMode == .liveStream else {
      throw ImageSegmenterError.invalidMode(expected: .liveStream, actual: loadedRunningMode)
    }
    let normalized = try Self.makeMediaPipeImage(from: image)
    let start = ContinuousClock.now
    try liveStreamState.withLock { state in
      guard let activeSegmenter = state.segmenter else {
        throw ImageSegmenterError.notInitialized
      }
      state.pendingStartByTimestamp[timestampInMilliseconds] = start
      do {
        try activeSegmenter.segmentAsync(
          image: normalized,
          timestampInMilliseconds: timestampInMilliseconds
        )
      } catch {
        state.pendingStartByTimestamp.removeValue(forKey: timestampInMilliseconds)
        if state.delegate == .gpu {
          throw ImageSegmenterError.gpuUnsupported(error.localizedDescription)
        }
        throw ImageSegmenterError.inferenceFailed(error.localizedDescription)
      }
    }
  }

  /// Computes aspect-preserving target dimensions with longest edge capped at `maxDimension`.
  internal nonisolated static func liveStreamTargetSize(
    width: Int,
    height: Int,
    maxDimension: Int = 512
  ) -> (width: Int, height: Int) {
    guard width > 0, height > 0, maxDimension > 0, max(width, height) > maxDimension else {
      return (width, height)
    }
    let scale = Double(maxDimension) / Double(max(width, height))
    return (
      max(1, Int((Double(width) * scale).rounded())),
      max(1, Int((Double(height) * scale).rounded()))
    )
  }

  /// Submits a live camera `CMSampleBuffer` directly on the capture queue without hopping actors
  /// or retaining buffers asynchronously.
  public nonisolated func segmentLiveStreamSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation = .up,
    timestampInMilliseconds: Int,
    maxDimension: Int = 512
  ) throws {
    let mpImage: MPImage
    do {
      mpImage = try Self.makeLiveStreamMediaPipeImage(
        from: sampleBuffer,
        orientation: orientation,
        maxDimension: maxDimension
      )
    } catch let error as ImageSegmenterError {
      throw error
    } catch {
      throw ImageSegmenterError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    try liveStreamState.withLock { state in
      guard let activeSegmenter = state.segmenter else {
        throw ImageSegmenterError.notInitialized
      }
      state.pendingStartByTimestamp[timestampInMilliseconds] = start
      do {
        try activeSegmenter.segmentAsync(
          image: mpImage,
          timestampInMilliseconds: timestampInMilliseconds
        )
      } catch {
        state.pendingStartByTimestamp.removeValue(forKey: timestampInMilliseconds)
        if state.delegate == .gpu {
          throw ImageSegmenterError.gpuUnsupported(error.localizedDescription)
        }
        throw ImageSegmenterError.inferenceFailed(error.localizedDescription)
      }
    }
  }

  private nonisolated static func makeLiveStreamMediaPipeImage(
    from sampleBuffer: CMSampleBuffer,
    orientation: CGImagePropertyOrientation,
    maxDimension: Int
  ) throws -> MPImage {
    if orientation == .up,
      maxDimension > 0,
      let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
      CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA
    {
      let srcWidth = CVPixelBufferGetWidth(pixelBuffer)
      let srcHeight = CVPixelBufferGetHeight(pixelBuffer)
      let (targetWidth, targetHeight) = liveStreamTargetSize(
        width: srcWidth,
        height: srcHeight,
        maxDimension: maxDimension
      )
      if targetWidth < srcWidth || targetHeight < srcHeight {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
          throw ImageSegmenterError.invalidImage("Failed to lock camera pixel buffer.")
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
          throw ImageSegmenterError.invalidImage("Camera pixel buffer has no base address.")
        }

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
          return try MPImage(rgbaData: rgba, width: targetWidth, height: targetHeight)
        }
      }
    }

    return try MPImage(
      sampleBuffer: sampleBuffer,
      orientation: mpImageOrientation(from: orientation)
    )
  }

  // MARK: - Image Normalization & Mask Extraction

  /// Normalizes a `CGImage` into an 8-bit sRGB RGBA image, optionally capping the longest side to
  /// `maxDimension` pixels.
  public nonisolated static func normalizedRGBAImage(
    _ image: CGImage,
    maxDimension: CGFloat? = nil
  ) -> CGImage? {
    guard let resized = SampleImageIO.normalizeCGImage(image, maxDimension: maxDimension) else {
      return nil
    }
    if resized.colorSpace?.model == .rgb && resized.bitsPerComponent == 8 {
      return resized
    }

    let width = resized.width
    let height = resized.height
    guard width > 0, height > 0 else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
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
    context.draw(resized, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }

  private static func makeMediaPipeImage(from image: CGImage) throws -> MPImage {
    guard image.width > 0, image.height > 0 else {
      throw ImageSegmenterError.invalidImage("Input image has zero dimensions.")
    }
    if image.colorSpace?.model == .rgb, let mpImage = try? MPImage(cgImage: image) {
      return mpImage
    }
    guard let upright = normalizedRGBAImage(image) else {
      throw ImageSegmenterError.invalidImage("Unable to decode image into an RGBA pixel buffer.")
    }
    do {
      return try MPImage(cgImage: upright)
    } catch {
      throw ImageSegmenterError.invalidImage(error.localizedDescription)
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

  fileprivate nonisolated static func extractOutput(
    from result: ImageSegmenterResult,
    labels: [String],
    model: ImageSegmenterModelOption,
    delegate: ImageSegmenterDelegateOption,
    inferenceTimeMs: Double,
    timestampMs: Int
  ) throws -> ImageSegmenterOutput {
    let referenceMask = result.categoryMask ?? result.confidenceMasks?.first
    guard let referenceMask else {
      throw ImageSegmenterError.inferenceFailed("Model produced neither a category nor confidence mask.")
    }

    let width = Int(referenceMask.width)
    let height = Int(referenceMask.height)
    let totalPixels = width * height
    guard width > 0, height > 0 else {
      throw ImageSegmenterError.inferenceFailed("Segmentation mask dimensions are invalid.")
    }

    let hasBackgroundLabel = labels.contains { $0.caseInsensitiveCompare("background") == .orderedSame }

    var categoryMaskData: Data?
    var classes: [ImageSegmenterClassStats] = []

    if let categoryMask = result.categoryMask {
      let values = categoryMask.uint8Elements
      categoryMaskData = Data(values)

      var counts = [Int](repeating: 0, count: 256)
      var sumX = [Double](repeating: 0.0, count: 256)
      var sumY = [Double](repeating: 0.0, count: 256)

      values.withUnsafeBufferPointer { srcBuf in
        counts.withUnsafeMutableBufferPointer { countsBuf in
          sumX.withUnsafeMutableBufferPointer { sumXBuf in
            sumY.withUnsafeMutableBufferPointer { sumYBuf in
              guard let srcBase = srcBuf.baseAddress,
                let countsBase = countsBuf.baseAddress,
                let sumXBase = sumXBuf.baseAddress,
                let sumYBase = sumYBuf.baseAddress
              else { return }
              for y in 0..<height {
                let rowOffset = y * width
                let yDouble = Double(y)
                for x in 0..<width {
                  let cat = Int(srcBase[rowOffset + x])
                  countsBase[cat] += 1
                  sumXBase[cat] += Double(x)
                  sumYBase[cat] += yDouble
                }
              }
            }
          }
        }
      }

      classes = buildClassStats(
        counts: counts,
        sumX: sumX,
        sumY: sumY,
        width: width,
        height: height,
        labels: labels,
        hasBackgroundLabel: hasBackgroundLabel
      )
    }

    var confidenceStats: [ImageSegmenterConfidenceStats] = []
    var confidencePlanes: [ImageSegmenterConfidencePlane] = []

    if let confidenceMasks = result.confidenceMasks, !confidenceMasks.isEmpty {
      let maxPreviewSide = 512
      let longest = max(width, height)
      let previewWidth: Int
      let previewHeight: Int
      if longest > maxPreviewSide {
        let scale = Double(maxPreviewSide) / Double(longest)
        previewWidth = max(1, Int((Double(width) * scale).rounded()))
        previewHeight = max(1, Int((Double(height) * scale).rounded()))
      } else {
        previewWidth = width
        previewHeight = height
      }

      let threshold: Float = 0.5
      for (index, mask) in confidenceMasks.enumerated() {
        let mWidth = Int(mask.width)
        let mHeight = Int(mask.height)
        let mCount = mWidth * mHeight
        guard mWidth > 0, mHeight > 0 else { continue }

        let values = mask.float32Elements
        var minVal = Float.greatestFiniteMagnitude
        var peak = -Float.greatestFiniteMagnitude
        var nonFiniteCount = 0
        var sumVal = 0.0
        var activeCount = 0
        var activeSumX = 0.0
        var activeSumY = 0.0

        for y in 0..<mHeight {
          let rowOffset = y * mWidth
          let yDouble = Double(y)
          for x in 0..<mWidth {
            let value = values[rowOffset + x]
            if value.isFinite {
              if value < minVal { minVal = value }
              if value > peak { peak = value }
              sumVal += Double(value)
              if value > threshold {
                activeCount += 1
                activeSumX += Double(x)
                activeSumY += yDouble
              }
            } else {
              nonFiniteCount += 1
            }
          }
        }

        let resolvedMin = minVal == Float.greatestFiniteMagnitude ? 0.0 : minVal
        let resolvedPeak = peak == -Float.greatestFiniteMagnitude ? 0.0 : peak
        let label = resolveLabel(
          for: index,
          labels: labels,
          hasBackgroundLabel: hasBackgroundLabel
        )
        let centroid: NormalizedPoint? =
          activeCount > 0
          ? NormalizedPoint(
            x: activeSumX / (Double(activeCount) * Double(mWidth)),
            y: activeSumY / (Double(activeCount) * Double(mHeight))
          )
          : nil

        confidenceStats.append(
          ImageSegmenterConfidenceStats(
            categoryIndex: index,
            label: label,
            width: mWidth,
            height: mHeight,
            channels: 1,
            activeFraction: Double(activeCount) / Double(mCount),
            minConfidence: resolvedMin,
            peakConfidence: resolvedPeak,
            meanConfidence: sumVal / Double(mCount),
            nonFiniteCount: nonFiniteCount,
            centroid: centroid
          )
        )

        var previewBytes = [UInt8](repeating: 0, count: previewWidth * previewHeight)
        for py in 0..<previewHeight {
          let sy = min(mHeight - 1, (py * mHeight) / previewHeight)
          let srcRow = sy * mWidth
          let dstRow = py * previewWidth
          for px in 0..<previewWidth {
            let sx = min(mWidth - 1, (px * mWidth) / previewWidth)
            let clamped = max(0.0, min(1.0, values[srcRow + sx]))
            previewBytes[dstRow + px] = UInt8((clamped * 255.0).rounded())
          }
        }

        confidencePlanes.append(
          ImageSegmenterConfidencePlane(
            categoryIndex: index,
            label: label,
            width: previewWidth,
            height: previewHeight,
            bytes: Data(previewBytes)
          )
        )
      }

      // If only confidence masks were requested (no categoryMask), derive summary classes from
      // confidence stats so consumers still have structured class metrics.
      if classes.isEmpty {
        classes = confidenceStats.map { stat in
          let isBg = isBackgroundCategory(
            index: stat.categoryIndex,
            label: stat.label,
            hasBackgroundLabel: hasBackgroundLabel
          )
          return ImageSegmenterClassStats(
            categoryIndex: stat.categoryIndex,
            label: stat.label,
            isBackground: isBg,
            pixelCount: Int((stat.activeFraction * Double(totalPixels)).rounded()),
            fraction: stat.activeFraction,
            centroid: stat.centroid,
            color: SegmentationMaskRenderer.color(
              forCategoryIndex: stat.categoryIndex,
              isBackground: isBg
            )
          )
        }
        .sorted { lhs, rhs in
          if lhs.isBackground != rhs.isBackground { return !lhs.isBackground }
          return lhs.fraction > rhs.fraction
        }
      }
    }

    let qualityScores = result.qualityScores

    return ImageSegmenterOutput(
      width: width,
      height: height,
      labels: labels,
      classes: classes,
      categoryMaskData: categoryMaskData,
      confidenceStats: confidenceStats,
      confidencePlanes: confidencePlanes,
      qualityScores: qualityScores,
      inferenceTimeMs: inferenceTimeMs,
      timestampMs: timestampMs,
      model: model,
      delegate: delegate
    )
  }

  private nonisolated static func resolveLabel(
    for index: Int,
    labels: [String],
    hasBackgroundLabel: Bool
  ) -> String {
    if index >= 0, index < labels.count {
      let raw = labels[index].trimmingCharacters(in: .whitespacesAndNewlines)
      return raw.isEmpty ? "class_\(index)" : raw
    }
    if !hasBackgroundLabel {
      // Single-class selfie models place person pixels at 0 ("selfie") and background at 255.
      return "background"
    }
    return "class_\(index)"
  }

  private nonisolated static func isBackgroundCategory(
    index: Int,
    label: String,
    hasBackgroundLabel: Bool
  ) -> Bool {
    if label.caseInsensitiveCompare("background") == .orderedSame {
      return true
    }
    if !hasBackgroundLabel && index >= 1 {
      return true
    }
    return false
  }

  private nonisolated static func buildClassStats(
    counts: [Int],
    sumX: [Double],
    sumY: [Double],
    width: Int,
    height: Int,
    labels: [String],
    hasBackgroundLabel: Bool
  ) -> [ImageSegmenterClassStats] {
    let totalPixels = Double(width * height)
    var results: [ImageSegmenterClassStats] = []
    results.reserveCapacity(8)

    for index in 0..<256 {
      let count = counts[index]
      guard count > 0 else { continue }
      let label = resolveLabel(
        for: index,
        labels: labels,
        hasBackgroundLabel: hasBackgroundLabel
      )
      let isBg = isBackgroundCategory(
        index: index,
        label: label,
        hasBackgroundLabel: hasBackgroundLabel
      )
      let centroid = NormalizedPoint(
        x: sumX[index] / (Double(count) * Double(width)),
        y: sumY[index] / (Double(count) * Double(height))
      )
      results.append(
        ImageSegmenterClassStats(
          categoryIndex: index,
          label: label,
          isBackground: isBg,
          pixelCount: count,
          fraction: Double(count) / totalPixels,
          centroid: centroid,
          color: SegmentationMaskRenderer.color(forCategoryIndex: index, isBackground: isBg)
        )
      )
    }

    return results.sorted { lhs, rhs in
      if lhs.isBackground != rhs.isBackground { return !lhs.isBackground }
      return lhs.fraction > rhs.fraction
    }
  }

  fileprivate nonisolated static func elapsedMilliseconds(
    since start: ContinuousClock.Instant
  ) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}

// MARK: - Fast Pure-Swift Mask Renderer

/// Renders category masks and confidence heatmaps into crisp RGBA `CGImage` overlays using
/// precomputed 256-entry premultiplied RGBA lookup tables.
public enum SegmentationMaskRenderer {
  /// Neutral slate swatch used for background in legends.
  public static let backgroundLegendColor = SegmentationRGBAColor(red: 100, green: 116, blue: 139)

  /// Crisp dark slate backdrop for background pixels in Mask-Only mode.
  private static let maskModeBackgroundRGBA: (UInt8, UInt8, UInt8, UInt8) = (26, 31, 38, 255)

  /// Curated high-contrast 21-color palette tuned for Pascal VOC, Selfie Multiclass, and Hair.
  ///
  /// Key class highlights:
  /// - 0 (selfie foreground): MediaPipe Teal `#00B4C5`
  /// - 1 (hair / aeroplane): Vivid Violet `#8B5CF6`
  /// - 2 (body-skin / bicycle): Warm Amber `#F59E0B`
  /// - 3 (face-skin / bird): Coral Rose `#F43F5E`
  /// - 4 (clothes / boat): MediaPipe Teal `#06B6D4`
  /// - 5 (others / bottle): Emerald `#10B981`
  /// - 8 (cat): Vivid Coral Orange `#F97316`
  /// - 12 (dog): MediaPipe Teal `#06B6D4`
  /// - 13 (horse): Warm Gold `#F59E0B`
  /// - 15 (person): MediaPipe Teal `#00B4C5`
  private static let foregroundPalette: [SegmentationRGBAColor] = [
    SegmentationRGBAColor(red: 0, green: 180, blue: 197),    // 0: selfie foreground (MediaPipe Teal)
    SegmentationRGBAColor(red: 139, green: 92, blue: 246),   // 1: hair / aeroplane (Vivid Violet)
    SegmentationRGBAColor(red: 245, green: 158, blue: 11),   // 2: body-skin / bicycle (Warm Amber)
    SegmentationRGBAColor(red: 244, green: 63, blue: 94),    // 3: face-skin / bird (Coral Rose)
    SegmentationRGBAColor(red: 6, green: 182, blue: 212),    // 4: clothes / boat (Cyan Teal)
    SegmentationRGBAColor(red: 16, green: 185, blue: 129),   // 5: others / bottle (Emerald)
    SegmentationRGBAColor(red: 59, green: 130, blue: 246),   // 6: bus (Sky Blue)
    SegmentationRGBAColor(red: 236, green: 72, blue: 153),   // 7: car (Hot Pink)
    SegmentationRGBAColor(red: 249, green: 115, blue: 22),   // 8: cat (Vivid Orange)
    SegmentationRGBAColor(red: 168, green: 85, blue: 247),   // 9: chair (Purple)
    SegmentationRGBAColor(red: 132, green: 204, blue: 22),   // 10: cow (Lime)
    SegmentationRGBAColor(red: 234, green: 179, blue: 8),    // 11: dining table (Yellow)
    SegmentationRGBAColor(red: 6, green: 182, blue: 212),    // 12: dog (MediaPipe Cyan)
    SegmentationRGBAColor(red: 245, green: 158, blue: 11),   // 13: horse (Amber Gold)
    SegmentationRGBAColor(red: 239, green: 68, blue: 68),    // 14: motorbike (Coral Red)
    SegmentationRGBAColor(red: 0, green: 180, blue: 197),    // 15: person (MediaPipe Teal)
    SegmentationRGBAColor(red: 34, green: 197, blue: 94),    // 16: potted plant (Leaf Green)
    SegmentationRGBAColor(red: 99, green: 102, blue: 241),   // 17: sheep (Indigo)
    SegmentationRGBAColor(red: 217, green: 70, blue: 239),   // 18: sofa (Fuchsia)
    SegmentationRGBAColor(red: 20, green: 184, blue: 166),   // 19: train (Seafoam)
    SegmentationRGBAColor(red: 14, green: 165, blue: 233),   // 20: tv (Cerulean)
  ]

  /// Returns a deterministic display color for `categoryIndex`.
  public static func color(forCategoryIndex index: Int, isBackground: Bool) -> SegmentationRGBAColor {
    if isBackground {
      return backgroundLegendColor
    }
    return foregroundPalette[abs(index) % foregroundPalette.count]
  }

  /// Renders a `CGImage` representing `output` in the requested `style`.
  ///
  /// - Parameters:
  ///   - output: Segmentation result snapshot.
  ///   - style: `.overlay`, `.mask`, or `.confidence`.
  ///   - overlayOpacity: Alpha in `[0, 1]` used for translucent overlay pixels.
  ///   - highlightedCategoryIndex: Optional category to isolate (in `.overlay`/`.mask`) or visualize
  ///     (in `.confidence`).
  public static func renderMaskImage(
    for output: ImageSegmenterOutput,
    style: ImageSegmenterDisplayStyle,
    overlayOpacity: Double = 0.58,
    highlightedCategoryIndex: Int? = nil
  ) -> CGImage? {
    switch style {
    case .overlay, .mask:
      guard let categoryData = output.categoryMaskData else {
        // Fallback to confidence heatmap if only confidence masks were computed.
        return renderConfidenceHeatmap(
          for: output,
          categoryIndex: highlightedCategoryIndex ?? output.defaultConfidenceCategoryIndex
        )
      }
      return renderCategoryMask(
        data: categoryData,
        width: output.width,
        height: output.height,
        classes: output.classes,
        labels: output.labels,
        opaqueMaskMode: style == .mask,
        overlayOpacity: overlayOpacity,
        highlightedCategoryIndex: highlightedCategoryIndex
      )

    case .confidence:
      let targetIndex = highlightedCategoryIndex ?? output.defaultConfidenceCategoryIndex
      return renderConfidenceHeatmap(for: output, categoryIndex: targetIndex)
    }
  }

  private static func renderCategoryMask(
    data: Data,
    width: Int,
    height: Int,
    classes: [ImageSegmenterClassStats],
    labels: [String],
    opaqueMaskMode: Bool,
    overlayOpacity: Double,
    highlightedCategoryIndex: Int?
  ) -> CGImage? {
    let pixelCount = width * height
    guard pixelCount > 0, data.count >= pixelCount else { return nil }

    let hasBackgroundLabel = labels.contains { $0.caseInsensitiveCompare("background") == .orderedSame }
    let clampedOpacity = max(0.05, min(1.0, overlayOpacity))
    let fgAlpha = opaqueMaskMode ? UInt8(255) : UInt8((clampedOpacity * 255.0).rounded())

    // Build 256-entry premultiplied RGBA LUT once per frame.
    var lut = [UInt8](repeating: 0, count: 256 * 4)
    for idx in 0..<256 {
      let label: String
      if idx < labels.count {
        label = labels[idx]
      } else if !hasBackgroundLabel {
        label = "background"
      } else {
        label = "class_\(idx)"
      }
      let isBg = label.caseInsensitiveCompare("background") == .orderedSame
        || (!hasBackgroundLabel && idx >= 1)

      let baseOffset = idx * 4
      if let isolated = highlightedCategoryIndex {
        if idx == isolated {
          let c = isBg ? backgroundLegendColor : color(forCategoryIndex: idx, isBackground: false)
          let a: UInt8 = opaqueMaskMode ? 255 : max(fgAlpha, 178)
          lut[baseOffset] = premultiply(c.red, alpha: a)
          lut[baseOffset + 1] = premultiply(c.green, alpha: a)
          lut[baseOffset + 2] = premultiply(c.blue, alpha: a)
          lut[baseOffset + 3] = a
        } else if opaqueMaskMode {
          lut[baseOffset] = maskModeBackgroundRGBA.0
          lut[baseOffset + 1] = maskModeBackgroundRGBA.1
          lut[baseOffset + 2] = maskModeBackgroundRGBA.2
          lut[baseOffset + 3] = maskModeBackgroundRGBA.3
        } else {
          // Subtle dim over non-selected pixels so the isolated class pops cleanly.
          let dimAlpha: UInt8 = 90
          lut[baseOffset] = premultiply(12, alpha: dimAlpha)
          lut[baseOffset + 1] = premultiply(16, alpha: dimAlpha)
          lut[baseOffset + 2] = premultiply(22, alpha: dimAlpha)
          lut[baseOffset + 3] = dimAlpha
        }
      } else if isBg {
        if opaqueMaskMode {
          lut[baseOffset] = maskModeBackgroundRGBA.0
          lut[baseOffset + 1] = maskModeBackgroundRGBA.1
          lut[baseOffset + 2] = maskModeBackgroundRGBA.2
          lut[baseOffset + 3] = maskModeBackgroundRGBA.3
        } else {
          // Transparent background in Overlay mode so the original photo shines through.
          lut[baseOffset] = 0
          lut[baseOffset + 1] = 0
          lut[baseOffset + 2] = 0
          lut[baseOffset + 3] = 0
        }
      } else {
        let c = color(forCategoryIndex: idx, isBackground: false)
        lut[baseOffset] = premultiply(c.red, alpha: fgAlpha)
        lut[baseOffset + 1] = premultiply(c.green, alpha: fgAlpha)
        lut[baseOffset + 2] = premultiply(c.blue, alpha: fgAlpha)
        lut[baseOffset + 3] = fgAlpha
      }
    }

    var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
    data.withUnsafeBytes { srcRaw in
      lut.withUnsafeBufferPointer { lutBuf in
        rgba.withUnsafeMutableBufferPointer { dst in
          guard let src = srcRaw.bindMemory(to: UInt8.self).baseAddress,
            let lutBase = lutBuf.baseAddress,
            let dstBase = dst.baseAddress
          else { return }
          for i in 0..<pixelCount {
            let lutIdx = Int(src[i]) * 4
            let dstIdx = i * 4
            dstBase[dstIdx] = lutBase[lutIdx]
            dstBase[dstIdx + 1] = lutBase[lutIdx + 1]
            dstBase[dstIdx + 2] = lutBase[lutIdx + 2]
            dstBase[dstIdx + 3] = lutBase[lutIdx + 3]
          }
        }
      }
    }

    return SampleImageIO.makeRGBAImage(bytes: rgba, width: width, height: height, premultiplied: true)
  }

  private static func renderConfidenceHeatmap(
    for output: ImageSegmenterOutput,
    categoryIndex: Int?
  ) -> CGImage? {
    let plane: ImageSegmenterConfidencePlane?
    if let categoryIndex {
      plane = output.confidencePlanes.first { $0.categoryIndex == categoryIndex }
        ?? output.confidencePlanes.first
    } else {
      plane = output.confidencePlanes.first
    }
    guard let plane else { return nil }

    let pixelCount = plane.width * plane.height
    guard pixelCount > 0, plane.bytes.count >= pixelCount else { return nil }

    // 256-entry smooth MediaPipe Teal -> Emerald -> Amber -> Coral heatmap LUT.
    var lut = [UInt8](repeating: 0, count: 256 * 4)
    for level in 0..<256 {
      let t = Double(level) / 255.0
      let baseOffset = level * 4
      if t < 0.04 {
        lut[baseOffset] = 0
        lut[baseOffset + 1] = 0
        lut[baseOffset + 2] = 0
        lut[baseOffset + 3] = 0
        continue
      }

      let rgb: (Double, Double, Double)
      if t < 0.35 {
        let u = (t - 0.04) / 0.31
        rgb = lerpRGB((0, 95, 104), (18, 181, 203), t: u)
      } else if t < 0.70 {
        let u = (t - 0.35) / 0.35
        rgb = lerpRGB((18, 181, 203), (52, 211, 153), t: u)
      } else if t < 0.90 {
        let u = (t - 0.70) / 0.20
        rgb = lerpRGB((52, 211, 153), (251, 191, 36), t: u)
      } else {
        let u = (t - 0.90) / 0.10
        rgb = lerpRGB((251, 191, 36), (244, 63, 94), t: u)
      }

      let alphaFraction = min(0.84, 0.14 + 0.70 * pow(t, 0.75))
      let a = UInt8((alphaFraction * 255.0).rounded())
      lut[baseOffset] = premultiply(UInt8(rgb.0.rounded()), alpha: a)
      lut[baseOffset + 1] = premultiply(UInt8(rgb.1.rounded()), alpha: a)
      lut[baseOffset + 2] = premultiply(UInt8(rgb.2.rounded()), alpha: a)
      lut[baseOffset + 3] = a
    }

    var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
    plane.bytes.withUnsafeBytes { srcRaw in
      lut.withUnsafeBufferPointer { lutBuf in
        rgba.withUnsafeMutableBufferPointer { dst in
          guard let src = srcRaw.bindMemory(to: UInt8.self).baseAddress,
            let lutBase = lutBuf.baseAddress,
            let dstBase = dst.baseAddress
          else { return }
          for i in 0..<pixelCount {
            let lutIdx = Int(src[i]) * 4
            let dstIdx = i * 4
            dstBase[dstIdx] = lutBase[lutIdx]
            dstBase[dstIdx + 1] = lutBase[lutIdx + 1]
            dstBase[dstIdx + 2] = lutBase[lutIdx + 2]
            dstBase[dstIdx + 3] = lutBase[lutIdx + 3]
          }
        }
      }
    }

    return SampleImageIO.makeRGBAImage(
      bytes: rgba,
      width: plane.width,
      height: plane.height,
      premultiplied: true
    )
  }

  private static func premultiply(_ channel: UInt8, alpha: UInt8) -> UInt8 {
    UInt8((Int(channel) * Int(alpha) + 127) / 255)
  }

  private static func lerpRGB(
    _ a: (Double, Double, Double),
    _ b: (Double, Double, Double),
    t: Double
  ) -> (Double, Double, Double) {
    let clamped = max(0.0, min(1.0, t))
    return (
      a.0 + (b.0 - a.0) * clamped,
      a.1 + (b.1 - a.1) * clamped,
      a.2 + (b.2 - a.2) * clamped
    )
  }
}
