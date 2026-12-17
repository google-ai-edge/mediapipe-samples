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

import CoreGraphics
import MediaPipeSampleTesting
import MediaPipeSampleUI
import XCTest
@testable import ImageEmbedder

final class ImageEmbedderTests: XCTestCase {
  private static func bundledURL(for photo: BundledSamplePhoto) throws -> URL {
    try XCTUnwrap(
      photo.url(in: .main),
      "Expected bundled sample image \(photo.resourceName).\(photo.fileExtension) in main bundle"
    )
  }

  private static func bundledImage(for photo: BundledSamplePhoto) throws -> CGImage {
    let url = try bundledURL(for: photo)
    return try XCTUnwrap(
      SampleImageIO.decodeUprightCGImage(at: url),
      "Failed to decode bundled image \(photo.id)"
    )
  }

  /// Validates the release-validation spec (`vision/image_embedder.json`) across both
  /// MobileNetV3 Small and MobileNetV3 Large in `IMAGE` mode (with spec quantized+L2 options
  /// as well as default float+L2 options).
  func testSpecSimilarityRangesAndOrderingImageModeBothModels() async throws {
    let burgerURL = try Self.bundledURL(for: .burger)
    let burgerCropURL = try Self.bundledURL(for: .burgerCrop)
    let catURL = try Self.bundledURL(for: .tabbyCat)

    for model in ImageEmbedderModelOption.allCases {
      for quantize in [true, false] {
        let helper = ImageEmbedderHelper()
        let loadMs = try await helper.load(
          model: model,
          delegate: .cpu,
          runningMode: .image,
          l2Normalize: true,
          quantize: quantize
        )
        XCTAssertGreaterThan(loadMs, 0)

        let cropMatch = try await helper.compare(
          .imageURL(burgerURL, label: "Burger"),
          .imageURL(burgerCropURL, label: "Burger Crop")
        )
        let identical = try await helper.compare(
          .imageURL(burgerURL, label: "Burger"),
          .imageURL(burgerURL, label: "Burger")
        )
        let burgerVsCat = try await helper.compare(
          .imageURL(burgerURL, label: "Burger"),
          .imageURL(catURL, label: "Tabby Cat")
        )

        XCTAssertEqual(cropMatch.dimensions, model.dimensions)
        XCTAssertEqual(cropMatch.isQuantized, quantize)
        XCTAssertEqual(cropMatch.runningMode, .image)

        // Spec step 1: burger vs burger_crop in [0.8, 1.0001]
        XCTAssertGreaterThanOrEqual(
          cropMatch.similarity,
          0.8,
          "[\(model.rawValue) q=\(quantize)] cropMatch=\(cropMatch.similarity) expected >= 0.8"
        )
        XCTAssertLessThanOrEqual(cropMatch.similarity, 1.0001)

        // Spec step 2: burger vs burger in [0.99, 1.0001]
        XCTAssertGreaterThanOrEqual(
          identical.similarity,
          0.99,
          "[\(model.rawValue) q=\(quantize)] identical=\(identical.similarity) expected >= 0.99"
        )
        XCTAssertLessThanOrEqual(identical.similarity, 1.0001)

        // Spec step 3: burger vs cat in [-1.0, 0.5]
        XCTAssertGreaterThanOrEqual(burgerVsCat.similarity, -1.0001)
        XCTAssertLessThanOrEqual(
          burgerVsCat.similarity,
          0.5,
          "[\(model.rawValue) q=\(quantize)] burgerVsCat=\(burgerVsCat.similarity) expected <= 0.5"
        )

        // Spec ordering: cropMatch exceeds burgerVsCat by at least 0.3
        XCTAssertGreaterThanOrEqual(
          cropMatch.similarity - burgerVsCat.similarity,
          0.3,
          "[\(model.rawValue) q=\(quantize)] expected cropMatch (\(cropMatch.similarity)) - burgerVsCat (\(burgerVsCat.similarity)) >= 0.3"
        )

        await helper.close()
      }
    }
  }

