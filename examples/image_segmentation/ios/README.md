# MediaPipe Tasks Image Segmenter iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ on Apple Silicon)
performs on-device pixel-level image segmentation using the MediaPipe
`ImageSegmenter` task across **Gallery** (bundled samples, Photos
library images & videos) and **Camera** (real-time live stream), with a choice of five bundled models:

- [DeepLab V3](https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-DeepLab-V3/resolve/739202fd92e4a822ba439afe91bdf69254227d94/deeplab_v3.tflite)
  — 21 Pascal VOC scene classes (default)
- [Selfie Multiclass](https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Multiclass/resolve/c7b7e9e0f1e73c10a12114379077b5257e60c25c/selfie_multiclass_256x256.tflite)
  — 6 portrait classes (background, hair, body-skin, face-skin, clothes, others)
- [Hair Segmenter](https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Hair/resolve/636ae705ff62db7fcdb8af27b19abb8ffc168f34/hair_segmenter.tflite)
  — 2 classes (background, hair)
- [Selfie Square](https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Square/resolve/051d3732aad8fd018433520029e00ade7463aaea/selfie_segmenter.tflite)
  — 256×256 person vs. background
- [Selfie Landscape](https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Landscape/resolve/f04c07a5598479d0b03c796c0806329e9fab4082/selfie_segmenter_landscape.tflite)
  — 256×144 widescreen person vs. background

Supports **Overlay**, **Mask**, and **Confidence** heatmap display styles,
interactive per-class isolation/inspection from the Detected Classes legend,
Light & Dark Mode, and both **CPU** and **GPU (Metal)** delegates.

![Image Segmenter iOS Demo](imagesegmenter.png?raw=true "Image Segmenter iOS Demo")

Models are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `ImageSegmenter/ImageSegmenterApp.swift` — minimal `@main` SwiftUI entry point
- `ImageSegmenter/ImageSegmenterView.swift` — SwiftUI interface, Gallery/Camera
  workspaces, Detected Classes legend, and Settings sheet accepting an
  injectable `ImageSegmenterViewModel`
- `ImageSegmenter/ImageSegmenterViewModel.swift` — `@Observable @MainActor`
  state container exposing awaitable operations (`loadSegmenter()`,
  `configure(...)`, `segment(image:)`, `segmentVideoFrame(...)`,
  `segmentLiveStreamFrame(...)`)
- `ImageSegmenter/ImageSegmenterHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.ImageSegmenter` off the main thread across `IMAGE`,
  `VIDEO`, and `LIVE_STREAM` modes, plus a fast lookup-table RGBA mask renderer

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon
  Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/image_segmentation/ios/ImageSegmenter.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the
   local `ios-common` package.
3. Choose an iOS destination or **My Mac** (Apple Silicon) and press **Run**
   (`⌘R`). The **Download Models** build phase fetches and verifies all five
   model assets on the first build.

### Building and testing from the command line

```bash
cd examples/image_segmentation/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project ImageSegmenter.xcodeproj \
  -scheme ImageSegmenter \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project ImageSegmenter.xcodeproj \
  -scheme ImageSegmenter \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro Max" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project ImageSegmenter.xcodeproj \
  -scheme ImageSegmenter \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
