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

/// Sleek SwiftUI screen for the MediaPipe Hand Landmarker sample app.
public struct HandLandmarkerView: View {
  @State private var viewModel: HandLandmarkerViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  public init(viewModel: HandLandmarkerViewModel = HandLandmarkerViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.activeFrameResult?.inferenceTimeMs
          )

          if let error = viewModel.errorMessage {
            MediaPipeErrorBanner(
              message: error,
              actionLabel: viewModel.isGpuError ? "Use CPU" : "Retry",
              onAction: {
                if viewModel.isGpuError {
                  viewModel.switchToCpuDelegate()
                } else {
                  viewModel.retryInitialization()
                }
              }
            )
            .transition(.move(edge: .top).combined(with: .opacity))
          }

          sourcePicker

          switch viewModel.inputSource {
          case .gallery:
            galleryWorkspace
          case .camera:
            cameraWorkspace
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 18)
        .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.24), value: viewModel.inputSource)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Hand Landmarker",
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
        HandLandmarkerSettingsSheet(viewModel: viewModel)
      }
      .onAppear {
        viewModel.handleViewAppear()
      }
      .onDisappear {
        viewModel.handleViewDisappear()
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        Task {
          await handlePickedMediaItem(newItem)
          pickedMediaItem = nil
        }
      }
    }
  }

  // MARK: - Source Picker

  private var sourcePicker: some View {
    Picker(
      "Input Source",
      selection: Binding(
        get: { viewModel.inputSource },
        set: { viewModel.selectInputSource($0) }
      )
    ) {
      ForEach(HandLandmarkerInputSource.allCases) { source in
        Text(source.label).tag(source)
      }
    }
    .pickerStyle(.segmented)
    .accessibilityIdentifier("input_source_picker")
  }

  // MARK: - Gallery Workspace

  private var galleryWorkspace: some View {
    VStack(alignment: .leading, spacing: 10) {
      galleryStageCard
      sampleStripCard
      DetectedHandsResultCard(
        result: viewModel.activeFrameResult,
        maxHands: viewModel.numHands,
        isBusy: viewModel.isBusy
      )
    }
  }

  private var galleryStageCard: some View {
    ZStack {
      MediaPipePalette.recessedSurface

      if let videoURL = viewModel.activeVideoURL {
        AnnotatedVideoStage(
          url: videoURL,
          frameResult: viewModel.activeFrameResult,
          videoSize: viewModel.videoResult?.videoSize ?? .zero,
          onTimeUpdate: { seconds in
            viewModel.updateVideoPlaybackTime(seconds)
          }
        )
      } else if let image = viewModel.displayImage {
        Color.clear
          .overlay {
            Image(uiImage: image)
              .resizable()
              .scaledToFill()
              .blur(radius: 28)
              .overlay(MediaPipePalette.recessedSurface.opacity(0.28))
          }
          .clipped()

        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .overlay {
            if let hands = viewModel.activeFrameResult?.hands, !hands.isEmpty {
              HandSkeletonCanvas(hands: hands, mapping: .directFit)
            }
          }
      } else {
        VStack(spacing: 8) {
          Image(systemName: "hand.raised.slash")
            .font(.title2)
            .foregroundStyle(.secondary)
          Text("Select a sample photo or pick media from your library.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding()
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 365)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(alignment: .topLeading) {
      if let result = viewModel.activeFrameResult {
        handCountOverlayPill(count: result.handCount)
          .padding(10)
      }
    }
    .overlay(alignment: .topTrailing) {
      if viewModel.isBusy {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.mini)
            .tint(MediaPipePalette.tealPrimary)
          if let progress = viewModel.videoAnalysisProgress {
            Text("\(Int((progress * 100).rounded()))%")
              .font(.caption2.weight(.semibold).monospacedDigit())
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .padding(10)
      }
    }
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("gallery_stage_card")
  }

  private var sampleStripCard: some View {
    HStack(spacing: 10) {
      ForEach(BundledHandPhoto.all) { photo in
        let isSelected = !viewModel.isUsingCustomPhoto && viewModel.selectedSamplePhoto == photo
        Button {
          viewModel.selectSamplePhoto(photo)
        } label: {
          VStack(spacing: 5) {
            Group {
              if let thumb = viewModel.thumbnail(for: photo) {
                Image(uiImage: thumb)
                  .resizable()
                  .scaledToFill()
              } else {
                MediaPipePalette.recessedSurface
              }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                  isSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.cardStroke,
                  lineWidth: isSelected ? 2.5 : 1
                )
            )
            .overlay(alignment: .topTrailing) {
              if isSelected {
                Image(systemName: "checkmark.circle.fill")
                  .font(.system(size: 15, weight: .bold))
                  .foregroundStyle(.white, MediaPipePalette.tealPrimary)
                  .offset(x: 3, y: -3)
              }
            }

            Text(photo.label)
              .font(.caption2.weight(isSelected ? .semibold : .medium))
              .foregroundStyle(isSelected ? MediaPipePalette.tealPrimary : .secondary)
              .lineLimit(1)
          }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(photo.label)
        .accessibilityIdentifier("sample_photo_\(photo.id)")
      }

      let isCustomSelected = viewModel.isUsingCustomPhoto
      PhotosPicker(
        selection: $pickedMediaItem,
        matching: .any(of: [.images, .videos]),
        photoLibrary: .shared()
      ) {
        VStack(spacing: 5) {
          ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(MediaPipePalette.tealContainer)
            Image(systemName: "photo.on.rectangle.angled")
              .font(.title3.weight(.semibold))
              .foregroundStyle(MediaPipePalette.onTealContainer)
          }
          .frame(maxWidth: .infinity)
          .frame(height: 52)
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(
                isCustomSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.cardStroke,
                lineWidth: isCustomSelected ? 2.5 : 1
              )
          )

          Text("Library")
            .font(.caption2.weight(isCustomSelected ? .semibold : .medium))
            .foregroundStyle(
              isCustomSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.onTealContainer
            )
            .lineLimit(1)
        }
      }
      .buttonStyle(.plain)
      .frame(maxWidth: .infinity)
      .accessibilityLabel("Pick photo or video from library")
      .accessibilityIdentifier("pick_media_button")
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 10)
    .mediaPipeCard(cornerRadius: 18)
    .sensoryFeedback(.selection, trigger: viewModel.activeMediaLabel)
  }

  // MARK: - Camera Workspace

  private var cameraWorkspace: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch viewModel.cameraState {
      case .unavailable:
        cameraUnavailableCard(
          title: "Camera Unavailable",
          systemImage: "camera.fill",
          description:
            "Live camera hand landmarking requires a physical iPhone or iPad. Switch to Gallery to explore bundled sample photos or pick media from your library.",
          actionTitle: "Switch to Gallery"
        ) {
          viewModel.selectInputSource(.gallery)
        }
      case .permissionDenied:
        cameraUnavailableCard(
          title: "Camera Access Needed",
          systemImage: "lock.shield",
          description:
            "Allow camera access in Settings to detect 21 hand landmarks in real time.",
          actionTitle: "Open Settings"
        ) {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
        }
      case .failed(let message):
        cameraUnavailableCard(
          title: "Camera Error",
          systemImage: "exclamationmark.triangle",
          description: message,
          actionTitle: "Switch to Gallery"
        ) {
          viewModel.selectInputSource(.gallery)
        }
      case .idle, .starting, .running:
        liveCameraPreviewCard
        DetectedHandsResultCard(
          result: viewModel.activeFrameResult,
          maxHands: viewModel.numHands,
          isBusy: viewModel.cameraState == .starting || viewModel.isModelLoading
        )
      }
    }
  }

  private var liveCameraPreviewCard: some View {
    ZStack {
      Color.black

      CameraPreviewRepresentable(session: viewModel.cameraController.session)

      if let result = viewModel.activeFrameResult, !result.hands.isEmpty {
        HandSkeletonCanvas(
          hands: result.hands,
          mapping: .aspectFill(imageSize: result.imageSize)
        )
      }

      if viewModel.cameraState == .starting {
        ProgressView("Starting camera…")
          .tint(.white)
          .foregroundStyle(.white)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .background(.ultraThinMaterial, in: Capsule())
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 440)
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .overlay(alignment: .topLeading) {
      handCountOverlayPill(count: viewModel.activeFrameResult?.handCount ?? 0)
        .padding(12)
    }
    .overlay(alignment: .topTrailing) {
      Button {
        viewModel.toggleCameraPosition()
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
            .font(.caption.weight(.semibold))
          Text(viewModel.cameraPosition.label)
            .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .mediaPipeGlassPill()
      }
      .buttonStyle(.plain)
      .padding(12)
      .accessibilityLabel("Switch camera lens")
      .accessibilityIdentifier("switch_camera_button")
    }
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityIdentifier("camera_preview_card")
  }

  private func cameraUnavailableCard(
    title: String,
    systemImage: String,
    description: String,
    actionTitle: String,
    action: @escaping () -> Void
  ) -> some View {
    VStack(spacing: 16) {
      ContentUnavailableView {
        Label(title, systemImage: systemImage)
          .foregroundStyle(MediaPipePalette.tealPrimary)
      } description: {
        Text(description)
      } actions: {
        Button(action: action) {
          Text(actionTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(MediaPipePalette.brandGradient, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("camera_fallback_action")
      }
    }
    .frame(maxWidth: .infinity)
    .frame(minHeight: 360)
    .padding(16)
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityIdentifier("camera_unavailable_card")
  }

  private func handCountOverlayPill(count: Int) -> some View {
    let label =
      count == 0 ? "No Hands" : (count == 1 ? "1 Hand" : "\(count) Hands")
    return HStack(spacing: 5) {
      Image(systemName: count > 0 ? "hand.raised.fill" : "hand.raised")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(count > 0 ? MediaPipePalette.tealBright : .secondary)
      Text(label)
        .font(.caption.weight(.semibold).monospacedDigit())
        .foregroundStyle(.primary)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .mediaPipeGlassPill(tint: count > 0 ? MediaPipePalette.tealPrimary : nil)
    .accessibilityIdentifier("hand_count_badge")
  }

  private func handlePickedMediaItem(_ item: PhotosPickerItem) async {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    if isMovie, let movie = try? await item.loadTransferable(type: PickedVideoTransferable.self) {
      viewModel.selectCustomVideo(url: movie.url, label: "Library Video")
      return
    }
    if let data = try? await item.loadTransferable(type: Data.self) {
      _ = viewModel.selectCustomImageData(data, label: "Library Photo")
    }
  }
}

// MARK: - Hand Color Palette

private enum HandAccentPalette {
  private static let colors: [Color] = [
    Color(red: 0.071, green: 0.710, blue: 0.796), // MediaPipe Teal
    Color(red: 0.980, green: 0.451, blue: 0.247), // Vibrant Coral Orange
    Color(red: 0.545, green: 0.361, blue: 0.965), // Electric Violet
    Color(red: 0.063, green: 0.725, blue: 0.506), // Crisp Emerald
  ]

  static func color(for index: Int) -> Color {
    colors[abs(index) % colors.count]
  }
}

// MARK: - Hand Skeleton Canvas Overlay

private enum HandOverlayMapping: Equatable {
  /// Canvas frame already equals the exact aspect-fitted image frame.
  case directFit
  /// Canvas spans a container presenting `imageSize` with aspect-fit letterboxing.
  case aspectFit(imageSize: CGSize)
  /// Canvas spans a container presenting `imageSize` with aspect-fill cropping (e.g. live camera).
  case aspectFill(imageSize: CGSize)

  func transformRect(in canvasSize: CGSize) -> CGRect {
    switch self {
    case .directFit:
      return CGRect(origin: .zero, size: canvasSize)
    case .aspectFit(let imageSize):
      guard imageSize.width > 0, imageSize.height > 0 else {
        return CGRect(origin: .zero, size: canvasSize)
      }
      let scale = min(canvasSize.width / imageSize.width, canvasSize.height / imageSize.height)
      let width = imageSize.width * scale
      let height = imageSize.height * scale
      return CGRect(
        x: (canvasSize.width - width) / 2.0,
        y: (canvasSize.height - height) / 2.0,
        width: width,
        height: height
      )
    case .aspectFill(let imageSize):
      guard imageSize.width > 0, imageSize.height > 0 else {
        return CGRect(origin: .zero, size: canvasSize)
      }
      let scale = max(canvasSize.width / imageSize.width, canvasSize.height / imageSize.height)
      let width = imageSize.width * scale
      let height = imageSize.height * scale
      return CGRect(
        x: (canvasSize.width - width) / 2.0,
        y: (canvasSize.height - height) / 2.0,
        width: width,
        height: height
      )
    }
  }
}

private struct HandSkeletonCanvas: View {
  let hands: [DetectedHand]
  let mapping: HandOverlayMapping

  var body: some View {
    Canvas { context, size in
      let rect = mapping.transformRect(in: size)
      guard rect.width > 0, rect.height > 0 else { return }

      for hand in hands {
        let accent = HandAccentPalette.color(for: hand.id)
        let points: [CGPoint] = hand.landmarks.map { lm in
          CGPoint(
            x: rect.minX + CGFloat(lm.x) * rect.width,
            y: rect.minY + CGFloat(lm.y) * rect.height
          )
        }
        guard !points.isEmpty else { continue }

        var skeletonPath = Path()
        for connection in HandLandmarkConnection.all {
          guard connection.start < points.count, connection.end < points.count else { continue }
          skeletonPath.move(to: points[connection.start])
          skeletonPath.addLine(to: points[connection.end])
        }

        // Subtle dark casing ensures legibility on bright white backgrounds.
        context.stroke(
          skeletonPath,
          with: .color(.black.opacity(0.38)),
          style: StrokeStyle(lineWidth: 3.8, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
          skeletonPath,
          with: .color(accent),
          style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )

        for (index, point) in points.enumerated() {
          let isAnchor =
            index == HandLandmarkConnection.wristIndex
            || HandLandmarkConnection.fingertipIndices.contains(index)
          let radius: CGFloat = isAnchor ? 3.8 : 2.6
          let circleRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
          )
          let dot = Path(ellipseIn: circleRect)
          context.fill(dot, with: .color(accent))
          context.stroke(dot, with: .color(.white), lineWidth: isAnchor ? 1.5 : 1.15)
        }
      }
    }
    .allowsHitTesting(false)
  }
}

// MARK: - Detected Hands Result Card

private struct DetectedHandsResultCard: View {
  let result: HandLandmarkerFrameResult?
  let maxHands: Int
  let isBusy: Bool

  private let twoColumns = [
    GridItem(.flexible(), spacing: 8),
    GridItem(.flexible(), spacing: 8),
  ]

  private var formattedLatency: String {
    guard let ms = result?.inferenceTimeMs else { return "—" }
    if ms >= 1_000 {
      return String(format: "%.2f s", ms / 1_000.0)
    }
    return String(format: "%.1f ms", ms)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Detected Hands")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)

        Spacer()

        if let result {
          Text("\(result.totalLandmarkCount) keypoints")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(MediaPipePalette.tealContainer, in: Capsule())
            .accessibilityIdentifier("keypoints_count_pill")
        }
      }

      if let hands = result?.hands, !hands.isEmpty {
        if hands.count == 1, let onlyHand = hands.first {
          HandednessPillRow(hand: onlyHand)
        } else {
          LazyVGrid(columns: twoColumns, spacing: 8) {
            ForEach(hands) { hand in
              HandednessPillRow(hand: hand)
            }
          }
        }
      } else if isBusy {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
            .tint(MediaPipePalette.tealPrimary)
          Text("Running on-device hand landmarker…")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
      } else {
        HStack(spacing: 8) {
          Image(systemName: "hand.raised.slash")
            .font(.footnote)
            .foregroundStyle(.secondary)
          Text("No hands detected. Try lowering confidence thresholds in Settings.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Hands",
          value: result.map { "\($0.handCount) / \(maxHands)" } ?? "—",
          systemImage: "hand.raised.fill"
        )
        .accessibilityIdentifier("metric_hands")

        MediaPipeMetricTile(
          label: "Landmarks",
          value: result.map { "\($0.totalLandmarkCount)" } ?? "—",
          systemImage: "circle.grid.cross"
        )
        .accessibilityIdentifier("metric_landmarks")

        MediaPipeMetricTile(
          label: "Latency",
          value: formattedLatency,
          systemImage: "bolt.fill"
        )
        .accessibilityIdentifier("metric_latency")
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("detected_hands_card")
  }
}

private struct HandednessPillRow: View {
  let hand: DetectedHand

  private var accent: Color {
    HandAccentPalette.color(for: hand.id)
  }

  var body: some View {
    HStack(spacing: 8) {
      Circle()
        .fill(accent)
        .frame(width: 10, height: 10)
        .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))

      Text(hand.displayTitle)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)

      Spacer(minLength: 4)

      if let handedness = hand.handedness {
        Text("\(handedness.confidencePercent)%")
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(accent)
          .padding(.horizontal, 7)
          .padding(.vertical, 2.5)
          .background(accent.opacity(0.14), in: Capsule())
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(MediaPipePalette.recessedSurface)
    )
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("handedness_pill_\(hand.id)")
  }
}

// MARK: - Settings Sheet

private struct HandLandmarkerSettingsSheet: View {
  @Bindable var viewModel: HandLandmarkerViewModel

  @State private var detectionConfidence: Double
  @State private var presenceConfidence: Double
  @State private var trackingConfidence: Double

  init(viewModel: HandLandmarkerViewModel) {
    self.viewModel = viewModel
    _detectionConfidence = State(initialValue: Double(viewModel.minHandDetectionConfidence))
    _presenceConfidence = State(initialValue: Double(viewModel.minHandPresenceConfidence))
    _trackingConfidence = State(initialValue: Double(viewModel.minTrackingConfidence))
  }

  var body: some View {
    MediaPipeSettingsSheet(title: "Detection Settings") {
      Section {
        Stepper(
          value: Binding(
            get: { viewModel.numHands },
            set: { viewModel.setNumHands($0) }
          ),
          in: HandLandmarkerConfiguration.numHandsRange
        ) {
          HStack {
            Text("Max Hands")
            Spacer()
            Text("\(viewModel.numHands)")
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
        }
        .accessibilityIdentifier("stepper_num_hands")

        confidenceSliderRow(
          title: "Detection Confidence",
          subtitle: "Minimum score for palm detection to succeed.",
          value: $detectionConfidence,
          accessibilityID: "slider_detection_confidence"
        ) { committed in
          viewModel.setMinHandDetectionConfidence(Float(committed))
        }

        confidenceSliderRow(
          title: "Presence Confidence",
          subtitle: "Minimum score for hand landmark presence.",
          value: $presenceConfidence,
          accessibilityID: "slider_presence_confidence"
        ) { committed in
          viewModel.setMinHandPresenceConfidence(Float(committed))
        }

        confidenceSliderRow(
          title: "Tracking Confidence",
          subtitle: "Minimum score before re-detecting in video streams.",
          value: $trackingConfidence,
          accessibilityID: "slider_tracking_confidence"
        ) { committed in
          viewModel.setMinTrackingConfidence(Float(committed))
        }
      } header: {
        Text("Hand Detection")
      } footer: {
        if !viewModel.isDefaultSettings {
          Button("Reset to Defaults") {
            viewModel.resetSettingsToDefaults()
            detectionConfidence = Double(HandLandmarkerConfiguration.defaultMinHandDetectionConfidence)
            presenceConfidence = Double(HandLandmarkerConfiguration.defaultMinHandPresenceConfidence)
            trackingConfidence = Double(HandLandmarkerConfiguration.defaultMinTrackingConfidence)
          }
          .font(.footnote.weight(.semibold))
          .padding(.top, 4)
          .accessibilityIdentifier("reset_defaults_button")
        }
      }

      Section {
        Picker(
          "Accelerator",
          selection: Binding(
            get: { viewModel.selectedDelegate },
            set: { viewModel.selectDelegate($0) }
          )
        ) {
          ForEach(HandLandmarkerDelegateOption.allCases) { delegate in
            Text(delegate.displayName).tag(delegate)
          }
        }
        .pickerStyle(.segmented)
        .disabled(viewModel.isBusy)
        .accessibilityIdentifier("picker_delegate")
      } header: {
        Text("Hardware")
      } footer: {
        Text(
          "CPU (XNNPACK) provides fast startup. GPU (Metal) compiles Metal shaders on first load."
        )
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Running Mode", value: viewModel.runningMode.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent(
            "Model Load",
            value: loadMs >= 1_000
              ? String(format: "%.2f s", loadMs / 1_000.0)
              : String(format: "%.0f ms", loadMs)
          )
        }
      }
    }
  }

  private func confidenceSliderRow(
    title: String,
    subtitle: String,
    value: Binding<Double>,
    accessibilityID: String,
    onCommit: @escaping (Double) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
        Spacer()
        Text("\(Int((value.wrappedValue * 100).rounded()))%")
          .font(.subheadline.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.tealPrimary)
      }
      Slider(
        value: value,
        in: 0.10...0.90,
        step: 0.05,
        onEditingChanged: { isEditing in
          if !isEditing {
            onCommit(value.wrappedValue)
          }
        }
      )
      .accessibilityIdentifier(accessibilityID)

      Text(subtitle)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.vertical, 2)
  }
}

