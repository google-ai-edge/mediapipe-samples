# MediaPipe validation app for iOS & macOS

One Apple app that contains every sample of this repository, and runs the
cases of the [validation spec](../.github/scripts/release_validate/spec/README.md)
in them on iOS (physical devices / Simulators) and Apple Silicon macOS 14+ (`arm64`).
It is the Apple counterpart of [`android-validation/`](../android-validation/README.md):
the same cases, the same ground truths, and the same verifiers as the Python
and Android suites, run inside the real sample apps as their users run them.

```sh
# Build, install on the connected physical iPhone (e.g. on an OmniLab Mac host),
# run every case, and write the report:
python3 .github/scripts/release_validate/run_ios.py --build --team-id <TEAM_ID>

# Build and run on an iOS Simulator:
python3 .github/scripts/release_validate/run_ios.py --build --simulator

# Build and run natively on Apple Silicon macOS 14+ (arm64):
python3 .github/scripts/release_validate/run_ios.py --build --macos --small-models-only

# Validate a MediaPipe release tag, branch, commit SHA, or local checkout:
python3 .github/scripts/release_validate/run_ios.py --build --team-id <TEAM_ID> --mediapipe-version 1.3.0
python3 .github/scripts/release_validate/run_ios.py --build --team-id <TEAM_ID> --mediapipe-branch release-1.3.0
python3 .github/scripts/release_validate/run_ios.py --build --team-id <TEAM_ID> --mediapipe-path /path/to/mediapipe

# Part of the matrix:
python3 .github/scripts/release_validate/run_ios.py --build --simulator --tasks vision/face_detector,text --delegates cpu
```

The exit code is 0 only if every case passed. The report is written to
`release-validation-report-ios/` (or `release-validation-report-macos/` with
`--macos`) (`index.html`), with a screenshot of the sample and the captured
native stderr/stdout log of the app for every case.

## How it works

```
spec/*.json --- spec.py export ---> cases.json + inputs --+
                                                           |  (validation/ bundle folder)
examples/*/ios/<Sample>/*.swift (sources, in place) -------+--> MediaPipeValidation.app
adapters/<task>/<Task>Adapter.swift (drives one sample) ---+
                                                                  |  devicectl / simctl install
run_ios.py --- devicectl/simctl launch -- --case <id> ------> the iPhone / Simulator: mounts the real SwiftUI
      |                                                       view, drives its ViewModel, reads its UI state
      +<-- pull: result.json, screenshot.png, device.log <----+
      |
 verify.py, policy.py (shared with Python & Android) --> report
```

- **The samples are not copied.** `generate_project.py` generates
  `MediaPipeValidation.xcodeproj` (ignored by git) where each sample is its own
  static library module (`Sample<Task>`) compiling the sample's Swift sources in
  place (`examples/<sample>/ios/<Sample>/*.swift`, excluding `*App.swift`)
  together with `adapters/<task>/<Task>Adapter.swift`. Compiling each sample as
  its own Swift module eliminates symbol collisions across the 22 samples while
  linking the MediaPipe products once into the app executable.
- **A case runs in the real sample.** The runner mounts the sample's real
  SwiftUI view inside the app window, drives its `@Observable` ViewModel with
  the exact options and inputs from the spec, reads the result from the
  ViewModel / result snapshot, and captures a window screenshot of what the user
  would see.
- **One process per case.** `run_ios.py` launches every case with
  `xcrun devicectl device process launch --terminate-existing --console` (on
  physical devices), `xcrun simctl launch --terminate-running-process --console`
  (on Simulators), or `MediaPipeValidation.app/Contents/MacOS/MediaPipeValidation
  --case <id> --output-dir ...` (with `--macos`). The app runs the single case,
  writes `<id>.json`, `<id>.png`, and `<id>.log` to `Documents/validation/out/`
  (or the `--output-dir` / `VALIDATION_OUTPUT_DIR` directory on macOS), and
  exits. A native crash ends one case, not the run, and the captured stderr log
  is the evidence for the Metal GPU delegate (`GPU_EVIDENCE` in `policy.py`).
- **The app is self-contained.** `validation/cases.json`, `validation/inputs/`,
  and SHA-256-verified `validation/models/` are bundled into the app, so the
  iPhone needs no network and no separately pushed files.
