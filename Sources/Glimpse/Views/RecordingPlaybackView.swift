import AVKit
import SwiftUI

/// Plays a test recording once, filling the preview like the live camera, and
/// reports when it reaches the end.
///
/// AppKit's `AVPlayerView` is used so the clip can fill the window with the
/// same aspect-fill gravity as the live preview and without playback chrome.
struct RecordingPlaybackView: NSViewRepresentable {
    let url: URL
    let onFinished: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspectFill
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        view.player = player
        context.coordinator.onFinished = onFinished
        context.coordinator.observeEnd(of: item)
        player.play()
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        context.coordinator.onFinished = onFinished
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) {
        nsView.player?.pause()
        nsView.player = nil
        coordinator.stopObserving()
    }

    @MainActor
    final class Coordinator {
        var onFinished: (() -> Void)?
        private var observer: NSObjectProtocol?

        func observeEnd(of item: AVPlayerItem) {
            observer = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onFinished?()
                }
            }
        }

        func stopObserving() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
        }
    }
}
