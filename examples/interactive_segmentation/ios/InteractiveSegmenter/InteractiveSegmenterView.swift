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

import MediaPipeSampleUI
import PhotosUI
import SwiftUI

/// Sleek SwiftUI screen for the MediaPipe Interactive Segmenter sample app.
public struct InteractiveSegmenterView: View {
  private let viewModel: InteractiveSegmenterViewModel
  @State private var showSettings = false
  @State private var pickedPhotoItem: PhotosPickerItem?

  public init(viewModel: InteractiveSegmenterViewModel = InteractiveSegmenterViewModel()) {
    self.viewModel = viewModel
  }

  public var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 10) {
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

        InteractiveStageCard(viewModel: viewModel)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .layoutPriority(1)

        BrushModeSelectorBar(
          selectedMode: viewModel.selectedBrushMode,
          isEnabled: viewModel.canInteract
        ) { mode in
          viewModel.selectBrushMode(mode)
        }

        metricsRow

        SamplePhotoStripCard(
          viewModel: viewModel,
          pickedPhotoItem: $pickedPhotoItem
        )
      }
      .padding(.horizontal, 16)
      .padding(.top, 6)
      .padding(.bottom, 12)
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .animation(.snappy(duration: 0.24), value: viewModel.errorMessage != nil)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Interactive Segmenter",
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
        InteractiveSegmenterSettingsSheet(viewModel: viewModel)
      }
      .onChange(of: pickedPhotoItem) { _, newItem in
        guard let newItem else { return }
        Task {
          if let data = try? await newItem.loadTransferable(type: Data.self) {
            viewModel.loadCustomImageData(data, label: "Photo Library")
          }
          pickedPhotoItem = nil
        }
      }
    }
  }

  private var metricsRow: some View {
    HStack(spacing: 8) {
      MediaPipeMetricTile(
        label: "Coverage",
        value: viewModel.formattedCoverage,
        systemImage: "selection.pin.in.out"
      )
      .accessibilityIdentifier("metric_coverage")

      MediaPipeMetricTile(
        label: "Inference",
        value: viewModel.formattedInferenceTime,
        systemImage: "bolt.fill"
      )
      .accessibilityIdentifier("metric_inference_time")

      MediaPipeMetricTile(
        label: "Strokes",
        value: "\(viewModel.strokes.count)",
        systemImage: "scribble.variable"
      )
      .accessibilityIdentifier("metric_strokes")
    }
    .padding(8)
    .mediaPipeCard(cornerRadius: 18)
  }
}

// MARK: - Interactive Segmentation Canvas Stage

private struct InteractiveStageCard: View {
  let viewModel: InteractiveSegmenterViewModel
  @State private var activeStrokePoints: [NormalizedPoint] = []
  @State private var strokeCommitCount: Int = 0

  var body: some View {
    ZStack {
      stageBackdrop

      GeometryReader { geometry in
        canvasContent(in: geometry.size)
      }
      .padding(8)

      // Top overlay controls: Display style (leading) + Undo/Reset (trailing)
      VStack {
        HStack(spacing: 8) {
          MaskStylePillToggle(
            selectedStyle: viewModel.maskDisplayStyle,
            hasMask: viewModel.result != nil
          ) { style in
            withAnimation(.snappy(duration: 0.2)) {
              viewModel.setMaskDisplayStyle(style)
            }
          }

          Spacer(minLength: 4)

          if !viewModel.strokes.isEmpty {
            HStack(spacing: 6) {
              Button {
                viewModel.undoLastStroke()
              } label: {
                Image(systemName: "arrow.uturn.backward")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.primary)
                  .frame(width: 32, height: 30)
                  .mediaPipeGlassPill()
              }
              .buttonStyle(.plain)
              .disabled(!viewModel.canUndo)
              .accessibilityLabel("Undo last stroke")
              .accessibilityIdentifier("undo_stroke_button")

              Button {
                withAnimation(.snappy(duration: 0.2)) {
                  viewModel.resetSelection()
                }
              } label: {
                HStack(spacing: 4) {
                  Image(systemName: "arrow.counterclockwise")
                    .font(.caption2.weight(.semibold))
                  Text("Reset")
                    .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .mediaPipeGlassPill()
              }
              .buttonStyle(.plain)
              .disabled(!viewModel.canReset)
              .accessibilityIdentifier("reset_selection_button")
            }
            .transition(.scale(scale: 0.92).combined(with: .opacity))
          }
        }
        .padding(10)

        Spacer()

        bottomFloatingBadge
          .padding(.bottom, 10)
          .padding(.horizontal, 12)
      }
      .animation(.snappy(duration: 0.22), value: viewModel.strokes.isEmpty)
    }
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .mediaPipeCard(cornerRadius: 22)
    .sensoryFeedback(.impact(flexibility: .soft), trigger: strokeCommitCount)
    .accessibilityIdentifier("interactive_canvas_card")
  }

