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

/// Sleek SwiftUI screen for the MediaPipe Decision Maker sample app.
public struct DecisionMakerView: View {
  @State private var viewModel: DecisionMakerViewModel
  @State private var showSettings = false
  @State private var isChoiceEditorExpanded = false
  @State private var isScoreEditorExpanded = false

  public init(viewModel: DecisionMakerViewModel = DecisionMakerViewModel()) {
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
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

          modePicker

          MediaPipeChipBar(
            title: "Scenario",
            items: DecisionScenarioPreset.defaults,
            selectedID: viewModel.selectedPreset.id,
            label: \.label,
            accessibilityID: { "scenario_\($0.id)" },
            onSelect: { preset in
              dismissKeyboard()
              viewModel.applyPreset(preset)
            }
          )

          MediaPipeChipBar(
            title: "Sample Inputs",
            items: viewModel.selectedPreset.samples,
            selectedID: viewModel.activeSampleID,
            label: \.label,
            accessibilityID: { "sample_\($0.id)" },
            onSelect: { sample in
              dismissKeyboard()
              viewModel.selectSamplePrompt(sample)
            }
          )

          MediaPipeTextInputCard(
            label: "Input Text",
            placeholder: "Enter a ticket, message, or prompt to evaluate…",
            text: $viewModel.inputText,
            inputAccessibilityID: "input_text",
            clearAccessibilityID: "clear_input_text"
          )
          .onSubmit {
            dismissKeyboard()
            viewModel.triggerEvaluate()
          }

          modeSpecificEditor

          MediaPipePrimaryButton(
            title: viewModel.selectedMode.buttonTitle,
            busyTitle: viewModel.isModelLoading ? "Loading Model…" : "Evaluating…",
            systemImage: "sparkles",
            isBusy: viewModel.isBusy,
            isEnabled: viewModel.canEvaluate
          ) {
            dismissKeyboard()
            viewModel.triggerEvaluate()
          }
          .accessibilityIdentifier("evaluate_button")

          if let result = viewModel.result {
            VerdictsSection(
              result: result,
              evaluationSummary: viewModel.evaluationSummaryLabel,
              modelName: viewModel.selectedModel.displayName
            )
            .transition(.scale(scale: 0.97).combined(with: .opacity))
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 22)
        .animation(.snappy(duration: 0.25), value: viewModel.errorMessage != nil)
        .animation(.snappy(duration: 0.25), value: viewModel.selectedMode)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: viewModel.result)
      }
      .background(MediaPipePalette.canvasBackground.ignoresSafeArea())
      .scrollDismissesKeyboard(.interactively)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          MediaPipeNavigationTitle(
            title: "Decision Maker",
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
        DecisionMakerSettingsSheet(viewModel: viewModel)
      }
    }
  }

  private var modePicker: some View {
    Picker(
      "Evaluation Mode",
      selection: Binding(
        get: { viewModel.selectedMode },
        set: { mode in
          dismissKeyboard()
          viewModel.selectMode(mode)
        }
      )
    ) {
      ForEach(DecisionMode.allCases) { mode in
        Text(mode.label).tag(mode)
      }
    }
    .pickerStyle(.segmented)
    .accessibilityIdentifier("mode_picker")
  }

  @ViewBuilder
  private var modeSpecificEditor: some View {
    switch viewModel.selectedMode {
    case .triage:
      EmptyView()

    case .boolean:
      VStack(alignment: .leading, spacing: 10) {
        MediaPipeTextInputCard(
          label: "Condition",
          placeholder: "Describe the yes/no condition to check…",
          text: $viewModel.booleanSpec.condition,
          inputAccessibilityID: "boolean_condition_input",
          clearAccessibilityID: "clear_boolean_condition"
        )
        .onSubmit {
          dismissKeyboard()
          viewModel.triggerEvaluate()
        }

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Decision Threshold")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(MediaPipePalette.tealPrimary)
            Spacer()
            Text(String(format: "%.2f", viewModel.booleanSpec.threshold))
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(.primary)
              .accessibilityIdentifier("threshold_value")
          }

          Slider(
            value: $viewModel.booleanSpec.threshold,
            in: 0.05...0.95,
            step: 0.05
          ) {
            Text("Threshold")
          } onEditingChanged: { editing in
            if !editing {
              viewModel.commitThresholdChange()
            }
          }
          .tint(MediaPipePalette.tealPrimary)
          .accessibilityIdentifier("threshold_slider")
        }
        .padding(12)
        .mediaPipeCard(cornerRadius: 18)
      }

    case .choice:
      DisclosureGroup(isExpanded: $isChoiceEditorExpanded) {
        VStack(alignment: .leading, spacing: 8) {
          ForEach($viewModel.choiceSpec.items) { $item in
            HStack(alignment: .top, spacing: 8) {
              VStack(alignment: .leading, spacing: 4) {
                TextField("Category key", text: $item.key)
                  .font(.subheadline.weight(.semibold))
                TextField("Description", text: $item.description, axis: .vertical)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1...3)
              }
              if viewModel.choiceSpec.items.count > 2 {
                Button {
                  viewModel.removeChoiceOption(id: item.id)
                } label: {
                  Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(item.key)")
              }
            }
            .padding(10)
            .background(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MediaPipePalette.recessedSurface)
            )
          }

          Button {
            viewModel.addChoiceOption()
          } label: {
            Label("Add Option", systemImage: "plus.circle.fill")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("add_choice_option_button")
        }
        .padding(.top, 8)
      } label: {
        HStack {
          Text("Choices (\(viewModel.choiceSpec.items.count))")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
          Spacer()
          Text(viewModel.choiceSpec.items.map { formatIdentifier($0.key) }.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .padding(12)
      .mediaPipeCard(cornerRadius: 18)

    case .score:
      DisclosureGroup(isExpanded: $isScoreEditorExpanded) {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(Array($viewModel.scoreSpec.levels.enumerated()), id: \.element.id) { idx, $level in
            HStack(alignment: .top, spacing: 8) {
              Text("\(idx)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(MediaPipePalette.onTealContainer)
                .frame(width: 24, height: 24)
                .background(MediaPipePalette.tealContainer, in: Circle())

              VStack(alignment: .leading, spacing: 4) {
                TextField("Level label", text: $level.label)
                  .font(.subheadline.weight(.semibold))
                TextField("Rubric description", text: $level.rubricText, axis: .vertical)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1...3)
              }

              if viewModel.scoreSpec.levels.count > 2 {
                Button {
                  viewModel.removeScoreLevel(id: level.id)
                } label: {
                  Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove level \(idx)")
              }
            }
            .padding(10)
            .background(
              RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MediaPipePalette.recessedSurface)
            )
          }

          Button {
            viewModel.addScoreLevel()
          } label: {
            Label("Add Rubric Level", systemImage: "plus.circle.fill")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(MediaPipePalette.tealPrimary)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("add_score_level_button")
        }
        .padding(.top, 8)
      } label: {
        HStack {
          Text("Rubric Scale (0–\(max(1, viewModel.scoreSpec.levels.count - 1)))")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MediaPipePalette.tealPrimary)
          Spacer()
          Text("\(viewModel.scoreSpec.levels.count) levels")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .padding(12)
      .mediaPipeCard(cornerRadius: 18)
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

// MARK: - Verdicts Section & Cards

private struct VerdictsSection: View {
  let result: DecisionEvaluationResult
  let evaluationSummary: String
  let modelName: String

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(result.outcomes) { outcome in
        switch outcome {
        case .boolean(let booleanOutcome):
          BooleanVerdictCard(outcome: booleanOutcome)
        case .choice(let choiceOutcome):
          ChoiceVerdictCard(outcome: choiceOutcome)
        case .score(let scoreOutcome):
          ScoreVerdictCard(outcome: scoreOutcome)
        }
      }

      HStack(spacing: 8) {
        MediaPipeMetricTile(
          label: "Latency",
          value: String(format: "%.0f ms", result.inferenceTimeMs),
          systemImage: "bolt.fill"
        )
        .accessibilityIdentifier("metric_inference_time")

        MediaPipeMetricTile(
          label: "Mode",
          value: evaluationSummary,
          systemImage: "checklist"
        )
        .accessibilityIdentifier("metric_mode")

        MediaPipeMetricTile(
          label: "Model",
          value: modelName,
          systemImage: "cube.fill"
        )
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("verdicts_section")
  }
}

private struct BooleanVerdictCard: View {
  let outcome: BooleanDecisionOutcome

  private var accentColor: Color {
    if outcome.value {
      return outcome.trueIsAlert ? MediaPipePalette.statusError : MediaPipePalette.statusPositive
    }
    return outcome.trueIsAlert ? MediaPipePalette.statusPositive : MediaPipePalette.tealPrimary
  }

  private var statusIcon: String {
    if outcome.value {
      return outcome.trueIsAlert ? "exclamationmark.triangle.fill" : "checkmark.seal.fill"
    }
    return outcome.trueIsAlert ? "checkmark.shield.fill" : "minus.circle.fill"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 8) {
        Label(outcome.title, systemImage: "switch.2")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .textCase(.uppercase)
          .tracking(0.4)

        Spacer()

        HStack(spacing: 5) {
          Image(systemName: statusIcon)
            .font(.caption2.weight(.semibold))
          Text(outcome.value ? "TRUE" : "FALSE")
            .font(.caption2.weight(.bold))
        }
        .foregroundStyle(accentColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(accentColor.opacity(0.14), in: Capsule())
      }

      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(outcome.verdictLabel)
          .font(.title2.weight(.bold))
          .foregroundStyle(accentColor)
          .accessibilityIdentifier("boolean_verdict_\(outcome.questionId)")

        Spacer()

        Text(String(format: "%.1f%%", outcome.winningProbability * 100.0))
          .font(.title3.weight(.bold).monospacedDigit())
          .foregroundStyle(.primary)
          .contentTransition(.numericText())
      }

      ProbabilityMeterBar(
        leftLabel: "P(True)",
        rightLabel: String(format: "%.1f%%  ·  Threshold %.0f%%", outcome.probabilityTrue * 100.0, outcome.threshold * 100.0),
        fraction: outcome.probabilityTrue,
        tint: accentColor
      )
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card_boolean_\(outcome.questionId)")
  }
}

private struct ChoiceVerdictCard: View {
  let outcome: ChoiceDecisionOutcome

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 8) {
        Label(outcome.title, systemImage: "tag.fill")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .textCase(.uppercase)
          .tracking(0.4)

        Spacer()

        Text(String(format: "%.1f%% confidence", outcome.topProbability * 100.0))
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(MediaPipePalette.onTealContainer)
          .padding(.horizontal, 9)
          .padding(.vertical, 3.5)
          .background(MediaPipePalette.tealContainer, in: Capsule())
      }

      Text(formatIdentifier(outcome.selectedKey))
        .font(.title2.weight(.bold))
        .foregroundStyle(MediaPipePalette.tealPrimary)
        .accessibilityIdentifier("choice_verdict_\(outcome.questionId)")

      VStack(spacing: 6) {
        ForEach(outcome.rankedBars) { bar in
          VStack(spacing: 3) {
            HStack {
              Text(formatIdentifier(bar.label))
                .font(.caption.weight(bar.isHighlighted ? .semibold : .regular))
                .foregroundStyle(bar.isHighlighted ? .primary : .secondary)
                .lineLimit(1)

              Spacer()

              Text(String(format: "%.1f%%", bar.probability * 100.0))
                .font(.caption.weight(bar.isHighlighted ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(bar.isHighlighted ? MediaPipePalette.tealPrimary : .secondary)
                .contentTransition(.numericText())
            }

            GeometryReader { geometry in
              ZStack(alignment: .leading) {
                Capsule()
                  .fill(MediaPipePalette.recessedSurface)

                Capsule()
                  .fill(
                    bar.isHighlighted
                      ? AnyShapeStyle(MediaPipePalette.brandGradient)
                      : AnyShapeStyle(Color.secondary.opacity(0.32))
                  )
                  .frame(width: max(4, geometry.size.width * CGFloat(bar.probability)))
              }
            }
            .frame(height: 7)
          }
        }
      }
    }
    .padding(12)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card_choice_\(outcome.questionId)")
  }
}

private struct ScoreVerdictCard: View {
  let outcome: ScoreDecisionOutcome

  private var meterTint: Color {
    if outcome.normalizedScore >= 0.72 {
      return MediaPipePalette.statusError
    } else if outcome.normalizedScore >= 0.42 {
      return MediaPipePalette.statusModerate
    }
    return MediaPipePalette.tealPrimary
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        Label(outcome.title, systemImage: "gauge.with.dots.needle.67percent")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .textCase(.uppercase)
          .tracking(0.4)

        Spacer()

        if let best = outcome.mostLikelyLevelLabel {
          Text(best)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(meterTint)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(meterTint.opacity(0.14), in: Capsule())
        }
      }

      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(String(format: "%.2f", outcome.expectedScore))
          .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
          .foregroundStyle(meterTint)
          .contentTransition(.numericText())
          .accessibilityIdentifier("score_verdict_\(outcome.questionId)")

        Text(String(format: "/ %.0f", outcome.scaleMax))
          .font(.subheadline.weight(.semibold).monospacedDigit())
          .foregroundStyle(.secondary)

        Spacer()

        Text(String(format: "%.0f%% peak", (outcome.probabilities.max() ?? outcome.confidence) * 100.0))
          .font(.caption.weight(.medium).monospacedDigit())
          .foregroundStyle(.secondary)
      }

      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(MediaPipePalette.recessedSurface)

          Capsule()
            .fill(meterTint)
            .frame(width: max(8, geometry.size.width * CGFloat(outcome.normalizedScore)))
        }
      }
      .frame(height: 9)

      VStack(spacing: 6) {
        ForEach(outcome.levelBars) { bar in
          HStack(spacing: 8) {
            Text(bar.label)
              .font(.caption2.weight(bar.isHighlighted ? .semibold : .regular))
              .foregroundStyle(bar.isHighlighted ? .primary : .secondary)
              .frame(width: 108, alignment: .leading)
              .lineLimit(1)

            GeometryReader { geometry in
              ZStack(alignment: .leading) {
                Capsule()
                  .fill(MediaPipePalette.recessedSurface)
                Capsule()
                  .fill(bar.isHighlighted ? meterTint : Color.secondary.opacity(0.32))
                  .frame(width: max(3, geometry.size.width * CGFloat(bar.probability)))
              }
            }
            .frame(height: 6)

            Text(String(format: "%.0f%%", bar.probability * 100.0))
              .font(.caption2.weight(bar.isHighlighted ? .semibold : .regular).monospacedDigit())
              .foregroundStyle(bar.isHighlighted ? meterTint : .secondary)
              .frame(width: 34, alignment: .trailing)
          }
        }
      }
    }
    .padding(14)
    .mediaPipeCard(cornerRadius: 20)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card_score_\(outcome.questionId)")
  }
}

