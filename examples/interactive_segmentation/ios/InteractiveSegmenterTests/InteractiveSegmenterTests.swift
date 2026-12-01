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
import UIKit
import XCTest
@testable import InteractiveSegmenter

final class InteractiveSegmenterTests: XCTestCase {
  // MARK: - Spec Reference Probes (cats_and_dogs.jpg)

  private enum PetsProbes {
    static let corgiChest = NormalizedPoint(x: 0.68, y: 0.68)
    static let corgiFace = NormalizedPoint(x: 0.65, y: 0.45)
    static let corgiEar = NormalizedPoint(x: 0.59, y: 0.33)
    static let poodleFace = NormalizedPoint(x: 0.42, y: 0.50)
    static let poodleChest = NormalizedPoint(x: 0.44, y: 0.75)
    static let leftCatFace = NormalizedPoint(x: 0.30, y: 0.80)
    static let rightCatFace = NormalizedPoint(x: 0.84, y: 0.80)
    static let wallUpperLeft = NormalizedPoint(x: 0.10, y: 0.20)
    static let wallUpperRight = NormalizedPoint(x: 0.90, y: 0.30)
  }

  private static func loadBundledImage(_ photo: BundledSamplePhoto) throws -> UIImage {
    let url = try XCTUnwrap(
      photo.url(in: .main),
      "Missing bundled sample image \(photo.resourceName).\(photo.fileExtension)"
    )
    let raw = try XCTUnwrap(UIImage(contentsOfFile: url.path), "Failed to decode \(url.lastPathComponent)")
    return try XCTUnwrap(InteractiveSegmenterViewModel.normalizeUIImage(raw))
  }

