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

"""Resolves, verifies, and updates MediaPipe Tasks versions across Gradle catalogs."""

from __future__ import annotations

import argparse
import os
import re
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from typing import Callable, Iterable

GMAVEN_BASE_URL = "https://dl.google.com/dl/android/maven2"
MEDIAPIPE_GROUP_ID = "com.google.mediapipe"
DEFAULT_PROBE_ARTIFACT = "tasks-vision"

_EXCLUDED_DIRS = frozenset({".git", ".gradle", "build", "node_modules", "samples"})
_SEARCH_ROOTS = ("android-common", "android-validation", "examples")

_VALID_VERSION_RE = re.compile(r"^\d[0-9A-Za-z._+-]*$")
_STABLE_VERSION_RE = re.compile(r"^\d+(?:\.\d+)*$")

# Matches standard MediaPipe Tasks version keys in [versions], e.g. mediapipeTasksVision = "1.3.0".
_MEDIAPIPE_VERSION_KEY_RE = re.compile(r"^mediapipeTasks[A-Za-z0-9_]+$")

# Matches a single-line TOML inline table assignment in [libraries]:
#   alias = { group = "com.google.mediapipe", name = "tasks-vision", version.ref = "mediapipeTasksVision" }
#   alias = { module = "com.google.mediapipe:tasks-vision", version.ref = "mediapipeTasksVision" }
#   alias = { group = "com.google.mediapipe", name = "tasks-vision", version = "1.3.0" }
_TOML_INLINE_TABLE_RE = re.compile(r"^([A-Za-z0-9_-]+\s*=\s*\{)([^}\n]+)(\}.*)$")
_GROUP_MEDIAPIPE_RE = re.compile(r'\bgroup\s*=\s*"com\.google\.mediapipe"')
_NAME_RE = re.compile(r'\bname\s*=\s*"([^"]+)"')
_MODULE_MEDIAPIPE_RE = re.compile(r'\bmodule\s*=\s*"com\.google\.mediapipe:([^":]+)(?::[^"]*)?"')
_VERSION_REF_RE = re.compile(r'\bversion\.ref\s*=\s*"([^"]+)"')
_INLINE_VERSION_RE = re.compile(r'(\bversion\s*=\s*)"([^"]+)"')
_VERSION_ASSIGNMENT_RE = re.compile(r'^([A-Za-z0-9_-]+)(\s*=\s*)"([^"]+)"(.*)$')


def is_valid_version(version: str) -> bool:
    """Returns True if `version` is a syntactically safe Maven version string."""
    return bool(_VALID_VERSION_RE.fullmatch(version))


def is_stable_version(version: str) -> bool:
    """Returns True if `version` is a stable (non-prerelease) numeric version."""
    return "-" not in version and bool(_STABLE_VERSION_RE.fullmatch(version))


def version_sort_key(version: str) -> tuple[int, ...]:
    """Numeric sort key for stable dot-separated version strings (e.g. 1.10.0 > 1.9.0)."""
    return tuple(int(part) for part in version.split("."))


def maven_metadata_url(
    artifact: str,
    base_url: str = GMAVEN_BASE_URL,
    group_id: str = MEDIAPIPE_GROUP_ID,
) -> str:
    group_path = group_id.replace(".", "/")
    return f"{base_url.rstrip('/')}/{group_path}/{artifact}/maven-metadata.xml"


def maven_pom_url(
    artifact: str,
    version: str,
    base_url: str = GMAVEN_BASE_URL,
    group_id: str = MEDIAPIPE_GROUP_ID,
) -> str:
    group_path = group_id.replace(".", "/")
    return f"{base_url.rstrip('/')}/{group_path}/{artifact}/{version}/{artifact}-{version}.pom"


