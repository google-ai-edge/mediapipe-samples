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

/// Sleek SwiftUI screen for the MediaPipe Semantic Retriever sample app.
public struct SemanticRetrieverView: View {
  @State private var viewModel: SemanticRetrieverViewModel
  @State private var showSettings = false
  @State private var showAddNoteSheet = false
  @State private var showLibrarySheet = false
  @State private var pickedPhotoItem: PhotosPickerItem?
  @FocusState private var isSearchFocused: Bool

  public init(viewModel: SemanticRetrieverViewModel = SemanticRetrieverViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.searchResult?.inferenceTimeMs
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

          indexedLibraryCard

          MediaPipeChipBar(
            title: "Try a Query",
            items: SemanticQueryPreset.defaults,
            selectedID: viewModel.activePresetID,
            label: \.label,
            accessibilityID: { "preset_\($0.id)" },
            onSelect: { preset in
              isSearchFocused = false
              dismissKeyboard()
              viewModel.applyPreset(preset)
            }
          )

          searchBarCard

          if let result = viewModel.searchResult {
            telemetryRow(for: result)
              .transition(.opacity.combined(with: .scale(scale: 0.98)))
          }

          resultsSection
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 22)
        .animation(.snappy(duration: 0.26), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.26), value: viewModel.isIndexing)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: viewModel.searchResult)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .scrollDismissesKeyboard(.interactively)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Semantic Retriever",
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
        SemanticRetrieverSettingsSheet(viewModel: viewModel)
      }
      .sheet(isPresented: $showAddNoteSheet) {
        AddTextNoteSheet { title, body in
          viewModel.triggerAddTextNote(title: title, body: body)
        }
      }
      .sheet(isPresented: $showLibrarySheet) {
        IndexedLibrarySheet(viewModel: viewModel)
      }
      .onChange(of: pickedPhotoItem) { _, newItem in
        guard let newItem else { return }
        Task {
          if let data = try? await newItem.loadTransferable(type: Data.self) {
            viewModel.triggerAddPhoto(data: data)
          }
          pickedPhotoItem = nil
        }
      }
    }
  }

  // MARK: - Indexed Library Card

  private var indexedLibraryCard: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(
            viewModel.isIndexing
              ? "Indexing Library (\(viewModel.indexingCompleted)/\(max(1, viewModel.indexingTotal)))"
              : "\(viewModel.indexedCount) \(viewModel.indexedCount == 1 ? "Item" : "Items") Indexed"
          )
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .accessibilityIdentifier("indexed_count_label")

          Text(libraryBreakdownSubtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if viewModel.indexedCount > 0 {
          Button {
            showLibrarySheet = true
          } label: {
            HStack(spacing: 4) {
              Text("Manage")
                .font(.caption.weight(.semibold))
              Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(MediaPipePalette.tealPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(MediaPipePalette.tealContainer, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(viewModel.isModelLoading || viewModel.isIndexing)
          .accessibilityIdentifier("manage_library_button")
        }
      }

      if viewModel.isIndexing {
        ProgressView(
          value: Double(viewModel.indexingCompleted),
          total: Double(max(1, viewModel.indexingTotal))
        )
        .tint(MediaPipePalette.tealPrimary)
        .accessibilityIdentifier("indexing_progress")
      } else if !viewModel.indexedRecords.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 7) {
            ForEach(viewModel.indexedRecords) { record in
              indexedRecordBadge(record)
            }
          }
          .padding(.vertical, 1)
        }
      }

      HStack(spacing: 7) {
        PhotosPicker(
          selection: $pickedPhotoItem,
          matching: .images,
          photoLibrary: .shared()
        ) {
          LibraryActionPill(
            title: "Add Photo",
            systemImage: "photo.badge.plus",
            isProminent: true
          )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isReady || viewModel.isBusy)
        .opacity(!viewModel.isReady || viewModel.isBusy ? 0.5 : 1)
        .accessibilityIdentifier("add_photo_button")

        Button {
          showAddNoteSheet = true
        } label: {
          LibraryActionPill(
            title: "Add Note",
            systemImage: "note.text.badge.plus",
            isProminent: false
          )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isReady || viewModel.isBusy)
        .opacity(!viewModel.isReady || viewModel.isBusy ? 0.5 : 1)
        .accessibilityIdentifier("add_note_button")

        Button {
          viewModel.triggerIndexBundledSamples()
        } label: {
          LibraryActionPill(
            title: "Samples",
            systemImage: "square.grid.2x2",
            isProminent: false
          )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isReady || viewModel.isBusy)
        .opacity(!viewModel.isReady || viewModel.isBusy ? 0.5 : 1)
        .accessibilityIdentifier("index_samples_button")

        if viewModel.indexedCount > 0 {
          Button {
            viewModel.triggerClearIndex()
          } label: {
            Image(systemName: "trash")
              .font(.caption.weight(.semibold))
              .foregroundStyle(MediaPipePalette.statusError)
              .frame(width: 32, height: 30)
              .background(MediaPipePalette.statusError.opacity(0.11), in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(viewModel.isBusy)
          .opacity(viewModel.isBusy ? 0.5 : 1)
          .accessibilityLabel("Clear Index")
          .accessibilityIdentifier("clear_index_button")
        }
      }
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 18)
  }

  private var libraryBreakdownSubtitle: String {
    if viewModel.indexedCount == 0 {
      return "SQLite 768d · Add photos, notes, or sample library"
    }
    let photoWord = viewModel.indexedImageCount == 1 ? "photo" : "photos"
    let noteWord = viewModel.indexedNoteCount == 1 ? "note" : "notes"
    return "\(viewModel.indexedImageCount) \(photoWord) · \(viewModel.indexedNoteCount) \(noteWord) · SQLite 768d"
  }

  @ViewBuilder
  private func indexedRecordBadge(_ record: IndexedRecordSummary) -> some View {
    Button {
      showLibrarySheet = true
    } label: {
      if record.isImage,
        let thumb = viewModel.thumbnail(for: record.recordId, imageData: record.imageData)
      {
        Image(uiImage: thumb)
          .resizable()
          .scaledToFill()
          .frame(width: 36, height: 36)
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
          )
      } else {
        HStack(spacing: 4) {
          Image(systemName: "doc.text.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
          Text(record.displayTitle)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(height: 36)
        .background(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(MediaPipePalette.recessedSurface)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
        )
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(record.displayTitle)
  }

  // MARK: - Search Bar

  private var searchBarCard: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(MediaPipePalette.tealPrimary)

      TextField("Search photos & notes by meaning…", text: $viewModel.queryText)
        .font(.subheadline)
        .submitLabel(.search)
        .focused($isSearchFocused)
        .onSubmit {
          isSearchFocused = false
          viewModel.triggerSearch()
        }
        .accessibilityIdentifier("search_query_field")

      if !viewModel.queryText.isEmpty {
        Button {
          viewModel.queryText = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear query")
        .accessibilityIdentifier("clear_query_button")
      }

      Button {
        isSearchFocused = false
        dismissKeyboard()
        viewModel.triggerSearch()
      } label: {
        HStack(spacing: 5) {
          if viewModel.isSearching {
            ProgressView()
              .controlSize(.mini)
              .tint(.white)
          } else {
            Image(systemName: "sparkles")
              .font(.caption.weight(.semibold))
          }
          Text("Search")
            .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 13)
        .frame(height: 34)
        .background(
          Capsule()
            .fill(
              viewModel.canSearch
                ? AnyShapeStyle(MediaPipePalette.brandGradient)
                : AnyShapeStyle(Color.secondary.opacity(0.32))
            )
        )
      }
      .buttonStyle(.plain)
      .disabled(!viewModel.canSearch || viewModel.isSearching)
      .accessibilityIdentifier("search_button")
    }
    .padding(.leading, 13)
    .padding(.trailing, 8)
    .padding(.vertical, 8)
    .mediaPipeCard(cornerRadius: 18, isHighlighted: isSearchFocused)
    .animation(.easeInOut(duration: 0.16), value: isSearchFocused)
  }

  // MARK: - Telemetry Row

  private func telemetryRow(for result: SemanticRetrieverSearchResult) -> some View {
    HStack(spacing: 8) {
      MediaPipeMetricTile(
        label: "Latency",
        value: formattedLatency(result.inferenceTimeMs),
        systemImage: "bolt.fill"
      )
      .accessibilityIdentifier("metric_latency")

      MediaPipeMetricTile(
        label: "Indexed",
        value: "\(result.indexedCount) items",
        systemImage: "square.stack.3d.up.fill"
      )
      .accessibilityIdentifier("metric_indexed")

      MediaPipeMetricTile(
        label: "Matches",
        value: "\(result.items.count) / top \(viewModel.topK)",
        systemImage: "sparkles"
      )
      .accessibilityIdentifier("metric_matches")
    }
    .padding(8)
    .mediaPipeCard(cornerRadius: 18)
  }

  private func formattedLatency(_ ms: Double) -> String {
    if ms >= 1_000 {
      return String(format: "%.2f s", ms / 1_000.0)
    }
    return String(format: "%.0f ms", ms)
  }

  // MARK: - Results Section

  @ViewBuilder
  private var resultsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Ranked Results")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .textCase(.uppercase)
          .tracking(0.5)

        Spacer()

        if viewModel.minSimilarity > 0 {
          Text(String(format: "Min ≥ %d%%", Int((viewModel.minSimilarity * 100).rounded())))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.onTealContainer)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(MediaPipePalette.tealContainer, in: Capsule())
        }
      }

      if let result = viewModel.searchResult {
        if result.items.isEmpty {
          emptyResultsCard(
            icon: "line.3.horizontal.decrease.circle",
            title: "No matches above threshold",
            message:
              "Try lowering Min Similarity in Settings or searching for a different topic.",
            actionLabel: viewModel.minSimilarity > 0 ? "Reset Min Similarity" : nil,
            onAction: { viewModel.resetMinSimilarity() }
          )
        } else {
          VStack(spacing: 9) {
            ForEach(Array(result.items.enumerated()), id: \.element.id) { index, item in
              SearchResultCard(
                rank: index + 1,
                item: item,
                thumbnail: item.isImage
                  ? viewModel.thumbnail(for: item.recordId, imageData: item.imageData)
                  : nil
              )
              .transition(.scale(scale: 0.97).combined(with: .opacity))
            }
          }
        }
      } else if viewModel.indexedCount == 0 && !viewModel.isModelLoading && !viewModel.isIndexing {
        emptyResultsCard(
          icon: "tray",
          title: "Your vector index is empty",
          message:
            "Index the bundled sample photos & notes or add your own photo or text note to start searching.",
          actionLabel: viewModel.isReady ? "Index Sample Library" : nil,
          onAction: { viewModel.triggerIndexBundledSamples() }
        )
      } else if !viewModel.isModelLoading && !viewModel.isIndexing {
        emptyResultsCard(
          icon: "magnifyingglass",
          title: "Ready to search",
          message: "Tap any query chip above or enter a natural-language query to rank matches.",
          actionLabel: nil,
          onAction: {}
        )
      }
    }
  }

  private func emptyResultsCard(
    icon: String,
    title: String,
    message: String,
    actionLabel: String?,
    onAction: @escaping () -> Void
  ) -> some View {
    VStack(spacing: 10) {
      Image(systemName: icon)
        .font(.title3.weight(.semibold))
        .foregroundStyle(MediaPipePalette.tealPrimary)

      Text(title)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)

      Text(message)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)

      if let actionLabel {
        Button(action: onAction) {
          Text(actionLabel)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(MediaPipePalette.brandGradient, in: Capsule())
        }
        .buttonStyle(.plain)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 18)
    .padding(.vertical, 20)
    .mediaPipeCard(cornerRadius: 18)
  }

  private func dismissKeyboard() {
    #if canImport(UIKit)
    UIApplication.shared.sendAction(
      #selector(UIResponder.resignFirstResponder),
      to: nil,
      from: nil,
      for: nil
    )
    #endif
  }
}

