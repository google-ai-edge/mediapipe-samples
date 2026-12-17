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

/// Active workspace mode in the Gesture Recognizer sample.
public enum GestureWorkspaceTab: String, CaseIterable, Identifiable, Equatable, Sendable {
  case gallery
  case camera

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .gallery: return "Gallery"
    case .camera: return "Live Camera"
    }
  }

  public var systemImage: String {
    switch self {
    case .gallery: return "photo.on.rectangle"
    case .camera: return "camera.fill"
    }
  }
}

/// Bundled gesture sample photos located under `images/*.jpg` inside the app bundle.
public struct BundledGestureSample: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let emoji: String
  public let expectedGesture: String
  public let resourceName: String
  public let fileExtension: String
  public let subdirectory: String

  public init(
    id: String,
    label: String,
    emoji: String,
    expectedGesture: String,
    resourceName: String? = nil,
    fileExtension: String = "jpg",
    subdirectory: String = "images"
  ) {
    self.id = id
    self.label = label
    self.emoji = emoji
    self.expectedGesture = expectedGesture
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

  public static let thumbsUp = BundledGestureSample(
    id: "thumbs_up",
    label: "Thumbs Up",
    emoji: "👍",
    expectedGesture: RecognizedGestureKind.thumbUp.rawValue
  )

  public static let victory = BundledGestureSample(
    id: "victory",
    label: "Victory",
    emoji: "✌️",
    expectedGesture: RecognizedGestureKind.victory.rawValue
  )

  public static let pointingUp = BundledGestureSample(
    id: "pointing_up",
    label: "Pointing Up",
    emoji: "☝️",
    expectedGesture: RecognizedGestureKind.pointingUp.rawValue
  )

  public static let thumbsDown = BundledGestureSample(
    id: "thumbs_down",
    label: "Thumbs Down",
    emoji: "👎",
    expectedGesture: RecognizedGestureKind.thumbDown.rawValue
  )

  public static let all: [BundledGestureSample] = [
    thumbsUp,
    victory,
    pointingUp,
    thumbsDown,
  ]
}

/// Active media kind displayed in the Gallery workspace.
public enum GalleryMediaKind: Equatable, Sendable {
  case photo
  case video
}

/// Camera lens position for Live Camera mode.
public enum CameraPositionOption: String, CaseIterable, Identifiable, Equatable, Sendable {
  case front
  case back

  public var id: String { rawValue }

  public var toggled: CameraPositionOption {
    self == .front ? .back : .front
  }

  public var displayName: String {
    self == .front ? "Front" : "Back"
  }

  var avPosition: AVCaptureDevice.Position {
    self == .front ? .front : .back
  }
}

/// Runtime state of the live camera capture session.
public enum CameraSessionState: Equatable, Sendable {
  case idle
  case requestingPermission
  case running
  case permissionDenied
  case unavailableOnSimulator
  case failed(String)
}

