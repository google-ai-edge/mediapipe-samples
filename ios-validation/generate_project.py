#!/usr/bin/env python3
# Copyright 2026 The MediaPipe Authors. All Rights Reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""Generates the single Apple validation Xcode project and stages its assets.

Mirrors android-validation/settings.gradle.kts + build.gradle.kts using only
the Python standard library and Xcode (no xcodegen, CocoaPods, or pip packages):

- Reads .github/scripts/release_validate/spec/ to find every iOS sample.
- Compiles each sample's real Swift sources IN PLACE (examples/<sample>/ios/)
  into its own static library module (Sample<Task>) together with its adapter
  (adapters/<task>/<Task>Adapter.swift), avoiding symbol collisions and copying.
- Exports validation/cases.json via spec.py, stages SHA-256-verified inputs and
  sample models (hardlinked so shared files use no extra disk space and copy as
  real files into the .app bundle on physical iOS devices).
- Generates MediaPipeValidation.xcodeproj for iOS (default) or macOS (`--platform macos`) with:
    * ValidationRunner (static library)
    * Sample<Task> (one static library per selected sample)
    * MediaPipeValidation (iOS or macOS application)
    * MediaPipeValidationTests (hosted XCTest bundle for OmniLab / xctestrun)

Examples:
  python3 ios-validation/generate_project.py
  python3 ios-validation/generate_project.py --platform macos --small-models-only
  python3 ios-validation/generate_project.py --tasks vision/object_detector,text
  python3 ios-validation/generate_project.py --small-models-only
  python3 ios-validation/generate_project.py --mediapipe-version 1.3.0
  python3 ios-validation/generate_project.py --mediapipe-branch release-1.3.0
  python3 ios-validation/generate_project.py --mediapipe-path /path/to/mediapipe
