// Copyright 2026 The MediaPipe Authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Darwin
import MediaPipeSampleUI
import SwiftUI
import UIKit
import ValidationRunner

/// Launch mode parsed from CLI arguments or environment variables (`devicectl` / `simctl`).
enum ValidationLaunchMode {
  case exportOnly
  case runCases([String])
  case runAll
  case xctestHost
  case interactive

  static func detect() -> ValidationLaunchMode {
    let args = ProcessInfo.processInfo.arguments
    let env = ProcessInfo.processInfo.environment

    // When hosted by XCTest (e.g. OmniLab `.xctestrun`), let ValidationXCTest drive the run
    // even when TEST_RUNNER_VALIDATION_CASE / VALIDATION_TASKS are set in the environment.
    if env["XCTestConfigurationFilePath"] != nil {
      return .xctestHost
    }
    if args.contains("--export") || env["VALIDATION_EXPORT"] == "1" {
      return .exportOnly
    }
    if let idx = args.firstIndex(of: "--case"), idx + 1 < args.count {
      let ids = parseList(args[idx + 1])
      if !ids.isEmpty { return .runCases(ids) }
    }
    if let envCase = env["VALIDATION_CASE"], !envCase.isEmpty {
      let ids = parseList(envCase)
      if !ids.isEmpty { return .runCases(ids) }
    }
    if args.contains("--all") || env["VALIDATION_ALL"] == "1" {
      return .runAll
    }
    return .interactive
  }

  private static func parseList(_ raw: String) -> [String] {
    raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty
    }
  }
}

/// Entry point shared by `ValidationApp` and `MediaPipeValidationTests` (hosted XCTest).
@MainActor
public enum ValidationEntry {
  public static func makeRunner() -> CaseRunner {
    CaseRunner(registrations: GeneratedRegistry.registrations)
  }

  public static func makeModelLocator() -> SampleModelLocator {
    let modelsDir = Bundle.main.bundleURL.appendingPathComponent("validation/models", isDirectory: true)
    return SampleModelLocator(bundle: .main, overrideDirectories: [modelsDir])
  }
}

@main
struct MediaPipeValidationApp: App {
  private let launchMode = ValidationLaunchMode.detect()

  init() {
    switch launchMode {
    case .exportOnly, .runCases, .runAll, .xctestHost:
      LogCapture.shared.installIfNeeded()
    case .interactive:
      break
    }
  }

  var body: some Scene {
    WindowGroup {
      RootValidationView(launchMode: launchMode)
        .tint(MediaPipePalette.tealPrimary)
    }
  }
}

private struct RootValidationView: View {
  let launchMode: ValidationLaunchMode
  @State private var host = ValidationHostController.shared
  @State private var didStartAutomatedRun = false

  var body: some View {
    Group {
      switch launchMode {
      case .interactive:
        SampleListView(
          registrations: GeneratedRegistry.registrations,
          modelLocator: ValidationEntry.makeModelLocator()
        )
      case .exportOnly, .runCases, .runAll, .xctestHost:
        ValidationHostCanvas(host: host)
          .task {
            guard !didStartAutomatedRun else { return }
            didStartAutomatedRun = true
            await runIfAutomated()
          }
      }
    }
  }

  @MainActor
  private func runIfAutomated() async {
    UIApplication.shared.isIdleTimerDisabled = true
    switch launchMode {
    case .exportOnly:
      do {
        let summary = try ValidationEntry.makeRunner().exportOnly()
        LogCapture.shared.writeHostLine(summary.reportText)
        fflush(stdout)
        fflush(stderr)
        Darwin.exit(0)
      } catch {
        LogCapture.shared.writeHostLine("The validation export failed: \(error.localizedDescription)")
        fflush(stdout)
        fflush(stderr)
        Darwin.exit(1)
      }

    case .runCases(let ids):
      await executeAndExit(caseIds: ids)

    case .runAll:
      await executeAndExit(caseIds: nil)

    case .xctestHost, .interactive:
      break
    }
  }

  @MainActor
  private func executeAndExit(caseIds: [String]?) async {
    do {
      // Allow the key window to finish presenting before the first sample mounts.
      try? await Task.sleep(for: .milliseconds(150))
      let summary = try await ValidationEntry.makeRunner().run(caseIds: caseIds)
      LogCapture.shared.writeHostLine(summary.reportText)
      fflush(stdout)
      fflush(stderr)
      Darwin.exit(0)
    } catch {
      LogCapture.shared.writeHostLine("The validation could not run: \(error.localizedDescription)")
      fflush(stdout)
      fflush(stderr)
      Darwin.exit(1)
    }
  }
}

private struct ValidationHostCanvas: View {
  let host: ValidationHostController

  var body: some View {
    ZStack {
      if let sampleView = host.activeSampleView {
        sampleView
          .id(host.activeCaseId ?? "active-sample")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        VStack(spacing: 12) {
          ProgressView()
          Text("MediaPipe Validation")
            .font(.headline)
          Text(host.statusText)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
      }
    }
  }
}
