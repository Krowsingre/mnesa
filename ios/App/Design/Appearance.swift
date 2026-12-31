import SwiftUI
import UIKit

enum Appearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Gives the whole window its look, with the keyboard and the status bar.
/// `preferredColorScheme` does not return to the iPhone's own setting after it was set.
struct WindowAppearance: UIViewRepresentable {
    var appearance: Appearance

    func makeUIView(context: Context) -> Setter { Setter() }
    func updateUIView(_ view: Setter, context: Context) { view.style = appearance.style }

    final class Setter: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { window?.overrideUserInterfaceStyle = style } }
        override func didMoveToWindow() { window?.overrideUserInterfaceStyle = style }
    }
}
