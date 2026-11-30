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

import Foundation
import ImageIO
import MediaPipeSampleUI
import Observation
import UIKit

/// A bundled sample photo located under `images/*.jpg` inside the app bundle.
public struct BundledSamplePhoto: Identifiable, Equatable, Hashable, Sendable {
  public let id: String
  public let label: String
  public let resourceName: String
  public let fileExtension: String
  public let subdirectory: String

  /// Spec-compatible record ID matching the image filename (e.g. `"cute_cat.jpg"`).
  public var recordId: String {
    "\(resourceName).\(fileExtension)"
  }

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

  public static let cuteCat = BundledSamplePhoto(id: "cute_cat", label: "Cute Cat")
  public static let coffeeMug = BundledSamplePhoto(id: "coffee_mug", label: "Coffee Mug")
  public static let snowyMountain = BundledSamplePhoto(id: "snowy_mountain", label: "Snowy Mountain")
  public static let sunnyBeach = BundledSamplePhoto(id: "sunny_beach", label: "Sunny Beach")
  public static let fastCar = BundledSamplePhoto(id: "fast_car", label: "Fast Car")
  public static let redApple = BundledSamplePhoto(id: "red_apple", label: "Red Apple")
  public static let openBook = BundledSamplePhoto(id: "open_book", label: "Open Book")
  public static let greenTree = BundledSamplePhoto(id: "green_tree", label: "Green Tree")
  public static let yellowBanana = BundledSamplePhoto(id: "yellow_banana", label: "Yellow Banana")
  public static let blueSky = BundledSamplePhoto(id: "blue_sky", label: "Blue Sky")

  public static let all: [BundledSamplePhoto] = [
    cuteCat,
    coffeeMug,
    snowyMountain,
    sunnyBeach,
    fastCar,
    redApple,
    openBook,
    greenTree,
    yellowBanana,
    blueSky,
  ]
}

/// A bundled text note indexed alongside photos to demonstrate multimodal retrieval.
public struct BundledSampleNote: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let text: String

  public init(id: String, title: String, text: String) {
    self.id = id
    self.title = title
    self.text = text
  }

  public static let defaults: [BundledSampleNote] = [
    BundledSampleNote(
      id: "document 1",
      title: "Tax Filing Note",
      text: "The quarterly tax filing deadline is next Tuesday."
    ),
    BundledSampleNote(
      id: "document 2",
      title: "Cake Baking Note",
      text: "Whisk the eggs, then fold in the flour and the melted butter."
    ),
  ]
}

/// Curated quick-search query preset for one-tap interactive exploration.
public struct SemanticQueryPreset: Identifiable, Equatable, Sendable {
  public let id: String
  public let label: String
  public let query: String

  public init(id: String, label: String, query: String) {
    self.id = id
    self.label = label
    self.query = query
  }

  public static let defaults: [SemanticQueryPreset] = [
    SemanticQueryPreset(id: "pet", label: "Cute Pet", query: "a cute pet"),
    SemanticQueryPreset(id: "beverage", label: "Warm Drink", query: "warm beverage"),
    SemanticQueryPreset(id: "mountain", label: "Mountain", query: "mountain peak"),
    SemanticQueryPreset(id: "beach", label: "Beach", query: "beach vacation"),
    SemanticQueryPreset(id: "taxes", label: "Taxes", query: "when are my taxes due?"),
    SemanticQueryPreset(id: "baking", label: "Cake Recipe", query: "how do I bake a cake?"),
    SemanticQueryPreset(id: "car", label: "Sports Car", query: "a fast sports car"),
  ]
}

/// Observable MainActor ViewModel driving the MediaPipe Semantic Retriever sample.
@Observable
@MainActor
public final class SemanticRetrieverViewModel {
  public static let topKOptions: [Int] = [1, 3, 5, 10]
  public static let minSimilarityRange: ClosedRange<Double> = 0.0...0.8

  public var queryText: String

  public private(set) var selectedDelegate: SemanticRetrieverDelegateOption
  public private(set) var topK: Int
  public private(set) var minSimilarity: Double

  public private(set) var isModelLoading: Bool = false
  public private(set) var isIndexing: Bool = false
  public private(set) var isSearching: Bool = false
  public private(set) var indexingCompleted: Int = 0
  public private(set) var indexingTotal: Int = 0
  public private(set) var indexedRecords: [IndexedRecordSummary] = []

  public private(set) var isReady: Bool = false
  public private(set) var modelLoadTimeMs: Double?
  public private(set) var searchResult: SemanticRetrieverSearchResult?
  public private(set) var errorMessage: String?
  public private(set) var isGpuError: Bool = false

