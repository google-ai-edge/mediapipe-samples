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

/// Sleek SwiftUI screen for the MediaPipe Object Detector sample app.
public struct ObjectDetectorView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var viewModel: ObjectDetectorViewModel
  @State private var showSettings = false
  @State private var pickedMediaItem: PhotosPickerItem?

  public init(viewModel: ObjectDetectorViewModel = ObjectDetectorViewModel()) {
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

          workspaceSwitcher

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

          switch viewModel.selectedTab {
          case .gallery:
            galleryWorkspace
          case .camera:
            cameraWorkspace
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .animation(.snappy(duration: 0.26), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.26), value: viewModel.selectedTab)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: viewModel.galleryResult)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Object Detector",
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
        ObjectDetectorSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedMediaItem) { _, newItem in
        guard let newItem else { return }
        Task {
          await loadPickedMedia(newItem)
          pickedMediaItem = nil
        }
      }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .background, .inactive:
          viewModel.handleSceneBackgrounded()
        case .active:
          viewModel.handleSceneForegrounded()
        @unknown default:
          break
        }
      }
    }
  }

  // MARK: - Workspace Mode Switcher

  private var workspaceSwitcher: some View {
    HStack(spacing: 4) {
      ForEach(ObjectDetectorTab.allCases) { tab in
        let isSelected = viewModel.selectedTab == tab
        Button {
          viewModel.selectTab(tab)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: tab.systemImage)
              .font(.footnote.weight(.semibold))
            Text(tab.rawValue)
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
        .accessibilityIdentifier("tab_\(tab.rawValue.lowercased())")
      }
    }
    .padding(3)
    .background(MediaPipePalette.cardBackground, in: Capsule())
    .overlay(Capsule().strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1))
    .sensoryFeedback(.selection, trigger: viewModel.selectedTab)
  }

  // MARK: - Gallery Workspace

  private var galleryWorkspace: some View {
    VStack(alignment: .leading, spacing: 11) {
      galleryCanvasCard
      sampleAndLibraryStrip
      detectedObjectsCard(frame: viewModel.galleryResult)
    }
  }

  private var galleryCanvasCard: some View {
    ZStack {
      MediaPipePalette.recessedSurface

      if let videoURL = viewModel.galleryVideoURL {
        LoopingVideoPlayerView(
          url: videoURL,
          onPlaybackTimeMs: { ms in
            viewModel.updateVideoPlaybackTime(milliseconds: ms)
          }
        )
        if let frame = viewModel.galleryResult {
          ObjectDetectionOverlayCanvas(frame: frame, contentMode: .fit)
        }
      } else if let image = viewModel.galleryImage {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: .infinity)

        if let frame = viewModel.galleryResult {
          ObjectDetectionOverlayCanvas(frame: frame, contentMode: .fit)
        }
      } else {
        ContentUnavailableView(
          "Select a Photo or Video",
          systemImage: "photo.on.rectangle.angled",
          description: Text("Pick a sample below or choose media from Photos to detect objects.")
        )
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 304)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(alignment: .topLeading) {
      if viewModel.galleryImage != nil || viewModel.galleryVideoURL != nil {
        HStack(spacing: 5) {
          Image(systemName: viewModel.galleryVideoURL != nil ? "video.fill" : "photo.fill")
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
    }
    .overlay(alignment: .bottomTrailing) {
      if viewModel.isBusy {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.mini)
            .tint(MediaPipePalette.tealPrimary)
          Text(
            viewModel.isModelLoading
              ? "Loading…"
              : (viewModel.videoProgress != nil ? "Analyzing…" : "Detecting…")
          )
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
        .padding(10)
      }
    }
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityIdentifier("detection_canvas")
  }

  private var sampleAndLibraryStrip: some View {
    HStack(spacing: 10) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(BundledObjectSamplePhoto.all) { photo in
            let isSelected = !viewModel.isUsingCustomMedia && viewModel.selectedSamplePhoto == photo
            Button {
              viewModel.selectSamplePhoto(photo)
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
                .frame(width: 50, height: 50)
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
                      .offset(x: 3, y: -3)
                  }
                }

                Text(photo.shortLabel)
                  .font(.caption2.weight(isSelected ? .semibold : .medium))
                  .foregroundStyle(isSelected ? MediaPipePalette.tealPrimary : .secondary)
                  .lineLimit(1)
              }
              .frame(width: 56)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(photo.label)
            .accessibilityIdentifier("sample_\(photo.id)")
          }
        }
        .padding(.top, 3)
        .padding(.horizontal, 2)
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSamplePhoto)

      PhotosPicker(
        selection: $pickedMediaItem,
        matching: .any(of: [.images, .videos]),
        photoLibrary: .shared()
      ) {
        VStack(spacing: 4) {
          ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
              .fill(MediaPipePalette.tealContainer)
              .frame(width: 50, height: 50)
            Image(systemName: "photo.badge.plus")
              .font(.system(size: 19, weight: .semibold))
              .foregroundStyle(MediaPipePalette.onTealContainer)
          }
          Text("Photos")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
            .lineLimit(1)
        }
        .frame(width: 56)
      }
      .buttonStyle(.plain)
      .padding(.top, 3)
      .accessibilityLabel("Pick photo or video from library")
      .accessibilityIdentifier("pick_media_button")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .mediaPipeCard(cornerRadius: 18)
  }

  // MARK: - Camera Workspace

  private var cameraWorkspace: some View {
    VStack(alignment: .leading, spacing: 11) {
      switch viewModel.cameraStatus {
      case .unavailable:
        VStack(spacing: 16) {
          ContentUnavailableView(
            "Camera Unavailable",
            systemImage: "camera.fill",
            description: Text(
              "Live object detection requires an iPhone or iPad with a camera. Use Gallery to explore bundled sample photos or pick from your library."
            )
          )

          MediaPipePrimaryButton(
            title: "Switch to Gallery",
            systemImage: "photo.on.rectangle"
          ) {
            viewModel.selectTab(.gallery)
          }
          .accessibilityIdentifier("switch_to_gallery_button")
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .mediaPipeCard(cornerRadius: 22)
        .accessibilityIdentifier("camera_unavailable_card")

      case .needsPermission:
        VStack(spacing: 16) {
          ContentUnavailableView(
            "Camera Access Needed",
            systemImage: "camera.viewfinder",
            description: Text(
              "Allow camera access to detect objects live on-device with zero network usage."
            )
          )

          MediaPipePrimaryButton(
            title: "Enable Camera",
            systemImage: "camera.fill"
          ) {
            viewModel.requestCameraPermissionAndStart()
          }
          .accessibilityIdentifier("grant_camera_button")
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .mediaPipeCard(cornerRadius: 22)

      case .permissionDenied:
        VStack(spacing: 16) {
          ContentUnavailableView(
            "Camera Permission Denied",
            systemImage: "lock.shield",
            description: Text(
              "Camera access is turned off for Object Detector. Enable it in iOS Settings to use live detection."
            )
          )

          MediaPipePrimaryButton(
            title: "Open iOS Settings",
            systemImage: "gearshape.fill"
          ) {
            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
              UIApplication.shared.open(settingsURL)
            }
          }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .mediaPipeCard(cornerRadius: 22)

      case .error(let message):
        VStack(spacing: 16) {
          ContentUnavailableView(
            "Camera Error",
            systemImage: "exclamationmark.triangle",
            description: Text(message)
          )

          MediaPipePrimaryButton(
            title: "Retry Camera",
            systemImage: "arrow.clockwise"
          ) {
            viewModel.retryInitialization()
          }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .mediaPipeCard(cornerRadius: 22)

      case .starting, .running:
        ZStack {
          Color.black
          CameraPreviewLayerView(session: viewModel.captureSession)
          if let frame = viewModel.liveResult {
            ObjectDetectionOverlayCanvas(frame: frame, contentMode: .fill)
          }

          if viewModel.cameraStatus == .starting {
            VStack(spacing: 10) {
              ProgressView()
                .tint(.white)
              Text("Starting Camera…")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .mediaPipeGlassPill()
          }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 440)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .bottom) {
          HStack(spacing: 8) {
            HStack(spacing: 5) {
              Image(systemName: "viewfinder")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MediaPipePalette.tealBright)
              Text("\(viewModel.liveResult?.detections.count ?? 0) objects")
                .font(.caption.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .mediaPipeGlassPill()

            Spacer()

            if viewModel.canFlipCamera {
              Button {
                viewModel.toggleCameraLens()
              } label: {
                HStack(spacing: 5) {
                  Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                    .font(.caption.weight(.semibold))
                  Text(viewModel.isFrontCamera ? "Front" : "Back")
                    .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("flip_camera_button")
            }
          }
          .padding(12)
        }
        .mediaPipeCard(cornerRadius: 22)

        detectedObjectsCard(frame: viewModel.liveResult)
      }
    }
  }

  // MARK: - Telemetry & Detected Objects List

  private func telemetryRow(frame: ObjectDetectionFrame?) -> some View {
    HStack(spacing: 8) {
      MediaPipeMetricTile(
        label: "Latency",
        value: frame.map { String(format: "%.1f ms", $0.inferenceTimeMs) } ?? "—",
        systemImage: "bolt.fill"
      )
      .accessibilityIdentifier("metric_inference_time")

      MediaPipeMetricTile(
        label: "Objects",
        value: frame.map { "\($0.detections.count)" } ?? "—",
        systemImage: "viewfinder"
      )
      .accessibilityIdentifier("metric_object_count")

      MediaPipeMetricTile(
        label: "Model",
        value: viewModel.selectedModel.displayName,
        systemImage: "cube.fill"
      )
      .accessibilityIdentifier("metric_model_name")
    }
  }

  private func detectedObjectsCard(frame: ObjectDetectionFrame?) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("Detected Objects")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)

        Spacer()

        Text("≥ \(Int((viewModel.scoreThreshold * 100).rounded()))%")
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(MediaPipePalette.tealContainer, in: Capsule())
      }

      if let frame {
        if frame.detections.isEmpty {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
              .font(.footnote)
              .foregroundStyle(.secondary)
            Text(
              "No objects above \(Int((viewModel.scoreThreshold * 100).rounded()))% confidence. Try lowering the threshold in Settings."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
          }
          .padding(.vertical, 4)
        } else {
          VStack(spacing: 8) {
            ForEach(frame.detections) { item in
              let accent = DetectionBoxPalette.color(for: item)
              let fraction = Double(min(max(item.score, 0), 1))
              HStack(spacing: 10) {
                Circle()
                  .fill(accent)
                  .frame(width: 9, height: 9)

                Text(item.formattedLabel)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                  .frame(minWidth: 68, alignment: .leading)

                GeometryReader { proxy in
                  ZStack(alignment: .leading) {
                    Capsule()
                      .fill(MediaPipePalette.recessedSurface)
                    Capsule()
                      .fill(accent)
                      .frame(width: max(6, proxy.size.width * fraction))
                  }
                }
                .frame(height: 7)

                Text("\(Int((fraction * 100).rounded()))%")
                  .font(.footnote.weight(.semibold).monospacedDigit())
                  .foregroundStyle(.primary)
                  .frame(width: 38, alignment: .trailing)
              }
              .accessibilityIdentifier("detected_object_\(item.index)")
            }
          }
        }
      } else {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
            .tint(MediaPipePalette.tealPrimary)
          Text("Waiting for detection results…")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
      }

      telemetryRow(frame: frame)
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("detected_objects_card")
  }

  // MARK: - PhotosPicker Loader

  private func loadPickedMedia(_ item: PhotosPickerItem) async {
    let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    if isMovie, let movie = try? await item.loadTransferable(type: PickedMovieFile.self) {
      viewModel.handlePickedVideoURL(movie.url, label: "Library Video")
      return
    }
    if let data = try? await item.loadTransferable(type: Data.self) {
      _ = viewModel.handlePickedImageData(data, label: "Photo Library")
    }
  }
}

// MARK: - Picked Video Transferable

private struct PickedMovieFile: Transferable {
  let url: URL

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { movie in
      SentTransferredFile(movie.url)
    } importing: { received in
      let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("mediapipe_picked_\(UUID().uuidString).\(ext)")
      try FileManager.default.copyItem(at: received.file, to: destination)
      return PickedMovieFile(url: destination)
    }
  }
}

// MARK: - Bounding Box Palette & SwiftUI Canvas Overlay

private enum DetectionBoxPalette {
  static let colors: [Color] = [
    Color(red: 0.00, green: 0.65, blue: 0.72),  // MediaPipe Teal
    Color(red: 0.96, green: 0.36, blue: 0.36),  // Coral Red
    Color(red: 0.95, green: 0.60, blue: 0.07),  // Warm Amber
    Color(red: 0.39, green: 0.40, blue: 0.95),  // Electric Indigo
    Color(red: 0.06, green: 0.73, blue: 0.51),  // Emerald
    Color(red: 0.93, green: 0.28, blue: 0.60),  // Rose
  ]

  static func color(for item: DetectedObjectItem) -> Color {
    colors[item.index % colors.count]
  }
}

private struct ObjectDetectionOverlayCanvas: View {
  let frame: ObjectDetectionFrame
  let contentMode: ContentMode

  var body: some View {
    Canvas { context, canvasSize in
      let imgW = CGFloat(max(frame.imageWidth, 1))
      let imgH = CGFloat(max(frame.imageHeight, 1))
      let scale =
        contentMode == .fill
        ? max(canvasSize.width / imgW, canvasSize.height / imgH)
        : min(canvasSize.width / imgW, canvasSize.height / imgH)

      let scaledW = imgW * scale
      let scaledH = imgH * scale
      let offsetX = (canvasSize.width - scaledW) / 2.0
      let offsetY = (canvasSize.height - scaledH) / 2.0

      let visibleBounds =
        contentMode == .fill
        ? CGRect(origin: .zero, size: canvasSize)
        : CGRect(x: offsetX, y: offsetY, width: scaledW, height: scaledH)

      var resolvedBoxes: [(item: DetectedObjectItem, box: CGRect, color: Color)] = []
      resolvedBoxes.reserveCapacity(frame.detections.count)

      // Pass 1: Draw all bounding boxes first so strokes never overlap floating label pills.
      for item in frame.detections {
        let color = DetectionBoxPalette.color(for: item)
        let rawBox = CGRect(
          x: offsetX + item.normalizedRect.origin.x * scaledW,
          y: offsetY + item.normalizedRect.origin.y * scaledH,
          width: item.normalizedRect.width * scaledW,
          height: item.normalizedRect.height * scaledH
        )
        let box = rawBox.intersection(visibleBounds.insetBy(dx: 1.5, dy: 1.5))
        guard !box.isNull, box.width >= 4, box.height >= 4 else { continue }

        let cornerRadius: CGFloat = min(9, min(box.width, box.height) * 0.18)
        let boxPath = Path(roundedRect: box, cornerRadius: cornerRadius)

        context.fill(boxPath, with: .color(color.opacity(0.08)))
        context.stroke(
          boxPath,
          with: .color(Color.white.opacity(0.55)),
          style: StrokeStyle(lineWidth: 3.5, lineJoin: .round)
        )
        context.stroke(
          boxPath,
          with: .color(color),
          style: StrokeStyle(lineWidth: 2.3, lineJoin: .round)
        )

        resolvedBoxes.append((item: item, box: box, color: color))
      }

      // Pass 2: Draw all label pills cleanly on top of all bounding boxes.
      var placedPillRects: [CGRect] = []

      for entry in resolvedBoxes {
        let item = entry.item
        let box = entry.box
        let color = entry.color

        let caption = "\(item.formattedLabel) \(Int((item.score * 100).rounded()))%"
        let resolvedText = context.resolve(
          Text(caption)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(.white)
        )
        let textSize = resolvedText.measure(in: CGSize(width: 220, height: 28))
        let padH: CGFloat = 7
        let padV: CGFloat = 3
        let pillW = textSize.width + padH * 2
        let pillH = textSize.height + padV * 2

        let minX = visibleBounds.minX + 4
        let maxX = max(minX, visibleBounds.maxX - pillW - 4)

        // Prefer placing above the box; if near the top edge, place cleanly inside top-left.
        let fitsAbove = box.minY - pillH - 4 >= visibleBounds.minY + 4
        let preferredX = fitsAbove ? box.minX : box.minX + 6
        let pillX = min(max(preferredX, minX), maxX)
        let pillY: CGFloat =
          fitsAbove
          ? box.minY - pillH - 4
          : min(box.minY + 6, max(visibleBounds.minY + 4, visibleBounds.maxY - pillH - 4))

        // Prevent pill text overlaps when adjacent objects share a similar top edge.
        var candidateRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
        var attempts = 0
        while attempts < 4, placedPillRects.contains(where: { $0.intersects(candidateRect) }) {
          let shiftedDown = candidateRect.origin.y + pillH + 4
          if shiftedDown + pillH <= visibleBounds.maxY - 4 {
            candidateRect.origin.y = shiftedDown
          } else {
            break
          }
          attempts += 1
        }
        placedPillRects.append(candidateRect)

        let pillPath = Path(roundedRect: candidateRect, cornerRadius: 6)
        context.fill(pillPath, with: .color(color.opacity(0.94)))
        context.stroke(pillPath, with: .color(.white.opacity(0.5)), lineWidth: 0.8)

        let textPoint = CGPoint(
          x: candidateRect.minX + padH,
          y: candidateRect.minY + padV
        )
        context.draw(resolvedText, at: textPoint, anchor: .topLeading)
      }
    }
    .allowsHitTesting(false)
    .accessibilityIdentifier("object_overlay_canvas")
  }
}

// MARK: - Camera Preview Layer View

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
    view.backgroundColor = .black
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    if let connection = view.previewLayer.connection,
      connection.isVideoRotationAngleSupported(90)
    {
      connection.videoRotationAngle = 90
    }
    return view
  }

  func updateUIView(_ uiView: PreviewContainerView, context: Context) {
    if uiView.previewLayer.session !== session {
      uiView.previewLayer.session = session
    }
  }
}

