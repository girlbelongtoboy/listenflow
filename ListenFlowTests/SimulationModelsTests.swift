import XCTest
@testable import ListenFlow

@MainActor
final class SimulationModelsTests: XCTestCase {
    private var fixtureItems: [PlaybackItem] {
        SimulationFixtures.firstPage.items + SimulationFixtures.secondPage.items
    }

    func testPlaybackStateClampsTimeAndRate() {
        var state = SimulatedPlaybackState(duration: 100, supportsSeeking: true)

        XCTAssertFalse(state.isPlaying)
        state.togglePlayback()
        XCTAssertTrue(state.isPlaying)
        state.togglePlayback()
        XCTAssertFalse(state.isPlaying)

        state.seek(by: -15)
        XCTAssertEqual(state.currentTime, 0)
        state.seek(by: 15)
        XCTAssertEqual(state.currentTime, 15)
        state.seek(by: 200)
        XCTAssertEqual(state.currentTime, 100)

        state.setRate(0.1)
        XCTAssertEqual(state.rate, 0.5)
        state.setRate(3.0)
        XCTAssertEqual(state.rate, 2.0)
        state.setRate(1.25)
        XCTAssertEqual(state.rate, 1.25)
    }

    func testNonSeekablePlaybackStateIgnoresSeek() {
        var state = SimulatedPlaybackState(duration: 100, supportsSeeking: false)

        state.seek(to: 40)
        XCTAssertEqual(state.currentTime, 0)
        state.seek(by: 15)
        XCTAssertEqual(state.currentTime, 0)

        state.togglePlayback()
        XCTAssertTrue(state.isPlaying)
        state.setRate(1.5)
        XCTAssertEqual(state.rate, 1.5)
    }

    func testSearchFlowLoadsResultsAndNextPage() async {
        let model = SearchFlowModel(
            searchProvider: SimulationFixtures.searchProvider,
            resolver: SimulationFixtures.streamResolver
        )

        model.search()
        await waitUntil {
            if case .loaded(let page) = model.searchState {
                return page.nextCursor == "fixture-page-2"
            }
            return false
        }

        guard case .loaded(let firstPage) = model.searchState else {
            XCTFail("Expected first page to load")
            return
        }
        XCTAssertEqual(firstPage.items, SimulationFixtures.firstPage.items)
        XCTAssertEqual(firstPage.nextCursor, "fixture-page-2")

        model.loadMoreResults()
        await waitUntil {
            if case .loaded(let page) = model.searchState {
                return page.items.count == 4 && page.nextCursor == nil
            }
            return false
        }

        guard case .loaded(let mergedPage) = model.searchState else {
            XCTFail("Expected merged page to load")
            return
        }
        XCTAssertEqual(
            mergedPage.items.map { $0.id },
            fixtureItems.map { $0.id }
        )
        XCTAssertNil(mergedPage.nextCursor)
    }

    func testSearchFlowMapsEmptyAndErrorStates() async {
        let emptyModel = SearchFlowModel(
            searchProvider: InMemorySearchProvider(defaultResponse: .failure(.noResults)),
            resolver: SimulationFixtures.streamResolver,
            initialInput: "空结果"
        )
        emptyModel.search()
        await waitUntil {
            if case .empty = emptyModel.searchState {
                return true
            }
            return false
        }
        XCTAssertEqual(emptyModel.searchState, .empty)

        let failingModel = SearchFlowModel(
            searchProvider: InMemorySearchProvider(defaultResponse: .failure(.unsupportedSource)),
            resolver: SimulationFixtures.streamResolver,
            initialInput: "不支持"
        )
        failingModel.search()
        await waitUntil {
            if case .failed = failingModel.searchState {
                return true
            }
            return false
        }
        XCTAssertEqual(failingModel.searchState, .failed(.unsupportedSource))

        let cancelledModel = SearchFlowModel(
            searchProvider: InMemorySearchProvider(defaultResponse: .failure(.cancelled)),
            resolver: SimulationFixtures.streamResolver,
            initialInput: "取消"
        )
        cancelledModel.search()
        await waitUntil {
            cancelledModel.searchState == .idle && cancelledModel.statusMessage == "已取消"
        }
        XCTAssertEqual(cancelledModel.searchState, .idle)
        XCTAssertEqual(cancelledModel.statusMessage, "已取消")
    }

    func testSearchFlowOpensChannelAndResolvesStream() async {
        let model = SearchFlowModel(
            searchProvider: SimulationFixtures.searchProvider,
            resolver: SimulationFixtures.streamResolver
        )

        model.openChannel(SimulationFixtures.channelLink)
        await waitUntil {
            if case .loaded = model.channelState {
                return true
            }
            return false
        }
        guard case .loaded(let url, let page) = model.channelState else {
            XCTFail("Expected channel page to load")
            return
        }
        XCTAssertEqual(url, SimulationFixtures.channelLink)
        XCTAssertEqual(page, SimulationFixtures.channelPage)

        let item = SimulationFixtures.firstPage.items[0]
        model.play(item)
        await waitUntil {
            if case .resolved = model.resolveState {
                return true
            }
            return false
        }
        guard case .resolved(let presentation) = model.resolveState else {
            XCTFail("Expected player presentation")
            return
        }
        XCTAssertEqual(presentation.stream, SimulationFixtures.seekableStream)
        XCTAssertEqual(presentation.title, item.title)
        XCTAssertEqual(presentation.id, item.id)
        XCTAssertEqual(presentation.target, .item(item))
    }

    func testSearchFlowPastedLinkResolvesWithPublicLinkTarget() async {
        let model = SearchFlowModel(
            searchProvider: SimulationFixtures.searchProvider,
            resolver: SimulationFixtures.streamResolver
        )

        model.pasteFixtureLink()
        model.playPastedLink()
        await waitUntil {
            if case .resolved = model.resolveState {
                return true
            }
            return false
        }
        guard case .resolved(let presentation) = model.resolveState else {
            XCTFail("Expected paste link presentation")
            return
        }

        XCTAssertEqual(presentation.target, .publicLink(SimulationFixtures.publicLink))
        XCTAssertEqual(presentation.stream, SimulationFixtures.seekableStream)
        XCTAssertEqual(presentation.title, "公开链接")
    }

    func testSearchFlowMapsResolveFailure() async {
        let model = SearchFlowModel(
            searchProvider: SimulationFixtures.searchProvider,
            resolver: InMemoryStreamResolver(
                defaultResponse: .failure(.expiredStream),
                referenceDate: SimulationFixtures.referenceDate
            )
        )

        model.play(SimulationFixtures.firstPage.items[0])
        await waitUntil {
            if case .failed = model.resolveState {
                return true
            }
            return false
        }

        XCTAssertEqual(model.resolveState, .failed(.expiredStream))
    }

    private func waitUntil(
        timeout: TimeInterval = 1.0,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}
