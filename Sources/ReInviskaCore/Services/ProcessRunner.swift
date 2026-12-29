import Darwin
import Foundation
import os

public struct ProcessExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let wasCancelled: Bool
    public let stdoutTruncated: Bool
    public let stderrTruncated: Bool

    public init(
        exitCode: Int32,
        stdout: Data,
        stderr: Data,
        wasCancelled: Bool,
        stdoutTruncated: Bool = false,
        stderrTruncated: Bool = false
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.wasCancelled = wasCancelled
        self.stdoutTruncated = stdoutTruncated
        self.stderrTruncated = stderrTruncated
    }

    public var stdoutString: String {
        String(decoding: stdout, as: UTF8.self)
    }

    public var stderrString: String {
        String(decoding: stderr, as: UTF8.self)
    }
}

public enum ProcessRunner: Sendable {
    public static let defaultMaxCaptureBytes: Int = 32 * 1024 * 1024
    public static let defaultMaxStreamingLineBytes: Int = 64 * 1024
    public static let defaultTerminationGracePeriod: TimeInterval = 2.0
    public static let defaultEOFDrainTimeout: TimeInterval = 1.5

    private static let activePIDs = OSAllocatedUnfairLock(initialState: Set<pid_t>())
    /// A private queue keeps the SIGKILL and EOF-drain deadlines firing when GCD's global queues run out of threads.
    private static let timerQueue = DispatchQueue(label: "com.mobiusgt.reinviska.process-timer", qos: .utility)

    /// Number of currently active child processes tracked by `ProcessRunner`.
    public static var activeProcessCount: Int {
        activePIDs.withLock { $0.count }
    }

    /// Synchronously sends `SIGTERM` (and escalates to `SIGKILL` after `gracePeriod`) to all active child processes.
    /// Intended for `applicationWillTerminate` cleanup so no orphan subprocesses survive app quit.
    public static func terminateAllActiveProcesses(gracePeriod: TimeInterval = 0.3) {
        let pids = activePIDs.withLock { current -> [pid_t] in
            let list = Array(current)
            current.removeAll()
            return list
        }
        guard !pids.isEmpty else { return }

        for pid in pids where pid > 0 {
            Darwin.kill(pid, SIGTERM)
        }

        let deadline = Date().addingTimeInterval(max(0, gracePeriod))
        var remaining = pids.filter { $0 > 0 && Darwin.kill($0, 0) == 0 }
        while !remaining.isEmpty && Date() < deadline {
            usleep(20_000)
            remaining = remaining.filter { Darwin.kill($0, 0) == 0 }
        }

        for pid in remaining where pid > 0 {
            Darwin.kill(pid, SIGKILL)
        }
    }

    private static func registerActivePID(_ pid: pid_t) {
        guard pid > 0 else { return }
        activePIDs.withLock { _ = $0.insert(pid) }
    }

    private static func unregisterActivePID(_ pid: pid_t) {
        guard pid > 0 else { return }
        activePIDs.withLock { _ = $0.remove(pid) }
    }

    private static func terminateWithEscalation(
        pid: pid_t,
        gracePeriod: TimeInterval,
        isTerminated: @escaping @Sendable () -> Bool
    ) {
        guard pid > 0, !isTerminated() else { return }
        Darwin.kill(pid, SIGTERM)

        let delay = max(0.05, gracePeriod)
        timerQueue.asyncAfter(deadline: .now() + delay) {
            guard !isTerminated() else { return }
            Darwin.kill(pid, SIGKILL)
        }
    }

