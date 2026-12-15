# MediaPipe Tasks Image Classifier iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ on Apple Silicon)
performs on-device 1,000-class ImageNet classification on bundled sample
photos, photos or videos imported from Photos, and the live camera feed using
the MediaPipe `ImageClassifier` task (`IMAGE`, `VIDEO`, and `LIVE_STREAM`
running modes), with a choice of:

- [EfficientNet-Lite0 (Float32)](https://huggingface.co/litert-community/MediaPipe-ImageClassifier-EfficientNet-Lite0/resolve/main/efficientnet_lite0_float32.tflite)
  — fast, lightweight classifier (~18.6 MB)
- [EfficientNet-Lite2 (Float32)](https://huggingface.co/litert-community/MediaPipe-ImageClassifier-EfficientNet-Lite2/resolve/main/efficientnet_lite2_float32.tflite)
  — higher-accuracy classifier (~24.3 MB)

![Image Classifier iOS Demo](imageclassifier.png?raw=true "Image Classifier iOS Demo")

Models are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with pinned SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `ImageClassifier/ImageClassifierApp.swift` — minimal `@main` SwiftUI entry
  point holding `@State` for the shared `ImageClassifierViewModel`
- `ImageClassifier/ImageClassifierView.swift` — SwiftUI interface (Gallery &
  Live Camera workspaces, `PhotosPicker` photo/video import, and Settings sheet)
  accepting an injectable `ImageClassifierViewModel`
- `ImageClassifier/ImageClassifierViewModel.swift` — `@Observable @MainActor`
  state container exposing awaitable operations (`loadClassifier()`,
  `configure(...)`, `classify(image:)`, `classifyVideo(at:)`) and live
  `AVCaptureSession` camera capture
- `ImageClassifier/ImageClassifierHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.ImageClassifier` off the main thread for `IMAGE`,
  `VIDEO`, and `LIVE_STREAM` modes

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon
  Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/image_classification/ios/ImageClassifier.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the
   local `ios-common` package.
3. Choose an iOS destination or **My Mac** (Apple Silicon) and press **Run**
   (`⌘R`). The **Download Models** build phase fetches and verifies both
   EfficientNet-Lite models on the first build.

### Building and testing from the command line

```bash
cd examples/image_classification/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project ImageClassifier.xcodeproj \
  -scheme ImageClassifier \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project ImageClassifier.xcodeproj \
  -scheme ImageClassifier \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro Max" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project ImageClassifier.xcodeproj \
  -scheme ImageClassifier \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
