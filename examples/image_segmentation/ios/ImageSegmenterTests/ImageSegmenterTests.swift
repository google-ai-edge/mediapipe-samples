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
import CoreMedia
import CoreVideo
import XCTest
@testable import ImageSegmenter

final class ImageSegmenterTests: XCTestCase {
  // MARK: - Helpers

  private func loadSampleImage(_ photo: ImageSegmenterSamplePhoto) throws -> CGImage {
    let image = try XCTUnwrap(
      ImageSegmenterViewModel.loadBundledPhoto(photo, in: .main),
      "Missing bundled sample photo \(photo.resourceName).\(photo.fileExtension)"
    )
    return image
  }

  private func assertCentroid(
    _ centroid: NormalizedPoint?,
    minX: Double,
    maxX: Double,
    minY: Double,
    maxY: Double,
    label: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    guard let centroid else {
      XCTFail("Expected centroid for '\(label)'", file: file, line: line)
      return
    }
    XCTAssertGreaterThanOrEqual(centroid.x, minX, "\(label) centroid.x too small", file: file, line: line)
    XCTAssertLessThanOrEqual(centroid.x, maxX, "\(label) centroid.x too large", file: file, line: line)
    XCTAssertGreaterThanOrEqual(centroid.y, minY, "\(label) centroid.y too small", file: file, line: line)
    XCTAssertLessThanOrEqual(centroid.y, maxY, "\(label) centroid.y too large", file: file, line: line)
  }

  // MARK: - Spec Tests for All 5 Models (Category + Confidence Masks)

  func testDeepLabV3CategoryAndConfidenceSpec() async throws {
    let helper = ImageSegmenterHelper()
    let loaded = try await helper.load(
      model: .deepLabV3,
      delegate: .cpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: true
    )
    XCTAssertEqual(loaded.labels.count, 21)

    let image = try loadSampleImage(.horseAndRiders)
    let output = try await helper.segment(image: image)

    XCTAssertEqual(output.labels.count, 21)
    XCTAssertNotNil(output.categoryMaskData)
    XCTAssertEqual(output.width, image.width)
    XCTAssertEqual(output.height, image.height)

    let person = try XCTUnwrap(output.classStats(labeled: "person"))
    XCTAssertGreaterThanOrEqual(person.fraction, 0.20)
    XCTAssertLessThanOrEqual(person.fraction, 0.45)
    assertCentroid(person.centroid, minX: 0.15, maxX: 0.45, minY: 0.40, maxY: 0.70, label: "person")

    let horse = try XCTUnwrap(output.classStats(labeled: "horse"))
    XCTAssertGreaterThanOrEqual(horse.fraction, 0.15)
    XCTAssertLessThanOrEqual(horse.fraction, 0.40)
    assertCentroid(horse.centroid, minX: 0.45, maxX: 0.80, minY: 0.60, maxY: 0.90, label: "horse")

    let background = try XCTUnwrap(output.classStats(labeled: "background"))
    XCTAssertGreaterThanOrEqual(background.fraction, 0.25)
    XCTAssertLessThanOrEqual(background.fraction, 0.50)

    let otherFraction = output.classes
      .filter { !["person", "horse", "background"].contains($0.label.lowercased()) }
      .reduce(0.0) { $0 + $1.fraction }
    XCTAssertLessThanOrEqual(otherFraction, 0.03)

    let personConf = try XCTUnwrap(output.confidenceStats(labeled: "person"))
    XCTAssertGreaterThanOrEqual(personConf.activeFraction, 0.20)
    XCTAssertLessThanOrEqual(personConf.activeFraction, 0.45)
    XCTAssertGreaterThanOrEqual(personConf.peakConfidence, 0.80)
    assertCentroid(personConf.centroid, minX: 0.15, maxX: 0.45, minY: 0.40, maxY: 0.70, label: "person confidence")
  }

