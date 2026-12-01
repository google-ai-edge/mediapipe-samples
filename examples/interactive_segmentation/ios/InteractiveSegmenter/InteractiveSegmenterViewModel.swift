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

import Foundation
import ImageIO
import MediaPipeSampleUI
import Observation
import UIKit

/// A bundled sample photo located under `images/*.jpg` inside the app bundle, paired with a
/// curated initial subject coordinate for immediate interactive segmentation on launch.
public struct BundledSamplePhoto: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let resourceName: String
  public let fileExtension: String
  public let subdirectory: String
  public let defaultPoint: NormalizedPoint
  public let defaultSubjectLabel: String

  public init(
    id: String,
    label: String,
    resourceName: String? = nil,
    fileExtension: String = "jpg",
    subdirectory: String = "images",
    defaultPoint: NormalizedPoint,
    defaultSubjectLabel: String
  ) {
    self.id = id
    self.label = label
    self.resourceName = resourceName ?? id
    self.fileExtension = fileExtension
    self.subdirectory = subdirectory
    self.defaultPoint = defaultPoint
    self.defaultSubjectLabel = defaultSubjectLabel
  }

  public func url(in bundle: Bundle = .main) -> URL? {
    if let nested = bundle.url(
      forResource: resourceName,
      withExtension: fileExtension,
      subdirectory: subdirectory
    ) {
      return nested
    }
    return bundle.url(forResource: resourceName, withExtension: fileExtension)
  }

  /// Four pets in front of a pink studio wall (spec reference image; corgi at `(0.68, 0.68)`).
  public static let catsAndDogs = BundledSamplePhoto(
    id: "cats_and_dogs",
    label: "Pets Lineup",
    defaultPoint: NormalizedPoint(x: 0.68, y: 0.68),
    defaultSubjectLabel: "Corgi"
  )

  /// A kitten and puppy sitting side by side outdoors.
  public static let catAndDog = BundledSamplePhoto(
    id: "cat_and_dog",
    label: "Cat & Puppy",
    defaultPoint: NormalizedPoint(x: 0.68, y: 0.52),
    defaultSubjectLabel: "Puppy"
  )

  /// A ceramic espresso mug on a clean tabletop.
  public static let coffeeMug = BundledSamplePhoto(
    id: "coffee_mug",
    label: "Coffee Mug",
    defaultPoint: NormalizedPoint(x: 0.52, y: 0.56),
    defaultSubjectLabel: "Mug"
  )

  /// A blue sports coupe photographed on a bright studio backdrop.
  public static let fastCar = BundledSamplePhoto(
    id: "fast_car",
    label: "Sports Car",
    defaultPoint: NormalizedPoint(x: 0.52, y: 0.54),
    defaultSubjectLabel: "Car"
  )

  public static let all: [BundledSamplePhoto] = [
    catsAndDogs,
    catAndDog,
    coffeeMug,
    fastCar,
  ]
}

/// Observable MainActor ViewModel driving the MediaPipe Interactive Segmenter sample.
@Observable
@MainActor
public final class InteractiveSegmenterViewModel {
  /// Whether the Hardware Accelerator picker should be displayed in Settings.
  /// MagicTouch's GPU delegate produces all-zero masks on iOS Simulator's software OpenGL ES /
  /// Metal bridge (`gl_shader_calculator`), so the UI runs on CPU while keeping full programmatic
  /// `.gpu` delegate support on `Helper.load(...)` and `ViewModel.configure(...)`.
  public static let supportsGpuInUI: Bool = false

  public private(set) var selectedModel: InteractiveSegmenterModelOption
  public private(set) var selectedDelegate: InteractiveSegmenterDelegateOption
  public private(set) var selectedBrushMode: InteractiveBrushMode = .positive
  public private(set) var maskDisplayStyle: InteractiveMaskDisplayStyle = .overlay
  public private(set) var showContour: Bool = true
  public private(set) var showStrokeMarkers: Bool = true

  public private(set) var selectedSamplePhoto: BundledSamplePhoto? = .catsAndDogs
  public private(set) var activeImageLabel: String = BundledSamplePhoto.catsAndDogs.label
  public private(set) var isUsingCustomImage: Bool = false

  public private(set) var inputImage: UIImage?
  public private(set) var overlayMaskImage: UIImage?
  public private(set) var cutoutImage: UIImage?
  public private(set) var strokes: [InteractiveStroke] = []
  public private(set) var result: InteractiveSegmentationResult?

  public private(set) var isModelLoading: Bool = false
  public private(set) var isEncodingImage: Bool = false
  public private(set) var isSegmenting: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var imageEncodeTimeMs: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  private let helper: InteractiveSegmenterHelper
  private let resourceBundle: Bundle
  private let autoSegmentOnInitialLoad: Bool
  private let autoSegmentOnSampleSwitch: Bool
  private var activeTask: Task<Void, Never>?
  private var renderTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [String: UIImage] = [:]

