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
import Foundation
import ImageIO
import MediaPipeSampleUI
import Observation
import UIKit

/// Top-level workspace tab in the Image Classifier sample.
public enum ImageClassifierWorkspaceTab: String, CaseIterable, Identifiable, Sendable {
  case gallery = "Gallery"
  case camera = "Camera"

  public var id: String { rawValue }
}

/// Bundled sample photo located under `images/*.jpg` inside the app bundle.
public struct BundledSamplePhoto: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let resourceName: String
  public let fileExtension: String
  public let subdirectory: String

  public init(
    id: String,
    label: String,
    resourceName: String? = nil,
    fileExtension: String = "jpg",
    subdirectory: String = "images"
  ) {
    self.id = id
    self.label = label
    self.resourceName = resourceName ?? id
    self.fileExtension = fileExtension
    self.subdirectory = subdirectory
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

  public static let burger = BundledSamplePhoto(id: "burger", label: "Burger")
  public static let tabbyCat = BundledSamplePhoto(id: "tabby_cat", label: "Tabby Cat")
  public static let coffeeMug = BundledSamplePhoto(id: "coffee_mug", label: "Coffee Mug")
  public static let yellowBanana = BundledSamplePhoto(id: "yellow_banana", label: "Banana")

  public static let all: [BundledSamplePhoto] = [
    burger,
    tabbyCat,
    coffeeMug,
    yellowBanana,
  ]
}

/// Active media source displayed in the Gallery workspace.
public enum GalleryMediaSource: Equatable, Sendable {
  case bundled(BundledSamplePhoto)
  case photoLibrary(label: String)
  case videoLibrary(url: URL, label: String)

  public var badgeLabel: String {
    switch self {
    case .bundled(let photo): return photo.label
    case .photoLibrary(let label): return label
    case .videoLibrary(_, let label): return label
    }
  }

  public var bundledPhoto: BundledSamplePhoto? {
    if case .bundled(let photo) = self { return photo }
    return nil
  }

  public var isVideo: Bool {
    if case .videoLibrary = self { return true }
    return false
  }
}

/// Camera availability and permission state for the Live Camera workspace.
public enum CameraAuthorizationState: Equatable, Sendable {
  case unavailable
  case notDetermined
  case authorized
  case denied
}

/// Active camera lens facing for live classification.
public enum CameraFacing: String, Equatable, Sendable {
  case back
  case front

  public var toggled: CameraFacing {
    self == .back ? .front : .back
  }

  var avPosition: AVCaptureDevice.Position {
    self == .back ? .back : .front
  }
}

/// Observable MainActor ViewModel driving the MediaPipe Image Classifier sample.
@Observable
@MainActor
public final class ImageClassifierViewModel {
  public private(set) var selectedTab: ImageClassifierWorkspaceTab = .gallery
  public private(set) var selectedModel: ImageClassifierModelOption
  public private(set) var selectedDelegate: ImageClassifierDelegateOption
  public private(set) var maxResults: Int
  public private(set) var scoreThreshold: Float

  public private(set) var gallerySource: GalleryMediaSource
  public private(set) var currentImage: UIImage?
  public private(set) var imageResult: ImageClassificationResult?
  public private(set) var videoResult: VideoClassificationResult?
  public private(set) var activeVideoFrameIndex: Int = 0
  public private(set) var videoProgress: (completed: Int, total: Int)?
  public private(set) var liveResult: ImageClassificationResult?

  public private(set) var isModelLoading: Bool = false
  public private(set) var isClassifying: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // Camera state
  public private(set) var cameraAuthorization: CameraAuthorizationState
  public private(set) var cameraFacing: CameraFacing = .back
  public private(set) var isCameraRunning: Bool = false

  private let helper: ImageClassifierHelper
  private let resourceBundle: Bundle
  private let autoClassifyOnInitialLoad: Bool
  private let autoClassifyOnChanges: Bool
  private let cameraController = CameraCaptureController()

  private var hasCompletedInitialClassification: Bool = false
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [String: UIImage] = [:]
  private var videoFrameThumbnails: [Int: UIImage] = [:]
  private var customImage: UIImage?
  private var temporaryVideoURL: URL?

  // MARK: - Computed Properties

  public var isBusy: Bool {
    isModelLoading || isClassifying
  }

  public var activeRunningMode: ImageClassifierRunningModeOption {
    switch selectedTab {
    case .gallery:
      return gallerySource.isVideo ? .video : .image
    case .camera:
      return .liveStream
    }
  }

