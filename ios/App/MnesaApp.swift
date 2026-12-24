import MnesaCore
import SwiftUI

@main
struct MnesaApp: App {
    @State private var model = AppModel(engine: ReminderEngine(directory: AppModel.folder, gateway: NoNotifications()))
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { await model.start() }
                .onChange(of: phase) { _, phase in model.sceneChanged(isActive: phase == .active) }
        }
    }
}
