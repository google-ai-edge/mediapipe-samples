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
import CoreMedia
import Foundation
import MediaPipeSampleUI
import Observation
import UIKit

/// Active workspace mode in the Face Landmarker app.
public enum FaceLandmarkerSourceMode: String, CaseIterable, Identifiable, Sendable {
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
    case .gallery: return "photo.on.rectangle.angled"
    case .camera: return "camera.fill"
    }
  }
}

/// Bundled portrait photos under `FaceLandmarker/images/`.
public enum BundledFaceSample: String, CaseIterable, Identifiable, Sendable {
  case smilingPortrait = "portrait_smile"
  case studioPortrait = "studio_portrait"
  case twoFaces = "two_faces"

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .smilingPortrait: return "Smile"
    case .studioPortrait: return "Studio"
    case .twoFaces: return "Duo"
    }
  }

  public var caption: String {
    switch self {
    case .smilingPortrait: return "Smiling portrait"
    case .studioPortrait: return "Studio portrait"
    case .twoFaces: return "Two portraits"
    }
  }

  public var filename: String { "\(rawValue).jpg" }

  public func loadImage(in bundle: Bundle = .main) -> UIImage? {
    if let url = bundle.url(forResource: rawValue, withExtension: "jpg", subdirectory: "images"),
      let image = UIImage(contentsOfFile: url.path)
    {
      return FaceLandmarkerHelper.normalizedUpImage(image)
    }
    if let url = bundle.url(forResource: rawValue, withExtension: "jpg"),
      let image = UIImage(contentsOfFile: url.path)
    {
      return FaceLandmarkerHelper.normalizedUpImage(image)
    }
    return nil
  }
}

/// Live camera availability and authorization status.
public enum CameraFeedStatus: Equatable, Sendable {
  case idle
  case unavailableOnSimulator
  case requestingPermission
  case permissionDenied
  case running
  case failed(String)
}

/// Observable MainActor state container driving the Face Landmarker UI and validation harnesses.
@Observable
@MainActor
public final class FaceLandmarkerViewModel {
  /// Whether GPU (Metal) is exposed as a user-selectable option in the Settings sheet.
  /// Verified across IMAGE, VIDEO, LIVE_STREAM, and multi-face real-model tests on iOS.
  public static let supportsGpuDelegateInUI = true

  // MARK: - Workspace State

  public var selectedSource: FaceLandmarkerSourceMode = .gallery
  public var selectedSample: BundledFaceSample? = .smilingPortrait
  public var currentImage: UIImage?
  public var currentMediaLabel: String = BundledFaceSample.smilingPortrait.caption
  public var isUsingCustomMedia = false

  public var currentVideoURL: URL?
  public var videoOutput: FaceLandmarkerVideoOutput?
  public var videoProcessingProgress: Double?
  public var activeVideoFrameIndex: Int = 0

  public var result: FaceLandmarkerOutput?
  public var selectedFaceIndex: Int = 0

  // MARK: - Visualization Overlay Toggles

  public var showTesselation = true
  public var showContours = true
  public var showIrises = true

  // MARK: - Inference Configuration (Spec-Aligned Defaults)

  public var numFaces: Int = 1
  public var minFaceDetectionConfidence: Float = 0.5
  public var minFacePresenceConfidence: Float = 0.5
  public var minTrackingConfidence: Float = 0.5
  public var outputFaceBlendshapes: Bool = true
  public var outputFacialTransformationMatrixes: Bool = true
  public var selectedDelegate: FaceLandmarkerDelegateOption = .cpu

  // MARK: - Runtime & Diagnostics

  public private(set) var activeRunningMode: FaceLandmarkerRunningMode = .image
  public private(set) var isModelLoading = false
  public private(set) var isRunningInference = false
  public private(set) var isReady = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError = false

  // MARK: - Live Camera State

  public private(set) var cameraPosition: AVCaptureDevice.Position = .front
  public private(set) var cameraStatus: CameraFeedStatus = .idle
  public private(set) var cameraSession: AVCaptureSession?

