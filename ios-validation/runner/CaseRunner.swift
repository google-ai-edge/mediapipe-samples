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

import CryptoKit
import Darwin
import Foundation
import UIKit

/// Artifacts written for a single executed case.
public struct CaseArtifact: Sendable {
  public let id: String
  public let jsonURL: URL
  public let screenshotURL: URL?
  public let logURL: URL
  public let summary: String
}

/// Summary of an export or execution run.
public struct CaseRunSummary: Sendable {
  public let resultsDirectoryRelativePath: String
  public let resultsDirectoryURL: URL
  public let casesJSONURL: URL?
  public let environmentJSONURL: URL?
  public let artifacts: [CaseArtifact]
  public let reportText: String
}

/// Runs validation cases one by one, each in the real sample of its task, and writes what the
/// sample showed to `Documents/validation/out/`.
@MainActor
public final class CaseRunner {
  public static let relativeOutputPath = "Documents/validation/out"

  private let registrationsByTask: [String: SampleRegistration]
  private let bundle: Bundle
  private let host: ValidationHostController

  public init(
    registrations: [SampleRegistration],
    bundle: Bundle = .main,
    host: ValidationHostController = .shared
  ) {
    var map: [String: SampleRegistration] = [:]
    for reg in registrations {
      map[reg.info.task] = reg
    }
    self.registrationsByTask = map
    self.bundle = bundle
    self.host = host
  }

  /// App Documents/validation/out directory where results are written for `devicectl`/`simctl` pull.
  public static func outputDirectoryURL() throws -> URL {
    guard
      let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    else {
      throw RunnerError("Could not locate the app Documents directory.")
    }
    let out = docs.appendingPathComponent("validation/out", isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    return out
  }

  /// Reads the bundled `validation/samples.json` metadata (built samples and MediaPipe version info).
  public static func readSamplesMetadata(
    bundle: Bundle = .main
  ) -> (samples: [SampleInfo], versions: [String: String]) {
    let url = bundle.bundleURL.appendingPathComponent("validation/samples.json")
    guard
      let data = try? Data(contentsOf: url),
      let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return ([], [:])
    }
    let rawSamples = (doc["samples"] as? [[String: Any]]) ?? []
    let samples = rawSamples.compactMap { entry -> SampleInfo? in
      guard
        let task = entry["task"] as? String,
        let domain = entry["domain"] as? String,
        let heading = entry["heading"] as? String,
        let path = entry["path"] as? String
      else { return nil }
      return SampleInfo(task: task, domain: domain, heading: heading, path: path)
    }
    var versions: [String: String] = [:]
    if let rawVersions = doc["versions"] as? [String: Any] {
      for (k, v) in rawVersions {
        versions[k] = String(describing: v)
      }
    }
    return (samples, versions)
  }

  /// Writes `cases.json` and `environment.json` without running any cases.
  public func exportOnly() throws -> CaseRunSummary {
    let outDir = try Self.outputDirectoryURL()
    let casesData = try loadCasesData()
    let doc = try parseCasesDocument(casesData)
    let rawCases = (doc["cases"] as? [[String: Any]]) ?? []

    let casesOutURL = outDir.appendingPathComponent("cases.json")
    try casesData.write(to: casesOutURL, options: .atomic)

    let envOutURL = try writeEnvironmentFile(outDir: outDir, casesData: casesData)
    let text = "Results in \(Self.relativeOutputPath)\n\(rawCases.count) cases exported"
    return CaseRunSummary(
      resultsDirectoryRelativePath: Self.relativeOutputPath,
      resultsDirectoryURL: outDir,
      casesJSONURL: casesOutURL,
      environmentJSONURL: envOutURL,
      artifacts: [],
      reportText: text
    )
  }

  /// Runs the selected cases (all bundled cases if `caseIds` and `taskFilter` are both nil).
  public func run(
    caseIds: [String]? = nil,
    taskFilter: Set<String>? = nil
  ) async throws -> CaseRunSummary {
    LogCapture.shared.installIfNeeded()
    let outDir = try Self.outputDirectoryURL()
    let casesData = try loadCasesData()
    let doc = try parseCasesDocument(casesData)

    guard let rawCases = doc["cases"] as? [[String: Any]] else {
      throw RunnerError("validation/cases.json has no 'cases' array.")
    }
    let assetsManifest = (doc["assets"] as? [String: [String: Any]]) ?? [:]
    let allCases = try rawCases.map(ValidationCase.init(raw:))

    let selected: [ValidationCase]
    if let caseIds, !caseIds.isEmpty {
      let byId = Dictionary(uniqueKeysWithValues: allCases.map { ($0.id, $0) })
      selected = try caseIds.map { id in
        guard let found = byId[id] else {
          throw RunnerError("This app has no case \(id).")
        }
        return found
      }
    } else if let taskFilter, !taskFilter.isEmpty {
      selected = allCases.filter {
        taskFilter.contains($0.task)
          || taskFilter.contains($0.domain)
          || taskFilter.contains("\($0.domain)/\($0.task)")
      }
    } else {
      selected = allCases
    }

    let casesOutURL = outDir.appendingPathComponent("cases.json")
    try casesData.write(to: casesOutURL, options: .atomic)
    let envOutURL = try writeEnvironmentFile(outDir: outDir, casesData: casesData)

    host.isAutomatedRun = true
    var artifacts: [CaseArtifact] = []
    var lines: [String] = ["Results in \(Self.relativeOutputPath)"]

    for validationCase in selected {
      let artifact = await runSingleCase(
        validationCase,
        assetsManifest: assetsManifest,
        outDir: outDir
      )
      artifacts.append(artifact)
      lines.append("\(validationCase.id): \(artifact.summary)")
    }

    host.activeCaseId = nil
    host.statusText = "Finished \(artifacts.count) case(s)"
    return CaseRunSummary(
      resultsDirectoryRelativePath: Self.relativeOutputPath,
      resultsDirectoryURL: outDir,
      casesJSONURL: casesOutURL,
      environmentJSONURL: envOutURL,
      artifacts: artifacts,
      reportText: lines.joined(separator: "\n")
    )
  }

