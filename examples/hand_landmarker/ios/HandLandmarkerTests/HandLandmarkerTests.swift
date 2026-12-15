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

@testable import HandLandmarker

final class HandLandmarkerTests: XCTestCase {
  // MARK: - Helpers

  private func loadBundledPhoto(_ photo: BundledHandPhoto) throws -> CGImage {
    let url = try XCTUnwrap(
      photo.url(in: .main),
      "Missing bundled sample photo \(photo.resourceName).\(photo.fileExtension)"
    )
    return try XCTUnwrap(
      SampleImageIO.decodeUprightCGImage(at: url),
      "Unable to decode \(url.lastPathComponent)"
    )
  }

  private func loadTestThumbsUpImage() throws -> CGImage {
    let testBundle = Bundle(for: HandLandmarkerTests.self)
    let url = try XCTUnwrap(
      testBundle.url(forResource: "thumbs-up", withExtension: "png"),
      "Missing thumbs-up.png in HandLandmarkerTests bundle"
    )
    return try XCTUnwrap(
      SampleImageIO.decodeUprightCGImage(at: url),
      "Unable to decode thumbs-up.png in HandLandmarkerTests bundle"
    )
  }

  private func assertValidHand(_ hand: DetectedHand, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(hand.landmarks.count, 21, "Expected 21 normalized hand landmarks", file: file, line: line)
    XCTAssertEqual(hand.worldLandmarks.count, 21, "Expected 21 world hand landmarks", file: file, line: line)

    for (index, point) in hand.landmarks.enumerated() {
      XCTAssertEqual(point.index, index, file: file, line: line)
      XCTAssertTrue(point.x.isFinite && point.y.isFinite && point.z.isFinite, file: file, line: line)
      XCTAssertGreaterThanOrEqual(point.x, -0.1, file: file, line: line)
      XCTAssertLessThanOrEqual(point.x, 1.1, file: file, line: line)
      XCTAssertGreaterThanOrEqual(point.y, -0.1, file: file, line: line)
      XCTAssertLessThanOrEqual(point.y, 1.1, file: file, line: line)
    }

    let handedness = hand.handedness
    XCTAssertNotNil(handedness, "Expected handedness prediction", file: file, line: line)
    if let handedness {
      XCTAssertTrue(
        handedness.categoryName == "Left" || handedness.categoryName == "Right",
        "Unexpected handedness label: \(handedness.categoryName)",
        file: file,
        line: line
      )
      XCTAssertGreaterThan(handedness.score, 0.5, file: file, line: line)
    }
  }

  private func matchesExpectedHand(
    _ hand: DetectedHand,
    wrist: (x: Float, y: Float, tol: Float),
    middleTip: (x: Float, y: Float, tol: Float)
  ) -> Bool {
    guard hand.landmarks.count == 21 else { return false }
    let w = hand.landmarks[0]
    let m = hand.landmarks[12]
    return abs(w.x - wrist.x) <= wrist.tol
      && abs(w.y - wrist.y) <= wrist.tol
      && abs(m.x - middleTip.x) <= middleTip.tol
      && abs(m.y - middleTip.y) <= middleTip.tol
  }

  // MARK: - Asset & Metadata Tests

  func testBundledSamplePhotosExistAndNormalize() throws {
    XCTAssertEqual(HandLandmarkConnection.all.count, 21)
    for photo in BundledHandPhoto.all {
      let image = try loadBundledPhoto(photo)
      let normalized = try HandLandmarkerHelper.normalizedRGBAImage(from: image)
      XCTAssertGreaterThan(normalized.width, 0)
      XCTAssertGreaterThan(normalized.height, 0)
    }
  }

  // MARK: - IMAGE Mode Tests

  func testImageModeWomanHandsMatchesReleaseSpec() async throws {
    let helper = HandLandmarkerHelper()
    let loadMs = try await helper.load(
      model: .full,
      delegate: .cpu,
      runningMode: .image,
      numHands: 2
    )
    XCTAssertGreaterThan(loadMs, 0)

    let image = try loadBundledPhoto(.twoHands)
    let result = try await helper.detect(image: image)

    XCTAssertEqual(result.handCount, 2, "Expected both hands in woman_hands.jpg")
    XCTAssertEqual(result.totalLandmarkCount, 42)
    XCTAssertGreaterThan(result.inferenceTimeMs, 0)

    for hand in result.hands {
      assertValidHand(hand)
    }

    // Spec checkpoints from .github/scripts/release_validate/spec/vision/hand_landmarker.json
    let foundForeheadHand = result.hands.contains { hand in
      matchesExpectedHand(
        hand,
        wrist: (x: 0.45, y: 0.41, tol: 0.08),
        middleTip: (x: 0.735, y: 0.39, tol: 0.06)
      )
    }
    let foundStretchedHand = result.hands.contains { hand in
      matchesExpectedHand(
        hand,
        wrist: (x: 0.41, y: 0.70, tol: 0.08),
        middleTip: (x: 0.02, y: 0.735, tol: 0.06)
      )
    }

    XCTAssertTrue(foundForeheadHand, "Expected hand over forehead matching spec coordinates")
    XCTAssertTrue(foundStretchedHand, "Expected hand stretched toward camera matching spec coordinates")
  }

