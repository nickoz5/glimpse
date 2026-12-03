import AVFoundation
import Combine
import Foundation

/// Owns the capture session and all camera logic for the app.
///
/// Kept on the main actor so its observable state can drive SwiftUI directly,
/// while session start/stop work is dispatched to a private queue to avoid
/// blocking the UI.
@MainActor
final class CameraManager: ObservableObject {
    /// High-level state the preview UI renders from.
    enum State: Equatable {
        case idle
        case running
        case failed(CameraError)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var cameras: [CameraDevice] = []
    @Published private(set) var activeCameraID: String?
    /// Incremented each time the session's inputs are reconfigured.
    ///
    /// Reconfiguring replaces the preview layer's connection (resetting
    /// per-connection settings such as mirroring), so views use this to know
    /// when to re-apply them.
    @Published private(set) var configurationGeneration = 0

    /// The capture session, shared with the preview layer.
    let session = AVCaptureSession()

    private let discovery: CameraDiscovering
    private let preferences: Preferences
    private let sessionQueue = DispatchQueue(label: "com.glimpse.camera.session")

    /// Inputs/outputs attached to the session only while a test recording is
    /// in progress, so the microphone is not in use otherwise.
    private var audioInput: AVCaptureDeviceInput?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var recordingDelegate: MovieRecordingDelegate?

    init(discovery: CameraDiscovering = AVCameraDiscovery(), preferences: Preferences) {
        self.discovery = discovery
        self.preferences = preferences
    }

    /// Refreshes the device list and starts capture, requesting permission if
    /// it has not yet been determined.
    func start() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else {
                state = .failed(.accessDenied)
                return
            }
        case .denied, .restricted:
            state = .failed(.accessDenied)
            return
        @unknown default:
            state = .failed(.accessDenied)
            return
        }

        refreshCameras()
        guard let device = CameraSelection.resolve(
            available: cameras,
            preferredID: preferences.selectedCameraID
        ) else {
            state = .failed(.noDevicesFound)
            return
        }
        await activate(device)
    }

    /// Stops capture and releases the session inputs.
    func stop() {
        // Safe across the actor boundary: the session is only ever touched on
        // `sessionQueue`, never concurrently from the main actor.
        nonisolated(unsafe) let session = session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    /// Switches to the given camera and persists the choice.
    func select(cameraID: String) async {
        guard let device = cameras.first(where: { $0.id == cameraID }) else { return }
        preferences.selectedCameraID = cameraID
        await activate(device)
    }

    /// Re-reads the available device list without altering capture state.
    ///
    /// Used to keep the configuration menu current even before the preview has
    /// been opened.
    func refreshCameras() {
        cameras = discovery.availableCameras()
    }

    /// Reconfigures the session to capture from `device` and starts it.
    private func activate(_ device: CameraDevice) async {
        guard let captureDevice = AVCaptureDevice(uniqueID: device.id) else {
            state = .failed(.deviceUnavailable)
            return
        }

        // Safe across the actor boundary: both values are used only inside the
        // serialized `sessionQueue` block below.
        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let sessionDevice = captureDevice
        let configured: Bool = await withCheckedContinuation { continuation in
            sessionQueue.async {
                session.beginConfiguration()
                for existing in session.inputs {
                    session.removeInput(existing)
                }
                guard
                    let input = try? AVCaptureDeviceInput(device: sessionDevice),
                    session.canAddInput(input)
                else {
                    session.commitConfiguration()
                    continuation.resume(returning: false)
                    return
                }
                session.addInput(input)
                session.commitConfiguration()
                if !session.isRunning {
                    session.startRunning()
                }
                continuation.resume(returning: true)
            }
        }

        if configured {
            activeCameraID = device.id
            configurationGeneration &+= 1
            state = .running
        } else {
            state = .failed(.deviceUnavailable)
        }
    }
}

// MARK: - Test recording

extension CameraManager: TestRecorderBackend {
    func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    func beginRecording(
        to url: URL,
        maxDuration: CMTime,
        onAutoStop: @escaping @MainActor @Sendable () -> Void
    ) async throws {
        guard state == .running, movieOutput == nil else { throw RecordingError.recordingFailed }
        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            throw RecordingError.noMicrophone
        }
        guard let input = try? AVCaptureDeviceInput(device: microphone) else {
            throw RecordingError.recordingFailed
        }

        let output = AVCaptureMovieFileOutput()
        output.maxRecordedDuration = maxDuration
        let delegate = MovieRecordingDelegate {
            Task { @MainActor in onAutoStop() }
        }
        let mirrored = preferences.isCameraMirrored

        // Safe across the actor boundary: these are used only inside the
        // serialized `sessionQueue` block below.
        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let sessionInput = input
        nonisolated(unsafe) let sessionOutput = output
        let attached: Bool = await withCheckedContinuation { continuation in
            sessionQueue.async {
                session.beginConfiguration()
                guard session.canAddInput(sessionInput), session.canAddOutput(sessionOutput) else {
                    session.commitConfiguration()
                    continuation.resume(returning: false)
                    return
                }
                session.addInput(sessionInput)
                session.addOutput(sessionOutput)
                // Record the image the way it is previewed, so playback looks
                // like what the user just saw.
                if let connection = sessionOutput.connection(with: .video),
                   connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = mirrored
                }
                session.commitConfiguration()
                sessionOutput.startRecording(to: url, recordingDelegate: delegate)
                continuation.resume(returning: true)
            }
        }
        guard attached else { throw RecordingError.recordingFailed }

        audioInput = input
        movieOutput = output
        recordingDelegate = delegate
        // Adding inputs/outputs replaces the preview connection.
        configurationGeneration &+= 1

        do {
            try await delegate.waitUntilStarted()
        } catch {
            await detachRecording()
            throw RecordingError.recordingFailed
        }
    }

    func finishRecording() async throws -> URL {
        guard let delegate = recordingDelegate else { throw RecordingError.recordingFailed }
        requestStopRecording()
        do {
            let url = try await delegate.waitUntilFinished()
            await detachRecording()
            return url
        } catch {
            await detachRecording()
            throw RecordingError.recordingFailed
        }
    }

    func cancelRecording() async {
        guard let delegate = recordingDelegate else { return }
        requestStopRecording()
        _ = try? await delegate.waitUntilFinished()
        await detachRecording()
    }

    private func requestStopRecording() {
        guard let movieOutput else { return }
        nonisolated(unsafe) let output = movieOutput
        sessionQueue.async {
            if output.isRecording {
                output.stopRecording()
            }
        }
    }

    /// Removes the microphone and movie output. Idempotent.
    private func detachRecording() async {
        guard let output = movieOutput else { return }
        let input = audioInput
        movieOutput = nil
        audioInput = nil
        recordingDelegate = nil

        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let sessionOutput = output
        nonisolated(unsafe) let sessionInput = input
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                session.beginConfiguration()
                session.removeOutput(sessionOutput)
                if let sessionInput {
                    session.removeInput(sessionInput)
                }
                session.commitConfiguration()
                continuation.resume()
            }
        }
        configurationGeneration &+= 1
    }
}
