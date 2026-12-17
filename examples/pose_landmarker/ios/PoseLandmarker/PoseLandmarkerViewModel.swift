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
import QuartzCore

// MARK: - Bundled Samples & Workspace State

/// Bundled full-body sample photos located under `PoseLandmarker/images/`.
public struct BundledPoseSample: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let subtitle: String
  public let resourceName: String
  public let fileExtension: String
  public let subdirectory: String

  public init(
    id: String,
    label: String,
    subtitle: String,
    resourceName: String? = nil,
    fileExtension: String = "jpg",
    subdirectory: String = "images"
  ) {
    self.id = id
    self.label = label
    self.subtitle = subtitle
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

  public static let warriorPose = BundledPoseSample(
    id: "warrior_pose",
    label: "Warrior Pose",
    subtitle: "Full-body lunge"
  )

  public static let seatedStretch = BundledPoseSample(
    id: "seated_stretch",
    label: "Seated Stretch",
    subtitle: "Seated full-body"
  )

  public static let walkingPair = BundledPoseSample(
    id: "walking_pair",
    label: "Two Walkers",
    subtitle: "Multi-pose scene"
  )

  public static let all: [BundledPoseSample] = [
    warriorPose,
    seatedStretch,
    walkingPair,
  ]
}

/// Top-level workspace mode for the Pose Landmarker app.
public enum PoseWorkspaceMode: String, CaseIterable, Identifiable, Sendable {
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
    case .camera: return "camera.fill"
    }
  }
}

/// Availability and runtime state of the live camera feed.
public enum PoseCameraState: Equatable, Sendable {
  case idle
  case simulatorUnavailable
  case permissionDenied
  case starting
  case running
  case failed(String)
}

/// Camera lens position for live pose tracking.
public enum PoseCameraPosition: String, Equatable, Sendable {
  case back
  case front

  public var toggled: PoseCameraPosition {
    self == .back ? .front : .back
  }

  fileprivate var avPosition: AVCaptureDevice.Position {
    self == .back ? .back : .front
  }
}

/// Body-region visibility telemetry displayed below the pose canvas.
public struct PoseRegionVisibility: Identifiable, Equatable, Sendable {
  public let id: String
  public let label: String
  public let visibility: Float

  public init(id: String, label: String, visibility: Float) {
    self.id = id
    self.label = label
    self.visibility = visibility
  }
}

// MARK: - Live Camera Session Controller

