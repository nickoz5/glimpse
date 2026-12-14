import AVFoundation
import Combine
import Foundation

/// The capture operations the test recording needs. `CameraManager` provides
/// them; tests substitute a fake.
@MainActor
protocol TestRecorderBackend: AnyObject {
    /// Returns whether microphone access is granted, prompting if undetermined.
    func requestMicrophoneAccess() async -> Bool
    /// Makes sure the microphone is attached, so recording can start the
    /// moment the countdown ends. Throws if it is unavailable.
    func prepareRecording() async throws
    /// Starts writing to `url`; requires `prepareRecording()` first. `onAutoStop` fires if the recording ends
    /// without `finishRecording()` being called (e.g. the duration cap).
    func beginRecording(
        to url: URL,
        maxDuration: CMTime,
        onAutoStop: @escaping @MainActor @Sendable () -> Void
    ) async throws
    /// Stops recording, waits for the file to be finalised and returns it.
    func finishRecording() async throws -> URL
    /// Stops recording (if any) and discards the result.
    func cancelRecording() async
}

/// Drives the "test camera & microphone" flow: a countdown, a short recording,
/// and a review of it, after which the recording is deleted.
///
/// Recordings live in a private temporary folder and never outlive their
/// review: they are deleted when the user stops the playback, when the flow is
/// cancelled, and (as a safety net) on launch and quit.
@MainActor
final class TestRecording: ObservableObject {
    enum Phase: Equatable {
        case idle
        case countingDown(Int)
        case recording(startedAt: Date)
        case finishing
        case playingBack(URL)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var error: RecordingError?
    /// Playback of the finished recording; set only while `playingBack`.
    @Published private(set) var player: RecordingPlayer?

    /// Folder holding the in-flight recording.
    let directory: URL

    private let backend: TestRecorderBackend
    private let countdownStart: Int
    private let tick: Duration
    private let maxDuration: CMTime
    private var startTask: Task<Void, Never>?
    private var fileURL: URL?

    static let defaultDirectory = FileManager.default.temporaryDirectory
        .appending(path: "GlimpseTest", directoryHint: .isDirectory)

    init(
        backend: TestRecorderBackend,
        directory: URL = TestRecording.defaultDirectory,
        countdownStart: Int = 3,
        tick: Duration = .seconds(1),
        maxDuration: CMTime = CMTime(seconds: 60, preferredTimescale: 600)
    ) {
        self.backend = backend
        self.directory = directory
        self.countdownStart = countdownStart
        self.tick = tick
        self.maxDuration = maxDuration
    }

    /// The single button's action; its meaning depends on the phase.
    func toggle() {
        switch phase {
        case .idle:
            start()
        case .countingDown:
            Task { await cancel() }
        case .recording:
            Task { await stop() }
        case .finishing:
            break
        case .playingBack:
            finishPlayback()
        }
    }

    /// Asks for microphone access, counts down, then starts recording.
    func start() {
        guard phase == .idle, startTask == nil else { return }
        error = nil
        startTask = Task { [weak self] in
            await self?.runStart()
            self?.startTask = nil
        }
    }

    /// Stops the recording and opens it for review, paused on its first frame.
    func stop() async {
        guard case .recording = phase else { return }
        phase = .finishing
        do {
            let url = try await backend.finishRecording()
            guard phase == .finishing else {
                // Cancelled while finishing; `cancel()` removes the file.
                return
            }
            fileURL = url
            player = RecordingPlayer(url: url)
            phase = .playingBack(url)
        } catch {
            guard phase == .finishing else { return }
            deleteRecording()
            self.error = .recordingFailed
            phase = .idle
        }
    }

    /// Ends the review (the playback stop button) and deletes the recording.
    func finishPlayback() {
        guard case .playingBack = phase else { return }
        releasePlayer()
        deleteRecording()
        phase = .idle
    }

    /// Abandons the flow in any phase and deletes any recording.
    ///
    /// Waits until the capture side has let go of the file, so the session can
    /// safely be stopped or reconfigured afterwards.
    func cancel() async {
        let previous = phase
        phase = .idle
        if let startTask {
            startTask.cancel()
            await startTask.value
        }
        releasePlayer()
        switch previous {
        case .recording, .finishing:
            await backend.cancelRecording()
        case .idle, .countingDown, .playingBack:
            break
        }
        deleteRecording()
    }

    func dismissError() {
        error = nil
    }

    /// Removes the recordings folder; called on launch and quit so nothing is
    /// left behind even after a crash.
    func purgeLeftovers() {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Private

    private func runStart() async {
        guard await backend.requestMicrophoneAccess() else {
            if !Task.isCancelled { error = .microphoneAccessDenied }
            return
        }
        guard !Task.isCancelled else { return }

        phase = .countingDown(countdownStart)
        do {
            try await backend.prepareRecording()
        } catch {
            await backend.cancelRecording()
            guard !Task.isCancelled else { return }
            fail(with: error)
            return
        }

        for value in stride(from: countdownStart, through: 1, by: -1) {
            guard !Task.isCancelled else { break }
            phase = .countingDown(value)
            try? await Task.sleep(for: tick)
        }
        guard !Task.isCancelled else {
            await backend.cancelRecording()
            return
        }

        let url = directory.appending(path: "\(UUID().uuidString).mov")
        fileURL = url
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await backend.beginRecording(to: url, maxDuration: maxDuration) { [weak self] in
                Task { await self?.stop() }
            }
        } catch {
            await backend.cancelRecording()
            deleteRecording()
            guard !Task.isCancelled else { return }
            fail(with: error)
            return
        }

        guard !Task.isCancelled else {
            await backend.cancelRecording()
            deleteRecording()
            return
        }
        phase = .recording(startedAt: .now)
    }

    private func fail(with error: Error) {
        self.error = (error as? RecordingError) ?? .recordingFailed
        phase = .idle
    }

    private func releasePlayer() {
        player?.stop()
        player = nil
    }

    private func deleteRecording() {
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
        self.fileURL = nil
    }
}
