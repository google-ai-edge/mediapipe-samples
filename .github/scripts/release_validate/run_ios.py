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
"""Runs the release validation of the Apple samples on an iPhone, Simulator, or Mac.

  # Build and run on a connected physical iPhone (OmniLab Mac host or local Mac):
  python3 .github/scripts/release_validate/run_ios.py --build --team-id <TEAM_ID>
  python3 .github/scripts/release_validate/run_ios.py --app MediaPipeValidation.ipa --device <UDID>

  # Build and run on an iOS Simulator:
  python3 .github/scripts/release_validate/run_ios.py --build --simulator

  # Build and run natively on Apple Silicon macOS 14+ (arm64):
  python3 .github/scripts/release_validate/run_ios.py --build --macos --small-models-only

  # Validate a specific MediaPipe release tag, branch, revision, or local checkout:
  python3 .github/scripts/release_validate/run_ios.py --build --mediapipe-version 1.3.0
  python3 .github/scripts/release_validate/run_ios.py --build --mediapipe-path /path/to/mediapipe

  # OmniLab / Mobile Harness XCTest artifacts:
  python3 .github/scripts/release_validate/run_ios.py --build-only --build-for-testing --unsigned
  python3 .github/scripts/release_validate/run_ios.py --judge-xcresult path/to/Test.xcresult
  python3 .github/scripts/release_validate/run_ios.py --judge-results-dir path/to/out/

The device runs the validation app (ios-validation/), one app that holds every
sample and the cases of the spec. This script installs it, launches each
case in a fresh process (via "xcrun devicectl" on physical iOS devices,
"xcrun simctl" on iOS Simulators, or directly as a subprocess with `--macos`),
pulls what the sample showed (result.json, screenshot.png, device.log), checks
that against the ground truth of the spec with the verifiers shared by Python
and Android, and writes the same report to --report-dir. The exit code is 0
only if every case passed.

It needs Xcode command-line tools (xcrun, xcodebuild) and nothing but the Python
standard library.
"""

from __future__ import annotations

import argparse
import contextlib
import datetime
import glob
import hashlib
import json
import os
import pathlib
import platform as host_platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile

sys.dont_write_bytecode = True

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_DIR = os.path.abspath(os.path.join(SCRIPT_DIR, '..', '..', '..'))
sys.path.insert(0, SCRIPT_DIR)

import policy  # pylint: disable=g-import-not-at-top,wrong-import-position
import report  # pylint: disable=wrong-import-position
import self_test  # pylint: disable=wrong-import-position
import spec  # pylint: disable=wrong-import-position

PLATFORM = 'ios'
APP_DIR = os.path.join(REPO_DIR, 'ios-validation')
DEFAULT_BUNDLE_ID = 'com.google.mediapipe.examples.validation'
DELEGATE_SWITCH_MARKER = '=== VALIDATION_DELEGATE_SWITCH ==='
REMOTE_RESULTS_REL = 'Documents/validation/out'

# Lines in native iOS stderr that carry MediaPipe / LiteRT error details.
_ERROR_PATTERNS = re.compile(
    r'(?:^E\d{4}\s|\bERROR\b|\bFAIL(?:ED)?\b|Only CPU delegate|not supported by the macOS/iOS GPU delegate|'
    r'Quantized tensors are not supported|Failed to modify graph|Cannot compute cosine similarity|'
    r'Attempting to use a delegate that only supports static-sized tensors|'
    r'TFLGpuDelegateBindMetalBufferToTensor|TfLiteMetalDelegate|'
    r'Following operations are not supported by GPU delegate|'
    r'ABSL_CHECK|Fatal error|SIGABRT|EXC_BAD_ACCESS)',
    re.I,
)
_NOISY_IOS_PREFIXES = (
    'nw_',
    'fopen failed for data file',
    'Errors found! Invalidating cache',
    'CoreSVG has logged an error',
    'objc[',
)


