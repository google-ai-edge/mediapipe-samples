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

import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import MediaPipeSampleUI
@preconcurrency private import MediaPipeTasksVision
import UIKit

/// Bundled MediaPipe Interactive Segmenter models.
public enum InteractiveSegmenterModelOption: String, CaseIterable, Identifiable, Sendable {
  case magicTouch = "magic_touch"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .magicTouch: return "MagicTouch"
    }
  }

  public var fullName: String {
    switch self {
    case .magicTouch: return "MagicTouch Interactive Segmenter"
    }
  }

  public var resourceName: String {
    switch self {
    case .magicTouch: return "interactive_segmentation"
    }
  }

  public var fileExtension: String {
    switch self {
    case .magicTouch: return "task"
    }
  }

  public var assetFilename: String {
    "\(resourceName).\(fileExtension)"
  }
}

/// Hardware execution delegate supported by `InteractiveSegmenter`.
public enum InteractiveSegmenterDelegateOption: String, CaseIterable, Identifiable, Sendable {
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
    case .cpu: return .CPU
    case .gpu: return .GPU
    }
  }
}

/// User interaction brush modes supported by MagicTouch `Stroke` segmentation.
public enum InteractiveBrushMode: String, CaseIterable, Identifiable, Hashable, Sendable {
  case positive
  case negative
  case lasso

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .positive: return "Select"
    case .negative: return "Exclude"
    case .lasso: return "Lasso"
    }
  }

  public var systemImage: String {
    switch self {
    case .positive: return "plus.circle.fill"
    case .negative: return "minus.circle.fill"
    case .lasso: return "lasso"
    }
  }

  public var hintText: String {
    switch self {
    case .positive: return "Tap or scribble on an object to select it"
    case .negative: return "Tap or draw across areas to remove from selection"
    case .lasso: return "Draw a loop around an object to select it"
    }
  }

  fileprivate var mediaPipeBrushMode: BrushMode {
    switch self {
    case .positive: return .positive
    case .negative: return .negative
    case .lasso: return .lasso
    }
  }
}

/// Display presentation styles for the generated segmentation mask.
public enum InteractiveMaskDisplayStyle: String, CaseIterable, Identifiable, Hashable, Sendable {
  case overlay
  case cutout

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .overlay: return "Overlay"
    case .cutout: return "Cutout"
    }
  }

  public var systemImage: String {
    switch self {
    case .overlay: return "square.on.square"
    case .cutout: return "scissors"
    }
  }
}

/// Normalized 2D coordinate in `[0.0, 1.0]` image space (origin at top-left).
public struct NormalizedPoint: Equatable, Hashable, Sendable {
  public let x: Double
  public let y: Double

  public init(x: Double, y: Double) {
    self.x = min(max(x, 0.0), 1.0)
    self.y = min(max(y, 0.0), 1.0)
  }

  public var cgPoint: CGPoint {
    CGPoint(x: x, y: y)
  }
}

/// A user-drawn point, scribble, exclusion stroke, or lasso loop in normalized image coordinates.
public struct InteractiveStroke: Identifiable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let brushMode: InteractiveBrushMode
  public let points: [NormalizedPoint]
  public let isCompleted: Bool

  public init(
    id: UUID = UUID(),
    brushMode: InteractiveBrushMode,
    points: [NormalizedPoint],
    isCompleted: Bool = true
  ) {
    self.id = id
    self.brushMode = brushMode
    self.points = points
    self.isCompleted = isCompleted
  }

  /// Creates a single-point selection or exclusion stroke.
  public static func point(
    _ point: NormalizedPoint,
    brushMode: InteractiveBrushMode = .positive
  ) -> InteractiveStroke {
    InteractiveStroke(brushMode: brushMode, points: [point], isCompleted: true)
  }

  /// Creates a linearly interpolated stroke between two normalized points.
  public static func line(
    from start: NormalizedPoint,
    to end: NormalizedPoint,
    steps: Int = 25,
    brushMode: InteractiveBrushMode
  ) -> InteractiveStroke {
    let count = max(2, steps)
    let pts = (0..<count).map { index in
      let t = Double(index) / Double(count - 1)
      return NormalizedPoint(
        x: start.x + (end.x - start.x) * t,
        y: start.y + (end.y - start.y) * t
      )
    }
    return InteractiveStroke(brushMode: brushMode, points: pts, isCompleted: true)
  }

  /// Creates a closed rectangular lasso stroke matching the validation spec box `[x0, y0, x1, y1]`.
  public static func lassoBox(
    minX: Double,
    minY: Double,
    maxX: Double,
    maxY: Double
  ) -> InteractiveStroke {
    let pts = [
      NormalizedPoint(x: minX, y: minY),
      NormalizedPoint(x: maxX, y: minY),
      NormalizedPoint(x: maxX, y: maxY),
      NormalizedPoint(x: minX, y: maxY),
      NormalizedPoint(x: minX, y: minY),
    ]
    return InteractiveStroke(brushMode: .lasso, points: pts, isCompleted: true)
  }

  fileprivate func toMediaPipeStroke() -> Stroke {
    let keypoints = points.map { point in
      NormalizedKeypoint(location: point.cgPoint, label: nil, score: 0.0)
    }
    return Stroke(
      points: keypoints,
      brushMode: brushMode.mediaPipeBrushMode,
      isCompleted: isCompleted
    )
  }
}

