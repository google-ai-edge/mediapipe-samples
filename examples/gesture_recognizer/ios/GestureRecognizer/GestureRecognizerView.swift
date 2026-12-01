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
import MediaPipeSampleUI
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Sleek SwiftUI screen for the MediaPipe Gesture Recognizer sample app.
public struct GestureRecognizerView: View {
  @State private var viewModel: GestureRecognizerViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  public init(viewModel: GestureRecognizerViewModel = GestureRecognizerViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      Group {
        switch viewModel.activeTab {
        case .gallery:
          galleryContent
        case .camera:
          cameraContent
        }
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Gesture Recognizer",
            subtitle: viewModel.headerSubtitle
          )
        }
        ToolbarItem(placement: .topBarTrailing) {
          MediaPipeSettingsButton {
            showSettings = true
          }
        }
      }
      .sheet(isPresented: $showSettings) {
        GestureRecognizerSettingsSheet(viewModel: viewModel)
      }
      .task {
        await viewModel.startIfNeeded()
      }
      .onDisappear {
        Task {
          await viewModel.handleDisappear()
        }
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        handlePickedMediaItem(newItem)
      }
    }
  }

  // MARK: - Top Header Controls

  private var topControlStack: some View {
    VStack(spacing: 10) {
      MediaPipeStatusStrip(
        status: viewModel.statusBadge,
        delegateLabel: viewModel.selectedDelegate.shortName,
        latencyMs: viewModel.currentResult?.inferenceTimeMs
      )

      workspaceTabBar

      if let error = viewModel.errorMessage {
        MediaPipeErrorBanner(
          message: error,
          actionLabel: viewModel.isGpuError ? "Use CPU" : "Retry",
          onAction: {
            if viewModel.isGpuError {
              viewModel.triggerSwitchToCpuDelegate()
            } else {
              viewModel.triggerRetry()
            }
          }
        )
        .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
  }

  private var workspaceTabBar: some View {
    HStack(spacing: 4) {
      ForEach(GestureWorkspaceTab.allCases) { tab in
        let isSelected = viewModel.activeTab == tab
        Button {
          viewModel.triggerSelectTab(tab)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: tab.systemImage)
              .font(.caption.weight(.semibold))
            Text(tab.label)
              .font(.subheadline.weight(isSelected ? .semibold : .medium))
          }
          .foregroundStyle(isSelected ? .white : .secondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 8)
          .background(
            Capsule()
              .fill(
                isSelected
                  ? AnyShapeStyle(MediaPipePalette.brandGradient)
                  : AnyShapeStyle(Color.clear)
              )
          )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab_\(tab.rawValue)")
      }
    }
    .padding(3)
    .background(MediaPipePalette.cardBackground, in: Capsule())
    .overlay(Capsule().strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1))
    .sensoryFeedback(.selection, trigger: viewModel.activeTab)
  }

  // MARK: - Gallery Workspace

  private var galleryContent: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        topControlStack

        galleryStageCard

        sampleGallerySection

        GestureResultsCard(
          result: viewModel.galleryResult,
          maxHands: viewModel.numHands,
          isRecognizing: viewModel.isRecognizing
        )
      }
      .padding(.horizontal, 16)
      .padding(.top, 6)
      .padding(.bottom, 20)
      .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
      .animation(.spring(response: 0.34, dampingFraction: 0.84), value: viewModel.galleryResult)
    }
  }

  private var galleryStageCard: some View {
    VStack(spacing: 10) {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(MediaPipePalette.recessedSurface)

        if viewModel.galleryMediaKind == .video, let player = viewModel.videoPlayer {
          VideoPlayerLayerView(player: player)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

          if let result = viewModel.galleryResult, !result.hands.isEmpty {
            let contentSize =
              result.imageSize.width > 0
              ? result.imageSize
              : (viewModel.videoSummary?.videoSize ?? .zero)
            HandSkeletonOverlayCanvas(
              hands: result.hands,
              contentSize: contentSize,
              contentMode: .fit
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .allowsHitTesting(false)
          }
        } else if let image = viewModel.activeImage {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

          if let result = viewModel.galleryResult, !result.hands.isEmpty {
            let contentSize =
              result.imageSize.width > 0
              ? result.imageSize
              : CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            HandSkeletonOverlayCanvas(
              hands: result.hands,
              contentSize: contentSize,
              contentMode: .fit
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .allowsHitTesting(false)
          }
        } else {
          VStack(spacing: 8) {
            Image(systemName: "hand.raised.fingers.spread")
              .font(.system(size: 36))
              .foregroundStyle(MediaPipePalette.tealPrimary)
            Text("Choose a sample photo or pick from Photos")
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 320)
      .overlay(alignment: .topLeading) {
        stageFloatingPill
          .padding(10)
      }
      .overlay(alignment: .bottomTrailing) {
        if viewModel.isRecognizing {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.mini)
              .tint(MediaPipePalette.tealPrimary)
            Text(
              viewModel.galleryMediaKind == .video && viewModel.videoProgressTotal > 0
                ? "\(viewModel.videoProgressCompleted)/\(viewModel.videoProgressTotal)"
                : "Analyzing"
            )
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
          .padding(10)
        }
      }
      .accessibilityIdentifier("gallery_stage")

      if viewModel.galleryMediaKind == .video && viewModel.videoPlayer != nil {
        videoPlaybackControls
      }
    }
    .padding(10)
    .mediaPipeCard(cornerRadius: 22)
  }

  @ViewBuilder
  private var stageFloatingPill: some View {
    if let result = viewModel.galleryResult {
      if let primary = result.primaryHand {
        HStack(spacing: 6) {
          Text(primary.gestureEmoji)
            .font(.subheadline)
          Text(primary.gestureDisplayName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          if primary.gestureScore > 0 {
            Text("\(Int((primary.gestureScore * 100).rounded()))%")
              .font(.caption2.weight(.bold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          if result.hands.count > 1 {
            Text("+\(result.hands.count - 1)")
              .font(.caption2.weight(.semibold).monospacedDigit())
              .foregroundStyle(.secondary)
          }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .accessibilityIdentifier("stage_gesture_pill")
      } else if !viewModel.isRecognizing {
        HStack(spacing: 5) {
          Image(systemName: "hand.raised.slash")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
          Text("No hand detected")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .mediaPipeGlassPill()
        .accessibilityIdentifier("stage_gesture_pill")
      }
    }
  }

  private var videoPlaybackControls: some View {
    HStack(spacing: 10) {
      Button {
        viewModel.toggleVideoPlayback()
      } label: {
        Image(systemName: viewModel.isVideoPlaying ? "pause.fill" : "play.fill")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.white)
          .frame(width: 32, height: 32)
          .background(MediaPipePalette.brandGradient, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(viewModel.isVideoPlaying ? "Pause video" : "Play video")
      .accessibilityIdentifier("video_play_pause_button")

      Slider(
        value: Binding(
          get: { Double(viewModel.videoCurrentTimeMs) },
          set: { viewModel.seekVideo(toMs: Int($0.rounded())) }
        ),
        in: 0...max(viewModel.videoDurationMs, 1)
      )
      .tint(MediaPipePalette.tealPrimary)

      Text(formatMilliseconds(viewModel.videoCurrentTimeMs))
        .font(.caption2.weight(.medium).monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(minWidth: 36, alignment: .trailing)
    }
    .padding(.horizontal, 4)
  }

  private var sampleGallerySection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center) {
        Text("Sample Gestures")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .textCase(.uppercase)
          .tracking(0.5)

        Spacer()

        PhotosPicker(
          selection: $pickedMediaItem,
          matching: .any(of: [.images, .videos]),
          photoLibrary: .shared()
        ) {
          HStack(spacing: 5) {
            Image(systemName: "photo.on.rectangle.angled")
              .font(.caption.weight(.semibold))
            Text("Photos & Videos")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 11)
          .padding(.vertical, 6)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick a photo or video from Photos library")
        .accessibilityIdentifier("pick_media_button")
      }

      HStack(spacing: 8) {
        ForEach(BundledGestureSample.all) { sample in
          let isSelected =
            viewModel.galleryMediaKind == .photo && viewModel.selectedSample == sample
          Button {
            viewModel.triggerSelectSample(sample)
          } label: {
            VStack(spacing: 5) {
              Group {
                if let thumb = viewModel.image(for: sample) {
                  Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                } else {
                  MediaPipePalette.recessedSurface
                }
              }
              .frame(maxWidth: .infinity)
              .frame(height: 62, alignment: sample == .pointingUp ? .top : .center)
              .clipped()
              .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                  .strokeBorder(
                    isSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.cardStroke,
                    lineWidth: isSelected ? 2.5 : 1
                  )
              )
              .overlay(alignment: .topTrailing) {
                if isSelected {
                  Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white, MediaPipePalette.tealPrimary)
                    .padding(3)
                }
              }

              Text("\(sample.emoji) \(sample.label)")
                .font(.caption2.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? MediaPipePalette.tealPrimary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
          }
          .buttonStyle(.plain)
          .frame(maxWidth: .infinity)
          .accessibilityLabel(sample.label)
          .accessibilityIdentifier("sample_\(sample.id)")
        }
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSample)
    }
  }

  // MARK: - Live Camera Workspace

  private var cameraContent: some View {
    VStack(spacing: 12) {
      topControlStack

      cameraStageView
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(.horizontal, 16)
    .padding(.top, 6)
    .padding(.bottom, 16)
  }

  @ViewBuilder
  private var cameraStageView: some View {
    switch viewModel.cameraState {
    case .running, .requestingPermission, .idle:
      ZStack {
        CameraPreviewLayerView(session: viewModel.captureSession)
          .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

        if let liveResult = viewModel.liveResult, !liveResult.hands.isEmpty {
          HandSkeletonOverlayCanvas(
            hands: liveResult.hands,
            contentSize: liveResult.imageSize,
            contentMode: .fill
          )
          .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
          .allowsHitTesting(false)
        }

        if viewModel.cameraState == .requestingPermission {
          ProgressView("Starting camera…")
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .mediaPipeGlassPill()
        }
      }
      .overlay(
        RoundedRectangle(cornerRadius: 22, style: .continuous)
          .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
      )
      .overlay(alignment: .topTrailing) {
        Button {
          viewModel.triggerToggleCameraPosition()
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
              .font(.caption.weight(.semibold))
            Text(viewModel.cameraPosition.displayName)
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(.primary)
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityLabel("Switch front or back camera")
        .accessibilityIdentifier("flip_camera_button")
      }
      .overlay(alignment: .bottom) {
        liveCameraGesturePill
          .padding(12)
      }
      .accessibilityIdentifier("camera_preview_stage")

    case .unavailableOnSimulator:
      ContentUnavailableView {
        Label("Live Camera Unavailable", systemImage: "camera.badge.ellipsis")
      } description: {
        Text(
          "The iOS Simulator does not provide a live camera feed. Switch to Gallery to test bundled gesture photos or media from your Photos library."
        )
      } actions: {
        Button {
          viewModel.triggerSelectTab(.gallery)
        } label: {
          Text("Back to Gallery")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(MediaPipePalette.brandGradient, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("simulator_back_to_gallery_button")
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .mediaPipeCard(cornerRadius: 22)

    case .permissionDenied:
      ContentUnavailableView {
        Label("Camera Access Required", systemImage: "camera.fill")
      } description: {
        Text(
          "Grant camera permission in iOS Settings to recognize hand gestures in real time."
        )
      } actions: {
        Button {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
        } label: {
          Text("Open Settings")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(MediaPipePalette.brandGradient, in: Capsule())
        }
        .buttonStyle(.plain)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .mediaPipeCard(cornerRadius: 22)

    case .failed(let message):
      ContentUnavailableView {
        Label("Camera Error", systemImage: "exclamationmark.triangle.fill")
      } description: {
        Text(message)
      } actions: {
        Button {
          viewModel.triggerRetry()
        } label: {
          Text("Retry")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(MediaPipePalette.brandGradient, in: Capsule())
        }
        .buttonStyle(.plain)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .mediaPipeCard(cornerRadius: 22)
    }
  }

  private var liveCameraGesturePill: some View {
    HStack(spacing: 10) {
      if let primary = viewModel.liveResult?.primaryHand {
        Text(primary.gestureEmoji)
          .font(.title3)
        VStack(alignment: .leading, spacing: 2) {
          Text(primary.gestureDisplayName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          if let handedness = primary.handednessLabel {
            Text("\(handedness) Hand")
              .font(.caption2.weight(.medium))
              .foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 8)
        Text("\(Int((primary.gestureScore * 100).rounded()))%")
          .font(.headline.weight(.bold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.tealPrimary)
          .contentTransition(.numericText())
      } else {
        Image(systemName: "hand.raised")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(MediaPipePalette.tealPrimary)
        Text("Show a hand gesture to the camera")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
    .accessibilityIdentifier("live_gesture_pill")
  }

  // MARK: - Media Picker Loader

  private func handlePickedMediaItem(_ item: PhotosPickerItem) {
    let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    Task {
      if isVideo {
        if let pickedVideo = try? await item.loadTransferable(type: PickedVideoTransferable.self) {
          viewModel.triggerPickedVideo(at: pickedVideo.url)
        }
      } else if let data = try? await item.loadTransferable(type: Data.self) {
        viewModel.triggerPickedImageData(data)
      }
      pickedMediaItem = nil
    }
  }

  private func formatMilliseconds(_ ms: Int) -> String {
    let totalSeconds = max(0, ms / 1_000)
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return String(format: "%d:%02d", minutes, seconds)
  }
}

// MARK: - Transferable Video Wrapper

private struct PickedVideoTransferable: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("gesture_video_\(UUID().uuidString).\(ext)")
      if FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.removeItem(at: destination)
      }
      try FileManager.default.copyItem(at: received.file, to: destination)
      return PickedVideoTransferable(url: destination)
    }
  }
}

// MARK: - Hand Skeleton Canvas Overlay

private struct HandSkeletonOverlayCanvas: View {
  enum ProjectionMode {
    case fit
    case fill
  }

  let hands: [RecognizedHand]
  let contentSize: CGSize
  let contentMode: ProjectionMode

  private static let handColors: [Color] = [
    MediaPipePalette.tealBright,
    Color(red: 1.0, green: 0.54, blue: 0.24),
    Color(red: 0.49, green: 0.42, blue: 1.0),
    Color(red: 0.18, green: 0.82, blue: 0.54),
  ]

  var body: some View {
    Canvas { context, canvasSize in
      guard contentSize.width > 0, contentSize.height > 0 else { return }
      let drawRect = projectedRect(for: contentSize, in: canvasSize)

      for (handIndex, hand) in hands.enumerated() {
        let points = hand.landmarks.map { landmark in
          CGPoint(
            x: drawRect.minX + CGFloat(landmark.x) * drawRect.width,
            y: drawRect.minY + CGFloat(landmark.y) * drawRect.height
          )
        }
        guard points.count >= 21 else { continue }

        let strokeColor = Self.handColors[handIndex % Self.handColors.count]
        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 0
        let handSpan = max(maxX - minX, maxY - minY)

        let lineWidth = min(max(handSpan * 0.022, 1.75), 2.8)
        let jointRadius = min(max(handSpan * 0.025, 2.0), 3.6)
        let tipRadius = min(max(handSpan * 0.032, 2.6), 4.4)
        let wristRadius = min(max(handSpan * 0.030, 2.4), 4.0)
        let haloWidth: CGFloat = handSpan < 100 ? 0.85 : 1.15

        // Draw smooth outer halo for contrast on both bright and dark photos.
        var skeletonPath = Path()
        for connection in HandLandmarkConnection.all {
          guard connection.start < points.count, connection.end < points.count else { continue }
          skeletonPath.move(to: points[connection.start])
          skeletonPath.addLine(to: points[connection.end])
        }

        context.stroke(
          skeletonPath,
          with: .color(.black.opacity(0.28)),
          style: StrokeStyle(lineWidth: lineWidth + 1.8, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
          skeletonPath,
          with: .color(strokeColor),
          style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        )

        // Draw 21 landmark joints scaled to hand size so curled fingers stay crisp.
        for (idx, point) in points.enumerated() {
          let isTip = HandLandmarkConnection.fingertipIndices.contains(idx)
          let isWrist = idx == 0
          let radius: CGFloat = isTip ? tipRadius : (isWrist ? wristRadius : jointRadius)

          let outerRect = CGRect(
            x: point.x - radius - haloWidth,
            y: point.y - radius - haloWidth,
            width: (radius + haloWidth) * 2,
            height: (radius + haloWidth) * 2
          )
          context.fill(Path(ellipseIn: outerRect), with: .color(.white.opacity(0.95)))

          let innerRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
          )
          context.fill(
            Path(ellipseIn: innerRect),
            with: .color(isTip ? MediaPipePalette.tealPrimary : strokeColor)
          )
        }
      }
    }
  }

  private func projectedRect(for imageSize: CGSize, in canvasSize: CGSize) -> CGRect {
    let widthScale = canvasSize.width / imageSize.width
    let heightScale = canvasSize.height / imageSize.height
    let scale = contentMode == .fill ? max(widthScale, heightScale) : min(widthScale, heightScale)
    let scaledWidth = imageSize.width * scale
    let scaledHeight = imageSize.height * scale
    let originX = (canvasSize.width - scaledWidth) / 2.0
    let originY = (canvasSize.height - scaledHeight) / 2.0
    return CGRect(x: originX, y: originY, width: scaledWidth, height: scaledHeight)
  }
}

// MARK: - Gesture Results Card

private struct GestureResultsCard: View {
  let result: GestureRecognitionResult?
  let maxHands: Int
  let isRecognizing: Bool

  private static let handAccentColors: [Color] = [
    MediaPipePalette.tealPrimary,
    Color(red: 0.92, green: 0.44, blue: 0.16),
    Color(red: 0.42, green: 0.35, blue: 0.92),
    Color(red: 0.08, green: 0.65, blue: 0.42),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("Recognized Gestures")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)

        Spacer()

        if let result {
          Text(
            result.hands.isEmpty
              ? "0 Hands"
              : "\(result.hands.count) \(result.hands.count == 1 ? "Hand" : "Hands") · \(result.totalLandmarkCount) pts"
          )
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 9)
          .padding(.vertical, 3.5)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
      }

      if let result, !result.hands.isEmpty {
        VStack(spacing: 10) {
          ForEach(result.hands) { hand in
            HandGestureRow(
              hand: hand,
              showHandIndex: result.hands.count > 1,
              accentColor: Self.handAccentColors[hand.id % Self.handAccentColors.count]
            )
          }
        }
      } else if isRecognizing {
        HStack(spacing: 10) {
          ProgressView()
            .controlSize(.small)
            .tint(MediaPipePalette.tealPrimary)
          Text("Running on-device gesture recognition…")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
      } else {
        HStack(spacing: 10) {
          Image(systemName: "hand.raised.slash")
            .font(.title3)
            .foregroundStyle(.secondary)
          VStack(alignment: .leading, spacing: 2) {
            Text("No Hands Detected")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
            Text("Try another photo or lower the detection confidence threshold in Settings.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
      }

      if let result {
        HStack(spacing: 8) {
          MediaPipeMetricTile(
            label: "Latency",
            value: String(format: "%.1f ms", result.inferenceTimeMs),
            systemImage: "bolt.fill"
          )
          .accessibilityIdentifier("metric_inference_time")

          MediaPipeMetricTile(
            label: "Hands",
            value: "\(result.hands.count) / \(maxHands)",
            systemImage: "hand.raised.fill"
          )
          .accessibilityIdentifier("metric_hands")

          MediaPipeMetricTile(
            label: "Landmarks",
            value: "\(result.totalLandmarkCount)",
            systemImage: "point.3.connected.trianglepath.dotted"
          )
          .accessibilityIdentifier("metric_landmarks")
        }
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("result_card")
  }
}

private struct HandGestureRow: View {
  let hand: RecognizedHand
  let showHandIndex: Bool
  let accentColor: Color

  private var confidenceFraction: Double {
    min(max(Double(hand.gestureScore), 0.0), 1.0)
  }

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      ZStack {
        Circle()
          .fill(MediaPipePalette.tealContainer)
          .frame(width: 44, height: 44)
        Text(hand.gestureEmoji)
          .font(.system(size: 22))
      }

      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if showHandIndex {
            Circle()
              .fill(accentColor)
              .frame(width: 7, height: 7)
          }

          Text(hand.gestureDisplayName)
            .font(.headline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .accessibilityIdentifier("recognized_gesture_label_\(hand.id)")

          if let handedness = hand.handednessLabel {
            Text(
              hand.handednessScore.map {
                "\(handedness) · \(Int(($0 * 100).rounded()))%"
              } ?? handedness
            )
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(MediaPipePalette.recessedSurface, in: Capsule())
            .lineLimit(1)
          }

          Spacer(minLength: 4)

          Text(String(format: "%.1f%%", confidenceFraction * 100.0))
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.tealPrimary)
            .contentTransition(.numericText())
            .accessibilityIdentifier("recognized_gesture_score_\(hand.id)")
        }

        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule()
              .fill(MediaPipePalette.recessedSurface)
            Capsule()
              .fill(MediaPipePalette.brandGradient)
              .frame(width: max(6, proxy.size.width * confidenceFraction))
              .animation(.spring(response: 0.42, dampingFraction: 0.82), value: confidenceFraction)
          }
        }
        .frame(height: 6)
      }
    }
    .padding(10)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(MediaPipePalette.recessedSurface.opacity(0.55))
    )
  }
}

// MARK: - Settings Sheet

private struct GestureRecognizerSettingsSheet: View {
  @Bindable var viewModel: GestureRecognizerViewModel

  @State private var draftDetectionConfidence: Float = 0.5
  @State private var draftPresenceConfidence: Float = 0.5
  @State private var draftTrackingConfidence: Float = 0.5

  var body: some View {
    MediaPipeSettingsSheet(title: "Recognition Settings") {
      Section {
        Stepper(
          value: Binding(
            get: { viewModel.numHands },
            set: { viewModel.triggerUpdateSettings(numHands: $0) }
          ),
          in: GestureRecognizerConfiguration.numHandsRange
        ) {
          HStack {
            Text("Max Hands")
            Spacer()
            Text("\(viewModel.numHands)")
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
        }
        .disabled(viewModel.isModelLoading)
        .accessibilityIdentifier("stepper_num_hands")

        confidenceSliderRow(
          title: "Hand Detection Confidence",
          value: $draftDetectionConfidence,
          accessibilityID: "slider_detection_confidence"
        ) { committed in
          viewModel.triggerUpdateSettings(minHandDetectionConfidence: committed)
        }

        confidenceSliderRow(
          title: "Hand Presence Confidence",
          value: $draftPresenceConfidence,
          accessibilityID: "slider_presence_confidence"
        ) { committed in
          viewModel.triggerUpdateSettings(minHandPresenceConfidence: committed)
        }

        confidenceSliderRow(
          title: "Tracking Confidence",
          value: $draftTrackingConfidence,
          accessibilityID: "slider_tracking_confidence"
        ) { committed in
          viewModel.triggerUpdateSettings(minTrackingConfidence: committed)
        }

        if !viewModel.hasDefaultThresholds {
          Button("Reset Thresholds to Defaults") {
            draftDetectionConfidence = 0.5
            draftPresenceConfidence = 0.5
            draftTrackingConfidence = 0.5
            viewModel.triggerResetDefaults()
          }
          .font(.subheadline.weight(.medium))
          .foregroundStyle(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("reset_thresholds_button")
        }
      } header: {
        Text("Detection")
      } footer: {
        Text(
          "Lower thresholds detect more distant or partially occluded hands; higher thresholds reduce false positives."
        )
      }

      if GestureRecognizerViewModel.supportedUIDelegates.count > 1 {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.triggerUpdateSettings(delegate: $0) }
            )
          ) {
            ForEach(GestureRecognizerViewModel.supportedUIDelegates) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        } footer: {
          Text(
            "Hand landmarker models run on the selected accelerator (CPU XNNPACK or GPU Metal)."
          )
        }
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Running Mode", value: viewModel.activeRunningMode.displayName)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.0f ms", loadMs))
        }
      }
    }
    .onAppear {
      draftDetectionConfidence = viewModel.minHandDetectionConfidence
      draftPresenceConfidence = viewModel.minHandPresenceConfidence
      draftTrackingConfidence = viewModel.minTrackingConfidence
    }
  }

  private func confidenceSliderRow(
    title: String,
    value: Binding<Float>,
    accessibilityID: String,
    onCommit: @escaping (Float) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
          .font(.subheadline)
        Spacer()
        Text("\(Int((value.wrappedValue * 100).rounded()))%")
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.tealPrimary)
      }
      Slider(
        value: value,
        in: GestureRecognizerConfiguration.confidenceRange,
        step: 0.05
      ) { editing in
        if !editing {
          onCommit(value.wrappedValue)
        }
      }
      .tint(MediaPipePalette.tealPrimary)
      .accessibilityIdentifier(accessibilityID)
    }
    .padding(.vertical, 2)
  }
}

// MARK: - AVFoundation Layer Wrappers

private struct CameraPreviewLayerView: UIViewRepresentable {
  let session: AVCaptureSession

  final class PreviewContainerView: UIView {
    override class var layerClass: AnyClass {
      AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
      // Safe because `layerClass` is overridden above.
      layer as! AVCaptureVideoPreviewLayer
    }
  }

  func makeUIView(context: Context) -> PreviewContainerView {
    let view = PreviewContainerView()
    view.backgroundColor = .black
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }

  func updateUIView(_ uiView: PreviewContainerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
  }
}

private struct VideoPlayerLayerView: UIViewRepresentable {
  let player: AVPlayer

  final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass {
      AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
      // Safe because `layerClass` is overridden above.
      layer as! AVPlayerLayer
    }
  }

  func makeUIView(context: Context) -> PlayerContainerView {
    let view = PlayerContainerView()
    view.backgroundColor = .clear
    view.playerLayer.player = player
    view.playerLayer.videoGravity = .resizeAspect
    return view
  }

  func updateUIView(_ uiView: PlayerContainerView, context: Context) {
    if uiView.playerLayer.player !== player {
      uiView.playerLayer.player = player
    }
  }
}

#Preview {
  GestureRecognizerView()
}
