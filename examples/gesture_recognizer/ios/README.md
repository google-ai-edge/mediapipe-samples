# MediaPipe Tasks Gesture Recognizer iOS Demo

### Overview

This iOS app demonstrates on-device hand gesture recognition and 21-point hand landmark
tracking using the MediaPipe `GestureRecognizer` task (`MediaPipeTasksVision`) powered by
[gesture_recognizer.task](https://huggingface.co/litert-community/MediaPipe-GestureRecognizer/resolve/cdc67a52ca3c423d75bb32c5e636a94a2163cf73/gesture_recognizer.task).

The app supports all three MediaPipe Vision running modes (**Image**, **Video**, and
**Live Stream**) with an instant, zero-extra-click **Gallery | Live Camera** workspace:

- **Gallery** — launches directly on bundled gesture sample photos (`Thumbs Up`, `Victory`,
  `Pointing Up`, `Thumbs Down`) and supports importing photos and videos via `PhotosPicker`,
  immediately rendering the 21-keypoint hand skeleton overlay, gesture badge, handedness,
  and confidence bars.
- **Live Camera** — real-time `AVCaptureSession` feed (`LIVE_STREAM` mode) with front/back
  camera switching, live hand skeleton overlay, and floating recognized gesture badge on
  device (with a graceful `ContentUnavailableView` fallback on the iOS Simulator).
- **Settings** — live adjustment of `Max Hands` (`1...4`), detection/presence/tracking
  confidence thresholds, and hardware accelerator (`CPU` XNNPACK or `GPU` Metal).

![Gesture Recognizer iOS Demo](gesturerecognizer.png?raw=true "Gesture Recognizer iOS Demo")

The model (~8.4 MB) is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI components and
test utilities live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for both
standalone execution and shared validation harnesses:

- `GestureRecognizer/GestureRecognizerApp.swift` — minimal `@main` SwiftUI entry point
- `GestureRecognizer/GestureRecognizerView.swift` — SwiftUI interface with Gallery and
  Live Camera tabs, `Canvas` 21-keypoint hand skeleton renderer, bundled sample strip +
  `PhotosPicker` (photos & videos), recognized gesture confidence cards, telemetry tiles,
  and Settings sheet
- `GestureRecognizer/GestureRecognizerViewModel.swift` — `@Observable @MainActor` state
  container exposing awaitable operations (`loadRecognizer()`, `configure(...)`,
  `selectSample(...)`, `recognizeImage(...)`, `recognizeVideo(...)`, `selectTab(...)`)
- `GestureRecognizer/GestureRecognizerHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.GestureRecognizer` off the main thread (`IMAGE`, `VIDEO`, and
  `LIVE_STREAM` modes)

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ deployment target).
- An iPhone/iPad running iOS 18.0+ (for Live Camera and Gallery) or an iOS 18+ Simulator
  (Gallery mode).

### Building from Xcode

1. Open `examples/gesture_recognizer/ios/GestureRecognizer.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local
   `ios-common` package.
3. Press **Run** (`⌘R`). The **Download Models** build phase fetches and verifies
   `gesture_recognizer.task` on the first build.

### Building and testing from the command line

```bash
cd examples/gesture_recognizer/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project GestureRecognizer.xcodeproj \
  -scheme GestureRecognizer \
  -destination "platform=iOS Simulator,name=iPhone Air" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project GestureRecognizer.xcodeproj \
  -scheme GestureRecognizer \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
