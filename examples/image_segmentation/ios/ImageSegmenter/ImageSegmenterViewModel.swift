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
import SwiftUI
import os

// MARK: - Workspace & Sample Photo Types

/// Top-level input workspace tabs.
public enum ImageSegmenterInputTab: String, CaseIterable, Identifiable, Sendable {
  case gallery = "Gallery"
  case camera = "Camera"

  public var id: String { rawValue }
}

/// Camera readiness status surfaced to the Camera workspace UI.
public enum ImageSegmenterCameraStatus: Equatable, Sendable {
  case idle
  case starting
  case running
  case unavailable
  case permissionDenied
  case failed(String)
}

/// Bundled demonstration photos located in `ImageSegmenter/images/`.
public struct ImageSegmenterSamplePhoto: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let resourceName: String
  public let fileExtension: String

  public init(id: String, label: String, resourceName: String, fileExtension: String) {
    self.id = id
    self.label = label
    self.resourceName = resourceName
    self.fileExtension = fileExtension
  }

  public static let horseAndRiders = ImageSegmenterSamplePhoto(
    id: "horse_and_riders",
    label: "Horse & Riders",
    resourceName: "segmentation_input_rotation0",
    fileExtension: "jpg"
  )

  public static let catAndDog = ImageSegmenterSamplePhoto(
    id: "cat_and_dog",
    label: "Cat & Dog",
    resourceName: "cat_and_dog",
    fileExtension: "jpg"
  )

  public static let businessPerson = ImageSegmenterSamplePhoto(
    id: "business_person",
    label: "Portrait",
    resourceName: "business-person",
    fileExtension: "png"
  )

  public static let coupleAndDog = ImageSegmenterSamplePhoto(
    id: "couple_and_dog",
    label: "Couple",
    resourceName: "coupleanddog",
    fileExtension: "jpeg"
  )

  public static let all: [ImageSegmenterSamplePhoto] = [
    .horseAndRiders,
    .catAndDog,
    .businessPerson,
    .coupleAndDog,
  ]
}

/// A single segmented frame extracted from a user-selected video clip.
private struct SegmentedVideoFrame {
  let image: CGImage
  let output: ImageSegmenterOutput
  let timestampMs: Int
}

// MARK: - Live Camera Session Controller

