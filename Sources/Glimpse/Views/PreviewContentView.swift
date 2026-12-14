import SwiftUI

/// Root content of the floating preview window.
///
/// Renders the live camera, a loading state, or a native error view depending
/// on the manager's state. The camera lifecycle (start/stop) is driven by the
/// window controller in step with the window's visibility, not by this view.
/// While the camera is running it also hosts the test-recording controls:
/// countdown, recording indicator, the record button, and playback with its
/// controls.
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
            // instant once the review ends.
            if let player = recording.player {
                RecordingPlaybackView(player: player.player)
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
        .overlay(alignment: .bottom) {
            if let player = recording.player {
                PlaybackControls(player: player) {
                    recording.finishPlayback()
                }
                .padding(8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            // During review the playback bar's stop button takes its place.
            if recording.player == nil {
                RecordButton(phase: recording.phase) {
                    recording.toggle()
                }
                .padding(8)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: recording.phase)
    }
}
