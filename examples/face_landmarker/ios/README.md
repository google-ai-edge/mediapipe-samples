# MediaPipe Tasks Face Landmarker Apple (iOS & macOS) Demo

### Overview

This multiplatform SwiftUI app (iOS 18+ and macOS 14+ Apple Silicon) demonstrates on-device 478-point 3D facial landmark detection, 52 ARKit-compatible
face blendshape scores, and 4×4 facial transformation matrices using the MediaPipe
`FaceLandmarker` task (`MediaPipeTasksVision`) powered by
[`face_landmarker.task`](https://huggingface.co/litert-community/MediaPipe-FaceLandmarker/resolve/main/face_landmarker.task).

- **Gallery workspace (default)** — Launches immediately with live inference on bundled sample
  portraits (`Smile`, `Studio`, `Duo`) and supports importing photos and videos via
  `PhotosPicker`. Renders a layered SwiftUI `Canvas` 478-point face mesh (tesselation, face
  oval, eyebrows, eyes, irises, and lips), live top-blendshapes progress bars, and a 3D head
  pose / 4×4 facial transformation matrix breakdown.
- **Live Camera workspace** — Runs real-time `LIVE_STREAM` landmarking over an
  `AVCaptureSession` camera feed with front/back camera switching where supported and a
  clean `ContentUnavailableView` fallback when unavailable.
- **Interactive Settings** — Tune `numFaces` (`1...5`), detection / presence / tracking
  confidence thresholds, blendshape and transformation matrix outputs, mesh overlay layers,
  and CPU (XNNPACK) / GPU (Metal) hardware acceleration with instant re-detection.

![Face Landmarker iOS Demo](facelandmarker.png?raw=true "Face Landmarker iOS Demo")

The model (~3.6 MB) is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI components and test
helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for both standalone
execution and shared validation harnesses:

- `FaceLandmarker/FaceLandmarkerApp.swift` — minimal `@main` SwiftUI entry point holding
  `@State` ownership of `FaceLandmarkerViewModel(autoDetectOnInitialLoad: !MediaPipePlatform.isRunningUnitTests)`
- `FaceLandmarker/FaceLandmarkerView.swift` — SwiftUI interface with Gallery & Live Camera
  workspaces, `Canvas` 478-point face mesh overlay, blendshapes breakdown, 3D facial transform
  card, and Settings sheet
- `FaceLandmarker/FaceLandmarkerViewModel.swift` — `@Observable @MainActor` state container
  exposing awaitable operations (`loadLandmarker(...)`, `configure(...)`, `detect(image:)`,
  `detectVideoFrame(image:timestampMs:)`)
- `FaceLandmarker/FaceLandmarkerHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.FaceLandmarker` off the main thread across `IMAGE`, `VIDEO`, and
  `LIVE_STREAM` running modes using `private import MediaPipeTasksVision`

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ / macOS 14.0+ `arm64` deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/face_landmarker/ios/FaceLandmarker.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local `ios-common`
   package.
3. Choose either an iOS destination or **My Mac** (`arm64`) and press **Run** (`⌘R`). The
   **Download Models** build phase fetches and verifies `face_landmarker.task` on the first build.

### Building and testing from the command line

```bash
cd examples/face_landmarker/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Run real-model XCTests on macOS (Apple Silicon)
xcodebuild test \
  -project FaceLandmarker.xcodeproj \
  -scheme FaceLandmarker \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project FaceLandmarker.xcodeproj \
  -scheme FaceLandmarker \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro Max" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project FaceLandmarker.xcodeproj \
  -scheme FaceLandmarker \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