/// Thread-safe `AVCaptureSession` controller delivering BGRA video frames for `LIVE_STREAM`
/// gesture recognition without touching UIKit or crashing on the iOS Simulator.
final class LiveCameraSessionController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(
    label: "com.google.mediapipe.gesturerecognizer.camera.session"
  )
  private let outputQueue = DispatchQueue(
    label: "com.google.mediapipe.gesturerecognizer.camera.output",
    qos: .userInteractive
  )
  private let videoOutput = AVCaptureVideoDataOutput()

  private struct CallbackState {
    var onFrame: (@Sendable (SendableSampleBuffer, Int) -> Void)?
    var lastTimestampMs: Int = 0
    var isProcessingFrame: Bool = false
  }

  struct CameraOutcome: Sendable {
    let state: CameraSessionState
    let position: CameraPositionOption
    let isMirrored: Bool
  }

  private let callbackState = OSAllocatedUnfairLock(initialState: CallbackState())
  private var currentDeviceUniqueID: String?
  private var currentPosition: AVCaptureDevice.Position = .front
  private var isConfigured: Bool = false

  static var isCameraHardwareAvailable: Bool {
    MediaPipeCameraSupport.isCameraHardwareAvailable
  }

  func setFrameHandler(_ handler: (@Sendable (SendableSampleBuffer, Int) -> Void)?) {
    callbackState.withLock { state in
      state.onFrame = handler
      state.lastTimestampMs = 0
      state.isProcessingFrame = false
    }
  }

  func markFrameComplete() {
    callbackState.withLock { state in
      state.isProcessingFrame = false
    }
  }

  func start(position: CameraPositionOption) async -> CameraOutcome {
    guard Self.isCameraHardwareAvailable else {
      return CameraOutcome(
        state: .unavailableOnSimulator,
        position: position,
        isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
      )
    }

    let status = AVCaptureDevice.authorizationStatus(for: .video)
    switch status {
    case .authorized:
      break
    case .notDetermined:
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      if !granted {
        return CameraOutcome(
          state: .permissionDenied,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
        )
      }
    case .denied, .restricted:
      return CameraOutcome(
        state: .permissionDenied,
        position: position,
        isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
      )
    @unknown default:
      return CameraOutcome(
        state: .permissionDenied,
        position: position,
        isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
      )
    }

    return await withCheckedContinuation { continuation in
      sessionQueue.async { [weak self] in
        guard let self else {
          continuation.resume(
            returning: CameraOutcome(
              state: .idle,
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
            )
          )
          return
        }
        let result = self.configureAndStartOnSessionQueue(position: position, isSwitch: false)
        continuation.resume(returning: result)
      }
    }
  }

  func switchCamera(to position: CameraPositionOption) async -> CameraOutcome {
    guard Self.isCameraHardwareAvailable else {
      return CameraOutcome(
        state: .unavailableOnSimulator,
        position: position,
        isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
      )
    }
    return await withCheckedContinuation { continuation in
      sessionQueue.async { [weak self] in
        guard let self else {
          continuation.resume(
            returning: CameraOutcome(
              state: .idle,
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: position.avPosition)
            )
          )
          return
        }
        let result = self.configureAndStartOnSessionQueue(position: position, isSwitch: true)
        continuation.resume(returning: result)
      }
    }
  }

  func stop() async {
    callbackState.withLock { state in
      state.onFrame = nil
      state.isProcessingFrame = false
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      sessionQueue.async { [weak self] in
        if let self, self.session.isRunning {
          self.session.stopRunning()
        }
        continuation.resume()
      }
    }
  }

  private func configureAndStartOnSessionQueue(
    position: CameraPositionOption,
    isSwitch: Bool
  ) -> CameraOutcome {
    let preferred = position.avPosition
    let shouldReuseExisting: Bool
    if isConfigured && !isSwitch && !session.inputs.isEmpty {
      #if os(macOS)
      shouldReuseExisting = true
      #else
      shouldReuseExisting = (currentPosition == preferred)
      #endif
    } else {
      shouldReuseExisting = false
    }

    if !shouldReuseExisting {
      let chosenCamera: AVCaptureDevice?
      if isSwitch {
        chosenCamera = MediaPipeCameraSupport.nextCameraDevice(
          after: currentDeviceUniqueID,
          preferredPosition: preferred
        )
      } else {
        chosenCamera = MediaPipeCameraSupport.cameraDevice(for: preferred)
      }

      guard let device = chosenCamera else {
        return CameraOutcome(
          state: .unavailableOnSimulator,
          position: position,
          isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: preferred)
        )
      }

      if !(isConfigured && !session.inputs.isEmpty && currentDeviceUniqueID == device.uniqueID) {
        let input: AVCaptureDeviceInput
        do {
          input = try AVCaptureDeviceInput(device: device)
        } catch {
          return CameraOutcome(
            state: .failed("Unable to access camera input: \(error.localizedDescription)"),
            position: position,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: currentPosition)
          )
        }

        session.beginConfiguration()
        session.sessionPreset = .hd1280x720

        for existingInput in session.inputs {
          session.removeInput(existingInput)
        }

        guard session.canAddInput(input) else {
          session.commitConfiguration()
          return CameraOutcome(
            state: .failed("Unable to attach camera input to capture session."),
            position: position,
            isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: currentPosition)
          )
        }
        session.addInput(input)

        if !session.outputs.contains(videoOutput) {
          videoOutput.alwaysDiscardsLateVideoFrames = true
          videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
          ]
          videoOutput.setSampleBufferDelegate(self, queue: outputQueue)
          guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            return CameraOutcome(
              state: .failed("Unable to attach video output to capture session."),
              position: position,
              isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: currentPosition)
            )
          }
          session.addOutput(videoOutput)
        }

        currentDeviceUniqueID = device.uniqueID
        currentPosition = device.position
        MediaPipeCameraSupport.configureVideoConnection(
          videoOutput.connection(with: .video),
          position: currentPosition
        )
        session.commitConfiguration()
        isConfigured = true
      }
    }

    if !session.isRunning {
      session.startRunning()
    }
    MediaPipeCameraSupport.configureVideoConnection(
      videoOutput.connection(with: .video),
      position: currentPosition
    )

    let resolvedOption: CameraPositionOption = currentPosition == .back ? .back : .front
    return CameraOutcome(
      state: .running,
      position: resolvedOption,
      isMirrored: MediaPipeCameraSupport.shouldMirrorVideo(for: currentPosition)
    )
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let nowMs = Int(Date().timeIntervalSince1970 * 1_000)
    let dispatch: ((@Sendable (SendableSampleBuffer, Int) -> Void), Int)? = callbackState.withLock {
      state in
      guard !state.isProcessingFrame, let onFrame = state.onFrame else { return nil }
      state.isProcessingFrame = true
      let monotonicTimestamp = max(nowMs, state.lastTimestampMs + 1)
      state.lastTimestampMs = monotonicTimestamp
      return (onFrame, monotonicTimestamp)
    }
    guard let (onFrame, timestampMs) = dispatch else { return }
    onFrame(SendableSampleBuffer(sampleBuffer), timestampMs)
  }
}