  func testHairSegmenterCategoryAndConfidenceSpec() async throws {
    let helper = ImageSegmenterHelper()
    let loaded = try await helper.load(
      model: .hairSegmenter,
      delegate: .cpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: true
    )
    XCTAssertEqual(loaded.labels.count, 2)

    let image = try loadSampleImage(.businessPerson)
    let output = try await helper.segment(image: image)

    let hair = try XCTUnwrap(output.classStats(labeled: "hair"))
    XCTAssertGreaterThanOrEqual(hair.fraction, 0.01)
    XCTAssertLessThanOrEqual(hair.fraction, 0.08)
    assertCentroid(hair.centroid, minX: 0.35, maxX: 0.65, minY: 0.02, maxY: 0.22, label: "hair")

    let background = try XCTUnwrap(output.classStats(labeled: "background"))
    XCTAssertGreaterThanOrEqual(background.fraction, 0.92)
    XCTAssertLessThanOrEqual(background.fraction, 0.99)

    let hairConf = try XCTUnwrap(output.confidenceStats(labeled: "hair"))
    XCTAssertGreaterThanOrEqual(hairConf.activeFraction, 0.01)
    XCTAssertLessThanOrEqual(hairConf.activeFraction, 0.08)
    XCTAssertGreaterThanOrEqual(hairConf.peakConfidence, 0.80)
    assertCentroid(hairConf.centroid, minX: 0.35, maxX: 0.65, minY: 0.02, maxY: 0.22, label: "hair confidence")
  }

