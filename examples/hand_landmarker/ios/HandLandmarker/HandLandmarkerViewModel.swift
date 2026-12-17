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
import CoreGraphics
import Foundation
import ImageIO
import MediaPipeSampleUI
import Observation
import os

/// A bundled sample photo located under `images/*.jpg` inside the app bundle.
public struct BundledHandPhoto: Identifiable, Equatable, Hashable, Sendable {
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

  public static let twoHands = BundledHandPhoto(id: "woman_hands", label: "Two Hands")
  public static let victory = BundledHandPhoto(id: "victory", label: "Victory")
  public static let pointing = BundledHandPhoto(id: "pointing_up", label: "Pointing")

  public static let all: [BundledHandPhoto] = [
    twoHands,
    victory,
    pointing,
  ]
}

/// Top-level workspace input mode (`Gallery` photo/video vs `Camera` live stream).
public enum HandLandmarkerInputSource: String, CaseIterable, Identifiable, Equatable, Sendable {
  case gallery
  case camera

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .gallery: return "Gallery"
    case .camera: return "Camera"
    }
  }
}

/// Camera lens selection for live hand tracking on physical devices.
public enum CameraPositionOption: String, CaseIterable, Identifiable, Equatable, Sendable {
  case front
  case back

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .front: return "Front"
    case .back: return "Back"
    }
  }

  public var toggled: CameraPositionOption {
    self == .front ? .back : .front
  }

  var avPosition: AVCaptureDevice.Position {
    switch self {
    case .front: return .front
    case .back: return .back
    }
  }
}

/// Lifecycle state of the live `AVCaptureSession` camera feed.
public enum CameraAvailabilityState: Equatable, Sendable {
  case idle
  case starting
  case running
  case unavailable
  case permissionDenied
  case failed(String)
}

// MARK: - Live Camera Session Controller

struct HandCameraOutcome: Sendable {
  let state: CameraAvailabilityState
  let position: AVCaptureDevice.Position
  let isMirrored: Bool
}

/// Manages `AVCaptureSession` off the main thread and forwards `CMSampleBuffer` frames directly
/// to MediaPipe without crossing actor hops.
final class LiveCameraController: NSObject, @unchecked Sendable {
  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(label: "com.google.mediapipe.handlandmarker.camera.session")
  private let sampleBufferQueue = DispatchQueue(
    label: "com.google.mediapipe.handlandmarker.camera.frames",
    qos: .userInteractive
  )
  private let videoOutput = AVCaptureVideoDataOutput()

  private struct CallbackState: Sendable {
    var onSampleBuffer: (@Sendable (CMSampleBuffer) -> Void)?
    var isProcessingFrame: Bool = false
  }

  private let callbackLock = OSAllocatedUnfairLock(initialState: CallbackState())
  private var isConfigured = false
  private var activePosition: AVCaptureDevice.Position = .front
  private var currentDeviceUniqueID: String?

  static var hasAnyCameraDevice: Bool {
    MediaPipeCameraSupport.isCameraHardwareAvailable
  }

  func setSampleBufferHandler(_ handler: (@Sendable (CMSampleBuffer) -> Void)?) {
    callbackLock.withLock { state in
      state.onSampleBuffer = handler
      state.isProcessingFrame = false
    }
  }

  func markFrameComplete() {
    callbackLock.withLock { state in
      state.isProcessingFrame = false
    }
  }

