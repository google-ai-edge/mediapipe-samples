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

/// Sleek SwiftUI screen for the MediaPipe Pose Landmarker sample app.
public struct PoseLandmarkerView: View {
  private let viewModel: PoseLandmarkerViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  public init(viewModel: PoseLandmarkerViewModel = PoseLandmarkerViewModel()) {
    self.viewModel = viewModel
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.activeLatencyMs
          )

          workspaceModePicker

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

          switch viewModel.workspaceMode {
          case .gallery:
            galleryWorkspace
          case .camera:
            cameraWorkspace
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .animation(.snappy(duration: 0.24), value: viewModel.workspaceMode)
        .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Pose Landmarker",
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
        PoseLandmarkerSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        Task {
          await handlePickedItem(newItem)
          pickedMediaItem = nil
        }
      }
      .onDisappear {
        viewModel.stopCameraIfNeeded()
      }
    }
  }

  // MARK: - Mode Switcher

  private var workspaceModePicker: some View {
    HStack(spacing: 4) {
      ForEach(PoseWorkspaceMode.allCases) { mode in
        let isSelected = viewModel.workspaceMode == mode
        Button {
          viewModel.setWorkspaceMode(mode)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: mode.systemImage)
              .font(.caption.weight(.semibold))
            Text(mode.label)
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
        .accessibilityIdentifier("workspace_mode_\(mode.rawValue)")
      }
    }
    .padding(3)
    .background(MediaPipePalette.cardBackground, in: Capsule())
    .overlay(Capsule().strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1))
    .sensoryFeedback(.selection, trigger: viewModel.workspaceMode)
  }

  // MARK: - Gallery Workspace

  private var galleryWorkspace: some View {
    VStack(alignment: .leading, spacing: 10) {
      galleryStageCard
      sampleStripCard
      PoseTelemetryCard(
        result: viewModel.activeResult,
        regionVisibilities: viewModel.primaryPoseRegionVisibilities,
        model: viewModel.selectedModel,
        isDetecting: viewModel.isBusy,
        showSegmentationMask: viewModel.outputSegmentationMasks
      )
    }
  }

  private var galleryStageCard: some View {
    ZStack {
      MediaPipePalette.recessedSurface

      if let videoURL = viewModel.activeVideoURL {
        PoseVideoStageView(
          videoURL: videoURL,
          result: viewModel.activeResult,
          segmentationOverlays: viewModel.segmentationOverlayImages,
          videoSize: viewModel.videoResult?.videoSize ?? .zero,
          onTimeUpdate: { seconds in
            viewModel.updateVideoPlaybackTime(seconds)
          }
        )
      } else if let image = viewModel.galleryImage {
        GeometryReader { proxy in
          let fitRect = PoseOverlayGeometry.aspectRect(
            contentSize: image.size,
            in: proxy.size,
            contentMode: .fit
          )
          ZStack {
            Image(uiImage: image)
              .resizable()
              .scaledToFit()
              .frame(width: proxy.size.width, height: proxy.size.height)

            if viewModel.outputSegmentationMasks {
              ForEach(
                Array(viewModel.segmentationOverlayImages.enumerated()),
                id: \.offset
              ) { _, overlayImage in
                Image(uiImage: overlayImage)
                  .resizable()
                  .frame(width: fitRect.width, height: fitRect.height)
                  .position(x: fitRect.midX, y: fitRect.midY)
                  .allowsHitTesting(false)
              }
            }

            if let result = viewModel.activeResult, !result.poses.isEmpty {
              PoseSkeletonCanvas(
                poses: result.poses,
                imageSize: image.size,
                contentMode: .fit
              )
              .allowsHitTesting(false)
            }
          }
        }
      } else {
        ContentUnavailableView(
          "No Media Selected",
          systemImage: "figure.stand",
          description: Text("Select a sample pose below or pick a photo or video from your library.")
        )
      }
    }
    .frame(height: 240)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(alignment: .topLeading) {
      HStack(spacing: 5) {
        Image(systemName: viewModel.isVideoSelected ? "video.fill" : "figure.stand")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(MediaPipePalette.tealPrimary)
        Text(viewModel.galleryMediaLabel)
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .mediaPipeGlassPill()
      .padding(10)
    }
    .overlay(alignment: .topTrailing) {
      if let result = viewModel.activeResult {
        let count = result.poses.count
        let pillText =
          count == 0
          ? "No Pose"
          : "\(count) \(count == 1 ? "Pose" : "Poses") · \(result.totalLandmarkCount) pts"
        Text(pillText)
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(.primary)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .mediaPipeGlassPill(tint: count > 0 ? MediaPipePalette.tealPrimary : nil)
          .padding(10)
          .accessibilityIdentifier("stage_pose_badge")
      }
    }
    .overlay(alignment: .bottom) {
      if viewModel.isBusy {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
            .tint(MediaPipePalette.tealPrimary)
          Text(
            viewModel.videoProgress.map { "Analyzing frame \($0.completed)/\($0.total)…" }
              ?? (viewModel.isModelLoading ? "Loading model…" : "Detecting pose…")
          )
          .font(.caption.weight(.semibold))
          .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .padding(.bottom, 12)
      }
    }
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityIdentifier("gallery_stage_card")
  }

  private var sampleStripCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Sample Poses")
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
            Text("Photos & Video")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 11)
          .padding(.vertical, 5.5)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick a photo or video from Photos")
        .accessibilityIdentifier("pick_media_button")
      }

      HStack(spacing: 8) {
        ForEach(BundledPoseSample.all) { sample in
          let isSelected = !viewModel.isUsingCustomMedia && viewModel.selectedSample == sample
          Button {
            viewModel.selectSample(sample)
          } label: {
            VStack(spacing: 4) {
              ZStack(alignment: .topTrailing) {
                Color.clear
                  .frame(maxWidth: .infinity)
                  .frame(height: 56)
                  .overlay(alignment: .top) {
                    if let thumb = viewModel.thumbnail(for: sample) {
                      Image(uiImage: thumb)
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

                if isSelected {
                  Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white, MediaPipePalette.tealPrimary)
                    .padding(4)
                }
              }

              Text(sample.label)
                .font(.caption2.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? MediaPipePalette.tealPrimary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
          }
          .buttonStyle(.plain)
          .frame(maxWidth: .infinity)
          .accessibilityIdentifier("sample_\(sample.id)")
        }
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSample)
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 18)
  }

  // MARK: - Live Camera Workspace

  private var cameraWorkspace: some View {
    VStack(alignment: .leading, spacing: 10) {
      Group {
        switch viewModel.cameraState {
        case .simulatorUnavailable:
          cameraUnavailableCard(
            title: "Camera Unavailable",
            systemImage: "camera.fill",
            description:
              "Live camera pose tracking requires a physical iPhone or iPad. Switch to Gallery to explore bundled poses or pick photos and videos."
          )
        case .permissionDenied:
          cameraUnavailableCard(
            title: "Camera Access Needed",
            systemImage: "camera.metering.unknown",
            description:
              "Enable camera permissions in Settings to run real-time pose landmarking, or switch to Gallery to analyze photos and videos."
          )
        case .failed(let message):
          cameraUnavailableCard(
            title: "Camera Error",
            systemImage: "exclamationmark.triangle.fill",
            description: message
          )
        case .idle, .starting, .running:
          liveCameraStageCard
        }
      }

      if viewModel.cameraState == .running || viewModel.liveResult != nil {
        PoseTelemetryCard(
          result: viewModel.activeResult,
          regionVisibilities: viewModel.primaryPoseRegionVisibilities,
          model: viewModel.selectedModel,
          isDetecting: viewModel.isModelLoading,
          showSegmentationMask: viewModel.outputSegmentationMasks
        )
      }
    }
  }

  private var liveCameraStageCard: some View {
    ZStack {
      Color.black

      CameraPreviewLayerView(session: viewModel.captureSession)

      if let liveResult = viewModel.liveResult, !liveResult.poses.isEmpty {
        PoseSkeletonCanvas(
          poses: liveResult.poses,
          imageSize: liveResult.imageSize == .zero
            ? CGSize(width: 720, height: 1280)
            : liveResult.imageSize,
          contentMode: .fill
        )
        .allowsHitTesting(false)
      }

      if viewModel.cameraState == .starting || viewModel.isModelLoading {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
            .tint(.white)
          Text("Starting live camera…")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
      }
    }
    .frame(height: 430)
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .overlay(alignment: .topLeading) {
      let count = viewModel.liveResult?.poses.count ?? 0
      HStack(spacing: 6) {
        Circle()
          .fill(
            viewModel.cameraState == .running
              ? MediaPipePalette.statusPositive
              : MediaPipePalette.statusModerate
          )
          .frame(width: 7, height: 7)
        Text(count == 0 ? "Searching…" : "\(count) \(count == 1 ? "Pose" : "Poses")")
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(.primary)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
      .padding(12)
    }
    .overlay(alignment: .topTrailing) {
      if viewModel.canFlipCamera {
        Button {
          viewModel.toggleCameraPosition()
        } label: {
          Image(systemName: "camera.rotate.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 36, height: 36)
            .mediaPipeGlassPill()
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityLabel("Switch front and back camera")
        .accessibilityIdentifier("camera_flip_button")
      }
    }
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityIdentifier("camera_stage_card")
  }

  private func cameraUnavailableCard(
    title: String,
    systemImage: String,
    description: String
  ) -> some View {
    VStack(spacing: 14) {
      ContentUnavailableView(
        title,
        systemImage: systemImage,
        description: Text(description)
      )
      .frame(minHeight: 240)

      MediaPipePrimaryButton(
        title: "Open Gallery",
        systemImage: "photo.on.rectangle"
      ) {
        viewModel.setWorkspaceMode(.gallery)
      }
      .accessibilityIdentifier("camera_fallback_gallery_button")
    }
    .padding(16)
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityIdentifier("camera_unavailable_card")
  }

  // MARK: - PhotosPicker Handling

  private func handlePickedItem(_ item: PhotosPickerItem) async {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    if isMovie,
      let movie = try? await item.loadTransferable(type: PickedMovieTransferable.self)
    {
      viewModel.loadPickedVideoURL(movie.url, label: "Library Video")
      return
    }

    if let data = try? await item.loadTransferable(type: Data.self) {
      _ = viewModel.loadPickedImageData(data, label: "Photo Library")
    }
  }
}

// MARK: - Picked Movie Transferable

private struct PickedMovieTransferable: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("pose_picked_\(UUID().uuidString).\(ext)")
      try? FileManager.default.removeItem(at: destination)
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

// MARK: - Pose Overlay Geometry & Skeleton Canvas

private enum PoseOverlayGeometry {
  enum ContentMode {
    case fit
    case fill
  }

  static func aspectRect(
    contentSize: CGSize,
    in boundsSize: CGSize,
    contentMode: ContentMode
  ) -> CGRect {
    guard contentSize.width > 0, contentSize.height > 0,
      boundsSize.width > 0, boundsSize.height > 0
    else {
      return CGRect(origin: .zero, size: boundsSize)
    }

    let widthRatio = boundsSize.width / contentSize.width
    let heightRatio = boundsSize.height / contentSize.height
    let scale = contentMode == .fit ? min(widthRatio, heightRatio) : max(widthRatio, heightRatio)
    let scaledWidth = contentSize.width * scale
    let scaledHeight = contentSize.height * scale
    let originX = (boundsSize.width - scaledWidth) * 0.5
    let originY = (boundsSize.height - scaledHeight) * 0.5
    return CGRect(x: originX, y: originY, width: scaledWidth, height: scaledHeight)
  }
}

private enum PoseSkeletonPalette {
  static let face = Color.white
  static let torso = Color(red: 0.071, green: 0.710, blue: 0.796)
  static let leftSide = Color(red: 0.16, green: 0.78, blue: 0.96)
  static let rightSide = Color(red: 1.0, green: 0.58, blue: 0.22)

  static func color(for region: PoseBodyRegion) -> Color {
    switch region {
    case .face: return face
    case .torso: return torso
    case .leftArm, .leftLeg: return leftSide
    case .rightArm, .rightLeg: return rightSide
    }
  }
}

private struct PoseSkeletonCanvas: View {
  let poses: [DetectedPose]
  let imageSize: CGSize
  let contentMode: PoseOverlayGeometry.ContentMode

  var body: some View {
    Canvas { context, size in
      let drawRect = PoseOverlayGeometry.aspectRect(
        contentSize: imageSize,
        in: size,
        contentMode: contentMode
      )

      for pose in poses {
        let landmarks = pose.landmarks
        guard !landmarks.isEmpty else { continue }

        let points: [CGPoint] = landmarks.map { lm in
          CGPoint(
            x: drawRect.minX + CGFloat(lm.x) * drawRect.width,
            y: drawRect.minY + CGFloat(lm.y) * drawRect.height
          )
        }

        // Draw skeleton connections with a subtle dark casing for crisp legibility on any photo.
        for connection in PoseConnection.canonicalConnections {
          guard connection.start < points.count, connection.end < points.count else { continue }
          let startLandmark = landmarks[connection.start]
          let endLandmark = landmarks[connection.end]
          let pairVisibility = min(
            startLandmark.effectiveVisibility,
            endLandmark.effectiveVisibility
          )
          let opacity = pairVisibility < 0.35 ? 0.35 : 0.95
          let isFaceEdge = connection.region == .face

          var path = Path()
          path.move(to: points[connection.start])
          path.addLine(to: points[connection.end])

          context.stroke(
            path,
            with: .color(Color.black.opacity(0.42 * opacity)),
            style: StrokeStyle(
              lineWidth: isFaceEdge ? 1.6 : 4.2,
              lineCap: .round,
              lineJoin: .round
            )
          )
          context.stroke(
            path,
            with: .color(PoseSkeletonPalette.color(for: connection.region).opacity(isFaceEdge ? 0.78 * opacity : opacity)),
            style: StrokeStyle(
              lineWidth: isFaceEdge ? 0.9 : 2.4,
              lineCap: .round,
              lineJoin: .round
            )
          )
        }

        // Draw color-coded joints with clean halo rings (compact on face to preserve clarity).
        for landmark in landmarks {
          let point = points[landmark.index]
          let isFacePoint = landmark.region == .face
          let radius: CGFloat = isFacePoint ? 1.25 : 3.6
          let opacity = landmark.effectiveVisibility < 0.35 ? 0.40 : 1.0

          let haloRadius = radius + (isFacePoint ? 0.55 : 1.35)
          let haloRect = CGRect(
            x: point.x - haloRadius,
            y: point.y - haloRadius,
            width: haloRadius * 2,
            height: haloRadius * 2
          )
          context.fill(
            Path(ellipseIn: haloRect),
            with: .color(
              isFacePoint
                ? Color.black.opacity(0.45 * opacity)
                : Color.white.opacity(0.94 * opacity)
            )
          )

          let dotRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
          )
          context.fill(
            Path(ellipseIn: dotRect),
            with: .color(PoseSkeletonPalette.color(for: landmark.region).opacity(opacity))
          )
        }
      }
    }
  }
}

// MARK: - Telemetry & Visibility Summary Card

private struct PoseTelemetryCard: View {
  let result: PoseLandmarkerDetectionResult?
  let regionVisibilities: [PoseRegionVisibility]
  let model: PoseLandmarkerModelOption
  let isDetecting: Bool
  let showSegmentationMask: Bool

  private var formattedLatency: String {
    guard let ms = result?.inferenceTimeMs else { return "—" }
    if ms >= 1_000 {
      return String(format: "%.2f s", ms / 1_000.0)
    }
    return String(format: "%.1f ms", ms)
  }

  private var visibleSummary: String {
    guard let result, !result.poses.isEmpty else { return "—" }
    return "\(result.totalVisibleLandmarkCount)/\(result.totalLandmarkCount)"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 8) {
        Text("Pose Summary")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)

        Spacer()

        if showSegmentationMask, let coverage = result?.combinedMaskCoverageFraction {
          Text(String(format: "Mask %.1f%%", coverage * 100.0))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(MediaPipePalette.tealContainer, in: Capsule())
            .accessibilityIdentifier("mask_coverage_pill")
        }

        legendRow
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Poses",
          value: result.map { "\($0.poses.count)" } ?? "—",
          systemImage: "figure.stand"
        )
        .accessibilityIdentifier("metric_pose_count")

        MediaPipeMetricTile(
          label: "Visible",
          value: visibleSummary,
          systemImage: "eye.fill"
        )
        .accessibilityIdentifier("metric_visible_landmarks")

        MediaPipeMetricTile(
          label: "Inference",
          value: formattedLatency,
          systemImage: "bolt.fill"
        )
        .accessibilityIdentifier("metric_inference_time")
      }

      if !regionVisibilities.isEmpty {
        HStack(spacing: 8) {
          ForEach(regionVisibilities) { item in
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 4) {
                Text(item.label)
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(Int((min(max(item.visibility, 0), 1) * 100).rounded()))%")
                  .font(.caption2.weight(.semibold).monospacedDigit())
                  .foregroundStyle(.primary)
              }

              GeometryReader { barProxy in
                ZStack(alignment: .leading) {
                  Capsule()
                    .fill(MediaPipePalette.recessedSurface)
                  Capsule()
                    .fill(barColor(for: item.visibility))
                    .frame(
                      width: max(4, barProxy.size.width * CGFloat(min(max(item.visibility, 0), 1)))
                    )
                }
              }
              .frame(height: 5)
            }
            .frame(maxWidth: .infinity)
          }
        }
        .padding(.top, 2)
        .accessibilityIdentifier("visibility_breakdown_row")
      } else if let result, result.poses.isEmpty, !isDetecting {
        HStack(spacing: 8) {
          Image(systemName: "person.crop.circle.badge.questionmark")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Text(
            "No pose detected with \(model.displayName). Lower confidence thresholds in Settings or try another photo."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("pose_telemetry_card")
  }

  private var legendRow: some View {
    HStack(spacing: 8) {
      legendDot("Core", color: PoseSkeletonPalette.torso)
      legendDot("L", color: PoseSkeletonPalette.leftSide)
      legendDot("R", color: PoseSkeletonPalette.rightSide)
    }
  }

  private func legendDot(_ label: String, color: Color) -> some View {
    HStack(spacing: 3) {
      Circle()
        .fill(color)
        .frame(width: 7, height: 7)
      Text(label)
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
    }
  }

  private func barColor(for visibility: Float) -> Color {
    if visibility >= 0.75 {
      return MediaPipePalette.statusPositive
    } else if visibility >= 0.45 {
      return MediaPipePalette.tealPrimary
    } else {
      return MediaPipePalette.statusModerate
    }
  }
}

// MARK: - Video Stage View

private struct PoseVideoStageView: View {
  let videoURL: URL
  let result: PoseLandmarkerDetectionResult?
  let segmentationOverlays: [UIImage]
  let videoSize: CGSize
  let onTimeUpdate: (Double) -> Void

  @State private var player: AVPlayer?
  @State private var isPlaying = false
  @State private var currentTime: Double = 0
  @State private var duration: Double = 0
  @State private var timeObserverToken: Any?

  var body: some View {
    GeometryReader { proxy in
      let effectiveSize = videoSize == .zero ? CGSize(width: 16, height: 9) : videoSize
      let fitRect = PoseOverlayGeometry.aspectRect(
        contentSize: effectiveSize,
        in: proxy.size,
        contentMode: .fit
      )

      ZStack {
        if let player {
          AVPlayerLayerRepresentable(player: player)
        }

        ForEach(Array(segmentationOverlays.enumerated()), id: \.offset) { _, overlay in
          Image(uiImage: overlay)
            .resizable()
            .frame(width: fitRect.width, height: fitRect.height)
            .position(x: fitRect.midX, y: fitRect.midY)
            .allowsHitTesting(false)
        }

        if let result, !result.poses.isEmpty {
          PoseSkeletonCanvas(
            poses: result.poses,
            imageSize: effectiveSize,
            contentMode: .fit
          )
          .allowsHitTesting(false)
        }
      }
      .overlay(alignment: .bottom) {
        HStack(spacing: 10) {
          Button {
            togglePlayback()
          } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
              .font(.caption.weight(.bold))
              .foregroundStyle(.primary)
              .frame(width: 28, height: 28)
          }
          .buttonStyle(.plain)

          Slider(
            value: Binding(
              get: { currentTime },
              set: { newValue in
                currentTime = newValue
                seek(to: newValue)
              }
            ),
            in: 0...max(duration, 0.1)
          )
          .tint(MediaPipePalette.tealPrimary)

          Text(String(format: "%.1fs", currentTime))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
            .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .mediaPipeGlassPill()
        .padding(10)
      }
    }
    .task(id: videoURL) {
      await configurePlayer(for: videoURL)
    }
    .onDisappear {
      tearDownPlayer()
    }
  }

  private func configurePlayer(for url: URL) async {
    tearDownPlayer()
    let asset = AVURLAsset(url: url)
    let loadedDuration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
    duration = loadedDuration.isFinite ? max(loadedDuration, 0) : 0
    currentTime = 0

    let newPlayer = AVPlayer(url: url)
    let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
    timeObserverToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
      time in
      let seconds = CMTimeGetSeconds(time)
      guard seconds.isFinite else { return }
      Task { @MainActor in
        currentTime = seconds
        onTimeUpdate(seconds)
        if duration > 0, seconds >= duration - 0.05 {
          isPlaying = false
          newPlayer.pause()
        }
      }
    }
    player = newPlayer
  }

  private func togglePlayback() {
    guard let player else { return }
    if isPlaying {
      player.pause()
      isPlaying = false
    } else {
      if duration > 0, currentTime >= duration - 0.1 {
        seek(to: 0)
      }
      player.play()
      isPlaying = true
    }
  }

  private func seek(to seconds: Double) {
    let target = CMTime(seconds: seconds, preferredTimescale: 600)
    player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    onTimeUpdate(seconds)
  }

  private func tearDownPlayer() {
    if let player, let token = timeObserverToken {
      player.removeTimeObserver(token)
    }
    timeObserverToken = nil
    player?.pause()
    player = nil
    isPlaying = false
  }
}

