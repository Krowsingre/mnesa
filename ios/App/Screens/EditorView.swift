import MnesaCore
import SwiftUI

struct FieldLabel: View {
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).type(12, 550, tracking: 0.2)
            .foregroundStyle(Color.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 3).padding(.bottom, 8)
    }
}

struct Hint: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).type(12, lineHeight: 1.55)
            .foregroundStyle(Color.hint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
    }
}

struct EditorView: View {
    private enum Field { case title, message, interval, duration }

    @Environment(AppModel.self) private var model
    @FocusState private var focus: Field?
    var editing: Reminder?

    var body: some View {
        @Bindable var model = model
        SheetHeader(title: editing == nil ? "New reminder" : "Edit reminder") {
            HeaderButton(title: "Cancel") { model.sheet = nil }
        } trailing: {
            // Keeps the title in the middle.
            HeaderButton(title: "Cancel") {}.hidden()
        }
        icons

        FieldLabel("Reminder").padding(.top, 20).accessibilityHidden(true)
        TextField("Reminder", text: limited($model.draft.title, ReminderDraft.titleLimit), prompt: prompt("What should I remind you about?"))
            .submitLabel(.done)
            .type(16)
            .fieldBox(isFocused: focus == .title) { focus = .title }
            .focused($focus, equals: .title)
            .accessibilityLabel("Reminder")

        FieldLabel("Notification message").padding(.top, 20).accessibilityHidden(true)
        TextField("Notification message", text: limited($model.draft.message, ReminderDraft.messageLimit), prompt: prompt("Add a message (optional)"), axis: .vertical)
            .lineLimit(2...)
            .type(16)
            .fieldBox(isFocused: focus == .message) { focus = .message }
            .focused($focus, equals: .message)
            .accessibilityLabel("Notification message")

        FieldLabel("Repeat every").padding(.top, 24).accessibilityHidden(true)
        SpanRow(label: "Repeat every", count: $model.draft.intervalCount, unit: $model.draft.intervalUnit, isFocused: focus == .interval) { focus = .interval }
            .focused($focus, equals: .interval)

        FieldLabel("Duration").padding(.top, 20)
        Segments(options: [(false, "No end date"), (true, "For a duration")], selected: model.draft.hasDuration) {
            model.draft.hasDuration = $0
            if model.draft.durationCount == nil { model.draft.durationCount = 8 }
        }
        if model.draft.hasDuration {
            SpanRow(label: "Duration", count: $model.draft.durationCount, unit: $model.draft.durationUnit, isFocused: focus == .duration) { focus = .duration }
                .focused($focus, equals: .duration)
                .padding(.top, 10)
        }
        Hint(scheduleHint).padding(.top, model.draft.hasDuration ? 9 : 10)

        FieldLabel("Down time").padding(.top, 20)
        Segments(options: [(false, "None"), (true, "Every day")], selected: model.draft.hasQuiet) { model.draft.hasQuiet = $0 }
        if model.draft.hasQuiet {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { quietTimes }
                VStack(spacing: 9) { quietTimes }
            }
            .padding(.top, 10)
        }
        Hint(model.text.quietHint(model.draft, editing: editing, now: model.clock())).padding(.top, model.draft.hasQuiet ? 9 : 10)

        FieldLabel("Alert style").padding(.top, 20)
        Segments(options: AlertStyle.allCases.map { ($0, $0.title) }, selected: model.draft.alert) { model.draft.alert = $0 }
        Hint(ReminderText.alertHint(model.draft.alert)).padding(.top, 10)