  func testSelfieSegmenterSquareAndLandscapeSpec() async throws {
    let image = try loadSampleImage(.businessPerson)
    let helper = ImageSegmenterHelper()

    for model in [ImageSegmenterModelOption.selfieSegmenter, .selfieSegmenterLandscape] {
      let loaded = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .image,
        outputCategoryMask: true,
        outputConfidenceMasks: true
      )
      XCTAssertEqual(loaded.labels.count, 1, "\(model.rawValue) expected 1 metadata label")

      let output = try await helper.segment(image: image)

      let selfie = try XCTUnwrap(output.classStats(labeled: "selfie"), "\(model.rawValue) missing selfie class")
      XCTAssertFalse(selfie.isBackground)
      XCTAssertGreaterThanOrEqual(selfie.fraction, 0.40, "\(model.rawValue)")
      XCTAssertLessThanOrEqual(selfie.fraction, 0.70, "\(model.rawValue)")
      assertCentroid(selfie.centroid, minX: 0.35, maxX: 0.65, minY: 0.45, maxY: 0.80, label: "\(model.rawValue) selfie")

      let background = try XCTUnwrap(output.classStats(labeled: "background"), "\(model.rawValue) missing background")
      XCTAssertTrue(background.isBackground)
      XCTAssertGreaterThanOrEqual(background.fraction, 0.30, "\(model.rawValue)")
      XCTAssertLessThanOrEqual(background.fraction, 0.60, "\(model.rawValue)")

      let selfieConf = try XCTUnwrap(output.confidenceStats(labeled: "selfie"), "\(model.rawValue) missing confidence")
      XCTAssertGreaterThanOrEqual(selfieConf.activeFraction, 0.40, "\(model.rawValue)")
      XCTAssertLessThanOrEqual(selfieConf.activeFraction, 0.70, "\(model.rawValue)")
      XCTAssertGreaterThanOrEqual(selfieConf.peakConfidence, 0.80, "\(model.rawValue)")
      assertCentroid(selfieConf.centroid, minX: 0.35, maxX: 0.65, minY: 0.45, maxY: 0.80, label: "\(model.rawValue) conf")
    }
  }

  func testSelfieMulticlassCategoryAndConfidenceSpec() async throws {
    let helper = ImageSegmenterHelper()
    let loaded = try await helper.load(
      model: .selfieMulticlass,
      delegate: .cpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: true
    )
    XCTAssertEqual(loaded.labels.count, 6)

    let image = try loadSampleImage(.businessPerson)
    let output = try await helper.segment(image: image)

    let background = try XCTUnwrap(output.classStats(labeled: "background"))
    XCTAssertGreaterThanOrEqual(background.fraction, 0.30)
    XCTAssertLessThanOrEqual(background.fraction, 0.60)

    let hair = try XCTUnwrap(output.classStats(labeled: "hair"))
    XCTAssertGreaterThanOrEqual(hair.fraction, 0.01)
    XCTAssertLessThanOrEqual(hair.fraction, 0.08)
    assertCentroid(hair.centroid, minX: 0.35, maxX: 0.65, minY: 0.02, maxY: 0.22, label: "hair")

    let bodySkin = try XCTUnwrap(output.classStats(labeled: "body-skin"))
    XCTAssertGreaterThanOrEqual(bodySkin.fraction, 0.02)
    XCTAssertLessThanOrEqual(bodySkin.fraction, 0.12)
    assertCentroid(bodySkin.centroid, minX: 0.30, maxX: 0.65, minY: 0.40, maxY: 0.75, label: "body-skin")

    let faceSkin = try XCTUnwrap(output.classStats(labeled: "face-skin"))
    XCTAssertGreaterThanOrEqual(faceSkin.fraction, 0.03)
    XCTAssertLessThanOrEqual(faceSkin.fraction, 0.12)
    assertCentroid(faceSkin.centroid, minX: 0.40, maxX: 0.62, minY: 0.12, maxY: 0.35, label: "face-skin")

    let clothes = try XCTUnwrap(output.classStats(labeled: "clothes"))
    XCTAssertGreaterThanOrEqual(clothes.fraction, 0.25)
    XCTAssertLessThanOrEqual(clothes.fraction, 0.55)
    assertCentroid(clothes.centroid, minX: 0.35, maxX: 0.65, minY: 0.55, maxY: 0.85, label: "clothes")

    let clothesConf = try XCTUnwrap(output.confidenceStats(labeled: "clothes"))
    XCTAssertGreaterThanOrEqual(clothesConf.activeFraction, 0.25)
    XCTAssertLessThanOrEqual(clothesConf.activeFraction, 0.55)
    XCTAssertGreaterThanOrEqual(clothesConf.peakConfidence, 0.80)
    assertCentroid(clothesConf.centroid, minX: 0.35, maxX: 0.65, minY: 0.55, maxY: 0.85, label: "clothes conf")
  }

  // MARK: - Running Modes (IMAGE, VIDEO, LIVE_STREAM) & Output Configurations

  func testCategoryOnlyAndConfidenceOnlyMaskConfigurations() async throws {
    let helper = ImageSegmenterHelper()
    let image = try loadSampleImage(.horseAndRiders)

    _ = try await helper.load(
      model: .deepLabV3,
      delegate: .cpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: false
    )
    let categoryOnly = try await helper.segment(image: image)
    XCTAssertNotNil(categoryOnly.categoryMaskData)
    XCTAssertTrue(categoryOnly.confidenceStats.isEmpty)
    XCTAssertNotNil(categoryOnly.classStats(labeled: "person"))
    XCTAssertNotNil(categoryOnly.classStats(labeled: "horse"))

    _ = try await helper.load(
      model: .deepLabV3,
      delegate: .cpu,
      runningMode: .image,
      outputCategoryMask: false,
      outputConfidenceMasks: true
    )
    let confidenceOnly = try await helper.segment(image: image)
    XCTAssertNil(confidenceOnly.categoryMaskData)
    XCTAssertEqual(confidenceOnly.confidenceStats.count, 21)
    XCTAssertNotNil(confidenceOnly.confidenceStats(labeled: "person"))
    let renderedFallback = SegmentationMaskRenderer.renderMaskImage(
      for: confidenceOnly,
      style: .confidence
    )
    XCTAssertNotNil(renderedFallback)
  }

  func testVideoRunningModeMonotonicFrames() async throws {
    let image = try loadSampleImage(.horseAndRiders)
    let viewModel = await MainActor.run {
      ImageSegmenterViewModel(
        model: .deepLabV3,
        delegate: .cpu,
        runningMode: .video,
        outputCategoryMask: true,
        outputConfidenceMasks: false
      )
    }

    await viewModel.loadSegmenter()
    let isReady = await MainActor.run { viewModel.isModelReady }
    XCTAssertTrue(isReady)

    var lastOutput: ImageSegmenterOutput?
    for ts in [0, 33, 66] {
      lastOutput = await viewModel.segmentVideoFrame(image: image, timestampMs: ts)
      XCTAssertNotNil(lastOutput)
      XCTAssertEqual(lastOutput?.timestampMs, ts)
    }

    let finalOutput = try XCTUnwrap(lastOutput)
    XCTAssertNotNil(finalOutput.classStats(labeled: "person"))
    XCTAssertNotNil(finalOutput.classStats(labeled: "horse"))
  }

  func testLiveStreamRunningModeDeliversAsyncResult() async throws {
    let image = try loadSampleImage(.catAndDog)
    let viewModel = await MainActor.run {
      ImageSegmenterViewModel(
        model: .deepLabV3,
        delegate: .cpu,
        runningMode: .liveStream,
        outputCategoryMask: true,
        outputConfidenceMasks: false
      )
    }

    await viewModel.loadSegmenter()
    let isReady = await MainActor.run { viewModel.isModelReady }
    XCTAssertTrue(isReady)

    let output = await viewModel.segmentLiveStreamFrame(image: image, timestampMs: 100)
    let unwrapped = try XCTUnwrap(output)
    XCTAssertEqual(unwrapped.timestampMs, 100)
    XCTAssertNotNil(unwrapped.categoryMaskData)
    XCTAssertNotNil(unwrapped.classStats(labeled: "dog"))
  }

  private func makeBGRAPixelSampleBuffer(from image: CGImage, width: Int, height: Int) throws -> CMSampleBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBuffer
    )
    guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
      throw NSError(domain: "ImageSegmenterTests", code: Int(status), userInfo: nil)
    }

    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let baseAddress = CVPixelBufferGetBaseAddress(buffer),
      let context = CGContext(
        data: baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
      )
    else {
      throw NSError(domain: "ImageSegmenterTests", code: -1, userInfo: nil)
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

    var formatDescription: CMVideoFormatDescription?
    let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: buffer,
      formatDescriptionOut: &formatDescription
    )
    guard fmtStatus == noErr, let formatDesc = formatDescription else {
      throw NSError(domain: "ImageSegmenterTests", code: Int(fmtStatus), userInfo: nil)
    }

    var timing = CMSampleTimingInfo(
      duration: .invalid,
      presentationTimeStamp: CMTime(value: 0, timescale: 1000),
      decodeTimeStamp: .invalid
    )
    var sampleBuffer: CMSampleBuffer?
    let sbStatus = CMSampleBufferCreateReadyWithImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: buffer,
      formatDescription: formatDesc,
      sampleTiming: &timing,
      sampleBufferOut: &sampleBuffer
    )
    guard sbStatus == noErr, let created = sampleBuffer else {
      throw NSError(domain: "ImageSegmenterTests", code: Int(sbStatus), userInfo: nil)
    }
    return created
  }

  func testLiveStreamMultipleFramesDownscaleAndReloadInvalidation() async throws {
    let landscape = ImageSegmenterHelper.liveStreamTargetSize(width: 1280, height: 720)
    XCTAssertEqual(landscape.width, 512)
    XCTAssertEqual(landscape.height, 288)

    let hd1080 = ImageSegmenterHelper.liveStreamTargetSize(width: 1920, height: 1080)
    XCTAssertEqual(hd1080.width, 512)
    XCTAssertEqual(hd1080.height, 288)

    let portrait = ImageSegmenterHelper.liveStreamTargetSize(width: 720, height: 1280)
    XCTAssertEqual(portrait.width, 288)
    XCTAssertEqual(portrait.height, 512)

    let small = ImageSegmenterHelper.liveStreamTargetSize(width: 320, height: 240)
    XCTAssertEqual(small.width, 320)
    XCTAssertEqual(small.height, 240)

    let catDog = try loadSampleImage(.catAndDog)
    let horseRiders = try loadSampleImage(.horseAndRiders)
    let sampleBufferCatDog = try makeBGRAPixelSampleBuffer(from: catDog, width: 1280, height: 720)
    let sampleBufferHorse = try makeBGRAPixelSampleBuffer(from: horseRiders, width: 1280, height: 720)

    let helper = ImageSegmenterHelper()
    var nextTimestampMs = 100

    for delegate in [ImageSegmenterDelegateOption.cpu, .gpu] {
      _ = try await helper.load(
        model: .deepLabV3,
        delegate: delegate,
        runningMode: .liveStream,
        outputCategoryMask: true,
        outputConfidenceMasks: false
      )

      let sequence: [(buffer: CMSampleBuffer, expectedLabel: String)] = [
        (sampleBufferCatDog, "dog"),
        (sampleBufferHorse, "horse"),
        (sampleBufferCatDog, "dog"),
        (sampleBufferHorse, "horse"),
      ]

      for (frameIdx, entry) in sequence.enumerated() {
        let ts = nextTimestampMs
        nextTimestampMs += 33

        let output: ImageSegmenterOutput = try await withCheckedThrowingContinuation { continuation in
          helper.setLiveStreamHandler { result in
            helper.setLiveStreamHandler(nil)
            continuation.resume(with: result)
          }
          do {
            try helper.segmentLiveStreamSampleBuffer(
              entry.buffer,
              orientation: .up,
              timestampInMilliseconds: ts
            )
          } catch {
            helper.setLiveStreamHandler(nil)
            continuation.resume(throwing: error)
          }
        }

        XCTAssertEqual(output.delegate, delegate)
        XCTAssertEqual(output.timestampMs, ts, "Mismatch at frame \(frameIdx) on \(delegate)")
        XCTAssertEqual(output.width, 512, "Expected downscaled width at frame \(frameIdx) on \(delegate)")
        XCTAssertEqual(output.height, 288, "Expected downscaled height at frame \(frameIdx) on \(delegate)")
        XCTAssertNotNil(
          output.classStats(labeled: entry.expectedLabel),
          "Expected '\(entry.expectedLabel)' at frame \(frameIdx) on \(delegate)"
        )
      }
    }
  }

  // MARK: - Per-Model GPU Delegate Probe & Exhaustive UI Option Matrix

  func testGpuDelegateAccuracyAcrossAllFiveModels() async throws {
    let horseImage = try loadSampleImage(.horseAndRiders)
    let portraitImage = try loadSampleImage(.businessPerson)
    let helper = ImageSegmenterHelper()

    // 1. DeepLab V3 GPU
    _ = try await helper.load(
      model: .deepLabV3,
      delegate: .gpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: true
    )
    let deepLabOut = try await helper.segment(image: horseImage)
    let person = try XCTUnwrap(deepLabOut.classStats(labeled: "person"))
    let horse = try XCTUnwrap(deepLabOut.classStats(labeled: "horse"))
    XCTAssertGreaterThanOrEqual(person.fraction, 0.20)
    XCTAssertLessThanOrEqual(person.fraction, 0.45)
    XCTAssertGreaterThanOrEqual(horse.fraction, 0.15)
    XCTAssertLessThanOrEqual(horse.fraction, 0.40)

    // 2. Hair Segmenter GPU
    _ = try await helper.load(
      model: .hairSegmenter,
      delegate: .gpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: true
    )
    let hairOut = try await helper.segment(image: portraitImage)
    let hair = try XCTUnwrap(hairOut.classStats(labeled: "hair"))
    XCTAssertGreaterThanOrEqual(hair.fraction, 0.01)
    XCTAssertLessThanOrEqual(hair.fraction, 0.08)

    // 3 & 4. Selfie Square & Landscape GPU
    for selfieModel in [ImageSegmenterModelOption.selfieSegmenter, .selfieSegmenterLandscape] {
      _ = try await helper.load(
        model: selfieModel,
        delegate: .gpu,
        runningMode: .image,
        outputCategoryMask: true,
        outputConfidenceMasks: true
      )
      let out = try await helper.segment(image: portraitImage)
      let selfie = try XCTUnwrap(out.classStats(labeled: "selfie"))
      XCTAssertGreaterThanOrEqual(selfie.fraction, 0.40)
      XCTAssertLessThanOrEqual(selfie.fraction, 0.70)
    }

    // 5. Selfie Multiclass GPU
    _ = try await helper.load(
      model: .selfieMulticlass,
      delegate: .gpu,
      runningMode: .image,
      outputCategoryMask: true,
      outputConfidenceMasks: true
    )
    let multiOut = try await helper.segment(image: portraitImage)
    let clothes = try XCTUnwrap(multiOut.classStats(labeled: "clothes"))
    let faceSkin = try XCTUnwrap(multiOut.classStats(labeled: "face-skin"))
    XCTAssertGreaterThanOrEqual(clothes.fraction, 0.25)
    XCTAssertLessThanOrEqual(clothes.fraction, 0.55)
    XCTAssertGreaterThanOrEqual(faceSkin.fraction, 0.03)
    XCTAssertLessThanOrEqual(faceSkin.fraction, 0.12)
  }

  func testAllUserSelectableModelDelegateAndDisplayStyleCombinations() async throws {
    let image = try loadSampleImage(.catAndDog)
    let viewModel = await MainActor.run { ImageSegmenterViewModel() }

    for model in ImageSegmenterModelOption.allCases {
      let uiDelegates: [ImageSegmenterDelegateOption] = model.supportsGpuInUI ? [.cpu, .gpu] : [.cpu]
      for delegate in uiDelegates {
        await viewModel.configure(
          model: model,
          delegate: delegate,
          runningMode: .image,
          outputCategoryMask: true,
          outputConfidenceMasks: true
        )

        let ready = await MainActor.run { viewModel.isModelReady }
        let err = await MainActor.run { viewModel.errorMessage }
        XCTAssertTrue(ready, "Expected \(model.rawValue) on \(delegate.rawValue) to load cleanly; error: \(err ?? "none")")

        let output = await viewModel.segment(image: image)
        let unwrapped = try XCTUnwrap(output, "Expected inference success for \(model.rawValue) on \(delegate.rawValue)")
        XCTAssertFalse(unwrapped.classes.isEmpty)

        for style in ImageSegmenterDisplayStyle.allCases {
          await MainActor.run {
            viewModel.setDisplayStyle(style)
          }
          let maskImage = await MainActor.run { viewModel.renderedMaskImage }
          XCTAssertNotNil(
            maskImage,
            "Expected rendered mask for \(model.rawValue)/\(delegate.rawValue)/\(style.rawValue)"
          )
        }
      }
    }
  }

  func testAllBundledSamplePhotosLoadAndRender() async throws {
    let viewModel = await MainActor.run { ImageSegmenterViewModel() }
    await viewModel.loadSegmenter()

    for sample in ImageSegmenterSamplePhoto.all {
      let photo = try loadSampleImage(sample)
      let output = await viewModel.segment(image: photo)
      let unwrapped = try XCTUnwrap(output, "Failed to segment bundled sample \(sample.id)")
      XCTAssertFalse(unwrapped.foregroundClasses.isEmpty, "Expected foreground detections in \(sample.id)")
      let renderedOverlay = SegmentationMaskRenderer.renderMaskImage(
        for: unwrapped,
        style: .overlay,
        highlightedCategoryIndex: unwrapped.foregroundClasses.first?.categoryIndex
      )
      XCTAssertNotNil(renderedOverlay)
    }
  }

  @MainActor
  func testSwitchingSamplePhotoImmediatelyClearsStaleMask() async throws {
    let viewModel = ImageSegmenterViewModel()
    await viewModel.loadSegmenter()

    let initialOutput = await viewModel.segmentCurrentPhoto()
    XCTAssertNotNil(initialOutput)
    XCTAssertNotNil(viewModel.renderedMaskImage)
    XCTAssertNotNil(viewModel.latestOutput)

    // Switching to another sample clears the previous image's mask synchronously before inference finishes.
    viewModel.selectSamplePhoto(.catAndDog)
    XCTAssertNil(viewModel.renderedMaskImage)
    XCTAssertNil(viewModel.latestOutput)

    let deadline = ContinuousClock.now + .seconds(10)
    while viewModel.renderedMaskImage == nil {
      if ContinuousClock.now >= deadline {
        XCTFail("Timed out waiting for newly selected sample photo mask to render")
        return
      }
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTAssertNotNil(viewModel.latestOutput)
  }
}