  private func assertSelection(
    _ result: InteractiveSegmentationResult,
    fractionRange: ClosedRange<Double>,
    centroidX: ClosedRange<Double>,
    centroidY: ClosedRange<Double>,
    boundsMinX: Double,
    boundsMaxX: Double,
    boundsMinY: Double,
    boundsMaxY: Double,
    selected: [(String, NormalizedPoint)],
    notSelected: [(String, NormalizedPoint)],
    context: String,
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws {
    XCTAssertGreaterThan(result.maskWidth, 0, "\(context): invalid mask width", file: file, line: line)
    XCTAssertGreaterThan(result.maskHeight, 0, "\(context): invalid mask height", file: file, line: line)
    XCTAssertTrue(
      fractionRange.contains(result.selectedFraction),
      "\(context): expected fraction in \(fractionRange), got \(result.selectedFraction)",
      file: file,
      line: line
    )

    let centroid = try XCTUnwrap(result.centroid, "\(context): missing centroid", file: file, line: line)
    XCTAssertTrue(
      centroidX.contains(centroid.x) && centroidY.contains(centroid.y),
      "\(context): centroid (\(centroid.x), \(centroid.y)) outside (\(centroidX), \(centroidY))",
      file: file,
      line: line
    )

    let bounds = try XCTUnwrap(result.boundingBox, "\(context): missing bounding box", file: file, line: line)
    XCTAssertGreaterThanOrEqual(bounds.minX, boundsMinX, "\(context): bounds.minX=\(bounds.minX)", file: file, line: line)
    XCTAssertLessThanOrEqual(bounds.maxX, boundsMaxX, "\(context): bounds.maxX=\(bounds.maxX)", file: file, line: line)
    XCTAssertGreaterThanOrEqual(bounds.minY, boundsMinY, "\(context): bounds.minY=\(bounds.minY)", file: file, line: line)
    XCTAssertLessThanOrEqual(bounds.maxY, boundsMaxY, "\(context): bounds.maxY=\(bounds.maxY)", file: file, line: line)

    for (name, probe) in selected {
      XCTAssertTrue(
        result.isSelected(at: probe),
        "\(context): expected probe '\(name)' at (\(probe.x), \(probe.y)) to be selected (conf=\(result.confidence(at: probe)))",
        file: file,
        line: line
      )
    }
    for (name, probe) in notSelected {
      XCTAssertFalse(
        result.isSelected(at: probe),
        "\(context): expected probe '\(name)' at (\(probe.x), \(probe.y)) NOT to be selected (conf=\(result.confidence(at: probe)))",
        file: file,
        line: line
      )
    }
  }

  // MARK: - Spec Validation Tests (CPU)

  func testSpecPointModeSelectsCorgiAndPoodleIndependently() async throws {
    let helper = InteractiveSegmenterHelper()
    let loadMs = try await helper.load(model: .magicTouch, delegate: .cpu)
    XCTAssertGreaterThan(loadMs, 0)

    let image = try Self.loadBundledImage(.catsAndDogs)
    let encodeMs = try await helper.setImage(image)
    XCTAssertGreaterThan(encodeMs, 0)

    // Step 1: Point on corgi chest
    let corgiResult = try await helper.segment(strokes: [.point(PetsProbes.corgiChest, brushMode: .positive)])
    XCTAssertGreaterThan(corgiResult.inferenceTimeMs, 0)
    try assertSelection(
      corgiResult,
      fractionRange: 0.07...0.20,
      centroidX: 0.57...0.70,
      centroidY: 0.50...0.80,
      boundsMinX: 0.46,
      boundsMaxX: 0.81,
      boundsMinY: 0.18,
      boundsMaxY: 1.00,
      selected: [
        ("corgi chest", PetsProbes.corgiChest),
        ("corgi face", PetsProbes.corgiFace),
        ("corgi ear", PetsProbes.corgiEar),
      ],
      notSelected: [
        ("poodle face", PetsProbes.poodleFace),
        ("poodle chest", PetsProbes.poodleChest),
        ("left cat face", PetsProbes.leftCatFace),
        ("right cat face", PetsProbes.rightCatFace),
        ("wall, upper left", PetsProbes.wallUpperLeft),
        ("wall, upper right", PetsProbes.wallUpperRight),
      ],
      context: "CPU Point Corgi"
    )

    // Step 2: Point on poodle chest (reusing cached image embeddings without re-encoding!)
    let poodleResult = try await helper.segment(strokes: [.point(PetsProbes.poodleChest, brushMode: .positive)])
    try assertSelection(
      poodleResult,
      fractionRange: 0.04...0.16,
      centroidX: 0.36...0.50,
      centroidY: 0.50...0.85,
      boundsMinX: 0.28,
      boundsMaxX: 0.58,
      boundsMinY: 0.30,
      boundsMaxY: 1.00,
      selected: [
        ("poodle chest", PetsProbes.poodleChest),
        ("poodle face", PetsProbes.poodleFace),
      ],
      notSelected: [
        ("corgi chest", PetsProbes.corgiChest),
        ("corgi face", PetsProbes.corgiFace),
        ("corgi ear", PetsProbes.corgiEar),
        ("left cat face", PetsProbes.leftCatFace),
        ("right cat face", PetsProbes.rightCatFace),
        ("wall, upper left", PetsProbes.wallUpperLeft),
        ("wall, upper right", PetsProbes.wallUpperRight),
      ],
      context: "CPU Point Poodle"
    )

    await helper.close()
  }

  func testSpecLassoModeSelectsCorgiAndPoodleIndependently() async throws {
    let helper = InteractiveSegmenterHelper()
    _ = try await helper.load(model: .magicTouch, delegate: .cpu)

    let image = try Self.loadBundledImage(.catsAndDogs)
    _ = try await helper.setImage(image)

    // Step 1: Lasso around corgi [0.5, 0.24, 0.77, 0.98]
    let corgiLasso = InteractiveStroke.lassoBox(minX: 0.50, minY: 0.24, maxX: 0.77, maxY: 0.98)
    let corgiResult = try await helper.segment(strokes: [corgiLasso])
    try assertSelection(
      corgiResult,
      fractionRange: 0.07...0.20,
      centroidX: 0.57...0.70,
      centroidY: 0.50...0.80,
      boundsMinX: 0.46,
      boundsMaxX: 0.81,
      boundsMinY: 0.18,
      boundsMaxY: 1.00,
      selected: [
        ("corgi chest", PetsProbes.corgiChest),
        ("corgi face", PetsProbes.corgiFace),
        ("corgi ear", PetsProbes.corgiEar),
      ],
      notSelected: [
        ("poodle face", PetsProbes.poodleFace),
        ("poodle chest", PetsProbes.poodleChest),
        ("left cat face", PetsProbes.leftCatFace),
        ("right cat face", PetsProbes.rightCatFace),
        ("wall, upper left", PetsProbes.wallUpperLeft),
        ("wall, upper right", PetsProbes.wallUpperRight),
      ],
      context: "CPU Lasso Corgi"
    )

    // Step 2: Lasso around poodle [0.32, 0.33, 0.54, 0.98]
    let poodleLasso = InteractiveStroke.lassoBox(minX: 0.32, minY: 0.33, maxX: 0.54, maxY: 0.98)
    let poodleResult = try await helper.segment(strokes: [poodleLasso])
    try assertSelection(
      poodleResult,
      fractionRange: 0.04...0.16,
      centroidX: 0.36...0.50,
      centroidY: 0.50...0.85,
      boundsMinX: 0.28,
      boundsMaxX: 0.58,
      boundsMinY: 0.30,
      boundsMaxY: 1.00,
      selected: [
        ("poodle chest", PetsProbes.poodleChest),
        ("poodle face", PetsProbes.poodleFace),
      ],
      notSelected: [
        ("corgi chest", PetsProbes.corgiChest),
        ("corgi face", PetsProbes.corgiFace),
        ("corgi ear", PetsProbes.corgiEar),
        ("left cat face", PetsProbes.leftCatFace),
        ("right cat face", PetsProbes.rightCatFace),
        ("wall, upper left", PetsProbes.wallUpperLeft),
        ("wall, upper right", PetsProbes.wallUpperRight),
      ],
      context: "CPU Lasso Poodle"
    )

    await helper.close()
  }

  func testSpecNegativeStrokeExcludesCorgiHeadWhileKeepingBody() async throws {
    let helper = InteractiveSegmenterHelper()
    _ = try await helper.load(model: .magicTouch, delegate: .cpu)

    let image = try Self.loadBundledImage(.catsAndDogs)
    _ = try await helper.setImage(image)

    let positiveChest = InteractiveStroke.point(PetsProbes.corgiChest, brushMode: .positive)
    let negativeHead = InteractiveStroke.line(
      from: NormalizedPoint(x: 0.57, y: 0.30),
      to: NormalizedPoint(x: 0.68, y: 0.50),
      steps: 25,
      brushMode: .negative
    )

    let result = try await helper.segment(strokes: [positiveChest, negativeHead])
    XCTAssertEqual(result.strokeCount, 2)
    try assertSelection(
      result,
      fractionRange: 0.04...0.11,
      centroidX: 0.55...0.70,
      centroidY: 0.60...0.90,
      boundsMinX: 0.46,
      boundsMaxX: 0.81,
      boundsMinY: 0.30,
      boundsMaxY: 1.00,
      selected: [
        ("corgi chest", PetsProbes.corgiChest),
      ],
      notSelected: [
        ("corgi face", PetsProbes.corgiFace),
        ("corgi ear", PetsProbes.corgiEar),
        ("poodle face", PetsProbes.poodleFace),
        ("poodle chest", PetsProbes.poodleChest),
        ("left cat face", PetsProbes.leftCatFace),
        ("right cat face", PetsProbes.rightCatFace),
        ("wall, upper left", PetsProbes.wallUpperLeft),
        ("wall, upper right", PetsProbes.wallUpperRight),
      ],
      context: "CPU Negative Refinement"
    )

    await helper.close()
  }

  func testPositiveScribbleStrokeAndMaskRenderersProduceValidImages() async throws {
    let helper = InteractiveSegmenterHelper()
    _ = try await helper.load(model: .magicTouch, delegate: .cpu)

    let image = try Self.loadBundledImage(.catsAndDogs)
    _ = try await helper.setImage(image)

    let scribble = InteractiveStroke.line(
      from: NormalizedPoint(x: 0.62, y: 0.48),
      to: NormalizedPoint(x: 0.68, y: 0.72),
      steps: 15,
      brushMode: .positive
    )
    let result = try await helper.segment(strokes: [scribble])
    XCTAssertTrue(result.isSelected(at: PetsProbes.corgiChest))
    XCTAssertFalse(result.isSelected(at: PetsProbes.wallUpperLeft))

    // Verify Overlay renderer (both with and without contour)
    let overlayWithContour = try XCTUnwrap(
      InteractiveMaskRenderer.renderOverlayImage(from: result, showContour: true)
    )
    let overlayNoContour = try XCTUnwrap(
      InteractiveMaskRenderer.renderOverlayImage(from: result, showContour: false)
    )
    XCTAssertEqual(overlayWithContour.cgImage?.width, result.maskWidth)
    XCTAssertEqual(overlayWithContour.cgImage?.height, result.maskHeight)
    XCTAssertEqual(overlayNoContour.cgImage?.width, result.maskWidth)

    // Verify Cutout renderer keeps foreground opaque and background transparent
    let cutout = try XCTUnwrap(
      InteractiveMaskRenderer.renderCutoutImage(sourceImage: image, result: result)
    )
    let cutoutCG = try XCTUnwrap(cutout.cgImage)
    XCTAssertEqual(cutoutCG.width, image.cgImage?.width)
    XCTAssertEqual(cutoutCG.height, image.cgImage?.height)

    let fgAlpha = try alphaValue(of: cutoutCG, at: PetsProbes.corgiChest)
    let bgAlpha = try alphaValue(of: cutoutCG, at: PetsProbes.wallUpperLeft)
    XCTAssertGreaterThan(fgAlpha, 200, "Expected cutout foreground pixel to be opaque, got alpha=\(fgAlpha)")
    XCTAssertEqual(bgAlpha, 0, "Expected cutout background pixel to be transparent, got alpha=\(bgAlpha)")

    await helper.close()
  }

  // MARK: - Programmatic GPU Delegate Verification

  func testProgrammaticGpuDelegateAndRecoveryToCpu() async throws {
    let helper = InteractiveSegmenterHelper()
    let image = try Self.loadBundledImage(.catsAndDogs)

    // Verify programmatic GPU delegate executes without crashing or aborting.
    let gpuLoadMs = try await helper.load(model: .magicTouch, delegate: .gpu)
    XCTAssertGreaterThan(gpuLoadMs, 0)
    let gpuEncodeMs = try await helper.setImage(image)
    XCTAssertGreaterThan(gpuEncodeMs, 0)

    let gpuResult = try await helper.segment(strokes: [.point(PetsProbes.corgiChest, brushMode: .positive)])
    XCTAssertEqual(gpuResult.maskWidth, 1200)
    XCTAssertEqual(gpuResult.maskHeight, 600)
    XCTAssertEqual(gpuResult.confidenceMask.count, 1200 * 600)
    XCTAssertGreaterThan(gpuResult.inferenceTimeMs, 0)

    #if !targetEnvironment(simulator)
    // On physical iOS devices with hardware Metal/OpenGL ES, verify GPU mask accuracy too.
    XCTAssertTrue(gpuResult.isSelected(at: PetsProbes.corgiChest))
    XCTAssertFalse(gpuResult.isSelected(at: PetsProbes.wallUpperLeft))
    #endif

    // Verify switching back to CPU cleanly restores full segmentation accuracy.
    let cpuLoadMs = try await helper.load(model: .magicTouch, delegate: .cpu)
    XCTAssertGreaterThan(cpuLoadMs, 0)
    _ = try await helper.setImage(image)
    let cpuResult = try await helper.segment(strokes: [.point(PetsProbes.corgiChest, brushMode: .positive)])
    XCTAssertTrue(cpuResult.isSelected(at: PetsProbes.corgiChest))
    XCTAssertFalse(cpuResult.isSelected(at: PetsProbes.wallUpperLeft))
    XCTAssertTrue((0.07...0.20).contains(cpuResult.selectedFraction))

    await helper.close()
  }

  // MARK: - ViewModel & Exhaustive UI Option Matrix

  @MainActor
  func testEveryUserSelectableOptionAndBundledSampleSucceedsWithoutError() async throws {
    let viewModel = InteractiveSegmenterViewModel(autoLoad: false)
    XCTAssertEqual(BundledSamplePhoto.all.count, 4)

    for photo in BundledSamplePhoto.all {
      XCTAssertNotNil(photo.url(in: .main), "Missing bundled sample \(photo.id)")
      XCTAssertNotNil(viewModel.thumbnail(for: photo), "Failed thumbnail for \(photo.id)")
    }

    let delegatesToTest: [InteractiveSegmenterDelegateOption] =
      InteractiveSegmenterViewModel.supportsGpuInUI
      ? InteractiveSegmenterDelegateOption.allCases
      : [.cpu]

    for delegate in delegatesToTest {
      let loaded = await viewModel.configure(model: .magicTouch, delegate: delegate)
      XCTAssertTrue(
        loaded,
        "Failed to load delegate=\(delegate.rawValue): \(viewModel.errorMessage ?? "")"
      )
      XCTAssertTrue(viewModel.isReady)
      XCTAssertNil(viewModel.errorMessage)

      for photo in BundledSamplePhoto.all {
        let autoResult = await viewModel.loadSamplePhoto(photo, autoSegment: true)
        let unwrapped = try XCTUnwrap(
          autoResult,
          "Auto-segment failed for delegate=\(delegate.rawValue) sample=\(photo.id): \(viewModel.errorMessage ?? "")"
        )
        XCTAssertGreaterThan(unwrapped.selectedFraction, 0.02, "Expected non-trivial mask on \(photo.id)")
        XCTAssertLessThan(unwrapped.selectedFraction, 0.85, "Expected foreground-only mask on \(photo.id)")
        XCTAssertTrue(unwrapped.isSelected(at: photo.defaultPoint), "Expected default point selected on \(photo.id)")
        XCTAssertNotNil(viewModel.overlayMaskImage)
        XCTAssertNotNil(viewModel.cutoutImage)
        XCTAssertNil(viewModel.errorMessage)
      }

      // Exercise all display styles, toggles, and brush modes on the reference photo
      _ = await viewModel.loadSamplePhoto(.catsAndDogs, autoSegment: false)
      for style in InteractiveMaskDisplayStyle.allCases {
        viewModel.setMaskDisplayStyle(style)
        XCTAssertEqual(viewModel.maskDisplayStyle, style)
      }
      for contour in [false, true] {
        viewModel.setShowContour(contour)
        XCTAssertEqual(viewModel.showContour, contour)
      }
      for markers in [false, true] {
        viewModel.setShowStrokeMarkers(markers)
        XCTAssertEqual(viewModel.showStrokeMarkers, markers)
      }
      for mode in InteractiveBrushMode.allCases {
        viewModel.selectBrushMode(mode)
        XCTAssertEqual(viewModel.selectedBrushMode, mode)
      }

      // Positive + Negative + Undo + Reset flow
      let pos = InteractiveStroke.point(PetsProbes.corgiChest, brushMode: .positive)
      let neg = InteractiveStroke.line(
        from: NormalizedPoint(x: 0.57, y: 0.30),
        to: NormalizedPoint(x: 0.68, y: 0.50),
        brushMode: .negative
      )
      let rawRefined = await viewModel.segment(strokes: [pos, neg])
      let refined = try XCTUnwrap(rawRefined)
      XCTAssertEqual(viewModel.strokes.count, 2)
      XCTAssertTrue(refined.isSelected(at: PetsProbes.corgiChest))
      XCTAssertFalse(refined.isSelected(at: PetsProbes.corgiFace))

      viewModel.resetSelection()
      XCTAssertTrue(viewModel.strokes.isEmpty)
      XCTAssertNil(viewModel.result)
      XCTAssertNil(viewModel.overlayMaskImage)
      XCTAssertNil(viewModel.cutoutImage)
    }
  }

  @MainActor
  func testCustomPhotoNormalizationAndSegmentation() async throws {
    let viewModel = InteractiveSegmenterViewModel(autoLoad: false)
    let loaded = await viewModel.loadSegmenter()
    XCTAssertTrue(loaded)

    let mugURL = try XCTUnwrap(BundledSamplePhoto.coffeeMug.url(in: .main))
    let rawBytes = try Data(contentsOf: mugURL)
    let decoded = try XCTUnwrap(InteractiveSegmenterViewModel.decodeNormalizedImage(from: rawBytes))
    XCTAssertEqual(decoded.imageOrientation, .up)
    XCTAssertEqual(decoded.scale, 1.0)

    let encoded = await viewModel.setImage(decoded, label: "My Mug")
    XCTAssertTrue(encoded)
    XCTAssertEqual(viewModel.activeImageLabel, "My Mug")

    let rawSegResult = await viewModel.segmentPoint(BundledSamplePhoto.coffeeMug.defaultPoint)
    let segResult = try XCTUnwrap(rawSegResult)
    XCTAssertTrue(segResult.isSelected(at: BundledSamplePhoto.coffeeMug.defaultPoint))
    XCTAssertGreaterThan(segResult.selectedFraction, 0.05)
    XCTAssertNil(viewModel.errorMessage)
  }

  // MARK: - Pixel Inspection Helper

  private func alphaValue(of cgImage: CGImage, at point: NormalizedPoint) throws -> UInt8 {
    let width = cgImage.width
    let height = cgImage.height
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let drawn = rgba.withUnsafeMutableBytes { buf -> Bool in
      guard let base = buf.baseAddress,
        let ctx = CGContext(
          data: base,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: width * 4,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
      else {
        return false
      }
      ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    XCTAssertTrue(drawn)
    let px = min(max(Int(floor(point.x * Double(width))), 0), width - 1)
    let py = min(max(Int(floor(point.y * Double(height))), 0), height - 1)
    return rgba[(py * width + px) * 4 + 3]
  }
}
