import AppKit
import SwiftUI

/// Dismissible explanation shown over the preview when a test recording
/// cannot be made.
struct RecordingErrorBanner: View {
    let error: RecordingError
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(error.title)
                .font(.headline)
            Text(error.message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if error.isPermissionError {
                    Button("Open System Settings") {
                        openMicrophoneSettings()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("OK", action: dismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .padding(12)
    }

    private func openMicrophoneSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}