private struct ProbabilityMeterBar: View {
  let leftLabel: String
  let rightLabel: String
  let fraction: Double
  let tint: Color

  var body: some View {
    VStack(spacing: 4) {
      HStack {
        Text(leftLabel)
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
        Spacer()
        Text(rightLabel)
          .font(.caption.weight(.medium).monospacedDigit())
          .foregroundStyle(.secondary)
      }
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(MediaPipePalette.recessedSurface)
          Capsule()
            .fill(tint)
            .frame(width: max(4, geometry.size.width * CGFloat(min(max(fraction, 0.0), 1.0))))
        }
      }
      .frame(height: 7)
    }
  }
}

// MARK: - Settings Sheet

private struct DecisionMakerSettingsSheet: View {
  @Bindable var viewModel: DecisionMakerViewModel

  var body: some View {
    MediaPipeSettingsSheet(title: "Engine & Settings") {
      Section {
        Toggle(
          isOn: Binding(
            get: { viewModel.useSchemaPass },
            set: { viewModel.setUseSchemaPass($0) }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Single-Pass Schema Triage")
            Text("Evaluate all triage questions in one evaluateJson forward pass.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .disabled(viewModel.isBusy)
        .accessibilityIdentifier("switch_schema_pass")

        if DecisionMakerViewModel.uiSelectableDelegates.count > 1 {
          Picker(
            "Accelerator",
            selection: Binding(
              get: { viewModel.selectedDelegate },
              set: { viewModel.selectDelegate($0) }
            )
          ) {
            ForEach(DecisionMakerViewModel.uiSelectableDelegates) { delegate in
              Text(delegate.displayName).tag(delegate)
            }
          }
          .disabled(viewModel.isBusy)
          .accessibilityIdentifier("picker_delegate")
        }
      } header: {
        Text("Evaluation")
      } footer: {
        Text(viewModel.selectedModel.summary)
      }

      Section("Active Scenario Schema") {
        DisclosureGroup("Edit Questions & Rubric") {
          VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
              Text("Boolean Condition (\(viewModel.booleanSpec.id))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
              TextField(
                "Condition",
                text: $viewModel.booleanSpec.condition,
                axis: .vertical
              )
              .font(.footnote)
              .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
              Text("Choice Instructions (\(viewModel.choiceSpec.id))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
              TextField(
                "Optional instructions",
                text: $viewModel.choiceSpec.instructions,
                axis: .vertical
              )
              .font(.footnote)
              .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
              Text("Score Instructions (\(viewModel.scoreSpec.id))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
              TextField(
                "Optional instructions",
                text: $viewModel.scoreSpec.instructions,
                axis: .vertical
              )
              .font(.footnote)
              .textFieldStyle(.roundedBorder)
            }

            HStack {
              Button("Prewarm Schema") {
                viewModel.triggerPrewarm()
              }
              .disabled(!viewModel.isReady || viewModel.isBusy)
              .accessibilityIdentifier("prewarm_schema_button")

              Spacer()

              Button("Reset Defaults", role: .destructive) {
                viewModel.resetCurrentScenarioSchema()
              }
              .disabled(viewModel.isBusy)
              .accessibilityIdentifier("reset_schema_button")
            }
            .font(.footnote.weight(.semibold))
          }
          .padding(.vertical, 4)
        }

        if let rawJson = viewModel.result?.rawJsonResponse {
          DisclosureGroup("Raw Schema Response JSON") {
            Text(rawJson)
              .font(.system(.caption2, design: .monospaced))
              .textSelection(.enabled)
          }
        }
      }

      Section("Diagnostics") {
        LabeledContent("Model", value: viewModel.selectedModel.fullName)
        LabeledContent("Accelerator", value: viewModel.selectedDelegate.displayName)
        LabeledContent("Asset", value: viewModel.selectedModel.assetFilename)
        LabeledContent("Context Window", value: "\(viewModel.maxNumTokens) tokens")
        if let loadMs = viewModel.modelLoadTimeMs {
          LabeledContent("Model Load", value: String(format: "%.1f ms", loadMs))
        }
        if let prewarmMs = viewModel.prewarmTimeMs {
          LabeledContent("Schema Prewarm", value: String(format: "%.1f ms", prewarmMs))
        }
      }
    }
  }
}

private func formatIdentifier(_ raw: String) -> String {
  raw
    .replacingOccurrences(of: "_", with: " ")
    .split(separator: " ")
    .map { word in
      let str = String(word)
      if str.uppercased() == str && str.count <= 4 {
        return str
      }
      return str.prefix(1).uppercased() + str.dropFirst()
    }
    .joined(separator: " ")
}

#Preview {
  DecisionMakerView()
}