  @ViewBuilder
  private var stageBackdrop: some View {
    if viewModel.maskDisplayStyle == .cutout && viewModel.cutoutImage != nil {
      CheckerboardBackdrop()
    } else {
      MediaPipePalette.cardBackground
    }
  }

  @ViewBuilder
  private var bottomFloatingBadge: some View {
    if viewModel.isModelLoading || viewModel.isEncodingImage {
      HStack(spacing: 8) {
        ProgressView()
          .controlSize(.mini)
          .tint(MediaPipePalette.tealPrimary)
        Text(viewModel.isModelLoading ? "Loading MagicTouch…" : "Encoding photo…")
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .mediaPipeGlassPill(tint: MediaPipePalette.tealPrimary)
    } else if viewModel.isReady && activeStrokePoints.isEmpty {
      HStack(spacing: 6) {
        Image(systemName: viewModel.selectedBrushMode.systemImage)
          .font(.caption2.weight(.semibold))
          .foregroundStyle(color(for: viewModel.selectedBrushMode))
        Text(viewModel.selectedBrushMode.hintText)
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 5.5)
      .mediaPipeGlassPill()
    }
  }

  @ViewBuilder
  private func canvasContent(in containerSize: CGSize) -> some View {
    if let inputImage = viewModel.inputImage {
      let fittedRect = Self.aspectFitRect(for: inputImage.size, in: containerSize)

      ZStack {
        if viewModel.maskDisplayStyle == .cutout, let cutoutImage = viewModel.cutoutImage {
          Image(uiImage: cutoutImage)
            .resizable()
            .interpolation(.high)
            .frame(width: fittedRect.width, height: fittedRect.height)
            .shadow(color: .black.opacity(0.28), radius: 14, x: 0, y: 6)
            .position(x: fittedRect.midX, y: fittedRect.midY)
            .transition(.opacity)
        } else {
          Image(uiImage: inputImage)
            .resizable()
            .interpolation(.high)
            .frame(width: fittedRect.width, height: fittedRect.height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .position(x: fittedRect.midX, y: fittedRect.midY)

          if let overlayMask = viewModel.overlayMaskImage {
            Image(uiImage: overlayMask)
              .resizable()
              .interpolation(.high)
              .frame(width: fittedRect.width, height: fittedRect.height)
              .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
              .position(x: fittedRect.midX, y: fittedRect.midY)
              .allowsHitTesting(false)
              .transition(.opacity)
          }
        }

        if viewModel.showStrokeMarkers && (viewModel.maskDisplayStyle == .overlay || !activeStrokePoints.isEmpty) {
          StrokesOverlayView(
            strokes: viewModel.maskDisplayStyle == .overlay ? viewModel.strokes : [],
            activePoints: activeStrokePoints,
            activeBrushMode: viewModel.selectedBrushMode,
            imageRect: fittedRect
          )
          .allowsHitTesting(false)
        }
      }
      .frame(width: containerSize.width, height: containerSize.height)
      .contentShape(Rectangle())
      .highPriorityGesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard viewModel.canInteract else { return }
            appendTouch(value.location, in: fittedRect, allowOutsideStart: !activeStrokePoints.isEmpty)
          }
          .onEnded { value in
            guard viewModel.canInteract else {
              activeStrokePoints.removeAll()
              return
            }
            appendTouch(value.location, in: fittedRect, allowOutsideStart: !activeStrokePoints.isEmpty)
            let captured = activeStrokePoints
            activeStrokePoints.removeAll()
            guard !captured.isEmpty else { return }

            let mode = viewModel.selectedBrushMode
            let finalPoints: [NormalizedPoint]
            if mode == .lasso && captured.count >= 3 {
              finalPoints = captured + [captured[0]]
            } else {
              finalPoints = captured
            }

            strokeCommitCount += 1
            viewModel.addStroke(
              InteractiveStroke(
                brushMode: mode,
                points: finalPoints,
                isCompleted: true
              )
            )
          }
      )
      .animation(.easeInOut(duration: 0.16), value: viewModel.maskDisplayStyle)
    } else {
      VStack(spacing: 10) {
        Image(systemName: "photo.badge.plus")
          .font(.largeTitle)
          .foregroundStyle(MediaPipePalette.tealPrimary)
        Text("Select a sample photo or pick one from Photos")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .frame(width: containerSize.width, height: containerSize.height)
    }
  }

  private func appendTouch(
    _ location: CGPoint,
    in imageRect: CGRect,
    allowOutsideStart: Bool
  ) {
    guard imageRect.width > 1, imageRect.height > 1 else { return }
    if !allowOutsideStart && !imageRect.contains(location) {
      return
    }
    let nx = min(max((location.x - imageRect.minX) / imageRect.width, 0.0), 1.0)
    let ny = min(max((location.y - imageRect.minY) / imageRect.height, 0.0), 1.0)
    let point = NormalizedPoint(x: nx, y: ny)

    if let last = activeStrokePoints.last {
      let dist = hypot(point.x - last.x, point.y - last.y)
      if dist >= 0.005 {
        activeStrokePoints.append(point)
      }
    } else {
      activeStrokePoints.append(point)
    }
  }

  fileprivate static func aspectFitRect(for imageSize: CGSize, in containerSize: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0, containerSize.width > 0,
      containerSize.height > 0
    else {
      return .zero
    }
    let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
    let width = imageSize.width * scale
    let height = imageSize.height * scale
    let x = (containerSize.width - width) / 2.0
    let y = (containerSize.height - height) / 2.0
    return CGRect(x: x, y: y, width: width, height: height)
  }

  private func color(for mode: InteractiveBrushMode) -> Color {
    switch mode {
    case .positive: return MediaPipePalette.tealPrimary
    case .negative: return MediaPipePalette.statusError
    case .lasso: return .blue
    }
  }
}

// MARK: - Mask Display Style Pill Toggle

private struct MaskStylePillToggle: View {
  let selectedStyle: InteractiveMaskDisplayStyle
  let hasMask: Bool
  let onSelect: (InteractiveMaskDisplayStyle) -> Void

