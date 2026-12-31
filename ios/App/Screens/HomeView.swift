import MnesaCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    var top: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: top)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    HeroCard()
                    sectionHead.padding(.top, 28).padding(.bottom, 15)
                    filters.padding(.bottom, 16)
                    list
                }
                .padding(.horizontal, 21)
                .padding(.bottom, 113)
            }
            .scrollIndicators(.hidden)
        }
        .background(Color.canvas)
        .overlay(alignment: .bottom) { addButton }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Mark()
            Text("mnesa").type(26, 550, tracking: -1.3).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { model.sheet = .settings } label: {
                Icon(.sliders, 20)
                    .foregroundStyle(Color(0xBCC4C6, light: 0x46524F))
                    .frame(width: 39, height: 39)
                    .background(Color.veil(8), in: Circle())
                    .touchArea(width: 39, height: 39)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Settings")
        }
        .padding(.top, 14).padding(.bottom, 24)
    }

    private var sectionHead: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("Reminders").type(20, 550, tracking: -0.55)
                Text("\(model.reminders.count)").type(13, tracking: -0.55).foregroundStyle(Color.muted).padding(.leading, 9.5)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { model.sort = model.sort.next } label: {
                HStack(spacing: 5) {
                    Text(model.sort.title).type(13)
                    Icon(.sort, 14)
                }
                .foregroundStyle(Color.muted)
                .padding(.vertical, 6)
                .touchArea(height: 28)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Sort")
            .accessibilityValue(model.sort.title)
        }
    }

    private var filters: some View {
        WrapLayout(spacing: 6) {
            ForEach(ReminderFilter.allCases, id: \.self) { filter in
                let isSelected = model.filter == filter
                Button { model.filter = filter } label: {
                    Text(filter.title)
                        .type(13, isSelected ? 550 : 400)
                        .foregroundStyle(isSelected ? Color.mint : .muted)
                        .padding(.vertical, 8).padding(.horizontal, 15)
                        .background(isSelected ? Color(0xB2E7D11B, light: 0x1B6E541F) : .veil(6), in: RoundedRectangle(cornerRadius: 20, style: .circular))
                        .touchArea(height: 32)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var list: some View {
        let visible = model.visible
        if visible.isEmpty {
            VStack(spacing: 0) {
                Text(model.filter.emptyTitle).type(17, 700, lineHeight: 1.65)
                Text(model.filter.emptyMessage).type(15, lineHeight: 1.65).foregroundStyle(Color.muted)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 38).padding(.horizontal, 10)
        } else {
            VStack(spacing: 11) {
                ForEach(visible) { reminder in
                    ReminderCard(reminder: reminder, now: model.listDate, text: model.text,
                                 open: { model.openEditor(reminder.id) }, toggle: { model.toggle(reminder.id) })
                }
            }
        }
    }

    private var addButton: some View {
        Button { model.openEditor() } label: {
            HStack(spacing: 8) {
                Text("+").type(24, 300, tracking: -0.2, lineHeight: 1)
                Text("New reminder").type(15, 600, tracking: -0.2)
            }
            .foregroundStyle(Color.onMint)
            .frame(maxWidth: .infinity, minHeight: 53)
            .background(Color.mint, in: RoundedRectangle(cornerRadius: 18, style: .circular))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("New reminder")
        .padding(EdgeInsets(top: 24, leading: 22, bottom: 32, trailing: 22))
        .background {
            LinearGradient(stops: [.init(color: .canvas.opacity(0), location: 0), .init(color: .canvas, location: 0.32)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }
}

struct HeroCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let next = model.nextUp
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color.mint).frame(width: 6, height: 6).shadow(color: Color(0xB2E7D177, light: 0x1B6E5444), radius: 5)
                Text(next == nil ? "Schedule" : "Next reminder").textCase(.uppercase).type(11, 600, tracking: 1.7).foregroundStyle(Color.mint)
            }
            Group {
                if let next { Countdown(due: next.due, ticker: model.ticker) } else { Text("All quiet") }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .type(51, 350, tracking: -2.8, lineHeight: 1.15, tabular: true)
            .foregroundStyle(Color(0xEDFFF6, light: 0x123A2D))
            .padding(.top, 11).padding(.bottom, 16)
            Text(next?.reminder.title ?? (model.reminders.isEmpty ? "No reminders yet" : "No upcoming alerts"))
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .type(17, 550, tracking: -0.35)
                .containerRelativeWidth(0.9)
            Text(next.map { model.text.when($0.due, now: model.listDate) + " · " + ReminderText.every($0.reminder.interval) } ?? "Create or resume a reminder below")
                .type(13)
                .foregroundStyle(Color(0xA6BEB6, light: 0x45635A))
                .padding(.top, 5)
        }
        .padding(.vertical, 24).padding(.horizontal, 22)
        .frame(maxWidth: .infinity, minHeight: 183, alignment: .topLeading)
        .background {
            ZStack {
                GeometryReader { CSSGradient.fill(120, [Color(0x253B36, light: 0xDDEFE8), Color(0x1C302D, light: 0xC9E4D9)], $0.size) }
                Waves().padding(1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .circular))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .circular).strokeBorder(Color(0xB2E7D116, light: 0x1B6E5426), lineWidth: 1))
        // The countdown is left out, so VoiceOver does not announce every second.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(next.map { "Next reminder: \($0.reminder.title)" } ?? (model.reminders.isEmpty ? "No reminders yet" : "All quiet. No upcoming alerts"))
        .accessibilityValue(next.map { "\(model.text.when($0.due, now: model.listDate)), \(ReminderText.every($0.reminder.interval).lowercased())" } ?? "")
    }
}

/// Its own view, so a new second redraws nothing else.
private struct Countdown: View {
    var due: Date
    var ticker: Ticker
    var body: some View { Text(ReminderText.countdown(to: due, now: ticker.now)) }
}

private enum CSSGradient {
    /// CSS measures the angle clockwise from up, and the line reaches the corners.
    static func fill(_ degrees: Double, _ colors: [Color], _ size: CGSize) -> LinearGradient {
        let angle = degrees * .pi / 180, dx = sin(angle), dy = -cos(angle)
        let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
        let x = half * dx / max(size.width, 1), y = half * dy / max(size.height, 1)
        return LinearGradient(colors: colors, startPoint: UnitPoint(x: 0.5 - x, y: 0.5 - y), endPoint: UnitPoint(x: 0.5 + x, y: 0.5 + y))
    }
}

private struct WidthFraction: Layout {
    var fraction: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 * fraction }, height: proposal.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private extension View {
    func containerRelativeWidth(_ fraction: CGFloat) -> some View { WidthFraction(fraction: fraction) { self } }
}

struct ReminderCard: View {
    var reminder: Reminder
    var now: Date
    var text: ReminderText
    var open: () -> Void
    var toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isOn = reminder.status(at: now) == .active
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Icon(Glyph(reminder.icon), 23)
                        .foregroundStyle(reminder.icon.color)
                        .frame(width: 42, height: 42)
                        .background(reminder.icon.color.opacity(22 / 255), in: RoundedRectangle(cornerRadius: 14, style: .circular))
                        .opacity(isOn ? 1 : 0.55)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(reminder.title).lineLimit(typeSize.isAccessibilitySize ? nil : 1).type(16, 550, tracking: -0.25)
                        Text(ReminderText.every(reminder.interval)).type(13).foregroundStyle(Color(0xA1A9AC, light: 0x566265))
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(isOn ? 1 : 0.55)
                    Color.clear.frame(width: 44, height: 26).anchorPreference(key: SwitchPlace.self, value: .center) { $0 }
                }
                Rectangle().fill(Color.veil(16)).frame(height: 1).padding(.top, 15)
                WrapLayout(spacing: 12, lastIsTrailing: true) {
                    HStack(spacing: 5) {
                        Icon(reminder.endsAt == nil ? .infinity : .clock, 15)
                        Text(text.cardEnd(reminder, now: now)).type(12)
                    }
                    HStack(spacing: 5) {
                        Icon(reminder.alert == .silent ? .silent : .bell, 14)
                        Text(reminder.alert.title).type(12)
                    }
                    Text(text.cardNext(reminder, now: now)).type(12).foregroundStyle(Color(0xC7D1CE, light: 0x2E3A37))
                }
                .foregroundStyle(Color(0x9DA6A8, light: 0x566265))
                .padding(.top, 12)
            }
            .padding(17)
            .box(.panel, radius: 21, border: .veil(5))
            .contentShape(Rectangle())
        }
        .buttonStyle(CardStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(reminder.title)
        .accessibilityValue([ReminderText.every(reminder.interval), text.cardEnd(reminder, now: now), reminder.alert.title,
                             isOn ? "Next: " + text.cardNext(reminder, now: now) : reminder.status(at: now).title].joined(separator: ", "))
        .accessibilityHint("Edits this reminder")
        // Outside the card's button, so each has its own touch area.
        .overlayPreferenceValue(SwitchPlace.self) { place in
            GeometryReader { geometry in
                if let place { MintSwitch(label: reminder.title, isOn: isOn, action: toggle).position(geometry[place]) }
            }
        }
    }
}

/// Where the card leaves room for its switch.
private struct SwitchPlace: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil
    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) { value = value ?? nextValue() }
}

/// The prototype's cards have no pressed look.
private struct CardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