private struct AVPlayerLayerRepresentable: UIViewRepresentable {
  let player: AVPlayer

  final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  }

  func makeUIView(context: Context) -> PlayerContainerView {
    let view = PlayerContainerView()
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

// MARK: - Camera Preview Representable

private struct CameraPreviewLayerView: UIViewRepresentable {
  let session: AVCaptureSession

  final class CameraContainerView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
  }

  func makeUIView(context: Context) -> CameraContainerView {
    let view = CameraContainerView()
    view.previewLayer.videoGravity = .resizeAspectFill
    view.previewLayer.session = session
    return view
  }

  func updateUIView(_ uiView: CameraContainerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
  }
}

// MARK: - Settings Sheet

private struct PoseLandmarkerSettingsSheet: View {
  let viewModel: PoseLandmarkerViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Pose Settings") {
      Section {
        Picker(
          "Model",
          selection: Binding(
            get: { viewModel.selectedModel },
            set: { viewModel.selectModel($0) }
          )
        ) {
          ForEach(PoseLandmarkerModelOption.allCases) { model in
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

      if viewModel.showsDelegatePickerInUI {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(PoseLandmarkerDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        } footer: {
          Text("Choose CPU or GPU (Metal) execution for on-device pose landmarking.")
        }
      }

      Section("Detection Thresholds") {
        Stepper(
          value: Binding(
            get: { viewModel.numPoses },
            set: { viewModel.setNumPoses($0) }
          ),
          in: PoseLandmarkerConfiguration.minPoses...PoseLandmarkerConfiguration.maxPoses
        ) {
          LabeledContent("Max Poses", value: "\(viewModel.numPoses)")
        }
        .accessibilityIdentifier("stepper_num_poses")

        confidenceRow(
          title: "Pose Detection",
          value: viewModel.minPoseDetectionConfidence,
          identifier: "slider_detection_confidence"
        ) {
          viewModel.setMinPoseDetectionConfidence($0)
        }

        confidenceRow(
          title: "Pose Presence",
          value: viewModel.minPosePresenceConfidence,
          identifier: "slider_presence_confidence"
        ) {
          viewModel.setMinPosePresenceConfidence($0)
        }

        confidenceRow(
          title: "Tracking",
          value: viewModel.minTrackingConfidence,
          identifier: "slider_tracking_confidence"
        ) {
          viewModel.setMinTrackingConfidence($0)
        }
      }

      Section("Visualization") {
        Toggle(
          isOn: Binding(
            get: { viewModel.outputSegmentationMasks },
            set: { viewModel.setOutputSegmentationMasks($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Segmentation Mask")
            Text("Overlay each person's pixel-level body mask.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityIdentifier("toggle_segmentation_mask")
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Running Mode", value: viewModel.runningMode.displayName)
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

  private func confidenceRow(
    title: String,
    value: Float,
    identifier: String,
    onChange: @escaping (Float) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
          .font(.subheadline)
        Spacer()
        Text(String(format: "%.2f", value))
          .font(.subheadline.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.tealPrimary)
      }
      Slider(
        value: Binding(
          get: { Double(value) },
          set: { onChange(Float($0)) }
        ),
        in: 0.10...0.95,
        step: 0.05
      )
      .accessibilityIdentifier(identifier)
    }
    .padding(.vertical, 2)
  }
}

#Preview {
  PoseLandmarkerView()
}
