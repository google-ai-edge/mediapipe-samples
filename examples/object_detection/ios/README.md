# MediaPipe Tasks Object Detector iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ on Apple Silicon)
detects and localizes common objects on-device across photos, videos, and a
live camera feed using the MediaPipe `ObjectDetector` vision task, with a
choice of five bundled models:

- [EfficientDet-Lite0 (FP32)](https://huggingface.co/litert-community/MediaPipe-ObjectDetector-EfficientDet-Lite0/resolve/main/efficientdet_lite0_float32.tflite)
  (default, CPU & Metal GPU)
- [EfficientDet-Lite0 (Int8)](https://huggingface.co/litert-community/MediaPipe-ObjectDetector-EfficientDet-Lite0/resolve/main/efficientdet_lite0_int8.tflite)
  (quantized, CPU & Metal GPU)
- [EfficientDet-Lite2 (FP32)](https://huggingface.co/litert-community/MediaPipe-ObjectDetector-EfficientDet-Lite2/resolve/main/efficientdet_lite2_float32.tflite)
  (higher accuracy, CPU & Metal GPU)
- [SSD MobileNet V2 (FP32)](https://huggingface.co/litert-community/MediaPipe-ObjectDetector-SSD-MobileNet-V2/resolve/main/ssd_mobilenet_v2_float32.tflite)
  (CPU & Metal GPU)
- [SSD MobileNet V2 (FP16)](https://huggingface.co/litert-community/MediaPipe-ObjectDetector-SSD-MobileNet-V2/resolve/main/ssd_mobilenet_v2_float16.tflite)
  (half-precision, CPU & Metal GPU)

![Object Detector iOS Demo](objectdetector.png?raw=true "Object Detector iOS Demo")

Models are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Features

- **Gallery Mode (default)**: Instantly runs on-device detection across four
  curated bundled sample photos (`Couple & Dog`, `Cat & Dog`, `Dinner Table`,
  `Pets Studio`) or any photo/video chosen via `PhotosPicker`, drawing
  color-coded SwiftUI `Canvas` bounding boxes and floating confidence pills.
- **Live Camera Mode**: Native `AVCaptureSession` feed running
  `VisionRunningMode.liveStream` with real-time bounding box overlays and
  camera switching on iPhone/iPad (front/back) and macOS (built-in, external,
  or Continuity Camera), with a clean `ContentUnavailableView` fallback on
  iOS Simulator.
- **Model & Hardware Settings**: Switch between all five models, toggle CPU /
  Metal GPU acceleration for every model, quantized `int8` included, and
  tune confidence threshold and max results with immediate re-detection.

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `ObjectDetector/ObjectDetectorApp.swift` — minimal `@main` SwiftUI entry point
- `ObjectDetector/ObjectDetectorView.swift` — SwiftUI interface, `Canvas`
  bounding box overlay, `PhotosPicker`, live camera preview, and Settings sheet
- `ObjectDetector/ObjectDetectorViewModel.swift` — `@Observable @MainActor`
  state container exposing awaitable operations (`loadDetector()`,
  `configure(...)`, `detect(image:)`, `detect(videoURL:)`,
  `detectBundledSample()`)
- `ObjectDetector/ObjectDetectorHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksVision.ObjectDetector` across `.image`, `.video`, and
  `.liveStream` modes off the main thread

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon
  Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/object_detection/ios/ObjectDetector.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksVision` and the
   local `ios-common` package.
3. Choose an iOS destination or **My Mac** (Apple Silicon) and press **Run**
   (`⌘R`). The **Download Models** build phase fetches and verifies all five
   model assets on the first build.

### Building and testing from the command line

```bash
cd examples/object_detection/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project ObjectDetector.xcodeproj \
  -scheme ObjectDetector \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project ObjectDetector.xcodeproj \
  -scheme ObjectDetector \
  -destination "platform=iOS Simulator,name=iPhone 16e" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project ObjectDetector.xcodeproj \
  -scheme ObjectDetector \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
