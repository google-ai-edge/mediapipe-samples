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

  var body: some View {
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
                .navigationBarTitleDisplayMode(.inline)
            } label: {
              VStack(alignment: .leading, spacing: 3) {
                Text(registration.info.domain.uppercased())
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(MediaPipePalette.tealPrimary)
                Text(registration.info.heading)
                  .font(.headline)
                Text(registration.info.path)
                  .font(.caption.monospaced())
                  .foregroundStyle(.secondary)
              }
              .padding(.vertical, 2)
            }
          }
        }

        if !versions.isEmpty {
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
      .navigationTitle("MediaPipe Validation")
    }
  }
}