  var body: some View {
    HStack(spacing: 2) {
      ForEach(InteractiveMaskDisplayStyle.allCases) { style in
        let isSelected = style == selectedStyle
        Button {
          onSelect(style)
        } label: {
          HStack(spacing: 4) {
            Image(systemName: style.systemImage)
              .font(.caption2.weight(.semibold))
            Text(style.label)
              .font(.caption.weight(isSelected ? .semibold : .medium))
          }
          .foregroundStyle(isSelected ? .white : .primary)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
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
        .disabled(style == .cutout && !hasMask)
        .opacity(style == .cutout && !hasMask ? 0.5 : 1.0)
        .accessibilityIdentifier("mask_style_\(style.rawValue)")
      }
    }
    .padding(3)
    .mediaPipeGlassPill()
    .sensoryFeedback(.selection, trigger: selectedStyle)
  }
}

// MARK: - Drawn Strokes & Tap Reticle Overlay

private struct StrokesOverlayView: View {
  let strokes: [InteractiveStroke]
  let activePoints: [NormalizedPoint]
  let activeBrushMode: InteractiveBrushMode
  let imageRect: CGRect

  var body: some View {
    Canvas { context, _ in
      for stroke in strokes {
        draw(points: stroke.points, mode: stroke.brushMode, closed: stroke.brushMode == .lasso, in: &context)
      }
      if !activePoints.isEmpty {
        draw(points: activePoints, mode: activeBrushMode, closed: false, in: &context)
      }
    }
  }