/// Observable MainActor ViewModel driving the MediaPipe Gesture Recognizer sample.
@Observable
@MainActor
public final class GestureRecognizerViewModel {
  /// Delegates exposed in the Settings UI.
  ///
  /// Updated based on verified runtime behavior on iOS Simulator & device. Programmatic
  /// `configure(delegate:)` continues to accept both `.cpu` and `.gpu` for validation harnesses.
  public nonisolated static let supportedUIDelegates: [GestureRecognizerDelegateOption] = [.cpu, .gpu]

  // MARK: - Workspace & Media State

  public private(set) var activeTab: GestureWorkspaceTab = .gallery
  public private(set) var galleryMediaKind: GalleryMediaKind = .photo
  public private(set) var selectedSample: BundledGestureSample? = .thumbsUp
  public private(set) var activeImage: CGImage?
  public private(set) var activeMediaLabel: String = BundledGestureSample.thumbsUp.label

  // MARK: - Video Playback State

  public private(set) var activeVideoURL: URL?
  public private(set) var videoSummary: GestureVideoRecognitionSummary?
  public private(set) var videoProgressCompleted: Int = 0
  public private(set) var videoProgressTotal: Int = 0
  public private(set) var videoCurrentTimeMs: Int = 0
  public private(set) var videoDurationMs: Double = 0

  // MARK: - Recognition Configuration

  public private(set) var selectedModel: GestureRecognizerModelOption
  public private(set) var selectedDelegate: GestureRecognizerDelegateOption
  public private(set) var activeRunningMode: GestureRecognizerRunningMode
  public private(set) var numHands: Int
  public private(set) var minHandDetectionConfidence: Float
  public private(set) var minHandPresenceConfidence: Float
  public private(set) var minTrackingConfidence: Float

  // MARK: - Runtime & Output State

  public private(set) var isModelLoading: Bool = false
  public private(set) var isRecognizing: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var galleryResult: GestureRecognitionResult?
  public private(set) var liveResult: GestureRecognitionResult?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  // MARK: - Camera State

