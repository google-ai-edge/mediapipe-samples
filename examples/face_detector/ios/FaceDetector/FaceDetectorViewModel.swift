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
import Observation
import os

/// Top-level workspace tab in the Face Detector sample.
public enum FaceDetectorWorkspaceTab: String, CaseIterable, Identifiable, Sendable {
  case gallery
  case camera

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .gallery: return "Gallery"
    case .camera: return "Camera"
    }
  }

  public var systemImage: String {
    switch self {
    case .gallery: return "photo.on.rectangle"
    case .camera: return "camera"
    }
  }
}

/// A bundled sample portrait photo located under `images/*.jpg` in the app bundle.
public struct FaceDetectorSamplePhoto: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let resourceName: String
  public let fileExtension: String
  public let subdirectory: String
  public let prefersTopCrop: Bool

  public init(
    id: String,
    label: String,
    resourceName: String? = nil,
    fileExtension: String = "jpg",
    subdirectory: String = "images",
    prefersTopCrop: Bool = false
  ) {
    self.id = id
    self.label = label
    self.resourceName = resourceName ?? id
    self.fileExtension = fileExtension
    self.subdirectory = subdirectory
    self.prefersTopCrop = prefersTopCrop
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

  public static let duoFaces = FaceDetectorSamplePhoto(id: "duo_faces", label: "Duo")
  public static let portrait = FaceDetectorSamplePhoto(
    id: "portrait",
    label: "Portrait",
    prefersTopCrop: true
  )
  public static let businessPortrait = FaceDetectorSamplePhoto(
    id: "business_portrait",
    label: "Studio",
    prefersTopCrop: true
  )
  public static let framedFace = FaceDetectorSamplePhoto(id: "framed_face", label: "Framed")

  public static let all: [FaceDetectorSamplePhoto] = [
    duoFaces,
    portrait,
    businessPortrait,
    framedFace,
  ]
}

/// Active media source loaded in the Gallery workspace.
public enum GalleryMediaSource: Equatable, Sendable {
  case sample(FaceDetectorSamplePhoto)
  case customImage(label: String)
  case video(url: URL, label: String)

  public var label: String {
    switch self {
    case .sample(let photo): return photo.label
    case .customImage(let label): return label
    case .video(_, let label): return label
    }
  }

  public var isVideo: Bool {
    if case .video = self { return true }
    return false
  }
}

/// Availability and runtime status of the live camera feed.
public enum CameraStatus: Equatable, Sendable {
  case idle
  case unavailable
  case permissionDenied
  case running
  case error(String)
}

/// Observable MainActor ViewModel driving the MediaPipe Face Detector sample.
@Observable
@MainActor
public final class FaceDetectorViewModel {
  public private(set) var selectedTab: FaceDetectorWorkspaceTab = .gallery
  public private(set) var selectedModel: FaceDetectorModelOption
  public private(set) var selectedDelegate: FaceDetectorDelegateOption
  public private(set) var minDetectionConfidence: Float
  public private(set) var minSuppressionThreshold: Float
  public var showKeypoints: Bool = true

  public private(set) var gallerySource: GalleryMediaSource = .sample(.duoFaces)
  public private(set) var displayedImage: CGImage?
  public private(set) var galleryVideoURL: URL?
  public private(set) var videoProgressText: String?

  public private(set) var galleryResult: FaceDetectionResult?
  public private(set) var galleryVideoResult: FaceDetectionVideoResult?
  public private(set) var liveResult: FaceDetectionResult?

  public private(set) var isModelLoading: Bool = false
  public private(set) var isDetecting: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var activeRunningMode: FaceDetectorRunningMode = .image
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  public private(set) var cameraStatus: CameraStatus = .idle
  public private(set) var cameraPosition: AVCaptureDevice.Position = .front
  public private(set) var isVideoMirrored: Bool = MediaPipeCameraSupport.shouldMirrorVideo(
    for: .front
  )
  public var canFlipCamera: Bool { MediaPipeCameraSupport.canSwitchCamera }

  var captureSession: AVCaptureSession { cameraController.session }

