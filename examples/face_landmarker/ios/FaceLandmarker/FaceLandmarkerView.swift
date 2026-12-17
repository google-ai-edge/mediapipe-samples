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
import CoreGraphics
import MediaPipeSampleUI
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Sleek SwiftUI interface for the MediaPipe Face Landmarker Apple sample app.
public struct FaceLandmarkerView: View {
  @Environment(\.scenePhase) private var scenePhase
  @Bindable private var viewModel: FaceLandmarkerViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?
  @State private var showAllBlendshapes = false
  @State private var showMatrixDetails = false

  public init(viewModel: FaceLandmarkerViewModel) {
    self.viewModel = viewModel
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.result?.inferenceTimeMs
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

          sourceModeSelector

          switch viewModel.selectedSource {
          case .gallery:
            galleryWorkspace
          case .camera:
            cameraWorkspace
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 24)
        .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.24), value: viewModel.selectedSource)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .mediaPipeNavigationBar(
        title: "Face Landmarker",
        subtitle: viewModel.headerSubtitle
      ) {
        showSettings = true
      }
      .sheet(isPresented: $showSettings) {
        FaceLandmarkerSettingsSheet(viewModel: viewModel)
      }
      .task {
        await viewModel.startInitialLoadIfNeeded()
      }
      .onDisappear {
        viewModel.stopLiveCamera()
      }
      .onChange(of: scenePhase) { _, newPhase in
        switch newPhase {
        case .active:
          Task { await viewModel.handleSceneActive() }
        #if os(iOS)
        case .inactive, .background:
          viewModel.stopLiveCamera()
        #else
        case .background:
          viewModel.stopLiveCamera()
        #endif
        @unknown default:
          break
        }
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        Task {
          await loadPickedMedia(newItem)
          pickedMediaItem = nil
        }
      }
    }
  }

  // MARK: - Source Mode Segmented Control

  private var sourceModeSelector: some View {
    HStack(spacing: 4) {
      ForEach(FaceLandmarkerSourceMode.allCases) { mode in
        let isSelected = viewModel.selectedSource == mode
        Button {
          viewModel.selectSource(mode)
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
        .accessibilityIdentifier("source_mode_\(mode.rawValue)")
      }
    }
    .padding(3)
    .background(MediaPipePalette.cardBackground, in: Capsule())
    .overlay(Capsule().strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1))
    .sensoryFeedback(.selection, trigger: viewModel.selectedSource)
  }

  // MARK: - Gallery Workspace

  private var galleryWorkspace: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(spacing: 10) {
        mediaStageView
        sampleAndPickerBar
      }
      .padding(12)
      .mediaPipeCard(cornerRadius: 22)

      telemetryRow

      blendshapesSection

      if viewModel.outputFacialTransformationMatrixes,
        let matrix = viewModel.activeFace?.transformationMatrix
      {
        HeadPoseMatrixCard(
          matrix: matrix,
          isExpanded: $showMatrixDetails
        )
      }
    }
  }

  @ViewBuilder
  private var mediaStageView: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(MediaPipePalette.recessedSurface)

      if let videoURL = viewModel.currentVideoURL {
        VideoMeshStage(
          videoURL: videoURL,
          result: viewModel.result,
          showTesselation: viewModel.showTesselation,
          showContours: viewModel.showContours,
          showIrises: viewModel.showIrises,
          onTimeUpdate: { viewModel.updateVideoPlaybackTime($0) }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      } else if let image = viewModel.currentImage {
        Image(sampleCGImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .overlay {
            if let result = viewModel.result, !result.faces.isEmpty {
              FaceMeshCanvasOverlay(
                faces: result.faces,
                imageSize: result.imageSize,
                contentMode: .fit,
                showTesselation: viewModel.showTesselation,
                showContours: viewModel.showContours,
                showIrises: viewModel.showIrises
              )
            }
          }
          .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      } else {
        ContentUnavailableView(
          "Select a Photo",
          systemImage: "face.smiling",
          description: Text("Choose a sample portrait or pick a photo or video from your library.")
        )
      }

      if viewModel.isRunningInference || viewModel.videoProcessingProgress != nil {
        ProgressView()
          .controlSize(.regular)
          .tint(.white)
          .padding(12)
          .background(.black.opacity(0.45), in: Circle())
      }
    }
    .frame(height: 292)
    .overlay(alignment: .topLeading) {
      if let result = viewModel.result, !result.faces.isEmpty {
        let countText = result.faces.count == 1 ? "1 face" : "\(result.faces.count) faces"
        let landmarkCount = result.faces.first?.landmarks.count ?? 0
        HStack(spacing: 5) {
          Image(systemName: "faceid")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealBright)
          Text("\(countText) · \(landmarkCount) pts")
            .font(.caption2.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .padding(10)
        .accessibilityIdentifier("canvas_face_badge")
      }
    }
    .overlay(alignment: .topTrailing) {
      Button {
        viewModel.showTesselation.toggle()
      } label: {
        HStack(spacing: 4) {
          Image(systemName: viewModel.showTesselation ? "circle.hexagongrid.fill" : "circle.hexagongrid")
            .font(.caption2.weight(.semibold))
          Text(viewModel.showTesselation ? "Mesh" : "Contours")
            .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .mediaPipeGlassPill(tint: viewModel.showTesselation ? MediaPipePalette.tealPrimary : nil)
      }
      .buttonStyle(.plain)
      .padding(10)
      .accessibilityLabel("Toggle face mesh tesselation")
      .accessibilityIdentifier("toggle_mesh_overlay")
    }
    .accessibilityIdentifier("media_stage")
  }

  private var sampleAndPickerBar: some View {
    HStack(spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(BundledFaceSample.allCases) { sample in
            let isSelected = !viewModel.isUsingCustomMedia && viewModel.selectedSample == sample
            Button {
              viewModel.selectSample(sample)
            } label: {
              HStack(spacing: 6) {
                Group {
                  if let thumb = viewModel.thumbnail(for: sample) {
                    Image(sampleCGImage: thumb)
                      .resizable()
                      .scaledToFill()
                  } else {
                    MediaPipePalette.recessedSurface
                  }
                }
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                Text(sample.label)
                  .font(.caption.weight(isSelected ? .semibold : .medium))
                  .foregroundStyle(isSelected ? MediaPipePalette.onTealContainer : .primary)
                  .lineLimit(1)
              }
              .padding(.leading, 4)
              .padding(.trailing, 9)
              .padding(.vertical, 4)
              .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                  .fill(
                    isSelected
                      ? MediaPipePalette.tealContainer
                      : MediaPipePalette.recessedSurface
                  )
              )
              .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                  .strokeBorder(
                    isSelected ? MediaPipePalette.tealPrimary : MediaPipePalette.cardStroke,
                    lineWidth: isSelected ? 1.5 : 0.75
                  )
              )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sample portrait: \(sample.label)")
            .accessibilityIdentifier("sample_\(sample.rawValue)")
          }
        }
        .padding(.vertical, 1)
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSample)

      PhotosPicker(
        selection: $pickedMediaItem,
        matching: .any(of: [.images, .videos]),
        photoLibrary: .shared()
      ) {
        HStack(spacing: 5) {
          Image(systemName: "photo.badge.plus")
            .font(.caption.weight(.semibold))
          Text("Library")
            .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(MediaPipePalette.brandGradient, in: Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Pick photo or video from library")
      .accessibilityIdentifier("pick_media_button")
    }
  }

  // MARK: - Telemetry Row

  private var telemetryRow: some View {
    let faceCount = viewModel.result?.faces.count ?? 0
    let landmarkCount = viewModel.activeFace?.landmarks.count ?? 0
    let blendshapeCount = viewModel.activeFace?.blendshapes.count ?? 0

    return HStack(spacing: 8) {
      MediaPipeMetricTile(
        label: "Faces",
        value: "\(faceCount) / \(viewModel.numFaces)",
        systemImage: "person.crop.square"
      )
      .accessibilityIdentifier("metric_faces")

      MediaPipeMetricTile(
        label: "Landmarks",
        value: landmarkCount > 0 ? "\(landmarkCount)" : "—",
        systemImage: "point.3.connected.trianglepath.dotted"
      )
      .accessibilityIdentifier("metric_landmarks")

      MediaPipeMetricTile(
        label: "Blendshapes",
        value: viewModel.outputFaceBlendshapes
          ? (blendshapeCount > 0 ? "\(blendshapeCount)" : "—")
          : "Off",
        systemImage: "face.smiling"
      )
      .accessibilityIdentifier("metric_blendshapes")
    }
    .padding(8)
    .mediaPipeCard(cornerRadius: 18)
  }

  // MARK: - Blendshapes Section

  @ViewBuilder
  private var blendshapesSection: some View {
    if let faces = viewModel.result?.faces, !faces.isEmpty {
      if viewModel.outputFaceBlendshapes, let activeFace = viewModel.activeFace,
        !activeFace.blendshapes.isEmpty
      {
        BlendshapesBreakdownCard(
          faceCount: faces.count,
          selectedFaceIndex: $viewModel.selectedFaceIndex,
          blendshapes: activeFace.sortedBlendshapes(
            limit: showAllBlendshapes ? nil : 6,
            excludingNeutral: true
          ),
          totalCount: max(0, activeFace.blendshapes.count - 1),
          isExpanded: $showAllBlendshapes
        )
      } else if !viewModel.outputFaceBlendshapes {
        HStack(spacing: 12) {
          Image(systemName: "face.smiling")
            .font(.title3)
            .foregroundStyle(MediaPipePalette.tealPrimary)

          VStack(alignment: .leading, spacing: 2) {
            Text("Face Blendshapes Disabled")
              .font(.subheadline.weight(.semibold))
            Text("Enable blendshapes to score 52 live facial expressions.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }

          Spacer(minLength: 4)

          Button("Enable") {
            viewModel.setOutputFaceBlendshapes(true)
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(.white)
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .background(MediaPipePalette.brandGradient, in: Capsule())
          .buttonStyle(.plain)
          .accessibilityIdentifier("enable_blendshapes_button")
        }
        .padding(14)
        .mediaPipeCard(cornerRadius: 20)
      }
    } else if viewModel.isReady && !viewModel.isRunningInference && viewModel.result != nil {
      VStack(spacing: 8) {
        Image(systemName: "person.crop.circle.badge.questionmark")
          .font(.title2)
          .foregroundStyle(MediaPipePalette.tealPrimary)
        Text("No Face Detected")
          .font(.subheadline.weight(.semibold))
        Text("Try another portrait or lower the detection confidence threshold in Settings.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity)
      .padding(18)
      .mediaPipeCard(cornerRadius: 20)
      .accessibilityIdentifier("no_face_card")
    }
  }

  // MARK: - Camera Workspace

  private var cameraWorkspace: some View {
    VStack(alignment: .leading, spacing: 12) {
      Group {
        switch viewModel.cameraStatus {
        case .running:
          if let session = viewModel.cameraSession {
            ZStack {
              MediaPipeCameraPreviewView(
                session: session,
                videoGravity: .resizeAspectFill,
                isMirrored: viewModel.isVideoMirrored
              )
              .overlay {
                if let result = viewModel.result, !result.faces.isEmpty {
                  FaceMeshCanvasOverlay(
                    faces: result.faces,
                    imageSize: result.imageSize,
                    contentMode: .fill,
                    showTesselation: viewModel.showTesselation,
                    showContours: viewModel.showContours,
                    showIrises: viewModel.showIrises
                  )
                }
              }
            }
            .frame(height: 430)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .topLeading) {
              if let result = viewModel.result {
                HStack(spacing: 5) {
                  Image(systemName: "faceid")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MediaPipePalette.tealBright)
                  Text(
                    result.faces.count == 1
                      ? "1 face · 478 pts"
                      : "\(result.faces.count) faces"
                  )
                  .font(.caption2.weight(.semibold).monospacedDigit())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
                .padding(12)
              }
            }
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
                .accessibilityLabel("Switch front and back camera")
                .accessibilityIdentifier("flip_camera_button")
              }
            }
          }

        case .unavailableOnSimulator:
          cameraFallbackCard(
            title: "Camera Unavailable",
            systemImage: "camera.metering.unknown",
            description:
              "No live camera feed is available on this device. Use the Gallery tab to test bundled portraits or pick photos and videos from your library."
          )

        case .permissionDenied:
          cameraFallbackCard(
            title: "Camera Access Required",
            systemImage: "camera.fill",
            description:
              "Allow Camera permission in Settings to run real-time face landmarking on the live camera feed.",
            showOpenSettings: true
          )

        case .failed(let message):
          cameraFallbackCard(
            title: "Camera Unavailable",
            systemImage: "exclamationmark.triangle",
            description: message
          )

        case .idle, .requestingPermission:
          VStack(spacing: 12) {
            ProgressView()
              .tint(MediaPipePalette.tealPrimary)
            Text("Starting live camera…")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity)
          .frame(height: 300)
          .mediaPipeCard(cornerRadius: 22)
        }
      }

      if viewModel.cameraStatus == .running,
        viewModel.outputFaceBlendshapes,
        let activeFace = viewModel.activeFace,
        !activeFace.blendshapes.isEmpty
      {
        BlendshapesBreakdownCard(
          faceCount: viewModel.result?.faces.count ?? 1,
          selectedFaceIndex: $viewModel.selectedFaceIndex,
          blendshapes: activeFace.sortedBlendshapes(limit: 4, excludingNeutral: true),
          totalCount: max(0, activeFace.blendshapes.count - 1),
          isExpanded: .constant(false),
          allowExpand: false
        )
      }
    }
  }

  private func cameraFallbackCard(
    title: String,
    systemImage: String,
    description: String,
    showOpenSettings: Bool = false
  ) -> some View {
    VStack(spacing: 14) {
      ContentUnavailableView {
        Label(title, systemImage: systemImage)
      } description: {
        Text(description)
      } actions: {
        HStack(spacing: 10) {
          if showOpenSettings {
            Button {
              MediaPipePlatform.openPrivacySettings(pane: .camera)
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

          Button {
            viewModel.selectSource(.gallery)
          } label: {
            Text("Back to Gallery")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(showOpenSettings ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
              .padding(.horizontal, 18)
              .padding(.vertical, 10)
              .background {
                if showOpenSettings {
                  Capsule().fill(MediaPipePalette.recessedSurface)
                } else {
                  Capsule().fill(MediaPipePalette.brandGradient)
                }
              }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("camera_fallback_gallery_button")
        }
      }
    }
    .frame(maxWidth: .infinity)
    .frame(minHeight: 320)
    .padding(16)
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityIdentifier("camera_unavailable_card")
  }

  // MARK: - Media Import

  private func loadPickedMedia(_ item: PhotosPickerItem) async {
    if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
      if let movie = try? await item.loadTransferable(type: PickedMovieTransferable.self) {
        viewModel.setCustomVideoURL(movie.url)
        return
      }
    }
    if let data = try? await item.loadTransferable(type: Data.self) {
      _ = viewModel.setCustomImageData(data)
    }
  }
}

// MARK: - Video Transferable

private struct PickedMovieTransferable: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("facelandmarker_\(UUID().uuidString).\(ext)")
      try? FileManager.default.removeItem(at: destination)
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

// MARK: - SwiftUI Canvas 478-Point Face Mesh Overlay

private struct FaceMeshCanvasOverlay: View {
  enum ScalingMode {
    case fit
    case fill
  }

  let faces: [DetectedFace]
  let imageSize: CGSize
  let contentMode: ScalingMode
  let showTesselation: Bool
  let showContours: Bool
  let showIrises: Bool

  var body: some View {
    Canvas { context, canvasSize in
      guard imageSize.width > 0, imageSize.height > 0,
        canvasSize.width > 0, canvasSize.height > 0
      else { return }

      let widthScale = canvasSize.width / imageSize.width
      let heightScale = canvasSize.height / imageSize.height
      let scale = contentMode == .fill ? max(widthScale, heightScale) : min(widthScale, heightScale)

      let renderedWidth = imageSize.width * scale
      let renderedHeight = imageSize.height * scale
      let xOffset = (canvasSize.width - renderedWidth) / 2.0
      let yOffset = (canvasSize.height - renderedHeight) / 2.0

      let topology = FaceMeshTopology.shared

      for face in faces {
        let points = face.landmarks.map { landmark in
          CGPoint(
            x: xOffset + CGFloat(landmark.x) * renderedWidth,
            y: yOffset + CGFloat(landmark.y) * renderedHeight
          )
        }
        guard !points.isEmpty else { continue }

        if showTesselation {
          strokeConnections(
            topology.tesselation,
            points: points,
            in: &context,
            color: Color.white.opacity(0.45),
            lineWidth: 0.65
          )
        }

        if showContours {
          strokeConnections(
            topology.faceOval,
            points: points,
            in: &context,
            color: MediaPipePalette.tealBright.opacity(0.95),
            lineWidth: 1.7
          )
          strokeConnections(
            topology.leftEyebrow,
            points: points,
            in: &context,
            color: Color(red: 0.35, green: 0.88, blue: 0.96),
            lineWidth: 1.6
          )
          strokeConnections(
            topology.rightEyebrow,
            points: points,
            in: &context,
            color: Color(red: 0.35, green: 0.88, blue: 0.96),
            lineWidth: 1.6
          )
          strokeConnections(
            topology.leftEye,
            points: points,
            in: &context,
            color: Color(red: 1.0, green: 0.78, blue: 0.24),
            lineWidth: 1.6
          )
          strokeConnections(
            topology.rightEye,
            points: points,
            in: &context,
            color: Color(red: 1.0, green: 0.78, blue: 0.24),
            lineWidth: 1.6
          )
          strokeConnections(
            topology.lips,
            points: points,
            in: &context,
            color: Color(red: 0.98, green: 0.36, blue: 0.48),
            lineWidth: 1.75
          )
        }

        if showIrises {
          strokeConnections(
            topology.leftIris,
            points: points,
            in: &context,
            color: Color(red: 0.28, green: 0.96, blue: 0.78),
            lineWidth: 1.7
          )
          strokeConnections(
            topology.rightIris,
            points: points,
            in: &context,
            color: Color(red: 0.28, green: 0.96, blue: 0.78),
            lineWidth: 1.7
          )
          // Draw crisp iris center dots (468 = left iris center, 473 = right iris center).
          for irisCenter in [468, 473] where irisCenter < points.count {
            let pt = points[irisCenter]
            let dotRect = CGRect(x: pt.x - 2.2, y: pt.y - 2.2, width: 4.4, height: 4.4)
            context.fill(Path(ellipseIn: dotRect), with: .color(.white))
          }
        }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func strokeConnections(
    _ connections: [FaceMeshConnection],
    points: [CGPoint],
    in context: inout GraphicsContext,
    color: Color,
    lineWidth: CGFloat
  ) {
    var path = Path()
    for edge in connections {
      guard edge.start < points.count, edge.end < points.count else { continue }
      path.move(to: points[edge.start])
      path.addLine(to: points[edge.end])
    }
    context.stroke(
      path,
      with: .color(color),
      style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
    )
  }
}

// MARK: - Video Playback Stage with Synced Mesh Overlay

private struct VideoMeshStage: View {
  let videoURL: URL
  let result: FaceLandmarkerOutput?
  let showTesselation: Bool
  let showContours: Bool
  let showIrises: Bool
  let onTimeUpdate: (Double) -> Void

  var body: some View {
    MediaPipeVideoPlayerView(
      url: videoURL,
      videoGravity: .resizeAspect
    ) { milliseconds in
      onTimeUpdate(Double(milliseconds) / 1_000.0)
    }
    .overlay {
      if let result, !result.faces.isEmpty {
        FaceMeshCanvasOverlay(
          faces: result.faces,
          imageSize: result.imageSize,
          contentMode: .fit,
          showTesselation: showTesselation,
          showContours: showContours,
          showIrises: showIrises
        )
        .allowsHitTesting(false)
      }
    }
  }
}

// MARK: - Blendshapes Breakdown Card

private struct BlendshapesBreakdownCard: View {
  let faceCount: Int
  @Binding var selectedFaceIndex: Int
  let blendshapes: [FaceBlendshapeCategory]
  let totalCount: Int
  @Binding var isExpanded: Bool
  var allowExpand: Bool = true

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Text("Top Blendshapes")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)

        if faceCount > 1 {
          HStack(spacing: 4) {
            ForEach(0..<faceCount, id: \.self) { index in
              let isSelected = selectedFaceIndex == index
              Button {
                selectedFaceIndex = index
              } label: {
                Text("Face \(index + 1)")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(isSelected ? .white : .secondary)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 3)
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
              .accessibilityIdentifier("select_face_\(index)")
            }
          }
        }

        Spacer(minLength: 4)

        if allowExpand && totalCount > 6 {
          Button {
            withAnimation(.snappy(duration: 0.24)) {
              isExpanded.toggle()
            }
          } label: {
            Text(isExpanded ? "Top 6" : "All (\(totalCount))")
              .font(.caption.weight(.semibold))
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("toggle_all_blendshapes")
        }
      }

      VStack(spacing: 8) {
        ForEach(blendshapes) { item in
          BlendshapeBarRow(item: item)
        }
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("blendshapes_card")
  }
}

private struct BlendshapeBarRow: View {
  let item: FaceBlendshapeCategory

  private var clampedScore: CGFloat {
    CGFloat(min(max(item.score, 0), 1))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Text(item.displayName)
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary)
          .lineLimit(1)

        Spacer(minLength: 4)

        Text(String(format: "%.0f%%", clampedScore * 100))
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(
            clampedScore >= 0.45 ? MediaPipePalette.tealPrimary : .secondary
          )
          .contentTransition(.numericText())
      }

      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(MediaPipePalette.recessedSurface)

          Capsule()
            .fill(MediaPipePalette.brandGradient)
            .frame(width: max(4, proxy.size.width * clampedScore))
            .animation(.spring(response: 0.36, dampingFraction: 0.82), value: clampedScore)
        }
      }
      .frame(height: 6)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(item.displayName), \(Int((clampedScore * 100).rounded())) percent")
  }
}

// MARK: - Head Pose & 4x4 Transformation Matrix Card

private struct HeadPoseMatrixCard: View {
  let matrix: FaceTransformMatrix
  @Binding var isExpanded: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button {
        withAnimation(.snappy(duration: 0.24)) {
          isExpanded.toggle()
        }
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "cube.transparent")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)

          Text("3D Facial Transform")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)

          Spacer()

          Text("\(matrix.rows)×\(matrix.columns)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(MediaPipePalette.tealContainer, in: Capsule())

          Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("toggle_matrix_details")

      if let pose = matrix.headPose {
        HStack(spacing: 8) {
          MediaPipeMetricTile(
            label: "Pitch",
            value: String(format: "%+.1f°", pose.pitchDegrees)
          )
          MediaPipeMetricTile(
            label: "Yaw",
            value: String(format: "%+.1f°", pose.yawDegrees)
          )
          MediaPipeMetricTile(
            label: "Roll",
            value: String(format: "%+.1f°", pose.rollDegrees)
          )
        }
      }

      if isExpanded {
        VStack(spacing: 4) {
          ForEach(0..<matrix.rows, id: \.self) { row in
            HStack(spacing: 6) {
              ForEach(0..<matrix.columns, id: \.self) { col in
                Text(String(format: "%+.2f", matrix.value(atRow: row, column: col)))
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 4)
                  .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                      .fill(MediaPipePalette.recessedSurface)
                  )
              }
            }
          }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityIdentifier("transform_matrix_card")
  }
}

// MARK: - Settings Sheet

private struct FaceLandmarkerSettingsSheet: View {
  @Bindable var viewModel: FaceLandmarkerViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Model & Settings") {
      Section("Detection") {
        Stepper(
          value: Binding(
            get: { viewModel.numFaces },
            set: { viewModel.setNumFaces($0) }
          ),
          in: 1...5
        ) {
          HStack {
            Text("Max Faces")
            Spacer()
            Text("\(viewModel.numFaces)")
              .foregroundStyle(.secondary)
              .monospacedDigit()
          }
        }
        .accessibilityIdentifier("stepper_num_faces")

        confidenceSliderRow(
          title: "Detection Confidence",
          value: Binding(
            get: { viewModel.minFaceDetectionConfidence },
            set: { viewModel.setMinFaceDetectionConfidence($0) }
          ),
          accessibilityID: "slider_detection_confidence"
        )

        confidenceSliderRow(
          title: "Presence Confidence",
          value: Binding(
            get: { viewModel.minFacePresenceConfidence },
            set: { viewModel.setMinFacePresenceConfidence($0) }
          ),
          accessibilityID: "slider_presence_confidence"
        )

        confidenceSliderRow(
          title: "Tracking Confidence",
          value: Binding(
            get: { viewModel.minTrackingConfidence },
            set: { viewModel.setMinTrackingConfidence($0) }
          ),
          accessibilityID: "slider_tracking_confidence"
        )
      }

      Section("Outputs & Overlay") {
        Toggle(
          "Face Blendshapes (52)",
          isOn: Binding(
            get: { viewModel.outputFaceBlendshapes },
            set: { viewModel.setOutputFaceBlendshapes($0) }
          )
        )
        .accessibilityIdentifier("toggle_blendshapes")

        Toggle(
          "Transformation Matrix (4×4)",
          isOn: Binding(
            get: { viewModel.outputFacialTransformationMatrixes },
            set: { viewModel.setOutputFacialTransformationMatrixes($0) }
          )
        )
        .accessibilityIdentifier("toggle_transform_matrix")

        Toggle("Mesh Tesselation", isOn: $viewModel.showTesselation)
          .accessibilityIdentifier("toggle_tesselation")

        Toggle("Face Contours", isOn: $viewModel.showContours)
          .accessibilityIdentifier("toggle_contours")

        Toggle("Iris Landmarks", isOn: $viewModel.showIrises)
          .accessibilityIdentifier("toggle_irises")
      }

      if FaceLandmarkerViewModel.supportsGpuDelegateInUI {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(FaceLandmarkerDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        } footer: {
          Text("CPU (XNNPACK) starts immediately; GPU (Metal) offloads inference to the Apple GPU.")
        }
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: "Face Landmarker")
        LabeledContent("Asset", value: FaceLandmarkerHelper.modelFilename)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Running Mode", value: viewModel.activeRunningMode.displayName)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.1f ms", loadMs))
        }
      }
    }
  }

  private func confidenceSliderRow(
    title: String,
    value: Binding<Float>,
    accessibilityID: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
        Spacer()
        Text(String(format: "%.2f", value.wrappedValue))
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      Slider(value: value, in: 0.1...0.9, step: 0.05)
        .accessibilityIdentifier(accessibilityID)
    }
  }
}

#Preview {
  FaceLandmarkerView(viewModel: FaceLandmarkerViewModel())
}