    /// Runs an executable directly with `arguments` (never via a shell), draining stdout and stderr concurrently.
    public static func runAndCapture(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        maxCaptureBytes: Int = defaultMaxCaptureBytes,
        terminationGracePeriod: TimeInterval = defaultTerminationGracePeriod,
        eofDrainTimeout: TimeInterval = defaultEOFDrainTimeout
    ) async throws -> ProcessExecutionResult {
        let captureLimit = max(0, maxCaptureBytes)
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let pipeCloser = SafePipeCloser(
            stdoutRead: stdoutPipe.fileHandleForReading,
            stderrRead: stderrPipe.fileHandleForReading
        )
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
                            wasCancelled: s.cancelled,
                            stdoutTruncated: s.stdoutTruncated,
                            stderrTruncated: s.stderrTruncated
                        )
                    }
                    if let readyResult {
                        pipeCloser.closeAll()
                        continuation.resume(returning: readyResult)
                    }
                }

                // Abort before spawning if already cancelled.
                let cancelledBeforeLaunch = state.withLock { s -> Bool in
                    if s.cancelled || Task.isCancelled {
                        s.cancelled = true
                        s.resumed = true
                        return true
                    }
                    return false
                }
                if cancelledBeforeLaunch {
                    pipeCloser.closeAll()
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    continuation.resume(
                        returning: ProcessExecutionResult(
                            exitCode: -1,
                            stdout: Data(),
                            stderr: Data(),
                            wasCancelled: true
                        )
                    )
                    return
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stdoutClosed = true }
                        finishIfReady()
                    } else {
                        state.withLock { s in
                            let remaining = max(0, captureLimit - s.stdout.count)
                            if remaining > 0 {
                                if chunk.count <= remaining {
                                    s.stdout.append(chunk)
                                } else {
                                    s.stdout.append(chunk.prefix(remaining))
                                    s.stdoutTruncated = true
                                }
                            } else {
                                s.stdoutTruncated = true
                            }
                        }
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stderrClosed = true }
                        finishIfReady()
                    } else {
                        state.withLock { s in
                            let remaining = max(0, captureLimit - s.stderr.count)
                            if remaining > 0 {
                                if chunk.count <= remaining {
                                    s.stderr.append(chunk)
                                } else {
                                    s.stderr.append(chunk.prefix(remaining))
                                    s.stderrTruncated = true
                                }
                            } else {
                                s.stderrTruncated = true
                            }
                        }
                    }
                }

                process.terminationHandler = { @Sendable proc in
                    let oldPID: pid_t? = state.withLock { s in
                        s.exitCode = proc.terminationStatus
                        s.processTerminated = true
                        let pid = s.pid
                        s.pid = nil
                        return pid
                    }
                    if let oldPID {
                        Self.unregisterActivePID(oldPID)
                    }
                    finishIfReady()

                    let stillAwaitingEOF = state.withLock { !$0.resumed && (!$0.stdoutClosed || !$0.stderrClosed) }
                    if stillAwaitingEOF {
                        let drainDelay = max(0.05, eofDrainTimeout)
                        Self.timerQueue.asyncAfter(deadline: .now() + drainDelay) {
                            let shouldForceClose = state.withLock { s -> Bool in
                                guard !s.resumed else { return false }
                                s.stdoutClosed = true
                                s.stderrClosed = true
                                return true
                            }
                            if shouldForceClose {
                                pipeCloser.closeAll()
                                finishIfReady()
                            }
                        }
                    }
                }

                do {
                    try process.run()
                    let pid = process.processIdentifier
                    let pidToTerminate: pid_t? = state.withLock { s in
                        guard !s.processTerminated else { return nil }
                        s.pid = pid
                        Self.registerActivePID(pid)
                        return s.cancelled ? pid : nil
                    }
                    if let pidToTerminate, pidToTerminate > 0 {
                        Self.terminateWithEscalation(
                            pid: pidToTerminate,
                            gracePeriod: terminationGracePeriod,
                            isTerminated: { state.withLock { $0.processTerminated } }
                        )
                    }
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                } catch {
                    pipeCloser.closeAll()
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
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
                Self.terminateWithEscalation(
                    pid: pid,
                    gracePeriod: terminationGracePeriod,
                    isTerminated: { state.withLock { $0.processTerminated } }
                )
            }
        }
    }

    /// Runs an executable directly and streams each stdout/stderr line as it arrives.
    /// Cancelling the surrounding Task sends SIGTERM and escalates to SIGKILL if needed.
    public static func runStreaming(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        maxLineBytes: Int = defaultMaxStreamingLineBytes,
        terminationGracePeriod: TimeInterval = defaultTerminationGracePeriod,
        eofDrainTimeout: TimeInterval = defaultEOFDrainTimeout,
        onLine: @Sendable @escaping (String) -> Void
    ) async throws -> (exitCode: Int32, wasCancelled: Bool) {
        let lineLimit = max(128, maxLineBytes)
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let pipeCloser = SafePipeCloser(
            stdoutRead: stdoutPipe.fileHandleForReading,
            stderrRead: stderrPipe.fileHandleForReading
        )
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
                        if !s.stdoutBuffer.isEmpty && !s.stdoutDiscarding {
                            trailing.append(String(decoding: s.stdoutBuffer, as: UTF8.self))
                            s.stdoutBuffer.removeAll()
                        }
                        if !s.stderrBuffer.isEmpty && !s.stderrDiscarding {
                            trailing.append(String(decoding: s.stderrBuffer, as: UTF8.self))
                            s.stderrBuffer.removeAll()
                        }
                        return (s.exitCode, s.cancelled, trailing)
                    }
                    if let ready {
                        pipeCloser.closeAll()
                        emitLines(ready.trailing)
                        continuation.resume(returning: (ready.exitCode, ready.wasCancelled))
                    }
                }

                // Abort before spawning if already cancelled.
                let cancelledBeforeLaunch = state.withLock { s -> Bool in
                    if s.cancelled || Task.isCancelled {
                        s.cancelled = true
                        s.resumed = true
                        return true
                    }
                    return false
                }
                if cancelledBeforeLaunch {
                    pipeCloser.closeAll()
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    continuation.resume(returning: (-1, true))
                    return
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.withLock { $0.stdoutClosed = true }
                        finishIfReady()
                    } else {
                        let lines = state.withLock { s -> [String] in
                            Self.ingestStreamingChunk(
                                chunk,
                                into: &s.stdoutBuffer,
                                discardingUntilNewline: &s.stdoutDiscarding,
                                maxLineBytes: lineLimit
                            )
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
                            Self.ingestStreamingChunk(
                                chunk,
                                into: &s.stderrBuffer,
                                discardingUntilNewline: &s.stderrDiscarding,
                                maxLineBytes: lineLimit
                            )
                        }
                        emitLines(lines)
                    }
                }

                process.terminationHandler = { @Sendable proc in
                    let oldPID: pid_t? = state.withLock { s in
                        s.exitCode = proc.terminationStatus
                        s.processTerminated = true
                        let pid = s.pid
                        s.pid = nil
                        return pid
                    }
                    if let oldPID {
                        Self.unregisterActivePID(oldPID)
                    }
                    finishIfReady()

                    let stillAwaitingEOF = state.withLock { !$0.resumed && (!$0.stdoutClosed || !$0.stderrClosed) }
                    if stillAwaitingEOF {
                        let drainDelay = max(0.05, eofDrainTimeout)
                        Self.timerQueue.asyncAfter(deadline: .now() + drainDelay) {
                            let shouldForceClose = state.withLock { s -> Bool in
                                guard !s.resumed else { return false }
                                s.stdoutClosed = true
                                s.stderrClosed = true
                                return true
                            }
                            if shouldForceClose {
                                pipeCloser.closeAll()
                                finishIfReady()
                            }
                        }
                    }
                }

                do {
                    try process.run()
                    let pid = process.processIdentifier
                    let pidToTerminate: pid_t? = state.withLock { s in
                        guard !s.processTerminated else { return nil }
                        s.pid = pid
                        Self.registerActivePID(pid)
                        return s.cancelled ? pid : nil
                    }
                    if let pidToTerminate, pidToTerminate > 0 {
                        Self.terminateWithEscalation(
                            pid: pidToTerminate,
                            gracePeriod: terminationGracePeriod,
                            isTerminated: { state.withLock { $0.processTerminated } }
                        )
                    }
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                } catch {
                    pipeCloser.closeAll()
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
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
                Self.terminateWithEscalation(
                    pid: pid,
                    gracePeriod: terminationGracePeriod,
                    isTerminated: { state.withLock { $0.processTerminated } }
                )
            }
        }
    }

    private static func ingestStreamingChunk(
        _ chunk: Data,
        into buffer: inout Data,
        discardingUntilNewline: inout Bool,
        maxLineBytes: Int
    ) -> [String] {
        let newline: UInt8 = 0x0A
        let carriageReturn: UInt8 = 0x0D
        var lines: [String] = []
        var cursor = chunk.startIndex

        while cursor < chunk.endIndex {
            if discardingUntilNewline {
                if let sepIdx = chunk[cursor...].firstIndex(where: { $0 == newline || $0 == carriageReturn }) {
                    let next = chunk.index(after: sepIdx)
                    if chunk[sepIdx] == carriageReturn && next < chunk.endIndex && chunk[next] == newline {
                        cursor = chunk.index(after: next)
                    } else {
                        cursor = next
                    }
                    discardingUntilNewline = false
                } else {
                    return lines
                }
            }

            if let sepIdx = chunk[cursor...].firstIndex(where: { $0 == newline || $0 == carriageReturn }) {
                let slice = chunk[cursor..<sepIdx]
                let remaining = max(0, maxLineBytes - buffer.count)
                let wasTruncated = slice.count > remaining
                if remaining > 0 {
                    buffer.append(slice.prefix(remaining))
                }
                if !buffer.isEmpty {
                    var line = String(decoding: buffer, as: UTF8.self)
                    if wasTruncated {
                        line += "… [truncated]"
                    }
                    lines.append(line)
                    buffer.removeAll(keepingCapacity: true)
                }

                let next = chunk.index(after: sepIdx)
                if chunk[sepIdx] == carriageReturn && next < chunk.endIndex && chunk[next] == newline {
                    cursor = chunk.index(after: next)
                } else {
                    cursor = next
                }
            } else {
                let tail = chunk[cursor..<chunk.endIndex]
                let remaining = max(0, maxLineBytes - buffer.count)
                if tail.count > remaining {
                    if remaining > 0 {
                        buffer.append(tail.prefix(remaining))
                    }
                    if !buffer.isEmpty {
                        let line = String(decoding: buffer, as: UTF8.self) + "… [truncated]"
                        lines.append(line)
                        buffer.removeAll(keepingCapacity: false)
                    }
                    discardingUntilNewline = true
                } else {
                    buffer.append(tail)
                }
                break
            }
        }

        return lines
    }

    // Foundation FileHandle does not conform to Sendable; all teardown access is serialized via OSAllocatedUnfairLock.
    private final class SafePipeCloser: @unchecked Sendable {
        private let lock: OSAllocatedUnfairLock<(stdoutRead: FileHandle?, stderrRead: FileHandle?)>

        init(stdoutRead: FileHandle, stderrRead: FileHandle) {
            self.lock = OSAllocatedUnfairLock(initialState: (stdoutRead, stderrRead))
        }

        func closeAll() {
            let handles = lock.withLock { state -> (FileHandle?, FileHandle?) in
                let pair = state
                state = (nil, nil)
                return pair
            }
            if let stdout = handles.0 {
                stdout.readabilityHandler = nil
                try? stdout.close()
            }
            if let stderr = handles.1 {
                stderr.readabilityHandler = nil
                try? stderr.close()
            }
        }
    }

    private struct CaptureState: Sendable {
        var stdout = Data()
        var stderr = Data()
        var stdoutTruncated = false
        var stderrTruncated = false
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
        var stdoutDiscarding = false
        var stderrDiscarding = false
        var stdoutClosed = false
        var stderrClosed = false
        var processTerminated = false
        var exitCode: Int32 = 0
        var cancelled = false
        var resumed = false
        var pid: pid_t?
    }
}
