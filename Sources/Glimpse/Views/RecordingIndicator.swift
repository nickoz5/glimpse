import SwiftUI

/// Small "recording" pill: a pulsing red dot and the elapsed time.
struct RecordingIndicator: View {
    let startedAt: Date

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(.red)
                .symbolEffect(.pulse)
            Text(startedAt, style: .timer)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Recording")
    }
}
