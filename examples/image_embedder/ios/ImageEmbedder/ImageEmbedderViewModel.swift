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

/// Active workspace tab in the Image Embedder app.
public enum ImageEmbedderTab: String, CaseIterable, Identifiable, Sendable {
  case compare
  case camera

  public var id: String { rawValue }

  public var label: String {
    switch self {
    case .compare: return "Compare"
    case .camera: return "Camera"
    }
  }

  public var systemImage: String {
    switch self {
    case .compare: return "square.split.2x1"
    case .camera: return "camera.viewfinder"
    }
  }
}

/// Camera facing direction for `LIVE_STREAM` mode.
public enum CameraFacing: String, CaseIterable, Identifiable, Sendable {
  case back
  case front

  public var id: String { rawValue }

  public var toggled: CameraFacing {
    self == .back ? .front : .back
  }

  var avPosition: AVCaptureDevice.Position {
    switch self {
    case .back: return .back
    case .front: return .front
    }
  }
}

/// Camera permission and hardware availability state for `LIVE_STREAM` mode.
public enum CameraAuthorizationState: Equatable, Sendable {
  case unavailable
  case notDetermined
  case authorized
  case denied
}

/// A bundled sample photo located under `images/*.jpg` inside the app bundle.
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
  public static let burgerCrop = BundledSamplePhoto(id: "burger_crop", label: "Burger Crop")
  public static let tabbyCat = BundledSamplePhoto(id: "tabby_cat", label: "Tabby Cat")
  public static let cheeseburger = BundledSamplePhoto(id: "cheeseburger", label: "Cheeseburger")
  public static let americanPizza = BundledSamplePhoto(
    id: "american_pizza",
    label: "Pepperoni Pizza"
  )
  public static let italyPizza = BundledSamplePhoto(
    id: "italy_pizza",
    label: "Margherita Pizza"
  )
  public static let coffeeMug = BundledSamplePhoto(id: "coffee_mug", label: "Coffee Mug")
  public static let cuteCat = BundledSamplePhoto(id: "cute_cat", label: "Cute Cat")
  public static let sunnyBeach = BundledSamplePhoto(id: "sunny_beach", label: "Sunny Beach")

  public static let all: [BundledSamplePhoto] = [
    burger,
    burgerCrop,
    tabbyCat,
    cheeseburger,
    americanPizza,
    italyPizza,
    coffeeMug,
    cuteCat,
    sunnyBeach,
  ]
}

/// Mutable state for one of the two visual comparison slots (or the live camera reference).
public struct ImageSlotState: Equatable, Sendable {
  public var samplePhoto: BundledSamplePhoto
  public var customImageData: Data?
  public var customMediaLabel: String?
  public var isVideo: Bool
  public var videoURL: URL?
  public var videoTimestampMs: Int?

  public init(
    samplePhoto: BundledSamplePhoto,
    customImageData: Data? = nil,
    customMediaLabel: String? = nil,
    isVideo: Bool = false,
    videoURL: URL? = nil,
    videoTimestampMs: Int? = nil
  ) {
    self.samplePhoto = samplePhoto
    self.customImageData = customImageData
    self.customMediaLabel = customMediaLabel
    self.isVideo = isVideo
    self.videoURL = videoURL
    self.videoTimestampMs = videoTimestampMs
  }

  public var isUsingCustomMedia: Bool {
    customImageData != nil || videoURL != nil
  }

  public var activeLabel: String {
    customMediaLabel ?? samplePhoto.label
  }

  public var sourceSubtitle: String {
    if isVideo {
      if let ts = videoTimestampMs {
        return String(format: "Video · %.1fs", Double(ts) / 1000.0)
      }
      return "Video frame"
    }
    return isUsingCustomMedia ? "Photo library" : "Bundled sample"
  }

  public func resolvedInput(in bundle: Bundle = .main) -> ImageEmbedderInput? {
    if isVideo, let videoURL {
      return .videoFrame(videoURL, timestampMs: videoTimestampMs ?? 0, label: activeLabel)
    }
    if let customImageData, !customImageData.isEmpty {
      return .imageData(customImageData, label: activeLabel)
    }
    guard let url = samplePhoto.url(in: bundle) else { return nil }
    return .imageURL(url, label: samplePhoto.label)
  }
}

