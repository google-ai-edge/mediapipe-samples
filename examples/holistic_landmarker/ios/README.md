# MediaPipe Tasks Holistic Landmarker Apple (iOS & macOS) Demo

### Overview

This multiplatform SwiftUI app (iOS 18+ and macOS 14+ Apple Silicon) detects holistic landmarks — **478 face landmarks** (with 52 ARKit-compatible
face blendshapes), **33 pose landmarks** (with optional pose segmentation mask), and
**21 landmarks per hand** (left & right) — completely on-device using the MediaPipe
`HolisticLandmarker` task with the
[Holistic Landmarker](https://huggingface.co/litert-community/MediaPipe-HolisticLandmarker/resolve/4f2fac960e1bbb53343073a56ff524a1cfcc177e/holistic_landmarker.task)
model bundle (`holistic_landmarker.task`).

![Holistic Landmarker Apple Demo](holisticlandmarker.png?raw=true "Holistic Landmarker Apple Demo")

Key capabilities:

- **Gallery workspace (default)** — opens immediately with live holistic landmarking across
  curated bundled sample photos (`Pose`, `Portrait`, `Gesture`) plus `PhotosPicker` support
  for custom photos (`IMAGE` mode) and videos (`VIDEO` mode with synchronized playback
  overlays).
- **Interactive overlay layers** — toggle `Face`, `Pose`, `Hands`, and `Mask` overlays
  instantly, and inspect top facial expression blendshapes (expandable to all 52).
- **Live Camera workspace** — real-time `AVCaptureSession` tracking in `LIVE_STREAM` mode
  with front/back camera flip where supported and a native `ContentUnavailableView`
  fallback when unavailable.
- **Configurable Settings** — adjust face, pose, and hand confidence/suppression thresholds
  and output toggles (`Face Blendshapes`, `Pose Segmentation Mask`) with immediate re-detection.

The model bundle is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI components and
test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for both
standalone execution and shared validation harnesses:

- `HolisticLandmarker/HolisticLandmarkerApp.swift` — minimal `@main` SwiftUI entry point
- `HolisticLandmarker/HolisticLandmarkerView.swift` — SwiftUI interface, SwiftUI `Canvas`
  holistic renderer, live camera preview, and Settings sheet accepting an injectable
  `HolisticLandmarkerViewModel`
- `HolisticLandmarker/HolisticLandmarkerViewModel.swift` — `@Observable @MainActor` state
  container exposing awaitable operations (`loadLandmarker()`, `configure(...)`,
  `detect(image:)`, `detect(videoFrame:timestampInMilliseconds:)`, `loadCustomVideo(url:)`,
  `detectLiveStream(image:timestampInMilliseconds:)`)
- `HolisticLandmarker/HolisticLandmarkerHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.HolisticLandmarker` off the main thread across `IMAGE`, `VIDEO`, and
  `LIVE_STREAM` running modes

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ / macOS 14.0+ `arm64` deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator (for Gallery photos, videos, and XCTests), or an Apple Silicon Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/holistic_landmarker/ios/HolisticLandmarker.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local
   `ios-common` package.
3. Select your development team under *Signing & Capabilities* if deploying to a physical
   device, or choose **My Mac** (`arm64`).
4. Press **Run** (`⌘R`). The **Download Models** build phase fetches and verifies
   `holistic_landmarker.task` on the first build.

### Building and testing from the command line

```bash
cd examples/holistic_landmarker/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Build and run real-model XCTests on macOS (Apple Silicon)
xcodebuild test \
  -project HolisticLandmarker.xcodeproj \
  -scheme HolisticLandmarker \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Build and run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project HolisticLandmarker.xcodeproj \
  -scheme HolisticLandmarker \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project HolisticLandmarker.xcodeproj \
  -scheme HolisticLandmarker \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
