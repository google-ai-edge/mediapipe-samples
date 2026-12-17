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

@testable import PoseLandmarker

final class PoseLandmarkerTests: XCTestCase {

  // MARK: - Spec Reference Constants (pose_landmarker.json / pose.jpg)

  private struct ExpectedLandmark {
    let name: String
    let index: Int
    let x: Float
    let y: Float
    let tolerance: Float
  }

  private static let warriorPoseSpecLandmarks: [ExpectedLandmark] = [
    ExpectedLandmark(name: "nose", index: 0, x: 0.458, y: 0.43, tolerance: 0.05),
    ExpectedLandmark(name: "left shoulder", index: 11, x: 0.545, y: 0.48, tolerance: 0.06),
    ExpectedLandmark(name: "right shoulder", index: 12, x: 0.455, y: 0.49, tolerance: 0.06),
    ExpectedLandmark(name: "left wrist", index: 15, x: 0.70, y: 0.47, tolerance: 0.06),
    ExpectedLandmark(name: "right wrist", index: 16, x: 0.30, y: 0.465, tolerance: 0.06),
    ExpectedLandmark(name: "left ankle", index: 27, x: 0.705, y: 0.92, tolerance: 0.06),
    ExpectedLandmark(name: "right ankle", index: 28, x: 0.35, y: 0.915, tolerance: 0.06),
  ]

  // MARK: - Helpers

  private func loadBundledSampleImage(_ sample: BundledPoseSample) throws -> CGImage {
    let url = try XCTUnwrap(
      sample.url(in: .main),
      "Bundled sample '\(sample.id)' was not found in Bundle.main"
    )
    let raw = try XCTUnwrap(
      SampleImageIO.decodeUprightCGImage(at: url),
      "Failed to decode bundled sample '\(sample.id)'"
    )
    return PoseLandmarkerHelper.normalizedRGBAImage(from: raw) ?? raw
  }

  private func assertWarriorPoseMatchesSpec(
    _ result: PoseLandmarkerDetectionResult,
    expectMask: Bool,
    context: String
  ) throws {
    XCTAssertEqual(result.poses.count, 1, "\(context): expected 1 pose")
    let pose = try XCTUnwrap(result.poses.first, "\(context): missing pose")
    XCTAssertEqual(pose.landmarks.count, 33, "\(context): expected 33 normalized landmarks")
    XCTAssertEqual(pose.worldLandmarks.count, 33, "\(context): expected 33 world landmarks")

    for expected in Self.warriorPoseSpecLandmarks {
      let actual = pose.landmarks[expected.index]
      XCTAssertEqual(
        actual.x,
        expected.x,
        accuracy: expected.tolerance,
        "\(context): \(expected.name) [\(expected.index)] x=\(actual.x) outside \(expected.x)±\(expected.tolerance)"
      )
      XCTAssertEqual(
        actual.y,
        expected.y,
        accuracy: expected.tolerance,
        "\(context): \(expected.name) [\(expected.index)] y=\(actual.y) outside \(expected.y)±\(expected.tolerance)"
      )
    }

    if expectMask {
      let mask = try XCTUnwrap(pose.segmentationMask, "\(context): expected segmentation mask")
      XCTAssertGreaterThan(mask.width, 0, "\(context): invalid mask width")
      XCTAssertGreaterThan(mask.height, 0, "\(context): invalid mask height")
      XCTAssertGreaterThanOrEqual(
        mask.foregroundFraction,
        0.03,
        "\(context): mask fraction \(mask.foregroundFraction) below 0.03"
      )
      XCTAssertLessThanOrEqual(
        mask.foregroundFraction,
        0.12,
        "\(context): mask fraction \(mask.foregroundFraction) above 0.12"
      )
      XCTAssertGreaterThanOrEqual(
        mask.centroidX,
        0.4,
        "\(context): mask centroidX \(mask.centroidX) below 0.4"
      )
      XCTAssertLessThanOrEqual(
        mask.centroidX,
        0.6,
        "\(context): mask centroidX \(mask.centroidX) above 0.6"
      )
      XCTAssertGreaterThanOrEqual(
        mask.centroidY,
        0.5,
        "\(context): mask centroidY \(mask.centroidY) below 0.5"
      )
      XCTAssertLessThanOrEqual(
        mask.centroidY,
        0.8,
        "\(context): mask centroidY \(mask.centroidY) above 0.8"
      )
      XCTAssertNotNil(mask.makeOverlayImage(), "\(context): failed to create mask overlay CGImage")
    } else {
      XCTAssertNil(pose.segmentationMask, "\(context): mask should be nil when disabled")
    }
  }