  public private(set) var cameraPosition: CameraPositionOption = .front
  public private(set) var cameraState: CameraSessionState = .idle
  public private(set) var isVideoMirrored: Bool = MediaPipeCameraSupport.shouldMirrorVideo(
    for: .front
  )

  public var canSwitchCamera: Bool {
    MediaPipeCameraSupport.canSwitchCamera
  }

  var captureSession: AVCaptureSession {
    cameraController.session
  }

  // MARK: - Private Dependencies & Tasks

  private let helper: GestureRecognizerHelper
  private let resourceBundle: Bundle
  private let autoRecognizeOnInitialLoad: Bool
  private let cameraController = LiveCameraSessionController()

  private var hasStarted: Bool = false
  private var imageCache: [String: CGImage] = [:]
  private var activeWorkTask: Task<Void, Never>?
  private var liveStreamTask: Task<Void, Never>?
  private var ownedTemporaryVideoURL: URL?
  private var generation: UInt64 = 0

  // MARK: - Computed Presentation Helpers

  public var configuration: GestureRecognizerConfiguration {
    GestureRecognizerConfiguration(
      model: selectedModel,
      delegate: selectedDelegate,
      runningMode: activeRunningMode,
      numHands: numHands,
      minHandDetectionConfidence: minHandDetectionConfidence,
      minHandPresenceConfidence: minHandPresenceConfidence,
      minTrackingConfidence: minTrackingConfidence
    )
  }

  public var currentResult: GestureRecognitionResult? {
    activeTab == .camera ? liveResult : galleryResult
  }

  public var isBusy: Bool {
    isModelLoading || isRecognizing
  }

  public var hasDefaultThresholds: Bool {
    numHands == 2
      && abs(minHandDetectionConfidence - 0.5) < 0.001
      && abs(minHandPresenceConfidence - 0.5) < 0.001
      && abs(minTrackingConfidence - 0.5) < 0.001
  }

