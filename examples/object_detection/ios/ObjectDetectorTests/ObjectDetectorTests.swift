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
import MediaPipeSampleTesting
import MediaPipeSampleUI
import XCTest
import os
@testable import ObjectDetector

final class ObjectDetectorTests: XCTestCase {
  /// Spec reference boxes from `.github/scripts/release_validate/spec/vision/object_detector.json`
  /// for `cat_and_dog.jpg`.
  private static let specCatBox = CGRect(x: 0.12, y: 0.40, width: 0.38, height: 0.45)
  private static let specDogBox = CGRect(x: 0.49, y: 0.07, width: 0.36, height: 0.82)

  private func loadBundledSample(_ sample: BundledObjectSamplePhoto) throws -> CGImage {
    let url = try XCTUnwrap(
      sample.url(in: .main),
      "Expected bundled sample '\(sample.resourceName).\(sample.fileExtension)' in app bundle."
    )
    return try XCTUnwrap(
      SampleImageIO.decodeUprightCGImage(at: url),
      "Failed to decode sample image at \(url.path)"
    )
  }

  private func assertCoupleAndDogDetections(
    _ frame: ObjectDetectionFrame,
    context: String
  ) {
    XCTAssertGreaterThan(frame.imageWidth, 0, context)
    XCTAssertGreaterThan(frame.imageHeight, 0, context)
    XCTAssertGreaterThanOrEqual(frame.inferenceTimeMs, 0, context)

    let labels = Set(frame.detections.map { $0.label.lowercased() })
    XCTAssertTrue(
      labels.contains("person"),
      "[\(context)] Expected 'person' in detections, got \(frame.detections.map(\.label))"
    )
    XCTAssertTrue(
      labels.contains("dog"),
      "[\(context)] Expected 'dog' in detections, got \(frame.detections.map(\.label))"
    )

    for item in frame.detections {
      XCTAssertGreaterThanOrEqual(item.normalizedRect.minX, 0.0, context)
      XCTAssertGreaterThanOrEqual(item.normalizedRect.minY, 0.0, context)
      XCTAssertLessThanOrEqual(item.normalizedRect.maxX, 1.0001, context)
      XCTAssertLessThanOrEqual(item.normalizedRect.maxY, 1.0001, context)
      XCTAssertGreaterThan(item.normalizedRect.width, 0.0, context)
      XCTAssertGreaterThan(item.normalizedRect.height, 0.0, context)
    }
  }

  private func assertSpecCatAndDogDetections(
    _ frame: ObjectDetectionFrame,
    context: String
  ) {
    let allowedLabels: Set<String> = ["cat", "dog"]
    for item in frame.detections {
      XCTAssertTrue(
        allowedLabels.contains(item.label.lowercased()),
        "[\(context)] Unexpected label '\(item.label)' in cat_and_dog.jpg"
      )
    }

    let bestCat = frame.detections
      .filter { $0.label.lowercased() == "cat" }
      .max(by: { $0.score < $1.score })
    let bestDog = frame.detections
      .filter { $0.label.lowercased() == "dog" }
      .max(by: { $0.score < $1.score })

    guard let cat = bestCat else {
      XCTFail("[\(context)] Missing 'cat' detection on cat_and_dog.jpg")
      return
    }
    guard let dog = bestDog else {
      XCTFail("[\(context)] Missing 'dog' detection on cat_and_dog.jpg")
      return
    }

    XCTAssertGreaterThanOrEqual(cat.score, 0.5, context)
    XCTAssertGreaterThanOrEqual(dog.score, 0.5, context)
    XCTAssertGreaterThanOrEqual(
      cat.iou(with: Self.specCatBox),
      0.5,
      "[\(context)] Cat IoU too low: \(cat.iou(with: Self.specCatBox)) box=\(cat.normalizedRect)"
    )
    XCTAssertGreaterThanOrEqual(
      dog.iou(with: Self.specDogBox),
      0.5,
      "[\(context)] Dog IoU too low: \(dog.iou(with: Self.specDogBox)) box=\(dog.normalizedRect)"
    )
  }

  // MARK: - 1. All 5 Spec Models on CPU in IMAGE Mode

  func testAllFiveSpecModelsOnCpuImageMode() async throws {
    let coupleImage = try loadBundledSample(.coupleAndDog)
    let catAndDogImage = try loadBundledSample(.catAndDog)
    let helper = ObjectDetectorHelper()

    for model in ObjectDetectorModelOption.allCases {
      let loadMs = try await helper.load(
        model: model,
        delegate: .cpu,
        maxResults: 5,
        scoreThreshold: 0.5,
        runningMode: .image
      )
      XCTAssertGreaterThanOrEqual(loadMs, 0, "Load time negative for \(model.rawValue)")

      let coupleFrame = try await helper.detect(image: coupleImage)
      assertCoupleAndDogDetections(coupleFrame, context: "\(model.rawValue)/CPU/coupleanddog")

      let catDogFrame = try await helper.detect(image: catAndDogImage)
      assertSpecCatAndDogDetections(catDogFrame, context: "\(model.rawValue)/CPU/cat_and_dog")
    }
  }

