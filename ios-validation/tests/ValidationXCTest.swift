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

import Foundation
import ValidationRunner
import XCTest
@testable import MediaPipeValidation

/// Hosted XCTest entry point for OmniLab / Mobile Harness (`xcodebuild test-without-building` /
/// `.xctestrun`) workflows.
///
/// The device reports observations only — it never decides pass/fail. Results, screenshots, and
/// native logs are both written to `Documents/validation/out/` and attached to the `.xcresult`
/// bundle as `XCTAttachment`s so `run_ios.py --judge-xcresult` or `verify_observations.py` can
/// judge them on the host.
final class ValidationXCTest: XCTestCase {
  override func setUp() {
    super.setUp()
    continueAfterFailure = true
  }

  @MainActor
  func testRunValidationCases() async throws {
    let env = ProcessInfo.processInfo.environment
    let caseIds: [String]? = env["VALIDATION_CASE"]?
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let taskFilter: Set<String>? = env["VALIDATION_TASKS"].map { raw in
      Set(
        raw.split(separator: ",")
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
          .filter { !$0.isEmpty }
      )
    }

    let runner = ValidationEntry.makeRunner()
    let summary = try await runner.run(
      caseIds: (caseIds?.isEmpty == false) ? caseIds : nil,
      taskFilter: (taskFilter?.isEmpty == false) ? taskFilter : nil
    )

    if let casesURL = summary.casesJSONURL {
      attachFile(at: casesURL, name: "validation/cases.json")
    }
    if let envURL = summary.environmentJSONURL {
      attachFile(at: envURL, name: "validation/environment.json")
    }
    for artifact in summary.artifacts {
      attachFile(at: artifact.jsonURL, name: "validation/\(artifact.id).json")
      if let pngURL = artifact.screenshotURL {
        attachFile(at: pngURL, name: "validation/\(artifact.id).png")
      }
      attachFile(at: artifact.logURL, name: "validation/\(artifact.id).log")
    }
  }

  @MainActor
  private func attachFile(at url: URL, name: String) {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    let attachment = XCTAttachment(contentsOfFile: url)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
