import SwiftUI

@main
struct SplotchApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            HomeView()
        }
        .tint(Theme.accent)
        .fullScreenCover(item: $model.activeCanvas) { controller in
            CanvasScreen(controller: controller)
                .environment(model)
        }
    }
}
