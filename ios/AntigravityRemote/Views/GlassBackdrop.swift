import SwiftUI

/// Subtle native ambient backdrop that lets SwiftUI's built-in Materials
/// (.ultraThinMaterial, .thinMaterial, .regularMaterial) render true glass translucency
/// in both Light and Dark Mode without custom shaders.
struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)

            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        Color.indigo.opacity(0.28),
                        Color.cyan.opacity(0.14),
                        Color.purple.opacity(0.20)
                    ]
                    : [
                        Color.blue.opacity(0.14),
                        Color.cyan.opacity(0.10),
                        Color.indigo.opacity(0.12)
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    Color.teal.opacity(colorScheme == .dark ? 0.18 : 0.10),
                    .clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }
}
