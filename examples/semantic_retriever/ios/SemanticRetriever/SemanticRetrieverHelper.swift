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
import MediaPipeSampleUI
private import MediaPipeTasksRetrieval

/// Hardware execution delegate supported by `UniversalEmbedder` inside `SemanticRetriever`.
public enum SemanticRetrieverDelegateOption: String, CaseIterable, Identifiable, Sendable {
  case cpu = "CPU"
  case gpu = "GPU"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .cpu: return "CPU"
    case .gpu: return "GPU (Metal)"
    }
  }

  public var shortName: String { rawValue }

  fileprivate var mediaPipeDelegate: Delegate {
    switch self {
    case .cpu: return .cpu
    case .gpu: return .gpu
    }
  }
}

/// Summary of an image or text note currently indexed in the vector store.
public struct IndexedRecordSummary: Identifiable, Equatable, Sendable {
  public var id: String { recordId }

  public let recordId: String
  public let displayTitle: String
  public let isImage: Bool
  public let textPreview: String?
  public let imageData: Data?
  public let sourceTag: String

  public init(
    recordId: String,
    displayTitle: String,
    isImage: Bool,
    textPreview: String? = nil,
    imageData: Data? = nil,
    sourceTag: String
  ) {
    self.recordId = recordId
    self.displayTitle = displayTitle
    self.isImage = isImage
    self.textPreview = textPreview
    self.imageData = imageData
    self.sourceTag = sourceTag
  }
}

/// Single ranked match returned by semantic retrieval.
public struct SearchResultItem: Identifiable, Equatable, Sendable {
  public var id: String { recordId }

  public let recordId: String
  public let displayTitle: String
  public let score: Double
  public let isImage: Bool
  public let textPreview: String?
  public let imageData: Data?
  public let sourceTag: String

  public init(
    recordId: String,
    displayTitle: String,
    score: Double,
    isImage: Bool,
    textPreview: String? = nil,
    imageData: Data? = nil,
    sourceTag: String
  ) {
    self.recordId = recordId
    self.displayTitle = displayTitle
    self.score = score
    self.isImage = isImage
    self.textPreview = textPreview
    self.imageData = imageData
    self.sourceTag = sourceTag
  }
}

/// Complete output of a semantic retrieval query including latency telemetry.
public struct SemanticRetrieverSearchResult: Equatable, Sendable {
  public let query: String
  public let items: [SearchResultItem]
  public let inferenceTimeMs: Double
  public let indexedCount: Int

  public init(
    query: String,
    items: [SearchResultItem],
    inferenceTimeMs: Double,
    indexedCount: Int
  ) {
    self.query = query
    self.items = items
    self.inferenceTimeMs = inferenceTimeMs
    self.indexedCount = indexedCount
  }
}

/// Errors surfaced by ``SemanticRetrieverHelper``.
public enum SemanticRetrieverError: LocalizedError, Equatable, Sendable {
  case gpuUnsupported(String)
  case initializationFailed(String)
  case indexingFailed(String)
  case searchFailed(String)
  case invalidInput(String)
  case notInitialized

  public var isGpuError: Bool {
    if case .gpuUnsupported = self { return true }
    return false
  }

  public var errorDescription: String? {
    switch self {
    case .gpuUnsupported(let message):
      return message
    case .initializationFailed(let message):
      return message
    case .indexingFailed(let message):
      return message
    case .searchFailed(let message):
      return message
    case .invalidInput(let message):
      return message
    case .notInitialized:
      return "Semantic Retriever is not initialized."
    }
  }
}