def parse_options(argv):
  parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
  parser.add_argument('--app', default=None, metavar='PATH',
                      help='Prebuilt MediaPipeValidation.app or .ipa to install. Default: built in ios-validation/build/.')
  parser.add_argument('--build', action='store_true',
                      help='Generate the Xcode project and build MediaPipeValidation.app first.')
  parser.add_argument('--build-only', action='store_true',
                      help='Generate and build the app (or test bundle with --build-for-testing) and exit without running.')
  parser.add_argument('--build-for-testing', action='store_true',
                      help='With --build / --build-only: run xcodebuild build-for-testing (emits .xctestrun for OmniLab).')
  parser.add_argument('--export-ipa', default=None, metavar='FILE',
                      help='With --build / --build-only (iphoneos): zip the built .app into an .ipa archive at FILE.')
  parser.add_argument('--mediapipe-version', default=None, metavar='VERSION',
                      help='With --build: MediaPipe release tag under test (resolved to commit SHA).')
  parser.add_argument('--mediapipe-branch', default=None, metavar='BRANCH',
                      help='With --build: MediaPipe git branch under test.')
  parser.add_argument('--mediapipe-revision', default=None, metavar='SHA',
                      help='With --build: MediaPipe git commit SHA under test.')
  parser.add_argument('--mediapipe-repo', default=None, metavar='URL',
                      help='With --build: MediaPipe Swift package repository URL.')
  parser.add_argument('--mediapipe-path', default=None, metavar='DIR',
                      help='With --build: local directory containing MediaPipe Package.swift.')
  parser.add_argument('--device', default=os.environ.get('IOS_DEVICE_UDID'), metavar='ID',
                      help='Physical iOS device UDID, devicectl identifier, or name. Default: $IOS_DEVICE_UDID or the only connected iPhone.')
  parser.add_argument('--simulator', nargs='?', const='AUTO', default=None, metavar='ID',
                      help='Run on an iOS Simulator instead of a physical device (optional simulator UDID or name).')
  parser.add_argument('--macos', action='store_true',
                      help='Build and run natively on Apple Silicon macOS 14+ (arm64).')
  parser.add_argument('--bundle-id', default=DEFAULT_BUNDLE_ID, metavar='ID',
                      help=f'Bundle identifier of the validation app. Default: {DEFAULT_BUNDLE_ID}.')
  parser.add_argument('--team-id', default=os.environ.get('IOS_DEVELOPMENT_TEAM', ''), metavar='TEAM',
                      help='Apple Development Team ID for physical-device signing (default: $IOS_DEVELOPMENT_TEAM).')
  parser.add_argument('--code-sign-identity', default='', metavar='IDENTITY',
                      help='Optional explicit CODE_SIGN_IDENTITY for xcodebuild.')
  parser.add_argument('--provisioning-profile', default='', metavar='SPEC',
                      help='Optional explicit PROVISIONING_PROFILE_SPECIFIER for xcodebuild.')
  parser.add_argument('--unsigned', action='store_true',
                      help='Build with CODE_SIGNING_ALLOWED=NO (for simulator, build checks, or OmniLab re-signing).')
  parser.add_argument('--no-install', action='store_true',
                      help='Use the validation app that is already installed on the device.')
  parser.add_argument('--tasks', default='', metavar='LIST',
                      help='Comma-separated domains ("vision"), tasks ("face_detector") or both ("text/text_embedder"). Default: all.')
  parser.add_argument('--delegates', default=None, metavar='LIST',
                      help='Comma-separated delegates to validate. Default: cpu,gpu (or cpu with --cpu-only).')
  parser.add_argument('--cpu-only', action='store_true', help='Run only the CPU delegate cases.')
  parser.add_argument('--small-models-only', action='store_true',
                      help='Leave out the cases of the large models (speech recognition/synthesis, retrieval, decision).')
  parser.add_argument('--report-dir', default=None, metavar='DIR',
                      help='Report output directory (default: release-validation-report-macos with --macos, '
                           'else release-validation-report-ios). It is deleted and written anew.')
  parser.add_argument('--timeout', type=int, default=600, metavar='SECONDS', help='Time limit of one case.')
  parser.add_argument('--allow-unconfirmed-gpu', action='store_true',
                      help='Do not fail the run for GPU cases whose output is correct but whose log shows no Metal GPU delegate.')
  parser.add_argument('--judge-results-dir', default=None, metavar='DIR',
                      help='Judge a pre-collected Documents/validation/out directory (e.g. from OmniLab) without running on a device.')
  parser.add_argument('--judge-xcresult', default=None, metavar='PATH',
                      help='Extract validation attachments from an .xcresult bundle and judge them without running on a device.')
  parser.add_argument('--list', action='store_true', help='Print the cases that would run, and exit.')
  options = parser.parse_args(argv)

  raw = 'cpu' if options.cpu_only and options.delegates is None else (options.delegates or 'cpu,gpu')
  options.delegates = [d.strip().upper() for d in raw.split(',') if d.strip()]
  if options.cpu_only and options.delegates != ['CPU']:
    parser.error(f'--cpu-only cannot be combined with --delegates {raw}')
  unknown = [d for d in options.delegates if d not in spec.DELEGATES]
  if unknown or not options.delegates:
    parser.error(f"--delegates must list cpu and/or gpu, got: {', '.join(unknown) or 'nothing'}")
  unknown = spec.unknown_task_filters(options.tasks)
  if unknown:
    parser.error(f"unknown task or domain in --tasks: {', '.join(unknown)}")
  if options.build_only:
    options.build = True
  if options.no_install and (options.build or options.app):
    parser.error('--no-install cannot be combined with --build or --app')
  mp_overrides = [options.mediapipe_version, options.mediapipe_branch, options.mediapipe_revision,
                  options.mediapipe_repo, options.mediapipe_path]
  if any(mp_overrides) and not options.build:
    parser.error('--mediapipe-* flags require --build or --build-only')
  if options.device and options.simulator is not None:
    parser.error('--device cannot be combined with --simulator')
  if options.macos and options.device:
    parser.error('--macos cannot be combined with --device')
  if options.macos and options.simulator is not None:
    parser.error('--macos cannot be combined with --simulator')
  if options.macos and options.export_ipa:
    parser.error('--export-ipa requires a physical iOS (iphoneos) build, not --macos')
  if options.macos and options.no_install:
    parser.error('--no-install cannot be combined with --macos')
  if options.judge_results_dir and options.judge_xcresult:
    parser.error('Specify at most one of --judge-results-dir and --judge-xcresult')
  if options.export_ipa and options.simulator is not None:
    parser.error('--export-ipa requires a physical iOS (iphoneos) build, not --simulator')
  if options.report_dir is None:
    options.report_dir = os.path.join(
        REPO_DIR, 'release-validation-report-macos' if options.macos else 'release-validation-report-ios'
    )
  options.report_dir = os.path.abspath(options.report_dir)
  if options.app:
    options.app = os.path.abspath(options.app)
  if options.export_ipa:
    options.export_ipa = os.path.abspath(options.export_ipa)
  return options


def log(message=''):
  print(message, flush=True)


def run(command, **kwargs):
  return subprocess.run(command, capture_output=True, text=True, encoding='utf-8', errors='replace',
                        check=False, **kwargs)


def derived_data_dir(is_simulator: bool = False, is_macos: bool = False) -> str:
  if is_macos:
    subdir = 'DerivedData-macos'
  elif is_simulator:
    subdir = 'DerivedData-sim'
  else:
    subdir = 'DerivedData-ios'
  return os.path.join(APP_DIR, 'build', subdir)


def default_app_path(is_simulator: bool = False, is_macos: bool = False) -> str:
  if is_macos:
    sdk = 'Debug'
  elif is_simulator:
    sdk = 'Debug-iphonesimulator'
  else:
    sdk = 'Debug-iphoneos'
  return os.path.join(
      derived_data_dir(is_simulator=is_simulator, is_macos=is_macos),
      'Build',
      'Products',
      sdk,
      'MediaPipeValidation.app',
  )


