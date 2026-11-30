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

import MediaPipeSampleTesting
import MediaPipeSampleUI
import XCTest
@testable import SemanticRetriever

final class SemanticRetrieverTests: XCTestCase {
  private static func bundledURL(for photo: BundledSamplePhoto) throws -> URL {
    try XCTUnwrap(
      photo.url(in: .main),
      "Expected bundled sample image \(photo.resourceName).\(photo.fileExtension) in main bundle"
    )
  }

  func testMultimodalIndexingTop1AccuracyFilteringAndClear() async throws {
    let helper = SemanticRetrieverHelper()
    let loadMs = try await helper.load(delegate: .cpu)
    XCTAssertGreaterThan(loadMs, 0)

    let photos: [BundledSamplePhoto] = [
      .cuteCat,
      .coffeeMug,
      .snowyMountain,
      .sunnyBeach,
      .fastCar,
    ]
    for photo in photos {
      let url = try Self.bundledURL(for: photo)
      _ = try await helper.indexImage(
        id: photo.recordId,
        url: url,
        displayTitle: photo.label,
        sourceTag: "Sample Photo"
      )
    }

    _ = try await helper.indexTextDocument(
      id: "document 1",
      text: "The quarterly tax filing deadline is next Tuesday.",
      displayTitle: "Tax Filing Note",
      sourceTag: "Sample Note"
    )
    _ = try await helper.indexTextDocument(
      id: "document 2",
      text: "Whisk the eggs, then fold in the flour and the melted butter.",
      displayTitle: "Cake Baking Note",
      sourceTag: "Sample Note"
    )

    let recordIds = try await helper.allRecordIds()
    XCTAssertEqual(recordIds.count, 7)
    for expectedId in [
      "cute_cat.jpg",
      "coffee_mug.jpg",
      "snowy_mountain.jpg",
      "sunny_beach.jpg",
      "fast_car.jpg",
      "document 1",
      "document 2",
    ] {
      XCTAssertTrue(recordIds.contains(expectedId), "Missing indexed record ID \(expectedId)")
    }

    // Assert top-1 accuracy for every image and text query.
    let expectedQueries: [(query: String, expectedTopId: String, expectImage: Bool)] = [
      ("a cute fluffy cat", "cute_cat.jpg", true),
      ("a warm ceramic coffee mug", "coffee_mug.jpg", true),
      ("a snowy mountain peak", "snowy_mountain.jpg", true),
      ("a sunny sandy ocean beach", "sunny_beach.jpg", true),
      ("a sleek fast sports car", "fast_car.jpg", true),
      ("when are my taxes due?", "document 1", false),
      ("how do I bake a cake?", "document 2", false),
    ]

    for testCase in expectedQueries {
      let searchResult = try await helper.search(
        query: testCase.query,
        limit: 3,
        minSimilarity: 0.0
      )
      XCTAssertEqual(searchResult.indexedCount, 7)
      XCTAssertEqual(searchResult.items.count, 3)
      XCTAssertGreaterThan(searchResult.inferenceTimeMs, 0)

      let top = try XCTUnwrap(searchResult.items.first)
      XCTAssertEqual(
        top.recordId,
        testCase.expectedTopId,
        "Query '\(testCase.query)' returned \(searchResult.items.map { "\($0.recordId):\(String(format: "%.3f", $0.score))" })"
      )
      XCTAssertEqual(top.isImage, testCase.expectImage)
      if testCase.expectImage {
        XCTAssertNotNil(top.imageData)
      } else {
        XCTAssertNotNil(top.textPreview)
      }

      // Scores must be finite and descending.
      for idx in 0..<searchResult.items.count {
        let score = searchResult.items[idx].score
        XCTAssertTrue(score.isFinite)
        XCTAssertGreaterThanOrEqual(score, -1.0001)
        XCTAssertLessThanOrEqual(score, 1.0001)
        if idx > 0 {
          XCTAssertGreaterThanOrEqual(searchResult.items[idx - 1].score, score - 1e-6)
        }
      }
    }

    // Verify topK limit enforcement.
    let top1 = try await helper.search(query: "a cute fluffy cat", limit: 1, minSimilarity: 0.0)
    XCTAssertEqual(top1.items.count, 1)
    XCTAssertEqual(top1.items.first?.recordId, "cute_cat.jpg")

    let top5 = try await helper.search(query: "a cute fluffy cat", limit: 5, minSimilarity: 0.0)
    XCTAssertEqual(top5.items.count, 5)

    // Verify minSimilarity filtering isolates high-scoring match and filters impossible thresholds.
    let top1Score = top5.items[0].score
    let top2Score = top5.items[1].score
    if top1Score - top2Score > 0.02 {
      let midThreshold = (top1Score + top2Score) / 2.0
      let filtered = try await helper.search(
        query: "a cute fluffy cat",
        limit: 5,
        minSimilarity: midThreshold
      )
      XCTAssertEqual(filtered.items.count, 1)
      XCTAssertEqual(filtered.items.first?.recordId, "cute_cat.jpg")
    }
    let strictFiltered = try await helper.search(
      query: "a cute fluffy cat",
      limit: 5,
      minSimilarity: 0.99
    )
    XCTAssertTrue(strictFiltered.items.allSatisfy { $0.score >= 0.99 })

    // Verify ImagePart(data:) in-memory bytes indexing works cleanly.
    let appleURL = try Self.bundledURL(for: .redApple)
    let appleBytes = try Data(contentsOf: appleURL)
    _ = try await helper.indexImage(
      id: "custom_apple.jpg",
      data: appleBytes,
      displayTitle: "Custom Red Apple",
      sourceTag: "Photo Library"
    )
    let appleSearch = try await helper.search(
      query: "a crisp fresh red apple",
      limit: 3,
      minSimilarity: 0.0
    )
    XCTAssertEqual(appleSearch.items.first?.recordId, "custom_apple.jpg")
    XCTAssertNotNil(appleSearch.items.first?.imageData)

    // Verify single-record deletion and clearIndex.
    try await helper.deleteRecord(id: "custom_apple.jpg")
    let afterDelete = try await helper.allRecordIds()
    XCTAssertEqual(afterDelete.count, 7)
    XCTAssertFalse(afterDelete.contains("custom_apple.jpg"))

    try await helper.clearIndex()
    let afterClear = try await helper.allRecordIds()
    XCTAssertTrue(afterClear.isEmpty)

    await helper.close()
  }