  // MARK: - 2. All 5 Spec Models in VIDEO Mode

  func testAllFiveSpecModelsOnCpuVideoMode() async throws {
    let coupleImage = try loadBundledSample(.coupleAndDog)
    let catAndDogImage = try loadBundledSample(.catAndDog)
    let helper = ObjectDetectorHelper()

    for model in ObjectDetectorModelOption.allCases {
      _ = try await helper.load(
        model: model,
        delegate: .cpu,
        maxResults: 5,
        scoreThreshold: 0.5,
        runningMode: .video
      )

      let frame0 = try await helper.detect(videoFrame: coupleImage, timestampMs: 0)
      XCTAssertEqual(frame0.timestampMs, 0)
      assertCoupleAndDogDetections(frame0, context: "\(model.rawValue)/VIDEO/frame0")

      let frame1 = try await helper.detect(videoFrame: catAndDogImage, timestampMs: 300)
      XCTAssertEqual(frame1.timestampMs, 300)
      assertSpecCatAndDogDetections(frame1, context: "\(model.rawValue)/VIDEO/frame1")

      let frame2 = try await helper.detect(videoFrame: coupleImage, timestampMs: 600)
      XCTAssertEqual(frame2.timestampMs, 600)
      assertCoupleAndDogDetections(frame2, context: "\(model.rawValue)/VIDEO/frame2")
    }
  }

  // MARK: - 3. LIVE_STREAM Mode (detectAsync + Delegate Delivery)

  func testLiveStreamModeDeliversAsyncDetections() async throws {
    let coupleImage = try loadBundledSample(.coupleAndDog)
    let catAndDogImage = try loadBundledSample(.catAndDog)
    let helper = ObjectDetectorHelper()

    let collector = OSAllocatedUnfairLock<
      (
        frames: [ObjectDetectionFrame],
        errors: [ObjectDetectorError],
        waiter: CheckedContinuation<Void, Never>?
      )
    >(initialState: (frames: [], errors: [], waiter: nil))

    _ = try await helper.load(
      model: .efficientDetLite0Float32,
      delegate: .cpu,
      maxResults: 5,
      scoreThreshold: 0.5,
      runningMode: .liveStream,
      onLiveStreamResult: { outcome in
        let waiterToResume: CheckedContinuation<Void, Never>? = collector.withLock { state in
          switch outcome {
          case .success(let frame):
            state.frames.append(frame)
          case .failure(let error):
            state.errors.append(error)
          }
          let waiter = state.waiter
          state.waiter = nil
          return waiter
        }
        waiterToResume?.resume()
      }
    )

    func sendAndAwait(_ image: CGImage, ts: Int) async throws -> ObjectDetectionFrame {
      let expectedCount = collector.withLock { $0.frames.count + $0.errors.count } + 1
      try await helper.detectAsync(image: image, timestampMs: ts)

      let receivedAlready = collector.withLock { $0.frames.count + $0.errors.count >= expectedCount }
      if !receivedAlready {
        await withCheckedContinuation { continuation in
          let shouldResumeNow = collector.withLock { state -> Bool in
            if state.frames.count + state.errors.count >= expectedCount {
              return true
            }
            state.waiter = continuation
            return false
          }
          if shouldResumeNow {
            continuation.resume()
          }
        }
      }

      let errors = collector.withLock { $0.errors }
      XCTAssertTrue(errors.isEmpty, "Unexpected live stream errors: \(errors)")
      return try XCTUnwrap(collector.withLock { $0.frames.last })
    }

    let liveFrame0 = try await sendAndAwait(coupleImage, ts: 100)
    assertCoupleAndDogDetections(liveFrame0, context: "LIVE_STREAM/frame0")

    let liveFrame1 = try await sendAndAwait(catAndDogImage, ts: 400)
    assertSpecCatAndDogDetections(liveFrame1, context: "LIVE_STREAM/frame1")

    await helper.close()
  }

  // MARK: - 4. All 5 Models on the GPU Delegate (Floating-Point and Quantized Int8)

  func testAllFiveModelsGpuDelegateBehavior() async throws {
    let coupleImage = try loadBundledSample(.coupleAndDog)
    let helper = ObjectDetectorHelper()

    for model in ObjectDetectorModelOption.allCases {
      let loadMs = try await helper.load(
        model: model,
        delegate: .gpu,
        maxResults: 5,
        scoreThreshold: 0.5,
        runningMode: .image
      )
      XCTAssertGreaterThanOrEqual(loadMs, 0)
      let frame = try await helper.detect(image: coupleImage)
      assertCoupleAndDogDetections(frame, context: "\(model.rawValue)/GPU/coupleanddog")
    }
  }