/// Normalized axis-aligned bounding box of selected foreground mask pixels.
public struct InteractiveMaskBounds: Equatable, Hashable, Sendable {
  public let minX: Double
  public let minY: Double
  public let maxX: Double
  public let maxY: Double

  public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
    self.minX = minX
    self.minY = minY
    self.maxX = maxX
    self.maxY = maxY
  }
}

/// Structured, Sendable output of an interactive segmentation inference pass.
public struct InteractiveSegmentationResult: Equatable, Sendable {
  public static let defaultThreshold: Float = 0.5

  public let maskWidth: Int
  public let maskHeight: Int
  /// Row-major (`y * maskWidth + x`) foreground confidence values in `[0.0, 1.0]`.
  public let confidenceMask: [Float]
  public let threshold: Float
  public let selectedPixelCount: Int
  public let totalPixelCount: Int
  /// Fraction of mask pixels above `threshold` in `[0.0, 1.0]`.
  public let selectedFraction: Double
  /// Normalized centroid of selected pixels, or `nil` if no pixel is selected.
  public let centroid: NormalizedPoint?
  /// Normalized bounding box of selected pixels, or `nil` if no pixel is selected.
  public let boundingBox: InteractiveMaskBounds?
  /// Elapsed encoder duration (`set(image:)`) for the current image, in milliseconds.
  public let encodeTimeMs: Double
  /// Elapsed decoder duration (`segment(strokes:)`) for this stroke pass, in milliseconds.
  public let inferenceTimeMs: Double
  public let strokeCount: Int

  /// Percentage of selected image area (`0.0 ... 100.0`).
  public var selectedPercentage: Double {
    selectedFraction * 100.0
  }

  /// Confidence value at normalized image coordinates `(point.x, point.y)`.
  public func confidence(at point: NormalizedPoint) -> Float {
    guard maskWidth > 0, maskHeight > 0, confidenceMask.count == maskWidth * maskHeight else {
      return 0.0
    }
    let px = min(max(Int(floor(point.x * Double(maskWidth))), 0), maskWidth - 1)
    let py = min(max(Int(floor(point.y * Double(maskHeight))), 0), maskHeight - 1)
    return confidenceMask[py * maskWidth + px]
  }

  /// Whether the pixel at normalized coordinates `point` belongs to the foreground selection.
  public func isSelected(at point: NormalizedPoint) -> Bool {
    confidence(at: point) > threshold
  }
}

