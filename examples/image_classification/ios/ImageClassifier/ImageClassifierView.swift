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

/// Sleek SwiftUI screen for the MediaPipe Image Classifier sample app.
public struct ImageClassifierView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var viewModel: ImageClassifierViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  public init(viewModel: ImageClassifierViewModel = ImageClassifierViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.latestInferenceTimeMs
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

          Picker(
            "Workspace",
            selection: Binding(
              get: { viewModel.selectedTab },
              set: { viewModel.selectTab($0) }
            )
          ) {
            ForEach(ImageClassifierWorkspaceTab.allCases) { tab in
              Text(tab.rawValue).tag(tab)
            }
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("workspace_mode_picker")

          switch viewModel.selectedTab {
          case .gallery:
            galleryMediaCard
            ClassificationResultsCard(viewModel: viewModel)
          case .camera:
            cameraWorkspaceContent
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .animation(.snappy(duration: 0.25), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.25), value: viewModel.selectedTab)
        .animation(.spring(response: 0.34, dampingFraction: 0.85), value: viewModel.displayedCategories)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Image Classifier",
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
        ImageClassifierSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        handlePickedMedia(newItem)
      }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .active:
          viewModel.handleSceneActive()
        case .inactive, .background:
          viewModel.handleSceneDisappear()
        @unknown default:
          break
        }
      }
      .onDisappear {
        viewModel.handleSceneDisappear()
      }
    }
  }

  // MARK: - Gallery Media Card

  private var galleryMediaCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      ZStack {
        if let image = viewModel.displayedImage {
          Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity)
            .frame(height: 236)
            .clipped()
        } else {
          ZStack {
            MediaPipePalette.recessedSurface
            VStack(spacing: 8) {
              Image(systemName: "photo.on.rectangle.angled")
                .font(.title2)
                .foregroundStyle(.secondary)
              Text("Select a photo or video")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
          }
          .frame(maxWidth: .infinity)
          .frame(height: 236)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
      )
      .overlay(alignment: .topLeading) {
        sourceBadgePill
          .padding(10)
      }
      .overlay(alignment: .topTrailing) {
        PhotosPicker(
          selection: $pickedMediaItem,
          matching: .any(of: [.images, .videos]),
          photoLibrary: .shared()
        ) {
          PhotosPickerGlassLabel()
        }
        .buttonStyle(.plain)
        .padding(10)
        .accessibilityLabel("Choose photo or video from Photos")
        .accessibilityIdentifier("pick_media_button")
      }
      .overlay(alignment: .bottom) {
        if viewModel.isClassifying {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.mini)
              .tint(MediaPipePalette.tealPrimary)
            Text(
              viewModel.videoProgress.map { "Frame \($0.completed) of \($0.total)…" }
                ?? "Classifying…"
            )
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
          .padding(.bottom, 10)
          .transition(.opacity)
        }
      }
      .accessibilityIdentifier("gallery_hero_preview")

      if let videoFrames = viewModel.videoResult?.frames, videoFrames.count > 1 {
        videoFrameScrubber(frames: videoFrames)
      }

      bundledSampleStrip
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 20)
  }

  private var sourceBadgePill: some View {
    HStack(spacing: 5) {
      Image(systemName: viewModel.gallerySource.isVideo ? "film" : "photo")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(MediaPipePalette.tealPrimary)
      Text(sourceBadgeTitle)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(1)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5.5)
    .mediaPipeGlassPill()
    .accessibilityIdentifier("active_source_badge")
  }

  private var sourceBadgeTitle: String {
    if viewModel.gallerySource.isVideo, let frame = viewModel.activeVideoFrame {
      return String(format: "Video · %.1fs", Double(frame.timestampMs) / 1000.0)
    }
    return viewModel.gallerySource.badgeLabel
  }

  private var bundledSampleStrip: some View {
    HStack(spacing: 8) {
      ForEach(BundledSamplePhoto.all) { photo in
        let isSelected = viewModel.gallerySource.bundledPhoto == photo
        Button {
          viewModel.selectBundledPhoto(photo)
        } label: {
          VStack(spacing: 4) {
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
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                  isSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.cardStroke,
                  lineWidth: isSelected ? 2.25 : 1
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

            Text(photo.label)
              .font(.caption2.weight(isSelected ? .semibold : .medium))
              .foregroundStyle(isSelected ? MediaPipePalette.tealPrimary : .secondary)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sample photo \(photo.label)")
        .accessibilityIdentifier("sample_photo_\(photo.id)")
      }
    }
    .sensoryFeedback(.selection, trigger: viewModel.gallerySource)
  }

  private func videoFrameScrubber(frames: [VideoFrameClassification]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(frames) { frame in
          let isSelected = frame.frameIndex == viewModel.activeVideoFrameIndex
          Button {
            viewModel.selectVideoFrame(frame.frameIndex)
          } label: {
            Text(String(format: "%.1fs", Double(frame.timestampMs) / 1000.0))
              .font(.caption.weight(isSelected ? .semibold : .medium).monospacedDigit())
              .foregroundStyle(isSelected ? .white : .primary)
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(
                Capsule()
                  .fill(
                    isSelected
                      ? AnyShapeStyle(MediaPipePalette.brandGradient)
                      : AnyShapeStyle(MediaPipePalette.recessedSurface)
                  )
              )
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("video_frame_\(frame.frameIndex)")
        }
      }
    }
    .scrollClipDisabled()
    .sensoryFeedback(.selection, trigger: viewModel.activeVideoFrameIndex)
  }

  // MARK: - Live Camera Workspace

  @ViewBuilder
  private var cameraWorkspaceContent: some View {
    switch viewModel.cameraAuthorization {
    case .unavailable:
      cameraUnavailableCard(
        title: "Camera Unavailable",
        systemImage: "camera.metering.unknown",
        message:
          "Live camera classification requires a physical iOS device with a camera. Use the Gallery tab to classify bundled photos or media from Photos.",
        actionTitle: "Switch to Gallery",
        action: { viewModel.selectTab(.gallery) }
      )
    case .denied:
      cameraUnavailableCard(
        title: "Camera Access Needed",
        systemImage: "camera.fill",
        message:
          "Enable camera permission in iOS Settings to classify objects in real time on-device.",
        actionTitle: "Open Settings",
        action: openSystemSettings
      )
    case .notDetermined:
      cameraUnavailableCard(
        title: "Enable Live Camera",
        systemImage: "camera.viewfinder",
        message:
          "Grant camera access to run real-time on-device ImageNet classification on your camera feed.",
        actionTitle: "Allow Camera Access",
        action: { viewModel.requestCameraAccessAndStart() }
      )
    case .authorized:
      VStack(alignment: .leading, spacing: 11) {
        ZStack {
          CameraPreviewView(session: viewModel.captureSession)
            .frame(maxWidth: .infinity)
            .frame(height: 330)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
              HStack(spacing: 6) {
                Circle()
                  .fill(
                    viewModel.isCameraRunning
                      ? MediaPipePalette.statusPositive
                      : MediaPipePalette.statusModerate
                  )
                  .frame(width: 8, height: 8)
                Text(viewModel.isCameraRunning ? "Live Stream" : "Starting…")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.primary)
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .mediaPipeGlassPill()
              .padding(12)
            }
            .overlay(alignment: .topTrailing) {
              if viewModel.canSwitchCamera {
                Button {
                  viewModel.toggleCameraFacing()
                } label: {
                  Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
                }
                .buttonStyle(.plain)
                .padding(12)
                .accessibilityLabel("Switch front and back camera")
                .accessibilityIdentifier("camera_flip_button")
              }
            }
        }
        .mediaPipeCard(cornerRadius: 20)

        ClassificationResultsCard(viewModel: viewModel)
      }
    }
  }

  private func cameraUnavailableCard(
    title: String,
    systemImage: String,
    message: String,
    actionTitle: String,
    action: @escaping () -> Void
  ) -> some View {
    ContentUnavailableView {
      Label(title, systemImage: systemImage)
        .foregroundStyle(MediaPipePalette.tealPrimary)
    } description: {
      Text(message)
    } actions: {
      Button(actionTitle, action: action)
        .buttonStyle(.borderedProminent)
        .tint(MediaPipePalette.tealPrimary)
        .accessibilityIdentifier("camera_fallback_action")
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 36)
    .padding(.horizontal, 12)
    .mediaPipeCard(cornerRadius: 22)
  }

  // MARK: - Media Import

  private func handlePickedMedia(_ item: PhotosPickerItem) {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    Task {
      if isMovie {
        if let pickedVideo = try? await item.loadTransferable(type: PickedVideoFile.self) {
          viewModel.selectPickedVideo(at: pickedVideo.url)
        }
      } else if let data = try? await item.loadTransferable(type: Data.self) {
        _ = viewModel.selectCustomPhotoData(data)
      }
      pickedMediaItem = nil
    }
  }

  private func openSystemSettings() {
    #if canImport(UIKit)
    if let url = URL(string: UIApplication.openSettingsURLString) {
      UIApplication.shared.open(url)
    }
    #endif
  }
}