  private let helper: FaceDetectorHelper
  private let resourceBundle: Bundle
  private let autoDetectOnInitialLoad: Bool
  private let autoDetectOnChanges: Bool
  private let cameraController = CameraSessionController()
  private var loadedConfiguration: LoadedDetectorSignature?
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [String: CGImage] = [:]

  private struct LoadedDetectorSignature: Equatable {
    let model: FaceDetectorModelOption
    let delegate: FaceDetectorDelegateOption
    let runningMode: FaceDetectorRunningMode
    let minDetectionConfidence: Float
    let minSuppressionThreshold: Float
  }

  public var isBusy: Bool {
    isModelLoading || isDetecting
  }

  public var availableUIDelegates: [FaceDetectorDelegateOption] {
    selectedModel.supportedUIDelegates
  }

  public var activeResult: FaceDetectionResult? {
    selectedTab == .camera ? liveResult : galleryResult
  }

  public var activeLatencyMs: Double? {
    activeResult?.inferenceTimeMs
  }

  public var selectedSamplePhoto: FaceDetectorSamplePhoto? {
    if case .sample(let photo) = gallerySource {
      return photo
    }
    return nil
  }

  public var headerSubtitle: String {
    "\(selectedModel.displayName) · \(selectedDelegate.shortName)"
  }