  // MARK: - 5. Exhaustive User-Selectable Settings Combinations

  @MainActor
  func testEveryUserSelectableOptionCombinationSucceedsWithoutError() async throws {
    let viewModel = ObjectDetectorViewModel(autoLoad: false)
    let thresholds: [Float] = [0.3, 0.5]
    let maxResultCounts = [1, 3, 5]

    for model in ObjectDetectorModelOption.allCases {
      for delegate in ObjectDetectorDelegateOption.allCases {
        for threshold in thresholds {
          for maxResults in maxResultCounts {
            let loaded = await viewModel.configure(
              model: model,
              delegate: delegate,
              maxResults: maxResults,
              scoreThreshold: threshold,
              runningMode: .image
            )
            XCTAssertTrue(
              loaded,
              "Failed to load \(model.rawValue) delegate=\(delegate.rawValue) threshold=\(threshold) max=\(maxResults): \(viewModel.errorMessage ?? "")"
            )
            XCTAssertTrue(viewModel.isReady)
            XCTAssertNil(viewModel.errorMessage)

            let frame = await viewModel.detectBundledSample(.coupleAndDog)
            let unwrapped = try XCTUnwrap(
              frame,
              "Detection failed for \(model.rawValue) delegate=\(delegate.rawValue): \(viewModel.errorMessage ?? "")"
            )
            XCTAssertLessThanOrEqual(unwrapped.detections.count, maxResults)
            XCTAssertGreaterThanOrEqual(unwrapped.detections.count, 1)
            for item in unwrapped.detections {
              XCTAssertGreaterThanOrEqual(item.score, threshold - 1e-4)
            }
            XCTAssertNil(viewModel.errorMessage)
          }
        }
      }
    }
  }

  // MARK: - 6. ViewModel State Transitions, Sample Switching & Int8 on GPU

  @MainActor
  func testViewModelBundledSamplesAndInt8OnGpu() async throws {
    let viewModel = ObjectDetectorViewModel(
      model: .efficientDetLite0Float32,
      delegate: .cpu,
      maxResults: 5,
      scoreThreshold: 0.4,
      autoLoad: false
    )

    let loaded = await viewModel.loadDetector()
    XCTAssertTrue(loaded, "Initial load failed: \(viewModel.errorMessage ?? "")")

    // Verify all 4 bundled sample photos load, decode, and detect at least one object.
    for sample in BundledObjectSamplePhoto.all {
      XCTAssertNotNil(viewModel.thumbnail(for: sample), "Missing thumbnail for \(sample.id)")
      let frame = await viewModel.detectBundledSample(sample)
      let unwrapped = try XCTUnwrap(frame, "No frame returned for sample \(sample.id)")
      XCTAssertFalse(
        unwrapped.detections.isEmpty,
        "Expected detections on bundled sample '\(sample.label)'"
      )
      XCTAssertEqual(viewModel.selectedSamplePhoto, sample)
      XCTAssertFalse(viewModel.isUsingCustomMedia)
    }

    // Verify the quantized int8 model loads and detects on the GPU delegate.
    let int8GpuLoaded = await viewModel.configure(
      model: .efficientDetLite0Int8,
      delegate: .gpu,
      runningMode: .image
    )
    XCTAssertTrue(int8GpuLoaded, "int8 on GPU failed: \(viewModel.errorMessage ?? "")")
    XCTAssertFalse(viewModel.isGpuError)
    XCTAssertNil(viewModel.errorMessage)
    XCTAssertTrue(viewModel.isReady)
    let int8GpuFrame = await viewModel.detectBundledSample(.coupleAndDog)
    assertCoupleAndDogDetections(
      try XCTUnwrap(int8GpuFrame, "No frame returned for int8 on GPU"),
      context: "ViewModel/efficientdet_lite0_int8/GPU/coupleanddog"
    )

    // Verify UI model selection keeps the GPU delegate when picking int8.
    let fp32GpuLoaded = await viewModel.configure(
      model: .efficientDetLite0Float32,
      delegate: .gpu,
      runningMode: .image
    )
    XCTAssertTrue(fp32GpuLoaded)
    XCTAssertEqual(viewModel.selectedDelegate, .gpu)
    viewModel.selectModel(.efficientDetLite0Int8)
    XCTAssertEqual(viewModel.selectedModel, .efficientDetLite0Int8)
    XCTAssertEqual(viewModel.selectedDelegate, .gpu)

    // Verify custom picked image data normalization works cleanly.
    let coupleImage = try loadBundledSample(.coupleAndDog)
    let jpegData = try XCTUnwrap(SampleImageIO.encodeJPEG(coupleImage, quality: 0.9))
    XCTAssertTrue(viewModel.handlePickedImageData(jpegData, label: "Test Photo"))
    XCTAssertTrue(viewModel.isUsingCustomMedia)
    XCTAssertEqual(viewModel.galleryMediaLabel, "Test Photo")
  }