  // MARK: - Private Internals

  private let helper: FaceLandmarkerHelper
  private let autoDetectOnInitialLoad: Bool
  private let resourceBundle: Bundle
  private var hasStartedInitialLoad = false
  private var sampleImageCache: [BundledFaceSample: UIImage] = [:]
  private var pendingWorkTask: Task<Void, Never>?
  private var cameraController: LiveCameraController?

  public init(
    autoDetectOnInitialLoad: Bool = false,
    modelLocator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main
  ) {
    self.helper = FaceLandmarkerHelper(modelLocator: modelLocator)
    self.autoDetectOnInitialLoad = autoDetectOnInitialLoad
    self.resourceBundle = resourceBundle

    let defaultSample = BundledFaceSample.smilingPortrait
    if let initialImage = defaultSample.loadImage(in: resourceBundle) {
      sampleImageCache[defaultSample] = initialImage
      currentImage = initialImage
    }
  }

  // MARK: - Derived UI State

  public var configuration: FaceLandmarkerConfiguration {
    FaceLandmarkerConfiguration(
      runningMode: activeRunningMode,
      numFaces: numFaces,
      minFaceDetectionConfidence: minFaceDetectionConfidence,
      minFacePresenceConfidence: minFacePresenceConfidence,
      minTrackingConfidence: minTrackingConfidence,
      outputFaceBlendshapes: outputFaceBlendshapes,
      outputFacialTransformationMatrixes: outputFacialTransformationMatrixes,
      delegate: selectedDelegate
    )
  }

