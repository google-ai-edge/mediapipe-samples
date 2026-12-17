# MediaPipe Sample Common (Apple)

Shared local Swift Package (`MediaPipeSampleCommon`) used across the modernized
MediaPipe Apple sample apps (iOS 18.0+ and macOS 14.0+ Apple Silicon, Swift 6).

## Products

- **`MediaPipeSampleUI`**:
  - `MediaPipeTheme.swift` — Adaptive Light/Dark MediaPipe teal palette
    (`#007F8B` / `#12B5CB`), vector `MediaPipeLogoMark`, elevated card styling,
    and adaptive glass pills (native Liquid Glass on iOS 26+, thin material on
    iOS 18 and macOS).
  - `MediaPipeHeader.swift` — Branded navigation title, compact live status /
    latency / delegate strip, consistent settings toolbar button, and
    cross-platform `.mediaPipeNavigationBar(...)` modifier.
  - `MediaPipeComponents.swift` — Reusable error banner with recovery action,
    telemetry metric tiles, capsule preset/mode chip bar, primary action button,
    labeled multiline input card, and grouped Settings sheet wrapper.
  - `MediaPipePlatform.swift` — Cross-platform clipboard, keyboard dismissal,
    privacy-settings deep links, `AVAudioApplication` microphone permission
    helpers, XCTest host detection (`isRunningUnitTests`), and
    `.mediaPipeSampleWindow(...)` scene sizing.
  - `SampleImageIO.swift` — Cross-platform CoreGraphics/ImageIO EXIF-upright
    decoding, downsampling, JPEG normalization, RGBA `CGImage` construction,
    and `Image(sampleCGImage:)`.
  - `MediaPipeCameraSupport.swift`, `MediaPipeCameraPreviewView.swift`,
    `MediaPipeVideoPlayerView.swift` — Cross-platform `AVCaptureSession`
    discovery (including external & Continuity Camera on macOS), rotation
    (`0°` macOS vs `90°` iOS), mirroring, `AVCaptureVideoPreviewLayer`, and
    looping `AVPlayerLayer` SwiftUI views.
  - `SampleModelLocator.swift` — Consistent model path resolver across
    standalone app bundles, developer Documents sideloading, unit tests, and
    multi-sample validation hosts (with 0-byte stub detection).
- **`MediaPipeSampleTesting`**:
  - `EmbeddingMetrics.swift` — Shared cosine similarity, L2 norm, and finiteness
    helpers for embedding tests.

## Running unit tests

```bash
swift test --package-path ios-common
```
