import SwiftUI

struct RootView: View {
    @StateObject private var viewModel = BrainViewModel()
    @State private var tab = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Group {
                switch tab {
                case 0: HomeView(viewModel: viewModel)
                case 1: AimView()
                default: SettingsView()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 0) {
                    tabItem(0, "主页", "house.fill")
                    tabItem(1, "自瞄", "scope")
                    tabItem(2, "设置", "gearshape.fill")
                }
                .padding(.top, 6)
                .padding(.bottom, 4)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
            }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .background(Color(.systemBackground))
            .clipped()
        }
    }

    @ViewBuilder private func tabItem(_ i: Int, _ title: String, _ icon: String) -> some View {
        Button { tab = i } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 10))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(tab == i ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
    }
}
