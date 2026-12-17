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

@testable import FaceLandmarker

final class FaceLandmarkerTests: XCTestCase {

  private func loadSpecImage() throws -> CGImage {
    let testBundle = Bundle(for: FaceLandmarkerTests.self)
    guard
      let url = testBundle.url(forResource: "business-person", withExtension: "png"),
      let image = SampleImageIO.decodeUprightCGImage(at: url)
    else {
      throw XCTSkip("business-person.png was not found in FaceLandmarkerTests bundle.")
    }
    return image
  }

  private func assertSpecOutput(_ output: FaceLandmarkerOutput) throws {
    XCTAssertEqual(output.faces.count, 1, "Expected 1 face on business-person.png")
    let face = try XCTUnwrap(output.faces.first)
    XCTAssertEqual(face.landmarks.count, 478, "Expected 478 face mesh landmarks")

    // Exact spec landmark assertions from .github/scripts/release_validate/spec/vision/face_landmarker.json
    let expectedPoints: [(name: String, index: Int, x: Float, y: Float, tol: Float)] = [
      ("nose tip", 1, 0.535, 0.252, 0.05),
      ("chin", 152, 0.535, 0.342, 0.05),
      ("right eye outer corner", 33, 0.437, 0.200, 0.05),
      ("left eye outer corner", 263, 0.612, 0.193, 0.05),
    ]
    for expected in expectedPoints {
      let pt = face.landmarks[expected.index]
      XCTAssertEqual(
        pt.x,
        expected.x,
        accuracy: expected.tol,
        "\(expected.name) (idx \(expected.index)) x out of tolerance"
      )
      XCTAssertEqual(
        pt.y,
        expected.y,
        accuracy: expected.tol,
        "\(expected.name) (idx \(expected.index)) y out of tolerance"
      )
    }

    // Spec blendshape counts and matrix shapes
    XCTAssertEqual(output.blendshapeCounts, [52])
    XCTAssertEqual(output.matrixShapes, [[4, 4]])

    // Spec blendshape score ranges: eyes open, mouth closed
    let eyeBlinkLeft = try XCTUnwrap(face.blendshapeScore(named: "eyeBlinkLeft"))
    let eyeBlinkRight = try XCTUnwrap(face.blendshapeScore(named: "eyeBlinkRight"))
    let jawOpen = try XCTUnwrap(face.blendshapeScore(named: "jawOpen"))

    XCTAssertGreaterThanOrEqual(eyeBlinkLeft, 0.0)
    XCTAssertLessThanOrEqual(eyeBlinkLeft, 0.5)
    XCTAssertGreaterThanOrEqual(eyeBlinkRight, 0.0)
    XCTAssertLessThanOrEqual(eyeBlinkRight, 0.5)
    XCTAssertGreaterThanOrEqual(jawOpen, 0.0)
    XCTAssertLessThanOrEqual(jawOpen, 0.3)

    // Sanity check head pose extracted from 4x4 transformation matrix
    let pose = try XCTUnwrap(face.transformationMatrix?.headPose)
    XCTAssertLessThan(abs(pose.pitchDegrees), 30.0)
    XCTAssertLessThan(abs(pose.yawDegrees), 30.0)
    XCTAssertLessThan(abs(pose.rollDegrees), 30.0)
  }

  // MARK: - 1. Release Spec: IMAGE Mode