"""

import argparse
import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.request

sys.dont_write_bytecode = True

IOS_VAL_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_DIR = os.path.abspath(os.path.join(IOS_VAL_DIR, '..'))
RELEASE_VALIDATE_DIR = os.path.join(REPO_DIR, '.github', 'scripts', 'release_validate')
SPEC_DIR = os.path.join(RELEASE_VALIDATE_DIR, 'spec')
GENERATED_DIR = os.path.join(IOS_VAL_DIR, 'generated')
ASSETS_VALIDATION_DIR = os.path.join(GENERATED_DIR, 'assets', 'validation')
XCODEPROJ_DIR = os.path.join(IOS_VAL_DIR, 'MediaPipeValidation.xcodeproj')

sys.path.insert(0, RELEASE_VALIDATE_DIR)
import spec  # pylint: disable=wrong-import-position


def pascal_case(task: str) -> str:
  return ''.join(word.capitalize() for word in task.split('_'))


def pbx_id(key: str) -> str:
  """Deterministic 24-hex-char Xcode object identifier."""
  return hashlib.md5(key.encode('utf-8')).hexdigest()[:24].upper()


def pbx_quote(value: str) -> str:
  """Quotes a string for OpenStep plist / pbxproj syntax if needed."""
  if re.fullmatch(r'[A-Za-z0-9_./]+', value):
    return value
  escaped = value.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')
  return f'"{escaped}"'


def sha256_file(path: str) -> str:
  digest = hashlib.sha256()
  with open(path, 'rb') as f:
    while True:
      chunk = f.read(1 << 16)
      if not chunk:
        break
      digest.update(chunk)
  return digest.hexdigest()


def link_or_copy(src: str, dst: str) -> None:
  """Hardlinks src to dst (real file inside .app bundle, zero extra APFS bytes), falling back to copy."""
  os.makedirs(os.path.dirname(dst), exist_ok=True)
  if os.path.lexists(dst):
    try:
      if os.path.samefile(src, dst):
        return
    except OSError:
      pass
    os.remove(dst)
  try:
    os.link(src, dst)
  except OSError:
    shutil.copy2(src, dst)


def download_pinned(name: str, entry: dict, dest: str) -> None:
  expected = entry['sha256']
  if os.path.isfile(dest) and os.path.getsize(dest) > 0 and sha256_file(dest) == expected:
    return
  url = entry.get('url') or f"https://huggingface.co/{entry['repo']}/resolve/{entry['revision']}/{entry['file']}"
  print(f'Downloading {name} from {url}...', flush=True)
  os.makedirs(os.path.dirname(dest), exist_ok=True)
  tmp = dest + '.tmp'
  if os.path.exists(tmp):
    os.remove(tmp)
  req = urllib.request.Request(url, headers={'User-Agent': 'MediaPipeValidation/1.0'})
  with urllib.request.urlopen(req, timeout=300) as resp, open(tmp, 'wb') as out:
    shutil.copyfileobj(resp, out, length=1 << 16)
  actual = sha256_file(tmp)
  if actual != expected:
    os.remove(tmp)
    raise RuntimeError(f'{url} has SHA-256 {actual}, but the spec pins {expected}.')
  os.replace(tmp, dest)


def parse_sample_xcodeproj(sample_dir: str) -> dict:
  """Extracts MediaPipe SPM config, linked products, and in-place Swift sources from a sample."""
  projs = sorted(glob.glob(os.path.join(sample_dir, '*.xcodeproj')))
  if not projs:
    raise RuntimeError(f'No .xcodeproj found in {sample_dir}')
  proj = projs[0]
  pbx_path = os.path.join(proj, 'project.pbxproj')
  pbx = open(pbx_path, encoding='utf-8').read()

  # Extract remote mediapipe SPM reference.
  repo_m = re.search(
      r'XCRemoteSwiftPackageReference.*?repositoryURL\s*=\s*"([^"]*mediapipe[^"]*)".*?requirement\s*=\s*\{([^}]+)\}',
      pbx,
      re.S | re.I,
  )
  if not repo_m:
    raise RuntimeError(f'No mediapipe XCRemoteSwiftPackageReference in {pbx_path}')
  repo_url = repo_m.group(1)
  req_body = repo_m.group(2)
  requirement = {}
  for line in req_body.splitlines():
    m = re.match(r'\s*([A-Za-z0-9_]+)\s*=\s*"?([^";]+)"?\s*;', line)
    if m:
      requirement[m.group(1)] = m.group(2).strip()

  # Linked MediaPipeTasks* products for this sample.
  mp_products = sorted(set(re.findall(r'productName\s*=\s*(MediaPipeTasks[A-Za-z0-9_]+)\s*;', pbx)))
  if not mp_products:
    raise RuntimeError(f'No MediaPipeTasks* product dependency found in {pbx_path}')

  # Find Swift sources in place (excluding *App.swift and *Tests).
  app_dir_name = os.path.splitext(os.path.basename(proj))[0]
  source_dir = os.path.join(sample_dir, app_dir_name)
  if not os.path.isdir(source_dir):
    raise RuntimeError(f'Expected sample source directory {source_dir}')
  swift_files = []
  for root, _, files in os.walk(source_dir):
    for f in sorted(files):
      if not f.endswith('.swift'):
        continue
      if f.endswith('App.swift'):
        continue
      swift_files.append(os.path.join(root, f))
  if not swift_files:
    raise RuntimeError(f'No non-App Swift source files found in {source_dir}')

  return {
      'xcodeproj': proj,
      'source_dir': source_dir,
      'repo_url': repo_url,
      'requirement': requirement,
      'mp_products': mp_products,
      'swift_files': swift_files,
  }


def resolve_git_tag_revision(repo_url: str, version: str) -> str:
  """Resolves a version string (v1.3.0 or 1.3.0) to a commit SHA on repo_url.

  MediaPipeTasksCommon uses `.unsafeFlags(["-Xlinker", "-all_load"])`, which Apple
  SwiftPM rejects in versioned (exactVersion/upToNextMajorVersion) remote package
  dependencies but accepts for commit `revision`, `branch`, or local packages.
  """
  candidates = [version] if version.startswith('v') else [f'v{version}', version]
  refs = []
  for tag in candidates:
    refs.extend([f'refs/tags/{tag}^{{}}', f'refs/tags/{tag}'])
  completed = subprocess.run(
      ['git', 'ls-remote', repo_url, *refs],
      capture_output=True,
      text=True,
      check=False,
  )
  if completed.returncode != 0:
    raise RuntimeError(f'git ls-remote {repo_url} failed: {completed.stderr.strip()}')
  mapping = {}
  for line in completed.stdout.splitlines():
    parts = line.split('\t')
    if len(parts) == 2:
      mapping[parts[1].strip()] = parts[0].strip()
  for tag in candidates:
    # Prefer dereferenced annotated tag commit SHA if present.
    if f'refs/tags/{tag}^{{}}' in mapping:
      return mapping[f'refs/tags/{tag}^{{}}']
    if f'refs/tags/{tag}' in mapping:
      return mapping[f'refs/tags/{tag}']
  raise RuntimeError(
      f'Could not resolve tag {candidates} on {repo_url}. '
      'Pass --mediapipe-branch, --mediapipe-revision, or --mediapipe-path instead.'
  )


def discover_samples(task_filter: str, include_large: bool) -> tuple[list[dict], dict]:
  """Selects iOS samples from the spec and verifies MediaPipe SPM consistency."""
  unknown = spec.unknown_task_filters(task_filter)
  if unknown:
    raise RuntimeError(f'Unknown task or domain in --tasks: {", ".join(unknown)}')

  matrix = spec.build_matrix(task_filter, include_large_models=include_large, platform='ios')
  selected_tasks = []
  seen = set()
  for case in matrix:
    if case['task'] not in seen:
      seen.add(case['task'])
      selected_tasks.append(case['task'])
  if not selected_tasks:
    raise RuntimeError(f'No iOS validation tasks match --tasks "{task_filter}".')

  samples = []
  agreed_repo = None
  agreed_req = None
  agreed_origin = None

  for task_name in selected_tasks:
    task_doc = spec.task_spec(task_name)
    rel_path = task_doc['samples']['ios']
    sample_dir = os.path.join(REPO_DIR, rel_path)
    parsed = parse_sample_xcodeproj(sample_dir)

    adapter_name = pascal_case(task_name) + 'Adapter'
    adapter_file = os.path.join(IOS_VAL_DIR, 'adapters', task_name, adapter_name + '.swift')
    if not os.path.isfile(adapter_file):
      raise RuntimeError(
          f'{task_name}: missing adapter {os.path.relpath(adapter_file, REPO_DIR)}'
      )

    if agreed_repo is None:
      agreed_repo = parsed['repo_url']
      agreed_req = parsed['requirement']
      agreed_origin = rel_path
    elif parsed['repo_url'] != agreed_repo or parsed['requirement'] != agreed_req:
      raise RuntimeError(
          f'Samples disagree on MediaPipe SPM requirement: {agreed_origin} has '
          f'{agreed_repo} ({agreed_req}), while {rel_path} has {parsed["repo_url"]} ({parsed["requirement"]}).'
      )

    samples.append({
        'task': task_name,
        'domain': task_doc['domain'],
        'heading': task_doc['heading'],
        'path': rel_path,
        'dir': sample_dir,
        'source_dir': parsed['source_dir'],
        'module_name': 'Sample' + pascal_case(task_name),
        'adapter_class': adapter_name,
        'adapter_file': adapter_file,
        'swift_files': parsed['swift_files'],
        'mp_products': parsed['mp_products'],
    })

  default_spm = {'repo_url': agreed_repo, 'requirement': agreed_req}
  return samples, default_spm


def resolve_mediapipe_spm(options, default_spm: dict) -> dict:
  """Resolves the MediaPipe Swift Package reference from CLI overrides or sample defaults."""
  if options.mediapipe_path:
    local_path = os.path.abspath(options.mediapipe_path)
    if not os.path.isfile(os.path.join(local_path, 'Package.swift')):
      raise RuntimeError(f'--mediapipe-path {local_path} has no Package.swift')
    rel_path = os.path.relpath(local_path, IOS_VAL_DIR)
    return {
        'kind': 'local',
        'relative_path': rel_path,
        'abs_path': local_path,
        'metadata': {'mediapipeSource': f'local:{local_path}'},
    }

  repo_url = options.mediapipe_repo or default_spm['repo_url']
  if options.mediapipe_revision:
    req = {'kind': 'revision', 'revision': options.mediapipe_revision}
    meta = {'mediapipeRepo': repo_url, 'mediapipeRevision': options.mediapipe_revision}
  elif options.mediapipe_branch:
    req = {'kind': 'branch', 'branch': options.mediapipe_branch}
    meta = {'mediapipeRepo': repo_url, 'mediapipeBranch': options.mediapipe_branch}
  elif options.mediapipe_version:
    sha = resolve_git_tag_revision(repo_url, options.mediapipe_version)
    req = {'kind': 'revision', 'revision': sha}
    meta = {
        'mediapipeRepo': repo_url,
        'mediapipeVersion': options.mediapipe_version,
        'mediapipeRevision': sha,
    }
  else:
    req = dict(default_spm['requirement'])
    meta = {'mediapipeRepo': repo_url}
    if 'branch' in req:
      meta['mediapipeBranch'] = req['branch']
    if 'revision' in req:
      meta['mediapipeRevision'] = req['revision']
    if 'version' in req:
      meta['mediapipeVersion'] = req['version']

  return {
      'kind': 'remote',
      'repo_url': repo_url,
      'requirement': req,
      'metadata': meta,
  }


def stage_validation_assets(samples: list[dict], mp_spm: dict, options) -> dict:
  """Exports cases.json and stages SHA-256-verified inputs and models into generated/assets/validation."""
  os.makedirs(ASSETS_VALIDATION_DIR, exist_ok=True)
  cases_path = os.path.join(ASSETS_VALIDATION_DIR, 'cases.json')

  task_filter = ','.join(s['task'] for s in samples)
  cmd = [
      sys.executable,
      os.path.join(RELEASE_VALIDATE_DIR, 'spec.py'),
      'export',
      '--platform',
      'ios',
      '--tasks',
      task_filter,
      '--out',
      cases_path,
  ]
  if options.small_models_only:
    cmd.append('--small-models-only')
  completed = subprocess.run(cmd, capture_output=True, text=True, check=False)
  if completed.returncode != 0:
    raise RuntimeError(f'spec.py export failed: {completed.stderr or completed.stdout}')

  with open(cases_path, encoding='utf-8') as f:
    exported = json.load(f)
  exported_cases = exported['cases']
  exported_assets = exported['assets']

  shared_cache_dir = os.path.join(REPO_DIR, '.release_validation', 'assets')

  # 1. Stage pinned inputs.
  inputs_dir = os.path.join(ASSETS_VALIDATION_DIR, 'inputs')
  os.makedirs(inputs_dir, exist_ok=True)
  wanted_inputs = {k: v for k, v in exported_assets.items() if v.get('kind') == 'input'}
  for existing in os.listdir(inputs_dir):
    if existing not in wanted_inputs:
      os.remove(os.path.join(inputs_dir, existing))
  for name, entry in sorted(wanted_inputs.items()):
    dst = os.path.join(inputs_dir, name)
    cached = os.path.join(shared_cache_dir, name)
    if os.path.isfile(cached) and sha256_file(cached) == entry['sha256']:
      link_or_copy(cached, dst)
    else:
      download_pinned(name, entry, dst)

  # 2. Stage pinned models (plus any auxiliary verifier models like listenWith).
  models_dir = os.path.join(ASSETS_VALIDATION_DIR, 'models')
  os.makedirs(models_dir, exist_ok=True)

  wanted_models: dict[str, list[dict]] = {}
  for case in exported_cases:
    asset = case['modelAsset']
    wanted_models.setdefault(asset, [])
    sample_info = next((s for s in samples if s['task'] == case['task']), None)
    if sample_info and sample_info not in wanted_models[asset]:
      wanted_models[asset].append(sample_info)
    listen_with = case.get('listenWith')
    if listen_with:
      wanted_models.setdefault(listen_with, [])

  # Check for conflicting existing files across sample directories for the same model name.
  resolved_sources: dict[str, str] = {}
  aux_models_dir = os.path.join(GENERATED_DIR, 'aux-models')

  for asset_name, owner_samples in sorted(wanted_models.items()):
    entry = exported_assets[asset_name]
    expected_sha = entry['sha256']

    # Check if multiple owner samples already hold different non-empty files under the same name.
    found_shas: dict[str, list[tuple[str, str]]] = {}
    for s in owner_samples:
      candidate = os.path.join(s['source_dir'], asset_name)
      if os.path.isfile(candidate) and os.path.getsize(candidate) > 0:
        actual = sha256_file(candidate)
        found_shas.setdefault(actual, []).append((s['task'], candidate))

    mismatched = {sha: items for sha, items in found_shas.items() if sha != expected_sha}
    if len(found_shas) > 1:
      desc = '; '.join(f'{sha[:12]} ({[t for t, _ in items]})' for sha, items in found_shas.items())
      raise RuntimeError(f'Samples hold different files for {asset_name}: {desc}')
    if mismatched:
      bad_sha, items = next(iter(mismatched.items()))
      raise RuntimeError(
          f'{items[0][1]} has SHA-256 {bad_sha}, but the spec pins {expected_sha}. '
          'Delete the stale model or run RunScripts/download_models.sh --verify.'
      )

    if expected_sha in found_shas:
      resolved_sources[asset_name] = found_shas[expected_sha][0][1]
      continue

    # Search shared .release_validation/assets or other iOS sample dirs before downloading.
    candidates = [os.path.join(shared_cache_dir, asset_name)]
    for extra_task in spec.tasks():
      ios_rel = extra_task.get('samples', {}).get('ios')
      if ios_rel:
        for hit in glob.glob(os.path.join(REPO_DIR, ios_rel, '*', asset_name)):
          candidates.append(hit)
    candidates.append(os.path.join(aux_models_dir, asset_name))

    chosen = None
    for c in candidates:
      if os.path.isfile(c) and os.path.getsize(c) > 0 and sha256_file(c) == expected_sha:
        chosen = c
        break

    if chosen is None:
      target = (
          os.path.join(owner_samples[0]['source_dir'], asset_name)
          if owner_samples
          else os.path.join(aux_models_dir, asset_name)
      )
      download_pinned(asset_name, entry, target)
      chosen = target

    resolved_sources[asset_name] = chosen

  # Clean stale files and hardlink verified models into generated/assets/validation/models/.
  for existing in os.listdir(models_dir):
    if existing not in resolved_sources:
      os.remove(os.path.join(models_dir, existing))
  for asset_name, src_path in sorted(resolved_sources.items()):
    link_or_copy(src_path, os.path.join(models_dir, asset_name))

  # 3. Write samples.json metadata.
  samples_json = {
      'samples': [
          {
              'task': s['task'],
              'domain': s['domain'],
              'heading': s['heading'],
              'path': s['path'],
          }
          for s in samples
      ],
      'versions': mp_spm['metadata'],
  }
  samples_json_path = os.path.join(ASSETS_VALIDATION_DIR, 'samples.json')
  text = json.dumps(samples_json, indent=2, sort_keys=True) + '\n'
  if not os.path.isfile(samples_json_path) or open(samples_json_path, encoding='utf-8').read() != text:
    with open(samples_json_path, 'w', encoding='utf-8') as f:
      f.write(text)

  return exported


def write_generated_registry(samples: list[dict]) -> str:
  """Generates generated/GeneratedRegistry.swift linking every enabled sample module."""
  os.makedirs(GENERATED_DIR, exist_ok=True)
  path = os.path.join(GENERATED_DIR, 'GeneratedRegistry.swift')
  lines = [
      '// Generated by generate_project.py. Do not edit.',
      '',
      'import MediaPipeSampleUI',
      'import SwiftUI',
      'import ValidationRunner',
  ]
  for s in samples:
    lines.append(f"import {s['module_name']}")
  lines.extend([
      '',
      'enum GeneratedRegistry {',
      '  @MainActor',
      '  static let registrations: [SampleRegistration] = [',
  ])
  for s in samples:
    lines.extend([
        '    SampleRegistration(',
        '      info: SampleInfo(',
        f'        task: {json.dumps(s["task"])},',
        f'        domain: {json.dumps(s["domain"])},',
        f'        heading: {json.dumps(s["heading"])},',
        f'        path: {json.dumps(s["path"])}',
        '      ),',
        f'      makeAdapter: {{ {s["adapter_class"]}() }},',
        f'      makeInteractiveView: {{ {s["adapter_class"]}.makeInteractiveView(locator: $0) }}',
        '    ),',
    ])
  lines.extend([
      '  ]',
      '}',
      '',
  ])
  content = '\n'.join(lines)
  if not os.path.isfile(path) or open(path, encoding='utf-8').read() != content:
    with open(path, 'w', encoding='utf-8') as f:
      f.write(content)
  return path


def generate_xcodeproj(samples: list[dict], mp_spm: dict, options) -> str:
  """Emits MediaPipeValidation.xcodeproj/project.pbxproj + shared scheme."""
  os.makedirs(os.path.join(XCODEPROJ_DIR, 'xcshareddata', 'xcschemes'), exist_ok=True)

  build_files: list[str] = []
  container_proxies: list[str] = []
  file_refs: list[str] = []
  frameworks_phases: list[str] = []
  groups: list[str] = []
  native_targets: list[str] = []
  resources_phases: list[str] = []
  sources_phases: list[str] = []
  target_deps: list[str] = []
  build_configs: list[str] = []
  config_lists: list[str] = []
  local_pkgs: list[str] = []
  remote_pkgs: list[str] = []
  pkg_prod_deps: list[str] = []

  project_id = pbx_id('project')
  main_group_id = pbx_id('group:main')
  products_group_id = pbx_id('group:products')
  runner_group_id = pbx_id('group:runner')
  app_group_id = pbx_id('group:app')
  tests_group_id = pbx_id('group:tests')
  samples_group_id = pbx_id('group:samples')
  generated_group_id = pbx_id('group:generated')

  # Swift Package references.
  ios_common_pkg_id = pbx_id('pkg:ios-common')
  local_pkgs.append(
      f'\t\t{ios_common_pkg_id} /* XCLocalSwiftPackageReference "../ios-common" */ = {{\n'
      f'\t\t\tisa = XCLocalSwiftPackageReference;\n'
      f'\t\t\trelativePath = "../ios-common";\n'
      f'\t\t}};'
  )
  mp_pkg_id = pbx_id('pkg:mediapipe')
  if mp_spm['kind'] == 'local':
    rel_mp = mp_spm['relative_path']
    local_pkgs.append(
        f'\t\t{mp_pkg_id} /* XCLocalSwiftPackageReference "{rel_mp}" */ = {{\n'
        f'\t\t\tisa = XCLocalSwiftPackageReference;\n'
        f'\t\t\trelativePath = {pbx_quote(rel_mp)};\n'
        f'\t\t}};'
    )
  else:
    req_lines = '\n'.join(
        f'\t\t\t\t{k} = {pbx_quote(v)};' for k, v in sorted(mp_spm['requirement'].items())
    )
    remote_pkgs.append(
        f'\t\t{mp_pkg_id} /* XCRemoteSwiftPackageReference "mediapipe" */ = {{\n'
        f'\t\t\tisa = XCRemoteSwiftPackageReference;\n'
        f'\t\t\trepositoryURL = {pbx_quote(mp_spm["repo_url"])};\n'
        f'\t\t\trequirement = {{\n'
        f'{req_lines}\n'
        f'\t\t\t}};\n'
        f'\t\t}};'
    )

  def add_file_ref(key: str, rel_path: str, file_type: str, source_tree: str = 'SOURCE_ROOT') -> str:
    fid = pbx_id('file:' + key)
    name = os.path.basename(rel_path)
    file_refs.append(
        f'\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type}; '
        f'name = {pbx_quote(name)}; path = {pbx_quote(rel_path)}; sourceTree = {pbx_quote(source_tree)}; }};'
    )
    return fid

  def add_product_ref(key: str, filename: str, explicit_type: str) -> str:
    fid = pbx_id('product:' + key)
    file_refs.append(
        f'\t\t{fid} /* {filename} */ = {{isa = PBXFileReference; explicitFileType = {explicit_type}; '
        f'includeInIndex = 0; path = {pbx_quote(filename)}; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    return fid

  def add_source_build_file(target_key: str, file_id: str, label: str) -> str:
    bfid = pbx_id(f'bf:src:{target_key}:{file_id}')
    build_files.append(
        f'\t\t{bfid} /* {label} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_id} /* {label} */; }};'
    )
    return bfid

  def add_resource_build_file(target_key: str, file_id: str, label: str) -> str:
    bfid = pbx_id(f'bf:res:{target_key}:{file_id}')
    build_files.append(
        f'\t\t{bfid} /* {label} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_id} /* {label} */; }};'
    )
    return bfid

  def add_framework_file_ref(target_key: str, file_id: str, label: str) -> str:
    bfid = pbx_id(f'bf:fw:{target_key}:{file_id}')
    build_files.append(
        f'\t\t{bfid} /* {label} in Frameworks */ = {{isa = PBXBuildFile; fileRef = {file_id} /* {label} */; }};'
    )
    return bfid

  def add_pkg_dep(target_key: str, pkg_id: str, product_name: str, link: bool = True) -> tuple[str, str | None]:
    dep_id = pbx_id(f'pkgdep:{target_key}:{product_name}')
    pkg_prod_deps.append(
        f'\t\t{dep_id} /* {product_name} */ = {{\n'
        f'\t\t\tisa = XCSwiftPackageProductDependency;\n'
        f'\t\t\tpackage = {pkg_id};\n'
        f'\t\t\tproductName = {pbx_quote(product_name)};\n'
        f'\t\t}};'
    )
    if not link:
      return dep_id, None
    bfid = pbx_id(f'bf:pkg:{target_key}:{product_name}')
    build_files.append(
        f'\t\t{bfid} /* {product_name} in Frameworks */ = {{isa = PBXBuildFile; productRef = {dep_id} /* {product_name} */; }};'
    )
    return dep_id, bfid

  def add_target_dep(consumer_key: str, dep_target_id: str, dep_name: str) -> str:
    proxy_id = pbx_id(f'proxy:{consumer_key}:{dep_name}')
    container_proxies.append(
        f'\t\t{proxy_id} /* PBXContainerItemProxy */ = {{\n'
        f'\t\t\tisa = PBXContainerItemProxy;\n'
        f'\t\t\tcontainerPortal = {project_id} /* Project object */;\n'
        f'\t\t\tproxyType = 1;\n'
        f'\t\t\tremoteGlobalIDString = {dep_target_id};\n'
        f'\t\t\tremoteInfo = {pbx_quote(dep_name)};\n'
        f'\t\t}};'
    )
    dep_id = pbx_id(f'tdep:{consumer_key}:{dep_name}')
    target_deps.append(
        f'\t\t{dep_id} /* PBXTargetDependency */ = {{\n'
        f'\t\t\tisa = PBXTargetDependency;\n'
        f'\t\t\ttarget = {dep_target_id} /* {dep_name} */;\n'
        f'\t\t\ttargetProxy = {proxy_id} /* PBXContainerItemProxy */;\n'
        f'\t\t}};'
    )
    return dep_id

  def add_configs(key: str, label: str, debug_settings: dict, release_settings: dict) -> str:
    def fmt_settings(settings: dict) -> str:
      lines = []
      for k in sorted(settings):
        v = settings[k]
        if isinstance(v, list):
          items = '\n'.join(f'\t\t\t\t\t{pbx_quote(str(x))},' for x in v)
          lines.append(f'\t\t\t\t{k} = (\n{items}\n\t\t\t\t);')
        else:
          lines.append(f'\t\t\t\t{k} = {pbx_quote(str(v))};')
      return '\n'.join(lines)

    dbg_id = pbx_id(f'cfg:{key}:Debug')
    rel_id = pbx_id(f'cfg:{key}:Release')
    build_configs.append(
        f'\t\t{dbg_id} /* Debug */ = {{\n'
        f'\t\t\tisa = XCBuildConfiguration;\n'
        f'\t\t\tbuildSettings = {{\n{fmt_settings(debug_settings)}\n\t\t\t}};\n'
        f'\t\t\tname = Debug;\n'
        f'\t\t}};'
    )
    build_configs.append(
        f'\t\t{rel_id} /* Release */ = {{\n'
        f'\t\t\tisa = XCBuildConfiguration;\n'
        f'\t\t\tbuildSettings = {{\n{fmt_settings(release_settings)}\n\t\t\t}};\n'
        f'\t\t\tname = Release;\n'
        f'\t\t}};'
    )
    list_id = pbx_id(f'cfglist:{key}')
    config_lists.append(
        f'\t\t{list_id} /* Build configuration list for {label} */ = {{\n'
        f'\t\t\tisa = XCConfigurationList;\n'
        f'\t\t\tbuildConfigurations = (\n'
        f'\t\t\t\t{dbg_id} /* Debug */,\n'
        f'\t\t\t\t{rel_id} /* Release */,\n'
        f'\t\t\t);\n'
        f'\t\t\tdefaultConfigurationIsVisible = 0;\n'
        f'\t\t\tdefaultConfigurationName = Debug;\n'
        f'\t\t}};'
    )
    return list_id

  def add_group(gid: str, name: str, child_ids: list[str]) -> None:
    children = '\n'.join(f'\t\t\t\t{cid},' for cid in child_ids)
    groups.append(
        f'\t\t{gid} /* {name} */ = {{\n'
        f'\t\t\tisa = PBXGroup;\n'
        f'\t\t\tchildren = (\n{children}\n\t\t\t);\n'
        f'\t\t\tname = {pbx_quote(name)};\n'
        f'\t\t\tsourceTree = "<group>";\n'
        f'\t\t}};'
    )

  is_macos = getattr(options, 'platform', 'ios') == 'macos'
  deployment_key = 'MACOSX_DEPLOYMENT_TARGET' if is_macos else 'IPHONEOS_DEPLOYMENT_TARGET'
  deployment_version = '14.0' if is_macos else '18.0'

  if is_macos:
    common_proj_settings = {
        'ALWAYS_SEARCH_USER_PATHS': 'NO',
        'ARCHS': 'arm64',
        'CLANG_ENABLE_MODULES': 'YES',
        'CLANG_ENABLE_OBJC_ARC': 'YES',
        'ENABLE_STRICT_OBJC_MSGSEND': 'YES',
        'EXCLUDED_ARCHS': 'x86_64',
        'MACOSX_DEPLOYMENT_TARGET': '14.0',
        'SDKROOT': 'macosx',
        'SUPPORTED_PLATFORMS': 'macosx',
        'SWIFT_VERSION': '6.0',
    }
  else:
    common_proj_settings = {
        'ALWAYS_SEARCH_USER_PATHS': 'NO',
        'CLANG_ENABLE_MODULES': 'YES',
        'CLANG_ENABLE_OBJC_ARC': 'YES',
        'ENABLE_STRICT_OBJC_MSGSEND': 'YES',
        '"EXCLUDED_ARCHS[sdk=iphonesimulator*]"': 'x86_64',
        'IPHONEOS_DEPLOYMENT_TARGET': '18.0',
        'SDKROOT': 'iphoneos',
        'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator',
        'SWIFT_VERSION': '6.0',
        'TARGETED_DEVICE_FAMILY': '1,2',
    }
  proj_cfg_list = add_configs(
      'project',
      'PBXProject "MediaPipeValidation"',
      {
          **common_proj_settings,
          'DEBUG_INFORMATION_FORMAT': 'dwarf',
          'ENABLE_TESTABILITY': 'YES',
          'GCC_OPTIMIZATION_LEVEL': '0',
          'ONLY_ACTIVE_ARCH': 'YES',
          'SWIFT_ACTIVE_COMPILATION_CONDITIONS': '$(inherited) DEBUG',
          'SWIFT_OPTIMIZATION_LEVEL': '-Onone',
      },
      {
          **common_proj_settings,
          'DEBUG_INFORMATION_FORMAT': 'dwarf-with-dsym',
          'ENABLE_NS_ASSERTIONS': 'NO',
          'SWIFT_COMPILATION_MODE': 'wholemodule',
          'SWIFT_OPTIMIZATION_LEVEL': '-O',
      },
  )

  product_refs = []
  all_target_ids = []

  # Write a tiny placeholder source file for MediaPipeSDKStage so Xcode stages all SPM
  # XCFrameworks and swiftmodules into BUILT_PRODUCTS_DIR before static libraries compile,
  # without linking the MediaPipe frameworks into every libSample*.a.
  stage_swift_path = os.path.join(GENERATED_DIR, 'MediaPipeSDKStage.swift')
  stage_swift_src = '// Generated by generate_project.py. Stages SPM products for sample modules.\n'
  os.makedirs(GENERATED_DIR, exist_ok=True)
  if not os.path.isfile(stage_swift_path) or open(stage_swift_path, encoding='utf-8').read() != stage_swift_src:
    with open(stage_swift_path, 'w', encoding='utf-8') as f:
      f.write(stage_swift_src)

  # -------------------------------------------------------------------------
  # 0. MediaPipeSDKStage (unlinked staging target for SPM modules/frameworks)
  # -------------------------------------------------------------------------
  stage_target_id = pbx_id('target:MediaPipeSDKStage')
  stage_prod_ref = add_product_ref('MediaPipeSDKStage', 'libMediaPipeSDKStage.a', 'archive.ar')
  product_refs.append(stage_prod_ref)
  all_target_ids.append(stage_target_id)

  stage_file_id = add_file_ref('generated/MediaPipeSDKStage.swift', 'generated/MediaPipeSDKStage.swift', 'sourcecode.swift')
  stage_src_bf = add_source_build_file('MediaPipeSDKStage', stage_file_id, 'MediaPipeSDKStage.swift')
  stage_ui_dep, stage_ui_bf = add_pkg_dep('MediaPipeSDKStage', ios_common_pkg_id, 'MediaPipeSampleUI')
  # MediaPipeTasksCommon holds the shared types; each task module (Vision, Text, ...) is a product
  # of its own, so the stage target and the app take every product that a selected sample links.
  mp_product_names = sorted({p for s in samples for p in s['mp_products']} | {'MediaPipeTasksCommon'})
  stage_mp = [add_pkg_dep('MediaPipeSDKStage', mp_pkg_id, name) for name in mp_product_names]

  stage_src_phase = pbx_id('phase:src:MediaPipeSDKStage')
  sources_phases.append(
      f'\t\t{stage_src_phase} /* Sources */ = {{\n'
      f'\t\t\tisa = PBXSourcesBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n\t\t\t\t{stage_src_bf},\n\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  stage_fw_phase = pbx_id('phase:fw:MediaPipeSDKStage')
  frameworks_phases.append(
      f'\t\t{stage_fw_phase} /* Frameworks */ = {{\n'
      f'\t\t\tisa = PBXFrameworksBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n\t\t\t\t{stage_ui_bf},\n'
      + ''.join(f'\t\t\t\t{bf},\n' for _, bf in stage_mp)
      + f'\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  stage_cfg = {
      'DEFINES_MODULE': 'YES',
      deployment_key: deployment_version,
      'PRODUCT_MODULE_NAME': 'MediaPipeSDKStage',
      'PRODUCT_NAME': '$(TARGET_NAME)',
      'SKIP_INSTALL': 'YES',
      'SWIFT_VERSION': '6.0',
  }
  stage_cfg_list = add_configs('MediaPipeSDKStage', 'PBXNativeTarget "MediaPipeSDKStage"', stage_cfg, stage_cfg)
  native_targets.append(
      f'\t\t{stage_target_id} /* MediaPipeSDKStage */ = {{\n'
      f'\t\t\tisa = PBXNativeTarget;\n'
      f'\t\t\tbuildConfigurationList = {stage_cfg_list};\n'
      f'\t\t\tbuildPhases = (\n'
      f'\t\t\t\t{stage_src_phase} /* Sources */,\n'
      f'\t\t\t\t{stage_fw_phase} /* Frameworks */,\n'
      f'\t\t\t);\n'
      f'\t\t\tbuildRules = (\n\t\t\t);\n'
      f'\t\t\tdependencies = (\n\t\t\t);\n'
      f'\t\t\tname = MediaPipeSDKStage;\n'
      f'\t\t\tpackageProductDependencies = (\n'
      f'\t\t\t\t{stage_ui_dep},\n'
      + ''.join(f'\t\t\t\t{dep},\n' for dep, _ in stage_mp)
      + f'\t\t\t);\n'
      f'\t\t\tproductName = MediaPipeSDKStage;\n'
      f'\t\t\tproductReference = {stage_prod_ref};\n'
      f'\t\t\tproductType = "com.apple.product-type.library.static";\n'
      f'\t\t}};'
  )

  # -------------------------------------------------------------------------
  # 1. ValidationRunner static library target
  # -------------------------------------------------------------------------
  runner_target_id = pbx_id('target:ValidationRunner')
  runner_prod_ref = add_product_ref('ValidationRunner', 'libValidationRunner.a', 'archive.ar')
  product_refs.append(runner_prod_ref)
  all_target_ids.append(runner_target_id)

  runner_swift = sorted(glob.glob(os.path.join(IOS_VAL_DIR, 'runner', '*.swift')))
  runner_file_ids = []
  runner_src_bfs = []
  for path in runner_swift:
    rel = os.path.relpath(path, IOS_VAL_DIR)
    fid = add_file_ref(rel, rel, 'sourcecode.swift')
    runner_file_ids.append(fid)
    runner_src_bfs.append(add_source_build_file('ValidationRunner', fid, os.path.basename(rel)))
  add_group(runner_group_id, 'runner', runner_file_ids)

  runner_stage_dep = add_target_dep('ValidationRunner', stage_target_id, 'MediaPipeSDKStage')

  runner_src_phase = pbx_id('phase:src:ValidationRunner')
  sources_phases.append(
      f'\t\t{runner_src_phase} /* Sources */ = {{\n'
      f'\t\t\tisa = PBXSourcesBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n' + ''.join(f'\t\t\t\t{b},\n' for b in runner_src_bfs) + '\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  runner_fw_phase = pbx_id('phase:fw:ValidationRunner')
  frameworks_phases.append(
      f'\t\t{runner_fw_phase} /* Frameworks */ = {{\n'
      f'\t\t\tisa = PBXFrameworksBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  runner_cfg = {
      'DEFINES_MODULE': 'YES',
      'FRAMEWORK_SEARCH_PATHS': ['$(inherited)', '$(BUILT_PRODUCTS_DIR)'],
      deployment_key: deployment_version,
      'PRODUCT_MODULE_NAME': 'ValidationRunner',
      'PRODUCT_NAME': '$(TARGET_NAME)',
      'SKIP_INSTALL': 'YES',
      'SWIFT_INCLUDE_PATHS': ['$(inherited)', '$(BUILT_PRODUCTS_DIR)'],
      'SWIFT_VERSION': '6.0',
  }
  runner_cfg_list = add_configs('ValidationRunner', 'PBXNativeTarget "ValidationRunner"', runner_cfg, runner_cfg)
  native_targets.append(
      f'\t\t{runner_target_id} /* ValidationRunner */ = {{\n'
      f'\t\t\tisa = PBXNativeTarget;\n'
      f'\t\t\tbuildConfigurationList = {runner_cfg_list};\n'
      f'\t\t\tbuildPhases = (\n'
      f'\t\t\t\t{runner_src_phase} /* Sources */,\n'
      f'\t\t\t\t{runner_fw_phase} /* Frameworks */,\n'
      f'\t\t\t);\n'
      f'\t\t\tbuildRules = (\n\t\t\t);\n'
      f'\t\t\tdependencies = (\n\t\t\t\t{runner_stage_dep},\n\t\t\t);\n'
      f'\t\t\tname = ValidationRunner;\n'
      f'\t\t\tproductName = ValidationRunner;\n'
      f'\t\t\tproductReference = {runner_prod_ref};\n'
      f'\t\t\tproductType = "com.apple.product-type.library.static";\n'
      f'\t\t}};'
  )

  # -------------------------------------------------------------------------
  # 2. One static library target per selected iOS sample (in-place sources!)
  # -------------------------------------------------------------------------
  sample_group_ids = []
  sample_target_info = []

  for s in samples:
    mod = s['module_name']
    t_id = pbx_id(f'target:{mod}')
    p_ref = add_product_ref(mod, f'lib{mod}.a', 'archive.ar')
    product_refs.append(p_ref)
    all_target_ids.append(t_id)
    sample_target_info.append((mod, t_id, p_ref))

    s_file_ids = []
    s_src_bfs = []
    for path in s['swift_files'] + [s['adapter_file']]:
      rel = os.path.relpath(path, IOS_VAL_DIR)
      fid = add_file_ref(f'{mod}:{rel}', rel, 'sourcecode.swift')
      s_file_ids.append(fid)
      s_src_bfs.append(add_source_build_file(mod, fid, os.path.basename(rel)))

    sg_id = pbx_id(f'group:sample:{mod}')
    add_group(sg_id, mod, s_file_ids)
    sample_group_ids.append(sg_id)

    runner_dep_for_sample = add_target_dep(mod, runner_target_id, 'ValidationRunner')

    s_src_phase = pbx_id(f'phase:src:{mod}')
    sources_phases.append(
        f'\t\t{s_src_phase} /* Sources */ = {{\n'
        f'\t\t\tisa = PBXSourcesBuildPhase;\n'
        f'\t\t\tbuildActionMask = 2147483647;\n'
        f'\t\t\tfiles = (\n' + ''.join(f'\t\t\t\t{b},\n' for b in s_src_bfs) + '\t\t\t);\n'
        f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
        f'\t\t}};'
    )
    s_fw_phase = pbx_id(f'phase:fw:{mod}')
    frameworks_phases.append(
        f'\t\t{s_fw_phase} /* Frameworks */ = {{\n'
        f'\t\t\tisa = PBXFrameworksBuildPhase;\n'
        f'\t\t\tbuildActionMask = 2147483647;\n'
        f'\t\t\tfiles = (\n\t\t\t);\n'
        f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
        f'\t\t}};'
    )
    s_cfg = {
        'DEFINES_MODULE': 'YES',
        'FRAMEWORK_SEARCH_PATHS': ['$(inherited)', '$(BUILT_PRODUCTS_DIR)'],
        deployment_key: deployment_version,
        'PRODUCT_MODULE_NAME': mod,
        'PRODUCT_NAME': '$(TARGET_NAME)',
        'SKIP_INSTALL': 'YES',
        'SWIFT_INCLUDE_PATHS': ['$(inherited)', '$(BUILT_PRODUCTS_DIR)'],
        'SWIFT_VERSION': '6.0',
    }
    s_cfg_list = add_configs(mod, f'PBXNativeTarget "{mod}"', s_cfg, s_cfg)
    native_targets.append(
        f'\t\t{t_id} /* {mod} */ = {{\n'
        f'\t\t\tisa = PBXNativeTarget;\n'
        f'\t\t\tbuildConfigurationList = {s_cfg_list};\n'
        f'\t\t\tbuildPhases = (\n'
        f'\t\t\t\t{s_src_phase} /* Sources */,\n'
        f'\t\t\t\t{s_fw_phase} /* Frameworks */,\n'
        f'\t\t\t);\n'
        f'\t\t\tbuildRules = (\n\t\t\t);\n'
        f'\t\t\tdependencies = (\n\t\t\t\t{runner_dep_for_sample},\n\t\t\t);\n'
        f'\t\t\tname = {mod};\n'
        f'\t\t\tproductName = {mod};\n'
        f'\t\t\tproductReference = {p_ref};\n'
        f'\t\t\tproductType = "com.apple.product-type.library.static";\n'
        f'\t\t}};'
    )

  add_group(samples_group_id, 'Samples', sample_group_ids)

  # -------------------------------------------------------------------------
  # 3. MediaPipeValidation iOS App target
  # -------------------------------------------------------------------------
  app_target_id = pbx_id('target:MediaPipeValidation')
  app_prod_ref = add_product_ref('MediaPipeValidation', 'MediaPipeValidation.app', 'wrapper.application')
  product_refs.append(app_prod_ref)
  all_target_ids.append(app_target_id)

  app_swift = sorted(glob.glob(os.path.join(IOS_VAL_DIR, 'app', '*.swift')))
  app_file_ids = []
  app_src_bfs = []
  for path in app_swift:
    rel = os.path.relpath(path, IOS_VAL_DIR)
    fid = add_file_ref(rel, rel, 'sourcecode.swift')
    app_file_ids.append(fid)
    app_src_bfs.append(add_source_build_file('MediaPipeValidation', fid, os.path.basename(rel)))
  info_plist_fid = add_file_ref('app/Info.plist', 'app/Info.plist', 'text.plist.xml')
  app_file_ids.append(info_plist_fid)
  add_group(app_group_id, 'app', app_file_ids)

  reg_fid = add_file_ref('generated/GeneratedRegistry.swift', 'generated/GeneratedRegistry.swift', 'sourcecode.swift')
  app_src_bfs.append(add_source_build_file('MediaPipeValidation', reg_fid, 'GeneratedRegistry.swift'))
  val_folder_fid = add_file_ref('generated/assets/validation', 'generated/assets/validation', 'folder')
  val_folder_res_bf = add_resource_build_file('MediaPipeValidation', val_folder_fid, 'validation')
  add_group(generated_group_id, 'generated', [stage_file_id, reg_fid, val_folder_fid])

  app_tdeps = [add_target_dep('MediaPipeValidation', runner_target_id, 'ValidationRunner')]
  app_fw_bfs = [add_framework_file_ref('MediaPipeValidation', runner_prod_ref, 'libValidationRunner.a')]
  for mod, t_id, p_ref in sample_target_info:
    app_tdeps.append(add_target_dep('MediaPipeValidation', t_id, mod))
    app_fw_bfs.append(add_framework_file_ref('MediaPipeValidation', p_ref, f'lib{mod}.a'))

  # Link MediaPipeSampleUI and the MediaPipe products ONCE, into the app executable: the task
  # modules the samples import, and MediaPipeTasksCommon with its system framework linker flags.
  app_pkg_deps = []
  ui_dep, ui_bf = add_pkg_dep('MediaPipeValidation', ios_common_pkg_id, 'MediaPipeSampleUI')
  app_pkg_deps.append(ui_dep)
  app_fw_bfs.append(ui_bf)
  for name in mp_product_names:
    mp_dep, mp_bf = add_pkg_dep('MediaPipeValidation', mp_pkg_id, name)
    app_pkg_deps.append(mp_dep)
    app_fw_bfs.append(mp_bf)

  app_src_phase = pbx_id('phase:src:MediaPipeValidation')
  sources_phases.append(
      f'\t\t{app_src_phase} /* Sources */ = {{\n'
      f'\t\t\tisa = PBXSourcesBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n' + ''.join(f'\t\t\t\t{b},\n' for b in app_src_bfs) + '\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  app_fw_phase = pbx_id('phase:fw:MediaPipeValidation')
  frameworks_phases.append(
      f'\t\t{app_fw_phase} /* Frameworks */ = {{\n'
      f'\t\t\tisa = PBXFrameworksBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n' + ''.join(f'\t\t\t\t{b},\n' for b in app_fw_bfs) + '\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  app_res_phase = pbx_id('phase:res:MediaPipeValidation')
  resources_phases.append(
      f'\t\t{app_res_phase} /* Resources */ = {{\n'
      f'\t\t\tisa = PBXResourcesBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n\t\t\t\t{val_folder_res_bf},\n\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )

  if is_macos:
    app_cfg = {
        'ARCHS': 'arm64',
        'CODE_SIGN_STYLE': 'Automatic',
        'CURRENT_PROJECT_VERSION': '1',
        'DEVELOPMENT_TEAM': options.team_id or '',
        'ENABLE_APP_SANDBOX': 'NO',
        'EXCLUDED_ARCHS': 'x86_64',
        'GENERATE_INFOPLIST_FILE': 'NO',
        'INFOPLIST_FILE': 'app/Info.plist',
        'LD_RUNPATH_SEARCH_PATHS': ['$(inherited)', '@executable_path/../Frameworks'],
        'MACOSX_DEPLOYMENT_TARGET': '14.0',
        'MARKETING_VERSION': '1.0',
        'PRODUCT_BUNDLE_IDENTIFIER': options.bundle_id,
        'PRODUCT_MODULE_NAME': 'MediaPipeValidation',
        'PRODUCT_NAME': '$(TARGET_NAME)',
        'SDKROOT': 'macosx',
        'SUPPORTED_PLATFORMS': 'macosx',
        'SWIFT_VERSION': '6.0',
    }
  else:
    app_cfg = {
        'CODE_SIGN_STYLE': 'Automatic',
        'CURRENT_PROJECT_VERSION': '1',
        'DEVELOPMENT_TEAM': options.team_id or '',
        'GENERATE_INFOPLIST_FILE': 'NO',
        'INFOPLIST_FILE': 'app/Info.plist',
        'IPHONEOS_DEPLOYMENT_TARGET': '18.0',
        'LD_RUNPATH_SEARCH_PATHS': ['$(inherited)', '@executable_path/Frameworks'],
        'MARKETING_VERSION': '1.0',
        'PRODUCT_BUNDLE_IDENTIFIER': options.bundle_id,
        'PRODUCT_MODULE_NAME': 'MediaPipeValidation',
        'PRODUCT_NAME': '$(TARGET_NAME)',
        'SWIFT_VERSION': '6.0',
        'TARGETED_DEVICE_FAMILY': '1,2',
    }
  app_cfg_list = add_configs('MediaPipeValidation', 'PBXNativeTarget "MediaPipeValidation"', app_cfg, app_cfg)
  native_targets.append(
      f'\t\t{app_target_id} /* MediaPipeValidation */ = {{\n'
      f'\t\t\tisa = PBXNativeTarget;\n'
      f'\t\t\tbuildConfigurationList = {app_cfg_list};\n'
      f'\t\t\tbuildPhases = (\n'
      f'\t\t\t\t{app_src_phase} /* Sources */,\n'
      f'\t\t\t\t{app_fw_phase} /* Frameworks */,\n'
      f'\t\t\t\t{app_res_phase} /* Resources */,\n'
      f'\t\t\t);\n'
      f'\t\t\tbuildRules = (\n\t\t\t);\n'
      f'\t\t\tdependencies = (\n'
      + ''.join(f'\t\t\t\t{d},\n' for d in app_tdeps)
      + '\t\t\t);\n'
      f'\t\t\tname = MediaPipeValidation;\n'
      f'\t\t\tpackageProductDependencies = (\n'
      + ''.join(f'\t\t\t\t{d},\n' for d in app_pkg_deps)
      + '\t\t\t);\n'
      f'\t\t\tproductName = MediaPipeValidation;\n'
      f'\t\t\tproductReference = {app_prod_ref};\n'
      f'\t\t\tproductType = "com.apple.product-type.application";\n'
      f'\t\t}};'
  )

  # -------------------------------------------------------------------------
  # 4. MediaPipeValidationTests (hosted XCTest target — NO MediaPipe linkage!)
  # -------------------------------------------------------------------------
  test_target_id = pbx_id('target:MediaPipeValidationTests')
  test_prod_ref = add_product_ref(
      'MediaPipeValidationTests', 'MediaPipeValidationTests.xctest', 'wrapper.cfbundle'
  )
  product_refs.append(test_prod_ref)
  all_target_ids.append(test_target_id)

  test_swift = sorted(glob.glob(os.path.join(IOS_VAL_DIR, 'tests', '*.swift')))
  test_file_ids = []
  test_src_bfs = []
  for path in test_swift:
    rel = os.path.relpath(path, IOS_VAL_DIR)
    fid = add_file_ref(rel, rel, 'sourcecode.swift')
    test_file_ids.append(fid)
    test_src_bfs.append(add_source_build_file('MediaPipeValidationTests', fid, os.path.basename(rel)))
  add_group(tests_group_id, 'tests', test_file_ids)

  test_tdeps = [
      add_target_dep('MediaPipeValidationTests', app_target_id, 'MediaPipeValidation'),
      add_target_dep('MediaPipeValidationTests', runner_target_id, 'ValidationRunner'),
  ]
  test_src_phase = pbx_id('phase:src:MediaPipeValidationTests')
  sources_phases.append(
      f'\t\t{test_src_phase} /* Sources */ = {{\n'
      f'\t\t\tisa = PBXSourcesBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n' + ''.join(f'\t\t\t\t{b},\n' for b in test_src_bfs) + '\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  test_fw_phase = pbx_id('phase:fw:MediaPipeValidationTests')
  frameworks_phases.append(
      f'\t\t{test_fw_phase} /* Frameworks */ = {{\n'
      f'\t\t\tisa = PBXFrameworksBuildPhase;\n'
      f'\t\t\tbuildActionMask = 2147483647;\n'
      f'\t\t\tfiles = (\n\t\t\t);\n'
      f'\t\t\trunOnlyForDeploymentPostprocessing = 0;\n'
      f'\t\t}};'
  )
  if is_macos:
    test_cfg = {
        'ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES': 'YES',
        'ARCHS': 'arm64',
        'BUNDLE_LOADER': '$(TEST_HOST)',
        'CODE_SIGN_STYLE': 'Automatic',
        'CURRENT_PROJECT_VERSION': '1',
        'DEVELOPMENT_TEAM': options.team_id or '',
        'EXCLUDED_ARCHS': 'x86_64',
        'GENERATE_INFOPLIST_FILE': 'YES',
        'LD_RUNPATH_SEARCH_PATHS': [
            '$(inherited)',
            '@executable_path/../Frameworks',
            '@loader_path/../Frameworks',
        ],
        'MACOSX_DEPLOYMENT_TARGET': '14.0',
        'MARKETING_VERSION': '1.0',
        'PRODUCT_BUNDLE_IDENTIFIER': f'{options.bundle_id}.tests',
        'PRODUCT_NAME': '$(TARGET_NAME)',
        'SDKROOT': 'macosx',
        'SUPPORTED_PLATFORMS': 'macosx',
        'SWIFT_EMIT_LOC_STRINGS': 'NO',
        'SWIFT_VERSION': '6.0',
        'TEST_HOST': '$(BUILT_PRODUCTS_DIR)/MediaPipeValidation.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/MediaPipeValidation',
    }
  else:
    test_cfg = {
        'ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES': 'YES',
        'BUNDLE_LOADER': '$(TEST_HOST)',
        'CODE_SIGN_STYLE': 'Automatic',
        'CURRENT_PROJECT_VERSION': '1',
        'DEVELOPMENT_TEAM': options.team_id or '',
        'GENERATE_INFOPLIST_FILE': 'YES',
        'IPHONEOS_DEPLOYMENT_TARGET': '18.0',
        'MARKETING_VERSION': '1.0',
        'PRODUCT_BUNDLE_IDENTIFIER': f'{options.bundle_id}.tests',
        'PRODUCT_NAME': '$(TARGET_NAME)',
        'SWIFT_EMIT_LOC_STRINGS': 'NO',
        'SWIFT_VERSION': '6.0',
        'TARGETED_DEVICE_FAMILY': '1,2',
        'TEST_HOST': '$(BUILT_PRODUCTS_DIR)/MediaPipeValidation.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/MediaPipeValidation',
    }
  test_cfg_list = add_configs(
      'MediaPipeValidationTests', 'PBXNativeTarget "MediaPipeValidationTests"', test_cfg, test_cfg
  )
  native_targets.append(
      f'\t\t{test_target_id} /* MediaPipeValidationTests */ = {{\n'
      f'\t\t\tisa = PBXNativeTarget;\n'
      f'\t\t\tbuildConfigurationList = {test_cfg_list};\n'
      f'\t\t\tbuildPhases = (\n'
      f'\t\t\t\t{test_src_phase} /* Sources */,\n'
      f'\t\t\t\t{test_fw_phase} /* Frameworks */,\n'
      f'\t\t\t);\n'
      f'\t\t\tbuildRules = (\n\t\t\t);\n'
      f'\t\t\tdependencies = (\n'
      + ''.join(f'\t\t\t\t{d},\n' for d in test_tdeps)
      + '\t\t\t);\n'
      f'\t\t\tname = MediaPipeValidationTests;\n'
      f'\t\t\tproductName = MediaPipeValidationTests;\n'
      f'\t\t\tproductReference = {test_prod_ref};\n'
      f'\t\t\tproductType = "com.apple.product-type.bundle.unit-test";\n'
      f'\t\t}};'
  )

  add_group(products_group_id, 'Products', product_refs)
  add_group(
      main_group_id,
      'MediaPipeValidation',
      [
          app_group_id,
          runner_group_id,
          samples_group_id,
          tests_group_id,
          generated_group_id,
          products_group_id,
      ],
  )

  pkg_refs_list = [ios_common_pkg_id, mp_pkg_id]
  pbx_sections = [
      '// !$*UTF8*$!',
      '{',
      '\tarchiveVersion = 1;',
      '\tclasses = {',
      '\t};',
      '\tobjectVersion = 56;',
      '\tobjects = {',
      '',
      '/* Begin PBXBuildFile section */',
      *build_files,
      '/* End PBXBuildFile section */',
      '',
      '/* Begin PBXContainerItemProxy section */',
      *container_proxies,
      '/* End PBXContainerItemProxy section */',
      '',
      '/* Begin PBXFileReference section */',
      *file_refs,
      '/* End PBXFileReference section */',
      '',
      '/* Begin PBXFrameworksBuildPhase section */',
      *frameworks_phases,
      '/* End PBXFrameworksBuildPhase section */',
      '',
      '/* Begin PBXGroup section */',
      *groups,
      '/* End PBXGroup section */',
      '',
      '/* Begin PBXNativeTarget section */',
      *native_targets,
      '/* End PBXNativeTarget section */',
      '',
      '/* Begin PBXProject section */',
      f'\t\t{project_id} /* Project object */ = {{',
      '\t\t\tisa = PBXProject;',
      '\t\t\tattributes = {',
      '\t\t\t\tBuildIndependentTargetsInParallel = 1;',
      '\t\t\t\tLastSwiftUpdateCheck = 1600;',
      '\t\t\t\tLastUpgradeCheck = 1600;',
      '\t\t\t\tTargetAttributes = {',
      f'\t\t\t\t\t{test_target_id} = {{',
      f'\t\t\t\t\t\tTestTargetID = {app_target_id};',
      '\t\t\t\t\t};',
      '\t\t\t\t};',
      '\t\t\t};',
      f'\t\t\tbuildConfigurationList = {proj_cfg_list};',
      '\t\t\tcompatibilityVersion = "Xcode 14.0";',
      '\t\t\tdevelopmentRegion = en;',
      '\t\t\thasScannedForEncodings = 0;',
      '\t\t\tknownRegions = (',
      '\t\t\t\ten,',
      '\t\t\t\tBase,',
      '\t\t\t);',
      f'\t\t\tmainGroup = {main_group_id};',
      '\t\t\tpackageReferences = (',
      *[f'\t\t\t\t{pid},' for pid in pkg_refs_list],
      '\t\t\t);',
      f'\t\t\tproductRefGroup = {products_group_id} /* Products */;',
      '\t\t\tprojectDirPath = "";',
      '\t\t\tprojectRoot = "";',
      '\t\t\ttargets = (',
      *[f'\t\t\t\t{tid},' for tid in all_target_ids],
      '\t\t\t);',
      '\t\t};',
      '/* End PBXProject section */',
      '',
      '/* Begin PBXResourcesBuildPhase section */',
      *resources_phases,
      '/* End PBXResourcesBuildPhase section */',
      '',
      '/* Begin PBXSourcesBuildPhase section */',
      *sources_phases,
      '/* End PBXSourcesBuildPhase section */',
      '',
      '/* Begin PBXTargetDependency section */',
      *target_deps,
      '/* End PBXTargetDependency section */',
      '',
      '/* Begin XCBuildConfiguration section */',
      *build_configs,
      '/* End XCBuildConfiguration section */',
      '',
      '/* Begin XCConfigurationList section */',
      *config_lists,
      '/* End XCConfigurationList section */',
      '',
      '/* Begin XCLocalSwiftPackageReference section */',
      *local_pkgs,
      '/* End XCLocalSwiftPackageReference section */',
  ]
  if remote_pkgs:
    pbx_sections.extend([
        '',
        '/* Begin XCRemoteSwiftPackageReference section */',
        *remote_pkgs,
        '/* End XCRemoteSwiftPackageReference section */',
    ])
  pbx_sections.extend([
      '',
      '/* Begin XCSwiftPackageProductDependency section */',
      *pkg_prod_deps,
      '/* End XCSwiftPackageProductDependency section */',
      '\t};',
      f'\trootObject = {project_id} /* Project object */;',
      '}',
      '',
  ])

  pbx_path = os.path.join(XCODEPROJ_DIR, 'project.pbxproj')
  pbx_text = '\n'.join(pbx_sections)
  if not os.path.isfile(pbx_path) or open(pbx_path, encoding='utf-8').read() != pbx_text:
    with open(pbx_path, 'w', encoding='utf-8') as f:
      f.write(pbx_text)

  # Shared scheme for xcodebuild -scheme MediaPipeValidation (build, build-for-testing, test).
  scheme_xml = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "MediaPipeValidation.app"
               BlueprintName = "MediaPipeValidation"
               ReferencedContainer = "container:MediaPipeValidation.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES"
      userAttachmentLifetime = "keepAlways">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{test_target_id}"
               BuildableName = "MediaPipeValidationTests.xctest"
               BlueprintName = "MediaPipeValidationTests"
               ReferencedContainer = "container:MediaPipeValidation.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "MediaPipeValidation.app"
            BlueprintName = "MediaPipeValidation"
            ReferencedContainer = "container:MediaPipeValidation.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "MediaPipeValidation.app"
            BlueprintName = "MediaPipeValidation"
            ReferencedContainer = "container:MediaPipeValidation.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
'''
  scheme_path = os.path.join(
      XCODEPROJ_DIR, 'xcshareddata', 'xcschemes', 'MediaPipeValidation.xcscheme'
  )
  if not os.path.isfile(scheme_path) or open(scheme_path, encoding='utf-8').read() != scheme_xml:
    with open(scheme_path, 'w', encoding='utf-8') as f:
      f.write(scheme_xml)

  return XCODEPROJ_DIR


def parse_args(argv=None):
  parser = argparse.ArgumentParser(
      description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
  )
  parser.add_argument(
      '--platform',
      choices=('ios', 'macos'),
      default='ios',
      help='Target Apple platform for the generated Xcode project (default: ios).',
  )
  parser.add_argument(
      '--tasks',
      default='',
      metavar='LIST',
      help='Comma-separated domains ("vision"), tasks ("face_detector"), or both. Default: all.',
  )
  parser.add_argument(
      '--small-models-only',
      action='store_true',
      help='Export and stage only small-model cases (omits large speech/retrieval/decision models).',
  )
  parser.add_argument(
      '--mediapipe-version',
      default=None,
      metavar='VERSION',
      help='MediaPipe release tag to test (e.g. 1.3.0; resolved to its git commit SHA).',
  )
  parser.add_argument(
      '--mediapipe-branch',
      default=None,
      metavar='BRANCH',
      help='MediaPipe git branch to test (overrides sample default).',
  )
  parser.add_argument(
      '--mediapipe-revision',
      default=None,
      metavar='SHA',
      help='MediaPipe git commit SHA to test (overrides sample default).',
  )
  parser.add_argument(
      '--mediapipe-repo',
      default=None,
      metavar='URL',
      help='MediaPipe Swift package repository URL (overrides sample default).',
  )
  parser.add_argument(
      '--mediapipe-path',
      default=None,
      metavar='DIR',
      help='Local directory containing MediaPipe Package.swift (for local/staging XCFrameworks).',
  )
  parser.add_argument(
      '--bundle-id',
      default='com.google.mediapipe.examples.validation',
      metavar='ID',
      help='Bundle identifier for the validation app.',
  )
  parser.add_argument(
      '--team-id',
      default=os.environ.get('IOS_DEVELOPMENT_TEAM', ''),
      metavar='TEAM',
      help='Apple Development Team ID for physical-device code signing.',
  )
  parser.add_argument(
      '--skip-assets',
      action='store_true',
      help='Regenerate the Xcode project and registry without re-staging assets.',
  )
  args = parser.parse_args(argv)
  override_count = sum(
      bool(x)
      for x in (args.mediapipe_path, args.mediapipe_version, args.mediapipe_branch, args.mediapipe_revision)
  )
  if override_count > 1:
    parser.error('Specify at most one of --mediapipe-path, --mediapipe-version, --mediapipe-branch, --mediapipe-revision')
  return args


def main(argv=None) -> int:
  options = parse_args(argv)
  samples, default_spm = discover_samples(options.tasks, not options.small_models_only)
  mp_spm = resolve_mediapipe_spm(options, default_spm)

  if not options.skip_assets:
    exported = stage_validation_assets(samples, mp_spm, options)
    print(
        f'Staged {len(exported["cases"])} cases for {len(samples)} iOS samples in '
        f'{os.path.relpath(ASSETS_VALIDATION_DIR, REPO_DIR)}',
        flush=True,
    )
  reg_path = write_generated_registry(samples)
  proj_path = generate_xcodeproj(samples, mp_spm, options)
  print(f'Generated {os.path.relpath(reg_path, REPO_DIR)}', flush=True)
  print(f'Generated {os.path.relpath(proj_path, REPO_DIR)} ({len(samples)} sample modules, {options.platform})', flush=True)
  return 0


if __name__ == '__main__':
  sys.exit(main())