private final class PoseCameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  struct CameraOutcome: Sendable {
    let state: PoseCameraState
    let position: PoseCameraPosition
    let isMirrored: Bool
  }

  private struct CallbackState {
    var lastTimestampMs: Int = 0
    var isReceivingFrames: Bool = false
    var isProcessingFrame: Bool = false
  }

  let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(
    label: "com.google.mediapipe.poselandmarker.camera.session"
  )
  private let outputQueue = DispatchQueue(
    label: "com.google.mediapipe.poselandmarker.camera.output",
    qos: .userInteractive
  )
  private let videoOutput = AVCaptureVideoDataOutput()
  private let helper: PoseLandmarkerHelper
  private let callbackLock = OSAllocatedUnfairLock(initialState: CallbackState())
  private var isConfigured = false
  private var currentDeviceUniqueID: String?
  private var activePosition: PoseCameraPosition = .back
  private var resolvedPosition: AVCaptureDevice.Position = .back

  init(helper: PoseLandmarkerHelper) {
    self.helper = helper
    super.init()
  }

  static var isCameraHardwareAvailable: Bool {
    MediaPipeCameraSupport.isCameraHardwareAvailable
  }

  static var canFlipCamera: Bool {
    MediaPipeCameraSupport.canSwitchCamera
  }

  func markFrameComplete() {
    callbackLock.withLock { state in
      state.isProcessingFrame = false
    }
  }

  func start(
    position: PoseCameraPosition,
    completion: @escaping @Sendable (CameraOutcome) -> Void
  ) {
    guard Self.isCameraHardwareAvailable else {
      completion(
        CameraOutcome(
          state: .simulatorUnavailable,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
        )
      )
      return
    }

    let authStatus = AVCaptureDevice.authorizationStatus(for: .video)
    switch authStatus {
    case .authorized:
      startAuthorizedSession(position: position, completion: completion)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        guard let self else { return }
        if granted {
          self.startAuthorizedSession(position: position, completion: completion)
        } else {
          completion(
            CameraOutcome(
              state: .permissionDenied,
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
            )
          )
        }
      }
    case .denied, .restricted:
      completion(
        CameraOutcome(
          state: .permissionDenied,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
        )
      )
    @unknown default:
      completion(
        CameraOutcome(
          state: .permissionDenied,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
        )
      )
    }
  }

  func switchPosition(
    to position: PoseCameraPosition,
    completion: @escaping @Sendable (CameraOutcome) -> Void
  ) {
    guard Self.isCameraHardwareAvailable else {
      completion(
        CameraOutcome(
          state: .simulatorUnavailable,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
        )
      )
      return
    }
    sessionQueue.async { [weak self] in
      guard let self else { return }
      self.activePosition = position
      if self.configureSessionInput(position: position, isSwitch: true) {
        if !self.session.isRunning {
          self.session.startRunning()
        }
        MediaPipeCameraSupport.configureVideoConnection(
          self.videoOutput.connection(with: .video),
          position: self.resolvedPosition
        )
        self.callbackLock.withLock { state in
          state.isReceivingFrames = true
          state.isProcessingFrame = false
        }
        let resolvedOption: PoseCameraPosition = self.resolvedPosition == .front ? .front : .back
        completion(
          CameraOutcome(
            state: .running,
            position: resolvedOption,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.resolvedPosition)
          )
        )
      } else {
        completion(
          CameraOutcome(
            state: .failed("Unable to switch to the \(position.rawValue) camera."),
            position: position,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.resolvedPosition)
          )
        )
      }
    }
  }

  func stop() {
    callbackLock.withLock { state in
      state.isReceivingFrames = false
      state.isProcessingFrame = false
    }
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func startAuthorizedSession(
    position: PoseCameraPosition,
    completion: @escaping @Sendable (CameraOutcome) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      self.activePosition = position

      if !self.isConfigured {
        self.session.beginConfiguration()
        self.session.sessionPreset = .hd1280x720

        guard self.attachInputLocked(position: position, isSwitch: false) else {
          self.session.commitConfiguration()
          completion(
            CameraOutcome(
              state: .failed("Could not access the device camera."),
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
            )
          )
          return
        }

        self.videoOutput.alwaysDiscardsLateVideoFrames = true
        self.videoOutput.videoSettings = [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        self.videoOutput.setSampleBufferDelegate(self, queue: self.outputQueue)

        guard self.session.canAddOutput(self.videoOutput) else {
          self.session.commitConfiguration()
          completion(
            CameraOutcome(
              state: .failed("Could not configure camera video output."),
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.resolvedPosition)
            )
          )
          return
        }
        self.session.addOutput(self.videoOutput)
        MediaPipeCameraSupport.configureVideoConnection(
          self.videoOutput.connection(with: .video),
          position: self.resolvedPosition
        )
        self.session.commitConfiguration()
        self.isConfigured = true
      } else {
        _ = self.configureSessionInput(position: position, isSwitch: false)
      }

      self.callbackLock.withLock { state in
        state.isReceivingFrames = true
        state.isProcessingFrame = false
      }
      if !self.session.isRunning {
        self.session.startRunning()
      }
      MediaPipeCameraSupport.configureVideoConnection(
        self.videoOutput.connection(with: .video),
        position: self.resolvedPosition
      )
      let resolvedOption: PoseCameraPosition = self.resolvedPosition == .front ? .front : .back
      completion(
        CameraOutcome(
          state: .running,
          position: resolvedOption,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: self.resolvedPosition)
        )
      )
    }
  }

  private func configureSessionInput(position: PoseCameraPosition, isSwitch: Bool) -> Bool {
    if isConfigured && !isSwitch && !session.inputs.isEmpty {
      #if os(macOS)
      return true
      #else
      if resolvedPosition == position.avPosition {
        return true
      }
      #endif
    }

    let device: AVCaptureDevice?
    if isSwitch {
      device = MediaPipeCameraSupport.nextCameraDevice(
        after: currentDeviceUniqueID,
        preferredPosition: position.avPosition
      )
    } else {
      device = MediaPipeCameraSupport.cameraDevice(for: position.avPosition)
    }
    guard let device else { return false }

    if isConfigured && !session.inputs.isEmpty && currentDeviceUniqueID == device.uniqueID {
      return true
    }

    guard let input = try? AVCaptureDeviceInput(device: device) else {
      return false
    }

    session.beginConfiguration()
    for existingInput in session.inputs {
      session.removeInput(existingInput)
    }
    guard session.canAddInput(input) else {
      session.commitConfiguration()
      return false
    }
    session.addInput(input)
    currentDeviceUniqueID = device.uniqueID
    resolvedPosition = device.position
    MediaPipeCameraSupport.configureVideoConnection(
      videoOutput.connection(with: .video),
      position: resolvedPosition
    )
    session.commitConfiguration()
    return true
  }

  private func attachInputLocked(position: PoseCameraPosition, isSwitch: Bool) -> Bool {
    let device: AVCaptureDevice?
    if isSwitch {
      device = MediaPipeCameraSupport.nextCameraDevice(
        after: currentDeviceUniqueID,
        preferredPosition: position.avPosition
      )
    } else {
      device = MediaPipeCameraSupport.cameraDevice(for: position.avPosition)
    }
    guard let device, let input = try? AVCaptureDeviceInput(device: device) else {
      return false
    }
    guard session.canAddInput(input) else {
      return false
    }
    session.addInput(input)
    currentDeviceUniqueID = device.uniqueID
    resolvedPosition = device.position
    return true
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let nowMs = Int((CACurrentMediaTime() * 1000.0).rounded())
    let timestampMs: Int? = callbackLock.withLock { state in
      guard state.isReceivingFrames, !state.isProcessingFrame else { return nil }
      state.isProcessingFrame = true
      let nextTimestamp = max(state.lastTimestampMs + 1, nowMs)
      state.lastTimestampMs = nextTimestamp
      return nextTimestamp
    }
    guard let timestampMs else { return }

    do {
      try helper.submitLiveStreamFrame(
        sampleBuffer: sampleBuffer,
        orientation: .up,
        timestampMs: timestampMs
      )
    } catch {
      markFrameComplete()
    }
  }
}

