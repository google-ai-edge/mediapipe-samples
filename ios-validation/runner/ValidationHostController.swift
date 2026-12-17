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
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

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
  #if canImport(AppKit)
  public weak var hostedMacOSWindow: NSWindow?
  #endif

  private init() {}

  /// Mounts a sample's real SwiftUI view into the validation app window and waits briefly for layout.
  public func present<V: View>(_ view: V) async {
    activeSampleView = AnyView(view)
    #if canImport(AppKit)
    targetMacOSWindow()?.displayIfNeeded()
    #endif
    try? await Task.sleep(for: .milliseconds(120))
  }

  /// Clears the currently mounted sample view so its ViewModel and MediaPipe resources deallocate.
  public func clear() async {
    activeSampleView = nil
    try? await Task.sleep(for: .milliseconds(50))
  }

  /// Captures a PNG screenshot of the app's key/offscreen window after allowing SwiftUI animations/layout to settle.
  public func captureWindowScreenshot() async -> Data? {
    #if canImport(UIKit)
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
    #elseif canImport(AppKit)
    try? await Task.sleep(for: .milliseconds(350))
    guard let window = targetMacOSWindow(), let contentView = window.contentView else { return nil }
    window.layoutIfNeeded()
    contentView.layoutSubtreeIfNeeded()
    window.displayIfNeeded()

    let bounds = contentView.bounds
    guard bounds.width > 0, bounds.height > 0 else { return nil }

    if let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) {
      contentView.cacheDisplay(in: bounds, to: rep)
      if let pngData = rep.representation(using: .png, properties: [:]) {
        return pngData
      }
    }

    contentView.wantsLayer = true
    let scale = max(window.backingScaleFactor, 1.0)
    let pixelWidth = max(1, Int((bounds.width * scale).rounded()))
    let pixelHeight = max(1, Int((bounds.height * scale).rounded()))
    guard
      let fallbackRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ),
      let graphicsContext = NSGraphicsContext(bitmapImageRep: fallbackRep)
    else {
      return nil
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext
    defer { NSGraphicsContext.restoreGraphicsState() }
    graphicsContext.cgContext.scaleBy(x: scale, y: scale)
    contentView.layer?.render(in: graphicsContext.cgContext)
    return fallbackRep.representation(using: .png, properties: [:])
    #else
    return nil
    #endif
  }

  #if canImport(UIKit)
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
  #elseif canImport(AppKit)
  private func targetMacOSWindow() -> NSWindow? {
    if let hosted = hostedMacOSWindow, (hosted.contentView?.bounds.width ?? 0) > 0 {
      return hosted
    }
    let app = NSApplication.shared
    if let key = app.keyWindow, (key.contentView?.bounds.width ?? 0) > 0 {
      return key
    }
    if let main = app.mainWindow, (main.contentView?.bounds.width ?? 0) > 0 {
      return main
    }
    if let sized = app.windows.first(where: { ($0.contentView?.bounds.width ?? 0) > 0 }) {
      return sized
    }
    return app.windows.first
  }
  #endif
}