// MARK: - Classification Results Card

private struct ClassificationResultsCard: View {
  let viewModel: ImageClassifierViewModel

  private var cardSubtitle: String {
    switch viewModel.selectedTab {
    case .gallery:
      if let frames = viewModel.videoResult?.frames,
        let active = viewModel.activeVideoFrame
      {
        return String(
          format: "Frame %d of %d · %.1fs",
          active.frameIndex + 1,
          frames.count,
          Double(active.timestampMs) / 1000.0
        )
      }
      return "ImageNet · 1,000 classes"
    case .camera:
      return viewModel.isCameraRunning ? "Real-time camera feed" : "Point camera at an object"
    }
  }

  private var formattedLatency: String {
    guard let ms = viewModel.latestInferenceTimeMs else { return "--" }
    if ms >= 1_000 {
      return String(format: "%.2f s", ms / 1_000.0)
    }
    return String(format: "%.1f ms", ms)
  }

  private var topConfidenceLabel: String {
    guard let top = viewModel.displayedCategories.first else { return "--" }
    return String(format: "%.1f%%", top.score * 100.0)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Predictions")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

          Text(cardSubtitle)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("results_subtitle")
        }

        Spacer(minLength: 4)

        if let top = viewModel.displayedCategories.first {
          HStack(spacing: 5) {
            Image(systemName: top.score >= 0.5 ? "checkmark.seal.fill" : "sparkles")
              .font(.caption2.weight(.semibold))
            Text("\(top.displayLabel) · \(Int((top.score * 100).rounded()))%")
              .font(.caption.weight(.semibold).monospacedDigit())
              .lineLimit(1)
          }
          .foregroundStyle(
            top.score >= 0.5 ? MediaPipePalette.statusPositive : MediaPipePalette.onTealContainer
          )
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(
            (top.score >= 0.5
              ? MediaPipePalette.statusPositive.opacity(0.14)
              : MediaPipePalette.tealContainer),
            in: Capsule()
          )
          .accessibilityIdentifier("top_category_badge")
        }
      }

      if !viewModel.hasResult {
        HStack(spacing: 10) {
          if viewModel.isBusy {
            ProgressView()
              .controlSize(.small)
              .tint(MediaPipePalette.tealPrimary)
          } else {
            Image(systemName: "eye")
              .font(.title3)
              .foregroundStyle(MediaPipePalette.tealPrimary.opacity(0.75))
          }
          Text(
            viewModel.isBusy
              ? "Running on-device inference…"
              : (viewModel.selectedTab == .camera
                ? "Point the camera at everyday objects for live predictions."
                : "Select a sample photo or pick media from Photos to classify.")
          )
          .font(.footnote)
          .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
      } else if viewModel.displayedCategories.isEmpty {
        Text(
          String(
            format: "No classes scored above the %.1f confidence threshold.",
            viewModel.scoreThreshold
          )
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.vertical, 6)
      } else {
        VStack(spacing: 9) {
          ForEach(Array(viewModel.displayedCategories.enumerated()), id: \.element.id) {
            rank,
            category in
            CategoryProbabilityRow(category: category, isTop: rank == 0)
          }
        }
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Latency",
          value: formattedLatency,
          systemImage: "bolt.fill"
        )
        .accessibilityIdentifier("metric_inference_time")

        MediaPipeMetricTile(
          label: "Top-1",
          value: topConfidenceLabel,
          systemImage: "chart.bar.fill"
        )
        .accessibilityIdentifier("metric_top_confidence")

        MediaPipeMetricTile(
          label: "Model",
          value: viewModel.selectedModel.shortName,
          systemImage: "cpu"
        )
        .accessibilityIdentifier("metric_model")
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("result_card")
  }
}