  private func draw(
    points: [NormalizedPoint],
    mode: InteractiveBrushMode,
    closed: Bool,
    in context: inout GraphicsContext
  ) {
    guard !points.isEmpty else { return }
    let tint = strokeColor(for: mode)

    if points.count == 1 {
      let pt = canvasPoint(for: points[0])
      // Soft outer halo ring
      let haloRect = CGRect(x: pt.x - 15, y: pt.y - 15, width: 30, height: 30)
      context.fill(Path(ellipseIn: haloRect), with: .color(tint.opacity(0.24)))
      context.stroke(
        Path(ellipseIn: haloRect),
        with: .color(.white.opacity(0.95)),
        lineWidth: 2.0
      )
      // White inner casing + vibrant core dot
      let coreOuter = CGRect(x: pt.x - 6.5, y: pt.y - 6.5, width: 13, height: 13)
      context.fill(Path(ellipseIn: coreOuter), with: .color(.white))
      let coreInner = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
      context.fill(Path(ellipseIn: coreInner), with: .color(tint))
      return
    }

    var path = Path()
    path.move(to: canvasPoint(for: points[0]))
    for pt in points.dropFirst() {
      path.addLine(to: canvasPoint(for: pt))
    }
    if closed {
      path.closeSubpath()
      context.fill(path, with: .color(tint.opacity(0.14)))
    }

    // Crisp white casing for contrast on any photo background
    context.stroke(
      path,
      with: .color(.white.opacity(0.88)),
      style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round)
    )
    context.stroke(
      path,
      with: .color(tint),
      style: StrokeStyle(
        lineWidth: 3.0,
        lineCap: .round,
        lineJoin: .round,
        dash: mode == .lasso ? [7, 5] : []
      )
    )
  }

  private func canvasPoint(for point: NormalizedPoint) -> CGPoint {
    CGPoint(
      x: imageRect.minX + point.x * imageRect.width,
      y: imageRect.minY + point.y * imageRect.height
    )
  }

  private func strokeColor(for mode: InteractiveBrushMode) -> Color {
    switch mode {
    case .positive: return MediaPipePalette.tealBright
    case .negative: return Color(red: 0.92, green: 0.25, blue: 0.25)
    case .lasso: return Color(red: 0.16, green: 0.56, blue: 0.98)
    }
  }
}

// MARK: - Checkerboard Cutout Backdrop

private struct CheckerboardBackdrop: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Canvas { context, size in
      let tile: CGFloat = 14
      let light = colorScheme == .dark
        ? Color(white: 0.17)
        : Color(white: 0.96)
      let dark = colorScheme == .dark
        ? Color(white: 0.12)
        : Color(white: 0.89)

      context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(light))

      let cols = Int(ceil(size.width / tile))
      let rows = Int(ceil(size.height / tile))
      var darkSquares = Path()
      for row in 0..<rows {
        for col in 0..<cols where (row + col).isMultiple(of: 2) {
          darkSquares.addRect(
            CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile, width: tile, height: tile)
          )
        }
      }
      context.fill(darkSquares, with: .color(dark))
    }
  }
}

// MARK: - Brush Mode Selector Bar

private struct BrushModeSelectorBar: View {
  let selectedMode: InteractiveBrushMode
  let isEnabled: Bool
  let onSelect: (InteractiveBrushMode) -> Void

  var body: some View {
    HStack(spacing: 4) {
      ForEach(InteractiveBrushMode.allCases) { mode in
        let isSelected = mode == selectedMode
        Button {
          onSelect(mode)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: mode.systemImage)
              .font(.caption.weight(.semibold))
            Text(mode.label)
              .font(.subheadline.weight(isSelected ? .semibold : .medium))
              .lineLimit(1)
          }
          .foregroundStyle(isSelected ? .white : .primary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 8.5)
          .background(
            Capsule()
              .fill(
                isSelected
                  ? activeFill(for: mode)
                  : AnyShapeStyle(Color.clear)
              )
          )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier("brush_mode_\(mode.rawValue)")
      }
    }
    .padding(4)
    .mediaPipeCard(cornerRadius: 24)
    .animation(.snappy(duration: 0.2), value: selectedMode)
    .sensoryFeedback(.selection, trigger: selectedMode)
  }

  private func activeFill(for mode: InteractiveBrushMode) -> AnyShapeStyle {
    switch mode {
    case .positive:
      return AnyShapeStyle(MediaPipePalette.brandGradient)
    case .negative:
      return AnyShapeStyle(MediaPipePalette.statusError)
    case .lasso:
      return AnyShapeStyle(Color(red: 0.14, green: 0.50, blue: 0.94))
    }
  }
}