  func testSpecBusinessPersonImageMode() async throws {
    let image = try loadSpecImage()
    let helper = FaceLandmarkerHelper()
    let loadMs = try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .image,
        numFaces: 1,
        outputFaceBlendshapes: true,
        outputFacialTransformationMatrixes: true,
        delegate: .cpu
      )
    )
    XCTAssertGreaterThan(loadMs, 0)

    let output = try await helper.detect(image: image)
    XCTAssertEqual(output.runningMode, .image)
    XCTAssertEqual(output.delegate, .cpu)
    XCTAssertGreaterThan(output.inferenceTimeMs, 0)
    try assertSpecOutput(output)
  }

  // MARK: - 2. Release Spec: VIDEO Mode

  func testSpecBusinessPersonVideoMode() async throws {
    let image = try loadSpecImage()
    let helper = FaceLandmarkerHelper()
    try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .video,
        numFaces: 1,
        outputFaceBlendshapes: true,
        outputFacialTransformationMatrixes: true,
        delegate: .cpu
      )
    )

    for frameIndex in 0..<3 {
      let tsMs = frameIndex * 100
      let output = try await helper.detectVideoFrame(image: image, timestampMs: tsMs)
      XCTAssertEqual(output.runningMode, .video)
      XCTAssertEqual(output.timestampMs, tsMs)
      try assertSpecOutput(output)
    }
  }

  // MARK: - 3. LIVE_STREAM Mode

  func testLiveStreamModeDeliversLandmarksAndBlendshapes() async throws {
    let image = try loadSpecImage()
    let helper = FaceLandmarkerHelper()

    let stream = AsyncStream<Result<FaceLandmarkerOutput, Error>> { continuation in
      Task {
        do {
          try await helper.load(
            configuration: FaceLandmarkerConfiguration(
              runningMode: .liveStream,
              numFaces: 1,
              outputFaceBlendshapes: true,
              outputFacialTransformationMatrixes: true,
              delegate: .cpu
            ),
            liveStreamHandler: { outcome in
              continuation.yield(outcome)
              continuation.finish()
            }
          )
          try await helper.detectLiveStream(image: image, timestampMs: 1_000)
        } catch {
          continuation.yield(.failure(error))
          continuation.finish()
        }
      }
    }

    var received: FaceLandmarkerOutput?
    for await outcome in stream {
      switch outcome {
      case .success(let output):
        received = output
      case .failure(let error):
        XCTFail("Live stream detection failed: \(error)")
      }
    }

    let output = try XCTUnwrap(received, "Expected async LIVE_STREAM callback result")
    XCTAssertEqual(output.runningMode, .liveStream)
    XCTAssertEqual(output.timestampMs, 1_000)
    try assertSpecOutput(output)
    await helper.close()
  }

  // MARK: - 4. All Bundled Portrait Samples & Multi-Face Detection

  func testBundledSamplePortraitsAndMultiFace() async throws {
    let helper = FaceLandmarkerHelper()

    // Single-face samples
    try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .image,
        numFaces: 1,
        outputFaceBlendshapes: true,
        outputFacialTransformationMatrixes: true,
        delegate: .cpu
      )
    )

    let smileImage = try XCTUnwrap(BundledFaceSample.smilingPortrait.loadImage())
    let smileOutput = try await helper.detect(image: smileImage)
    XCTAssertEqual(smileOutput.faces.count, 1)
    let smilingFace = try XCTUnwrap(smileOutput.faces.first)
    XCTAssertEqual(smilingFace.landmarks.count, 478)
    XCTAssertEqual(smilingFace.blendshapes.count, 52)
    let smileLeft = try XCTUnwrap(smilingFace.blendshapeScore(named: "mouthSmileLeft"))
    let smileRight = try XCTUnwrap(smilingFace.blendshapeScore(named: "mouthSmileRight"))
    XCTAssertGreaterThan(smileLeft, 0.35, "Expected strong mouthSmileLeft on smiling portrait")
    XCTAssertGreaterThan(smileRight, 0.35, "Expected strong mouthSmileRight on smiling portrait")

    let studioImage = try XCTUnwrap(BundledFaceSample.studioPortrait.loadImage())
    let studioOutput = try await helper.detect(image: studioImage)
    XCTAssertEqual(studioOutput.faces.count, 1)
    XCTAssertEqual(studioOutput.faces[0].landmarks.count, 478)
    XCTAssertEqual(studioOutput.faces[0].blendshapes.count, 52)

    // Two-faces photo: 1 face when numFaces == 1, 2 faces when numFaces == 2
    let duoImage = try XCTUnwrap(BundledFaceSample.twoFaces.loadImage())
    let duoSingle = try await helper.detect(image: duoImage)
    XCTAssertEqual(duoSingle.faces.count, 1)

    try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .image,
        numFaces: 2,
        outputFaceBlendshapes: true,
        outputFacialTransformationMatrixes: true,
        delegate: .cpu
      )
    )
    let duoBoth = try await helper.detect(image: duoImage)
    XCTAssertEqual(duoBoth.faces.count, 2, "Expected 2 faces on two_faces.jpg with numFaces=2")
    XCTAssertEqual(duoBoth.blendshapeCounts, [52, 52])
    XCTAssertEqual(duoBoth.matrixShapes, [[4, 4], [4, 4]])
    for face in duoBoth.faces {
      XCTAssertEqual(face.landmarks.count, 478)
    }
  }

  // MARK: - 5. Exhaustive User-Selectable Option Combinations

  func testAllUserSelectableOptionCombinationsSucceed() async throws {
    let image = try XCTUnwrap(BundledFaceSample.smilingPortrait.loadImage())
    let helper = FaceLandmarkerHelper()

    // Test numFaces across 1...5
    for numFaces in [1, 2, 5] {
      for blendshapes in [true, false] {
        for matrices in [true, false] {
          for threshold: Float in [0.1, 0.5, 0.8] {
            let config = FaceLandmarkerConfiguration(
              runningMode: .image,
              numFaces: numFaces,
              minFaceDetectionConfidence: threshold,
              minFacePresenceConfidence: threshold,
              minTrackingConfidence: threshold,
              outputFaceBlendshapes: blendshapes,
              outputFacialTransformationMatrixes: matrices,
              delegate: .cpu
            )
            try await helper.load(configuration: config)
            let output = try await helper.detect(image: image)
            XCTAssertEqual(output.faces.count, 1)
            let face = try XCTUnwrap(output.faces.first)
            XCTAssertEqual(face.landmarks.count, 478)
            XCTAssertEqual(face.blendshapes.count, blendshapes ? 52 : 0)
            if matrices {
              XCTAssertEqual(face.transformationMatrix?.shape, [4, 4])
            } else {
              XCTAssertNil(face.transformationMatrix)
            }
          }
        }
      }
    }
  }

  // MARK: - 6. Face Mesh Topology & Blendshape Formatting

  func testMeshTopologyIndicesWithin478Landmarks() {
    let topology = FaceMeshTopology.shared
    XCTAssertFalse(topology.tesselation.isEmpty)
    XCTAssertFalse(topology.faceOval.isEmpty)
    XCTAssertFalse(topology.leftEyebrow.isEmpty)
    XCTAssertFalse(topology.rightEyebrow.isEmpty)
    XCTAssertFalse(topology.leftEye.isEmpty)
    XCTAssertFalse(topology.rightEye.isEmpty)
    XCTAssertFalse(topology.leftIris.isEmpty)
    XCTAssertFalse(topology.rightIris.isEmpty)
    XCTAssertFalse(topology.lips.isEmpty)

    let allGroups = [
      topology.tesselation,
      topology.faceOval,
      topology.leftEyebrow,
      topology.rightEyebrow,
      topology.leftEye,
      topology.rightEye,
      topology.leftIris,
      topology.rightIris,
      topology.lips,
    ]
    for group in allGroups {
      for edge in group {
        XCTAssertLessThan(edge.start, 478)
        XCTAssertLessThan(edge.end, 478)
      }
    }
  }

  func testBlendshapeNameFormatting() {
    XCTAssertEqual(FaceBlendshapeCategory.formatBlendshapeName("_neutral"), "Neutral")
    XCTAssertEqual(FaceBlendshapeCategory.formatBlendshapeName("mouthSmileLeft"), "Mouth Smile (L)")
    XCTAssertEqual(FaceBlendshapeCategory.formatBlendshapeName("eyeBlinkRight"), "Eye Blink (R)")
    XCTAssertEqual(FaceBlendshapeCategory.formatBlendshapeName("jawOpen"), "Jaw Open")
    XCTAssertEqual(
      FaceBlendshapeCategory.formatBlendshapeName("browOuterUpLeft"),
      "Brow Outer Up (L)"
    )
  }

  // MARK: - 7. ViewModel Programmatic Contract & Simulator Camera Safety

  @MainActor
  func testViewModelManualInitAndProgrammaticConfigure() async throws {
    let viewModel = FaceLandmarkerViewModel()
    XCTAssertFalse(viewModel.isReady, "Default init must stay manual for tests/harnesses")
    XCTAssertNotNil(viewModel.currentImage)

    await viewModel.loadLandmarker(runningMode: .image)
    XCTAssertTrue(viewModel.isReady)
    XCTAssertNil(viewModel.errorMessage)

    let specImage = try loadSpecImage()
    let output = await viewModel.detect(image: specImage)
    let unwrapped = try XCTUnwrap(output)
    try assertSpecOutput(unwrapped)

    // Reconfigure programmatically for VIDEO mode with blendshapes off
    await viewModel.configure(
      numFaces: 2,
      minFaceDetectionConfidence: 0.4,
      outputFaceBlendshapes: false,
      outputFacialTransformationMatrixes: false,
      delegate: .cpu,
      runningMode: .video
    )
    XCTAssertTrue(viewModel.isReady)
    XCTAssertEqual(viewModel.activeRunningMode, .video)
    let videoOutput = await viewModel.detectVideoFrame(image: specImage, timestampMs: 100)
    XCTAssertEqual(videoOutput?.faces.count, 1)
    XCTAssertEqual(videoOutput?.faces.first?.blendshapes.count, 0)
    XCTAssertNil(videoOutput?.faces.first?.transformationMatrix)

    #if targetEnvironment(simulator)
    // Switching to Camera tab on Simulator must never crash and sets unavailableOnSimulator.
    viewModel.selectSource(.camera)
    try await Task.sleep(for: .milliseconds(150))
    XCTAssertEqual(viewModel.cameraStatus, .unavailableOnSimulator)
    viewModel.selectSource(.gallery)
    #endif
  }

  // MARK: - 8. GPU (Metal) Delegate Verification Across Modes & Options

  func testGpuDelegateSucceedsAcrossModesAndOptions() async throws {
    let specImage = try loadSpecImage()
    let duoImage = try XCTUnwrap(BundledFaceSample.twoFaces.loadImage())
    let helper = FaceLandmarkerHelper()

    // GPU IMAGE mode + spec validation
    try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .image,
        numFaces: 1,
        outputFaceBlendshapes: true,
        outputFacialTransformationMatrixes: true,
        delegate: .gpu
      )
    )
    let imageOutput = try await helper.detect(image: specImage)
    XCTAssertEqual(imageOutput.delegate, .gpu)
    XCTAssertEqual(imageOutput.runningMode, .image)
    try assertSpecOutput(imageOutput)

    // GPU multi-face + blendshapes/matrices disabled
    try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .image,
        numFaces: 2,
        outputFaceBlendshapes: false,
        outputFacialTransformationMatrixes: false,
        delegate: .gpu
      )
    )
    let duoOutput = try await helper.detect(image: duoImage)
    XCTAssertEqual(duoOutput.delegate, .gpu)
    XCTAssertEqual(duoOutput.faces.count, 2)
    XCTAssertTrue(duoOutput.faces.allSatisfy { $0.landmarks.count == 478 })
    XCTAssertTrue(duoOutput.faces.allSatisfy { $0.blendshapes.isEmpty })
    XCTAssertTrue(duoOutput.faces.allSatisfy { $0.transformationMatrix == nil })

    // GPU VIDEO mode
    try await helper.load(
      configuration: FaceLandmarkerConfiguration(
        runningMode: .video,
        numFaces: 1,
        outputFaceBlendshapes: true,
        outputFacialTransformationMatrixes: true,
        delegate: .gpu
      )
    )
    let videoOutput = try await helper.detectVideoFrame(image: specImage, timestampMs: 100)
    XCTAssertEqual(videoOutput.delegate, .gpu)
    XCTAssertEqual(videoOutput.runningMode, .video)
    try assertSpecOutput(videoOutput)

    // GPU LIVE_STREAM mode
    let stream = AsyncStream<Result<FaceLandmarkerOutput, Error>> { continuation in
      Task {
        do {
          try await helper.load(
            configuration: FaceLandmarkerConfiguration(
              runningMode: .liveStream,
              numFaces: 1,
              outputFaceBlendshapes: true,
              outputFacialTransformationMatrixes: true,
              delegate: .gpu
            ),
            liveStreamHandler: { outcome in
              continuation.yield(outcome)
              continuation.finish()
            }
          )
          try await helper.detectLiveStream(image: specImage, timestampMs: 2_000)
        } catch {
          continuation.yield(.failure(error))
          continuation.finish()
        }
      }
    }

    var receivedLive: FaceLandmarkerOutput?
    for await outcome in stream {
      switch outcome {
      case .success(let output):
        receivedLive = output
      case .failure(let error):
        XCTFail("GPU LIVE_STREAM detection failed: \(error)")
      }
    }
    let liveOutput = try XCTUnwrap(receivedLive)
    XCTAssertEqual(liveOutput.delegate, .gpu)
    XCTAssertEqual(liveOutput.runningMode, .liveStream)
    try assertSpecOutput(liveOutput)
    await helper.close()
  }

  // MARK: - 9. Running Mode Mismatch Guard

  func testRunningModeMismatchThrowsExplicitError() async throws {
    let image = try loadSpecImage()
    let helper = FaceLandmarkerHelper()
    try await helper.load(configuration: FaceLandmarkerConfiguration(runningMode: .video))

    do {
      _ = try await helper.detect(image: image)
      XCTFail("Expected runningModeMismatch when calling detect(image:) in VIDEO mode")
    } catch let error as FaceLandmarkerError {
      if case .runningModeMismatch(let expected, let actual) = error {
        XCTAssertEqual(expected, .image)
        XCTAssertEqual(actual, .video)
      } else {
        XCTFail("Unexpected FaceLandmarkerError: \(error)")
      }
    }
  }
}