  public var headerSubtitle: String {
    let faceLimit = numFaces == 1 ? "Max 1 face" : "Max \(numFaces) faces"
    if outputFaceBlendshapes {
      return "478 landmarks · 52 blendshapes"
    }
    return "478 landmarks · \(faceLimit)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading Face Landmarker…")
    }
    if let videoProcessingProgress {
      let pct = Int((videoProcessingProgress * 100).rounded())
      return .loading("Processing video (\(pct)%)…")
    }
    if errorMessage != nil {
      return .failed("Attention required")
    }
    if isRunningInference {
      return .loading("Detecting landmarks…")
    }
    if isReady {
      if selectedSource == .camera {
        return .ready("Live stream ready")
      }
      if let faces = result?.faces {
        if faces.isEmpty {
          return .ready("Ready · No faces")
        }
        return .ready(faces.count == 1 ? "1 face detected" : "\(faces.count) faces detected")
      }
      return .ready("Ready · On-device")
    }
    return .loading("Initializing…")
  }

  public var activeFace: DetectedFace? {
    guard let faces = result?.faces, !faces.isEmpty else { return nil }
    let clampedIndex = min(max(selectedFaceIndex, 0), faces.count - 1)
    return faces[clampedIndex]
  }

  public var isBusy: Bool {
    isModelLoading || isRunningInference || videoProcessingProgress != nil
  }

  public func thumbnail(for sample: BundledFaceSample) -> UIImage? {
    if let cached = sampleImageCache[sample] {
      return cached
    }
    if let loaded = sample.loadImage(in: resourceBundle) {
      sampleImageCache[sample] = loaded
      return loaded
    }
    return nil
  }

  // MARK: - Lifecycle

  /// Invoked from the SwiftUI `.task` modifier on first appearance.
  public func startInitialLoadIfNeeded() async {
    guard autoDetectOnInitialLoad, !hasStartedInitialLoad else { return }
    hasStartedInitialLoad = true
    await loadLandmarker(runningMode: .image)
    if isReady, currentImage != nil {
      await detectCurrentImage()
    }
  }

  /// Stops camera capture when the view disappears.
  public func stopLiveCamera() {
    cameraController?.stop()
    cameraController = nil
    cameraSession = nil
    if cameraStatus == .running {
      cameraStatus = .idle
    }
  }

  // MARK: - Awaitable Programmatic Operations (Tests & Validation Harness)

  /// Loads the Face Landmarker model for the requested running mode.
  public func loadLandmarker(runningMode: FaceLandmarkerRunningMode = .image) async {
    activeRunningMode = runningMode
    isModelLoading = true
    isReady = false
    errorMessage = nil
    isGpuError = false

    let config = configuration
    var liveHandler: (@Sendable (Result<FaceLandmarkerOutput, Error>) -> Void)?
    if runningMode == .liveStream {
      liveHandler = { [weak self] outcome in
        Task { @MainActor [weak self] in
          self?.handleLiveStreamOutcome(outcome)
        }
      }
    }

    do {
      let loadMs = try await helper.load(
        configuration: config,
        liveStreamHandler: liveHandler
      )
      modelLoadTimeMs = loadMs
      isReady = true
    } catch {
      isReady = false
      errorMessage = error.localizedDescription
      isGpuError = config.delegate == .gpu
    }

    isModelLoading = false
  }

  /// Updates any subset of options and reloads the underlying MediaPipe task.
  public func configure(
    numFaces: Int? = nil,
    minFaceDetectionConfidence: Float? = nil,
    minFacePresenceConfidence: Float? = nil,
    minTrackingConfidence: Float? = nil,
    outputFaceBlendshapes: Bool? = nil,
    outputFacialTransformationMatrixes: Bool? = nil,
    delegate: FaceLandmarkerDelegateOption? = nil,
    runningMode: FaceLandmarkerRunningMode? = nil
  ) async {
    if let numFaces {
      self.numFaces = min(max(numFaces, 1), 5)
    }
    if let minFaceDetectionConfidence {
      self.minFaceDetectionConfidence = min(max(minFaceDetectionConfidence, 0.05), 0.95)
    }
    if let minFacePresenceConfidence {
      self.minFacePresenceConfidence = min(max(minFacePresenceConfidence, 0.05), 0.95)
    }
    if let minTrackingConfidence {
      self.minTrackingConfidence = min(max(minTrackingConfidence, 0.05), 0.95)
    }
    if let outputFaceBlendshapes {
      self.outputFaceBlendshapes = outputFaceBlendshapes
    }
    if let outputFacialTransformationMatrixes {
      self.outputFacialTransformationMatrixes = outputFacialTransformationMatrixes
    }
    if let delegate {
      self.selectedDelegate = delegate
    }
    let targetMode = runningMode ?? activeRunningMode
    await loadLandmarker(runningMode: targetMode)
  }

  /// Runs single-image inference on an explicit `UIImage`.
  @discardableResult
  public func detect(image: UIImage) async -> FaceLandmarkerOutput? {
    if !isReady || activeRunningMode != .image {
      await loadLandmarker(runningMode: .image)
      guard isReady else { return nil }
    }

    isRunningInference = true
    errorMessage = nil
    isGpuError = false

    let normalized = FaceLandmarkerHelper.normalizedUpImage(image)
    do {
      let output = try await helper.detect(image: normalized)
      applyResult(output)
      isRunningInference = false
      return output
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
      isRunningInference = false
      return nil
    }
  }

  /// Runs `.video` mode inference on a single video frame with a monotonic timestamp.
  @discardableResult
  public func detectVideoFrame(image: UIImage, timestampMs: Int) async -> FaceLandmarkerOutput? {
    if !isReady || activeRunningMode != .video {
      await loadLandmarker(runningMode: .video)
      guard isReady else { return nil }
    }

    isRunningInference = true
    errorMessage = nil
    isGpuError = false

    let normalized = FaceLandmarkerHelper.normalizedUpImage(image)
    do {
      let output = try await helper.detectVideoFrame(image: normalized, timestampMs: timestampMs)
      applyResult(output)
      isRunningInference = false
      return output
    } catch {
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
      isRunningInference = false
      return nil
    }
  }

  /// Runs inference on the currently selected gallery image.
  public func detectCurrentImage() async {
    guard let image = currentImage else { return }
    _ = await detect(image: image)
  }

  // MARK: - User Actions (Instant Zero-Click Reactivity)

  public func selectSource(_ source: FaceLandmarkerSourceMode) {
    guard selectedSource != source else { return }
    pendingWorkTask?.cancel()
    selectedSource = source
    errorMessage = nil

    switch source {
    case .gallery:
      stopLiveCamera()
      pendingWorkTask = Task { [weak self] in
        guard let self else { return }
        if let videoURL = self.currentVideoURL {
          await self.processVideo(at: videoURL)
        } else {
          await self.loadLandmarker(runningMode: .image)
          if self.isReady {
            await self.detectCurrentImage()
          }
        }
      }

    case .camera:
      result = nil
      selectedFaceIndex = 0
      pendingWorkTask = Task { [weak self] in
        guard let self else { return }
        await self.startLiveCamera()
      }
    }
  }

  public func selectSample(_ sample: BundledFaceSample) {
    pendingWorkTask?.cancel()
    currentVideoURL = nil
    videoOutput = nil
    videoProcessingProgress = nil
    activeVideoFrameIndex = 0

    selectedSample = sample
    currentMediaLabel = sample.caption
    isUsingCustomMedia = false
    currentImage = thumbnail(for: sample)

    pendingWorkTask = Task { [weak self] in
      guard let self else { return }
      await self.detectCurrentImage()
    }
  }

  @discardableResult
  public func setCustomImageData(_ data: Data) -> Bool {
    guard let rawImage = UIImage(data: data) else {
      errorMessage = "Could not decode the selected photo."
      return false
    }
    pendingWorkTask?.cancel()
    currentVideoURL = nil
    videoOutput = nil
    videoProcessingProgress = nil
    activeVideoFrameIndex = 0

    let normalized = FaceLandmarkerHelper.normalizedUpImage(rawImage)
    selectedSample = nil
    isUsingCustomMedia = true
    currentMediaLabel = "Photo library"
    currentImage = normalized

    pendingWorkTask = Task { [weak self] in
      guard let self else { return }
      await self.detectCurrentImage()
    }
    return true
  }

  public func setCustomVideoURL(_ url: URL) {
    pendingWorkTask?.cancel()
    selectedSample = nil
    isUsingCustomMedia = true
    currentMediaLabel = "Video library"
    currentVideoURL = url
    videoOutput = nil
    activeVideoFrameIndex = 0
    result = nil

    pendingWorkTask = Task { [weak self] in
      guard let self else { return }
      await self.processVideo(at: url)
    }
  }

  public func updateVideoPlaybackTime(_ seconds: Double) {
    guard let videoOutput, !videoOutput.frameResults.isEmpty else { return }
    let index = min(
      max(Int((seconds * 1_000.0) / Double(videoOutput.intervalMs)), 0),
      videoOutput.frameResults.count - 1
    )
    if index != activeVideoFrameIndex || result != videoOutput.frameResults[index] {
      activeVideoFrameIndex = index
      applyResult(videoOutput.frameResults[index])
    }
  }

  // MARK: - Reactive Settings Updaters

  public func setNumFaces(_ value: Int) {
    let clamped = min(max(value, 1), 5)
    guard clamped != numFaces else { return }
    numFaces = clamped
    scheduleReconfigureAndRedetect(debounceMs: 0)
  }

  public func setMinFaceDetectionConfidence(_ value: Float) {
    let rounded = (value * 20).rounded() / 20
    guard abs(rounded - minFaceDetectionConfidence) > 0.001 else { return }
    minFaceDetectionConfidence = rounded
    scheduleReconfigureAndRedetect(debounceMs: 120)
  }

  public func setMinFacePresenceConfidence(_ value: Float) {
    let rounded = (value * 20).rounded() / 20
    guard abs(rounded - minFacePresenceConfidence) > 0.001 else { return }
    minFacePresenceConfidence = rounded
    scheduleReconfigureAndRedetect(debounceMs: 120)
  }

  public func setMinTrackingConfidence(_ value: Float) {
    let rounded = (value * 20).rounded() / 20
    guard abs(rounded - minTrackingConfidence) > 0.001 else { return }
    minTrackingConfidence = rounded
    scheduleReconfigureAndRedetect(debounceMs: 120)
  }

  public func setOutputFaceBlendshapes(_ enabled: Bool) {
    guard enabled != outputFaceBlendshapes else { return }
    outputFaceBlendshapes = enabled
    scheduleReconfigureAndRedetect(debounceMs: 0)
  }

  public func setOutputFacialTransformationMatrixes(_ enabled: Bool) {
    guard enabled != outputFacialTransformationMatrixes else { return }
    outputFacialTransformationMatrixes = enabled
    scheduleReconfigureAndRedetect(debounceMs: 0)
  }

  public func selectDelegate(_ delegate: FaceLandmarkerDelegateOption) {
    guard delegate != selectedDelegate else { return }
    selectedDelegate = delegate
    scheduleReconfigureAndRedetect(debounceMs: 0)
  }

  public func switchToCpuDelegate() {
    selectedDelegate = .cpu
    scheduleReconfigureAndRedetect(debounceMs: 0)
  }

  public func retryInitialization() {
    scheduleReconfigureAndRedetect(debounceMs: 0)
  }

  public func toggleCameraPosition() {
    cameraPosition = (cameraPosition == .front) ? .back : .front
    guard selectedSource == .camera else { return }
    pendingWorkTask?.cancel()
    pendingWorkTask = Task { [weak self] in
      guard let self else { return }
      await self.startLiveCamera()
    }
  }

  // MARK: - Private Workflows

  private func scheduleReconfigureAndRedetect(debounceMs: UInt64) {
    pendingWorkTask?.cancel()
    pendingWorkTask = Task { [weak self] in
      if debounceMs > 0 {
        try? await Task.sleep(for: .milliseconds(debounceMs))
      }
      guard let self, !Task.isCancelled else { return }
      switch self.selectedSource {
      case .gallery:
        if let videoURL = self.currentVideoURL {
          await self.processVideo(at: videoURL)
        } else {
          await self.loadLandmarker(runningMode: .image)
          if self.isReady, !Task.isCancelled {
            await self.detectCurrentImage()
          }
        }
      case .camera:
        await self.loadLandmarker(runningMode: .liveStream)
      }
    }
  }

  /// Runs `.video` face landmarking across sampled frames of the video at `url`.
  @discardableResult
  public func detectVideo(
    at url: URL,
    intervalMs: Int = 150
  ) async -> FaceLandmarkerVideoOutput? {
    currentVideoURL = url
    currentImage = nil
    videoOutput = nil
    result = nil
    await loadLandmarker(runningMode: .video)
    guard isReady else { return nil }

    videoProcessingProgress = 0.0
    errorMessage = nil
    do {
      let output = try await helper.detectVideo(at: url, intervalMs: intervalMs) { [weak self] done, total in
        let fraction = total > 0 ? Double(done) / Double(total) : 1.0
        Task { @MainActor [weak self] in
          self?.videoProcessingProgress = fraction
        }
      }
      videoOutput = output
      videoProcessingProgress = nil
      activeVideoFrameIndex = 0
      if let first = output.frameResults.first {
        applyResult(first)
      }
      return output
    } catch is CancellationError {
      videoProcessingProgress = nil
      return nil
    } catch {
      videoProcessingProgress = nil
      errorMessage = error.localizedDescription
      return nil
    }
  }

  private func processVideo(at url: URL) async {
    _ = await detectVideo(at: url)
  }

  private func startLiveCamera() async {
    #if targetEnvironment(simulator)
    cameraStatus = .unavailableOnSimulator
    cameraSession = nil
    return
    #else
    let authStatus = AVCaptureDevice.authorizationStatus(for: .video)
    switch authStatus {
    case .authorized:
      break
    case .notDetermined:
      cameraStatus = .requestingPermission
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      guard granted else {
        cameraStatus = .permissionDenied
        return
      }
    case .denied, .restricted:
      cameraStatus = .permissionDenied
      return
    @unknown default:
      cameraStatus = .permissionDenied
      return
    }

    await loadLandmarker(runningMode: .liveStream)
    guard isReady else { return }

    stopLiveCamera()
    let helperRef = self.helper
    let controller = LiveCameraController(position: cameraPosition) { frame in
      let _ = Task {
        try? await helperRef.detectLiveStream(frame: frame)
      }
    }

    do {
      let session = try await controller.start()
      cameraController = controller
      cameraSession = session
      cameraStatus = .running
    } catch {
      cameraStatus = .failed(error.localizedDescription)
      errorMessage = error.localizedDescription
    }
    #endif
  }

  private func handleLiveStreamOutcome(_ outcome: Result<FaceLandmarkerOutput, Error>) {
    guard selectedSource == .camera else { return }
    switch outcome {
    case .success(let output):
      applyResult(output)
    case .failure(let error):
      errorMessage = error.localizedDescription
      isGpuError = selectedDelegate == .gpu
    }
  }

  private func applyResult(_ output: FaceLandmarkerOutput) {
    result = output
    if selectedFaceIndex >= output.faces.count {
      selectedFaceIndex = 0
    }
  }
}

