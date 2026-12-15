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

/// Curated bundled sample photos demonstrating face, pose, and hand landmarks together.
public enum BundledHolisticSample: String, CaseIterable, Identifiable, Sendable {
  case fullPose = "pose"
  case portrait = "business_person"
  case pointing = "pointing_up"

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .fullPose: return "Pose"
    case .portrait: return "Portrait"
    case .pointing: return "Gesture"
    }
  }

  public var subtitle: String {
    switch self {
    case .fullPose: return "Face · Full Body · Both Hands"
    case .portrait: return "Face · Pose · Hand"
    case .pointing: return "Face · Pose · Pointing Hand"
    }
  }

  public var resourceName: String { rawValue }

  public var fileExtension: String { "jpg" }

  public func loadImage(bundle: Bundle = .main) -> CGImage? {
    if let url = bundle.url(
      forResource: resourceName,
      withExtension: fileExtension,
      subdirectory: "images"
    ),
      let image = SampleImageIO.decodeUprightCGImage(at: url)
    {
      return image
    }
    if let url = bundle.url(forResource: resourceName, withExtension: fileExtension),
      let image = SampleImageIO.decodeUprightCGImage(at: url)
    {
      return image
    }
    return nil
  }
}

/// Top-level workspace tab in the Holistic Landmarker sample.
public enum HolisticWorkspaceTab: String, CaseIterable, Identifiable, Sendable {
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

/// Lifecycle state of the live camera session.
public enum HolisticCameraStatus: Equatable, Sendable {
  case idle
  case starting
  case running
  case permissionDenied
  case unavailable
  case failed(String)
}

// MARK: - Live Camera Session Controller

/// Lightweight `AVCaptureSession` controller delivering `32BGRA` frames for `LIVE_STREAM` mode.
final class HolisticCameraSessionController: NSObject, @unchecked Sendable {
  struct CameraOutcome: Sendable {
    let status: HolisticCameraStatus
    let position: AVCaptureDevice.Position
    let isMirrored: Bool
  }

  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(
    label: "com.google.mediapipe.holistic.camera.session",
    qos: .userInitiated
  )
  private let sampleBufferQueue = DispatchQueue(
    label: "com.google.mediapipe.holistic.camera.frames",
    qos: .userInteractive
  )
  private let videoDataOutput = AVCaptureVideoDataOutput()

  private struct CallbackState: Sendable {
    var onFrame: (@Sendable (HolisticPixelBufferBox, Int) -> Void)?
    var lastTimestampMs: Int = 0
    var activePosition: AVCaptureDevice.Position = .front
    var currentDeviceUniqueID: String?
    var isConfigured: Bool = false
    var isProcessingFrame: Bool = false
  }

  private let state = OSAllocatedUnfairLock(initialState: CallbackState())

  nonisolated static var isCameraHardwareAvailable: Bool {
    MediaPipeCameraSupport.isCameraHardwareAvailable
  }

  func setFrameHandler(_ handler: (@Sendable (HolisticPixelBufferBox, Int) -> Void)?) {
    state.withLock {
      $0.onFrame = handler
      $0.isProcessingFrame = false
    }
  }

  func markFrameComplete() {
    state.withLock { $0.isProcessingFrame = false }
  }

  func start(
    position: AVCaptureDevice.Position,
    onOutcome: @escaping @Sendable (CameraOutcome) -> Void
  ) {
    guard Self.isCameraHardwareAvailable else {
      onOutcome(
        CameraOutcome(
          status: .unavailable,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
        )
      )
      return
    }

    onOutcome(
      CameraOutcome(
        status: .starting,
        position: position,
        isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
      )
    )
    let authStatus = AVCaptureDevice.authorizationStatus(for: .video)
    switch authStatus {
    case .authorized:
      configureAndStart(position: position, onOutcome: onOutcome)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        guard let self else { return }
        if granted {
          self.configureAndStart(position: position, onOutcome: onOutcome)
        } else {
          onOutcome(
            CameraOutcome(
              status: .permissionDenied,
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
            )
          )
        }
      }
    case .denied, .restricted:
      onOutcome(
        CameraOutcome(
          status: .permissionDenied,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
        )
      )
    @unknown default:
      onOutcome(
        CameraOutcome(
          status: .unavailable,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
        )
      )
    }
  }

