import SwiftUI

/// Deckt eine frisch gescannte Seite von oben nach unten auf, an der Kante läuft
/// der grüne Scanstrahl mit (wie auf der Website). Bei `progress` 1 unsichtbar.
struct ScanReveal: ViewModifier, Animatable {
    /// 0 = Seite noch verdeckt, 1 = ganz zu sehen.
    var progress: Double

    static let animation = Animation.easeInOut(duration: 1.1)
    private static let beamColor = Color(red: 0.84, green: 1, blue: 0.25)
    /// Platz für den Schatten der Seite, den die Maske sonst abschneidet.
    private static let shadowRoom: CGFloat = 80

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .mask {
                GeometryReader { geometry in
                    // Der Schatten unter der Seite kommt erst ganz am Schluss dazu.
                    let bottom = Self.shadowRoom * max(0, (progress - 0.9) / 0.1)
                    Rectangle()
                        .frame(width: geometry.size.width + 2 * Self.shadowRoom,
                               height: Self.shadowRoom + geometry.size.height * progress + bottom)
                        .offset(x: -Self.shadowRoom, y: -Self.shadowRoom)
                }
            }
            .background { Color.white.opacity(0.1 * (1 - progress)) }
            .overlay {
                if progress < 1 {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(Self.beamColor)
                            .frame(width: geometry.size.width + 56, height: 6)
                            .shadow(color: Self.beamColor.opacity(0.8), radius: 9)
                            .shadow(color: Self.beamColor.opacity(0.55), radius: 24)
                            .position(x: geometry.size.width / 2, y: geometry.size.height * progress)
                            .opacity(min(1, sin(progress * .pi) * 4))
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}
