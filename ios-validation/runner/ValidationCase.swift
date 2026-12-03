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
import MediaPipeSampleUI
import SwiftUI

/// The sample showed this error to its user. It is the outcome of the case, not a failure to run it.
public struct SampleError: Error, LocalizedError, Sendable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var errorDescription: String? { message }
}

/// The case could not be run as the spec defines it.
public struct RunnerError: Error, LocalizedError, Sendable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var errorDescription: String? { message }
}

/// Fails the case if the sample did not take a setting as the case gives it, for example because
/// it clamps the value. A case must not run with another value than the spec states.
public func requireApplied<T: Equatable>(
  _ setting: String,
  wanted: T,
  actual: T
) throws {
  if wanted != actual {
    throw RunnerError("The sample did not take \(setting) = \(wanted); it uses \(actual).")
  }
}

/// Float overload with tight tolerance for IEEE-754 representation differences (e.g., JSON Double -> Float).
public func requireApplied(
  _ setting: String,
  wanted: Float,
  actual: Float,
  tolerance: Float = 1e-5
) throws {
  if abs(wanted - actual) > tolerance {
    throw RunnerError("The sample did not take \(setting) = \(wanted); it uses \(actual).")
  }
}

/// Double overload with tight tolerance for JSON numeric values.
public func requireApplied(
  _ setting: String,
  wanted: Double,
  actual: Double,
  tolerance: Double = 1e-6
) throws {
  if abs(wanted - actual) > tolerance {
    throw RunnerError("The sample did not take \(setting) = \(wanted); it uses \(actual).")
  }
}

/// One case of the validation spec: a task, a model, a mode and a delegate, with the options to
/// run it with and the inputs to feed it. `spec.py export --platform ios` writes them.
public final class ValidationCase {
  public let raw: [String: Any]
  public let id: String
  public let domain: String
  public let task: String
  public let modelId: String
  /// The name of the model in the assets of the spec. The sample may bundle it under another.
  public let modelAsset: String
  public let mode: String
  /// `"CPU"` or `"GPU"`.
  public let delegate: String
  public let options: ValidationOptions
  public let steps: [ValidationStep]

  public init(raw: [String: Any]) throws {
    guard
      let id = raw["id"] as? String,
      let task = raw["task"] as? String,
      let modelId = raw["modelId"] as? String,
      let modelAsset = raw["modelAsset"] as? String,
      let mode = raw["mode"] as? String,
      let delegate = raw["delegate"] as? String,
      let rawSteps = raw["steps"] as? [[String: Any]]
    else {
      throw RunnerError("Malformed case entry in validation/cases.json.")
    }
    self.raw = raw
    self.id = id
    self.domain = (raw["domain"] as? String) ?? ""
    self.task = task
    self.modelId = modelId
    self.modelAsset = modelAsset
    self.mode = mode
    self.delegate = delegate
    self.options = ValidationOptions(raw: (raw["options"] as? [String: Any]) ?? [:])
    self.steps = try rawSteps.map(ValidationStep.init(raw:))
  }

  public func fixtureString(_ name: String) -> String? {
    guard let value = raw[name] as? String, !value.isEmpty else { return nil }
    return value
  }

  public func fixtureObject(_ name: String) -> [String: Any]? {
    raw[name] as? [String: Any]
  }
}

/// One input of a case, and the key under which its result is reported.
public struct ValidationStep {
  public let raw: [String: Any]
  public let key: String

  public init(raw: [String: Any]) throws {
    guard let key = raw["key"] as? String else {
      throw RunnerError("Malformed step without a string 'key'.")
    }
    self.raw = raw
    self.key = key
  }

  public func has(_ name: String) -> Bool {
    raw[name] != nil && !(raw[name] is NSNull)
  }

  public func string(_ name: String) throws -> String {
    guard let value = raw[name] as? String else {
      throw RunnerError("Step '\(key)' has no string '\(name)'.")
    }
    return value
  }

  public func doubleArray(_ name: String) throws -> [Double] {
    guard let array = raw[name] as? [Any] else {
      throw RunnerError("Step '\(key)' has no numeric array '\(name)'.")
    }
    return try array.map { item in
      guard let number = item as? NSNumber else {
        throw RunnerError("Step '\(key)' array '\(name)' contains a non-numeric element.")
      }
      return number.doubleValue
    }
  }

  public func objectArray(_ name: String) throws -> [[String: Any]] {
    guard let array = raw[name] as? [[String: Any]] else {
      throw RunnerError("Step '\(key)' has no object array '\(name)'.")
    }
    return array
  }
}

/// The options of a case. A case must run with exactly these, so the runner fails a case whose
/// adapter has not read every one of them: an option nobody read is an option nobody applied.
public final class ValidationOptions {
  private let raw: [String: Any]
  private var readKeys: Set<String> = []

