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
import UniformTypeIdentifiers

/// Cross-platform CoreGraphics / ImageIO helpers for decoding, normalizing, downsampling,
/// encoding, and building RGBA images without UIKit or AppKit dependencies.
public enum SampleImageIO {
  /// Decodes encoded image bytes (JPEG, PNG, HEIC, etc.) into an upright `CGImage`, applying
  /// EXIF orientation metadata and optionally bounding the longest side to `maxDimension` pixels.
  public static func decodeUprightCGImage(
    from data: Data,
    maxDimension: CGFloat? = nil
  ) -> CGImage? {
    guard !data.isEmpty,
      let source = CGImageSourceCreateWithData(data as CFData, nil)
    else {
      return nil
    }
    return decodeUprightCGImage(from: source, maxDimension: maxDimension)
  }

  /// Decodes an image file at `url` into an upright `CGImage`, applying EXIF orientation metadata
  /// and optionally bounding the longest side to `maxDimension` pixels.
  public static func decodeUprightCGImage(
    at url: URL,
    maxDimension: CGFloat? = nil
  ) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
      return nil
    }
    return decodeUprightCGImage(from: source, maxDimension: maxDimension)
  }

  /// Decodes a downsampled upright thumbnail from encoded image bytes.
  public static func downsample(from data: Data, maxPixelSize: CGFloat) -> CGImage? {
    decodeUprightCGImage(from: data, maxDimension: maxPixelSize)
  }

  /// Decodes a downsampled upright thumbnail from an image file at `url`.
  public static func downsample(at url: URL, maxPixelSize: CGFloat) -> CGImage? {
    decodeUprightCGImage(at: url, maxDimension: maxPixelSize)
  }

  /// Bounds `cgImage` so its longest side does not exceed `maxDimension` pixels (if specified).
  public static func normalizeCGImage(
    _ cgImage: CGImage,
    maxDimension: CGFloat? = nil
  ) -> CGImage? {
    let width = cgImage.width
    let height = cgImage.height
    guard width > 0, height > 0 else { return nil }

    let longestSide = CGFloat(max(width, height))
    guard let maxDimension, maxDimension > 0, longestSide > maxDimension else {
      return cgImage
    }

    let scaleRatio = maxDimension / longestSide
    let targetWidth = max(1, Int((CGFloat(width) * scaleRatio).rounded()))
    let targetHeight = max(1, Int((CGFloat(height) * scaleRatio).rounded()))

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: targetWidth,
        height: targetHeight,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      return nil
    }
    context.interpolationQuality = .high
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
    return context.makeImage()
  }

  /// Encodes `cgImage` as JPEG bytes using ImageIO.
  public static func encodeJPEG(_ cgImage: CGImage, quality: CGFloat = 0.9) -> Data? {
    let clampedQuality = min(max(quality, 0.0), 1.0)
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
    let options: [CFString: Any] = [
      kCGImageDestinationLossyCompressionQuality: clampedQuality
    ]
    CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      return nil
    }
    return data as Data
  }

  /// Normalizes encoded photo bytes (including HEIC or EXIF-rotated camera photos) into upright
  /// JPEG bytes bounded at `maxDimension` pixels along the longest edge.
  public static func normalizeToJPEGData(
    _ rawData: Data,
    maxDimension: CGFloat = 1024,
    quality: CGFloat = 0.9
  ) -> Data? {
    guard let cgImage = decodeUprightCGImage(from: rawData, maxDimension: maxDimension) else {
      return nil
    }
    return encodeJPEG(cgImage, quality: quality)
  }

  /// Creates an 8-bit 4-channel RGBA `CGImage` from tightly packed row-major bytes.
  public static func makeRGBAImage(
    bytes: [UInt8],
    width: Int,
    height: Int,
    premultiplied: Bool = true
  ) -> CGImage? {
    let (pixelCount, pixelOverflow) = width.multipliedReportingOverflow(by: height)
    let (expectedBytes, byteOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
    guard width > 0, height > 0, !pixelOverflow, !byteOverflow, bytes.count == expectedBytes else {
      return nil
    }

    let data = Data(bytes)
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let alphaInfo: CGImageAlphaInfo = premultiplied ? .premultipliedLast : .last
    let bitmapInfo = CGBitmapInfo(
      rawValue: CGBitmapInfo.byteOrder32Big.rawValue | alphaInfo.rawValue
    )
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: bitmapInfo,
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent
    )
  }

  private static func decodeUprightCGImage(
    from source: CGImageSource,
    maxDimension: CGFloat?
  ) -> CGImage? {
    let targetMaxPixelSize: Int?
    if let maxDimension, maxDimension > 0 {
      targetMaxPixelSize = max(1, Int(maxDimension.rounded()))
    } else if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
      let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int,
      pixelWidth > 0, pixelHeight > 0
    {
      targetMaxPixelSize = max(pixelWidth, pixelHeight)
    } else {
      targetMaxPixelSize = nil
    }

    var options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
    ]
    if let targetMaxPixelSize {
      options[kCGImageSourceThumbnailMaxPixelSize] = targetMaxPixelSize
    }

    if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
      return thumbnail
    }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
  }
}

extension Image {
  /// Creates a decorative SwiftUI `Image` from a cross-platform `CGImage` at 1x scale.
  public init(sampleCGImage cgImage: CGImage) {
    self.init(decorative: cgImage, scale: 1.0, orientation: .up)
  }

  /// Creates an accessible SwiftUI `Image` from a cross-platform `CGImage` at 1x scale.
  public init(sampleCGImage cgImage: CGImage, label: Text) {
    self.init(cgImage, scale: 1.0, orientation: .up, label: label)
  }
}
