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

/// Sleek SwiftUI screen for the MediaPipe Image Embedder sample app.
public struct ImageEmbedderView: View {
  @State private var viewModel: ImageEmbedderViewModel
  @State private var showSettings = false
  @State private var swapCount = 0

  public init(viewModel: ImageEmbedderViewModel = ImageEmbedderViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.activeResult?.totalInferenceTimeMs
          )

          modeSwitcher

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
          case .compare:
            compareWorkspace
          case .camera:
            cameraWorkspace
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .animation(.snappy(duration: 0.24), value: viewModel.selectedTab)
        .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: viewModel.activeResult)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Image Embedder",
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
        ImageEmbedderSettingsSheet(viewModel: viewModel)
      }
      .onAppear {
        viewModel.onAppear()
      }
      .onDisappear {
        viewModel.onDisappear()
      }
    }
  }

  // MARK: - Mode Switcher

  private var modeSwitcher: some View {
    HStack(spacing: 4) {
      ForEach(ImageEmbedderTab.allCases) { tab in
        let isSelected = viewModel.selectedTab == tab
        Button {
          viewModel.selectTab(tab)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: tab.systemImage)
              .font(.caption.weight(.semibold))
            Text(tab.label)
              .font(.subheadline.weight(isSelected ? .semibold : .medium))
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
        .accessibilityIdentifier("tab_\(tab.rawValue)")
      }
    }
    .padding(3)
    .background(MediaPipePalette.cardBackground, in: Capsule())
    .overlay(Capsule().strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1))
    .sensoryFeedback(.selection, trigger: viewModel.selectedTab)
  }

  // MARK: - Compare Workspace

  @ViewBuilder
  private var compareWorkspace: some View {
    MediaPipeChipBar(
      title: "Examples",
      items: ImagePairPreset.defaults,
      selectedID: viewModel.activePresetID,
      label: \.label,
      accessibilityID: { "preset_\($0.id)" },
      onSelect: { preset in
        viewModel.applyPreset(preset)
      }
    )

    ComparisonStageCard(
      slotA: viewModel.slotA,
      slotB: viewModel.slotB,
      imageA: viewModel.displayImage(for: viewModel.slotA),
      imageB: viewModel.displayImage(for: viewModel.slotB),
      thumbnailProvider: { viewModel.thumbnail(for: $0) },
      swapCount: $swapCount,
      onSwap: {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.72)) {
          swapCount += 1
          viewModel.swapInputs()
        }
      },
      onSelectSampleA: { viewModel.selectSlotASamplePhoto($0) },
      onSelectSampleB: { viewModel.selectSlotBSamplePhoto($0) },
      onPickedImageDataA: { _ = viewModel.setSlotACustomImageData($0) },
      onPickedImageDataB: { _ = viewModel.setSlotBCustomImageData($0) },
      onPickedVideoA: { url in
        Task { _ = await viewModel.setSlotAVideo(url: url) }
      },
      onPickedVideoB: { url in
        Task { _ = await viewModel.setSlotBVideo(url: url) }
      }
    )

    if let result = viewModel.result {
      SimilarityResultCard(
        result: result,
        l2Normalized: viewModel.l2Normalize,
        isUpdating: viewModel.isComparing
      )
      .transition(.scale(scale: 0.96).combined(with: .opacity))
    } else if viewModel.isBusy {
      HStack(spacing: 10) {
        ProgressView()
          .tint(MediaPipePalette.tealPrimary)
        Text(viewModel.isModelLoading ? "Loading MobileNetV3…" : "Computing cosine similarity…")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 24)
      .mediaPipeCard(cornerRadius: 20)
    }
  }

  // MARK: - Live Camera Workspace

  @ViewBuilder
  private var cameraWorkspace: some View {
    switch viewModel.cameraAuthorization {
    case .unavailable:
      VStack(spacing: 14) {
        ContentUnavailableView(
          "Camera Unavailable",
          systemImage: "video.slash",
          description: Text(
            "Live stream visual matching requires an iPhone or iPad camera. Use Compare mode on Simulator to embed and compare photos or videos."
          )
        )
        MediaPipePrimaryButton(
          title: "Back to Compare",
          systemImage: "square.split.2x1"
        ) {
          viewModel.selectTab(.compare)
        }
      }
      .padding(16)
      .mediaPipeCard(cornerRadius: 22)
      .accessibilityIdentifier("camera_unavailable_view")

    case .notDetermined:
      VStack(spacing: 14) {
        ContentUnavailableView(
          "Camera Access Needed",
          systemImage: "camera.viewfinder",
          description: Text(
            "Allow camera access to match live frames against a reference photo in real time."
          )
        )
        MediaPipePrimaryButton(
          title: "Enable Camera",
          systemImage: "camera.fill"
        ) {
          viewModel.requestCameraAccess()
        }
      }
      .padding(16)
      .mediaPipeCard(cornerRadius: 22)

    case .denied:
      VStack(spacing: 14) {
        ContentUnavailableView(
          "Camera Permission Denied",
          systemImage: "hand.raised.slash",
          description: Text(
            "Enable Camera access for Image Embedder in Settings to use live stream matching."
          )
        )
        MediaPipePrimaryButton(
          title: "Open Settings",
          systemImage: "gear"
        ) {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
        }
      }
      .padding(16)
      .mediaPipeCard(cornerRadius: 22)

    case .authorized:
      VStack(spacing: 12) {
        ZStack(alignment: .topTrailing) {
          CameraPreviewLayerView(session: viewModel.captureSession)
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
            )

          if viewModel.canSwitchCamera {
            Button {
              viewModel.toggleCameraFacing()
            } label: {
              Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
            }
            .buttonStyle(.plain)
            .padding(12)
            .accessibilityLabel("Switch camera")
            .accessibilityIdentifier("camera_flip_button")
          }
        }

        LiveReferenceStripCard(
          slot: viewModel.liveReferenceSlot,
          displayImage: viewModel.displayImage(for: viewModel.liveReferenceSlot),
          thumbnailProvider: { viewModel.thumbnail(for: $0) },
          onSelectSample: { viewModel.selectLiveReferenceSamplePhoto($0) },
          onPickedImageData: { _ = viewModel.setLiveReferenceCustomImageData($0) }
        )

        if let liveResult = viewModel.liveResult {
          SimilarityResultCard(
            result: liveResult,
            l2Normalized: viewModel.l2Normalize,
            isUpdating: false
          )
        } else {
          HStack(spacing: 10) {
            ProgressView()
              .tint(MediaPipePalette.tealPrimary)
            Text("Waiting for live camera frames…")
              .font(.subheadline.weight(.medium))
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 20)
          .mediaPipeCard(cornerRadius: 20)
        }
      }
    }
  }
}

