import Foundation

struct PlaceholderSearchProvider: SearchProvider {
    func search(_ request: SearchRequest) async throws -> SearchPage {
        throw SearchProviderError.sourceNotConfigured
    }

    func channelItems(_ request: ChannelItemsRequest) async throws -> SearchPage {
        throw SearchProviderError.sourceNotConfigured
    }
}
