# MediaPipe Tasks Text-to-Speech iOS & macOS Demo

### Overview

This multiplatform SwiftUI app (iOS 18.0+ and macOS 14.0+ Apple Silicon) synthesizes natural speech entirely on-device using the MediaPipe
`TextToSpeech` task (`MediaPipeTasksAudio`), supporting both **unary** and
**clause-by-clause streaming** synthesis with live waveform visualization,
one-tap audio playback, language & voice selection, speaking-rate control, and
real-time audio telemetry (duration, latency, RTF, TTFA, sample rate, RMS, peak,
and chunk count).

Supported LiteRT-LM models (bundled automatically via `RunScripts/download_models.sh`):

- [Kokoro 82M (CPU)](https://huggingface.co/litert-community/Kokoro-82M/resolve/main/kokoro_int8_fp16.litertlm)
  (`kokoro_int8_fp16.litertlm`, 54 multilingual voices, 24 kHz, CPU & Metal GPU) — default
- [Kokoro 82M (GPU)](https://huggingface.co/litert-community/Kokoro-82M/resolve/main/kokoro_int8_gpu_fp16.litertlm)
  (`kokoro_int8_gpu_fp16.litertlm`, 54 multilingual voices, 24 kHz, FP16 vocoder tuned for Metal GPU)
- [PocketTTS EN](https://huggingface.co/litert-community/pocket-tts/resolve/main/pocket_tts_en_int8.litertlm)
  (`pocket_tts_en_int8.litertlm`, 14 English voices, 24 kHz, CPU)
- [Phonon 31M EN](https://huggingface.co/litert-community/phonon-31m-en/resolve/main/phonon_int8.litertlm)
  (`phonon_int8.litertlm`, 5 compact voices, 24 kHz, CPU)

![Text to Speech iOS Demo](texttospeech.png?raw=true "Text to Speech iOS Demo")

Models are downloaded automatically during the Xcode build via
`RunScripts/download_models.sh` with pinned SHA-256 verification. Shared SwiftUI
components and test helpers live in [`ios-common/`](../../../ios-common).

## Architecture

The sample follows a uniform 4-file SwiftUI + Swift 6 architecture designed for
both standalone execution and shared validation harnesses:

- `TextToSpeech/TextToSpeechApp.swift` — minimal `@main` SwiftUI entry point
- `TextToSpeech/TextToSpeechView.swift` — SwiftUI interface, waveform hero card,
  and Settings sheet accepting an injectable `TextToSpeechViewModel`
- `TextToSpeech/TextToSpeechViewModel.swift` — `@Observable @MainActor` state
  container managing `AVAudioEngine` playback and exposing awaitable operations
  (`loadEngine()`, `configure(...)`, `synthesize(playAudio:)`,
  `synthesizeStreaming(playAudio:)`)
- `TextToSpeech/TextToSpeechHelper.swift` — Swift `actor` wrapping
  `MediaPipeTasksAudio.TextToSpeech` off the main thread with structured audio
  metrics and 16-bit PCM WAV encoding

## Build and run

### Prerequisites

- **Xcode 27 or newer** (Swift 6.4, which the MediaPipe Tasks frameworks are
  built with; iOS 18.0+ and macOS 14.0+ Apple Silicon deployment targets).
- An iPhone/iPad running iOS 18.0+, an iOS 18+ Simulator, or an Apple Silicon Mac
  running macOS 14.0+.

### Building from Xcode

1. Open `examples/text_to_speech/ios/TextToSpeech.xcodeproj` in Xcode.
2. Select either **My Mac (arm64)** or an iOS device/simulator as the run
   destination.
3. Wait for Swift Package Manager to resolve `MediaPipeTasksAudio` and the local
   `ios-common` package.
4. Press **Run** (`⌘R`). The **Download Models** build phase fetches and
   verifies all four LiteRT-LM model assets on the first build.

### Building and testing from the command line

```bash
cd examples/text_to_speech/ios

# Download and verify model SHA-256 checksums
./RunScripts/download_models.sh --verify

# Run real-model XCTests on macOS (Apple Silicon)
xcodebuild test \
  -project TextToSpeech.xcodeproj \
  -scheme TextToSpeech \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Build for macOS arm64 (CI check)
xcodebuild build \
  -project TextToSpeech.xcodeproj \
  -scheme TextToSpeech \
  -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO

# Run real-model XCTests on an iOS Simulator
xcodebuild test \
  -project TextToSpeech.xcodeproj \
  -scheme TextToSpeech \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  CODE_SIGNING_ALLOWED=NO

# Build for generic iOS device (CI check)
xcodebuild build \
  -project TextToSpeech.xcodeproj \
  -scheme TextToSpeech \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO
```
