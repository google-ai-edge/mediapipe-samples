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

import Darwin
import Foundation
import os

/// Tees process `stdout` and `stderr` into an in-memory buffer while continuing to forward every
/// byte to the original file descriptors (so `devicectl --console` and `simctl --console` still
/// stream live output to the host).
///
/// MediaPipe's C++ runtime and Metal GPU delegate write log lines (including delegate creation
/// evidence) to `stderr`. Capturing them per case lets the host confirm GPU execution and inspect
/// native MediaPipe error messages.
public final class LogCapture: @unchecked Sendable {
  public static let shared = LogCapture()

  private let lock = OSAllocatedUnfairLock(initialState: State())
  private var readerQueue: DispatchQueue?
  private var isInstalled = false
  private var originalStdoutFD: Int32 = -1
  private var originalStderrFD: Int32 = -1
  private var readFD: Int32 = -1

  private struct State: Sendable {
    var buffer = Data()
    var caseStartOffset = 0
  }

  private init() {}

  /// Installs POSIX pipe redirection on `stdout` and `stderr` once per process.
  public func installIfNeeded() {
    guard !isInstalled else { return }
    signal(SIGPIPE, SIG_IGN)

    var pipeFDs: [Int32] = [0, 0]
    guard pipe(&pipeFDs) == 0 else { return }
    let rFD = pipeFDs[0]
    let wFD = pipeFDs[1]

    let savedOut = dup(STDOUT_FILENO)
    let savedErr = dup(STDERR_FILENO)
    guard savedOut >= 0, savedErr >= 0 else {
      close(rFD)
      close(wFD)
      if savedOut >= 0 { close(savedOut) }
      if savedErr >= 0 { close(savedErr) }
      return
    }

    // Make C stdio line-buffered/unbuffered so native logs flush promptly.
    setvbuf(stdout, nil, _IOLBF, 0)
    setvbuf(stderr, nil, _IONBF, 0)

    dup2(wFD, STDOUT_FILENO)
    dup2(wFD, STDERR_FILENO)
    close(wFD)

    self.originalStdoutFD = savedOut
    self.originalStderrFD = savedErr
    self.readFD = rFD
    self.isInstalled = true

    let queue = DispatchQueue(label: "com.google.mediapipe.validation.logcapture", qos: .utility)
    self.readerQueue = queue
    let forwardFD = savedErr
    queue.async { [weak self] in
      var chunk = [UInt8](repeating: 0, count: 4096)
      while true {
        let count = read(rFD, &chunk, chunk.count)
        if count <= 0 {
          if count < 0 && errno == EINTR { continue }
          break
        }
        // Forward to original stderr so devicectl/simctl --console streams live.
        var written = 0
        while written < count {
          let n = chunk.withUnsafeBytes { raw in
            write(forwardFD, raw.baseAddress!.advanced(by: written), count - written)
          }
          if n <= 0 { break }
          written += n
        }
        let captured = Data(chunk[0..<count])
        self?.lock.withLock { state in
          state.buffer.append(captured)
        }
      }
    }
  }

  /// Marks the start of a new validation case in the captured log buffer.
  public func beginCase() {
    installIfNeeded()
    fflush(stdout)
    fflush(stderr)
    // Allow brief drain of any bytes written before the case began.
    usleep(20_000)
    lock.withLock { state in
      state.caseStartOffset = state.buffer.count
    }
  }

  /// Writes a marker line directly into the captured stream (for example before a delegate switch).
  public func writeLine(_ line: String) {
    fflush(stdout)
    fflush(stderr)
    let text = line + "\n"
    text.withCString { ptr in
      _ = fputs(ptr, stderr)
    }
    fflush(stderr)
  }

  /// Writes directly to the original stdout (for structured runner summary lines visible to host).
  public func writeHostLine(_ line: String) {
    let text = line + "\n"
    if isInstalled, originalStdoutFD >= 0 {
      text.utf8.withContiguousStorageIfAvailable { buf in
        var written = 0
        while written < buf.count {
          let n = write(originalStdoutFD, buf.baseAddress!.advanced(by: written), buf.count - written)
          if n <= 0 { break }
          written += n
        }
      } ?? {
        let bytes = Array(text.utf8)
        bytes.withUnsafeBytes { raw in
          _ = write(originalStdoutFD, raw.baseAddress!, raw.count)
        }
      }()
    } else {
      fputs(text, stdout)
      fflush(stdout)
    }
  }

  /// Flushes C streams and returns all bytes captured since `beginCase()`.
  public func finishCaseData() -> Data {
    fflush(stdout)
    fflush(stderr)
    // Give the background pipe reader a moment to drain buffered stderr lines.
    usleep(50_000)
    return lock.withLock { state in
      let start = min(state.caseStartOffset, state.buffer.count)
      return state.buffer.subdata(in: start..<state.buffer.count)
    }
  }
}