// MARK: - Side-by-Side Comparison Stage Card

private struct ComparisonStageCard: View {
  let slotA: ImageSlotState
  let slotB: ImageSlotState
  let imageA: UIImage?
  let imageB: UIImage?
  let thumbnailProvider: (BundledSamplePhoto) -> UIImage?
  @Binding var swapCount: Int
  let onSwap: () -> Void
  let onSelectSampleA: (BundledSamplePhoto) -> Void
  let onSelectSampleB: (BundledSamplePhoto) -> Void
  let onPickedImageDataA: (Data) -> Void
  let onPickedImageDataB: (Data) -> Void
  let onPickedVideoA: (URL) -> Void
  let onPickedVideoB: (URL) -> Void

  var body: some View {
    VStack(spacing: 12) {
      ZStack {
        HStack(spacing: 10) {
          SlotPreviewTile(
            badge: "A",
            title: "Image A",
            accessibilityPrefix: "slot_a",
            slot: slotA,
            displayImage: imageA,
            onPickedImageData: onPickedImageDataA,
            onPickedVideo: onPickedVideoA
          )

          SlotPreviewTile(
            badge: "B",
            title: "Image B",
            accessibilityPrefix: "slot_b",
            slot: slotB,
            displayImage: imageB,
            onPickedImageData: onPickedImageDataB,
            onPickedVideo: onPickedVideoB
          )
        }

        Button(action: onSwap) {
          Image(systemName: "arrow.left.arrow.right")
            .font(.footnote.weight(.bold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
            .rotationEffect(.degrees(Double(swapCount) * 180))
            .frame(width: 34, height: 34)
            .background(MediaPipePalette.cardBackground, in: Circle())
            .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
            .shadow(color: .black.opacity(0.10), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .offset(y: -20)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: swapCount)
        .accessibilityLabel("Swap images")
        .accessibilityIdentifier("swap_button")
      }

      Divider()
        .overlay(MediaPipePalette.cardStroke)

      VStack(spacing: 8) {
        SampleStripRow(
          badge: "A",
          accessibilityPrefix: "slot_a",
          slot: slotA,
          thumbnailProvider: thumbnailProvider,
          onSelect: onSelectSampleA
        )

        SampleStripRow(
          badge: "B",
          accessibilityPrefix: "slot_b",
          slot: slotB,
          thumbnailProvider: thumbnailProvider,
          onSelect: onSelectSampleB
        )
      }
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 22)
  }
}

private struct SlotPreviewTile: View {
  let badge: String
  let title: String
  let accessibilityPrefix: String
  let slot: ImageSlotState
  let displayImage: UIImage?
  let onPickedImageData: (Data) -> Void
  let onPickedVideo: (URL) -> Void

  @State private var pickedMediaItem: PhotosPickerItem?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ZStack(alignment: .topLeading) {
        GeometryReader { proxy in
          if let displayImage {
            Image(uiImage: displayImage)
              .resizable()
              .scaledToFill()
              .frame(width: proxy.size.width, height: proxy.size.height)
              .clipped()
          } else {
            ZStack {
              MediaPipePalette.recessedSurface
              Image(systemName: "photo")
                .font(.title3)
                .foregroundStyle(.secondary)
            }
          }
        }
        .frame(height: 118)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
        )
        .accessibilityIdentifier("\(accessibilityPrefix)_image_preview")

        HStack(spacing: 4) {
          Text(badge)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(MediaPipePalette.brandGradient, in: Circle())

          if slot.isVideo {
            Image(systemName: "video.fill")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 6)
              .padding(.vertical, 3)
              .background(.black.opacity(0.62), in: Capsule())
          }
        }
        .padding(7)
      }

      HStack(alignment: .center, spacing: 6) {
        VStack(alignment: .leading, spacing: 1) {
          Text(slot.activeLabel)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)

          Text(slot.sourceSubtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 2)

        PhotosPicker(
          selection: $pickedMediaItem,
          matching: .any(of: [.images, .videos]),
          photoLibrary: .shared()
        ) {
          Image(systemName: "photo.on.rectangle.angled")
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .frame(width: 28, height: 28)
            .background(MediaPipePalette.tealContainer, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick photo or video for \(title)")
        .accessibilityIdentifier("\(accessibilityPrefix)_pick_media")
      }
    }
    .frame(maxWidth: .infinity)
    .onChange(of: pickedMediaItem) { _, newItem in
      guard let newItem else { return }
      Task {
        if let movie = try? await newItem.loadTransferable(type: PickedVideoFile.self) {
          onPickedVideo(movie.url)
        } else if let data = try? await newItem.loadTransferable(type: Data.self) {
          onPickedImageData(data)
        }
        pickedMediaItem = nil
      }
    }
  }
}

private struct SampleStripRow: View {
  let badge: String
  let accessibilityPrefix: String
  let slot: ImageSlotState
  let thumbnailProvider: (BundledSamplePhoto) -> UIImage?
  let onSelect: (BundledSamplePhoto) -> Void