  // MARK: - 7. End-to-End Video File Detection via AVAssetWriter

  @MainActor
  func testEndToEndVideoFileDetection() async throws {
    let coupleImage = try loadBundledSample(.coupleAndDog)
    let catAndDogImage = try loadBundledSample(.catAndDog)
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("object_detector_test_\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    try writeTestVideo(
      frames: [coupleImage, coupleImage, catAndDogImage, catAndDogImage],
      fps: 2,
      to: tempURL
    )

    let viewModel = ObjectDetectorViewModel(
      model: .efficientDetLite0Float32,
      delegate: .cpu,
      maxResults: 5,
      scoreThreshold: 0.5,
      autoLoad: false
    )

    let videoResult = await viewModel.detect(videoURL: tempURL, sampleIntervalMs: 500)
    let unwrapped = try XCTUnwrap(
      videoResult,
      "Video detection failed: \(viewModel.errorMessage ?? "")"
    )
    XCTAssertGreaterThanOrEqual(unwrapped.frames.count, 2)
    XCTAssertGreaterThan(unwrapped.durationMs, 0)
    XCTAssertNotNil(unwrapped.frame(atMilliseconds: 0))
    XCTAssertNotNil(unwrapped.frame(atMilliseconds: 1000))
    XCTAssertNil(viewModel.errorMessage)
  }

  private func writeTestVideo(frames: [CGImage], fps: Int32, to url: URL) throws {
    let size = CGSize(width: 320, height: 240)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: Int(size.width),
      AVVideoHeightKey: Int(size.height),
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height),
      ]
    )
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    for (index, cgImage) in frames.enumerated() {
      while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.005)
      }
      var pixelBuffer: CVPixelBuffer?
      let status = CVPixelBufferCreate(
        kCFAllocatorDefault,
        Int(size.width),
        Int(size.height),
        kCVPixelFormatType_32BGRA,
        nil,
        &pixelBuffer
      )
      guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
        throw XCTSkip("Unable to allocate CVPixelBuffer for synthetic video test.")
      }
      CVPixelBufferLockBaseAddress(buffer, [])
      if let base = CVPixelBufferGetBaseAddress(buffer),
        let context = CGContext(
          data: base,
          width: Int(size.width),
          height: Int(size.height),
          bitsPerComponent: 8,
          bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
            | CGImageAlphaInfo.premultipliedFirst.rawValue
        )
      {
        context.draw(cgImage, in: CGRect(origin: .zero, size: size))
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      let presentationTime = CMTime(value: CMTimeValue(index), timescale: fps)
      adaptor.append(buffer, withPresentationTime: presentationTime)
    }

    input.markAsFinished()
    let group = DispatchGroup()
    group.enter()
    writer.finishWriting {
      group.leave()
    }
    group.wait()
    if writer.status != .completed {
      throw writer.error ?? NSError(domain: "VideoWriteTest", code: -1)
    }
  }

  // MARK: - 8. Live-Stream Bridge Stack Overflow Regression

  func testLiveStreamResultBridgeDoesNotOverflowStackOverManyFrames() {
    let deliveredCount = OSAllocatedUnfairLock(initialState: 0)
    let bridge = ObjectDetectorLiveStreamResultBridge { _ in
      deliveredCount.withLock { $0 += 1 }
    }

    let queue = DispatchQueue(label: "com.google.mediapipe.objectdetector.tests.soak")
    let done = DispatchSemaphore(value: 0)
    let totalIterations = 5_000

    queue.async {
      for i in 0..<totalIterations {
        bridge.recordPendingFrame(
          timestampMs: i,
          imageSize: CGSize(width: 720, height: 1280),
          orientation: .up,
          startedAt: .now
        )
        bridge.deliverFailureForTesting(
          NSError(domain: "ObjectDetectorTests", code: 1),
          timestampInMilliseconds: i
        )
      }
      done.signal()
    }

    XCTAssertEqual(done.wait(timeout: .now() + 15), .success)
    bridge.invalidate()
    bridge.deliverFailureForTesting(
      NSError(domain: "ObjectDetectorTests", code: 2),
      timestampInMilliseconds: totalIterations + 1
    )
    XCTAssertEqual(deliveredCount.withLock { $0 }, totalIterations)
  }
}