  /// Validates the release-validation spec (`vision/image_embedder.json`) in `VIDEO` mode across
  /// both MobileNetV3 Small and MobileNetV3 Large.
  func testSpecSimilarityRangesAndOrderingVideoModeBothModels() async throws {
    let burger = try Self.bundledImage(for: .burger)
    let burgerCrop = try Self.bundledImage(for: .burgerCrop)
    let cat = try Self.bundledImage(for: .tabbyCat)

    for model in ImageEmbedderModelOption.allCases {
      let helper = ImageEmbedderHelper()
      let loadMs = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .video,
        l2Normalize: true,
        quantize: true
      )
      XCTAssertGreaterThan(loadMs, 0)

      let cropMatch = try await helper.compareVideoPair(
        firstImage: burger,
        secondImage: burgerCrop,
        firstTimestampMs: 0,
        secondTimestampMs: 100
      )
      let identical = try await helper.compareVideoPair(
        firstImage: burger,
        secondImage: burger,
        firstTimestampMs: 200,
        secondTimestampMs: 300
      )
      let burgerVsCat = try await helper.compareVideoPair(
        firstImage: burger,
        secondImage: cat,
        firstTimestampMs: 400,
        secondTimestampMs: 500
      )

      XCTAssertEqual(cropMatch.runningMode, .video)
      XCTAssertEqual(cropMatch.dimensions, model.dimensions)
      XCTAssertTrue(cropMatch.isQuantized)

      XCTAssertGreaterThanOrEqual(cropMatch.similarity, 0.8)
      XCTAssertLessThanOrEqual(cropMatch.similarity, 1.0001)
      XCTAssertGreaterThanOrEqual(identical.similarity, 0.99)
      XCTAssertLessThanOrEqual(identical.similarity, 1.0001)
      XCTAssertGreaterThanOrEqual(burgerVsCat.similarity, -1.0001)
      XCTAssertLessThanOrEqual(burgerVsCat.similarity, 0.5)
      XCTAssertGreaterThanOrEqual(cropMatch.similarity - burgerVsCat.similarity, 0.3)

      // Also verify single video frame embedding API.
      let singleFrame = try await helper.embedVideoFrame(image: burger, timestampMs: 600)
      XCTAssertEqual(singleFrame.dimensions, model.dimensions)
      XCTAssertEqual(singleFrame.runningMode, .video)
      XCTAssertTrue(singleFrame.isQuantized)
      XCTAssertEqual(singleFrame.quantizedEmbedding?.count, model.dimensions)

      await helper.close()
    }
  }

  /// Validates `LIVE_STREAM` asynchronous comparison and live reference switching for both models.
  func testLiveStreamComparisonAndReferenceUpdateBothModels() async throws {
    let burger = try Self.bundledImage(for: .burger)
    let burgerCrop = try Self.bundledImage(for: .burgerCrop)
    let cat = try Self.bundledImage(for: .tabbyCat)

    for model in ImageEmbedderModelOption.allCases {
      let helper = ImageEmbedderHelper()
      let box = EventCollector()

      let loadMs = try await helper.startLiveStream(
        model: model,
        delegate: .cpu,
        l2Normalize: true,
        quantize: false,
        referenceImage: burger
      ) { event in
        box.append(event)
      }
      XCTAssertGreaterThan(loadMs, 0)

      // Frame 1: burgerCrop against burger reference -> high similarity.
      try await helper.embedLiveStreamFrame(image: burgerCrop, timestampMs: 100)
      let firstEvent = try await box.waitForCount(1, timeout: .seconds(10))
      guard case .comparison(let cropComparison) = firstEvent else {
        XCTFail("[\(model.rawValue)] Expected live comparison event, got: \(firstEvent)")
        return
      }
      XCTAssertEqual(cropComparison.runningMode, .liveStream)
      XCTAssertEqual(cropComparison.dimensions, model.dimensions)
      XCTAssertGreaterThanOrEqual(cropComparison.similarity, 0.8)

      // Switch live reference to tabbyCat and submit burgerCrop -> low similarity.
      try await helper.updateLiveReference(image: cat)
      try await helper.embedLiveStreamFrame(image: burgerCrop, timestampMs: 200)
      let secondEvent = try await box.waitForCount(2, timeout: .seconds(10))
      guard case .comparison(let mismatchComparison) = secondEvent else {
        XCTFail("[\(model.rawValue)] Expected live comparison event, got: \(secondEvent)")
        return
      }
      XCTAssertLessThanOrEqual(mismatchComparison.similarity, 0.5)
      XCTAssertGreaterThanOrEqual(cropComparison.similarity - mismatchComparison.similarity, 0.3)

      await helper.stopLiveStream()
      await helper.close()
    }
  }

  /// Validates all 4 combinations of `l2Normalize` × `quantize` and agreement with
  /// `MediaPipeSampleTesting.EmbeddingMetrics`.
  func testL2NormalizeAndQuantizeCombinationsAndEmbeddingMetricsAgreement() async throws {
    let burgerURL = try Self.bundledURL(for: .burger)
    let burgerCropURL = try Self.bundledURL(for: .burgerCrop)
    let helper = ImageEmbedderHelper()

    // 1) l2Normalize = true, quantize = false -> unit length & exact agreement with EmbeddingMetrics
    _ = try await helper.load(
      model: .mobilenetV3Small,
      delegate: .cpu,
      runningMode: .image,
      l2Normalize: true,
      quantize: false
    )
    let normBurger = try await helper.embed(imageURL: burgerURL)
    let normCrop = try await helper.embed(imageURL: burgerCropURL)
    let normBurgerFloats = try XCTUnwrap(normBurger.floatEmbedding)
    let normCropFloats = try XCTUnwrap(normCrop.floatEmbedding)
    XCTAssertNil(normBurger.quantizedEmbedding)
    XCTAssertEqual(normBurger.dimensions, 1024)
    XCTAssertTrue(EmbeddingMetrics.allFinite(normBurgerFloats))
    XCTAssertTrue(EmbeddingMetrics.allFinite(normCropFloats))
    XCTAssertEqual(normBurger.l2Norm, 1.0, accuracy: 1e-3)
    XCTAssertEqual(normCrop.l2Norm, 1.0, accuracy: 1e-3)

    let expectedSim = try EmbeddingMetrics.cosineSimilarity(normBurgerFloats, normCropFloats)
    let actualSim = try await helper.compare(
      .imageURL(burgerURL, label: "Burger"),
      .imageURL(burgerCropURL, label: "Burger Crop")
    )
    XCTAssertEqual(actualSim.similarity, expectedSim, accuracy: 1e-4)

    // 2) l2Normalize = false, quantize = false -> unnormalized float embeddings, same cosine score
    _ = try await helper.load(
      model: .mobilenetV3Small,
      delegate: .cpu,
      runningMode: .image,
      l2Normalize: false,
      quantize: false
    )
    let rawBurger = try await helper.embed(imageURL: burgerURL)
    let rawCrop = try await helper.embed(imageURL: burgerCropURL)
    let rawBurgerFloats = try XCTUnwrap(rawBurger.floatEmbedding)
    let rawCropFloats = try XCTUnwrap(rawCrop.floatEmbedding)
    XCTAssertTrue(EmbeddingMetrics.allFinite(rawBurgerFloats))
    XCTAssertGreaterThan(rawBurger.l2Norm, 1.5, "Unnormalized MobileNetV3 embeddings should have L2 norm > 1.5")

    let rawExpectedSim = try EmbeddingMetrics.cosineSimilarity(rawBurgerFloats, rawCropFloats)
    let rawActualSim = try await helper.compare(
      .imageURL(burgerURL, label: "Burger"),
      .imageURL(burgerCropURL, label: "Burger Crop")
    )
    XCTAssertEqual(rawActualSim.similarity, rawExpectedSim, accuracy: 1e-4)
    XCTAssertEqual(rawActualSim.similarity, actualSim.similarity, accuracy: 1e-3)

    // 3) quantize = true with both l2Normalize = true and l2Normalize = false
    for l2 in [true, false] {
      _ = try await helper.load(
        model: .mobilenetV3Small,
        delegate: .cpu,
        runningMode: .image,
        l2Normalize: l2,
        quantize: true
      )
      let quantizedVec = try await helper.embed(imageURL: burgerURL)
      XCTAssertNil(quantizedVec.floatEmbedding)
      XCTAssertEqual(quantizedVec.quantizedEmbedding?.count, 1024)
      XCTAssertTrue(quantizedVec.isQuantized)

      let quantizedComp = try await helper.compare(
        .imageURL(burgerURL, label: "Burger"),
        .imageURL(burgerCropURL, label: "Burger Crop")
      )
      XCTAssertTrue(quantizedComp.isQuantized)
      XCTAssertTrue(quantizedComp.similarity.isFinite)
      XCTAssertGreaterThanOrEqual(quantizedComp.similarity, 0.75)
    }

    await helper.close()
  }

  /// Explicitly tests GPU (Metal) delegate behavior on both MobileNetV3 Small and Large across
  /// `IMAGE`, `VIDEO`, and `LIVE_STREAM` running modes.
  func testGpuDelegateBehaviorBothModels() async throws {
    let burgerURL = try Self.bundledURL(for: .burger)
    let burgerCropURL = try Self.bundledURL(for: .burgerCrop)
    let catURL = try Self.bundledURL(for: .tabbyCat)
    let burger = try Self.bundledImage(for: .burger)
    let burgerCrop = try Self.bundledImage(for: .burgerCrop)

    for model in ImageEmbedderModelOption.allCases {
      let helper = ImageEmbedderHelper()
      if model.supportsGpuInUI {
        // 1) IMAGE mode on GPU
        let loadMs = try await helper.load(
          model: model,
          delegate: .gpu,
          runningMode: .image,
          l2Normalize: true,
          quantize: false
        )
        XCTAssertGreaterThan(loadMs, 0)

        let cropMatch = try await helper.compare(
          .imageURL(burgerURL, label: "Burger"),
          .imageURL(burgerCropURL, label: "Burger Crop")
        )
        let burgerVsCat = try await helper.compare(
          .imageURL(burgerURL, label: "Burger"),
          .imageURL(catURL, label: "Tabby Cat")
        )

        XCTAssertEqual(cropMatch.dimensions, model.dimensions)
        XCTAssertEqual(cropMatch.firstNorm, 1.0, accuracy: 1e-3)
        XCTAssertGreaterThanOrEqual(
          cropMatch.similarity,
          0.8,
          "[\(model.rawValue) GPU IMAGE] cropMatch=\(cropMatch.similarity)"
        )
        XCTAssertLessThanOrEqual(
          burgerVsCat.similarity,
          0.5,
          "[\(model.rawValue) GPU IMAGE] burgerVsCat=\(burgerVsCat.similarity)"
        )
        XCTAssertGreaterThanOrEqual(cropMatch.similarity - burgerVsCat.similarity, 0.3)

        // 2) VIDEO mode on GPU
        _ = try await helper.load(
          model: model,
          delegate: .gpu,
          runningMode: .video,
          l2Normalize: true,
          quantize: false
        )
        let videoMatch = try await helper.compareVideoPair(
          firstImage: burger,
          secondImage: burgerCrop,
          firstTimestampMs: 0,
          secondTimestampMs: 100
        )
        XCTAssertEqual(videoMatch.runningMode, .video)
        XCTAssertGreaterThanOrEqual(videoMatch.similarity, 0.8)

        // 3) LIVE_STREAM mode on GPU
        let collector = EventCollector()
        _ = try await helper.startLiveStream(
          model: model,
          delegate: .gpu,
          l2Normalize: true,
          quantize: false,
          referenceImage: burger
        ) { event in
          collector.append(event)
        }
        try await helper.embedLiveStreamFrame(image: burgerCrop, timestampMs: 100)
        let liveEvent = try await collector.waitForCount(1, timeout: .seconds(10))
        guard case .comparison(let liveMatch) = liveEvent else {
          XCTFail("[\(model.rawValue) GPU LIVE_STREAM] Unexpected event: \(liveEvent)")
          return
        }
        XCTAssertEqual(liveMatch.runningMode, .liveStream)
        XCTAssertGreaterThanOrEqual(liveMatch.similarity, 0.8)
        await helper.stopLiveStream()
      } else {
        // Verify programmatic GPU rejection surfaces gpuUnsupported without crashing.
        do {
          _ = try await helper.load(
            model: model,
            delegate: .gpu,
            runningMode: .image,
            l2Normalize: true,
            quantize: false
          )
        } catch let error as ImageEmbedderError {
          XCTAssertTrue(error.isGpuError)
        }
      }
      await helper.close()
    }
  }

  /// Exhaustively verifies EVERY user-selectable option combination in the Settings UI succeeds
  /// without error across all curated presets.
  @MainActor
  func testEveryUserSelectableOptionCombinationSucceedsWithoutError() async throws {
    let viewModel = ImageEmbedderViewModel(autoLoad: false)
    for model in ImageEmbedderModelOption.allCases {
      let allowedDelegates: [ImageEmbedderDelegateOption] =
        model.supportsGpuInUI ? ImageEmbedderDelegateOption.allCases : [.cpu]
      for delegate in allowedDelegates {
        for l2Normalize in [false, true] {
          for quantize in [false, true] {
            let loaded = await viewModel.configure(
              model: model,
              delegate: delegate,
              l2Normalize: l2Normalize,
              quantize: quantize
            )
            XCTAssertTrue(
              loaded,
              "Failed to load model=\(model.rawValue) delegate=\(delegate.rawValue) l2=\(l2Normalize) q=\(quantize): \(viewModel.errorMessage ?? "")"
            )
            XCTAssertTrue(viewModel.isReady)
            XCTAssertNil(viewModel.errorMessage)

            for preset in ImagePairPreset.defaults {
              viewModel.applyPreset(preset)
              XCTAssertEqual(viewModel.activePresetID, preset.id)
              let result = await viewModel.compare()
              let unwrapped = try XCTUnwrap(
                result,
                "Compare failed for model=\(model.rawValue) delegate=\(delegate.rawValue) preset=\(preset.id) l2=\(l2Normalize) q=\(quantize): \(viewModel.errorMessage ?? "")"
              )
              XCTAssertEqual(unwrapped.dimensions, model.dimensions)
              XCTAssertEqual(unwrapped.isQuantized, quantize)
              XCTAssertTrue(unwrapped.similarity.isFinite)
              XCTAssertGreaterThanOrEqual(unwrapped.similarity, -1.0001)
              XCTAssertLessThanOrEqual(unwrapped.similarity, 1.0001)
              XCTAssertNil(viewModel.errorMessage)
            }
          }
        }
      }
    }
  }

  /// Verifies instant zero-extra-click auto-comparison when tapping sample thumbnails, applying
  /// presets, or swapping slots.
  @MainActor
  func testAutoCompareTriggersImmediatelyOnThumbnailTapAndSwap() async throws {
    let viewModel = ImageEmbedderViewModel(
      autoLoad: false,
      autoCompareOnInitialLoad: false,
      autoCompareOnChanges: true
    )
    let loaded = await viewModel.loadEmbedder()
    XCTAssertTrue(loaded, "Expected model to load: \(viewModel.errorMessage ?? "")")
    XCTAssertNil(viewModel.result)

    // Tapping a sample thumbnail in Slot B immediately computes similarity without extra clicks.
    viewModel.selectSlotBSamplePhoto(.tabbyCat)

    let firstDeadline = ContinuousClock.now + .seconds(10)
    while viewModel.result == nil || viewModel.isComparing {
      if ContinuousClock.now >= firstDeadline {
        XCTFail("Timed out waiting for automatic comparison after selecting Slot B thumbnail")
        return
      }
      try? await Task.sleep(nanoseconds: 30_000_000)
    }

    let mismatchResult = try XCTUnwrap(viewModel.result)
    XCTAssertLessThanOrEqual(mismatchResult.similarity, 0.5)
    XCTAssertNil(viewModel.errorMessage)

    // Switching Slot B to Burger Crop immediately updates similarity to a strong match.
    viewModel.selectSlotBSamplePhoto(.burgerCrop)
    let secondDeadline = ContinuousClock.now + .seconds(10)
    while viewModel.result == mismatchResult || viewModel.isComparing {
      if ContinuousClock.now >= secondDeadline {
        XCTFail("Timed out waiting for updated similarity after switching Slot B thumbnail")
        return
      }
      try? await Task.sleep(nanoseconds: 30_000_000)
    }

    let matchResult = try XCTUnwrap(viewModel.result)
    XCTAssertGreaterThanOrEqual(matchResult.similarity, 0.8)
    XCTAssertGreaterThan(
      matchResult.similarity - mismatchResult.similarity,
      0.3,
      "Expected Burger Crop (\(matchResult.similarity)) to beat Tabby Cat (\(mismatchResult.similarity))"
    )
  }

  /// Verifies all bundled sample photos decode cleanly, custom photo normalization works,
  /// swapping updates slots, and switching to the Camera tab on Simulator falls back gracefully.
  @MainActor
  func testViewModelBundledPhotosCustomNormalizationAndSimulatorCameraFallback() async throws {
    let viewModel = ImageEmbedderViewModel(autoLoad: false)
    XCTAssertFalse(viewModel.isReady)
    XCTAssertFalse(viewModel.canCompare)

    // Verify all 9 bundled sample photos exist and produce thumbnails + display images.
    XCTAssertEqual(BundledSamplePhoto.all.count, 9)
    for photo in BundledSamplePhoto.all {
      XCTAssertNotNil(photo.url(in: .main), "Missing bundled photo \(photo.id)")
      XCTAssertNotNil(viewModel.thumbnail(for: photo), "Failed to decode thumbnail for \(photo.id)")
      XCTAssertNotNil(
        viewModel.displayImage(for: ImageSlotState(samplePhoto: photo)),
        "Failed to decode display image for \(photo.id)"
      )
    }

    let loaded = await viewModel.loadEmbedder()
    XCTAssertTrue(loaded, "Expected model to load: \(viewModel.errorMessage ?? "")")
    XCTAssertTrue(viewModel.canCompare)

    let initialRaw = await viewModel.compare()
    let initial = try XCTUnwrap(initialRaw)
    XCTAssertGreaterThanOrEqual(initial.similarity, 0.8)

    // Swapping slots swaps A and B and clears stale result when autoCompareOnChanges is false.
    let beforeA = viewModel.slotA
    let beforeB = viewModel.slotB
    viewModel.swapInputs()
    XCTAssertEqual(viewModel.slotA, beforeB)
    XCTAssertEqual(viewModel.slotB, beforeA)
    XCTAssertNil(viewModel.result)

    // Custom photo ingestion via normalized JPEG bytes.
    let pizzaURL = try Self.bundledURL(for: .americanPizza)
    let rawPizzaBytes = try Data(contentsOf: pizzaURL)
    XCTAssertTrue(viewModel.setSlotACustomImageData(rawPizzaBytes, label: "My Pizza"))
    XCTAssertTrue(viewModel.slotA.isUsingCustomMedia)
    XCTAssertEqual(viewModel.slotA.activeLabel, "My Pizza")
    XCTAssertNotNil(viewModel.displayImage(for: viewModel.slotA))

    viewModel.selectSlotBSamplePhoto(.italyPizza)
    let pizzaRaw = await viewModel.compare()
    let pizzaComparison = try XCTUnwrap(pizzaRaw)
    XCTAssertEqual(pizzaComparison.dimensions, 1024)
    XCTAssertTrue(pizzaComparison.similarity.isFinite)

    // Selecting a bundled sample clears custom image.
    viewModel.selectSlotASamplePhoto(.coffeeMug)
    XCTAssertFalse(viewModel.slotA.isUsingCustomMedia)
    XCTAssertEqual(viewModel.slotA.samplePhoto, .coffeeMug)

    #if targetEnvironment(simulator)
    // Switching to Camera tab on Simulator reports unavailable without crashing.
    viewModel.selectTab(.camera)
    XCTAssertEqual(viewModel.cameraAuthorization, .unavailable)
    XCTAssertFalse(viewModel.isCameraRunning)
    viewModel.selectTab(.compare)
    XCTAssertEqual(viewModel.selectedTab, .compare)
    #endif
  }
}

// MARK: - Thread-Safe Event Collector for Live Stream Tests

private final class EventCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [LiveEmbeddingComparisonEvent] = []

  func append(_ event: LiveEmbeddingComparisonEvent) {
    lock.withLock {
      events.append(event)
    }
  }

  private func eventIfAvailable(at index: Int) -> LiveEmbeddingComparisonEvent? {
    lock.withLock {
      events.count > index ? events[index] : nil
    }
  }

  func waitForCount(
    _ targetCount: Int,
    timeout: Duration
  ) async throws -> LiveEmbeddingComparisonEvent {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if let value = eventIfAvailable(at: targetCount - 1) {
        return value
      }
      try await Task.sleep(nanoseconds: 25_000_000)
    }
    throw NSError(
      domain: "ImageEmbedderTests",
      code: 1,
      userInfo: [
        NSLocalizedDescriptionKey: "Timed out waiting for live stream event #\(targetCount)"
      ]
    )
  }
}
