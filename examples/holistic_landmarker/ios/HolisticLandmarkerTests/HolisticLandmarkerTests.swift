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
import ImageIO
import MediaPipeSampleTesting
import MediaPipeSampleUI
import UniformTypeIdentifiers
import XCTest

@testable import HolisticLandmarker

final class HolisticLandmarkerTests: XCTestCase {

  private static var testBundle: Bundle {
    Bundle(for: HolisticLandmarkerTests.self)
  }

  private static func loadSpecImage() throws -> CGImage {
    let url = try XCTUnwrap(
      testBundle.url(forResource: "business-person", withExtension: "png"),
      "Missing business-person.png in HolisticLandmarkerTests bundle"
    )
    return try XCTUnwrap(SampleImageIO.decodeUprightCGImage(at: url))
  }

  private func assertSpecExpectations(
    _ output: HolisticLandmarkerOutput,
    expectBlendshapes: Bool,
    expectMask: Bool,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    // 1. Pose landmarks: 33 total, head-to-hips (0...24) within verify.py inFrame margin [-0.25, 1.25].
    XCTAssertEqual(output.poseLandmarks.count, 33, "Expected 33 pose landmarks", file: file, line: line)
    for index in 0...24 {
      let lm = output.poseLandmarks[index]
      XCTAssertTrue(
        (-0.25...1.25).contains(lm.x) && (-0.25...1.25).contains(lm.y),
        "Pose landmark \(index) expected in frame [-0.25, 1.25], got (\(lm.x), \(lm.y))",
        file: file,
        line: line
      )
    }
    let poseNose = output.poseLandmarks[0]
    XCTAssertEqual(poseNose.x, 0.535, accuracy: 0.06, "Pose nose x", file: file, line: line)
    XCTAssertEqual(poseNose.y, 0.252, accuracy: 0.06, "Pose nose y", file: file, line: line)

    let leftShoulder = output.poseLandmarks[11]
    XCTAssertEqual(leftShoulder.x, 0.76, accuracy: 0.08, "Left shoulder x", file: file, line: line)
    XCTAssertEqual(leftShoulder.y, 0.48, accuracy: 0.08, "Left shoulder y", file: file, line: line)

    let rightShoulder = output.poseLandmarks[12]
    XCTAssertEqual(rightShoulder.x, 0.20, accuracy: 0.08, "Right shoulder x", file: file, line: line)
    XCTAssertEqual(rightShoulder.y, 0.47, accuracy: 0.08, "Right shoulder y", file: file, line: line)

    // 2. Face landmarks: 478 total, nose tip (index 1).
    XCTAssertEqual(output.faceLandmarks.count, 478, "Expected 478 face landmarks", file: file, line: line)
    let faceNoseTip = output.faceLandmarks[1]
    XCTAssertEqual(faceNoseTip.x, 0.535, accuracy: 0.05, "Face nose tip x", file: file, line: line)
    XCTAssertEqual(faceNoseTip.y, 0.252, accuracy: 0.05, "Face nose tip y", file: file, line: line)

    // 3. Right hand landmarks: 21 total, wrist (index 0).
    XCTAssertEqual(
      output.rightHandLandmarks.count,
      21,
      "Expected 21 right hand landmarks",
      file: file,
      line: line
    )
    let rightWrist = output.rightHandLandmarks[0]
    XCTAssertEqual(rightWrist.x, 0.54, accuracy: 0.08, "Right wrist x", file: file, line: line)
    XCTAssertEqual(rightWrist.y, 0.59, accuracy: 0.08, "Right wrist y", file: file, line: line)

    // 4. Face blendshapes (52 when enabled).
    if expectBlendshapes {
      XCTAssertEqual(
        output.faceBlendshapes.count,
        52,
        "Expected 52 face blendshapes",
        file: file,
        line: line
      )
    } else {
      XCTAssertTrue(
        output.faceBlendshapes.isEmpty,
        "Blendshapes should be empty when disabled",
        file: file,
        line: line
      )
    }

    // 5. Pose segmentation mask when enabled.
    if expectMask {
      guard let mask = output.segmentationMask else {
        XCTFail("Expected non-nil pose segmentation mask", file: file, line: line)
        return
      }
      XCTAssertGreaterThan(mask.width, 0, file: file, line: line)
      XCTAssertGreaterThan(mask.height, 0, file: file, line: line)
      XCTAssertTrue(
        (0.4...0.7).contains(mask.foregroundFraction),
        "Mask foreground fraction \(mask.foregroundFraction) outside [0.4, 0.7]",
        file: file,
        line: line
      )
      XCTAssertTrue(
        (0.35...0.65).contains(mask.centroidX),
        "Mask centroidX \(mask.centroidX) outside [0.35, 0.65]",
        file: file,
        line: line
      )
      XCTAssertTrue(
        (0.45...0.80).contains(mask.centroidY),
        "Mask centroidY \(mask.centroidY) outside [0.45, 0.80]",
        file: file,
        line: line
      )
      XCTAssertNotNil(
        mask.makeTintedCGImage(),
        "Expected tinted CGImage to render cleanly from segmentation mask",
        file: file,
        line: line
      )
    } else {
      XCTAssertNil(output.segmentationMask, "Mask should be nil when disabled", file: file, line: line)
    }
  }

