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
import SwiftUI

/// Sleek SwiftUI screen for the MediaPipe Text-to-Speech sample app.
public struct TextToSpeechView: View {
  @State private var viewModel: TextToSpeechViewModel
  @State private var showSettings = false

  public init(viewModel: TextToSpeechViewModel = TextToSpeechViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          MediaPipeStatusStrip(
            status: viewModel.statusBadge,
            delegateLabel: viewModel.selectedDelegate.shortName,
            latencyMs: viewModel.result?.latencyMs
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

          MediaPipeChipBar(
            title: "Presets",
            items: TextToSpeechPreset.defaults,
            selectedID: viewModel.activePresetID,
            label: \.label,
            accessibilityID: { "preset_\($0.id)" },
            onSelect: { preset in
              dismissKeyboard()
              viewModel.applyPreset(preset)
            }
          )

          MediaPipeTextInputCard(
            label: "Text to Speak",
            placeholder: "Enter text to synthesize…",
            text: $viewModel.textToSynthesize,
            inputAccessibilityID: "tts_text_input",
            clearAccessibilityID: "tts_clear_text"
          )

          voiceSelectorRow

          actionControlsRow

          if let result = viewModel.result {
            AudioOutputCard(
              result: result,
              voiceLabel: viewModel.selectedVoice?.label ?? result.voiceId,
              isPlaying: viewModel.isPlaying,
              playbackProgress: viewModel.playbackProgress,
              canReplay: viewModel.canReplay,
              onReplay: { viewModel.replay() },
              onStop: { viewModel.stop() }
            )
            .transition(.scale(scale: 0.96).combined(with: .opacity))
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .animation(.snappy(duration: 0.28), value: viewModel.errorMessage != nil)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: viewModel.result)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .scrollDismissesKeyboard(.interactively)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Text to Speech",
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
        TextToSpeechSettingsSheet(viewModel: viewModel)
      }
    }
  }

  // MARK: - Voice & Language Selector

  private var voiceSelectorRow: some View {
    HStack(spacing: 10) {
      selectorMenuCard(
        title: "Language",
        systemImage: "globe",
        value: TextToSpeechVoice.languageDisplayName(for: viewModel.selectedLanguage),
        isDisabled: viewModel.isBusy || !viewModel.isReady || viewModel.availableLanguages.count <= 1,
        accessibilityID: "tts_language_picker"
      ) {
        ForEach(viewModel.availableLanguages, id: \.self) { locale in
          Button {
            viewModel.selectLanguage(locale)
          } label: {
            if locale == viewModel.selectedLanguage {
              Label(
                TextToSpeechVoice.languageDisplayName(for: locale),
                systemImage: "checkmark"
              )
            } else {
              Text(TextToSpeechVoice.languageDisplayName(for: locale))
            }
          }
        }
      }

      selectorMenuCard(
        title: "Voice",
        systemImage: "person.wave.2",
        value: viewModel.selectedVoice?.label ?? "Default",
        isDisabled: viewModel.isBusy || !viewModel.isReady || viewModel.filteredVoices.count <= 1,
        accessibilityID: "tts_voice_picker"
      ) {
        ForEach(viewModel.filteredVoices) { voice in
          Button {
            viewModel.selectVoice(voice.voiceId)
          } label: {
            if voice.voiceId == viewModel.selectedVoiceId {
              Label("\(voice.label) · \(voice.voiceId)", systemImage: "checkmark")
            } else {
              Text("\(voice.label) · \(voice.voiceId)")
            }
          }
        }
      }
    }
  }

  private func selectorMenuCard<MenuContent: View>(
    title: String,
    systemImage: String,
    value: String,
    isDisabled: Bool,
    accessibilityID: String,
    @ViewBuilder menuContent: () -> MenuContent
  ) -> some View {
    Menu {
      menuContent()
    } label: {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 4) {
          Image(systemName: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
          Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.4)
          Spacer(minLength: 2)
          if !isDisabled {
            Image(systemName: "chevron.up.chevron.down")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.tertiary)
          }
        }
        Text(value)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .truncationMode(.tail)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .mediaPipeCard(cornerRadius: 16)
    }
    .buttonStyle(.plain)
    .disabled(isDisabled)
    .accessibilityIdentifier(accessibilityID)
  }

  // MARK: - Action Controls

  @ViewBuilder
  private var actionControlsRow: some View {
    if viewModel.isSynthesizing || viewModel.isPlaying {
      Button {
        viewModel.stop()
      } label: {
        HStack(spacing: 8) {
          if viewModel.isSynthesizing {
            ProgressView()
              .controlSize(.small)
              .tint(.white)
          } else {
            Image(systemName: "stop.fill")
              .font(.headline.weight(.semibold))
          }
          Text(viewModel.isSynthesizing ? "Cancel Synthesis" : "Stop Playback")
            .font(.headline.weight(.semibold))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 48)
        .background(
          RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(MediaPipePalette.statusError)
        )
        .shadow(color: MediaPipePalette.statusError.opacity(0.24), radius: 8, x: 0, y: 3)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("tts_stop_button")
    } else {
      HStack(spacing: 10) {
        MediaPipePrimaryButton(
          title: "Speak",
          busyTitle: "Loading…",
          systemImage: "waveform",
          isBusy: viewModel.isModelLoading,
          isEnabled: viewModel.canSynthesize
        ) {
          dismissKeyboard()
          viewModel.triggerSpeak()
        }
        .accessibilityIdentifier("tts_speak_button")

        Button {
          dismissKeyboard()
          viewModel.triggerStream()
        } label: {
          HStack(spacing: 7) {
            Image(systemName: "dot.radiowaves.left.and.right")
              .font(.headline.weight(.semibold))
            Text("Stream")
              .font(.headline.weight(.semibold))
          }
          .foregroundStyle(
            viewModel.canSynthesize ? MediaPipePalette.onTealContainer : Color.secondary
          )
          .frame(maxWidth: .infinity)
          .frame(minHeight: 48)
          .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
              .fill(
                viewModel.canSynthesize
                  ? MediaPipePalette.tealContainer
                  : MediaPipePalette.recessedSurface
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
              .strokeBorder(
                viewModel.canSynthesize
                  ? MediaPipePalette.tealPrimary.opacity(0.32)
                  : MediaPipePalette.cardStroke,
                lineWidth: 1
              )
          )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canSynthesize)
        .accessibilityIdentifier("tts_stream_button")
      }
    }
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

// MARK: - Hero Audio Output Card

private struct AudioOutputCard: View {
  let result: TextToSpeechSynthesisResult
  let voiceLabel: String
  let isPlaying: Bool
  let playbackProgress: Double
  let canReplay: Bool
  let onReplay: () -> Void
  let onStop: () -> Void

  @State private var showTimestamps = false

  private var modeLabel: String {
    if result.isStreaming {
      return "Stream · \(result.chunkCount) \(result.chunkCount == 1 ? "chunk" : "chunks")"
    }
    return "Unary"
  }

  private var formattedSampleRate: String {
    if result.sampleRateHz % 1_000 == 0 {
      return "\(result.sampleRateHz / 1_000) kHz"
    }
    return String(format: "%.1f kHz", Double(result.sampleRateHz) / 1_000.0)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(alignment: .center, spacing: 8) {
        Text("Synthesized Audio")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)

        Text(modeLabel)
          .font(.caption2.weight(.semibold))
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(MediaPipePalette.tealContainer, in: Capsule())

        Spacer(minLength: 4)

        Button {
          if isPlaying {
            onStop()
          } else {
            onReplay()
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
              .font(.caption.weight(.bold))
            Text(isPlaying ? "Stop" : "Replay")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(isPlaying ? .white : MediaPipePalette.tealPrimary)
          .padding(.horizontal, 11)
          .padding(.vertical, 6)
          .background(
            Capsule()
              .fill(isPlaying ? MediaPipePalette.statusError : MediaPipePalette.tealContainer.opacity(0.7))
          )
        }
        .buttonStyle(.plain)
        .disabled(!isPlaying && !canReplay)
        .accessibilityIdentifier("tts_replay_button")
      }

      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(String(format: "%.2fs", result.durationSec))
          .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
          .foregroundStyle(MediaPipePalette.tealPrimary)
          .contentTransition(.numericText())
          .accessibilityIdentifier("tts_duration_value")

        Text("\(formattedSampleRate) · \(result.samples.count.formatted()) samples")
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Spacer(minLength: 0)
      }

      WaveformBarView(
        bins: result.waveformBins,
        progress: isPlaying ? playbackProgress : 1.0,
        isPlaying: isPlaying
      )
      .frame(height: 52)
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(MediaPipePalette.recessedSurface)
      )
      .accessibilityLabel("Synthesized speech waveform")

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "RTF",
          value: String(format: "%.2fx", result.rtf),
          systemImage: "gauge.with.dots.needle.67percent"
        )
        .accessibilityIdentifier("metric_rtf")

        if let ttfaMs = result.ttfaMs {
          MediaPipeMetricTile(
            label: "TTFA",
            value: String(format: "%.0f ms", ttfaMs),
            systemImage: "timer"
          )
          .accessibilityIdentifier("metric_ttfa")
        } else {
          MediaPipeMetricTile(
            label: "Latency",
            value: String(format: "%.0f ms", result.latencyMs),
            systemImage: "bolt.fill"
          )
          .accessibilityIdentifier("metric_latency")
        }

        MediaPipeMetricTile(
          label: "Rate",
          value: formattedSampleRate,
          systemImage: "waveform.path"
        )
        .accessibilityIdentifier("metric_sample_rate")
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "RMS",
          value: String(format: "%.3f", result.rms),
          systemImage: "speaker.wave.2.fill"
        )
        .accessibilityIdentifier("metric_rms")

        MediaPipeMetricTile(
          label: "Peak",
          value: String(format: "%.2f", result.peak),
          systemImage: "chart.bar.fill"
        )
        .accessibilityIdentifier("metric_peak")

        MediaPipeMetricTile(
          label: result.isStreaming
            ? "Chunks"
            : (result.wordTimestamps.isEmpty ? "Pieces" : "Words"),
          value: result.isStreaming
            ? "\(result.chunkCount)"
            : (result.wordTimestamps.isEmpty ? "1 piece" : "\(result.wordTimestamps.count)"),
          systemImage: (result.isStreaming || result.wordTimestamps.isEmpty)
            ? "square.stack.3d.up.fill"
            : "text.word.spacing"
        )
        .accessibilityIdentifier("metric_chunks_or_words")
      }

      if !result.wordTimestamps.isEmpty {
        DisclosureGroup(
          isExpanded: $showTimestamps,
          content: {
            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: 112), spacing: 6)],
              alignment: .leading,
              spacing: 6
            ) {
              ForEach(result.wordTimestamps) { stamp in
                HStack(spacing: 4) {
                  Text(stamp.word)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                  Spacer(minLength: 2)
                  Text(String(format: "%.2fs", stamp.startSec))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(MediaPipePalette.recessedSurface)
                )
              }
            }
            .padding(.top, 6)
          },
          label: {
            Text("Word Timestamps (\(result.wordTimestamps.count))")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
          }
        )
        .tint(MediaPipePalette.tealPrimary)
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 22)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("tts_result_card")
  }
}

