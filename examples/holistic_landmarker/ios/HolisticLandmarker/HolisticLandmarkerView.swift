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

// MARK: - Overlay Palette

private enum HolisticOverlayPalette {
  static let faceTesselation = Color(red: 0.08, green: 0.72, blue: 0.96).opacity(0.30)
  static let faceContour = Color(red: 0.05, green: 0.68, blue: 0.95)
  static let faceIris = Color(red: 0.22, green: 0.88, blue: 0.98)
  static let poseLine = Color(red: 0.07, green: 0.71, blue: 0.80)
  static let leftHand = Color(red: 0.07, green: 0.78, blue: 0.51)
  static let rightHand = Color(red: 0.98, green: 0.45, blue: 0.18)
  static let maskTint = Color(red: 0.07, green: 0.71, blue: 0.80)
}

// MARK: - Main View

/// Sleek SwiftUI screen for the MediaPipe Holistic Landmarker sample app.
public struct HolisticLandmarkerView: View {
  @State private var viewModel: HolisticLandmarkerViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?
  @State private var showAllBlendshapes = false

  public init(viewModel: HolisticLandmarkerViewModel = HolisticLandmarkerViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      Group {
        switch viewModel.selectedWorkspace {
        case .gallery:
          galleryWorkspace
        case .camera:
          cameraWorkspace
        }
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Holistic Landmarker",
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
        HolisticLandmarkerSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        handlePickedMedia(newItem)
      }
      .onDisappear {
        viewModel.onDisappear()
      }
    }
  }

  // MARK: - Shared Header Stack

  private var topChrome: some View {
    VStack(spacing: 8) {
      MediaPipeStatusStrip(
        status: viewModel.statusBadge,
        delegateLabel: viewModel.selectedDelegate.shortName,
        latencyMs: viewModel.activeResult?.inferenceTimeMs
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
          get: { viewModel.selectedWorkspace },
          set: { viewModel.selectWorkspace($0) }
        )
      ) {
        ForEach(HolisticWorkspaceTab.allCases) { tab in
          Label(tab.label, systemImage: tab.systemImage).tag(tab)
        }
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("workspace_picker")
    }
  }

  // MARK: - Gallery Workspace

  private var galleryWorkspace: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        topChrome

        galleryStageCard

        layerToggleBar

        sampleSelectorStrip

        if let output = viewModel.activeResult {
          HolisticSummaryCard(
            output: output,
            showBlendshapes: viewModel.outputFaceBlendshapes,
            showAllBlendshapes: $showAllBlendshapes
          )
          .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 6)
      .padding(.bottom, 20)
      .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
      .animation(.snappy(duration: 0.24), value: viewModel.activeResult != nil)
    }
  }

  private var galleryStageCard: some View {
    ZStack {
      MediaPipePalette.recessedSurface

      if viewModel.isShowingVideo, let player = viewModel.videoPlayer {
        HolisticVideoPlayerView(player: player)
      } else if let image = viewModel.activeImage {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
      } else {
        VStack(spacing: 8) {
          Image(systemName: "figure.stand")
            .font(.largeTitle)
            .foregroundStyle(.secondary)
          Text("Select a sample photo or pick media")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }

      if let output = viewModel.activeResult {
        HolisticLandmarkCanvas(
          output: output,
          maskImage: viewModel.maskOverlayImage,
          showFace: viewModel.showFace,
          showPose: viewModel.showPose,
          showHands: viewModel.showHands,
          showMask: viewModel.outputPoseSegmentationMask,
          contentMode: .fit
        )
        .allowsHitTesting(false)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 300)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(alignment: .topLeading) {
      HStack(spacing: 5) {
        Image(systemName: viewModel.isShowingVideo ? "film" : "photo")
          .font(.caption2.weight(.semibold))
        Text(viewModel.activeMediaLabel)
          .font(.caption2.weight(.semibold))
          .lineLimit(1)
      }
      .foregroundStyle(.primary)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .mediaPipeGlassPill()
      .padding(10)
    }
    .overlay(alignment: .topTrailing) {
      if viewModel.isBusy {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.mini)
            .tint(MediaPipePalette.tealPrimary)
          if viewModel.videoProgressTotal > 0 {
            Text("\(viewModel.videoProgressCompleted)/\(viewModel.videoProgressTotal)")
              .font(.caption2.weight(.semibold).monospacedDigit())
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .padding(10)
      }
    }
    .overlay(alignment: .bottom) {
      if viewModel.isShowingVideo, viewModel.videoPlayer != nil {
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
          .padding(.horizontal, 14)
          .padding(.vertical, 7)
          .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 10)
        .accessibilityIdentifier("video_play_pause_button")
      }
    }
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityIdentifier("gallery_stage")
  }

  private var layerToggleBar: some View {
    HStack(spacing: 6) {
      LayerTogglePill(
        title: "Face",
        color: HolisticOverlayPalette.faceContour,
        isOn: viewModel.showFace,
        countBadge: viewModel.activeResult.map { $0.hasFace ? "\($0.faceLandmarks.count)" : nil }
          ?? nil
      ) {
        viewModel.toggleFaceLayer()
      }
      .accessibilityIdentifier("toggle_layer_face")

      LayerTogglePill(
        title: "Pose",
        color: HolisticOverlayPalette.poseLine,
        isOn: viewModel.showPose,
        countBadge: viewModel.activeResult.map { $0.hasPose ? "\($0.poseLandmarks.count)" : nil }
          ?? nil
      ) {
        viewModel.togglePoseLayer()
      }
      .accessibilityIdentifier("toggle_layer_pose")

      LayerTogglePill(
        title: "Hands",
        color: HolisticOverlayPalette.rightHand,
        secondaryColor: HolisticOverlayPalette.leftHand,
        isOn: viewModel.showHands,
        countBadge: viewModel.activeResult.map {
          $0.detectedHandsCount > 0 ? "\($0.detectedHandsCount)" : nil
        } ?? nil
      ) {
        viewModel.toggleHandsLayer()
      }
      .accessibilityIdentifier("toggle_layer_hands")

      LayerTogglePill(
        title: "Mask",
        color: HolisticOverlayPalette.maskTint,
        systemImage: "person.fill.viewfinder",
        isOn: viewModel.outputPoseSegmentationMask,
        countBadge: nil
      ) {
        viewModel.toggleSegmentationMaskLayer()
      }
      .accessibilityIdentifier("toggle_layer_mask")
    }
  }

  private var sampleSelectorStrip: some View {
    HStack(spacing: 8) {
      ForEach(BundledHolisticSample.allCases) { sample in
        let isSelected =
          viewModel.customImage == nil && !viewModel.isShowingVideo
          && viewModel.selectedSample == sample
        Button {
          viewModel.selectSample(sample)
        } label: {
          HStack(spacing: 6) {
            Group {
              if let thumb = viewModel.sampleImage(for: sample) {
                Image(uiImage: thumb)
                  .resizable()
                  .scaledToFill()
              } else {
                MediaPipePalette.recessedSurface
              }
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(sample.label)
              .font(.caption.weight(isSelected ? .semibold : .medium))
              .foregroundStyle(isSelected ? MediaPipePalette.onTealContainer : .primary)
              .lineLimit(1)
          }
          .padding(.leading, 4)
          .padding(.trailing, 7)
          .padding(.vertical, 4)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(isSelected ? MediaPipePalette.tealContainer : MediaPipePalette.cardBackground)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(
                isSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.cardStroke,
                lineWidth: isSelected ? 1.5 : 1
              )
          )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sample \(sample.label)")
        .accessibilityIdentifier("sample_\(sample.id)")
      }

      PhotosPicker(
        selection: $pickedMediaItem,
        matching: .any(of: [.images, .videos]),
        photoLibrary: .shared()
      ) {
        VStack(spacing: 2) {
          Image(systemName: "photo.badge.plus")
            .font(.subheadline.weight(.semibold))
          Text("Media")
            .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.white)
        .frame(width: 54, height: 42)
        .background(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(MediaPipePalette.brandGradient)
        )
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Pick photo or video from library")
      .accessibilityIdentifier("pick_media_button")
    }
    .sensoryFeedback(.selection, trigger: viewModel.selectedSample)
  }

  // MARK: - Camera Workspace

  private var cameraWorkspace: some View {
    VStack(spacing: 10) {
      topChrome
        .padding(.horizontal, 16)
        .padding(.top, 6)

      if !viewModel.isCameraHardwareAvailable || viewModel.cameraStatus == .unavailable {
        ContentUnavailableView {
          Label("Camera Unavailable", systemImage: "camera.viewfinder")
        } description: {
          Text(
            "Live holistic tracking requires a physical iPhone or iPad camera. Explore bundled photos or pick media in the Gallery tab."
          )
        } actions: {
          Button("Open Gallery") {
            viewModel.selectWorkspace(.gallery)
          }
          .buttonStyle(.borderedProminent)
          .tint(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("camera_fallback_open_gallery")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mediaPipeCard(cornerRadius: 22)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
      } else if viewModel.cameraStatus == .permissionDenied {
        ContentUnavailableView {
          Label("Camera Access Needed", systemImage: "lock.shield")
        } description: {
          Text(
            "Allow camera access in Settings to detect live face, pose, and hand landmarks."
          )
        } actions: {
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              UIApplication.shared.open(url)
            }
          }
          .buttonStyle(.borderedProminent)
          .tint(MediaPipePalette.tealPrimary)

          Button("Use Gallery") {
            viewModel.selectWorkspace(.gallery)
          }
          .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mediaPipeCard(cornerRadius: 22)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
      } else {
        liveCameraStage
          .padding(.horizontal, 16)

        layerToggleBar
          .padding(.horizontal, 16)
          .padding(.bottom, 14)
      }
    }
  }

  private var liveCameraStage: some View {
    ZStack {
      HolisticCameraPreviewView(session: viewModel.captureSession)

      if let output = viewModel.liveResult {
        HolisticLandmarkCanvas(
          output: output,
          maskImage: viewModel.maskOverlayImage,
          showFace: viewModel.showFace,
          showPose: viewModel.showPose,
          showHands: viewModel.showHands,
          showMask: viewModel.outputPoseSegmentationMask,
          contentMode: .fill
        )
        .allowsHitTesting(false)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .overlay(alignment: .topTrailing) {
      Button {
        viewModel.flipCamera()
      } label: {
        Image(systemName: "camera.rotate.fill")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .frame(width: 38, height: 38)
          .mediaPipeGlassPill()
      }
      .buttonStyle(.plain)
      .padding(12)
      .accessibilityLabel("Flip camera")
      .accessibilityIdentifier("flip_camera_button")
    }
    .overlay(alignment: .bottom) {
      if let live = viewModel.liveResult {
        HStack(spacing: 12) {
          livePillStat(label: "Face", value: "\(live.faceLandmarks.count)")
          livePillStat(label: "Pose", value: "\(live.poseLandmarks.count)")
          livePillStat(label: "Hands", value: "\(live.detectedHandsCount)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .mediaPipeGlassPill()
        .padding(.bottom, 12)
      }
    }
    .mediaPipeCard(cornerRadius: 22)
  }

  private func livePillStat(label: String, value: String) -> some View {
    HStack(spacing: 4) {
      Text(label)
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
      Text(value)
        .font(.caption.weight(.bold).monospacedDigit())
        .foregroundStyle(.primary)
    }
  }

  // MARK: - PhotosPicker Handling

  private func handlePickedMedia(_ item: PhotosPickerItem) {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    Task {
      if isMovie, let movie = try? await item.loadTransferable(type: PickedMovieTransferable.self) {
        viewModel.triggerLoadCustomVideo(url: movie.url, label: "Library Video")
      } else if let data = try? await item.loadTransferable(type: Data.self) {
        _ = viewModel.loadCustomImageData(data, label: "Photo Library")
      }
      pickedMediaItem = nil
    }
  }
}

// MARK: - Transferable Video Picker Payload

private struct PickedMovieTransferable: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("holistic_video_\(UUID().uuidString).\(ext)")
      try? FileManager.default.removeItem(at: destination)
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

// MARK: - Layer Toggle Pill

private struct LayerTogglePill: View {
  let title: String
  let color: Color
  var secondaryColor: Color? = nil
  var systemImage: String? = nil
  let isOn: Bool
  let countBadge: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if let systemImage {
          Image(systemName: systemImage)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(isOn ? color : .secondary)
        } else if let secondaryColor {
          HStack(spacing: 2) {
            Circle()
              .fill(isOn ? secondaryColor : Color.secondary.opacity(0.45))
              .frame(width: 6, height: 6)
            Circle()
              .fill(isOn ? color : Color.secondary.opacity(0.45))
              .frame(width: 6, height: 6)
          }
        } else {
          Circle()
            .fill(isOn ? color : Color.secondary.opacity(0.45))
            .frame(width: 7, height: 7)
        }

        Text(title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(isOn ? .primary : .secondary)
          .lineLimit(1)

        if let countBadge {
          Text(countBadge)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(isOn ? color : .secondary)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 6)
      .padding(.vertical, 7)
      .background(
        Capsule()
          .fill(isOn ? color.opacity(0.14) : MediaPipePalette.cardBackground)
      )
      .overlay(
        Capsule()
          .strokeBorder(
            isOn ? color.opacity(0.55) : MediaPipePalette.cardStroke,
            lineWidth: isOn ? 1.25 : 1
          )
      )
    }
    .buttonStyle(.plain)
    .sensoryFeedback(.selection, trigger: isOn)
  }
}

// MARK: - SwiftUI Canvas Holistic Landmark Renderer

private struct HolisticLandmarkCanvas: View {
  let output: HolisticLandmarkerOutput
  let maskImage: CGImage?
  let showFace: Bool
  let showPose: Bool
  let showHands: Bool
  let showMask: Bool
  let contentMode: ContentMode

  var body: some View {
    Canvas { context, size in
      let contentRect: CGRect =
        contentMode == .fill
        ? HolisticGeometry.aspectFillRect(for: output.imageSize, in: size)
        : HolisticGeometry.aspectFitRect(for: output.imageSize, in: size)

      guard contentRect.width > 0, contentRect.height > 0 else { return }

      context.clip(to: Path(contentRect))

      // 1. Optional Pose Segmentation Mask
      if showMask, let maskImage {
        context.draw(
          Image(decorative: maskImage, scale: 1.0),
          in: contentRect
        )
      }

      // 2. Pose Skeleton (33 landmarks)
      if showPose, !output.poseLandmarks.isEmpty {
        let points = output.poseLandmarks.map {
          HolisticGeometry.point(for: $0, in: contentRect)
        }
        let suppressPoseHeadPoints = showFace && output.hasFace
        var posePath = Path()
        for connection in HolisticLandmarkTopology.poseConnections {
          guard connection.start < points.count, connection.end < points.count else { continue }
          if suppressPoseHeadPoints && connection.start <= 10 && connection.end <= 10 {
            continue
          }
          posePath.move(to: points[connection.start])
          posePath.addLine(to: points[connection.end])
        }
        context.stroke(
          posePath,
          with: .color(.black.opacity(0.32)),
          style: StrokeStyle(lineWidth: 3.8, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
          posePath,
          with: .color(HolisticOverlayPalette.poseLine),
          style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )

        for (index, point) in points.enumerated() {
          if suppressPoseHeadPoints && index <= 10 { continue }
          drawJointDot(
            in: &context,
            at: point,
            radius: index <= 10 ? 2.2 : 3.4,
            strokeColor: HolisticOverlayPalette.poseLine
          )
        }
      }

      // 3. Face Mesh (478 landmarks)
      if showFace, !output.faceLandmarks.isEmpty {
        let points = output.faceLandmarks.map {
          HolisticGeometry.point(for: $0, in: contentRect)
        }
        var tesselationPath = Path()
        for connection in HolisticLandmarkTopology.faceTesselationConnections {
          guard connection.start < points.count, connection.end < points.count else { continue }
          tesselationPath.move(to: points[connection.start])
          tesselationPath.addLine(to: points[connection.end])
        }
        context.stroke(
          tesselationPath,
          with: .color(HolisticOverlayPalette.faceTesselation),
          style: StrokeStyle(lineWidth: 0.55)
        )

        var contourPath = Path()
        for connection in HolisticLandmarkTopology.faceContourConnections {
          guard connection.start < points.count, connection.end < points.count else { continue }
          contourPath.move(to: points[connection.start])
          contourPath.addLine(to: points[connection.end])
        }
        context.stroke(
          contourPath,
          with: .color(HolisticOverlayPalette.faceContour.opacity(0.92)),
          style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
        )

        var irisPath = Path()
        for connection in HolisticLandmarkTopology.faceIrisConnections {
          guard connection.start < points.count, connection.end < points.count else { continue }
          irisPath.move(to: points[connection.start])
          irisPath.addLine(to: points[connection.end])
        }
        context.stroke(
          irisPath,
          with: .color(HolisticOverlayPalette.faceIris),
          style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
        )
      }

      // 4. Left & Right Hand Skeletons (21 landmarks each)
      if showHands {
        if !output.leftHandLandmarks.isEmpty {
          drawHand(
            landmarks: output.leftHandLandmarks,
            color: HolisticOverlayPalette.leftHand,
            in: &context,
            contentRect: contentRect
          )
        }
        if !output.rightHandLandmarks.isEmpty {
          drawHand(
            landmarks: output.rightHandLandmarks,
            color: HolisticOverlayPalette.rightHand,
            in: &context,
            contentRect: contentRect
          )
        }
      }
    }
  }

  private func drawHand(
    landmarks: [HolisticNormalizedLandmark],
    color: Color,
    in context: inout GraphicsContext,
    contentRect: CGRect
  ) {
    let points = landmarks.map { HolisticGeometry.point(for: $0, in: contentRect) }
    var path = Path()
    for connection in HolisticLandmarkTopology.handConnections {
      guard connection.start < points.count, connection.end < points.count else { continue }
      path.move(to: points[connection.start])
      path.addLine(to: points[connection.end])
    }
    context.stroke(
      path,
      with: .color(.black.opacity(0.30)),
      style: StrokeStyle(lineWidth: 2.9, lineCap: .round, lineJoin: .round)
    )
    context.stroke(
      path,
      with: .color(color),
      style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
    )
    for point in points {
      drawJointDot(in: &context, at: point, radius: 1.9, strokeColor: color)
    }
  }

  private func drawJointDot(
    in context: inout GraphicsContext,
    at point: CGPoint,
    radius: CGFloat,
    strokeColor: Color
  ) {
    let rect = CGRect(
      x: point.x - radius,
      y: point.y - radius,
      width: radius * 2,
      height: radius * 2
    )
    let circle = Path(ellipseIn: rect)
    context.fill(circle, with: .color(.white))
    context.stroke(circle, with: .color(strokeColor), lineWidth: 1.5)
  }
}

// MARK: - Holistic Summary & Blendshapes Card

private struct HolisticSummaryCard: View {
  let output: HolisticLandmarkerOutput
  let showBlendshapes: Bool
  @Binding var showAllBlendshapes: Bool

  private var visibleBlendshapes: [HolisticBlendshapeCategory] {
    output.topBlendshapes(
      limit: showAllBlendshapes ? output.faceBlendshapes.count : 4,
      excludeNeutral: !showAllBlendshapes
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Detected Landmarks")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)

        Spacer()

        if output.hasLeftHand || output.hasRightHand {
          HStack(spacing: 8) {
            if output.hasLeftHand {
              legendChip(label: "Left", color: HolisticOverlayPalette.leftHand)
            }
            if output.hasRightHand {
              legendChip(label: "Right", color: HolisticOverlayPalette.rightHand)
            }
          }
        }
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Face Mesh",
          value: output.hasFace ? "\(output.faceLandmarks.count) pts" : "None",
          systemImage: "face.smiling"
        )
        .accessibilityIdentifier("metric_face_landmarks")

        MediaPipeMetricTile(
          label: "Pose",
          value: output.hasPose ? "\(output.poseLandmarks.count) pts" : "None",
          systemImage: "figure.stand"
        )
        .accessibilityIdentifier("metric_pose_landmarks")

        MediaPipeMetricTile(
          label: "Hands",
          value: output.handsSummaryLabel,
          systemImage: "hand.raised"
        )
        .accessibilityIdentifier("metric_hand_landmarks")
      }

      if let mask = output.segmentationMask {
        HStack(spacing: 8) {
          Image(systemName: "person.fill.viewfinder")
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
          Text("Pose Segmentation Mask")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
          Spacer()
          Text("\(Int((mask.foregroundFraction * 100).rounded()))% foreground")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .accessibilityIdentifier("metric_segmentation_mask")
      }

      if showBlendshapes, !output.faceBlendshapes.isEmpty {
        Divider()
          .overlay(MediaPipePalette.cardStroke)

        HStack {
          Text("Face Blendshapes")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

          Text("\(output.faceBlendshapes.count)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(MediaPipePalette.tealContainer, in: Capsule())

          Spacer()

          if output.faceBlendshapes.count > 4 {
            Button {
              withAnimation(.snappy(duration: 0.24)) {
                showAllBlendshapes.toggle()
              }
            } label: {
              Text(showAllBlendshapes ? "Top 4" : "Show all")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MediaPipePalette.tealPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("toggle_all_blendshapes")
          }
        }

        VStack(spacing: 7) {
          ForEach(visibleBlendshapes) { blendshape in
            BlendshapeScoreRow(blendshape: blendshape)
          }
        }
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("holistic_summary_card")
  }

  private func legendChip(label: String, color: Color) -> some View {
    HStack(spacing: 4) {
      Circle()
        .fill(color)
        .frame(width: 6, height: 6)
      Text(label)
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }
  }
}

private struct BlendshapeScoreRow: View {
  let blendshape: HolisticBlendshapeCategory

  private var clampedScore: Double {
    min(max(Double(blendshape.score), 0.0), 1.0)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text(blendshape.displayName)
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary)
          .lineLimit(1)

        Spacer(minLength: 8)

        Text(String(format: "%.0f%%", clampedScore * 100.0))
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(.secondary)
      }

      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(MediaPipePalette.recessedSurface)
          Capsule()
            .fill(MediaPipePalette.brandGradient)
            .frame(width: max(4, proxy.size.width * clampedScore))
        }
      }
      .frame(height: 5)
    }
  }
}

// MARK: - Settings Sheet

private struct HolisticLandmarkerSettingsSheet: View {
  @Bindable var viewModel: HolisticLandmarkerViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Settings") {
      if HolisticLandmarkerViewModel.isGpuDelegateSupportedInUI {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(HolisticLandmarkerDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        }
      }

      Section("Outputs") {
        Toggle(
          isOn: Binding(
            get: { viewModel.outputFaceBlendshapes },
            set: { viewModel.setOutputFaceBlendshapes($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Face Blendshapes")
            Text("Predict 52 facial expression scores.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityIdentifier("switch_face_blendshapes")

        Toggle(
          isOn: Binding(
            get: { viewModel.outputPoseSegmentationMask },
            set: { viewModel.setOutputPoseSegmentationMask($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Pose Segmentation Mask")
            Text("Overlay person foreground silhouette.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityIdentifier("switch_pose_segmentation_mask")
      }

      Section("Face Thresholds") {
        ThresholdSliderRow(
          title: "Detection Confidence",
          value: Binding(
            get: { viewModel.minFaceDetectionConfidence },
            set: { viewModel.setMinFaceDetectionConfidence($0) }
          )
        )
        ThresholdSliderRow(
          title: "Presence Confidence",
          value: Binding(
            get: { viewModel.minFacePresenceConfidence },
            set: { viewModel.setMinFacePresenceConfidence($0) }
          )
        )
        ThresholdSliderRow(
          title: "Suppression Threshold",
          value: Binding(
            get: { viewModel.minFaceSuppressionThreshold },
            set: { viewModel.setMinFaceSuppressionThreshold($0) }
          )
        )
      }

      Section("Pose Thresholds") {
        ThresholdSliderRow(
          title: "Detection Confidence",
          value: Binding(
            get: { viewModel.minPoseDetectionConfidence },
            set: { viewModel.setMinPoseDetectionConfidence($0) }
          )
        )
        ThresholdSliderRow(
          title: "Presence Confidence",
          value: Binding(
            get: { viewModel.minPosePresenceConfidence },
            set: { viewModel.setMinPosePresenceConfidence($0) }
          )
        )
        ThresholdSliderRow(
          title: "Suppression Threshold",
          value: Binding(
            get: { viewModel.minPoseSuppressionThreshold },
            set: { viewModel.setMinPoseSuppressionThreshold($0) }
          )
        )
      }

      Section("Hand Thresholds") {
        ThresholdSliderRow(
          title: "Landmark Confidence",
          value: Binding(
            get: { viewModel.minHandLandmarksConfidence },
            set: { viewModel.setMinHandLandmarksConfidence($0) }
          )
        )
      }

      if !viewModel.isUsingDefaultSettings {
        Section {
          Button("Reset to Defaults", role: .destructive) {
            viewModel.resetDefaults()
          }
          .accessibilityIdentifier("reset_defaults_button")
        }
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Running Mode", value: viewModel.runningMode.displayName)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent(
            "Model Load",
            value: String(format: "%.0f ms", loadMs)
          )
        }
      }
    }
  }
}

private struct ThresholdSliderRow: View {
  let title: String
  @Binding var value: Float

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
          .font(.subheadline)
        Spacer()
        Text(String(format: "%.2f", value))
          .font(.subheadline.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.tealPrimary)
      }
      Slider(value: $value, in: 0.10...0.90, step: 0.05)
    }
  }
}

// MARK: - UIKit Video & Camera Preview Bridges

private struct HolisticCameraPreviewView: UIViewRepresentable {
  let session: AVCaptureSession

  final class PreviewContainerView: UIView {
    override class var layerClass: AnyClass {
      AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
      // swiftlint:disable:next force_cast
      layer as! AVCaptureVideoPreviewLayer
    }
  }

  func makeUIView(context: Context) -> PreviewContainerView {
    let view = PreviewContainerView()
    view.backgroundColor = .black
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

private struct HolisticVideoPlayerView: UIViewRepresentable {
  let player: AVPlayer

  final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass {
      AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
      // swiftlint:disable:next force_cast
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

#Preview {
  HolisticLandmarkerView()
}
