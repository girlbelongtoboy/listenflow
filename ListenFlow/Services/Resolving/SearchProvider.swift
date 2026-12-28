import Foundation

protocol SearchProvider: Sendable {
    func search(_ request: SearchRequest) async throws -> SearchPage
    func channelItems(_ request: ChannelItemsRequest) async throws -> SearchPage
}

enum SearchProviderError: Error, Equatable, Sendable {
    case sourceNotConfigured
    case invalidRequest
    case cancelled
    case noResults
    case unsupportedSource
    case authorizationRequired
    case networkUnavailable
    case requestFailed
}
