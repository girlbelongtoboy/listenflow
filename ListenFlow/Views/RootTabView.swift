import SwiftUI

@MainActor
struct RootTabView: View {
    let dependencies: AppDependencies

    var body: some View {
        TabView {
            NavigationStack {
                SearchInputView(dependencies: dependencies)
            }
            .tabItem {
                Label("搜索", systemImage: "magnifyingglass")
            }

            NavigationStack {
                QueueView(coordinator: dependencies.queueCoordinator)
            }
            .tabItem {
                Label("队列", systemImage: "list.bullet")
            }

            NavigationStack {
                SettingsPlaceholderView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
        }
    }
}
