import AVFoundation
import XCTest
@testable import Glimpse

@MainActor
final class TestRecordingTests: XCTestCase {
    private var directory: URL!
    private var backend: FakeRecorderBackend!
    private var recording: TestRecording!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "GlimpseTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        backend = FakeRecorderBackend()
        recording = TestRecording(
            backend: backend,
            directory: directory,
            countdownStart: 3,
            tick: .milliseconds(10)
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testCountsDownThenRecords() async throws {
        var seen: [Int] = []
        recording.start()
        try await waitUntil {
            if case .countingDown(let value) = self.recording.phase, seen.last != value {
                seen.append(value)
            }
            return self.isRecording
        }
        XCTAssertEqual(seen, [3, 2, 1])
        XCTAssertEqual(backend.prepareCount, 1)
        XCTAssertEqual(backend.beginCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(backend.url).path))
    }

    func testCancelDuringCountdownNeverRecords() async throws {
        recording.start()
        try await waitUntil { self.recording.phase == .countingDown(2) }
        XCTAssertEqual(backend.prepareCount, 1, "Readiness is checked before the countdown runs")
        await recording.cancel()
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertEqual(backend.beginCount, 0)
    }

    func testPrepareFailureReportsErrorAndStaysIdle() async throws {
        backend.prepareError = RecordingError.noMicrophone
        recording.start()
        try await waitUntil { self.recording.error != nil }
        XCTAssertEqual(recording.error, .noMicrophone)
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertEqual(backend.beginCount, 0)
    }

    func testStopPlaysBackThenDeletesAfterPlayback() async throws {
        recording.start()
        try await waitUntil { self.isRecording }
        await recording.stop()
        let url = try XCTUnwrap(backend.url)
        XCTAssertEqual(recording.phase, .playingBack(url))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        // Playback waits for the user to press play.
        let player = try XCTUnwrap(recording.player)
        XCTAssertFalse(player.isPlaying)

        recording.finishPlayback()
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertNil(recording.player)
        XCTAssertNil(player.player.currentItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAutoStopMovesToPlayback() async throws {
        recording.start()
        try await waitUntil { self.isRecording }
        backend.onAutoStop?()
        try await waitUntil {
            if case .playingBack = self.recording.phase { return true }
            return false
        }
    }

    func testCancelWhileRecordingDeletesFile() async throws {
        recording.start()
        try await waitUntil { self.isRecording }
        let url = try XCTUnwrap(backend.url)
        await recording.cancel()
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertEqual(backend.cancelCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCancelDuringPlaybackDeletesFile() async throws {
        recording.start()
        try await waitUntil { self.isRecording }
        await recording.stop()
        let url = try XCTUnwrap(backend.url)
        await recording.cancel()
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertNil(recording.player)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testMicrophoneDeniedReportsErrorAndStaysIdle() async throws {
        backend.microphoneGranted = false
        recording.start()
        try await waitUntil { self.recording.error != nil }
        XCTAssertEqual(recording.error, .microphoneAccessDenied)
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertEqual(backend.beginCount, 0)
    }

    func testBeginFailureReportsErrorAndDeletesFile() async throws {
        backend.beginError = RecordingError.noMicrophone
        recording.start()
        try await waitUntil { self.recording.error != nil }
        XCTAssertEqual(recording.error, .noMicrophone)
        XCTAssertEqual(recording.phase, .idle)
        let url = try XCTUnwrap(backend.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testFinishFailureReportsErrorAndDeletesFile() async throws {
        recording.start()
        try await waitUntil { self.isRecording }
        backend.finishError = RecordingError.recordingFailed
        await recording.stop()
        XCTAssertEqual(recording.error, .recordingFailed)
        XCTAssertEqual(recording.phase, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(backend.url).path))
    }

    func testPurgeLeftoversRemovesFolder() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: directory.appending(path: "old.mov").path, contents: Data())
        recording.purgeLeftovers()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    // MARK: - Helpers

    private var isRecording: Bool {
        if case .recording = recording.phase { return true }
        return false
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }
}

@MainActor
private final class FakeRecorderBackend: TestRecorderBackend {
    var microphoneGranted = true
    var prepareError: Error?
    var beginError: Error?
    var finishError: Error?
    private(set) var prepareCount = 0
    private(set) var beginCount = 0
    private(set) var cancelCount = 0
    private(set) var url: URL?
    private(set) var onAutoStop: (@MainActor @Sendable () -> Void)?

    func requestMicrophoneAccess() async -> Bool {
        microphoneGranted
    }

    func prepareRecording() async throws {
        if let prepareError { throw prepareError }
        prepareCount += 1
    }

    func beginRecording(
        to url: URL,
        maxDuration: CMTime,
        onAutoStop: @escaping @MainActor @Sendable () -> Void
    ) async throws {
        self.url = url
        if let beginError {
            FileManager.default.createFile(atPath: url.path, contents: Data())
            throw beginError
        }
        beginCount += 1
        self.onAutoStop = onAutoStop
        FileManager.default.createFile(atPath: url.path, contents: Data("clip".utf8))
    }

    func finishRecording() async throws -> URL {
        if let finishError { throw finishError }
        return try XCTUnwrap(url)
    }

    func cancelRecording() async {
        cancelCount += 1
    }
}

final class PlaybackControlsTests: XCTestCase {
    func testFormatsTimeAsMinutesAndSeconds() {
        XCTAssertEqual(PlaybackControls.format(0), "0:00")
        XCTAssertEqual(PlaybackControls.format(7.9), "0:07")
        XCTAssertEqual(PlaybackControls.format(65), "1:05")
        XCTAssertEqual(PlaybackControls.format(-1), "0:00")
    }
}