  public var isBusy: Bool {
    isModelLoading || isEncodingImage || isSegmenting
  }

  public var canInteract: Bool {
    isReady && inputImage != nil && !isModelLoading && !isEncodingImage
  }

  public var canUndo: Bool {
    !strokes.isEmpty && !isModelLoading && !isEncodingImage
  }

  public var canReset: Bool {
    (!strokes.isEmpty || result != nil) && !isModelLoading && !isEncodingImage
  }

  public var headerSubtitle: String {
    "\(selectedModel.displayName) · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.displayName)…")
    }
    if isEncodingImage {
      return .loading("Encoding image…")
    }
    if isSegmenting {
      return .loading("Segmenting…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  public var formattedCoverage: String {
    guard let result else { return "—" }
    return String(format: "%.1f%%", result.selectedPercentage)
  }

  public var formattedInferenceTime: String {
    guard let result else { return "—" }
    if result.inferenceTimeMs >= 1_000 {
      return String(format: "%.2f s", result.inferenceTimeMs / 1_000.0)
    }
    return String(format: "%.1f ms", result.inferenceTimeMs)
  }

  public init(
    model: InteractiveSegmenterModelOption = .magicTouch,
    delegate: InteractiveSegmenterDelegateOption = .cpu,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoSegmentOnInitialLoad: Bool = false,
    autoSegmentOnSampleSwitch: Bool? = nil
  ) {
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.helper = InteractiveSegmenterHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoSegmentOnInitialLoad = autoSegmentOnInitialLoad
    self.autoSegmentOnSampleSwitch = autoSegmentOnSampleSwitch ?? autoSegmentOnInitialLoad

    if autoLoad {
      scheduleInitialLoad()
    }
  }

  // MARK: - Synchronous UI Actions

  public func selectBrushMode(_ mode: InteractiveBrushMode) {
    selectedBrushMode = mode
  }

  public func setMaskDisplayStyle(_ style: InteractiveMaskDisplayStyle) {
    guard maskDisplayStyle != style else { return }
    maskDisplayStyle = style
    if style == .cutout, cutoutImage == nil, let result, let inputImage {
      scheduleRenderVisualizations(for: result, sourceImage: inputImage)
    }
  }

  public func setShowContour(_ enabled: Bool) {
    guard showContour != enabled else { return }
    showContour = enabled
    if let result, let inputImage {
      scheduleRenderVisualizations(for: result, sourceImage: inputImage)
    }
  }

  public func setShowStrokeMarkers(_ enabled: Bool) {
    showStrokeMarkers = enabled
  }

  public func selectDelegate(_ delegate: InteractiveSegmenterDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    scheduleReloadPreservingCurrentImage()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      scheduleReloadPreservingCurrentImage()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func retryInitialization() {
    scheduleReloadPreservingCurrentImage()
  }

  public func selectSamplePhoto(_ photo: BundledSamplePhoto) {
    selectedSamplePhoto = photo
    activeImageLabel = photo.label
    isUsingCustomImage = false
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      _ = await self.loadSamplePhoto(photo, autoSegment: self.autoSegmentOnSampleSwitch)
    }
  }

  @discardableResult
  public func loadCustomImageData(_ rawData: Data, label: String = "Photo Library") -> Bool {
    guard let decoded = Self.decodeNormalizedImage(from: rawData) else {
      errorMessage = "Could not decode the selected photo."
      return false
    }
    selectedSamplePhoto = nil
    activeImageLabel = label
    isUsingCustomImage = true
    errorMessage = nil
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      _ = await self.setImage(decoded, label: label)
    }
    return true
  }

  /// Appends a user-drawn stroke (or starts fresh for Lasso) and triggers segmentation.
  public func addStroke(_ stroke: InteractiveStroke) {
    guard canInteract, !stroke.points.isEmpty else { return }
    let updatedStrokes: [InteractiveStroke]
    if stroke.brushMode == .lasso {
      // Starting a new Lasso isolates the encircled subject cleanly.
      updatedStrokes = [stroke]
    } else {
      updatedStrokes = strokes + [stroke]
    }
    strokes = updatedStrokes
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      _ = await self.segment(strokes: updatedStrokes)
    }
  }

  public func undoLastStroke() {
    guard canUndo else { return }
    let updated = Array(strokes.dropLast())
    if updated.isEmpty {
      resetSelection()
      return
    }
    strokes = updated
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      _ = await self.segment(strokes: updated)
    }
  }

  public func resetSelection() {
    activeTask?.cancel()
    renderTask?.cancel()
    generation &+= 1
    strokes = []
    result = nil
    overlayMaskImage = nil
    cutoutImage = nil
    isSegmenting = false
    errorMessage = nil
  }

  // MARK: - Thumbnails

  public func thumbnail(for photo: BundledSamplePhoto) -> UIImage? {
    if let cached = thumbnailCache[photo.id] {
      return cached
    }
    guard let url = photo.url(in: resourceBundle) else { return nil }
    let image = Self.downsampledImage(at: url, maxPixelSize: 280) ?? UIImage(contentsOfFile: url.path)
    if let image {
      thumbnailCache[photo.id] = image
    }
    return image
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads `InteractiveSegmenter` with the current configuration and awaits completion.
  @discardableResult
  public func loadSegmenter() async -> Bool {
    generation &+= 1
    let currentGen = generation
    let model = selectedModel
    let delegate = selectedDelegate

    isModelLoading = true
    isEncodingImage = false
    isSegmenting = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    do {
      let loadMs = try await helper.load(model: model, delegate: delegate)
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      return true
    } catch let error as InteractiveSegmenterError {
      guard generation == currentGen else { return false }
      isModelLoading = false
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return false
    } catch {
      guard generation == currentGen else { return false }
      isModelLoading = false
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = delegate == .gpu
      return false
    }
  }

  /// Updates model/delegate configuration in a single batch and reloads the segmenter.
  @discardableResult
  public func configure(
    model: InteractiveSegmenterModelOption? = nil,
    delegate: InteractiveSegmenterDelegateOption? = nil
  ) async -> Bool {
    activeTask?.cancel()
    renderTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    result = nil
    overlayMaskImage = nil
    cutoutImage = nil
    return await loadSegmenter()
  }

  /// Sets and encodes `image` via `InteractiveSegmenter.set(image:)`, resetting strokes and mask.
  @discardableResult
  public func setImage(_ image: UIImage, label: String = "Image") async -> Bool {
    guard let normalized = Self.normalizeUIImage(image) else {
      errorMessage = "Unable to prepare the selected image."
      return false
    }

    generation &+= 1
    let currentGen = generation
    renderTask?.cancel()

    inputImage = normalized
    activeImageLabel = label
    strokes = []
    result = nil
    overlayMaskImage = nil
    cutoutImage = nil
    errorMessage = nil
    isGpuError = false

    guard isReady else {
      isEncodingImage = false
      return false
    }

    isEncodingImage = true
    do {
      let encodeMs = try await helper.setImage(normalized)
      guard generation == currentGen else { return false }
      imageEncodeTimeMs = encodeMs
      isEncodingImage = false
      return true
    } catch let error as InteractiveSegmenterError {
      guard generation == currentGen else { return false }
      isEncodingImage = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return false
    } catch {
      guard generation == currentGen else { return false }
      isEncodingImage = false
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
      return false
    }
  }

  /// Loads a bundled sample photo, encodes it, and optionally runs its curated initial point.
  @discardableResult
  public func loadSamplePhoto(
    _ photo: BundledSamplePhoto,
    autoSegment: Bool = false
  ) async -> InteractiveSegmentationResult? {
    selectedSamplePhoto = photo
    activeImageLabel = photo.label
    isUsingCustomImage = false

    guard let url = photo.url(in: resourceBundle),
      let rawImage = UIImage(contentsOfFile: url.path)
    else {
      errorMessage = "Sample photo '\(photo.resourceName).\(photo.fileExtension)' could not be loaded."
      return nil
    }

    let encoded = await setImage(rawImage, label: photo.label)
    guard encoded else { return nil }

    if autoSegment {
      let initialStroke = InteractiveStroke.point(photo.defaultPoint, brushMode: .positive)
      strokes = [initialStroke]
      return await segment(strokes: [initialStroke])
    }
    return nil
  }

  /// Runs segmentation for the supplied `strokes` on the currently encoded image.
  @discardableResult
  public func segment(
    strokes targetStrokes: [InteractiveStroke],
    threshold: Float = InteractiveSegmentationResult.defaultThreshold
  ) async -> InteractiveSegmentationResult? {
    guard isReady, !isModelLoading, !isEncodingImage, let currentImage = inputImage else {
      return nil
    }
    let validStrokes = targetStrokes.filter { !$0.points.isEmpty }
    guard !validStrokes.isEmpty else {
      resetSelection()
      return nil
    }

    generation &+= 1
    let currentGen = generation
    strokes = validStrokes
    isSegmenting = true
    errorMessage = nil
    isGpuError = false

    do {
      guard !Task.isCancelled else {
        if generation == currentGen { isSegmenting = false }
        return nil
      }

      let segResult = try await helper.segment(strokes: validStrokes, threshold: threshold)
      guard generation == currentGen else { return nil }

      let contourEnabled = showContour
      let (overlay, cutout) = await Task.detached(priority: .userInitiated) {
        let overlayImg = InteractiveMaskRenderer.renderOverlayImage(
          from: segResult,
          showContour: contourEnabled
        )
        let cutoutImg = InteractiveMaskRenderer.renderCutoutImage(
          sourceImage: currentImage,
          result: segResult
        )
        return (overlayImg, cutoutImg)
      }.value

      guard generation == currentGen else { return nil }
      result = segResult
      overlayMaskImage = overlay
      cutoutImage = cutout
      isSegmenting = false
      return segResult
    } catch let error as InteractiveSegmenterError {
      guard generation == currentGen else { return nil }
      isSegmenting = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isSegmenting = false
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
      return nil
    }
  }

  /// Convenience awaitable single-point segmentation helper.
  @discardableResult
  public func segmentPoint(
    _ point: NormalizedPoint,
    brushMode: InteractiveBrushMode = .positive
  ) async -> InteractiveSegmentationResult? {
    await segment(strokes: [.point(point, brushMode: brushMode)])
  }

  // MARK: - Internal Scheduling & Image Normalization

  private func scheduleInitialLoad() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      // Display the default sample photo right away while the model initializes.
      let initialPhoto = self.selectedSamplePhoto ?? .catsAndDogs
      if self.inputImage == nil,
        let url = initialPhoto.url(in: self.resourceBundle),
        let raw = UIImage(contentsOfFile: url.path),
        let normalized = Self.normalizeUIImage(raw)
      {
        self.inputImage = normalized
      }

      let loaded = await self.loadSegmenter()
      guard loaded else { return }
      _ = await self.loadSamplePhoto(initialPhoto, autoSegment: self.autoSegmentOnInitialLoad)
    }
  }

  private func scheduleReloadPreservingCurrentImage() {
    let preservedImage = inputImage
    let preservedLabel = activeImageLabel
    let preservedStrokes = strokes
    let preservedSample = selectedSamplePhoto
    let shouldAutoSegment = autoSegmentOnInitialLoad

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadSegmenter()
      guard loaded else { return }

      if let preservedImage {
        let encoded = await self.setImage(preservedImage, label: preservedLabel)
        guard encoded else { return }
        if !preservedStrokes.isEmpty {
          _ = await self.segment(strokes: preservedStrokes)
        } else if shouldAutoSegment, let sample = preservedSample {
          _ = await self.segment(strokes: [.point(sample.defaultPoint, brushMode: .positive)])
        }
      } else {
        let sample = preservedSample ?? .catsAndDogs
        _ = await self.loadSamplePhoto(sample, autoSegment: shouldAutoSegment)
      }
    }
  }

  private func scheduleRenderVisualizations(
    for segResult: InteractiveSegmentationResult,
    sourceImage: UIImage
  ) {
    renderTask?.cancel()
    let contourEnabled = showContour
    let currentGen = generation
    renderTask = Task { [weak self] in
      let (overlay, cutout) = await Task.detached(priority: .userInitiated) {
        let overlayImg = InteractiveMaskRenderer.renderOverlayImage(
          from: segResult,
          showContour: contourEnabled
        )
        let cutoutImg = InteractiveMaskRenderer.renderCutoutImage(
          sourceImage: sourceImage,
          result: segResult
        )
        return (overlayImg, cutoutImg)
      }.value

      guard !Task.isCancelled, let self, self.generation == currentGen else { return }
      self.overlayMaskImage = overlay
      self.cutoutImage = cutout
    }
  }

  private static func downsampledImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else {
      return nil
    }
    return UIImage(cgImage: cgImage)
  }

  /// Decodes raw photo data and renders an upright, bounded `UIImage` so normalized coordinates
  /// align 1:1 with MediaPipe's encoder and mask output.
  nonisolated public static func decodeNormalizedImage(
    from rawData: Data,
    maxDimension: CGFloat = 1200
  ) -> UIImage? {
    guard let decoded = UIImage(data: rawData) else { return nil }
    return normalizeUIImage(decoded, maxDimension: maxDimension)
  }

  /// Normalizes orientation to `.up`, scale to `1.0`, and bounds the longest side at `maxDimension`.
  nonisolated public static func normalizeUIImage(
    _ image: UIImage,
    maxDimension: CGFloat = 1200
  ) -> UIImage? {
    let originalSize = image.size
    guard originalSize.width > 0, originalSize.height > 0 else { return nil }

    let longestSide = max(originalSize.width, originalSize.height)
    if image.imageOrientation == .up,
      image.scale == 1.0,
      longestSide <= maxDimension,
      image.cgImage != nil
    {
      return image
    }

    let scaleRatio = longestSide > maxDimension ? (maxDimension / longestSide) : 1.0
    let targetSize = CGSize(
      width: max(1, (originalSize.width * scaleRatio).rounded()),
      height: max(1, (originalSize.height * scaleRatio).rounded())
    )

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    let rendered = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    guard let cgImage = rendered.cgImage else { return nil }
    return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
  }
}