/// Manages `AVCaptureSession` lifecycle off the main actor for `LIVE_STREAM` camera segmentation.
private final class LiveCameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "com.google.mediapipe.imagesegmenter.camera.session")
  private let outputQueue = DispatchQueue(label: "com.google.mediapipe.imagesegmenter.camera.output")
  private let videoOutput = AVCaptureVideoDataOutput()

  private struct CallbackBox: Sendable {
    var onSampleBuffer: (@Sendable (CMSampleBuffer, CGImagePropertyOrientation, Int) -> Void)?
    var isProcessingFrame: Bool = false
    var lastTimestampMs: Int = 0
  }

  private let callbackLock = OSAllocatedUnfairLock(initialState: CallbackBox())
  private var isConfigured: Bool = false
  private var currentPosition: AVCaptureDevice.Position = .front
  private var currentDeviceUniqueID: String?

  func setFrameHandler(
    _ handler: (@Sendable (CMSampleBuffer, CGImagePropertyOrientation, Int) -> Void)?
  ) {
    callbackLock.withLock { box in
      box.onSampleBuffer = handler
      box.isProcessingFrame = false
    }
  }

  func markFrameComplete() {
    callbackLock.withLock { box in
      box.isProcessingFrame = false
    }
  }

  func start(
    position: AVCaptureDevice.Position,
    completion: @escaping @Sendable (
      (status: ImageSegmenterCameraStatus, position: AVCaptureDevice.Position, isMirrored: Bool)
    ) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      guard let device = MediaPipeCameraSupport.cameraDevice(for: position) else {
        completion((.unavailable, position, MediaPipeCameraSupport.shouldMirrorVideo(for: position)))
        return
      }

      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized:
        let status = self.configureAndStartLocked(device: device)
        let activePos = self.currentPosition
        completion((status, activePos, MediaPipeCameraSupport.shouldMirrorVideo(for: activePos)))
      case .notDetermined:
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
          guard let self else { return }
          self.sessionQueue.async {
            if granted {
              let resolved = MediaPipeCameraSupport.cameraDevice(for: position) ?? device
              let status = self.configureAndStartLocked(device: resolved)
              let activePos = self.currentPosition
              completion((status, activePos, MediaPipeCameraSupport.shouldMirrorVideo(for: activePos)))
            } else {
              completion(
                (.permissionDenied, position, MediaPipeCameraSupport.shouldMirrorVideo(for: position))
              )
            }
          }
        }
      case .denied, .restricted:
        completion(
          (.permissionDenied, position, MediaPipeCameraSupport.shouldMirrorVideo(for: position))
        )
      @unknown default:
        completion((.unavailable, position, MediaPipeCameraSupport.shouldMirrorVideo(for: position)))
      }
    }
  }

  func switchCamera(
    to position: AVCaptureDevice.Position,
    completion: @escaping @Sendable (
      (status: ImageSegmenterCameraStatus, position: AVCaptureDevice.Position, isMirrored: Bool)
    ) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      guard
        let device = MediaPipeCameraSupport.nextCameraDevice(
          after: self.currentDeviceUniqueID,
          preferredPosition: position
        )
      else {
        let activePos = self.currentPosition
        completion((.unavailable, activePos, MediaPipeCameraSupport.shouldMirrorVideo(for: activePos)))
        return
      }
      let status = self.configureAndStartLocked(device: device)
      let activePos = self.currentPosition
      completion((status, activePos, MediaPipeCameraSupport.shouldMirrorVideo(for: activePos)))
    }
  }

  func stop() {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func configureAndStartLocked(
    device camera: AVCaptureDevice
  ) -> ImageSegmenterCameraStatus {
    let needsInputSetup =
      !isConfigured || session.inputs.isEmpty || currentDeviceUniqueID != camera.uniqueID

    if needsInputSetup {
      session.beginConfiguration()
      if session.canSetSessionPreset(.hd1280x720) {
        session.sessionPreset = .hd1280x720
      }

      for input in session.inputs {
        session.removeInput(input)
      }

      do {
        let deviceInput = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(deviceInput) else {
          session.commitConfiguration()
          return .failed("Unable to attach camera input.")
        }
        session.addInput(deviceInput)
        currentPosition = camera.position
        currentDeviceUniqueID = camera.uniqueID
      } catch {
        session.commitConfiguration()
        return .failed("Camera setup failed: \(error.localizedDescription)")
      }

      if !session.outputs.contains(videoOutput) {
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
          String(kCVPixelBufferPixelFormatTypeKey): Int(kCVPixelFormatType_32BGRA)
        ]
        videoOutput.setSampleBufferDelegate(self, queue: outputQueue)
        guard session.canAddOutput(videoOutput) else {
          session.commitConfiguration()
          return .failed("Unable to attach video frame output.")
        }
        session.addOutput(videoOutput)
      }

      MediaPipeCameraSupport.configureVideoConnection(
        videoOutput.connection(with: .video),
        position: camera.position
      )

      session.commitConfiguration()
      isConfigured = true
    }

    if !session.isRunning {
      session.startRunning()
    }
    MediaPipeCameraSupport.configureVideoConnection(
      videoOutput.connection(with: .video),
      position: currentPosition
    )
    return session.isRunning ? .running : .failed("Camera capture session failed to start.")
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let payload: (@Sendable (CMSampleBuffer, CGImagePropertyOrientation, Int) -> Void, Int)? =
      callbackLock.withLock { box in
        guard !box.isProcessingFrame, let handler = box.onSampleBuffer else {
          return nil
        }
        box.isProcessingFrame = true
        let nowMs = Int(ProcessInfo.processInfo.systemUptime * 1_000.0)
        let monotonic = max(nowMs, box.lastTimestampMs + 1)
        box.lastTimestampMs = monotonic
        return (handler, monotonic)
      }
    guard let (handler, timestampMs) = payload else { return }
    handler(sampleBuffer, .up, timestampMs)
  }
}

// MARK: - ViewModel

/// `@Observable @MainActor` state container for the Image Segmenter sample app and validation
/// harnesses.
@Observable
@MainActor
public final class ImageSegmenterViewModel {
  // MARK: Configuration State

  public private(set) var selectedModel: ImageSegmenterModelOption
  public private(set) var selectedDelegate: ImageSegmenterDelegateOption
  public private(set) var runningMode: ImageSegmenterRunningMode
  public private(set) var outputCategoryMask: Bool
  public private(set) var outputConfidenceMasks: Bool

  // MARK: Workspace State

  public private(set) var selectedTab: ImageSegmenterInputTab = .gallery
  public private(set) var selectedSamplePhoto: ImageSegmenterSamplePhoto = .horseAndRiders
  public private(set) var isUsingCustomMedia: Bool = false
  public private(set) var customMediaLabel: String?
  public private(set) var currentPhoto: CGImage?
  public private(set) var displayStyle: ImageSegmenterDisplayStyle = .overlay
  public var overlayOpacity: Double = 0.58
  public private(set) var highlightedCategoryIndex: Int?