// MARK: - Library Action Pill

private struct LibraryActionPill: View {
  let title: String
  let systemImage: String
  let isProminent: Bool

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: systemImage)
        .font(.caption2.weight(.semibold))
      Text(title)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
    .foregroundStyle(isProminent ? MediaPipePalette.onTealContainer : .primary)
    .frame(maxWidth: .infinity)
    .frame(height: 30)
    .background(
      Capsule()
        .fill(isProminent ? MediaPipePalette.tealContainer : MediaPipePalette.recessedSurface)
    )
  }
}

// MARK: - Search Result Card

private struct SearchResultCard: View {
  let rank: Int
  let item: SearchResultItem
  let thumbnail: UIImage?

  private var clampedScore: Double {
    min(max(item.score, 0.0), 1.0)
  }

  private var scorePercent: Int {
    Int((min(max(item.score, -1.0), 1.0) * 100).rounded())
  }

  private var scoreAccent: Color {
    if rank == 1 && item.score >= 0.50 {
      return MediaPipePalette.statusPositive
    } else if item.score >= 0.35 {
      return MediaPipePalette.tealPrimary
    } else {
      return MediaPipePalette.statusModerate
    }
  }

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      leadingPreview

      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .center, spacing: 6) {
          Text(item.displayTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)

          Spacer(minLength: 4)

          Text("\(scorePercent)%")
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(scoreAccent)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(scoreAccent.opacity(0.14), in: Capsule())
            .contentTransition(.numericText())
            .accessibilityIdentifier("result_score_\(rank)")
        }

        if let textPreview = item.textPreview, !item.isImage {
          Text(textPreview)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }

        HStack(spacing: 5) {
          Text(item.recordId)
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)

          Text("·")
            .font(.caption2)
            .foregroundStyle(.tertiary)

          Text(item.sourceTag)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        HStack(spacing: 8) {
          GeometryReader { proxy in
            ZStack(alignment: .leading) {
              Capsule()
                .fill(MediaPipePalette.recessedSurface)

              Capsule()
                .fill(MediaPipePalette.brandGradient)
                .frame(width: max(6, proxy.size.width * clampedScore))
                .animation(.spring(response: 0.42, dampingFraction: 0.82), value: clampedScore)
            }
          }
          .frame(height: 6)

          Text(String(format: "%.3f", item.score))
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 36, alignment: .trailing)
        }
      }
    }
    .padding(11)
    .mediaPipeCard(cornerRadius: 18)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("result_card_\(rank)")
  }

  private var leadingPreview: some View {
    ZStack(alignment: .topLeading) {
      Group {
        if item.isImage, let thumbnail {
          Image(uiImage: thumbnail)
            .resizable()
            .scaledToFill()
        } else if item.isImage {
          ZStack {
            MediaPipePalette.recessedSurface
            Image(systemName: "photo")
              .font(.title3)
              .foregroundStyle(.secondary)
          }
        } else {
          ZStack {
            MediaPipePalette.tealContainer
            Image(systemName: "doc.text.fill")
              .font(.title3.weight(.semibold))
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
        }
      }
      .frame(width: 64, height: 64)
      .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .strokeBorder(MediaPipePalette.cardStroke, lineWidth: 1)
      )

      Text("#\(rank)")
        .font(.caption2.weight(.bold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(MediaPipePalette.brandGradient, in: Capsule())
        .offset(x: -5, y: -5)
    }
    .padding(.leading, 3)
    .padding(.top, 3)
  }
}

// MARK: - Add Text Note Sheet

private struct AddTextNoteSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var title: String = ""
  @State private var noteBody: String = ""
  let onAdd: (String, String) -> Void

  private var canSave: Bool {
    !noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Optional title (e.g. Trip Itinerary)", text: $title)
            .accessibilityIdentifier("note_title_field")
        } header: {
          Text("Title")
        }

        Section {
          TextField(
            "Enter a sentence, fact, or note to index…",
            text: $noteBody,
            axis: .vertical
          )
          .lineLimit(3...8)
          .accessibilityIdentifier("note_body_field")
        } header: {
          Text("Note Content")
        } footer: {
          Text("Text notes are embedded into the same 768d vector space as photos.")
        }
      }
      .navigationTitle("Add Text Note")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            dismiss()
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Index") {
            onAdd(title, noteBody)
            dismiss()
          }
          .fontWeight(.semibold)
          .disabled(!canSave)
          .accessibilityIdentifier("save_note_button")
        }
      }
    }
    .tint(MediaPipePalette.tealPrimary)
    .presentationDetents([.medium])
    .presentationDragIndicator(.visible)
  }
}

