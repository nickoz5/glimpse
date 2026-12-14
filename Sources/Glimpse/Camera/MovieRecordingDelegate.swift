import AVFoundation
import Foundation

/// Bridges `AVCaptureFileOutputRecordingDelegate` callbacks to async/await.
///
/// The callbacks arrive on an arbitrary queue, so all state is guarded by a
/// lock. A recording can finish without being asked to (the maximum duration
/// was reached, or the session was interrupted); `onUnrequestedFinish` reports
/// that so the caller can react.
final class MovieRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var didStart = false
    private var outcome: Result<URL, Error>?
    private var startWaiters: [CheckedContinuation<Void, Error>] = []
    private var finishWaiters: [CheckedContinuation<URL, Error>] = []
    private var finishRequested = false
    private let onUnrequestedFinish: @Sendable () -> Void

    init(onUnrequestedFinish: @escaping @Sendable () -> Void) {
        self.onUnrequestedFinish = onUnrequestedFinish
    }

    /// Suspends until recording has started, or throws if it failed first.
    func waitUntilStarted() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if didStart {
                lock.unlock()
                continuation.resume()
            } else if case .failure(let error) = outcome {
                lock.unlock()
                continuation.resume(throwing: error)
            } else {
                startWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    /// Suspends until the movie file has been finalised and returns its URL.
    func waitUntilFinished() async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            lock.lock()
            finishRequested = true
            if let outcome {
                lock.unlock()
                continuation.resume(with: outcome)
            } else {
                finishWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    // MARK: - AVCaptureFileOutputRecordingDelegate

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        lock.lock()
        didStart = true
        let waiters = startWaiters
        startWaiters = []
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        let result = Self.result(for: outputFileURL, error: error)

        lock.lock()
        outcome = result
        let started = didStart
        let requested = finishRequested
        let starters = startWaiters
        let finishers = finishWaiters
        startWaiters = []
        finishWaiters = []
        lock.unlock()

        for waiter in starters {
            switch result {
            case .success: waiter.resume()
            case .failure(let error): waiter.resume(throwing: error)
            }
        }
        finishers.forEach { $0.resume(with: result) }
        if started && !requested {
            onUnrequestedFinish()
        }
    }

    /// A recording that stopped with an error can still have produced a
    /// playable file (for example when the maximum duration was reached).
    private static func result(for url: URL, error: Error?) -> Result<URL, Error> {
        guard let error else { return .success(url) }
        let info = (error as NSError).userInfo
        if info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true {
            return .success(url)
        }
        return .failure(error)
    }
}
