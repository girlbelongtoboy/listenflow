import XCTest
@testable import ListenFlow

final class StreamResolverContractTests: XCTestCase {
    private let referenceDate = SimulationFixtures.referenceDate

    func testPublicLinkReturnsTemporaryStream() async throws {
        let resolver = InMemoryStreamResolver(
            responses: [
                .publicLink(SimulationFixtures.publicLink): .stream(SimulationFixtures.seekableStream)
            ],
            referenceDate: referenceDate
        )

        let stream = try await resolver.resolve(.publicLink(SimulationFixtures.publicLink))

        XCTAssertEqual(stream, SimulationFixtures.seekableStream)
        XCTAssertFalse(stream.isExpired(at: referenceDate))
        XCTAssertTrue(stream.supportsSeeking)
    }

    func testItemReturnsStream() async throws {
        let item = SimulationFixtures.firstPage.items[0]
        let resolver = InMemoryStreamResolver(
            responses: [
                .itemSourceID(item.sourceID): .stream(SimulationFixtures.seekableStream)
            ],
            referenceDate: referenceDate
        )

        let stream = try await resolver.resolve(.item(item))

        XCTAssertEqual(stream, SimulationFixtures.seekableStream)
    }

    func testNonSeekableStreamIsAValidResult() async throws {
        let resolver = InMemoryStreamResolver(
            responses: [
                .publicLink(SimulationFixtures.publicLink): .stream(SimulationFixtures.nonSeekableStream)
            ],
            referenceDate: referenceDate
        )

        let stream = try await resolver.resolve(.publicLink(SimulationFixtures.publicLink))

        XCTAssertFalse(stream.supportsSeeking)
        XCTAssertFalse(stream.isExpired(at: referenceDate))
    }

    func testExpiredStreamIsRejected() async {
        let resolver = InMemoryStreamResolver(
            responses: [
                .publicLink(SimulationFixtures.publicLink): .stream(SimulationFixtures.expiredStream)
            ],
            referenceDate: referenceDate
        )

        await assertResolverError(
            resolver,
            target: .publicLink(SimulationFixtures.publicLink),
            expected: .expiredStream
        )
    }

    func testLiveStreamIsRejected() async {
        let resolver = InMemoryStreamResolver(
            responses: [
                .publicLink(SimulationFixtures.publicLink): .stream(SimulationFixtures.liveStream)
            ],
            referenceDate: referenceDate
        )

        await assertResolverError(
            resolver,
            target: .publicLink(SimulationFixtures.publicLink),
            expected: .liveContentUnsupported
        )
    }

    func testFailureClassificationsArePropagated() async {
        let errors: [StreamResolverError] = [
            .restrictedContent,
            .unsupportedSource,
            .networkUnavailable,
            .requestFailed,
            .cancelled
        ]

        for error in errors {
            let resolver = InMemoryStreamResolver(
                responses: [
                    .publicLink(SimulationFixtures.publicLink): .failure(error)
                ],
                referenceDate: referenceDate
            )
            await assertResolverError(
                resolver,
                target: .publicLink(SimulationFixtures.publicLink),
                expected: error
            )
        }
    }

    func testChannelTargetsRequireSelection() async {
        let resolver = InMemoryStreamResolver(referenceDate: referenceDate)
        let channelItem = SimulationFixtures.firstPage.items[1]

        await assertResolverError(
            resolver,
            target: .channel(SimulationFixtures.channelLink),
            expected: .channelRequiresSelection
        )
        await assertResolverError(
            resolver,
            target: .item(channelItem),
            expected: .channelRequiresSelection
        )
    }

    func testInvalidPublicLinksAreRejected() async {
        let resolver = InMemoryStreamResolver(
            defaultResponse: .stream(SimulationFixtures.seekableStream),
            referenceDate: referenceDate
        )
        let invalidURLs = [
            URL(string: "http://example.invalid/watch/fixture")!,
            URL(string: "file:///tmp/fixture")!,
            URL(string: "https:///watch/fixture")!,
            URL(string: "https://user:pass@example.invalid/watch/fixture")!
        ]

        for url in invalidURLs {
            await assertResolverError(
                resolver,
                target: .publicLink(url),
                expected: .invalidInput
            )
        }
    }

    func testItemWithEmptySourceIDIsRejected() async {
        let item = PlaybackItem(
            sourceID: "   ",
            sourceKind: .video,
            sourceURL: SimulationFixtures.publicLink,
            title: "Invalid Item"
        )
        let resolver = InMemoryStreamResolver(
            defaultResponse: .stream(SimulationFixtures.seekableStream),
            referenceDate: referenceDate
        )

        await assertResolverError(
            resolver,
            target: .item(item),
            expected: .invalidInput
        )
    }

    func testNonHTTPSPlaybackURLIsRejected() async {
        let invalidStream = ResolvedStream(
            playbackURL: URL(string: "http://example.invalid/stream/fixture")!
        )
        let resolver = InMemoryStreamResolver(
            responses: [
                .publicLink(SimulationFixtures.publicLink): .stream(invalidStream)
            ],
            referenceDate: referenceDate
        )

        await assertResolverError(
            resolver,
            target: .publicLink(SimulationFixtures.publicLink),
            expected: .invalidInput
        )
    }

    private func assertResolverError(
        _ resolver: InMemoryStreamResolver,
        target: ResolveTarget,
        expected: StreamResolverError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await resolver.resolve(target)
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as StreamResolverError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }
}