/// Errors surfaced by ``InteractiveSegmenterHelper``.
public enum InteractiveSegmenterError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case imageEncodingFailed(String)
  case segmentationFailed(String)
  case invalidImage(String)
  case notInitialized
  case imageNotSet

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
    case .imageEncodingFailed(let message):
      return message
    case .segmentationFailed(let message):
      return message
    case .invalidImage(let message):
      return message
    case .notInitialized:
      return "Interactive Segmenter is not initialized."
    case .imageNotSet:
      return "No image has been encoded for segmentation."
    }
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksVision.InteractiveSegmenter`.
///
/// Uses the split encoder/decoder MagicTouch API (`set(image:)` once per photo, then fast
/// `segment(strokes:)` for every tap, scribble, negative refinement, or lasso interaction)
/// and never silently falls back from GPU to CPU when GPU is explicitly requested.
public actor InteractiveSegmenterHelper {
  private let locator: SampleModelLocator
  private var segmenter: InteractiveSegmenter?
  private var activeDelegate: InteractiveSegmenterDelegateOption = .cpu
  private var hasEncodedImage: Bool = false
  private var lastEncodeTimeMs: Double = 0.0
  private let ciContext = CIContext(options: [.cacheIntermediates: false])

  public init(locator: SampleModelLocator = SampleModelLocator()) {
    self.locator = locator
  }

  /// Loads or reloads `InteractiveSegmenter` with the requested model and hardware delegate.
  ///
  /// Returns the elapsed initialization duration in milliseconds.
  public func load(
    model: InteractiveSegmenterModelOption = .magicTouch,
    delegate: InteractiveSegmenterDelegateOption = .cpu
  ) throws -> Double {
    segmenter = nil
    hasEncodedImage = false
    lastEncodeTimeMs = 0.0
    activeDelegate = delegate

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: model.resourceName,
        fileExtension: model.fileExtension
      )
    } catch {
      throw InteractiveSegmenterError.initializationFailed(error.localizedDescription)
    }

    let options = InteractiveSegmenterOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = delegate.mediaPipeDelegate

    let start = ContinuousClock.now
    do {
      segmenter = try InteractiveSegmenter(options: options)
    } catch {
      if delegate == .gpu {
        throw InteractiveSegmenterError.gpuUnsupported(error.localizedDescription)
      }
      throw InteractiveSegmenterError.initializationFailed(error.localizedDescription)
    }
    return Self.elapsedMilliseconds(since: start)
  }

  /// Releases the underlying MediaPipe task instance.
  public func close() {
    segmenter = nil
    hasEncodedImage = false
    lastEncodeTimeMs = 0.0
  }

  /// Encodes `image` once using the MagicTouch encoder (`set(image:)`).
  ///
  /// Subsequent ``segment(strokes:threshold:)`` calls reuse the cached embeddings until a new
  /// image is set. Returns the encoder duration in milliseconds.
  public func setImage(_ image: UIImage) throws -> Double {
    guard let segmenter else { throw InteractiveSegmenterError.notInitialized }
    guard image.cgImage != nil else {
      throw InteractiveSegmenterError.invalidImage("Input UIImage has no backing CGImage.")
    }

    let mpImage: MPImage
    do {
      mpImage = try MPImage(uiImage: image)
    } catch {
      throw InteractiveSegmenterError.invalidImage(error.localizedDescription)
    }

    let start = ContinuousClock.now
    do {
      try segmenter.set(image: mpImage)
    } catch {
      hasEncodedImage = false
      if activeDelegate == .gpu {
        throw InteractiveSegmenterError.gpuUnsupported(error.localizedDescription)
      }
      throw InteractiveSegmenterError.imageEncodingFailed(error.localizedDescription)
    }

    let encodeMs = Self.elapsedMilliseconds(since: start)
    hasEncodedImage = true
    lastEncodeTimeMs = encodeMs
    return encodeMs
  }

  /// Runs interactive segmentation decoder for `strokes` against the currently encoded image.
  public func segment(
    strokes: [InteractiveStroke],
    threshold: Float = InteractiveSegmentationResult.defaultThreshold
  ) throws -> InteractiveSegmentationResult {
    guard let segmenter else { throw InteractiveSegmenterError.notInitialized }
    guard hasEncodedImage else { throw InteractiveSegmenterError.imageNotSet }

    let validStrokes = strokes.filter { !$0.points.isEmpty }
    guard !validStrokes.isEmpty else {
      throw InteractiveSegmenterError.segmentationFailed("At least one non-empty stroke is required.")
    }

    let mpStrokes = validStrokes.map { $0.toMediaPipeStroke() }

    let start = ContinuousClock.now
    let maskMPImage: MPImage
    do {
      maskMPImage = try segmenter.segment(strokes: mpStrokes)
    } catch {
      if activeDelegate == .gpu {
        throw InteractiveSegmenterError.gpuUnsupported(error.localizedDescription)
      }
      throw InteractiveSegmenterError.segmentationFailed(error.localizedDescription)
    }
    let inferenceMs = Self.elapsedMilliseconds(since: start)

    let extracted = try extractConfidenceMask(from: maskMPImage)
    return Self.buildResult(
      width: extracted.width,
      height: extracted.height,
      confidenceMask: extracted.values,
      threshold: threshold,
      encodeTimeMs: lastEncodeTimeMs,
      inferenceTimeMs: inferenceMs,
      strokeCount: validStrokes.count
    )
  }

  /// Convenience helper that encodes `image` and immediately segments `strokes`.
  public func segment(
    image: UIImage,
    strokes: [InteractiveStroke],
    threshold: Float = InteractiveSegmentationResult.defaultThreshold
  ) throws -> InteractiveSegmentationResult {
    _ = try setImage(image)
    return try segment(strokes: strokes, threshold: threshold)
  }

  // MARK: - Mask Extraction

  private func extractConfidenceMask(
    from mpImage: MPImage
  ) throws -> (width: Int, height: Int, values: [Float]) {
    switch mpImage.imageSourceType {
    case .pixelBuffer:
      guard let pixelBuffer = mpImage.pixelBuffer else {
        throw InteractiveSegmenterError.segmentationFailed("Mask MPImage had nil CVPixelBuffer.")
      }
      return try extractMask(from: pixelBuffer)

    case .image:
      guard let uiImage = mpImage.image, let cgImage = uiImage.cgImage else {
        throw InteractiveSegmenterError.segmentationFailed("Mask MPImage had nil CGImage.")
      }
      return try extractMask(from: cgImage)

    default:
      throw InteractiveSegmenterError.segmentationFailed(
        "Unsupported mask image source type (\(mpImage.imageSourceType.rawValue))."
      )
    }
  }

  private func extractMask(
    from pixelBuffer: CVPixelBuffer
  ) throws -> (width: Int, height: Int, values: [Float]) {
    CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

    let width = CVPixelBufferGetWidth(pixelBuffer)
    let height = CVPixelBufferGetHeight(pixelBuffer)
    guard width > 0, height > 0 else {
      throw InteractiveSegmenterError.segmentationFailed("Mask pixel buffer has zero dimensions.")
    }

    let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
      throw InteractiveSegmenterError.segmentationFailed("Unable to access mask pixel buffer memory.")
    }

    var values = [Float](repeating: 0, count: width * height)

    switch pixelFormat {
    case kCVPixelFormatType_OneComponent32Float:
      for y in 0..<height {
        let rowPtr = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float.self)
        let rowOffset = y * width
        for x in 0..<width {
          values[rowOffset + x] = rowPtr[x]
        }
      }
      return (width, height, values)

    case kCVPixelFormatType_OneComponent16Half:
      for y in 0..<height {
        let rowPtr = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float16.self)
        let rowOffset = y * width
        for x in 0..<width {
          values[rowOffset + x] = Float(rowPtr[x])
        }
      }
      return (width, height, values)

    case kCVPixelFormatType_OneComponent8:
      let inv255: Float = 1.0 / 255.0
      for y in 0..<height {
        let rowPtr = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
        let rowOffset = y * width
        for x in 0..<width {
          values[rowOffset + x] = Float(rowPtr[x]) * inv255
        }
      }
      return (width, height, values)

    case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA:
      let inv255: Float = 1.0 / 255.0
      let channelOffset = pixelFormat == kCVPixelFormatType_32BGRA ? 2 : 0
      for y in 0..<height {
        let rowPtr = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
        let rowOffset = y * width
        for x in 0..<width {
          values[rowOffset + x] = Float(rowPtr[x * 4 + channelOffset]) * inv255
        }
      }
      return (width, height, values)

    default:
      let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
      let extent = CGRect(x: 0, y: 0, width: width, height: height)
      // Flip vertically so row 0 in the output bitmap corresponds to the top of the image.
      let topDown = ciImage.transformed(
        by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -extent.height)
      )
      values.withUnsafeMutableBytes { rawBuffer in
        guard let ptr = rawBuffer.baseAddress else { return }
        ciContext.render(
          topDown,
          toBitmap: ptr,
          rowBytes: width * MemoryLayout<Float>.size,
          bounds: extent,
          format: .Lf,
          colorSpace: nil
        )
      }
      return (width, height, values)
    }
  }

  private func extractMask(
    from cgImage: CGImage
  ) throws -> (width: Int, height: Int, values: [Float]) {
    let width = cgImage.width
    let height = cgImage.height
    guard width > 0, height > 0 else {
      throw InteractiveSegmenterError.segmentationFailed("Mask CGImage has zero dimensions.")
    }

    var values = [Float](repeating: 0, count: width * height)

    if cgImage.bitmapInfo.contains(.floatComponents),
      cgImage.bitsPerComponent == 32,
      cgImage.bitsPerPixel == 32,
      let cfData = cgImage.dataProvider?.data,
      let bytes = CFDataGetBytePtr(cfData)
    {
      let bytesPerRow = cgImage.bytesPerRow
      let dataLength = CFDataGetLength(cfData)
      if dataLength >= bytesPerRow * (height - 1) + width * MemoryLayout<Float>.stride {
        for y in 0..<height {
          let rowPtr = UnsafeRawPointer(bytes)
            .advanced(by: y * bytesPerRow)
            .assumingMemoryBound(to: Float.self)
          let rowOffset = y * width
          for x in 0..<width {
            values[rowOffset + x] = rowPtr[x]
          }
        }
        return (width, height, values)
      }
    }

    var grayBytes = [UInt8](repeating: 0, count: width * height)
    let colorSpace = CGColorSpaceCreateDeviceGray()
    let rendered = grayBytes.withUnsafeMutableBytes { buffer -> Bool in
      guard let base = buffer.baseAddress,
        let context = CGContext(
          data: base,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: width,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
      else {
        return false
      }
      context.interpolationQuality = .none
      context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }

    guard rendered else {
      throw InteractiveSegmenterError.segmentationFailed("Failed to decode mask CGImage.")
    }

    let inv255: Float = 1.0 / 255.0
    for i in 0..<grayBytes.count {
      values[i] = Float(grayBytes[i]) * inv255
    }
    return (width, height, values)
  }

  private static func buildResult(
    width: Int,
    height: Int,
    confidenceMask: [Float],
    threshold: Float,
    encodeTimeMs: Double,
    inferenceTimeMs: Double,
    strokeCount: Int
  ) -> InteractiveSegmentationResult {
    let total = width * height
    var selectedCount = 0
    var sumX: Double = 0
    var sumY: Double = 0
    var minX = width
    var minY = height
    var maxX = -1
    var maxY = -1

    for y in 0..<height {
      let rowOffset = y * width
      for x in 0..<width {
        if confidenceMask[rowOffset + x] > threshold {
          selectedCount += 1
          sumX += Double(x)
          sumY += Double(y)
          if x < minX { minX = x }
          if x > maxX { maxX = x }
          if y < minY { minY = y }
          if y > maxY { maxY = y }
        }
      }
    }

    let fraction = total > 0 ? Double(selectedCount) / Double(total) : 0.0
    let centroid: NormalizedPoint?
    let bounds: InteractiveMaskBounds?

    if selectedCount > 0, width > 0, height > 0 {
      centroid = NormalizedPoint(
        x: (sumX / Double(selectedCount) + 0.5) / Double(width),
        y: (sumY / Double(selectedCount) + 0.5) / Double(height)
      )
      bounds = InteractiveMaskBounds(
        minX: Double(minX) / Double(width),
        minY: Double(minY) / Double(height),
        maxX: Double(maxX + 1) / Double(width),
        maxY: Double(maxY + 1) / Double(height)
      )
    } else {
      centroid = nil
      bounds = nil
    }

    return InteractiveSegmentationResult(
      maskWidth: width,
      maskHeight: height,
      confidenceMask: confidenceMask,
      threshold: threshold,
      selectedPixelCount: selectedCount,
      totalPixelCount: total,
      selectedFraction: fraction,
      centroid: centroid,
      boundingBox: bounds,
      encodeTimeMs: encodeTimeMs,
      inferenceTimeMs: inferenceTimeMs,
      strokeCount: strokeCount
    )
  }

  private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}

// MARK: - Mask Visualization Rendering

/// Fast, off-main-thread renderer producing translucent teal + contour overlays and
/// anti-aliased subject cutouts from ``InteractiveSegmentationResult``.
public enum InteractiveMaskRenderer {
  /// Renders a translucent MediaPipe teal overlay with an optional crisp glowing contour outline.
  public static func renderOverlayImage(
    from result: InteractiveSegmentationResult,
    showContour: Bool = true
  ) -> UIImage? {
    let width = result.maskWidth
    let height = result.maskHeight
    let count = width * height
    guard width > 0, height > 0, result.confidenceMask.count == count, result.selectedPixelCount > 0
    else {
      return nil
    }

    let threshold = result.threshold
    var maskBits = [UInt8](repeating: 0, count: count)
    for i in 0..<count where result.confidenceMask[i] > threshold {
      maskBits[i] = 1
    }

    // Adaptive 2–3 px contour thickness scaled to image dimensions.
    let contourRadius = max(2, min(4, min(width, height) / 220))
    var rgba = [UInt8](repeating: 0, count: count * 4)

    // Premultiplied RGBA values:
    // Interior fill: MediaPipe bright teal (#12B5CB) at ~46% alpha (118/255)
    let fillA: UInt8 = 118
    let fillR: UInt8 = UInt8((18 * Int(fillA) + 127) / 255)
    let fillG: UInt8 = UInt8((181 * Int(fillA) + 127) / 255)
    let fillB: UInt8 = UInt8((203 * Int(fillA) + 127) / 255)

    // Contour rim: luminous icy white-cyan (#DCFAFF) at ~95% alpha (242/255)
    let edgeA: UInt8 = 242
    let edgeR: UInt8 = UInt8((220 * Int(edgeA) + 127) / 255)
    let edgeG: UInt8 = UInt8((250 * Int(edgeA) + 127) / 255)
    let edgeB: UInt8 = UInt8((255 * Int(edgeA) + 127) / 255)

    for y in 0..<height {
      let rowOffset = y * width
      for x in 0..<width {
        let idx = rowOffset + x
        guard maskBits[idx] == 1 else { continue }

        var isBoundary = false
        if showContour {
          if x < contourRadius || x >= width - contourRadius || y < contourRadius
            || y >= height - contourRadius
          {
            isBoundary = true
          } else {
            let r = contourRadius
            let d = max(1, (r * 7) / 10)
            if maskBits[idx - r] == 0
              || maskBits[idx + r] == 0
              || maskBits[idx - r * width] == 0
              || maskBits[idx + r * width] == 0
              || maskBits[idx - d * width - d] == 0
              || maskBits[idx - d * width + d] == 0
              || maskBits[idx + d * width - d] == 0
              || maskBits[idx + d * width + d] == 0
            {
              isBoundary = true
            }
          }
        }

        let out = idx * 4
        if isBoundary {
          rgba[out] = edgeR
          rgba[out + 1] = edgeG
          rgba[out + 2] = edgeB
          rgba[out + 3] = edgeA
        } else {
          rgba[out] = fillR
          rgba[out + 1] = fillG
          rgba[out + 2] = fillB
          rgba[out + 3] = fillA
        }
      }
    }

    let data = Data(rgba)
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    guard
      let cgImage = CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo,
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
      )
    else {
      return nil
    }
    return UIImage(cgImage: cgImage)
  }

  /// Renders the isolated foreground subject from `sourceImage` with smooth anti-aliased edges.
  public static func renderCutoutImage(
    sourceImage: UIImage,
    result: InteractiveSegmentationResult
  ) -> UIImage? {
    guard let sourceCGImage = sourceImage.cgImage else { return nil }
    let maskW = result.maskWidth
    let maskH = result.maskHeight
    let count = maskW * maskH
    guard maskW > 0, maskH > 0, result.confidenceMask.count == count, result.selectedPixelCount > 0
    else {
      return nil
    }

    // Build an RGBA alpha mask image with gentle feathering around the threshold.
    let low = max(0.0, result.threshold - 0.08)
    let high = min(1.0, result.threshold + 0.08)
    let span = max(0.001, high - low)

    var maskRGBA = [UInt8](repeating: 0, count: count * 4)
    for i in 0..<count {
      let c = result.confidenceMask[i]
      let alpha: UInt8
      if c <= low {
        alpha = 0
      } else if c >= high {
        alpha = 255
      } else {
        let t = (c - low) / span
        let smooth = t * t * (3.0 - 2.0 * t)
        alpha = UInt8(min(max((smooth * 255.0).rounded(), 0), 255))
      }
      maskRGBA[i * 4 + 3] = alpha
    }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let maskData = Data(maskRGBA)
    guard let maskProvider = CGDataProvider(data: maskData as CFData) else { return nil }
    guard
      let alphaMask = CGImage(
        width: maskW,
        height: maskH,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: maskW * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: maskProvider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
      )
    else {
      return nil
    }

    let outW = sourceCGImage.width
    let outH = sourceCGImage.height
    guard
      let context = CGContext(
        data: nil,
        width: outW,
        height: outH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return nil
    }

    let rect = CGRect(x: 0, y: 0, width: outW, height: outH)
    context.clear(rect)
    context.interpolationQuality = .high
    context.clip(to: rect, mask: alphaMask)
    context.draw(sourceCGImage, in: rect)

    guard let outputCGImage = context.makeImage() else { return nil }
    return UIImage(cgImage: outputCGImage)
  }
}
