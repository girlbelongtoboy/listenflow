import Foundation

enum SimulationFixtures {
    static let referenceDate = Date(timeIntervalSince1970: 1_000_000)
    static let sampleQuery = "示例"

    static let publicLink = URL(string: "https://example.invalid/watch/fixture-video-1")!
    static let channelLink = URL(string: "https://example.invalid/channel/fixture-channel")!

    private static let streamURL = URL(string: "https://example.invalid/stream/fixture-audio")!
    private static let futureExpiry = Date(timeIntervalSince1970: 4_000_000_000)
    private static let pastExpiry = Date(timeIntervalSince1970: 999_999)

    private static let videoItem1 = PlaybackItem(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!,
        sourceID: "fixture-video-1",
        sourceKind: .video,
        sourceURL: publicLink,
        title: "示例音频一",
        author: "示例频道",
        artworkURL: URL(string: "https://example.invalid/artwork/1"),
        duration: 1800
    )

    private static let channelResultItem = PlaybackItem(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000102")!,
        sourceID: "fixture-channel-1",
        sourceKind: .channel,
        sourceURL: channelLink,
        title: "示例频道",
        author: "ListenFlow 示例",
        artworkURL: URL(string: "https://example.invalid/artwork/channel-1"),
        duration: nil
    )

    private static let videoItem2 = PlaybackItem(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000103")!,
        sourceID: "fixture-video-2",
        sourceKind: .video,
        sourceURL: URL(string: "https://example.invalid/watch/fixture-video-2")!,
        title: "示例音频二",
        author: "示例频道",
        artworkURL: URL(string: "https://example.invalid/artwork/2"),
        duration: 2400
    )

    private static let videoItem3 = PlaybackItem(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000104")!,
        sourceID: "fixture-video-3",
        sourceKind: .video,
        sourceURL: URL(string: "https://example.invalid/watch/fixture-video-3")!,
        title: "示例音频三",
        author: "示例频道",
        artworkURL: URL(string: "https://example.invalid/artwork/3"),
        duration: 900
    )

    private static let channelVideo1 = PlaybackItem(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000105")!,
        sourceID: "fixture-channel-video-1",
        sourceKind: .video,
        sourceURL: URL(string: "https://example.invalid/watch/fixture-channel-video-1")!,
        title: "频道示例音频一",
        author: "示例频道",
        artworkURL: URL(string: "https://example.invalid/artwork/channel-video-1"),
        duration: 1500
    )

    private static let channelVideo2 = PlaybackItem(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000106")!,
        sourceID: "fixture-channel-video-2",
        sourceKind: .video,
        sourceURL: URL(string: "https://example.invalid/watch/fixture-channel-video-2")!,
        title: "频道示例音频二",
        author: "示例频道",
        artworkURL: URL(string: "https://example.invalid/artwork/channel-video-2"),
        duration: 2100
    )

    static let firstPage = SearchPage(
        items: [videoItem1, channelResultItem],
        nextCursor: "fixture-page-2"
    )

    static let secondPage = SearchPage(
        items: [videoItem2, videoItem3],
        nextCursor: nil
    )

    static let channelPage = SearchPage(
        items: [channelVideo1, channelVideo2],
        nextCursor: nil
    )

    static let initialQueue = [videoItem2, videoItem3]

    static let seekableStream = ResolvedStream(
        playbackURL: streamURL,
        expiresAt: futureExpiry,
        isLive: false,
        supportsSeeking: true
    )

    static let nonSeekableStream = ResolvedStream(
        playbackURL: streamURL,
        expiresAt: futureExpiry,
        isLive: false,
        supportsSeeking: false
    )

    static let expiredStream = ResolvedStream(
        playbackURL: streamURL,
        expiresAt: pastExpiry,
        isLive: false,
        supportsSeeking: true
    )

    static let liveStream = ResolvedStream(
        playbackURL: streamURL,
        expiresAt: nil,
        isLive: true,
        supportsSeeking: false
    )

    static let searchProvider = InMemorySearchProvider(
        searchResponses: [
            InMemorySearchProvider.SearchKey(query: sampleQuery, cursor: nil): .page(firstPage),
            InMemorySearchProvider.SearchKey(query: sampleQuery, cursor: "fixture-page-2"): .page(secondPage)
        ],
        channelResponses: [
            InMemorySearchProvider.ChannelKey(channelURL: channelLink, cursor: nil): .page(channelPage)
        ],
        defaultResponse: .failure(.noResults)
    )

    static let streamResolver = InMemoryStreamResolver(
        responses: [
            InMemoryStreamResolver.RequestKey.publicLink(publicLink): .stream(seekableStream),
            InMemoryStreamResolver.RequestKey.itemSourceID(videoItem1.sourceID): .stream(seekableStream),
            InMemoryStreamResolver.RequestKey.itemSourceID(videoItem2.sourceID): .stream(nonSeekableStream),
            InMemoryStreamResolver.RequestKey.itemSourceID(videoItem3.sourceID): .stream(seekableStream),
            InMemoryStreamResolver.RequestKey.itemSourceID(channelVideo1.sourceID): .stream(seekableStream),
            InMemoryStreamResolver.RequestKey.itemSourceID(channelVideo2.sourceID): .stream(seekableStream),
            InMemoryStreamResolver.RequestKey.channel(channelLink): .failure(.channelRequiresSelection)
        ],
        defaultResponse: .failure(.unsupportedSource),
        referenceDate: referenceDate
    )
}
