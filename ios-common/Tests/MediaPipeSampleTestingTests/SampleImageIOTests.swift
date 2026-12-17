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
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import MediaPipeSampleUI

@Suite("SampleImageIO")
struct SampleImageIOTests {
  private static func makeGradientRGBA(width: Int, height: Int) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
      for x in 0..<width {
        let idx = (y * width + x) * 4
        bytes[idx] = UInt8((x * 255) / max(1, width - 1))
        bytes[idx + 1] = UInt8((y * 255) / max(1, height - 1))
        bytes[idx + 2] = 128
        bytes[idx + 3] = 255
      }
    }
    return bytes
  }

  private static func encodeImageWithOrientation(
    _ cgImage: CGImage,
    orientation: CGImagePropertyOrientation
  ) -> Data? {
    guard let data = CFDataCreateMutable(kCFAllocatorDefault, 0),
      let destination = CGImageDestinationCreateWithData(
        data,
        UTType.jpeg.identifier as CFString,
        1,
        nil
      )
    else {
      return nil
    }
    let props: [CFString: Any] = [
      kCGImagePropertyOrientation: orientation.rawValue,
      kCGImageDestinationLossyCompressionQuality: 0.95,
    ]
    CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
  }

  @Test func makeRGBAImageValidatesDimensionsAndBuildsCGImage() {
    let bytes = Self.makeGradientRGBA(width: 16, height: 10)
    let image = SampleImageIO.makeRGBAImage(bytes: bytes, width: 16, height: 10)
    #expect(image != nil)
    #expect(image?.width == 16)
    #expect(image?.height == 10)

    #expect(SampleImageIO.makeRGBAImage(bytes: [], width: 16, height: 10) == nil)
    #expect(SampleImageIO.makeRGBAImage(bytes: bytes, width: 0, height: 10) == nil)
  }

  @Test func decodeUprightCGImageAppliesEXIFOrientation() throws {
    // 24x12 raw landscape pixels tagged with EXIF orientation .right (90 deg CW -> 12x24 portrait).
    let raw = try #require(
      SampleImageIO.makeRGBAImage(bytes: Self.makeGradientRGBA(width: 24, height: 12), width: 24, height: 12)
    )
    let rotatedJPEG = try #require(Self.encodeImageWithOrientation(raw, orientation: .right))

    let decoded = try #require(SampleImageIO.decodeUprightCGImage(from: rotatedJPEG))
    #expect(decoded.width == 12)
    #expect(decoded.height == 24)
  }

  @Test func downsampleAndNormalizeToJPEGDataRespectMaxDimension() throws {
    let raw = try #require(
      SampleImageIO.makeRGBAImage(
        bytes: Self.makeGradientRGBA(width: 200, height: 100),
        width: 200,
        height: 100
      )
    )
    let jpeg = try #require(SampleImageIO.encodeJPEG(raw, quality: 0.9))

    let thumb = try #require(SampleImageIO.downsample(from: jpeg, maxPixelSize: 50))
    #expect(thumb.width == 50)
    #expect(thumb.height == 25)

    let normalizedBytes = try #require(SampleImageIO.normalizeToJPEGData(jpeg, maxDimension: 80))
    let decodedNormalized = try #require(SampleImageIO.decodeUprightCGImage(from: normalizedBytes))
    #expect(decodedNormalized.width == 80)
    #expect(decodedNormalized.height == 40)
  }

  @Test func normalizeCGImageScalesDownOnlyWhenExceedingMaxDimension() throws {
    let raw = try #require(
      SampleImageIO.makeRGBAImage(
        bytes: Self.makeGradientRGBA(width: 120, height: 60),
        width: 120,
        height: 60
      )
    )
    let unchanged = try #require(SampleImageIO.normalizeCGImage(raw, maxDimension: 200))
    #expect(unchanged.width == 120)
    #expect(unchanged.height == 60)

    let scaled = try #require(SampleImageIO.normalizeCGImage(raw, maxDimension: 60))
    #expect(scaled.width == 60)
    #expect(scaled.height == 30)
  }

  @Test func decodeFromFileURLAndSwiftUIImageInit() throws {
    let raw = try #require(
      SampleImageIO.makeRGBAImage(bytes: Self.makeGradientRGBA(width: 32, height: 16), width: 32, height: 16)
    )
    let jpeg = try #require(SampleImageIO.encodeJPEG(raw))
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("sample_image_io_test_\(UUID().uuidString).jpg")
    try jpeg.write(to: tempURL)
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let fromURL = try #require(SampleImageIO.decodeUprightCGImage(at: tempURL))
    #expect(fromURL.width == 32)
    #expect(fromURL.height == 16)

    let _ = Image(sampleCGImage: fromURL)
    let _ = Image(sampleCGImage: fromURL, label: Text("Test"))
  }
}