  func testImageModeLegacyThumbsUpSucceeds() async throws {
    let helper = HandLandmarkerHelper()
    try await helper.load(
      model: .full,
      delegate: .cpu,
      runningMode: .image,
      numHands: 1,
      minHandDetectionConfidence: 0.3,
      minHandPresenceConfidence: 0.3,
      minTrackingConfidence: 0.3
    )

    let image = try loadTestThumbsUpImage()
    let result = try await helper.detect(image: image)

    XCTAssertEqual(result.handCount, 1)
    let hand = try XCTUnwrap(result.hands.first)
    assertValidHand(hand)

    // Verify wrist (0) and thumb tip (4) align with legacy golden coordinates
    XCTAssertEqual(hand.landmarks[0].x, 0.613, accuracy: 0.05)
    XCTAssertEqual(hand.landmarks[0].y, 0.702, accuracy: 0.05)
    XCTAssertEqual(hand.landmarks[4].x, 0.530, accuracy: 0.05)
    XCTAssertEqual(hand.landmarks[4].y, 0.277, accuracy: 0.05)
  }

  func testImageModeDetectsAllBundledSamplePhotos() async throws {
    let helper = HandLandmarkerHelper()
    try await helper.load(delegate: .cpu, runningMode: .image, numHands: 2)

    for photo in BundledHandPhoto.all {
      let image = try loadBundledPhoto(photo)
      let result = try await helper.detect(image: image)
      XCTAssertGreaterThanOrEqual(
        result.handCount,
        1,
        "Expected at least 1 hand in bundled photo \(photo.label)"
      )
      for hand in result.hands {
        assertValidHand(hand)
      }
    }
  }

  // MARK: - VIDEO Mode Tests

  func testVideoModeDetectsSequentialFrames() async throws {
    let helper = HandLandmarkerHelper()
    try await helper.load(delegate: .cpu, runningMode: .video, numHands: 2)

    let womanHands = try loadBundledPhoto(.twoHands)
    let victory = try loadBundledPhoto(.victory)
    let pointing = try loadBundledPhoto(.pointing)

    let frame0 = try await helper.detectVideoFrame(image: womanHands, timestampMs: 0)
    XCTAssertEqual(frame0.handCount, 2)
    XCTAssertEqual(frame0.timestampMs, 0)
    frame0.hands.forEach { assertValidHand($0) }

    let frame1 = try await helper.detectVideoFrame(image: victory, timestampMs: 100)
    XCTAssertGreaterThanOrEqual(frame1.handCount, 1)
    XCTAssertEqual(frame1.timestampMs, 100)
    frame1.hands.forEach { assertValidHand($0) }

    let frame2 = try await helper.detectVideoFrame(image: pointing, timestampMs: 200)
    XCTAssertGreaterThanOrEqual(frame2.handCount, 1)
    XCTAssertEqual(frame2.timestampMs, 200)
    frame2.hands.forEach { assertValidHand($0) }
  }

  // MARK: - LIVE_STREAM Mode Tests

  func testLiveStreamModeDeliversAsyncResults() async throws {
    let helper = HandLandmarkerHelper()
    let image = try loadBundledPhoto(.twoHands)

    let expectation = expectation(description: "Receive async live stream hand landmarks")
    final class CaptureBox: @unchecked Sendable {
      private let lock = NSLock()
      private var result: Result<HandLandmarkerFrameResult, HandLandmarkerError>?

      func storeIfEmpty(_ outcome: Result<HandLandmarkerFrameResult, HandLandmarkerError>) -> Bool {
        lock.withLock {
          guard result == nil else { return false }
          result = outcome
          return true
        }
      }

      func value() -> Result<HandLandmarkerFrameResult, HandLandmarkerError>? {
        lock.withLock { result }
      }
    }
    let capture = CaptureBox()

    try await helper.load(delegate: .cpu, runningMode: .liveStream, numHands: 2) { outcome in
      if capture.storeIfEmpty(outcome) {
        expectation.fulfill()
      }
    }

    try await helper.detectLiveStream(image: image, timestampMs: 1_000)
    await fulfillment(of: [expectation], timeout: 10.0)

    let outcome = try XCTUnwrap(capture.value())
    switch outcome {
    case .success(let frame):
      XCTAssertEqual(frame.handCount, 2)
      XCTAssertEqual(frame.timestampMs, 1_000)
      frame.hands.forEach { assertValidHand($0) }
    case .failure(let error):
      XCTFail("Live stream detection failed: \(error.localizedDescription)")
    }

    await helper.close()
  }

