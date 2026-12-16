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
import CoreVideo
import ImageIO
import MediaPipeSampleTesting
import MediaPipeSampleUI
import UniformTypeIdentifiers
import XCTest
import os
@testable import FaceDetector

final class FaceDetectorTests: XCTestCase {

  // MARK: - Helpers

  private func loadSampleImage(_ photo: FaceDetectorSamplePhoto) throws -> CGImage {
    let url = try XCTUnwrap(
      photo.url(in: .main),
      "Missing bundled sample image \(photo.resourceName).\(photo.fileExtension)"
    )
    return try XCTUnwrap(
      SampleImageIO.decodeUprightCGImage(at: url),
      "Could not decode sample image at \(url.path)"
    )
  }

  /// Verifies the `.github/scripts/release_validate/spec/vision/face_detector.json` contract
  /// against MediaPipe's `portrait.jpg` (820x1024).
  private func assertPortraitSpec(
    _ result: FaceDetectionResult,
    context: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws {
    XCTAssertEqual(result.faceCount, 1, "\(context): expected exactly 1 face", file: file, line: line)
    let face = try XCTUnwrap(result.faces.first, "\(context): missing face", file: file, line: line)
    XCTAssertGreaterThanOrEqual(
      face.score,
      0.5,
      "\(context): score below 0.5",
      file: file,
      line: line
    )

    // Spec boxWidth: [0.18, 0.4]
    let normalizedWidth = Double(face.normalizedBoundingBox.width)
    XCTAssertGreaterThanOrEqual(
      normalizedWidth,
      0.18,
      "\(context): boxWidth \(normalizedWidth) < 0.18",
      file: file,
      line: line
    )
    XCTAssertLessThanOrEqual(
      normalizedWidth,
      0.40,
      "\(context): boxWidth \(normalizedWidth) > 0.40",
      file: file,
      line: line
    )

    // Spec boxContains: {x: 0.513, y: 0.232}
    let nosePoint = CGPoint(x: 0.513, y: 0.232)
    XCTAssertTrue(
      face.normalizedBoundingBox.contains(nosePoint),
      "\(context): normalized box \(face.normalizedBoundingBox) does not contain nose \(nosePoint)",
      file: file,
      line: line
    )

    // Spec BlazeFace 6 keypoints: 0 right eye, 1 left eye, 2 nose tip (tolerance 0.05)
    XCTAssertEqual(face.keypoints.count, 6, "\(context): expected 6 BlazeFace keypoints", file: file, line: line)
    let expectedKeypoints: [(index: Int, name: String, x: Double, y: Double)] = [
      (0, "right eye", 0.452, 0.170),
      (1, "left eye", 0.548, 0.170),
      (2, "nose tip", 0.513, 0.232),
    ]
    for expected in expectedKeypoints {
      let actual = face.keypoints[expected.index]
      XCTAssertEqual(
        actual.x,
        expected.x,
        accuracy: 0.05,
        "\(context): \(expected.name) x mismatch",
        file: file,
        line: line
      )
      XCTAssertEqual(
        actual.y,
        expected.y,
        accuracy: 0.05,
        "\(context): \(expected.name) y mismatch",
        file: file,
        line: line
      )
    }
  }

  /// Synthesizes a short H.264 `.mp4` clip containing `image` frames for end-to-end VIDEO tests.
  private static func writeSyntheticVideo(from cgImage: CGImage, frameCount: Int = 6, fps: Int32 = 10)
    async throws -> URL
  {
    let width = cgImage.width & ~1
    let height = cgImage.height & ~1

    let outputURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("face_detector_test_\(UUID().uuidString).mp4")
    try? FileManager.default.removeItem(at: outputURL)

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false

    let bufferAttributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: bufferAttributes
    )
    XCTAssertTrue(writer.canAdd(input))
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    let pool = try XCTUnwrap(adaptor.pixelBufferPool)
    for frameIndex in 0..<frameCount {
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }
      var pixelBufferOut: CVPixelBuffer?
      let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
      XCTAssertEqual(status, kCVReturnSuccess)
      let pixelBuffer = try XCTUnwrap(pixelBufferOut)

      CVPixelBufferLockBaseAddress(pixelBuffer, [])
      if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
        let context = CGContext(
          data: baseAddress,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        )
      {
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      }
      CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

      let presentationTime = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
      XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: presentationTime))
    }

    input.markAsFinished()
    await writer.finishWriting()
    XCTAssertEqual(writer.status, .completed, "AVAssetWriter failed: \(String(describing: writer.error))")
    return outputURL
  }

  // MARK: - Spec Tests (IMAGE / VIDEO / LIVE_STREAM)

  func testSpecPortraitImageModeBothModelsCPU() async throws {
    let portrait = try loadSampleImage(.portrait)
    let helper = FaceDetectorHelper()

    for model in FaceDetectorModelOption.allCases {
      let loadMs = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .image
      )
      XCTAssertGreaterThanOrEqual(loadMs, 0)

      let result = try await helper.detect(image: portrait)
      XCTAssertEqual(result.imageSize, CGSize(width: 820, height: 1024))
      try assertPortraitSpec(result, context: "\(model.rawValue) IMAGE CPU")
    }
  }

  func testSpecPortraitVideoModeBothModelsCPU() async throws {
    let portrait = try loadSampleImage(.portrait)
    let helper = FaceDetectorHelper()

    for model in FaceDetectorModelOption.allCases {
      _ = try await helper.load(
        model: model,
        delegate: .cpu,
        runningMode: .video
      )

      for timestampMs in [0, 33, 66] {
        let result = try await helper.detect(videoFrame: portrait, timestampMs: timestampMs)
        XCTAssertEqual(result.timestampMs, timestampMs)
        try assertPortraitSpec(result, context: "\(model.rawValue) VIDEO ts=\(timestampMs)")
      }
    }
  }

  func testLiveStreamModeBothModelsCPU() async throws {
    let portrait = try loadSampleImage(.portrait)
    let helper = FaceDetectorHelper()

    for model in FaceDetectorModelOption.allCases {
      let state = OSAllocatedUnfairLock<CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>?>(
        initialState: nil
      )

      let outcome: Result<FaceDetectionResult, FaceDetectorError> = await withCheckedContinuation {
        continuation in
        state.withLock { $0 = continuation }
        Task {
          do {
            _ = try await helper.load(
              model: model,
              delegate: .cpu,
              runningMode: .liveStream,
              onLiveStreamResult: { result in
                let pending = state.withLock { slot -> CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>? in
                  let existing = slot
                  slot = nil
                  return existing
                }
                pending?.resume(returning: result)
              }
            )
            try await helper.detectLiveStream(image: portrait, timestampMs: 100)
          } catch let error as FaceDetectorError {
            let pending = state.withLock { slot -> CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>? in
              let existing = slot
              slot = nil
              return existing
            }
            pending?.resume(returning: .failure(error))
          } catch {
            let pending = state.withLock { slot -> CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>? in
              let existing = slot
              slot = nil
              return existing
            }
            pending?.resume(returning: .failure(.inferenceFailed(error.localizedDescription)))
          }
        }
      }

      switch outcome {
      case .success(let detection):
        XCTAssertEqual(detection.timestampMs, 100)
        try assertPortraitSpec(detection, context: "\(model.rawValue) LIVE_STREAM CPU")
      case .failure(let error):
        XCTFail("LIVE_STREAM failed for \(model.rawValue): \(error.localizedDescription)")
      }
    }
  }

  @MainActor
  func testEndToEndVideoFileDetection() async throws {
    let portrait = try loadSampleImage(.portrait)
    let videoURL = try await Self.writeSyntheticVideo(from: portrait, frameCount: 6, fps: 10)
    defer { try? FileManager.default.removeItem(at: videoURL) }

    let viewModel = FaceDetectorViewModel(autoLoad: false)
    let videoResult = await viewModel.detectVideo(at: videoURL, frameIntervalMs: 250)
    let unwrapped = try XCTUnwrap(videoResult, "Video detection returned nil: \(String(describing: viewModel.errorMessage))")

    XCTAssertNil(viewModel.errorMessage)
    XCTAssertGreaterThanOrEqual(unwrapped.frames.count, 2)
    for (idx, frame) in unwrapped.frames.enumerated() {
      try assertPortraitSpec(frame, context: "Video file frame \(idx)")
    }
    XCTAssertEqual(unwrapped.frame(atTimeMs: 0), unwrapped.frames.first)
  }

  // MARK: - Bundled Sample Photos

  func testAllBundledSamplePhotosDetectExpectedFaces() async throws {
    let expectedMinFaces: [FaceDetectorSamplePhoto: Int] = [
      .duoFaces: 2,
      .portrait: 1,
      .businessPortrait: 1,
      .framedFace: 1,
    ]

    let helper = FaceDetectorHelper()
    for model in FaceDetectorModelOption.allCases {
      _ = try await helper.load(model: model, delegate: .cpu, runningMode: .image)

      for photo in FaceDetectorSamplePhoto.all {
        let image = try loadSampleImage(photo)
        let result = try await helper.detect(image: image)
        let expected = try XCTUnwrap(expectedMinFaces[photo])
        XCTAssertEqual(
          result.faceCount,
          expected,
          "Model \(model.rawValue) detected \(result.faceCount) faces on \(photo.id), expected \(expected)"
        )
        for face in result.faces {
          XCTAssertGreaterThanOrEqual(face.score, 0.5)
          XCTAssertEqual(face.keypoints.count, 6)
        }
      }
    }
  }

  // MARK: - GPU Delegate Verification (IMAGE / VIDEO / LIVE_STREAM)

  func testGpuDelegateBehaviorForBothModelsAcrossAllModes() async throws {
    let portrait = try loadSampleImage(.portrait)
    let helper = FaceDetectorHelper()

    for model in FaceDetectorModelOption.allCases {
      // IMAGE mode on GPU
      let loadImageMs = try await helper.load(
        model: model,
        delegate: .gpu,
        runningMode: .image
      )
      let imageResult = try await helper.detect(image: portrait)
      print(
        "[GPU_PROBE] \(model.rawValue) IMAGE: GPU SUCCEEDED (load=\(String(format: "%.1f", loadImageMs))ms, infer=\(String(format: "%.1f", imageResult.inferenceTimeMs))ms, faces=\(imageResult.faceCount))"
      )
      try assertPortraitSpec(imageResult, context: "\(model.rawValue) IMAGE GPU")

      // VIDEO mode on GPU
      _ = try await helper.load(
        model: model,
        delegate: .gpu,
        runningMode: .video
      )
      for ts in [0, 33, 66] {
        let videoResult = try await helper.detect(videoFrame: portrait, timestampMs: ts)
        try assertPortraitSpec(videoResult, context: "\(model.rawValue) VIDEO GPU ts=\(ts)")
      }
      print("[GPU_PROBE] \(model.rawValue) VIDEO: GPU SUCCEEDED")

      // LIVE_STREAM mode on GPU
      let state = OSAllocatedUnfairLock<
        CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>?
      >(initialState: nil)
      let outcome: Result<FaceDetectionResult, FaceDetectorError> = await withCheckedContinuation {
        continuation in
        state.withLock { $0 = continuation }
        Task {
          do {
            _ = try await helper.load(
              model: model,
              delegate: .gpu,
              runningMode: .liveStream,
              onLiveStreamResult: { result in
                let pending = state.withLock {
                  slot -> CheckedContinuation<
                    Result<FaceDetectionResult, FaceDetectorError>, Never
                  >? in
                  let existing = slot
                  slot = nil
                  return existing
                }
                pending?.resume(returning: result)
              }
            )
            try await helper.detectLiveStream(image: portrait, timestampMs: 200)
          } catch let error as FaceDetectorError {
            let pending = state.withLock {
              slot -> CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>? in
              let existing = slot
              slot = nil
              return existing
            }
            pending?.resume(returning: .failure(error))
          } catch {
            let pending = state.withLock {
              slot -> CheckedContinuation<Result<FaceDetectionResult, FaceDetectorError>, Never>? in
              let existing = slot
              slot = nil
              return existing
            }
            pending?.resume(returning: .failure(.inferenceFailed(error.localizedDescription)))
          }
        }
      }
      switch outcome {
      case .success(let liveResult):
        try assertPortraitSpec(liveResult, context: "\(model.rawValue) LIVE_STREAM GPU")
        print("[GPU_PROBE] \(model.rawValue) LIVE_STREAM: GPU SUCCEEDED")
      case .failure(let error):
        XCTFail("LIVE_STREAM GPU failed for \(model.rawValue): \(error.localizedDescription)")
      }
    }
  }

  // MARK: - Exhaustive UI Option Matrix

  @MainActor
  func testExhaustiveUIOptionCombinationsSucceedWithoutError() async throws {
    let portrait = try loadSampleImage(.portrait)
    let viewModel = FaceDetectorViewModel(autoLoad: false)

    let confidences: [Float] = [0.3, 0.5, 0.7]
    let suppressions: [Float] = [0.2, 0.3, 0.6]

    for model in FaceDetectorModelOption.allCases {
      XCTAssertFalse(model.supportedUIDelegates.isEmpty)
      for delegate in model.supportedUIDelegates {
        for confidence in confidences {
          for suppression in suppressions {
            let loaded = await viewModel.configure(
              model: model,
              delegate: delegate,
              runningMode: .image,
              minDetectionConfidence: confidence,
              minSuppressionThreshold: suppression
            )
            XCTAssertTrue(
              loaded,
              "Failed to load \(model.rawValue)/\(delegate.rawValue)/conf=\(confidence)/supp=\(suppression): \(String(describing: viewModel.errorMessage))"
            )
            XCTAssertNil(viewModel.errorMessage)

            let result = await viewModel.detect(image: portrait)
            let unwrapped = try XCTUnwrap(
              result,
              "Nil result for \(model.rawValue)/\(delegate.rawValue)/conf=\(confidence)/supp=\(suppression)"
            )
            XCTAssertNil(viewModel.errorMessage)
            XCTAssertEqual(unwrapped.faceCount, 1)
          }
        }
      }
    }
  }

  // MARK: - ViewModel & Edge Cases

  @MainActor
  func testViewModelConfigurationAndRotatedImageNormalization() async throws {
    let portrait = try loadSampleImage(.portrait)
    let viewModel = FaceDetectorViewModel(autoLoad: false)

    // Verify threshold filtering works
    let loadedStrict = await viewModel.configure(
      model: .shortRange,
      delegate: .cpu,
      runningMode: .image,
      minDetectionConfidence: 0.999,
      minSuppressionThreshold: 0.3
    )
    XCTAssertTrue(loadedStrict)
    let strictOptional = await viewModel.detect(image: portrait)
    let strictResult = try XCTUnwrap(strictOptional)
    XCTAssertEqual(strictResult.faceCount, 0)

    // Verify reset defaults restores detection
    viewModel.resetThresholds()
    XCTAssertEqual(
      viewModel.minDetectionConfidence,
      FaceDetectorHelper.defaultMinDetectionConfidence,
      accuracy: 0.001
    )
    XCTAssertEqual(
      viewModel.minSuppressionThreshold,
      FaceDetectorHelper.defaultMinSuppressionThreshold,
      accuracy: 0.001
    )
    let reloaded = await viewModel.loadDetector(runningMode: .image)
    XCTAssertTrue(reloaded)

    // Verify custom image JPEG roundtrip
    let jpegData = try XCTUnwrap(SampleImageIO.encodeJPEG(portrait, quality: 0.9))
    XCTAssertTrue(viewModel.setCustomImageData(jpegData, label: "Test Pick"))
    XCTAssertEqual(viewModel.gallerySource, .customImage(label: "Test Pick"))
    let customOptional = await viewModel.detectCurrentMedia()
    let customResult = try XCTUnwrap(customOptional)
    try assertPortraitSpec(customResult, context: "Custom JPEG roundtrip")

    // Verify EXIF-rotated JPEG normalization to upright CGImage
    let rotatedData = CFDataCreateMutable(kCFAllocatorDefault, 0)!
    let destination = try XCTUnwrap(
      CGImageDestinationCreateWithData(
        rotatedData,
        UTType.jpeg.identifier as CFString,
        1,
        nil
      )
    )
    let props: [CFString: Any] = [
      kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
      kCGImageDestinationLossyCompressionQuality: 0.9,
    ]
    CGImageDestinationAddImage(destination, portrait, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    let normalized = try XCTUnwrap(
      FaceDetectorViewModel.decodeNormalizedCGImage(from: rotatedData as Data)
    )
    XCTAssertEqual(normalized.width, portrait.height)
    XCTAssertEqual(normalized.height, portrait.width)

    // Invalid image data surfaces clean error
    XCTAssertFalse(viewModel.setCustomImageData(Data([0x00, 0x01, 0x02])))
    XCTAssertNotNil(viewModel.errorMessage)
  }

  func testWrongRunningModeErrorIsSurfaced() async throws {
    let portrait = try loadSampleImage(.portrait)
    let helper = FaceDetectorHelper()
    _ = try await helper.load(model: .shortRange, delegate: .cpu, runningMode: .video)

    do {
      _ = try await helper.detect(image: portrait)
      XCTFail("Expected wrongRunningMode error when calling detect(image:) in VIDEO mode")
    } catch let error as FaceDetectorError {
      XCTAssertEqual(error, .wrongRunningMode(expected: .image, actual: .video))
    }
  }
}
