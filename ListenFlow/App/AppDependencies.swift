import Foundation

@MainActor
struct AppDependencies {
    let resolver: any StreamResolver
    let searchProvider: any SearchProvider
    let queueController: QueueController
    let queueCoordinator: PlaybackQueueCoordinator
    let queueStore: any QueueStoring
    let preferenceStore: any PreferenceStoring
    let purchaseService: any PurchaseProviding

    var playbackController: any PlaybackControlling {
        queueCoordinator
    }

    static let placeholder = makePlaceholder()
    static let simulation = makeSimulation()

    private static func makePlaceholder() -> AppDependencies {
        let store = PlaceholderQueueStore()
        let preferenceStore = InMemoryPreferenceStore()
        let resolver = PlaceholderStreamResolver()
        let queueController = QueueController(store: store)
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
            queueCoordinator: coordinator,
            queueStore: store,
            preferenceStore: preferenceStore,
            purchaseService: PlaceholderPurchaseService()
        )
    }

    private static func makeSimulation() -> AppDependencies {
        let store = SwiftDataQueueStore.makeDefault()
        let preferenceStore = UserDefaultsPreferenceStore()
        let resolver = SimulationFixtures.streamResolver
        let queueController = QueueController(store: store)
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
            queueCoordinator: coordinator,
            queueStore: store,
            preferenceStore: preferenceStore,
            purchaseService: PlaceholderPurchaseService()
        )
    }
}
