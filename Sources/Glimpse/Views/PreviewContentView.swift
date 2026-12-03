import SwiftUI

/// Root content of the floating preview window.
///
/// Renders the live camera, a loading state, or a native error view depending
/// on the manager's state. The camera lifecycle (start/stop) is driven by the
/// window controller in step with the window's visibility, not by this view.
/// While the camera is running it also hosts the test-recording controls:
/// countdown, recording indicator, playback and the record button.
struct PreviewContentView: View {
    @ObservedObject var camera: CameraManager
    @ObservedObject var preferences: Preferences
    @ObservedObject var recording: TestRecording

    var body: some View {
        Group {
            switch camera.state {
            case .idle:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
            case .running:
                runningContent
            case .failed(let error):
                CameraErrorView(error: error)
            }
        }
    }

    private var runningContent: some View {
        ZStack {
            CameraPreviewView(
                session: camera.session,
                isMirrored: preferences.isCameraMirrored,
                configurationGeneration: camera.configurationGeneration
            )
            // Playback sits above the live preview so returning to it is
            // instant once the clip ends.
            if case .playingBack(let url) = recording.phase {
                RecordingPlaybackView(url: url) {
                    recording.finishPlayback()
                }
                .id(url)
                .transition(.opacity)
            }
            if case .countingDown(let value) = recording.phase {
                CountdownOverlay(value: value)
            }
        }
        .overlay(alignment: .top) {
            if case .recording(let startedAt) = recording.phase {
                RecordingIndicator(startedAt: startedAt)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .overlay {
            if let error = recording.error {
                RecordingErrorBanner(error: error) {
                    recording.dismissError()
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            RecordButton(phase: recording.phase) {
                recording.toggle()
            }
            .padding(8)
        }
        .animation(.easeInOut(duration: 0.2), value: recording.phase)
    }
}
