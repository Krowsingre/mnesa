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

    /// The approved dark color and its counterpart in the light look.
    init(_ dark: UInt32, light: UInt32) {
        let dark = UIColor(Color(hex: dark)), light = UIColor(Color(hex: light))
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }

    /// White laid thinly over a dark surface, or a little more black over a light one.
    static func veil(_ alpha: Double) -> Color {
        let dark = UIColor(white: 1, alpha: alpha / 255), light = UIColor(white: 0, alpha: alpha * 1.6 / 255)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }

    static let canvas = Color(0x111416, light: 0xF1F4F3)
    static let panel = Color(0x1C2023, light: 0xFFFFFF)
    static let sheet = Color(0x191D20, light: 0xF9FBFA)
    static let field = Color(0x252A2E, light: 0xE9EEEC)
    static let mint = Color(0xB2E7D1, light: 0x1B6E54)
    /// Text on a mint surface.
    static let onMint = Color(0x18332B, light: 0xFFFFFF)
    static let ink = Color(0xF3F5F4, light: 0x15201C)
    static let muted = Color(0x969FA2, light: 0x566265)
    static let hint = Color(0x939DA0, light: 0x566265)
    static let danger = Color(0xF19991, light: 0xB3362D)
}

extension ReminderIcon {
    var color: Color {
        switch self {
        case .water: Color(0x89C6ED, light: 0x1F6FA8)
        case .move: Color(0xB4E3C6, light: 0x2B7A4B)
        case .eye: Color(0xC8B6ED, light: 0x6A4FB0)
        case .book: Color(0xEFC28F, light: 0x96580F)
        case .heart: Color(0xECAAA9, light: 0xB2403E)
        case .bell: Color(0xC5CDD0, light: 0x4F5B5F)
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
