import SwiftUI

struct RootView: View {
    @StateObject private var viewModel = BrainViewModel()

    var body: some View {
        TabView {
            HomeView(viewModel: viewModel)
                .tabItem {
                    Label("主页", systemImage: "house.fill")
                }

            AimView(viewModel: viewModel)
                .tabItem {
                    Label("自瞄", systemImage: "scope")
                }

            SettingsView(viewModel: viewModel)
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
        }
    }
}