  // MARK: - Exhaustive UI Option Combinations

  func testExhaustiveUIOptionCombinationsSucceed() async throws {
    let helper = HandLandmarkerHelper()
    let image = try loadBundledPhoto(.twoHands)

    // Verify every selectable numHands option (1...4)
    for numHands in HandLandmarkerConfiguration.numHandsRange {
      try await helper.load(
        delegate: .cpu,
        runningMode: .image,
        numHands: numHands,
        minHandDetectionConfidence: 0.5,
        minHandPresenceConfidence: 0.5,
        minTrackingConfidence: 0.5
      )
      let result = try await helper.detect(image: image)
      let expectedCount = numHands == 1 ? 1 : 2
      XCTAssertEqual(
        result.handCount,
        expectedCount,
        "Unexpected hand count for numHands=\(numHands)"
      )
      result.hands.forEach { assertValidHand($0) }
    }

    // Verify slider boundary & default confidence combinations (0.10, 0.50, 0.90)
    let thresholdProfiles: [(det: Float, pres: Float, track: Float)] = [
      (0.10, 0.10, 0.10),
      (0.50, 0.50, 0.50),
      (0.90, 0.90, 0.90),
      (0.30, 0.70, 0.50),
    ]
    for profile in thresholdProfiles {
      try await helper.load(
        delegate: .cpu,
        runningMode: .image,
        numHands: 2,
        minHandDetectionConfidence: profile.det,
        minHandPresenceConfidence: profile.pres,
        minTrackingConfidence: profile.track
      )
      let result = try await helper.detect(image: image)
      XCTAssertLessThanOrEqual(result.handCount, 2)
      result.hands.forEach { assertValidHand($0) }
    }
  }

  // MARK: - GPU Delegate Tests

  func testGpuDelegateSucceedsAcrossImageVideoAndLiveStream() async throws {
    let helper = HandLandmarkerHelper()
    let womanHands = try loadBundledPhoto(.twoHands)
    let victory = try loadBundledPhoto(.victory)

    // 1. IMAGE mode on GPU (Metal)
    let loadMs = try await helper.load(
      delegate: .gpu,
      runningMode: .image,
      numHands: 2
    )
    XCTAssertGreaterThan(loadMs, 0)
    let imageResult = try await helper.detect(image: womanHands)
    XCTAssertEqual(imageResult.handCount, 2, "Expected 2 hands on GPU IMAGE mode")
    imageResult.hands.forEach { assertValidHand($0) }

    // Verify spec checkpoints hold on GPU too
    let foundForeheadHand = imageResult.hands.contains { hand in
      matchesExpectedHand(
        hand,
        wrist: (x: 0.45, y: 0.41, tol: 0.08),
        middleTip: (x: 0.735, y: 0.39, tol: 0.06)
      )
    }
    let foundStretchedHand = imageResult.hands.contains { hand in
      matchesExpectedHand(
        hand,
        wrist: (x: 0.41, y: 0.70, tol: 0.08),
        middleTip: (x: 0.02, y: 0.735, tol: 0.06)
      )
    }
    XCTAssertTrue(foundForeheadHand, "GPU IMAGE forehead hand did not match spec")
    XCTAssertTrue(foundStretchedHand, "GPU IMAGE stretched hand did not match spec")

    // 2. VIDEO mode on GPU (Metal)
    try await helper.load(delegate: .gpu, runningMode: .video, numHands: 2)
    let videoFrame0 = try await helper.detectVideoFrame(image: womanHands, timestampMs: 0)
    XCTAssertEqual(videoFrame0.handCount, 2)
    videoFrame0.hands.forEach { assertValidHand($0) }

    let videoFrame1 = try await helper.detectVideoFrame(image: victory, timestampMs: 100)
    XCTAssertGreaterThanOrEqual(videoFrame1.handCount, 1)
    videoFrame1.hands.forEach { assertValidHand($0) }

    // 3. LIVE_STREAM mode on GPU (Metal)
    let expectation = expectation(description: "Receive GPU live stream hand landmarks")
    final class GpuCaptureBox: @unchecked Sendable {
      private let lock = NSLock()
      private var result: Result<HandLandmarkerFrameResult, HandLandmarkerError>?

      func storeIfEmpty(_ outcome: Result<HandLandmarkerFrameResult, HandLandmarkerError>) -> Bool {
        lock.withLock {
          guard result == nil else { return false }
          result = outcome
          return true
        }
      }

      func value() -> Result<HandLandmarkerFrameResult, HandLandmarkerError>? {
        lock.withLock { result }
      }
    }
    let capture = GpuCaptureBox()

    try await helper.load(delegate: .gpu, runningMode: .liveStream, numHands: 2) { outcome in
      if capture.storeIfEmpty(outcome) {
        expectation.fulfill()
      }
    }
    try await helper.detectLiveStream(image: womanHands, timestampMs: 2_000)
    await fulfillment(of: [expectation], timeout: 15.0)

    let outcome = try XCTUnwrap(capture.value())
    switch outcome {
    case .success(let frame):
      XCTAssertEqual(frame.handCount, 2)
      frame.hands.forEach { assertValidHand($0) }
    case .failure(let error):
      XCTFail("GPU LIVE_STREAM failed: \(error.localizedDescription)")
    }

    await helper.close()
  }