// MARK: - ViewModel

/// Observable MainActor ViewModel driving the MediaPipe Pose Landmarker sample.
@Observable
@MainActor
public final class PoseLandmarkerViewModel {
  // MARK: Workspace & Configuration State

  public private(set) var workspaceMode: PoseWorkspaceMode = .gallery
  public private(set) var selectedModel: PoseLandmarkerModelOption
  public private(set) var selectedDelegate: PoseLandmarkerDelegateOption
  public private(set) var runningMode: PoseLandmarkerRunningMode = .image
  public private(set) var numPoses: Int
  public private(set) var minPoseDetectionConfidence: Float
  public private(set) var minPosePresenceConfidence: Float
  public private(set) var minTrackingConfidence: Float
  public private(set) var outputSegmentationMasks: Bool

  // MARK: Gallery Media & Detection State

  public private(set) var selectedSample: BundledPoseSample? = .warriorPose
  public private(set) var galleryImage: CGImage?
  public private(set) var galleryMediaLabel: String = BundledPoseSample.warriorPose.label
  public private(set) var galleryMediaSubtitle: String = BundledPoseSample.warriorPose.subtitle
  public private(set) var isUsingCustomMedia: Bool = false

  public private(set) var activeVideoURL: URL?
  public private(set) var videoResult: PoseLandmarkerVideoResult?
  public private(set) var activeVideoFrameIndex: Int = 0
  public private(set) var videoProgress: (completed: Int, total: Int)?

  public private(set) var detectionResult: PoseLandmarkerDetectionResult?
  public private(set) var liveResult: PoseLandmarkerDetectionResult?
  public private(set) var segmentationOverlayImages: [CGImage] = []

  // MARK: Camera State

  public private(set) var cameraState: PoseCameraState = .idle
  public private(set) var cameraPosition: PoseCameraPosition = .back
  public private(set) var isVideoMirrored: Bool = MediaPipeCameraSupport.shouldMirrorVideo(
    for: .back
  )

  // MARK: Runtime Status

  public private(set) var isModelLoading: Bool = false
  public private(set) var isDetecting: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // MARK: Private Dependencies

  private let helper: PoseLandmarkerHelper
  private let cameraController: PoseCameraController
  private let resourceBundle: Bundle
  private let autoDetectOnInitialLoad: Bool
  private let autoDetectOnChanges: Bool
  private var hasCompletedInitialDetection = false
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [String: CGImage] = [:]
  private var liveStreamTestContinuation:
    CheckedContinuation<Result<PoseLandmarkerDetectionResult, PoseLandmarkerError>, Never>?