/// Thread-safe actor wrapper around `MediaPipeTasksRetrieval.SemanticRetriever`,
/// `UniversalEmbedder`, and `SqliteVectorStore`.
///
/// Runs model loading, multimodal indexing, and nearest-neighbor retrieval off the main actor,
/// stores LiteRT-LM compiled caches inside a writable `Caches` subdirectory, and surfaces explicit
/// delegate errors without silently falling back from GPU to CPU.
public actor SemanticRetrieverHelper {
  public static let modelResourceName = "embeddinggemma-2-text-vision-440m"
  public static let modelFileExtension = "litertlm"
  public static let modelAssetFilename = "\(modelResourceName).\(modelFileExtension)"
  public static let modelDisplayName = "Gemma 2 440M"
  public static let modelFullName = "EmbeddingGemma 2 (440M)"
  public static let embeddingDimensions = 768

  private let locator: SampleModelLocator
  private let cacheDirectoryURL: URL
  private let databaseURL: URL
  private let ownsDatabaseFile: Bool

  private var universalEmbedder: UniversalEmbedder?
  private var semanticRetriever: SemanticRetriever?
  private var recordCatalog: [String: IndexedRecordSummary] = [:]

  public init(
    locator: SampleModelLocator = SampleModelLocator(),
    cacheDirectoryURL: URL? = nil,
    databaseURL: URL? = nil
  ) {
    self.locator = locator

    let cachesRoot =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory

    let resolvedCacheURL =
      cacheDirectoryURL
      ?? cachesRoot.appendingPathComponent(
        "MediaPipeSemanticRetrieverCache",
        isDirectory: true
      )
    self.cacheDirectoryURL = resolvedCacheURL

    if let databaseURL {
      self.databaseURL = databaseURL
      self.ownsDatabaseFile = false
    } else {
      self.databaseURL = resolvedCacheURL.appendingPathComponent(
        "semantic_index_\(UUID().uuidString).sqlite"
      )
      self.ownsDatabaseFile = true
    }
  }

  /// Loads or reloads `UniversalEmbedder`, `SqliteVectorStore`, and `SemanticRetriever` on the
  /// requested hardware delegate. Starts from a clean vector store and returns the elapsed load
  /// duration in milliseconds.
  public func load(
    delegate: SemanticRetrieverDelegateOption = .cpu
  ) throws -> Double {
    // Release the retriever before releasing the embedder provider it references.
    semanticRetriever = nil
    universalEmbedder = nil
    recordCatalog.removeAll()

    let modelURL: URL
    do {
      modelURL = try locator.locate(
        resourceName: Self.modelResourceName,
        fileExtension: Self.modelFileExtension
      )
    } catch {
      throw SemanticRetrieverError.initializationFailed(error.localizedDescription)
    }

    do {
      try FileManager.default.createDirectory(
        at: cacheDirectoryURL,
        withIntermediateDirectories: true
      )
      try FileManager.default.createDirectory(
        at: databaseURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
    } catch {
      throw SemanticRetrieverError.initializationFailed(
        "Unable to prepare retriever cache directory: \(error.localizedDescription)"
      )
    }

    var options = UniversalEmbedderOptions()
    options.baseOptions.modelAssetPath = modelURL.path
    options.baseOptions.delegate = delegate.mediaPipeDelegate
    options.textDelegate = delegate.mediaPipeDelegate
    options.visionDelegate = delegate.mediaPipeDelegate
    options.l2Normalize = true
    options.cacheDirectory = cacheDirectoryURL.path

    let start = ContinuousClock.now
    let embedder: UniversalEmbedder
    do {
      embedder = try UniversalEmbedder(options: options)
    } catch {
      if delegate == .gpu {
        throw SemanticRetrieverError.gpuUnsupported(error.localizedDescription)
      }
      throw SemanticRetrieverError.initializationFailed(error.localizedDescription)
    }

    let retriever: SemanticRetriever
    do {
      let vectorStore = SqliteVectorStore(
        databasePath: databaseURL.path,
        embeddingDimension: SemanticRetriever.defaultEmbeddingDimension
      )
      let components = try SemanticRetrieverComponents(
        vectorStore: vectorStore,
        chunker: nil,
        providers: [embedder]
      )
      retriever = try SemanticRetriever(components: components)
      try retriever.deleteAllRecords()
    } catch {
      throw SemanticRetrieverError.initializationFailed(error.localizedDescription)
    }

    universalEmbedder = embedder
    semanticRetriever = retriever
    return Self.elapsedMilliseconds(since: start)
  }

  /// Indexes raw encoded image bytes (JPEG/PNG) using `ImagePart(data:)`.
  @discardableResult
  public func indexImage(
    id: String,
    data: Data,
    displayTitle: String? = nil,
    sourceTag: String = "Photo Library"
  ) throws -> IndexedRecordSummary {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedId.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Record ID cannot be empty.")
    }
    guard !data.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Image data is empty.")
    }

    let resolvedTitle = displayTitle ?? Self.friendlyTitle(for: trimmedId)
    let metadata: [String: String] = [
      "kind": "image",
      "title": resolvedTitle,
      "source": sourceTag,
    ]

    do {
      let part = ImagePart(data: data)
      try semanticRetriever.insertContent(id: trimmedId, parts: [.image(part)], metadata: metadata)
    } catch {
      throw SemanticRetrieverError.indexingFailed(error.localizedDescription)
    }

    let summary = IndexedRecordSummary(
      recordId: trimmedId,
      displayTitle: resolvedTitle,
      isImage: true,
      textPreview: nil,
      imageData: data,
      sourceTag: sourceTag
    )
    recordCatalog[trimmedId] = summary
    return summary
  }

  /// Indexes an image file on disk via `insertImage(id:filePath:metadata:)`.
  @discardableResult
  public func indexImage(
    id: String,
    url: URL,
    displayTitle: String? = nil,
    sourceTag: String = "Sample Photo"
  ) throws -> IndexedRecordSummary {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedId.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Record ID cannot be empty.")
    }

    let imageData: Data
    do {
      imageData = try Data(contentsOf: url)
    } catch {
      throw SemanticRetrieverError.invalidInput(
        "Unable to read image \(url.lastPathComponent): \(error.localizedDescription)"
      )
    }
    guard !imageData.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Image file \(url.lastPathComponent) is empty.")
    }

    let resolvedTitle = displayTitle ?? Self.friendlyTitle(for: trimmedId)
    let metadata: [String: String] = [
      "kind": "image",
      "title": resolvedTitle,
      "source": sourceTag,
    ]

    do {
      try semanticRetriever.insertImage(id: trimmedId, filePath: url.path, metadata: metadata)
    } catch {
      throw SemanticRetrieverError.indexingFailed(error.localizedDescription)
    }

    let summary = IndexedRecordSummary(
      recordId: trimmedId,
      displayTitle: resolvedTitle,
      isImage: true,
      textPreview: nil,
      imageData: imageData,
      sourceTag: sourceTag
    )
    recordCatalog[trimmedId] = summary
    return summary
  }

  /// Indexes a plain-text document via `insertDocument(id:text:metadata:)`.
  @discardableResult
  public func indexTextDocument(
    id: String,
    text: String,
    displayTitle: String? = nil,
    sourceTag: String = "Text Note"
  ) throws -> IndexedRecordSummary {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedId.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Document ID cannot be empty.")
    }
    guard !trimmedText.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Document text cannot be empty.")
    }

    let resolvedTitle = displayTitle ?? Self.friendlyTitle(for: trimmedId)
    let metadata: [String: String] = [
      "kind": "text",
      "title": resolvedTitle,
      "source": sourceTag,
      "preview": trimmedText,
    ]

    do {
      try semanticRetriever.insertDocument(id: trimmedId, text: trimmedText, metadata: metadata)
    } catch {
      throw SemanticRetrieverError.indexingFailed(error.localizedDescription)
    }

    let summary = IndexedRecordSummary(
      recordId: trimmedId,
      displayTitle: resolvedTitle,
      isImage: false,
      textPreview: trimmedText,
      imageData: nil,
      sourceTag: sourceTag
    )
    recordCatalog[trimmedId] = summary
    return summary
  }

  /// Removes a single record from the vector store.
  public func deleteRecord(id: String) throws {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    do {
      try semanticRetriever.delete(ids: [id])
      recordCatalog.removeValue(forKey: id)
    } catch {
      throw SemanticRetrieverError.indexingFailed(error.localizedDescription)
    }
  }

  /// Empties all records from the active vector store.
  public func clearIndex() throws {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    do {
      try semanticRetriever.deleteAllRecords()
      recordCatalog.removeAll()
    } catch {
      throw SemanticRetrieverError.indexingFailed(error.localizedDescription)
    }
  }

  /// Returns all unique top-level record IDs currently stored in the vector store.
  public func allRecordIds() throws -> [String] {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    do {
      return try semanticRetriever.allRecordIds()
    } catch {
      throw SemanticRetrieverError.searchFailed(error.localizedDescription)
    }
  }

  /// Retrieves up to `limit` nearest records matching `query`, filtered by `minSimilarity`.
  public func search(
    query: String,
    limit: Int = 3,
    minSimilarity: Double = 0.0
  ) throws -> SemanticRetrieverSearchResult {
    guard let semanticRetriever else { throw SemanticRetrieverError.notInitialized }
    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedQuery.isEmpty else {
      throw SemanticRetrieverError.invalidInput("Search query cannot be empty.")
    }

    let effectiveLimit = max(1, limit)
    let start = ContinuousClock.now
    let rawResults: [RetrievalResult]
    do {
      // MediaPipe drops matches below its own `minSimilarity`, which defaults to 0. Ask for the
      // whole cosine range (-1 is the lowest score) so that only the filter below decides.
      rawResults = try semanticRetriever.retrieve(
        text: trimmedQuery,
        limit: effectiveLimit,
        minSimilarity: -1
      )
    } catch {
      throw SemanticRetrieverError.searchFailed(error.localizedDescription)
    }
    let elapsedMs = Self.elapsedMilliseconds(since: start)

    let filtered = rawResults
      .filter { $0.score >= minSimilarity }
      .sorted { $0.score > $1.score }

    let items: [SearchResultItem] = filtered.map { result in
      let recordId = result.id
      if let cached = recordCatalog[recordId] {
        return SearchResultItem(
          recordId: recordId,
          displayTitle: cached.displayTitle,
          score: result.score,
          isImage: cached.isImage,
          textPreview: cached.textPreview,
          imageData: cached.imageData,
          sourceTag: cached.sourceTag
        )
      }

      let meta = result.metadata
      let textFromParts = result.content.compactMap { part -> String? in
        if case .text(let textPart) = part { return textPart.text }
        return nil
      }.joined(separator: " ")
      let isImage = meta["kind"] == "image"
        || result.content.contains(where: { part in
          if case .image = part { return true }
          return false
        })
      let textPreview: String? =
        isImage
        ? nil
        : (meta["preview"] ?? (textFromParts.isEmpty ? nil : textFromParts))
      return SearchResultItem(
        recordId: recordId,
        displayTitle: meta["title"] ?? Self.friendlyTitle(for: recordId),
        score: result.score,
        isImage: isImage,
        textPreview: textPreview,
        imageData: nil,
        sourceTag: meta["source"] ?? (isImage ? "Photo" : "Text Note")
      )
    }

    let indexedCount = (try? semanticRetriever.allRecordIds().count) ?? recordCatalog.count
    return SemanticRetrieverSearchResult(
      query: trimmedQuery,
      items: items,
      inferenceTimeMs: elapsedMs,
      indexedCount: indexedCount
    )
  }

  /// Releases the retriever and embedder cleanly, removing temporary per-instance SQLite files.
  public func close() {
    semanticRetriever = nil
    universalEmbedder = nil
    recordCatalog.removeAll()
    if ownsDatabaseFile {
      Self.removeDatabaseFiles(at: databaseURL)
    }
  }

  private static func removeDatabaseFiles(at url: URL) {
    let fm = FileManager.default
    let candidates = [
      url.path,
      url.path + "-wal",
      url.path + "-shm",
      url.path + "-journal",
    ]
    for path in candidates where fm.fileExists(atPath: path) {
      try? fm.removeItem(atPath: path)
    }
  }

  private static func friendlyTitle(for recordId: String) -> String {
    let withoutExt = (recordId as NSString).deletingPathExtension
    let candidate = withoutExt.isEmpty ? recordId : withoutExt
    return candidate
      .replacingOccurrences(of: "_", with: " ")
      .replacingOccurrences(of: "-", with: " ")
      .capitalized
  }

  private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now)
    return Double(duration.components.seconds) * 1_000.0
      + Double(duration.components.attoseconds) / 1e15
  }
}
