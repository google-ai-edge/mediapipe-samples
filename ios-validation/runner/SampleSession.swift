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
import CoreMedia
import CoreVideo
import CryptoKit
import Foundation
import MediaPipeSampleUI
import SwiftUI
import UIKit

/// The running sample of a case: its real SwiftUI View mounted in the validation app window and
/// driven through its ViewModel, as a user of the sample drives it.
@MainActor
public final class SampleSession {
  public static let delegateSwitchMarker = "=== VALIDATION_DELEGATE_SWITCH ==="

  public let validationCase: ValidationCase
  public let modelLocator: SampleModelLocator
  public let validationRootURL: URL
  public let modelsDirectoryURL: URL
  public let inputsDirectoryURL: URL

  private let assetsManifest: [String: [String: Any]]
  private let host: ValidationHostController

  /// The model the sample loads for the case, once the adapter has named it: asset and SHA-256.
  public private(set) var verifiedModel: (asset: String, sha256: String)?

  public init(
    validationCase: ValidationCase,
    assetsManifest: [String: [String: Any]],
    bundle: Bundle = .main,
    host: ValidationHostController = .shared
  ) {
    self.validationCase = validationCase
    self.assetsManifest = assetsManifest
    self.host = host
    self.validationRootURL = bundle.bundleURL.appendingPathComponent("validation", isDirectory: true)
    self.modelsDirectoryURL = validationRootURL.appendingPathComponent("models", isDirectory: true)
    self.inputsDirectoryURL = validationRootURL.appendingPathComponent("inputs", isDirectory: true)
    self.modelLocator = SampleModelLocator(
      bundle: bundle,
      overrideDirectories: [modelsDirectoryURL]
    )
  }

  /// Mounts the sample's real SwiftUI view into the validation window so the screenshot captures
  /// what a user of the sample sees.
  public func present<V: View>(_ view: V) async {
    await host.present(view)
  }

  /// Marks in stderr/device log that the sample is switching its delegate now, so a model loaded
  /// earlier on another delegate is not mistaken for the delegate of the case.
  public func beforeDelegateSwitch() {
    LogCapture.shared.writeLine(Self.delegateSwitchMarker)
  }

  /// Every adapter states which bundled model file the sample loads as the model of the case.
  /// The case runs only if that file is the model the spec pins (verified by SHA-256).
  public func usesModelAsset(_ assetFilename: String) throws {
    let nsName = assetFilename as NSString
    let ext = nsName.pathExtension
    let base = ext.isEmpty ? assetFilename : nsName.deletingPathExtension
    let locatedURL: URL
    do {
      locatedURL = try modelLocator.locate(resourceName: base, fileExtension: ext)
    } catch {
      throw RunnerError(
        "The sample model asset '\(assetFilename)' could not be located: \(error.localizedDescription)"
      )
    }

    let actualSha = try Self.sha256(of: locatedURL)
    guard
      let entry = assetsManifest[validationCase.modelAsset],
      let pinnedSha = entry["sha256"] as? String
    else {
      throw RunnerError("The manifest has no SHA-256 pin for '\(validationCase.modelAsset)'.")
    }
    if actualSha != pinnedSha {
      throw RunnerError(
        "The sample loads '\(assetFilename)' (SHA-256 \(actualSha)) for model \(validationCase.modelId), "
          + "but the spec pins '\(validationCase.modelAsset)' with SHA-256 \(pinnedSha)."
      )
    }
    verifiedModel = (asset: assetFilename, sha256: actualSha)
  }