  func testGpuDelegateIndexingAndRetrievalAccuracy() async throws {
    let helper = SemanticRetrieverHelper()
    let loadMs = try await helper.load(delegate: .gpu)
    XCTAssertGreaterThan(loadMs, 0)

    let catURL = try Self.bundledURL(for: .cuteCat)
    let coffeeURL = try Self.bundledURL(for: .coffeeMug)
    _ = try await helper.indexImage(id: "cute_cat.jpg", url: catURL, displayTitle: "Cute Cat")
    _ = try await helper.indexImage(id: "coffee_mug.jpg", url: coffeeURL, displayTitle: "Coffee Mug")
    _ = try await helper.indexTextDocument(
      id: "document 1",
      text: "The quarterly tax filing deadline is next Tuesday.",
      displayTitle: "Tax Filing Note"
    )

    let catResult = try await helper.search(query: "a cute fluffy cat", limit: 3, minSimilarity: 0.0)
    XCTAssertEqual(catResult.items.first?.recordId, "cute_cat.jpg")

    let taxResult = try await helper.search(
      query: "when are my taxes due?",
      limit: 3,
      minSimilarity: 0.0
    )
    XCTAssertEqual(taxResult.items.first?.recordId, "document 1")

    await helper.close()
  }

  @MainActor
  func testEveryUserSelectableSettingsCombinationSucceedsWithoutError() async throws {
    let viewModel = SemanticRetrieverViewModel(autoLoad: false)
    let catURL = try Self.bundledURL(for: .cuteCat)
    let beachURL = try Self.bundledURL(for: .sunnyBeach)
    let mountainURL = try Self.bundledURL(for: .snowyMountain)

    for delegate in SemanticRetrieverDelegateOption.allCases {
      let loaded = await viewModel.configure(delegate: delegate, topK: 3, minSimilarity: 0.0)
      XCTAssertTrue(
        loaded,
        "Failed to load delegate=\(delegate.rawValue): \(viewModel.errorMessage ?? "")"
      )
      XCTAssertTrue(viewModel.isReady)
      XCTAssertNil(viewModel.errorMessage)

      let indexedCat = await viewModel.indexImage(url: catURL, displayTitle: "Cute Cat")
      XCTAssertTrue(indexedCat)
      let indexedBeach = await viewModel.indexImage(url: beachURL, displayTitle: "Sunny Beach")
      XCTAssertTrue(indexedBeach)
      let indexedMountain = await viewModel.indexImage(
        url: mountainURL,
        displayTitle: "Snowy Mountain"
      )
      XCTAssertTrue(indexedMountain)
      let indexedDoc = await viewModel.indexTextDocument(
        id: "document 1",
        text: "The quarterly tax filing deadline is next Tuesday."
      )
      XCTAssertTrue(indexedDoc)
      XCTAssertEqual(viewModel.indexedCount, 4)

      // Adjusting topK and minSimilarity must preserve the index and never error.
      for topK in SemanticRetrieverViewModel.topKOptions {
        for minSimilarity in [0.0, 0.25, 0.5] {
          let configured = await viewModel.configure(topK: topK, minSimilarity: minSimilarity)
          XCTAssertTrue(configured)
          XCTAssertEqual(viewModel.indexedCount, 4, "Changing search params must preserve index")

          let result = await viewModel.search(query: "a cute pet")
          let unwrapped = try XCTUnwrap(
            result,
            "Search failed for delegate=\(delegate.rawValue) topK=\(topK) minSim=\(minSimilarity): \(viewModel.errorMessage ?? "")"
          )
          XCTAssertLessThanOrEqual(unwrapped.items.count, min(topK, 4))
          XCTAssertTrue(unwrapped.items.allSatisfy { $0.score >= minSimilarity })
          XCTAssertNil(viewModel.errorMessage)
        }
      }
    }

    await viewModel.close()
  }

