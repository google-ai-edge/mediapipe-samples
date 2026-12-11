#!/usr/bin/env python3
# Copyright 2026 The MediaPipe Authors.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Unit tests for detect_android_examples.py."""

from __future__ import annotations

import os
import sys
import unittest

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
sys.path.insert(0, SCRIPT_DIR)

import detect_android_examples as detect  # pylint: disable=wrong-import-position


class DetectAndroidExamplesTest(unittest.TestCase):
    def setUp(self):
        self.examples = [
            {"name": "face_detector", "slug": "face_detector", "path": "examples/face_detector/android"},
            {
                "name": "image_segmentation/category_mask",
                "slug": "image_segmentation-category_mask",
                "path": "examples/image_segmentation/android/category_mask",
            },
            {
                "name": "image_segmentation/confidence_mask",
                "slug": "image_segmentation-confidence_mask",
                "path": "examples/image_segmentation/android/confidence_mask",
            },
        ]

    def test_filters_to_only_changed_sample(self):
        matched = detect.filter_examples_by_changed_files(
            self.examples,
            ["examples/image_segmentation/android/category_mask/app/build.gradle.kts"],
        )
        self.assertEqual([e["name"] for e in matched], ["image_segmentation/category_mask"])

    def test_global_trigger_selects_all_samples(self):
        for path in (
            "android-common/ui/src/main/java/Theme.kt",
            ".github/workflows/android_pr.yml",
            ".github/scripts/stub_android_models.py",
        ):
            matched = detect.filter_examples_by_changed_files(self.examples, [path])
            self.assertEqual(len(matched), len(self.examples), path)

    def test_unrelated_files_select_nothing(self):
        matched = detect.filter_examples_by_changed_files(
            self.examples,
            [
                "android-validation/runner/CaseRunner.kt",
                ".github/scripts/release_validate/policy.py",
                "examples/face_detector/ios/FaceDetector/App.swift",
            ],
        )
        self.assertEqual(matched, [])

    def test_repo_discovery_finds_all_samples(self):
        found = detect.detect_android_examples(REPO_ROOT)
        names = {e["name"] for e in found}
        self.assertIn("face_detector", names)
        self.assertIn("image_segmentation/category_mask", names)
        self.assertIn("image_segmentation/confidence_mask", names)
        self.assertGreaterEqual(len(found), 23)


if __name__ == "__main__":
    unittest.main(verbosity=2)
