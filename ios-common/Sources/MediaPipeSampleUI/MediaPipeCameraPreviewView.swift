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

import AVFoundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Cross-platform SwiftUI view hosting an `AVCaptureVideoPreviewLayer` for live camera Vision
/// samples on iOS (`UIViewRepresentable`) and macOS (`NSViewRepresentable`).
public struct MediaPipeCameraPreviewView: View {
  public let session: AVCaptureSession
  public let videoGravity: AVLayerVideoGravity
  public let isMirrored: Bool?

  public init(
    session: AVCaptureSession,
    videoGravity: AVLayerVideoGravity = .resizeAspectFill,
    isMirrored: Bool? = nil
  ) {
    self.session = session
    self.videoGravity = videoGravity
    self.isMirrored = isMirrored
  }

  public var body: some View {
    #if canImport(UIKit)
    CameraPreviewRepresentable_iOS(
      session: session,
      videoGravity: videoGravity,
      isMirrored: isMirrored
    )
    #elseif canImport(AppKit)
    CameraPreviewRepresentable_macOS(
      session: session,
      videoGravity: videoGravity,
      isMirrored: isMirrored
    )
    #else
    Color.black
    #endif
  }
}

#if canImport(UIKit)
private struct CameraPreviewRepresentable_iOS: UIViewRepresentable {
  let session: AVCaptureSession
  let videoGravity: AVLayerVideoGravity
  let isMirrored: Bool?

  final class PreviewContainerView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
      layer as! AVCaptureVideoPreviewLayer
    }
  }

  func makeUIView(context: Context) -> PreviewContainerView {
    let view = PreviewContainerView()
    view.backgroundColor = .black
    view.previewLayer.session = session
    view.previewLayer.videoGravity = videoGravity
    MediaPipeCameraSupport.configurePreviewConnection(
      view.previewLayer.connection,
      isMirrored: isMirrored
    )
    return view
  }

  func updateUIView(_ uiView: PreviewContainerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
    if uiView.previewLayer.videoGravity != videoGravity {
      uiView.previewLayer.videoGravity = videoGravity
    }
    MediaPipeCameraSupport.configurePreviewConnection(
      uiView.previewLayer.connection,
      isMirrored: isMirrored
    )
  }
}
#elseif canImport(AppKit)
private struct CameraPreviewRepresentable_macOS: NSViewRepresentable {
  let session: AVCaptureSession
  let videoGravity: AVLayerVideoGravity
  let isMirrored: Bool?

  final class PreviewContainerView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    var desiredMirrored: Bool?
    private nonisolated(unsafe) var startObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      wantsLayer = true
      let rootLayer = CALayer()
      rootLayer.backgroundColor = NSColor.black.cgColor
      rootLayer.addSublayer(previewLayer)
      layer = rootLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    deinit {
      if let startObserver {
        NotificationCenter.default.removeObserver(startObserver)
      }
    }

    func observeSession(_ session: AVCaptureSession) {
      if let startObserver {
        NotificationCenter.default.removeObserver(startObserver)
      }
      startObserver = NotificationCenter.default.addObserver(
        forName: AVCaptureSession.didStartRunningNotification,
        object: session,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.applyConnectionConfiguration()
        }
      }
    }

    func applyConnectionConfiguration() {
      MediaPipeCameraSupport.configurePreviewConnection(
        previewLayer.connection,
        isMirrored: desiredMirrored
      )
    }

    override func layout() {
      super.layout()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      previewLayer.frame = bounds
      CATransaction.commit()
      applyConnectionConfiguration()
    }
  }

  func makeNSView(context: Context) -> PreviewContainerView {
    let view = PreviewContainerView(frame: .zero)
    view.desiredMirrored = isMirrored
    view.previewLayer.session = session
    view.previewLayer.videoGravity = videoGravity
    view.observeSession(session)
    view.applyConnectionConfiguration()
    return view
  }

  func updateNSView(_ nsView: PreviewContainerView, context: Context) {
    nsView.desiredMirrored = isMirrored
    if nsView.previewLayer.session !== session {
      nsView.previewLayer.session = session
      nsView.observeSession(session)
    }
    if nsView.previewLayer.videoGravity != videoGravity {
      nsView.previewLayer.videoGravity = videoGravity
    }
    nsView.applyConnectionConfiguration()
    nsView.needsLayout = true
  }
}
#endif
