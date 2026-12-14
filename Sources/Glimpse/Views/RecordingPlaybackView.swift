import AVKit
import SwiftUI

/// Shows a test recording, filling the preview like the live camera.
///
/// AppKit's `AVPlayerView` is used so the clip can fill the window with the
/// same aspect-fill gravity as the live preview. Its built-in controls are
/// hidden; `PlaybackControls` drives the player instead.
struct RecordingPlaybackView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspectFill
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player = nil
    }
}