  var body: some View {
    HStack(spacing: 8) {
      Text(badge)
        .font(.caption2.weight(.bold))
        .foregroundStyle(MediaPipePalette.onTealContainer)
        .frame(width: 20, height: 20)
        .background(MediaPipePalette.tealContainer, in: Circle())

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 7) {
          ForEach(BundledSamplePhoto.all) { photo in
            let isSelected = !slot.isUsingCustomMedia && slot.samplePhoto == photo
            Button {
              onSelect(photo)
            } label: {
              Group {
                if let thumb = thumbnailProvider(photo) {
                  Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                } else {
                  MediaPipePalette.recessedSurface
                }
              }
              .frame(width: 42, height: 42)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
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
                    .offset(x: 2, y: -2)
                }
              }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(badge): \(photo.label)")
            .accessibilityIdentifier("\(accessibilityPrefix)_sample_\(photo.id)")
          }
        }
        .padding(.top, 3)
        .padding(.bottom, 1)
        .padding(.horizontal, 2)
      }
      .sensoryFeedback(.selection, trigger: slot.samplePhoto)
    }
  }
}

// MARK: - Live Reference Photo Strip Card

private struct LiveReferenceStripCard: View {
  let slot: ImageSlotState
  let displayImage: UIImage?
  let thumbnailProvider: (BundledSamplePhoto) -> UIImage?
  let onSelectSample: (BundledSamplePhoto) -> Void
  let onPickedImageData: (Data) -> Void