// MARK: - Looping Muted Video Player View

private struct LoopingVideoPlayerView: UIViewRepresentable {
  let url: URL
  let onPlaybackTimeMs: @MainActor (Int) -> Void

  final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
      layer as! AVPlayerLayer
    }

    var currentURL: URL?
    var player: AVPlayer?
    var timeObserver: Any?
    nonisolated(unsafe) var endObserver: NSObjectProtocol?
    var playbackCallback: (@MainActor (Int) -> Void)?

    func configure(url: URL, onPlaybackTimeMs: @escaping @MainActor (Int) -> Void) {
      playbackCallback = onPlaybackTimeMs
      guard currentURL != url else { return }
      tearDown()
      currentURL = url

      let item = AVPlayerItem(url: url)
      let avPlayer = AVPlayer(playerItem: item)
      avPlayer.isMuted = true
      playerLayer.player = avPlayer
      playerLayer.videoGravity = .resizeAspect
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

    func tearDown() {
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
      playerLayer.player = nil
      currentURL = nil
    }

    deinit {
      if let endObserver {
        NotificationCenter.default.removeObserver(endObserver)
      }
    }
  }

  func makeUIView(context: Context) -> PlayerContainerView {
    let view = PlayerContainerView()
    view.backgroundColor = .clear
    view.configure(url: url, onPlaybackTimeMs: onPlaybackTimeMs)
    return view
  }

  func updateUIView(_ uiView: PlayerContainerView, context: Context) {
    uiView.configure(url: url, onPlaybackTimeMs: onPlaybackTimeMs)
  }

  static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
    uiView.tearDown()
  }
}