// MARK: - Indexed Library Sheet

private struct IndexedLibrarySheet: View {
  @Environment(\.dismiss) private var dismiss
  let viewModel: SemanticRetrieverViewModel

  var body: some View {
    NavigationStack {
      List {
        if viewModel.indexedRecords.isEmpty {
          ContentUnavailableView(
            "Index Empty",
            systemImage: "tray",
            description: Text("Add photos, notes, or the bundled sample library to search.")
          )
        } else {
          Section {
            ForEach(viewModel.indexedRecords) { record in
              HStack(spacing: 12) {
                if record.isImage,
                  let thumb = viewModel.thumbnail(for: record.recordId, imageData: record.imageData)
                {
                  Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                  ZStack {
                    MediaPipePalette.tealContainer
                    Image(systemName: "doc.text.fill")
                      .font(.subheadline.weight(.semibold))
                      .foregroundStyle(MediaPipePalette.tealPrimary)
                  }
                  .frame(width: 44, height: 44)
                  .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 2) {
                  Text(record.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                  if let preview = record.textPreview {
                    Text(preview)
                      .font(.caption)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }

                  Text("\(record.recordId) · \(record.sourceTag)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(role: .destructive) {
                  viewModel.triggerDeleteRecord(id: record.recordId)
                } label: {
                  Image(systemName: "minus.circle.fill")
                    .font(.body)
                    .foregroundStyle(MediaPipePalette.statusError)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isBusy)
                .accessibilityLabel("Remove \(record.displayTitle)")
              }
            }
          } header: {
            Text("\(viewModel.indexedCount) Indexed Records")
          }
        }
      }
      .navigationTitle("Indexed Library")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            dismiss()
          }
          .fontWeight(.semibold)
        }
      }
    }
    .tint(MediaPipePalette.tealPrimary)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }
}

