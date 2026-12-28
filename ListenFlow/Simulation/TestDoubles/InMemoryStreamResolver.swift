import Foundation

struct InMemoryStreamResolver: StreamResolver {
    enum Response: Equatable, Sendable {
        case stream(ResolvedStream)
        case failure(StreamResolverError)
    }

    enum RequestKey: Hashable, Sendable {
        case publicLink(URL)
        case itemSourceID(String)
        case channel(URL)
    }

    let responses: [RequestKey: Response]
    let defaultResponse: Response
    let referenceDate: Date

    init(
        responses: [RequestKey: Response] = [:],
        defaultResponse: Response = .failure(.unsupportedSource),
        referenceDate: Date = Date()
    ) {
        self.responses = responses
        self.defaultResponse = defaultResponse
        self.referenceDate = referenceDate
    }

    func resolve(_ target: ResolveTarget) async throws -> ResolvedStream {
        if Task.isCancelled {
            throw StreamResolverError.cancelled
        }

        switch target {
        case .publicLink(let url):
            try PublicLinkValidator.validate(url)
            return try output(for: responses[.publicLink(url)] ?? defaultResponse)

        case .channel(let url):
            try PublicLinkValidator.validate(url)
            throw StreamResolverError.channelRequiresSelection

        case .item(let item):
            guard item.sourceKind != .channel else {
                throw StreamResolverError.channelRequiresSelection
            }
            let sourceID = item.sourceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sourceID.isEmpty else {
                throw StreamResolverError.invalidInput
            }
            try PublicLinkValidator.validate(item.sourceURL)
            return try output(for: responses[.itemSourceID(sourceID)] ?? defaultResponse)
        }
    }

    private func output(for response: Response) throws -> ResolvedStream {
        switch response {
        case .failure(let error):
            throw error

        case .stream(let stream):
            try PublicLinkValidator.validate(stream.playbackURL)
            guard !stream.isLive else {
                throw StreamResolverError.liveContentUnsupported
            }
            guard !stream.isExpired(at: referenceDate) else {
                throw StreamResolverError.expiredStream
            }
            return stream
        }
    }
}
