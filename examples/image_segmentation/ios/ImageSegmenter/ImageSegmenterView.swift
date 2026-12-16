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

// MARK: - Picked Video Transferable

private struct PickedMovieFile: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let tempDir = FileManager.default.temporaryDirectory
      let filename = "picked_video_\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)"
      let destination = tempDir.appendingPathComponent(filename)
      if FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.removeItem(at: destination)
      }
      try FileManager.default.copyItem(at: received.file, to: destination)
      return PickedMovieFile(url: destination)
    }
  }
}

// MARK: - Main View

/// Sleek SwiftUI screen for the MediaPipe Image Segmenter sample app.
public struct ImageSegmenterView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var viewModel: ImageSegmenterViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  public init(viewModel: ImageSegmenterViewModel = ImageSegmenterViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.latestOutput?.inferenceTimeMs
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

          workspaceModePicker

          switch viewModel.selectedTab {
          case .gallery:
            galleryWorkspace
          case .camera:
            cameraWorkspace
          }

          if let output = viewModel.latestOutput {
            DetectedClassesCard(
              output: output,
              displayStyle: viewModel.displayStyle,
              highlightedCategoryIndex: viewModel.highlightedCategoryIndex,
              onTapClass: { viewModel.toggleCategoryHighlight($0) },
              onClearHighlight: { viewModel.clearCategoryHighlight() }
            )
            .transition(.scale(scale: 0.98).combined(with: .opacity))
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.24), value: viewModel.selectedTab)
        .animation(.snappy(duration: 0.24), value: viewModel.displayStyle)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .mediaPipeNavigationBar(
        title: "Image Segmenter",
        subtitle: viewModel.headerSubtitle
      ) {
        showSettings = true
      }
      .sheet(isPresented: $showSettings) {
        ImageSegmenterSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        Task {
          await handlePickedMedia(newItem)
          pickedMediaItem = nil
        }
      }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .active:
          viewModel.handleSceneActive()
        #if os(iOS)
        case .inactive, .background:
          viewModel.handleSceneDisappear()
        #else
        case .background:
          viewModel.handleSceneDisappear()
        case .inactive:
          break
        #endif
        @unknown default:
          break
        }
      }
      .onDisappear {
        viewModel.handleSceneDisappear()
      }
    }
  }

  // MARK: - Workspace Mode Picker

  private var workspaceModePicker: some View {
    Picker(
      "Workspace",
      selection: Binding(
        get: { viewModel.selectedTab },
        set: { viewModel.selectTab($0) }
      )
    ) {
      ForEach(ImageSegmenterInputTab.allCases) { tab in
        Text(tab.rawValue).tag(tab)
      }
    }
    .pickerStyle(.segmented)
    .accessibilityIdentifier("workspace_mode_picker")
  }

  // MARK: - Gallery Workspace

  private var galleryWorkspace: some View {
    VStack(alignment: .leading, spacing: 11) {
      segmentationCanvasCard
      samplePhotoStripCard
    }
  }

  private var segmentationCanvasCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      ZStack {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(MediaPipePalette.recessedSurface)

        if let photo = viewModel.currentPhoto {
          Image(sampleCGImage: photo)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay {
              if let mask = viewModel.renderedMaskImage {
                Image(sampleCGImage: mask)
                  .resizable()
                  .interpolation(.medium)
              }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(6)
            .accessibilityIdentifier("segmentation_preview_image")
        } else {
          VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
              .font(.title2)
              .foregroundStyle(.secondary)
            Text("Select a sample or pick from Photos")
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
        }

        if viewModel.isSegmenting {
          ProgressView()
            .controlSize(.regular)
            .tint(.white)
            .padding(12)
            .background(.ultraThinMaterial, in: Circle())
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 244)
      .overlay(alignment: .topLeading) {
        canvasTopLeadingBadge
          .padding(12)
      }
      .overlay(alignment: .topTrailing) {
        if let highlighted = viewModel.highlightedClassStats {
          Button {
            viewModel.clearCategoryHighlight()
          } label: {
            HStack(spacing: 5) {
              Circle()
                .fill(highlighted.color.swiftUIColor)
                .frame(width: 8, height: 8)
              Text(highlighted.displayLabel)
                .font(.caption.weight(.semibold))
              Image(systemName: "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .mediaPipeGlassPill(tint: highlighted.color.swiftUIColor)
          }
          .buttonStyle(.plain)
          .padding(12)
          .accessibilityIdentifier("clear_highlight_pill")
        }
      }

      if viewModel.isVideoMedia && viewModel.totalVideoFrameCount > 1 {
        videoPlaybackControls
      }

      displayStyleBar
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 22)
  }

  @ViewBuilder
  private var canvasTopLeadingBadge: some View {
    if viewModel.displayStyle == .confidence, let activeLabel = viewModel.activeConfidenceClassLabel {
      HStack(spacing: 5) {
        Image(systemName: "flame.fill")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(MediaPipePalette.tealPrimary)
        Text("Confidence: \(activeLabel)")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.primary)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
      .accessibilityIdentifier("confidence_badge")
    }
  }

  private var videoPlaybackControls: some View {
    HStack(spacing: 10) {
      Button {
        viewModel.toggleVideoPlayback()
      } label: {
        Image(systemName: viewModel.isPlayingVideo ? "pause.fill" : "play.fill")
          .font(.caption.weight(.bold))
          .foregroundStyle(.white)
          .frame(width: 28, height: 28)
          .background(MediaPipePalette.brandGradient, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(viewModel.isPlayingVideo ? "Pause video" : "Play video")
      .accessibilityIdentifier("video_play_pause_button")

      Slider(
        value: Binding(
          get: { Double(viewModel.currentVideoFrameIndex) },
          set: { viewModel.selectVideoFrame(at: Int($0.rounded())) }
        ),
        in: 0...Double(max(1, viewModel.totalVideoFrameCount - 1)),
        step: 1
      )
      .tint(MediaPipePalette.tealPrimary)

      Text("\(viewModel.currentVideoFrameIndex + 1)/\(viewModel.totalVideoFrameCount)")
        .font(.caption2.weight(.medium).monospacedDigit())
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 4)
  }

  private var displayStyleBar: some View {
    HStack(spacing: 4) {
      ForEach(ImageSegmenterDisplayStyle.allCases) { style in
        let isSelected = viewModel.displayStyle == style
        Button {
          viewModel.setDisplayStyle(style)
        } label: {
          HStack(spacing: 5) {
            Image(systemName: style.systemImage)
              .font(.caption2.weight(.semibold))
            Text(style.rawValue)
              .font(.caption.weight(isSelected ? .semibold : .medium))
          }
          .foregroundStyle(isSelected ? .white : .secondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 7)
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
        .accessibilityIdentifier("display_style_\(style.rawValue.lowercased())")
      }
    }
    .padding(3)
    .background(MediaPipePalette.recessedSurface, in: Capsule())
    .sensoryFeedback(.selection, trigger: viewModel.displayStyle)
  }

  private var samplePhotoStripCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Sample Photos")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)

          Text(viewModel.activeMediaTitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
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
            Text("Library")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose photo or video from library")
        .accessibilityIdentifier("pick_media_button")
      }

      HStack(spacing: 8) {
        ForEach(ImageSegmenterSamplePhoto.all) { photo in
          let isSelected = !viewModel.isUsingCustomMedia && viewModel.selectedSamplePhoto == photo
          Button {
            viewModel.selectSamplePhoto(photo)
          } label: {
            VStack(spacing: 4) {
              Color.clear
                .frame(height: 54)
                .overlay(alignment: .top) {
                  if let thumb = viewModel.thumbnail(for: photo) {
                    Image(sampleCGImage: thumb)
                      .resizable()
                      .scaledToFill()
                  } else {
                    MediaPipePalette.recessedSurface
                  }
                }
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
                      .font(.system(size: 13, weight: .bold))
                      .foregroundStyle(.white, MediaPipePalette.tealPrimary)
                      .padding(4)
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
          .frame(maxWidth: .infinity)
          .accessibilityLabel(photo.label)
          .accessibilityIdentifier("sample_photo_\(photo.id)")
        }
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSamplePhoto)
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 20)
  }

  // MARK: - Camera Workspace

  private var cameraWorkspace: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch viewModel.cameraStatus {
      case .running, .starting, .idle:
        ZStack {
          MediaPipeCameraPreviewView(
            session: viewModel.captureSession,
            videoGravity: .resizeAspectFill,
            isMirrored: viewModel.isVideoMirrored
          )
          .overlay {
            if let liveMask = viewModel.liveMaskImage {
              GeometryReader { geo in
                Image(sampleCGImage: liveMask)
                  .resizable()
                  .interpolation(.medium)
                  .aspectRatio(contentMode: .fill)
                  .frame(width: geo.size.width, height: geo.size.height)
                  .clipped()
              }
              .allowsHitTesting(false)
            }
          }

          if viewModel.cameraStatus == .starting {
            ProgressView("Starting Camera…")
              .padding(14)
              .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 360)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topTrailing) {
          if viewModel.canSwitchCamera {
            Button {
              viewModel.toggleCameraPosition()
            } label: {
              Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
            }
            .buttonStyle(.plain)
            .padding(12)
            .accessibilityLabel("Switch camera")
            .accessibilityIdentifier("switch_camera_button")
          }
        }

        displayStyleBar

      case .unavailable:
        ContentUnavailableView {
          Label("Camera Unavailable", systemImage: "camera.fill")
        } description: {
          Text(
            "Live camera segmentation requires a device with a camera. Use Gallery mode to segment bundled photos or items from your library."
          )
        } actions: {
          Button("Open Gallery") {
            viewModel.selectTab(.gallery)
          }
          .buttonStyle(.borderedProminent)
          .tint(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("camera_fallback_gallery_button")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)

      case .permissionDenied:
        ContentUnavailableView {
          Label("Camera Access Needed", systemImage: "lock.shield")
        } description: {
          Text("Enable Camera access in Settings to run real-time segmentation on the live video feed.")
        } actions: {
          HStack(spacing: 10) {
            Button("Open Settings") {
              MediaPipePlatform.openPrivacySettings(pane: .camera)
            }
            .buttonStyle(.borderedProminent)
            .tint(MediaPipePalette.tealPrimary)

            Button("Switch to Gallery") {
              viewModel.selectTab(.gallery)
            }
            .buttonStyle(.bordered)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)

      case .failed(let message):
        ContentUnavailableView {
          Label("Camera Error", systemImage: "exclamationmark.triangle")
        } description: {
          Text(message)
        } actions: {
          Button("Switch to Gallery") {
            viewModel.selectTab(.gallery)
          }
          .buttonStyle(.borderedProminent)
          .tint(MediaPipePalette.tealPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
      }
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 22)
  }

  // MARK: - Media Import

  private func handlePickedMedia(_ item: PhotosPickerItem) async {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    if isMovie, let movie = try? await item.loadTransferable(type: PickedMovieFile.self) {
      viewModel.loadCustomVideo(url: movie.url, label: "Library Video")
      return
    }
    if let data = try? await item.loadTransferable(type: Data.self) {
      viewModel.setCustomPhotoData(data, label: "Library Photo")
    }
  }
}

// MARK: - Detected Classes Legend Card

private struct DetectedClassesCard: View {
  let output: ImageSegmenterOutput
  let displayStyle: ImageSegmenterDisplayStyle
  let highlightedCategoryIndex: Int?
  let onTapClass: (Int) -> Void
  let onClearHighlight: () -> Void

  private var visibleClasses: [ImageSegmenterClassStats] {
    // Filter out sub-0.1% noise fringes unless there are very few classes.
    let significant = output.classes.filter { $0.fraction >= 0.002 }
    return significant.isEmpty ? output.classes : significant
  }

  private var formattedLatency: String {
    if output.inferenceTimeMs >= 1_000 {
      return String(format: "%.2f s", output.inferenceTimeMs / 1_000.0)
    }
    return String(format: "%.1f ms", output.inferenceTimeMs)
  }

  private var interactionHint: String {
    switch displayStyle {
    case .confidence:
      return "Tap a class for heatmap"
    case .overlay, .mask:
      return highlightedCategoryIndex == nil ? "Tap a class to isolate" : "Tap again to show all"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Detected Classes")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)

          Text(interactionHint)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 4)

        if highlightedCategoryIndex != nil {
          Button("Show All", action: onClearHighlight)
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
            .buttonStyle(.plain)
            .accessibilityIdentifier("legend_show_all_button")
        } else {
          Text("\(visibleClasses.count) \(visibleClasses.count == 1 ? "class" : "classes")")
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(MediaPipePalette.tealContainer, in: Capsule())
        }
      }

      VStack(spacing: 7) {
        ForEach(visibleClasses.prefix(6)) { item in
          let isHighlighted = highlightedCategoryIndex == item.categoryIndex
          let isActiveConfidence =
            displayStyle == .confidence
            && (highlightedCategoryIndex ?? output.defaultConfidenceCategoryIndex) == item.categoryIndex

          Button {
            onTapClass(item.categoryIndex)
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              HStack(spacing: 8) {
                Circle()
                  .fill(item.color.swiftUIColor)
                  .frame(width: 11, height: 11)
                  .overlay(
                    Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.75)
                  )

                Text(item.displayLabel)
                  .font(.subheadline.weight(isHighlighted || isActiveConfidence ? .semibold : .medium))
                  .foregroundStyle(.primary)
                  .lineLimit(1)

                if item.isBackground {
                  Text("BG")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(.primary.opacity(0.08), in: Capsule())
                }

                Spacer(minLength: 4)

                Text(item.percentageText)
                  .font(.subheadline.weight(.semibold).monospacedDigit())
                  .foregroundStyle(isHighlighted || isActiveConfidence ? MediaPipePalette.tealPrimary : .primary)
              }

              GeometryReader { geo in
                ZStack(alignment: .leading) {
                  Capsule()
                    .fill(MediaPipePalette.recessedSurface)
                    .frame(height: 5)

                  Capsule()
                    .fill(item.color.swiftUIColor)
                    .frame(
                      width: max(6, geo.size.width * CGFloat(min(max(item.fraction, 0.0), 1.0))),
                      height: 5
                    )
                }
              }
              .frame(height: 5)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                  isHighlighted || isActiveConfidence
                    ? MediaPipePalette.tealContainer.opacity(0.45)
                    : MediaPipePalette.recessedSurface.opacity(0.55)
                )
            )
            .overlay(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                  isHighlighted || isActiveConfidence
                    ? MediaPipePalette.tealPrimary.opacity(0.75)
                    : Color.clear,
                  lineWidth: 1.25
                )
            )
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("class_row_\(item.label.lowercased())")
        }
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Latency",
          value: formattedLatency,
          systemImage: "bolt.fill"
        )
        .accessibilityIdentifier("metric_latency")

        MediaPipeMetricTile(
          label: "Mask Size",
          value: "\(output.width)×\(output.height)",
          systemImage: "aspectratio"
        )
        .accessibilityIdentifier("metric_mask_size")

        MediaPipeMetricTile(
          label: "Foreground",
          value: "\(output.foregroundClasses.count) \(output.foregroundClasses.count == 1 ? "class" : "classes")",
          systemImage: "square.stack.3d.up.fill"
        )
        .accessibilityIdentifier("metric_foreground_count")
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("detected_classes_card")
  }
}

// MARK: - Settings Sheet

private struct ImageSegmenterSettingsSheet: View {
  @Bindable var viewModel: ImageSegmenterViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Model & Settings") {
      Section {
        Picker(
          "Model",
          selection: Binding(
            get: { viewModel.selectedModel },
            set: { viewModel.selectModel($0) }
          )
        ) {
          ForEach(ImageSegmenterModelOption.allCases) { model in
            Text(model.displayName).tag(model)
          }
        }
        .disabled(viewModel.isBusy)
        .accessibilityIdentifier("picker_model")
      } header: {
        Text("Segmentation Model")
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
            ForEach(ImageSegmenterDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        } footer: {
          Text("GPU uses Metal acceleration on supported devices.")
        }
      }

      Section {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Overlay Opacity")
            Spacer()
            Text("\(Int((viewModel.overlayOpacity * 100).rounded()))%")
              .font(.subheadline.monospacedDigit())
              .foregroundStyle(.secondary)
          }
          Slider(
            value: Binding(
              get: { viewModel.overlayOpacity },
              set: { viewModel.setOverlayOpacity($0) }
            ),
            in: 0.25...0.90,
            step: 0.05
          )
          .tint(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("slider_overlay_opacity")
        }
      } header: {
        Text("Overlay Appearance")
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Running Mode", value: viewModel.runningMode.rawValue)
        if !viewModel.modelLabels.isEmpty {
          LabeledContent("Model Labels", value: "\(viewModel.modelLabels.count)")
        }
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.1f ms", loadMs))
        }
      }
    }
  }
}

private extension SegmentationRGBAColor {
  var swiftUIColor: Color {
    Color(red: redFraction, green: greenFraction, blue: blueFraction)
  }
}

#Preview {
  ImageSegmenterView()
}