  // MARK: Video Playback State (Gallery Video Mode)

  public private(set) var isVideoMedia: Bool = false
  public private(set) var isPlayingVideo: Bool = false
  public private(set) var currentVideoFrameIndex: Int = 0
  public private(set) var totalVideoFrameCount: Int = 0

  // MARK: Camera State (Live Stream Mode)

  public private(set) var cameraStatus: ImageSegmenterCameraStatus = .idle
  public private(set) var cameraPosition: AVCaptureDevice.Position = .front
  public private(set) var isVideoMirrored: Bool = MediaPipeCameraSupport.shouldMirrorVideo(
    for: .front
  )
  public private(set) var liveMaskImage: CGImage?

  // MARK: Inference & Readiness State

  public private(set) var isModelLoading: Bool = false
  public private(set) var isModelReady: Bool = false
  public private(set) var isSegmenting: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var modelLabels: [String] = []
  public private(set) var latestOutput: ImageSegmenterOutput?
  public private(set) var renderedMaskImage: CGImage?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // MARK: Internals

  private struct LiveRenderConfig: Sendable {
    var style: ImageSegmenterDisplayStyle
    var overlayOpacity: Double
    var highlightedCategoryIndex: Int?
  }

  private let helper: ImageSegmenterHelper
  private let resourceBundle: Bundle
  private let cameraController = LiveCameraController()
  private let liveRenderConfig = OSAllocatedUnfairLock(
    initialState: LiveRenderConfig(
      style: .overlay,
      overlayOpacity: 0.58,
      highlightedCategoryIndex: nil
    )
  )
  private var photoCache: [String: CGImage] = [:]
  private var videoFrames: [SegmentedVideoFrame] = []
  private var videoPlaybackTask: Task<Void, Never>?
  private var activeOperationTask: Task<Void, Never>?
  private var operationGeneration: Int = 0

  /// Underlying `AVCaptureSession` rendered by the Camera preview layer.
  public var captureSession: AVCaptureSession {
    cameraController.session
  }

  public var canSwitchCamera: Bool {
    MediaPipeCameraSupport.canSwitchCamera
  }

  public init(
    helper: ImageSegmenterHelper = ImageSegmenterHelper(),
    bundle: Bundle = .main,
    model: ImageSegmenterModelOption = .deepLabV3,
    delegate: ImageSegmenterDelegateOption = .cpu,
    runningMode: ImageSegmenterRunningMode = .image,
    outputCategoryMask: Bool = true,
    outputConfidenceMasks: Bool = true,
    autoSegmentOnInitialLoad: Bool = false
  ) {
    self.helper = helper
    self.resourceBundle = bundle
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.runningMode = runningMode
    self.outputCategoryMask = outputCategoryMask
    self.outputConfidenceMasks = outputConfidenceMasks
    self.currentPhoto = Self.loadBundledPhoto(ImageSegmenterSamplePhoto.horseAndRiders, in: bundle)
    if let initialPhoto = self.currentPhoto {
      self.photoCache[ImageSegmenterSamplePhoto.horseAndRiders.id] = initialPhoto
    }

    if autoSegmentOnInitialLoad {
      scheduleOperation { [weak self] in
        guard let self else { return }
        await self.loadSegmenter()
        if self.isModelReady {
          _ = await self.segmentCurrentPhoto()
        }
      }
    }
  }

  // MARK: - Derived Presentation Properties

  public var isBusy: Bool {
    isModelLoading || isSegmenting
  }