// MARK: - Sample Photo Strip Card

private struct SamplePhotoStripCard: View {
  let viewModel: InteractiveSegmenterViewModel
  @Binding var pickedPhotoItem: PhotosPickerItem?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("Sample Photos")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .textCase(.uppercase)
          .tracking(0.5)

        if viewModel.isUsingCustomImage {
          Text("Photo Library")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(MediaPipePalette.tealContainer, in: Capsule())
        }

        Spacer(minLength: 4)

        PhotosPicker(
          selection: $pickedPhotoItem,
          matching: .images,
          photoLibrary: .shared()
        ) {
          HStack(spacing: 5) {
            Image(systemName: "photo.on.rectangle.angled")
              .font(.caption.weight(.semibold))
            Text("Photos")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 11)
          .padding(.vertical, 5.5)
          .background(MediaPipePalette.tealContainer, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isModelLoading || viewModel.isEncodingImage)
        .accessibilityLabel("Pick photo from library")
        .accessibilityIdentifier("pick_photo_button")
      }

      HStack(spacing: 8) {
        ForEach(BundledSamplePhoto.all) { photo in
          let isSelected = !viewModel.isUsingCustomImage && viewModel.selectedSamplePhoto == photo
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
              .frame(maxWidth: .infinity)
              .frame(height: 48)
              .clipped()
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
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white, MediaPipePalette.tealPrimary)
                    .offset(x: 3, y: -3)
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
          .disabled(viewModel.isModelLoading || viewModel.isEncodingImage)
          .accessibilityLabel(photo.label)
          .accessibilityIdentifier("sample_photo_\(photo.id)")
        }
      }
      .sensoryFeedback(.selection, trigger: viewModel.selectedSamplePhoto)
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 18)
  }
}

// MARK: - Settings Sheet

private struct InteractiveSegmenterSettingsSheet: View {
  let viewModel: InteractiveSegmenterViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Model & Settings") {
      if InteractiveSegmenterViewModel.supportsGpuInUI {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(InteractiveSegmenterDelegateOption.allCases) { delegate in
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
            "MagicTouch runs an image encoder once per photo and a fast mask decoder for every tap, exclude stroke, or lasso."
          )
        }
      }

      Section("Display") {
        Picker(
          "Mask Style",
          selection: Binding(
            get: { viewModel.maskDisplayStyle },
            set: { viewModel.setMaskDisplayStyle($0) }
          )
        ) {
          ForEach(InteractiveMaskDisplayStyle.allCases) { style in
            Text(style.label).tag(style)
          }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("settings_mask_style")

        Toggle(
          isOn: Binding(
            get: { viewModel.showContour },
            set: { viewModel.setShowContour($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Contour Outline")
            Text("Highlight the boundary around selected objects.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityIdentifier("switch_show_contour")

        Toggle(
          isOn: Binding(
            get: { viewModel.showStrokeMarkers },
            set: { viewModel.setShowStrokeMarkers($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Stroke Markers")
            Text("Display tap reticles and drawn strokes on the photo.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .accessibilityIdentifier("switch_show_markers")
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: formatDuration(loadMs))
        }
        if let encodeMs = viewModel.imageEncodeTimeMs {
          LabeledContent("Image Encode", value: formatDuration(encodeMs))
        }
        if let result = viewModel.result {
          LabeledContent("Mask Decode", value: formatDuration(result.inferenceTimeMs))
          LabeledContent("Mask Resolution", value: "\(result.maskWidth) × \(result.maskHeight)")
        }
      }
    }
  }

  private func formatDuration(_ ms: Double) -> String {
    if ms >= 1_000 {
      return String(format: "%.2f s", ms / 1_000.0)
    }
    return String(format: "%.1f ms", ms)
  }
}

#Preview {
  InteractiveSegmenterView()
}