  func switchPosition(
    to position: AVCaptureDevice.Position,
    onOutcome: @escaping @Sendable (CameraOutcome) -> Void
  ) {
    guard Self.isCameraHardwareAvailable else {
      onOutcome(
        CameraOutcome(
          status: .unavailable,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
        )
      )
      return
    }
    sessionQueue.async { [weak self] in
      guard let self else { return }
      let ok = self.reconfigureInput(position: position, isSwitch: true)
      let resolvedPos = self.state.withLock { $0.activePosition }
      if ok {
        if !self.session.isRunning {
          self.session.startRunning()
        }
        MediaPipeCameraSupport.configureVideoConnection(
          self.videoDataOutput.connection(with: .video),
          position: resolvedPos
        )
        self.state.withLock { $0.isProcessingFrame = false }
        onOutcome(
          CameraOutcome(
            status: .running,
            position: resolvedPos,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: resolvedPos)
          )
        )
      } else {
        onOutcome(
          CameraOutcome(
            status: .failed("Unable to switch camera."),
            position: resolvedPos,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: resolvedPos)
          )
        )
      }
    }
  }

  func stop() {
    state.withLock { $0.isProcessingFrame = false }
    sessionQueue.async { [weak self] in
      guard let self else { return }
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func configureAndStart(
    position: AVCaptureDevice.Position,
    onOutcome: @escaping @Sendable (CameraOutcome) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self else { return }
      let (alreadyConfigured, activePos) = self.state.withLock { state in
        (state.isConfigured, state.activePosition)
      }

      if !alreadyConfigured {
        self.session.beginConfiguration()
        self.session.sessionPreset = .high

        guard self.attachInput(for: position, isSwitch: false) else {
          self.session.commitConfiguration()
          onOutcome(
            CameraOutcome(
              status: .unavailable,
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
            )
          )
          return
        }

        self.videoDataOutput.alwaysDiscardsLateVideoFrames = true
        self.videoDataOutput.videoSettings = [
          String(kCVPixelBufferPixelFormatTypeKey): kCVPixelFormatType_32BGRA
        ]
        self.videoDataOutput.setSampleBufferDelegate(self, queue: self.sampleBufferQueue)

        guard self.session.canAddOutput(self.videoDataOutput) else {
          self.session.commitConfiguration()
          onOutcome(
            CameraOutcome(
              status: .failed("Unable to attach video output."),
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position)
            )
          )
          return
        }
        self.session.addOutput(self.videoDataOutput)
        let resolvedPos = self.state.withLock { $0.activePosition }
        MediaPipeCameraSupport.configureVideoConnection(
          self.videoDataOutput.connection(with: .video),
          position: resolvedPos
        )
        self.session.commitConfiguration()
        self.state.withLock { $0.isConfigured = true }
      } else {
        #if os(macOS)
        _ = activePos
        #else
        if activePos != position || self.session.inputs.isEmpty {
          _ = self.reconfigureInput(position: position, isSwitch: false)
        }
        #endif
      }

      if !self.session.isRunning {
        self.session.startRunning()
      }
      let resolvedPos = self.state.withLock {
        $0.isProcessingFrame = false
        return $0.activePosition
      }
      MediaPipeCameraSupport.configureVideoConnection(
        self.videoDataOutput.connection(with: .video),
        position: resolvedPos
      )
      onOutcome(
        CameraOutcome(
          status: .running,
          position: resolvedPos,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: resolvedPos)
        )
      )
    }
  }

  private func reconfigureInput(position: AVCaptureDevice.Position, isSwitch: Bool) -> Bool {
    session.beginConfiguration()
    for input in session.inputs {
      session.removeInput(input)
    }
    let added = attachInput(for: position, isSwitch: isSwitch)
    if added {
      let resolvedPos = state.withLock { $0.activePosition }
      MediaPipeCameraSupport.configureVideoConnection(
        videoDataOutput.connection(with: .video),
        position: resolvedPos
      )
    }
    session.commitConfiguration()
    return added
  }

  private func attachInput(for position: AVCaptureDevice.Position, isSwitch: Bool) -> Bool {
    let currentUniqueID = state.withLock { $0.currentDeviceUniqueID }
    let device: AVCaptureDevice?
    if isSwitch {
      device = MediaPipeCameraSupport.nextCameraDevice(
        after: currentUniqueID,
        preferredPosition: position
      )
    } else {
      device = MediaPipeCameraSupport.cameraDevice(for: position)
    }
    guard let device else { return false }
    do {
      let input = try AVCaptureDeviceInput(device: device)
      guard session.canAddInput(input) else { return false }
      session.addInput(input)
      let uniqueID = device.uniqueID
      let resolvedPosition = device.position
      state.withLock {
        $0.currentDeviceUniqueID = uniqueID
        $0.activePosition = resolvedPosition
      }
      return true
    } catch {
      return false
    }
  }
}

extension HolisticCameraSessionController: AVCaptureVideoDataOutputSampleBufferDelegate {
  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let nowMs = Int(Date().timeIntervalSince1970 * 1_000)

    let (handler, timestampMs) = state.withLock {
      state -> ((@Sendable (HolisticPixelBufferBox, Int) -> Void)?, Int?) in
      guard !state.isProcessingFrame, let handler = state.onFrame else { return (nil, nil) }
      // Enforce strictly monotonic timestamps and cap dispatch at ~30 FPS.
      if nowMs - state.lastTimestampMs < 30 {
        return (nil, nil)
      }
      state.isProcessingFrame = true
      let nextTimestamp = max(nowMs, state.lastTimestampMs + 1)
      state.lastTimestampMs = nextTimestamp
      return (handler, nextTimestamp)
    }

