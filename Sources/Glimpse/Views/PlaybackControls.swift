import SwiftUI

/// Glass control bar for reviewing a test recording: play/pause, a scrubber
/// to rewind, skip or drag to any point, the time, and a stop button that ends
/// the review and deletes the recording.
struct PlaybackControls: View {
    @ObservedObject var player: RecordingPlayer
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ControlButton(
                systemName: player.isPlaying ? "pause.fill" : "play.fill",
                label: player.isPlaying ? "Pause" : "Play"
            ) {
                player.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])

            Slider(
                value: Binding(
                    get: { player.currentTime },
                    set: { player.scrub(to: $0) }
                ),
                in: 0...max(player.duration, 0.01)
            ) { isEditing in
                isEditing ? player.beginScrubbing() : player.endScrubbing()
            }
            .controlSize(.small)
            .disabled(player.duration == 0)
            .accessibilityLabel("Playback position")

            // Drop the time label when the window is too narrow for it.
            ViewThatFits(in: .horizontal) {
                timeLabel
                Color.clear.frame(width: 0)
            }

            ControlButton(systemName: "stop.fill", label: "Stop and delete recording", tint: .red) {
                onStop()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
    }

    private var timeLabel: some View {
        Text("\(Self.format(player.currentTime)) / \(Self.format(player.duration))")
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    /// Formats seconds as `m:ss`.
    static func format(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Small round icon button used in the playback bar.
private struct ControlButton: View {
    let systemName: String
    let label: String
    var tint: Color = .primary
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 24)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(isHovered ? 0.12 : 0), in: .circle)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
