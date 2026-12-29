#if DEBUG && LISTENFLOW_PUBLIC_TEST_STREAM
import Foundation

struct DebugOnlyPublicStreamResolver: StreamResolver {
    // 对应 SimulationFixtures.firstPage 中已确认的 .video 条目 videoItem1。
    private static let interceptedItemID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!

    func resolve(_ target: ResolveTarget) async throws -> ResolvedStream {
        if Task.isCancelled {
            throw StreamResolverError.cancelled
        }

        guard
            case .item(let item) = target,
            item.sourceKind == .video,
            item.id == Self.interceptedItemID
        else {
            return try await SimulationFixtures.streamResolver.resolve(target)
        }

        guard let playbackURL = URL(string: ListenFlowPublicTestStream.urlString) else {
            throw StreamResolverError.invalidInput
        }
        try PublicLinkValidator.validate(playbackURL)

        if Task.isCancelled {
            throw StreamResolverError.cancelled
        }

        return ResolvedStream(
            playbackURL: playbackURL,
            expiresAt: Date().addingTimeInterval(3600),
            isLive: false,
            supportsSeeking: true
        )
    }
}
#endif
