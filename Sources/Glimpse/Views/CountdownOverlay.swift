import SwiftUI

/// Large countdown number centred over the preview. Each number appears at
/// full strength and fades out while growing slightly, ready for the next.
struct CountdownOverlay: View {
    let value: Int

    var body: some View {
        GeometryReader { proxy in
            CountdownNumber(
                value: value,
                size: min(proxy.size.height * 0.5, proxy.size.width * 0.4, 160)
            )
            // A new identity per number restarts the fade for each one.
            .id(value)
            .transition(.identity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityLabel("Recording starts in \(value)")
    }
}

private struct CountdownNumber: View {
    let value: Int
    let size: CGFloat

    @State private var isFaded = false

    var body: some View {
        Text("\(value)")
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 12, y: 2)
            .opacity(isFaded ? 0 : 1)
            .scaleEffect(isFaded ? 1.35 : 1)
            .onAppear {
                withAnimation(.easeIn(duration: 0.9)) {
                    isFaded = true
                }
            }
    }
}
