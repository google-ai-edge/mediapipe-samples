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
import Foundation
import ImageIO
import MediaPipeSampleUI
import Observation
import UIKit
import os

/// Top-level workspace tab in the Object Detector sample.
public enum ObjectDetectorTab: String, CaseIterable, Identifiable, Sendable {
  case gallery = "Gallery"
  case camera = "Camera"

  public var id: String { rawValue }

  public var systemImage: String {
    switch self {
    case .gallery: return "photo.on.rectangle"
    case .camera: return "camera.fill"
    }
  }
}

/// Curated sample photo bundled inside the app for instant one-tap detection.
public struct BundledObjectSamplePhoto: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let shortLabel: String
  public let resourceName: String
  public let fileExtension: String

  public init(
    id: String,
    label: String,
    shortLabel: String? = nil,
    resourceName: String,
    fileExtension: String
  ) {
    self.id = id
    self.label = label
    self.shortLabel = shortLabel ?? label
    self.resourceName = resourceName
    self.fileExtension = fileExtension
  }

  public func url(in bundle: Bundle = .main) -> URL? {
    if let direct = bundle.url(forResource: resourceName, withExtension: fileExtension) {
      return direct
    }
    if let nested = bundle.url(
      forResource: resourceName,
      withExtension: fileExtension,
      subdirectory: "Samples"
    ) {
      return nested
    }
    if bundle != Bundle.main {
      return Bundle.main.url(forResource: resourceName, withExtension: fileExtension)
    }
    return nil
  }

  public static let coupleAndDog = BundledObjectSamplePhoto(
    id: "coupleanddog",
    label: "Couple & Dog",
    shortLabel: "Walk",
    resourceName: "coupleanddog",
    fileExtension: "jpeg"
  )

  public static let catAndDog = BundledObjectSamplePhoto(
    id: "cat_and_dog",
    label: "Cat & Dog",
    shortLabel: "Cat & Dog",
    resourceName: "cat_and_dog",
    fileExtension: "jpg"
  )

  public static let dinnerTable = BundledObjectSamplePhoto(
    id: "sample_objects",
    label: "Dinner Table",
    shortLabel: "Dinner",
    resourceName: "sample_objects",
    fileExtension: "jpg"
  )

  public static let petsStudio = BundledObjectSamplePhoto(
    id: "cats_and_dogs",
    label: "Pets Studio",
    shortLabel: "Pets",
    resourceName: "cats_and_dogs",
    fileExtension: "jpg"
  )

  public static let all: [BundledObjectSamplePhoto] = [
    coupleAndDog,
    catAndDog,
    dinnerTable,
    petsStudio,
  ]
}

/// Live camera hardware and authorization state.
public enum CameraSessionStatus: Equatable, Sendable {
  case unavailable
  case needsPermission
  case permissionDenied
  case starting
  case running
  case error(String)
}

// MARK: - Live Camera Capture Coordinator