  // MARK: - Error Handling Tests

  func testUninitializedAndWrongRunningModeErrors() async throws {
    let helper = HandLandmarkerHelper()
    let image = try loadBundledPhoto(.twoHands)

    do {
      _ = try await helper.detect(image: image)
      XCTFail("Expected .notInitialized before load")
    } catch let error as HandLandmarkerError {
      XCTAssertEqual(error, .notInitialized)
    }

    try await helper.load(delegate: .cpu, runningMode: .video, numHands: 2)
    do {
      _ = try await helper.detect(image: image)
      XCTFail("Expected .wrongRunningMode when calling detect(image:) in VIDEO mode")
    } catch let error as HandLandmarkerError {
      XCTAssertEqual(error, .wrongRunningMode(expected: .image, actual: .video))
    }
  }

  // MARK: - ViewModel Tests

  @MainActor
  func testViewModelConfigureAndGalleryDetection() async throws {
    let viewModel = HandLandmarkerViewModel(autoLoad: false, autoDetectOnInitialLoad: false)
    XCTAssertFalse(viewModel.isReady)
    XCTAssertNotNil(viewModel.displayImage)

    let loaded = await viewModel.configure(
      delegate: .cpu,
      runningMode: .image,
      numHands: 2,
      minHandDetectionConfidence: 0.5,
      minHandPresenceConfidence: 0.5,
      minTrackingConfidence: 0.5
    )
    XCTAssertTrue(loaded)
    XCTAssertTrue(viewModel.isReady)
    XCTAssertNil(viewModel.errorMessage)

    let frame = await viewModel.detectCurrentPhoto()
    let unwrapped = try XCTUnwrap(frame)
    XCTAssertEqual(unwrapped.handCount, 2)
    XCTAssertEqual(viewModel.activeFrameResult, unwrapped)

    // Verify VIDEO frame detection via ViewModel
    let victoryImage = try loadBundledPhoto(.victory)
    let videoFrame = await viewModel.detectVideoFrame(image: victoryImage, timestampMs: 150)
    XCTAssertNotNil(videoFrame)
    XCTAssertGreaterThanOrEqual(videoFrame?.handCount ?? 0, 1)

    // Verify GPU delegate switching via ViewModel succeeds cleanly
    let gpuLoaded = await viewModel.configure(delegate: .gpu, runningMode: .image, numHands: 2)
    XCTAssertTrue(gpuLoaded)
    XCTAssertEqual(viewModel.selectedDelegate, .gpu)
    XCTAssertNil(viewModel.errorMessage)
    // `detectVideoFrame(image:timestampMs:)` left the victory photo on display, so detect the photo
    // with two hands again instead of the current one.
    let gpuFrame = await viewModel.detect(image: try loadBundledPhoto(.twoHands))
    XCTAssertEqual(gpuFrame?.handCount, 2)

    // Switch back to CPU cleanly
    let cpuReloaded = await viewModel.configure(delegate: .cpu, runningMode: .image, numHands: 2)
    XCTAssertTrue(cpuReloaded)
    XCTAssertEqual(viewModel.selectedDelegate, .cpu)

    // Verify Camera tab gracefully enters .unavailable on Simulator (never crashes)
    #if targetEnvironment(simulator)
    viewModel.selectInputSource(.camera)
    XCTAssertEqual(viewModel.inputSource, .camera)
    XCTAssertEqual(viewModel.cameraState, .unavailable)
    viewModel.selectInputSource(.gallery)
    XCTAssertEqual(viewModel.inputSource, .gallery)
    #endif
  }
}
