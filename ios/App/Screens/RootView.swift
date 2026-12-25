import MnesaCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    /// Replaces the phone's own safe area in comparison tests.
    var insets: EdgeInsets?

    var body: some View {
        GeometryReader { geometry in
            let top = (insets ?? geometry.safeAreaInsets).top
            ZStack(alignment: .top) {
                HomeView(top: top)
                    .compositingGroup()
                    .blur(radius: model.sheet == nil ? 0 : 5, opaque: true)
                    .accessibilityHidden(model.sheet != nil)
                    .ignoresSafeArea()
                if let sheet = model.sheet {
                    SheetView(sheet: sheet)
                }
                if let alert = model.alerts.current {
                    AlertBanner(alert: alert)
                        .padding(.top, top + 1)
                        .ignoresSafeArea(.container)
                        .id(alert.id)
                }
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        .foregroundStyle(Color.ink)
    }
}
