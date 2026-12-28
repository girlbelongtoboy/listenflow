import Foundation

enum ResolveTarget: Equatable, Sendable {
    case publicLink(URL)
    case item(PlaybackItem)
    case channel(URL)
}

protocol StreamResolver: Sendable {
    func resolve(_ target: ResolveTarget) async throws -> ResolvedStream
}

enum StreamResolverError: Error, Equatable, Sendable {
    case sourceNotConfigured
    case invalidInput
    case unsupportedSource
    case channelRequiresSelection
    case cancelled
    case expiredStream
    case liveContentUnsupported
    case restrictedContent
    case networkUnavailable
    case requestFailed
}
