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

import Foundation
import MediaPipeSampleUI
import SwiftUI
import ValidationRunner

/// Drives the Semantic Retriever iOS sample through `SemanticRetrieverViewModel`.
@MainActor
public struct SemanticRetrieverAdapter: TaskAdapter {
  public init() {}

  public static func makeInteractiveView(locator: SampleModelLocator) -> AnyView {
    AnyView(
      SemanticRetrieverView(
        viewModel: SemanticRetrieverViewModel(
          locator: locator,
          autoIndexSampleLibraryOnLaunch: false
        )
      )
    )
  }

  public func run(case validationCase: ValidationCase, session: SampleSession) async throws
    -> [ValidationRun]
  {
    guard validationCase.modelId == "embeddinggemma2_text_vision_440m" else {
      throw RunnerError("The sample has no model \(validationCase.modelId).")
    }
    try session.usesModelAsset(SemanticRetrieverHelper.modelAssetFilename)

    let limit = try validationCase.options.int("limit")
    let minSimilarity = try validationCase.options.double("minSimilarity")
    let delegate: SemanticRetrieverDelegateOption
    switch validationCase.delegate {
    case "CPU": delegate = .cpu
    case "GPU": delegate = .gpu
    default:
      throw RunnerError("Unsupported delegate \(validationCase.delegate).")
    }

    let viewModel = SemanticRetrieverViewModel(
      delegate: delegate,
      topK: limit,
      minSimilarity: minSimilarity,
      locator: session.modelLocator,
      autoLoad: false,
      autoIndexSampleLibraryOnLaunch: false,
      autoSearchOnChanges: false
    )
    await session.present(SemanticRetrieverView(viewModel: viewModel))

    session.beforeDelegateSwitch()
    let loaded = await viewModel.configure(
      delegate: delegate,
      topK: limit,
      minSimilarity: minSimilarity
    )
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    if !loaded {
      throw RunnerError("SemanticRetrieverViewModel failed to load without an error message.")
    }
    try requireApplied("delegate", wanted: delegate, actual: viewModel.selectedDelegate)
    try requireApplied("limit", wanted: limit, actual: viewModel.topK)
    try requireApplied("minSimilarity", wanted: minSimilarity, actual: viewModel.minSimilarity)

    _ = await viewModel.clearIndex()
    if let error = viewModel.errorMessage {
      throw SampleError(error)
    }
    try requireApplied("indexedCount after clearIndex", wanted: 0, actual: viewModel.indexedCount)

    guard let indexSpec = validationCase.fixtureObject("index") else {
      throw RunnerError("Semantic retriever case has no 'index' fixture.")
    }
    let imageNames = (indexSpec["images"] as? [String]) ?? []
    let documents = (indexSpec["documents"] as? [String]) ?? []

    var expectedCount = 0
    for imageName in imageNames {
      let url = try session.inputFile(imageName)
      let ok = await viewModel.indexImage(id: imageName, url: url, displayTitle: imageName)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      if !ok {
        throw RunnerError("Failed to index image '\(imageName)'.")
      }
      expectedCount += 1
      try requireApplied(
        "indexedCount after \(imageName)",
        wanted: expectedCount,
        actual: viewModel.indexedCount
      )
    }

    for (idx, docText) in documents.enumerated() {
      let docId = "document \(idx + 1)"
      let ok = await viewModel.indexTextDocument(id: docId, text: docText, displayTitle: docId)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      if !ok {
        throw RunnerError("Failed to index \(docId).")
      }
      expectedCount += 1
      try requireApplied(
        "indexedCount after \(docId)",
        wanted: expectedCount,
        actual: viewModel.indexedCount
      )
    }

    var runs: [ValidationRun] = []
    for step in validationCase.steps {
      let query = try step.string("query")
      if query != query.trimmingCharacters(in: .whitespacesAndNewlines) {
        throw RunnerError("The sample trims queries, which would alter \"\(query)\".")
      }
      let result = await viewModel.search(query: query)
      if let error = viewModel.errorMessage {
        throw SampleError(error)
      }
      guard let result else {
        throw RunnerError("The sample finished \(step.key) with neither results nor an error.")
      }
      runs.append(
        ValidationRun(
          key: step.key,
          data: [
            "results": result.items.map { item -> [String: Any] in
              [
                "id": item.recordId,
                "score": item.score,
              ]
            }
          ]
        )
      )
    }
    return runs
  }
}