- **The device decides nothing.** The app reports observations; `run_ios.py`
  (or `verify_observations.py`) judges them on the host. It also checks that the
  app holds each case as the spec defines it now, so a stale app cannot pass.

## Build

Requirements: macOS with Xcode 27+ (`xcodebuild`, `xcrun`) and `python3`
(standard library only — no `xcodegen`, CocoaPods, or pip packages). The first
build downloads any missing pinned models (~2.7 GB for all 22 tasks, or ~150 MB
with `--small-models-only`; already-verified models in each sample directory or
`.release_validation/assets/` are reused via hardlinks with zero duplicate disk
space).

```sh
# Generate the Xcode project and stage assets for all 22 samples (iOS or macOS)
python3 ios-validation/generate_project.py
python3 ios-validation/generate_project.py --platform macos --small-models-only

# Or a subset / release candidate override
python3 ios-validation/generate_project.py --tasks vision/object_detector,text_classifier
python3 ios-validation/generate_project.py --mediapipe-version 1.3.0 --team-id <TEAM_ID>
python3 ios-validation/generate_project.py --mediapipe-path /path/to/local/mediapipe

# Build directly with xcodebuild (iOS)
xcodebuild build \
  -project ios-validation/MediaPipeValidation.xcodeproj \
  -scheme MediaPipeValidation \
  -destination "generic/platform=iOS" \
  -configuration Debug \
  -derivedDataPath ios-validation/build/DerivedData-ios \
  DEVELOPMENT_TEAM=<TEAM_ID> -allowProvisioningUpdates

# Or build natively for macOS arm64 (after generate_project.py --platform macos)
xcodebuild build \
  -project ios-validation/MediaPipeValidation.xcodeproj \
  -scheme MediaPipeValidation \
  -destination "platform=macOS,arch=arm64" \
  -configuration Debug \
  -derivedDataPath ios-validation/build/DerivedData-macos \
  CODE_SIGNING_ALLOWED=NO
```

| Option (`generate_project.py` / `run_ios.py`) | Meaning |
|---|---|
| `--platform {ios,macos}` | (`generate_project.py`) Target Apple platform (`ios` default, or `macos` for macOS 14+ `arm64`). |
| `--macos` | (`run_ios.py`) Build into `DerivedData-macos` and run each case natively on Apple Silicon macOS. |
| `--tasks a,b` | Only the samples of these domains or tasks of the spec. Default: all 22. |
| `--small-models-only` | Omit large models (speech recognition/synthesis, retrieval, decision). |
| `--mediapipe-version VER` | Resolve git tag `v<VER>` / `<VER>` to a commit SHA and pin SPM to that revision. |
| `--mediapipe-branch BRANCH` | Pin MediaPipe SPM package to this git branch. |
| `--mediapipe-revision SHA` | Pin MediaPipe SPM package to this git commit SHA. |
| `--mediapipe-repo URL` | Override the MediaPipe SPM repository URL. |
| `--mediapipe-path DIR` | Reference a local MediaPipe checkout (`Package.swift`) via `XCLocalSwiftPackageReference`. |
| `--team-id TEAM` | Apple Development Team ID for physical-device code signing (default: `$IOS_DEVELOPMENT_TEAM`). |
| `--bundle-id ID` | App bundle identifier (default: `com.google.mediapipe.examples.validation`). |
| `--unsigned` | Pass `CODE_SIGNING_ALLOWED=NO` (for Simulator, CI build checks, or OmniLab re-signing). |

> **Why `--mediapipe-version` resolves to a commit `revision`:** Resolving `v<VER>`
> or `<VER>` to an immutable commit SHA pins the exact tag commit (supporting both
> tag styles and older pre-1.4.0 MediaPipe releases that declared `.unsafeFlags`;
> live `mediapipe` `master` no longer uses `.unsafeFlags`). When no override flag is
> passed, `generate_project.py` uses the `mediapipe` SPM requirement from the samples
> (currently `branch = master`) and fails if any sample disagrees on the URL or
> requirement.

## Running on an OmniLab machine / device lab

Two OmniLab workflows are supported out of the box:

### 1. Direct execution from an OmniLab Mac host with a connected iPhone