// MARK: - Settings Sheet

private struct SemanticRetrieverSettingsSheet: View {
  @Bindable var viewModel: SemanticRetrieverViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Retrieval & Settings") {
      Section {
        Picker(
          "Max Results (Top K)",
          selection: Binding(
            get: { viewModel.topK },
            set: { viewModel.setTopK($0) }
          )
        ) {
          ForEach(SemanticRetrieverViewModel.topKOptions, id: \.self) { count in
            Text("\(count)").tag(count)
          }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("picker_top_k")

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Min Similarity")
            Spacer()
            Text(
              viewModel.minSimilarity <= 0.001
                ? "0.00 (All)"
                : String(format: "%.2f", viewModel.minSimilarity)
            )
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(MediaPipePalette.tealPrimary)
          }

          Slider(
            value: Binding(
              get: { viewModel.minSimilarity },
              set: { viewModel.setMinSimilarity($0) }
            ),
            in: SemanticRetrieverViewModel.minSimilarityRange,
            step: 0.05
          )
          .accessibilityIdentifier("slider_min_similarity")
        }
      } header: {
        Text("Search")
      } footer: {
        Text("Adjusting Top K or Min Similarity updates ranked results immediately without re-indexing.")
      }

      Section {
        Picker(
          "Accelerator",
          selection: Binding(
            get: { viewModel.selectedDelegate },
            set: { viewModel.selectDelegate($0) }
          )
        ) {
          ForEach(SemanticRetrieverDelegateOption.allCases) { delegate in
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
          "Both text and vision encoders run on the selected accelerator. Switching rebuilds the embedder and refreshes the index."
        )
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: SemanticRetrieverHelper.modelFullName)
        LabeledContent("Vector Store", value: "SQLite (\(SemanticRetrieverHelper.embeddingDimensions)d)")
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Indexed Records", value: "\(viewModel.indexedCount)")
        LabeledContent("Asset", value: SemanticRetrieverHelper.modelAssetFilename)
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
}

#Preview {
  SemanticRetrieverView()
}