private final class LiveCameraCaptureController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(
    label: "com.google.mediapipe.objectdetector.cameraSession"
  )
  private let sampleBufferQueue = DispatchQueue(
    label: "com.google.mediapipe.objectdetector.sampleBuffer"
  )
  private let frameGate = OSAllocatedUnfairLock<
    (
      isConfigured: Bool,
      isProcessingFrame: Bool,
      onFrame: (@Sendable (SendableSampleBuffer, Int) -> Void)?
    )
  >(initialState: (isConfigured: false, isProcessingFrame: false, onFrame: nil))

  private var currentInput: AVCaptureDeviceInput?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var currentPosition: AVCaptureDevice.Position = .back

  static var isCameraHardwareAvailable: Bool {
    #if targetEnvironment(simulator)
    return false
    #else
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .builtInDualCamera, .builtInTripleCamera],
      mediaType: .video,
      position: .unspecified
    )
    return !discovery.devices.isEmpty
    #endif
  }

  static var hasBothFrontAndBackCameras: Bool {
    #if targetEnvironment(simulator)
    return false
    #else
    let hasBack =
      AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    let hasFront =
      AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
    return hasBack && hasFront
    #endif
  }

  func setFrameHandler(_ handler: (@Sendable (SendableSampleBuffer, Int) -> Void)?) {
    frameGate.withLock { state in
      state.onFrame = handler
      if handler == nil {
        state.isProcessingFrame = false
      }
    }
  }

  func markFrameComplete() {
    frameGate.withLock { $0.isProcessingFrame = false }
  }

  func start(
    position: AVCaptureDevice.Position,
    completion: @escaping @Sendable (Result<Void, Error>) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      do {
        try self.configureIfNeeded(position: position)
        if !self.session.isRunning {
          self.session.startRunning()
        }
        completion(.success(()))
      } catch {
        completion(.failure(error))
      }
    }
  }

  func switchPosition(
    to position: AVCaptureDevice.Position,
    completion: @escaping @Sendable (Result<Void, Error>) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      do {
        try self.reconfigureInput(position: position)
        completion(.success(()))
      } catch {
        completion(.failure(error))
      }
    }
  }

  func stop() {
    setFrameHandler(nil)
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func configureIfNeeded(position: AVCaptureDevice.Position) throws {
    let alreadyConfigured = frameGate.withLock { $0.isConfigured }
    if alreadyConfigured {
      if currentPosition != position {
        try reconfigureInput(position: position)
      }
      return
    }

    session.beginConfiguration()
    defer { session.commitConfiguration() }

    session.sessionPreset = .hd1280x720

    guard let camera = Self.cameraDevice(for: position) else {
      throw NSError(
        domain: "ObjectDetectorCamera",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "No video capture device is available."]
      )
    }

    let input = try AVCaptureDeviceInput(device: camera)
    guard session.canAddInput(input) else {
      throw NSError(
        domain: "ObjectDetectorCamera",
        code: -2,
        userInfo: [NSLocalizedDescriptionKey: "Unable to attach camera input to capture session."]
      )
    }
    session.addInput(input)
    currentInput = input
    currentPosition = camera.position

    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]
    output.setSampleBufferDelegate(self, queue: sampleBufferQueue)

    guard session.canAddOutput(output) else {
      throw NSError(
        domain: "ObjectDetectorCamera",
        code: -3,
        userInfo: [NSLocalizedDescriptionKey: "Unable to attach video output to capture session."]
      )
    }
    session.addOutput(output)
    videoOutput = output
    Self.configureVideoConnection(output.connection(with: .video), position: camera.position)

    frameGate.withLock { $0.isConfigured = true }
  }

  private func reconfigureInput(position: AVCaptureDevice.Position) throws {
    guard let camera = Self.cameraDevice(for: position) else {
      throw NSError(
        domain: "ObjectDetectorCamera",
        code: -4,
        userInfo: [NSLocalizedDescriptionKey: "Requested camera lens is unavailable."]
      )
    }

    let newInput = try AVCaptureDeviceInput(device: camera)

    session.beginConfiguration()
    defer { session.commitConfiguration() }

    if let existing = currentInput {
      session.removeInput(existing)
    }
    if session.canAddInput(newInput) {
      session.addInput(newInput)
      currentInput = newInput
      currentPosition = camera.position
    } else if let existing = currentInput, session.canAddInput(existing) {
      session.addInput(existing)
      throw NSError(
        domain: "ObjectDetectorCamera",
        code: -5,
        userInfo: [NSLocalizedDescriptionKey: "Unable to switch to the selected camera lens."]
      )
    }

    Self.configureVideoConnection(videoOutput?.connection(with: .video), position: camera.position)
  }

  private static func cameraDevice(for preferredPosition: AVCaptureDevice.Position)
    -> AVCaptureDevice?
  {
    if let preferred = AVCaptureDevice.default(
      .builtInWideAngleCamera,
      for: .video,
      position: preferredPosition
    ) {
      return preferred
    }
    let fallbackPosition: AVCaptureDevice.Position = preferredPosition == .back ? .front : .back
    return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: fallbackPosition)
      ?? AVCaptureDevice.default(for: .video)
  }

  private static func configureVideoConnection(
    _ connection: AVCaptureConnection?,
    position: AVCaptureDevice.Position
  ) {
    guard let connection else { return }
    if connection.isVideoRotationAngleSupported(90) {
      connection.videoRotationAngle = 90
    }
    if connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = (position == .front)
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let handler: (@Sendable (SendableSampleBuffer, Int) -> Void)? = frameGate.withLock { state in
      guard !state.isProcessingFrame, let callback = state.onFrame else {
        return nil
      }
      state.isProcessingFrame = true
      return callback
    }
    guard let handler else { return }
    let timestampMs = Int(ProcessInfo.processInfo.systemUptime * 1_000.0)
    handler(SendableSampleBuffer(sampleBuffer), timestampMs)
  }
}

