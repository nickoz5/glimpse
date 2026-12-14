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

    /// Movie output for test recordings. It stays attached to the session
    /// from the moment the camera is configured: adding it to a running
    /// session can make the camera switch formats and restart, blanking the
    /// preview. It does no work until a recording starts.
    private let movieOutput = AVCaptureMovieFileOutput()
    /// Microphone input for test recordings, attached together with the
    /// camera for the same reason as `movieOutput`: adding an input to a
    /// running session restarts it and blanks the preview. The microphone is
    /// released whenever the session stops (the preview is hidden).
    private var audioInput: AVCaptureDeviceInput?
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
        // Ask for the microphone now too, so it can be attached with the
        // camera. The preview works without it; only test recording needs it.
        _ = await requestMicrophoneAccess()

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

    /// Reconfigures the session to capture from `device` (plus the default
    /// microphone, when permitted) and starts it.
    private func activate(_ device: CameraDevice) async {
        guard let captureDevice = AVCaptureDevice(uniqueID: device.id) else {
            state = .failed(.deviceUnavailable)
            return
        }
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            ? AVCaptureDevice.default(for: .audio).flatMap { try? AVCaptureDeviceInput(device: $0) }
            : nil

        // Safe across the actor boundary: both values are used only inside the
        // serialized `sessionQueue` block below.
        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let sessionDevice = captureDevice
        nonisolated(unsafe) let movieOutput = movieOutput
        nonisolated(unsafe) let sessionMicrophone = microphone
        let (configured, microphoneAdded): (Bool, Bool) = await withCheckedContinuation { continuation in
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
                    continuation.resume(returning: (false, false))
                    return
                }
                session.addInput(input)
                // The microphone and movie output are attached here, with the
                // camera, so starting a test recording never reconfigures the
                // running session (which would blank the preview).
                var microphoneAdded = false
                if let sessionMicrophone, session.canAddInput(sessionMicrophone) {
                    session.addInput(sessionMicrophone)
                    microphoneAdded = true
                }
                if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) {
                    session.addOutput(movieOutput)
                }
                session.commitConfiguration()
                if !session.isRunning {
                    session.startRunning()
                }
                continuation.resume(returning: (true, microphoneAdded))
            }
        }

        audioInput = microphoneAdded ? microphone : nil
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

    func prepareRecording() async throws {
        guard state == .running else { throw RecordingError.recordingFailed }
        // Normally attached when the preview opened.
        if audioInput != nil { return }

        // Fallback (access granted after the preview opened, or a microphone
        // connected since): attach it now. This reconfigures the running
        // session, so the preview may blank briefly this one time.
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw RecordingError.microphoneAccessDenied
        }
        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            throw RecordingError.noMicrophone
        }
        guard let input = try? AVCaptureDeviceInput(device: microphone) else {
            throw RecordingError.recordingFailed
        }

        // Safe across the actor boundary: used only inside the serialized
        // `sessionQueue` block below.
        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let sessionInput = input
        let attached: Bool = await withCheckedContinuation { continuation in
            sessionQueue.async {
                session.beginConfiguration()
                let canAdd = session.canAddInput(sessionInput)
                if canAdd {
                    session.addInput(sessionInput)
                }
                session.commitConfiguration()
                continuation.resume(returning: canAdd)
            }
        }
        guard attached else { throw RecordingError.recordingFailed }
        audioInput = input
        configurationGeneration &+= 1
    }

    func beginRecording(
        to url: URL,
        maxDuration: CMTime,
        onAutoStop: @escaping @MainActor @Sendable () -> Void
    ) async throws {
        guard audioInput != nil, recordingDelegate == nil else { throw RecordingError.recordingFailed }

        let delegate = MovieRecordingDelegate {
            Task { @MainActor in onAutoStop() }
        }
        recordingDelegate = delegate
        let mirrored = preferences.isCameraMirrored

        nonisolated(unsafe) let output = movieOutput
        sessionQueue.async {
            output.maxRecordedDuration = maxDuration
            // Record the image the way it is previewed, so playback looks
            // like what the user just saw. A connection property, applied
            // without reconfiguring the session.
            if let connection = output.connection(with: .video),
               connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrored
            }
            output.startRecording(to: url, recordingDelegate: delegate)
        }

        do {
            try await delegate.waitUntilStarted()
        } catch {
            recordingDelegate = nil
            throw RecordingError.recordingFailed
        }
    }

    func finishRecording() async throws -> URL {
        guard let delegate = recordingDelegate else { throw RecordingError.recordingFailed }
        requestStopRecording()
        defer { recordingDelegate = nil }
        do {
            return try await delegate.waitUntilFinished()
        } catch {
            throw RecordingError.recordingFailed
        }
    }

    func cancelRecording() async {
        if let delegate = recordingDelegate {
            requestStopRecording()
            _ = try? await delegate.waitUntilFinished()
            recordingDelegate = nil
        }
    }

    private func requestStopRecording() {
        nonisolated(unsafe) let output = movieOutput
        sessionQueue.async {
            if output.isRecording {
                output.stopRecording()
            }
        }
    }
}