        if let error = model.editorError {
            Text(error).type(13)
                .foregroundStyle(Color(0xFFAAA0, light: 0xB3362D))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .id("error")
                .onAppear { AccessibilityNotification.Announcement(error).post() }
        }
        if let editing {
            WideButton(title: "Delete reminder", glyph: .trash, kind: .danger) { model.sheet = .delete(editing.id) }.padding(.top, 17)
        }
    }

    @ViewBuilder private var quietTimes: some View {
        @Bindable var model = model
        TimeBox(label: "From", minute: $model.draft.quiet.start, uses24Hour: model.uses24Hour)
        TimeBox(label: "To", minute: $model.draft.quiet.end, uses24Hour: model.uses24Hour)
    }

    private var scheduleHint: String {
        let now = model.clock(), hint = model.text.scheduleHint(model.draft, editing: editing, now: now)
        guard let editing, !model.draft.changesTiming(of: editing, now: now) else { return hint }
        if model.coverage[editing.id] == .failed { return EngineError.scheduleLost.message }
        guard case .limited(let through) = model.coverage[editing.id] else { return hint }
        return model.text.coverage(through: through, reach: model.reach[editing.id], now: now)
    }

    private var icons: some View {
        HStack(spacing: 0) {
            ForEach(ReminderIcon.allCases, id: \.self) { icon in
                let isChosen = model.draft.icon == icon
                Button { model.draft.icon = icon } label: {
                    Icon(Glyph(icon), 23)
                        .foregroundStyle(icon.color)
                        .frame(width: 42, height: 42)
                        .background(icon.color.opacity(22 / 255), in: RoundedRectangle(cornerRadius: 14, style: .circular))
                        .overlay {
                            if isChosen {
                                RoundedRectangle(cornerRadius: 17.75, style: .circular).strokeBorder(icon.color, lineWidth: 1.5).padding(-4.5)
                            }
                        }
                        .touchArea(width: 42, height: 42)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(icon.rawValue.capitalized) icon")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                if icon != ReminderIcon.allCases.last { Spacer(minLength: 0) }
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 1)
    }

    private func prompt(_ text: String) -> Text { Text(text).foregroundStyle(Color(0x737D81, light: 0x667174)) }

    private func limited(_ text: Binding<String>, _ limit: Int) -> Binding<String> {
        Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.prefix(limit)) })
    }
}

/// A whole number and its unit.
private struct SpanRow: View {
    var label: String
    @Binding var count: Int?
    @Binding var unit: TimeUnit
    var isFocused: Bool
    var setFocus: () -> Void

    var body: some View {
        WidthSplit(spacing: 9, first: 0.3) {
            TextField(label, text: Binding(get: { count.map(String.init) ?? "" }, set: { count = Int($0.filter(\.isWholeNumber).prefix(9)) }), prompt: Text(""))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .type(16, tabular: true)
                .fieldBox(isFocused: isFocused, setFocus)
                .accessibilityLabel(label)
            Menu {
                Picker("\(label) unit", selection: $unit) {
                    // Seconds appear only for a reminder that already uses them.
                    ForEach(TimeUnit.allCases.filter { $0 != .seconds || unit == .seconds }, id: \.self) { Text($0.title).tag($0) }
                }
            } label: {
                Text(unit.title).type(16)
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fieldBox()
                    .overlay(alignment: .trailing) {
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.ink).padding(.trailing, 14).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(label) unit")
            .accessibilityValue(unit.title)
        }
    }
}

/// A time of day, chosen with the iPhone's own wheel.
private struct TimeBox: View {
    var label: String
    @Binding var minute: Int
    var uses24Hour: Bool

    /// A day without a clock change. Only the hour and minute count.
    private static let day = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 15))!

    var body: some View {
        HStack(spacing: 6) {
            Text(label).type(14).foregroundStyle(Color.muted).accessibilityHidden(true)
            Spacer(minLength: 0)
            DatePicker(label, selection: Binding(
                get: { Self.day.addingTimeInterval(Double(minute * 60)) },
                set: { date in
                    let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                    minute = time.hour! * 60 + time.minute!
                }), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: uses24Hour ? "en_GB" : "en_US"))
                .fixedSize()
        }
        .padding(.leading, 13).padding(.trailing, 8)
        .frame(maxWidth: .infinity, minHeight: 50)
        .box(.field, radius: 14)
        .tint(Color.mint)
    }
}

/// Two views in a row, the first a fixed share of the width.
private struct WidthSplit: Layout {
    var spacing: CGFloat
    var first: CGFloat

    private func widths(_ width: CGFloat) -> [CGFloat] { [width * first, width - width * first - spacing] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        let heights = zip(subviews, widths(width)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

private extension View {
    /// A tap anywhere in the box starts editing, not only on the text.
    @ViewBuilder func fieldBox(isFocused: Bool = false, _ setFocus: (() -> Void)? = nil) -> some View {
        let field = padding(15)
            .box(.field, radius: 14, border: isFocused ? Color(0xB2E7D188, light: 0x1B6E5488) : .veil(6))
            .tint(Color.mint)
        if let setFocus {
            field.contentShape(Rectangle()).onTapGesture(perform: setFocus)
        } else {
            field
        }
    }
}