  private let helper: SemanticRetrieverHelper
  private let resourceBundle: Bundle
  private let autoIndexSampleLibraryOnLaunch: Bool
  private let autoSearchOnChanges: Bool
  private var hasCompletedInitialBootstrap: Bool = false
  private var activeTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var customPhotoSequence: Int = 0
  private var customNoteSequence: Int = 0
  private var thumbnailCache: [String: UIImage] = [:]

  public var indexedCount: Int {
    indexedRecords.count
  }

  public var indexedImageCount: Int {
    indexedRecords.filter(\.isImage).count
  }

  public var indexedNoteCount: Int {
    indexedRecords.filter { !$0.isImage }.count
  }

  public var isBusy: Bool {
    isModelLoading || isIndexing || isSearching
  }

  public var canSearch: Bool {
    isReady
      && !isModelLoading
      && !isIndexing
      && indexedCount > 0
      && !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  public var activePresetID: String? {
    let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    return SemanticQueryPreset.defaults.first {
      $0.query.caseInsensitiveCompare(trimmed) == .orderedSame
    }?.id
  }

  public var headerSubtitle: String {
    "\(SemanticRetrieverHelper.modelDisplayName) · \(SemanticRetrieverHelper.embeddingDimensions)d · \(selectedDelegate.shortName)"
  }

  public var statusBadge: MediaPipeStatusStrip.Status {
    if isModelLoading {
      return .loading("Loading \(SemanticRetrieverHelper.modelDisplayName)…")
    }
    if isIndexing {
      let total = max(1, indexingTotal)
      let step = min(indexingCompleted + 1, total)
      return .loading("Indexing \(step) of \(total)…")
    }
    if isSearching {
      return .loading("Searching \(indexedCount) items…")
    }
    if errorMessage != nil && !isReady {
      return .failed("Model unavailable")
    }
    if isReady {
      return indexedCount > 0
        ? .ready("Ready · \(indexedCount) indexed")
        : .ready("Ready · Index empty")
    }
    return .loading("Initializing…")
  }

  public init(
    delegate: SemanticRetrieverDelegateOption = .cpu,
    topK: Int = 3,
    minSimilarity: Double = 0.0,
    locator: SampleModelLocator = SampleModelLocator(),
    resourceBundle: Bundle = .main,
    databaseURL: URL? = nil,
    autoLoad: Bool = true,
    autoIndexSampleLibraryOnLaunch: Bool = false,
    autoSearchOnChanges: Bool? = nil
  ) {
    self.queryText = SemanticQueryPreset.defaults[0].query
    self.selectedDelegate = delegate
    self.topK = max(1, topK)
    self.minSimilarity = Self.clampSimilarity(minSimilarity)
    self.helper = SemanticRetrieverHelper(locator: locator, databaseURL: databaseURL)
    self.resourceBundle = resourceBundle
    self.autoIndexSampleLibraryOnLaunch = autoIndexSampleLibraryOnLaunch
    self.autoSearchOnChanges = autoSearchOnChanges ?? autoIndexSampleLibraryOnLaunch

    if autoLoad {
      scheduleBootstrap()
    }
  }

  // MARK: - Synchronous UI Actions

  public func applyPreset(_ preset: SemanticQueryPreset) {
    queryText = preset.query
    errorMessage = nil
    scheduleAutoSearch()
  }

  public func triggerSearch() {
    guard canSearch else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      await self?.search(allowSuperseding: true)
    }
  }

