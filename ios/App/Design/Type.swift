import SwiftUI

extension View {
    /// System text with the prototype's exact size, weight, tracking and line height. It follows the person's text size.
    /// Without a line height it uses the browser's "normal" one. Like WebKit, it keeps line heights whole.
    func type(_ size: CGFloat, _ weight: CGFloat = 400, tracking: CGFloat = 0, lineHeight: CGFloat? = nil, tabular: Bool = false) -> some View {
        modifier(TypeModifier(size: size, weight: weight, tracking: tracking, lineHeight: lineHeight, tabular: tabular))
    }
}

private struct TypeModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    var size: CGFloat, weight: CGFloat, tracking: CGFloat, lineHeight: CGFloat?, tabular: Bool

    func body(content: Content) -> some View {
        let scale = SystemFont.scale(size, typeSize)
        let font = SystemFont.make(size: size * scale, weight: weight, tabular: tabular)
        let line = lineHeight.map { ($0 * size * scale).rounded(.down) } ?? (font.ascender.rounded(.up) + (-font.descender).rounded(.up))
        LineBoxes(natural: font.lineHeight, line: line) {
            content
                .font(Font(font))
                .tracking(tracking * scale)
                .lineSpacing(max(0, line - font.lineHeight))
        }
    }
}

enum SystemFont {
    static func scale(_ size: CGFloat, _ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics.default.scaledValue(for: size, compatibleWith: traits) / size
    }

    /// The system font at any weight. SwiftUI's named weights have no 350 or 550.
    static func make(size: CGFloat, weight: CGFloat, tabular: Bool) -> UIFont {
        let base: UIFont = switch weight {
        case 400: .systemFont(ofSize: size)
        case 600: .systemFont(ofSize: size, weight: .semibold)
        case 700: .systemFont(ofSize: size, weight: .bold)
        default: .systemFont(ofSize: size)
        }
        var attributes: [UIFontDescriptor.AttributeName: Any] = [:]
        if ![400, 600, 700].contains(weight) {
            let weightAxis = 0x7767_6874 // "wght"
            attributes[UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)] = [weightAxis: weight]
        }
        if tabular {
            attributes[.featureSettings] = [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                                             UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]
        }
        return attributes.isEmpty ? base : UIFont(descriptor: base.fontDescriptor.addingAttributes(attributes), size: size)
    }
}

/// Gives each line of text the height a browser would, with the text centered in it.
private struct LineBoxes: Layout {
    var natural: CGFloat
    var line: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let extra = max(0, line - natural)
        let lines = max(1, ((size.height + extra) / (natural + extra)).rounded())
        return CGSize(width: size.width, height: lines * line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
