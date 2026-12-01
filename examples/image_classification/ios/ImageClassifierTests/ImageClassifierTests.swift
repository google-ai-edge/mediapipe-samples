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
import CoreVideo
import MediaPipeSampleTesting
import MediaPipeSampleUI
import UIKit
import XCTest
@testable import ImageClassifier

final class ImageClassifierTests: XCTestCase {

  // MARK: - Helpers

  private func loadBundledPhoto(_ photo: BundledSamplePhoto) throws -> UIImage {
    let url = try XCTUnwrap(
      photo.url(in: .main),
      "Bundled photo '\(photo.id)' missing from app bundle."
    )
    return try XCTUnwrap(
      UIImage(contentsOfFile: url.path),
      "Failed to decode bundled photo '\(photo.id)'."
    )
  }

  private func loadCupTestImage() throws -> UIImage {
    let testBundle = Bundle(for: ImageClassifierTests.self)
    let url = try XCTUnwrap(
      testBundle.url(forResource: "cup", withExtension: "png"),
      "cup.png missing from ImageClassifierTests bundle."
    )
    return try XCTUnwrap(UIImage(contentsOfFile: url.path))
  }

  private func makeTestVideo(from images: [UIImage], frameDurationSeconds: Double = 0.4) async throws
    -> URL
  {
    let outputURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("image_classifier_test_\(UUID().uuidString).mp4")
    if FileManager.default.fileExists(atPath: outputURL.path) {
      try FileManager.default.removeItem(at: outputURL)
    }

    let size = CGSize(width: 320, height: 240)
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: Int(size.width),
      AVVideoHeightKey: Int(size.height),
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height),
      ]
    )

    XCTAssertTrue(writer.canAdd(input))
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    let timescale: CMTimeScale = 600
    let frameTicks = CMTimeValue((frameDurationSeconds * Double(timescale)).rounded())

    for (idx, image) in images.enumerated() {
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 5_000_000)
      }
      let pixelBuffer = try makePixelBuffer(from: image, size: size)
      let presentationTime = CMTime(value: CMTimeValue(idx) * frameTicks, timescale: timescale)
      XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: presentationTime))
    }

    input.markAsFinished()
    await writer.finishWriting()
    XCTAssertEqual(writer.status, .completed, "AVAssetWriter failed: \(String(describing: writer.error))")
    return outputURL
  }

  private func makePixelBuffer(from image: UIImage, size: CGSize) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      Int(size.width),
      Int(size.height),
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBuffer
    )
    XCTAssertEqual(status, kCVReturnSuccess)
    let buffer = try XCTUnwrap(pixelBuffer)

    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Little.rawValue
      | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(buffer),
        width: Int(size.width),
        height: Int(size.height),
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: colorSpace,
        bitmapInfo: bitmapInfo
      ),
      let cgImage = image.cgImage
    else {
      XCTFail("Failed to create CGContext for test video frame.")
      throw ImageClassifierError.invalidImage("Could not create test frame.")
    }

    context.draw(cgImage, in: CGRect(origin: .zero, size: size))
    return buffer
  }

  // MARK: - Release Validation Spec Tests (IMAGE Mode, Both Models)

  func testSpecBurgerAndCatBothModelsCPU() async throws {
    let burger = try loadBundledPhoto(.burger)
    let cat = try loadBundledPhoto(.tabbyCat)
    let stripedCatLabels: Set<String> = ["tabby", "tiger cat", "Egyptian cat"]

    for model in ImageClassifierModelOption.allCases {
      let helper = ImageClassifierHelper()
      let loadMs = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .image,
        maxResults: 4,
        scoreThreshold: 0.0
      )
      XCTAssertGreaterThan(loadMs, 0)

      let burgerResult = try await helper.classify(image: burger)
      XCTAssertEqual(burgerResult.headIndex, 0)
      XCTAssertEqual(burgerResult.runningMode, .image)
      XCTAssertLessThanOrEqual(burgerResult.categories.count, 4)
      let topBurger = try XCTUnwrap(burgerResult.topCategory)
      XCTAssertEqual(
        topBurger.categoryName,
        "cheeseburger",
        "[\(model.rawValue)] expected cheeseburger, got \(topBurger.categoryName) (\(topBurger.score))"
      )
      XCTAssertGreaterThanOrEqual(topBurger.score, 0.3)

      let catResult = try await helper.classify(image: cat)
      XCTAssertLessThanOrEqual(catResult.categories.count, 4)
      let topCat = try XCTUnwrap(catResult.topCategory)
      XCTAssertTrue(
        stripedCatLabels.contains(topCat.categoryName),
        "[\(model.rawValue)] expected striped cat label, got \(topCat.categoryName) (\(topCat.score))"
      )
      XCTAssertGreaterThanOrEqual(topCat.score, 0.15)
      let groupScore = catResult.categories
        .filter { stripedCatLabels.contains($0.categoryName) }
        .reduce(Float(0)) { $0 + $1.score }
      XCTAssertGreaterThanOrEqual(
        groupScore,
        0.4,
        "[\(model.rawValue)] striped cat group score too low: \(groupScore)"
      )

      await helper.close()
    }
  }

  func testLegacyCupImageBothModelsCPU() async throws {
    let cup = try loadCupTestImage()

    for model in ImageClassifierModelOption.allCases {
      let helper = ImageClassifierHelper()
      _ = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .image,
        maxResults: 3,
        scoreThreshold: 0.01
      )
      let result = try await helper.classify(image: cup)
      XCTAssertEqual(result.headIndex, 0)
      XCTAssertEqual(result.categories.count, 3)
      XCTAssertEqual(result.categories[0].index, 504)
      XCTAssertEqual(result.categories[0].categoryName, "coffee mug")
      XCTAssertGreaterThan(result.categories[0].score, 0.35)
      XCTAssertEqual(result.categories[1].index, 968)
      XCTAssertEqual(result.categories[1].categoryName, "cup")
      await helper.close()
    }
  }

  func testAllBundledSamplePhotosClassifyAccurately() async throws {
    let helper = ImageClassifierHelper()
    _ = try await helper.load(
      model: .efficientnetLite0,
      delegate: .cpu,
      runningMode: .image,
      maxResults: 3,
      scoreThreshold: 0.0
    )

    let expectedMatches: [(BundledSamplePhoto, Set<String>)] = [
      (.burger, ["cheeseburger"]),
      (.tabbyCat, ["tabby", "tiger cat", "Egyptian cat"]),
      (.coffeeMug, ["coffee mug", "cup", "espresso"]),
      (.yellowBanana, ["banana"]),
    ]

    for (photo, allowedTopLabels) in expectedMatches {
      let image = try loadBundledPhoto(photo)
      let result = try await helper.classify(image: image)
      let top = try XCTUnwrap(result.topCategory, "No predictions for \(photo.id)")
      XCTAssertTrue(
        allowedTopLabels.contains(top.categoryName),
        "Photo '\(photo.id)' top prediction was '\(top.categoryName)' (\(top.score)), expected one of \(allowedTopLabels)"
      )
    }

    await helper.close()
  }

  // MARK: - GPU Delegate Verification (Both Models)

  func testGpuDelegateBehaviorBothModels() async throws {
    let burger = try loadBundledPhoto(.burger)

    for model in ImageClassifierModelOption.allCases {
      let helper = ImageClassifierHelper()
      do {
        let loadMs = try await helper.load(
          model: model,
          delegate: .gpu,
          runningMode: .image,
          maxResults: 3,
          scoreThreshold: 0.0
        )
        let result = try await helper.classify(image: burger)
        let top = try XCTUnwrap(result.topCategory)
        print(
          "GPU_PROBE [\(model.rawValue)] SUCCEEDED: load=\(String(format: "%.1f", loadMs))ms, top=\(top.categoryName) (\(String(format: "%.3f", top.score)))"
        )
        XCTAssertEqual(top.categoryName, "cheeseburger")
        XCTAssertGreaterThanOrEqual(top.score, 0.3)
        XCTAssertTrue(
          model.supportsGpuInUI,
          "[\(model.rawValue)] GPU succeeded cleanly; supportsGpuInUI should match empirical result."
        )
      } catch let error as ImageClassifierError {
        print("GPU_PROBE [\(model.rawValue)] REJECTED: \(error.localizedDescription)")
        XCTAssertTrue(error.isGpuError, "Expected explicit gpuUnsupported error, got \(error)")
        XCTAssertFalse(
          model.supportsGpuInUI,
          "[\(model.rawValue)] GPU failed on iOS Simulator; MUST NOT expose GPU in Settings UI!"
        )
      }
      await helper.close()
    }
  }

  func testGpuDelegateVideoAndLiveStreamBothModels() async throws {
    let burger = try loadBundledPhoto(.burger)
    let cat = try loadBundledPhoto(.tabbyCat)
    let stripedCatLabels: Set<String> = ["tabby", "tiger cat", "Egyptian cat"]

    for model in ImageClassifierModelOption.allCases {
      guard model.supportsGpuInUI else { continue }

      // VIDEO mode on GPU
      let videoHelper = ImageClassifierHelper()
      _ = try await videoHelper.load(
        model: model,
        delegate: .gpu,
        runningMode: .video,
        maxResults: 4,
        scoreThreshold: 0.0
      )
      let frame0 = try await videoHelper.classifyVideoFrame(image: burger, timestampMs: 0)
      XCTAssertEqual(frame0.runningMode, .video)
      XCTAssertEqual(frame0.topCategory?.categoryName, "cheeseburger")
      let frame1 = try await videoHelper.classifyVideoFrame(image: cat, timestampMs: 300)
      XCTAssertTrue(stripedCatLabels.contains(frame1.topCategory?.categoryName ?? ""))
      await videoHelper.close()

      // LIVE_STREAM mode on GPU
      let liveHelper = ImageClassifierHelper()
      var continuationRef: AsyncStream<LiveClassificationEvent>.Continuation?
      let stream = AsyncStream<LiveClassificationEvent> { continuation in
        continuationRef = continuation
      }
      let continuation = try XCTUnwrap(continuationRef)
      _ = try await liveHelper.startLiveStream(
        model: model,
        delegate: .gpu,
        maxResults: 4,
        scoreThreshold: 0.0
      ) { event in
        continuation.yield(event)
      }
      try await liveHelper.classifyLiveStreamFrame(image: burger, timestampMs: 100)
      var iterator = stream.makeAsyncIterator()
      let event = await iterator.next()
      switch event {
      case .classification(let result):
        XCTAssertEqual(result.runningMode, .liveStream)
        XCTAssertEqual(result.topCategory?.categoryName, "cheeseburger")
      case .error(let message):
        XCTFail("[\(model.rawValue)] GPU live stream failed: \(message)")
      case nil:
        XCTFail("[\(model.rawValue)] GPU live stream ended unexpectedly.")
      }
      continuation.finish()
      await liveHelper.stopLiveStream()
      await liveHelper.close()
    }
  }

  // MARK: - VIDEO Mode Tests

  func testVideoFrameAndAssetClassificationBothModels() async throws {
    let burger = try loadBundledPhoto(.burger)
    let cat = try loadBundledPhoto(.tabbyCat)
    let stripedCatLabels: Set<String> = ["tabby", "tiger cat", "Egyptian cat"]

    let videoURL = try await makeTestVideo(from: [burger, burger, cat, cat], frameDurationSeconds: 0.35)
    defer { try? FileManager.default.removeItem(at: videoURL) }

    for model in ImageClassifierModelOption.allCases {
      let helper = ImageClassifierHelper()
      _ = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .video,
        maxResults: 4,
        scoreThreshold: 0.0
      )

      // Direct video frame API with monotonic timestamps
      let frame0 = try await helper.classifyVideoFrame(image: burger, timestampMs: 0)
      XCTAssertEqual(frame0.runningMode, .video)
      XCTAssertEqual(frame0.topCategory?.categoryName, "cheeseburger")

      let frame1 = try await helper.classifyVideoFrame(image: cat, timestampMs: 300)
      XCTAssertEqual(frame1.runningMode, .video)
      XCTAssertTrue(stripedCatLabels.contains(frame1.topCategory?.categoryName ?? ""))

      // End-to-end AVAsset video classification API
      let videoResult = try await helper.classifyVideo(
        at: videoURL,
        frameIntervalMs: 350,
        maxFrames: 10
      )
      XCTAssertGreaterThanOrEqual(videoResult.frames.count, 2)
      XCTAssertGreaterThan(videoResult.averageInferenceTimeMs, 0)
      XCTAssertEqual(videoResult.frames.first?.topCategory?.categoryName, "cheeseburger")

      // Verify monotonic frame timestamps
      for idx in 1..<videoResult.frames.count {
        XCTAssertGreaterThan(
          videoResult.frames[idx].timestampMs,
          videoResult.frames[idx - 1].timestampMs
        )
      }

      await helper.close()
    }
  }

  // MARK: - LIVE_STREAM Mode Tests

  func testLiveStreamClassificationBothModels() async throws {
    let burger = try loadBundledPhoto(.burger)
    let cat = try loadBundledPhoto(.tabbyCat)
    let stripedCatLabels: Set<String> = ["tabby", "tiger cat", "Egyptian cat"]

    for model in ImageClassifierModelOption.allCases {
      let helper = ImageClassifierHelper()
      var continuationRef: AsyncStream<LiveClassificationEvent>.Continuation?
      let stream = AsyncStream<LiveClassificationEvent> { continuation in
        continuationRef = continuation
      }
      let continuation = try XCTUnwrap(continuationRef)

      _ = try await helper.startLiveStream(
        model: model,
        delegate: .cpu,
        maxResults: 4,
        scoreThreshold: 0.0
      ) { event in
        continuation.yield(event)
      }

      try await helper.classifyLiveStreamFrame(image: burger, timestampMs: 100)
      var iterator = stream.makeAsyncIterator()
      let firstEvent = await iterator.next()
      switch firstEvent {
      case .classification(let result):
        XCTAssertEqual(result.runningMode, .liveStream)
        XCTAssertEqual(result.topCategory?.categoryName, "cheeseburger")
      case .error(let message):
        XCTFail("[\(model.rawValue)] Live stream burger frame failed: \(message)")
      case nil:
        XCTFail("[\(model.rawValue)] Live stream ended without delivering burger result.")
      }

      try await helper.classifyLiveStreamFrame(image: cat, timestampMs: 250)
      let secondEvent = await iterator.next()
      switch secondEvent {
      case .classification(let result):
        XCTAssertEqual(result.runningMode, .liveStream)
        XCTAssertTrue(stripedCatLabels.contains(result.topCategory?.categoryName ?? ""))
      case .error(let message):
        XCTFail("[\(model.rawValue)] Live stream cat frame failed: \(message)")
      case nil:
        XCTFail("[\(model.rawValue)] Live stream ended without delivering cat result.")
      }

      continuation.finish()
      await helper.stopLiveStream()
      await helper.close()
    }
  }

  // MARK: - Exhaustive UI Option Combinations & ViewModel Workflow

  @MainActor
  func testEveryUserSelectableUIOptionCombinationSucceeds() async throws {
    let viewModel = ImageClassifierViewModel(autoLoad: false, autoClassifyOnInitialLoad: false)
    let maxResultsOptions = [1, 3, 5]
    let thresholdOptions: [Float] = [0.0, 0.2, 0.8]

    for model in ImageClassifierModelOption.allCases {
      let uiDelegates: [ImageClassifierDelegateOption] =
        model.supportsGpuInUI ? [.cpu, .gpu] : [.cpu]

      for delegate in uiDelegates {
        for maxResults in maxResultsOptions {
          for threshold in thresholdOptions {
            let loaded = await viewModel.configure(
              model: model,
              delegate: delegate,
              maxResults: maxResults,
              scoreThreshold: threshold,
              runningMode: .image
            )
            XCTAssertTrue(
              loaded,
              "Failed to load model=\(model.rawValue) delegate=\(delegate.rawValue) maxResults=\(maxResults) threshold=\(threshold): \(String(describing: viewModel.errorMessage))"
            )
            XCTAssertTrue(viewModel.isReady)
            XCTAssertNil(viewModel.errorMessage)

            let result = await viewModel.classifyCurrentImage()
            let unwrapped = try XCTUnwrap(
              result,
              "Classification failed for model=\(model.rawValue) delegate=\(delegate.rawValue)"
            )
            XCTAssertNil(viewModel.errorMessage)
            XCTAssertLessThanOrEqual(unwrapped.categories.count, maxResults)
            if threshold > 0 {
              for category in unwrapped.categories {
                XCTAssertGreaterThanOrEqual(category.score, threshold - 1e-4)
              }
            } else {
              XCTAssertFalse(unwrapped.categories.isEmpty)
              XCTAssertEqual(unwrapped.topCategory?.categoryName, "cheeseburger")
            }
          }
        }
      }
    }

    await viewModel.close()
  }

  @MainActor
  func testViewModelGalleryAndCameraWorkflow() async throws {
    let viewModel = ImageClassifierViewModel(autoLoad: false, autoClassifyOnInitialLoad: false)

    // Default state
    XCTAssertEqual(viewModel.selectedTab, .gallery)
    XCTAssertEqual(viewModel.selectedModel, .efficientnetLite0)
    XCTAssertEqual(viewModel.selectedDelegate, .cpu)
    XCTAssertEqual(viewModel.gallerySource, .bundled(.burger))
    XCTAssertNotNil(viewModel.currentImage)

    let loaded = await viewModel.loadClassifier()
    XCTAssertTrue(loaded)

    // Switch sample photo and classify
    viewModel.selectBundledPhoto(.yellowBanana)
    XCTAssertEqual(viewModel.gallerySource, .bundled(.yellowBanana))
    let bananaResult = await viewModel.classifyCurrentImage()
    XCTAssertEqual(bananaResult?.topCategory?.categoryName, "banana")

    // Custom photo data path (JPEG bytes)
    let mugURL = try XCTUnwrap(BundledSamplePhoto.coffeeMug.url(in: .main))
    let mugData = try Data(contentsOf: mugURL)
    XCTAssertTrue(viewModel.selectCustomPhotoData(mugData, label: "Test Photo"))
    XCTAssertEqual(viewModel.gallerySource, .photoLibrary(label: "Test Photo"))
    let mugResult = await viewModel.classifyCurrentImage()
    XCTAssertNotNil(mugResult?.topCategory)

    // Option clamping
    _ = await viewModel.configure(maxResults: 99, scoreThreshold: 2.5)
    XCTAssertEqual(viewModel.maxResults, 5)
    XCTAssertEqual(viewModel.scoreThreshold, 0.9, accuracy: 0.001)

    _ = await viewModel.configure(maxResults: 0, scoreThreshold: -1.0)
    XCTAssertEqual(viewModel.maxResults, 1)
    XCTAssertEqual(viewModel.scoreThreshold, 0.0, accuracy: 0.001)

    // Camera tab gracefully reports unavailable on Simulator without crashing
    viewModel.selectTab(.camera)
    XCTAssertEqual(viewModel.selectedTab, .camera)
    #if targetEnvironment(simulator)
    XCTAssertEqual(viewModel.cameraAuthorization, .unavailable)
    XCTAssertFalse(viewModel.isCameraRunning)
    #endif
    viewModel.selectTab(.gallery)
    XCTAssertEqual(viewModel.selectedTab, .gallery)

    await viewModel.close()
  }
}