class PhysicalDevice:
  """A physical iOS device controlled via `xcrun devicectl` (OmniLab Mac host or local USB)."""

  def __init__(self, identifier: str, udid: str, name: str, model: str, os_version: str, bundle_id: str):
    self.identifier = identifier
    self.udid = udid
    self.name = name
    self.model = model
    self.os_version = os_version
    self.bundle_id = bundle_id
    self.is_simulator = False
    self.is_macos = False

  @property
  def label(self) -> str:
    return f'{self.name} ({self.model}, {self.udid})'

  def install(self, app_path: str) -> tuple[bool, str]:
    completed = run(['xcrun', 'devicectl', 'device', 'install', 'app', '--device', self.identifier, app_path],
                    timeout=1800)
    return completed.returncode == 0, (completed.stdout + completed.stderr).strip()

  def launch_command(self, args: list[str]) -> list[str]:
    return [
        'xcrun', 'devicectl', 'device', 'process', 'launch',
        '--device', self.identifier,
        '--terminate-existing',
        '--console',
        '--activate',
        self.bundle_id,
        '--',
        *args,
    ]

  def launch(self, args: list[str], timeout: int) -> tuple[str, int, bool]:
    cmd = self.launch_command(args)
    try:
      completed = run(cmd, timeout=timeout)
      return completed.stdout + completed.stderr, completed.returncode, False
    except subprocess.TimeoutExpired as exc:
      partial = ''
      if exc.stdout:
        partial += exc.stdout.decode('utf-8', errors='replace') if isinstance(exc.stdout, bytes) else exc.stdout
      if exc.stderr:
        partial += exc.stderr.decode('utf-8', errors='replace') if isinstance(exc.stderr, bytes) else exc.stderr
      # Terminate any hung instance by re-invoking with --terminate-existing on a quick export or kill.
      self._terminate_app()
      return partial, -1, True

  def _terminate_app(self):
    # Best-effort cleanup of a timed-out process on the physical device.
    with tempfile.NamedTemporaryFile(suffix='.json', delete=False) as tf:
      json_path = tf.name
    try:
      res = run(['xcrun', 'devicectl', 'device', 'info', 'processes', '--device', self.identifier,
                 '--json-output', json_path], timeout=30)
      if res.returncode == 0 and os.path.isfile(json_path):
        data = json.load(open(json_path, encoding='utf-8'))
        for proc in data.get('result', {}).get('runningProcesses', []):
          exe = proc.get('executable') or ''
          if 'MediaPipeValidation.app' in exe and proc.get('processIdentifier'):
            run(['xcrun', 'devicectl', 'device', 'process', 'terminate', '--device', self.identifier,
                 '--pid', str(proc['processIdentifier'])], timeout=30)
    except Exception:  # pylint: disable=broad-except
      pass
    finally:
      if os.path.exists(json_path):
        os.remove(json_path)

  def pull(self, remote_rel_path: str, local_path: str) -> bool:
    os.makedirs(os.path.dirname(local_path), exist_ok=True)
    completed = run([
        'xcrun', 'devicectl', 'device', 'copy', 'from',
        '--device', self.identifier,
        '--domain-type', 'appDataContainer',
        '--domain-identifier', self.bundle_id,
        '--source', remote_rel_path,
        '--destination', local_path,
    ], timeout=120)
    return completed.returncode == 0 and os.path.isfile(local_path)

  def clear_remote_out(self):
    # Each case overwrites its own <id>.{json,png,log}; remove stale files via copy --remove if needed.
    pass

  def command_display(self, case_id: str) -> str:
    return (f"xcrun devicectl device process launch --device {self.identifier} "
            f"--terminate-existing --console --activate {self.bundle_id} -- --case {case_id}")


class SimulatorDevice:
  """An iOS Simulator controlled via `xcrun simctl`."""

  def __init__(self, udid: str, name: str, runtime: str, bundle_id: str):
    self.identifier = udid
    self.udid = udid
    self.name = name
    self.model = f'{name} Simulator'
    self.os_version = runtime
    self.bundle_id = bundle_id
    self.is_simulator = True
    self.is_macos = False

  @property
  def label(self) -> str:
    return f'{self.name} Simulator ({self.os_version}, {self.udid})'

  def install(self, app_path: str) -> tuple[bool, str]:
    completed = run(['xcrun', 'simctl', 'install', self.udid, app_path], timeout=600)
    return completed.returncode == 0, (completed.stdout + completed.stderr).strip()

  def launch_command(self, args: list[str]) -> list[str]:
    return [
        'xcrun', 'simctl', 'launch',
        '--terminate-running-process',
        '--console',
        self.udid,
        self.bundle_id,
        *args,
    ]

  def launch(self, args: list[str], timeout: int) -> tuple[str, int, bool]:
    cmd = self.launch_command(args)
    try:
      completed = run(cmd, timeout=timeout)
      return completed.stdout + completed.stderr, completed.returncode, False
    except subprocess.TimeoutExpired as exc:
      partial = ''
      if exc.stdout:
        partial += exc.stdout.decode('utf-8', errors='replace') if isinstance(exc.stdout, bytes) else exc.stdout
      if exc.stderr:
        partial += exc.stderr.decode('utf-8', errors='replace') if isinstance(exc.stderr, bytes) else exc.stderr
      run(['xcrun', 'simctl', 'terminate', self.udid, self.bundle_id], timeout=30)
      return partial, -1, True

  def _container(self) -> str | None:
    completed = run(['xcrun', 'simctl', 'get_app_container', self.udid, self.bundle_id, 'data'], timeout=30)
    if completed.returncode != 0:
      return None
    return completed.stdout.strip()

  def pull(self, remote_rel_path: str, local_path: str) -> bool:
    container = self._container()
    if not container:
      return False
    src = os.path.join(container, remote_rel_path)
    if not os.path.isfile(src):
      return False
    os.makedirs(os.path.dirname(local_path), exist_ok=True)
    shutil.copy2(src, local_path)
    return True

  def clear_remote_out(self):
    container = self._container()
    if container:
      out = os.path.join(container, REMOTE_RESULTS_REL)
      if os.path.isdir(out):
        shutil.rmtree(out, ignore_errors=True)

  def command_display(self, case_id: str) -> str:
    return (f"xcrun simctl launch --terminate-running-process --console "
            f"{self.udid} {self.bundle_id} --case {case_id}")


class MacOSDevice:
  """Native Apple Silicon macOS host running MediaPipeValidation.app directly."""

  def __init__(self, model: str, os_version: str, arch: str, bundle_id: str, output_dir: str):
    self.model = model
    self.os_version = os_version
    self.arch = arch
    self.bundle_id = bundle_id
    self.output_dir = output_dir
    self.app_path: str | None = None
    self.is_simulator = False
    self.is_macos = True

  @property
  def label(self) -> str:
    return f'Mac ({self.model}, {self.os_version}, {self.arch})'

  def executable_path(self) -> str:
    if not self.app_path:
      raise RuntimeError('MacOSDevice.install() must be called before launching.')
    return os.path.join(self.app_path, 'Contents', 'MacOS', 'MediaPipeValidation')

  def install(self, app_path: str) -> tuple[bool, str]:
    if not os.path.isdir(app_path):
      return False, f'{app_path} is not a .app bundle directory'
    exe = os.path.join(app_path, 'Contents', 'MacOS', 'MediaPipeValidation')
    if not os.path.isfile(exe):
      return False, f'Missing macOS executable at {exe}'
    if not os.access(exe, os.X_OK):
      return False, f'macOS executable is not executable: {exe}'
    self.app_path = app_path
    return True, ''

  def launch_command(self, args: list[str]) -> list[str]:
    return [self.executable_path(), *args, '--output-dir', self.output_dir]

  def launch(self, args: list[str], timeout: int) -> tuple[str, int, bool]:
    cmd = self.launch_command(args)
    try:
      completed = run(cmd, timeout=timeout)
      return completed.stdout + completed.stderr, completed.returncode, False
    except subprocess.TimeoutExpired as exc:
      partial = ''
      if exc.stdout:
        partial += exc.stdout.decode('utf-8', errors='replace') if isinstance(exc.stdout, bytes) else exc.stdout
      if exc.stderr:
        partial += exc.stderr.decode('utf-8', errors='replace') if isinstance(exc.stderr, bytes) else exc.stderr
      return partial, -1, True

  def pull(self, remote_rel_path: str, local_path: str) -> bool:
    prefix = REMOTE_RESULTS_REL + '/'
    rel = remote_rel_path[len(prefix):] if remote_rel_path.startswith(prefix) else os.path.basename(remote_rel_path)
    src = os.path.join(self.output_dir, rel)
    if not os.path.isfile(src):
      return False
    os.makedirs(os.path.dirname(local_path), exist_ok=True)
    shutil.copy2(src, local_path)
    return True

  def clear_remote_out(self):
    if os.path.isdir(self.output_dir):
      shutil.rmtree(self.output_dir, ignore_errors=True)
    os.makedirs(self.output_dir, exist_ok=True)

  def command_display(self, case_id: str) -> str:
    exe = self.executable_path() if self.app_path else 'MediaPipeValidation.app/Contents/MacOS/MediaPipeValidation'
    return f'{exe} --case {case_id} --output-dir {self.output_dir}'


