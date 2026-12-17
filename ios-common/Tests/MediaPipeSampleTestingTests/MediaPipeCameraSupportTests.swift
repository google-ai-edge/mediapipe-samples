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
import Foundation
import SwiftUI
import Testing
@testable import MediaPipeSampleUI

@Suite("MediaPipeCameraSupport & Media Views")
struct MediaPipeCameraSupportTests {
  @Test func defaultVideoRotationAngleMatchesPlatformOrientation() {
    #expect(MediaPipeCameraSupport.defaultVideoRotationAngle(isMacOS: true) == 0)
    #expect(MediaPipeCameraSupport.defaultVideoRotationAngle(isMacOS: false) == 90)
    #if os(macOS)
    #expect(MediaPipeCameraSupport.defaultVideoRotationAngle == 0)
    #else
    #expect(MediaPipeCameraSupport.defaultVideoRotationAngle == 90)
    #endif
  }

  @Test func discoveryDeviceTypesIncludeExpectedPlatformTypes() {
    let types = MediaPipeCameraSupport.discoveryDeviceTypes
    #expect(types.contains(.builtInWideAngleCamera))
    #if os(macOS)
    #expect(types.contains(.external))
    #expect(types.contains(.continuityCamera))
    #else
    #expect(types.contains(.builtInDualCamera))
    #expect(types.contains(.builtInTripleCamera))
    #endif
  }

  @Test func canSwitchCameraEvaluatesPlatformRules() {
    // macOS switches whenever 2+ video devices exist regardless of position metadata.
    #expect(MediaPipeCameraSupport.canSwitchCamera(devicePositions: [], isMacOS: true) == false)
    #expect(MediaPipeCameraSupport.canSwitchCamera(devicePositions: [.front], isMacOS: true) == false)
    #expect(
      MediaPipeCameraSupport.canSwitchCamera(devicePositions: [.front, .unspecified], isMacOS: true)
        == true
    )

    // iOS switches only when both front and back cameras exist.
    #expect(MediaPipeCameraSupport.canSwitchCamera(devicePositions: [.back], isMacOS: false) == false)
    #expect(
      MediaPipeCameraSupport.canSwitchCamera(devicePositions: [.front, .front], isMacOS: false)
        == false
    )
    #expect(
      MediaPipeCameraSupport.canSwitchCamera(devicePositions: [.back, .front], isMacOS: false)
        == true
    )
  }

  @Test func shouldMirrorVideoFollowsPlatformMirroringPolicy() {
    // macOS always mirrors live webcam/desktop camera streams.
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .front, isMacOS: true) == true)
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .back, isMacOS: true) == true)
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .unspecified, isMacOS: true) == true)

    // iOS mirrors only the front camera.
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .front, isMacOS: false) == true)
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .back, isMacOS: false) == false)
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .unspecified, isMacOS: false) == false)

    #if os(macOS)
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .unspecified) == true)
    #else
    #expect(MediaPipeCameraSupport.shouldMirrorVideo(for: .back) == false)
    #endif
  }

  @Test @MainActor func previewAndVideoPlayerViewsConstructCleanly() {
    let session = AVCaptureSession()
    let preview = MediaPipeCameraPreviewView(session: session, isMirrored: true)
    #expect(preview.videoGravity == .resizeAspectFill)
    #expect(preview.isMirrored == true)

    let dummyURL = URL(fileURLWithPath: "/tmp/sample.mp4")
    let player = MediaPipeVideoPlayerView(url: dummyURL) { _ in }
    #expect(player.videoGravity == .resizeAspect)
    #expect(player.isMuted == true)
  }
}
