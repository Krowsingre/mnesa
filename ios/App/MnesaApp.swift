import BackgroundTasks
import MnesaCore
import SwiftUI
import UserNotifications

@main
struct MnesaApp: App {
    private static let refreshTask = "com.krowsingre.mnesa.refresh"
    @State private var model: AppModel
    @Environment(\.scenePhase) private var phase
    /// Notification Center does not keep its delegate alive.
    private let receiver: AlertReceiver

    init() {
        let engine = ReminderEngine(directory: AppModel.folder, gateway: Self.gateway)
        receiver = AlertReceiver(engine: engine)
        UNUserNotificationCenter.current().delegate = receiver
        _model = State(initialValue: AppModel(engine: engine))
    }

    private static var gateway: any NotificationGateway {
        #if DEBUG
        // Tests that run inside the app use Notification Center themselves.
        if NSClassFromString("XCTestCase") != nil { return NoNotifications() }
        #endif
        return SystemNotifications()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task {
                    await SystemNotifications().removeTestAppAlerts()
                    await model.start()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in model.check() }
                .onChange(of: phase) { _, phase in
                    model.sceneChanged(isActive: phase == .active)
                    if phase == .background { requestRefresh() }
                }
        }
        .backgroundTask(.appRefresh(Self.refreshTask)) {
            await model.refreshInBackground()
            await requestRefresh()
        }
    }

    /// Only limited reminders gain from this, and iOS decides whether it happens, so no coverage is ever based on it.
    @MainActor private func requestRefresh() {
        guard let end = model.coverageEnds else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = Date().addingTimeInterval(max(15 * 60, end.timeIntervalSinceNow / 2))
        try? BGTaskScheduler.shared.submit(request)
    }
}
