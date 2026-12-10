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

"""Unit tests for bump_mediapipe_version.py."""

from __future__ import annotations

import contextlib
import io
import os
import sys
import tempfile
import unittest
import urllib.error
from unittest import mock

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
sys.path.insert(0, SCRIPT_DIR)

import bump_mediapipe_version as bump  # pylint: disable=wrong-import-position


def _metadata_xml(*versions: str) -> str:
    items = "\n".join(f"      <version>{v}</version>" for v in versions)
    return (
        "<?xml version='1.0' encoding='UTF-8'?>\n"
        "<metadata>\n"
        "  <groupId>com.google.mediapipe</groupId>\n"
        "  <artifactId>tasks-vision</artifactId>\n"
        "  <versioning>\n"
        "    <versions>\n"
        f"{items}\n"
        "    </versions>\n"
        "  </versioning>\n"
        "</metadata>\n"
    )


class GMavenMetadataTest(unittest.TestCase):
    def test_is_stable_version_and_sort_key(self):
        self.assertTrue(bump.is_stable_version("1.3.0"))
        self.assertTrue(bump.is_stable_version("0.10.26.1"))
        self.assertFalse(bump.is_stable_version("1.3.1-rc1"))
        self.assertFalse(bump.is_stable_version("0.1.0-alpha-12"))
        self.assertFalse(bump.is_stable_version("1.4.0-beta01"))
        self.assertFalse(bump.is_stable_version(""))
        self.assertFalse(bump.is_stable_version("latest"))

        versions = ["0.20230731", "1.9.0", "1.10.0", "0.10.26", "0.10.26.1", "1.3.0"]
        self.assertEqual(
            sorted(versions, key=bump.version_sort_key),
            ["0.10.26", "0.10.26.1", "0.20230731", "1.3.0", "1.9.0", "1.10.0"],
        )

    def test_resolve_latest_stable_ignores_prereleases(self):
        xml = _metadata_xml(
            "0.1.0-alpha-1",
            "0.10.26",
            "0.20230731",
            "1.2.3",
            "1.3.0",
            "1.3.1-rc1",
            "1.10.0",
            "2.0.0-alpha01",
        )
        seen_urls = []

        def fake_fetch(url: str) -> str:
            seen_urls.append(url)
            return xml

        latest = bump.resolve_latest_stable_version(fetcher=fake_fetch)
        self.assertEqual(latest, "1.10.0")
        self.assertEqual(
            seen_urls,
            ["https://dl.google.com/dl/android/maven2/com/google/mediapipe/tasks-vision/maven-metadata.xml"],
        )

    def test_resolve_latest_stable_raises_when_only_prereleases(self):
        xml = _metadata_xml("0.1.0-alpha-1", "1.3.0-rc1")
        with self.assertRaises(ValueError):
            bump.resolve_latest_stable_version(fetcher=lambda _url: xml)

    def test_verify_gmaven_artifacts_all_live(self):
        xml_by_artifact = {
            "tasks-vision": _metadata_xml("1.3.0", "1.3.1"),
            "tasks-audio": _metadata_xml("1.3.0", "1.3.1"),
        }

        def fake_fetch(url: str) -> str:
            for artifact, body in xml_by_artifact.items():
                if f"/{artifact}/maven-metadata.xml" in url:
                    return body
            raise urllib.error.URLError("not found")

        missing = bump.verify_gmaven_artifacts(
            "1.3.1",
            ["tasks-vision", "tasks-audio"],
            fetcher=fake_fetch,
            head_checker=lambda _url: False,
        )
        self.assertEqual(missing, [])

    def test_verify_gmaven_artifacts_uses_pom_fallback_and_reports_missing(self):
        def fake_fetch(url: str) -> str:
            if "/tasks-vision/" in url:
                return _metadata_xml("1.3.0", "1.3.1")
            if "/tasks-audio/" in url:
                # Simulates maven-metadata.xml lagging behind a fresh .pom publish.
                return _metadata_xml("1.3.0")
            raise urllib.error.URLError("404")

        def fake_head(url: str) -> bool:
            return url.endswith("/tasks-audio/1.3.1/tasks-audio-1.3.1.pom")

        missing = bump.verify_gmaven_artifacts(
            "1.3.1",
            ["tasks-vision", "tasks-audio", "tasks-text", "tasks-retrieval"],
            fetcher=fake_fetch,
            head_checker=fake_head,
        )
        self.assertEqual(missing, ["tasks-retrieval", "tasks-text"])


