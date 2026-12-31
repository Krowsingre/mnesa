import MnesaCore
import SwiftUI

/// The approved bottom sheet: its own scrim, 94% limit and entrance.
struct SheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var sheet: Sheet
    @State private var contentHeight: CGFloat = 0
    @State private var hasArrived = false
    @State private var footerHeight: CGFloat = 0
    @State private var hasKeyboard = false
    /// How far a finger has pulled the sheet down.
    @State private var pull: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let height = min(contentHeight + (isEditor ? footerHeight : 0), geometry.size.height * 0.94)
            ZStack(alignment: .bottom) {
                Color.black.opacity(8 / 15 * (1 - min(1, pull / max(1, height))))
                    .ignoresSafeArea()
                    // While typing, a tap outside only puts the keyboard away.
                    .onTapGesture { if hasKeyboard { hideKeyboard() } else { model.sheet = nil } }
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(spacing: 0) {
                                Capsule().fill(Color.veil(48)).frame(width: 35, height: 4).padding(.bottom, 18).accessibilityHidden(true)
                                content
                            }
                            .padding(EdgeInsets(top: 10, leading: 20, bottom: isEditor ? 4 : 36, trailing: 20))
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: hideKeyboard)
                            .background(SwipeToClose(isEnabled: !hasKeyboard) { pull = $0 } ended: { release($0, $1, height) })
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        }
                        .scrollIndicators(.hidden)
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.immediately)
                        .onChange(of: model.editorError) { _, error in if error != nil { scroll.scrollTo("error") } }
                    }
                    .id(identity)
                    if isEditor { footer }
                }
                .frame(height: height)
                .background(Color.sheet)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
                // Fills the corners around the rounded keyboard.
                .background(alignment: .bottom) { Color.sheet.frame(height: 400).offset(y: 400) }
                .offset(y: (hasArrived || reduceMotion ? 0 : height * 0.2) + pull)
                .opacity(hasArrived ? 1 : 0.45)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { model.sheet = nil }
            }
        }
        .ignoresSafeArea(.container)
        .onAppear { animated(.cssEaseOut(0.22)) { hasArrived = true } }
        .onChange(of: identity) { pull = 0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in hasKeyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in hasKeyboard = false }
    }

    /// Closes the sheet like Cancel does, or lets it return when the pull was short.
    private func release(_ distance: CGFloat, _ predicted: CGFloat, _ height: CGFloat) {
        guard distance > 20, predicted > min(160, height * 0.4) else { return animated(.cssEaseOut(0.22)) { pull = 0 } }
        guard !reduceMotion, UIView.areAnimationsEnabled else { return model.sheet = nil }
        let closing = sheet
        withAnimation(.cssEaseOut(0.18)) { pull = height } completion: {
            // A save that was still running may have put a question here in the meantime.
            if model.sheet == closing { model.sheet = nil }
        }
    }

    private var isEditor: Bool { if case .editor = sheet { true } else { false } }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Preview and Save stay in reach. While typing they make room for the fields.
    @ViewBuilder private var footer: some View {
        Group {
            if hasKeyboard {
                Button(action: hideKeyboard) {
                    HStack(spacing: 7) {
                        Text("Hide keyboard").type(13)
                        Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 15))
                    }
                    .foregroundStyle(Color.mint)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                    .padding(.horizontal, 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Hide keyboard")
            } else {
                HStack(spacing: 10) {
                    WideButton(title: "Preview", glyph: .bell) { model.preview() }
                    WideButton(title: "Save", kind: .primary) { model.save() }
                }
                .padding(EdgeInsets(top: 12, leading: 20, bottom: 34, trailing: 20))
            }
        }
        .overlay(alignment: .top) { Color.veil(10).frame(height: 1) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
    }

    /// Each sheet starts at the top, without a second entrance.
    private var identity: String {
        switch sheet {
        case .editor: "editor"
        case .delete: "delete"
        case .settings: "settings"
        case .history: "history"
        case .clearHistory: "clear history"
        case .choice: "choice"
        case .notice: "notice"
        }
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .editor(let id): EditorView(editing: model.reminder(id))
        case .delete(let id): DeleteView(id: id, title: model.reminder(id)?.title ?? "")
        case .settings: SettingsView()
        case .history: HistoryView()
        case .clearHistory: ClearHistoryView()
        case .choice(let change, let choice): ChoiceView(change: change, choice: choice)
        case .notice(let title, let message): NoticeView(title: title, message: message)
        }
    }
}