  public func triggerIndexBundledSamples() {
    guard isReady, !isModelLoading, !isIndexing else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let indexed = await self.indexBundledSamples()
      if indexed && self.autoSearchOnChanges && self.canSearch {
        _ = await self.search(allowSuperseding: true)
      }
    }
  }

  public func triggerClearIndex() {
    guard isReady, !isModelLoading, !isIndexing else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      _ = await self?.clearIndex()
    }
  }

  public func triggerAddPhoto(data rawData: Data, title: String? = nil) {
    guard isReady, !isModelLoading, !isIndexing else { return }
    guard let normalized = Self.normalizeImageData(rawData) else {
      errorMessage = "Could not decode the selected photo."
      return
    }
    customPhotoSequence += 1
    let recordId = "photo_\(customPhotoSequence).jpg"
    let displayTitle =
      title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
      ?? "Custom Photo \(customPhotoSequence)"

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let ok = await self.indexImage(
        id: recordId,
        data: normalized,
        displayTitle: displayTitle,
        sourceTag: "Photo Library"
      )
      if ok && self.autoSearchOnChanges && self.canSearch {
        _ = await self.search(allowSuperseding: true)
      }
    }
  }

  public func triggerAddTextNote(title: String, body: String) {
    guard isReady, !isModelLoading, !isIndexing else { return }
    let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedBody.isEmpty else { return }
    customNoteSequence += 1
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let recordId = "note_\(customNoteSequence)"
    let displayTitle = trimmedTitle.isEmpty ? "Note \(customNoteSequence)" : trimmedTitle

    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let ok = await self.indexTextDocument(
        id: recordId,
        text: trimmedBody,
        displayTitle: displayTitle,
        sourceTag: "Custom Note"
      )
      if ok && self.autoSearchOnChanges && self.canSearch {
        _ = await self.search(allowSuperseding: true)
      }
    }
  }

  public func triggerDeleteRecord(id: String) {
    guard isReady, !isModelLoading, !isIndexing else { return }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let ok = await self.deleteRecord(id: id)
      if ok {
        if self.indexedCount == 0 {
          self.searchResult = nil
        } else if self.autoSearchOnChanges && self.canSearch {
          _ = await self.search(allowSuperseding: true)
        }
      }
    }
  }

  public func setTopK(_ newValue: Int) {
    let clamped = max(1, newValue)
    guard topK != clamped else { return }
    topK = clamped
    scheduleAutoSearch()
  }

  public func setMinSimilarity(_ newValue: Double) {
    let clamped = Self.clampSimilarity(newValue)
    guard abs(minSimilarity - clamped) > 1e-6 else { return }
    minSimilarity = clamped
    scheduleAutoSearch()
  }

  public func resetMinSimilarity() {
    setMinSimilarity(0.0)
  }

  public func selectDelegate(_ delegate: SemanticRetrieverDelegateOption) {
    guard selectedDelegate != delegate else { return }
    let previousRecords = indexedRecords
    selectedDelegate = delegate
    searchResult = nil
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadRetriever()
      guard loaded else { return }
      if !previousRecords.isEmpty {
        let reindexed = await self.reindexRecords(previousRecords)
        if reindexed && self.autoSearchOnChanges && self.canSearch {
          _ = await self.search(allowSuperseding: true)
        }
      } else if self.autoIndexSampleLibraryOnLaunch {
        let indexed = await self.indexBundledSamples()
        if indexed && self.canSearch {
          _ = await self.search(allowSuperseding: true)
        }
      }
    }
  }

  public func switchToCpuDelegate() {
    if selectedDelegate == .cpu {
      retryInitialization()
    } else {
      selectDelegate(.cpu)
    }
  }

  public func retryInitialization() {
    scheduleBootstrap()
  }

  // MARK: - Thumbnail Decoding

  public func thumbnail(for recordId: String, imageData: Data?) -> UIImage? {
    if let cached = thumbnailCache[recordId] {
      return cached
    }
    guard let imageData else { return nil }
    let image = Self.downsampledImage(from: imageData, maxPixelSize: 240) ?? UIImage(data: imageData)
    if let image {
      thumbnailCache[recordId] = image
    }
    return image
  }

  // MARK: - Awaitable Operations (for Tests & Validation Hosts)

  /// Loads or reloads `SemanticRetriever` with the current delegate and starts from an empty index.
  @discardableResult
  public func loadRetriever() async -> Bool {
    generation &+= 1
    let currentGen = generation
    let delegate = selectedDelegate

    isModelLoading = true
    isIndexing = false
    isSearching = false
    isReady = false
    indexedRecords = []
    searchResult = nil
    errorMessage = nil
    isGpuError = false

    do {
      let loadMs = try await helper.load(delegate: delegate)
      guard generation == currentGen else { return false }
      modelLoadTimeMs = loadMs
      isModelLoading = false
      isReady = true
      return true
    } catch let error as SemanticRetrieverError {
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

  /// Updates configuration fields in a single call. Reloads the model only when `delegate` changes
  /// or the retriever has not been loaded yet; changing `topK` or `minSimilarity` preserves the index.
  @discardableResult
  public func configure(
    delegate: SemanticRetrieverDelegateOption? = nil,
    topK: Int? = nil,
    minSimilarity: Double? = nil
  ) async -> Bool {
    activeTask?.cancel()
    let delegateChanged = delegate != nil && delegate != selectedDelegate
    if let delegate { selectedDelegate = delegate }
    if let topK { self.topK = max(1, topK) }
    if let minSimilarity { self.minSimilarity = Self.clampSimilarity(minSimilarity) }

    if delegateChanged || !isReady {
      return await loadRetriever()
    }
    return true
  }

  /// Indexes raw encoded image bytes under `id`.
  @discardableResult
  public func indexImage(
    id: String,
    data: Data,
    displayTitle: String? = nil,
    sourceTag: String = "Photo Library"
  ) async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation

    isIndexing = true
    indexingCompleted = 0
    indexingTotal = 1
    errorMessage = nil
    isGpuError = false

    do {
      let summary = try await helper.indexImage(
        id: id,
        data: data,
        displayTitle: displayTitle,
        sourceTag: sourceTag
      )
      guard generation == currentGen else { return false }
      upsertIndexedRecord(summary)
      indexingCompleted = 1
      isIndexing = false
      return true
    } catch {
      guard generation == currentGen else { return false }
      isIndexing = false
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Indexes an image file on disk. Defaults `id` to `url.lastPathComponent` to match validation specs.
  @discardableResult
  public func indexImage(
    id: String? = nil,
    url: URL,
    displayTitle: String? = nil,
    sourceTag: String = "Sample Photo"
  ) async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation
    let resolvedId = id ?? url.lastPathComponent

    isIndexing = true
    indexingCompleted = 0
    indexingTotal = 1
    errorMessage = nil
    isGpuError = false

    do {
      let summary = try await helper.indexImage(
        id: resolvedId,
        url: url,
        displayTitle: displayTitle,
        sourceTag: sourceTag
      )
      guard generation == currentGen else { return false }
      upsertIndexedRecord(summary)
      indexingCompleted = 1
      isIndexing = false
      return true
    } catch {
      guard generation == currentGen else { return false }
      isIndexing = false
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Indexes a plain-text document under `id`.
  @discardableResult
  public func indexTextDocument(
    id: String,
    text: String,
    displayTitle: String? = nil,
    sourceTag: String = "Custom Note"
  ) async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation

    isIndexing = true
    indexingCompleted = 0
    indexingTotal = 1
    errorMessage = nil
    isGpuError = false

    do {
      let summary = try await helper.indexTextDocument(
        id: id,
        text: text,
        displayTitle: displayTitle,
        sourceTag: sourceTag
      )
      guard generation == currentGen else { return false }
      upsertIndexedRecord(summary)
      indexingCompleted = 1
      isIndexing = false
      return true
    } catch {
      guard generation == currentGen else { return false }
      isIndexing = false
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Indexes all bundled sample photos (`images/*.jpg`) and sample text notes.
  @discardableResult
  public func indexBundledSamples() async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation

    let photos = BundledSamplePhoto.all
    let notes = BundledSampleNote.defaults
    let total = photos.count + notes.count

    isIndexing = true
    indexingCompleted = 0
    indexingTotal = total
    errorMessage = nil
    isGpuError = false

    var completed = 0
    do {
      for photo in photos {
        guard generation == currentGen, !Task.isCancelled else {
          if generation == currentGen { isIndexing = false }
          return false
        }
        guard let url = photo.url(in: resourceBundle) else { continue }
        let summary = try await helper.indexImage(
          id: photo.recordId,
          url: url,
          displayTitle: photo.label,
          sourceTag: "Sample Photo"
        )
        guard generation == currentGen else { return false }
        upsertIndexedRecord(summary)
        completed += 1
        indexingCompleted = completed
      }

      for note in notes {
        guard generation == currentGen, !Task.isCancelled else {
          if generation == currentGen { isIndexing = false }
          return false
        }
        let summary = try await helper.indexTextDocument(
          id: note.id,
          text: note.text,
          displayTitle: note.title,
          sourceTag: "Sample Note"
        )
        guard generation == currentGen else { return false }
        upsertIndexedRecord(summary)
        completed += 1
        indexingCompleted = completed
      }

      guard generation == currentGen else { return false }
      isIndexing = false
      return true
    } catch {
      guard generation == currentGen else { return false }
      isIndexing = false
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Removes a single record by ID from the vector store.
  @discardableResult
  public func deleteRecord(id: String) async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation
    errorMessage = nil

    do {
      try await helper.deleteRecord(id: id)
      guard generation == currentGen else { return false }
      indexedRecords.removeAll { $0.recordId == id }
      thumbnailCache.removeValue(forKey: id)
      if indexedRecords.isEmpty {
        searchResult = nil
      }
      return true
    } catch {
      guard generation == currentGen else { return false }
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Clears all records from the active vector store.
  @discardableResult
  public func clearIndex() async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation
    errorMessage = nil

    do {
      try await helper.clearIndex()
      guard generation == currentGen else { return false }
      indexedRecords = []
      thumbnailCache.removeAll()
      searchResult = nil
      return true
    } catch {
      guard generation == currentGen else { return false }
      errorMessage = error.localizedDescription
      return false
    }
  }

  /// Queries the vector store with `query` (or `queryText` when `nil`) using current `topK` and
  /// `minSimilarity` settings.
  @discardableResult
  public func search(
    query: String? = nil,
    allowSuperseding: Bool = false
  ) async -> SemanticRetrieverSearchResult? {
    if let query {
      queryText = query
    }
    let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isReady, !isModelLoading, !isIndexing, (allowSuperseding || !isSearching),
      indexedCount > 0, !trimmed.isEmpty
    else {
      return nil
    }

    generation &+= 1
    let currentGen = generation
    let activeTopK = topK
    let activeMinSim = minSimilarity

    isSearching = true
    errorMessage = nil
    isGpuError = false

    do {
      guard !Task.isCancelled else {
        if generation == currentGen { isSearching = false }
        return nil
      }
      let result = try await helper.search(
        query: trimmed,
        limit: activeTopK,
        minSimilarity: activeMinSim
      )
      guard generation == currentGen else { return nil }
      isSearching = false
      searchResult = result
      return result
    } catch {
      guard generation == currentGen else { return nil }
      isSearching = false
      errorMessage = error.localizedDescription
      return nil
    }
  }

  /// Releases the underlying retriever and cleans up any temporary SQLite files.
  public func close() async {
    activeTask?.cancel()
    activeTask = nil
    await helper.close()
    isReady = false
    indexedRecords = []
    searchResult = nil
    thumbnailCache.removeAll()
  }

  // MARK: - Private Helpers

  private func scheduleBootstrap() {
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      guard let self else { return }
      let loaded = await self.loadRetriever()
      guard loaded else { return }
      if self.autoIndexSampleLibraryOnLaunch && !self.hasCompletedInitialBootstrap {
        self.hasCompletedInitialBootstrap = true
        let indexed = await self.indexBundledSamples()
        if indexed && self.canSearch {
          _ = await self.search(allowSuperseding: true)
        }
      }
    }
  }

  private func scheduleAutoSearch() {
    guard autoSearchOnChanges, isReady, !isModelLoading, !isIndexing, indexedCount > 0 else {
      return
    }
    guard !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return
    }
    activeTask?.cancel()
    activeTask = Task { [weak self] in
      await self?.search(allowSuperseding: true)
    }
  }

  private func reindexRecords(_ records: [IndexedRecordSummary]) async -> Bool {
    guard isReady, !isModelLoading else { return false }
    generation &+= 1
    let currentGen = generation

    isIndexing = true
    indexingCompleted = 0
    indexingTotal = records.count
    errorMessage = nil

    var completed = 0
    do {
      for record in records {
        guard generation == currentGen, !Task.isCancelled else {
          if generation == currentGen { isIndexing = false }
          return false
        }
        let summary: IndexedRecordSummary
        if record.isImage, let data = record.imageData {
          summary = try await helper.indexImage(
            id: record.recordId,
            data: data,
            displayTitle: record.displayTitle,
            sourceTag: record.sourceTag
          )
        } else if let text = record.textPreview {
          summary = try await helper.indexTextDocument(
            id: record.recordId,
            text: text,
            displayTitle: record.displayTitle,
            sourceTag: record.sourceTag
          )
        } else {
          continue
        }
        guard generation == currentGen else { return false }
        upsertIndexedRecord(summary)
        completed += 1
        indexingCompleted = completed
      }
      guard generation == currentGen else { return false }
      isIndexing = false
      return true
    } catch {
      guard generation == currentGen else { return false }
      isIndexing = false
      errorMessage = error.localizedDescription
      return false
    }
  }

  private func upsertIndexedRecord(_ summary: IndexedRecordSummary) {
    if let existingIdx = indexedRecords.firstIndex(where: { $0.recordId == summary.recordId }) {
      indexedRecords[existingIdx] = summary
    } else {
      indexedRecords.append(summary)
    }
    thumbnailCache.removeValue(forKey: summary.recordId)
  }

  private static func clampSimilarity(_ value: Double) -> Double {
    min(max(value, minSimilarityRange.lowerBound), minSimilarityRange.upperBound)
  }

  private static func downsampledImage(from data: Data, maxPixelSize: CGFloat) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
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
  /// bounded at `maxDimension` pixels so LiteRT-LM's image decoder can ingest it reliably and fast.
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

private extension String {
  var nonEmpty: String? {
    isEmpty ? nil : self
  }
}
