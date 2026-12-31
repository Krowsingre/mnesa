import MnesaCore
import SwiftUI

/// The approved 44 × 26 switch.
struct MintSwitch: View {
    var label: String
    var isOn: Bool
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(isOn ? Color.mint : Color(0x41474A, light: 0xBFC8C5))
                .frame(width: 44, height: 26)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(isOn ? Color(0x203B32, light: 0xFFFFFF) : Color(0xF4F6F5, light: 0xFFFFFF))
                        .frame(width: 20, height: 20)
                        .offset(x: isOn ? 21 : 3)
                        .animation(reduceMotion ? nil : .cssEase(0.2), value: isOn)
                }
                .touchArea(height: 26)
        }
        .buttonStyle(PressStyle())
        .accessibilityRepresentation {
            Toggle(label, isOn: Binding(get: { isOn }, set: { _ in action() }))
        }
    }
}

struct Segments<Value: Hashable>: View {
    var options: [(value: Value, title: String)]
    var selected: Value
    var select: (Value) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selected
                Button { select(option.value) } label: {
                    Text(option.title)
                        .type(13, isSelected ? 550 : 400)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(isSelected ? Color(0xF1F5F4, light: 0x15201C) : Color(0xAAB2B4, light: 0x566265))
                        .padding(.vertical, 10).padding(.horizontal, 2)
                        .frame(maxWidth: .infinity)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 11, style: .circular).fill(Color(0x3B4346, light: 0xFFFFFF))
                                    .shadow(color: .black.opacity(2 / 15), radius: 2.5, y: 2)
                            }
                        }
                        .touchArea(height: 36)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .box(.field, radius: 14)
    }
}

/// The wide tinted buttons at the bottom of sheets.
struct WideButton: View {
    enum Kind { case plain, primary, danger }
    var title: String
    var glyph: Glyph?
    var kind = Kind.plain
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let glyph { Icon(glyph, 18) }
                Text(title).type(15, kind == .primary ? 600 : 400).multilineTextAlignment(.center)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 47)
            .box(fill, radius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private var color: Color {
        switch kind {
        case .plain: .mint
        case .primary: Color.onMint
        case .danger: .danger
        }
    }
    private var fill: Color {
        switch kind {
        case .plain: Color(0xB2E7D10E, light: 0x1B6E5414)
        case .primary: .mint
        case .danger: Color(0xFB8D860C, light: 0xB3362D12)
        }
    }
}

/// Lays items out in a row and wraps them, like the prototype's flex-wrap.
struct WrapLayout: Layout {
    var spacing: CGFloat
    /// Pushes the last item to the trailing edge of its row.
    var lastIsTrailing = false

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]], x: CGFloat = 0
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !rows[rows.count - 1].isEmpty, x + size.width > width + 0.01 { rows.append([]); x = 0 }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        let height = rows.reduce(0) { $0 + ($1.map(\.size.height).max() ?? 0) } + spacing * CGFloat(rows.count - 1)
        let width = rows.map { row in row.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, row.count - 1)) }.max() ?? 0
        return CGSize(width: lastIsTrailing ? proposal.width ?? width : width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            let height = row.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in row {
                if lastIsTrailing, item.index == subviews.count - 1 { x = bounds.maxX - item.size.width }
                subviews[item.index].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading, proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + spacing
        }
    }
}
