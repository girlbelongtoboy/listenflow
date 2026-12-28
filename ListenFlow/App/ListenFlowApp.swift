import SwiftUI

@main
@MainActor
struct ListenFlowApp: App {
    private let dependencies: AppDependencies

    init() {
        dependencies = AppDependencies.simulation
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(dependencies: dependencies)
                .environmentObject(dependencies.queueController)
                .environmentObject(dependencies.proEntitlementController)
                .task {
                    await dependencies.queueController.restore()
                }
                .task {
                    await dependencies.proEntitlementController.start()
                }
        }
    }
}
