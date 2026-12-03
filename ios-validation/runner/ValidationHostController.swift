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

import Observation
import SwiftUI
import UIKit

/// Hosts the active sample SwiftUI view during automated validation runs so screenshots capture
/// what a user of the sample sees.
@Observable
@MainActor
public final class ValidationHostController {
  public static let shared = ValidationHostController()

  public var activeSampleView: AnyView?
  public var activeCaseId: String?
  public var statusText: String = "Idle"
  public var isAutomatedRun: Bool = false

  private init() {}

  /// Mounts a sample's real SwiftUI view into the validation app window and waits briefly for layout.
  public func present<V: View>(_ view: V) async {
    activeSampleView = AnyView(view)
    try? await Task.sleep(for: .milliseconds(120))
  }

  /// Clears the currently mounted sample view so its ViewModel and MediaPipe resources deallocate.
  public func clear() async {
    activeSampleView = nil
    try? await Task.sleep(for: .milliseconds(50))
  }

  /// Captures a PNG screenshot of the app's key window after allowing SwiftUI animations/layout to settle.
  public func captureWindowScreenshot() async -> Data? {
    try? await Task.sleep(for: .milliseconds(350))
    guard let window = keyWindow() else { return nil }
    window.layoutIfNeeded()
    let bounds = window.bounds
    guard bounds.width > 0, bounds.height > 0 else { return nil }

    let renderer = UIGraphicsImageRenderer(bounds: bounds)
    let image = renderer.image { ctx in
      if !window.drawHierarchy(in: bounds, afterScreenUpdates: true) {
        window.layer.render(in: ctx.cgContext)
      }
    }
    return image.pngData()
  }

  private func keyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes where scene.activationState == .foregroundActive {
      if let key = scene.windows.first(where: \.isKeyWindow) {
        return key
      }
      if let first = scene.windows.first {
        return first
      }
    }
    return scenes.first?.windows.first
  }
}
