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

@main
struct HolisticLandmarkerApp: App {
  @State private var viewModel = HolisticLandmarkerApp.makeViewModel()

  private static func makeViewModel() -> HolisticLandmarkerViewModel {
    let shouldAutoStart = !MediaPipePlatform.isRunningUnitTests
    return HolisticLandmarkerViewModel(
      autoLoad: shouldAutoStart,
      autoDetectOnInitialLoad: shouldAutoStart
    )
  }

  var body: some Scene {
    WindowGroup {
      HolisticLandmarkerView(viewModel: viewModel)
        .tint(MediaPipePalette.tealPrimary)
    }
    .mediaPipeSampleWindow(width: 540, height: 820)
  }
}