def find_macos_host(options, output_dir: str) -> MacOSDevice | None:
  """Verifies the current host is Apple Silicon macOS and returns a MacOSDevice."""
  if host_platform.system() != 'Darwin':
    log(f'--macos requires macOS (Darwin), found {host_platform.system()}.')
    return None
  arch = host_platform.machine()
  if arch != 'arm64':
    log(f'--macos requires Apple Silicon (arm64), found {arch}.')
    return None

  ver = run(['sw_vers', '-productVersion'], timeout=10)
  os_version = f"macOS {ver.stdout.strip()}" if ver.returncode == 0 and ver.stdout.strip() else 'macOS'
  hw = run(['sysctl', '-n', 'hw.model'], timeout=10)
  model = hw.stdout.strip() if hw.returncode == 0 and hw.stdout.strip() else 'Apple Silicon Mac'
  return MacOSDevice(model, os_version, arch, options.bundle_id, output_dir)


def find_physical_device(options) -> PhysicalDevice | None:
  """Finds the target physical iOS device through `xcrun devicectl`."""
  with tempfile.NamedTemporaryFile(suffix='.json', delete=False) as tf:
    json_path = tf.name
  try:
    listed = run(['xcrun', 'devicectl', 'list', 'devices', '--json-output', json_path], timeout=30)
    if listed.returncode != 0 or not os.path.isfile(json_path):
      log(f'xcrun devicectl failed: {(listed.stderr or listed.stdout).strip()}')
      return None
    data = json.load(open(json_path, encoding='utf-8'))
  finally:
    if os.path.exists(json_path):
      os.remove(json_path)

  devices = []
  for entry in data.get('result', {}).get('devices', []):
    hw = entry.get('hardwareProperties', {})
    dev = entry.get('deviceProperties', {})
    conn = entry.get('connectionProperties', {})
    if hw.get('platform') != 'iOS':
      continue
    tunnel = conn.get('tunnelState', '')
    transport = conn.get('transportType', '')
    if tunnel == 'unavailable' or (tunnel not in ('connected', 'available') and transport != 'wired'):
      continue
    devices.append(PhysicalDevice(
        identifier=entry.get('identifier') or hw.get('udid', ''),
        udid=hw.get('udid') or entry.get('identifier', ''),
        name=dev.get('name') or 'iPhone',
        model=hw.get('marketingName') or hw.get('productType') or 'iPhone',
        os_version=f"iOS {dev.get('osVersionNumber') or '?'}",
        bundle_id=options.bundle_id,
    ))

  if options.device:
    wanted = options.device.lower()
    for d in devices:
      if wanted in (d.identifier.lower(), d.udid.lower(), d.name.lower()):
        return d
    names = ', '.join(d.label for d in devices) or 'none'
    log(f'The iOS device "{options.device}" is not connected (devicectl ready devices: {names}).')
    return None

  if len(devices) != 1:
    names = ', '.join(d.label for d in devices) or 'none'
    log(f'{len(devices)} physical iOS devices are connected ({names}); specify one with --device, or pass --simulator.')
    return None
  return devices[0]


def find_simulator(options) -> SimulatorDevice | None:
  """Finds (and boots if needed) an available iOS Simulator via `xcrun simctl`."""
  listed = run(['xcrun', 'simctl', 'list', 'devices', 'available', '-j'], timeout=30)
  if listed.returncode != 0:
    log(f'xcrun simctl failed: {(listed.stderr or listed.stdout).strip()}')
    return None
  data = json.loads(listed.stdout)
  candidates = []
  for runtime_id, sims in data.get('devices', {}).items():
    if 'iOS' not in runtime_id:
      continue
    runtime_label = runtime_id.split('.')[-1].replace('-', ' ').replace('iOS ', 'iOS ')
    for s in sims:
      if not s.get('isAvailable', True):
        continue
      candidates.append((runtime_id, runtime_label, s))

  if not candidates:
    log('No available iOS Simulators found.')
    return None

  wanted = options.simulator
  chosen = None
  if wanted and wanted != 'AUTO':
    for _, runtime_label, s in candidates:
      if wanted.lower() in (s['udid'].lower(), s['name'].lower()):
        chosen = (runtime_label, s)
        break
    if not chosen:
      log(f'No available iOS Simulator matches "{wanted}".')
      return None
  else:
    # Prefer an already-booted iPhone simulator (newest runtime first).
    booted = [(rt_id, rt_lbl, s) for rt_id, rt_lbl, s in candidates if s.get('state') == 'Booted']
    iphones = [item for item in booted if 'iPhone' in item[2].get('name', '')]
    pool = iphones or booted or [item for item in candidates if 'iPhone' in item[2].get('name', '')] or candidates
    pool.sort(key=lambda item: item[0], reverse=True)
    chosen = (pool[0][1], pool[0][2])

  runtime_label, sim = chosen
  if sim.get('state') != 'Booted':
    log(f"Booting simulator {sim['name']} ({sim['udid']})...")
    boot = run(['xcrun', 'simctl', 'boot', sim['udid']], timeout=120)
    if boot.returncode != 0 and 'Unable to boot device in current state: Booted' not in boot.stderr:
      log(f"Failed to boot simulator: {(boot.stdout + boot.stderr).strip()}")
      return None
    run(['xcrun', 'simctl', 'bootstatus', sim['udid'], '-b'], timeout=180)
  return SimulatorDevice(sim['udid'], sim['name'], runtime_label, options.bundle_id)


