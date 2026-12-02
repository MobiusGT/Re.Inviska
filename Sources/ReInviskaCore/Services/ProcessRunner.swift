import Darwin
import Foundation
import os

public struct ProcessExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let wasCancelled: Bool

    public var stdoutString: String {
        String(decoding: stdout, as: UTF8.self)
    }

    public var stderrString: String {
        String(decoding: stderr, as: UTF8.self)
    }
}

public enum ProcessRunner: Sendable {
    /// Runs an executable directly with `arguments` (never via a shell), draining stdout and stderr concurrently.
    public static func runAndCapture(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil
    ) async throws -> ProcessExecutionResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let state = OSAllocatedUnfairLock(initialState: CaptureState())

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let finishIfReady: @Sendable () -> Void = {
                    let readyResult: ProcessExecutionResult? = state.withLock { s in
                        guard s.processTerminated, s.stdoutClosed, s.stderrClosed, !s.resumed else {
                            return nil
                        }
                        s.resumed = true
                        return ProcessExecutionResult(
                            exitCode: s.exitCode,
                            stdout: s.stdout,
                            stderr: s.stderr,
                            wasCancelled: s.cancelled
                        )
                    }
                    if let readyResult {
                        continuation.resume(returning: readyResult)
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stdoutClosed = true }
                        finishIfReady()
                    } else {
                        state.withLock { $0.stdout.append(chunk) }
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stderrClosed = true }
                        finishIfReady()
                    } else {
                        state.withLock { $0.stderr.append(chunk) }
                    }
                }

                process.terminationHandler = { @Sendable proc in
                    state.withLock { s in
                        s.exitCode = proc.terminationStatus
                        s.processTerminated = true
                        s.pid = nil
                    }
                    finishIfReady()
                }

                do {
                    try process.run()
                    let pid = process.processIdentifier
                    let alreadyCancelled = state.withLock { s -> Bool in
                        s.pid = pid
                        return s.cancelled
                    }
                    if alreadyCancelled && pid > 0 {
                        Darwin.kill(pid, SIGTERM)
                    }
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    let shouldResume = state.withLock { s -> Bool in
                        guard !s.resumed else { return false }
                        s.resumed = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            let pidToKill: pid_t? = state.withLock { s in
                s.cancelled = true
                guard !s.processTerminated else { return nil }
                return s.pid
            }
            if let pid = pidToKill, pid > 0 {
                Darwin.kill(pid, SIGTERM)
            }
        }
    }

    /// Runs an executable directly and streams each stdout/stderr line as it arrives.
    /// Cancelling the surrounding Task sends SIGTERM to the active process.
    public static func runStreaming(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        onLine: @Sendable @escaping (String) -> Void
    ) async throws -> (exitCode: Int32, wasCancelled: Bool) {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let state = OSAllocatedUnfairLock(initialState: StreamState())

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let emitLines: @Sendable ([String]) -> Void = { lines in
                    for line in lines where !line.isEmpty {
                        onLine(line)
                    }
                }

                let finishIfReady: @Sendable () -> Void = {
                    let ready: (exitCode: Int32, wasCancelled: Bool, trailing: [String])? = state.withLock { s in
                        guard s.processTerminated, s.stdoutClosed, s.stderrClosed, !s.resumed else {
                            return nil
                        }
                        s.resumed = true
                        var trailing: [String] = []
                        if !s.stdoutBuffer.isEmpty {
                            trailing.append(String(decoding: s.stdoutBuffer, as: UTF8.self))
                            s.stdoutBuffer.removeAll()
                        }
                        if !s.stderrBuffer.isEmpty {
                            trailing.append(String(decoding: s.stderrBuffer, as: UTF8.self))
                            s.stderrBuffer.removeAll()
                        }
                        return (s.exitCode, s.cancelled, trailing)
                    }
                    if let ready {
                        emitLines(ready.trailing)
                        continuation.resume(returning: (ready.exitCode, ready.wasCancelled))
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stdoutClosed = true }
                        finishIfReady()
                    } else {
                        let lines = state.withLock { s -> [String] in
                            s.stdoutBuffer.append(chunk)
                            return Self.extractCompleteLines(from: &s.stdoutBuffer)
                        }
                        emitLines(lines)
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stderrClosed = true }
                        finishIfReady()
                    } else {
                        let lines = state.withLock { s -> [String] in
                            s.stderrBuffer.append(chunk)
                            return Self.extractCompleteLines(from: &s.stderrBuffer)
                        }
                        emitLines(lines)
                    }
                }

                process.terminationHandler = { @Sendable proc in
                    state.withLock { s in
                        s.exitCode = proc.terminationStatus
                        s.processTerminated = true
                        s.pid = nil
                    }
                    finishIfReady()
                }

                do {
                    try process.run()
                    let pid = process.processIdentifier
                    let alreadyCancelled = state.withLock { s -> Bool in
                        s.pid = pid
                        return s.cancelled
                    }
                    if alreadyCancelled && pid > 0 {
                        Darwin.kill(pid, SIGTERM)
                    }
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    let shouldResume = state.withLock { s -> Bool in
                        guard !s.resumed else { return false }
                        s.resumed = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            let pidToKill: pid_t? = state.withLock { s in
                s.cancelled = true
                guard !s.processTerminated else { return nil }
                return s.pid
            }
            if let pid = pidToKill, pid > 0 {
                Darwin.kill(pid, SIGTERM)
            }
        }
    }

    private static func extractCompleteLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        let newline: UInt8 = 0x0A
        let carriageReturn: UInt8 = 0x0D

        while let idx = buffer.firstIndex(where: { $0 == newline || $0 == carriageReturn }) {
            let lineData = buffer[buffer.startIndex..<idx]
            let nextStart = buffer.index(after: idx)
            if buffer[idx] == carriageReturn && nextStart < buffer.endIndex && buffer[nextStart] == newline {
                buffer.removeSubrange(buffer.startIndex...nextStart)
            } else {
                buffer.removeSubrange(buffer.startIndex...idx)
            }
            let line = String(decoding: lineData, as: UTF8.self)
            if !line.isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    private struct CaptureState: Sendable {
        var stdout = Data()
        var stderr = Data()
        var stdoutClosed = false
        var stderrClosed = false
        var processTerminated = false
        var exitCode: Int32 = 0
        var cancelled = false
        var resumed = false
        var pid: pid_t?
    }

    private struct StreamState: Sendable {
        var stdoutBuffer = Data()
        var stderrBuffer = Data()
        var stdoutClosed = false
        var stderrClosed = false
        var processTerminated = false
        var exitCode: Int32 = 0
        var cancelled = false
        var resumed = false
        var pid: pid_t?
    }
}
