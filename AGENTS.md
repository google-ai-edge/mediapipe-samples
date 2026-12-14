# AGENTS.md — MediaPipe Samples

Guide for `google-ai-edge/mediapipe-samples`. External PRs: bug fixes only (`README.md`;
external new-sample PRs will likely be rejected). Maintainers adding samples follow Playbook A.

## 1. Repo Map & Naming

- `examples/<example_dir>/`: `android/`, `ios/`, `python/`, `js/`, `flutter/`, `raspberry_pi/`
- `android-common/` (`:ui`, `:testing`) & `android-validation/` (22-of-23 Android mega-app)
- `ios-common/` (`MediaPipeSampleCommon`) & `ios-validation/` (22-app iOS mega-app)
- `.github/workflows/` (5), `.github/scripts/` (helpers, `release_validate/`, `spec/`), `tutorials/`

**Tasks (22 MediaPipe Tasks + web-only `llm_inference/`):**
- Vision (11): `face_detector`, `face_landmarker`, `gesture_recognizer`, `hand_landmarker`,
  `holistic_landmarker`, `image_classification`, `image_embedder`,
  `image_segmentation` (`category_mask`, `confidence_mask`), `interactive_segmentation`,
  `object_detection`, `pose_landmarker`
- Audio (3): `audio_classifier`, `audio_transcriber`, `text_to_speech`
- Text (5): `language_detector`, `text_classification`, `text_embedder`, `text_proofreader`, `text_summarizer`
- Retrieval (2): `semantic_retriever`, `universal_embedder`; Decision (1): `decision_maker`
- Totals: 23 Android, 22 iOS/Python, 22 `flutter/` (`google/flutter-mediapipe` pointers),
  18 `js/` (`mediapipe-samples-web`; all except
  `audio_transcriber`, `text_to_speech`, `text_proofreader`, `text_summarizer`), 9 `raspberry_pi/`.

**`<example_dir>` vs. `<spec_task>`** (source: `samples` in `spec/<domain>/<spec_task>.json`):

| `<example_dir>` | `<spec_task>` |
|---|---|
| `object_detection` | `object_detector` |
| `image_classification` | `image_classifier` |
| `interactive_segmentation` | `interactive_segmenter` |
| `image_segmentation` | `image_segmenter` |
| `text_classification` | `text_classifier` |

Python exceptions: `audio_classifier` -> `audio_classification.py`, `image_segmentation` -> `image_segmentation.py`;
4 notebooks: `[MediaPipe_Python_Tasks]_{Face_Landmarker,Holistic_Landmarker,Language_Detector,Pose_Landmarker}.ipynb`.

## 2. Universal Invariants

1. **Apache 2.0 header** (`Copyright 2026 The MediaPipe Authors.`) on new source/build/script files.
2. **No committed binaries** (`*.tflite`, `*.task`, `*.litertlm`, `*.wav`, `*.xnnpack_cache`); SHA-256-verify downloads.
3. **No silent GPU -> CPU fallback**: surface errors (`GPU_EVIDENCE` & `unsupported` rely on it).
4. **Not thread-safe**: serialize Task init/inference/close off main thread
   (single-thread dispatcher on Android, `actor` on iOS, `with`/`.close()` on Python).
5. **Reuse real sample code in tests**: never reimplement tasks in tests or adapters.

## 3. Android

- **Versions & APIs**: Sync `android-common/gradle/libs.versions.toml` & `gradle-wrapper.properties`;
  live MediaPipe: `python3 .github/scripts/bump_mediapipe_version.py --resolve-latest`.
  Shared: `MediaPipeComponents.kt`, `LatencyRecorder.kt`, `EmbeddingMetrics.kt`.
- **Validation**: Compiles **22 of 23** apps (`category_mask` only; `confidence_mask` excluded).
  Runner: `android-validation/README.md`.
