# MediaPipe Tasks Interactive Segmenter Apple Demo (iOS & macOS)

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ Apple Silicon) demonstrates real-time,
on-device interactive object segmentation using the MediaPipe `InteractiveSegmenter` task
(`MediaPipeTasksVision`) powered by the
[MagicTouch Interactive Segmenter](https://huggingface.co/litert-community/MediaPipe-InteractiveSegmenter-MagicTouch/resolve/main/interactive_segmentation.task)
split encoder/decoder model.

Tap any object to isolate it immediately, draw a positive scribble to expand the mask,
switch to **Exclude** to carve out unwanted regions (such as removing part of a subject),
or use **Lasso** to circle an object — then toggle instantly between a translucent
**Overlay** with contour outline and an isolated **Cutout** view. Choose from 4 bundled
sample photos or pick any photo from your library via `PhotosPicker`.

![Interactive Segmenter iOS Demo](interactivesegmenter.png?raw=true "Interactive Segmenter iOS Demo")

The model (~29 MB) is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with pinned SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for both
standalone execution and shared validation harnesses:

- `InteractiveSegmenter/InteractiveSegmenterApp.swift` — minimal `@main` SwiftUI entry
  point holding a persistent `@State` ViewModel with instant initial segmentation on launch
- `InteractiveSegmenter/InteractiveSegmenterView.swift` — SwiftUI interface with an
  interactive aspect-fitted drawing canvas (`Select` / `Exclude` / `Lasso`), floating
  `Overlay` / `Cutout` toggle, `Undo` / `Reset` controls, live telemetry tiles, 4 bundled
  sample photos + `PhotosPicker`, and a Settings sheet
- `InteractiveSegmenter/InteractiveSegmenterViewModel.swift` — `@Observable @MainActor`
  state container exposing awaitable operations (`loadSegmenter()`, `configure(...)`,
  `setImage(...)`, `loadSamplePhoto(...)`, `segment(strokes:)`, `segmentPoint(...)`)
- `InteractiveSegmenter/InteractiveSegmenterHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.InteractiveSegmenter` off the main thread using MagicTouch's
  split `set(image:)` encoder and `segment(strokes:)` decoder, plus off-main-thread
  overlay/contour and feathered cutout rendering

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/interactive_segmentation/ios/InteractiveSegmenter.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local
   `ios-common` package.
3. Select either an iOS device/simulator or **My Mac** and press **Run** (`⌘R`). The **Download Models** build phase fetches and verifies
   `interactive_segmentation.task` on the first build.

### Building and testing from the command line

```bash
cd examples/interactive_segmentation/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project InteractiveSegmenter.xcodeproj \
  -scheme InteractiveSegmenter \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project InteractiveSegmenter.xcodeproj \
  -scheme InteractiveSegmenter \
  -destination "platform=iOS Simulator,name=iPhone 16e" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project InteractiveSegmenter.xcodeproj \
  -scheme InteractiveSegmenter \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