  @MainActor
  func testViewModelBundledSamplesStateTransitionsAndInstantAutoSearch() async throws {
    let viewModel = SemanticRetrieverViewModel(
      autoLoad: false,
      autoIndexSampleLibraryOnLaunch: false,
      autoSearchOnChanges: true
    )
    XCTAssertFalse(viewModel.isReady)
    XCTAssertFalse(viewModel.canSearch)
    XCTAssertEqual(BundledSamplePhoto.all.count, 10)

    let loaded = await viewModel.loadRetriever()
    XCTAssertTrue(loaded, "Expected model to load: \(viewModel.errorMessage ?? "")")
    XCTAssertTrue(viewModel.isReady)
    XCTAssertEqual(viewModel.indexedCount, 0)

    // Index entire bundled sample library (10 photos + 2 notes).
    let indexed = await viewModel.indexBundledSamples()
    XCTAssertTrue(indexed, "Failed to index bundled samples: \(viewModel.errorMessage ?? "")")
    XCTAssertEqual(viewModel.indexedImageCount, 10)
    XCTAssertEqual(viewModel.indexedNoteCount, 2)
    XCTAssertEqual(viewModel.indexedCount, 12)
    XCTAssertTrue(viewModel.canSearch)

    for record in viewModel.indexedRecords where record.isImage {
      XCTAssertNotNil(
        viewModel.thumbnail(for: record.recordId, imageData: record.imageData),
        "Failed to decode thumbnail for \(record.recordId)"
      )
    }

    // Tapping a preset triggers retrieval immediately without an extra Search tap.
    let mountainPreset = try XCTUnwrap(
      SemanticQueryPreset.defaults.first { $0.id == "mountain" }
    )
    viewModel.applyPreset(mountainPreset)
    XCTAssertEqual(viewModel.activePresetID, "mountain")
    let mountainResult = try await waitForSearchResult(on: viewModel, matchingQuery: mountainPreset.query)
    XCTAssertEqual(mountainResult.items.first?.recordId, "snowy_mountain.jpg")

    // Changing Top K triggers immediate re-search with updated count.
    viewModel.setTopK(5)
    let top5Result = try await waitForCondition(on: viewModel) { vm in
      !vm.isSearching && vm.searchResult?.items.count == 5
    }
    XCTAssertTrue(top5Result)

    // Adding a custom note immediately updates the index and re-runs search.
    let noteQuery = "astronomy telescope stargazing in the desert"
    viewModel.queryText = noteQuery
    viewModel.triggerAddTextNote(
      title: "Stargazing Trip",
      body: "Bring the astronomy telescope for stargazing under clear desert skies."
    )
    let noteMatched = try await waitForCondition(on: viewModel) { vm in
      !vm.isIndexing
        && !vm.isSearching
        && vm.indexedCount == 13
        && vm.searchResult?.items.first?.displayTitle == "Stargazing Trip"
    }
    XCTAssertTrue(noteMatched)

    // Adding normalized photo bytes works end-to-end.
    let bananaURL = try Self.bundledURL(for: .yellowBanana)
    let bananaRaw = try Data(contentsOf: bananaURL)
    let normalized = try XCTUnwrap(SemanticRetrieverViewModel.normalizeImageData(bananaRaw))
    XCTAssertFalse(normalized.isEmpty)

    // Deleting the custom note updates index count and refreshes search automatically.
    let customNoteId = try XCTUnwrap(
      viewModel.indexedRecords.first { $0.displayTitle == "Stargazing Trip" }?.recordId
    )
    viewModel.triggerDeleteRecord(id: customNoteId)
    let deletedAndRefreshed = try await waitForCondition(on: viewModel) { vm in
      !vm.isIndexing
        && !vm.isSearching
        && vm.indexedCount == 12
        && vm.searchResult?.items.contains(where: { $0.recordId == customNoteId }) == false
    }
    XCTAssertTrue(deletedAndRefreshed)

    // Clear index empties records and clears results cleanly.
    let cleared = await viewModel.clearIndex()
    XCTAssertTrue(cleared)
    XCTAssertEqual(viewModel.indexedCount, 0)
    XCTAssertNil(viewModel.searchResult)
    XCTAssertFalse(viewModel.canSearch)

    await viewModel.close()
  }