```sh
# Build, install, run every case in its own process via devicectl, and write the report:
python3 .github/scripts/release_validate/run_ios.py \
  --build \
  --device <UDID> \
  --team-id <TEAM_ID> \
  --mediapipe-version 1.3.0

# Or install and run a prebuilt .app / .ipa:
python3 .github/scripts/release_validate/run_ios.py \
  --app /path/to/MediaPipeValidation.ipa \
  --device <UDID>
```

### 2. Prebuilt `.ipa` or `build-for-testing` (`.xctestrun`) for OmniLab / Mobile Harness drivers

Build unsigned (for lab re-signing) or signed artifacts on a build host:

```sh
# Build MediaPipeValidation.app + MediaPipeValidationTests.xctest + .xctestrun (+ optional .ipa):
python3 .github/scripts/release_validate/run_ios.py \
  --build-only \
  --build-for-testing \
  --unsigned \
  --export-ipa ios-validation/build/MediaPipeValidation.ipa \
  --mediapipe-version 1.3.0
```

Run via `xcodebuild test-without-building` (or an OmniLab `IosXCTest` / `XcodebuildTest`
driver) with optional `VALIDATION_CASE` or `VALIDATION_TASKS` environment
variables. `ValidationXCTest` writes every observation, screenshot, and native
log to `Documents/validation/out/` and also attaches them to the `.xcresult`
bundle (`validation/<id>.json`, `validation/<id>.png`, `validation/<id>.log`).

Judge the collected results back on any host:

```sh
# From an .xcresult bundle:
python3 .github/scripts/release_validate/run_ios.py --judge-xcresult /path/to/Test.xcresult

# Or from a pulled Documents/validation/out/ directory:
python3 .github/scripts/release_validate/run_ios.py --judge-results-dir /path/to/out/

# Or from observations.json:
python3 .github/scripts/release_validate/verify_observations.py release-validation-report-ios/observations.json
```

## Open a sample by hand

Launching `MediaPipeValidation.app` without `--case`, `--all`, or `--export`
(for example by tapping its icon on an iPhone or Simulator, or opening
`DerivedData-macos/Build/Products/Debug/MediaPipeValidation.app` on macOS) opens
`SampleListView`, listing every sample compiled into the build in a `NavigationStack`
on iOS or a `NavigationSplitView` sidebar+detail window on macOS so maintainers can
inspect each sample's real SwiftUI interface interactively.

## Adapters

`adapters/<task>/<Task>Adapter.swift` drives the sample of one task and is
compiled into that sample's `Sample<Task>` module. An adapter:

1. Maps `validationCase.modelId` to the sample's model option and verifies its
   bundled model via `try session.usesModelAsset(...)` (SHA-256 checked against
   the spec pin).
2. Mounts the real SwiftUI view with `await session.present(...)`, calls
   `session.beforeDelegateSwitch()`, and applies every option of the case
   through the ViewModel's `configure(...)` method (preserving explicit `.gpu`
   delegates so MediaPipe rejects unsupported combinations directly).
3. Feeds each step as a user would and returns the observation dictionary in the
   schema defined by [`spec/README.md`](../.github/scripts/release_validate/spec/README.md).

`self_test.py` (via `ios_adapter.py`) verifies without a Mac or iPhone that
every iOS task in the spec has an adapter mentioning every model ID of the spec.

## Files

| File / Directory | Purpose |
|---|---|
| `generate_project.py` | Discovers iOS samples from the spec, stages SHA-256-verified inputs & models, and generates `MediaPipeValidation.xcodeproj` and `GeneratedRegistry.swift`. |
| `runner/` | `ValidationCase.swift`, `SampleSession.swift`, `CaseRunner.swift`, `LogCapture.swift`, `ValidationHostController.swift`. |
| `app/` | `ValidationApp.swift` (`@main` CLI/XCTest/interactive router), `SampleListView.swift`, `Info.plist`. |
| `tests/` | `ValidationXCTest.swift`: hosted XCTest entry point for `xcodebuild test-without-building` / OmniLab `.xctestrun`. |
| `adapters/<task>/` | One Swift adapter per task (22 total). |
| `generated/` | Git-ignored: `GeneratedRegistry.swift`, `MediaPipeSDKStage.swift`, and `assets/validation/`. |
| `MediaPipeValidation.xcodeproj/` | Git-ignored: generated by `generate_project.py`. |