// MARK: - ObjectDetectorViewModel

/// Observable MainActor ViewModel driving the MediaPipe Object Detector sample.
@Observable
@MainActor
public final class ObjectDetectorViewModel {
  // MARK: Workspace & Configuration State

  public private(set) var selectedTab: ObjectDetectorTab = .gallery
  public private(set) var selectedModel: ObjectDetectorModelOption
  public private(set) var selectedDelegate: ObjectDetectorDelegateOption
  public private(set) var maxResults: Int
  public private(set) var scoreThreshold: Float
  public private(set) var currentRunningMode: ObjectDetectorRunningMode

  // MARK: Runtime Status

  public private(set) var isModelLoading: Bool = false
  public private(set) var isDetecting: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var videoProgress: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // MARK: Gallery State

  public private(set) var selectedSamplePhoto: BundledObjectSamplePhoto = .coupleAndDog
  public private(set) var isUsingCustomMedia: Bool = false
  public private(set) var galleryMediaLabel: String = BundledObjectSamplePhoto.coupleAndDog.label
  public private(set) var galleryImage: UIImage?
  public private(set) var galleryVideoURL: URL?
  public private(set) var galleryVideoResult: ObjectDetectionVideoResult?
  public private(set) var galleryResult: ObjectDetectionFrame?

  // MARK: Camera State

  public private(set) var cameraStatus: CameraSessionStatus
  public private(set) var isFrontCamera: Bool = false
  public private(set) var liveResult: ObjectDetectionFrame?

  public var isCameraHardwareAvailable: Bool {
    LiveCameraCaptureController.isCameraHardwareAvailable
  }

  public var canFlipCamera: Bool {
    LiveCameraCaptureController.hasBothFrontAndBackCameras
  }

  public var captureSession: AVCaptureSession {
    cameraController.session
  }

  // MARK: Private Dependencies

  private let helper: ObjectDetectorHelper
  private let resourceBundle: Bundle
  private let cameraController = LiveCameraCaptureController()
  private let autoDetectSampleOnLaunch: Bool
  private let autoDetectOnChanges: Bool
  private var hasCompletedInitialDetection: Bool = false
  private var loadedRunningMode: ObjectDetectorRunningMode?
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [String: UIImage] = [:]

  // MARK: Computed Presentation Properties

  public var isBusy: Bool {
    isModelLoading || isDetecting
  }

  public var activeFrame: ObjectDetectionFrame? {
    selectedTab == .camera ? liveResult : galleryResult
  }

  public var activeLatencyMs: Double? {
    activeFrame?.inferenceTimeMs
  }

