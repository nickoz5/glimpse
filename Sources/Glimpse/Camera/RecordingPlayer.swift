import AVFoundation
import Combine
import Foundation

/// Playback state for a test recording: play/pause, scrubbing and the current
/// position, kept out of the views.
///
/// Playback never starts or ends on its own: the clip opens paused on its first
/// frame and pauses on its last frame when it reaches the end. Only the user's
/// stop action (handled by `TestRecording`) ends the review.
@MainActor
final class RecordingPlayer: ObservableObject {
    let player: AVPlayer

    @Published private(set) var isPlaying = false
    /// Current position, in seconds.
    @Published private(set) var currentTime: Double = 0
    /// Length of the clip, in seconds; 0 until it has loaded.
    @Published private(set) var duration: Double = 0

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var isScrubbing = false
    private var wasPlayingBeforeScrub = false

    init(url: URL) {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing, time.isNumeric else { return }
                self.currentTime = time.seconds
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.currentTime = self.duration
            }
        }
        Task { [weak self] in
            guard let duration = try? await asset.load(.duration), duration.isNumeric else { return }
            self?.duration = duration.seconds
        }
    }

    /// Whether the position is at (or within a frame of) the end of the clip.
    var isAtEnd: Bool {
        duration > 0 && currentTime >= duration - 1.0 / 30
    }

    /// Plays from the current position, or from the start if at the end.
    func play() {
        if isAtEnd {
            seek(to: 0)
        }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    /// Call when a scrub gesture begins; playback pauses while dragging.
    func beginScrubbing() {
        guard !isScrubbing else { return }
        isScrubbing = true
        wasPlayingBeforeScrub = isPlaying
        pause()
    }

    /// Moves to `seconds`, showing that exact frame.
    func scrub(to seconds: Double) {
        seek(to: seconds)
    }

    /// Call when a scrub gesture ends; resumes if it was playing before.
    func endScrubbing() {
        guard isScrubbing else { return }
        isScrubbing = false
        if wasPlayingBeforeScrub && !isAtEnd {
            play()
        }
    }

    /// Stops playback and releases the file so it can be deleted.
    func stop() {
        player.pause()
        isPlaying = false
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player.replaceCurrentItem(with: nil)
    }

    private func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), duration)
        currentTime = clamped
        player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }
}