// MARK: - Camera & Video UIKit Bridges

private struct CameraPreviewRepresentable: UIViewRepresentable {
  let session: AVCaptureSession

  func makeUIView(context: Context) -> CameraPreviewLayerView {
    let view = CameraPreviewLayerView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }

  func updateUIView(_ uiView: CameraPreviewLayerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
    if let connection = uiView.previewLayer.connection,
      connection.isVideoRotationAngleSupported(90)
    {
      connection.videoRotationAngle = 90
    }
  }
}

private final class CameraPreviewLayerView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

  var previewLayer: AVCaptureVideoPreviewLayer {
    guard let layer = layer as? AVCaptureVideoPreviewLayer else {
      fatalError("Expected AVCaptureVideoPreviewLayer backing layer.")
    }
    return layer
  }
}

private struct AnnotatedVideoStage: View {
  let url: URL
  let frameResult: HandLandmarkerFrameResult?
  let videoSize: CGSize
  let onTimeUpdate: @MainActor @Sendable (Double) -> Void

  @State private var player: AVPlayer?
  @State private var isPlaying = false
  @State private var timeObserverToken: Any?

  var body: some View {
    ZStack {
      if let player {
        VideoPlayerLayerView(player: player)
      }

      if let hands = frameResult?.hands, !hands.isEmpty {
        HandSkeletonCanvas(
          hands: hands,
          mapping: .aspectFit(imageSize: videoSize)
        )
      }
    }
    .overlay(alignment: .bottomTrailing) {
      Button {
        togglePlayback()
      } label: {
        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .frame(width: 38, height: 38)
          .mediaPipeGlassPill()
      }
      .buttonStyle(.plain)
      .padding(12)
      .accessibilityLabel(isPlaying ? "Pause video" : "Play video")
      .accessibilityIdentifier("video_play_pause_button")
    }
    .onAppear {
      setupPlayer(for: url)
    }
    .onChange(of: url) { _, newURL in
      teardownPlayer()
      setupPlayer(for: newURL)
    }
    .onDisappear {
      teardownPlayer()
    }
  }