  // MARK: - Spec Tests (IMAGE / VIDEO / LIVE_STREAM)

  func testImageModeMatchesReleaseValidationSpec() async throws {
    let image = try Self.loadSpecImage()
    let helper = HolisticLandmarkerHelper()
    let config = HolisticLandmarkerConfiguration(
      delegate: .cpu,
      runningMode: .image,
      outputFaceBlendshapes: true,
      outputPoseSegmentationMask: true
    )

    let loadMs = try await helper.load(configuration: config)
    XCTAssertGreaterThan(loadMs, 0)

    let output = try await helper.detect(image: image)
    XCTAssertGreaterThan(output.inferenceTimeMs, 0)
    assertSpecExpectations(output, expectBlendshapes: true, expectMask: true)
  }

  func testVideoModeMatchesReleaseValidationSpec() async throws {
    let image = try Self.loadSpecImage()
    let helper = HolisticLandmarkerHelper()
    let config = HolisticLandmarkerConfiguration(
      delegate: .cpu,
      runningMode: .video,
      outputFaceBlendshapes: true,
      outputPoseSegmentationMask: true
    )

    _ = try await helper.load(configuration: config)

    var lastOutput: HolisticLandmarkerOutput?
    for timestampMs in [0, 33, 66] {
      let frameOutput = try await helper.detect(
        videoFrame: image,
        timestampInMilliseconds: timestampMs
      )
      XCTAssertEqual(frameOutput.timestampMs, timestampMs)
      lastOutput = frameOutput
    }

    let finalOutput = try XCTUnwrap(lastOutput)
    assertSpecExpectations(finalOutput, expectBlendshapes: true, expectMask: true)
  }

  @MainActor
  func testLiveStreamModeDeliversAsyncResult() async throws {
    let image = try Self.loadSpecImage()
    let viewModel = HolisticLandmarkerViewModel(
      configuration: HolisticLandmarkerConfiguration(
        delegate: .cpu,
        runningMode: .liveStream,
        outputFaceBlendshapes: true,
        outputPoseSegmentationMask: false
      ),
      autoLoad: false
    )

    let loaded = await viewModel.loadLandmarker()
    XCTAssertTrue(loaded, "Expected LIVE_STREAM landmarker to initialize: \(viewModel.errorMessage ?? "")")

    let output = try await viewModel.detectLiveStream(image: image, timestampInMilliseconds: 100)
    XCTAssertEqual(output.timestampMs, 100)
    assertSpecExpectations(output, expectBlendshapes: true, expectMask: false)
  }

  // MARK: - Bundled Sample Photos

