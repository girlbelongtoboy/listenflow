import XCTest
@testable import ListenFlow

@MainActor
final class PlaceholderTests: XCTestCase {
    func testPlaceholderResolverReportsMissingSourceConfiguration() async {
        let resolver = PlaceholderStreamResolver()
        let link = URL(string: "https://example.invalid/watch/fixture")!

        do {
            _ = try await resolver.resolve(.publicLink(link))
            XCTFail("Placeholder resolver must not return a stream")
        } catch let error as StreamResolverError {
            XCTAssertEqual(error, .sourceNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testPlaceholderSearchReportsMissingSourceConfiguration() async {
        let provider = PlaceholderSearchProvider()
        let channelURL = URL(string: "https://example.invalid/channel/fixture")!

        do {
            _ = try await provider.search(SearchRequest(query: "fixture"))
            XCTFail("Placeholder search must not return results")
        } catch let error as SearchProviderError {
            XCTAssertEqual(error, .sourceNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            _ = try await provider.channelItems(
                ChannelItemsRequest(channelURL: channelURL)
            )
            XCTFail("Placeholder search must not return channel items")
        } catch let error as SearchProviderError {
            XCTAssertEqual(error, .sourceNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testPlaceholderQueueStoreReportsMissingStorageConfiguration() async {
        let store = PlaceholderQueueStore()
        let item = makeItem()
        let progress = PlaybackProgress(
            itemID: item.id,
            title: item.title,
            position: 10,
            duration: item.duration,
            updatedAt: Date()
        )

        await assertStorageNotConfigured {
            _ = try await store.loadQueue()
        }
        await assertStorageNotConfigured {
            _ = try await store.loadState()
        }
        await assertStorageNotConfigured {
            try await store.saveQueue([item], currentItemID: item.id)
        }
        await assertStorageNotConfigured {
            _ = try await store.loadProgress(itemID: item.id)
        }
        await assertStorageNotConfigured {
            _ = try await store.loadRecentProgress(limit: 5)
        }
        await assertStorageNotConfigured {
            try await store.saveProgress(progress)
        }
    }

    func testPlaceholderPurchaseReportsMissingStoreConfiguration() async {
        let service = PlaceholderPurchaseService()
        await service.startListening()
        service.stopListening()

        do {
            _ = try await service.loadProduct()
            XCTFail("Placeholder purchase service must not load a product")
        } catch let error as PurchaseError {
            XCTAssertEqual(error, .storeNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            _ = try await service.purchasePro()
            XCTFail("Placeholder purchase service must not complete a purchase")
        } catch let error as PurchaseError {
            XCTAssertEqual(error, .storeNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            _ = try await service.hasProEntitlement()
            XCTFail("Placeholder purchase service must not grant access")
        } catch let error as PurchaseError {
            XCTAssertEqual(error, .storeNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            try await service.restorePurchases()
            XCTFail("Placeholder purchase service must not restore purchases")
        } catch let error as PurchaseError {
            XCTAssertEqual(error, .storeNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(
            PurchaseConfiguration.proProductIdentifier,
            "com.placeholder.listenflow.pro.lifetime"
        )
    }

    func testPlaceholderPlaybackIsUnavailable() {
        let controller = PlaceholderPlaybackController()

        XCTAssertFalse(controller.isAvailable)
        XCTAssertEqual(controller.snapshot, .idle)
        XCTAssertEqual(controller.seekStep, 15)

        let link = URL(string: "https://example.invalid/watch/fixture")!
        let stream = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/fixture")!
        )
        let presentation = PlayerPresentation(
            target: .publicLink(link),
            title: "Fixture",
            duration: 60,
            stream: stream
        )
        controller.load(presentation)
        controller.load(presentation, resumeTime: 20, initialRate: 1.5)
        controller.play()
        controller.pause()
        controller.togglePlayback()
        controller.seek(to: 10)
        controller.seek(by: -15)
        controller.setRate(1.5)
        controller.stop()

        XCTAssertEqual(controller.snapshot, .idle)
    }

    func testInMemoryStreamResolverReturnsConfiguredStream() async throws {
        let link = URL(string: "https://example.invalid/watch/fixture")!
        let expected = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/fixture")!,
            expiresAt: Date(timeIntervalSince1970: 4_000_000_000),
            isLive: false,
            supportsSeeking: true
        )
        let resolver = InMemoryStreamResolver(
            responses: [
                .publicLink(link): .stream(expected)
            ],
            referenceDate: Date(timeIntervalSince1970: 1_000_000)
        )

        let actual = try await resolver.resolve(.publicLink(link))

        XCTAssertEqual(actual, expected)
    }

    func testInMemorySearchProviderReturnsConfiguredPage() async throws {
        let item = makeItem()
        let page = SearchPage(items: [item], nextCursor: nil)
        let channelURL = URL(string: "https://example.invalid/channel/fixture")!
        let provider = InMemorySearchProvider(
            searchResponses: [
                InMemorySearchProvider.SearchKey(query: "fixture", cursor: nil): .page(page)
            ],
            channelResponses: [
                InMemorySearchProvider.ChannelKey(channelURL: channelURL, cursor: nil): .page(page)
            ]
        )

        let searchPage = try await provider.search(SearchRequest(query: "fixture"))
        let channelPage = try await provider.channelItems(
            ChannelItemsRequest(channelURL: channelURL)
        )

        XCTAssertEqual(searchPage, page)
        XCTAssertEqual(channelPage, page)
    }

    private func assertStorageNotConfigured(
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Placeholder queue store must report missing storage configuration")
        } catch let error as QueueStoreError {
            XCTAssertEqual(error, .storageNotConfigured)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

private func makeItem() -> PlaybackItem {
    PlaybackItem(
        sourceID: "fixture-item",
        sourceKind: .video,
        sourceURL: URL(string: "https://example.invalid/watch/fixture")!,
        title: "Fixture Item",
        author: "Fixture Author",
        duration: 120
    )
}