  /// Returns the URL of the pinned input file `asset` bundled in `validation/inputs/`.
  public func inputFile(_ asset: String) throws -> URL {
    let url = inputsDirectoryURL.appendingPathComponent(asset)
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw RunnerError("This app was built without the input '\(asset)' of the spec.")
    }
    return url
  }

  /// Loads a pinned input image from `validation/inputs/` as an upright `CGImage`.
  public func inputCGImage(_ asset: String) throws -> CGImage {
    let url = try inputFile(asset)
    guard let image = SampleImageIO.decodeUprightCGImage(at: url) else {
      throw RunnerError("Could not decode the input image '\(asset)'.")
    }
    return image
  }

  /// Returns the exact pixel dimensions of `image`.
  public func pixelSize(of image: CGImage) -> (width: Int, height: Int) {
    (image.width, image.height)
  }

  /// Loads a pinned input image from `validation/inputs/`.
  public func inputImage(_ asset: String) throws -> UIImage {
    let url = try inputFile(asset)
    guard let image = UIImage(contentsOfFile: url.path) else {
      throw RunnerError("Could not decode the input image '\(asset)'.")
    }
    return image
  }

  /// Returns the exact pixel dimensions of `image`.
  public func pixelSize(of image: UIImage) -> (width: Int, height: Int) {
    if let cg = image.cgImage {
      switch image.imageOrientation {
      case .left, .leftMirrored, .right, .rightMirrored:
        return (cg.height, cg.width)
      default:
        return (cg.width, cg.height)
      }
    }
    return (
      Int((image.size.width * image.scale).rounded()),
      Int((image.size.height * image.scale).rounded())
    )
  }

  /// Resolves a pinned auxiliary model asset from `cases.json` (for example `listenWith` for TTS
  /// speech round-trip verification) and verifies its SHA-256 against the spec.
  public func assetFile(_ assetName: String) throws -> URL {
    guard
      let entry = assetsManifest[assetName],
      let pinnedSha = entry["sha256"] as? String
    else {
      throw RunnerError("The manifest has no SHA-256 pin for asset '\(assetName)'.")
    }
    let nsName = assetName as NSString
    let ext = nsName.pathExtension
    let base = ext.isEmpty ? assetName : nsName.deletingPathExtension
    let url: URL
    do {
      url = try modelLocator.locate(resourceName: base, fileExtension: ext)
    } catch {
      throw RunnerError(
        "This app was built without the asset '\(assetName)' of the spec: \(error.localizedDescription)"
      )
    }
    let actualSha = try Self.sha256(of: url)
    if actualSha != pinnedSha {
      throw RunnerError(
        "The asset '\(assetName)' has SHA-256 \(actualSha), but the spec pins \(pinnedSha)."
      )
    }
    return url
  }

  /// Generates (and caches) a short 3-frame `.mp4` (H.264) video whose frames are the pinned photo
  /// `imageAsset`, so vision samples execute their real `VIDEO` mode decoding & inference path.
  public func inputVideoURL(_ imageAsset: String) async throws -> URL {
    let image = try inputImage(imageAsset)
    let cacheDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("validation/inputs", isDirectory: true)
    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    let videoURL = cacheDir.appendingPathComponent("\(imageAsset).mp4")
    if FileManager.default.fileExists(atPath: videoURL.path),
      let attrs = try? FileManager.default.attributesOfItem(atPath: videoURL.path),
      let size = attrs[.size] as? NSNumber,
      size.int64Value > 0
    {
      return videoURL
    }
    try await Self.encodeStillVideo(image: image, destinationURL: videoURL)
    return videoURL
  }

  public static func sha256(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      let chunk = try handle.read(upToCount: 1 << 16) ?? Data()
      if chunk.isEmpty { break }
      hasher.update(data: chunk)
    }
    let digest = hasher.finalize()
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  private static func encodeStillVideo(image: UIImage, destinationURL: URL) async throws {
    guard let cgImage = renderUprightCGImage(from: image) else {
      throw RunnerError("Could not rasterize image for still-video encoding.")
    }
    let width = max(2, cgImage.width - (cgImage.width % 2))
    let height = max(2, cgImage.height - (cgImage.height % 2))

    let fm = FileManager.default
    let tmpURL = destinationURL.deletingLastPathComponent()
      .appendingPathComponent("\(destinationURL.lastPathComponent).tmp.mp4")
    try? fm.removeItem(at: tmpURL)

    let writer = try AVAssetWriter(outputURL: tmpURL, fileType: .mp4)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = false

    let pixelBufferAttrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: pixelBufferAttrs
    )
    guard writer.canAdd(input) else {
      throw RunnerError("AVAssetWriter could not add video input (\(width)x\(height)).")
    }
    writer.add(input)

    guard writer.startWriting() else {
      throw RunnerError(
        "AVAssetWriter failed to start: \(writer.error?.localizedDescription ?? "unknown")"
      )
    }
    writer.startSession(atSourceTime: .zero)

    let pixelBuffer = try makePixelBuffer(from: cgImage, width: width, height: height)
    let frameTimesMs: [Int64] = [0, 100, 200]
    for ms in frameTimesMs {
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }
      let pts = CMTime(value: ms, timescale: 1000)
      if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
        throw RunnerError(
          "AVAssetWriter failed appending frame at \(ms) ms: \(writer.error?.localizedDescription ?? "unknown")"
        )
      }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 300, timescale: 1000))
    await writer.finishWriting()

    if writer.status != .completed {
      try? fm.removeItem(at: tmpURL)
      throw RunnerError(
        "AVAssetWriter finished with status \(writer.status.rawValue): \(writer.error?.localizedDescription ?? "unknown")"
      )
    }

    try? fm.removeItem(at: destinationURL)
    try fm.moveItem(at: tmpURL, to: destinationURL)
  }

  private static func renderUprightCGImage(from image: UIImage) -> CGImage? {
    if image.imageOrientation == .up, let cg = image.cgImage {
      return cg
    }
    let width = Int((image.size.width * image.scale).rounded())
    let height = Int((image.size.height * image.scale).rounded())
    guard width > 0, height > 0 else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
    let normalized = renderer.image { _ in
      image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return normalized.cgImage
  }

  private static func makePixelBuffer(
    from cgImage: CGImage,
    width: Int,
    height: Int
  ) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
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
      &buffer
    )
    guard status == kCVReturnSuccess, let pixelBuffer = buffer else {
      throw RunnerError("CVPixelBufferCreate failed with status \(status).")
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
      throw RunnerError("CVPixelBuffer has no base address.")
    }

    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard
      let context = CGContext(
        data: baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      throw RunnerError("Could not create CGContext for still-video pixel buffer.")
    }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return pixelBuffer
  }
}