    if let handler, let timestampMs {
      handler(HolisticPixelBufferBox(pixelBuffer), timestampMs)
    }
  }
}

// MARK: - ViewModel

/// Observable MainActor ViewModel driving the MediaPipe Holistic Landmarker sample.
@Observable
@MainActor
public final class HolisticLandmarkerViewModel {
  /// Whether the GPU delegate option is surfaced in the user-facing Settings UI.
  ///
  /// Updated based on real iOS validation results; programmatic `.gpu` configuration remains
  /// supported via ``configure(...)`` regardless of UI visibility.
  public nonisolated static let isGpuDelegateSupportedInUI = false

  // MARK: - Workspace & Media State

  public private(set) var selectedWorkspace: HolisticWorkspaceTab = .gallery
  public private(set) var selectedSample: BundledHolisticSample = .fullPose
  public private(set) var customImage: CGImage?
  public private(set) var customMediaLabel: String?
  public private(set) var videoURL: URL?
  public private(set) var videoResult: HolisticVideoDetectionResult?
  public private(set) var activeVideoFrameIndex: Int = 0
  public private(set) var videoProgressCompleted: Int = 0
  public private(set) var videoProgressTotal: Int = 0

  // MARK: - Layer Visibility Toggles

  public var showFace: Bool = true
  public var showPose: Bool = true
  public var showHands: Bool = true

  // MARK: - Model & Inference Configuration

  public private(set) var selectedModel: HolisticLandmarkerModelOption = .holisticLandmarker
  public private(set) var selectedDelegate: HolisticLandmarkerDelegateOption
  public private(set) var runningMode: HolisticRunningModeOption
  public private(set) var minFaceDetectionConfidence: Float
  public private(set) var minFaceSuppressionThreshold: Float
  public private(set) var minFacePresenceConfidence: Float
  public private(set) var minPoseDetectionConfidence: Float
  public private(set) var minPoseSuppressionThreshold: Float
  public private(set) var minPosePresenceConfidence: Float
  public private(set) var minHandLandmarksConfidence: Float
  public private(set) var outputFaceBlendshapes: Bool
  public private(set) var outputPoseSegmentationMask: Bool

  // MARK: - Runtime State

  public private(set) var isModelLoading: Bool = false
  public private(set) var isDetecting: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var result: HolisticLandmarkerOutput?
  public private(set) var liveResult: HolisticLandmarkerOutput?
  public private(set) var maskOverlayImage: CGImage?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // MARK: - Camera State

  public private(set) var cameraStatus: HolisticCameraStatus = .idle
  public private(set) var cameraPosition: AVCaptureDevice.Position = .front
  public private(set) var isVideoMirrored: Bool = MediaPipeCameraSupport.shouldMirrorVideo(
    for: .front
  )

  // MARK: - Private Storage

  private let helper: HolisticLandmarkerHelper
  private let cameraController = HolisticCameraSessionController()
  private let sampleBundle: Bundle
  private let autoDetectOnInitialLoad: Bool
  private var sampleImageCache: [BundledHolisticSample: CGImage] = [:]
  private var activeTask: Task<Void, Never>?
  private var debouncedConfigTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var hasCompletedInitialDetection: Bool = false

  // MARK: - Derived Properties

  public var captureSession: AVCaptureSession {
    cameraController.session
  }

  public var isCameraHardwareAvailable: Bool {
    HolisticCameraSessionController.isCameraHardwareAvailable
  }

  public var canSwitchCamera: Bool {
    MediaPipeCameraSupport.canSwitchCamera
  }

  public var isShowingVideo: Bool {
    videoURL != nil
  }

  public var isBusy: Bool {
    isModelLoading || isDetecting
  }

  public var activeImage: CGImage? {
    if let customImage {
      return customImage
    }
    return sampleImage(for: selectedSample)
  }

  public var activeMediaLabel: String {
    if let customMediaLabel {
      return customMediaLabel
    }
    return selectedSample.label
  }

  public var activeResult: HolisticLandmarkerOutput? {
    switch selectedWorkspace {
    case .camera:
      return liveResult
    case .gallery:
      if let videoResult, !videoResult.frames.isEmpty {
        let clamped = min(max(0, activeVideoFrameIndex), videoResult.frames.count - 1)
        return videoResult.frames[clamped]
      }
      return result
    }
  }

  public var currentConfiguration: HolisticLandmarkerConfiguration {
    HolisticLandmarkerConfiguration(
      model: selectedModel,
      delegate: selectedDelegate,
      runningMode: runningMode,
      minFaceDetectionConfidence: minFaceDetectionConfidence,
      minFaceSuppressionThreshold: minFaceSuppressionThreshold,
      minFacePresenceConfidence: minFacePresenceConfidence,
      minPoseDetectionConfidence: minPoseDetectionConfidence,
      minPoseSuppressionThreshold: minPoseSuppressionThreshold,
      minPosePresenceConfidence: minPosePresenceConfidence,
      minHandLandmarksConfidence: minHandLandmarksConfidence,
      outputFaceBlendshapes: outputFaceBlendshapes,
      outputPoseSegmentationMask: outputPoseSegmentationMask
    )
  }

