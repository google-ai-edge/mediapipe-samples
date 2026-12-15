# AGENTS.md — MediaPipe Samples Engineering Guide

This guide helps coding agents build, modify, and maintain sample apps, Colab notebooks, shared libraries, CI workflows, and cross-platform release validation in `google-ai-edge/mediapipe-samples`.

> **Contribution note (`README.md`):** External pull requests are primarily for bug fixes; new sample/demo additions should follow the full cross-platform conventions and validation checklists below.

---

## 1. Repository Layout

| Path | Purpose |
|---|---|
| `examples/<task>/` | Sample apps organized by task, then platform (`android/`, `ios/`, `python/`, `js/`, `raspberry_pi/`). |
| `android-common/` | Shared Gradle library modules (`:ui` and `:testing`) included by every Android sample and `android-validation/`. |
| `android-validation/` | Single Android mega-app compiling all 22 Android tasks in place to execute the shared release validation spec on-device. See `android-validation/README.md`. |
| `ios-common/` | Shared local Swift Package (`MediaPipeSampleCommon`) providing `MediaPipeSampleUI` and `MediaPipeSampleTesting`. See `ios-common/README.md`. |
| `ios-validation/` | Generated iOS mega-app compiling all 22 iOS tasks in place for release validation. See `ios-validation/README.md`. |
| `.github/workflows/` | 5 GitHub Actions workflows (`android_pr.yml`, `android_nightly.yml`, `ios_nightly.yml`, `scripts_and_validation_ci.yml`, `update-dependencies.yaml`). |
| `.github/scripts/` | CI discovery/stubbing/version-bump helpers and the cross-platform `release_validate/` framework + JSON `spec/`. See `.github/scripts/release_validate/README.md` and `spec/README.md`. |
| `tutorials/` | Legacy standalone tutorials (`background_segmenter/`, `gesture_recognizer/`, `object_detection/`). |

### Task Inventory (`examples/`)

There are **22 cross-platform MediaPipe Tasks** (Jetpack Compose Android + SwiftUI/Swift 6 iOS + CLI/notebook Python) plus 1 legacy web-only directory (`llm_inference/`):

| Domain | Tasks | Notes |
|---|---|---|
| **Vision (11)** | `face_detector`, `face_landmarker`, `gesture_recognizer`, `hand_landmarker`, `holistic_landmarker`, `image_classification`, `image_embedder`, `image_segmentation`, `interactive_segmentation`, `object_detection`, `pose_landmarker` | `image_segmentation` has **two** Android projects: `android/category_mask` and `android/confidence_mask` (total **23** Android projects, **22** iOS projects). |
| **Audio (3)** | `audio_classifier`, `audio_transcriber`, `text_to_speech` | `audio_classifier` also has `js/` pointer and `raspberry_pi/`. |
| **Text (5)** | `language_detector`, `text_classification`, `text_embedder`, `text_proofreader`, `text_summarizer` | `text_classification` also has `raspberry_pi/`. |
| **Retrieval (2)** | `semantic_retriever`, `universal_embedder` | Both use `com.google.mediapipe:tasks-retrieval`. |
| **Decision (1)** | `decision_maker` | Uses `com.google.mediapipe:tasks-decision`. |
| **Legacy / Web-only** | `llm_inference` | Contains JS/TS/NodeJS apps only; not part of `release_validate/`. |

