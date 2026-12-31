import MnesaCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        SheetHeader(title: "Settings") {} trailing: { HeaderButton(title: "Done", isPrimary: true) { model.sheet = nil } }
        SettingRow {
            VStack(alignment: .leading, spacing: 5) {
                Text("24-hour time").type(15)
                Text("Use a 24-hour clock throughout Mnesa.").type(12.5, lineHeight: 1.4).foregroundStyle(Color.muted)
            }
            .accessibilityHidden(true)
        } trailing: {
            MintSwitch(label: "24-hour time", isOn: model.uses24Hour) { model.uses24Hour.toggle() }
        }
        Button { model.sheet = .history } label: {
            SettingRow {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Notification history").type(15)
                    Text("\(model.history.count) notification\(model.history.count == 1 ? "" : "s")").type(12.5, lineHeight: 1.4).foregroundStyle(Color.muted)
                }
            } trailing: {
                Text("›").type(15).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .padding(.top, 10)
        FieldLabel("Appearance").padding(.top, 20)
        Segments(options: Appearance.allCases.map { ($0, $0.title) }, selected: model.appearance) { model.appearance = $0 }
        FieldLabel("Notifications").padding(.top, 20)
        Hint(notifications).padding(.top, 1)
        Hint("Pausing freezes the interval countdown. A fixed duration continues to count down while paused. Editing a schedule restarts it. Editing only the message or alert style preserves its timing.")
            .padding(.top, 9)
        if !model.notificationsAllowed {
            WideButton(title: "Open iPhone Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            .padding(.top, 17)
        }
        WideButton(title: "Show all reminders") { model.showAll() }.padding(.top, model.notificationsAllowed ? 17 : 10)
    }

    private var notifications: String {
        guard model.notificationsAllowed else { return "Notifications are off for Mnesa. Alerts appear only while the app is open." }
        let now = model.listDate
        let limited = model.reminders.compactMap { reminder -> String? in
            guard reminder.status(at: now) == .active else { return nil }
            if model.coverage[reminder.id] == .failed { return "“\(reminder.title)” is not scheduled. Open Mnesa again to retry." }
            guard case .limited(let through) = model.coverage[reminder.id] else { return nil }
            return "“\(reminder.title)” is scheduled through \(model.text.reach(through, model.reach[reminder.id], now: now)). Open Mnesa or tap Okay on an alert before then to continue."
        }
        return (["Your iPhone delivers alerts while Mnesa is closed. Focus and your notification settings still apply."] + limited).joined(separator: " ")
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SheetHeader(title: "Notifications") {
            HeaderButton(title: "‹ Back") { model.sheet = .settings }
        } trailing: {
            HeaderButton(title: "Done", isPrimary: true) { model.sheet = nil }
        }
        if model.history.isEmpty {
            Text("No notifications yet.").type(15, lineHeight: 1.65).foregroundStyle(Color.muted)
                .padding(.vertical, 38).frame(maxWidth: .infinity)
        }
        VStack(spacing: 10) {
            ForEach(model.history) { event in
                SettingRow {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.title).type(15, 700)
                        Text(event.message + "\n" + ([model.text.when(event.date, now: model.listDate), event.alert.title] + [event.state.label].compactMap { $0 }).joined(separator: " · "))
                            .type(12.5, lineHeight: 1.4).foregroundStyle(Color.muted)
                    }
                } trailing: {}
                .accessibilityElement(children: .combine)
            }
            if !model.history.isEmpty {
                WideButton(title: "Clear history", kind: .danger) { model.sheet = .clearHistory }.padding(.top, 7)
            }
        }
        .padding(.bottom, model.history.isEmpty ? 0 : 10)
    }
}

struct SettingRow<Content: View, Trailing: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            content.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(15)
        .box(.field, radius: 15)
    }
}
