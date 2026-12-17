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
import Foundation

/// Cross-platform `AVFoundation` camera discovery, rotation, and mirroring helpers shared by
/// MediaPipe live-camera Vision samples on iOS 18+ and macOS 14+.
public enum MediaPipeCameraSupport {
  /// Default video rotation angle for live camera streams (`0°` landscape on macOS, `90°` portrait
  /// on iOS).
  public static var defaultVideoRotationAngle: CGFloat {
    #if os(macOS)
    defaultVideoRotationAngle(isMacOS: true)
    #else
    defaultVideoRotationAngle(isMacOS: false)
    #endif
  }

  internal static func defaultVideoRotationAngle(isMacOS: Bool) -> CGFloat {
    isMacOS ? 0 : 90
  }

  /// Camera device types queried during video capture discovery for the active platform.
  public static var discoveryDeviceTypes: [AVCaptureDevice.DeviceType] {
    #if os(macOS)
    return [.builtInWideAngleCamera, .external, .continuityCamera]
    #else
    return [.builtInWideAngleCamera, .builtInDualCamera, .builtInTripleCamera]
    #endif
  }

  /// Lists available video capture devices matching `position` (`.unspecified` returns all).
  public static func availableVideoDevices(
    position: AVCaptureDevice.Position = .unspecified
  ) -> [AVCaptureDevice] {
    #if targetEnvironment(simulator)
    return []
    #else
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: discoveryDeviceTypes,
      mediaType: .video,
      position: position
    )
    return discovery.devices
    #endif
  }

  /// Returns `true` when at least one physical or Continuity video capture device is available.
  public static var isCameraHardwareAvailable: Bool {
    !availableVideoDevices().isEmpty
  }

  /// Returns `true` when the user can switch between multiple cameras:
  /// - On iOS: both front and back cameras are present.
  /// - On macOS: two or more video capture devices (e.g. built-in FaceTime + external/Continuity
  ///   Camera) are connected.
  public static var canSwitchCamera: Bool {
    #if targetEnvironment(simulator)
    return false
    #elseif os(macOS)
    return canSwitchCamera(
      devicePositions: availableVideoDevices().map(\.position),
      isMacOS: true
    )
    #else
    return canSwitchCamera(
      devicePositions: availableVideoDevices().map(\.position),
      isMacOS: false
    )
    #endif
  }

  internal static func canSwitchCamera(
    devicePositions: [AVCaptureDevice.Position],
    isMacOS: Bool
  ) -> Bool {
    if isMacOS {
      return devicePositions.count > 1
    }
    return devicePositions.contains(.front) && devicePositions.contains(.back)
  }

  /// Whether video frames and preview should be horizontally mirrored for `position`.
  ///
  /// Always `true` on macOS (front-facing desktop/webcam preview) and `true` for the front camera
  /// on iOS.
  public static func shouldMirrorVideo(for position: AVCaptureDevice.Position) -> Bool {
    #if os(macOS)
    return shouldMirrorVideo(for: position, isMacOS: true)
    #else
    return shouldMirrorVideo(for: position, isMacOS: false)
    #endif
  }

  internal static func shouldMirrorVideo(
    for position: AVCaptureDevice.Position,
    isMacOS: Bool
  ) -> Bool {
    isMacOS || position == .front
  }

  /// Resolves the best available video capture device for `preferredPosition`.
  public static func cameraDevice(
    for preferredPosition: AVCaptureDevice.Position
  ) -> AVCaptureDevice? {
    #if targetEnvironment(simulator)
    return nil
    #elseif os(macOS)
    let devices = availableVideoDevices()
    if preferredPosition != .unspecified,
      let matching = devices.first(where: { $0.position == preferredPosition })
    {
      return matching
    }
    return AVCaptureDevice.default(for: .video) ?? devices.first
    #else
    if let preferred = AVCaptureDevice.default(
      .builtInWideAngleCamera,
      for: .video,
      position: preferredPosition
    ) {
      return preferred
    }
    let fallbackPosition: AVCaptureDevice.Position = preferredPosition == .back ? .front : .back
    return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: fallbackPosition)
      ?? AVCaptureDevice.default(for: .video)
    #endif
  }

  /// Selects the next camera device when the user taps the flip/switch camera button.
  ///
  /// On iOS, selects the camera matching `preferredPosition` (front or back). On macOS, cycles
  /// through all connected video capture devices (built-in, external, Continuity Camera).
  public static func nextCameraDevice(
    after currentUniqueID: String?,
    preferredPosition: AVCaptureDevice.Position
  ) -> AVCaptureDevice? {
    #if os(macOS)
    let devices = availableVideoDevices()
    guard !devices.isEmpty else { return nil }
    if let currentUniqueID,
      let idx = devices.firstIndex(where: { $0.uniqueID == currentUniqueID })
    {
      return devices[(idx + 1) % devices.count]
    }
    return cameraDevice(for: preferredPosition)
    #else
    return cameraDevice(for: preferredPosition)
    #endif
  }

  /// Configures rotation angle and horizontal mirroring on an `AVCaptureVideoDataOutput` connection.
  public static func configureVideoConnection(
    _ connection: AVCaptureConnection?,
    position: AVCaptureDevice.Position
  ) {
    guard let connection else { return }
    let angle = defaultVideoRotationAngle
    if connection.isVideoRotationAngleSupported(angle) {
      connection.videoRotationAngle = angle
    }
    if connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = shouldMirrorVideo(for: position)
    }
  }

  /// Configures rotation angle and optional horizontal mirroring on an `AVCaptureVideoPreviewLayer`
  /// connection so live overlays align 1:1 with the video preview on both iOS and macOS.
  public static func configurePreviewConnection(
    _ connection: AVCaptureConnection?,
    isMirrored: Bool? = nil
  ) {
    guard let connection else { return }
    let angle = defaultVideoRotationAngle
    if connection.isVideoRotationAngleSupported(angle) {
      connection.videoRotationAngle = angle
    }
    if let isMirrored, connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = isMirrored
    }
  }
}