def build_app(options, matrix, device) -> tuple[bool, str | None]:
  """Generates MediaPipeValidation.xcodeproj and builds MediaPipeValidation.app via xcodebuild."""
  is_macos = getattr(options, 'macos', False)
  is_sim = options.simulator is not None
  tasks = sorted({case['task'] for case in matrix})

  gen_cmd = [sys.executable, os.path.join(APP_DIR, 'generate_project.py'), '--bundle-id', options.bundle_id]
  if is_macos:
    gen_cmd += ['--platform', 'macos']
  if options.tasks:
    gen_cmd += ['--tasks', ','.join(tasks)]
  if options.small_models_only:
    gen_cmd.append('--small-models-only')
  if options.team_id:
    gen_cmd += ['--team-id', options.team_id]
  if options.mediapipe_version:
    gen_cmd += ['--mediapipe-version', options.mediapipe_version]
  if options.mediapipe_branch:
    gen_cmd += ['--mediapipe-branch', options.mediapipe_branch]
  if options.mediapipe_revision:
    gen_cmd += ['--mediapipe-revision', options.mediapipe_revision]
  if options.mediapipe_repo:
    gen_cmd += ['--mediapipe-repo', options.mediapipe_repo]
  if options.mediapipe_path:
    gen_cmd += ['--mediapipe-path', options.mediapipe_path]

  platform_label = 'macOS' if is_macos else 'iOS'
  log(f'Generating {platform_label} validation project: ' + ' '.join(gen_cmd))
  if subprocess.run(gen_cmd, check=False).returncode != 0:
    return False, None

  dd = derived_data_dir(is_simulator=is_sim, is_macos=is_macos)
  action = 'build-for-testing' if options.build_for_testing else 'build'
  if is_macos:
    dest = 'platform=macOS,arch=arm64'
  elif is_sim:
    dest = f'platform=iOS Simulator,id={device.udid}' if device else 'generic/platform=iOS Simulator'
  else:
    dest = f'platform=iOS,id={device.udid}' if device else 'generic/platform=iOS'

  xc_cmd = [
      'xcodebuild',
      action,
      '-project', os.path.join(APP_DIR, 'MediaPipeValidation.xcodeproj'),
      '-scheme', 'MediaPipeValidation',
      '-destination', dest,
      '-configuration', 'Debug',
      '-derivedDataPath', dd,
  ]
  if is_macos or is_sim or options.unsigned:
    xc_cmd += ['CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_IDENTITY=']
  else:
    if options.team_id:
      xc_cmd += [f'DEVELOPMENT_TEAM={options.team_id}']
    if options.code_sign_identity:
      xc_cmd += [f'CODE_SIGN_IDENTITY={options.code_sign_identity}']
    if options.provisioning_profile:
      xc_cmd += [f'PROVISIONING_PROFILE_SPECIFIER={options.provisioning_profile}', 'CODE_SIGN_STYLE=Manual']
    else:
      xc_cmd.append('-allowProvisioningUpdates')

  log(f'Building {platform_label} validation app: ' + ' '.join(xc_cmd))
  completed = subprocess.run(xc_cmd, check=False)
  if completed.returncode != 0:
    return False, None

  built_app = default_app_path(is_simulator=is_sim, is_macos=is_macos)
  if not os.path.isdir(built_app):
    log(f'Expected built app at {built_app}, but it does not exist.')
    return False, None

  if options.export_ipa:
    export_ipa(built_app, options.export_ipa)
    log(f'Exported IPA: {options.export_ipa}')

  if options.build_for_testing:
    xctestruns = sorted(glob.glob(os.path.join(dd, 'Build', 'Products', '*.xctestrun')))
    if xctestruns:
      log(f'Built xctestrun: {xctestruns[0]}')

  return True, built_app


def export_ipa(app_path: str, ipa_path: str) -> None:
  """Packages a built .app bundle into a standard Payload/<App>.app .ipa archive."""
  os.makedirs(os.path.dirname(os.path.abspath(ipa_path)), exist_ok=True)
  app_name = os.path.basename(app_path)
  with zipfile.ZipFile(ipa_path, 'w', compression=zipfile.ZIP_STORED) as zf:
    for root, dirs, files in os.walk(app_path):
      rel_root = os.path.relpath(root, app_path)
      arc_dir = os.path.join('Payload', app_name) if rel_root == '.' else os.path.join('Payload', app_name, rel_root)
      for d in dirs:
        full_d = os.path.join(root, d)
        if os.path.islink(full_d):
          info = zipfile.ZipInfo(os.path.join(arc_dir, d))
          info.create_system = 3
          info.external_attr = (0o120755 << 16)
          zf.writestr(info, os.readlink(full_d))
      for f in files:
        full_f = os.path.join(root, f)
        arc_f = os.path.join(arc_dir, f)
        if os.path.islink(full_f):
          info = zipfile.ZipInfo(arc_f)
          info.create_system = 3
          info.external_attr = (0o120755 << 16)
          zf.writestr(info, os.readlink(full_f))
        else:
          zf.write(full_f, arc_f)


def resolve_mediapipe_pin_info(is_simulator: bool = False, is_macos: bool = False) -> dict:
  """Extracts resolved MediaPipe SPM revision and XCFramework version from DerivedData."""
  info = {}
  dd = derived_data_dir(is_simulator=is_simulator, is_macos=is_macos)
  resolved_candidates = [
      os.path.join(APP_DIR, 'MediaPipeValidation.xcodeproj', 'project.xcworkspace',
                   'xcshareddata', 'swiftpm', 'Package.resolved'),
      os.path.join(dd, 'SourcePackages', 'workspace-state.json'),
  ]
  for path in resolved_candidates:
    if not os.path.isfile(path):
      continue
    try:
      doc = json.load(open(path, encoding='utf-8'))
      for pin in doc.get('pins', []):
        if pin.get('identity') == 'mediapipe':
          state = pin.get('state', {})
          if state.get('revision'):
            info['resolvedRevision'] = state['revision'][:12]
          if state.get('branch'):
            info['resolvedBranch'] = state['branch']
          if state.get('version'):
            info['resolvedVersion'] = state['version']
    except Exception:  # pylint: disable=broad-except
      pass

  pkg_swift = os.path.join(dd, 'SourcePackages', 'checkouts', 'mediapipe', 'Package.swift')
  if os.path.isfile(pkg_swift):
    text = open(pkg_swift, encoding='utf-8', errors='replace').read()
    m = re.search(r'MediaPipeTasksCommon-([0-9][0-9A-Za-z._-]+)\.xcframework\.zip', text)
    if m:
      info['xcframeworkVersion'] = m.group(1)
  return info


def log_errors(device_log: str, limit: int = 6) -> list[str]:
  """Extracts MediaPipe / native error lines from captured iOS stderr."""
  messages = []
  for raw in device_log.splitlines():
    line = raw.strip()
    if not line or line.startswith(_NOISY_IOS_PREFIXES):
      continue
    if not _ERROR_PATTERNS.search(line):
      continue
    if line not in messages:
      messages.append(line)
  return messages[:limit]