  public var headerSubtitle: String {
    let classText = modelLabels.isEmpty
      ? selectedModel.categorySummary
      : "\(modelLabels.count) \(modelLabels.count == 1 ? "class" : "classes")"
    return "\(selectedModel.shortName) • \(classText)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.shortName)…")
    }
    if let error = errorMessage {
      return .failed(isGpuError ? "GPU unavailable" : error)
    }
    if isSegmenting {
      return .loading("Segmenting…")
    }
    if selectedTab == .camera {
      switch cameraStatus {
      case .running:
        return .ready("Live • \(selectedModel.shortName)")
      case .starting:
        return .loading("Starting camera…")
      case .unavailable:
        return .ready("Camera unavailable")
      case .permissionDenied:
        return .failed("Camera permission denied")
      case .failed(let message):
        return .failed(message)
      case .idle:
        return .ready("\(selectedModel.shortName) Ready")
      }
    }
    if isModelReady {
      return .ready("\(selectedModel.shortName) Ready")
    }
    return .loading("Initializing…")
  }

  public var activeMediaTitle: String {
    if isUsingCustomMedia {
      return customMediaLabel ?? (isVideoMedia ? "Picked Video" : "Picked Photo")
    }
    return selectedSamplePhoto.label
  }

  public var activeConfidenceClassLabel: String? {
    guard let output = latestOutput else { return nil }
    let targetIndex = highlightedCategoryIndex ?? output.defaultConfidenceCategoryIndex
    guard let targetIndex else { return nil }
    return output.classes.first(where: { $0.categoryIndex == targetIndex })?.displayLabel
      ?? output.confidenceStats.first(where: { $0.categoryIndex == targetIndex })?.label.localizedCapitalized
  }

  public var highlightedClassStats: ImageSegmenterClassStats? {
    guard let highlightedCategoryIndex, let output = latestOutput else { return nil }
    return output.classes.first { $0.categoryIndex == highlightedCategoryIndex }
  }

  // MARK: - Bundled Sample Photo Access

  public func thumbnail(for photo: ImageSegmenterSamplePhoto) -> CGImage? {
    if let cached = photoCache[photo.id] {
      return cached
    }
    guard let loaded = Self.loadBundledPhoto(photo, in: resourceBundle) else {
      return nil
    }
    photoCache[photo.id] = loaded
    return loaded
  }

  public nonisolated static func loadBundledPhoto(
    _ photo: ImageSegmenterSamplePhoto,
    in bundle: Bundle = .main
  ) -> CGImage? {
    if let url = bundle.url(
      forResource: photo.resourceName,
      withExtension: photo.fileExtension,
      subdirectory: "images"
    ), let image = SampleImageIO.decodeUprightCGImage(at: url) {
      return image
    }
    if let url = bundle.url(
      forResource: photo.resourceName,
      withExtension: photo.fileExtension
    ), let image = SampleImageIO.decodeUprightCGImage(at: url) {
      return image
    }
    return nil
  }

  // MARK: - Awaitable Core Operations (App & Validation Harness)

  /// Loads or reloads the MediaPipe `ImageSegmenter` for the active configuration.
  public func loadSegmenter() async {
    isModelLoading = true
    isModelReady = false
    errorMessage = nil
    isGpuError = false

    do {
      let loaded = try await helper.load(
        model: selectedModel,
        delegate: selectedDelegate,
        runningMode: runningMode,
        outputCategoryMask: outputCategoryMask,
        outputConfidenceMasks: outputConfidenceMasks
      )
      modelLoadTimeMs = loaded.loadTimeMs
      modelLabels = loaded.labels
      isModelReady = true
    } catch let error as ImageSegmenterError {
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      isModelReady = false
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = (selectedDelegate == .gpu)
      isModelReady = false
    }

    isModelLoading = false
  }

  /// Reconfigures the segmenter programmatically and reloads the model.
  public func configure(
    model: ImageSegmenterModelOption? = nil,
    delegate: ImageSegmenterDelegateOption? = nil,
    runningMode: ImageSegmenterRunningMode? = nil,
    outputCategoryMask: Bool? = nil,
    outputConfidenceMasks: Bool? = nil
  ) async {
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let runningMode { self.runningMode = runningMode }
    if let outputCategoryMask { self.outputCategoryMask = outputCategoryMask }
    if let outputConfidenceMasks { self.outputConfidenceMasks = outputConfidenceMasks }

    highlightedCategoryIndex = nil
    syncLiveRenderConfig()
    await loadSegmenter()
  }

  /// Segments `currentPhoto` in `.image` running mode and updates UI overlays and stats.
  @discardableResult
  public func segmentCurrentPhoto() async -> ImageSegmenterOutput? {
    guard let photo = currentPhoto else { return nil }
    let capped = ImageSegmenterHelper.normalizedRGBAImage(photo, maxDimension: 1024) ?? photo
    return await segment(image: capped)
  }

  /// Segments an arbitrary `CGImage` in `.image` mode (exact input resolution preserved).
  @discardableResult
  public func segment(image: CGImage) async -> ImageSegmenterOutput? {
    currentPhoto = image
    isVideoMedia = false
    let gen = operationGeneration
    if !isModelReady || runningMode != .image {
      runningMode = .image
      await loadSegmenter()
      guard isModelReady, !Task.isCancelled, operationGeneration == gen else { return nil }
    }

    isSegmenting = true
    errorMessage = nil
    isGpuError = false
    defer {
      if operationGeneration == gen {
        isSegmenting = false
      }
    }

    do {
      let output = try await helper.segment(image: image)
      guard !Task.isCancelled, operationGeneration == gen else { return nil }
      applyOutput(output)
      return output
    } catch let error as ImageSegmenterError {
      guard !Task.isCancelled, operationGeneration == gen else { return nil }
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard !Task.isCancelled, operationGeneration == gen else { return nil }
      errorMessage = error.localizedDescription
      isGpuError = (selectedDelegate == .gpu)
      return nil
    }
  }

  /// Segments a single video frame in `.video` mode at `timestampMs`.
  @discardableResult
  public func segmentVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) async -> ImageSegmenterOutput? {
    currentPhoto = image
    isVideoMedia = false
    if !isModelReady || runningMode != .video {
      runningMode = .video
      await loadSegmenter()
      guard isModelReady else { return nil }
    }

    isSegmenting = true
    errorMessage = nil
    isGpuError = false
    defer { isSegmenting = false }

    do {
      let output = try await helper.segment(
        videoFrame: image,
        timestampInMilliseconds: timestampMs
      )
      applyOutput(output)
      return output
    } catch let error as ImageSegmenterError {
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = (selectedDelegate == .gpu)
      return nil
    }
  }

  /// Submits a still frame in `.liveStream` mode and awaits the asynchronous delegate result.
  @discardableResult
  public func segmentLiveStreamFrame(
    image: CGImage,
    timestampMs: Int
  ) async -> ImageSegmenterOutput? {
    if !isModelReady || runningMode != .liveStream {
      runningMode = .liveStream
      await loadSegmenter()
      guard isModelReady else { return nil }
    }

    isSegmenting = true
    errorMessage = nil
    isGpuError = false
    defer { isSegmenting = false }

    let helperRef = helper
    do {
      let output: ImageSegmenterOutput = try await withCheckedThrowingContinuation { continuation in
        let resumed = OSAllocatedUnfairLock(initialState: false)
        helperRef.setLiveStreamHandler { result in
          let shouldResume = resumed.withLock { already -> Bool in
            if already { return false }
            already = true
            return true
          }
          guard shouldResume else { return }
          helperRef.setLiveStreamHandler(nil)
          continuation.resume(with: result)
        }

        Task {
          do {
            try await helperRef.segmentAsync(image: image, timestampInMilliseconds: timestampMs)
          } catch {
            let shouldResume = resumed.withLock { already -> Bool in
              if already { return false }
              already = true
              return true
            }
            if shouldResume {
              helperRef.setLiveStreamHandler(nil)
              continuation.resume(throwing: error)
            }
          }
        }
      }
      applyOutput(output)
      return output
    } catch let error as ImageSegmenterError {
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = (selectedDelegate == .gpu)
      return nil
    }
  }

  // MARK: - Interactive UI Actions

  public func selectTab(_ tab: ImageSegmenterInputTab) {
    guard tab != selectedTab else { return }
    selectedTab = tab
    highlightedCategoryIndex = nil
    syncLiveRenderConfig()

    switch tab {
    case .gallery:
      stopLiveCamera()
      scheduleOperation { [weak self] in
        guard let self else { return }
        self.outputConfidenceMasks = true
        self.runningMode = self.isVideoMedia ? .video : .image
        await self.loadSegmenter()
        if self.isModelReady && !self.isVideoMedia {
          _ = await self.segmentCurrentPhoto()
        }
      }

    case .camera:
      stopVideoPlayback()
      startLiveCamera()
    }
  }

  public func selectSamplePhoto(_ photo: ImageSegmenterSamplePhoto) {
    stopVideoPlayback()
    isVideoMedia = false
    videoFrames = []
    totalVideoFrameCount = 0
    currentVideoFrameIndex = 0
    selectedSamplePhoto = photo
    isUsingCustomMedia = false
    customMediaLabel = nil
    highlightedCategoryIndex = nil
    latestOutput = nil
    renderedMaskImage = nil
    currentPhoto = thumbnail(for: photo)

    scheduleOperation { [weak self] in
      guard let self else { return }
      if self.runningMode != .image || !self.outputConfidenceMasks || !self.isModelReady {
        self.runningMode = .image
        self.outputCategoryMask = true
        self.outputConfidenceMasks = true
        await self.loadSegmenter()
      }
      if self.isModelReady {
        _ = await self.segmentCurrentPhoto()
      }
    }
  }

  public func setCustomPhotoData(_ data: Data, label: String = "Photo Library") {
    guard let decoded = SampleImageIO.decodeUprightCGImage(from: data, maxDimension: 1024) else {
      errorMessage = "Unable to decode the selected photo."
      return
    }
    let normalized = ImageSegmenterHelper.normalizedRGBAImage(decoded, maxDimension: 1024) ?? decoded
    stopVideoPlayback()
    isVideoMedia = false
    videoFrames = []
    totalVideoFrameCount = 0
    currentVideoFrameIndex = 0
    isUsingCustomMedia = true
    customMediaLabel = label
    highlightedCategoryIndex = nil
    latestOutput = nil
    renderedMaskImage = nil
    currentPhoto = normalized

    scheduleOperation { [weak self] in
      guard let self else { return }
      if self.runningMode != .image || !self.outputConfidenceMasks || !self.isModelReady {
        self.runningMode = .image
        self.outputCategoryMask = true
        self.outputConfidenceMasks = true
        await self.loadSegmenter()
      }
      if self.isModelReady {
        _ = await self.segmentCurrentPhoto()
      }
    }
  }

  /// Extracts frames from a user-selected video clip and segments them in `VIDEO` running mode.
  public func loadCustomVideo(url: URL, label: String = "Picked Video") {
    stopVideoPlayback()
    isVideoMedia = true
    isUsingCustomMedia = true
    customMediaLabel = label
    highlightedCategoryIndex = nil
    latestOutput = nil
    renderedMaskImage = nil
    videoFrames = []
    totalVideoFrameCount = 0
    currentVideoFrameIndex = 0

    scheduleOperation { [weak self] in
      guard let self else { return }
      self.isSegmenting = true
      self.errorMessage = nil
      self.isGpuError = false

      self.runningMode = .video
      self.outputCategoryMask = true
      self.outputConfidenceMasks = true
      await self.loadSegmenter()
      guard self.isModelReady else {
        self.isSegmenting = false
        return
      }

      let asset = AVURLAsset(url: url)
      let durationSeconds: Double
      do {
        let duration = try await asset.load(.duration)
        durationSeconds = max(0.0, CMTimeGetSeconds(duration))
      } catch {
        self.errorMessage = "Unable to inspect video duration: \(error.localizedDescription)"
        self.isSegmenting = false
        return
      }

      guard durationSeconds.isFinite && durationSeconds > 0 else {
        self.errorMessage = "Selected video has no playable frames."
        self.isSegmenting = false
        return
      }

      let sampleDuration = min(durationSeconds, 6.0)
      let targetFrameCount = max(2, min(24, Int((sampleDuration * 4.0).rounded())))
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 720, height: 720)
      generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
      generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

      var extracted: [SegmentedVideoFrame] = []
      var lastTimestampMs = -1

      for index in 0..<targetFrameCount {
        if Task.isCancelled { break }
        let frac = targetFrameCount == 1 ? 0.0 : Double(index) / Double(targetFrameCount - 1)
        let seconds = frac * sampleDuration
        let cmTime = CMTime(seconds: seconds, preferredTimescale: 600)

        guard let cgImage = try? await generator.image(at: cmTime).image else { continue }
        let tsMs = max(lastTimestampMs + 1, Int((seconds * 1_000.0).rounded()))
        lastTimestampMs = tsMs

        do {
          let output = try await self.helper.segment(
            videoFrame: cgImage,
            timestampInMilliseconds: tsMs
          )
          extracted.append(
            SegmentedVideoFrame(image: cgImage, output: output, timestampMs: tsMs)
          )
          if extracted.count == 1 {
            self.currentPhoto = cgImage
            self.applyOutput(output)
          }
        } catch let error as ImageSegmenterError {
          self.errorMessage = error.localizedDescription
          self.isGpuError = error.isGpuError
          break
        } catch {
          self.errorMessage = error.localizedDescription
          break
        }
      }

      self.isSegmenting = false
      guard !Task.isCancelled else { return }
      guard !extracted.isEmpty else {
        if self.errorMessage == nil {
          self.errorMessage = "Could not extract video frames for segmentation."
        }
        return
      }

      self.videoFrames = extracted
      self.totalVideoFrameCount = extracted.count
      self.selectVideoFrame(at: 0)
      self.startVideoPlayback()
    }
  }

  public func selectVideoFrame(at index: Int) {
    guard videoFrames.indices.contains(index) else { return }
    currentVideoFrameIndex = index
    let frame = videoFrames[index]
    currentPhoto = frame.image
    applyOutput(frame.output)
  }

  public func toggleVideoPlayback() {
    if isPlayingVideo {
      stopVideoPlayback()
    } else {
      startVideoPlayback()
    }
  }

  public func setDisplayStyle(_ style: ImageSegmenterDisplayStyle) {
    guard displayStyle != style else { return }
    displayStyle = style
    syncLiveRenderConfig()
    rerenderCurrentMask()
    if selectedTab == .camera && style == .confidence && !outputConfidenceMasks {
      startLiveCamera()
    }
  }

  public func setOverlayOpacity(_ value: Double) {
    overlayOpacity = max(0.2, min(0.95, value))
    syncLiveRenderConfig()
    rerenderCurrentMask()
  }

  public func toggleCategoryHighlight(_ categoryIndex: Int) {
    if displayStyle == .confidence {
      // In Confidence mode, tapping a class switches the heatmap to that class immediately.
      if highlightedCategoryIndex == categoryIndex {
        highlightedCategoryIndex = nil
      } else {
        highlightedCategoryIndex = categoryIndex
      }
    } else {
      highlightedCategoryIndex = (highlightedCategoryIndex == categoryIndex) ? nil : categoryIndex
    }
    syncLiveRenderConfig()
    rerenderCurrentMask()
  }

  public func clearCategoryHighlight() {
    guard highlightedCategoryIndex != nil else { return }
    highlightedCategoryIndex = nil
    syncLiveRenderConfig()
    rerenderCurrentMask()
  }

  public func selectModel(_ model: ImageSegmenterModelOption) {
    guard model != selectedModel else { return }
    selectedModel = model
    highlightedCategoryIndex = nil
    latestOutput = nil
    renderedMaskImage = nil
    syncLiveRenderConfig()
    if !model.supportsGpuInUI && selectedDelegate == .gpu {
      selectedDelegate = .cpu
    }
    reloadAndRefreshActiveWorkspace()
  }

  public func selectDelegate(_ delegate: ImageSegmenterDelegateOption) {
    guard delegate != selectedDelegate else { return }
    if delegate == .gpu && !selectedModel.supportsGpuInUI {
      return
    }
    selectedDelegate = delegate
    reloadAndRefreshActiveWorkspace()
  }

  public func switchToCpuDelegate() {
    selectedDelegate = .cpu
    reloadAndRefreshActiveWorkspace()
  }

  public func retryInitialization() {
    reloadAndRefreshActiveWorkspace()
  }

  public func toggleCameraPosition() {
    guard canSwitchCamera else { return }
    let nextPosition: AVCaptureDevice.Position = (cameraPosition == .front) ? .back : .front
    guard selectedTab == .camera else { return }
    cameraStatus = .starting
    cameraController.switchCamera(to: nextPosition) { [weak self] outcome in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.cameraPosition = outcome.position
        self.isVideoMirrored = outcome.isMirrored
        self.cameraStatus = outcome.status
      }
    }
  }

  public func handleSceneActive() {
    if selectedTab == .camera && cameraStatus != .running && cameraStatus != .starting {
      startLiveCamera()
    }
  }

  public func handleSceneDisappear() {
    stopVideoPlayback()
    stopLiveCamera()
  }

  // MARK: - Private Helpers

  private func reloadAndRefreshActiveWorkspace() {
    if selectedTab == .camera {
      startLiveCamera()
      return
    }

    stopVideoPlayback()
    if isVideoMedia {
      // Re-segment the currently displayed frame cleanly in IMAGE mode after model switch.
      isVideoMedia = false
      videoFrames = []
      totalVideoFrameCount = 0
      currentVideoFrameIndex = 0
    }

    scheduleOperation { [weak self] in
      guard let self else { return }
      self.runningMode = .image
      self.outputCategoryMask = true
      self.outputConfidenceMasks = true
      await self.loadSegmenter()
      if self.isModelReady {
        _ = await self.segmentCurrentPhoto()
      }
    }
  }

  private func startLiveCamera() {
    cameraController.setFrameHandler(nil)
    helper.setLiveStreamHandler(nil)
    if cameraStatus != .running {
      cameraStatus = .starting
    }
    liveMaskImage = nil
    latestOutput = nil
    renderedMaskImage = nil
    syncLiveRenderConfig()

    let needsConfidence = (displayStyle == .confidence)
    let helperRef = self.helper
    let cameraControllerRef = self.cameraController
    let renderConfigRef = self.liveRenderConfig

    scheduleOperation { [weak self] in
      guard let self else { return }
      self.runningMode = .liveStream
      self.outputCategoryMask = true
      self.outputConfidenceMasks = needsConfidence
      await self.loadSegmenter()
      guard !Task.isCancelled, self.selectedTab == .camera else { return }
      guard self.isModelReady else {
        self.cameraStatus = .failed(self.errorMessage ?? "Unable to load segmenter.")
        return
      }

      helperRef.setLiveStreamHandler { [weak self] result in
        defer { cameraControllerRef.markFrameComplete() }
        switch result {
        case .success(let output):
          let config = renderConfigRef.withLock { $0 }
          let rendered = SegmentationMaskRenderer.renderMaskImage(
            for: output,
            style: config.style,
            overlayOpacity: config.overlayOpacity,
            highlightedCategoryIndex: config.highlightedCategoryIndex
          )
          Task { @MainActor [weak self] in
            guard let self, self.selectedTab == .camera else { return }
            self.latestOutput = output
            self.liveMaskImage = rendered
            self.renderedMaskImage = rendered
          }
        case .failure(let error):
          Task { @MainActor [weak self] in
            guard let self, self.selectedTab == .camera else { return }
            self.errorMessage = error.localizedDescription
            self.isGpuError = error.isGpuError
          }
        }
      }

      cameraControllerRef.setFrameHandler { [weak self] sampleBuffer, orientation, timestampMs in
        do {
          try helperRef.segmentLiveStreamSampleBuffer(
            sampleBuffer,
            orientation: orientation,
            timestampInMilliseconds: timestampMs
          )
        } catch {
          cameraControllerRef.markFrameComplete()
          if case ImageSegmenterError.notInitialized = error {
            return
          }
          Task { @MainActor [weak self] in
            guard let self, self.selectedTab == .camera else { return }
            self.errorMessage = error.localizedDescription
            if let segError = error as? ImageSegmenterError {
              self.isGpuError = segError.isGpuError
            }
          }
        }
      }

      let position = self.cameraPosition
      cameraControllerRef.start(position: position) { [weak self] outcome in
        Task { @MainActor [weak self] in
          guard let self, self.selectedTab == .camera else { return }
          self.cameraPosition = outcome.position
          self.isVideoMirrored = outcome.isMirrored
          self.cameraStatus = outcome.status
        }
      }
    }
  }

  private func syncLiveRenderConfig() {
    let style = displayStyle
    let opacity = overlayOpacity
    let highlighted = highlightedCategoryIndex
    liveRenderConfig.withLock { config in
      config.style = style
      config.overlayOpacity = opacity
      config.highlightedCategoryIndex = highlighted
    }
  }

  private func stopLiveCamera() {
    cameraController.setFrameHandler(nil)
    cameraController.stop()
    helper.setLiveStreamHandler(nil)
    liveMaskImage = nil
    cameraStatus = .idle
  }

  private func startVideoPlayback() {
    guard videoFrames.count > 1 else { return }
    stopVideoPlayback()
    isPlayingVideo = true
    videoPlaybackTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard let self, !Task.isCancelled, self.isPlayingVideo, !self.videoFrames.isEmpty else {
          break
        }
        let nextIndex = (self.currentVideoFrameIndex + 1) % self.videoFrames.count
        self.selectVideoFrame(at: nextIndex)
      }
    }
  }

  private func stopVideoPlayback() {
    isPlayingVideo = false
    videoPlaybackTask?.cancel()
    videoPlaybackTask = nil
  }

  private func applyOutput(_ output: ImageSegmenterOutput) {
    latestOutput = output
    if let highlighted = highlightedCategoryIndex,
      !output.classes.contains(where: { $0.categoryIndex == highlighted })
    {
      highlightedCategoryIndex = nil
    }
    rerenderCurrentMask()
  }

  private func rerenderCurrentMask() {
    guard let output = latestOutput else {
      renderedMaskImage = nil
      if selectedTab == .camera {
        liveMaskImage = nil
      }
      return
    }
    let rendered = SegmentationMaskRenderer.renderMaskImage(
      for: output,
      style: displayStyle,
      overlayOpacity: overlayOpacity,
      highlightedCategoryIndex: highlightedCategoryIndex
    )
    renderedMaskImage = rendered
    if selectedTab == .camera {
      liveMaskImage = rendered
    }
  }

  private func scheduleOperation(_ work: @escaping @MainActor () async -> Void) {
    activeOperationTask?.cancel()
    operationGeneration += 1
    let gen = operationGeneration
    activeOperationTask = Task { @MainActor [weak self] in
      guard let self, self.operationGeneration == gen else { return }
      await work()
    }
  }
}
