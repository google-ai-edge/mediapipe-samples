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

/// Cross-platform looping video player backed by `AVPlayerLayer`, reporting periodic playback
/// timestamps in milliseconds for synchronized Vision overlay rendering.
public struct MediaPipeVideoPlayerView: View {
  public let url: URL
  public let videoGravity: AVLayerVideoGravity
  public let isMuted: Bool
  public let onPlaybackTimeMs: (@MainActor (Int) -> Void)?

  public init(
    url: URL,
    videoGravity: AVLayerVideoGravity = .resizeAspect,
    isMuted: Bool = true,
    onPlaybackTimeMs: (@MainActor (Int) -> Void)? = nil
  ) {
    self.url = url
    self.videoGravity = videoGravity
    self.isMuted = isMuted
    self.onPlaybackTimeMs = onPlaybackTimeMs
  }

  public var body: some View {
    #if canImport(UIKit)
    VideoPlayerRepresentable_iOS(
      url: url,
      videoGravity: videoGravity,
      isMuted: isMuted,
      onPlaybackTimeMs: onPlaybackTimeMs
    )
    #elseif canImport(AppKit)
    VideoPlayerRepresentable_macOS(
      url: url,
      videoGravity: videoGravity,
      isMuted: isMuted,
      onPlaybackTimeMs: onPlaybackTimeMs
    )
    #else
    Color.clear
    #endif
  }
}

@MainActor
private final class LoopingVideoPlayerController {
  private var currentURL: URL?
  private var player: AVPlayer?
  private var timeObserver: Any?
  nonisolated(unsafe) private var endObserver: NSObjectProtocol?
  private var playbackCallback: (@MainActor (Int) -> Void)?

  func configure(
    layer: AVPlayerLayer,
    url: URL,
    videoGravity: AVLayerVideoGravity,
    isMuted: Bool,
    onPlaybackTimeMs: (@MainActor (Int) -> Void)?
  ) {
    playbackCallback = onPlaybackTimeMs
    layer.videoGravity = videoGravity
    player?.isMuted = isMuted

    guard currentURL != url else { return }
    tearDown(layer: layer)
    currentURL = url

    let item = AVPlayerItem(url: url)
    let avPlayer = AVPlayer(playerItem: item)
    avPlayer.isMuted = isMuted
    layer.player = avPlayer
    player = avPlayer

    let interval = CMTime(value: 100, timescale: 1000)
    timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
      [weak self] time in
      let seconds = CMTimeGetSeconds(time)
      guard seconds.isFinite && seconds >= 0 else { return }
      let ms = Int((seconds * 1_000.0).rounded())
      Task { @MainActor [weak self] in
        self?.playbackCallback?(ms)
      }
    }

    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.player?.seek(to: .zero)
        self?.player?.play()
      }
    }

    avPlayer.play()
  }

  func tearDown(layer: AVPlayerLayer?) {
    if let timeObserver, let player {
      player.removeTimeObserver(timeObserver)
    }
    timeObserver = nil
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
    }
    endObserver = nil
    player?.pause()
    player = nil
    layer?.player = nil
    currentURL = nil
  }

  deinit {
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
    }
  }
}

#if canImport(UIKit)
private struct VideoPlayerRepresentable_iOS: UIViewRepresentable {
  let url: URL
  let videoGravity: AVLayerVideoGravity
  let isMuted: Bool
  let onPlaybackTimeMs: (@MainActor (Int) -> Void)?

  final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
      layer as! AVPlayerLayer
    }

    let controller = LoopingVideoPlayerController()
  }

  func makeUIView(context: Context) -> PlayerContainerView {
    let view = PlayerContainerView()
    view.backgroundColor = .clear
    view.controller.configure(
      layer: view.playerLayer,
      url: url,
      videoGravity: videoGravity,
      isMuted: isMuted,
      onPlaybackTimeMs: onPlaybackTimeMs
    )
    return view
  }

  func updateUIView(_ uiView: PlayerContainerView, context: Context) {
    uiView.controller.configure(
      layer: uiView.playerLayer,
      url: url,
      videoGravity: videoGravity,
      isMuted: isMuted,
      onPlaybackTimeMs: onPlaybackTimeMs
    )
  }

  static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
    uiView.controller.tearDown(layer: uiView.playerLayer)
  }
}
#elseif canImport(AppKit)
private struct VideoPlayerRepresentable_macOS: NSViewRepresentable {
  let url: URL
  let videoGravity: AVLayerVideoGravity
  let isMuted: Bool
  let onPlaybackTimeMs: (@MainActor (Int) -> Void)?

  final class PlayerContainerView: NSView {
    let playerLayer = AVPlayerLayer()
    let controller = LoopingVideoPlayerController()

    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      wantsLayer = true
      let rootLayer = CALayer()
      rootLayer.backgroundColor = NSColor.clear.cgColor
      rootLayer.addSublayer(playerLayer)
      layer = rootLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
      super.layout()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      playerLayer.frame = bounds
      CATransaction.commit()
    }
  }

  func makeNSView(context: Context) -> PlayerContainerView {
    let view = PlayerContainerView(frame: .zero)
    view.controller.configure(
      layer: view.playerLayer,
      url: url,
      videoGravity: videoGravity,
      isMuted: isMuted,
      onPlaybackTimeMs: onPlaybackTimeMs
    )
    return view
  }

  func updateNSView(_ nsView: PlayerContainerView, context: Context) {
    nsView.controller.configure(
      layer: nsView.playerLayer,
      url: url,
      videoGravity: videoGravity,
      isMuted: isMuted,
      onPlaybackTimeMs: onPlaybackTimeMs
    )
    nsView.needsLayout = true
  }

  static func dismantleNSView(_ nsView: PlayerContainerView, coordinator: ()) {
    nsView.controller.tearDown(layer: nsView.playerLayer)
  }
}
#endif