  public var headerSubtitle: String {
    "\(selectedModel.displayName) · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.displayName)…")
    }
    if isDetecting {
      if let progress = videoProgress {
        return .loading("Analyzing video \(Int((progress * 100).rounded()))%…")
      }
      return .loading("Detecting objects…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Detector unavailable")
    }
    if selectedTab == .camera {
      switch cameraStatus {
      case .running:
        return .ready("Live · On-Device")
      case .starting:
        return .loading("Starting camera…")
      case .unavailable:
        return .ready("Gallery Ready · No Camera")
      case .needsPermission, .permissionDenied:
        return .ready("Camera Permission Needed")
      case .error:
        return .failed("Camera unavailable")
      }
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  public static let maxResultOptions: [Int] = [1, 3, 5, 10]

  // MARK: Initialization

  public init(
    model: ObjectDetectorModelOption = .efficientDetLite0Float32,
    delegate: ObjectDetectorDelegateOption = .cpu,
    maxResults: Int = 5,
    scoreThreshold: Float = 0.5,
    runningMode: ObjectDetectorRunningMode = .image,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoDetectSampleOnLaunch: Bool = false,
    autoDetectOnChanges: Bool? = nil
  ) {
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.maxResults = min(max(maxResults, 1), 10)
    self.scoreThreshold = min(max(scoreThreshold, 0.0), 1.0)
    self.currentRunningMode = runningMode
    self.helper = ObjectDetectorHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoDetectSampleOnLaunch = autoDetectSampleOnLaunch
    self.autoDetectOnChanges = autoDetectOnChanges ?? autoDetectSampleOnLaunch
    self.cameraStatus = Self.initialCameraStatus()

    if let initialImage = loadSampleImage(.coupleAndDog) {
      self.galleryImage = initialImage
    }

    if autoLoad {
      scheduleReloadAndRedetect()
    }
  }

  // MARK: - Synchronous UI Actions

  public func selectTab(_ tab: ObjectDetectorTab) {
    guard selectedTab != tab else { return }
    activeTask?.cancel()
    selectedTab = tab
    errorMessage = nil
    isGpuError = false

    switch tab {
    case .gallery:
      stopCameraSession()
      liveResult = nil
      let targetMode: ObjectDetectorRunningMode = galleryVideoURL != nil ? .video : .image
      currentRunningMode = targetMode
      scheduleReloadAndRedetect()

    case .camera:
      currentRunningMode = .liveStream
      liveResult = nil
      startCameraWorkspace()
    }
  }

  public func selectSamplePhoto(_ photo: BundledObjectSamplePhoto) {
    selectedSamplePhoto = photo
    isUsingCustomMedia = false
    galleryMediaLabel = photo.label
    clearTemporaryVideoFileIfNeeded()
    galleryVideoURL = nil
    galleryVideoResult = nil
    videoProgress = nil
    errorMessage = nil
    isGpuError = false

    guard let image = loadSampleImage(photo) else {
      galleryImage = nil
      galleryResult = nil
      errorMessage = "Sample image '\(photo.label)' could not be loaded from the app bundle."
      return
    }
    galleryImage = image

    if autoDetectOnChanges {
      scheduleGalleryPhotoDetection(image)
    } else {
      galleryResult = nil
    }
  }

  @discardableResult
  public func handlePickedImageData(_ rawData: Data, label: String = "Photo Library") -> Bool {
    guard let decoded = Self.decodeAndNormalizePickedImage(rawData) else {
      errorMessage = "Could not decode the selected photo."
      return false
    }
    isUsingCustomMedia = true
    galleryMediaLabel = label
    clearTemporaryVideoFileIfNeeded()
    galleryVideoURL = nil
    galleryVideoResult = nil
    videoProgress = nil
    galleryImage = decoded
    errorMessage = nil
    isGpuError = false

    if autoDetectOnChanges {
      scheduleGalleryPhotoDetection(decoded)
    } else {
      galleryResult = nil
    }
    return true
  }

  public func handlePickedVideoURL(_ url: URL, label: String = "Video Clip") {
    isUsingCustomMedia = true
    galleryMediaLabel = label
    clearTemporaryVideoFileIfNeeded()
    galleryImage = nil
    galleryVideoURL = url
    galleryVideoResult = nil
    galleryResult = nil
    videoProgress = 0
    errorMessage = nil
    isGpuError = false

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      _ = await self?.detect(videoURL: url)
    }
  }

  public func updateVideoPlaybackTime(milliseconds: Int) {
    guard let videoResult = galleryVideoResult,
      let frame = videoResult.frame(atMilliseconds: milliseconds)
    else {
      return
    }
    if galleryResult != frame {
      galleryResult = frame
    }
  }

  /// Selects a model from the Settings UI.
  ///
  /// Automatically switches to CPU when a CPU-only (int8) model is selected so the UI never
  /// enters an unsupported model+delegate combination.
  public func selectModel(_ model: ObjectDetectorModelOption) {
    guard selectedModel != model else { return }
    selectedModel = model
    if !model.supportsGpu && selectedDelegate == .gpu {
      selectedDelegate = .cpu
    }
    liveResult = nil
    scheduleReloadAndRedetect()
  }

  public func selectDelegate(_ delegate: ObjectDetectorDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    liveResult = nil
    scheduleReloadAndRedetect()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      scheduleReloadAndRedetect()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func selectMaxResults(_ value: Int) {
    let clamped = min(max(value, 1), 10)
    guard maxResults != clamped else { return }
    maxResults = clamped
    scheduleReloadAndRedetect()
  }

  public func setScoreThreshold(_ value: Float) {
    let stepped = (value * 20).rounded() / 20
    let clamped = min(max(stepped, 0.05), 0.95)
    guard abs(scoreThreshold - clamped) > 0.001 else { return }
    scoreThreshold = clamped
    scheduleReloadAndRedetect()
  }

  public func retryInitialization() {
    if selectedTab == .camera {
      startCameraWorkspace()
    } else {
      scheduleReloadAndRedetect()
    }
  }

  public func requestCameraPermissionAndStart() {
    guard isCameraHardwareAvailable else {
      cameraStatus = .unavailable
      return
    }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      if granted {
        self.startCameraWorkspace()
      } else {
        self.cameraStatus = .permissionDenied
      }
    }
  }

  public func toggleCameraLens() {
    guard isCameraHardwareAvailable, canFlipCamera else { return }
    let nextFront = !isFrontCamera
    isFrontCamera = nextFront
    liveResult = nil
    let position: AVCaptureDevice.Position = nextFront ? .front : .back
    cameraController.switchPosition(to: position) { [weak self] result in
      if case .failure(let error) = result {
        Task { @MainActor [weak self] in
          self?.cameraStatus = .error(error.localizedDescription)
        }
      }
    }
  }

  public func handleSceneBackgrounded() {
    if selectedTab == .camera {
      stopCameraSession()
    }
  }

  public func handleSceneForegrounded() {
    if selectedTab == .camera {
      startCameraWorkspace()
    }
  }

  // MARK: - Thumbnails

  public func thumbnail(for photo: BundledObjectSamplePhoto) -> UIImage? {
    if let cached = thumbnailCache[photo.id] {
      return cached
    }
    guard let url = photo.url(in: resourceBundle) else { return nil }
    let image = Self.downsampledImage(at: url, maxPixelSize: 220) ?? UIImage(contentsOfFile: url.path)
    if let image {
      thumbnailCache[photo.id] = image
    }
    return image
  }

  // MARK: - Awaitable Operations (for Tests & Validation Harnesses)

  /// Loads or reloads `ObjectDetectorHelper` with the current configuration and awaits completion.
  @discardableResult
  public func loadDetector() async -> Bool {
    generation &+= 1
    let currentGen = generation
    let model = selectedModel
    let delegate = selectedDelegate
    let limit = maxResults
    let threshold = scoreThreshold
    let mode = currentRunningMode

    isModelLoading = true
    isReady = false
    errorMessage = nil
    isGpuError = false

    let liveHandler: (@Sendable (Result<ObjectDetectionFrame, ObjectDetectorError>) -> Void)?
    if mode == .liveStream {
      liveHandler = { [weak self] outcome in
        Task { @MainActor [weak self] in
          self?.handleLiveStreamOutcome(outcome)
        }
      }
    } else {
      liveHandler = nil
    }

    do {
      let loadMs = try await helper.load(
        model: model,
        delegate: delegate,
        maxResults: limit,
        scoreThreshold: threshold,
        runningMode: mode,
        onLiveStreamResult: liveHandler
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      loadedRunningMode = mode
      isModelLoading = false
      isReady = true
      return true
    } catch let error as ObjectDetectorError {
      guard generation == currentGen else { return false }
      loadedRunningMode = nil
      isModelLoading = false
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return false
    } catch {
      guard generation == currentGen else { return false }
      loadedRunningMode = nil
      isModelLoading = false
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = delegate == .gpu
      return false
    }
  }

  /// Updates configuration fields in a single batch and reloads the detector once.
  ///
  /// Programmatic calls preserve the explicitly requested `delegate` without overriding it,
  /// allowing tests and validation harnesses to assert explicit GPU error surfacing on int8 models.
  @discardableResult
  public func configure(
    model: ObjectDetectorModelOption? = nil,
    delegate: ObjectDetectorDelegateOption? = nil,
    maxResults: Int? = nil,
    scoreThreshold: Float? = nil,
    runningMode: ObjectDetectorRunningMode? = nil
  ) async -> Bool {
    activeTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let maxResults { self.maxResults = min(max(maxResults, 1), 10) }
    if let scoreThreshold { self.scoreThreshold = min(max(scoreThreshold, 0.0), 1.0) }
    if let runningMode { self.currentRunningMode = runningMode }
    return await loadDetector()
  }

  /// Detects objects in the specified `UIImage`, switching to `.image` mode automatically if needed.
  @discardableResult
  public func detect(
    image: UIImage,
    label: String? = nil
  ) async -> ObjectDetectionFrame? {
    if !isReady || loadedRunningMode != .image {
      currentRunningMode = .image
      guard await loadDetector() else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    if let label {
      galleryMediaLabel = label
    }
    galleryImage = image
    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      let frame = try await helper.detect(image: image)
      guard generation == currentGen else { return nil }
      isDetecting = false
      galleryResult = frame
      return frame
    } catch let error as ObjectDetectorError {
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

  /// Detects objects in one of the bundled sample photos (defaults to the currently selected sample).
  @discardableResult
  public func detectBundledSample(
    _ sample: BundledObjectSamplePhoto? = nil
  ) async -> ObjectDetectionFrame? {
    let target = sample ?? selectedSamplePhoto
    selectedSamplePhoto = target
    isUsingCustomMedia = false
    galleryMediaLabel = target.label
    galleryVideoURL = nil
    galleryVideoResult = nil
    guard let image = loadSampleImage(target) else {
      errorMessage = "Sample image '\(target.label)' could not be loaded."
      return nil
    }
    return await detect(image: image, label: target.label)
  }

  /// Detects objects in a single video frame in `.video` mode (for harnesses and tests).
  @discardableResult
  public func detectVideoFrame(
    _ image: UIImage,
    timestampMs: Int
  ) async -> ObjectDetectionFrame? {
    if !isReady || loadedRunningMode != .video {
      currentRunningMode = .video
      guard await loadDetector() else { return nil }
    }

    do {
      let frame = try await helper.detect(videoFrame: image, timestampMs: timestampMs)
      galleryResult = frame
      return frame
    } catch let error as ObjectDetectorError {
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Detects objects across sampled frames of a local video file in `.video` mode.
  @discardableResult
  public func detect(
    videoURL: URL,
    sampleIntervalMs: Int = 300
  ) async -> ObjectDetectionVideoResult? {
    if !isReady || loadedRunningMode != .video {
      currentRunningMode = .video
      guard await loadDetector() else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    galleryVideoURL = videoURL
    galleryVideoResult = nil
    galleryResult = nil
    isDetecting = true
    videoProgress = 0
    errorMessage = nil
    isGpuError = false

    do {
      let videoResult = try await helper.detect(
        videoURL: videoURL,
        sampleIntervalMs: sampleIntervalMs,
        onProgress: { [weak self] completed, total in
          let fraction = Double(completed) / Double(max(1, total))
          Task { @MainActor [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.videoProgress = fraction
          }
        }
      )
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgress = nil
      galleryVideoResult = videoResult
      galleryResult = videoResult.frames.first
      return videoResult
    } catch is CancellationError {
      if generation == currentGen {
        isDetecting = false
        videoProgress = nil
      }
      return nil
    } catch let error as ObjectDetectorError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgress = nil
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgress = nil
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Submits a still `UIImage` through `.liveStream` async detection (for tests and harnesses).
  @discardableResult
  public func submitLiveFrame(_ image: UIImage, timestampMs: Int) async -> Bool {
    if !isReady || loadedRunningMode != .liveStream {
      currentRunningMode = .liveStream
      guard await loadDetector() else { return false }
    }
    do {
      try await helper.detectAsync(image: image, timestampMs: timestampMs)
      return true
    } catch let error as ObjectDetectorError {
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return false
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = false
      return false
    }
  }

  // MARK: - Private Camera & Scheduling Helpers

  private static func initialCameraStatus() -> CameraSessionStatus {
    guard LiveCameraCaptureController.isCameraHardwareAvailable else {
      return .unavailable
    }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      return .starting
    case .notDetermined:
      return .needsPermission
    case .denied, .restricted:
      return .permissionDenied
    @unknown default:
      return .unavailable
    }
  }

  private func startCameraWorkspace() {
    guard isCameraHardwareAvailable else {
      cameraStatus = .unavailable
      return
    }

    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .notDetermined:
      cameraStatus = .needsPermission
      return
    case .denied, .restricted:
      cameraStatus = .permissionDenied
      return
    case .authorized:
      break
    @unknown default:
      cameraStatus = .unavailable
      return
    }

    cameraStatus = .starting
    currentRunningMode = .liveStream

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadDetector()
      guard loaded, self.selectedTab == .camera else { return }

      let helperRef = self.helper
      let controllerRef = self.cameraController
      controllerRef.setFrameHandler { sampleBox, timestampMs in
        Task {
          do {
            try await helperRef.detectAsync(
              sampleBufferBox: sampleBox,
              orientation: .up,
              timestampMs: timestampMs
            )
          } catch {
            controllerRef.markFrameComplete()
          }
        }
      }

      let position: AVCaptureDevice.Position = self.isFrontCamera ? .front : .back
      controllerRef.start(position: position) { [weak self] result in
        Task { @MainActor [weak self] in
          guard let self, self.selectedTab == .camera else { return }
          switch result {
          case .success:
            self.cameraStatus = .running
          case .failure(let error):
            self.cameraStatus = .error(error.localizedDescription)
          }
        }
      }
    }
  }

  private func stopCameraSession() {
    cameraController.stop()
    if isCameraHardwareAvailable && cameraStatus == .running {
      cameraStatus = .starting
    }
  }

  private func handleLiveStreamOutcome(_ outcome: Result<ObjectDetectionFrame, ObjectDetectorError>) {
    cameraController.markFrameComplete()
    switch outcome {
    case .success(let frame):
      liveResult = frame
      errorMessage = nil
      isGpuError = false
    case .failure(let error):
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
    }
  }

  private func scheduleGalleryPhotoDetection(_ image: UIImage) {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      _ = await self?.detect(image: image)
    }
  }

  private func scheduleReloadAndRedetect() {
    activeTask?.cancel()
    if selectedTab == .camera {
      startCameraWorkspace()
      return
    }

    activeTask = Task { [weak self] in
      guard let self else { return }
      let targetMode: ObjectDetectorRunningMode = self.galleryVideoURL != nil ? .video : .image
      self.currentRunningMode = targetMode
      let loaded = await self.loadDetector()
      guard loaded else { return }

      let shouldRun =
        self.autoDetectOnChanges
        || (self.autoDetectSampleOnLaunch && !self.hasCompletedInitialDetection)
      guard shouldRun else { return }
      self.hasCompletedInitialDetection = true

      if let videoURL = self.galleryVideoURL {
        _ = await self.detect(videoURL: videoURL)
      } else if let image = self.galleryImage {
        _ = await self.detect(image: image)
      } else {
        _ = await self.detectBundledSample()
      }
    }
  }

  private func loadSampleImage(_ photo: BundledObjectSamplePhoto) -> UIImage? {
    guard let url = photo.url(in: resourceBundle) else { return nil }
    return UIImage(contentsOfFile: url.path)
  }

  private func clearTemporaryVideoFileIfNeeded() {
    guard let existing = galleryVideoURL else { return }
    let tempDir = FileManager.default.temporaryDirectory.standardizedFileURL.path
    if existing.standardizedFileURL.path.hasPrefix(tempDir) {
      try? FileManager.default.removeItem(at: existing)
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

  private static func decodeAndNormalizePickedImage(_ rawData: Data, maxDimension: CGFloat = 1600)
    -> UIImage?
  {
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
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    return renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
  }
}