  @MainActor
  func testAllBundledSamplePhotosDetectHolisticLandmarks() async throws {
    let viewModel = HolisticLandmarkerViewModel(
      configuration: HolisticLandmarkerConfiguration(
        delegate: .cpu,
        runningMode: .image,
        outputFaceBlendshapes: true,
        outputPoseSegmentationMask: true
      ),
      autoLoad: false
    )
    let loaded = await viewModel.loadLandmarker()
    XCTAssertTrue(loaded, "Failed to load HolisticLandmarker: \(viewModel.errorMessage ?? "")")

    for sample in BundledHolisticSample.allCases {
      let image = try XCTUnwrap(
        viewModel.sampleImage(for: sample),
        "Bundled sample '\(sample.resourceName).jpg' missing from app bundle"
      )
      let detected = await viewModel.detect(image: image)
      let output = try XCTUnwrap(
        detected,
        "Detection failed on sample '\(sample.label)': \(viewModel.errorMessage ?? "")"
      )
      XCTAssertNil(viewModel.errorMessage)
      XCTAssertEqual(output.faceLandmarks.count, 478, "Sample '\(sample.label)' should detect 478 face landmarks")
      XCTAssertEqual(output.poseLandmarks.count, 33, "Sample '\(sample.label)' should detect 33 pose landmarks")
      XCTAssertGreaterThanOrEqual(
        output.detectedHandsCount,
        1,
        "Sample '\(sample.label)' should detect at least 1 hand"
      )
      if sample == .fullPose {
        XCTAssertEqual(output.detectedHandsCount, 2, "Full Pose sample should detect both left and right hands")
      }
      XCTAssertEqual(output.faceBlendshapes.count, 52, "Sample '\(sample.label)' should output 52 blendshapes")
      XCTAssertNotNil(output.segmentationMask, "Sample '\(sample.label)' should output pose segmentation mask")
      print(
        "[HolisticSample] \(sample.label): face=\(output.faceLandmarks.count), "
          + "pose=\(output.poseLandmarks.count), leftHand=\(output.leftHandLandmarks.count), "
          + "rightHand=\(output.rightHandLandmarks.count), blendshapes=\(output.faceBlendshapes.count), "
          + "mask=\(output.segmentationMask != nil), latency=\(String(format: "%.1f", output.inferenceTimeMs))ms"
      )
    }
  }

  // MARK: - Oriented Image Normalization