  public var headerSubtitle: String {
    let handLabel = numHands == 1 ? "1 Hand" : "Up to \(numHands) Hands"
    return "\(handLabel) · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading model…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Recognizer unavailable")
    }
    if activeTab == .camera {
      switch cameraState {
      case .running:
        if let handCount = liveResult?.hands.count, handCount > 0 {
          return .ready(handCount == 1 ? "Live · 1 Hand" : "Live · \(handCount) Hands")
        }
        return .ready("Live · Scanning")
      case .requestingPermission:
        return .loading("Requesting camera…")
      case .unavailableOnSimulator:
        return .ready("Simulator · Gallery Ready")
      case .permissionDenied:
        return .failed("Camera permission denied")
      case .failed:
        return .failed("Camera unavailable")
      case .idle:
        return isReady ? .ready("Ready · On-Device") : .loading("Initializing…")
      }
    }
    if isRecognizing {
      if galleryMediaKind == .video && videoProgressTotal > 0 {
        return .loading("Analyzing \(videoProgressCompleted)/\(videoProgressTotal) frames…")
      }
      return .loading("Recognizing gestures…")
    }
    if isReady {
      if let hands = galleryResult?.hands, !hands.isEmpty {
        return .ready(hands.count == 1 ? "1 Hand Detected" : "\(hands.count) Hands Detected")
      }
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  // MARK: - Initialization

  public init(
    configuration: GestureRecognizerConfiguration = GestureRecognizerConfiguration(),
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoRecognizeOnInitialLoad: Bool = false
  ) {
    self.selectedModel = configuration.model
    self.selectedDelegate = configuration.delegate
    self.activeRunningMode = configuration.runningMode
    self.numHands = configuration.numHands
    self.minHandDetectionConfidence = configuration.minHandDetectionConfidence
    self.minHandPresenceConfidence = configuration.minHandPresenceConfidence
    self.minTrackingConfidence = configuration.minTrackingConfidence
    self.helper = GestureRecognizerHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoRecognizeOnInitialLoad = autoRecognizeOnInitialLoad

    self.activeImage = loadBundledImage(for: .thumbsUp)
  }

  // MARK: - Lifecycle

  /// Starts initial model loading and default sample recognition once when `autoRecognizeOnInitialLoad`
  /// is enabled.
  public func startIfNeeded() async {
    guard !hasStarted else { return }
    hasStarted = true
    guard autoRecognizeOnInitialLoad else { return }
    await runDefaultSampleRecognition()
  }

  /// Pauses active camera resources when the view disappears or enters background.
  public func handleDisappear() async {
    if activeTab == .camera {
      await stopLiveCamera()
    }
  }

  /// Restarts live camera capture if returning to foreground while Live Camera is active.
  public func handleSceneActive() async {
    guard activeTab == .camera, cameraState == .idle || cameraState == .permissionDenied else {
      return
    }
    await startLiveCamera()
  }

  // MARK: - Sample Image Access

  public func image(for sample: BundledGestureSample) -> CGImage? {
    loadBundledImage(for: sample)
  }

  private func loadBundledImage(for sample: BundledGestureSample) -> CGImage? {
    if let cached = imageCache[sample.id] {
      return cached
    }
    guard let url = sample.url(in: resourceBundle),
      let rawImage = SampleImageIO.decodeUprightCGImage(at: url)
    else {
      return nil
    }
    let normalized = (try? GestureRecognizerHelper.normalizeImage(rawImage)) ?? rawImage
    imageCache[sample.id] = normalized
    return normalized
  }

  // MARK: - Awaitable Programmatic API (Tests & Validation Harness)

  /// Loads or reloads `GestureRecognizer` for the requested running mode (or current mode).
  @discardableResult
  public func loadRecognizer(
    for runningMode: GestureRecognizerRunningMode? = nil,
    forceReload: Bool = false
  ) async -> Bool {
    if let runningMode {
      activeRunningMode = runningMode
    }
    let targetConfig = configuration

    if !forceReload, isReady, await helper.configuration == targetConfig {
      return true
    }

    generation &+= 1
    let currentGeneration = generation
    isModelLoading = true
    errorMessage = nil
    isGpuError = false

    do {
      let loadMs = try await helper.load(configuration: targetConfig)
      guard currentGeneration == generation else { return false }
      modelLoadTimeMs = loadMs
      isReady = true
      isModelLoading = false
      return true
    } catch let error as GestureRecognizerError {
      guard currentGeneration == generation else { return false }
      isReady = false
      isModelLoading = false
      isGpuError = error.isGpuError
      errorMessage = error.localizedDescription
      return false
    } catch {
      guard currentGeneration == generation else { return false }
      isReady = false
      isModelLoading = false
      isGpuError = false
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Updates configuration parameters and reloads the underlying MediaPipe task.
  @discardableResult
  public func configure(
    model: GestureRecognizerModelOption? = nil,
    delegate: GestureRecognizerDelegateOption? = nil,
    numHands: Int? = nil,
    minHandDetectionConfidence: Float? = nil,
    minHandPresenceConfidence: Float? = nil,
    minTrackingConfidence: Float? = nil,
    runningMode: GestureRecognizerRunningMode? = nil,
    autoRecognize: Bool = false
  ) async -> Bool {
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let numHands {
      self.numHands = min(
        max(numHands, GestureRecognizerConfiguration.numHandsRange.lowerBound),
        GestureRecognizerConfiguration.numHandsRange.upperBound
      )
    }
    if let minHandDetectionConfidence {
      self.minHandDetectionConfidence = min(
        max(minHandDetectionConfidence, GestureRecognizerConfiguration.confidenceRange.lowerBound),
        GestureRecognizerConfiguration.confidenceRange.upperBound
      )
    }
    if let minHandPresenceConfidence {
      self.minHandPresenceConfidence = min(
        max(minHandPresenceConfidence, GestureRecognizerConfiguration.confidenceRange.lowerBound),
        GestureRecognizerConfiguration.confidenceRange.upperBound
      )
    }
    if let minTrackingConfidence {
      self.minTrackingConfidence = min(
        max(minTrackingConfidence, GestureRecognizerConfiguration.confidenceRange.lowerBound),
        GestureRecognizerConfiguration.confidenceRange.upperBound
      )
    }
    if let runningMode {
      activeRunningMode = runningMode
    }

    let loaded = await loadRecognizer()
    guard loaded, autoRecognize else { return loaded }

    await reRecognizeActiveContent()
    return true
  }

  /// Selects a bundled gesture photo and immediately runs gesture recognition.
  @discardableResult
  public func selectSample(_ sample: BundledGestureSample) async -> GestureRecognitionResult? {
    clearVideoState()
    galleryMediaKind = .photo
    selectedSample = sample
    activeMediaLabel = sample.label

    guard let image = loadBundledImage(for: sample) else {
      errorMessage = "Bundled sample image '\(sample.resourceName).\(sample.fileExtension)' was not found."
      galleryResult = nil
      return nil
    }
    activeImage = image
    return await recognizeImage(image, label: sample.label, keepSampleSelection: true)
  }

  /// Recognizes gestures in an arbitrary `CGImage` (`IMAGE` mode).
  @discardableResult
  public func recognizeImage(
    _ image: CGImage,
    label: String = "Photo Library",
    keepSampleSelection: Bool = false
  ) async -> GestureRecognitionResult? {
    clearVideoState()
    galleryMediaKind = .photo
    if !keepSampleSelection {
      selectedSample = nil
    }
    activeMediaLabel = label

    let normalized: CGImage
    do {
      normalized = try GestureRecognizerHelper.normalizeImage(image)
    } catch {
      errorMessage = error.localizedDescription
      galleryResult = nil
      return nil
    }
    activeImage = normalized

    guard await loadRecognizer(for: .image) else {
      galleryResult = nil
      return nil
    }

    generation &+= 1
    let currentGeneration = generation
    isRecognizing = true
    errorMessage = nil

    do {
      let result = try await helper.recognize(image: normalized)
      guard currentGeneration == generation else { return nil }
      galleryResult = result
      isRecognizing = false
      return result
    } catch {
      guard currentGeneration == generation else { return nil }
      isRecognizing = false
      errorMessage = error.localizedDescription
      galleryResult = nil
      return nil
    }
  }

  /// Decodes raw JPEG/PNG/HEIC bytes and immediately runs `IMAGE` mode gesture recognition.
  @discardableResult
  public func recognizeImageData(
    _ data: Data,
    label: String = "Photo Library"
  ) async -> GestureRecognitionResult? {
    guard let image = SampleImageIO.decodeUprightCGImage(from: data) else {
      errorMessage = "Unable to decode selected image."
      return nil
    }
    return await recognizeImage(image, label: label)
  }

  /// Analyzes a local video file in `VIDEO` running mode with frame-level hand landmark & gesture
  /// overlays synchronized to playback time.
  @discardableResult
  public func recognizeVideo(
    at url: URL,
    label: String = "Selected Video",
    frameIntervalMs: Int = 200,
    isTemporaryCopy: Bool = false
  ) async -> GestureVideoRecognitionSummary? {
    clearVideoState()
    if isTemporaryCopy {
      ownedTemporaryVideoURL = url
    }
    galleryMediaKind = .video
    selectedSample = nil
    activeImage = nil
    activeVideoURL = url
    activeMediaLabel = label
    galleryResult = nil
    videoSummary = nil
    videoProgressCompleted = 0
    videoProgressTotal = 0

    // Always reload a fresh `.video` instance so timestamps restart cleanly from 0 ms.
    guard await loadRecognizer(for: .video, forceReload: true) else {
      return nil
    }

    generation &+= 1
    let currentGeneration = generation
    isRecognizing = true
    errorMessage = nil

    do {
      let summary = try await helper.recognizeVideo(
        at: url,
        frameIntervalMs: frameIntervalMs
      ) { [weak self] completed, total in
        Task { @MainActor [weak self] in
          guard let self, self.generation == currentGeneration else { return }
          self.videoProgressCompleted = completed
          self.videoProgressTotal = total
        }
      }
      guard currentGeneration == generation else { return nil }
      videoSummary = summary
      videoDurationMs = summary.durationMs
      videoCurrentTimeMs = 0
      galleryResult = summary.result(at: 0)
      isRecognizing = false
      return summary
    } catch is CancellationError {
      isRecognizing = false
      return nil
    } catch {
      guard currentGeneration == generation else { return nil }
      isRecognizing = false
      errorMessage = error.localizedDescription
      return nil
    }
  }

  /// Runs single-frame video recognition directly (for validation harnesses & tests).
  @discardableResult
  public func recognizeVideoFrame(
    _ image: CGImage,
    timestampMs: Int
  ) async -> GestureRecognitionResult? {
    guard await loadRecognizer(for: .video) else {
      return nil
    }
    galleryMediaKind = .photo
    activeImage = image
    do {
      let result = try await helper.recognizeVideoFrame(image: image, timestampMs: timestampMs)
      galleryResult = result
      return result
    } catch {
      errorMessage = error.localizedDescription
      return nil
    }
  }

  // MARK: - Video Playback Sync

  public func updateVideoPlaybackTime(milliseconds: Int) {
    let clamped = max(0, milliseconds)
    videoCurrentTimeMs = clamped
    if let frameResult = videoSummary?.result(at: clamped) {
      galleryResult = frameResult
    }
  }

  // MARK: - Interactive UI Triggers (Immediate Zero-Extra-Click Actions)

  public func triggerSelectSample(_ sample: BundledGestureSample) {
    scheduleWork { [weak self] in
      _ = await self?.selectSample(sample)
    }
  }

  public func triggerPickedImageData(_ data: Data, label: String = "Photo Library") {
    scheduleWork { [weak self] in
      _ = await self?.recognizeImageData(data, label: label)
    }
  }

  public func triggerPickedVideo(at url: URL, label: String = "Photo Library Video") {
    scheduleWork { [weak self] in
      _ = await self?.recognizeVideo(at: url, label: label, isTemporaryCopy: true)
    }
  }

  public func triggerSelectTab(_ tab: GestureWorkspaceTab) {
    guard activeTab != tab else { return }
    scheduleWork { [weak self] in
      await self?.selectTab(tab)
    }
  }

  public func selectTab(_ tab: GestureWorkspaceTab) async {
    guard activeTab != tab else { return }
    activeTab = tab
    errorMessage = nil
    isGpuError = false

    switch tab {
    case .gallery:
      await stopLiveCamera()
      let targetMode: GestureRecognizerRunningMode = galleryMediaKind == .video ? .video : .image
      if activeRunningMode != targetMode || !isReady {
        let loaded = await loadRecognizer(for: targetMode)
        if loaded && galleryResult == nil {
          await reRecognizeActiveContent()
        }
      }
    case .camera:
      await startLiveCamera()
    }
  }

  public func triggerToggleCameraPosition() {
    scheduleWork { [weak self] in
      await self?.toggleCameraPosition()
    }
  }

  public func toggleCameraPosition() async {
    cameraPosition = cameraPosition.toggled
    guard activeTab == .camera else { return }
    guard LiveCameraSessionController.isCameraHardwareAvailable else {
      cameraState = .unavailableOnSimulator
      return
    }
    let outcome = await cameraController.switchCamera(to: cameraPosition)
    cameraState = outcome.state
    cameraPosition = outcome.position
    isVideoMirrored = outcome.isMirrored
  }

  public func triggerUpdateSettings(
    delegate: GestureRecognizerDelegateOption? = nil,
    numHands: Int? = nil,
    minHandDetectionConfidence: Float? = nil,
    minHandPresenceConfidence: Float? = nil,
    minTrackingConfidence: Float? = nil
  ) {
    scheduleWork { [weak self] in
      guard let self else { return }
      let loaded = await self.configure(
        delegate: delegate,
        numHands: numHands,
        minHandDetectionConfidence: minHandDetectionConfidence,
        minHandPresenceConfidence: minHandPresenceConfidence,
        minTrackingConfidence: minTrackingConfidence,
        autoRecognize: self.activeTab == .gallery
      )
      if loaded && self.activeTab == .camera {
        await self.attachLiveStreamConsumer()
        self.cameraController.markFrameComplete()
      }
    }
  }

  public func triggerResetDefaults() {
    triggerUpdateSettings(
      numHands: 2,
      minHandDetectionConfidence: 0.5,
      minHandPresenceConfidence: 0.5,
      minTrackingConfidence: 0.5
    )
  }

  public func triggerSwitchToCpuDelegate() {
    triggerUpdateSettings(delegate: .cpu)
  }

  public func triggerRetry() {
    scheduleWork { [weak self] in
      guard let self else { return }
      if self.activeTab == .camera {
        await self.startLiveCamera()
      } else {
        await self.reRecognizeActiveContent()
      }
    }
  }

  // MARK: - Live Camera Pipeline

  private func startLiveCamera() async {
    liveResult = nil
    guard LiveCameraSessionController.isCameraHardwareAvailable else {
      cameraState = .unavailableOnSimulator
      return
    }

    cameraState = .requestingPermission
    let loaded = await loadRecognizer(for: .liveStream)
    guard loaded else {
      cameraState = .failed(errorMessage ?? "Unable to load live stream recognizer.")
      return
    }

    await attachLiveStreamConsumer()

    let outcome = await cameraController.start(position: cameraPosition)
    cameraState = outcome.state
    cameraPosition = outcome.position
    isVideoMirrored = outcome.isMirrored

    if outcome.state == .running {
      let helperRef = helper
      let cameraControllerRef = cameraController
      cameraController.setFrameHandler { sampleBuffer, timestampMs in
        Task {
          do {
            try await helperRef.recognizeAsync(
              sampleBuffer: sampleBuffer,
              orientation: .up,
              timestampMs: timestampMs
            )
          } catch {
            cameraControllerRef.markFrameComplete()
          }
        }
      }
    } else {
      liveStreamTask?.cancel()
      liveStreamTask = nil
    }
  }

  private func attachLiveStreamConsumer() async {
    liveStreamTask?.cancel()
    liveStreamTask = nil
    let cameraControllerRef = cameraController
    do {
      let stream = try await helper.liveStreamResults()
      liveStreamTask = Task { @MainActor [weak self] in
        for await item in stream {
          defer { cameraControllerRef.markFrameComplete() }
          guard let self, !Task.isCancelled else { break }
          switch item {
          case .success(let result):
            self.liveResult = result
          case .failure(let error):
            self.errorMessage = error.localizedDescription
          }
        }
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func stopLiveCamera() async {
    liveStreamTask?.cancel()
    liveStreamTask = nil
    await cameraController.stop()
    if cameraState == .running || cameraState == .requestingPermission {
      cameraState = .idle
    }
  }

  // MARK: - Internal Helpers

  private func scheduleWork(_ operation: @escaping @MainActor () async -> Void) {
    activeWorkTask?.cancel()
    activeWorkTask = Task { @MainActor in
      await operation()
    }
  }

  private func runDefaultSampleRecognition() async {
    let initialSample = selectedSample ?? .thumbsUp
    _ = await selectSample(initialSample)
  }

  private func reRecognizeActiveContent() async {
    if activeTab == .camera {
      await startLiveCamera()
      return
    }
    switch galleryMediaKind {
    case .photo:
      if let sample = selectedSample {
        _ = await selectSample(sample)
      } else if let image = activeImage {
        _ = await recognizeImage(image, label: activeMediaLabel)
      }
    case .video:
      if let url = activeVideoURL {
        let wasOwned = (ownedTemporaryVideoURL == url)
        ownedTemporaryVideoURL = nil
        _ = await recognizeVideo(at: url, label: activeMediaLabel, isTemporaryCopy: wasOwned)
      }
    }
  }

  private func clearVideoState() {
    videoSummary = nil
    videoProgressCompleted = 0
    videoProgressTotal = 0
    videoCurrentTimeMs = 0
    videoDurationMs = 0
    activeVideoURL = nil

    if let tempURL = ownedTemporaryVideoURL {
      try? FileManager.default.removeItem(at: tempURL)
      ownedTemporaryVideoURL = nil
    }
  }
}
