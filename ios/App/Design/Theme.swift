import MnesaCore
import SwiftUI

extension Color {
    /// The prototype's hex colors. Eight digits include opacity.
    init(hex: UInt32) {
        let hasAlpha = hex > 0xFFFFFF
        let rgb = hasAlpha ? hex >> 8 : hex
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255,
                  opacity: hasAlpha ? Double(hex & 255) / 255 : 1)
    }

    static func white(_ alpha: Double) -> Color { Color(.sRGB, white: 1, opacity: alpha / 255) }

    static let canvas = Color(hex: 0x111416)
    static let panel = Color(hex: 0x1C2023)
    static let sheet = Color(hex: 0x191D20)
    static let field = Color(hex: 0x252A2E)
    static let mint = Color(hex: 0xB2E7D1)
    static let ink = Color(hex: 0xF3F5F4)
    static let muted = Color(hex: 0x969FA2)
    static let hint = Color(hex: 0x939DA0)
    static let danger = Color(hex: 0xF19991)
}

extension ReminderIcon {
    var color: Color {
        switch self {
        case .water: Color(hex: 0x89C6ED)
        case .move: Color(hex: 0xB4E3C6)
        case .eye: Color(hex: 0xC8B6ED)
        case .book: Color(hex: 0xEFC28F)
        case .heart: Color(hex: 0xECAAA9)
        case .bell: Color(hex: 0xC5CDD0)
        }
    }
}

extension Animation {
    /// CSS "ease-out" and "ease".
    static func cssEaseOut(_ seconds: Double) -> Animation { .timingCurve(0, 0, 0.58, 1, duration: seconds) }
    static func cssEase(_ seconds: Double) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: seconds) }
}

/// Runs a change with an entrance animation, unless animations are switched off.
@MainActor
func animated(_ animation: Animation, _ change: () -> Void) {
    withAnimation(UIView.areAnimationsEnabled ? animation : nil, change)
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(.cssEase(0.15), value: configuration.isPressed)
    }
}

extension View {
    /// Fill and a 1-point inner border, as a CSS box draws them.
    func box(_ fill: Color, radius: CGFloat, border: Color = .clear) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .circular))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(border, lineWidth: 1))
    }

    /// Makes a small control at least 44 points tall and wide to touch, without moving anything.
    func touchArea(width: CGFloat = 44, height: CGFloat) -> some View {
        contentShape(TouchShape(extraWidth: max(0, 44 - width) / 2, extraHeight: max(0, 44 - height) / 2))
    }
}

struct TouchShape: Shape {
    var extraWidth: CGFloat
    var extraHeight: CGFloat
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: -extraWidth, dy: -extraHeight)) }
}
