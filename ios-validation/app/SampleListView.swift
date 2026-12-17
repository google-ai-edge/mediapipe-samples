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
import ValidationRunner

/// Lists the samples this validation app was built with. Each entry opens the real SwiftUI view
/// of that sample, as its own app starts with. Automated release validation bypasses this screen.
struct SampleListView: View {
  let registrations: [SampleRegistration]
  let modelLocator: SampleModelLocator

  @State private var versions: [String: String] = CaseRunner.readSamplesMetadata().versions
  #if os(macOS)
  @State private var selectedTask: String?
  #endif

  var body: some View {
    #if os(macOS)
    NavigationSplitView {
      List(selection: $selectedTask) {
        Section {
          Text(
            "Every Apple sample of the validation spec, compiled in place. Select any sample to inspect it interactively."
          )
          .font(.subheadline)
          .foregroundStyle(.secondary)
        }

        Section("Samples (\(registrations.count))") {
          ForEach(registrations, id: \.info.task) { registration in
            SampleRowView(info: registration.info)
              .tag(registration.info.task)
          }
        }

        if !versions.isEmpty {
          VersionsSection(versions: versions)
        }
      }
      .navigationTitle("MediaPipe Validation")
      .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 380)
    } detail: {
      if let selectedTask,
        let registration = registrations.first(where: { $0.info.task == selectedTask })
      {
        registration.makeInteractiveView(modelLocator)
          .id(registration.info.task)
          .navigationTitle(registration.info.heading)
      } else {
        ContentUnavailableView(
          "Select a Sample",
          systemImage: "square.grid.2x2",
          description: Text("Choose a MediaPipe sample from the sidebar to inspect it interactively.")
        )
      }
    }
    #else
    NavigationStack {
      List {
        Section {
          Text(
            "Every iOS sample of the validation spec, compiled in place. Tap any sample to inspect it interactively."
          )
          .font(.subheadline)
          .foregroundStyle(.secondary)
        }

        Section("Samples (\(registrations.count))") {
          ForEach(registrations, id: \.info.task) { registration in
            NavigationLink {
              registration.makeInteractiveView(modelLocator)
                .navigationTitle(registration.info.heading)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
            } label: {
              SampleRowView(info: registration.info)
            }
          }
        }

        if !versions.isEmpty {
          VersionsSection(versions: versions)
        }
      }
      .navigationTitle("MediaPipe Validation")
    }
    #endif
  }
}

private struct SampleRowView: View {
  let info: SampleInfo

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(info.domain.uppercased())
        .font(.caption2.weight(.semibold))
        .foregroundStyle(MediaPipePalette.tealPrimary)
      Text(info.heading)
        .font(.headline)
      Text(info.path)
        .font(.caption.monospaced())
        .foregroundStyle(.secondary)
    }
    .padding(.vertical, 2)
  }
}

private struct VersionsSection: View {
  let versions: [String: String]

  var body: some View {
    Section("MediaPipe Under Test") {
      ForEach(versions.keys.sorted(), id: \.self) { key in
        HStack {
          Text(key)
            .font(.caption.monospaced())
          Spacer()
          Text(versions[key] ?? "")
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
        }
      }
    }
  }
}
