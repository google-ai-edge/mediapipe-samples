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
import SwiftUI
import Testing
@testable import MediaPipeSampleUI

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

@Suite("MediaPipePlatform & Navigation Helpers")
struct MediaPipePlatformTests {
  #if canImport(AppKit)
  @Test @MainActor func copyToClipboardWritesAndOverwritesPasteboard() {
    let pasteboard = NSPasteboard.withUniqueName()
    MediaPipePlatform.copyToClipboard("First value", pasteboard: pasteboard)
    #expect(pasteboard.string(forType: .string) == "First value")

    MediaPipePlatform.copyToClipboard("Updated value", pasteboard: pasteboard)
    #expect(pasteboard.string(forType: .string) == "Updated value")
  }
  #endif

  @Test func privacySettingsURLsTargetExpectedPanes() {
    let micURL = MediaPipePrivacySettingsPane.microphone.macOSSettingsURL
    #expect(micURL.scheme == "x-apple.systempreferences")
    #expect(micURL.absoluteString.contains("Privacy_Microphone"))

    let camURL = MediaPipePrivacySettingsPane.camera.macOSSettingsURL
    #expect(camURL.scheme == "x-apple.systempreferences")
    #expect(camURL.absoluteString.contains("Privacy_Camera"))
  }

  @Test @MainActor func dismissKeyboardIsSafeWithoutKeyWindow() {
    MediaPipePlatform.dismissKeyboard()
  }

  @Test func microphonePermissionStatusReturnsValidCase() {
    let status = MediaPipePlatform.microphonePermissionStatus()
    #expect(status == .undetermined || status == .granted || status == .denied)
  }

  @Test @MainActor func navigationBarModifierAttachesWithDefaultAndCustomLabel() {
    let defaultModifier = MediaPipeNavigationBarModifier(
      title: "Sample",
      subtitle: "Model · CPU",
      onSettings: {}
    )
    #expect(defaultModifier.settingsAccessibilityLabel == "Model & hardware settings")

    let customView = Text("Body")
      .mediaPipeNavigationBar(
        title: "Sample",
        subtitle: nil,
        settingsAccessibilityLabel: "Custom settings",
        onSettings: {}
      )
    _ = customView
  }

  @Test func isRunningUnitTestsDetectsXCTestHostSignals() {
    #expect(MediaPipePlatform.isRunningUnitTests(environment: [:], hasXCTestCaseClass: false) == false)
    #expect(MediaPipePlatform.isRunningUnitTests(environment: [:], hasXCTestCaseClass: true) == true)
    #expect(
      MediaPipePlatform.isRunningUnitTests(
        environment: ["XCTestConfigurationFilePath": ""],
        hasXCTestCaseClass: false
      ) == true
    )
    #expect(
      MediaPipePlatform.isRunningUnitTests(
        environment: ["XCTestBundlePath": "Contents/PlugIns/FooTests.xctest"],
        hasXCTestCaseClass: false
      ) == true
    )
    #expect(
      MediaPipePlatform.isRunningUnitTests(
        environment: ["XCTestSessionIdentifier": "abc"],
        hasXCTestCaseClass: false
      ) == true
    )
  }

  @Test @MainActor func delegateStatusSymbolNamesResolveToValidSystemSymbols() {
    let cpuSymbol = MediaPipeStatusStrip.delegateSymbolName(for: "CPU")
    let gpuSymbol = MediaPipeStatusStrip.delegateSymbolName(for: "GPU")
    let lowercaseGpuSymbol = MediaPipeStatusStrip.delegateSymbolName(for: "Metal gpu")

    #expect(cpuSymbol == "cpu")
    #expect(gpuSymbol == "cpu.fill")
    #expect(lowercaseGpuSymbol == "cpu.fill")

    for symbol in [cpuSymbol, gpuSymbol] {
      #if canImport(AppKit)
      #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
      #elseif canImport(UIKit)
      #expect(UIImage(systemName: symbol) != nil)
      #endif
    }
  }
}