def copy_inputs_from_app(app_path: str, inputs_dest_dir: str) -> None:
  """Copies validation/inputs/* from the .app directory or .ipa archive into the report."""
  if not app_path:
    return
  if os.path.isdir(app_path):
    for rel in (('validation', 'inputs'), ('Contents', 'Resources', 'validation', 'inputs')):
      src_inputs = os.path.join(app_path, *rel)
      if os.path.isdir(src_inputs):
        for name in os.listdir(src_inputs):
          src = os.path.join(src_inputs, name)
          if os.path.isfile(src):
            shutil.copy2(src, os.path.join(inputs_dest_dir, name))
        break
  elif os.path.isfile(app_path) and zipfile.is_zipfile(app_path):
    with zipfile.ZipFile(app_path) as zf:
      for member in zf.namelist():
        if '/validation/inputs/' in member and not member.endswith('/'):
          with open(os.path.join(inputs_dest_dir, os.path.basename(member)), 'wb') as out:
            out.write(zf.read(member))


def describe_environment(device, options, device_environment: dict, app_path: str | None) -> dict:
  """Builds the environment dictionary for the validation report."""
  versions = dict(device_environment.get('versions') or {})
  pin_info = resolve_mediapipe_pin_info(options.simulator is not None, getattr(options, 'macos', False))
  versions.update({k: v for k, v in pin_info.items() if k not in versions})

  commit = run(['git', '-C', REPO_DIR, 'rev-parse', '--short', 'HEAD'])
  dirty = run(['git', '-C', REPO_DIR, 'status', '--porcelain', '--', 'examples', 'ios-validation',
               'ios-common', '.github/scripts/release_validate'])
  samples = f"commit {commit.stdout.strip() or 'unknown'}" + (' with local changes' if dirty.stdout.strip() else '')

  mp_parts = [f'{k}={v}' for k, v in sorted(versions.items())]
  dev_desc = device_environment.get('device') or (device.label if device else 'unknown')
  if device_environment.get('simulator'):
    dev_desc += ' [Simulator]'
  sys_desc = device_environment.get('system') or (device.os_version if device else 'iOS')
  if device_environment.get('osVersion'):
    sys_desc += f" ({device_environment['osVersion']})"

  app_desc = device_environment.get('bundleId') or options.bundle_id
  if app_path and not options.no_install:
    rel = os.path.relpath(app_path, REPO_DIR) if app_path.startswith(REPO_DIR) else app_path
    app_desc += f', {rel}'
    if os.path.isfile(app_path):
      digest = hashlib.sha256(pathlib.Path(app_path).read_bytes()).hexdigest()
      app_desc += f' (SHA-256 {digest[:16]}...)'

  environment = {
      'MediaPipe under test': ', '.join(mp_parts) or 'unknown',
      'Device': dev_desc,
      'System': sys_desc,
      'App': app_desc,
      'Samples': samples,
  }
  xc_ver = pin_info.get('xcframeworkVersion') or versions.get('mediapipeVersion')
  if xc_ver:
    environment['mediapipeVersion'] = xc_ver
  return environment


def judge_single_case(case, options, case_dir, exported, app_cases, outcome, device_log,
                      has_screenshot, duration_sec, command_str):
  """Judges one executed case's outcome and native log against the spec."""
  resolved = spec.resolve(case)
  target_system = 'Darwin' if getattr(options, 'macos', False) else 'iOS'
  unsupported = spec.known_unsupported(case, system=target_system)
  result = dict(
      case,
      description=resolved['description'],
      inputs=[],
      outputs=[],
      logs={},
      gpuEvidence=[],
      runs=[],
      error=None,
      traceback=None,
      note=None,
      baseline=None,
      knownUnsupported=unsupported,
      observationDigest=None,
      durationSec=round(float(duration_sec), 2),
      stdout='',
      command=command_str,
      verification={'status': 'UNVERIFIED', 'reason': '', 'checks': [], 'summary': '-'},
  )
  for item in resolved['inputs']:
    entry = dict(item)
    if 'asset' in item and os.path.isfile(os.path.join(options.report_dir, 'inputs', item['asset'])):
      entry['file'] = f"inputs/{item['asset']}"
    result['inputs'].append(entry)

  if app_cases is not None:
    held = app_cases.get(case['id'])
    outdated = None
    if held is None:
      outdated = 'the app on the device was built without this case; build it again (see --build)'
    elif any(held.get(key) != exported[case['id']].get(key) for key in ('options', 'steps', 'modelAsset')):
      outdated = 'the app on the device was built from another state of the spec; build it again (see --build)'
    if outdated:
      result.update(status='FAIL', error=outdated, details='not run: ' + outdated)
      return result

  outcome = dict(outcome)
  if outcome.get('runnerError'):
    outcome['error'] = 'the case could not be run in the sample: ' + outcome['runnerError']
  elif outcome.get('error'):
    stated = log_errors(device_log)
    if stated:
      outcome['error'] += ' Log: ' + ' | '.join(stated)

  result['runs'] = outcome.get('runs') or []
  result['error'] = outcome.get('error')
  result['model'] = outcome.get('model')
  active_log = device_log.rsplit(DELEGATE_SWITCH_MARKER, 1)[-1] if DELEGATE_SWITCH_MARKER in device_log else device_log
  result['gpuEvidence'] = policy.find_gpu_evidence(active_log, PLATFORM)
  result['outputs'] = [f"cases/{case['id']}/screenshot.png"] if has_screenshot else []
  result['logs'] = {
      name.split('.')[0].replace('result', 'result of the app').replace('device', 'device log'):
      f"cases/{case['id']}/{name}"
      for name in ('result.json', 'device.log')
      if os.path.isfile(os.path.join(case_dir, name))
  }
  result.update(policy.judge(case, resolved['expectation'], outcome, result['gpuEvidence'], unsupported))
  return result


def run_case(case, device, options, exported, app_cases):
  """Runs one case in a fresh process on the iOS device/simulator and returns its result record."""
  case_dir = os.path.join(options.report_dir, 'cases', case['id'])
  os.makedirs(case_dir, exist_ok=True)
  cmd_str = device.command_display(case['id'])

  # Check staleness before spending device time.
  held = app_cases.get(case['id'])
  if held is None or any(held.get(k) != exported[case['id']].get(k) for k in ('options', 'steps', 'modelAsset')):
    return judge_single_case(case, options, case_dir, exported, app_cases, {}, '', False, 0.0, cmd_str)

  started = time.perf_counter()
  console_out, exit_code, timed_out = device.launch(['--case', case['id']], timeout=options.timeout)
  duration = time.perf_counter() - started

  remote_files = {
      'result.json': f"{REMOTE_RESULTS_REL}/{case['id']}.json",
      'screenshot.png': f"{REMOTE_RESULTS_REL}/{case['id']}.png",
      'device.log': f"{REMOTE_RESULTS_REL}/{case['id']}.log",
  }
  pulled = {name: device.pull(remote, os.path.join(case_dir, name)) for name, remote in remote_files.items()}

  outcome = {}
  if pulled['result.json']:
    try:
      with open(os.path.join(case_dir, 'result.json'), encoding='utf-8') as f:
        outcome = json.load(f)
    except ValueError:
      outcome = {}

  device_log = ''
  if pulled['device.log']:
    with open(os.path.join(case_dir, 'device.log'), encoding='utf-8', errors='replace') as f:
      device_log = f.read()
  if not device_log and console_out:
    device_log = console_out
    with open(os.path.join(case_dir, 'device.log'), 'w', encoding='utf-8') as f:
      f.write(device_log)

  if timed_out:
    outcome = {'error': f'timed out after {options.timeout} s'}
  elif not outcome:
    headline_lines = log_errors(device_log, limit=2)
    headline = ' | '.join(headline_lines) or f'exit code {exit_code}; see the device log'
    outcome = {'error': f'the app crashed while it ran the case ({headline})'}

  return judge_single_case(
      case, options, case_dir, exported, app_cases, outcome, device_log,
      pulled['screenshot.png'], duration, cmd_str,
  )