  @State private var pickedPhotoItem: PhotosPickerItem?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Group {
          if let displayImage {
            Image(uiImage: displayImage)
              .resizable()
              .scaledToFill()
          } else {
            MediaPipePalette.recessedSurface
          }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
        )

        VStack(alignment: .leading, spacing: 1) {
          Text("Reference Photo")
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
          Text(slot.activeLabel)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        PhotosPicker(
          selection: $pickedPhotoItem,
          matching: .images,
          photoLibrary: .shared()
        ) {
          HStack(spacing: 4) {
            Image(systemName: "photo.on.rectangle.angled")
              .font(.caption.weight(.semibold))
            Text("Photos")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("camera_pick_reference")
      }

      SampleStripRow(
        badge: "R",
        accessibilityPrefix: "live_ref",
        slot: slot,
        thumbnailProvider: thumbnailProvider,
        onSelect: onSelectSample
      )
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 18)
    .onChange(of: pickedPhotoItem) { _, newItem in
      guard let newItem else { return }
      Task {
        if let data = try? await newItem.loadTransferable(type: Data.self) {
          onPickedImageData(data)
        }
        pickedPhotoItem = nil
      }
    }
  }
}

// MARK: - Similarity Result Card

private struct SimilarityResultCard: View {
  let result: ImageComparisonResult
  let l2Normalized: Bool
  let isUpdating: Bool

  private var clampedFraction: Double {
    min(max(result.similarity, 0.0), 1.0)
  }

  private var matchTier: (title: String, color: Color, icon: String) {
    if result.similarity >= 0.78 {
      return ("Strong Match", MediaPipePalette.statusPositive, "checkmark.seal.fill")
    } else if result.similarity >= 0.45 {
      return ("Moderate Match", MediaPipePalette.tealPrimary, "circle.lefthalf.filled")
    } else {
      return ("Low Similarity", MediaPipePalette.statusModerate, "arrow.left.and.right")
    }
  }

  private var formattedLatency: String {
    if result.totalInferenceTimeMs >= 1_000 {
      return String(format: "%.2f s", result.totalInferenceTimeMs / 1_000.0)
    }
    return String(format: "%.1f ms", result.totalInferenceTimeMs)
  }

  private var formattedNorm: String {
    if abs(result.firstNorm - result.secondNorm) < 0.05 {
      return String(format: "%.2f", result.firstNorm)
    }
    return String(format: "%.1f / %.1f", result.firstNorm, result.secondNorm)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 8) {
        Text("Cosine Similarity")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)

        if isUpdating {
          ProgressView()
            .controlSize(.mini)
            .tint(MediaPipePalette.tealPrimary)
        }

        Spacer()

