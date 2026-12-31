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
        let model = AppModel(engine: engine)
        _model = State(initialValue: model)
        receiver = AlertReceiver(engine: engine) { await model.respond($0, to: $1) }
        UNUserNotificationCenter.current().delegate = receiver
        SystemNotifications.registerCategory()
        // iOS can start Mnesa without showing it, after an alert was answered. No screen appears then, so this cannot wait for one.
        Task { await model.refreshInBackground() }
    }

    static let gateway: any NotificationGateway = {
        #if DEBUG
        // Tests that run inside the app use Notification Center themselves. The class can be loaded later than this.
        if NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return NoNotifications() }
        #endif
        return SystemNotifications()
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .background(WindowAppearance(appearance: model.appearance))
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

    /// iOS decides whether this happens, so no coverage is ever based on it.
    @MainActor private func requestRefresh() {
        guard let date = model.nextRefresh else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(request)
    }
}