/// Curated visual pair preset for one-tap interactive exploration.
public struct ImagePairPreset: Identifiable, Equatable, Sendable {
  public let id: String
  public let label: String
  public let firstPhoto: BundledSamplePhoto
  public let secondPhoto: BundledSamplePhoto

  public init(
    id: String,
    label: String,
    firstPhoto: BundledSamplePhoto,
    secondPhoto: BundledSamplePhoto
  ) {
    self.id = id
    self.label = label
    self.firstPhoto = firstPhoto
    self.secondPhoto = secondPhoto
  }

  public static let defaults: [ImagePairPreset] = [
    ImagePairPreset(
      id: "crop_match",
      label: "Crop Match",
      firstPhoto: .burger,
      secondPhoto: .burgerCrop
    ),
    ImagePairPreset(
      id: "same_photo",
      label: "Same Photo",
      firstPhoto: .burger,
      secondPhoto: .burger
    ),
    ImagePairPreset(
      id: "different",
      label: "Different",
      firstPhoto: .burger,
      secondPhoto: .tabbyCat
    ),
    ImagePairPreset(
      id: "similar_food",
      label: "Similar Food",
      firstPhoto: .americanPizza,
      secondPhoto: .italyPizza
    ),
    ImagePairPreset(
      id: "two_burgers",
      label: "Two Burgers",
      firstPhoto: .burger,
      secondPhoto: .cheeseburger
    ),
  ]
}

/// Observable MainActor ViewModel driving the MediaPipe Image Embedder sample.
@Observable
@MainActor
public final class ImageEmbedderViewModel {
  public private(set) var selectedTab: ImageEmbedderTab = .compare

  public var slotA: ImageSlotState {
    didSet {
      if oldValue != slotA, !autoCompareOnChanges {
        result = nil
      }
    }
  }

  public var slotB: ImageSlotState {
    didSet {
      if oldValue != slotB, !autoCompareOnChanges {
        result = nil
      }
    }
  }

  public var liveReferenceSlot: ImageSlotState

  public private(set) var selectedModel: ImageEmbedderModelOption
  public private(set) var selectedDelegate: ImageEmbedderDelegateOption
  public private(set) var l2Normalize: Bool
  public private(set) var quantize: Bool

  public private(set) var isModelLoading: Bool = false
  public private(set) var isComparing: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var result: ImageComparisonResult?
  public private(set) var liveResult: ImageComparisonResult?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  public private(set) var cameraAuthorization: CameraAuthorizationState
  public private(set) var cameraFacing: CameraFacing = .back
  public private(set) var isCameraRunning: Bool = false

  private let helper: ImageEmbedderHelper
  private let resourceBundle: Bundle
  private let autoCompareOnInitialLoad: Bool
  private let autoCompareOnChanges: Bool
  private var hasCompletedInitialComparison: Bool = false
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var thumbnailCache: [String: UIImage] = [:]
  private var previewCache: [String: UIImage] = [:]
  private var temporaryVideoURLs: Set<URL> = []

  let cameraController = CameraCaptureController()

  public var captureSession: AVCaptureSession {
    cameraController.session
  }

  public var canSwitchCamera: Bool {
    cameraController.hasBothCameras
  }

  public var isBusy: Bool {
    isModelLoading || isComparing
  }

  public var canCompare: Bool {
    !isModelLoading
      && isReady
      && slotA.resolvedInput(in: resourceBundle) != nil
      && slotB.resolvedInput(in: resourceBundle) != nil
  }

  public var activePresetID: String? {
    guard !slotA.isUsingCustomMedia, !slotB.isUsingCustomMedia else { return nil }
    return ImagePairPreset.defaults.first { preset in
      slotA.samplePhoto == preset.firstPhoto && slotB.samplePhoto == preset.secondPhoto
    }?.id
  }

  public var activeResult: ImageComparisonResult? {
    selectedTab == .camera ? liveResult : result
  }