  // MARK: - Canonical Connections Parity

  func testCanonicalConnectionsMatchSDK() {
    let sdkSet = Set(PoseLandmarkerHelper.sdkConnectionPairs.map { "\($0.start)-\($0.end)" })
    let canonicalSet = Set(PoseConnection.canonicalConnections.map { "\($0.start)-\($0.end)" })
    XCTAssertEqual(canonicalSet.count, 35)
    XCTAssertEqual(canonicalSet, sdkSet, "Canonical pose connections must match SDK PoseLandmarker.poseLandmarks")
  }

  // MARK: - All 3 Real Models (IMAGE & VIDEO Modes + Segmentation Mask)

  func testAllModelsImageModeWithSegmentationMaskMatchesSpec() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let helper = PoseLandmarkerHelper()

    for model in PoseLandmarkerModelOption.allCases {
      let config = PoseLandmarkerConfiguration(
        model: model,
        delegate: .cpu,
        runningMode: .image,
        numPoses: 1,
        outputSegmentationMasks: true
      )
      let loadMs = try await helper.load(configuration: config)
      XCTAssertGreaterThan(loadMs, 0)

      let result = try await helper.detect(image: warriorImage)
      try assertWarriorPoseMatchesSpec(
        result,
        expectMask: true,
        context: "IMAGE \(model.displayName) CPU"
      )
    }
  }

  func testAllModelsVideoModeMatchesSpec() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let helper = PoseLandmarkerHelper()

    for model in PoseLandmarkerModelOption.allCases {
      let config = PoseLandmarkerConfiguration(
        model: model,
        delegate: .cpu,
        runningMode: .video,
        numPoses: 1,
        outputSegmentationMasks: true
      )
      _ = try await helper.load(configuration: config)

      for (index, timestampMs) in [0, 100, 200].enumerated() {
        let result = try await helper.detectVideoFrame(image: warriorImage, timestampMs: timestampMs)
        XCTAssertEqual(result.timestampMs, timestampMs)
        try assertWarriorPoseMatchesSpec(
          result,
          expectMask: true,
          context: "VIDEO \(model.displayName) frame \(index)"
        )
      }
    }
  }

  @MainActor
  func testLiveStreamModeDelivers33LandmarksOnCpuAndGpu() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let viewModel = PoseLandmarkerViewModel(
      model: .full,
      delegate: .cpu,
      autoLoad: false
    )

    for (idx, delegate) in PoseLandmarkerDelegateOption.allCases.enumerated() {
      let loaded = await viewModel.configure(
        model: .full,
        delegate: delegate,
        runningMode: .liveStream,
        numPoses: 1,
        outputSegmentationMasks: false
      )
      XCTAssertTrue(
        loaded,
        "Failed to load LIVE_STREAM \(delegate.displayName): \(viewModel.errorMessage ?? "unknown")"
      )

      let result = await viewModel.detectLiveStreamFrame(
        image: warriorImage,
        timestampMs: (idx + 1) * 100
      )
      let unwrapped = try XCTUnwrap(
        result,
        "Live stream callback (\(delegate.displayName)) did not return a result"
      )
      try assertWarriorPoseMatchesSpec(
        unwrapped,
        expectMask: false,
        context: "LIVE_STREAM Full \(delegate.displayName)"
      )
    }
  }

  // MARK: - Bundled Samples & Multi-Pose Detection

  @MainActor
  func testAllBundledSamplePhotosDetectPoses() async throws {
    let viewModel = PoseLandmarkerViewModel(model: .full, delegate: .cpu, autoLoad: false)
    let loaded = await viewModel.loadLandmarker()
    XCTAssertTrue(loaded)

    for sample in [BundledPoseSample.warriorPose, BundledPoseSample.seatedStretch] {
      let image = try loadBundledSampleImage(sample)
      let detected = await viewModel.detect(image: image)
      let result = try XCTUnwrap(detected)
      XCTAssertEqual(result.poses.count, 1, "Expected 1 pose in \(sample.label)")
      XCTAssertEqual(result.poses[0].landmarks.count, 33)
    }

    // Two Walkers with numPoses = 2 should detect both people cleanly.
    let reconfigured = await viewModel.configure(numPoses: 2)
    XCTAssertTrue(reconfigured)
    let walkingImage = try loadBundledSampleImage(.walkingPair)
    let multiDetected = await viewModel.detect(image: walkingImage)
    let multiResult = try XCTUnwrap(multiDetected)
    XCTAssertEqual(multiResult.poses.count, 2, "Expected 2 poses in Two Walkers when numPoses = 2")
    for pose in multiResult.poses {
      XCTAssertEqual(pose.landmarks.count, 33)
    }
  }

  // MARK: - Per-Model GPU Verification & Exhaustive UI Option Combinations

  func testAllModelsGpuImageAndVideoModesMatchSpec() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let helper = PoseLandmarkerHelper()

    for model in PoseLandmarkerModelOption.allCases {
      // IMAGE mode on GPU Metal: verify all 33 landmarks match spec and mask centroid lies on body.
      let imageConfig = PoseLandmarkerConfiguration(
        model: model,
        delegate: .gpu,
        runningMode: .image,
        numPoses: 1,
        outputSegmentationMasks: true
      )
      let loadMs = try await helper.load(configuration: imageConfig)
      XCTAssertGreaterThan(loadMs, 0)
      let imageResult = try await helper.detect(image: warriorImage)
      XCTAssertEqual(imageResult.poses.count, 1, "IMAGE \(model.displayName) GPU: expected 1 pose")
      let pose = try XCTUnwrap(imageResult.poses.first)
      XCTAssertEqual(pose.landmarks.count, 33)
      XCTAssertEqual(pose.worldLandmarks.count, 33)
      for expected in Self.warriorPoseSpecLandmarks {
        let actual = pose.landmarks[expected.index]
        XCTAssertEqual(actual.x, expected.x, accuracy: expected.tolerance)
        XCTAssertEqual(actual.y, expected.y, accuracy: expected.tolerance)
      }
      let gpuMask = try XCTUnwrap(pose.segmentationMask)
      XCTAssertGreaterThan(gpuMask.foregroundFraction, 0.0)
      XCTAssertGreaterThanOrEqual(gpuMask.centroidX, 0.4)
      XCTAssertLessThanOrEqual(gpuMask.centroidX, 0.6)
      XCTAssertGreaterThanOrEqual(gpuMask.centroidY, 0.5)
      XCTAssertLessThanOrEqual(gpuMask.centroidY, 0.8)
      XCTAssertNotNil(gpuMask.makeOverlayImage())

      // VIDEO mode on GPU Metal across consecutive timestamps.
      let videoConfig = PoseLandmarkerConfiguration(
        model: model,
        delegate: .gpu,
        runningMode: .video,
        numPoses: 1,
        outputSegmentationMasks: false
      )
      _ = try await helper.load(configuration: videoConfig)
      for timestampMs in [0, 100] {
        let frameResult = try await helper.detectVideoFrame(
          image: warriorImage,
          timestampMs: timestampMs
        )
        try assertWarriorPoseMatchesSpec(
          frameResult,
          expectMask: false,
          context: "VIDEO \(model.displayName) GPU t=\(timestampMs)"
        )
      }
    }
  }

  @MainActor
  func testEveryUserSelectableOptionCombinationSucceeds() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let viewModel = PoseLandmarkerViewModel(autoLoad: false)

    for model in PoseLandmarkerModelOption.allCases {
      let uiDelegates: [PoseLandmarkerDelegateOption] =
        model.supportsGpuInUI ? PoseLandmarkerDelegateOption.allCases : [.cpu]

      for delegate in uiDelegates {
        for masks in [false, true] {
          for maxPoses in [1, 2, 4] {
            let loaded = await viewModel.configure(
              model: model,
              delegate: delegate,
              runningMode: .image,
              numPoses: maxPoses,
              minPoseDetectionConfidence: 0.5,
              minPosePresenceConfidence: 0.5,
              minTrackingConfidence: 0.5,
              outputSegmentationMasks: masks
            )
            XCTAssertTrue(
              loaded,
              "UI option combo failed to load (\(model.displayName), \(delegate.displayName), masks=\(masks), maxPoses=\(maxPoses)): \(viewModel.errorMessage ?? "unknown")"
            )
            XCTAssertNil(viewModel.errorMessage)

            let detected = await viewModel.detect(image: warriorImage)
            let unwrapped = try XCTUnwrap(
              detected,
              "UI option combo failed detection (\(model.displayName), \(delegate.displayName), masks=\(masks), maxPoses=\(maxPoses)): \(viewModel.errorMessage ?? "unknown")"
            )
            XCTAssertNil(viewModel.errorMessage)
            XCTAssertEqual(unwrapped.poses.count, 1)
            XCTAssertEqual(unwrapped.poses[0].landmarks.count, 33)
            if masks {
              XCTAssertNotNil(unwrapped.poses[0].segmentationMask)
            } else {
              XCTAssertNil(unwrapped.poses[0].segmentationMask)
            }
          }
        }
      }
    }
  }

  @MainActor
  func testConfidenceThresholdsAndRegionVisibilityTelemetry() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let viewModel = PoseLandmarkerViewModel(autoLoad: false)

    for threshold: Float in [0.10, 0.50, 0.70] {
      let loaded = await viewModel.configure(
        model: .full,
        delegate: .cpu,
        runningMode: .image,
        numPoses: 1,
        minPoseDetectionConfidence: threshold,
        minPosePresenceConfidence: threshold,
        minTrackingConfidence: threshold
      )
      XCTAssertTrue(loaded)
      let detected = await viewModel.detect(image: warriorImage)
      let result = try XCTUnwrap(detected)
      XCTAssertEqual(result.poses.count, 1)
      XCTAssertEqual(viewModel.primaryPoseRegionVisibilities.count, 4)
      for region in viewModel.primaryPoseRegionVisibilities {
        XCTAssertGreaterThan(region.visibility, 0.5, "Region \(region.label) visibility unexpectedly low")
      }
    }
  }

  // MARK: - ViewModel State, Simulator Fallback, and Error Surfacing

  @MainActor
  func testSimulatorCameraModeGracefullyFallsBack() async {
    let viewModel = PoseLandmarkerViewModel(autoLoad: false)
    let loaded = await viewModel.loadLandmarker()
    XCTAssertTrue(loaded)

    #if targetEnvironment(simulator)
    viewModel.setWorkspaceMode(.camera)
    XCTAssertEqual(viewModel.cameraState, .simulatorUnavailable)
    XCTAssertNil(viewModel.errorMessage)

    viewModel.setWorkspaceMode(.gallery)
    XCTAssertEqual(viewModel.workspaceMode, .gallery)
    XCTAssertNil(viewModel.errorMessage)
    #endif
  }

  func testHelperGuardAndModelLocatorErrors() async throws {
    let warriorImage = try loadBundledSampleImage(.warriorPose)
    let helper = PoseLandmarkerHelper()

    // Calling detect before load throws .notInitialized.
    do {
      _ = try await helper.detect(image: warriorImage)
      XCTFail("Expected detect before load to throw .notInitialized")
    } catch let error as PoseLandmarkerError {
      XCTAssertEqual(error, .notInitialized)
    }

    // Mode mismatch throws .modeMismatch.
    _ = try await helper.load(
      configuration: PoseLandmarkerConfiguration(model: .lite, runningMode: .image)
    )
    do {
      _ = try await helper.detectVideoFrame(image: warriorImage, timestampMs: 100)
      XCTFail("Expected detectVideoFrame in IMAGE mode to throw .modeMismatch")
    } catch let error as PoseLandmarkerError {
      XCTAssertEqual(error, .modeMismatch(expected: .video, actual: .image))
    }

    // SampleModelLocator rejects missing and empty stub files cleanly.
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("pose_locator_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let stubName = "nonexistent_pose_stub"
    let stubURL = tempDir.appendingPathComponent("\(stubName).task")
    FileManager.default.createFile(atPath: stubURL.path, contents: Data())

    let locator = SampleModelLocator(bundle: .main, overrideDirectories: [tempDir])
    XCTAssertThrowsError(try locator.locate(resourceName: stubName, fileExtension: "task")) { err in
      XCTAssertEqual(err as? SampleModelError, .emptyStub(filename: "\(stubName).task"))
    }
    XCTAssertThrowsError(
      try locator.locate(resourceName: "totally_missing_model", fileExtension: "task")
    ) { err in
      XCTAssertEqual(err as? SampleModelError, .missing(filename: "totally_missing_model.task"))
    }
  }
}