  func testOrientedImagesNormalizeAndDetectCleanly() async throws {
    let cgImage = try Self.loadSpecImage()

    let helper = HolisticLandmarkerHelper()
    _ = try await helper.load(configuration: .defaultValue)

    for orientation in [CGImagePropertyOrientation.up, .right, .left, .down] {
      let data = NSMutableData()
      let destination = try XCTUnwrap(
        CGImageDestinationCreateWithData(
          data,
          UTType.jpeg.identifier as CFString,
          1,
          nil
        )
      )
      CGImageDestinationAddImage(
        destination,
        cgImage,
        [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary
      )
      XCTAssertTrue(CGImageDestinationFinalize(destination))
      let decoded = try XCTUnwrap(SampleImageIO.decodeUprightCGImage(from: data as Data))
      let output = try await helper.detect(image: decoded)
      XCTAssertGreaterThan(output.imageSize.width, 0)
      XCTAssertGreaterThan(output.imageSize.height, 0)
      if orientation == .up {
        XCTAssertEqual(output.poseLandmarks.count, 33)
        XCTAssertEqual(output.faceLandmarks.count, 478)
      }
    }
  }

  // MARK: - Exhaustive User-Selectable Option Combinations

  @MainActor
  func testAllUserSelectableOptionCombinationsSucceed() async throws {
    let image = try Self.loadSpecImage()
    let viewModel = HolisticLandmarkerViewModel(autoLoad: false)

    let optionCombinations: [(blendshapes: Bool, mask: Bool, confidence: Float)] = [
      (true, false, 0.5),
      (false, false, 0.5),
      (true, true, 0.5),
      (false, true, 0.5),
      (true, false, 0.3),
      (true, false, 0.7),
    ]

    for combo in optionCombinations {
      let configured = await viewModel.configure(
        delegate: .cpu,
        runningMode: .image,
        minFaceDetectionConfidence: combo.confidence,
        minFaceSuppressionThreshold: combo.confidence,
        minFacePresenceConfidence: combo.confidence,
        minPoseDetectionConfidence: combo.confidence,
        minPoseSuppressionThreshold: combo.confidence,
        minPosePresenceConfidence: combo.confidence,
        minHandLandmarksConfidence: combo.confidence,
        outputFaceBlendshapes: combo.blendshapes,
        outputPoseSegmentationMask: combo.mask
      )
      XCTAssertTrue(
        configured,
        "Configuration failed for blendshapes=\(combo.blendshapes), mask=\(combo.mask), conf=\(combo.confidence): \(viewModel.errorMessage ?? "")"
      )

      let detected = await viewModel.detect(image: image)
      let output = try XCTUnwrap(
        detected,
        "Inference failed for combo blendshapes=\(combo.blendshapes), mask=\(combo.mask), conf=\(combo.confidence)"
      )
      XCTAssertNil(viewModel.errorMessage)
      XCTAssertEqual(output.poseLandmarks.count, 33)
      XCTAssertEqual(output.faceLandmarks.count, 478)
      XCTAssertEqual(output.faceBlendshapes.count, combo.blendshapes ? 52 : 0)
      XCTAssertEqual(output.segmentationMask != nil, combo.mask)
      XCTAssertEqual(viewModel.maskOverlayImage != nil, combo.mask)
    }
  }

  // MARK: - GPU Delegate Probe

  func testGpuDelegateBehaviorIsExplicitAndSafe() async throws {
    let image = try Self.loadSpecImage()
    let helper = HolisticLandmarkerHelper()

    // 1. GPU + pose segmentation mask works since MediaPipe Tasks 1.3.0. Earlier releases aborted
    // in a C++ ABSL_CHECK (`4 == ChannelSize() (4 vs. 1)`), so the helper used to reject it.
    let gpuMaskConfig = HolisticLandmarkerConfiguration(
      delegate: .gpu,
      runningMode: .image,
      outputFaceBlendshapes: true,
      outputPoseSegmentationMask: true
    )
    _ = try await helper.load(configuration: gpuMaskConfig)
    let gpuMaskOutput = try await helper.detect(image: image)
    assertSpecExpectations(gpuMaskOutput, expectBlendshapes: true, expectMask: true)

    // 2. GPU without pose segmentation mask succeeds cleanly on programmatic callers.
    let gpuConfig = HolisticLandmarkerConfiguration(
      delegate: .gpu,
      runningMode: .image,
      outputFaceBlendshapes: true,
      outputPoseSegmentationMask: false
    )

    do {
      let loadMs = try await helper.load(configuration: gpuConfig)
      let output = try await helper.detect(image: image)
      print(
        "[HolisticGPU] SUCCEEDED (mask=false): load=\(String(format: "%.1f", loadMs))ms, "
          + "inference=\(String(format: "%.1f", output.inferenceTimeMs))ms, "
          + "face=\(output.faceLandmarks.count), pose=\(output.poseLandmarks.count), "
          + "rightHand=\(output.rightHandLandmarks.count), blendshapes=\(output.faceBlendshapes.count)"
      )
      XCTAssertEqual(output.poseLandmarks.count, 33)
      XCTAssertEqual(output.faceLandmarks.count, 478)
    } catch let error as HolisticLandmarkerError {
      print("[HolisticGPU] REJECTED CLEANLY: \(error.localizedDescription)")
      XCTAssertTrue(error.isGpuError, "Expected gpuUnsupported error when GPU delegate fails")
      XCTAssertFalse(
        HolisticLandmarkerViewModel.isGpuDelegateSupportedInUI,
        "GPU must remain hidden from UI when GPU delegate is unsupported"
      )
    }
  }

  // MARK: - Workspace Switching & Simulator Fallback

  @MainActor
  func testSimulatorCameraFallbackAndLayerToggles() async throws {
    let viewModel = HolisticLandmarkerViewModel(autoLoad: false)
    let loaded = await viewModel.loadLandmarker()
    XCTAssertTrue(loaded)

    let initialOutput = await viewModel.detectCurrentImage()
    XCTAssertNotNil(initialOutput)

    viewModel.toggleFaceLayer()
    XCTAssertFalse(viewModel.showFace)
    viewModel.togglePoseLayer()
    XCTAssertFalse(viewModel.showPose)
    viewModel.toggleHandsLayer()
    XCTAssertFalse(viewModel.showHands)

    #if targetEnvironment(simulator)
    viewModel.selectWorkspace(.camera)
    XCTAssertFalse(viewModel.isCameraHardwareAvailable)
    XCTAssertEqual(viewModel.cameraStatus, .unavailable)

    viewModel.selectWorkspace(.gallery)
    XCTAssertEqual(viewModel.selectedWorkspace, .gallery)
    #endif
  }

  // MARK: - Pure Unit Tests (Geometry, Topology, Error Handling)

  func testGeometryTopologyAndBlendshapeFormatting() {
    let fitPortrait = HolisticGeometry.aspectFitRect(
      for: CGSize(width: 600, height: 1200),
      in: CGSize(width: 300, height: 300)
    )
    XCTAssertEqual(fitPortrait.width, 150, accuracy: 0.01)
    XCTAssertEqual(fitPortrait.height, 300, accuracy: 0.01)
    XCTAssertEqual(fitPortrait.minX, 75, accuracy: 0.01)

    let fillLandscape = HolisticGeometry.aspectFillRect(
      for: CGSize(width: 1000, height: 500),
      in: CGSize(width: 300, height: 300)
    )
    XCTAssertEqual(fillLandscape.width, 600, accuracy: 0.01)
    XCTAssertEqual(fillLandscape.height, 300, accuracy: 0.01)
    XCTAssertEqual(fillLandscape.minX, -150, accuracy: 0.01)

    XCTAssertFalse(HolisticLandmarkTopology.poseConnections.isEmpty)
    XCTAssertFalse(HolisticLandmarkTopology.handConnections.isEmpty)
    XCTAssertFalse(HolisticLandmarkTopology.faceTesselationConnections.isEmpty)
    XCTAssertFalse(HolisticLandmarkTopology.faceContourConnections.isEmpty)
    XCTAssertFalse(HolisticLandmarkTopology.faceIrisConnections.isEmpty)

    XCTAssertEqual(
      HolisticBlendshapeCategory.formatDisplayName("mouthSmileLeft"),
      "Mouth Smile Left"
    )
    XCTAssertEqual(
      HolisticBlendshapeCategory.formatDisplayName("_neutral"),
      "Neutral"
    )
  }

  func testMissingAndEmptyModelLocatorErrors() {
    let emptyDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("empty_holistic_\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: emptyDir) }

    let stubName = "stubbed_holistic_\(UUID().uuidString)"
    let stubURL = emptyDir.appendingPathComponent("\(stubName).task")
    FileManager.default.createFile(atPath: stubURL.path, contents: Data())

    let locator = SampleModelLocator(bundle: Self.testBundle, overrideDirectories: [emptyDir])
    XCTAssertThrowsError(try locator.locate(resourceName: stubName, fileExtension: "task")) { err in
      XCTAssertEqual(err as? SampleModelError, .emptyStub(filename: "\(stubName).task"))
    }
    XCTAssertThrowsError(
      try locator.locate(resourceName: "nonexistent_holistic_model", fileExtension: "task")
    ) { err in
      XCTAssertEqual(err as? SampleModelError, .missing(filename: "nonexistent_holistic_model.task"))
    }
  }
}