  func start(
    position: CameraPositionOption,
    completion: @escaping @Sendable (HandCameraOutcome) -> Void
  ) {
    let preferred = position.avPosition
    guard Self.hasAnyCameraDevice else {
      completion(
        HandCameraOutcome(
          state: .unavailable,
          position: preferred,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: preferred)
        )
      )
      return
    }

    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      configureAndStart(position: preferred, isSwitch: false, completion: completion)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        guard let self else { return }
        if granted {
          self.configureAndStart(position: preferred, isSwitch: false, completion: completion)
        } else {
          completion(
            HandCameraOutcome(
              state: .permissionDenied,
              position: preferred,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: preferred)
            )
          )
        }
      }
    case .denied, .restricted:
      completion(
        HandCameraOutcome(
          state: .permissionDenied,
          position: preferred,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: preferred)
        )
      )
    @unknown default:
      completion(
        HandCameraOutcome(
          state: .failed("Camera authorization status is unavailable."),
          position: preferred,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: preferred)
        )
      )
    }
  }

  func switchCamera(
    to position: CameraPositionOption,
    completion: @escaping @Sendable (HandCameraOutcome) -> Void
  ) {
    let preferred = position.avPosition
    guard Self.hasAnyCameraDevice else {
      completion(
        HandCameraOutcome(
          state: .unavailable,
          position: preferred,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: preferred)
        )
      )
      return
    }
    configureAndStart(position: preferred, isSwitch: true, completion: completion)
  }

  func stop() {
    setSampleBufferHandler(nil)
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func configureAndStart(
    position: AVCaptureDevice.Position,
    isSwitch: Bool,
    completion: @escaping @Sendable (HandCameraOutcome) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      do {
        try self.configureSessionIfNeeded(position: position, isSwitch: isSwitch)
        if !self.session.isRunning {
          self.session.startRunning()
        }
        MediaPipeCameraSupport.configureVideoConnection(
          self.videoOutput.connection(with: .video),
          position: self.activePosition
        )
        completion(
          HandCameraOutcome(
            state: .running,
            position: self.activePosition,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.activePosition)
          )
        )
      } catch let error as CameraConfigurationError {
        completion(
          HandCameraOutcome(
            state: error.availabilityState,
            position: self.activePosition,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.activePosition)
          )
        )
      } catch {
        completion(
          HandCameraOutcome(
            state: .failed(error.localizedDescription),
            position: self.activePosition,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.activePosition)
          )
        )
      }
    }
  }

  private enum CameraConfigurationError: Error {
    case unavailable
    case failed(String)

    var availabilityState: CameraAvailabilityState {
      switch self {
      case .unavailable: return .unavailable
      case .failed(let message): return .failed(message)
      }
    }
  }

  private func configureSessionIfNeeded(
    position: AVCaptureDevice.Position,
    isSwitch: Bool
  ) throws {
    if isConfigured && !isSwitch && !session.inputs.isEmpty {
      #if os(macOS)
      return
      #else
      if activePosition == position {
        return
      }
      #endif
    }

    let chosenCamera: AVCaptureDevice?
    if isSwitch {
      chosenCamera = MediaPipeCameraSupport.nextCameraDevice(
        after: currentDeviceUniqueID,
        preferredPosition: position
      )
    } else {
      chosenCamera = MediaPipeCameraSupport.cameraDevice(for: position)
    }

    guard let camera = chosenCamera else {
      throw CameraConfigurationError.unavailable
    }

    if isConfigured && !session.inputs.isEmpty && currentDeviceUniqueID == camera.uniqueID {
      return
    }

    let input: AVCaptureDeviceInput
    do {
      input = try AVCaptureDeviceInput(device: camera)
    } catch {
      throw CameraConfigurationError.failed("Unable to access camera input: \(error.localizedDescription)")
    }

    session.beginConfiguration()
    defer { session.commitConfiguration() }

    if session.canSetSessionPreset(.hd1280x720) {
      session.sessionPreset = .hd1280x720
    } else if session.canSetSessionPreset(.high) {
      session.sessionPreset = .high
    }

    for existingInput in session.inputs {
      session.removeInput(existingInput)
    }

    guard session.canAddInput(input) else {
      throw CameraConfigurationError.failed("Could not add video camera input to capture session.")
    }
    session.addInput(input)

    if !session.outputs.contains(videoOutput) {
      videoOutput.alwaysDiscardsLateVideoFrames = true
      videoOutput.videoSettings = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
      ]
      videoOutput.setSampleBufferDelegate(self, queue: sampleBufferQueue)
      guard session.canAddOutput(videoOutput) else {
        throw CameraConfigurationError.failed("Could not attach video frame output to capture session.")
      }
      session.addOutput(videoOutput)
    }

    MediaPipeCameraSupport.configureVideoConnection(
      videoOutput.connection(with: .video),
      position: camera.position
    )

    activePosition = camera.position
    currentDeviceUniqueID = camera.uniqueID
    isConfigured = true
  }
}

extension LiveCameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let handler: (@Sendable (CMSampleBuffer) -> Void)? = callbackLock.withLock { state in
      guard !state.isProcessingFrame, let callback = state.onSampleBuffer else {
        return nil
      }
      state.isProcessingFrame = true
      return callback
    }
    handler?(sampleBuffer)
  }
}