  public var activeVideoFrame: VideoFrameClassification? {
    guard let frames = videoResult?.frames,
      frames.indices.contains(activeVideoFrameIndex)
    else {
      return nil
    }
    return frames[activeVideoFrameIndex]
  }

  public var displayedImage: UIImage? {
    if gallerySource.isVideo {
      return videoFrameThumbnails[activeVideoFrameIndex] ?? currentImage
    }
    return currentImage
  }

  public var displayedCategories: [ImageClassificationCategory] {
    switch selectedTab {
    case .gallery:
      if gallerySource.isVideo {
        return activeVideoFrame?.categories ?? []
      }
      return imageResult?.categories ?? []
    case .camera:
      return liveResult?.categories ?? []
    }
  }

  public var hasResult: Bool {
    switch selectedTab {
    case .gallery:
      return gallerySource.isVideo ? videoResult != nil : imageResult != nil
    case .camera:
      return liveResult != nil
    }
  }

  public var latestInferenceTimeMs: Double? {
    switch selectedTab {
    case .gallery:
      if gallerySource.isVideo {
        return activeVideoFrame?.inferenceTimeMs ?? videoResult?.averageInferenceTimeMs
      }
      return imageResult?.inferenceTimeMs
    case .camera:
      return liveResult?.inferenceTimeMs
    }
  }