- **6 `android-validation` invariants**:
  1. Shared entries in all `gradle/libs.versions.toml` catalogs must match.
  2. `res/values*/` (`android-validation/build.gradle.kts`): `<string>` & `<style>` only;
     same-named `<style>` definitions must match (14 `AppTheme`, 9 task-specific).
  3. No custom `Application` (`android:name` on `<application>`).
  4. Catalog-only deps (`libs.*`, `project(":android-common:*")`) in `app/build.gradle.kts`.
  5. No conflicting relative `assets/` paths with different SHA-256.
  6. `app/download_*.gradle.kts`: `dest`/`destFile` parseable by `stub_android_models.py`,
     `onlyIf { !dest.exists() }`, SHA-256 check, `:app:verifyModels`
     (`audio_transcriber`: `VerifiedAssetDownload`; `text_to_speech`: `VerifiedTtsModelDownload`).
- **Exceptions**:
  - `semantic_retriever` & `universal_embedder`: exclude `litertlm-android` from `mediapipe-tasks-retrieval`,
    add `runtimeOnly(libs.litertlm.android)`, force `kotlin-stdlib`/`kotlin-reflect` on `*CompileClasspath`.
  - `largeHeap="true"`: `audio_transcriber`, `decision_maker`, `text_to_speech`.
  - OpenCL/Mali `<uses-native-library android:required="false" />`: `audio_transcriber`, `semantic_retriever`, `universal_embedder`.

## 4. iOS & macOS

- **SwiftPM**: `../../../ios-common` + `https://github.com/google-ai-edge/mediapipe`. All 22 samples pin
  `branch = master`; `ios-validation/generate_project.py` fails on URL/requirement mismatch
  (live `mediapipe` `master` no longer uses `.unsafeFlags`).
- **APIs**: `ios-common/README.md`, `MediaPipeComponents.swift`, `SampleModelLocator.swift`,
  `EmbeddingMetrics.swift`, `ios-validation/README.md`.
- **Hooks**: Minimal `*App.swift` (excluded by `generate_project.py`); models as `PBXFileReference`
  (`stub_ios_models.py`). ViewModel inits vary (`FaceLandmarkerViewModel`, `GestureRecognizerViewModel`,
  `ImageSegmenterViewModel` differ from `init(..., locator:autoLoad:)`) — check ViewModel + adapter first.
- **macOS**: `ios-common/Package.swift` targets `.macOS(.v15)` — keep `#if os(macOS)` / `#if canImport(UIKit)`.
  Extend `examples/<example_dir>/ios/*.xcodeproj`; never add `examples/<example_dir>/macos/`.

## 5. Python & Notebooks

- **Deps**: No per-sample `requirements.txt` except `audio_classifier/python/audio_classification_live_stream/`
  and `object_detection/python/object_detector_live_stream/`; validation pins `release_validate/constraints.txt`.
- **CLI**: Top-level `from huggingface_hub import hf_hub_download` (**no literal `https://huggingface.co/`**);
  `MODEL_REPO`/`MODEL_FILENAME` match `models[0]` in `spec/assets.json`; `run`/`main(argv=None)` return raw
  results; `--model` & `--delegate` required (`DELEGATES` in standard CLIs; `audio_transcriber.py` /
  `text_to_speech.py` take `--delegate` without `DELEGATES`); caches in `tempfile.gettempdir()`.