// MARK: - HandLandmarkerViewModel

/// Observable MainActor ViewModel driving the MediaPipe Hand Landmarker sample.
@Observable
@MainActor
public final class HandLandmarkerViewModel {
  // MARK: Configuration State

  public private(set) var selectedModel: HandLandmarkerModelOption
  public private(set) var selectedDelegate: HandLandmarkerDelegateOption
  public private(set) var runningMode: HandLandmarkerRunningMode
  public private(set) var numHands: Int
  public private(set) var minHandDetectionConfidence: Float
  public private(set) var minHandPresenceConfidence: Float
  public private(set) var minTrackingConfidence: Float

  // MARK: Workspace & Media State

  public private(set) var inputSource: HandLandmarkerInputSource = .gallery
  public private(set) var selectedSamplePhoto: BundledHandPhoto = .twoHands
  public private(set) var isUsingCustomPhoto: Bool = false
  public private(set) var activeVideoURL: URL?
  public private(set) var activeMediaLabel: String = BundledHandPhoto.twoHands.label
  public private(set) var displayImage: CGImage?
  public private(set) var cameraPosition: CameraPositionOption = .front
  public private(set) var isVideoMirrored: Bool = MediaPipeCameraSupport.shouldMirrorVideo(
    for: .front
  )
  public private(set) var cameraState: CameraAvailabilityState = .idle

  public var canSwitchCamera: Bool {
    MediaPipeCameraSupport.canSwitchCamera
  }

  // MARK: Runtime & Result State

  public private(set) var isModelLoading: Bool = false
  public private(set) var isDetecting: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var frameResult: HandLandmarkerFrameResult?
  public private(set) var videoResult: HandLandmarkerVideoResult?
  public private(set) var currentVideoFrameResult: HandLandmarkerFrameResult?
  public private(set) var videoAnalysisProgress: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // MARK: Internals

  let cameraController = LiveCameraController()

  private let helper: HandLandmarkerHelper
  private let resourceBundle: Bundle
  private let autoDetectOnInitialLoad: Bool
  private var hasCompletedInitialDetection: Bool = false
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [BundledHandPhoto: CGImage] = [:]

  // MARK: Computed Properties

  public var configuration: HandLandmarkerConfiguration {
    HandLandmarkerConfiguration(
      model: selectedModel,
      delegate: selectedDelegate,
      runningMode: runningMode,
      numHands: numHands,
      minHandDetectionConfidence: minHandDetectionConfidence,
      minHandPresenceConfidence: minHandPresenceConfidence,
      minTrackingConfidence: minTrackingConfidence
    )
  }

  public var isBusy: Bool {
    isModelLoading || isDetecting
  }

  public var isVideoSelected: Bool {
    activeVideoURL != nil
  }

  /// Active hand landmark frame displayed in the UI (photo, current video timestamp, or live frame).
  public var activeFrameResult: HandLandmarkerFrameResult? {
    if inputSource == .gallery && isVideoSelected {
      return currentVideoFrameResult ?? videoResult?.frames.first
    }
    return frameResult
  }

  public var isDefaultSettings: Bool {
    numHands == HandLandmarkerConfiguration.defaultNumHands
      && abs(minHandDetectionConfidence - HandLandmarkerConfiguration.defaultMinHandDetectionConfidence) < 0.001
      && abs(minHandPresenceConfidence - HandLandmarkerConfiguration.defaultMinHandPresenceConfidence) < 0.001
      && abs(minTrackingConfidence - HandLandmarkerConfiguration.defaultMinTrackingConfidence) < 0.001
      && selectedDelegate == .cpu
  }