// MARK: - Live Camera Capture Controller

private final class LiveCameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  private let position: AVCaptureDevice.Position
  private let onFrame: @Sendable (LiveCameraFrame) -> Void
  private let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "com.google.mediapipe.facelandmarker.camera.session")
  private let outputQueue = DispatchQueue(label: "com.google.mediapipe.facelandmarker.camera.frames")
  private let timestampLock = NSLock()
  private var lastTimestampMs = 0

  init(
    position: AVCaptureDevice.Position,
    onFrame: @escaping @Sendable (LiveCameraFrame) -> Void
  ) {
    self.position = position
    self.onFrame = onFrame
    super.init()
  }

  func start() async throws -> AVCaptureSession {
    try await withCheckedThrowingContinuation { continuation in
      sessionQueue.async {
        do {
          try self.configureSession()
          self.session.startRunning()
          continuation.resume(returning: self.session)
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }

  func stop() {
    sessionQueue.async {
      if self.session.isRunning {
        self.session.stopRunning()
      }
    }
  }

  private func configureSession() throws {
    session.beginConfiguration()
    defer { session.commitConfiguration() }

    session.sessionPreset = .high

    guard
      let device = AVCaptureDevice.default(
        .builtInWideAngleCamera,
        for: .video,
        position: position
      )
    else {
      throw FaceLandmarkerError.inferenceFailed("Camera device is unavailable.")
    }

    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input) else {
      throw FaceLandmarkerError.inferenceFailed("Unable to attach camera input to capture session.")
    }
    session.addInput(input)

    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [
      String(kCVPixelBufferPixelFormatTypeKey): kCVPixelFormatType_32BGRA
    ]
    output.setSampleBufferDelegate(self, queue: outputQueue)

    guard session.canAddOutput(output) else {
      throw FaceLandmarkerError.inferenceFailed("Unable to attach video output to capture session.")
    }
    session.addOutput(output)

    if let connection = output.connection(with: .video) {
      if connection.isVideoRotationAngleSupported(90) {
        connection.videoRotationAngle = 90
      }
      if connection.isVideoMirroringSupported {
        connection.isVideoMirrored = (position == .front)
      }
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let width = CVPixelBufferGetWidth(pixelBuffer)
    let height = CVPixelBufferGetHeight(pixelBuffer)

    let nowMs = Int(Date().timeIntervalSince1970 * 1_000.0)
    timestampLock.lock()
    let timestampMs = max(nowMs, lastTimestampMs + 1)
    lastTimestampMs = timestampMs
    timestampLock.unlock()

    let frame = LiveCameraFrame(
      sampleBuffer: sampleBuffer,
      orientation: .up,
      imageSize: CGSize(width: width, height: height),
      timestampMs: timestampMs
    )
    onFrame(frame)
  }
}
