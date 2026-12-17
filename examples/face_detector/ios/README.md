# MediaPipe Tasks Face Detector iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ on Apple Silicon)
detects human faces and 6 facial keypoints (right eye, left eye,
nose tip, mouth center, right ear, left ear) on-device using the MediaPipe
`FaceDetector` task, with a choice of:

- [BlazeFace Short-Range](https://huggingface.co/litert-community/MediaPipe-FaceDetector-BlazeFace-Short-Range/resolve/main/blaze_face_short_range.tflite)
  (optimized for close-range faces within ~2 m)
- [BlazeFace Full-Range](https://huggingface.co/litert-community/MediaPipe-FaceDetector-BlazeFace-Full-Range/resolve/main/blaze_face_full_range.tflite)
  (optimized for smaller and farther faces up to ~5 m)

It supports both **Gallery** mode (bundled sample photos plus `PhotosPicker` for
photos and videos) and **Live Camera** mode (`AVCaptureSession` with camera
switching on iPhone/iPad and macOS), configurable confidence and suppression
thresholds, and CPU or Metal GPU execution.

![Face Detector iOS Demo](facedetector.png?raw=true "Face Detector iOS Demo")

Models are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `FaceDetector/FaceDetectorApp.swift` — minimal `@main` SwiftUI entry point
- `FaceDetector/FaceDetectorView.swift` — SwiftUI Gallery/Camera workspace,
  `Canvas` bounding box & 6-keypoint overlay, and Settings sheet accepting an
  injectable `FaceDetectorViewModel`
- `FaceDetector/FaceDetectorViewModel.swift` — `@Observable @MainActor` state
  container exposing awaitable operations (`loadDetector(...)`,
  `configure(...)`, `detect(image:)`, `detectVideo(at:)`)
- `FaceDetector/FaceDetectorHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.FaceDetector` across `IMAGE`, `VIDEO`, and `LIVE_STREAM`
  modes off the main thread

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon
  Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/face_detector/ios/FaceDetector.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the
   local `ios-common` package.
3. Choose an iOS destination or **My Mac** (Apple Silicon) and press **Run**
   (`⌘R`). The **Download Models** build phase fetches and verifies both
   BlazeFace model assets on the first build.

### Building and testing from the command line

```bash
cd examples/face_detector/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project FaceDetector.xcodeproj \
  -scheme FaceDetector \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project FaceDetector.xcodeproj \
  -scheme FaceDetector \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project FaceDetector.xcodeproj \
  -scheme FaceDetector \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
