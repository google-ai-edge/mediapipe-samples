# MediaPipe Tasks Pose Landmarker Apple (iOS & macOS) Demo

### Overview

This multiplatform SwiftUI app (iOS 18+ and macOS 14+ Apple Silicon) demonstrates real-time, on-device 33-point full-body pose landmark detection
and optional body segmentation masking using the MediaPipe `PoseLandmarker` task
(`MediaPipeTasksVision`).

It supports **Gallery** mode (default) with 3 bundled sample photos (`Warrior Pose`,
`Seated Stretch`, and `Two Walkers`) plus `PhotosPicker` for picking photos and videos
from your library, and **Live Camera** mode (`AVCaptureSession` with front/back switching
where supported and a graceful `ContentUnavailableView` fallback when unavailable).

![Pose Landmarker iOS Demo](poselandmarker.png?raw=true "Pose Landmarker iOS Demo")

All three Pose Landmarker models (`pose_landmarker_lite.task`, `pose_landmarker_full.task`,
and `pose_landmarker_heavy.task`) are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with pinned Hugging Face revisions and SHA-256
verification. Shared SwiftUI components and test helpers live in
[`ios-common/`](../../../ios-common).

## Features

- **Instant zero-extra-click inference**: Automatically runs pose landmarking on launch
  and immediately re-runs whenever you switch sample photos, pick a photo or video from
  Photos, or adjust settings.
- **33-point anatomical skeleton overlay**: SwiftUI `Canvas` rendering all 35 canonical
  pose connections with color-coded Core, Left, and Right limbs and body-region
  visibility telemetry.
- **Models & Hardware**: Switch between **Lite**, **Full** (default), and **Heavy**
  models and **CPU** or **GPU (Metal)** execution delegates directly from the Settings
  sheet.
- **Configurable Detection & Masks**: Adjust `Max Poses` (`1...4`), detection / presence /
  tracking confidence thresholds, and toggle optional pixel-level body segmentation masks.
- **All three MediaPipe running modes**: `IMAGE` (still photos), `VIDEO` (picked videos
  with synchronized skeleton playback), and `LIVE_STREAM` (real-time camera feed).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for both
standalone execution and shared validation harnesses:

- `PoseLandmarker/PoseLandmarkerApp.swift` — minimal `@main` SwiftUI entry point owning
  the `@State` ViewModel across scene updates
- `PoseLandmarker/PoseLandmarkerView.swift` — SwiftUI interface with Gallery / Camera
  workspace switcher, SwiftUI `Canvas` pose skeleton and segmentation mask overlays,
  bundled sample strip + `PhotosPicker`, telemetry card, and Settings sheet
- `PoseLandmarker/PoseLandmarkerViewModel.swift` — `@Observable @MainActor` state
  container exposing awaitable operations (`loadLandmarker()`, `configure(...)`,
  `detect(image:)`, `detectVideoFrame(image:timestampMs:)`, `detectVideo(at:)`,
  `detectLiveStreamFrame(image:timestampMs:)`) and `AVCaptureSession` camera management
- `PoseLandmarker/PoseLandmarkerHelper.swift` — Swift `actor` privately wrapping
  `MediaPipeTasksVision.PoseLandmarker` off the main thread via `SampleModelLocator`

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ / macOS 14.0+ `arm64` deployment targets).
- An iPhone or iPad running iOS 18.0+, an iOS 18+ Simulator (full Gallery photo/video and test support), or an Apple Silicon Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/pose_landmarker/ios/PoseLandmarker.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local
   `ios-common` package.
3. Choose either an iOS destination or **My Mac** (`arm64`) and press **Run** (`⌘R`). The
   **Download Models** build phase fetches and verifies the `.task` model files on the first build.

### Building and testing from the command line

```bash
cd examples/pose_landmarker/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests on macOS (Apple Silicon)
xcodebuild test \
  -project PoseLandmarker.xcodeproj \
  -scheme PoseLandmarker \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project PoseLandmarker.xcodeproj \
  -scheme PoseLandmarker \
  -destination "platform=iOS Simulator,name=iPhone 16e" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project PoseLandmarker.xcodeproj \
  -scheme PoseLandmarker \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