  public init(raw: [String: Any]) {
    self.raw = raw
  }

  public func has(_ name: String) -> Bool {
    raw[name] != nil && !(raw[name] is NSNull)
  }

  public func string(_ name: String) throws -> String {
    let val = try value(name)
    guard let str = val as? String else {
      throw RunnerError("Option '\(name)' is not a string.")
    }
    return str
  }

  public func bool(_ name: String) throws -> Bool {
    let val = try value(name)
    guard let number = val as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
      throw RunnerError("Option '\(name)' is not a boolean.")
    }
    return number.boolValue
  }

  public func int(_ name: String) throws -> Int {
    let val = try value(name)
    guard let number = val as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
      throw RunnerError("Option '\(name)' is not an integer.")
    }
    return number.intValue
  }

  public func float(_ name: String) throws -> Float {
    let val = try value(name)
    guard let number = val as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
      throw RunnerError("Option '\(name)' is not a float.")
    }
    return number.floatValue
  }

  public func double(_ name: String) throws -> Double {
    let val = try value(name)
    guard let number = val as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
      throw RunnerError("Option '\(name)' is not a double.")
    }
    return number.doubleValue
  }

  /// For an option the sample has no setting for: states the value the sample always uses.
  public func fixed(_ name: String, bool valueOfSample: Bool) throws {
    let wanted = try bool(name)
    if wanted != valueOfSample {
      throw RunnerError(
        "The spec asks for \(name) = \(wanted), but the sample always uses \(valueOfSample)."
      )
    }
  }

  public func fixed(_ name: String, string valueOfSample: String) throws {
    let wanted = try string(name)
    if wanted != valueOfSample {
      throw RunnerError(
        "The spec asks for \(name) = \(wanted), but the sample always uses \(valueOfSample)."
      )
    }
  }

  public func fixed(_ name: String, int valueOfSample: Int) throws {
    let wanted = try int(name)
    if wanted != valueOfSample {
      throw RunnerError(
        "The spec asks for \(name) = \(wanted), but the sample always uses \(valueOfSample)."
      )
    }
  }

  /// The options that no call above has read.
  public func unread() -> [String] {
    Array(Set(raw.keys).subtracting(readKeys)).sorted()
  }

  private func value(_ name: String) throws -> Any {
    guard let val = raw[name], !(val is NSNull) else {
      throw RunnerError("The case has no option \"\(name)\".")
    }
    readKeys.insert(name)
    return val
  }
}

/// What the sample showed for one step, in the form spec/README.md describes ("Observations").
public struct ValidationRun {
  public let key: String
  public let data: [String: Any]

  public init(key: String, data: [String: Any]) {
    self.key = key
    self.data = data
  }
}

/// Drives the sample of one task through a case. One per task, in `adapters/<task>/`.
@MainActor
public protocol TaskAdapter {
  /// Sets the sample up for `validationCase` through its ViewModel, presents its real SwiftUI
  /// view in `session`, feeds it each step, and returns what its UI state held afterwards, one
  /// `ValidationRun` per step.
  func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
}

/// Metadata for a sample compiled into this validation app.
public struct SampleInfo: Identifiable, Sendable {
  public var id: String { task }
  public let task: String
  public let domain: String
  public let heading: String
  public let path: String

  public init(task: String, domain: String, heading: String, path: String) {
    self.task = task
    self.domain = domain
    self.heading = heading
    self.path = path
  }
}

/// Registration entry emitted by `generate_project.py` into `GeneratedRegistry.swift`.
public struct SampleRegistration {
  public let info: SampleInfo
  public let makeAdapter: @MainActor () -> any TaskAdapter
  public let makeInteractiveView: @MainActor (SampleModelLocator) -> AnyView

  public init(
    info: SampleInfo,
    makeAdapter: @escaping @MainActor () -> any TaskAdapter,
    makeInteractiveView: @escaping @MainActor (SampleModelLocator) -> AnyView
  ) {
    self.info = info
    self.makeAdapter = makeAdapter
    self.makeInteractiveView = makeInteractiveView
  }
}

/// Sanitizes numbers for `JSONSerialization` (which throws an ObjC exception on NaN/Infinity).
public func jsonSafe(_ value: Any) -> Any {
  if let d = value as? Double {
    return d.isFinite ? d : NSNull()
  }
  if let f = value as? Float {
    return f.isFinite ? Double(f) : NSNull()
  }
  if let dict = value as? [String: Any] {
    var out: [String: Any] = [:]
    out.reserveCapacity(dict.count)
    for (k, v) in dict {
      out[k] = jsonSafe(v)
    }
    return out
  }
  if let arr = value as? [Any] {
    return arr.map(jsonSafe)
  }
  return value
}
