# MediaPipe Tasks Decision Maker iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ Apple Silicon) performs fast, structured, zero-shot on-device decision making using the
MediaPipe `DecisionMaker` task (`MediaPipeTasksDecision`) and
[EmbeddingGemma-2 270M](https://huggingface.co/litert-community/embeddinggemma-2-text-270m-litert-lm/resolve/main/embeddinggemma-2-text-270m.litertlm)
(`.litertlm`).

Supported decision workflows:

- **Triage (Multi-Question Schema)**: Evaluates Boolean, Choice, and Score questions together
  in a single `evaluateJson` forward pass (or individually via Settings) across three built-in
  scenarios: **Support Triage**, **Phishing Shield**, and **AI Guardrails**.
- **Boolean**: Evaluates binary yes/no predicates with calibrated `P(True)` and an interactive
  decision threshold slider.
- **Choice**: Classifies text across editable candidate categories with calibrated probability
  distributions.
- **Score**: Rates text along an editable ordered rubric scale with continuous expected scores
  and per-level probabilities.

![Decision Maker iOS Demo](decisionmaker.png?raw=true "Decision Maker iOS Demo")

The model is downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with pinned SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for both
standalone execution and shared validation harnesses:

- `DecisionMaker/DecisionMakerApp.swift` — minimal `@main` SwiftUI entry point
- `DecisionMaker/DecisionMakerView.swift` — SwiftUI interface, verdict cards, and Settings
  sheet accepting an injectable `DecisionMakerViewModel`
- `DecisionMaker/DecisionMakerViewModel.swift` — `@Observable @MainActor` state container
  exposing awaitable operations (`loadEngine()`, `configure(...)`, `evaluate()`,
  `evaluateTriage(...)`, `evaluateIndividual(...)`, `prewarmCurrentSchema()`)
- `DecisionMaker/DecisionMakerHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksDecision.DecisionMaker` off the main thread with strict CPU/GPU delegate
  handling

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon Mac
  running macOS 14.0+.

### Building from Xcode

1. Open `examples/decision_maker/ios/DecisionMaker.xcodeproj` in Xcode.
2. Select either **My Mac (arm64)** or an iOS device/simulator as the run destination.
3. Wait for Swift Package Manager to resolve `MediaPipeTasksDecision` and the local
   `ios-common` package.
4. Press **Run** (`⌘R`). The **Download Models** build phase fetches and verifies
   `embeddinggemma-2-text-270m.litertlm` on the first build.

### Building and testing from the command line

```bash
cd examples/decision_maker/ios

# Download and verify model SHA-256 checksum
./RunScripts/download_models.sh --verify

# Run real-model XCTests on macOS (Apple Silicon)
xcodebuild test \
  -project DecisionMaker.xcodeproj \
  -scheme DecisionMaker \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Build for macOS arm64 (CI check)
xcodebuild build \
  -project DecisionMaker.xcodeproj \
  -scheme DecisionMaker \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project DecisionMaker.xcodeproj \
  -scheme DecisionMaker \
  -destination "platform=iOS Simulator,name=iPhone Air" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project DecisionMaker.xcodeproj \
  -scheme DecisionMaker \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