def extract_xcresult_to_dir(xcresult_path: str, dest_dir: str) -> None:
  """Exports `validation/*` XCTAttachments from an .xcresult bundle into a flat results dir."""
  os.makedirs(dest_dir, exist_ok=True)
  with tempfile.TemporaryDirectory() as export_tmp:
    completed = run([
        'xcrun', 'xcresulttool', 'export', 'attachments',
        '--path', xcresult_path,
        '--output-path', export_tmp,
    ], timeout=300)
    if completed.returncode != 0:
      raise RuntimeError(f'xcresulttool export attachments failed: {(completed.stderr or completed.stdout).strip()}')

    manifest_path = os.path.join(export_tmp, 'manifest.json')
    if os.path.isfile(manifest_path):
      manifest = json.load(open(manifest_path, encoding='utf-8'))
      entries = manifest if isinstance(manifest, list) else manifest.get('tests', [])
      for test_entry in entries:
        for att in test_entry.get('attachments', []):
          exported_name = att.get('exportedFileName')
          suggested = att.get('suggestedHumanReadableName') or exported_name or ''
          if not exported_name:
            continue
          src = os.path.join(export_tmp, exported_name)
          if not os.path.isfile(src):
            continue
          # Attachment names are like "validation/<id>.json" or "validation/<id>_0_<UUID>.json".
          base = os.path.basename(suggested)
          if not base.endswith(('.json', '.png', '.log')) and exported_name:
            base = os.path.basename(exported_name)
          base = re.sub(
              r'_\d+_[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(\.(?:json|png|log))$',
              r'\1',
              base,
          )
          shutil.copy2(src, os.path.join(dest_dir, base))
    else:
      # Fallback: copy exported files directly.
      for name in os.listdir(export_tmp):
        src = os.path.join(export_tmp, name)
        if os.path.isfile(src) and name != 'manifest.json':
          shutil.copy2(src, os.path.join(dest_dir, name))


def stage_report_inputs(matrix, inputs_dir: str, search_dirs) -> list[str]:
  """Copies the input files of the cases into the report, and returns their names.

  Only the files that the cases name as inputs are copied, each from the first
  directory that has it. The directory of the pinned assets also holds the
  models, which do not belong in a report.
  """
  wanted = sorted({item['asset'] for case in matrix for item in spec.resolve(case)['inputs'] if 'asset' in item})
  staged = []
  for name in wanted:
    for search_dir in search_dirs:
      source = os.path.join(search_dir, name)
      if os.path.isfile(source):
        shutil.copy2(source, os.path.join(inputs_dir, name))
        staged.append(name)
        break
  return staged


def judge_precollected(options, matrix, source_dir: str, started_at: str) -> int:
  """Judges a pre-collected Documents/validation/out directory (OmniLab offline mode)."""
  if os.path.isdir(options.report_dir):
    shutil.rmtree(options.report_dir)
  inputs_dir = os.path.join(options.report_dir, 'inputs')
  os.makedirs(inputs_dir)

  # The inputs of the cases, for the report: what was staged for the app, or else the pinned assets.
  stage_report_inputs(matrix, inputs_dir, (
      os.path.join(APP_DIR, 'generated', 'assets', 'validation', 'inputs'),
      os.path.join(REPO_DIR, '.release_validation', 'assets'),
  ))

  app_cases = None
  cases_path = os.path.join(source_dir, 'cases.json')
  if os.path.isfile(cases_path):
    shutil.copy2(cases_path, os.path.join(options.report_dir, 'cases-of-the-app.json'))
    app_cases = {c['id']: c for c in json.load(open(cases_path, encoding='utf-8'))['cases']}

  device_environment = {}
  env_path = os.path.join(source_dir, 'environment.json')
  if os.path.isfile(env_path):
    shutil.copy2(env_path, os.path.join(options.report_dir, 'device-environment.json'))
    device_environment = json.load(open(env_path, encoding='utf-8'))

  exported = {case['id']: case for case in json.loads(json.dumps(
      spec.export(PLATFORM, options.tasks, options.delegates, not options.small_models_only)['cases']))}

  results = []
  for index, case in enumerate(matrix):
    case_dir = os.path.join(options.report_dir, 'cases', case['id'])
    os.makedirs(case_dir, exist_ok=True)
    outcome = {}
    src_json = os.path.join(source_dir, f"{case['id']}.json")
    if os.path.isfile(src_json):
      shutil.copy2(src_json, os.path.join(case_dir, 'result.json'))
      try:
        outcome = json.load(open(src_json, encoding='utf-8'))
      except ValueError:
        outcome = {}
    else:
      outcome = {'error': 'the runner reported no result for this case'}

    device_log = ''
    src_log = os.path.join(source_dir, f"{case['id']}.log")
    if os.path.isfile(src_log):
      shutil.copy2(src_log, os.path.join(case_dir, 'device.log'))
      device_log = open(src_log, encoding='utf-8', errors='replace').read()

    has_png = False
    src_png = os.path.join(source_dir, f"{case['id']}.png")
    if os.path.isfile(src_png):
      shutil.copy2(src_png, os.path.join(case_dir, 'screenshot.png'))
      has_png = True

    result = judge_single_case(
        case, options, case_dir, exported, app_cases, outcome, device_log,
        has_png, float(outcome.get('durationSec') or 0.0), 'OmniLab / XCTest',
    )
    results.append(result)
    label = f"{case['domain']}/{case['task']} {case['modelId']} {case['mode']} {case['delegate']}"
    why = '' if result['status'] == 'PASS' else ': ' + result['details'][:260]
    log(f"[{index + 1:>2}/{len(matrix)}] {result['status']:<15} {label} ({result['durationSec']:.1f}s, "
        f"{result['verification']['summary']}){why}")

  environment = describe_environment(None, options, device_environment, None)
  return finalize_report(options, results, environment, started_at)


