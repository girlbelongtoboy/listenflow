import XCTest
@testable import ListenFlow

@MainActor
final class PlayerViewModelLifecycleTests: XCTestCase {
    private var presentation: PlayerPresentation {
        let item = SimulationFixtures.firstPage.items[0]
        return PlayerPresentation(
            id: item.id,
            target: .item(item),
            title: item.title,
            duration: item.duration,
            stream: SimulationFixtures.seekableStream
        )
    }

    private func makeController() -> (PlaybackController, InMemoryPlaybackService) {
        let service = InMemoryPlaybackService()
        let controller = PlaybackController(
            resolver: SimulationFixtures.streamResolver,
            service: service,
            now: { SimulationFixtures.referenceDate }
        )
        return (controller, service)
    }

    func testIsAvailableReflectsUnderlyingController() {
        let (controller, _) = makeController()
        let realViewModel = PlayerViewModel(
            presentation: presentation,
            controller: controller
        )
        XCTAssertTrue(realViewModel.isAvailable)

        let placeholderViewModel = PlayerViewModel(
            presentation: presentation,
            controller: PlaceholderPlaybackController()
        )
        XCTAssertFalse(placeholderViewModel.isAvailable)
    }

    func testStartLoadsOnceAndAttachesToSnapshotPublisher() {
        let (controller, service) = makeController()
        let viewModel = PlayerViewModel(
            presentation: presentation,
            controller: controller
        )
        XCTAssertTrue(service.loadCalls.isEmpty)

        viewModel.start()
        XCTAssertEqual(service.loadCalls.count, 1)
        XCTAssertEqual(viewModel.snapshot.phase, .loading)

        let loadCall = service.loadCalls[0]
        service.emit(.ready(token: loadCall.token, duration: 1800))
        XCTAssertEqual(viewModel.snapshot.phase, .buffering)

        viewModel.start()
        XCTAssertEqual(service.loadCalls.count, 1)
        XCTAssertEqual(viewModel.snapshot.phase, .buffering)
    }

    func testDetachCancelsSubscriptionWithoutStoppingPlayback() async {
        let (controller, service) = makeController()
        let viewModel = PlayerViewModel(
            presentation: presentation,
            controller: controller
        )
        viewModel.start()
        let loadCall = service.loadCalls[0]
        service.emit(.ready(token: loadCall.token, duration: 1800))
        service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        XCTAssertEqual(viewModel.snapshot.phase, .playing)

        let stopCallsBeforeDetach = service.stopCalls.count
        viewModel.detach()
        XCTAssertEqual(service.stopCalls.count, stopCallsBeforeDetach)
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(viewModel.snapshot.phase, .playing)

        service.emit(.timeUpdated(token: loadCall.token, time: 42))
        await settle()
        XCTAssertEqual(controller.snapshot.currentTime, 42)
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(viewModel.snapshot.currentTime, 0)
        XCTAssertEqual(viewModel.snapshot.phase, .playing)
        XCTAssertEqual(service.pauseCalls.count, 0)
        XCTAssertEqual(service.stopCalls.count, stopCallsBeforeDetach)

        viewModel.detach()
        XCTAssertEqual(service.stopCalls.count, stopCallsBeforeDetach)
    }

    func testRestartAfterDetachResubscribesWithoutReloading() async {
        let (controller, service) = makeController()
        let viewModel = PlayerViewModel(
            presentation: presentation,
            controller: controller
        )
        viewModel.start()
        let loadCall = service.loadCalls[0]
        service.emit(.ready(token: loadCall.token, duration: 1800))
        viewModel.detach()
        XCTAssertEqual(viewModel.snapshot.phase, .buffering)

        service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        await settle()
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(viewModel.snapshot.phase, .buffering)

        viewModel.start()
        XCTAssertEqual(service.loadCalls.count, 1)
        XCTAssertEqual(viewModel.snapshot.phase, .playing)

        service.emit(.timeUpdated(token: loadCall.token, time: 10))
        await settle()
        XCTAssertEqual(viewModel.snapshot.currentTime, 10)
    }

    func testDetachWithoutRequestedLoadDoesNotStopExistingPlayback() async {
        let (controller, service) = makeController()
        let existingPresentation = presentation
        controller.load(existingPresentation)
        let loadCall = service.loadCalls[0]
        service.emit(.ready(token: loadCall.token, duration: 1800))
        service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)

        let viewModel = PlayerViewModel(
            presentation: existingPresentation,
            controller: controller,
            startsPlayback: false
        )
        viewModel.start()
        XCTAssertEqual(service.loadCalls.count, 1)
        XCTAssertEqual(viewModel.snapshot.phase, .playing)

        let stopCallsBeforeDetach = service.stopCalls.count
        viewModel.detach()
        XCTAssertEqual(service.stopCalls.count, stopCallsBeforeDetach)
        XCTAssertTrue(service.pauseCalls.isEmpty)
        XCTAssertEqual(controller.snapshot.phase, .playing)

        service.emit(.timeUpdated(token: loadCall.token, time: 42))
        await settle()
        XCTAssertEqual(controller.snapshot.currentTime, 42)
        XCTAssertEqual(viewModel.snapshot.currentTime, 0)
        XCTAssertEqual(service.stopCalls.count, stopCallsBeforeDetach)
    }

    private func settle() async {
        await Task.yield()
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
}