struct SheetHeader<Leading: View, Trailing: View>: View {
    var title: String
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            leading
            if Leading.self != EmptyView.self { Spacer(minLength: 8) }
            Text(title).type(17, 700, tracking: -0.4).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Trailing.self == EmptyView.self ? 0 : 8)
            trailing
        }
        .padding(.bottom, 22)
    }
}

struct HeaderButton: View {
    var title: String
    var isPrimary = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).type(15, isPrimary ? 600 : 400)
                .foregroundStyle(isPrimary ? Color.mint : Color(0xAEB6B9, light: 0x566265))
                .padding(.vertical, 5)
                .touchArea(width: 34, height: 28)
        }
        .buttonStyle(PressStyle())
    }
}

/// The paragraph used by the delete confirmation and everything built on its layout.
private struct Message: View {
    var text: String
    var body: some View {
        Text(text).type(15, lineHeight: 1.5)
            .foregroundStyle(Color(0xB9C2C3, light: 0x3F4B4D))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DeleteView: View {
    @Environment(AppModel.self) private var model
    var id: UUID
    var title: String

    var body: some View {
        SheetHeader(title: "Delete reminder?") {} trailing: {}
        Message(text: "“\(title)” and its future alerts will be removed.")
        WideButton(title: "Delete reminder", kind: .danger) { model.delete(id) }.padding(.top, 15)
        WideButton(title: "Cancel") { model.sheet = .editor(id) }.padding(.top, 17)
    }
}

struct ClearHistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SheetHeader(title: "Clear history?") {} trailing: {}
        Message(text: "Every notification in this list will be removed. Your reminders and their future alerts stay as they are.")
        WideButton(title: "Clear history", kind: .danger) { model.clearHistory() }.padding(.top, 15)
        WideButton(title: "Cancel") { model.sheet = .history }.padding(.top, 17)
    }
}

struct ChoiceView: View {
    @Environment(AppModel.self) private var model
    var change: ReminderChange
    var choice: ScheduleChoice

    var body: some View {
        SheetHeader(title: choice.restart == nil ? "Extended reminder" : "How should this continue?") {} trailing: {}
        Message(text: explanation)
        if choice.restart != nil {
            WideButton(title: "Restart the interval now") { model.perform(change, resolution: .restartInterval) }.padding(.top, 17)
        }
        if choice.limited != nil {
            WideButton(title: choice.restart == nil ? "Continue" : "Keep the exact next time") { model.perform(change, resolution: .limitedCoverage) }.padding(.top, choice.restart == nil ? 17 : 10)
        }
        if choice.restart == nil {
            WideButton(title: "Adjust reminder") { model.adjust(change) }.padding(.top, 10)
        } else {
            WideButton(title: "Cancel") { model.cancelChoice(change) }.padding(.top, 10)
        }
    }

    private var explanation: String {
        let now = model.clock()
        var parts: [String] = []
        if let restart = choice.restart, let first = restart.reminder.upcoming(at: now) {
            parts.append("Your iPhone cannot keep both the exact next time and no end date. Restart the interval to continue with no end. The next alert is then at \(model.text.when(first, now: now)).")
        } else {
            guard let limited = choice.limited, case .limited(let through) = limited.coverage else { return "" }
            return "Mnesa can schedule your alerts through \(model.text.reach(through, choice.reach, now: now)). Opening Mnesa or tapping Okay on an alert lets it schedule more. If you do neither before then, the alerts can stop."
        }
        if let limited = choice.limited, case .limited(let through) = limited.coverage {
            parts.append("If you keep the exact time, alerts can stop after \(model.text.reach(through, choice.reach, now: now)), unless you open Mnesa or tap Okay on an alert before then.")
        }
        return parts.joined(separator: " ")
    }
}

struct NoticeView: View {
    @Environment(AppModel.self) private var model
    var title: String
    var message: String

    var body: some View {
        SheetHeader(title: title) {} trailing: {}
        Message(text: message)
        WideButton(title: "Close") { model.sheet = nil }.padding(.top, 17)
    }
}