private struct WaveformBarView: View {
  let bins: [Float]
  let progress: Double
  let isPlaying: Bool

  var body: some View {
    GeometryReader { geometry in
      let count = max(bins.count, 1)
      let spacing: CGFloat = 3
      let totalSpacing = spacing * CGFloat(max(count - 1, 0))
      let barWidth = max(2.5, (geometry.size.width - totalSpacing) / CGFloat(count))
      let activeIndex = Int((progress * Double(count)).rounded(.up))

      HStack(alignment: .center, spacing: spacing) {
        ForEach(Array(bins.enumerated()), id: \.offset) { index, level in
          let isActive = !isPlaying || index < activeIndex
          let barHeight = max(5, CGFloat(level) * geometry.size.height)
          Capsule(style: .continuous)
            .fill(
              isActive
                ? AnyShapeStyle(MediaPipePalette.brandGradient)
                : AnyShapeStyle(MediaPipePalette.tealPrimary.opacity(0.24))
            )
            .frame(width: barWidth, height: barHeight)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
  }
}

// MARK: - Settings Sheet

private struct TextToSpeechSettingsSheet: View {
  @Bindable var viewModel: TextToSpeechViewModel
  @State private var draftRate: Float

  init(viewModel: TextToSpeechViewModel) {
    self.viewModel = viewModel
    _draftRate = State(initialValue: viewModel.speakingRate)
  }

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
          ForEach(TextToSpeechModelOption.allCases) { model in
            Text(model.fullName).tag(model)
          }
        }
        .disabled(viewModel.isBusy)
        .accessibilityIdentifier("picker_model")
      } header: {
        Text("Model")
      } footer: {
        Text(viewModel.selectedModel.summary)
      }

      if viewModel.availableUiDelegates.count > 1 {
        Section {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(viewModel.availableUiDelegates) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .pickerStyle(.segmented)
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("picker_delegate")
        } header: {
          Text("Hardware Acceleration")
        }
      }

      Section("Speech") {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Speaking Rate")
            Spacer()
            Text(String(format: "%.2fx", draftRate))
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          Slider(
            value: $draftRate,
            in: TextToSpeechViewModel.minSpeakingRate...TextToSpeechViewModel.maxSpeakingRate,
            step: 0.05
          ) { editing in
            if !editing {
              viewModel.setSpeakingRate(draftRate)
            }
          }
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("slider_speaking_rate")
        }
        .onChange(of: viewModel.speakingRate) { _, newValue in
          draftRate = newValue
        }
      }

      Section("Diagnostics") {
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Voices", value: "\(viewModel.availableVoices.count)")
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.1f ms", loadMs))
        }
        if let result = viewModel.result {
          LabeledContent("Last Latency", value: String(format: "%.0f ms", result.latencyMs))
          LabeledContent("Last Sample Rate", value: "\(result.sampleRateHz) Hz")
        }
      }
    }
  }
}

#Preview {
  TextToSpeechView()
}
