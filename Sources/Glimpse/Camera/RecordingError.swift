import Foundation

/// User-facing failures of the test recording, shaped like `CameraError` so
/// the preview can explain them consistently.
enum RecordingError: Error, Equatable, Sendable {
    /// Microphone access has not been granted.
    case microphoneAccessDenied
    /// No audio input device was found.
    case noMicrophone
    /// The recording could not be started or finished.
    case recordingFailed

    /// Short headline shown in the recording error banner.
    var title: String {
        switch self {
        case .microphoneAccessDenied: return "Microphone Access Needed"
        case .noMicrophone: return "No Microphone Found"
        case .recordingFailed: return "Recording Failed"
        }
    }

    /// Clear explanation of the failure and how to resolve it.
    var message: String {
        switch self {
        case .microphoneAccessDenied:
            return "Glimpse needs permission to use the microphone for a test recording. Grant access in System Settings › Privacy & Security › Microphone."
        case .noMicrophone:
            return "Connect a microphone and try again."
        case .recordingFailed:
            return "The test recording could not be completed. Please try again."
        }
    }

    /// Whether the failure can be resolved from System Settings.
    var isPermissionError: Bool {
        self == .microphoneAccessDenied
    }
}
