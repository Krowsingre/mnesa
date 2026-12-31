import MnesaCore
import SwiftUI

struct AlertBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var alert: InAppAlert
    @State private var hasArrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Icon(Glyph(alert.icon), 17).foregroundStyle(alert.icon.color)
                Text("mnesa\(alert.isPreview ? " · Preview" : "") · \(alert.style.title)").type(12)
                Spacer()
                Text("now").type(12)
            }
            .foregroundStyle(Color(0xBECBC7, light: 0x56635F))
            .padding(.bottom, 9)
            Text(alert.title).type(15, 700)
            Text(alert.message).type(14, lineHeight: 1.4).padding(.top, 4).padding(.bottom, 12)
            HStack(spacing: 10) {
                action("Dismiss") { model.alerts.dismiss() }
                if let id = alert.reminderID, model.reminder(id)?.status(at: model.listDate) == .active {
                    action("Pause reminder") { model.toggle(id) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .box(Color(0x343B3CF5, light: 0xFFFFFFF5), radius: 24, border: .veil(23))
        .compositingGroup()
        .shadow(color: .black.opacity(1 / 3), radius: 20, y: 12)
        // The fill is slightly see-through, so what lies behind it is blurred.
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .circular))
        .padding(.horizontal, 12)
        .offset(y: hasArrived || reduceMotion ? 0 : -30)
        .opacity(hasArrived ? 1 : 0)
        .accessibilityElement(children: .contain)
        .onAppear {
            animated(.cssEaseOut(0.22)) { hasArrived = true }
            AccessibilityNotification.Announcement("\(alert.title). \(alert.message)").post()
        }
        .task {
            // With VoiceOver it waits, so there is time to reach the buttons.
            guard let seconds = alert.closesAfter, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, model.alerts.current?.id == alert.id { model.alerts.dismiss() }
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).type(13)
                .foregroundStyle(Color.mint)
                .padding(10)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.veil(12), in: RoundedRectangle(cornerRadius: 11, style: .circular))
                .touchArea(height: 36)
        }
        .buttonStyle(PressStyle())
    }
}