  public var hasNonDefaultThresholds: Bool {
    abs(minDetectionConfidence - FaceDetectorHelper.defaultMinDetectionConfidence) > 0.001
      || abs(minSuppressionThreshold - FaceDetectorHelper.defaultMinSuppressionThreshold) > 0.001
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.displayName)…")
    }
    if isDetecting {
      return .loading(videoProgressText ?? "Detecting faces…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Detector unavailable")
    }
    if selectedTab == .camera {
      switch cameraStatus {
      case .running:
        return .ready("Live Camera · On-Device")
      case .unavailable:
        return .ready("Ready · Gallery Mode")
      case .permissionDenied:
        return .failed("Camera permission denied")
      case .error:
        return .failed("Camera error")
      case .idle:
        return isReady ? .ready("Ready · On-Device") : .loading("Initializing…")
      }
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  public init(
    model: FaceDetectorModelOption = .shortRange,
    delegate: FaceDetectorDelegateOption = .cpu,
    minDetectionConfidence: Float = FaceDetectorHelper.defaultMinDetectionConfidence,
    minSuppressionThreshold: Float = FaceDetectorHelper.defaultMinSuppressionThreshold,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoDetectOnInitialLoad: Bool = false,
    autoDetectOnChanges: Bool? = nil
  ) {
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.minDetectionConfidence = minDetectionConfidence
    self.minSuppressionThreshold = minSuppressionThreshold
    self.helper = FaceDetectorHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoDetectOnInitialLoad = autoDetectOnInitialLoad
    self.autoDetectOnChanges = autoDetectOnChanges ?? autoDetectOnInitialLoad

    self.displayedImage = Self.loadSampleCGImage(.duoFaces, in: resourceBundle)

    if autoLoad {
      scheduleGalleryPipeline(forceReload: true, runDetection: autoDetectOnInitialLoad)
    }
  }

  // MARK: - Synchronous UI Actions

  public func selectTab(_ tab: FaceDetectorWorkspaceTab) {
    guard selectedTab != tab else { return }
    activeTask?.cancel()
    selectedTab = tab
    errorMessage = nil
    isGpuError = false

    switch tab {
    case .gallery:
      stopCameraSession()
      liveResult = nil
      scheduleGalleryPipeline(forceReload: false, runDetection: autoDetectOnChanges)
    case .camera:
      startCameraIfNeeded()
    }
  }

  public func selectSamplePhoto(_ photo: FaceDetectorSamplePhoto) {
    clearTemporaryVideoFileIfNeeded()
    galleryVideoURL = nil
    videoProgressText = nil
    gallerySource = .sample(photo)
    displayedImage = Self.loadSampleCGImage(photo, in: resourceBundle)
    galleryVideoResult = nil
    errorMessage = nil
    isGpuError = false
    if !autoDetectOnChanges {
      galleryResult = nil
    }
    scheduleGalleryPipeline(forceReload: false, runDetection: autoDetectOnChanges)
  }

  @discardableResult
  public func setCustomImageData(_ rawData: Data, label: String = "Photo Library") -> Bool {
    guard let image = Self.decodeNormalizedCGImage(from: rawData, maxDimension: 1600) else {
      errorMessage = "Could not decode the selected photo."
      isGpuError = false
      return false
    }
    clearTemporaryVideoFileIfNeeded()
    galleryVideoURL = nil
    videoProgressText = nil
    gallerySource = .customImage(label: label)
    displayedImage = image
    galleryVideoResult = nil
    errorMessage = nil
    isGpuError = false
    if !autoDetectOnChanges {
      galleryResult = nil
    }
    scheduleGalleryPipeline(forceReload: false, runDetection: autoDetectOnChanges)
    return true
  }

  public func setCustomVideoURL(_ url: URL, label: String = "Video Library") {
    clearTemporaryVideoFileIfNeeded()
    gallerySource = .video(url: url, label: label)
    displayedImage = nil
    galleryVideoURL = url
    galleryResult = nil
    galleryVideoResult = nil
    videoProgressText = nil
    errorMessage = nil
    isGpuError = false

    scheduleGalleryPipeline(forceReload: false, runDetection: true)
  }

  public func updateVideoPlaybackTime(milliseconds: Int) {
    guard let videoResult = galleryVideoResult,
      let frame = videoResult.frame(atTimeMs: Double(milliseconds))
    else {
      return
    }
    if galleryResult != frame {
      galleryResult = frame
    }
  }

  public func selectModel(_ model: FaceDetectorModelOption) {
    guard selectedModel != model else { return }
    selectedModel = model
    if !model.supportedUIDelegates.contains(selectedDelegate) {
      selectedDelegate = model.supportedUIDelegates.first ?? .cpu
    }
    errorMessage = nil
    isGpuError = false
    reapplySettings()
  }

  public func selectDelegate(_ delegate: FaceDetectorDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    errorMessage = nil
    isGpuError = false
    reapplySettings()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      retryInitialization()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func updateMinDetectionConfidence(_ value: Float) {
    let clamped = min(max(value, 0.1), 0.95)
    guard abs(minDetectionConfidence - clamped) > 0.001 else { return }
    minDetectionConfidence = clamped
    errorMessage = nil
    isGpuError = false
    reapplySettings()
  }

  public func updateMinSuppressionThreshold(_ value: Float) {
    let clamped = min(max(value, 0.1), 0.95)
    guard abs(minSuppressionThreshold - clamped) > 0.001 else { return }
    minSuppressionThreshold = clamped
    errorMessage = nil
    isGpuError = false
    reapplySettings()
  }

  public func resetThresholds() {
    minDetectionConfidence = FaceDetectorHelper.defaultMinDetectionConfidence
    minSuppressionThreshold = FaceDetectorHelper.defaultMinSuppressionThreshold
    errorMessage = nil
    isGpuError = false
    reapplySettings()
  }

  public func retryInitialization() {
    errorMessage = nil
    isGpuError = false
    reapplySettings(forceReload: true)
  }

  public func toggleCameraPosition() {
    guard canFlipCamera else { return }
    let nextPosition: AVCaptureDevice.Position = (cameraPosition == .front) ? .back : .front
    liveResult = nil
    cameraController.switchPosition(to: nextPosition) { [weak self] activePosition, isMirrored in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.cameraPosition = activePosition
        self.isVideoMirrored = isMirrored
      }
    }
  }

  public func startCameraIfNeeded() {
    guard selectedTab == .camera else { return }
    guard MediaPipeCameraSupport.isCameraHardwareAvailable else {
      cameraStatus = .unavailable
      return
    }

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self, !Task.isCancelled else { return }
      let authorized = await self.cameraController.requestPermissionIfNeeded()
      guard !Task.isCancelled, self.selectedTab == .camera else { return }
      guard authorized else {
        self.cameraStatus = .permissionDenied
        return
      }

      let loaded = await self.performLoadDetector(runningMode: .liveStream)
      guard !Task.isCancelled, loaded, self.selectedTab == .camera else { return }

      let helper = self.helper
      let outcome = await self.cameraController.start(
        position: self.cameraPosition,
        onFrame: { frame, completion in
          Task {
            defer { completion() }
            try? await helper.detectLiveStream(frame: frame)
          }
        }
      )
      guard !Task.isCancelled, self.selectedTab == .camera else {
        self.cameraController.stop()
        return
      }
      self.cameraPosition = outcome.position
      self.isVideoMirrored = outcome.isMirrored
      self.cameraStatus = outcome.status
    }
  }

  public func stopCameraSession() {
    cameraController.stop()
    if cameraStatus == .running {
      cameraStatus = .idle
    }
  }

  // MARK: - Thumbnails

  public func thumbnail(for photo: FaceDetectorSamplePhoto) -> CGImage? {
    if let cached = thumbnailCache[photo.id] {
      return cached
    }
    guard let url = photo.url(in: resourceBundle) else { return nil }
    let image =
      SampleImageIO.downsample(at: url, maxPixelSize: 220)
      ?? SampleImageIO.decodeUprightCGImage(at: url)
    if let image {
      thumbnailCache[photo.id] = image
    }
    return image
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads `FaceDetector` with the current configuration and requested running mode.
  @discardableResult
  public func loadDetector(runningMode: FaceDetectorRunningMode? = nil) async -> Bool {
    activeTask?.cancel()
    return await performLoadDetector(runningMode: runningMode)
  }

  @discardableResult
  private func performLoadDetector(runningMode: FaceDetectorRunningMode? = nil) async -> Bool {
    let targetMode = runningMode ?? (gallerySource.isVideo ? .video : .image)
    let signature = LoadedDetectorSignature(
      model: selectedModel,
      delegate: selectedDelegate,
      runningMode: targetMode,
      minDetectionConfidence: minDetectionConfidence,
      minSuppressionThreshold: minSuppressionThreshold
    )

    generation &+= 1
    let currentGen = generation

    isModelLoading = true
    isDetecting = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    let liveHandler: (@Sendable (Result<FaceDetectionResult, FaceDetectorError>) -> Void)? =
      targetMode == .liveStream
      ? { @Sendable [weak self] outcome in
        _ = Task { @MainActor [weak self] in
          self?.handleLiveStreamOutcome(outcome, expectedGeneration: currentGen)
        }
      }
      : nil

    do {
      let loadMs = try await helper.load(
        model: signature.model,
        delegate: signature.delegate,
        runningMode: signature.runningMode,
        minDetectionConfidence: signature.minDetectionConfidence,
        minSuppressionThreshold: signature.minSuppressionThreshold,
        onLiveStreamResult: liveHandler
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      activeRunningMode = targetMode
      loadedConfiguration = signature
      isModelLoading = false
      isReady = true
      return true
    } catch let error as FaceDetectorError {
      guard generation == currentGen else { return false }
      isModelLoading = false
      isReady = false
      loadedConfiguration = nil
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return false
    } catch {
      guard generation == currentGen else { return false }
      isModelLoading = false
      isReady = false
      loadedConfiguration = nil
      errorMessage = error.localizedDescription
      isGpuError = signature.delegate == .gpu
      return false
    }
  }

  /// Updates configuration fields in a single batch and reloads the detector once.
  @discardableResult
  public func configure(
    model: FaceDetectorModelOption? = nil,
    delegate: FaceDetectorDelegateOption? = nil,
    runningMode: FaceDetectorRunningMode? = nil,
    minDetectionConfidence: Float? = nil,
    minSuppressionThreshold: Float? = nil
  ) async -> Bool {
    activeTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let minDetectionConfidence {
      self.minDetectionConfidence = min(max(minDetectionConfidence, 0.0), 1.0)
    }
    if let minSuppressionThreshold {
      self.minSuppressionThreshold = min(max(minSuppressionThreshold, 0.0), 1.0)
    }
    galleryResult = nil
    galleryVideoResult = nil
    liveResult = nil
    return await performLoadDetector(runningMode: runningMode ?? activeRunningMode)
  }

  /// Runs face detection on an explicit still `CGImage` (auto-loading `.image` mode if needed).
  @discardableResult
  public func detect(image: CGImage) async -> FaceDetectionResult? {
    activeTask?.cancel()
    return await performDetect(image: image)
  }

  @discardableResult
  private func performDetect(image: CGImage) async -> FaceDetectionResult? {
    displayedImage = image
    clearTemporaryVideoFileIfNeeded()
    galleryVideoURL = nil
    let needsLoad = !isReady || activeRunningMode != .image
    if needsLoad {
      let loaded = await performLoadDetector(runningMode: .image)
      guard loaded else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      guard !Task.isCancelled else {
        if generation == currentGen { isDetecting = false }
        return nil
      }
      let detection = try await helper.detect(image: image)
      guard generation == currentGen else { return nil }
      isDetecting = false
      galleryResult = detection
      return detection
    } catch let error as FaceDetectorError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Runs face detection on a single video frame at `timestampMs` (requires `.video` mode).
  @discardableResult
  public func detectVideoFrame(image: CGImage, timestampMs: Int) async -> FaceDetectionResult? {
    activeTask?.cancel()
    displayedImage = image
    clearTemporaryVideoFileIfNeeded()
    galleryVideoURL = nil
    if !isReady || activeRunningMode != .video {
      let loaded = await performLoadDetector(runningMode: .video)
      guard loaded else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      let detection = try await helper.detect(videoFrame: image, timestampMs: timestampMs)
      guard generation == currentGen else { return nil }
      isDetecting = false
      galleryResult = detection
      return detection
    } catch let error as FaceDetectorError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Runs `.video` face detection across sampled frames of the video at `url`.
  @discardableResult
  public func detectVideo(
    at url: URL,
    frameIntervalMs: Double = 300
  ) async -> FaceDetectionVideoResult? {
    activeTask?.cancel()
    return await performDetectVideo(at: url, frameIntervalMs: frameIntervalMs)
  }

  @discardableResult
  private func performDetectVideo(
    at url: URL,
    frameIntervalMs: Double = 300
  ) async -> FaceDetectionVideoResult? {
    // Always load a fresh `.video` instance so timestamps restart cleanly from 0 ms.
    let loaded = await performLoadDetector(runningMode: .video)
    guard loaded else { return nil }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    videoProgressText = "Analyzing video…"
    errorMessage = nil
    isGpuError = false

    do {
      let videoResult = try await helper.detectVideo(
        at: url,
        frameIntervalMs: frameIntervalMs,
        onProgress: { [weak self] completed, total in
          _ = Task { @MainActor [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.videoProgressText = "Analyzing video… \(completed)/\(total)"
          }
        }
      )
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgressText = nil
      galleryVideoResult = videoResult
      galleryResult = videoResult.frames.first
      return videoResult
    } catch is CancellationError {
      if generation == currentGen {
        isDetecting = false
        videoProgressText = nil
      }
      return nil
    } catch let error as FaceDetectorError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgressText = nil
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgressText = nil
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Runs detection on whichever image or video is currently selected in the Gallery workspace.
  @discardableResult
  public func detectCurrentMedia() async -> FaceDetectionResult? {
    activeTask?.cancel()
    return await performDetectCurrentMedia()
  }

  @discardableResult
  private func performDetectCurrentMedia() async -> FaceDetectionResult? {
    switch gallerySource {
    case .sample(let photo):
      if displayedImage == nil {
        displayedImage = Self.loadSampleCGImage(photo, in: resourceBundle)
      }
      guard let image = displayedImage else {
        errorMessage = "Sample photo '\(photo.label)' could not be loaded."
        return nil
      }
      return await performDetect(image: image)

    case .customImage:
      guard let image = displayedImage else { return nil }
      return await performDetect(image: image)

    case .video(let url, _):
      let videoResult = await performDetectVideo(at: url, frameIntervalMs: 250)
      return videoResult?.frames.first
    }
  }

  // MARK: - Private Scheduling & Sync

  private func reapplySettings(forceReload: Bool = false) {
    if selectedTab == .camera {
      startCameraIfNeeded()
    } else {
      scheduleGalleryPipeline(forceReload: forceReload || true, runDetection: autoDetectOnChanges)
    }
  }

  private func scheduleGalleryPipeline(forceReload: Bool, runDetection: Bool) {
    activeTask?.cancel()
    let desiredMode: FaceDetectorRunningMode = gallerySource.isVideo ? .video : .image
    let desiredSignature = LoadedDetectorSignature(
      model: selectedModel,
      delegate: selectedDelegate,
      runningMode: desiredMode,
      minDetectionConfidence: minDetectionConfidence,
      minSuppressionThreshold: minSuppressionThreshold
    )
    let needsLoad = forceReload || !isReady || loadedConfiguration != desiredSignature
    guard needsLoad || runDetection else { return }

    activeTask = Task { [weak self] in
      guard let self, !Task.isCancelled else { return }
      if needsLoad && !self.gallerySource.isVideo {
        let loaded = await self.performLoadDetector(runningMode: desiredMode)
        guard loaded, !Task.isCancelled else { return }
      }
      if runDetection {
        guard !Task.isCancelled else { return }
        _ = await self.performDetectCurrentMedia()
      } else if self.gallerySource.isVideo && needsLoad {
        guard !Task.isCancelled else { return }
        _ = await self.performLoadDetector(runningMode: .video)
      }
    }
  }

  private func handleLiveStreamOutcome(
    _ outcome: Result<FaceDetectionResult, FaceDetectorError>,
    expectedGeneration: UInt64
  ) {
    guard selectedTab == .camera, generation == expectedGeneration else { return }
    switch outcome {
    case .success(let detection):
      liveResult = detection
      errorMessage = nil
    case .failure(let error):
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
    }
  }

  private func clearTemporaryVideoFileIfNeeded() {
    guard let existing = galleryVideoURL else { return }
    let tempDir = FileManager.default.temporaryDirectory.standardizedFileURL.path
    if existing.standardizedFileURL.path.hasPrefix(tempDir) {
      try? FileManager.default.removeItem(at: existing)
    }
  }

  // MARK: - Image Utilities

  private static func loadSampleCGImage(
    _ photo: FaceDetectorSamplePhoto,
    in bundle: Bundle
  ) -> CGImage? {
    guard let url = photo.url(in: bundle) else { return nil }
    return SampleImageIO.decodeUprightCGImage(at: url)
  }

  /// Decodes picked image data into an upright `CGImage` bounded to `maxDimension` pixels.
  public static func decodeNormalizedCGImage(
    from rawData: Data,
    maxDimension: CGFloat = 1600
  ) -> CGImage? {
    SampleImageIO.decodeUprightCGImage(from: rawData, maxDimension: maxDimension)
  }
}

// MARK: - Live Camera Session Controller

private final class CameraSessionController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(
    label: "com.google.mediapipe.FaceDetector.cameraSession"
  )
  private let sampleBufferQueue = DispatchQueue(
    label: "com.google.mediapipe.FaceDetector.cameraFrames",
    qos: .userInteractive
  )
  private let videoOutput = AVCaptureVideoDataOutput()

  private struct FrameGate {
    var isProcessing: Bool = false
    var lastTimestampMs: Int = 0
    var onFrame: (@Sendable (LiveCameraFrame, @escaping @Sendable () -> Void) -> Void)?
  }

  private let frameGate = OSAllocatedUnfairLock(initialState: FrameGate())
  private var isConfigured = false
  private var activePosition: AVCaptureDevice.Position = .front
  private var currentDeviceUniqueID: String?

  func requestPermissionIfNeeded() async -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      return true
    case .notDetermined:
      return await AVCaptureDevice.requestAccess(for: .video)
    default:
      return false
    }
  }

  func start(
    position: AVCaptureDevice.Position,
    onFrame: @escaping @Sendable (LiveCameraFrame, @escaping @Sendable () -> Void) -> Void
  ) async -> (status: CameraStatus, position: AVCaptureDevice.Position, isMirrored: Bool) {
    frameGate.withLock { state in
      state.onFrame = onFrame
      state.isProcessing = false
    }

    return await withCheckedContinuation { continuation in
      sessionQueue.async { [weak self] in
        guard let self else {
          continuation.resume(
            returning: (.unavailable, position, MediaPipeCameraSupport.shouldMirrorVideo(for: position))
          )
          return
        }
        let status = self.configureAndStartOnSessionQueue(position: position)
        let activePos = self.activePosition
        continuation.resume(
          returning: (status, activePos, MediaPipeCameraSupport.shouldMirrorVideo(for: activePos))
        )
      }
    }
  }

  func switchPosition(
    to position: AVCaptureDevice.Position,
    completion: @escaping @Sendable (AVCaptureDevice.Position, Bool) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self, self.isConfigured,
        let device = MediaPipeCameraSupport.nextCameraDevice(
          after: self.currentDeviceUniqueID,
          preferredPosition: position
        )
      else {
        return
      }
      if self.applyCameraDeviceOnSessionQueue(device) {
        let activePos = self.activePosition
        completion(activePos, MediaPipeCameraSupport.shouldMirrorVideo(for: activePos))
      }
    }
  }

  func stop() {
    frameGate.withLock { state in
      state.onFrame = nil
      state.isProcessing = false
    }
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func configureAndStartOnSessionQueue(
    position: AVCaptureDevice.Position
  ) -> CameraStatus {
    let alreadyConfigured = isConfigured
    if !alreadyConfigured {
      session.beginConfiguration()
      if session.canSetSessionPreset(.high) {
        session.sessionPreset = .high
      }

      videoOutput.alwaysDiscardsLateVideoFrames = true
      videoOutput.videoSettings = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ]
      videoOutput.setSampleBufferDelegate(self, queue: sampleBufferQueue)

      guard session.canAddOutput(videoOutput) else {
        session.commitConfiguration()
        return .error("Could not configure camera video output.")
      }
      session.addOutput(videoOutput)
      session.commitConfiguration()
      isConfigured = true
    }

    let shouldConfigureInput: Bool
    if !alreadyConfigured {
      shouldConfigureInput = true
    } else {
      #if os(macOS)
      shouldConfigureInput = session.inputs.isEmpty
      #else
      shouldConfigureInput = session.inputs.isEmpty || activePosition != position
      #endif
    }

    if shouldConfigureInput {
      guard let chosenDevice = MediaPipeCameraSupport.cameraDevice(for: position),
        applyCameraDeviceOnSessionQueue(chosenDevice)
      else {
        return .unavailable
      }
    }

    if !session.isRunning {
      session.startRunning()
    }
    return session.isRunning ? .running : .error("Camera session failed to start.")
  }

  private func applyCameraDeviceOnSessionQueue(_ device: AVCaptureDevice) -> Bool {
    session.beginConfiguration()
    defer { session.commitConfiguration() }

    for input in session.inputs {
      session.removeInput(input)
    }

    do {
      let input = try AVCaptureDeviceInput(device: device)
      guard session.canAddInput(input) else { return false }
      session.addInput(input)
      activePosition = device.position
      currentDeviceUniqueID = device.uniqueID

      MediaPipeCameraSupport.configureVideoConnection(
        videoOutput.connection(with: .video),
        position: device.position
      )
      return true
    } catch {
      return false
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let nowMs = Int(ProcessInfo.processInfo.systemUptime * 1_000.0)
    let submission:
      (
        timestampMs: Int,
        handler: @Sendable (LiveCameraFrame, @escaping @Sendable () -> Void) -> Void
      )? = frameGate.withLock { state in
        guard !state.isProcessing, let handler = state.onFrame else { return nil }
        state.isProcessing = true
        let nextTimestamp = max(nowMs, state.lastTimestampMs + 1)
        state.lastTimestampMs = nextTimestamp
        return (nextTimestamp, handler)
      }

    guard let submission else { return }

    let frame = LiveCameraFrame(
      sampleBuffer: sampleBuffer,
      orientation: .up,
      timestampMs: submission.timestampMs
    )
    submission.handler(frame) { [weak self] in
      self?.frameGate.withLock { state in
        state.isProcessing = false
      }
    }
  }
}