class CatalogDiscoveryAndBumpTest(unittest.TestCase):
    def test_extract_and_bump_catalog_text(self):
        sample_toml = (
            "[versions]\n"
            'compileSdk = "36"\n'
            'mediapipeTasksVision = "1.3.0"\n'
            'customMpVersion = "1.2.3"\n'
            'litertlmAndroid = "0.19.1"\n'
            "\n"
            "[libraries]\n"
            'mediapipe-tasks-vision = { group = "com.google.mediapipe", name = "tasks-vision", version.ref = "mediapipeTasksVision" }\n'
            'mediapipe-tasks-custom = { module = "com.google.mediapipe:tasks-custom", version.ref = "customMpVersion" }\n'
            'mediapipe-tasks-inline = { name = "tasks-inline", group = "com.google.mediapipe", version = "1.2.0" }\n'
            'litertlm-android = { group = "com.google.ai.edge.litertlm", name = "litertlm-android", version.ref = "litertlmAndroid" }\n'
        )
        artifacts, refs = bump.extract_mediapipe_references(sample_toml)
        self.assertEqual(artifacts, {"tasks-vision", "tasks-custom", "tasks-inline"})
        self.assertEqual(refs, {"mediapipeTasksVision", "customMpVersion"})

        bumped = bump.bump_catalog_text(sample_toml, "1.3.1")
        self.assertIn('mediapipeTasksVision = "1.3.1"', bumped)
        self.assertIn('customMpVersion = "1.3.1"', bumped)
        self.assertIn('version = "1.3.1"', bumped)
        # Unrelated versions must not be modified.
        self.assertIn('compileSdk = "36"', bumped)
        self.assertIn('litertlmAndroid = "0.19.1"', bumped)
        # Idempotent on second pass.
        self.assertEqual(bump.bump_catalog_text(bumped, "1.3.1"), bumped)

    def test_find_all_catalogs_skips_generated_and_build_dirs(self):
        with tempfile.TemporaryDirectory() as tmp:
            kept = [
                os.path.join(tmp, "android-common", "gradle", "libs.versions.toml"),
                os.path.join(tmp, "examples", "face_detector", "android", "gradle", "libs.versions.toml"),
                os.path.join(
                    tmp, "examples", "image_segmentation", "android", "category_mask", "gradle", "libs.versions.toml"
                ),
            ]
            ignored = [
                os.path.join(tmp, "android-validation", "samples", "face_detector", "gradle", "libs.versions.toml"),
                os.path.join(tmp, "examples", "face_detector", "android", "build", "gradle", "libs.versions.toml"),
            ]
            for path in kept + ignored:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "w", encoding="utf-8") as f:
                    f.write("[versions]\n")

            self.assertEqual(bump.find_all_catalogs(tmp), sorted(kept))

    def test_cli_verify_and_bump_in_temp_repo(self):
        with tempfile.TemporaryDirectory() as tmp:
            cat = os.path.join(tmp, "examples", "foo", "android", "gradle", "libs.versions.toml")
            os.makedirs(os.path.dirname(cat), exist_ok=True)
            with open(cat, "w", encoding="utf-8") as f:
                f.write(
                    "[versions]\n"
                    'mediapipeTasksVision = "1.3.0"\n'
                    "[libraries]\n"
                    'mediapipe-tasks-vision = { group = "com.google.mediapipe", name = "tasks-vision", version.ref = "mediapipeTasksVision" }\n'
                )

            out = io.StringIO()
            with mock.patch.object(bump, "verify_gmaven_artifacts", return_value=[]):
                with contextlib.redirect_stdout(out):
                    rc = bump.main(["1.3.1", "--all", "--verify-gmaven", "--repo-root", tmp])
            self.assertEqual(rc, 0)
            self.assertIn("Updated 1 catalog(s) to 1.3.1", out.getvalue())
            with open(cat, encoding="utf-8") as f:
                self.assertIn('mediapipeTasksVision = "1.3.1"', f.read())

            # Missing artifact aborts before modifying files.
            err = io.StringIO()
            with mock.patch.object(bump, "verify_gmaven_artifacts", return_value=["tasks-vision"]):
                with contextlib.redirect_stderr(err):
                    rc = bump.main(["1.3.2", "--all", "--verify-gmaven", "--repo-root", tmp])
            self.assertEqual(rc, 1)
            self.assertIn("com.google.mediapipe:tasks-vision:1.3.2", err.getvalue())
            with open(cat, encoding="utf-8") as f:
                self.assertIn('mediapipeTasksVision = "1.3.1"', f.read())

    def test_repo_catalog_and_artifact_discovery(self):
        catalogs = bump.find_all_catalogs(REPO_ROOT)
        self.assertGreaterEqual(len(catalogs), 20)
        artifacts = bump.discover_mediapipe_artifacts(catalogs)
        self.assertEqual(
            artifacts,
            ["tasks-audio", "tasks-decision", "tasks-retrieval", "tasks-text", "tasks-vision"],
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
