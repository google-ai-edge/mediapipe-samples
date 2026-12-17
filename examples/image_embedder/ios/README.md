# MediaPipe Tasks Image Embedder iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ on Apple Silicon)
demonstrates on-device visual embedding extraction and cosine similarity
comparison using the MediaPipe `ImageEmbedder` task (`MediaPipeTasksVision`) with two
bundled MobileNetV3 models:

- **MobileNetV3 Small** (`mobilenet_v3_small.tflite`, 1024d, ~4.1 MB, default)
- **MobileNetV3 Large** (`mobilenet_v3_large.tflite`, 1280d, ~10.9 MB)

Compare any pair of images or video frames side by side from 9 bundled sample photos or
your Photos library (`PhotosPicker`), or switch to **Camera** mode to compare live camera
frames (`LIVE_STREAM`) against a reference photo in real time. Tapping any sample
thumbnail, preset pair, swap button, or settings toggle recomputes cosine similarity
immediately with no extra button press required.

![Image Embedder iOS Demo](imageembedder.png?raw=true "Image Embedder iOS Demo")

Both models are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with pinned SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `ImageEmbedder/ImageEmbedderApp.swift` — minimal `@main` SwiftUI entry point
- `ImageEmbedder/ImageEmbedderView.swift` — SwiftUI interface with side-by-side
  image comparison slots, one-tap A/B sample strips, `PhotosPicker` photo/video
  import, live camera comparison tab (`LIVE_STREAM` with Simulator fallback),
  animated cosine similarity gauge & vector telemetry, and Settings sheet (model,
  CPU / GPU Metal delegate, L2 normalization, and scalar quantization)
- `ImageEmbedder/ImageEmbedderViewModel.swift` — `@Observable @MainActor` state
  container exposing awaitable operations (`loadEmbedder()`, `configure(...)`,
  `compare()`, `compareVideoPair(...)`, `swapInputs()`, `applyPreset(...)`)
- `ImageEmbedder/ImageEmbedderHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.ImageEmbedder` off the main thread across `IMAGE`, `VIDEO`,
  and `LIVE_STREAM` running modes

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon
  Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/image_embedder/ios/ImageEmbedder.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the local
   `ios-common` package.
3. Choose an iOS destination or **My Mac** (Apple Silicon) and press **Run**
   (`⌘R`). The **Download Models** build phase fetches and verifies
   `mobilenet_v3_small.tflite` and `mobilenet_v3_large.tflite` on the first build.

### Building and testing from the command line

```bash
cd examples/image_embedder/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project ImageEmbedder.xcodeproj \
  -scheme ImageEmbedder \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project ImageEmbedder.xcodeproj \
  -scheme ImageEmbedder \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project ImageEmbedder.xcodeproj \
  -scheme ImageEmbedder \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