def finalize_report(options, results, environment, started_at: str) -> int:
  """Writes index.html, report.md, status.json, and observations.json and prints the verdict."""
  counts = report.summarize_counts(results)
  accepted = policy.ACCEPTED + (('GPU_UNCONFIRMED',) if options.allow_unconfirmed_gpu else ())
  failing = [r for r in results if r['status'] not in accepted]
  passed = not failing
  verdict = (f"PASSED: {counts['PASS']} of {counts['total']} cases passed" if passed
             else f"FAILED: {len(failing)} of {counts['total']} cases did not pass")
  if counts['UNSUPPORTED']:
    verdict += f", {counts['UNSUPPORTED']} unsupported by design"
  finished_at = datetime.datetime.now().astimezone().isoformat(timespec='seconds')

  is_macos = getattr(options, 'macos', False)
  report_platform = 'macos' if is_macos else PLATFORM
  target_system = 'Darwin' if is_macos else 'iOS'
  report.write_report_files(options.report_dir, {
      'platform': report_platform,
      'startedAt': started_at,
      'finishedAt': finished_at,
      'environment': environment,
      'options': {
          'tasks': options.tasks,
          'delegates': options.delegates,
          'smallModelsOnly': options.small_models_only,
          'allowUnconfirmedGpu': options.allow_unconfirmed_gpu,
          'timeout': options.timeout,
      },
      'baseline': None,
      'counts': counts,
      'passed': passed,
      'verdict': verdict,
      'results': results,
  })
  with open(os.path.join(options.report_dir, 'observations.json'), 'w', encoding='utf-8') as f:
    json.dump({
        'platform': PLATFORM,
        'system': target_system,
        'startedAt': started_at,
        'finishedAt': finished_at,
        'environment': environment,
        'results': [{
            'id': r['id'],
            'runs': r['runs'],
            'error': r['error'],
            'gpuEvidence': r['gpuEvidence'],
            'outputs': r['outputs'],
            'durationSec': r['durationSec'],
        } for r in results],
    }, f, indent=1, ensure_ascii=False)

  log()
  for status in report.ORDER:
    if counts.get(status):
      log(f'{status:<16}{counts[status]:>3}  {report.STATUSES[status][1]}')
  log(f'\n{verdict}')
  log('Report: ' + pathlib.Path(options.report_dir, 'index.html').resolve().as_uri())
  return 0 if passed else 1


def main(argv=None):
  if hasattr(sys.stdout, 'reconfigure'):
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
  options = parse_options(sys.argv[1:] if argv is None else argv)
  matrix = spec.build_matrix(options.tasks, options.delegates, not options.small_models_only, PLATFORM)
  if not matrix:
    log(f'No validation case of the iOS samples matches --tasks "{options.tasks}".')
    return 2
  if options.list:
    target_system = 'Darwin' if options.macos else 'iOS'
    for case in matrix:
      mark = '  (known unsupported)' if spec.known_unsupported(case, system=target_system) else ''
      log(case['id'] + mark)
    log(f'{len(matrix)} cases')
    return 0

  log('Self-test of the verifiers')
  if not self_test.run():
    log('The self-test failed; nothing was validated.')
    return 1

  started_at = datetime.datetime.now().astimezone().isoformat(timespec='seconds')

  # Offline judging paths for OmniLab / Mobile Harness collected artifacts.
  if options.judge_results_dir:
    return judge_precollected(options, matrix, os.path.abspath(options.judge_results_dir), started_at)
  if options.judge_xcresult:
    with tempfile.TemporaryDirectory() as tmp_dir:
      extract_xcresult_to_dir(os.path.abspath(options.judge_xcresult), tmp_dir)
      return judge_precollected(options, matrix, tmp_dir, started_at)

  is_sim = options.simulator is not None
  is_macos = options.macos
  with contextlib.ExitStack() as stack:
    device = None
    if not options.build_only:
      if is_macos:
        macos_out_dir = stack.enter_context(tempfile.TemporaryDirectory(prefix='mp-macos-validation-'))
        device = find_macos_host(options, macos_out_dir)
      elif is_sim:
        device = find_simulator(options)
      else:
        device = find_physical_device(options)
      if not device:
        return 1

    app_path = options.app or default_app_path(is_simulator=is_sim, is_macos=is_macos)
    if options.build:
      ok, built_app = build_app(options, matrix, device)
      if not ok:
        log('The validation app could not be built; nothing was validated.')
        return 1
      app_path = built_app
      if options.build_only:
        log(f'Build succeeded: {app_path}')
        return 0

    if not options.no_install:
      if not os.path.exists(app_path):
        log(f'{app_path} does not exist. Build the app with --build, or pass it with --app.')
        return 1
      log(f"{'Using' if is_macos else 'Installing'} {app_path} on {device.label}")
      ok, out = device.install(app_path)
      if not ok:
        log(f'App install failed: {out}')
        return 1

    device.clear_remote_out()
    export_out, export_rc, export_timeout = device.launch(['--export'], timeout=120)
    if export_timeout or export_rc != 0 or 'Results in ' not in export_out:
      log('The validation app failed to export its cases: ' + (export_out.strip() or f'exit code {export_rc}'))
      return 1

    if os.path.isdir(options.report_dir):
      shutil.rmtree(options.report_dir)
    inputs_dir = os.path.join(options.report_dir, 'inputs')
    os.makedirs(inputs_dir)

    held_path = os.path.join(options.report_dir, 'cases-of-the-app.json')
    if not device.pull(f'{REMOTE_RESULTS_REL}/cases.json', held_path):
      log(f'Could not pull {REMOTE_RESULTS_REL}/cases.json from {device.label}.')
      return 1
    with open(held_path, encoding='utf-8') as f:
      app_cases = {case['id']: case for case in json.load(f)['cases']}

    copy_inputs_from_app(app_path, inputs_dir)

    log(f"\nRelease validation on {device.label}: {len(matrix)} cases, delegates: {', '.join(options.delegates)}")
    exported = {case['id']: case for case in json.loads(json.dumps(
        spec.export(PLATFORM, options.tasks, options.delegates, not options.small_models_only)['cases']))}

    results = []
    for index, case in enumerate(matrix):
      result = run_case(case, device, options, exported, app_cases)
      results.append(result)
      label = f"{case['domain']}/{case['task']} {case['modelId']} {case['mode']} {case['delegate']}"
      why = '' if result['status'] == 'PASS' else ': ' + result['details'][:260]
      log(f"[{index + 1:>2}/{len(matrix)}] {result['status']:<15} {label} ({result['durationSec']:.1f}s, "
          f"{result['verification']['summary']}){why}")

    device_environment = {}
    env_path = os.path.join(options.report_dir, 'device-environment.json')
    if device.pull(f'{REMOTE_RESULTS_REL}/environment.json', env_path):
      with open(env_path, encoding='utf-8') as f:
        device_environment = json.load(f)

    environment = describe_environment(device, options, device_environment, app_path)
    return finalize_report(options, results, environment, started_at)


if __name__ == '__main__':
  sys.exit(main())