// MARK: - Settings Sheet

private struct ObjectDetectorSettingsSheet: View {
  @Bindable var viewModel: ObjectDetectorViewModel
  @State private var draftThreshold: Double = 0.5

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
          ForEach(ObjectDetectorModelOption.allCases) { model in
            Text(model.fullName).tag(model)
          }
        }
        .disabled(viewModel.isModelLoading)
        .accessibilityIdentifier("picker_model")
      } header: {
        Text("Model")
      } footer: {
        Text(viewModel.selectedModel.summary)
      }

      Section {
        if viewModel.selectedModel.supportsGpu {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(ObjectDetectorDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("picker_delegate")
        } else {
          LabeledContent("Accelerator", value: ObjectDetectorDelegateOption.cpu.displayName)
        }
      } header: {
        Text("Hardware")
      } footer: {
        if viewModel.selectedModel.supportsGpu {
          Text(
            "Floating-point models support both CPU and Apple Metal GPU execution on iOS."
          )
        } else {
          Text(
            "Quantized int8 models run on CPU only because Metal GPU does not support quantized tensors."
          )
        }
      }

      Section("Detection Thresholds") {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Confidence Threshold")
            Spacer()
            Text("\(Int((draftThreshold * 100).rounded()))%")
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
              .accessibilityIdentifier("threshold_value")
          }

          Slider(
            value: $draftThreshold,
            in: 0.10...0.90,
            step: 0.05,
            onEditingChanged: { isEditing in
              if !isEditing {
                viewModel.setScoreThreshold(Float(draftThreshold))
              }
            }
          )
          .tint(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("threshold_slider")
        }

        VStack(alignment: .leading, spacing: 8) {
          Text("Max Results")
          Picker(
            "Max Results",
            selection: Binding(
              get: { viewModel.maxResults },
              set: { viewModel.selectMaxResults($0) }
            )
          ) {
            ForEach(ObjectDetectorViewModel.maxResultOptions, id: \.self) { count in
              Text("\(count)").tag(count)
            }
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("picker_max_results")
        }
      }

      Section("Diagnostics") {
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Running Mode", value: viewModel.currentRunningMode.displayName)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.1f ms", loadMs))
        }
        if let frame = viewModel.activeFrame {
          LabeledContent("Input Size", value: "\(frame.imageWidth) × \(frame.imageHeight)")
        }
      }
    }
    .onAppear {
      draftThreshold = Double(viewModel.scoreThreshold)
    }
    .onChange(of: viewModel.scoreThreshold) { _, newValue in
      draftThreshold = Double(newValue)
    }
  }
}

#Preview {
  ObjectDetectorView()
}