- **Notebooks**: New ones target `nbformat: 4`, `nbformat_minor: 0`, cleared outputs, `Python 3 (ipykernel)`,
  Apache 2.0 cell, Colab badge, `hf_hub_download` (don't churn existing). Not CI-tested.

## 6. Release Validation & Specs

Under `.github/scripts/release_validate/`:
- **Docs**: `README.md`, `spec/README.md` (18 `expect.type` schemas), `verify.py`.
- **Web (`mediapipe-samples-web`)**: Sparse-checkouts this dir without `examples/` (`spec.py export --platform web`,
  `verify_observations.py`); `spec/` edits affect Web (24 tasks).
- **Python 3.9**: Keep the 7 shared scripts (`spec.py`, `policy.py`, `verify.py`, `report.py`,
  `verify_observations.py`, `run_android.py`, `run_ios.py`) Python 3.9-compatible.
- **`self_test.py`**: Matrix/model/mode/`unsupported`/`GPU_EVIDENCE`/`expect.type` edits require updating
  `self_test.py` (fails loudly). Append to `unsupported` `"error"` lists; never crashes/wrong results.

## 7. Verification Commands

```bash
# Offline checks:
python3 .github/scripts/test_bump_mediapipe_version.py
python3 .github/scripts/test_detect_android_examples.py
python3 .github/scripts/release_validate/self_test.py
python3 .github/scripts/release_validate/spec.py check

# Android (-x preBuild skips multi-GB downloads):
./android-validation/gradlew -p android-validation :app:compileDebugKotlin -x preBuild --no-daemon
python3 .github/scripts/stub_android_models.py examples/<dir>/android
(cd examples/<dir>/android && ./gradlew :android-common:testing:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug)

# iOS (macOS; <simulator_name> from `xcrun simctl list devices available`):
swift test --package-path ios-common
python3 .github/scripts/stub_ios_models.py examples/<dir>/ios/<Sample>.xcodeproj
(cd examples/<dir>/ios && xcodebuild build -project <Sample>.xcodeproj -scheme <Sample> \
  -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO)
(cd examples/<dir>/ios && ./RunScripts/download_models.sh --verify && xcodebuild test \
  -project <Sample>.xcodeproj -scheme <Sample> \
  -destination "platform=iOS Simulator,name=<simulator_name>" CODE_SIGNING_ALLOWED=NO)
# --simulator auto-selects; OmniLab: --judge-xcresult or --judge-results-dir
python3 .github/scripts/release_validate/run_ios.py --build --simulator --tasks vision/object_detector --delegates cpu

# Python (<ver> from `bump_mediapipe_version.py --resolve-latest`):
python3 .github/scripts/release_validate/run_local.py --mediapipe mediapipe==<ver> --tasks vision/face_detector --cpu-only --small-models-only
```

## 8. CI, Blind Spots & Branching

- **Workflows**: `android_pr.yml`, `android_nightly.yml`, `ios_nightly.yml`,
  `scripts_and_validation_ci.yml`, `update-dependencies.yaml`.
- **PR CI blind spots** (run manually):
  - No PR CI for `examples/*/ios/**` or `examples/*/python/**`.
  - `scripts_and_validation_ci.yml` ignores `examples/**`.
  - `android_pr.yml` ignores `.github/scripts/release_validate/spec/**`.
- **Branching**: `main` tracks latest release; `release` stages pre-release fixes.
  **WARNING — Delete remote `origin/release` after promotion**, or automated jobs
  defaulting `--ref=auto` keep checking out stale `release` instead of `main`.

## 9. Playbooks

- **A. New Sample (maintainers):** Mirror same-domain samples (Sections 2–5); add `spec/assets.json`,
  task spec, `spec/index.json` (`"web"` + `js/README.md` if Web), adapters (`{android,ios}-validation/README.md`,
  `python_adapter.py`), `self_test.py` (`test_bump_mediapipe_version.py` if new artifact); verify (Section 7).
- **B. New Model/Mode:** Pin `spec/assets.json`, update task spec (1 test per `(model, mode)`), update
  downloads/UI/helpers (`MODEL_REPO`/`MODEL_FILENAME` & notebook if `models[0]` changed), map `"<modelId>"`
  in adapters, update `self_test.py`; verify (Section 7).
- **C. Modify Sample:** Check adapters & notebook parity; build `examples/image_segmentation/android/confidence_mask`
  separately for `android-common/`, MediaPipe version, or segmentation edits; verify (Section 7).
- **D. Release Promotion:** Stage on `release`; promote via `update-dependencies.yaml` (`merge_release_branch=true`)
  or `bump_mediapipe_version.py <ver> --all --verify-gmaven`; verify `android-validation` (`--refresh-dependencies`),
  build `confidence_mask`, run offline checks, **delete remote `origin/release`**.