  public var isUsingDefaultSettings: Bool {
    let defaults = HolisticLandmarkerConfiguration.defaultValue
    return minFaceDetectionConfidence == defaults.minFaceDetectionConfidence
      && minFaceSuppressionThreshold == defaults.minFaceSuppressionThreshold
      && minFacePresenceConfidence == defaults.minFacePresenceConfidence
      && minPoseDetectionConfidence == defaults.minPoseDetectionConfidence
      && minPoseSuppressionThreshold == defaults.minPoseSuppressionThreshold
      && minPosePresenceConfidence == defaults.minPosePresenceConfidence
      && minHandLandmarksConfidence == defaults.minHandLandmarksConfidence
      && outputFaceBlendshapes == defaults.outputFaceBlendshapes
      && outputPoseSegmentationMask == defaults.outputPoseSegmentationMask
  }

  public var headerSubtitle: String {
    "Face · Pose · Hands · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading Holistic…")
    }
    if isDetecting {
      if videoProgressTotal > 0 {
        return .loading("Analyzing \(videoProgressCompleted)/\(videoProgressTotal)…")
      }
      return .loading("Detecting landmarks…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if selectedWorkspace == .camera {
      switch cameraStatus {
      case .running:
        return .ready("Live · On-Device")
      case .starting:
        return .loading("Starting camera…")
      case .unavailable:
        return .ready("Gallery Ready · No Camera")
      case .permissionDenied:
        return .failed("Camera permission denied")
      case .failed:
        return .failed("Camera unavailable")
      case .idle:
        return isReady ? .ready("Ready · On-Device") : .loading("Initializing…")
      }
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  // MARK: - Initialization

  public init(
    configuration: HolisticLandmarkerConfiguration = .defaultValue,
    locator: SampleModelLocator = SampleModelLocator(),
    sampleBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoDetectOnInitialLoad: Bool = false
  ) {
    self.selectedModel = configuration.model
    self.selectedDelegate = configuration.delegate
    self.runningMode = configuration.runningMode
    self.minFaceDetectionConfidence = configuration.minFaceDetectionConfidence
    self.minFaceSuppressionThreshold = configuration.minFaceSuppressionThreshold
    self.minFacePresenceConfidence = configuration.minFacePresenceConfidence
    self.minPoseDetectionConfidence = configuration.minPoseDetectionConfidence
    self.minPoseSuppressionThreshold = configuration.minPoseSuppressionThreshold
    self.minPosePresenceConfidence = configuration.minPosePresenceConfidence
    self.minHandLandmarksConfidence = configuration.minHandLandmarksConfidence
    self.outputFaceBlendshapes = configuration.outputFaceBlendshapes
    self.outputPoseSegmentationMask = configuration.outputPoseSegmentationMask
    self.helper = HolisticLandmarkerHelper(locator: locator)
    self.sampleBundle = sampleBundle
    self.autoDetectOnInitialLoad = autoDetectOnInitialLoad

    if autoLoad {
      scheduleReload(triggerDetectionAfterLoad: autoDetectOnInitialLoad)
    }
  }

  // MARK: - Bundled Sample Access

  public func sampleImage(for sample: BundledHolisticSample) -> CGImage? {
    if let cached = sampleImageCache[sample] {
      return cached
    }
    guard let image = sample.loadImage(bundle: sampleBundle) else { return nil }
    sampleImageCache[sample] = image
    return image
  }

  // MARK: - Synchronous UI Actions

  public func selectWorkspace(_ workspace: HolisticWorkspaceTab) {
    guard selectedWorkspace != workspace else { return }
    selectedWorkspace = workspace
    errorMessage = nil

    switch workspace {
    case .gallery:
      stopCameraSession()
      liveResult = nil
      let targetMode: HolisticRunningModeOption = isShowingVideo ? .video : .image
      if runningMode != targetMode {
        runningMode = targetMode
        scheduleReload(triggerDetectionAfterLoad: !isShowingVideo)
      } else if !isShowingVideo && result == nil && isReady {
        triggerDetectCurrentImage()
      }
    case .camera:
      if !isCameraHardwareAvailable {
        cameraStatus = .unavailable
        return
      }
      if runningMode != .liveStream {
        runningMode = .liveStream
        activeTask?.cancel()
        activeTask = Task { [weak self] in
          guard let self else { return }
          let loaded = await self.loadLandmarker()
          if loaded && self.selectedWorkspace == .camera {
            self.startCameraSession()
          }
        }
      } else {
        startCameraSession()
      }
    }
  }

  public func selectSample(_ sample: BundledHolisticSample) {
    teardownVideoState()
    selectedSample = sample
    customImage = nil
    customMediaLabel = nil
    errorMessage = nil

    if selectedWorkspace != .gallery {
      selectedWorkspace = .gallery
      stopCameraSession()
    }

    if runningMode != .image {
      runningMode = .image
      scheduleReload(triggerDetectionAfterLoad: true)
    } else if isReady {
      triggerDetectCurrentImage()
    } else {
      scheduleReload(triggerDetectionAfterLoad: true)
    }
  }

  @discardableResult
  public func loadCustomImageData(_ data: Data, label: String = "Photo Library") -> Bool {
    guard let image = SampleImageIO.decodeUprightCGImage(from: data) else {
      errorMessage = "Could not decode the selected image."
      return false
    }
    teardownVideoState()
    customImage = image
    customMediaLabel = label
    errorMessage = nil

    if selectedWorkspace != .gallery {
      selectedWorkspace = .gallery
      stopCameraSession()
    }

    if runningMode != .image {
      runningMode = .image
      scheduleReload(triggerDetectionAfterLoad: true)
    } else if isReady {
      triggerDetectCurrentImage()
    } else {
      scheduleReload(triggerDetectionAfterLoad: true)
    }
    return true
  }

  public func triggerLoadCustomVideo(url: URL, label: String = "Picked Video") {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      _ = await self?.loadCustomVideo(url: url, label: label)
    }
  }

  public func toggleFaceLayer() {
    showFace.toggle()
    ensureCurrentImageDetectedIfNeeded()
  }

  public func togglePoseLayer() {
    showPose.toggle()
    ensureCurrentImageDetectedIfNeeded()
  }

  public func toggleHandsLayer() {
    showHands.toggle()
    ensureCurrentImageDetectedIfNeeded()
  }

  public func toggleSegmentationMaskLayer() {
    setOutputPoseSegmentationMask(!outputPoseSegmentationMask)
  }

  public func updateVideoPlaybackTime(milliseconds: Int) {
    guard let videoResult, !videoResult.frames.isEmpty else { return }
    let idx = min(
      max(0, Int((Double(max(0, milliseconds)) / videoResult.frameIntervalMs).rounded(.down))),
      videoResult.frames.count - 1
    )
    if activeVideoFrameIndex != idx {
      activeVideoFrameIndex = idx
      updateMaskOverlay(from: videoResult.frames[idx])
    }
  }

  public func flipCamera() {
    guard isCameraHardwareAvailable, canSwitchCamera else { return }
    cameraPosition = cameraPosition == .front ? .back : .front
    cameraController.switchPosition(to: cameraPosition) { [weak self] outcome in
      Task { @MainActor [weak self] in
        self?.cameraStatus = outcome.status
        self?.cameraPosition = outcome.position
        self?.isVideoMirrored = outcome.isMirrored
      }
    }
  }

  // MARK: - Settings Mutations (Immediate Live Reload & Re-Detect)

  public func selectDelegate(_ delegate: HolisticLandmarkerDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    scheduleConfigReload(immediate: true)
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      scheduleReload(triggerDetectionAfterLoad: selectedWorkspace == .gallery && !isShowingVideo)
    } else {
      selectDelegate(.cpu)
    }
  }

  public func setOutputFaceBlendshapes(_ enabled: Bool) {
    guard outputFaceBlendshapes != enabled else { return }
    outputFaceBlendshapes = enabled
    scheduleConfigReload(immediate: true)
  }

  public func setOutputPoseSegmentationMask(_ enabled: Bool) {
    guard outputPoseSegmentationMask != enabled else { return }
    outputPoseSegmentationMask = enabled
    if !enabled {
      maskOverlayImage = nil
    }
    scheduleConfigReload(immediate: true)
  }

  public func setMinFaceDetectionConfidence(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minFaceDetectionConfidence - clamped) > 0.001 else { return }
    minFaceDetectionConfidence = clamped
    scheduleConfigReload(immediate: false)
  }

  public func setMinFaceSuppressionThreshold(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minFaceSuppressionThreshold - clamped) > 0.001 else { return }
    minFaceSuppressionThreshold = clamped
    scheduleConfigReload(immediate: false)
  }

  public func setMinFacePresenceConfidence(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minFacePresenceConfidence - clamped) > 0.001 else { return }
    minFacePresenceConfidence = clamped
    scheduleConfigReload(immediate: false)
  }

  public func setMinPoseDetectionConfidence(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minPoseDetectionConfidence - clamped) > 0.001 else { return }
    minPoseDetectionConfidence = clamped
    scheduleConfigReload(immediate: false)
  }

  public func setMinPoseSuppressionThreshold(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minPoseSuppressionThreshold - clamped) > 0.001 else { return }
    minPoseSuppressionThreshold = clamped
    scheduleConfigReload(immediate: false)
  }

  public func setMinPosePresenceConfidence(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minPosePresenceConfidence - clamped) > 0.001 else { return }
    minPosePresenceConfidence = clamped
    scheduleConfigReload(immediate: false)
  }

  public func setMinHandLandmarksConfidence(_ value: Float) {
    let clamped = Self.clampThreshold(value)
    guard abs(minHandLandmarksConfidence - clamped) > 0.001 else { return }
    minHandLandmarksConfidence = clamped
    scheduleConfigReload(immediate: false)
  }

  public func resetDefaults() {
    let defaults = HolisticLandmarkerConfiguration.defaultValue
    minFaceDetectionConfidence = defaults.minFaceDetectionConfidence
    minFaceSuppressionThreshold = defaults.minFaceSuppressionThreshold
    minFacePresenceConfidence = defaults.minFacePresenceConfidence
    minPoseDetectionConfidence = defaults.minPoseDetectionConfidence
    minPoseSuppressionThreshold = defaults.minPoseSuppressionThreshold
    minPosePresenceConfidence = defaults.minPosePresenceConfidence
    minHandLandmarksConfidence = defaults.minHandLandmarksConfidence
    outputFaceBlendshapes = defaults.outputFaceBlendshapes
    outputPoseSegmentationMask = defaults.outputPoseSegmentationMask
    showFace = true
    showPose = true
    showHands = true
    maskOverlayImage = nil
    scheduleConfigReload(immediate: true)
  }

  public func retryInitialization() {
    scheduleReload(triggerDetectionAfterLoad: selectedWorkspace == .gallery && !isShowingVideo)
  }

  public func onDisappear() {
    stopCameraSession()
  }

  public func resumeCameraIfNeeded() {
    guard selectedWorkspace == .camera else { return }
    guard isCameraHardwareAvailable else {
      cameraStatus = .unavailable
      return
    }
    guard cameraStatus != .running else { return }
    if runningMode != .liveStream {
      runningMode = .liveStream
      scheduleReload(triggerDetectionAfterLoad: false)
    } else if isReady {
      startCameraSession()
    } else {
      scheduleReload(triggerDetectionAfterLoad: false)
    }
  }

  // MARK: - Awaitable Operations (Tests & Validation Hosts)

  /// Loads or reloads `HolisticLandmarker` with the current configuration and awaits completion.
  @discardableResult
  public func loadLandmarker() async -> Bool {
    generation &+= 1
    let currentGen = generation
    let config = currentConfiguration

    isModelLoading = true
    isDetecting = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    if config.runningMode == .liveStream {
      let renderMaskOverlay = config.outputPoseSegmentationMask
      await helper.setLiveStreamHandler { [weak self] liveResult in
        let overlay: CGImage?
        if renderMaskOverlay, case .success(let output) = liveResult {
          overlay = output.segmentationMask?.makeTintedCGImage()
        } else {
          overlay = nil
        }
        Task { @MainActor [weak self] in
          self?.handleLiveStreamCallback(liveResult, precomputedMaskOverlay: overlay)
        }
      }
    } else {
      await helper.setLiveStreamHandler(nil)
    }

    do {
      let loadMs = try await helper.load(configuration: config)
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      cameraController.markFrameComplete()
      return true
    } catch let error as HolisticLandmarkerError {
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
    delegate: HolisticLandmarkerDelegateOption? = nil,
    runningMode: HolisticRunningModeOption? = nil,
    minFaceDetectionConfidence: Float? = nil,
    minFaceSuppressionThreshold: Float? = nil,
    minFacePresenceConfidence: Float? = nil,
    minPoseDetectionConfidence: Float? = nil,
    minPoseSuppressionThreshold: Float? = nil,
    minPosePresenceConfidence: Float? = nil,
    minHandLandmarksConfidence: Float? = nil,
    outputFaceBlendshapes: Bool? = nil,
    outputPoseSegmentationMask: Bool? = nil
  ) async -> Bool {
    activeTask?.cancel()
    debouncedConfigTask?.cancel()
    if let delegate { selectedDelegate = delegate }
    if let runningMode { self.runningMode = runningMode }
    if let minFaceDetectionConfidence {
      self.minFaceDetectionConfidence = Self.clampThreshold(minFaceDetectionConfidence)
    }
    if let minFaceSuppressionThreshold {
      self.minFaceSuppressionThreshold = Self.clampThreshold(minFaceSuppressionThreshold)
    }
    if let minFacePresenceConfidence {
      self.minFacePresenceConfidence = Self.clampThreshold(minFacePresenceConfidence)
    }
    if let minPoseDetectionConfidence {
      self.minPoseDetectionConfidence = Self.clampThreshold(minPoseDetectionConfidence)
    }
    if let minPoseSuppressionThreshold {
      self.minPoseSuppressionThreshold = Self.clampThreshold(minPoseSuppressionThreshold)
    }
    if let minPosePresenceConfidence {
      self.minPosePresenceConfidence = Self.clampThreshold(minPosePresenceConfidence)
    }
    if let minHandLandmarksConfidence {
      self.minHandLandmarksConfidence = Self.clampThreshold(minHandLandmarksConfidence)
    }
    if let outputFaceBlendshapes {
      self.outputFaceBlendshapes = outputFaceBlendshapes
    }
    if let outputPoseSegmentationMask {
      self.outputPoseSegmentationMask = outputPoseSegmentationMask
    }
    result = nil
    maskOverlayImage = nil
    return await loadLandmarker()
  }

  /// Runs single-image holistic landmark detection on the currently active Gallery photo.
  @discardableResult
  public func detectCurrentImage() async -> HolisticLandmarkerOutput? {
    guard let image = activeImage else {
      errorMessage = "No sample image is currently loaded."
      return nil
    }
    return await detect(image: image)
  }

  /// Runs single-image holistic landmark detection (`IMAGE` running mode) on `image`.
  @discardableResult
  public func detect(image: CGImage) async -> HolisticLandmarkerOutput? {
    customImage = image
    videoURL = nil
    if !isReady || runningMode != .image {
      runningMode = .image
      guard await loadLandmarker() else { return nil }
    }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    errorMessage = nil
    isGpuError = false

    do {
      let output = try await helper.detect(image: image)
      guard generation == currentGen else { return nil }
      isDetecting = false
      result = output
      await updateMaskOverlayAsync(from: output)
      return output
    } catch let error as HolisticLandmarkerError {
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

  /// Runs holistic landmark detection on a single video frame (`VIDEO` running mode).
  @discardableResult
  public func detect(
    videoFrame image: CGImage,
    timestampInMilliseconds: Int
  ) async -> HolisticLandmarkerOutput? {
    guard isReady, runningMode == .video else {
      errorMessage = "Configure VIDEO running mode before calling detect(videoFrame:)."
      return nil
    }
    customImage = image
    videoURL = nil
    do {
      let output = try await helper.detect(
        videoFrame: image,
        timestampInMilliseconds: timestampInMilliseconds
      )
      result = output
      await updateMaskOverlayAsync(from: output)
      return output
    } catch let error as HolisticLandmarkerError {
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      errorMessage = error.localizedDescription
      return nil
    }
  }

  /// Analyzes a video file in `VIDEO` mode and sets up synchronized playback in the Gallery stage.
  @discardableResult
  public func loadCustomVideo(
    url: URL,
    label: String = "Picked Video",
    inferenceIntervalMs: Double = 200
  ) async -> HolisticVideoDetectionResult? {
    teardownVideoState()
    stopCameraSession()
    selectedWorkspace = .gallery
    customImage = nil
    customMediaLabel = label
    videoURL = url
    result = nil
    videoResult = nil
    activeVideoFrameIndex = 0
    maskOverlayImage = nil
    errorMessage = nil

    // Always load a fresh `.video` instance so timestamps restart cleanly from 0 ms.
    runningMode = .video
    guard await loadLandmarker() else { return nil }

    generation &+= 1
    let currentGen = generation
    isDetecting = true
    videoProgressCompleted = 0
    videoProgressTotal = 0

    do {
      let analyzed = try await helper.detect(
        videoURL: url,
        inferenceIntervalMs: inferenceIntervalMs,
        onProgress: { [weak self] completed, total in
          Task { @MainActor [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.videoProgressCompleted = completed
            self.videoProgressTotal = total
          }
        }
      )
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgressCompleted = 0
      videoProgressTotal = 0
      videoResult = analyzed
      activeVideoFrameIndex = 0
      if let first = analyzed.frames.first {
        await updateMaskOverlayAsync(from: first)
      }
      return analyzed
    } catch let error as HolisticLandmarkerError {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgressCompleted = 0
      videoProgressTotal = 0
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isDetecting = false
      videoProgressCompleted = 0
      videoProgressTotal = 0
      errorMessage = error.localizedDescription
      return nil
    }
  }

  /// Submits `image` in `LIVE_STREAM` mode and awaits the asynchronous live-stream result.
  public func detectLiveStream(
    image: CGImage,
    timestampInMilliseconds: Int
  ) async throws -> HolisticLandmarkerOutput {
    if !isReady || runningMode != .liveStream {
      runningMode = .liveStream
      guard await loadLandmarker() else {
        throw HolisticLandmarkerError.initializationFailed(
          errorMessage ?? "Failed to initialize LIVE_STREAM mode."
        )
      }
    }

    return try await withCheckedThrowingContinuation { continuation in
      let resumed = OSAllocatedUnfairLock(initialState: false)
      Task { [weak self, helper] in
        await helper.setLiveStreamHandler { [weak self] callbackResult in
          let shouldResume = resumed.withLock { already -> Bool in
            if already { return false }
            already = true
            return true
          }
          guard shouldResume else { return }
          switch callbackResult {
          case .success(let output):
            Task { @MainActor [weak self] in
              self?.liveResult = output
              self?.updateMaskOverlay(from: output)
            }
            continuation.resume(returning: output)
          case .failure(let error):
            continuation.resume(throwing: error)
          }
        }
        do {
          try await helper.detectAsync(
            image: image,
            timestampInMilliseconds: timestampInMilliseconds
          )
        } catch {
          let shouldResume = resumed.withLock { already -> Bool in
            if already { return false }
            already = true
            return true
          }
          if shouldResume {
            continuation.resume(throwing: error)
          }
        }
      }
    }
  }

  // MARK: - Private Scheduling & Lifecycle Helpers

  private func scheduleReload(triggerDetectionAfterLoad: Bool) {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadLandmarker()
      guard loaded, !Task.isCancelled else { return }
      if self.selectedWorkspace == .camera {
        self.startCameraSession()
      } else if triggerDetectionAfterLoad && !self.isShowingVideo {
        self.hasCompletedInitialDetection = true
        _ = await self.detectCurrentImage()
      } else if self.autoDetectOnInitialLoad && !self.hasCompletedInitialDetection
        && !self.isShowingVideo
      {
        self.hasCompletedInitialDetection = true
        _ = await self.detectCurrentImage()
      }
    }
  }

  private func scheduleConfigReload(immediate: Bool) {
    debouncedConfigTask?.cancel()
    debouncedConfigTask = Task { [weak self] in
      if !immediate {
        try? await Task.sleep(for: .milliseconds(120))
      }
      guard let self, !Task.isCancelled else { return }
      if self.isShowingVideo, let url = self.videoURL {
        _ = await self.loadCustomVideo(url: url, label: self.customMediaLabel ?? "Picked Video")
      } else if self.selectedWorkspace == .camera {
        let loaded = await self.loadLandmarker()
        if loaded && self.selectedWorkspace == .camera && self.cameraStatus != .running {
          self.startCameraSession()
        }
      } else {
        let loaded = await self.loadLandmarker()
        if loaded && !Task.isCancelled {
          _ = await self.detectCurrentImage()
        }
      }
    }
  }

  private func triggerDetectCurrentImage() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      _ = await self?.detectCurrentImage()
    }
  }

  private func ensureCurrentImageDetectedIfNeeded() {
    guard selectedWorkspace == .gallery, !isShowingVideo, activeResult == nil, isReady, !isBusy
    else { return }
    triggerDetectCurrentImage()
  }

  private func startCameraSession() {
    guard isCameraHardwareAvailable else {
      cameraStatus = .unavailable
      return
    }
    cameraController.setFrameHandler { [weak self] bufferBox, timestampMs in
      Task { @MainActor [weak self] in
        self?.dispatchLiveCameraFrame(bufferBox: bufferBox, timestampMs: timestampMs)
      }
    }
    cameraController.start(position: cameraPosition) { [weak self] outcome in
      Task { @MainActor [weak self] in
        self?.cameraStatus = outcome.status
        self?.cameraPosition = outcome.position
        self?.isVideoMirrored = outcome.isMirrored
      }
    }
  }

  private func stopCameraSession() {
    cameraController.setFrameHandler(nil)
    cameraController.stop()
    if cameraStatus == .running || cameraStatus == .starting {
      cameraStatus = .idle
    }
  }

  private func dispatchLiveCameraFrame(bufferBox: HolisticPixelBufferBox, timestampMs: Int) {
    guard selectedWorkspace == .camera, isReady, runningMode == .liveStream else {
      cameraController.markFrameComplete()
      return
    }
    let controllerRef = cameraController
    Task { [helper] in
      do {
        try await helper.detectAsync(
          pixelBufferBox: bufferBox,
          orientation: .up,
          timestampInMilliseconds: timestampMs
        )
      } catch {
        controllerRef.markFrameComplete()
      }
    }
  }

  private func handleLiveStreamCallback(
    _ callbackResult: Result<HolisticLandmarkerOutput, HolisticLandmarkerError>,
    precomputedMaskOverlay: CGImage? = nil
  ) {
    defer { cameraController.markFrameComplete() }
    guard selectedWorkspace == .camera else { return }
    switch callbackResult {
    case .success(let output):
      liveResult = output
      maskOverlayImage = outputPoseSegmentationMask ? precomputedMaskOverlay : nil
      errorMessage = nil
    case .failure(let error):
      errorMessage = error.localizedDescription
    }
  }

  private func teardownVideoState() {
    videoURL = nil
    videoResult = nil
    activeVideoFrameIndex = 0
    videoProgressCompleted = 0
    videoProgressTotal = 0
  }

  private func updateMaskOverlay(from output: HolisticLandmarkerOutput) {
    if outputPoseSegmentationMask, let mask = output.segmentationMask {
      maskOverlayImage = mask.makeTintedCGImage()
    } else {
      maskOverlayImage = nil
    }
  }

  private func updateMaskOverlayAsync(from output: HolisticLandmarkerOutput) async {
    if outputPoseSegmentationMask, let mask = output.segmentationMask {
      let rendered = await Task.detached(priority: .userInitiated) {
        mask.makeTintedCGImage()
      }.value
      maskOverlayImage = rendered
    } else {
      maskOverlayImage = nil
    }
  }

  private static func clampThreshold(_ value: Float) -> Float {
    min(max((value * 20.0).rounded() / 20.0, 0.05), 0.95)
  }
}
