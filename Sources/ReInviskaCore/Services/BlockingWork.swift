import Foundation
import os

/// Runs synchronous framework calls that may block on a private GCD thread instead of Swift's cooperative pool.
///
/// The pool has one thread per core. When all of them block, macOS also stops giving threads to GCD's global
/// default queue. AVFoundation delivers samples there, so as many concurrent `copyNextSampleBuffer` calls as
/// there are cores deadlock the process. `AVAssetReaderOutput.Provider.next()` makes the same blocking call.
/// A private serial queue always gets a thread of its own. `DispatchQueue.global()` does not.
enum BlockingWork {
    enum Failure: LocalizedError {
        case stalled

        var errorDescription: String? { "The system media framework stopped responding." }
    }

    /// Shared by the worker, which reports progress, and the timers that give up on it.
    final class Monitor: Sendable {
        private struct State {
            var lastProgress = DispatchTime.now()
            var stopped = false
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        func madeProgress() {
            state.withLock { $0.lastProgress = .now() }
        }

        /// Throws once the caller was cancelled or stopped waiting. Call it between blocking calls.
        func checkCancellation() throws {
            if state.withLock({ $0.stopped }) { throw CancellationError() }
        }

        func stallDeadline(after timeout: TimeInterval) -> DispatchTime {
            state.withLock { $0.lastProgress } + timeout
        }

        fileprivate func stop() {
            state.withLock { $0.stopped = true }
        }
    }

    private static let timerQueue = DispatchQueue(label: "com.mobiusgt.reinviska.blocking-work-timer", qos: .userInitiated)

    /// Always resumes. Cancellation lets `body` clean up for `cancellationGrace` seconds, and a call without
    /// progress for `stallTimeout` seconds throws `Failure.stalled`. Both then abandon a thread that never returns.
    static func run<Value: Sendable>(
        stallTimeout: TimeInterval = 300,
        cancellationGrace: TimeInterval = 5,
        _ body: sending @escaping (Monitor) throws -> Value
    ) async throws -> Value {
        let monitor = Monitor()
        // `sending` gives up the closure for good, and only the worker opens the box.
        let work = OSAllocatedUnfairLock(uncheckedState: body)
        let waiting = OSAllocatedUnfairLock<CheckedContinuation<Value, any Error>?>(initialState: nil)
        let finish: @Sendable (Result<Value, any Error>) -> Void = { result in
            let continuation = waiting.withLock { current in
                defer { current = nil }
                return current
            }
            continuation?.resume(with: result)
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting.withLock { $0 = continuation }
                DispatchQueue(label: "com.mobiusgt.reinviska.blocking-work", qos: .userInitiated).async {
                    finish(Result {
                        try monitor.checkCancellation()
                        return try work.withLockUnchecked { $0 }(monitor)
                    })
                }
                watch(monitor, stallTimeout: stallTimeout) { finish(.failure(Failure.stalled)) }
            }
        } onCancel: {
            monitor.stop()
            timerQueue.asyncAfter(deadline: .now() + cancellationGrace) { finish(.failure(CancellationError())) }
        }
    }

    /// The weak reference ends the timer once the work has returned.
    private static func watch(_ monitor: Monitor, stallTimeout: TimeInterval, onStall: @escaping @Sendable () -> Void) {
        timerQueue.asyncAfter(deadline: monitor.stallDeadline(after: stallTimeout)) { [weak monitor] in
            guard let monitor else { return }
            guard monitor.stallDeadline(after: stallTimeout) <= .now() else {
                watch(monitor, stallTimeout: stallTimeout, onStall: onStall)
                return
            }
            // Report the stall before the worker can see the stop and report a cancellation instead.
            onStall()
            monitor.stop()
        }
    }
}
