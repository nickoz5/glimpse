import SwiftUI

/// Round glass button in the preview's bottom-right corner that starts or
/// stops a test recording. It is hidden during playback, where the playback
/// bar's stop button takes its place.
///
/// Styled to match `PreviewCloseButton` so the two controls read as a pair.
struct RecordButton: View {
    /// Diameter of the button, in points.
    static let diameter: CGFloat = 28

    let phase: TestRecording.Phase
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: symbolSize, weight: .bold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.diameter, height: Self.diameter)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .scaleEffect(isHovered ? 1.1 : 1)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .disabled(phase == .finishing)
        .help(label)
        .accessibilityLabel(label)
    }

    private var symbolName: String {
        switch phase {
        case .idle: return "circle.fill"
        case .countingDown, .recording, .finishing: return "stop.fill"
        case .playingBack: return "xmark"
        }
    }

    private var symbolSize: CGFloat {
        switch phase {
        case .idle: return 13
        case .countingDown, .recording, .finishing: return 11
        case .playingBack: return 10
        }
    }

    private var tint: Color {
        switch phase {
        case .idle, .recording, .finishing: return .red
        case .countingDown, .playingBack: return .primary
        }
    }

    private var label: String {
        switch phase {
        case .idle: return "Test camera & microphone"
        case .countingDown: return "Cancel test recording"
        case .recording, .finishing: return "Stop recording"
        case .playingBack: return "Close playback"
        }
    }
}