- **Web (`examples/*/js/` & `release_validate/spec/`)**: For MediaPipe Tasks, `examples/<task>/js/` contains only a `README.md` linking to [`google-ai-edge/mediapipe-samples-web`](https://github.com/google-ai-edge/mediapipe-samples-web/) and the hosted demo (web sample source code lives in that separate repo). **However, Web's release-validation test case specs live here** in `.github/scripts/release_validate/spec/` (including 2 web-only tasks: `decision/id_photo` and `decision/dino_game`) and are exported/judged directly by `mediapipe-samples-web` — see Section 6.
- **Raspberry Pi (`examples/*/raspberry_pi/`)**: Present on 9 tasks (`audio_classifier`, `face_detector`, `face_landmarker`, `gesture_recognizer`, `hand_landmarker`, `image_classification`, `object_detection`, `pose_landmarker`, `text_classification`). Standalone legacy Python/OpenCV scripts; not part of `release_validate/`.

---

## 2. Universal Rules & Fast Verification

1. **License headers**: Include the Apache 2.0 header (`Copyright 2026 The MediaPipe Authors.`) on all new source, build, and script files using the file's comment syntax (`/* ... */`, `//`, `#`, `<!-- ... -->`).
2. **Never commit model or media binaries**: `*.tflite`, `*.task`, `*.litertlm`, `*.wav`, and `*.xnnpack_cache` are git-ignored. Always download models with SHA-256 verification (`app/download_*.gradle.kts` on Android, `RunScripts/download_models.sh` on iOS, `huggingface_hub.hf_hub_download` on Python).
3. **Never silently fall back from GPU to CPU**: When a user or validation case explicitly requests `GPU`, surface the MediaPipe error (optionally offering a one-tap "Use CPU" recovery button in the UI). Release validation relies on native GPU delegate log evidence (`GPU_EVIDENCE`) and explicit `UNSUPPORTED` error matching.
4. **Tests must reuse real sample code — never reimplement the task**:
   - **Android**: `*HelperTest` exercises `<Task>Helper`; `*UiTest` drives `MainActivity`; `android-validation` compiles the sample's real `app/src/main` sources + adapter in the same Kotlin module and launches the real `MainActivity` + `<Task>ViewModel`.
   - **iOS**: `<Sample>Tests` exercises `<Sample>Helper` and `<Sample>ViewModel`; `ios-validation` compiles `<Sample>/*.swift` (minus `*App.swift`) + adapter into a `Sample<Task>` static library and presents the real `<Sample>View` + `<Sample>ViewModel`.
   - **Python**: `release_validate/worker.py` imports the actual `examples/<task>/python/<script>.py` module and calls `sample.main(argv)` directly in a fresh subprocess.
   - **Web**: [`google-ai-edge/mediapipe-samples-web`](https://github.com/google-ai-edge/mediapipe-samples-web/) exports cases from this repo's `spec/` via `spec.py export --platform web`, drives its real web app UI with Playwright, and judges the resulting `observations.json` with this repo's `verify_observations.py`.
5. **Always run the fast offline checks** before opening a PR if you touched scripts, specs, adapters, or sample options/models/CLI flags:

```bash
python3 .github/scripts/test_bump_mediapipe_version.py
python3 .github/scripts/test_detect_android_examples.py
python3 .github/scripts/release_validate/self_test.py
python3 .github/scripts/release_validate/spec.py check
```

---

## 3. Android Samples (`examples/*/android/`, `android-common/`, `android-validation/`)

### Toolchain & Version Baseline
Keep versions synchronized with `android-common/gradle/libs.versions.toml` and existing sample `gradle/libs.versions.toml` catalogs:
- **JDK**: 17 or 21 to run Gradle (CI uses Temurin JDK 17); bytecode target is `JavaVersion.VERSION_11` / `JvmTarget.JVM_11`.
- **Gradle Wrapper**: `8.14.3` across all 23 samples and `android-validation/`.
- **AGP / Kotlin / SDK**: AGP `8.13.2`, Kotlin `2.2.20` (`kotlin-compose`), `compileSdk = 36`, `targetSdk = 36`, `minSdk = 28`, Compose BOM `2026.05.00`, `coreKtx = 1.18.0`, `lifecycle = 2.10.0`, `activityCompose = 1.12.4`, `coroutines = 1.11.0`, `junit = 4.13.2`, `androidxTestExtJunit = 1.3.0`, `androidxTestCore = 1.7.0`, `androidxTestRunner = 1.7.0`, `espresso = 3.7.0`.
- **MediaPipe Tasks**: Pinned per sample in `gradle/libs.versions.toml` (`mediapipeTasksVision`, `mediapipeTasksText`, `mediapipeTasksAudio`, `mediapipeTasksRetrieval`, `mediapipeTasksDecision`). Check the current latest live version via `python3 .github/scripts/bump_mediapipe_version.py --resolve-latest`.

### Shared Modules (`android-common/`)
Reference files: `android-common/ui/src/main/java/com/google/mediapipe/examples/common/ui/{Theme.kt,MediaPipeComponents.kt}` and `android-common/testing/src/main/java/com/google/mediapipe/examples/common/testing/{LatencyRecorder.kt,EmbeddingMetrics.kt}`.
- **`:android-common:ui`** (`com.google.mediapipe.examples.common.ui`, re-exports Compose UI & Material 3 via `api(...)`):
  - `MediaPipeTheme(darkTheme: Boolean = isSystemInDarkTheme(), dynamicColor: Boolean = false, content: @Composable () -> Unit)`
  - `MediaPipeTopBar(title: String, subtitle: String? = null, onSettingsClick: (() -> Unit)? = null, settingsContentDescription: String = ..., actions: @Composable RowScope.() -> Unit = {})` — tags `top_bar_subtitle`, `settings_button`
  - `StatusErrorBanner(message: String, modifier: Modifier = Modifier, actionLabel: String? = null, onAction: (() -> Unit)? = null)` — tag `error_banner`
  - `MetadataBadge(label: String, value: String, modifier: Modifier = Modifier)`
  - `SegmentedOptionRow(label: String, options: List<String>, selectedIndex: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true)` — tag `option_${label}_$option`
  - Shared vector drawables (`ic_media_pipe`, `ic_tune`, `ic_error_outline`, `ic_close`, `ic_swap_vert`).
- **`:android-common:testing`** (`com.google.mediapipe.examples.common.testing`):
  - `LatencyRecorder(suiteName)`: `putMetadata(key: String, value: String)`, `record(metricName: String, durationMs: Double)`, `inline fun <T> measure(metricName: String, block: () -> T): T`, `summarize()`, `flush(context: Context)` — logs `LATENCY_REPORT <suite>: <json>` under tag `LatencyRecorder` (parsed by `.github/scripts/extract_latency_reports.py`) and writes `<externalFilesDir>/latency_reports/<suite>.json`.
  - `EmbeddingMetrics`: `cosineSimilarity(a, b)`, `l2Norm(v)`, `assertSimilarityClose(expected, actual, tolerance = 0.02, label)`, `assertInRange(actual, min, max, label)`.

### Standard Android Sample Structure
When scaffolding a new Android sample, copy `settings.gradle.kts`, `build.gradle.kts`, `gradle/libs.versions.toml`, and `res/values*/themes.xml` verbatim from a reference sample in the same domain (e.g. `examples/language_detector/android/` or `examples/object_detection/android/`). Every sample follows the same layout:
- `settings.gradle.kts`: `FAIL_ON_PROJECT_REPOS`, repositories `mavenLocal()`, `google()`, `mavenCentral()`, includes `:app`, `:android-common:ui`, `:android-common:testing`.
- `gradle/libs.versions.toml`: exact version catalog keys (`[versions]`, `[libraries]`, `[plugins]`) matching all other samples (`mediapipe-tasks-{vision,text,audio,retrieval,decision}`, `androidx-*`, `kotlinx-coroutines-android`, `android-application`, `android-library`, `kotlin-android`, `kotlin-compose`).
- `app/build.gradle.kts`:
  - `namespace` and `applicationId` = `"com.google.mediapipe.examples.<pkg>"` (no underscores, e.g. `languagedetector`).
  - `androidResources { noCompress += listOf("tflite", "task", "litertlm") }` (plus `"wav"` if used).
  - `testOptions { animationsDisabled = true }`.
  - Sets `extra["ASSET_DIR"] = "$projectDir/src/main/assets"` and applies `download_model.gradle.kts` (or `download_models.gradle.kts` / `download_tasks.gradle.kts`).
  - Note: `semantic_retriever` excludes `litertlm-android` from `mediapipe-tasks-retrieval` and forces `kotlin-stdlib` / `kotlin-reflect` to match Kotlin `2.2.20` on `*CompileClasspath` because `litertlm-android` pulls a newer stdlib.
- `app/download_*.gradle.kts`:
  - Uses `data class VerifiedModelDownload(val url: String, val destFile: File, val sha256: String)` with `destFile = file("$assetDir/<filename>")`, atomic `.tmp` download + SHA-256 verification (`onlyIf { !spec.destFile.exists() }`), wired onto `tasks.named("preBuild")`, plus `:app:verifyModels` (which rejects missing/0-byte stub files and checks SHA-256).
- `res/values*/themes.xml` (must match identically across all samples):
  - `res/values/themes.xml`: `<style name="AppTheme" parent="android:Theme.Material.Light.NoActionBar" />`
  - `res/values-night/themes.xml`: `<style name="AppTheme" parent="android:Theme.Material.NoActionBar" />`
- **4-file Kotlin architecture** under `app/src/main/java/com/google/mediapipe/examples/<pkg>/`:
  1. `MainActivity.kt` — `ComponentActivity`, `enableEdgeToEdge()`, wraps content in `MediaPipeTheme`, obtains ViewModel via `viewModel(factory = ...)`, collects `StateFlow` via `collectAsStateWithLifecycle()`.
  2. `<Task>ViewModel.kt` — runs `<Task>Helper` on a serialized single-thread background executor (`Executors.newSingleThreadExecutor().asCoroutineDispatcher()`), exposes `StateFlow<*UiState>`, cancels stale jobs, closes the helper in `onCleared()`, and accepts optional initial delegate/model constructor parameters (`initialModel`, `initialDelegate`, etc.) so `android-validation` can precreate it on the target delegate without eager init on the wrong delegate.
  3. `<Task>Helper.kt` — wraps the MediaPipe Task API, records `setupDurationMs` and inference timing, and surfaces errors explicitly without silent GPU→CPU fallback.
  4. `<Task>Screen.kt` — stateless Material 3 Compose UI using `:android-common:ui` components and stable `Modifier.testTag(...)` tags (`"settings_sheet"`, `"settings_done_button"`, `"input_text"`, `"result_card"`, `"preset_<id>"`, `"tab_camera"`, `"tab_gallery"`, `"try_sample_button"`, etc.).
  - Audio tasks may include 1–2 small domain helpers (`AudioClipDecoder.kt`, `AudioCaptureEngine.kt`, `WavAudioLoader.kt`, `TtsAudioPlayer.kt`).
- **Large / LiteRT-LM GPU samples** (`audio_transcriber`, `semantic_retriever`, `universal_embedder`): declare `<uses-native-library android:name="libOpenCL*.so" android:required="false" />` and `libGLES_mali.so` in `AndroidManifest.xml`; `audio_transcriber` and `decision_maker` also set `android:largeHeap="true"`.

### How Android Sample Tests Work (3 Layers)
1. **Pure JVM unit tests (`app/src/test/java/<pkg>/*Test.kt`)**:
   - JUnit 4 tests for pure Kotlin helpers (e.g. `AudioClipDecoderTest.kt`) with no Android/MediaPipe runtime. Run in PR CI without real models.
2. **Instrumented helper tests (`app/src/androidTest/java/<pkg>/*HelperTest.kt`)**:
   - `@RunWith(AndroidJUnit4::class)`. Directly instantiates `<Task>Helper` with `ApplicationProvider.getApplicationContext<Context>()` (app context loads bundled models from `app/src/main/assets/`). Loads test-only fixtures from `app/src/androidTest/assets/` via `InstrumentationRegistry.getInstrumentation().context.assets.open(...)`.
   - Uses `LatencyRecorder` (`putMetadata`, `measure("model_load_ms")`, `measure("<op>_ms")`, `flush(context)`) and `EmbeddingMetrics`. For `LIVE_STREAM`, uses `CountDownLatch` + `AtomicReference`. Cleans up helper/bitmaps in `finally`.
3. **Compose UI instrumented tests (`app/src/androidTest/java/<pkg>/*UiTest.kt`)**:
   - `@RunWith(AndroidJUnit4::class)` with `@get:Rule val composeRule = createAndroidComposeRule<MainActivity>()` (`androidx.compose.ui.test.junit4.v2.createAndroidComposeRule`).
   - Drives the real `MainActivity` via stable `testTag(...)` selectors (`"top_bar_subtitle"`, `"settings_button"`, `"option_Model_<name>"`, `"option_Delegate_GPU"`, `"error_banner"`, etc.) and `composeRule.waitUntil(timeoutMillis = 20_000L) { ... }`. Verifies inference, stale-result clearing on input edit, presets, and model/option switching.

### How `android-validation/` Compiles & Reuses Real Samples In Place
`android-validation/` compiles all 22 Android samples in place into one APK without copying source files:
- **Discovery (`android-validation/settings.gradle.kts`)**: Reads `spec/index.json` + `spec/<domain>/<task>.json`, maps `task["task"]` → `task["samples"]["android"]`, reads `namespace` from `app/build.gradle.kts`, and creates subproject `:samples:<task>`.
- **Single-module compilation (`android-validation/build.gradle.kts`)**: Compiles `examples/<sample>/android/app/src/main/{java,kotlin}`, generated resource aliases (`SampleResources.kt`), and `android-validation/adapters/<task>/` into the **same Kotlin module (`:samples:<task>`)**. Adapters therefore directly import and drive the sample's real `MainActivity`, `<Task>ViewModel`, `<Task>UiState`, `<Task>Helper`, and `internal` enums/helpers.
- **Adapter contract (`com.google.mediapipe.examples.validation.runner` — see `android-validation/runner/.../{ValidationCase.kt,SampleSession.kt}`)**:
  - Place at `android-validation/adapters/<task>/<PascalTask>Adapter.kt` in `package com.google.mediapipe.examples.validation.adapters` with a zero-arg constructor (`CaseRunner` loads `...adapters.<PascalTask>Adapter` by reflection).
  - Implement `TaskAdapter`:
    ```kotlin
    interface TaskAdapter {
        fun prepareActivity(case: ValidationCase, activity: ComponentActivity) = Unit
        fun run(case: ValidationCase, sample: SampleSession): List<Run>
    }
    ```
  - **Eager-init ViewModels**: Override `prepareActivity(case, activity)` and call `precreateViewModel<T>(activity) { ... }` before `Activity.onCreate()` so `MainActivity`'s `viewModel(factory = ...)` receives the ViewModel preconfigured on `case.delegate` / `case.modelId` (avoiding mid-process GPU teardown crashes and spurious startup GPU logs).
  - **`ValidationCase` / `Step` / `Options`**:
    - `case.id`, `case.task`, `case.modelId`, `case.modelAsset`, `case.mode`, `case.delegate` (`"CPU"` / `"GPU"`), `case.options`, `case.steps`.
    - `step.key`, `step.has(name)`, `step.string(name)` (use `step.string("text")`, not `step.text`).
    - `case.options`: `has(name)`, `string(name)`, `boolean(name)`, `int(name)`, `float(name)`, `fixed(name, valueOfSample)`, `unread(): Set<String>`.
  - **`SampleSession` helpers**: `viewModel(Class<T>)`, `onMain {}`, `await(state: StateFlow<S>, what: String, timeoutMs: Long = 180_000L) { done }`, `beforeDelegateSwitch()` (logs `=== VALIDATION_DELEGATE_SWITCH ===`), `usesModelAsset(assetPath)` (**required** — SHA-256-verified against spec), `inputFile(asset)`, `inputUri(asset)`, `inputVideoUri(imageAsset)` (encodes still image to 3-frame H.264/VP9 video for real `VIDEO` mode), `assetFile(assetName)`.
  - **Validation helpers**: `Run(step.key, json(...))`, `json(vararg Pair<String, Any?>)` (converts Kotlin `List`s automatically), `jsonArray(Iterable<Any?>)`, `requireApplied(setting, wanted, actual)`, `SampleError(msg)` (sample-reported error → `result["error"]`), `RunnerError(msg)` (harness bug → `result["runnerError"]`).
  - `CaseRunner` enforces: every `case.options` key is read (`case.options.unread().isEmpty()`), returned `Run` keys match `case.steps.map { it.key }`, and `session.usesModelAsset(...)` was called.

### Critical `android-validation/` Build Invariants
Violating any of these breaks the mega-app build in PR CI:
1. **Identical version catalogs**: `android-validation/settings.gradle.kts` merges every sample's `gradle/libs.versions.toml` with `android-common/gradle/libs.versions.toml`. **Any mismatch** in a shared version, library, or plugin entry between any two samples fails the build.
2. **Restricted `res/values*/` XML tags**: Only `<string>` and `<style>` elements are supported by the resource prefixer (no `<color>`, `<dimen>`, `<string-array>`, etc.). Shared `<style>` names (`AppTheme`) must have identical definitions across all samples.
3. **No custom `Application` class**: Do not set `android:name` on `<application>` in a sample's `AndroidManifest.xml`.
4. **Catalog-only dependencies in `app/build.gradle.kts`**: `sampleDependencies()` parses `dependencies { ... }` by regex and only allows `libs.*` aliases (with optional `platform(...)` / `exclude(...)`), `project(":android-common:*")`, and test configs. Never use raw `"group:artifact:version"` strings.
5. **No conflicting asset paths**: `prepareSampleAssets` symlinks every sample's `assets/` into the mega-app and fails if two samples bundle different contents (different SHA-256) under the same relative asset filename.
6. **Keep `stub_android_models.py` compatibility**: Keep `dest` / `destFile` expressions parseable in `app/download_*.gradle.kts` and guard download tasks with `onlyIf { !spec.destFile.exists() }`.

### Android Build & Test Commands

```bash
# Fast compile check of ALL 22 samples + adapters WITHOUT downloading models (pass -x preBuild!):
./android-validation/gradlew -p android-validation :app:compileDebugKotlin -x preBuild --no-daemon --stacktrace

# Build & unit-test a single Android sample without downloading real models (matches android_pr.yml):
python3 .github/scripts/stub_android_models.py examples/<task>/android
(cd examples/<task>/android && ./gradlew :android-common:testing:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug --no-daemon --stacktrace)

# Verify real models (rejects 0-byte stubs) and run instrumented tests on device/emulator:
(cd examples/<task>/android && ./gradlew :app:verifyModels :app:connectedDebugAndroidTest)

# Build validation mega-app APK for a subset of tasks:
(cd android-validation && ./gradlew :app:assembleDebug -Ptasks=object_detector,text_classifier)

# Run host-driven Android release validation on a connected device:
python3 .github/scripts/release_validate/run_android.py --build --tasks vision/object_detector --delegates cpu
```

> **macOS local env tip:** If `java` or Android SDK aren't on default `PATH`, set `JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"` and `ANDROID_HOME="$HOME/Library/Android/sdk"`. Always pass `-x preBuild` for compile-only Gradle checks to avoid multi-GB model downloads.

---

## 4. iOS Samples (`examples/*/ios/`, `ios-common/`, `ios-validation/`)

### Toolchain & SwiftPM Rules
- **Xcode / Swift / OS**: Xcode 27+ (matching prebuilt MediaPipe Tasks XCFrameworks), Swift 6 (`SWIFT_VERSION = 6.0`), `IPHONEOS_DEPLOYMENT_TARGET = 18.0` (macOS 15+ for `ios-common` SwiftPM tests).
- **Pure Swift Package Manager** (no CocoaPods):
  - Local package: `../../../ios-common` (`MediaPipeSampleCommon`).
  - Remote package: `https://github.com/google-ai-edge/mediapipe` pinned to **`branch = master`**.
  - **Critical SwiftPM gotcha**: `MediaPipeTasksCommon` uses `.unsafeFlags(["-Xlinker", "-all_load"])` to retain C++ calculator registrations. SwiftPM rejects `.unsafeFlags` on semver-versioned remote packages, so `project.pbxproj` **must** reference a `branch`, commit `revision`, or local path — never a semver version rule. All 22 samples must agree on the `mediapipe` package requirement (`generate_project.py` enforces this).

### Shared Package (`ios-common/`)
Reference files: `ios-common/Sources/MediaPipeSampleUI/{MediaPipeTheme.swift,MediaPipeHeader.swift,MediaPipeComponents.swift,SampleModelLocator.swift}` and `ios-common/Sources/MediaPipeSampleTesting/EmbeddingMetrics.swift`.
- **`MediaPipeSampleUI`**:
  - `MediaPipePalette` (`tealPrimary`, `tealContainer`, `brandGradient`, `cardBackground`, `cardStroke`, `recessedSurface`, `statusError`), `MediaPipeLogoMark`, `.mediaPipeCard(cornerRadius:isHighlighted:)`, `.mediaPipeGlassPill()`.
  - `MediaPipeNavigationTitle(title: String, subtitle: String? = nil)` (`top_bar_subtitle`)
  - `MediaPipeStatusStrip(status: Status, delegateLabel: String, latencyMs: Double? = nil)` where `Status` is `.loading(String) | .ready(String) | .failed(String)` (`status_latency_pill`, `status_delegate_pill`)
  - `MediaPipeSettingsButton(action: @escaping () -> Void)` (`settings_button`)
  - `MediaPipeErrorBanner(message: String, actionLabel: String? = nil, onAction: (() -> Void)? = nil)` (`error_banner`, `error_banner_action`)
  - `MediaPipeMetricTile(label: String, value: String, systemImage: String? = nil)`
  - `MediaPipeChipBar(title: String, items: [Item], selectedID: Item.ID?, label: @escaping (Item) -> String, accessibilityID: @escaping (Item) -> String = ..., onSelect: @escaping (Item) -> Void)`
  - `MediaPipePrimaryButton(title: String, busyTitle: String? = nil, systemImage: String? = nil, isBusy: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void)`
  - `MediaPipeTextInputCard(label: String, placeholder: String, text: Binding<String>, ..., inputAccessibilityID: String, clearAccessibilityID: String)`
  - `MediaPipeSettingsSheet(title: String = "Settings") { ... }` (dismisses via `@Environment(\.dismiss)`, tag `settings_done_button`)
  - `SampleModelLocator.locate(resourceName: String, fileExtension: String) throws -> URL`: resolves in order (1) `overrideDirectories` (`ios-validation`), (2) app `Documents/`, (3) `Bundle`. Detects 0-byte CI stubs and throws `SampleModelError.emptyStub` / `.missing`.
- **`MediaPipeSampleTesting`**: `EmbeddingMetrics` (`cosineSimilarity(_:_:)`, `l2Norm(_:)`, `allFinite(_:)`).

### Standard iOS Sample Structure & Required Testability Hooks
Every sample under `examples/<task>/ios/` uses a **4-file SwiftUI + Swift 6** layout designed so both `<Sample>Tests` and `ios-validation` reuse the real ViewModel, Helper, and View:
1. `<Sample>/<Sample>App.swift` — minimal `@main` SwiftUI `App` (`WindowGroup { <Sample>View() }`). **Keep minimal**: `ios-validation/generate_project.py` excludes any file ending in `App.swift`.
2. `<Sample>/<Sample>View.swift` — `public struct <Sample>View: View` accepting an injectable `public init(viewModel: <Sample>ViewModel = <Sample>ViewModel())` and using `MediaPipeSampleUI`.
3. `<Sample>/<Sample>ViewModel.swift` — `@Observable @MainActor public final class`:
   - `public init(..., locator: SampleModelLocator = SampleModelLocator(), autoLoad: Bool = true, ...)` (plus flags to disable background auto-inference on launch when driven by tests/adapters).
   - Expose read-only observable state (`selectedModel`, `selectedDelegate`, options, `isReady`, `isBusy`, `result`, `errorMessage`, `isGpuError`) so tests and adapters can assert `requireApplied(...)` and error states.
   - Expose **both** synchronous UI triggers and `async` awaitable methods (`@discardableResult public func load<Task>() async -> Bool`, `@discardableResult public func configure(...) async -> Bool`, and awaitable inference methods) with a `generation: UInt64` counter + task cancellation for stale requests.
4. `<Sample>/<Sample>Helper.swift` — `public actor` initialized with `locator: SampleModelLocator = SampleModelLocator()`, timing via `ContinuousClock`, surfacing GPU errors without silent CPU fallback. Make model/delegate/result types `public` and `Sendable`, and expose `assetFilename` on the model enum.
- `RunScripts/download_models.sh`: Xcode "Download Models" build-phase script (also runnable standalone with `--verify`); downloads commit-pinned Hugging Face models and verifies SHA-256 via `shasum -a 256`.
- **Stubbing invariant**: Keep `.tflite` / `.task` / `.litertlm` files referenced as `PBXFileReference` entries in `project.pbxproj` so `.github/scripts/stub_ios_models.py` can create 0-byte stubs in CI.

### How iOS Sample Tests Work (`<Sample>Tests/<Sample>Tests.swift`)
Hosted XCTest bundle running inside the real app (with real models from `download_models.sh --verify`), importing `MediaPipeSampleTesting`, `MediaPipeSampleUI`, `XCTest`, and `@testable import <Sample>`:
- **Helper actor tests** (`async throws`): directly instantiate `<Sample>Helper()` and verify every model, mode (`IMAGE`/`VIDEO`/`LIVE_STREAM`), and delegate (`.cpu`/`.gpu`) against semantic expectations.
- **ViewModel tests** (`@MainActor async throws`): instantiate `<Sample>ViewModel(autoLoad: false)`, test `ModelOption.allCases` × `DelegateOption.allCases` × option combinations via `await viewModel.configure(...)` and async inference methods, verify stale-result invalidation on input edits, and explicitly assert **no silent GPU→CPU fallback** (`load` returns `false`, `isGpuError == true`, `errorMessage != nil`, `isReady == false`, followed by explicit `.cpu` recovery).

### How `ios-validation/` Compiles & Reuses Real Samples In Place
- `ios-validation/generate_project.py` (stdlib-only Python) reads `spec/index.json` + task specs, parses each sample's `project.pbxproj`, hardlinks SHA-256-verified models/inputs into `generated/assets/validation/`, and generates git-ignored `MediaPipeValidation.xcodeproj` + `generated/GeneratedRegistry.swift`.
- Each task compiles `[<Sample>/*.swift minus *App.swift] + [ios-validation/adapters/<task>/<PascalTask>Adapter.swift]` into an isolated static library module `Sample<PascalTask>` (so the adapter sees both `public` and `internal` sample types while preventing cross-sample symbol collisions).
- **Adapter contract (`ValidationRunner` module)**:
  - Place at `ios-validation/adapters/<task>/<PascalTask>Adapter.swift`.
  - Must be `public` (`struct` or `class`), conform to `@MainActor public protocol TaskAdapter`, have `public init()`, **and** implement the static factory called by `GeneratedRegistry.swift`:
    ```swift
    @MainActor
    public struct <PascalTask>Adapter: TaskAdapter {
      public init() {}
      public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
        AnyView(<Sample>View(viewModel: <Sample>ViewModel(locator: locator)))
      }
      public func run(case validationCase: ValidationCase, session: SampleSession) async throws -> [ValidationRun] { ... }
    }
    ```
  - **`ValidationCase` / `ValidationStep` / `ValidationOptions` (`ios-validation/runner/ValidationCase.swift`)**:
    - `validationCase`: `id`, `domain`, `task`, `modelId`, `modelAsset`, `mode`, `delegate` (`"CPU"` / `"GPU"`), `options`, `steps`.
    - `step`: `key`, `has(_:)`, `string(_:) throws` (use `try step.string("text")`, not `step.text`), `doubleArray(_:) throws`, `objectArray(_:) throws`.
    - `options`: `has(_:)`, `string(_:)`, `bool(_:)`, `int(_:)`, `float(_:)`, `double(_:)`, `fixed(_:bool:)`, `fixed(_:string:)`, `fixed(_:int:)`, `unread() -> [String]`. Every spec option must be read.
  - **`SampleSession` helpers (`ios-validation/runner/SampleSession.swift`)**: `modelLocator` (pass into `<Sample>ViewModel(locator: session.modelLocator, autoLoad: false)`), `await session.present(<Sample>View(viewModel: vm))` (mounts the real SwiftUI View for screenshots), `session.beforeDelegateSwitch()` (logs `=== VALIDATION_DELEGATE_SWITCH ===`), `try session.usesModelAsset(model.assetFilename)` (**required**), `inputFile(_:)`, `inputImage(_:)`, `pixelSize(of:)`, `assetFile(_:)`, `await inputVideoURL(_:)`.
  - **Validation helpers**: `ValidationRun(key: String, data: [String: Any])`, `jsonSafe(...)`, `requireApplied(_:wanted:actual:)`, `SampleError(_ message: String)`, `RunnerError(_ message: String)`.

### iOS Build & Test Commands

```bash
# Run ios-common SwiftPM unit tests (macOS):
swift test --package-path ios-common

# Stub models and build a single iOS sample without downloading (matches ios_nightly.yml):
python3 .github/scripts/stub_ios_models.py examples/<task>/ios/<Sample>.xcodeproj
(cd examples/<task>/ios && xcodebuild build -project <Sample>.xcodeproj -scheme <Sample> \
  -destination "generic/platform=iOS" -configuration Debug CODE_SIGNING_ALLOWED=NO)

# Download real models and run XCTests on Simulator:
(cd examples/<task>/ios && ./RunScripts/download_models.sh --verify && \
  xcodebuild test -project <Sample>.xcodeproj -scheme <Sample> \
  -destination "platform=iOS Simulator,name=iPhone 17" CODE_SIGNING_ALLOWED=NO)

# Generate and run iOS validation mega-app:
python3 ios-validation/generate_project.py --tasks vision/object_detector --unsigned
python3 .github/scripts/release_validate/run_ios.py --build --simulator --tasks vision/object_detector --delegates cpu
```

---

## 5. Python CLI Samples & Colab Notebooks (`examples/*/python/`)

Every MediaPipe Task provides a **CLI script** (`examples/<task>/python/<task>.py`) and a **companion Colab notebook** (`examples/<task>/python/<task>.ipynb`). There are no per-sample `requirements.txt` files in `examples/*/python/` directories; install commands are documented in the script docstring / notebook setup cell, and validation pins dependencies in `.github/scripts/release_validate/constraints.txt`.

### Python CLI Script Conventions (Enforced by `python_adapter.py` & `self_test.py`)
1. **Required top-level imports & constants**:
   - `from huggingface_hub import hf_hub_download` (top-level import). **Never** include the literal substring `https://huggingface.co/` anywhere in the `.py` file.
   - Module-level string literal constants `MODEL_REPO` (or `_MODEL_REPO`) and `MODEL_FILENAME` (or `_MODEL_FILENAME`) matching `repo` and `file` of `models[0]` in `.github/scripts/release_validate/spec/assets.json`.
   - `DELEGATES = {'cpu': python.BaseOptions.Delegate.CPU, 'gpu': python.BaseOptions.Delegate.GPU}` (plus `RUNNING_MODES` for vision `IMAGE`/`VIDEO` tasks).
2. **Entry points (`run` + `main`)**:
   - `run(...)` executes the MediaPipe task (using `with <Task>.create_from_options(options) as task:` or explicit `.close()`), prints human-readable output, writes any requested `--output` artifact (converting RGB→BGR before `cv2.imwrite`), and **returns the raw MediaPipe result object** (or tuple/dict/list expected by `worker.py`). For vision `VIDEO` mode, feed the image 3 times at timestamps `(0, 33, 66)` ms and return the final result.
   - `main(argv: Optional[Sequence[str]] = None)` parses `argv` via `argparse.ArgumentParser.parse_args(argv)`, resolves `args.model or hf_hub_download(repo_id=MODEL_REPO, filename=MODEL_FILENAME)`, and **returns whatever `run(...)` returned**. Guarded by `if __name__ == '__main__': main()`.
   - When `--delegate` is explicitly passed (`--delegate gpu` or `--delegate cpu`), **never** silently fall back to CPU. (LiteRT-LM audio CLIs may fall back only when `--delegate` is omitted interactively.)
   - If the task writes compiled caches (e.g. LiteRT-LM TTS), place them under `tempfile.gettempdir()` so `run_local.py`'s per-case `TMPDIR` isolates and cleans them.
3. **Standard CLI flags**:
   - Required on every sample: `--model`, `--delegate` (`cpu`/`gpu`).
   - Standard inputs (aligned with `python_adapter._inputs()`): `--image`, `--audio`, `--text`, `--images` (`nargs='+'`/`2`), `--texts` (`nargs=2`), `--inputs` (`nargs=2`).
   - Standard options (`python_adapter.FLAGS`): snake_case flags (`--running_mode`, `--score_threshold`, `--max_results`, `--num_hands`, `--limit`, `--stream`, `--l2_normalize`/`--no-l2_normalize` via `argparse.BooleanOptionalAction`, etc.).
   - Standard outputs (`python_adapter.OUTPUTS`): `--output` (and optional `--blendshapes_output`, `--mask_output`, `--blur_output`).

### How Python Testing Reuses the Real CLI (`run_local.py` → `worker.py`)
`release_validate` never duplicates sample inference logic — it runs the sample script directly:
1. `python_adapter.plan(case)` turns a spec case into `{'observer': OBSERVERS[task], 'invocations': [...]}` with `@model`, `@delegate`, `@asset:NAME`, and `@out:NAME` placeholders.
2. For each case, `run_local.py` cleans derived cache files next to models, sets an isolated `TMPDIR`, strips log-suppression env vars (`GLOG_minloglevel`, `TF_CPP_MIN_LOG_LEVEL`, `ABSL_MIN_LOG_LEVEL`) so native GPU logs appear in `native.log`, and spawns a fresh subprocess: `worker.py --job job.json --out result.json`.
3. `worker.py` loads `examples/<task>/python/<script>.py` via `importlib.util.spec_from_file_location`, calls `returned = sample.main(invocation['args'])`, passes `(returned, invocation)` to `worker.OBSERVERS[name]`, checks any written output files (`--output`, masks, `.wav`), and atomically writes `result.json`.
4. `run_local.py` collects `native.log` (`policy.find_gpu_evidence`), runs `verify.verify_case(...)` + `policy.decide(...)`, and writes the report.

### Colab Notebook Conventions (`examples/<task>/python/<task>.ipynb`)
- **Naming & format**: Use `<task>.ipynb` matching the CLI script stem (`nbformat: 4`, `nbformat_minor: 0`, all outputs cleared `"outputs": []`, `"execution_count": null`, `kernelspec` `"Python 3 (ipykernel)"`).
- **Standard cell order**:
  1. Markdown copyright cell (`##### Copyright 2026 The MediaPipe Authors. All Rights Reserved.`).
  2. Code license cell (`#@title Licensed under the Apache License, Version 2.0 (the "License");`, `"cellView": "form"`).
  3. Markdown title + **"Open in Colab" badge** (`https://colab.research.google.com/github/google-ai-edge/mediapipe-samples/blob/main/examples/<task>/python/<task>.ipynb`) + overview.
  4. `## Preparation`: `!pip install -q mediapipe huggingface_hub` (or `%pip install -q "mediapipe>=1.2.0" numpy huggingface_hub` for LiteRT-LM tasks).
  5. Model download via `hf_hub_download(repo_id=..., filename=...)` (with `#@param` dropdown if multiple models).
  6. Optional `## Visualization utilities` form cell (`"cellView": "form"`) matching the CLI script's visualization helper.
  7. Optional sample input download (`!wget` / `urllib`) + preview (`cv2_imshow` for vision, `IPython.display.Audio` for audio) + commented `files.upload()` snippet.
  8. `## Running inference`: step-by-step code cells (using `#@param` forms for interactive text/options) mirroring the CLI script's API usage and closing the task cleanly.
- **Important**: Neither CI nor `release_validate/` executes or lints `.ipynb` files. Keep the notebook manually aligned with `<task>.py` (same default `MODEL_REPO`/`MODEL_FILENAME`, task options, visualization, and default inputs).

---

## 6. Cross-Platform Test Case Specs & Release Validation (`.github/scripts/release_validate/`)

`.github/scripts/release_validate/spec/` is the **single source of truth for release validation across all 4 platforms: Python, Android, iOS, and Web (`google-ai-edge/mediapipe-samples-web`)**. Every case has the same canonical ID (`<domain>__<task>__<model>__<mode>__<delegate>`, e.g. `vision__face_detector__blaze_face_short_range__image__GPU`) and is judged against the same semantic ground truths (not golden output dumps) using `verify.py`, `policy.py`, and `report.py`. See `.github/scripts/release_validate/spec/README.md` for full examples.

### How All 4 Platforms Consume the Shared Test Case Specs
| Platform | Where Samples Live | How It Runs the Spec |
|---|---|---|
| **Python** | `examples/*/python/` | `run_local.py` + `python_adapter.py` + `worker.py`. Has `"files": true` in `index.json`, so it also validates written output artifacts (`annotated`, `figure`, `mask`, `blurred`, `overlay`, `audio`). |
| **Android** | `examples/*/android/` | `run_android.py` + `android-validation/` (consumes `spec.py export --platform android`, runs per-case via `am instrument`, judges with `verify.py` + `policy.py`). |
| **iOS** | `examples/*/ios/` | `run_ios.py` + `ios-validation/` (consumes `spec.py export --platform ios`, runs via `devicectl`/`simctl` or OmniLab XCTest `--judge-xcresult`). |
| **Web** | [`google-ai-edge/mediapipe-samples-web`](https://github.com/google-ai-edge/mediapipe-samples-web/) | Marked `"localSamples": false` in `index.json`. The Web repo checks out `.github/scripts/release_validate/` (sparse checkout — `spec.py export` must work without `examples/`), exports cases via `spec.py export --platform web`, drives hash routes from `samples.web` (e.g. `#/vision/object_detector`) with Playwright, and judges its `observations.json` with this repo's `verify_observations.py`. |

> **Web compatibility warning:** Any edit to `spec/index.json`, `spec/assets.json`, or `spec/<domain>/<task>.json` affects **Web release validation** too! Include `"web": "#/<domain>/<task>"` in `samples` when a Web demo exists, use `"delegates": {"web": ["CPU"]}` or `"platforms"` on `models`/`modes` when Web supports a different subset (e.g. `mic` mode on `audio_classifier`, or Web-only tasks `decision/id_photo` and `decision/dino_game`), and never break `test_export_cli_works_on_sparse_checkout`.

### Anatomy of the Test Case Specs (`spec/`)
1. **`spec/index.json`**:
   - `"delegates": ["CPU", "GPU"]`
   - `"platforms"`: `python` (`{"files": true}`), `android` (`{"files": false}`), `ios` (`{"files": false}`), `web` (`{"files": false, "localSamples": false}`)
   - `"tasks"`: ordered list of 24 `"<domain>/<task>"` entries (22 repo tasks + 2 web-only decision tasks `decision/id_photo`, `decision/dino_game`).
2. **`spec/assets.json`**:
   - Nested under `"models"` and `"inputs"`, keyed by **filename with extension** (e.g. `"language_detector.tflite"`, `"cat_and_dog.jpg"`).
   - Models: `{"repo": "litert-community/...", "file": "...", "revision": "<40-hex>", "sha256": "<64-hex>", "bytes": <int>}`.
   - Inputs: `{"url": "https://storage.googleapis.com/mediapipe-*", "sha256": "<64-hex>", "bytes": <int>}` (or commit-pinned `https://raw.githubusercontent.com/google-ai-edge/mediapipe-samples-web/<40-hex>/...`).
3. **`spec/<domain>/<task>.json`**:
   - **Task-level keys**:
     - `domain`, `task`, `heading`: identifiers and report title.
     - `samples`: per-platform sample locations (`"python"`, `"android"`, `"ios"`, `"web"`). A task only generates cases for platforms listed here.
     - `delegates` *(optional)*: per-platform delegate override (e.g. `{"web": ["CPU"]}`); unlisted platforms run all delegates from `index.json`.
     - `models`: list of `{"id", "asset", optional "large": true, optional "platforms": [...], optional "delegates": {...}}`. **`models[0]` is the default model downloaded by samples.**
     - `modes`: list of `{"id", "options": {...}, optional "platforms": [...], optional "models": [...]}`.
     - `unsupported` *(optional)*: combinations MediaPipe rejects (`delegate`, `error` [string or list of accepted substrings], `reason`, optional `platform`/`model`/`system`).
     - `tests`: ground-truth test definitions. **Every `(model, mode)` pair must be covered by exactly one test.**
   - **Test-level keys**:
     - `models`, `modes` *(optional; default: all of the task)*: which models/modes this test covers.
     - `about`: human-readable description of what must hold (platform-agnostic — no mention of files/CLI flags).
     - `note` *(anywhere in JSON)*: comment explaining how ground truth was established (stripped when loaded).
     - `options`: camelCase MediaPipe task options (`runningMode`, `scoreThreshold`, `maxResults`, `numFaces`, `numHands`, `l2Normalize`, `quantize`, `limit`, etc.). **Merge precedence: `mode` < `test` < `inMode`** (later wins).
     - `steps`: list of inputs (`key`, optional `caption`, input key: `image` / `audio` / `text` / `pair` / `query` / `point` / `lasso` / `negativeStroke`, optional per-step `expect` and `files`).
     - `expect`: semantic assertion (`"type"` names the verifier in `verify.py`); coordinates are image fractions with tolerances wide enough to hold across all 4 platforms and both delegates.
     - `inMode` *(optional)*: per-mode overrides (`about` replaces; `options` and `expect` merge key-by-key).
     - `files` *(optional)*: output artifact roles checked on `"files": true` platforms (`annotated`, `figure`, `mask`, `blurred`, `overlay`, `audio`).
     - Shared task fixtures *(optional)*: `probes`, `index`, `questions`, `listenWith`.

### Expectation Types & Observation `data` Shapes (`verify.py` / `spec/README.md`)
All runners (Python `worker.OBSERVERS`, Android `Run(step.key, json(...))`, iOS `ValidationRun(key: step.key, data: [...])`, Web Playwright runner) must emit matching observation `data` shapes for each of the 18 `expect.type` verifiers:

| `expect.type` | What `verify.py` Checks | Expected Observation `data` Shape |
|---|---|---|
| `detections` | Objects detected with label, score, IoU overlap, `onlyLabels` | `{"imageWidth", "imageHeight", "detections": [{"label", "score", "box": {"x", "y", "width", "height"}}]}` (box in pixels) |
| `faces` | Face count, score, eye/nose keypoints, box size | `{"imageWidth", "imageHeight", "detections": [{"score", "box", "keypoints": [[x, y], ...]}]}` (keypoints as fractions) |
| `landmarks` | Per-group landmark counts, named points, `equals`, `ranges`, `fields`, optional `mask` | Group keys → `[{"landmarks": [[x, y], ...], "score", <fields>}]`, plus `equals`, `values`, optional `mask` |
| `classification`, `textLabels` | Top label in `labels` (or `"match": "present"`), `minScore` | `{"categories": [{"label": String, "score": Double}]}` (**key is `"categories"`, NOT `"labels"`**) |
| `similarity` | Cosine similarity in `range`; `ordered` pair separation | `{"similarity": Double}` |
| `audioClassification` | Every full window gets expected label at right timestamps | `{"results": [{"timestampMs": Int, "categories": [{"label", "score"}]}]}` |
| `audioStream` | Live mic stream chunks match label above `minFraction` (Web) | `{"results": [{"categories": [{"label", "score"}]}]}` |
| `transcript` | Matches `reference` (`maxWordErrorRate`/`minWordRecall`), final segments | `{"clipMs": Double, "segments": [{"transcript", "isFinal", "fromMs", "toMs"}]}` |
| `speech` | Plausible audio duration/RMS/peak, word timestamps, CPU ASR round-trip (`listenWith`) | `{"pieces": [...], "sampleRateHz", "durationSec", "rms", "peak", "nonFinite", "wordTimestamps", "heard"}` |
| `retrieval` | Top retrieved record matches `top` for each query | `{"results": [{"id": String, "score": Double}]}` (best first) |
| `decisions` | Boolean/Choice/Score answers + agreeing probabilities | Subset of `{"urgent": {...}, "department": {...}, "severity": {...}}` |
| `photoCompliance` | Every compliance rule judged; compliant pass, non-compliant fail `failingRule` (Web) | `{"rules": [{"id": String, "passed": Bool}]}` |
| `gameDecisions` | Every recorded scene decision matches expected action + `requiredActions` (Web) | `{"decisions": [{"scene": String, "action": String}]}` |
| `segmentation` | Category area fractions/centroids + optional confidence mask | `{"imageWidth", "imageHeight", "maskWidth", "maskHeight", "labels", "classes": [...], "confidence"}` |
| `selection` | Selected mask area/centroid/bounds + `probes` inclusion | `{"imageWidth", "imageHeight", "mask": {...}, "probes": {...}}` |
| `proofreading` | Fixed text + diff corrections leading from input to result | `{"proofreadText": String, "corrections": [{"type": "SAME"\|"INSERTION"\|"DELETION", "text"}]}` |
| `summary` | Shorter than input, right format, topical | `{"summary": String}` |

### Python Registration (`python_adapter.py` & `worker.py`)
- `python_adapter.OBSERVERS`, `FLAGS`, `FIXED`, and `OUTPUTS` are keyed by **`task` without domain prefix** (e.g. `OBSERVERS['language_detector'] = 'language_detection'`, NOT `'text/language_detector'`).
- `worker.OBSERVERS[name](returned, invocation)` returns a single `dict` (single-step) or a `list` of `{'key', 'data'}` (batch invocations).
- Core modules: `spec.py`, `assets.py`, `verify.py`, `policy.py`, `report.py`, `verify_observations.py` (shared stdlib-only); platform runners: `run_local.py` + `python_adapter.py` + `worker.py`; `run_android.py` + `android_adapter.py`; `run_ios.py` + `ios_adapter.py`.

### Strict Invariants Enforced by `self_test.py` & `spec.py check`
1. **Python 3.9 compatibility**: The 7 shared stdlib-only scripts (`spec.py`, `policy.py`, `verify.py`, `report.py`, `verify_observations.py`, `run_android.py`, `run_ios.py`) must run on macOS `/usr/bin/python3` (Python 3.9). `test_shared_scripts_are_python39_compatible` AST-checks for forbidden 3.10+ syntax (`match`, `isinstance(..., X | Y)`, `zip(..., strict=...)`, `dataclass(slots=...)`, and PEP 604 `X | Y` without `from __future__ import annotations`).
2. **No orphan or unpinned assets**: Every asset in `spec/assets.json` must have a 64-hex `sha256` and positive `bytes`, and must be referenced by at least one case across the 4 platforms.
3. **Adapter static checks**: `android_adapter.py` and `ios_adapter.py` verify that `<PascalTask>Adapter.{kt,swift}` exists for every Android/iOS task and contains every spec `modelId` as a quoted string literal (`"<modelId>"`). `python_adapter.problems()` verifies every spec option is mapped in `FLAGS` or matches `FIXED` verbatim in the `.py` source, and every `questions` string appears as an AST constant.
4. **Hardcoded matrix counts in `self_test.py`**: Adding/removing a task, model, mode, or `unsupported` entry requires updating the assertions in `self_test.py`:
   - `test_matrix` (task count, small/large/total case counts, web case counts)
   - `test_export_is_self_contained` & `test_export_cli_works_on_sparse_checkout` (`expected_counts`)
   - `test_results_are_checked_the_same_on_every_platform` (`with_files` count)
   - `test_known_unsupported` (total `len(entries)` and per-platform error-string regression tests)
   - If adding a new `expect.type`: add it to `spec.RUN_TYPES`/`SINGLE_TYPES`, `verify.VERIFIERS`, and `correct_runs()`/`damaged_runs()` (≥ 5 damaged variants) in `self_test.py`.
5. **`GPU_EVIDENCE` (`policy.py`)**: GPU cases must match at least one regex in `policy.GPU_EVIDENCE[platform]` (else `GPU_UNCONFIRMED`); CPU cases must match zero (else `FAIL`). When MediaPipe's native GPU log lines change (e.g. serialized Metal/OpenCL init), update `GPU_EVIDENCE` and add unit tests in `self_test.py` confirming CPU-only logs still do not match.
6. **`unsupported` error lists (`spec/<domain>/<task>.json`)**: Each `unsupported` entry specifies `delegate`, `error` (string or list of accepted error substrings), `reason`, and optional `platform`/`model`/`system`. When a new MediaPipe release changes an expected unsupported error string, **append** the new substring to the `"error"` list (keep older release strings for backwards compatibility) and add a regression case in `self_test.py`. Never add crashes or wrong results to `unsupported`.

### Common Release Validation Commands

```bash
# Offline self-tests & spec consistency (no MediaPipe install required):
python3 .github/scripts/release_validate/self_test.py
python3 .github/scripts/release_validate/spec.py check

# Export flat case JSON for a platform:
python3 .github/scripts/release_validate/spec.py export --platform android --out cases.json

# Run local Python release validation (requires Python 3.12 matching constraints.txt):
python3 .github/scripts/release_validate/run_local.py --mediapipe mediapipe==1.4.0 --tasks vision/face_detector --cpu-only --small-models-only

# Judge an external observations.json file:
python3 .github/scripts/release_validate/verify_observations.py observations.json
```

---

## 7. CI Workflows, Automation & Dependency Updates

### GitHub Actions Workflows (`.github/workflows/`)

| Workflow | Triggers | What It Runs |
|---|---|---|
| `android_pr.yml` | PRs touching `examples/*/android/**`, `android-common/**`, `android-validation/**`, or Android CI scripts; manual dispatch | Auto-discovers affected Android samples via `detect_android_examples.py` (all 23 if `android-common/` or CI scripts change), stubs models, runs `:android-common:testing:testDebugUnitTest :app:testDebugUnitTest :app:assembleDebug`, and compiles `android-validation` (`:app:compileDebugKotlin -x preBuild`). Optional dispatch-only emulator tests (`run_emulator_tests=true`). |
| `android_nightly.yml` | Daily 02:30 UTC; manual dispatch; PRs to itself/scripts | Builds all 23 Android samples with stubbed models; dispatch-only real-model emulator tests. |
| `ios_nightly.yml` | Daily 02:00 UTC; manual dispatch; PRs to itself/scripts | Auto-discovers all 22 iOS samples via `detect_ios_examples.py`, stubs models, runs `xcodebuild build` for `generic/platform=iOS`. |
| `scripts_and_validation_ci.yml` | PRs touching `.github/scripts/**`, `android-validation/adapters/**`, `ios-validation/adapters/**`, or validation/update workflows; manual dispatch | Runs `test_bump_mediapipe_version.py`, `test_detect_android_examples.py`, `release_validate/self_test.py`, and `release_validate/spec.py check`. |
| `update-dependencies.yaml` | Daily 00:00 UTC; `workflow_dispatch` / `workflow_call` (`mediapipe_version`, `merge_release_branch`) | Resolves latest stable `tasks-vision` on Google Maven (or uses explicit version), optionally merges `origin/release`, verifies all `com.google.mediapipe:*` artifacts on Google Maven, bumps all `libs.versions.toml` catalogs, runs tests + `android-validation` compile check, and opens/updates a PR to `main`. |

### Important CI Gotchas
- **No PR CI for iOS or Python samples**: Changes limited to `examples/*/ios/**` or `examples/*/python/**` do **not** trigger a PR workflow automatically. Agents editing iOS or Python samples must manually run `self_test.py`, `spec.py check`, and (when on macOS) `xcodebuild` / `swift test`.
- **Automatic sample discovery (no hardcoded workflow lists)**:
  - Android: `detect_android_examples.py` automatically discovers any directory under `examples/<task>/android*` (or 1 level deeper) containing `gradlew` and a Gradle root file.
  - iOS: `detect_ios_examples.py` automatically discovers any `examples/<task>/ios/*.xcodeproj`.
- **Live repo assertions in script tests**:
  - `.github/scripts/test_bump_mediapipe_version.py` asserts the exact set of `com.google.mediapipe:*` artifacts across the repo (`["tasks-audio", "tasks-decision", "tasks-retrieval", "tasks-text", "tasks-vision"]`). Update it if adding a new artifact family.
  - `.github/scripts/test_detect_android_examples.py` asserts `>= 23` discovered Android samples.
- **Dependabot (`.github/dependabot.yml`)**: Only monitors `/android-common`, `/examples/text_embedder/android`, and `/examples/text_classification/android`. Always keep shared Gradle/AndroidX/Compose versions consistent across all 23 Android catalogs so `android-validation/` doesn't break on catalog merge.

### Branching & MediaPipe Release Promotion
- `main`: Tracks the latest published MediaPipe Tasks release.
- `release` (optional staging branch): Used to stage sample/spec/validation updates for an upcoming MediaPipe release before artifacts are live on Google Maven.
- **Bumping MediaPipe Tasks locally** once artifacts are live on Google Maven:

```bash
# Check latest live stable version on Google Maven:
python3 .github/scripts/bump_mediapipe_version.py --resolve-latest

# Verify all com.google.mediapipe:* artifacts exist at <version> and bump all 23 Android catalogs:
python3 .github/scripts/bump_mediapipe_version.py <version> --all --verify-gmaven

# Verify compilation against Google Maven without downloading models:
./android-validation/gradlew -p android-validation :app:compileDebugKotlin -x preBuild --no-daemon --refresh-dependencies
```

---

## 8. Agent Playbooks (Checklists)

### Playbook A: Adding a New Sample / Task
1. **Android (`examples/<task>/android/`)**:
   - Mirror an existing sample in the same domain (4-file Kotlin architecture + `:android-common:ui` + `:android-common:testing`).
   - Copy `gradle/libs.versions.toml` versions verbatim from existing samples (satisfies `android-validation` catalog merge).
   - Add SHA-256-verified `app/download_model.gradle.kts` (`preBuild` + `:app:verifyModels`), `app/src/androidTest/*{Helper,Ui}Test.kt`, `app/src/test/*Test.kt` (if applicable), and `README.md`.
   - Follow all `android-validation` constraints (only `<string>`/`<style>` in `res/values*/`, no custom `Application`, `libs.*`-only deps, optional initial model/delegate ViewModel params for eager-init tasks).
2. **iOS (`examples/<task>/ios/`)**:
   - Mirror an existing SwiftUI + Swift 6 sample (4-file layout, minimal `*App.swift`, `public` `<Sample>View(viewModel:)`, `@Observable @MainActor public final class <Sample>ViewModel(locator:autoLoad:)` with `async` load/configure/inference methods, `public actor <Sample>Helper(locator:)`, `MediaPipeSampleUI`, `branch = master` SPM ref, `../../../ios-common`, `RunScripts/download_models.sh`, `*Tests.swift`).
3. **Python (`examples/<task>/python/`)**:
   - Add `<task>.py` (`run(...)`, `main(argv=None)`, `hf_hub_download`, `MODEL_REPO`/`MODEL_FILENAME`, `--model`, `--delegate`, standard option/input/output flags) and matching `<task>.ipynb` notebook (cleared outputs, Apache 2.0 form cell, Colab badge, `hf_hub_download`).
4. **Cross-Platform Test Case Specs & Release Validation**:
   - Pin models/inputs in `.github/scripts/release_validate/spec/assets.json`.
   - Create `.github/scripts/release_validate/spec/<domain>/<task>.json` (include `"web": "#/<domain>/<task>"` in `samples` and add `examples/<task>/js/README.md` if a matching demo exists in `mediapipe-samples-web`, or omit `"web"` until Web supports it) and register `"<domain>/<task>"` in `spec/index.json`.
   - Register in `.github/scripts/release_validate/python_adapter.py` (`OBSERVERS`, `FLAGS`, `FIXED`, `OUTPUTS`, `_inputs` if needed) and `worker.py` / `spec.py` / `verify.py` if adding a new observer or expectation type.
   - Add `android-validation/adapters/<task>/<PascalTask>Adapter.kt` (`TaskAdapter` + `prepareActivity`/`precreateViewModel` if eager-init) and `ios-validation/adapters/<task>/<PascalTask>Adapter.swift` (`TaskAdapter` + `public static func makeInteractiveView(locator:)`).
   - Update hardcoded counts in `.github/scripts/release_validate/self_test.py` (and `test_bump_mediapipe_version.py` if introducing a new `com.google.mediapipe:*` Maven artifact).
5. **Verify**:
   - Run all 4 Python checks (`test_bump_mediapipe_version.py`, `test_detect_android_examples.py`, `self_test.py`, `spec.py check`).
   - Run `stub_android_models.py` + single-sample Gradle build/unit tests + `./android-validation/gradlew -p android-validation :app:compileDebugKotlin -x preBuild`.
   - On macOS, run `stub_ios_models.py` + `xcodebuild build` and `ios-validation/generate_project.py --tasks <domain>/<task> --unsigned`.

### Playbook B: Adding a New Model or Mode to an Existing Task
1. Pin the new model/input in `.github/scripts/release_validate/spec/assets.json` (`sha256`, `bytes`, HF `repo`/`file`/`revision` or approved `url`).
2. Add the model or mode to `.github/scripts/release_validate/spec/<domain>/<task>.json` (set `"large": true` for large models; use `"platforms"` if Web or another platform does not support it yet; ensure every `(model, mode)` pair is covered by exactly one test).
3. Update model downloads, UI pickers, and ViewModel/Helper enums in Android (`download_*.gradle.kts`, `*Helper.kt`, `*ViewModel.kt`, `*Screen.kt`), iOS (`download_models.sh`, `project.pbxproj`, `*Helper.swift`, `*ViewModel.swift`, `*View.swift`), and Python (if changing `models[0]`, update `MODEL_REPO`/`MODEL_FILENAME` and notebook).
4. Map the new `"<modelId>"` or mode option in `android-validation/adapters/<task>/<PascalTask>Adapter.kt`, `ios-validation/adapters/<task>/<PascalTask>Adapter.swift`, and `python_adapter.py`.
5. Update hardcoded matrix counts in `.github/scripts/release_validate/self_test.py`.
6. Verify with `spec.py check`, `self_test.py`, and `./android-validation/gradlew -p android-validation :app:compileDebugKotlin -x preBuild`.

### Playbook C: Modifying an Existing Sample
1. **Android ViewModel/UI/Helper changes**: Check `android-validation/adapters/<task>/<PascalTask>Adapter.kt` for signature/state coupling and run `./android-validation/gradlew -p android-validation :app:compileDebugKotlin -x preBuild` plus single-sample `:app:testDebugUnitTest :app:assembleDebug`.
2. **iOS ViewModel/UI/Helper changes**: Keep `SampleModelLocator` + `autoLoad: Bool = true` + `async` methods intact, check `ios-validation/adapters/<task>/<PascalTask>Adapter.swift`, and verify with `xcodebuild`.
3. **Python CLI/option changes**: Check `python_adapter.py` (`FLAGS`, `FIXED`, `OUTPUTS`) and `<task>.ipynb` parity, then run `self_test.py` + `spec.py check`.
4. **Shared `android-common/` or `ios-common/` changes**: Test downstream compilation across all samples (`android-validation` `:app:compileDebugKotlin -x preBuild` on Android; `swift test --package-path ios-common` + sample builds on iOS).

### Playbook D: Updating for a New MediaPipe Tasks Release
1. **Pre-release fixes (before Google Maven publishes)**: Target the `release` branch for sample, `spec/` (`unsupported` error matchers), `policy.py` (`GPU_EVIDENCE`), or validation harness updates. Keep older release error substrings in `unsupported` `"error"` lists for backwards compatibility.
2. **Once artifacts are live on Google Maven**: Merge `release` into `main` (if used), run `bump_mediapipe_version.py <version> --all --verify-gmaven`, verify with `android-validation` `:app:compileDebugKotlin -x preBuild --refresh-dependencies` and all 4 Python script tests, and open a PR to `main`.