  private func setupPlayer(for videoURL: URL) {
    let created = AVPlayer(url: videoURL)
    created.actionAtItemEnd = .pause
    let interval = CMTime(value: 1, timescale: 20)
    let callback = onTimeUpdate
    timeObserverToken = created.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
      time in
      let seconds = CMTimeGetSeconds(time)
      if seconds.isFinite {
        MainActor.assumeIsolated {
          callback(seconds)
        }
      }
    }
    player = created
    isPlaying = false
  }

  private func teardownPlayer() {
    if let token = timeObserverToken {
      player?.removeTimeObserver(token)
      timeObserverToken = nil
    }
    player?.pause()
    player = nil
    isPlaying = false
  }

  private func togglePlayback() {
    guard let player else { return }
    if isPlaying {
      player.pause()
      isPlaying = false
    } else {
      if let item = player.currentItem,
        CMTimeCompare(player.currentTime(), item.duration) >= 0
      {
        player.seek(to: .zero)
      }
      player.play()
      isPlaying = true
    }
  }
}

private struct VideoPlayerLayerView: UIViewRepresentable {
  let player: AVPlayer

  func makeUIView(context: Context) -> PlayerContainerUIView {
    let view = PlayerContainerUIView()
    view.playerLayer.player = player
    view.playerLayer.videoGravity = .resizeAspect
    return view
  }

  func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
    if uiView.playerLayer.player !== player {
      uiView.playerLayer.player = player
    }
  }
}

private final class PlayerContainerUIView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }

  var playerLayer: AVPlayerLayer {
    guard let layer = layer as? AVPlayerLayer else {
      fatalError("Expected AVPlayerLayer backing layer.")
    }
    return layer
  }
}

private struct PickedVideoTransferable: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("hand_landmarker_\(UUID().uuidString).\(ext)")
      try? FileManager.default.removeItem(at: destination)
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

#Preview {
  HandLandmarkerView()
}
