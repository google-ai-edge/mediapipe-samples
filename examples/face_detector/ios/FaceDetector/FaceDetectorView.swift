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

/// Sleek SwiftUI interface for the MediaPipe Face Detector sample app.
public struct FaceDetectorView: View {
  @State private var viewModel: FaceDetectorViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  @MainActor
  public init(viewModel: FaceDetectorViewModel = FaceDetectorViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.activeLatencyMs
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

          workspacePicker

          switch viewModel.selectedTab {
          case .gallery:
            galleryStageCard
            metricsRow
            sampleAndLibrarySection
            if let result = viewModel.galleryResult, !result.faces.isEmpty {
              detectedFacesSummaryCard(result: result)
            }
          case .camera:
            cameraStageCard
            metricsRow
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 22)
        .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.24), value: viewModel.selectedTab)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Face Detector",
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
        FaceDetectorSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        Task {
          await handlePickedMediaItem(newItem)
          pickedMediaItem = nil
        }
      }
      .onAppear {
        if viewModel.selectedTab == .camera {
          viewModel.startCameraIfNeeded()
        }
      }
      .onDisappear {
        viewModel.stopCameraSession()
      }
    }
  }

  // MARK: - Workspace Mode Picker

  private var workspacePicker: some View {
    Picker(
      "Workspace",
      selection: Binding(
        get: { viewModel.selectedTab },
        set: { viewModel.selectTab($0) }
      )
    ) {
      ForEach(FaceDetectorWorkspaceTab.allCases) { tab in
        Label(tab.label, systemImage: tab.systemImage).tag(tab)
      }
    }
    .pickerStyle(.segmented)
    .accessibilityIdentifier("workspace_tab_picker")
  }

  // MARK: - Gallery Stage

  private var galleryStageHeight: CGFloat {
    if let image = viewModel.displayedImage, image.size.width > 0, image.size.height > 0 {
      let aspect = image.size.height / image.size.width
      if aspect <= 0.85 {
        return min(max(370.0 * aspect, 236), 310)
      }
      return 345
    }
    return 320
  }

  private var galleryStageCard: some View {
    Group {
      if let player = viewModel.videoPlayer {
        VideoLayerView(player: player)
          .frame(maxWidth: .infinity)
          .frame(height: 320)
      } else if let image = viewModel.displayedImage {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: .infinity)
          .frame(maxHeight: galleryStageHeight)
          .accessibilityIdentifier("gallery_preview_image")
      } else {
        ContentUnavailableView(
          "No Media Selected",
          systemImage: "face.smiling",
          description: Text("Choose a sample photo below or pick a photo or video from Photos.")
        )
        .frame(maxWidth: .infinity)
        .frame(height: 280)
      }
    }
    .frame(maxWidth: .infinity)
    .background(MediaPipePalette.recessedSurface)
    .overlay {
      if let result = viewModel.galleryResult, !result.faces.isEmpty {
        FaceDetectionOverlayCanvas(
          result: result,
          contentMode: .fit,
          showKeypoints: viewModel.showKeypoints
        )
        .allowsHitTesting(false)
        .accessibilityIdentifier("gallery_detection_overlay")
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(alignment: .bottomLeading) {
      if viewModel.videoPlayer != nil && !viewModel.isDetecting {
        Button {
          viewModel.toggleVideoPlayback()
        } label: {
          HStack(spacing: 6) {
            Image(systemName: viewModel.isVideoPlaying ? "pause.fill" : "play.fill")
              .font(.caption.weight(.semibold))
            Text(viewModel.isVideoPlaying ? "Pause" : "Play")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(.primary)
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityIdentifier("video_playback_toggle")
      }
    }
    .overlay(alignment: .bottom) {
      if viewModel.isDetecting {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.mini)
            .tint(MediaPipePalette.tealPrimary)
          Text(viewModel.videoProgressText ?? "Detecting…")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .padding(.bottom, 12)
      } else if let result = viewModel.galleryResult, result.faces.isEmpty {
        HStack(spacing: 5) {
          Image(systemName: "person.crop.circle.badge.questionmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaPipePalette.statusModerate)
          Text("No faces detected")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .mediaPipeGlassPill()
        .padding(.bottom, 12)
        .accessibilityIdentifier("no_faces_pill")
      }
    }
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("gallery_stage_card")
  }

  // MARK: - Live Camera Stage

  private var cameraStageCard: some View {
    ZStack {
      MediaPipePalette.recessedSurface

      switch viewModel.cameraStatus {
      case .running:
        CameraPreviewLayerView(session: viewModel.captureSession)
          .ignoresSafeArea(.container, edges: [])

        if let result = viewModel.liveResult, !result.faces.isEmpty {
          FaceDetectionOverlayCanvas(
            result: result,
            contentMode: .fill,
            showKeypoints: viewModel.showKeypoints
          )
          .allowsHitTesting(false)
          .accessibilityIdentifier("camera_detection_overlay")
        }

      case .unavailable:
        ContentUnavailableView {
          Label("Camera Unavailable", systemImage: "camera.fill")
        } description: {
          Text(
            "Live camera face detection requires an iPhone or iPad with a physical camera. Use Gallery to test bundled photos or your photo library."
          )
        } actions: {
          Button("Open Gallery") {
            viewModel.selectTab(.gallery)
          }
          .buttonStyle(.borderedProminent)
          .tint(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("camera_fallback_gallery_button")
        }
        .padding(16)

      case .permissionDenied:
        ContentUnavailableView {
          Label("Camera Access Needed", systemImage: "camera.badge.ellipsis")
        } description: {
          Text("Enable camera access in Settings to run real-time on-device face detection.")
        } actions: {
          if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            Link("Open Settings", destination: settingsURL)
              .buttonStyle(.borderedProminent)
              .tint(MediaPipePalette.tealPrimary)
          }
        }
        .padding(16)

      case .error(let message):
        ContentUnavailableView(
          "Camera Error",
          systemImage: "exclamationmark.triangle",
          description: Text(message)
        )
        .padding(16)

      case .idle:
        VStack(spacing: 10) {
          ProgressView()
            .tint(MediaPipePalette.tealPrimary)
          Text("Starting camera…")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 460)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(alignment: .topTrailing) {
      if viewModel.cameraStatus == .running && viewModel.canFlipCamera {
        Button {
          viewModel.toggleCameraPosition()
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath.camera")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 40, height: 40)
            .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityLabel("Switch camera")
        .accessibilityIdentifier("flip_camera_button")
      }
    }
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("camera_stage_card")
  }

  // MARK: - Telemetry Metrics Row

  private var metricsRow: some View {
    let result = viewModel.activeResult
    let faceCountValue = result.map { "\($0.faceCount)" } ?? "—"
    let topConfidenceValue: String = {
      guard let topScore = result?.topScore else { return "—" }
      return "\(Int((topScore * 100).rounded()))%"
    }()
    let latencyValue: String = {
      guard let ms = result?.inferenceTimeMs else { return "—" }
      if ms >= 1_000 {
        return String(format: "%.2f s", ms / 1_000.0)
      }
      return String(format: "%.1f ms", ms)
    }()

    return HStack(spacing: 8) {
      MediaPipeMetricTile(
        label: "Faces",
        value: faceCountValue,
        systemImage: "face.smiling"
      )
      .accessibilityIdentifier("metric_face_count")

      MediaPipeMetricTile(
        label: "Top Score",
        value: topConfidenceValue,
        systemImage: "checkmark.seal.fill"
      )
      .accessibilityIdentifier("metric_top_score")

      MediaPipeMetricTile(
        label: "Inference",
        value: latencyValue,
        systemImage: "bolt.fill"
      )
      .accessibilityIdentifier("metric_inference_time")
    }
    .padding(8)
    .mediaPipeCard(cornerRadius: 18)
  }

  // MARK: - Sample Photos & PhotosPicker Section

  private var sampleAndLibrarySection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Sample Photos")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.5)

          if viewModel.selectedSamplePhoto == nil {
            Text("Active: \(viewModel.gallerySource.label)")
              .font(.caption2.weight(.medium))
              .foregroundStyle(MediaPipePalette.tealPrimary)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 4)

        PhotosPicker(
          selection: $pickedMediaItem,
          matching: .any(of: [.images, .videos]),
          photoLibrary: .shared()
        ) {
          HStack(spacing: 5) {
            Image(systemName: "photo.on.rectangle.angled")
              .font(.caption.weight(.semibold))
            Text("Photos & Video")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick photo or video from Photos")
        .accessibilityIdentifier("pick_media_button")
      }

      HStack(spacing: 9) {
        ForEach(FaceDetectorSamplePhoto.all) { photo in
          let isSelected = viewModel.selectedSamplePhoto == photo
          Button {
            viewModel.selectSamplePhoto(photo)
          } label: {
            VStack(spacing: 5) {
              Color.clear
                .frame(height: 64)
                .overlay(alignment: photo.prefersTopCrop ? .top : .center) {
                  if let thumb = viewModel.thumbnail(for: photo) {
                    Image(uiImage: thumb)
                      .resizable()
                      .scaledToFill()
                  } else {
                    MediaPipePalette.recessedSurface
                  }
                }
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
                      .font(.system(size: 16, weight: .bold))
                      .foregroundStyle(.white, MediaPipePalette.tealPrimary)
                      .padding(4)
                  }
                }

              Text(photo.label)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? MediaPipePalette.tealPrimary : .primary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Sample photo \(photo.label)")
          .accessibilityIdentifier("sample_photo_\(photo.id)")
        }
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSamplePhoto)
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 18)
  }

  // MARK: - Detected Faces Breakdown Card

  private func detectedFacesSummaryCard(result: FaceDetectionResult) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Detected Faces")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer()
        Text("\(Int(result.imageSize.width)) × \(Int(result.imageSize.height)) px")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.secondary)
      }

      VStack(spacing: 8) {
        ForEach(result.faces) { face in
          HStack(spacing: 10) {
            ZStack {
              Circle()
                .fill(MediaPipePalette.tealContainer)
                .frame(width: 28, height: 28)
              Text("\(face.id + 1)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(MediaPipePalette.onTealContainer)
            }

            VStack(alignment: .leading, spacing: 2) {
              Text("Face \(face.id + 1)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

              Text(
                "\(face.keypoints.count) keypoints · \(Int(face.boundingBoxPixels.width.rounded()))×\(Int(face.boundingBoxPixels.height.rounded())) px"
              )
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(face.confidencePercentage)%")
              .font(.subheadline.weight(.bold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
              .padding(.horizontal, 9)
              .padding(.vertical, 4)
              .background(MediaPipePalette.tealContainer.opacity(0.75), in: Capsule())
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(MediaPipePalette.recessedSurface)
          )
        }
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityIdentifier("detected_faces_summary_card")
  }

  // MARK: - PhotosPicker Loading

  private func handlePickedMediaItem(_ item: PhotosPickerItem) async {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    if isMovie {
      if let movie = try? await item.loadTransferable(type: PickedVideoTransferable.self) {
        viewModel.setCustomVideoURL(movie.url, label: "Picked Video")
        return
      }
    }
    if let data = try? await item.loadTransferable(type: Data.self) {
      _ = viewModel.setCustomImageData(data, label: "Photo Library")
    }
  }
}

// MARK: - Face Bounding Box & Keypoints Canvas Overlay

private struct FaceDetectionOverlayCanvas: View {
  let result: FaceDetectionResult
  let contentMode: ContentMode
  let showKeypoints: Bool

  var body: some View {
    Canvas { context, size in
      let imageSize = result.imageSize
      guard imageSize.width > 0, imageSize.height > 0, size.width > 0, size.height > 0 else {
        return
      }

      let widthScale = size.width / imageSize.width
      let heightScale = size.height / imageSize.height
      let scale = contentMode == .fit ? min(widthScale, heightScale) : max(widthScale, heightScale)
      let drawnWidth = imageSize.width * scale
      let drawnHeight = imageSize.height * scale
      let originX = (size.width - drawnWidth) / 2.0
      let originY = (size.height - drawnHeight) / 2.0

      for face in result.faces {
        let box = face.normalizedBoundingBox
        let rect = CGRect(
          x: originX + box.origin.x * drawnWidth,
          y: originY + box.origin.y * drawnHeight,
          width: box.size.width * drawnWidth,
          height: box.size.height * drawnHeight
        )
        guard rect.width > 1, rect.height > 1 else { continue }

        let cornerRadius = min(14.0, min(rect.width, rect.height) * 0.14)
        let boxPath = Path(roundedRect: rect, cornerRadius: cornerRadius)

        // Subtle dark outer halo ensures crisp readability on both bright & dark photos.
        context.stroke(
          boxPath,
          with: .color(.black.opacity(0.32)),
          style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
          boxPath,
          with: .color(MediaPipePalette.tealBright),
          style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
        )

        // Floating confidence pill anchored neatly above (or inside) the top-leading box corner.
        let pillLabel =
          result.faces.count > 1
          ? "#\(face.id + 1) · \(face.confidencePercentage)%"
          : "Face · \(face.confidencePercentage)%"
        let resolvedText = context.resolve(
          Text(pillLabel)
            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
        )
        let textSize = resolvedText.measure(in: size)
        let pillPaddingH: CGFloat = 8
        let pillPaddingV: CGFloat = 3.5
        let pillWidth = textSize.width + pillPaddingH * 2
        let pillHeight = textSize.height + pillPaddingV * 2

        let minTopBound = max(originY + 4, 4)
        let preferredAboveY = rect.minY - pillHeight - 5
        let pillY: CGFloat =
          preferredAboveY >= minTopBound
          ? preferredAboveY
          : min(rect.minY + 6, size.height - pillHeight - 4)
        let clampedPillX = min(max(rect.minX, 4), max(4, size.width - pillWidth - 4))
        let pillRect = CGRect(x: clampedPillX, y: pillY, width: pillWidth, height: pillHeight)
        let pillPath = Path(roundedRect: pillRect, cornerRadius: pillHeight / 2.0)

        context.fill(pillPath, with: .color(MediaPipePalette.tealDeep.opacity(0.88)))
        context.stroke(pillPath, with: .color(.white.opacity(0.28)), lineWidth: 0.75)
        context.draw(
          resolvedText,
          at: CGPoint(x: pillRect.midX, y: pillRect.midY),
          anchor: .center
        )

        // 6 facial keypoints (right eye, left eye, nose tip, mouth center, right ear, left ear).
        if showKeypoints {
          for keypoint in face.keypoints {
            let pt = CGPoint(
              x: originX + CGFloat(keypoint.x) * drawnWidth,
              y: originY + CGFloat(keypoint.y) * drawnHeight
            )
            let haloRadius: CGFloat = 4.6
            let dotRadius: CGFloat = 3.2
            let haloRect = CGRect(
              x: pt.x - haloRadius,
              y: pt.y - haloRadius,
              width: haloRadius * 2,
              height: haloRadius * 2
            )
            let dotRect = CGRect(
              x: pt.x - dotRadius,
              y: pt.y - dotRadius,
              width: dotRadius * 2,
              height: dotRadius * 2
            )
            context.fill(Path(ellipseIn: haloRect), with: .color(.black.opacity(0.32)))
            context.fill(Path(ellipseIn: dotRect), with: .color(.white))
            context.stroke(
              Path(ellipseIn: dotRect),
              with: .color(MediaPipePalette.tealBright),
              lineWidth: 1.75
            )
          }
        }
      }
    }
  }
}

// MARK: - Settings Sheet

private struct FaceDetectorSettingsSheet: View {
  @Bindable var viewModel: FaceDetectorViewModel
  @State private var draftConfidence: Double
  @State private var draftSuppression: Double

  init(viewModel: FaceDetectorViewModel) {
    self.viewModel = viewModel
    _draftConfidence = State(initialValue: Double(viewModel.minDetectionConfidence))
    _draftSuppression = State(initialValue: Double(viewModel.minSuppressionThreshold))
  }

  var body: some View {
    MediaPipeSettingsSheet(title: "Model & Settings") {
      Section {
        ForEach(FaceDetectorModelOption.allCases) { model in
          Button {
            viewModel.selectModel(model)
          } label: {
            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 3) {
                Text(model.fullName)
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                Text(model.summary)
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer(minLength: 8)
              if viewModel.selectedModel == model {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(MediaPipePalette.tealPrimary)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("model_option_\(model.id)")
        }
      } header: {
        Text("Model")
      }

      Section {
        if viewModel.availableUIDelegates.count > 1 {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(viewModel.availableUIDelegates) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("picker_delegate")
        } else {
          LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
            .accessibilityIdentifier("delegate_readonly_row")
        }
      } header: {
        Text("Hardware")
      } footer: {
        if viewModel.availableUIDelegates.count > 1 {
          Text("Choose CPU or Metal GPU execution for BlazeFace inference.")
        } else {
          Text("BlazeFace runs on CPU for reliable cross-device execution on iOS.")
        }
      }

      Section {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Min Detection Confidence")
              .font(.subheadline)
            Spacer()
            Text("\(Int((draftConfidence * 100).rounded()))%")
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          Slider(
            value: $draftConfidence,
            in: 0.10...0.95,
            step: 0.05
          ) { editing in
            if !editing {
              viewModel.updateMinDetectionConfidence(Float(draftConfidence))
            }
          }
          .accessibilityIdentifier("slider_min_detection_confidence")
        }
        .padding(.vertical, 2)

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Min Suppression Threshold")
              .font(.subheadline)
            Spacer()
            Text(String(format: "%.2f", draftSuppression))
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          Slider(
            value: $draftSuppression,
            in: 0.10...0.95,
            step: 0.05
          ) { editing in
            if !editing {
              viewModel.updateMinSuppressionThreshold(Float(draftSuppression))
            }
          }
          .accessibilityIdentifier("slider_min_suppression_threshold")
        }
        .padding(.vertical, 2)

        if viewModel.hasNonDefaultThresholds {
          Button("Reset Threshold Defaults") {
            draftConfidence = Double(FaceDetectorHelper.defaultMinDetectionConfidence)
            draftSuppression = Double(FaceDetectorHelper.defaultMinSuppressionThreshold)
            viewModel.resetThresholds()
          }
          .font(.subheadline.weight(.medium))
          .accessibilityIdentifier("reset_thresholds_button")
        }
      } header: {
        Text("Detection Thresholds")
      } footer: {
        Text(
          "Raise confidence to keep only high-certainty faces. Suppression controls non-maximum suppression overlap filtering."
        )
      }

      Section("Overlay") {
        Toggle(isOn: $viewModel.showKeypoints) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Show Facial Keypoints")
            Text("Highlight eyes, nose tip, mouth, and ears.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityIdentifier("switch_show_keypoints")
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Running Mode", value: viewModel.activeRunningMode.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent(
            "Model Load",
            value: loadMs >= 1_000
              ? String(format: "%.2f s", loadMs / 1_000.0)
              : String(format: "%.1f ms", loadMs)
          )
        }
      }
    }
    .onChange(of: viewModel.minDetectionConfidence) { _, newValue in
      draftConfidence = Double(newValue)
    }
    .onChange(of: viewModel.minSuppressionThreshold) { _, newValue in
      draftSuppression = Double(newValue)
    }
  }
}

// MARK: - UIKit Camera & Video Preview Bridges

private struct CameraPreviewLayerView: UIViewRepresentable {
  let session: AVCaptureSession

  final class PreviewContainerView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
      layer as! AVCaptureVideoPreviewLayer
    }
  }

  func makeUIView(context: Context) -> PreviewContainerView {
    let view = PreviewContainerView()
    view.backgroundColor = .clear
    view.previewLayer.videoGravity = .resizeAspectFill
    view.previewLayer.session = session
    return view
  }

  func updateUIView(_ uiView: PreviewContainerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
  }
}

private struct VideoLayerView: UIViewRepresentable {
  let player: AVPlayer

  final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
      layer as! AVPlayerLayer
    }
  }

  func makeUIView(context: Context) -> PlayerContainerView {
    let view = PlayerContainerView()
    view.backgroundColor = .clear
    view.playerLayer.videoGravity = .resizeAspect
    view.playerLayer.player = player
    return view
  }

  func updateUIView(_ uiView: PlayerContainerView, context: Context) {
    if uiView.playerLayer.player !== player {
      uiView.playerLayer.player = player
    }
  }
}

// MARK: - PhotosPicker Video Transferable

private struct PickedVideoTransferable: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("mediapipe_face_detector_\(UUID().uuidString)")
        .appendingPathExtension(ext)
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

#Preview {
  FaceDetectorView()
}