  private func runSingleCase(
    _ validationCase: ValidationCase,
    assetsManifest: [String: [String: Any]],
    outDir: URL
  ) async -> CaseArtifact {
    host.activeCaseId = validationCase.id
    host.statusText = "Running \(validationCase.id)…"
    LogCapture.shared.beginCase()

    let started = ContinuousClock.now
    var result: [String: Any] = [
      "id": validationCase.id,
      "runs": [] as [[String: Any]],
      "error": NSNull(),
    ]
    let session = SampleSession(
      validationCase: validationCase,
      assetsManifest: assetsManifest,
      bundle: bundle,
      host: host
    )

    var outcomeSummary = "ran"
    do {
      guard let registration = registrationsByTask[validationCase.task] else {
        throw RunnerError("This app was built without the sample of \(validationCase.task).")
      }
      let adapter = registration.makeAdapter()
      let runs = try await adapter.run(case: validationCase, session: session)

      let gotKeys = runs.map(\.key)
      let wantKeys = validationCase.steps.map(\.key)
      if gotKeys != wantKeys {
        throw RunnerError(
          "The adapter returned the runs \(gotKeys) for the steps \(wantKeys)."
        )
      }
      let unread = validationCase.options.unread()
      if !unread.isEmpty {
        throw RunnerError("The adapter did not apply the options \(unread) of the case.")
      }
      if session.verifiedModel == nil {
        throw RunnerError("The adapter did not say which model the sample loads.")
      }
      result["runs"] = runs.map { run -> [String: Any] in
        [
          "key": run.key,
          "data": jsonSafe(run.data),
        ]
      }
    } catch let sampleError as SampleError {
      result["error"] = sampleError.message
      outcomeSummary = "error: \(sampleError.message)"
    } catch let runnerError as RunnerError {
      result["runnerError"] = runnerError.message
      outcomeSummary = "could not run: \(runnerError.message)"
    } catch {
      let message = "\(type(of: error)): \(error.localizedDescription)"
      result["runnerError"] = message
      outcomeSummary = "could not run: \(message)"
    }

    if let model = session.verifiedModel {
      result["model"] = ["asset": model.asset, "sha256": model.sha256]
    }

    var screenshotURL: URL?
    if let pngData = await host.captureWindowScreenshot() {
      let pngPath = outDir.appendingPathComponent("\(validationCase.id).png")
      if (try? pngData.write(to: pngPath, options: .atomic)) != nil {
        screenshotURL = pngPath
      }
    }

    await host.clear()

    let elapsed = started.duration(to: .now)
    let durationSec =
      Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    result["durationSec"] = (durationSec * 1000.0).rounded() / 1000.0

    let jsonURL = outDir.appendingPathComponent("\(validationCase.id).json")
    if let jsonData = try? JSONSerialization.data(
      withJSONObject: jsonSafe(result),
      options: [.prettyPrinted, .sortedKeys]
    ) {
      try? jsonData.write(to: jsonURL, options: .atomic)
    }

    let logData = LogCapture.shared.finishCaseData()
    let logURL = outDir.appendingPathComponent("\(validationCase.id).log")
    try? logData.write(to: logURL, options: .atomic)

    return CaseArtifact(
      id: validationCase.id,
      jsonURL: jsonURL,
      screenshotURL: screenshotURL,
      logURL: logURL,
      summary: outcomeSummary
    )
  }

  private func loadCasesData() throws -> Data {
    let url = bundle.bundleURL.appendingPathComponent("validation/cases.json")
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw RunnerError("Missing validation/cases.json in app bundle.")
    }
    return try Data(contentsOf: url)
  }

  private func parseCasesDocument(_ data: Data) throws -> [String: Any] {
    guard let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw RunnerError("validation/cases.json is not a JSON object.")
    }
    return doc
  }

  private func writeEnvironmentFile(outDir: URL, casesData: Data) throws -> URL {
    let (_, versions) = Self.readSamplesMetadata(bundle: bundle)
    let casesSha = SHA256.hash(data: casesData).map { String(format: "%02x", $0) }.joined()
    let device = UIDevice.current
    #if targetEnvironment(simulator)
    let isSimulator = true
    let machine = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? Self.hardwareMachine()
    #else
    let isSimulator = false
    let machine = Self.hardwareMachine()
    #endif
    let env: [String: Any] = [
      "device": "\(device.model) (\(machine))",
      "machine": machine,
      "simulator": isSimulator,
      "system": "\(device.systemName) \(device.systemVersion)",
      "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
      "bundleId": bundle.bundleIdentifier ?? "com.google.mediapipe.examples.validation",
      "versions": versions,
      "casesSha256": casesSha,
    ]
    let url = outDir.appendingPathComponent("environment.json")
    let data = try JSONSerialization.data(
      withJSONObject: env,
      options: [.prettyPrinted, .sortedKeys]
    )
    try data.write(to: url, options: .atomic)
    return url
  }

  private static func hardwareMachine() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    return withUnsafePointer(to: &systemInfo.machine) {
      $0.withMemoryRebound(to: CChar.self, capacity: 1) { ptr in
        String(cString: ptr)
      }
    }
  }
}