  public var headerSubtitle: String {
    "\(selectedModel.displayName) · Top \(maxResults) · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.shortName)…")
    }
    if isClassifying {
      if let progress = videoProgress {
        return .loading("Classifying frame \(progress.completed)/\(progress.total)…")
      }
      return .loading("Classifying…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if selectedTab == .camera {
      if isCameraRunning {
        return .ready("Live · \(selectedModel.shortName)")
      }
      if cameraAuthorization == .unavailable {
        return .ready("Gallery Ready · Simulator")
      }
      return .ready("Camera Ready")
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  public var canSwitchCamera: Bool {
    cameraController.hasBothCameras
  }

  var captureSession: AVCaptureSession {
    cameraController.session
  }

  // MARK: - Init

  public init(
    model: ImageClassifierModelOption = .efficientnetLite0,
    delegate: ImageClassifierDelegateOption = .cpu,
    maxResults: Int = 3,
    scoreThreshold: Float = 0.0,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoClassifyOnInitialLoad: Bool = false,
    autoClassifyOnChanges: Bool? = nil
  ) {
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.maxResults = Self.clampMaxResults(maxResults)
    self.scoreThreshold = Self.clampScoreThreshold(scoreThreshold)
    self.gallerySource = .bundled(.burger)
    self.helper = ImageClassifierHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoClassifyOnInitialLoad = autoClassifyOnInitialLoad
    self.autoClassifyOnChanges = autoClassifyOnChanges ?? autoClassifyOnInitialLoad
    self.cameraAuthorization = Self.currentCameraAuthorizationState()

    self.currentImage = Self.loadBundledImage(.burger, in: resourceBundle)

    if autoLoad {
      scheduleReload()
    }
  }

  // MARK: - Synchronous UI Actions

  public func selectTab(_ tab: ImageClassifierWorkspaceTab) {
    guard selectedTab != tab else { return }
    selectedTab = tab
    errorMessage = nil
    isGpuError = false

    switch tab {
    case .gallery:
      stopCameraSession()
      if isReady && autoClassifyOnChanges && !hasResult {
        scheduleGalleryClassification()
      }
    case .camera:
      activeTask?.cancel()
      isClassifying = false
      cameraAuthorization = Self.currentCameraAuthorizationState()
      if cameraAuthorization == .authorized {
        startCameraPipeline()
      } else if cameraAuthorization == .notDetermined {
        requestCameraAccessAndStart()
      }
    }
  }

  public func selectBundledPhoto(_ photo: BundledSamplePhoto) {
    cleanupTemporaryVideoIfNeeded()
    gallerySource = .bundled(photo)
    customImage = nil
    videoResult = nil
    videoFrameThumbnails = [:]
    activeVideoFrameIndex = 0
    videoProgress = nil
    errorMessage = nil
    currentImage = Self.loadBundledImage(photo, in: resourceBundle)
    if !autoClassifyOnChanges {
      imageResult = nil
    }
    if autoClassifyOnChanges {
      scheduleGalleryClassification()
    }
  }

  @discardableResult
  public func selectCustomPhotoData(_ rawData: Data, label: String = "Photo Library") -> Bool {
    guard let image = Self.decodeAndNormalizeImageData(rawData) else {
      errorMessage = "Could not decode the selected photo."
      return false
    }
    cleanupTemporaryVideoIfNeeded()
    gallerySource = .photoLibrary(label: label)
    customImage = image
    currentImage = image
    videoResult = nil
    videoFrameThumbnails = [:]
    activeVideoFrameIndex = 0
    videoProgress = nil
    errorMessage = nil
    if !autoClassifyOnChanges {
      imageResult = nil
    }
    if autoClassifyOnChanges {
      scheduleGalleryClassification()
    }
    return true
  }

  public func selectPickedVideo(at url: URL, label: String = "Picked Video") {
    cleanupTemporaryVideoIfNeeded()
    temporaryVideoURL = url
    gallerySource = .videoLibrary(url: url, label: label)
    customImage = nil
    imageResult = nil
    videoResult = nil
    videoFrameThumbnails = [:]
    activeVideoFrameIndex = 0
    errorMessage = nil
    scheduleGalleryClassification()
  }

  public func selectVideoFrame(_ index: Int) {
    guard let frames = videoResult?.frames, frames.indices.contains(index) else { return }
    activeVideoFrameIndex = index
  }

  public func selectModel(_ model: ImageClassifierModelOption) {
    guard selectedModel != model else { return }
    selectedModel = model
    if !model.supportsGpuInUI && selectedDelegate == .gpu {
      selectedDelegate = .cpu
    }
    reloadForConfigurationChange()
  }

  public func selectDelegate(_ delegate: ImageClassifierDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    reloadForConfigurationChange()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      reloadForConfigurationChange()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func setMaxResults(_ count: Int) {
    let clamped = Self.clampMaxResults(count)
    guard maxResults != clamped else { return }
    maxResults = clamped
    reloadForConfigurationChange()
  }

  public func setScoreThreshold(_ threshold: Float) {
    let clamped = Self.clampScoreThreshold(threshold)
    guard abs(scoreThreshold - clamped) > 0.001 else { return }
    scoreThreshold = clamped
    reloadForConfigurationChange()
  }

  public func retryInitialization() {
    reloadForConfigurationChange()
  }

  public func requestCameraAccessAndStart() {
    cameraAuthorization = Self.currentCameraAuthorizationState()
    switch cameraAuthorization {
    case .unavailable, .denied:
      return
    case .authorized:
      startCameraPipeline()
    case .notDetermined:
      Task { [weak self] in
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard let self else { return }
        self.cameraAuthorization = granted ? .authorized : .denied
        if granted && self.selectedTab == .camera {
          self.startCameraPipeline()
        }
      }
    }
  }

  public func toggleCameraFacing() {
    guard canSwitchCamera else { return }
    cameraFacing = cameraFacing.toggled
    if isCameraRunning {
      cameraController.switchCamera(to: cameraFacing)
    }
  }

  public func handleSceneDisappear() {
    stopCameraSession()
  }

  public func handleSceneActive() {
    if selectedTab == .camera {
      cameraAuthorization = Self.currentCameraAuthorizationState()
      if cameraAuthorization == .authorized && !isCameraRunning {
        startCameraPipeline()
      }
    }
  }

  // MARK: - Thumbnails

  public func thumbnail(for photo: BundledSamplePhoto) -> UIImage? {
    if let cached = thumbnailCache[photo.id] {
      return cached
    }
    guard let url = photo.url(in: resourceBundle) else { return nil }
    let image = Self.downsampledImage(at: url, maxPixelSize: 240) ?? UIImage(contentsOfFile: url.path)
    if let image {
      thumbnailCache[photo.id] = image
    }
    return image
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads the classifier with the current configuration and awaits completion.
  @discardableResult
  public func loadClassifier(
    runningMode: ImageClassifierRunningModeOption? = nil
  ) async -> Bool {
    generation &+= 1
    let currentGen = generation
    let model = selectedModel
    let delegate = selectedDelegate
    let mode = runningMode ?? (gallerySource.isVideo ? .video : .image)
    let limit = maxResults
    let threshold = scoreThreshold

    isModelLoading = true
    isClassifying = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    do {
      let loadMs = try await helper.load(
        model: model,
        delegate: delegate,
        runningMode: mode,
        maxResults: limit,
        scoreThreshold: threshold
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      return true
    } catch let error as ImageClassifierError {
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

  /// Updates configuration fields in a single batch and reloads the classifier once.
  @discardableResult
  public func configure(
    model: ImageClassifierModelOption? = nil,
    delegate: ImageClassifierDelegateOption? = nil,
    maxResults: Int? = nil,
    scoreThreshold: Float? = nil,
    runningMode: ImageClassifierRunningModeOption? = nil
  ) async -> Bool {
    activeTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let maxResults { self.maxResults = Self.clampMaxResults(maxResults) }
    if let scoreThreshold { self.scoreThreshold = Self.clampScoreThreshold(scoreThreshold) }
    imageResult = nil
    videoResult = nil
    return await loadClassifier(runningMode: runningMode)
  }

  /// Classifies the currently active Gallery image and awaits completion.
  @discardableResult
  public func classifyCurrentImage() async -> ImageClassificationResult? {
    guard isReady, !isModelLoading else { return nil }
    let image: UIImage?
    switch gallerySource {
    case .bundled(let photo):
      image = currentImage ?? Self.loadBundledImage(photo, in: resourceBundle)
    case .photoLibrary:
      image = customImage ?? currentImage
    case .videoLibrary:
      return nil
    }
    guard let image else {
      errorMessage = "No image available to classify."
      return nil
    }
    return await classify(image: image)
  }

  /// Classifies an explicit `UIImage` in `IMAGE` mode and updates `imageResult`.
  @discardableResult
  public func classify(image: UIImage) async -> ImageClassificationResult? {
    guard isReady, !isModelLoading else { return nil }
    currentImage = image
    gallerySource = .photoLibrary(label: "Image")
    generation &+= 1
    let currentGen = generation

    isClassifying = true
    errorMessage = nil
    isGpuError = false

    do {
      guard !Task.isCancelled else {
        if generation == currentGen { isClassifying = false }
        return nil
      }
      let result = try await helper.classify(image: image)
      guard generation == currentGen else { return nil }
      isClassifying = false
      imageResult = result
      return result
    } catch let error as ImageClassifierError {
      guard generation == currentGen else { return nil }
      isClassifying = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isClassifying = false
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Loads an image from disk and classifies it in `IMAGE` mode.
  @discardableResult
  public func classify(imageAt url: URL) async -> ImageClassificationResult? {
    guard let image = UIImage(contentsOfFile: url.path) else {
      errorMessage = "Could not load image at '\(url.lastPathComponent)'."
      return nil
    }
    return await classify(image: image)
  }

  /// Classifies sampled frames of a video asset in `VIDEO` mode and updates `videoResult`.
  @discardableResult
  public func classifyVideo(
    at url: URL,
    frameIntervalMs: Int = 300,
    maxFrames: Int = 30
  ) async -> VideoClassificationResult? {
    guard isReady, !isModelLoading else { return nil }
    generation &+= 1
    let currentGen = generation

    isClassifying = true
    videoProgress = (0, 1)
    errorMessage = nil
    isGpuError = false

    do {
      let result = try await helper.classifyVideo(
        at: url,
        frameIntervalMs: frameIntervalMs,
        maxFrames: maxFrames
      ) { [weak self] completed, total in
        Task { @MainActor [weak self] in
          guard let self, self.generation == currentGen else { return }
          self.videoProgress = (completed, total)
        }
      }
      guard generation == currentGen else { return nil }

      let thumbnails = await ImageClassifierHelper.extractVideoThumbnails(
        from: url,
        timestampsMs: result.frames.map(\.timestampMs)
      )
      guard generation == currentGen else { return nil }

      videoFrameThumbnails = thumbnails
      videoResult = result
      gallerySource = .videoLibrary(url: url, label: url.lastPathComponent)
      activeVideoFrameIndex = 0
      currentImage = thumbnails[0]
      videoProgress = nil
      isClassifying = false
      return result
    } catch let error as ImageClassifierError {
      guard generation == currentGen else { return nil }
      isClassifying = false
      videoProgress = nil
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isClassifying = false
      videoProgress = nil
      if !(error is CancellationError) {
        errorMessage = error.localizedDescription
      }
      isGpuError = false
      return nil
    }
  }

  /// Releases camera and MediaPipe resources.
  public func close() async {
    activeTask?.cancel()
    stopCameraSession()
    cleanupTemporaryVideoIfNeeded()
    await helper.close()
    isReady = false
  }

  // MARK: - Private Pipeline Helpers

  private func reloadForConfigurationChange() {
    if selectedTab == .camera {
      if isCameraRunning {
        startCameraPipeline()
      } else {
        scheduleReload()
      }
    } else {
      scheduleReload()
    }
  }

  private func scheduleReload() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadClassifier()
      let shouldClassify =
        self.autoClassifyOnChanges
        || (self.autoClassifyOnInitialLoad && !self.hasCompletedInitialClassification)
      if loaded && shouldClassify && self.selectedTab == .gallery {
        self.hasCompletedInitialClassification = true
        await self.runGalleryClassification()
      }
    }
  }

  private func scheduleGalleryClassification() {
    guard selectedTab == .gallery, isReady, !isModelLoading else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      await self?.runGalleryClassification()
    }
  }

  private func runGalleryClassification() async {
    switch gallerySource {
    case .bundled, .photoLibrary:
      _ = await classifyCurrentImage()
    case .videoLibrary(let url, _):
      _ = await classifyVideo(at: url)
    }
  }

  private func startCameraPipeline() {
    guard cameraAuthorization == .authorized else { return }
    activeTask?.cancel()
    let model = selectedModel
    let delegate = selectedDelegate
    let limit = maxResults
    let threshold = scoreThreshold
    let facing = cameraFacing
    let helperRef = helper

    generation &+= 1
    let currentGen = generation

    isModelLoading = true
    errorMessage = nil
    isGpuError = false
    liveResult = nil

    activeTask = Task { [weak self] in
      guard let self else { return }
      do {
        let loadMs = try await helperRef.startLiveStream(
          model: model,
          delegate: delegate,
          maxResults: limit,
          scoreThreshold: threshold
        ) { [weak self] event in
          Task { @MainActor [weak self] in
            guard let self, self.selectedTab == .camera, self.generation == currentGen else {
              return
            }
            switch event {
            case .classification(let result):
              self.liveResult = result
              self.errorMessage = nil
            case .error(let message):
              self.errorMessage = message
            }
          }
        }
        guard self.generation == currentGen, self.selectedTab == .camera else {
          await helperRef.stopLiveStream()
          return
        }
        self.modelLoadTimeMs = loadMs
        self.isModelLoading = false
        self.isReady = true
        self.cameraController.start(facing: facing) { sampleBuffer, orientation in
          helperRef.submitLiveSampleBuffer(sampleBuffer, orientation: orientation)
        }
        self.isCameraRunning = true
      } catch let error as ImageClassifierError {
        guard self.generation == currentGen else { return }
        self.isModelLoading = false
        self.isCameraRunning = false
        self.errorMessage = error.localizedDescription
        self.isGpuError = error.isGpuError
      } catch {
        guard self.generation == currentGen else { return }
        self.isModelLoading = false
        self.isCameraRunning = false
        self.errorMessage = error.localizedDescription
        self.isGpuError = delegate == .gpu
      }
    }
  }

  private func stopCameraSession() {
    cameraController.stop()
    isCameraRunning = false
    let helperRef = helper
    Task {
      await helperRef.stopLiveStream()
    }
  }

  private func cleanupTemporaryVideoIfNeeded() {
    if let url = temporaryVideoURL {
      try? FileManager.default.removeItem(at: url)
      temporaryVideoURL = nil
    }
  }

  // MARK: - Static Utilities

  private static func clampMaxResults(_ value: Int) -> Int {
    min(max(value, 1), 5)
  }

  private static func clampScoreThreshold(_ value: Float) -> Float {
    let clamped = min(max(value, 0.0), 0.9)
    return (clamped * 10.0).rounded() / 10.0
  }

  private static func currentCameraAuthorizationState() -> CameraAuthorizationState {
    #if targetEnvironment(simulator)
    return .unavailable
    #else
    let hasCamera =
      AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
      || AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
    guard hasCamera else { return .unavailable }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: return .authorized
    case .notDetermined: return .notDetermined
    case .denied, .restricted: return .denied
    @unknown default: return .denied
    }
    #endif
  }

  private static func loadBundledImage(_ photo: BundledSamplePhoto, in bundle: Bundle) -> UIImage? {
    guard let url = photo.url(in: bundle) else { return nil }
    return UIImage(contentsOfFile: url.path)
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

  /// Normalizes picked photo data (HEIC, rotated camera photos, large bitmaps) into an upright
  /// RGBA `UIImage` bounded at `maxDimension` pixels.
  private static func decodeAndNormalizeImageData(
    _ rawData: Data,
    maxDimension: CGFloat = 1024
  ) -> UIImage? {
    guard let image = UIImage(data: rawData) else { return nil }
    let originalSize = image.size
    guard originalSize.width > 0, originalSize.height > 0 else { return nil }

    let longestSide = max(originalSize.width, originalSize.height)
    let scaleRatio = longestSide > maxDimension ? (maxDimension / longestSide) : 1.0
    let targetSize = CGSize(
      width: max(1, (originalSize.width * scaleRatio).rounded()),
      height: max(1, (originalSize.height * scaleRatio).rounded())
    )

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = false
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    return renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
  }
}

// MARK: - Live Camera Capture Controller

/// Lightweight Swift 6 `AVCaptureSession` controller delivering BGRA camera frames off the main
/// thread for `LIVE_STREAM` image classification.
final class CameraCaptureController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(label: "com.google.mediapipe.imageclassifier.camera")
  private let outputQueue = DispatchQueue(
    label: "com.google.mediapipe.imageclassifier.camera.output"
  )
  private let lock = NSLock()
  private var onFrame: (@Sendable (CMSampleBuffer, UIImage.Orientation) -> Void)?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var currentInput: AVCaptureDeviceInput?
  private var isConfigured = false

  var hasBothCameras: Bool {
    #if targetEnvironment(simulator)
    return false
    #else
    return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
      && AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
    #endif
  }

  func start(
    facing: CameraFacing,
    onFrame: @escaping @Sendable (CMSampleBuffer, UIImage.Orientation) -> Void
  ) {
    #if targetEnvironment(simulator)
    return
    #else
    lock.lock()
    self.onFrame = onFrame
    lock.unlock()

    sessionQueue.async { [weak self] in
      guard let self else { return }
      self.configureIfNeeded(facing: facing)
      if !self.session.isRunning {
        self.session.startRunning()
      }
    }
    #endif
  }

  func switchCamera(to facing: CameraFacing) {
    #if targetEnvironment(simulator)
    return
    #else
    sessionQueue.async { [weak self] in
      guard let self else { return }
      self.session.beginConfiguration()
      if let existingInput = self.currentInput {
        self.session.removeInput(existingInput)
        self.currentInput = nil
      }
      self.attachInput(facing: facing)
      self.updateVideoConnection(facing: facing)
      self.session.commitConfiguration()
    }
    #endif
  }

  func stop() {
    lock.lock()
    self.onFrame = nil
    lock.unlock()

    #if !targetEnvironment(simulator)
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
    #endif
  }

  private func configureIfNeeded(facing: CameraFacing) {
    if isConfigured {
      if currentInput?.device.position != facing.avPosition {
        session.beginConfiguration()
        if let existingInput = currentInput {
          session.removeInput(existingInput)
          currentInput = nil
        }
        attachInput(facing: facing)
        updateVideoConnection(facing: facing)
        session.commitConfiguration()
      }
      return
    }

    session.beginConfiguration()
    session.sessionPreset = .high
    attachInput(facing: facing)

    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [
      String(kCVPixelBufferPixelFormatTypeKey): kCMPixelFormat_32BGRA
    ]
    output.setSampleBufferDelegate(self, queue: outputQueue)
    if session.canAddOutput(output) {
      session.addOutput(output)
      videoOutput = output
      updateVideoConnection(facing: facing)
    }

    session.commitConfiguration()
    isConfigured = true
  }

  private func attachInput(facing: CameraFacing) {
    guard
      let device = AVCaptureDevice.default(
        .builtInWideAngleCamera,
        for: .video,
        position: facing.avPosition
      )
        ?? AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: device),
      session.canAddInput(input)
    else {
      return
    }
    session.addInput(input)
    currentInput = input
  }

  private func updateVideoConnection(facing: CameraFacing) {
    guard let connection = videoOutput?.connection(with: .video) else { return }
    if connection.isVideoRotationAngleSupported(90) {
      connection.videoRotationAngle = 90
    }
    if connection.isVideoMirroringSupported {
      connection.isVideoMirrored = (facing == .front)
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    lock.lock()
    let handler = onFrame
    lock.unlock()
    handler?(sampleBuffer, .up)
  }
}
