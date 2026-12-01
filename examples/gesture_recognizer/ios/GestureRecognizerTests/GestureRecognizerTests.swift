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
@testable import GestureRecognizer
import MediaPipeSampleUI
import UIKit
import XCTest

final class GestureRecognizerTests: XCTestCase {

  // MARK: - Helpers

  private func sampleURL(for sample: BundledGestureSample) throws -> URL {
    try XCTUnwrap(
      sample.url(in: .main),
      "Bundled sample '\(sample.resourceName).\(sample.fileExtension)' missing from app bundle"
    )
  }

  private func sampleImage(for sample: BundledGestureSample) throws -> UIImage {
    let url = try sampleURL(for: sample)
    return try XCTUnwrap(UIImage(contentsOfFile: url.path))
  }

  /// Writes a short synthetic `.mov` video containing multiple frames of `image` for `VIDEO` tests.
  private func makeSyntheticVideo(from image: UIImage, frameCount: Int = 6) async throws -> URL {
    let normalized = try GestureRecognizerHelper.normalizeImage(image)
    let cgImage = try XCTUnwrap(normalized.cgImage)
    let width = cgImage.width - (cgImage.width % 2)
    let height = cgImage.height - (cgImage.height % 2)

    let outputURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("gesture_test_\(UUID().uuidString).mov")
    if FileManager.default.fileExists(atPath: outputURL.path) {
      try FileManager.default.removeItem(at: outputURL)
    }

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false

    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ]
    )

    XCTAssertTrue(writer.canAdd(input))
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    let pixelBuffer = try makePixelBuffer(from: cgImage, width: width, height: height)

    for index in 0..<frameCount {
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }
      let pts = CMTime(value: Int64(index * 200), timescale: 1_000)
      XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: pts))
    }

    input.markAsFinished()
    await writer.finishWriting()
    XCTAssertEqual(writer.status, .completed, "AVAssetWriter failed: \(String(describing: writer.error))")
    return outputURL
  }

  private func makePixelBuffer(
    from cgImage: CGImage,
    width: Int,
    height: Int
  ) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBuffer
    )
    XCTAssertEqual(status, kCVReturnSuccess)
    let buffer = try XCTUnwrap(pixelBuffer)

    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

    let context = try XCTUnwrap(
      CGContext(
        data: CVPixelBufferGetBaseAddress(buffer),
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue
      )
    )
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return buffer
  }

  // MARK: - Spec Alignment Tests (IMAGE Mode)

  /// Verifies all four official spec photos from `spec/vision/gesture_recognizer.json`:
  /// gesture category, minimum score >= 0.5, 21 normalized + world landmarks, handedness,
  /// and fingertip coordinate tolerances.
  func testFourSpecGesturesImageMode() async throws {
    let helper = GestureRecognizerHelper()
    let loadMs = try await helper.load(
      configuration: GestureRecognizerConfiguration(delegate: .cpu, runningMode: .image)
    )
    XCTAssertGreaterThanOrEqual(loadMs, 0)

    struct SpecCase {
      let sample: BundledGestureSample
      let expectedGesture: String
      let landmarkIndex: Int?
      let expectedX: Float?
      let expectedY: Float?
      let tolerance: Float
    }

    let cases: [SpecCase] = [
      SpecCase(
        sample: .thumbsDown,
        expectedGesture: "Thumb_Down",
        landmarkIndex: 4,
        expectedX: 0.635,
        expectedY: 0.93,
        tolerance: 0.06
      ),
      SpecCase(
        sample: .victory,
        expectedGesture: "Victory",
        landmarkIndex: nil,
        expectedX: nil,
        expectedY: nil,
        tolerance: 0.06
      ),
      SpecCase(
        sample: .thumbsUp,
        expectedGesture: "Thumb_Up",
        landmarkIndex: 4,
        expectedX: 0.648,
        expectedY: 0.535,
        tolerance: 0.06
      ),
      SpecCase(
        sample: .pointingUp,
        expectedGesture: "Pointing_Up",
        landmarkIndex: 8,
        expectedX: 0.713,
        expectedY: 0.07,
        tolerance: 0.06
      ),
    ]

    for spec in cases {
      let url = try sampleURL(for: spec.sample)
      let result = try await helper.recognize(imageURL: url)

      XCTAssertEqual(result.runningMode, .image)
      XCTAssertGreaterThan(result.inferenceTimeMs, 0)
      XCTAssertEqual(result.hands.count, 1, "Expected 1 hand in \(spec.sample.id)")

      let hand = try XCTUnwrap(result.hands.first)
      XCTAssertEqual(hand.landmarks.count, 21, "Expected 21 landmarks for \(spec.sample.id)")
      XCTAssertEqual(hand.worldLandmarks.count, 21, "Expected 21 world landmarks for \(spec.sample.id)")
      XCTAssertEqual(hand.gestureName, spec.expectedGesture, "Gesture mismatch for \(spec.sample.id)")
      XCTAssertGreaterThanOrEqual(hand.gestureScore, 0.5, "Score too low for \(spec.sample.id)")
      XCTAssertNotNil(hand.handednessLabel, "Expected handedness label for \(spec.sample.id)")
      XCTAssertGreaterThan(hand.handednessScore ?? 0, 0.5, "Handedness score too low for \(spec.sample.id)")

      if let idx = spec.landmarkIndex, let expectedX = spec.expectedX, let expectedY = spec.expectedY {
        let point = hand.landmarks[idx]
        XCTAssertEqual(
          point.x,
          expectedX,
          accuracy: spec.tolerance,
          "Landmark[\(idx)].x mismatch for \(spec.sample.id): got \(point.x)"
        )
        XCTAssertEqual(
          point.y,
          expectedY,
          accuracy: spec.tolerance,
          "Landmark[\(idx)].y mismatch for \(spec.sample.id): got \(point.y)"
        )
      }
    }

    await helper.close()
  }

  // MARK: - VIDEO Running Mode Tests

  func testVideoFrameRecognitionMode() async throws {
    let helper = GestureRecognizerHelper()
    try await helper.load(
      configuration: GestureRecognizerConfiguration(delegate: .cpu, runningMode: .video)
    )

    let samples: [(BundledGestureSample, Int)] = [
      (.thumbsUp, 0),
      (.victory, 250),
      (.pointingUp, 500),
      (.thumbsDown, 750),
    ]

    for (sample, timestampMs) in samples {
      let image = try sampleImage(for: sample)
      let result = try await helper.recognizeVideoFrame(image: image, timestampMs: timestampMs)
      XCTAssertEqual(result.runningMode, .video)
      XCTAssertEqual(result.timestampMs, timestampMs)
      let hand = try XCTUnwrap(result.hands.first, "Expected hand for \(sample.id) in VIDEO mode")
      XCTAssertEqual(hand.landmarks.count, 21)
      XCTAssertEqual(hand.gestureName, sample.expectedGesture)
      XCTAssertGreaterThanOrEqual(hand.gestureScore, 0.5)
    }

    await helper.close()
  }

  func testSyntheticVideoAssetRecognition() async throws {
    let image = try sampleImage(for: .victory)
    let videoURL = try await makeSyntheticVideo(from: image, frameCount: 5)
    defer { try? FileManager.default.removeItem(at: videoURL) }

    let helper = GestureRecognizerHelper()
    try await helper.load(
      configuration: GestureRecognizerConfiguration(delegate: .cpu, runningMode: .video)
    )

    let summary = try await helper.recognizeVideo(at: videoURL, frameIntervalMs: 250)
    XCTAssertGreaterThanOrEqual(summary.frames.count, 2)
    XCTAssertGreaterThan(summary.videoSize.width, 0)
    XCTAssertGreaterThan(summary.videoSize.height, 0)
    XCTAssertGreaterThan(summary.averageInferenceTimeMs, 0)

    let firstResult = try XCTUnwrap(summary.result(at: 0))
    let hand = try XCTUnwrap(firstResult.hands.first)
    XCTAssertEqual(hand.gestureName, "Victory")
    XCTAssertEqual(hand.landmarks.count, 21)

    await helper.close()
  }

  // MARK: - LIVE_STREAM Running Mode Tests

  func testLiveStreamRecognitionMode() async throws {
    let helper = GestureRecognizerHelper()
    try await helper.load(
      configuration: GestureRecognizerConfiguration(delegate: .cpu, runningMode: .liveStream)
    )

    let stream = try await helper.liveStreamResults()
    let image = try sampleImage(for: .thumbsUp)

    let receiveTask = Task<GestureRecognitionResult?, Never> {
      for await item in stream {
        if case .success(let result) = item {
          return result
        }
      }
      return nil
    }

    try await helper.recognizeAsync(image: image, timestampMs: 100)

    let result = await receiveTask.value
    let unwrapped = try XCTUnwrap(result, "Expected LIVE_STREAM callback result")
    XCTAssertEqual(unwrapped.runningMode, .liveStream)
    XCTAssertEqual(unwrapped.timestampMs, 100)
    let hand = try XCTUnwrap(unwrapped.hands.first)
    XCTAssertEqual(hand.gestureName, "Thumb_Up")
    XCTAssertEqual(hand.landmarks.count, 21)
    XCTAssertGreaterThanOrEqual(hand.gestureScore, 0.5)

    await helper.close()
  }

  // MARK: - Exhaustive UI Option Combinations & Delegate Tests

  func testAllUserSelectableOptionCombinationsSucceed() async throws {
    let helper = GestureRecognizerHelper()
    let thumbsUp = try sampleImage(for: .thumbsUp)

    let handCounts = [1, 2, 3, 4]
    let confidenceLevels: [Float] = [0.2, 0.5, 0.7]

    for delegate in GestureRecognizerViewModel.supportedUIDelegates {
      for numHands in handCounts {
        for confidence in confidenceLevels {
          let config = GestureRecognizerConfiguration(
            delegate: delegate,
            runningMode: .image,
            numHands: numHands,
            minHandDetectionConfidence: confidence,
            minHandPresenceConfidence: confidence,
            minTrackingConfidence: confidence
          )
          try await helper.load(configuration: config)
          let result = try await helper.recognize(image: thumbsUp)
          let hand = try XCTUnwrap(
            result.hands.first,
            "Failed for delegate=\(delegate.rawValue), numHands=\(numHands), confidence=\(confidence)"
          )
          XCTAssertEqual(hand.gestureName, "Thumb_Up")
          XCTAssertEqual(hand.landmarks.count, 21)
        }
      }
    }

    await helper.close()
  }

  func testProgrammaticGpuDelegateBehavior() async throws {
    let helper = GestureRecognizerHelper()

    do {
      try await helper.load(
        configuration: GestureRecognizerConfiguration(delegate: .gpu, runningMode: .image)
      )
      for sample in BundledGestureSample.all {
        let image = try sampleImage(for: sample)
        let result = try await helper.recognize(image: image)
        let hand = try XCTUnwrap(result.hands.first, "GPU failed to detect hand in \(sample.id)")
        XCTAssertEqual(hand.gestureName, sample.expectedGesture, "GPU mismatch for \(sample.id)")
        XCTAssertEqual(hand.landmarks.count, 21)
        XCTAssertGreaterThanOrEqual(hand.gestureScore, 0.5)
      }
      print("INFO: GestureRecognizer GPU delegate succeeded cleanly on all 4 spec gestures.")
    } catch let error as GestureRecognizerError {
      XCTAssertTrue(
        error.isGpuError,
        "Expected gpuUnsupported when GPU fails, got: \(error.localizedDescription)"
      )
      print("INFO: GestureRecognizer GPU delegate surfaced exact error: \(error.localizedDescription)")
    }

    await helper.close()
  }

  // MARK: - ViewModel Workflows

  @MainActor
  func testViewModelBundledSamplesSettingsAndSimulatorCameraFallback() async throws {
    let viewModel = GestureRecognizerViewModel(autoRecognizeOnInitialLoad: false)
    XCTAssertEqual(viewModel.activeTab, .gallery)
    XCTAssertFalse(viewModel.isReady)

    for sample in BundledGestureSample.all {
      let result = await viewModel.selectSample(sample)
      let unwrapped = try XCTUnwrap(result, "Expected result for sample \(sample.id)")
      XCTAssertNil(viewModel.errorMessage)
      XCTAssertTrue(viewModel.isReady)
      XCTAssertEqual(viewModel.selectedSample, sample)
      let hand = try XCTUnwrap(unwrapped.hands.first)
      XCTAssertEqual(hand.gestureName, sample.expectedGesture)
      XCTAssertEqual(hand.landmarks.count, 21)
    }

    let configured = await viewModel.configure(
      numHands: 4,
      minHandDetectionConfidence: 0.4,
      minHandPresenceConfidence: 0.4,
      minTrackingConfidence: 0.4,
      autoRecognize: true
    )
    XCTAssertTrue(configured)
    XCTAssertEqual(viewModel.numHands, 4)
    XCTAssertNotNil(viewModel.galleryResult?.hands.first)

    // Switching to Live Camera on Simulator must fall back gracefully without crashing.
    await viewModel.selectTab(.camera)
    XCTAssertEqual(viewModel.activeTab, .camera)
    #if targetEnvironment(simulator)
    XCTAssertEqual(viewModel.cameraState, .unavailableOnSimulator)
    #endif

    // Switching back to Gallery cleanly restores image mode.
    await viewModel.selectTab(.gallery)
    XCTAssertEqual(viewModel.activeTab, .gallery)
    XCTAssertNil(viewModel.errorMessage)
  }

  // MARK: - Error Handling & Invariants

  func testErrorHandlingForUninitializedWrongModeAndInvalidInputs() async throws {
    let helper = GestureRecognizerHelper()
    let thumbsUp = try sampleImage(for: .thumbsUp)

    do {
      _ = try await helper.recognize(image: thumbsUp)
      XCTFail("Expected .notInitialized before load")
    } catch let error as GestureRecognizerError {
      XCTAssertEqual(error, .notInitialized)
    }

    try await helper.load(
      configuration: GestureRecognizerConfiguration(delegate: .cpu, runningMode: .image)
    )

    do {
      _ = try await helper.recognizeVideoFrame(image: thumbsUp, timestampMs: 100)
      XCTFail("Expected .wrongRunningMode calling recognizeVideoFrame in IMAGE mode")
    } catch let error as GestureRecognizerError {
      XCTAssertEqual(error, .wrongRunningMode(expected: .video, actual: .image))
    }

    do {
      _ = try await helper.recognize(imageData: Data())
      XCTFail("Expected .invalidImage for empty data")
    } catch let error as GestureRecognizerError {
      if case .invalidImage = error {
        // Expected
      } else {
        XCTFail("Expected .invalidImage, got \(error)")
      }
    }

    // Verify corrupted model file in an override directory surfaces initializationFailed.
    let invalidDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("gesture_invalid_test_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: invalidDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: invalidDir) }

    let invalidFile = invalidDir.appendingPathComponent("gesture_recognizer.task")
    try Data("invalid-task-bytes".utf8).write(to: invalidFile)

    let invalidHelper = GestureRecognizerHelper(
      locator: SampleModelLocator(bundle: .main, overrideDirectories: [invalidDir])
    )
    do {
      try await invalidHelper.load()
      XCTFail("Expected error when model file is corrupted")
    } catch let error as GestureRecognizerError {
      if case .initializationFailed = error {
        // Expected
      } else {
        XCTFail("Expected .initializationFailed, got \(error)")
      }
    }

    await helper.close()
  }

  func testHandLandmarkConnectionsIntegrity() {
    XCTAssertEqual(HandLandmarkConnection.all.count, 21)
    for connection in HandLandmarkConnection.all {
      XCTAssertTrue((0..<21).contains(connection.start))
      XCTAssertTrue((0..<21).contains(connection.end))
    }
    XCTAssertEqual(HandLandmarkConnection.fingertipIndices, [4, 8, 12, 16, 20])
  }
}
