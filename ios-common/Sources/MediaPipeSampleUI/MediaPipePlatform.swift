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

import SwiftUI
#if canImport(AVFAudio)
import AVFAudio
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Cross-platform microphone authorization status mapped from `AVAudioApplication`.
public enum MediaPipeMicrophonePermission: Equatable, Sendable {
  case undetermined
  case granted
  case denied
}

/// System privacy settings pane deep-linked when hardware permission is denied.
public enum MediaPipePrivacySettingsPane: Equatable, Sendable {
  case microphone
  case camera

  /// Deep-link URL for System Settings Privacy & Security on macOS.
  public var macOSSettingsURL: URL {
    switch self {
    case .microphone:
      return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
    case .camera:
      return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
    }
  }
}

/// Shared UIKit/AppKit and audio-permission helpers used across MediaPipe Apple samples.
public enum MediaPipePlatform {
  /// Copies `text` to the system clipboard on iOS or macOS.
  @MainActor
  public static func copyToClipboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    copyToClipboard(text, pasteboard: .general)
    #endif
  }

  #if canImport(AppKit)
  @MainActor
  internal static func copyToClipboard(_ text: String, pasteboard: NSPasteboard) {
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
  }
  #endif

  /// Dismisses active text-input focus on iOS or macOS.
  @MainActor
  public static func dismissKeyboard() {
    #if canImport(UIKit)
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder),
      to: nil,
      from: nil,
      for: nil
    )
    #elseif canImport(AppKit)
    NSApp?.keyWindow?.makeFirstResponder(nil)
    #endif
  }

  /// Opens the app's Settings page on iOS or the requested Privacy pane in System Settings on macOS.
  @MainActor
  public static func openPrivacySettings(pane: MediaPipePrivacySettingsPane = .microphone) {
    #if canImport(UIKit)
    if let url = URL(string: UIApplication.openSettingsURLString) {
      UIApplication.shared.open(url)
    }
    #elseif canImport(AppKit)
    NSWorkspace.shared.open(pane.macOSSettingsURL)
    #endif
  }

  /// Returns the current microphone permission status on iOS 17+ / macOS 14+.
  public static func microphonePermissionStatus() -> MediaPipeMicrophonePermission {
    #if canImport(AVFAudio)
    switch AVAudioApplication.shared.recordPermission {
    case .granted:
      return .granted
    case .denied:
      return .denied
    case .undetermined:
      return .undetermined
    @unknown default:
      return .undetermined
    }
    #else
    return .undetermined
    #endif
  }

  /// Requests microphone access if undetermined and returns whether access is granted.
  public static func requestMicrophoneAccess() async -> Bool {
    #if canImport(AVFAudio)
    switch AVAudioApplication.shared.recordPermission {
    case .granted:
      return true
    case .denied:
      return false
    case .undetermined:
      return await AVAudioApplication.requestRecordPermission()
    @unknown default:
      return false
    }
    #else
    return false
    #endif
  }

  /// Returns `true` when the app process is hosted by XCTest (for example, `xcodebuild test`).
  ///
  /// Sample `@main` apps use this to skip automatic background model loading and startup
  /// inference while acting as an XCTest `TEST_HOST`, preventing concurrent access to shared
  /// on-disk weight caches (such as LiteRT-LM `.xnnpack_cache` files) during unit tests.
  public static var isRunningUnitTests: Bool {
    isRunningUnitTests(
      environment: ProcessInfo.processInfo.environment,
      hasXCTestCaseClass: NSClassFromString("XCTestCase") != nil
    )
  }

  internal static func isRunningUnitTests(
    environment: [String: String],
    hasXCTestCaseClass: Bool
  ) -> Bool {
    hasXCTestCaseClass
      || environment["XCTestConfigurationFilePath"] != nil
      || environment["XCTestBundlePath"] != nil
      || environment["XCTestSessionIdentifier"] != nil
  }
}

extension Scene {
  /// Applies sensible desktop default window sizing on macOS while remaining a no-op on iOS.
  public func mediaPipeSampleWindow(
    width: CGFloat = 540,
    height: CGFloat = 820
  ) -> some Scene {
    #if os(macOS)
    self.defaultSize(width: width, height: height)
    #else
    self
    #endif
  }
}
