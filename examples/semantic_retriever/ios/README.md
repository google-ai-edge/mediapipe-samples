# MediaPipe Tasks Semantic Retriever Apple Demo (iOS & macOS)

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ Apple Silicon) demonstrates on-device
**multimodal semantic retrieval** using the MediaPipe `MediaPipeTasksRetrieval` framework
(`SemanticRetriever`, `UniversalEmbedder`, and `SqliteVectorStore`) with
[EmbeddingGemma 2 (Text + Vision, 440M)](https://huggingface.co/litert-community/embeddinggemma-2-text-vision-440m-litert-lm):

- Indexes bundled sample photos (`images/*.jpg`), custom photos from **PhotosPicker**, and custom
  text notes into the same 768-dimensional on-device SQLite vector index.
- Searches photos and text notes by meaning with instant preset queries, live Top-K (`1`, `3`, `5`,
  `10`), and minimum similarity (`0.00`–`0.80`) filtering.
- Supports both **CPU** and **GPU (Metal)** accelerators with compiled Metal shader caching in the
  app `Caches` directory.

![Semantic Retriever iOS Demo](semanticretriever.png?raw=true "Semantic Retriever iOS Demo")

The model (~370 MB) is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with SHA-256 verification. Shared SwiftUI components and test
helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows the uniform 4-file SwiftUI + Swift 6 architecture designed for both standalone
execution and shared validation harnesses:

- `SemanticRetriever/SemanticRetrieverApp.swift` — minimal `@main` SwiftUI entry point
- `SemanticRetriever/SemanticRetrieverView.swift` — SwiftUI interface, PhotosPicker / Add Note /
  Library management sheets, and Settings sheet accepting an injectable
  `SemanticRetrieverViewModel`
- `SemanticRetriever/SemanticRetrieverViewModel.swift` — `@Observable @MainActor` state container
  exposing awaitable operations (`loadRetriever()`, `configure(...)`, `indexImage(...)`,
  `indexTextDocument(...)`, `indexBundledSamples()`, `deleteRecord(...)`, `clearIndex()`,
  `search(...)`)
- `SemanticRetriever/SemanticRetrieverHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksRetrieval.SemanticRetriever`, `UniversalEmbedder`, and `SqliteVectorStore` off the
  main thread

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon Mac running macOS 14.0+.

### Building from Xcode

1. Open `examples/semantic_retriever/ios/SemanticRetriever.xcodeproj` in Xcode.
2. Wait for Swift Package Manager to resolve `MediaPipeTasksRetrieval` and the local `ios-common`
   package.
3. Select either an iOS device/simulator or **My Mac** and press **Run** (`⌘R`). The **Download Models** build phase fetches and verifies
   `embeddinggemma-2-text-vision-440m.litertlm` on the first build.

### Building and testing from the command line

```bash
cd examples/semantic_retriever/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Run real-model XCTests natively on Apple Silicon macOS
xcodebuild test \
  -project SemanticRetriever.xcodeproj \
  -scheme SemanticRetriever \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project SemanticRetriever.xcodeproj \
  -scheme SemanticRetriever \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro Max" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project SemanticRetriever.xcodeproj \
  -scheme SemanticRetriever \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