private struct CategoryProbabilityRow: View {
  let category: ImageClassificationCategory
  let isTop: Bool

  private var clampedScore: CGFloat {
    CGFloat(min(max(category.score, 0.0), 1.0))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(category.displayLabel)
          .font(.subheadline.weight(isTop ? .semibold : .medium))
          .foregroundStyle(.primary)
          .lineLimit(1)

        Spacer(minLength: 4)

        Text(String(format: "%.1f%%", category.score * 100.0))
          .font(.footnote.weight(.semibold).monospacedDigit())
          .foregroundStyle(isTop ? MediaPipePalette.tealPrimary : .secondary)
          .contentTransition(.numericText())
      }

      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(MediaPipePalette.recessedSurface)

          Capsule()
            .fill(
              isTop
                ? AnyShapeStyle(MediaPipePalette.brandGradient)
                : AnyShapeStyle(MediaPipePalette.tealPrimary.opacity(0.62))
            )
            .frame(width: max(proxy.size.width * clampedScore, clampedScore > 0 ? 6 : 0))
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: clampedScore)
        }
      }
      .frame(height: 8)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("category_row_\(category.categoryName)")
  }
}

// MARK: - Settings Sheet

private struct ImageClassifierSettingsSheet: View {
  @Bindable var viewModel: ImageClassifierViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Classifier Settings") {
      Section {
        Picker(
          "Model",
          selection: Binding(
            get: { viewModel.selectedModel },
            set: { viewModel.selectModel($0) }
          )
        ) {
          ForEach(ImageClassifierModelOption.allCases) { model in
            Text(model.displayName).tag(model)
          }
        }
        .pickerStyle(.segmented)
        .disabled(viewModel.isModelLoading)
        .accessibilityIdentifier("picker_model")
      } header: {
        Text("Model")
      } footer: {
        Text(viewModel.selectedModel.summary)
      }

