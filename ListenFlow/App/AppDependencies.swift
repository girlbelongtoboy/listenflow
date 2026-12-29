import Combine
import Foundation

@MainActor
struct AppDependencies {
    let resolver: any StreamResolver
    let searchProvider: any SearchProvider
    let queueController: QueueController
    let proEntitlementController: ProEntitlementController
    let queueCoordinator: PlaybackQueueCoordinator
    let queueStore: any QueueStoring
    let preferenceStore: any PreferenceStoring

    var playbackController: any PlaybackControlling {
        queueCoordinator
    }

    static let placeholder = makePlaceholder()
    static let simulation = makeSimulation()

    private static func makePlaceholder() -> AppDependencies {
        let store = PlaceholderQueueStore()
        let preferenceStore = InMemoryPreferenceStore()
        let resolver = PlaceholderStreamResolver()
        let proEntitlementController = ProEntitlementController(
            service: PlaceholderPurchaseService()
        )
        let queueController = QueueController(
            store: store,
            entitlementPublisher: proEntitlementController.entitlementPublisher
        )
        let coordinator = PlaybackQueueCoordinator(
            playbackController: PlaceholderPlaybackController(),
            resolver: resolver,
            queueController: queueController,
            store: store,
            preferenceStore: preferenceStore,
            audioSession: InMemoryAudioSessionController(),
            remoteCommands: InMemoryRemoteCommandController(),
            nowPlaying: InMemoryNowPlayingController()
        )
        return AppDependencies(
            resolver: resolver,
            searchProvider: PlaceholderSearchProvider(),
            queueController: queueController,
            proEntitlementController: proEntitlementController,
            queueCoordinator: coordinator,
            queueStore: store,
            preferenceStore: preferenceStore
        )
    }

    private static func makeSimulation() -> AppDependencies {
        let store = SwiftDataQueueStore.makeDefault()
        let preferenceStore = UserDefaultsPreferenceStore()
        #if DEBUG && LISTENFLOW_PUBLIC_TEST_STREAM
        let resolver: any StreamResolver = DebugOnlyPublicStreamResolver()
        #else
        let resolver: any StreamResolver = SimulationFixtures.streamResolver
        #endif
        let proEntitlementController = ProEntitlementController(
            service: StoreKitPurchaseService()
        )
        let queueController = QueueController(
            store: store,
            entitlementPublisher: proEntitlementController.entitlementPublisher
        )
        let playbackController = PlaybackController(
            resolver: resolver,
            service: AVPlayerPlaybackService()
        )
        let coordinator = PlaybackQueueCoordinator(
            playbackController: playbackController,
            resolver: resolver,
            queueController: queueController,
            store: store,
            preferenceStore: preferenceStore,
            audioSession: AVAudioSessionControlling(),
            remoteCommands: MPRemoteCommandControlling(),
            nowPlaying: MPNowPlayingControlling()
        )
        return AppDependencies(
            resolver: resolver,
            searchProvider: SimulationFixtures.searchProvider,
            queueController: queueController,
            proEntitlementController: proEntitlementController,
            queueCoordinator: coordinator,
            queueStore: store,
            preferenceStore: preferenceStore
        )
    }
}