  // MARK: Computed Properties

  public var captureSession: AVCaptureSession {
    cameraController.session
  }

  public var canFlipCamera: Bool {
    PoseCameraController.canFlipCamera
  }

  public var isVideoSelected: Bool {
    activeVideoURL != nil
  }

  public var isBusy: Bool {
    isModelLoading || isDetecting
  }

  /// Whether the interactive Settings UI should show a CPU/GPU picker for the active model.
  public var showsDelegatePickerInUI: Bool {
    selectedModel.supportsGpuInUI
  }

  /// Active detection result shown in the current workspace tab.
  public var activeResult: PoseLandmarkerDetectionResult? {
    switch workspaceMode {
    case .gallery:
      if let videoResult, !videoResult.frameResults.isEmpty {
        let clamped = min(max(activeVideoFrameIndex, 0), videoResult.frameResults.count - 1)
        return videoResult.frameResults[clamped]
      }
      return detectionResult
    case .camera:
      return liveResult
    }
  }

  public var activeLatencyMs: Double? {
    activeResult?.inferenceTimeMs
  }

  public var headerSubtitle: String {
    let poseLabel = numPoses == 1 ? "1 Pose" : "Up to \(numPoses) Poses"
    return "\(selectedModel.displayName) · \(poseLabel) · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.displayName)…")
    }
    if let progress = videoProgress {
      return .loading("Analyzing frame \(progress.completed)/\(progress.total)…")
    }
    if isDetecting {
      return .loading("Detecting pose landmarks…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if workspaceMode == .camera {
      switch cameraState {
      case .running:
        return .ready("Live · On-Device")
      case .starting:
        return .loading("Starting camera…")
      case .simulatorUnavailable:
        return .ready("Ready · Simulator")
      case .permissionDenied:
        return .failed("Camera permission denied")
      case .failed:
        return .failed("Camera unavailable")
      case .idle:
        break
      }
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  /// Four clean anatomical region visibility bars for the primary detected pose.
  public var primaryPoseRegionVisibilities: [PoseRegionVisibility] {
    guard let primary = activeResult?.poses.first, primary.landmarks.count == 33 else {
      return []
    }
    return [
      PoseRegionVisibility(
        id: "face",
        label: "Face",
        visibility: primary.averageVisibility(forIndices: Array(0...10))
      ),
      PoseRegionVisibility(
        id: "upper",
        label: "Arms",
        visibility: primary.averageVisibility(forIndices: [11, 12, 13, 14, 15, 16])
      ),
      PoseRegionVisibility(
        id: "core",
        label: "Core",
        visibility: primary.averageVisibility(forIndices: [11, 12, 23, 24])
      ),
      PoseRegionVisibility(
        id: "lower",
        label: "Legs",
        visibility: primary.averageVisibility(forIndices: [25, 26, 27, 28, 29, 30, 31, 32])
      ),
    ]
  }

  public var currentConfiguration: PoseLandmarkerConfiguration {
    PoseLandmarkerConfiguration(
      model: selectedModel,
      delegate: selectedDelegate,
      runningMode: runningMode,
      numPoses: numPoses,
      minPoseDetectionConfidence: minPoseDetectionConfidence,
      minPosePresenceConfidence: minPosePresenceConfidence,
      minTrackingConfidence: minTrackingConfidence,
      outputSegmentationMasks: outputSegmentationMasks
    )
  }

  // MARK: Initializer

  public init(
    model: PoseLandmarkerModelOption = .full,
    delegate: PoseLandmarkerDelegateOption = .cpu,
    numPoses: Int = 1,
    minPoseDetectionConfidence: Float = PoseLandmarkerConfiguration.defaultConfidence,
    minPosePresenceConfidence: Float = PoseLandmarkerConfiguration.defaultConfidence,
    minTrackingConfidence: Float = PoseLandmarkerConfiguration.defaultConfidence,
    outputSegmentationMasks: Bool = false,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoDetectOnInitialLoad: Bool = false,
    autoDetectOnChanges: Bool? = nil
  ) {
    let helper = PoseLandmarkerHelper(locator: locator)
    self.helper = helper
    self.cameraController = PoseCameraController(helper: helper)
    self.resourceBundle = resourceBundle
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.numPoses = min(max(numPoses, PoseLandmarkerConfiguration.minPoses), PoseLandmarkerConfiguration.maxPoses)
    self.minPoseDetectionConfidence = minPoseDetectionConfidence
    self.minPosePresenceConfidence = minPosePresenceConfidence
    self.minTrackingConfidence = minTrackingConfidence
    self.outputSegmentationMasks = outputSegmentationMasks
    self.autoDetectOnInitialLoad = autoDetectOnInitialLoad
    self.autoDetectOnChanges = autoDetectOnChanges ?? autoDetectOnInitialLoad

    self.galleryImage = loadBundledImage(.warriorPose)

    if autoLoad {
      scheduleReloadAndDetect()
    }
  }

  // MARK: - Interactive UI Actions

  public func setWorkspaceMode(_ mode: PoseWorkspaceMode) {
    guard workspaceMode != mode else { return }
    workspaceMode = mode
    errorMessage = nil

    switch mode {
    case .gallery:
      cameraController.stop()
      cameraState = .idle
      liveResult = nil
      let targetMode: PoseLandmarkerRunningMode = isVideoSelected ? .video : .image
      if runningMode != targetMode || !isReady {
        runningMode = targetMode
        scheduleReloadAndDetect()
      }

    case .camera:
      guard PoseCameraController.isCameraHardwareAvailable else {
        cameraState = .simulatorUnavailable
        return
      }
      cameraState = .starting
      runningMode = .liveStream
      activeTask?.cancel()
      activeTask = Task { [weak self] in
        guard let self else { return }
        let loaded = await self.loadLandmarker(runningMode: .liveStream)
        guard loaded, self.workspaceMode == .camera else { return }
        self.cameraController.start(position: self.cameraPosition) { [weak self] outcome in
          Task { @MainActor [weak self] in
            self?.cameraState = outcome.state
            self?.cameraPosition = outcome.position
            self?.isVideoMirrored = outcome.isMirrored
          }
        }
      }
    }
  }

  public func toggleCameraPosition() {
    guard workspaceMode == .camera, canFlipCamera else { return }
    cameraPosition = cameraPosition.toggled
    liveResult = nil
    cameraController.switchPosition(to: cameraPosition) { [weak self] outcome in
      Task { @MainActor [weak self] in
        self?.cameraState = outcome.state
        self?.cameraPosition = outcome.position
        self?.isVideoMirrored = outcome.isMirrored
      }
    }
  }

  public func stopCameraIfNeeded() {
    cameraController.stop()
    if workspaceMode == .camera && (cameraState == .running || cameraState == .starting) {
      cameraState = .idle
    }
  }

  public func resumeCameraIfNeeded() {
    guard workspaceMode == .camera else { return }
    guard PoseCameraController.isCameraHardwareAvailable else {
      cameraState = .simulatorUnavailable
      return
    }
    guard cameraState != .running else { return }
    cameraState = .starting
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadLandmarker(runningMode: .liveStream)
      guard loaded, self.workspaceMode == .camera else { return }
      self.cameraController.start(position: self.cameraPosition) { [weak self] outcome in
        Task { @MainActor [weak self] in
          self?.cameraState = outcome.state
          self?.cameraPosition = outcome.position
          self?.isVideoMirrored = outcome.isMirrored
        }
      }
    }
  }

  public func selectSample(_ sample: BundledPoseSample) {
    selectedSample = sample
    isUsingCustomMedia = false
    clearVideoState()
    galleryMediaLabel = sample.label
    galleryMediaSubtitle = sample.subtitle
    galleryImage = loadBundledImage(sample)
    errorMessage = nil
    segmentationOverlayImages = []

    if runningMode != .image {
      runningMode = .image
      scheduleReloadAndDetect()
    } else {
      scheduleAutoDetectCurrentGalleryMedia()
    }
  }

  @discardableResult
  public func loadPickedImageData(_ data: Data, label: String = "Photo Library") -> Bool {
    guard let rawImage = SampleImageIO.decodeUprightCGImage(from: data, maxDimension: 1440),
      let normalized = PoseLandmarkerHelper.normalizedRGBAImage(from: rawImage, maxDimension: 1440)
    else {
      errorMessage = "Could not decode the selected photo."
      return false
    }

    selectedSample = nil
    isUsingCustomMedia = true
    clearVideoState()
    galleryImage = normalized
    galleryMediaLabel = label
    galleryMediaSubtitle = "\(normalized.width)×\(normalized.height)"
    errorMessage = nil
    segmentationOverlayImages = []

    if runningMode != .image {
      runningMode = .image
      scheduleReloadAndDetect()
    } else {
      scheduleAutoDetectCurrentGalleryMedia()
    }
    return true
  }

  public func loadPickedVideoURL(_ url: URL, label: String = "Photo Library Video") {
    selectedSample = nil
    isUsingCustomMedia = true
    activeVideoURL = url
    videoResult = nil
    activeVideoFrameIndex = 0
    videoProgress = nil
    detectionResult = nil
    segmentationOverlayImages = []
    galleryMediaLabel = label
    galleryMediaSubtitle = "Video analysis"
    errorMessage = nil

    runningMode = .video
    scheduleReloadAndDetect()
  }

  public func updateVideoPlaybackTime(_ seconds: Double) {
    guard let videoResult, !videoResult.frameResults.isEmpty else { return }
    let timeMs = max(0.0, seconds * 1000.0)
    let index = Int((timeMs / max(1.0, videoResult.frameIntervalMs)).rounded())
    let clamped = min(max(index, 0), videoResult.frameResults.count - 1)
    if clamped != activeVideoFrameIndex {
      activeVideoFrameIndex = clamped
      refreshSegmentationOverlays(for: videoResult.frameResults[clamped])
    }
  }

  // MARK: - Settings Mutators (Auto-Reload & Re-Detect)

  public func selectModel(_ model: PoseLandmarkerModelOption) {
    guard selectedModel != model else { return }
    selectedModel = model
    if !model.supportsGpuInUI && selectedDelegate == .gpu {
      selectedDelegate = .cpu
    }
    scheduleReloadAndDetect()
  }

  public func selectDelegate(_ delegate: PoseLandmarkerDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    scheduleReloadAndDetect()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      scheduleReloadAndDetect()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func setNumPoses(_ value: Int) {
    let clamped = min(
      max(value, PoseLandmarkerConfiguration.minPoses),
      PoseLandmarkerConfiguration.maxPoses
    )
    guard numPoses != clamped else { return }
    numPoses = clamped
    scheduleReloadAndDetect()
  }

  public func setMinPoseDetectionConfidence(_ value: Float) {
    let clamped = Self.roundedConfidence(value)
    guard abs(minPoseDetectionConfidence - clamped) > 0.001 else { return }
    minPoseDetectionConfidence = clamped
    scheduleReloadAndDetect()
  }

  public func setMinPosePresenceConfidence(_ value: Float) {
    let clamped = Self.roundedConfidence(value)
    guard abs(minPosePresenceConfidence - clamped) > 0.001 else { return }
    minPosePresenceConfidence = clamped
    scheduleReloadAndDetect()
  }

  public func setMinTrackingConfidence(_ value: Float) {
    let clamped = Self.roundedConfidence(value)
    guard abs(minTrackingConfidence - clamped) > 0.001 else { return }
    minTrackingConfidence = clamped
    scheduleReloadAndDetect()
  }

  public func setOutputSegmentationMasks(_ enabled: Bool) {
    guard outputSegmentationMasks != enabled else { return }
    outputSegmentationMasks = enabled
    if !enabled {
      segmentationOverlayImages = []
    }
    scheduleReloadAndDetect()
  }

  public func retryInitialization() {
    scheduleReloadAndDetect()
  }

  // MARK: - Thumbnails

  public func thumbnail(for sample: BundledPoseSample) -> CGImage? {
    if let cached = thumbnailCache[sample.id] {
      return cached
    }
    guard let url = sample.url(in: resourceBundle) else { return nil }
    let image = SampleImageIO.downsample(at: url, maxPixelSize: 240)
      ?? SampleImageIO.decodeUprightCGImage(at: url)
    if let image {
      thumbnailCache[sample.id] = image
    }
    return image
  }

  public func loadBundledImage(_ sample: BundledPoseSample) -> CGImage? {
    guard let url = sample.url(in: resourceBundle),
      let image = SampleImageIO.decodeUprightCGImage(at: url)
    else {
      return nil
    }
    return PoseLandmarkerHelper.normalizedRGBAImage(from: image) ?? image
  }

  // MARK: - Awaitable API (for XCTests & Validation Harnesses)

  /// Loads or reloads `PoseLandmarker` for the current (or requested) running mode.
  @discardableResult
  public func loadLandmarker(runningMode overrideMode: PoseLandmarkerRunningMode? = nil) async -> Bool {
    if let overrideMode {
      self.runningMode = overrideMode
    }

    generation &+= 1
    let currentGen = generation
    let config = currentConfiguration

    isModelLoading = true
    isDetecting = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    let liveHandler:
      (@Sendable (Result<PoseLandmarkerDetectionResult, PoseLandmarkerError>) -> Void)?
    if config.runningMode == .liveStream {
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
        configuration: config,
        liveStreamHandler: liveHandler
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      if config.runningMode == .liveStream {
        cameraController.markFrameComplete()
      }
      return true
    } catch let error as PoseLandmarkerError {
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

  /// Updates any subset of configuration options in one batch and reloads the landmarker once.
  @discardableResult
  public func configure(
    model: PoseLandmarkerModelOption? = nil,
    delegate: PoseLandmarkerDelegateOption? = nil,
    runningMode: PoseLandmarkerRunningMode? = nil,
    numPoses: Int? = nil,
    minPoseDetectionConfidence: Float? = nil,
    minPosePresenceConfidence: Float? = nil,
    minTrackingConfidence: Float? = nil,
    outputSegmentationMasks: Bool? = nil
  ) async -> Bool {
    activeTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let runningMode { self.runningMode = runningMode }
    if let numPoses {
      self.numPoses = min(
        max(numPoses, PoseLandmarkerConfiguration.minPoses),
        PoseLandmarkerConfiguration.maxPoses
      )
    }
    if let minPoseDetectionConfidence {
      self.minPoseDetectionConfidence = minPoseDetectionConfidence
    }
    if let minPosePresenceConfidence {
      self.minPosePresenceConfidence = minPosePresenceConfidence
    }
    if let minTrackingConfidence {
      self.minTrackingConfidence = minTrackingConfidence
    }
    if let outputSegmentationMasks {
      self.outputSegmentationMasks = outputSegmentationMasks
    }
    detectionResult = nil
    liveResult = nil
    segmentationOverlayImages = []
    return await loadLandmarker()
  }

  /// Runs pose detection on the currently selected gallery image and awaits completion.
  @discardableResult
  public func detectCurrentImage() async -> PoseLandmarkerDetectionResult? {
    guard let image = galleryImage else { return nil }
    return await detect(image: image)
  }

  /// Runs pose detection on an explicit still image (`.image` mode).
  @discardableResult
  public func detect(image: CGImage) async -> PoseLandmarkerDetectionResult? {
    guard isReady, !isModelLoading else { return nil }
    galleryImage = image
    activeVideoURL = nil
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
      let result = try await helper.detect(image: image)
      guard generation == currentGen else { return nil }
      isDetecting = false
      detectionResult = result
      refreshSegmentationOverlays(for: result)
      return result
    } catch let error as PoseLandmarkerError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
      return nil
    }
  }

  /// Runs pose detection on a single video frame with a monotonic timestamp (`.video` mode).
  @discardableResult
  public func detectVideoFrame(
    image: CGImage,
    timestampMs: Int
  ) async -> PoseLandmarkerDetectionResult? {
    guard isReady, !isModelLoading else { return nil }
    galleryImage = image
    activeVideoURL = nil
    generation &+= 1
    let currentGen = generation

    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      let result = try await helper.detectVideoFrame(image: image, timestampMs: timestampMs)
      guard generation == currentGen else { return nil }
      isDetecting = false
      detectionResult = result
      refreshSegmentationOverlays(for: result)
      return result
    } catch let error as PoseLandmarkerError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
      return nil
    }
  }

  /// Runs pose detection across sampled frames of a local video URL (`.video` mode).
  @discardableResult
  public func detectVideo(
    at url: URL,
    frameIntervalMs: Double = 250,
    maxFrames: Int = 60
  ) async -> PoseLandmarkerVideoResult? {
    guard isReady, !isModelLoading else { return nil }
    generation &+= 1
    let currentGen = generation

    isDetecting = true
    videoProgress = (0, maxFrames)
    errorMessage = nil
    isGpuError = false

    do {
      let result = try await helper.detectVideo(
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
      isDetecting = false
      videoProgress = nil
      videoResult = result
      activeVideoFrameIndex = 0
      if let first = result.frameResults.first {
        detectionResult = first
        refreshSegmentationOverlays(for: first)
      }
      let frameSummary = "\(result.frameResults.count) frames · \(String(format: "%.1fs", result.durationMs / 1000.0))"
      galleryMediaSubtitle = frameSummary
      return result
    } catch let error as PoseLandmarkerError {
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
      isGpuError = selectedDelegate == .gpu
      return nil
    }
  }

  /// Submits a frame in `.liveStream` mode and awaits the result handler callback (primarily for
  /// tests and validation harnesses).
  @discardableResult
  public func detectLiveStreamFrame(
    image: CGImage,
    timestampMs: Int
  ) async -> PoseLandmarkerDetectionResult? {
    guard isReady, !isModelLoading, runningMode == .liveStream else { return nil }
    errorMessage = nil
    isGpuError = false

    let outcome: Result<PoseLandmarkerDetectionResult, PoseLandmarkerError> =
      await withCheckedContinuation { continuation in
        self.liveStreamTestContinuation = continuation
        Task {
          do {
            try await self.helper.detectAsync(image: image, timestampMs: timestampMs)
          } catch let error as PoseLandmarkerError {
            await MainActor.run {
              if let pending = self.liveStreamTestContinuation {
                self.liveStreamTestContinuation = nil
                pending.resume(returning: .failure(error))
              }
            }
          } catch {
            await MainActor.run {
              if let pending = self.liveStreamTestContinuation {
                self.liveStreamTestContinuation = nil
                pending.resume(
                  returning: .failure(
                    .detectionFailed(
                      error.localizedDescription,
                      isGpuError: self.selectedDelegate == .gpu
                    )
                  )
                )
              }
            }
          }
        }
      }

    switch outcome {
    case .success(let result):
      return result
    case .failure(let error):
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    }
  }

  // MARK: - Private Helpers

  private func handleLiveStreamOutcome(
    _ outcome: Result<PoseLandmarkerDetectionResult, PoseLandmarkerError>
  ) {
    defer { cameraController.markFrameComplete() }
    switch outcome {
    case .success(let result):
      liveResult = result
      errorMessage = nil
      isGpuError = false
    case .failure(let error):
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
    }

    if let continuation = liveStreamTestContinuation {
      liveStreamTestContinuation = nil
      continuation.resume(returning: outcome)
    }
  }

  private func scheduleReloadAndDetect() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let targetMode: PoseLandmarkerRunningMode
      switch self.workspaceMode {
      case .camera:
        targetMode = .liveStream
      case .gallery:
        targetMode = self.isVideoSelected ? .video : .image
      }

      let loaded = await self.loadLandmarker(runningMode: targetMode)
      guard loaded else { return }

      if self.workspaceMode == .camera {
        self.resumeCameraIfNeeded()
        return
      }

      let shouldAutoDetect =
        self.autoDetectOnChanges
        || (self.autoDetectOnInitialLoad && !self.hasCompletedInitialDetection)
      if shouldAutoDetect {
        self.hasCompletedInitialDetection = true
        await self.detectCurrentGalleryMedia()
      }
    }
  }

  private func scheduleAutoDetectCurrentGalleryMedia() {
    guard autoDetectOnChanges, isReady, !isModelLoading, workspaceMode == .gallery else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      await self?.detectCurrentGalleryMedia()
    }
  }

  private func detectCurrentGalleryMedia() async {
    if let videoURL = activeVideoURL {
      _ = await detectVideo(at: videoURL)
    } else if let image = galleryImage {
      _ = await detect(image: image)
    }
  }

  private func clearVideoState() {
    activeVideoURL = nil
    videoResult = nil
    activeVideoFrameIndex = 0
    videoProgress = nil
  }

  private func refreshSegmentationOverlays(for result: PoseLandmarkerDetectionResult?) {
    guard outputSegmentationMasks, let result else {
      segmentationOverlayImages = []
      return
    }
    segmentationOverlayImages = result.poses.compactMap { $0.segmentationMask?.makeOverlayImage() }
  }

  private static func roundedConfidence(_ value: Float) -> Float {
    let clamped = min(max(value, 0.05), 0.95)
    return (clamped * 20.0).rounded() / 20.0
  }
}