      if viewModel.selectedModel.supportsGpuInUI {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(ImageClassifierDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        } footer: {
          Text("Run image classification on the CPU or Metal GPU delegate.")
        }
      }

      Section("Classification") {
        Picker(
          "Max Results",
          selection: Binding(
            get: { viewModel.maxResults },
            set: { viewModel.setMaxResults($0) }
          )
        ) {
          ForEach(1...5, id: \.self) { count in
            Text("\(count)").tag(count)
          }
        }
        .pickerStyle(.segmented)
        .disabled(viewModel.isModelLoading)
        .accessibilityIdentifier("picker_max_results")

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Score Threshold")
            Spacer()
            Text(String(format: "%.1f", viewModel.scoreThreshold))
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
              .accessibilityIdentifier("threshold_value")
          }

          Slider(
            value: Binding(
              get: { Double(viewModel.scoreThreshold) },
              set: { viewModel.setScoreThreshold(Float($0)) }
            ),
            in: 0.0...0.9,
            step: 0.1
          )
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("slider_score_threshold")
        }
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Mode", value: viewModel.activeRunningMode.displayName)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.1f ms", loadMs))
        }
      }
    }
  }
}

// MARK: - Camera Preview Representable & Supporting Types

private struct PhotosPickerGlassLabel: View {
  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: "photo.on.rectangle.angled")
        .font(.caption.weight(.semibold))
      Text("Photos")
        .font(.caption.weight(.semibold))
    }
    .foregroundStyle(.primary)
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
  }
}

private struct CameraPreviewView: UIViewRepresentable {
  let session: AVCaptureSession

  func makeUIView(context: Context) -> PreviewContainerView {
    let view = PreviewContainerView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }

  func updateUIView(_ uiView: PreviewContainerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
  }

  final class PreviewContainerView: UIView {
    override class var layerClass: AnyClass {
      AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
      layer as! AVCaptureVideoPreviewLayer
    }
  }
}

private struct PickedVideoFile: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("mediapipe_picked_\(UUID().uuidString).\(ext)")
      if FileManager.default.fileExists(atPath: destination.path) {
        try? FileManager.default.removeItem(at: destination)
      }
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

#Preview {
  ImageClassifierView()
}