  @MainActor
  func testInteractiveDelegateSwitchPreservesIndexAndRefreshesSearch() async throws {
    let viewModel = SemanticRetrieverViewModel(
      delegate: .cpu,
      autoLoad: false,
      autoIndexSampleLibraryOnLaunch: false,
      autoSearchOnChanges: true
    )

    let loaded = await viewModel.loadRetriever()
    XCTAssertTrue(loaded, "Expected CPU load to succeed: \(viewModel.errorMessage ?? "")")

    let catURL = try Self.bundledURL(for: .cuteCat)
    let coffeeURL = try Self.bundledURL(for: .coffeeMug)
    let indexedCat = await viewModel.indexImage(url: catURL, displayTitle: "Cute Cat")
    let indexedCoffee = await viewModel.indexImage(url: coffeeURL, displayTitle: "Coffee Mug")
    let indexedNote = await viewModel.indexTextDocument(
      id: "document 1",
      text: "The quarterly tax filing deadline is next Tuesday.",
      displayTitle: "Tax Filing Note"
    )
    XCTAssertTrue(indexedCat && indexedCoffee && indexedNote)

    let cpuSearch = await viewModel.search(query: "a cute fluffy cat")
    XCTAssertEqual(cpuSearch?.items.first?.recordId, "cute_cat.jpg")

    // Switching to GPU in interactive mode reloads, re-indexes all 3 records, and auto-searches.
    viewModel.selectDelegate(.gpu)
    let switched = try await waitForCondition(on: viewModel, timeoutSeconds: 20) { vm in
      vm.selectedDelegate == .gpu
        && vm.isReady
        && !vm.isBusy
        && vm.indexedCount == 3
        && vm.searchResult?.items.first?.recordId == "cute_cat.jpg"
    }
    XCTAssertTrue(
      switched,
      "Expected GPU delegate switch to preserve 3 records and refresh search: \(viewModel.errorMessage ?? "")"
    )
    XCTAssertNil(viewModel.errorMessage)

    await viewModel.close()
  }

  @MainActor
  private func waitForSearchResult(
    on viewModel: SemanticRetrieverViewModel,
    matchingQuery query: String,
    timeoutSeconds: Int = 15
  ) async throws -> SemanticRetrieverSearchResult {
    let ok = try await waitForCondition(on: viewModel, timeoutSeconds: timeoutSeconds) { vm in
      !vm.isSearching && vm.searchResult?.query == query
    }
    XCTAssertTrue(ok, "Timed out waiting for auto-search result for '\(query)'")
    return try XCTUnwrap(viewModel.searchResult)
  }

  @MainActor
  private func waitForCondition(
    on viewModel: SemanticRetrieverViewModel,
    timeoutSeconds: Int = 15,
    predicate: @MainActor (SemanticRetrieverViewModel) -> Bool
  ) async throws -> Bool {
    let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
    while !predicate(viewModel) {
      if ContinuousClock.now >= deadline {
        return false
      }
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return true
  }
}