  public var headerSubtitle: String {
    let dims = activeResult?.dimensions ?? selectedModel.dimensions
    return "\(selectedModel.displayName) · \(dims)d · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(selectedModel.shortName)…")
    }
    if selectedTab == .camera {
      if errorMessage != nil {
        return .failed("Camera embedder error")
      }
      if isCameraRunning {
        return .ready("Live · Comparing")
      }
      return .ready("Camera Ready")
    }
    if isComparing {
      return .loading("Embedding images…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if isReady {
      return .ready("Ready · On-Device")
    }
    return .loading("Initializing…")
  }

  public init(
    model: ImageEmbedderModelOption = .mobilenetV3Small,
    delegate: ImageEmbedderDelegateOption = .cpu,
    l2Normalize: Bool = true,
    quantize: Bool = false,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    autoLoad: Bool = true,
    autoCompareOnInitialLoad: Bool = false,
    autoCompareOnChanges: Bool? = nil
  ) {
    let initialPreset = ImagePairPreset.defaults[0]
    self.slotA = ImageSlotState(samplePhoto: initialPreset.firstPhoto)
    self.slotB = ImageSlotState(samplePhoto: initialPreset.secondPhoto)
    self.liveReferenceSlot = ImageSlotState(samplePhoto: .burger)
    self.selectedModel = model
    self.selectedDelegate = delegate
    self.l2Normalize = l2Normalize
    self.quantize = quantize
    self.helper = ImageEmbedderHelper(locator: locator)
    self.resourceBundle = resourceBundle
    self.autoCompareOnInitialLoad = autoCompareOnInitialLoad
    self.autoCompareOnChanges = autoCompareOnChanges ?? autoCompareOnInitialLoad
    self.cameraAuthorization = Self.currentCameraAuthorizationState()

    if autoLoad {
      scheduleReload()
    }
  }

  // MARK: - Tab & Camera Lifecycle

  public func selectTab(_ tab: ImageEmbedderTab) {
    guard selectedTab != tab else { return }
    selectedTab = tab
    errorMessage = nil
    isGpuError = false

    switch tab {
    case .compare:
      stopCameraSession()
      if isReady {
        scheduleAutoCompare()
      } else {
        scheduleReload()
      }
    case .camera:
      cameraAuthorization = Self.currentCameraAuthorizationState()
      if cameraAuthorization == .authorized {
        startCameraPipeline()
      } else if cameraAuthorization == .notDetermined {
        requestCameraAccess()
      }
    }
  }

  public func onAppear() {
    if selectedTab == .camera {
      cameraAuthorization = Self.currentCameraAuthorizationState()
      if cameraAuthorization == .authorized && !isCameraRunning {
        startCameraPipeline()
      }
    }
  }

  public func onDisappear() {
    if isCameraRunning {
      stopCameraSession()
    }
  }

  public func requestCameraAccess() {
    #if targetEnvironment(simulator)
    cameraAuthorization = .unavailable
    return
    #else
    Task { [weak self] in
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      await MainActor.run {
        guard let self else { return }
        self.cameraAuthorization = granted ? .authorized : .denied
        if granted && self.selectedTab == .camera {
          self.startCameraPipeline()
        }
      }
    }
    #endif
  }

  public func toggleCameraFacing() {
    guard canSwitchCamera else { return }
    cameraFacing = cameraFacing.toggled
    if isCameraRunning {
      cameraController.switchCamera(to: cameraFacing)
    }
  }

  public func selectLiveReferenceSamplePhoto(_ photo: BundledSamplePhoto) {
    liveReferenceSlot = ImageSlotState(samplePhoto: photo)
    updateLiveReferenceIfRunning()
  }

  @discardableResult
  public func setLiveReferenceCustomImageData(
    _ rawData: Data,
    label: String = "Photo Library"
  ) -> Bool {
    guard let normalized = Self.normalizeImageData(rawData) else {
      errorMessage = "Could not decode the selected reference photo."
      return false
    }
    liveReferenceSlot = ImageSlotState(
      samplePhoto: liveReferenceSlot.samplePhoto,
      customImageData: normalized,
      customMediaLabel: label
    )
    errorMessage = nil
    updateLiveReferenceIfRunning()
    return true
  }

  // MARK: - Synchronous UI Actions (Instant Auto-Compare)

  public func applyPreset(_ preset: ImagePairPreset) {
    releaseTemporaryVideo(for: slotA)
    releaseTemporaryVideo(for: slotB)
    slotA = ImageSlotState(samplePhoto: preset.firstPhoto)
    slotB = ImageSlotState(samplePhoto: preset.secondPhoto)
    if !autoCompareOnChanges {
      result = nil
    }
    errorMessage = nil
    scheduleAutoCompare()
  }

  public func selectSlotASamplePhoto(_ photo: BundledSamplePhoto) {
    releaseTemporaryVideo(for: slotA)
    slotA = ImageSlotState(samplePhoto: photo)
    errorMessage = nil
    scheduleAutoCompare()
  }

  public func selectSlotBSamplePhoto(_ photo: BundledSamplePhoto) {
    releaseTemporaryVideo(for: slotB)
    slotB = ImageSlotState(samplePhoto: photo)
    errorMessage = nil
    scheduleAutoCompare()
  }

  @discardableResult
  public func setSlotACustomImageData(_ rawData: Data, label: String = "Photo Library") -> Bool {
    guard let normalized = Self.normalizeImageData(rawData) else {
      errorMessage = "Could not decode the selected photo."
      return false
    }
    releaseTemporaryVideo(for: slotA)
    slotA = ImageSlotState(
      samplePhoto: slotA.samplePhoto,
      customImageData: normalized,
      customMediaLabel: label
    )
    errorMessage = nil
    scheduleAutoCompare()
    return true
  }

  @discardableResult
  public func setSlotBCustomImageData(_ rawData: Data, label: String = "Photo Library") -> Bool {
    guard let normalized = Self.normalizeImageData(rawData) else {
      errorMessage = "Could not decode the selected photo."
      return false
    }
    releaseTemporaryVideo(for: slotB)
    slotB = ImageSlotState(
      samplePhoto: slotB.samplePhoto,
      customImageData: normalized,
      customMediaLabel: label
    )
    errorMessage = nil
    scheduleAutoCompare()
    return true
  }

  public func setSlotAVideo(url: URL, label: String = "Video Frame") async -> Bool {
    await applyVideo(url: url, label: label, isSlotA: true)
  }

  public func setSlotBVideo(url: URL, label: String = "Video Frame") async -> Bool {
    await applyVideo(url: url, label: label, isSlotA: false)
  }

  public func swapInputs() {
    let previousA = slotA
    slotA = slotB
    slotB = previousA
    if !autoCompareOnChanges {
      result = nil
    }
    errorMessage = nil
    scheduleAutoCompare()
  }

  public func selectModel(_ model: ImageEmbedderModelOption) {
    guard selectedModel != model else { return }
    selectedModel = model
    if !model.supportsGpuInUI && selectedDelegate == .gpu {
      selectedDelegate = .cpu
    }
    reloadForCurrentTab()
  }

  public func selectDelegate(_ delegate: ImageEmbedderDelegateOption) {
    guard selectedDelegate != delegate else { return }
    selectedDelegate = delegate
    reloadForCurrentTab()
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      reloadForCurrentTab()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func setL2Normalize(_ enabled: Bool) {
    guard l2Normalize != enabled else { return }
    l2Normalize = enabled
    reloadForCurrentTab()
  }

  public func setQuantize(_ enabled: Bool) {
    guard quantize != enabled else { return }
    quantize = enabled
    reloadForCurrentTab()
  }

  public func retryInitialization() {
    reloadForCurrentTab()
  }

  public func triggerCompare() {
    guard canCompare else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      await self?.compare(allowSuperseding: true)
    }
  }

  // MARK: - Image Previews & Thumbnails

  public func thumbnail(for photo: BundledSamplePhoto) -> UIImage? {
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

  public func displayImage(for slot: ImageSlotState) -> UIImage? {
    if let customImageData = slot.customImageData {
      return UIImage(data: customImageData)
    }
    if let cached = previewCache[slot.samplePhoto.id] {
      return cached
    }
    guard let url = slot.samplePhoto.url(in: resourceBundle) else { return nil }
    let image =
      Self.downsampledImage(at: url, maxPixelSize: 560) ?? UIImage(contentsOfFile: url.path)
    if let image {
      previewCache[slot.samplePhoto.id] = image
    }
    return image
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads the embedder with the current configuration and awaits completion.
  @discardableResult
  public func loadEmbedder(runningMode: ImageEmbedderRunningModeOption = .image) async -> Bool {
    generation &+= 1
    let currentGen = generation
    let model = selectedModel
    let delegate = selectedDelegate
    let normalize = l2Normalize
    let shouldQuantize = quantize

    isModelLoading = true
    isComparing = false
    isReady = false
    errorMessage = nil
    isGpuError = false

    do {
      let loadMs = try await helper.load(
        model: model,
        delegate: delegate,
        runningMode: runningMode,
        l2Normalize: normalize,
        quantize: shouldQuantize
      )
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      return true
    } catch let error as ImageEmbedderError {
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

  /// Updates configuration fields in a single batch and reloads the embedder once.
  @discardableResult
  public func configure(
    model: ImageEmbedderModelOption? = nil,
    delegate: ImageEmbedderDelegateOption? = nil,
    l2Normalize: Bool? = nil,
    quantize: Bool? = nil,
    runningMode: ImageEmbedderRunningModeOption = .image
  ) async -> Bool {
    activeTask?.cancel()
    if let model { selectedModel = model }
    if let delegate { selectedDelegate = delegate }
    if let l2Normalize { self.l2Normalize = l2Normalize }
    if let quantize { self.quantize = quantize }
    result = nil
    return await loadEmbedder(runningMode: runningMode)
  }

  /// Runs similarity comparison on the current `slotA` and `slotB` and awaits completion.
  @discardableResult
  public func compare(allowSuperseding: Bool = false) async -> ImageComparisonResult? {
    guard isReady, !isModelLoading, (allowSuperseding || !isComparing),
      let firstInput = slotA.resolvedInput(in: resourceBundle),
      let secondInput = slotB.resolvedInput(in: resourceBundle)
    else {
      return nil
    }
    return await compare(firstInput, secondInput, allowSuperseding: allowSuperseding)
  }

  /// Runs similarity comparison on explicit visual inputs and awaits completion.
  @discardableResult
  public func compare(
    _ firstInput: ImageEmbedderInput,
    _ secondInput: ImageEmbedderInput,
    allowSuperseding: Bool = false
  ) async -> ImageComparisonResult? {
    guard isReady, !isModelLoading, (allowSuperseding || !isComparing) else { return nil }
    generation &+= 1
    let currentGen = generation

    isComparing = true
    errorMessage = nil
    isGpuError = false

    do {
      guard !Task.isCancelled else {
        if generation == currentGen { isComparing = false }
        return nil
      }
      let comparison = try await helper.compare(firstInput, secondInput)
      guard generation == currentGen else { return nil }
      isComparing = false
      result = comparison
      return comparison
    } catch let error as ImageEmbedderError {
      guard generation == currentGen else { return nil }
      isComparing = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isComparing = false
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  /// Compares two frames in `VIDEO` running mode and awaits completion.
  @discardableResult
  public func compareVideoPair(
    firstImage: UIImage,
    secondImage: UIImage
  ) async -> ImageComparisonResult? {
    guard isReady, !isModelLoading else { return nil }
    generation &+= 1
    let currentGen = generation

    isComparing = true
    errorMessage = nil
    isGpuError = false

    do {
      let comparison = try await helper.compareVideoPair(
        firstImage: firstImage,
        secondImage: secondImage
      )
      guard generation == currentGen else { return nil }
      isComparing = false
      result = comparison
      return comparison
    } catch let error as ImageEmbedderError {
      guard generation == currentGen else { return nil }
      isComparing = false
      errorMessage = error.localizedDescription
      isGpuError = error.isGpuError
      return nil
    } catch {
      guard generation == currentGen else { return nil }
      isComparing = false
      errorMessage = error.localizedDescription
      isGpuError = false
      return nil
    }
  }

  // MARK: - Private Pipeline Helpers

  private func applyVideo(url: URL, label: String, isSlotA: Bool) async -> Bool {
    do {
      let frame = try await ImageEmbedderHelper.extractRepresentativeVideoFrame(from: url)
      temporaryVideoURLs.insert(url)
      let currentSample = isSlotA ? slotA.samplePhoto : slotB.samplePhoto
      let updatedSlot = ImageSlotState(
        samplePhoto: currentSample,
        customImageData: frame.imageData,
        customMediaLabel: label,
        isVideo: true,
        videoURL: url,
        videoTimestampMs: frame.timestampMs
      )
      if isSlotA {
        releaseTemporaryVideo(for: slotA)
        slotA = updatedSlot
      } else {
        releaseTemporaryVideo(for: slotB)
        slotB = updatedSlot
      }
      errorMessage = nil
      scheduleAutoCompare()
      return true
    } catch {
      try? FileManager.default.removeItem(at: url)
      errorMessage = error.localizedDescription
      return false
    }
  }

  private func releaseTemporaryVideo(for slot: ImageSlotState) {
    guard let url = slot.videoURL, temporaryVideoURLs.contains(url) else { return }
    temporaryVideoURLs.remove(url)
    try? FileManager.default.removeItem(at: url)
  }

  private func reloadForCurrentTab() {
    if selectedTab == .camera {
      stopCameraSession()
      if cameraAuthorization == .authorized {
        startCameraPipeline()
      }
    } else {
      if !autoCompareOnChanges {
        result = nil
      }
      scheduleReload()
    }
  }

  private func scheduleAutoCompare() {
    guard autoCompareOnChanges, selectedTab == .compare, isReady, !isModelLoading else { return }
    guard
      slotA.resolvedInput(in: resourceBundle) != nil,
      slotB.resolvedInput(in: resourceBundle) != nil
    else {
      return
    }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      await self?.compare(allowSuperseding: true)
    }
  }

  private func scheduleReload() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadEmbedder()
      let shouldAutoCompare =
        self.autoCompareOnChanges
        || (self.autoCompareOnInitialLoad && !self.hasCompletedInitialComparison)
      if loaded && shouldAutoCompare && self.selectedTab == .compare {
        self.hasCompletedInitialComparison = true
        _ = await self.compare(allowSuperseding: true)
      }
    }
  }

  private func startCameraPipeline() {
    guard cameraAuthorization == .authorized else { return }
    guard let refImage = resolveUIImage(for: liveReferenceSlot) else {
      errorMessage = "Could not load the reference photo for live comparison."
      return
    }

    activeTask?.cancel()
    let model = selectedModel
    let delegate = selectedDelegate
    let normalize = l2Normalize
    let shouldQuantize = quantize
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
          l2Normalize: normalize,
          quantize: shouldQuantize,
          referenceImage: refImage
        ) { [weak self] event in
          Task { @MainActor [weak self] in
            guard let self, self.selectedTab == .camera, self.generation == currentGen else {
              return
            }
            switch event {
            case .comparison(let comparison):
              self.liveResult = comparison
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
      } catch let error as ImageEmbedderError {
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

  private func updateLiveReferenceIfRunning() {
    guard selectedTab == .camera, isCameraRunning else { return }
    guard let refImage = resolveUIImage(for: liveReferenceSlot) else { return }
    let helperRef = helper
    Task { [weak self] in
      do {
        try await helperRef.updateLiveReference(image: refImage)
      } catch {
        await MainActor.run {
          self?.errorMessage = error.localizedDescription
        }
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

  private func resolveUIImage(for slot: ImageSlotState) -> UIImage? {
    if let data = slot.customImageData {
      return UIImage(data: data)
    }
    guard let url = slot.samplePhoto.url(in: resourceBundle) else { return nil }
    return UIImage(contentsOfFile: url.path)
  }

  // MARK: - Static Utilities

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

  /// Normalizes picked photo data (including HEIC or rotated camera photos) to an up-oriented JPEG
  /// bounded at `maxDimension` pixels so preview rendering and MediaPipe embedding stay fast.
  public static func normalizeImageData(_ rawData: Data, maxDimension: CGFloat = 1024) -> Data? {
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
    let rendered = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    return rendered.jpegData(compressionQuality: 0.9)
  }
}

// MARK: - Live Camera Capture Controller

/// Lightweight Swift 6 `AVCaptureSession` controller delivering BGRA camera frames off the main
/// thread for `LIVE_STREAM` image embedding.
final class CameraCaptureController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  let session = AVCaptureSession()

  private let sessionQueue = DispatchQueue(label: "com.google.mediapipe.imageembedder.camera")
  private let outputQueue = DispatchQueue(label: "com.google.mediapipe.imageembedder.camera.output")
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