  public var headerSubtitle: String {
    let handLabel = numHands == 1 ? "Max 1 hand" : "Max \(numHands) hands"
    return "\(handLabel) · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading model…")
    }
    if let progress = videoAnalysisProgress, isDetecting {
      return .loading("Analyzing video \(Int((progress * 100).rounded()))%…")
    }
    if isDetecting {
      return .loading("Detecting hands…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if inputSource == .camera {
      switch cameraState {
      case .running:
        return .ready("Live Camera · On-Device")
      case .starting:
        return .loading("Starting camera…")
      case .unavailable:
        return .ready("Gallery Ready · No Camera")
      case .permissionDenied:
        return .failed("Camera permission denied")
      case .failed:
        return .failed("Camera error")
      case .idle:
        break
      }
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  // MARK: Init

  public init(
    model: HandLandmarkerModelOption = .full,
    delegate: HandLandmarkerDelegateOption = .cpu,
    runningMode: HandLandmarkerRunningMode = .image,
    numHands: Int = HandLandmarkerConfiguration.defaultNumHands,
    minHandDetectionConfidence: Float = HandLandmarkerConfiguration.defaultMinHandDetectionConfidence,
    minHandPresenceConfidence: Float = HandLandmarkerConfiguration.defaultMinHandPresenceConfidence,
    minTrackingConfidence: Float = HandLandmarkerConfiguration.defaultMinTrackingConfidence,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoDetectOnInitialLoad: Bool = false
  ) {
    let initialConfig = HandLandmarkerConfiguration(
      model: model,
      delegate: delegate,
      runningMode: runningMode,
      numHands: numHands,
      minHandDetectionConfidence: minHandDetectionConfidence,
      minHandPresenceConfidence: minHandPresenceConfidence,
      minTrackingConfidence: minTrackingConfidence
    )
    self.selectedModel = initialConfig.model
    self.selectedDelegate = initialConfig.delegate
    self.runningMode = initialConfig.runningMode
    self.numHands = initialConfig.numHands
    self.minHandDetectionConfidence = initialConfig.minHandDetectionConfidence
    self.minHandPresenceConfidence = initialConfig.minHandPresenceConfidence
    self.minTrackingConfidence = initialConfig.minTrackingConfidence
    self.helper = HandLandmarkerHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoDetectOnInitialLoad = autoDetectOnInitialLoad

    self.displayImage = Self.loadNormalizedBundledImage(photo: .twoHands, bundle: resourceBundle)

    if autoLoad {
      scheduleReload(triggerDetectionAfterLoad: autoDetectOnInitialLoad)
    }
  }

  // MARK: - Synchronous UI Actions

  public func thumbnail(for photo: BundledHandPhoto) -> CGImage? {
    if let cached = thumbnailCache[photo] {
      return cached
    }
    guard let url = photo.url(in: resourceBundle),
      let image = SampleImageIO.downsample(at: url, maxPixelSize: 220)
    else {
      return nil
    }
    thumbnailCache[photo] = image
    return image
  }

  /// Selects a bundled sample photo and immediately runs hand landmarking.
  public func selectSamplePhoto(_ photo: BundledHandPhoto) {
    selectedSamplePhoto = photo
    isUsingCustomPhoto = false
    activeVideoURL = nil
    videoResult = nil
    currentVideoFrameResult = nil
    videoAnalysisProgress = nil
    activeMediaLabel = photo.label
    errorMessage = nil
    displayImage = Self.loadNormalizedBundledImage(photo: photo, bundle: resourceBundle)

    if inputSource != .gallery {
      stopCameraSession()
      inputSource = .gallery
    }

    scheduleGalleryPhotoInference()
  }

  /// Loads raw picked photo data from `PhotosPicker` and immediately runs hand landmarking.
  @discardableResult
  public func selectCustomImageData(_ data: Data, label: String = "Photo Library") -> Bool {
    guard let decoded = SampleImageIO.decodeUprightCGImage(from: data),
      let normalized = try? HandLandmarkerHelper.normalizedRGBAImage(from: decoded)
    else {
      errorMessage = "The selected photo could not be decoded."
      return false
    }

    isUsingCustomPhoto = true
    activeVideoURL = nil
    videoResult = nil
    currentVideoFrameResult = nil
    videoAnalysisProgress = nil
    activeMediaLabel = label
    displayImage = normalized
    errorMessage = nil

    if inputSource != .gallery {
      stopCameraSession()
      inputSource = .gallery
    }

    scheduleGalleryPhotoInference()
    return true
  }

  /// Loads a picked video URL from `PhotosPicker` and immediately analyzes it in `.video` mode.
  public func selectCustomVideo(url: URL, label: String = "Selected Video") {
    isUsingCustomPhoto = true
    activeVideoURL = url
    activeMediaLabel = label
    frameResult = nil
    videoResult = nil
    currentVideoFrameResult = nil
    videoAnalysisProgress = 0
    errorMessage = nil

    if inputSource != .gallery {
      stopCameraSession()
      inputSource = .gallery
    }

    scheduleGalleryVideoInference(url: url)
  }

  /// Synchronizes the overlay landmarks to the current video playback timestamp.
  public func updateVideoPlaybackTime(_ seconds: Double) {
    guard let videoResult else { return }
    currentVideoFrameResult = videoResult.frame(atSeconds: seconds)
  }

  /// Switches between Gallery (photo/video) and Live Camera modes.
  public func selectInputSource(_ source: HandLandmarkerInputSource) {
    guard inputSource != source else { return }
    inputSource = source
    errorMessage = nil

    switch source {
    case .gallery:
      stopCameraSession()
      if let videoURL = activeVideoURL {
        scheduleGalleryVideoInference(url: videoURL)
      } else {
        scheduleGalleryPhotoInference()
      }
    case .camera:
      activeTask?.cancel()
      frameResult = nil
      startCameraMode()
    }
  }

  /// Switches between front and back camera lenses (or connected cameras on macOS).
  public func toggleCameraPosition() {
    guard inputSource == .camera, canSwitchCamera else { return }
    let nextPosition = cameraPosition.toggled
    cameraPosition = nextPosition
    frameResult = nil
    cameraState = .starting
    cameraController.switchCamera(to: nextPosition) { [weak self] outcome in
      Task { @MainActor [weak self] in
        guard let self, self.inputSource == .camera else { return }
        self.cameraPosition = (outcome.position == .back) ? .back : .front
        self.isVideoMirrored = outcome.isMirrored
        self.cameraState = outcome.state
      }
    }
  }

  /// Stops the camera session cleanly when the view disappears.
  public func handleViewDisappear() {
    if inputSource == .camera {
      stopCameraSession()
    }
  }

  /// Resumes the camera session if returning while in Camera mode.
  public func handleViewAppear() {
    if inputSource == .camera && cameraState != .running && cameraState != .starting {
      startCameraMode()
    }
  }

  // MARK: - Settings Actions (Immediate Reload & Re-Detect)

  public func setNumHands(_ value: Int) {
    let clamped = min(
      max(value, HandLandmarkerConfiguration.numHandsRange.lowerBound),
      HandLandmarkerConfiguration.numHandsRange.upperBound
    )
    guard numHands != clamped else { return }
    numHands = clamped
    reloadForCurrentWorkspace()
  }

  public func setMinHandDetectionConfidence(_ value: Float) {
    let clamped = Self.clampConfidence(value)
    guard abs(minHandDetectionConfidence - clamped) > 0.0001 else { return }
    minHandDetectionConfidence = clamped
    reloadForCurrentWorkspace()
  }

  public func setMinHandPresenceConfidence(_ value: Float) {
    let clamped = Self.clampConfidence(value)
    guard abs(minHandPresenceConfidence - clamped) > 0.0001 else { return }
    minHandPresenceConfidence = clamped
    reloadForCurrentWorkspace()
  }

  public func setMinTrackingConfidence(_ value: Float) {
    let clamped = Self.clampConfidence(value)
    guard abs(minTrackingConfidence - clamped) > 0.0001 else { return }
    minTrackingConfidence = clamped
    reloadForCurrentWorkspace()
  }

  public func selectDelegate(_ delegate: HandLandmarkerDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    reloadForCurrentWorkspace()
  }

  public func resetSettingsToDefaults() {
    numHands = HandLandmarkerConfiguration.defaultNumHands
    minHandDetectionConfidence = HandLandmarkerConfiguration.defaultMinHandDetectionConfidence
    minHandPresenceConfidence = HandLandmarkerConfiguration.defaultMinHandPresenceConfidence
    minTrackingConfidence = HandLandmarkerConfiguration.defaultMinTrackingConfidence
    selectedDelegate = .cpu
    reloadForCurrentWorkspace()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      reloadForCurrentWorkspace()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func retryInitialization() {
    reloadForCurrentWorkspace()
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads `HandLandmarker` with the current configuration and awaits completion.
  @discardableResult
  public func loadLandmarker() async -> Bool {
    generation &+= 1
    let currentGen = generation
    let config = configuration

    isModelLoading = true
    isDetecting = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    let cameraControllerRef = cameraController
    cameraControllerRef.markFrameComplete()

    let liveHandler: HandLandmarkerLiveStreamHandler?
    if config.runningMode == .liveStream {
      liveHandler = { [weak self] outcome in
        defer { cameraControllerRef.markFrameComplete() }
        Task { @MainActor [weak self] in
          guard let self, self.inputSource == .camera else { return }
          switch outcome {
          case .success(let frame):
            self.frameResult = frame
            self.errorMessage = nil
          case .failure(let error):
            self.errorMessage = error.localizedDescription
          }
        }
      }
    } else {
      liveHandler = nil
    }

    do {
      let loadMs = try await helper.load(
        configuration: config,
        liveStreamHandler: liveHandler
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      return true
    } catch let error as HandLandmarkerError {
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
      isGpuError = config.delegate == .gpu
      return false
    }
  }

  /// Updates configuration fields in a single batch and reloads the hand landmarker once.
  @discardableResult
  public func configure(
    model: HandLandmarkerModelOption? = nil,
    delegate: HandLandmarkerDelegateOption? = nil,
    runningMode: HandLandmarkerRunningMode? = nil,
    numHands: Int? = nil,
    minHandDetectionConfidence: Float? = nil,
    minHandPresenceConfidence: Float? = nil,
    minTrackingConfidence: Float? = nil
  ) async -> Bool {
    activeTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let runningMode { self.runningMode = runningMode }
    if let numHands {
      self.numHands = min(
        max(numHands, HandLandmarkerConfiguration.numHandsRange.lowerBound),
        HandLandmarkerConfiguration.numHandsRange.upperBound
      )
    }
    if let minHandDetectionConfidence {
      self.minHandDetectionConfidence = Self.clampConfidence(minHandDetectionConfidence)
    }
    if let minHandPresenceConfidence {
      self.minHandPresenceConfidence = Self.clampConfidence(minHandPresenceConfidence)
    }
    if let minTrackingConfidence {
      self.minTrackingConfidence = Self.clampConfidence(minTrackingConfidence)
    }
    frameResult = nil
    videoResult = nil
    currentVideoFrameResult = nil
    return await loadLandmarker()
  }

  /// Runs hand landmarking on the currently selected Gallery photo and awaits completion.
  @discardableResult
  public func detectCurrentPhoto() async -> HandLandmarkerFrameResult? {
    guard let image = displayImage else { return nil }
    return await detect(image: image)
  }

  /// Runs hand landmarking on a single `CGImage` (reloading `.image` mode if needed).
  @discardableResult
  public func detect(image: CGImage) async -> HandLandmarkerFrameResult? {
    displayImage = image
    activeVideoURL = nil
    if runningMode != .image || !isReady {
      runningMode = .image
      let loaded = await loadLandmarker()
      guard loaded else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      let result = try await helper.detect(image: image)
      guard generation == currentGen else { return nil }
      isDetecting = false
      frameResult = result
      return result
    } catch let error as HandLandmarkerError {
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

  /// Runs hand landmarking on an image file URL (reloading `.image` mode if needed).
  @discardableResult
  public func detect(imageURL: URL) async -> HandLandmarkerFrameResult? {
    guard let decoded = SampleImageIO.decodeUprightCGImage(at: imageURL),
      let normalized = try? HandLandmarkerHelper.normalizedRGBAImage(from: decoded)
    else {
      errorMessage = "Unable to decode image at \(imageURL.lastPathComponent)."
      return nil
    }
    displayImage = normalized
    return await detect(image: normalized)
  }

  /// Runs `.video` mode detection on a single frame at `timestampMs` (for tests & harnesses).
  @discardableResult
  public func detectVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) async -> HandLandmarkerFrameResult? {
    displayImage = image
    activeVideoURL = nil
    if runningMode != .video || !isReady {
      runningMode = .video
      let loaded = await loadLandmarker()
      guard loaded else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      let result = try await helper.detectVideoFrame(image: image, timestampMs: timestampMs)
      guard generation == currentGen else { return nil }
      isDetecting = false
      frameResult = result
      return result
    } catch let error as HandLandmarkerError {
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

  /// Runs `.video` mode detection across sampled frames of an on-disk video asset.
  @discardableResult
  public func detectVideo(at url: URL, intervalMs: Double = 150.0) async -> HandLandmarkerVideoResult? {
    runningMode = .video
    let loaded = await loadLandmarker()
    guard loaded else { return nil }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    videoAnalysisProgress = 0
    errorMessage = nil
    isGpuError = false

    do {
      let result = try await helper.detectVideo(assetURL: url, intervalMs: intervalMs) {
        [weak self] completed,
        total in
        let fraction = total > 0 ? Double(completed) / Double(total) : 1.0
        Task { @MainActor [weak self] in
          guard let self, self.generation == currentGen else { return }
          self.videoAnalysisProgress = fraction
        }
      }
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoAnalysisProgress = nil
      videoResult = result
      currentVideoFrameResult = result.frames.first
      return result
    } catch is CancellationError {
      return nil
    } catch let error as HandLandmarkerError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoAnalysisProgress = nil
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoAnalysisProgress = nil
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  // MARK: - Private Scheduling Helpers

  private func reloadForCurrentWorkspace() {
    switch inputSource {
    case .gallery:
      if let videoURL = activeVideoURL {
        scheduleGalleryVideoInference(url: videoURL)
      } else {
        runningMode = .image
        scheduleReload(triggerDetectionAfterLoad: true)
      }
    case .camera:
      if LiveCameraController.hasAnyCameraDevice {
        runningMode = .liveStream
        scheduleReload(triggerDetectionAfterLoad: false)
      } else {
        runningMode = .image
        scheduleReload(triggerDetectionAfterLoad: false)
      }
    }
  }

  private func scheduleReload(triggerDetectionAfterLoad: Bool) {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadLandmarker()
      guard loaded, !Task.isCancelled else { return }
      let shouldAutoRun =
        triggerDetectionAfterLoad
        || (self.autoDetectOnInitialLoad && !self.hasCompletedInitialDetection)
      if shouldAutoRun && self.inputSource == .gallery && !self.isVideoSelected {
        self.hasCompletedInitialDetection = true
        _ = await self.detectCurrentPhoto()
      }
    }
  }

  private func scheduleGalleryPhotoInference() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      if self.runningMode != .image || !self.isReady {
        self.runningMode = .image
        let loaded = await self.loadLandmarker()
        guard loaded, !Task.isCancelled else { return }
      }
      _ = await self.detectCurrentPhoto()
    }
  }

  private func scheduleGalleryVideoInference(url: URL) {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      _ = await self.detectVideo(at: url)
    }
  }

  private func startCameraMode() {
    guard LiveCameraController.hasAnyCameraDevice else {
      cameraState = .unavailable
      return
    }

    if cameraState != .running {
      cameraState = .starting
    }
    let helperRef = helper
    let cameraControllerRef = cameraController
    cameraControllerRef.setSampleBufferHandler { sampleBuffer in
      do {
        try helperRef.detectLiveStreamSampleBuffer(sampleBuffer, orientation: .up)
      } catch {
        cameraControllerRef.markFrameComplete()
      }
    }

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      self.runningMode = .liveStream
      let loaded = await self.loadLandmarker()
      guard loaded, !Task.isCancelled, self.inputSource == .camera else { return }

      cameraControllerRef.start(position: self.cameraPosition) { [weak self] outcome in
        Task { @MainActor [weak self] in
          guard let self, self.inputSource == .camera else { return }
          self.cameraPosition = (outcome.position == .back) ? .back : .front
          self.isVideoMirrored = outcome.isMirrored
          self.cameraState = outcome.state
        }
      }
    }
  }

  private func stopCameraSession() {
    cameraController.setSampleBufferHandler(nil)
    cameraController.stop()
    if cameraState == .running || cameraState == .starting {
      cameraState = .idle
    }
  }

  private static func clampConfidence(_ value: Float) -> Float {
    min(
      max(value, HandLandmarkerConfiguration.confidenceRange.lowerBound),
      HandLandmarkerConfiguration.confidenceRange.upperBound
    )
  }

  private static func loadNormalizedBundledImage(
    photo: BundledHandPhoto,
    bundle: Bundle
  ) -> CGImage? {
    guard let url = photo.url(in: bundle),
      let decoded = SampleImageIO.decodeUprightCGImage(at: url)
    else {
      return nil
    }
    return (try? HandLandmarkerHelper.normalizedRGBAImage(from: decoded)) ?? decoded
  }
}