def fetch_text(url: str, timeout: int = 30) -> str:
    """Fetches UTF-8 text from `url`."""
    req = urllib.request.Request(url, headers={"User-Agent": "mediapipe-samples-updater/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8")


def url_is_live(url: str, timeout: int = 30) -> bool:
    """Returns True if `url` responds with HTTP 200 (HEAD with GET fallback on 405)."""
    headers = {"User-Agent": "mediapipe-samples-updater/1.0"}
    for method in ("HEAD", "GET"):
        req = urllib.request.Request(url, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return 200 <= getattr(resp, "status", 200) < 300
        except urllib.error.HTTPError as err:
            if method == "HEAD" and err.code == 405:
                continue
            return False
        except urllib.error.URLError:
            return False
    return False


def parse_maven_metadata(xml_text: str) -> list[str]:
    """Extracts the list of `<version>` strings from a Maven `maven-metadata.xml` document."""
    root = ET.fromstring(xml_text)
    versions: list[str] = []
    for elem in root.findall("./versioning/versions/version"):
        if elem.text:
            text = elem.text.strip()
            if text:
                versions.append(text)
    return versions


def resolve_latest_stable_version(
    artifact: str = DEFAULT_PROBE_ARTIFACT,
    base_url: str = GMAVEN_BASE_URL,
    fetcher: Callable[[str], str] = fetch_text,
) -> str:
    """Resolves the highest stable (non-prerelease) version of `artifact` on Google Maven."""
    url = maven_metadata_url(artifact, base_url=base_url)
    xml_text = fetcher(url)
    versions = parse_maven_metadata(xml_text)
    stable = [v for v in versions if is_stable_version(v)]
    if not stable:
        raise ValueError(f"No stable versions found in {url} (all versions: {versions})")
    return max(stable, key=version_sort_key)


def verify_gmaven_artifacts(
    version: str,
    artifacts: Iterable[str],
    base_url: str = GMAVEN_BASE_URL,
    fetcher: Callable[[str], str] = fetch_text,
    head_checker: Callable[[str], bool] = url_is_live,
) -> list[str]:
    """Verifies every `com.google.mediapipe:<artifact>` is live at `version` on Google Maven.

    Returns a sorted list of missing artifact IDs (empty when all artifacts are live).
    """
    missing: list[str] = []
    for artifact in sorted(set(artifacts)):
        found = False
        metadata_url = maven_metadata_url(artifact, base_url=base_url)
        try:
            versions = parse_maven_metadata(fetcher(metadata_url))
            found = version in versions
        except (urllib.error.URLError, ET.ParseError, OSError):
            found = False
        if not found:
            pom_url = maven_pom_url(artifact, version, base_url=base_url)
            found = head_checker(pom_url)
        if not found:
            missing.append(artifact)
    return missing


def find_all_catalogs(repo_root: str) -> list[str]:
    """Recursively discovers all non-generated `gradle/libs.versions.toml` catalogs."""
    candidates: list[str] = []
    for root_name in _SEARCH_ROOTS:
        search_dir = os.path.join(repo_root, root_name)
        if not os.path.isdir(search_dir):
            continue
        for current, dirs, files in os.walk(search_dir):
            dirs[:] = sorted(d for d in dirs if d not in _EXCLUDED_DIRS)
            if os.path.basename(current) == "gradle" and "libs.versions.toml" in files:
                candidates.append(os.path.join(current, "libs.versions.toml"))
    return sorted(set(candidates))


_find_all_catalogs = find_all_catalogs


def _resolve_target(repo_root: str, target: str) -> str:
    candidate = target if os.path.isabs(target) else os.path.join(repo_root, target)
    if os.path.isdir(candidate):
        candidate = os.path.join(candidate, "gradle", "libs.versions.toml")
    return candidate


def extract_mediapipe_references(catalog_text: str) -> tuple[set[str], set[str]]:
    """Extracts `(artifact_names, version_ref_keys)` for `com.google.mediapipe` libraries."""
    artifacts: set[str] = set()
    version_refs: set[str] = set()
    section = ""
    for raw_line in catalog_text.splitlines():
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("[") and stripped.endswith("]"):
            section = stripped[1:-1].strip()
            continue
        if section != "libraries":
            continue
        table_match = _TOML_INLINE_TABLE_RE.match(stripped)
        if not table_match:
            continue
        body = table_match.group(2)
        artifact = None
        if _GROUP_MEDIAPIPE_RE.search(body):
            name_match = _NAME_RE.search(body)
            if name_match:
                artifact = name_match.group(1)
        else:
            mod_match = _MODULE_MEDIAPIPE_RE.search(body)
            if mod_match:
                artifact = mod_match.group(1)
        if not artifact:
            continue
        artifacts.add(artifact)
        ref_match = _VERSION_REF_RE.search(body)
        if ref_match:
            version_refs.add(ref_match.group(1))
    return artifacts, version_refs


def discover_mediapipe_artifacts(catalog_paths: Iterable[str]) -> list[str]:
    """Returns all unique `com.google.mediapipe:*` artifact IDs referenced across `catalog_paths`."""
    artifacts: set[str] = set()
    for path in catalog_paths:
        with open(path, encoding="utf-8") as f:
            found, _ = extract_mediapipe_references(f.read())
            artifacts.update(found)
    return sorted(artifacts)


def bump_catalog_text(text: str, version: str) -> str:
    """Returns `text` with all MediaPipe Tasks versions updated to `version`."""
    _, referenced_keys = extract_mediapipe_references(text)
    section = ""
    out_lines: list[str] = []
    for line in text.splitlines(keepends=True):
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            section = stripped[1:-1].strip()
            out_lines.append(line)
            continue

        line_ending = ""
        if line.endswith("\r\n"):
            line_ending = "\r\n"
            content = line[:-2]
        elif line.endswith("\n"):
            line_ending = "\n"
            content = line[:-1]
        else:
            content = line

        if section in ("", "versions"):
            m = _VERSION_ASSIGNMENT_RE.match(content)
            if m and (m.group(1) in referenced_keys or _MEDIAPIPE_VERSION_KEY_RE.match(m.group(1))):
                content = f'{m.group(1)}{m.group(2)}"{version}"{m.group(4)}'
        elif section == "libraries":
            table_match = _TOML_INLINE_TABLE_RE.match(content.lstrip())
            if table_match:
                body = table_match.group(2)
                if _GROUP_MEDIAPIPE_RE.search(body) or _MODULE_MEDIAPIPE_RE.search(body):
                    new_body = _INLINE_VERSION_RE.sub(rf'\1"{version}"', body)
                    if new_body != body:
                        indent = content[: len(content) - len(content.lstrip())]
                        content = f"{indent}{table_match.group(1)}{new_body}{table_match.group(3)}"

        out_lines.append(content + line_ending)
    return "".join(out_lines)


def bump_catalog(catalog_path: str, version: str) -> bool:
    if not os.path.isfile(catalog_path):
        raise FileNotFoundError(f"Version catalog not found: {catalog_path}")
    with open(catalog_path, encoding="utf-8") as f:
        text = f.read()
    updated = bump_catalog_text(text, version)
    if updated == text:
        return False
    with open(catalog_path, "w", encoding="utf-8") as f:
        f.write(updated)
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Resolve, verify, and update MediaPipe Tasks versions in Gradle libs.versions.toml catalogs."
    )
    parser.add_argument(
        "version",
        nargs="?",
        help="MediaPipe Tasks version string (e.g. 1.3.1). Omit when using --resolve-latest or --list-artifacts.",
    )
    parser.add_argument(
        "targets",
        nargs="*",
        help="Catalog file or Android project directory paths to update.",
    )
    parser.add_argument(
        "--all",
        action="store_true",
        help="Discover all catalogs under android-common/, android-validation/, and examples/.",
    )
    parser.add_argument(
        "--repo-root",
        default=".",
        help="Repository root path.",
    )
    parser.add_argument(
        "--resolve-latest",
        action="store_true",
        help="Print the latest stable com.google.mediapipe:tasks-vision version on Google Maven and exit.",
    )
    parser.add_argument(
        "--list-artifacts",
        action="store_true",
        help="Print all com.google.mediapipe:* artifacts referenced in the target catalogs and exit.",
    )
    parser.add_argument(
        "--verify-gmaven",
        action="store_true",
        help="Verify every com.google.mediapipe:* artifact in the target catalogs is live at `version` on Google Maven.",
    )
    parser.add_argument(
        "--check-only",
        action="store_true",
        help="Run verification without modifying catalog files.",
    )
    args = parser.parse_args(argv)

    if args.resolve_latest:
        print(resolve_latest_stable_version())
        return 0

    if not args.all and not args.targets:
        parser.error("Specify one or more target paths, or pass --all.")

    catalogs = find_all_catalogs(args.repo_root) if args.all else [
        _resolve_target(args.repo_root, t) for t in args.targets
    ]

    if args.list_artifacts:
        for artifact in discover_mediapipe_artifacts(catalogs):
            print(artifact)
        return 0

    if not args.version:
        parser.error("A MediaPipe version is required unless --resolve-latest or --list-artifacts is passed.")
    if not is_valid_version(args.version):
        parser.error(f"Invalid MediaPipe version: {args.version!r}")

    if args.verify_gmaven:
        artifacts = discover_mediapipe_artifacts(catalogs)
        if not artifacts:
            print("ERROR: No com.google.mediapipe:* artifacts found in target catalogs.", file=sys.stderr)
            return 1
        missing = verify_gmaven_artifacts(args.version, artifacts)
        if missing:
            missing_coords = ", ".join(f"{MEDIAPIPE_GROUP_ID}:{a}:{args.version}" for a in missing)
            print(
                f"ERROR: MediaPipe {args.version} is not live on Google Maven for: {missing_coords}",
                file=sys.stderr,
            )
            return 1
        print(
            f"Verified {len(artifacts)} artifact(s) live on Google Maven at {args.version}: "
            + ", ".join(f"{MEDIAPIPE_GROUP_ID}:{a}" for a in artifacts)
        )

    if args.check_only:
        return 0

    changed = []
    for path in catalogs:
        if bump_catalog(path, args.version):
            changed.append(os.path.relpath(path, args.repo_root))
    print(f"Updated {len(changed)} catalog(s) to {args.version}: {changed}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
