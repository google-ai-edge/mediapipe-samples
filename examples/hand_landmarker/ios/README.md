# MediaPipe Tasks Hand Landmarker iOS & macOS Demo

### Overview

This multiplatform SwiftUI app demonstrates real-time, on-device 21-keypoint hand
landmarking and handedness classification on **iOS 18.0+** and **macOS 14.0+
(Apple Silicon `arm64`)** using the MediaPipe `HandLandmarker` task
(`MediaPipeTasksVision`) powered by
[Hand Landmarker (Full)](https://huggingface.co/litert-community/MediaPipe-HandLandmarker-Full/resolve/main/hand_landmarker.task).

The app supports **Gallery** (bundled sample photos plus `PhotosPicker` for custom
photos and videos) and **Live Camera** (`AVCaptureSession` with front/back lens
switching on iPhone/iPad, webcam/Continuity Camera support on macOS, and a
graceful fallback on iOS Simulator or camera-less Macs), rendering color-coded
21-keypoint hand skeletons and handedness confidence badges directly on-device.

![Hand Landmarker iOS Demo](handlandmarker.png?raw=true "Hand Landmarker iOS Demo")

The model (~7.8 MB) is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI components
and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `HandLandmarker/HandLandmarkerApp.swift` — minimal `@main` SwiftUI entry point
- `HandLandmarker/HandLandmarkerView.swift` — SwiftUI interface with Gallery and
  Live Camera workspaces, `Canvas` 21-keypoint hand skeleton overlay, sample photo
  strip + `PhotosPicker` (photos & videos), color-coded handedness pills, telemetry
  tiles, and Settings sheet (max hands 1–4, detection/presence/tracking confidence
  thresholds, and CPU / GPU Metal accelerator)
- `HandLandmarker/HandLandmarkerViewModel.swift` — `@Observable @MainActor` state
  container exposing awaitable operations (`loadLandmarker()`, `configure(...)`,
  `detect(image:)`, `detectVideoFrame(image:timestampMs:)`, `detectVideo(at:)`)
- `HandLandmarker/HandLandmarkerHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.HandLandmarker` off the main thread across `IMAGE`,
  `VIDEO`, and `LIVE_STREAM` running modes

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ / macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+ (required for Live Camera), an iOS 18+
  Simulator, or an Apple Silicon Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/hand_landmarker/ios/HandLandmarker.xcodeproj` in Xcode.
2. Select either **My Mac** (`arm64`), an **iOS Device**, or an **iOS Simulator**
   as the run destination.
3. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local
   `ios-common` package.
4. Press **Run** (`⌘R`). The **Download Models** build phase fetches and verifies
   `hand_landmarker.task` on the first build.

### Building and testing from the command line

```bash
cd examples/hand_landmarker/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project HandLandmarker.xcodeproj \
  -scheme HandLandmarker \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project HandLandmarker.xcodeproj \
  -scheme HandLandmarker \
  -destination "platform=iOS Simulator,name=iPhone Air" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project HandLandmarker.xcodeproj \
  -scheme HandLandmarker \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