        HStack(spacing: 5) {
          Image(systemName: matchTier.icon)
            .font(.caption2.weight(.semibold))
          Text(matchTier.title)
            .font(.caption.weight(.semibold))
        }
        .foregroundStyle(matchTier.color)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(matchTier.color.opacity(0.14), in: Capsule())
      }

      HStack(alignment: .center, spacing: 16) {
        ZStack {
          Circle()
            .stroke(MediaPipePalette.recessedSurface, lineWidth: 8.5)

          Circle()
            .trim(from: 0, to: clampedFraction)
            .stroke(
              MediaPipePalette.brandGradient,
              style: StrokeStyle(lineWidth: 8.5, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            .animation(.spring(response: 0.46, dampingFraction: 0.82), value: clampedFraction)

          Text("\(Int((min(max(result.similarity, -1.0), 1.0) * 100).rounded()))%")
            .font(.headline.weight(.bold).monospacedDigit())
            .foregroundStyle(.primary)
            .contentTransition(.numericText())
        }
        .frame(width: 68, height: 68)

        VStack(alignment: .leading, spacing: 4) {
          Text(String(format: "%.3f", result.similarity))
            .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(MediaPipePalette.tealPrimary)
            .contentTransition(.numericText())
            .accessibilityIdentifier("similarity_score")

          HStack(spacing: 6) {
            if l2Normalized {
              optionPill("L2 Normalized")
            }
            if result.isQuantized {
              optionPill("Quantized")
            }
            if result.runningMode == .video {
              optionPill("Video")
            } else if result.runningMode == .liveStream {
              optionPill("Live")
            }
            if !l2Normalized && !result.isQuantized && result.runningMode == .image {
              Text("Cosine score in [-1.0, 1.0]")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }

        Spacer(minLength: 0)
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Latency",
          value: formattedLatency,
          systemImage: "bolt.fill"
        )
        .accessibilityIdentifier("metric_inference_time")

        if result.dimensions > 0 {
          MediaPipeMetricTile(
            label: "Dimensions",
            value: "\(result.dimensions)d",
            systemImage: "square.grid.3x3"
          )
          .accessibilityIdentifier("metric_dimensions")
        }

        MediaPipeMetricTile(
          label: "L2 Norm",
          value: formattedNorm,
          systemImage: "ruler"
        )
        .accessibilityIdentifier("metric_l2_norm")
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("result_card")
  }

  private func optionPill(_ text: String) -> some View {
    Text(text)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(MediaPipePalette.onTealContainer)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(MediaPipePalette.tealContainer, in: Capsule())
  }
}

// MARK: - Settings Sheet

private struct ImageEmbedderSettingsSheet: View {
  @Bindable var viewModel: ImageEmbedderViewModel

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
          ForEach(ImageEmbedderModelOption.allCases) { model in
            Text(model.displayName).tag(model)
          }
        }
        .pickerStyle(.inline)
        .labelsHidden()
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
            ForEach(ImageEmbedderDelegateOption.allCases) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isModelLoading)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware")
        } footer: {
          Text("Run image embedding on CPU or Metal GPU.")
        }
      }

      Section {
        Toggle(
          isOn: Binding(
            get: { viewModel.l2Normalize },
            set: { viewModel.setL2Normalize($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("L2 Normalization")
            Text("Normalize embedding vectors to unit length.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .disabled(viewModel.isModelLoading)
        .accessibilityIdentifier("switch_l2_normalize")

        Toggle(
          isOn: Binding(
            get: { viewModel.quantize },
            set: { viewModel.setQuantize($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Scalar Quantization")
            Text("Quantize embeddings to 8-bit bytes for compact storage.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .disabled(viewModel.isModelLoading)
        .accessibilityIdentifier("switch_quantize")
      } header: {
        Text("Post-Processing")
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent(
          "Dimensions",
          value: "\(viewModel.activeResult?.dimensions ?? viewModel.selectedModel.dimensions)d"
        )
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
  }
}

// MARK: - Camera Preview Layer & Picked Video Transferable

private struct CameraPreviewLayerView: UIViewRepresentable {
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
      // Safe because `layerClass` is `AVCaptureVideoPreviewLayer.self`.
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
        .appendingPathComponent("image-embedder-\(UUID().uuidString).\(ext)")
      try FileManager.default.copyItem(at: received.file, to: destination)
      return Self(url: destination)
    }
  }
}

#Preview {
  ImageEmbedderView()
}
